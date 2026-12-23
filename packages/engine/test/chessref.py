START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

KNIGHT = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
KING = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
ROOK = [(1, 0), (-1, 0), (0, 1), (0, -1)]
BISHOP = [(1, 1), (1, -1), (-1, 1), (-1, -1)]


def sq_name(sq):
    return "abcdefgh"[sq % 8] + str(sq // 8 + 1)


def sq_index(name):
    return (int(name[1]) - 1) * 8 + "abcdefgh".index(name[0])


def is_white(p):
    return p.isupper()


class Position:
    def __init__(self, fen=START_FEN):
        parts = fen.split()
        self.board = [None] * 64
        rank, file = 7, 0
        for ch in parts[0]:
            if ch == "/":
                rank, file = rank - 1, 0
            elif ch.isdigit():
                file += int(ch)
            else:
                self.board[rank * 8 + file] = ch
                file += 1
        self.white = parts[1] == "w"
        self.castling = "" if parts[2] == "-" else parts[2]
        self.ep = None if parts[3] == "-" else sq_index(parts[3])
        self._fix_castling()

    def copy(self):
        p = Position.__new__(Position)
        p.board = list(self.board)
        p.white = self.white
        p.castling = self.castling
        p.ep = self.ep
        return p

    def _fix_castling(self):
        need = {"K": (4, "K", 7, "R"), "Q": (4, "K", 0, "R"),
                "k": (60, "k", 63, "r"), "q": (60, "k", 56, "r")}
        self.castling = "".join(
            c for c in self.castling
            if c in need and self.board[need[c][0]] == need[c][1]
            and self.board[need[c][2]] == need[c][3])


    def attacked(self, sq, by_white):
        f, r = sq % 8, sq // 8

        def piece_at(ff, rr):
            if 0 <= ff < 8 and 0 <= rr < 8:
                return self.board[rr * 8 + ff]
            return None

        own = (lambda p: p is not None and p.isupper()) if by_white else \
              (lambda p: p is not None and p.islower())
        pawn_rank = r - 1 if by_white else r + 1
        for df in (-1, 1):
            p = piece_at(f + df, pawn_rank)
            if own(p) and p.upper() == "P":
                return True
        for df, dr in KNIGHT:
            p = piece_at(f + df, r + dr)
            if own(p) and p.upper() == "N":
                return True
        for df, dr in KING:
            p = piece_at(f + df, r + dr)
            if own(p) and p.upper() == "K":
                return True
        for dirs, kinds in ((ROOK, "RQ"), (BISHOP, "BQ")):
            for df, dr in dirs:
                ff, rr = f + df, r + dr
                while 0 <= ff < 8 and 0 <= rr < 8:
                    p = self.board[rr * 8 + ff]
                    if p is not None:
                        if own(p) and p.upper() in kinds:
                            return True
                        break
                    ff, rr = ff + df, rr + dr
        return False

    def king_square(self, white):
        k = "K" if white else "k"
        return self.board.index(k) if k in self.board else None

    def in_check(self, white=None):
        white = self.white if white is None else white
        k = self.king_square(white)
        return k is not None and self.attacked(k, not white)


    def pseudo_moves(self):
        moves = []
        us_white = self.white
        mine = (lambda p: p is not None and p.isupper() == us_white)
        theirs = (lambda p: p is not None and p.isupper() != us_white)
        for sq, p in enumerate(self.board):
            if not mine(p):
                continue
            f, r = sq % 8, sq // 8
            kind = p.upper()
            if kind == "P":
                d = 1 if us_white else -1
                start, last = (1, 7) if us_white else (6, 0)
                targets = []
                if 0 <= r + d < 8 and self.board[(r + d) * 8 + f] is None:
                    targets.append((r + d) * 8 + f)
                    if r == start and self.board[(r + 2 * d) * 8 + f] is None:
                        targets.append((r + 2 * d) * 8 + f)
                for df in (-1, 1):
                    ff, rr = f + df, r + d
                    if 0 <= ff < 8 and 0 <= rr < 8:
                        t = rr * 8 + ff
                        if theirs(self.board[t]) or t == self.ep:
                            targets.append(t)
                for t in targets:
                    if t // 8 == last:
                        moves += [sq_name(sq) + sq_name(t) + pr for pr in "qrbn"]
                    else:
                        moves.append(sq_name(sq) + sq_name(t))
            elif kind in "NK":
                for df, dr in (KNIGHT if kind == "N" else KING):
                    ff, rr = f + df, r + dr
                    if 0 <= ff < 8 and 0 <= rr < 8 and not mine(self.board[rr * 8 + ff]):
                        moves.append(sq_name(sq) + sq_name(rr * 8 + ff))
            else:
                dirs = {"B": BISHOP, "R": ROOK, "Q": ROOK + BISHOP}[kind]
                for df, dr in dirs:
                    ff, rr = f + df, r + dr
                    while 0 <= ff < 8 and 0 <= rr < 8:
                        t = rr * 8 + ff
                        if mine(self.board[t]):
                            break
                        moves.append(sq_name(sq) + sq_name(t))
                        if self.board[t] is not None:
                            break
                        ff, rr = ff + df, rr + dr
        home = 0 if us_white else 56
        rights = self.castling if us_white else self.castling.swapcase()
        if not self.in_check():
            them_white = not us_white
            if "K" in rights and all(self.board[home + i] is None for i in (5, 6)) \
                    and not self.attacked(home + 5, them_white):
                moves.append(sq_name(home + 4) + sq_name(home + 6))
            if "Q" in rights and all(self.board[home + i] is None for i in (1, 2, 3)) \
                    and not self.attacked(home + 3, them_white):
                moves.append(sq_name(home + 4) + sq_name(home + 2))
        return moves

    def play(self, uci):
        p = self.copy()
        fr, to = sq_index(uci[:2]), sq_index(uci[2:4])
        piece = p.board[fr]
        kind = piece.upper()
        if kind == "P" and to == self.ep:
            p.board[to - 8 if self.white else to + 8] = None
        if kind == "K" and abs(to - fr) == 2:
            rook_from, rook_to = (fr + 3, fr + 1) if to > fr else (fr - 4, fr - 1)
            p.board[rook_to], p.board[rook_from] = p.board[rook_from], None
        p.board[to] = piece
        p.board[fr] = None
        if len(uci) == 5:
            p.board[to] = uci[4].upper() if self.white else uci[4]
        p.ep = (fr + to) // 2 if kind == "P" and abs(to - fr) == 16 else None
        p.white = not self.white
        p._fix_castling()
        return p

    def legal_moves(self):
        return [m for m in self.pseudo_moves()
                if not self.play(m).in_check(self.white)]

    def perft(self, depth):
        if depth == 0:
            return 1
        moves = self.legal_moves()
        if depth == 1:
            return len(moves)
        return sum(self.play(m).perft(depth - 1) for m in moves)
