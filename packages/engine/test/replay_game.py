"""Replay Black's critical decisions from https://lichess.org/game/rD4QPKPW."""

import argparse
from pathlib import Path
import subprocess


TUNE = Path(__file__).resolve().parents[1] / "build" / "t1n1-tune"
MOVES = """
e2e4 b8c6 d2d4 d7d5 e4e5 e7e6 f2f4 f8e7 g1f3 g8h6
c2c3 e8g8 f1d3 b7b6 f3g5 h6f5 h2h4 h7h6 g5f3 a7a5
e1g1 e7h4 f3h4 d8h4 b1a3 c8a6 a3b5 a6b5 d3b5 c6e7
d1f3 f5g3 f1e1 e7f5 b5c6 a8c8 c1e3 f8d8 a1d1 h4h1
g1f2 h1h2 e3d2 g3e4 e1e4 f5h4 f3g4 d5e4 c6e4 c7c5
d2e3 g7g6 d4d5 h4f5 d5d6 d8d7 e3d2 h6h5 g4f3 h2h4
f2g1 h4g4 g1f2 g8g7 b2b3 g4f3 f2f3 b6b5 a2a4 b5a4
b3a4 f7f6 d2e1 g7f7 c3c4 f5d4 f3e3 f6f5 e4d3 d4c6
d1b1 c6b4 e1h4 c8e8 d3e2 e8a8 e2f3 a8b8 e3d2 b8e8
h4f6 d7d6 e5d6 f7f6 b1d1 e8d8 d2e2 b4c2 f3c6 c2d4
d1d4 c5d4 c4c5 e6e5 e2d3 h5h4 c6b5 h4h3
""".split()
CRITICAL = (11, 22, 23, 26, 34, 45, 49, 52, 53, 54)


def position(number):
    # Repetition history can change the search even when the FEN is identical.
    return "position startpos moves " + " ".join(MOVES[:2 * number - 1])


def replay(binary, number, nodes):
    # Start each comparison with a fresh table. For 45...Re8 reproduce the
    # previous rook manoeuvre's cached entries with a fixed warm-up search.
    warmup = position(44) + "\ngo depth 11\n" if number == 45 else ""
    script = f"{warmup}{position(number)}\ngo nodes {nodes}\nquit\n"
    out = subprocess.check_output([binary], input=script, text=True)
    return out.split("bestmove ")[-1].strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tune", type=Path, default=TUNE, help="path to t1n1-tune")
    parser.add_argument("--nodes", type=int, default=8_000_000)
    parser.add_argument("moves", nargs="*", type=int, metavar="MOVE",
                        help="Black move numbers, defaulting to the critical positions")
    args = parser.parse_args()
    if not 0 < args.nodes < 2**32:
        parser.error("--nodes must be between 1 and 4294967295")
    if any(not 1 <= n <= len(MOVES) // 2 for n in args.moves):
        parser.error("supply move numbers from 1 through 54")
    if not args.tune.is_file():
        parser.error("build the tuning binary with make tune-build")
    binary = args.tune.resolve()
    uci = subprocess.check_output([binary], input="uci\nquit\n", text=True)
    if "option name RFP_DEPTH " not in uci:
        parser.error("fixed node budgets require t1n1-tune")
    print(f"Black  Played  Selected at {args.nodes:,} nodes")
    for number in args.moves or CRITICAL:
        move = replay(binary, number, args.nodes)
        print(f"{number:5}  {MOVES[2 * number - 1]:6}  {move}", flush=True)


if __name__ == "__main__":
    main()
