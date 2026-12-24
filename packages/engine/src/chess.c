#include "chess.h"

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
__attribute__((used, aligned(1))) const char START_FEN[] =
    "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq";
#endif

/* index + 8 = piece code */
__attribute__((used, aligned(1))) const char PIECE_CHARS[] = ".P.KNBRQ..pknbrq";

#if defined(T1N1_TUNE) || defined(T1N1_HOST)
__attribute__((noinline)) const char *skip_spaces(const char *s)
{
    while (*s == ' ')
        s++;
    return s;
}

const char *next_word(const char *s)
{
    while (*s > ' ')
        s++;
    return skip_spaces(s);
}
#endif

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
const char *pos_set_fen(Position *pos, const char *s)
{
    int sq = 0x70;

    memset(pos, 0, sizeof *pos);

    for (s = skip_spaces(s); *s > ' '; s++) {
        if (*s == '/')
            sq -= 0x18; /* sq is 8 past file a after a full rank */
        else if (*s >= '1' && *s <= '8')
            sq += *s - '0';
        else
            for (int i = 1; i < 16; i++)
                if (PIECE_CHARS[i] == *s && !(sq & ~0x77))
                    pos->board[sq++] = (u8)(i + 8);
    }

    s = skip_spaces(s);
    pos->side = *s == 'b' ? BLACK : WHITE;

    /* ASCII bits: 32 = lowercase (black), 2 = K/k (h-file rook) */
    for (s = next_word(s); *s > ' '; s++) {
        if (*s > '-') {
            u8 *b = pos->board + (*s & 32 ? 0x70 : 0);
            u8 *rook = b + (*s & 2 ? 7 : 0);
            if ((b[4] & 7) == KING && (*rook & 7) == ROOK) {
                b[4] |= UNMOVED;
                *rook |= UNMOVED;
            }
        }
    }

    s = skip_spaces(s);
    pos->ep = *s > '-' ? (u8)((s[1] - '1') * 16 + s[0] - 'a') : NO_SQUARE;

    s = next_word(s);
    while (*s >= '0' && *s <= '9')
        s = next_word(s);
    return s;
}

void pos_startpos(Position *pos)
{
    pos_set_fen(pos, START_FEN);
}
#endif

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
int match_uci_cb(Position *pos, Move m, void *ctx)
{
    (void)pos;
    const char *s = ctx;
    char buf[8];
    int j = 0;

    move_to_uci(m, buf);
    while (s[j] == buf[j])
        j++;
    return buf[j] == '\n' && s[j] <= ' ' ? 2 : 0;
}

int pos_play_uci(Position *pos, const char *s)
{
    return gen_legal(pos, match_uci_cb, (void *)s);
}

static int match_move_cb(Position *pos, Move m, void *ctx)
{
    (void)pos;
    union { Move m; u32 u; } a = { m }, b = { *(Move *)ctx };
    return (a.u ^ b.u) & 0xFFFFFF ? 0 : 2;
}

int make_move(Position *pos, Move m)
{
    return gen_legal(pos, match_move_cb, &m);
}
#endif

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
/* cb returns 0 = undo, continue; 1 = undo, stop; 2 = keep, stop. */
int gen_legal(Position *pos, MoveCb cb, void *ctx)
{
    Child list[256], *end = gen_moves(pos, list, 0);
    Position old = *pos;
    int r = 0;

    for (Child *c = list; c < end && !r; c++) {
        if (attacked(&c->p))
            continue;
        *pos = c->p;
        r = cb(pos, c->m, ctx);
        if (r != 2)
            *pos = old;
    }
    return r != 0;
}
#endif
