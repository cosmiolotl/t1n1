#ifndef T1N1_EVAL_H
#define T1N1_EVAL_H

#include "chess.h"
#ifdef T1N1_PARAMS
#include T1N1_PARAMS
#else
#include "params.h"
#endif

#ifndef EVAL_STEP
#define EVAL_STEP 8
#endif

#define EVAL_I_MAT(t)      (t)
#define EVAL_I_TEMPO       6
#define EVAL_I_BPAIR       7
#define EVAL_I_KSH1        8
#define EVAL_I_PASS_KING   9
#define EVAL_I_PASS_CHAIN  10
#define EVAL_I_PATK        11
#define EVAL_I_THREAT      12
#define EVAL_I_PPROT       13
#define EVAL_I_MOB         14
#define EVAL_I_PASS        18
#define EVAL_I_PASS_FREE   24
#define EVAL_HALF_PARAMS   270
#define EVAL_NUM_PARAMS    (2 * EVAL_HALF_PARAMS)

static inline unsigned eval_square(unsigned t, unsigned rank, int file)
{
    return t < 2 ? 22 + t * 56 + rank * 8 + file
                 : 78 + t * 32 + rank * 4 + (file ^ (-(file >> 2) & 7));
}

#define EVAL_INIT                                                        \
    EVAL_MAT_MG, EVAL_EXTRA_MG, EVAL_POS_MG, EVAL_MOB_MG,                \
    EVAL_PASS_MG, EVAL_PASS_FREE_MG,                                     \
    EVAL_P_MG, EVAL_K_MG, EVAL_N_MG, EVAL_B_MG, EVAL_R_MG, EVAL_Q_MG,    \
    EVAL_MAT_EG, EVAL_EXTRA_EG, EVAL_POS_EG, EVAL_MOB_EG,                \
    EVAL_PASS_EG, EVAL_PASS_FREE_EG,                                     \
    EVAL_P_EG, EVAL_K_EG, EVAL_N_EG, EVAL_B_EG, EVAL_R_EG, EVAL_Q_EG

#ifdef T1N1_TUNE
extern s8 g_eval_w[EVAL_NUM_PARAMS];
#elif defined(T1N1_EVAL_ASM)
extern const s8 g_eval_w[EVAL_NUM_PARAMS];
#else
static const s8 g_eval_w[EVAL_NUM_PARAMS]
    __attribute__((aligned(1), section(".eval_w"))) = { EVAL_INIT };
#endif

#ifndef EVAL_ADD
#define EVAL_ACC int
#define EVAL_ADD(idx, c)                                                 \
    (acc[0] += g_eval_w[idx] * (c),                                      \
     acc[1] += g_eval_w[(idx) + EVAL_HALF_PARAMS] * (c))
#endif

/* The score grows as the kings approach, so the winning side brings its king up.
 * Kings on e1 and e8 are 0x70 apart and leave it unchanged. */
#define EVAL_GAP_ONE 1024

static inline int eval_scale(int gap)
{
    return EVAL_GAP_ONE + 0x70 - gap;
}

static inline int eval_taper(int mg, int eg, int phase, int gap, int side)
{
    int v = ((mg - eg) * phase + eg * 24) * eval_scale(gap);
    if (EVAL_STEP == 8)
        v /= 3 * EVAL_GAP_ONE;
    else
        v = v * EVAL_STEP / (24 * EVAL_GAP_ONE);
    return side == WHITE ? v : -v;
}

static inline int eval_patk(const u8 *b, int sq, int step, u8 pb)
{
    int s1 = sq + step - 1, s2 = sq + step + 1;
    return (!(s1 & 0x88) && b[s1] == pb) || (!(s2 & 0x88) && b[s2] == pb);
}

static inline int eval_row3(const u8 *b, int sq, u8 pb)
{
    int n = 0;
    for (int df = -1; df <= 1; df++) {
        int s = sq + df;
        if (!(s & 0x88) && b[s] == pb)
            n++;
    }
    return n;
}

static const s8 EVAL_DIRS_N[] = { -33, -31, -18, -14, 14, 18, 31, 33, 0 };
static const s8 EVAL_DIRS_B[] = { -17, -15, 15, 17, 0 };
static const s8 EVAL_DIRS_R[] = { -16, -1, 1, 16, 0 };
static const s8 EVAL_DIRS_Q[] = { -17, -16, -15, -1, 1, 15, 16, 17, 0 };
static const s8 *const EVAL_DIRS[4] = {
    EVAL_DIRS_N, EVAL_DIRS_B, EVAL_DIRS_R, EVAL_DIRS_Q
};

/* King moves to a square on an empty board (Chebyshev distance). */
static inline int eval_distance(int a, int b)
{
    int ranks = __builtin_abs((a >> 4) - (b >> 4));
    int files = __builtin_abs((a & 7) - (b & 7));
    return ranks > files ? ranks : files;
}

/* Returns the phase and sets *gap to the difference of the 0x88 king squares. */
static inline int eval_terms(const Position *pos, EVAL_ACC *acc, int *gap)
{
    const u8 *b = pos->board;
    int phase = 0, bish = 0;
    int king[2] = { 0, 0 };
    for (int sq = 0; sq <= 0x77; sq++)
        if (PIECE_TYPE(b[sq]) == KING)
            king[(b[sq] & BLACK) != 0] = sq;
    *gap = __builtin_abs(king[0] - king[1]);

    for (int sq = 0x77; sq >= 0; sq--) {
        u8 pc = b[sq];
        if (!pc)
            continue;
        int is_b = (pc & BLACK) != 0;
        int c = is_b ? -1 : 1;
        int step = is_b ? -16 : 16;
        u8 own_col = is_b ? BLACK : WHITE;
        u8 own_p = is_b ? (BLACK | 2) : (WHITE | 1);
        u8 opp_p = own_p ^ 27;
        unsigned rank = sq >> 4;
        if (is_b)
            rank ^= 7;
        int f = sq & 7;
        unsigned tp = pc & 7;
        unsigned t = tp < KING ? 0 : tp - 2;

        EVAL_ADD(EVAL_I_MAT(t), c);
        EVAL_ADD(eval_square(t, rank, f), c);

        if (t == 0) {
            int neighbours = eval_row3(b, sq, own_p) - 1;
            if (neighbours || eval_patk(b, sq, -step, own_p))
                EVAL_ADD(EVAL_I_PPROT, c);
            int passed = 1;
            for (int s = sq + step; !(s & 0x88); s += step) {
                if (eval_row3(b, s, opp_p)) {
                    passed = 0;
                    break;
                }
            }
            if (passed) {
                EVAL_ADD(EVAL_I_PASS + rank - 1, c);
                if (!b[sq + step])
                    EVAL_ADD(EVAL_I_PASS_FREE + rank - 1, c);
                /* From the fourth rank, compare how quickly each king can
                 * reach the square in front of the passer. */
                if (rank >= 3) {
                    int own = eval_distance(king[is_b], sq + step);
                    int opp = eval_distance(king[!is_b], sq + step);
                    EVAL_ADD(EVAL_I_PASS_KING, c * (opp - own));
                    EVAL_ADD(EVAL_I_PASS_CHAIN, c * neighbours);
                }
            }
        } else if (t == 1) {
            int s1 = sq + step;
            if (!(s1 & 0x88)) {
                int sh = eval_row3(b, s1, own_p);
                if (sh)
                    EVAL_ADD(EVAL_I_KSH1, c * sh);
            }
        } else {
            if (t == 3)
                bish += is_b ? 16 : 1;
            phase += t < 4 ? 1 : t == 4 ? 2 : 4;

            if (eval_patk(b, sq, step, opp_p))
                EVAL_ADD(EVAL_I_PATK, c);

            int mob = 0;
            const s8 *ds = EVAL_DIRS[t - 2];
            for (int k = 0; ds[k]; k++) {
                int s = sq;
                for (;;) {
                    s += ds[k];
                    if (s & 0x88)
                        break;
                    u8 q = b[s];
                    if (q & own_col)
                        break;
                    mob += !eval_patk(b, s, step, opp_p);
                    if (q) {
                        if ((q & 7) > tp)
                            EVAL_ADD(EVAL_I_THREAT, c);
                        break;
                    }
                    if (t == 2)
                        break;
                }
            }
            /* Round to pairs of safe squares, or groups of four for queens. */
            int m = t == 5 ? (mob + 2) / 4 : (mob + 1) / 2;
            if (m)
                EVAL_ADD(EVAL_I_MOB + (t - 2), c * m);
        }
    }

    int bp = ((bish & 14) != 0) - (bish >= 32);
    if (bp)
        EVAL_ADD(EVAL_I_BPAIR, bp);
    EVAL_ADD(EVAL_I_TEMPO, pos->side == WHITE ? 1 : -1);
    return phase > 24 ? 24 : phase;
}

#endif
