/*
 * One negamax doubles as quiescence search.  gen_legal() applies each move in
 * place, so a node copies every legal child Position into a per-ply list and
 * searches the copies best-first: no make/unmake.
 */
#include "engine.h"
#if !defined(T1N1_TUNE) && !defined(T1N1_HOST)
#define T1N1_EVAL_ASM 1
#endif
#include "eval.h"

#define INF      30000
#define MATE     29000
#define MAXPLY   64
#define MAXMOVES 220
#define TT_BITS  22
#define INT_MAX  0x7FFFFFFF

#define T1N1_X_ENUM(N, d, lo, hi, c, r) PI_##N,
enum { T1N1_SEARCH_PARAMS(T1N1_X_ENUM) T1N1_TIME_PARAMS(T1N1_X_ENUM) PI_COUNT };

#ifdef T1N1_TUNE
#define T1N1_X_DEF(N, d, lo, hi, c, r) d,
int g_par[PI_COUNT] = { T1N1_SEARCH_PARAMS(T1N1_X_DEF) T1N1_TIME_PARAMS(T1N1_X_DEF) };
s8 g_eval_w[EVAL_NUM_PARAMS] = { EVAL_INIT };
#define P(N) g_par[PI_##N]
#else
#define T1N1_X_CONST(N, d, lo, hi, c, r) PV_##N = d,
enum { T1N1_SEARCH_PARAMS(T1N1_X_CONST) T1N1_TIME_PARAMS(T1N1_X_CONST) };
#define P(N) PV_##N
#endif

typedef struct {
    u32 key;
    u32 move;
    short score;
    s8  depth;
    u8  flag;
    u32 pad;      /* 16-byte stride for power-of-2 indexing; .bss is free */
} TTEntry;

__attribute__((used, section(".g_tt"))) TTEntry g_tt[1 << TT_BITS];

__attribute__((used)) struct {
    u32 killer[MAXPLY + 1];
    u32 hist[0x7800];
} g_ord;

__attribute__((used)) u64 g_rep[8192];

__attribute__((used, section(".bss.t1n1_globals"))) Globals g_globals;

#if !defined(T1N1_TUNE) && !defined(T1N1_PERFT) && !defined(T1N1_HOST)
_Static_assert(__builtin_offsetof(Globals, nodes) == 0x7c, "nodes offset");
_Static_assert(__builtin_offsetof(Globals, start) == 0x80, "start offset");
_Static_assert(__builtin_offsetof(Globals, hard)  == 0x84, "hard offset");
_Static_assert(__builtin_offsetof(Globals, best)  == 0x88, "best offset");
_Static_assert(__builtin_offsetof(Globals, stop)  == 0x8c, "stop offset");
_Static_assert(__builtin_offsetof(Globals, nrep)  == 0x90, "nrep offset");
#endif

typedef struct {
    unsigned n;
    u32 ttm, killer;
    /* A zero ordering score marks a searched move. */
    struct { u32 mv, sc; } moves[MAXMOVES];
    Position kid[MAXMOVES];
} MoveList;

#ifdef T1N1_GLOBALS
/* linker/payload.ld puts g_caps_only right after g_globals, so it too is
 * reached through a constant address. */
#undef g_caps_only
#define g_caps_only (*(u8 *)(G + 1))
#endif
#define g_start    (G->start)
#define g_hard     (G->hard)
#define g_best     (G->best)
#define g_stop     (G->stop)
#define g_nrep     (G->nrep)
#define g_maxnodes (G->maxnodes)

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
static int elapsed(void)
{
    return (int)((u32)now_ms() - g_start);
}

/* from | to << 8 | promo << 16 | captured << 24: u >> 16 flags captures and
 * promotions. */
static inline u32 mv_u(Move m)
{
    union { Move m; u32 u; } x = { m };
    return x.u;
}

static inline Move u_mv(u32 u)
{
    union { u32 u; Move m; } x = { u };
    return x.m;
}
#endif

#ifdef T1N1_EVAL_ASM
/* The shipped evaluate() is in movegen.S; only its weights are here. */
__attribute__((used, aligned(1), section(".eval_w")))
const s8 g_eval_w[EVAL_NUM_PARAMS] = { EVAL_INIT };
#else
int evaluate(const Position *pos)
{
    int acc[2] = { 0, 0 };
    int phase = eval_terms(pos, acc);
    return eval_taper(acc[0], acc[1], phase, pos->side);
}
#endif

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
/* Hashes the raw Position words instead of keeping Zobrist keys. */
__attribute__((used, noinline)) u64 pos_hash(const Position *pos)
{
    typedef u16 __attribute__((may_alias, aligned(1))) u16a;
    const u16a *w = (const u16a *)pos;
    u64 h = 0;
    for (usize i = 0; i < sizeof *pos / 2; i++)
        h = (h ^ w[i]) * (u64)(long)(int)0x9E3779B1;
    return h;
}

static int collect(Position *kid, Move m, void *ctx)
{
    MoveList *l = ctx;
    u32 u = mv_u(m), s = 1;

#if T1N1_F_HIST
    s += g_ord.hist[(u16)u] >> 4; /* keep history below the killer on long clocks */
#endif
#if T1N1_F_KILLER
    if (u == l->killer)
        s = 1 << 29;
#endif
    /* Rank captures and promotions above killers. The mask keeps the
     * victim type and promotion, discarding colour and castling flags.
     * Break ties in favour of the cheaper piece on the destination. */
    if (u >> 16)
        s = (1u << 29) + ((u >> 16) & 0x7ff) * 8 - (kid->board[m.to] & 7);
#if T1N1_F_TT
    if (u == l->ttm)
        s = ~0u;
#endif
    l->moves[l->n].mv = u;
    l->moves[l->n].sc = s;
    memcpy(&l->kid[l->n++], kid, sizeof *kid);
    return 0;
}

static int search(Position *pos, int alpha, int beta, int depth, int ply)
{
    MoveList ml, *l = &ml;
    u64 h = pos_hash(pos);
    int a0 = alpha, inchk = 0, best, i;
    u32 bm = 0;

    /* g_stop = g_best stays 0 until a root move has been searched. */
    if ((!(++g_nodes & 1023) && elapsed() > g_hard)
#ifdef T1N1_TUNE
        || g_nodes > g_maxnodes
#endif
       )
        g_stop = g_best;

#if T1N1_F_REP
    if (ply)
        for (i = 0; i < g_nrep; i++)
            if (g_rep[i] == h)
                return 0;
#endif

    /* Probe before check detection; TT depths exclude the check extension,
     * which is implicit for a given position. */
    l->ttm = 0;
#if T1N1_F_TT
    TTEntry *e = &g_tt[h >> (64 - TT_BITS)];
    if (e->key == (u32)h) {
        int s = e->score;
        l->ttm = e->move;
        /* flag bit 0 = lower bound, bit 1 = upper bound: OR in the bound the
         * score satisfies and require 3. */
        if (ply && e->depth >= depth
            && (e->flag | (s >= beta ? 2 : s <= alpha)) == 3)
            return s;
    }
#endif

    /* Never stand pat in check, even past the horizon, so mates are seen. */
    if (depth < 0)
        depth = 0;
    depth += inchk = in_check(pos);

    best = evaluate(pos);
    if (ply >= MAXPLY)
        return best;

    /* Razoring: captures only, stored as depth 0.  Never against a mate-score
     * alpha, or a forced mate could not be proven against every defence. */
    if (depth > 0 && !inchk && alpha < 0x7000
        && best + P(RAZ_MARGIN) * depth <= alpha)
        depth = 0;
    if (depth <= 0) {
        if (best >= beta)
            return best;
        if (best > alpha)
            alpha = best;
    } else {
        /* Not at the root (beta = INF) nor when defending against mate. */
        if (!inchk && beta > -MATE + MAXPLY && best >= beta) {
#if T1N1_F_RFP
            if (depth <= P(RFP_DEPTH) && best - P(RFP_MARGIN) * depth >= beta)
                return best;
#endif
#if T1N1_F_NMP
            if (depth >= P(NMP_MIN)) {
                u8 ep = pos->ep;
                pos->side ^= COLOR_MASK;
                pos->ep = NO_SQUARE;
                int s = -search(pos, -beta, 1 - beta,
                                depth - P(NMP_BASE) - (int)((u32)depth / (u32)P(NMP_DIV)), ply + 1);
                pos->side ^= COLOR_MASK;
                pos->ep = ep;
                if (s >= beta)
                    return s;
            }
#endif
        }
        best = -INF;
    }

    l->n = 0;
    l->killer = g_ord.killer[ply];
    g_caps_only = depth <= 0;
    gen_legal(pos, collect, l);
    g_caps_only = 0;

#if T1N1_F_REP
    g_rep[g_nrep++] = h;
#endif
    for (i = 0;; i++) {
        unsigned j = 0;
        int s = 0, r = 0;
        u32 bs = 0;
        for (unsigned k = 0; k < l->n; k++)
            if (l->moves[k].sc > bs)
                bs = l->moves[k].sc, j = k;
        if (!bs)
            break;
        l->moves[j].sc = 0;
        u32 m = l->moves[j].mv;
        Position *c = &l->kid[j];

#if T1N1_F_LMR
        if (depth >= P(LMR_MIN) && i >= P(LMR_MOVES) && !(m >> 16) && !inchk)
            r = 1 + i / P(LMR_DIV);
#endif
        int d = depth - 1 - r, a = i && T1N1_F_PVS ? alpha + 1 : beta;
        for (;;) {
            s = -search(c, -a, -alpha, d, ply + 1);
            if (s <= alpha || (d == depth - 1 && (a == beta || s >= beta)))
                break;
            a = beta;
            d = depth - 1;
        }
        if (g_stop)
            break;
        if (s > best)
            best = s;
        if (s > alpha) {
            alpha = s;
            bm = m;
            if (!ply)
                g_best = m;
            if (s >= beta) {
                if (!(m >> 16)) {
                    g_ord.killer[ply] = m;
                    g_ord.hist[(u16)m] += depth * depth;
                }
                break;
            }
        }
    }
#if T1N1_F_REP
    g_nrep--;
#endif
    if (best == -INF)
        best = inchk ? ply - MATE : 0;
    if (g_stop)
        return 0;
#if T1N1_F_TT
    e->key = (u32)h;
    e->move = bm ? bm : l->ttm;
    e->score = (short)best;
    e->depth = (s8)(depth - inchk);
    e->flag = (best > a0) | (best < beta) << 1;
#else
    (void)a0;
    (void)bm;
#endif
    return best;
}

Move engine_search(Position *pos, const SearchLimits *lim, int *out_score)
{
    /* wtime/winc and btime/binc sit at GO_SLOT slots 9/11 and 3/1. */
    int white = pos->side == WHITE, slot = white ? 9 : 3;
    u32 left = ((const u32 *)lim)[slot];
    int soft = INT_MAX, maxd = (int)lim->depth, score = 0;
    int div = P(TM_SOFT_DIV);

    g_start = (u32)now_ms();
    g_hard = INT_MAX;
#ifdef T1N1_TUNE
    g_maxnodes = lim->nodes ? lim->nodes : (u64)-1;
    if (lim->movestogo && (int)lim->movestogo < div)
        div = (int)lim->movestogo;
#endif
    /* movetime T becomes a clock whose hard limit is T. */
    if (lim->movetime) {
        left = lim->movetime * P(TM_HARD_DIV);
        div = 1;
    }
    if (left) {
        g_hard = (int)(left / P(TM_HARD_DIV)) - P(TM_OVERHEAD);
        int inc = (int)((const u32 *)lim)[slot ^ 2];
        soft = g_hard / div
#if !defined(T1N1_TUNE)
               + (P(TM_INC_PCT) == 75 ? (inc * 3) >> 2 : inc * P(TM_INC_PCT) / 100);
#else
               + inc * P(TM_INC_PCT) / 100;
#endif
    } else if (!maxd
#ifdef T1N1_TUNE
               && !lim->nodes
#endif
              ) {
        maxd = P(BARE_DEPTH);
    }
    if (!maxd)
        maxd = MAXPLY;

    g_best = 0;
    g_stop = 0;
    g_nodes = 0;
    memset(&g_ord, 0, sizeof g_ord);

    for (int d = 1; d <= maxd; d++) {
        int s = search(pos, -INF, INF, d, 0);
        if (g_stop)
            break;
        score = s;
#if defined(T1N1_TUNE) && !defined(T1N1_HOST)
        if (!G->quiet) {
            char buf[8];
            move_to_uci(u_mv(g_best), buf);
            out_str("info depth ");
            out_num(d);
            out_str(" score cp ");
            out_num(s);
            out_str(" nodes ");
            out_num((long)g_nodes);
            out_str(" time ");
            out_num(elapsed());
            out_str(" pv ");
            out_str(buf);
        }
#endif
        if (elapsed() >= soft)
            break;
    }
    if (out_score)
        *out_score = score;
    return u_mv(g_best);
}

Move engine_choose_move(Position *pos)
{
    SearchLimits lim;
    memset(&lim, 0, sizeof lim);
    return engine_search(pos, &lim, 0);
}

void engine_new_game(void)
{
    memset(g_tt, 0, sizeof g_tt);
    g_nrep = 0;
}

void engine_clear_rep(void)
{
    g_nrep = 0;
}

/* No bounds check: a 32 KB `position` line holds ~6500 moves, plus at most
 * MAXPLY + 1 for the search path. */
void engine_push_rep(const Position *pos)
{
    g_rep[g_nrep++] = pos_hash(pos);
}

#ifdef T1N1_HOST
int qsearch_eval(Position *pos)
{
    g_best = 0;
    g_stop = 0;
#ifdef T1N1_TUNE
    g_maxnodes = -1;
#endif
    return search(pos, -INF, INF, 0, 0);
}
#endif
#endif
