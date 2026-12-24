#!/usr/bin/env python3
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
BUILD = os.path.abspath(os.path.join(ROOT, os.environ.get("T1N1_BUILD", "build")))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "compress"))
import cm  # noqa: E402
from chessref import START_FEN, Position  # noqa: E402
from replay_game import position as game_position  # noqa: E402

RAW = os.path.join(BUILD, "t1n1-raw")
PACKED = os.path.join(BUILD, "t1n1")
DEBUG = os.path.join(BUILD, "t1n1-debug")
TUNE = os.path.join(BUILD, "t1n1-tune")
BINARIES = [RAW, PACKED]
QR_LIMIT = 2953
TIMEOUT = 20

PERFT = [
    (START_FEN, [20, 400, 8902, 197281, 4865609]),
    ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
     [48, 2039, 97862, 4085603]),
    ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", [14, 191, 2812, 43238, 674624]),
    ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
     [6, 264, 9467, 422333]),
    ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
     [44, 1486, 62379, 2103487]),
    ("r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10",
     [46, 2079, 89890, 3894594]),
]


def run(binary, text, timeout=TIMEOUT):
    res = subprocess.run([binary], input=text.encode(), capture_output=True,
                         timeout=timeout)
    return res.stdout.decode(), res.returncode


def position_cmd(fen=None, moves=()):
    cmd = "position startpos" if fen is None else "position fen " + fen
    if moves:
        cmd += " moves " + " ".join(moves)
    return cmd


def bestmove(binary, fen=None, moves=()):
    out, code = run(binary, f"{position_cmd(fen, moves)}\ngo\nquit\n")
    assert code == 0, f"{binary} exited with {code}"
    lines = [l for l in out.splitlines() if l.startswith("bestmove ")]
    assert len(lines) == 1, f"expected one bestmove line, got {out!r}"
    return lines[0].split()[1]


def reference(fen=None, moves=()):
    pos = Position(fen or START_FEN)
    for i, m in enumerate(moves):
        if m not in pos.legal_moves():
            return pos, i
        pos = pos.play(m)
    return pos, len(moves)


class Engine:

    def __init__(self, binary):
        self.p = subprocess.Popen([binary], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE)

    def send(self, line):
        self.p.stdin.write((line + "\n").encode())
        self.p.stdin.flush()

    def read_until(self, prefix):
        lines = []
        while True:
            line = self.p.stdout.readline().decode()
            if not line:
                raise AssertionError(f"engine died; got {lines!r}")
            lines.append(line.rstrip("\n"))
            if line.startswith(prefix):
                return lines

    def bestmove(self, fen=None, moves=()):
        self.send(position_cmd(fen, moves))
        self.send("go")
        return self.read_until("bestmove ")[-1].split()[1]

    def divide(self, fen=None, moves=()):
        self.send(position_cmd(fen, moves))
        self.send("perft 1")
        lines = self.read_until("Nodes searched")
        moves = sorted(l.split(":")[0] for l in lines if ": " in l and "Nodes" not in l)
        return moves, int(lines[-1].split(":")[1])

    def close(self):
        self.send("quit")
        self.p.stdin.close()
        code = self.p.wait(timeout=TIMEOUT)
        self.p.stdout.close()
        return code


class TestArtifacts(unittest.TestCase):
    def test_packed_is_small_executable_elf(self):
        with open(PACKED, "rb") as f:
            self.assertEqual(f.read(4), b"\x7fELF")
        self.assertTrue(os.access(PACKED, os.X_OK))
        size = os.path.getsize(PACKED)
        self.assertLessEqual(size, QR_LIMIT, f"build/t1n1 is {size} bytes")

    def test_weight_roundtrip(self):
        with open(os.path.join(BUILD, "pack-report.json")) as f:
            report = json.load(f)
        self.assertEqual(report["weight_count"], 564)
        with open(PACKED, "rb") as f:
            stream = f.read()[-report["stream"]:]
        payload = cm.decompress(stream, report["payload"], report["model_list"])
        with open(os.path.join(BUILD, "payload.bin"), "rb") as f:
            self.assertEqual(payload, f.read())

    def test_raw_is_executable_elf(self):
        with open(RAW, "rb") as f:
            self.assertEqual(f.read(4), b"\x7fELF")
        self.assertTrue(os.access(RAW, os.X_OK))

    def test_packed_smaller_than_raw(self):
        self.assertLess(os.path.getsize(PACKED), os.path.getsize(RAW))


class TestReferenceOracle(unittest.TestCase):

    def test_reference_perft(self):
        for fen, counts in PERFT:
            for depth, expected in enumerate(counts[:2], start=1):
                self.assertEqual(Position(fen).perft(depth), expected, fen)
        self.assertEqual(Position(START_FEN).perft(3), 8902)


class TestUCI(unittest.TestCase):
    def test_handshake(self):
        for b in BINARIES:
            with self.subTest(binary=b):
                out, code = run(b, "uci\nisready\nquit\n")
                self.assertEqual(out, "id name t1n1\nid author t1n1\nuciok\nreadyok\n")
                self.assertEqual(code, 0)

    def test_quit_stops_processing(self):
        for b in BINARIES:
            with self.subTest(binary=b):
                out, code = run(b, "isready\nquit\nisready\n")
                self.assertEqual(out, "readyok\n")
                self.assertEqual(code, 0)

    def test_eof_exits_cleanly(self):
        for b in BINARIES:
            with self.subTest(binary=b):
                self.assertEqual(run(b, ""), ("", 0))
                self.assertEqual(run(b, "uci\nisready"), (
                    "id name t1n1\nid author t1n1\nuciok\nreadyok\n", 0))

    def test_crlf_whitespace_and_unknown_commands(self):
        script = ("debug on\r\nsetoption name Hash value 1\r\n  isready  \r\n"
                  "\tuci\t\r\nucinewgame\r\nposition   startpos   moves  e2e4 \r\n"
                  "go wtime 1000 btime 1000\r\nstop\r\nquit\r\n")
        for b in BINARIES:
            with self.subTest(binary=b):
                out, code = run(b, script)
                self.assertEqual(code, 0)
                lines = out.splitlines()
                self.assertEqual(lines[:4], ["readyok", "id name t1n1",
                                             "id author t1n1", "uciok"])
                self.assertTrue(lines[4].startswith("bestmove "))
                move = lines[4].split()[1]
                self.assertIn(move, reference(moves=["e2e4"])[0].legal_moves())

    def test_byte_by_byte_pipe(self):
        script = b"uci\r\nisready\nposition startpos moves d2d4 g8f6\r\ngo\nquit\n"
        for b in BINARIES:
            with self.subTest(binary=b):
                p = subprocess.Popen([b], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
                for i in range(len(script)):
                    p.stdin.write(script[i:i + 1])
                    p.stdin.flush()
                    if i % 7 == 0:
                        time.sleep(0.002)
                p.stdin.close()
                out = p.stdout.read().decode()
                p.stdout.close()
                self.assertEqual(p.wait(timeout=TIMEOUT), 0)
                lines = out.splitlines()
                self.assertEqual(lines[:4], ["id name t1n1", "id author t1n1",
                                             "uciok", "readyok"])
                move = lines[4].split()[1]
                self.assertIn(move, reference(moves=["d2d4", "g8f6"])[0].legal_moves())

    def test_ucinewgame_resets(self):
        for b in BINARIES:
            with self.subTest(binary=b):
                out, _ = run(b, "position fen 7k/8/8/8/8/8/8/K7 w - - 0 1\n"
                                "ucinewgame\ngo\nquit\n")
                move = out.split()[1]
                self.assertIn(move, Position().legal_moves())

    def test_long_move_list(self):
        rng = random.Random(7)
        pos, moves = Position(), []
        while len(moves) < 200:
            legal = pos.legal_moves()
            if not legal:
                break
            m = rng.choice(legal)
            moves.append(m)
            pos = pos.play(m)
        self.assertGreater(len(" ".join(moves)), 1000)
        for b in BINARIES:
            with self.subTest(binary=b):
                self.assertMoveFor(b, None, moves)

    def assertMoveFor(self, binary, fen, moves=()):
        pos, applied = reference(fen, moves)
        self.assertEqual(applied, len(moves), "test bug: illegal move in list")
        move = bestmove(binary, fen, moves)
        legal = pos.legal_moves()
        if legal:
            self.assertIn(move, legal)
        else:
            self.assertEqual(move, "0000")
        return move


class ChessCase(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.debug = Engine(DEBUG)

    @classmethod
    def tearDownClass(cls):
        assert cls.debug.close() == 0

    def check(self, fen=None, moves=(), expect_applied=None):
        pos, applied = reference(fen, moves)
        if expect_applied is not None:
            self.assertEqual(applied, expect_applied,
                             "scenario sanity: unexpected move legality in reference")
        legal = sorted(pos.legal_moves())
        engine_moves, nodes = self.debug.divide(fen, moves)
        self.assertEqual(engine_moves, legal, f"{fen} {moves}")
        self.assertEqual(nodes, len(legal))
        results = set()
        for b in BINARIES:
            m = bestmove(b, fen, moves)
            if legal:
                self.assertIn(m, legal, f"{b}: {fen} {moves}")
            else:
                self.assertEqual(m, "0000", f"{b}: {fen} {moves}")
            results.add(m)
        self.assertEqual(len(results), 1, "raw and packed builds disagree")
        return pos, results.pop()


class TestMoveGeneration(ChessCase):
    def test_perft_suite(self):
        for fen, counts in PERFT:
            self.debug.send(position_cmd(fen))
            self.debug.send(f"perft {len(counts)}")
            nodes = int(self.debug.read_until("Nodes searched")[-1].split(":")[1])
            self.assertEqual(nodes, counts[-1], fen)

    def test_startpos_and_replay(self):
        pos, move = self.check()
        self.assertEqual(len(pos.legal_moves()), 20)
        self.check(moves=["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6"])

    def test_custom_fens(self):
        for fen in [p[0] for p in PERFT] + [
            "4k3/8/8/8/8/8/8/4K3 w - - 0 1",
            "8/8/8/8/8/8/8/K6k b - - 50 80",
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
        ]:
            with self.subTest(fen=fen):
                self.check(fen)

    def test_fen_without_move_counters(self):
        self.check("r3k2r/8/8/8/8/8/8/R3K2R w KQkq -")
        self.check("r3k2r/8/8/8/8/8/8/R3K2R b KQkq -", ["e8c8"], expect_applied=1)

    def test_random_games_full_move_lists(self):
        rng = random.Random(2024)
        starts = [None] + [p[0] for p in PERFT[1:]]
        for g in range(12):
            fen = starts[g % len(starts)]
            pos, moves = Position(fen or START_FEN), []
            for _ in range(60):
                legal = sorted(pos.legal_moves())
                got, _ = self.debug.divide(fen, moves)
                self.assertEqual(got, legal, f"{fen} moves {' '.join(moves)}")
                if not legal:
                    break
                m = rng.choice(legal)
                moves.append(m)
                pos = pos.play(m)


class TestCastling(ChessCase):
    BOTH = "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"

    def test_legal_kingside_and_queenside(self):
        for side, fen_side in (("e1g1", "w"), ("e1c1", "w"), ("e8g8", "b"), ("e8c8", "b")):
            fen = self.BOTH.replace(" w ", f" {fen_side} ")
            pos, _ = self.check(fen, [side], expect_applied=1)
            rook_sq = {"e1g1": 5, "e1c1": 3, "e8g8": 61, "e8c8": 59}[side]
            self.assertEqual(pos.board[rook_sq].upper(), "R")

    def test_blocked(self):
        self.check("r3k2r/8/8/8/8/8/8/R2QK1NR w KQkq - 0 1", ["e1g1"], expect_applied=0)
        self.check("r3k2r/8/8/8/8/8/8/R2QK1NR w KQkq - 0 1", ["e1c1"], expect_applied=0)
        self.check("r3k2r/8/8/8/8/8/8/RN2K2R w KQkq - 0 1", ["e1c1"], expect_applied=0)
        self.check("r3k2r/8/8/8/8/8/8/RN2K2R w KQkq - 0 1", ["e1g1"], expect_applied=1)

    def test_in_check(self):
        fen = "r3k2r/8/8/8/4r3/8/8/R3K2R w KQkq - 0 1"
        self.check(fen, ["e1g1"], expect_applied=0)
        self.check(fen, ["e1c1"], expect_applied=0)

    def test_through_or_into_attacked_square(self):
        self.check("r3kr2/8/8/8/8/8/8/R3K2R w KQq - 0 1", ["e1g1"], expect_applied=0)
        self.check("r3k1r1/8/8/8/8/8/8/R3K2R w KQq - 0 1", ["e1g1"], expect_applied=0)
        self.check("r2rk3/8/8/8/8/8/8/R3K2R w KQ - 0 1", ["e1c1"], expect_applied=0)
        self.check("2r1k3/8/8/8/8/8/8/R3K2R w KQ - 0 1", ["e1c1"], expect_applied=0)
        self.check("1r2k3/8/8/8/8/8/8/R3K2R w KQ - 0 1", ["e1c1"], expect_applied=1)

    def test_rights(self):
        self.check("r3k2r/8/8/8/8/8/8/R3K2R w - - 0 1", ["e1g1"], expect_applied=0)
        self.check("r3k2r/8/8/8/8/8/8/R3K2R w Qkq - 0 1", ["e1g1"], expect_applied=0)
        self.check(self.BOTH, ["h1h2", "a8a7", "h2h1", "a7a8", "e1g1"], expect_applied=4)
        self.check("r3k2r/8/8/8/8/8/6b1/R3K2R b KQkq - 0 1", ["g2h1", "e1g1"],
                   expect_applied=1)
        self.check("r3k2r/8/8/8/8/8/6b1/R3K2R b KQkq - 0 1", ["g2h1", "e1c1"],
                   expect_applied=2)
        self.check("r3k2r/8/8/8/8/8/6b1/R3K2R b KQkq - 0 1", ["g2h1", "a1b1", "e8g8"],
                   expect_applied=3)
        self.check("r3k3/8/8/8/8/8/8/4K2R b KQkq - 0 1", ["e8g8"], expect_applied=0)


class TestEnPassant(ChessCase):
    def test_normal_capture(self):
        pos, _ = self.check("rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3",
                            ["e5d6"], expect_applied=1)
        self.assertIsNone(pos.board[35], "captured pawn on d5 must be removed")
        self.check(None, ["e2e4", "a7a6", "e4e5", "d7d5", "e5d6"], expect_applied=5)

    def test_only_available_right_after_double_push(self):
        self.check(None, ["e2e4", "a7a6", "e4e5", "d7d5", "a2a3", "a6a5", "e5d6"],
                   expect_applied=6)

    def test_horizontal_pin(self):
        fen = "8/8/8/KPp4r/8/8/8/7k w - c6 0 1"
        self.check(fen, ["b5c6"], expect_applied=0)
        self.check("8/8/8/KPp5/8/8/8/7k w - c6 0 1", ["b5c6"], expect_applied=1)
        self.check("8/8/8/8/Q2pP2k/8/8/K7 b - e3 0 1", ["d4e3"], expect_applied=0)

    def test_ep_is_only_legal_move(self):
        for fen in ("8/3Q1R1K/8/4k3/3Pp3/8/8/3B4 b - d3 0 1",
                    "8/3Q4/8/4k1K1/3Pp3/8/8/RN6 b - d3 0 1"):
            pos, move = self.check(fen)
            self.assertEqual(pos.legal_moves(), ["e4d3"])
            self.assertEqual(move, "e4d3")


class TestPromotion(ChessCase):
    def test_forced_promotion(self):
        for fen in ("2r5/P7/8/8/8/2k5/p7/Kb6 w - - 0 1",
                    "8/2P4K/3k1q2/3b4/1n6/8/8/8 w - - 0 1"):
            pos, move = self.check(fen)
            self.assertEqual(len(move), 5)
            self.assertIn(move[4], "qrbn")

    def test_all_four_pieces_and_capture_promotions(self):
        fen = "1r2k3/P7/8/8/8/8/8/4K3 w - - 0 1"
        pos, _ = self.check(fen)
        legal = pos.legal_moves()
        for m in ("a7a8q", "a7a8r", "a7a8b", "a7a8n", "a7b8q", "a7b8n"):
            self.assertIn(m, legal)
        for promo in "qrbn":
            pos, _ = self.check(fen, ["a7b8" + promo], expect_applied=1)
            self.assertEqual(pos.board[57], promo.upper())
        self.check("4k3/8/8/8/8/8/p7/4K3 b - - 0 1", ["a2a1n"], expect_applied=1)
        self.check(fen, ["a7a8"], expect_applied=0)


class TestChecksAndPins(ChessCase):
    def test_single_interposition(self):
        for fen, only in (("2r5/q7/8/5Q2/8/8/8/K1k5 w - - 0 1", "f5a5"),
                          ("8/8/4k3/8/1N6/8/q3r3/K7 w - - 0 1", "b4a2")):
            pos, move = self.check(fen)
            self.assertEqual(pos.legal_moves(), [only])
            self.assertEqual(move, only)

    def test_check_evasions(self):
        for fen in ("4k3/8/8/8/8/8/3q4/4K3 w - - 0 1",
                    "4k3/8/8/1b6/8/8/8/R3K3 w - - 0 1",
                    "4k3/8/8/8/8/5n2/8/4K2R w K - 0 1",
                    "4k3/4r3/8/8/8/8/3P1P2/3RKR2 w - - 0 1",
                    "4k3/8/8/8/8/8/4r3/4K3 w - - 0 1"):
            with self.subTest(fen=fen):
                self.check(fen)

    def test_absolute_pins(self):
        pos, move = self.check("k7/8/8/8/4K3/8/4N3/4r3 w - - 0 1")
        self.assertFalse(move.startswith("e2"))
        pos, _ = self.check("k7/8/8/8/8/2q5/3B4/4K3 w - - 0 1")
        self.assertEqual(sorted(m for m in pos.legal_moves() if m.startswith("d2")),
                         ["d2c3"])
        self.check("k7/8/8/8/8/5b2/4P3/3K4 w - - 0 1")
        self.check("k7/8/8/8/4r3/8/4K3/8 w - - 0 1")


class TestGameEnd(ChessCase):
    def test_checkmate(self):
        self.check(None, ["f2f3", "e7e5", "g2g4", "d8h4"], expect_applied=4)
        for fen in ("R5k1/5ppp/8/8/8/8/8/6K1 b - - 0 1",
                    "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3"):
            pos, move = self.check(fen)
            self.assertTrue(pos.in_check())
            self.assertEqual(move, "0000")

    def test_stalemate(self):
        for fen in ("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1",
                    "k7/8/1Q6/8/8/8/8/7K b - - 0 1",
                    "8/8/8/8/8/5k2/5p2/5K2 w - - 0 1"):
            pos, move = self.check(fen)
            self.assertFalse(pos.in_check())
            self.assertEqual(move, "0000")


class TestSelfPlay(unittest.TestCase):
    def test_self_play_consistency(self):
        engines = [Engine(b) for b in BINARIES]
        try:
            for fen in (None, "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"):
                pos, moves = Position(fen or START_FEN), []
                for _ in range(120):
                    replies = [e.bestmove(fen, moves) for e in engines]
                    self.assertEqual(replies[0], replies[1], "raw/packed disagree")
                    legal = pos.legal_moves()
                    if not legal:
                        self.assertEqual(replies[0], "0000")
                        break
                    self.assertIn(replies[0], legal, f"ply {len(moves)}: {moves}")
                    moves.append(replies[0])
                    pos = pos.play(replies[0])
                self.assertGreaterEqual(len(moves), 30, f"game ended early: {moves}")
        finally:
            for e in engines:
                self.assertEqual(e.close(), 0)


def mates_in(pos, n):
    for m in pos.legal_moves():
        after = pos.play(m)
        replies = after.legal_moves()
        if not replies:
            if after.in_check():
                return True
            continue
        if n > 1 and all(mates_in(after.play(r), n - 1) for r in replies):
            return True
    return False


def is_mating_move(pos, move, n):
    after = pos.play(move)
    replies = after.legal_moves()
    if not replies:
        return after.in_check()
    return n > 1 and all(mates_in(after.play(r), n - 1) for r in replies)


class TestSearch(unittest.TestCase):
    MIDGAME = "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10"

    def timed_go(self, engine, go, fen=None, moves=()):
        engine.send(position_cmd(fen, moves))
        t0 = time.monotonic()
        engine.send(go)
        move = engine.read_until("bestmove ")[-1].split()[1]
        return move, time.monotonic() - t0

    def test_time_controls_are_respected(self):
        cases = [("go movetime 50", 0.5), ("go wtime 500 btime 500", 0.5),
                 ("go wtime 500 btime 500 winc 0 binc 0 movestogo 10", 0.5)]
        for b in BINARIES:
            e = Engine(b)
            try:
                for fen, moves in ((None, ()), (self.MIDGAME, ()),
                                   (self.MIDGAME, ("e2e3",))):
                    legal = reference(fen, moves)[0].legal_moves()
                    for go, limit in cases:
                        with self.subTest(binary=b, go=go, fen=fen, moves=moves):
                            move, took = self.timed_go(e, go, fen, moves)
                            self.assertIn(move, legal)
                            self.assertLess(took, limit, f"{go} took {took:.3f} s")
            finally:
                self.assertEqual(e.close(), 0)

    def test_mate_at_quiescence_entry(self):
        for fen, mate in (("6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1", "d1d8"),
                          ("3r2k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1", "d8d1")):
            self.assertTrue(is_mating_move(Position(fen), mate, 1))
            for binary in BINARIES + [TUNE]:
                with self.subTest(binary=binary, fen=fen):
                    out, code = run(binary, f"position fen {fen}\ngo depth 1\nquit\n")
                    self.assertEqual(code, 0)
                    self.assertEqual(out.splitlines()[-1], "bestmove " + mate)

    def test_quiet_promotion_is_searched_at_quiescence(self):
        # The opponent can queen just beyond the horizon. Without quiet
        # promotions in quiescence the engine pushes its own g-pawn instead.
        cases = (("8/8/8/8/k7/8/p1K3P1/8 w - - 0 1", "c2b2"),
                 ("8/P1k3p1/8/K7/8/8/8/8 b - - 0 1", "c7b7"))
        for fen, expected in cases:
            for binary in BINARIES + [TUNE]:
                with self.subTest(binary=binary, fen=fen):
                    out, code = run(binary, f"position fen {fen}\ngo depth 1\nquit\n")
                    self.assertEqual(code, 0)
                    self.assertEqual(out.splitlines()[-1], "bestmove " + expected)

    def assert_game_move(self, number, depth, move):
        script = f"{game_position(number)}\ngo depth {depth}\nquit\n"
        for binary in BINARIES + [TUNE]:
            with self.subTest(binary=binary, number=number):
                out, code = run(binary, script, timeout=60)
                self.assertEqual(code, 0)
                self.assertEqual(out.splitlines()[-1], "bestmove " + move)

    def test_rook_stops_passers_on_move_52(self):
        # In rD4QPKPW, 52...e5 allowed 53.Bd5 and the c-pawn could queen.
        self.assert_game_move(52, 10, "d8c8")

    def test_game_tactical_position_rejects_bxh4(self):
        # 11...Bxh4 allows 12.g4! in rD4QPKPW. Ng3 attacks the rook first.
        self.assert_game_move(11, 15, "f5g3")

    def test_mate_in_one(self):
        for fen in ("r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4",
                    "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1",
                    "3r2k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1",
                    "k7/8/1K6/8/8/8/8/7R w - - 0 1"):
            pos = Position(fen)
            for b in BINARIES:
                with self.subTest(binary=b, fen=fen):
                    out, code = run(b, f"position fen {fen}\ngo movetime 300\nquit\n")
                    self.assertEqual(code, 0)
                    move = out.split()[1]
                    self.assertTrue(is_mating_move(pos, move, 1), f"{move} does not mate")
                    self.assertTrue(is_mating_move(pos, bestmove(b, fen), 1))

    def test_mate_in_two(self):
        for fen in ("kbK5/pp6/1P6/8/8/8/8/R7 w - - 0 1",
                    "8/1r5p/8/3N1kPP/5P2/4PK2/P1R5/8 w - - 0 1",
                    "6k1/pp4p1/2p5/2bp4/8/P5Pb/1P3rrP/2BRRN1K b - - 0 1",
                    "r2qkb1r/pp2nppp/3p4/2pNN1B1/2BnP3/3P4/PPP2PPP/R2bK2R w KQkq - 1 0"):
            pos = Position(fen)
            self.assertTrue(mates_in(pos, 2), f"test bug: {fen} is not mate in 2")
            for b in BINARIES:
                with self.subTest(binary=b, fen=fen):
                    out, code = run(b, f"position fen {fen}\ngo depth 5\nquit\n")
                    self.assertEqual(code, 0)
                    move = out.split()[1]
                    self.assertTrue(is_mating_move(pos, move, 2),
                                    f"{move} is not a forced mate in 2")

    def test_repetition_is_a_draw(self):
        fen = "7k/8/8/8/8/8/8/K2Q4 b - - 0 1"
        history = ["h8g8", "d1d2", "g8h8", "d2d1"]
        pos, applied = reference(fen, history)
        self.assertEqual(applied, 4)
        self.assertIn("h8g8", pos.legal_moves())
        for b in BINARIES + [TUNE]:
            for go in ("go", "go depth 6", "go movetime 100"):
                with self.subTest(binary=b, go=go):
                    out, code = run(b, f"{position_cmd(fen, history)}\n{go}\nquit\n")
                    self.assertEqual(code, 0)
                    self.assertEqual(out.split("bestmove ")[1].split()[0], "h8g8")
        out, _ = run(TUNE, f"position fen {fen}\ngo depth 6\nquit\n")
        score = int(re.findall(r"score cp (-?\d+)", out)[-1])
        self.assertLess(score, -500)
        out, _ = run(TUNE, f"{position_cmd(fen, history)}\ngo depth 6\nquit\n")
        self.assertEqual(int(re.findall(r"score cp (-?\d+)", out)[-1]), 0)

    def test_avoids_repetition_when_winning(self):
        fen = "7k/8/8/8/8/8/8/K2Q4 w - - 0 1"
        history = ["d1d2", "h8g8", "d2d1", "g8h8"]
        for b in BINARIES:
            with self.subTest(binary=b):
                self.assertNotEqual(bestmove(b, fen, history), "d1d2")


class TestTuneBuild(unittest.TestCase):

    def test_passer_support_and_safe_mobility_counts(self):
        # Kings on a1 and a8 keep the score multiplier at 1. Raising one
        # weight in both phases then gives exactly 8 cp per occurrence.
        cases = [
            # The defending king is three moves closer to the next square.
            (9, "k7/8/3P4/8/8/8/8/K7 w - - 0 1", -3),
            (9, "k7/8/8/8/8/3p4/8/K7 b - - 0 1", -3),
            (9, "k7/8/8/8/8/3P4/8/K7 w - - 0 1", 0),  # too early
            (10, "k7/8/8/2PP4/8/8/8/K7 w - - 0 1", 2),  # neighbours
            (13, "k7/8/8/3P4/2P5/8/8/K7 w - - 0 1", 0),  # no neighbour
            # Pawns ahead on the file: 2 and 1 for White, 2 for Black.
            (30, "k7/8/3p4/8/3P4/3P4/8/K7 w - - 0 1", 1),
            (34, "k7/3p4/8/3P4/8/8/3R4/K7 w - - 0 1", 2),  # both colours count
            (36, "k7/8/8/3P4/2P5/8/8/K7 w - - 0 1", 1),  # defended by a pawn
            (38, "k7/8/2p1p3/3n4/8/8/8/K7 w - - 0 1", -1),  # once, not twice
            # A pawn on d7 takes c6 and e6 out of the knight's eight squares.
            (14, "k7/8/8/8/3N4/8/8/K7 w - - 0 1", 4),
            (14, "k7/3p4/8/8/3N4/8/8/K7 w - - 0 1", 3),
        ]
        for index, fen, expected in cases:
            with self.subTest(index=index, fen=fen):
                script = position_cmd(fen) + "\n"
                for value in (0, 1):
                    for offset in (0, 282):
                        script += f"setoption name Eval_{index + offset} value {value}\n"
                    script += "eval\n"
                out, code = run(TUNE, script + "quit\n")
                self.assertEqual(code, 0)
                before, after = map(int, out.splitlines())
                self.assertEqual(after - before, 8 * expected)

    def test_debug_and_tune_evaluation_match(self):
        fens = [fen for fen, _ in PERFT]
        fens += [
            "8/8/8/8/k7/8/p1K5/8 w - - 0 1",
            "8/P1k5/8/K7/8/8/8/8 b - - 0 1",
            "3r4/8/2BPpkp1/p1P2p1p/P2p1P2/8/4K1P1/8 b - - 0 52",
            # Connected passers with kings at different distances.
            "k7/8/2PPP3/3K4/8/8/8/8 w - - 0 1",
            "8/8/8/8/6k1/6pp/8/K7 b - - 0 1",
            # Rook and knight mobility near enemy pawn attacks on edge files.
            "4k3/8/1p4p1/8/R2N3R/8/8/4K3 w - - 0 1",
            "4k3/8/8/r2n3r/8/1P4P1/8/4K3 b - - 0 1",
        ]
        script = "".join(f"position fen {fen}\neval\n" for fen in fens)
        script += "quit\n"
        debug, code = run(DEBUG, script)
        self.assertEqual(code, 0)
        tune, code = run(TUNE, script)
        self.assertEqual(code, 0)
        self.assertEqual(len(debug.splitlines()), len(fens))
        self.assertEqual(len(tune.splitlines()), len(fens))
        for fen, asm, c in zip(fens, debug.splitlines(), tune.splitlines()):
            self.assertEqual(int(asm), int(c), fen)

    def test_uci_lists_spin_options(self):
        out, code = run(TUNE, "uci\nquit\n")
        self.assertEqual(code, 0)
        lines = out.splitlines()
        self.assertEqual(lines[:2], ["id name t1n1", "id author t1n1"])
        self.assertEqual(lines[-1], "uciok")
        opts = {}
        for line in lines[2:-1]:
            m = re.fullmatch(r"option name (\w+) type spin default (-?\d+) "
                             r"min (-?\d+) max (-?\d+)", line)
            self.assertIsNotNone(m, line)
            name, d, lo, hi = m.group(1), *map(int, m.groups()[1:])
            self.assertLessEqual(lo, d)
            self.assertLessEqual(d, hi)
            opts[name] = d
        for name in ("RFP_DEPTH", "RFP_MARGIN", "LMR_DIV", "NMP_MIN", "BARE_DEPTH",
                     "TM_OVERHEAD", "TM_SOFT_DIV", "TM_INC_PCT", "TM_HARD_DIV"):
            self.assertIn(name, opts)

    def test_eval_and_setoption(self):
        black = START_FEN.replace(" w ", " b ")
        script = ("eval\nposition fen " + black + "\neval\n"
                  "setoption name Eval_6 value 0\nsetoption name Eval_288 value 0\n"
                  "eval\nposition fen 4k3/8/8/8/8/8/8/3QK3 w - - 0 1\neval\n"
                  "position fen 4k3/8/8/8/8/8/8/3QK3 b - - 0 1\neval\nquit\n")
        out, code = run(TUNE, script)
        self.assertEqual(code, 0)
        vals = [int(v) for v in out.split()]
        self.assertEqual(len(vals), 5, out)
        self.assertGreater(vals[0], 0)
        self.assertEqual(vals[0], vals[1])
        self.assertEqual(vals[2], 0)
        self.assertGreater(vals[3], 500)
        self.assertEqual(vals[3], -vals[4])

    def test_setoption_changes_search(self):
        out, _ = run(TUNE, "setoption name BARE_DEPTH value 2\ngo\nquit\n")
        depths = [int(d) for d in re.findall(r"info depth (\d+)", out)]
        self.assertEqual(depths, [1, 2])
        out, code = run(TUNE, "setoption name Nope value 3\nsetoption name Eval_999 "
                              "value 1\nisready\nquit\n")
        self.assertEqual((out, code), ("readyok\n", 0))

    def test_info_lines(self):
        out, code = run(TUNE, "go depth 4\nquit\n")
        self.assertEqual(code, 0)
        lines = out.splitlines()
        self.assertTrue(lines[-1].startswith("bestmove "))
        legal = Position().legal_moves()
        for d, line in enumerate(lines[:-1], start=1):
            m = re.fullmatch(r"info depth (\d+) score cp (-?\d+) nodes (\d+) "
                             r"time (\d+) pv (\S+)", line)
            self.assertIsNotNone(m, line)
            self.assertEqual(int(m.group(1)), d)
            self.assertIn(m.group(5), legal)
        self.assertEqual(len(lines), 5)
        self.assertEqual(lines[-2].split()[-1], lines[-1].split()[1])

    def test_bench(self):
        outs = []
        for script in ("bench\nquit\n", "bench 3\nquit\n", "bench\nquit\n"):
            out, code = run(TUNE, script, timeout=60)
            self.assertEqual(code, 0)
            m = re.fullmatch(r"(\d+) nodes\n", out)
            self.assertIsNotNone(m, out)
            outs.append(int(m.group(1)))
        self.assertGreater(outs[0], outs[1])
        self.assertEqual(outs[0], outs[2])

    def test_agrees_with_shipped_build(self):
        rng = random.Random(11)
        for fen in [None] + [p[0] for p in PERFT[1:]]:
            pos, moves = Position(fen or START_FEN), []
            for _ in range(rng.randrange(0, 12)):
                legal = pos.legal_moves()
                if not legal:
                    break
                moves.append(rng.choice(legal))
                pos = pos.play(moves[-1])
            with self.subTest(fen=fen, moves=moves):
                out, _ = run(TUNE, f"{position_cmd(fen, moves)}\ngo\nquit\n")
                self.assertEqual(out.split("bestmove ")[1].split()[0],
                                 bestmove(RAW, fen, moves))


class TestShippedFromStart(unittest.TestCase):
    """The shipped binaries only know `position startpos`."""

    def test_fen_means_startpos(self):
        for b in BINARIES:
            with self.subTest(binary=b):
                self.assertEqual(bestmove(b, "7k/8/8/8/8/8/8/K7 w - - 0 1"), bestmove(b))

    def test_replay_stops_at_an_illegal_move(self):
        # The bishop on b5 pins the knight on c6 to the king.
        pinned = ["e2e4", "d7d6", "f1b5", "b8c6", "a2a3", "c6e5"]
        lines = [(["e2e4", "e2e4"], 1), (["e2e5"], 0), (["e2e4", "e7e5", "e1g1"], 2),
                 (["e2e4", "f7f6", "d1h5", "a7a6"], 3), (pinned, 5)]
        for moves, legal in lines:
            self.assertEqual(reference(None, moves)[1], legal, moves)
            for b in BINARIES:
                with self.subTest(binary=b, moves=moves):
                    self.assertEqual(bestmove(b, None, moves), bestmove(b, None, moves[:legal]))

    def test_replays_every_kind_of_move(self):
        lines = [
            "e2e4 e7e5 g1f3 g8f6 f1c4 f8c5 e1g1 e8g8",
            "d2d4 d7d5 b1c3 b8c6 c1f4 c8f5 d1d2 d8d7 e1c1 e8c8",
            "e2e4 a7a6 e4e5 d7d5 e5d6 a6a5 d6c7 a5a4 c7b8q",
            "e2e4 a7a6 e4e5 d7d5 e5d6 a6a5 d6c7 a5a4 c7d8n",
            "a2a3 h7h5 a3a4 h5h4 g2g4 h4g3 a4a5 g3h2 a5a6 h2g1r",
        ]
        for line in lines:
            moves = line.split()
            pos, applied = reference(None, moves)
            self.assertEqual(applied, len(moves), line)
            for b in BINARIES:
                with self.subTest(binary=b, line=line):
                    move = bestmove(b, None, moves)
                    self.assertIn(move, pos.legal_moves())
                    self.assertEqual(move, bestmove(TUNE, None, moves))

    def test_search_agrees_with_tune_build(self):
        # One process each, so the tables carry over between searches too.
        rng = random.Random(19)
        script = "ucinewgame\n"
        for _ in range(40):
            pos, moves = Position(), []
            for _ in range(rng.randrange(2, 90)):
                legal = pos.legal_moves()
                if not legal:
                    break
                moves.append(rng.choice(legal))
                pos = pos.play(moves[-1])
            script += f"{position_cmd(None, moves)}\ngo depth 7\n"
        outs = []
        for b in BINARIES + [TUNE]:
            out, code = run(b, script + "quit\n", timeout=60)
            self.assertEqual(code, 0)
            outs.append([l for l in out.splitlines() if l.startswith("bestmove ")])
        self.assertEqual(len(outs[0]), 40)
        self.assertEqual(outs[0], outs[1])
        self.assertEqual(outs[0], outs[2])


HOST_MAIN = r"""
#include <stdio.h>
#include "engine.h"
#include "eval.h"

static int count(Position *p, Move m, void *ctx) { (void)p; (void)m; ++*(int *)ctx; return 0; }

int main(void)
{
    Position pos;
    int n = 0, score = 0;
    char buf[8];
    pos_set_fen(&pos, "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1");
    gen_legal(&pos, count, &n);
    printf("legal %d\n", n);
    printf("eval %d %d\n", evaluate(&pos), qsearch_eval(&pos));
    printf("params %d %d %d\n", g_par[0], (int)g_eval_w[0], EVAL_NUM_PARAMS);
    engine_new_game();
    engine_clear_rep();
    engine_push_rep(&pos);
    SearchLimits lim = {0};
    lim.depth = 4;
    Move m = engine_search(&pos, &lim, &score);
    move_to_uci(m, buf);
    printf("search %s", buf);
    Move e = {0};
    e.from = 0x14; e.to = 0x34;   /* e2e4: illegal here (e4 is occupied) */
    printf("make %d", make_move(&pos, e));
    printf(" %d\n", make_move(&pos, m));
    pos_set_fen(&pos, "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1");
    printf("choose %d\n", make_move(&pos, engine_choose_move(&pos)));
    /* In check with only one quiet king move. Quiescence must search it. */
    engine_new_game();
    pos_set_fen(&pos, "3R2k1/5pp1/8/8/8/8/5PPP/6K1 b - - 0 1");
    int forced = qsearch_eval(&pos);
    pos_set_fen(&pos, "3R4/5ppk/8/8/8/8/5PPP/6K1 w - - 1 2");
    printf("evasion %d %d\n", forced, -qsearch_eval(&pos));
    return 0;
}
"""


class TestHostBuild(unittest.TestCase):

    def test_host_compilation(self):
        cc = shutil.which("gcc") or shutil.which("cc")
        if not cc:
            self.skipTest("no host C compiler")
        src = os.path.join(ROOT, "src")
        with tempfile.TemporaryDirectory() as tmp:
            main_c = os.path.join(tmp, "main.c")
            exe = os.path.join(tmp, "host")
            with open(main_c, "w") as f:
                f.write(HOST_MAIN)
            cmd = [cc, "-O3", "-march=native", "-no-pie", "-Wall", "-Wextra",
                   "-DT1N1_HOST", "-DT1N1_TUNE", "-I" + src,
                   os.path.join(src, "chess.c"), os.path.join(src, "engine.c"),
                   os.path.join(src, "movegen.S"), main_c, "-o", exe]
            res = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)
            out = subprocess.run([exe], capture_output=True, text=True,
                                 timeout=TIMEOUT).stdout
        lines = out.splitlines()
        self.assertEqual(lines[0], "legal 48")
        ev, qs = map(int, lines[1].split()[1:])
        self.assertGreaterEqual(qs, ev)
        p0, w0, nw = map(int, lines[2].split()[1:])
        self.assertGreater(p0, 0)
        self.assertGreater(w0, 0)
        self.assertEqual(nw, 564)
        move = lines[3].split()[1]
        kiwipete = PERFT[1][0]
        self.assertIn(move, Position(kiwipete).legal_moves())
        self.assertEqual(lines[4], "make 0 1")
        self.assertEqual(lines[5], "choose 1")
        forced, reply = map(int, lines[6].split()[1:])
        self.assertEqual(forced, reply)
        out, _ = run(RAW, f"position fen {kiwipete}\ngo depth 4\nquit\n")
        self.assertEqual(out.split()[1], move)


if __name__ == "__main__":
    for path in BINARIES + [DEBUG, TUNE]:
        if not os.path.exists(path):
            sys.exit(f"{path} missing - run `make all build/t1n1-debug build/t1n1-tune` first")
    unittest.main(verbosity=2)
