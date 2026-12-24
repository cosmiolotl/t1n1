/* No make/unmake: gen_moves() writes whole child positions.  Legality is tested
 * only when a move is picked. */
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
    u32 pad;      /* 16-byte stride: index by shift */
} TTEntry;

/* [0] = plain history, otherwise [piece << 7 | to of the previous move].
 * Both tables are reserved in movegen.S: GCC would write them to the file. */
extern short g_hist[4096][4096];
extern TTEntry g_tt[1 << TT_BITS];

__attribute__((used)) u32 g_path[MAXPLY + 2];
__attribute__((used)) Child g_list[256];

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

/* u >> 16 != 0: capture or promotion */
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
__attribute__((used, aligned(1), section(".eval_w")))
const s8 g_eval_w[EVAL_NUM_PARAMS] = { EVAL_INIT };
#else
int evaluate(const Position *pos)
{
    int acc[2] = { 0, 0 };
    int gap, phase = eval_terms(pos, acc, &gap);
    return eval_taper(acc[0], acc[1], phase, gap, pos->side);
}
#endif

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
/* Hashes the raw Position words: no Zobrist keys. */
__attribute__((used, noinline)) u64 pos_hash(const Position *pos)
{
    typedef u16 __attribute__((may_alias, aligned(1))) u16a;
    const u16a *w = (const u16a *)pos;
    u64 h = 0;
    for (usize i = 0; i < sizeof *pos / 2; i++)
        h = (h ^ w[i]) * (u64)(long)(int)0x9E3779B1;
    return h;
}

static unsigned hist_key(const Child *c)
{
    return c->p.board[c->m.to] << 7 | c->m.to;
}

static void hist_add(short *h, int b)
{
    *h += b - ((*h * __builtin_abs(b)) >> 13);
}

static int search(Position *pos, int alpha, int beta, int depth, int ply)
{
    Child list[256], *end, *c;
    u64 h = pos_hash(pos);
    int a0 = alpha, inchk, best, eval, i;
    u32 bm = 0, ttm = 0;

    /* g_best stays 0 until a legal root move exists, so the stop waits for one. */
    if ((!(++g_nodes & 1023) && elapsed() > g_hard)
#ifdef T1N1_TUNE
        || g_nodes > g_maxnodes
#endif
       )
        g_stop = g_best;

    if (T1N1_F_REP && ply)
        for (i = 0; i < g_nrep; i++)
            if (g_rep[i] == h)
                return 0;

    /* TT depths exclude the check extension: probe before in_check(). */
    TTEntry *e = &g_tt[h >> (64 - TT_BITS)];
    if (T1N1_F_TT && e->key == (u32)h) {
        int s = e->score;
        ttm = e->move;
        /* flag bit 0 = lower bound, bit 1 = upper: OR in the one s satisfies,
         * 3 = usable. */
        if (ply && e->depth >= depth
            && (e->flag | (s >= beta ? 2 : s <= alpha)) == 3)
            return s;
    }

    /* Extends checks past the horizon too: no stand pat in check. */
    if (depth < 0)
        depth = 0;
    depth += inchk = in_check(pos);

    if (T1N1_F_TT && depth >= 4 && !ttm)
        depth--;
    best = eval = evaluate(pos);
    if (T1N1_F_TT && e->key == (u32)h && e->flag & (e->score > best ? 1 : 2))
        best = eval = e->score;
    if (ply >= MAXPLY)
        return best;

    if (depth <= 0) {
        if (best >= beta)
            return best;
        if (best > alpha)
            alpha = best;
    } else {
        if (!inchk && beta > -MATE + MAXPLY && best >= beta) {
            if (T1N1_F_RFP && depth <= P(RFP_DEPTH) && best - P(RFP_MARGIN) * depth >= beta)
                return best;
            if (T1N1_F_NMP && depth >= P(NMP_MIN)) {
                u8 ep = pos->ep;
                pos->side ^= COLOR_MASK;
                pos->ep = NO_SQUARE;
                g_path[ply + 1] = 0;
                int s = -search(pos, -beta, 1 - beta,
                                depth - P(NMP_BASE) - (int)((u32)depth / (u32)P(NMP_DIV)), ply + 1);
                pos->side ^= COLOR_MASK;
                pos->ep = ep;
                if (s >= beta)
                    return s;
            }
        }
        best = -INF;
    }

    end = gen_moves(pos, list, depth <= 0);
    short *cont = g_hist[g_path[ply]];
    for (c = list; c < end; c++) {
        u32 u = mv_u(c->m);
        unsigned k = hist_key(c);
        int s = 0x5000 + (T1N1_F_HIST ? g_hist[0][k] + cont[k] : 0);

        /* 0x7ff keeps the promotion and victim type, drops its colour and UNMOVED. */
        if (u >> 16)
            s = 0xa000 + ((u >> 16) & 0x7ff) * 8 - (c->p.board[c->m.to] & 7);
        if (u == ttm)
            s = 0xffff;
        c->sc = (u16)s;
    }

    g_rep[g_nrep++] = h;
    for (i = 0;; i++) {
        int s = 0;
        do {
            unsigned bs = 0;
            for (Child *k = list; k < end; k++)
                if (k->sc > bs)
                    bs = k->sc, c = k;
            if (!bs)
                goto done;
            c->sc = 0;
        } while (attacked(&c->p));

        u32 m = mv_u(c->m);
        int d = depth - 1, a = i && T1N1_F_PVS ? alpha + 1 : beta;
        g_path[ply + 1] = hist_key(c);
        if (!(m >> 16) && i && !inchk) {
            if (best > -MATE + MAXPLY && eval + P(FUT_MARGIN) * depth <= alpha)
                continue;
            if (T1N1_F_LMR && depth >= P(LMR_MIN) && i >= P(LMR_MOVES))
                d -= 1 + i / P(LMR_DIV) + depth / P(LMR_DIV);
        }
        for (;;) {
            s = -search(&c->p, -a, -alpha, d, ply + 1);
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
                if (!T1N1_F_HIST || m >> 16 || depth <= 0)
                    break;
                /* sc == 0: already searched */
                int b = depth * depth * 16;
                if (b > P(HIST_MAX))
                    b = P(HIST_MAX);
                for (Child *k = list; k < end; k++)
                    if (!(mv_u(k->m) >> 16) && !k->sc) {
                        hist_add(&g_hist[0][hist_key(k)], k == c ? b : -b);
                        hist_add(&cont[hist_key(k)], k == c ? b : -b);
                    }
                break;
            }
        }
    }
done:
    g_nrep--;
    if (best == -INF)
        best = inchk ? ply - MATE : 0;
    if (g_stop)
        return 0;
    if (!T1N1_F_TT)
        return best;

    e->key = (u32)h;
    e->move = bm ? bm : ttm;
    e->score = (short)best;
    e->depth = (s8)(depth - inchk);
    e->flag = (best > a0) | (best < beta) << 1;
    return best;
}

Move engine_search(Position *pos, const SearchLimits *lim, int *out_score)
{
    /* lim as u32[]: wtime 9, winc 11, btime 3, binc 1 */
    int slot = pos->side == WHITE ? 9 : 3;
    u32 left = ((const u32 *)lim)[slot], inc = ((const u32 *)lim)[slot ^ 2];
    int maxd = MAXPLY, score = 0, div = P(TM_SOFT_DIV);

    g_start = (u32)now_ms();
#ifdef T1N1_TUNE
    g_maxnodes = lim->nodes ? lim->nodes : (u64)-1;
    if (lim->movestogo && (int)lim->movestogo < div)
        div = (int)lim->movestogo;
#endif
    g_hard = left ? (int)(left / P(TM_HARD_DIV)) - P(TM_OVERHEAD) : 0;
    int soft = g_hard / div + (int)(inc * P(TM_INC_PCT) / 100);
    if (!g_hard) {
        soft = g_hard = lim->movetime ? (int)lim->movetime : INT_MAX;
        if (!lim->movetime
#ifdef T1N1_TUNE
            && !lim->nodes
#endif
           )
            maxd = P(BARE_DEPTH);
    }
    if (lim->depth)
        maxd = (int)lim->depth;

    g_best = 0;
    g_stop = 0;
    g_nodes = 0;

    for (int d = 1; d <= maxd; d++) {
        /* On a miss, recentre on the new score and widen. */
        for (int w = P(ASP_MARGIN);; w <<= P(ASP_SHIFT)) {
            int s = search(pos, score - w, score + w, d, 0), miss = s - score;
            if (g_stop)
                goto stop;
            score = s;
            if (miss > -w && miss < w)
                break;
        }
#if defined(T1N1_TUNE) && !defined(T1N1_HOST)
        if (!G->quiet) {
            char buf[8];
            move_to_uci(u_mv(g_best), buf);
            out_str("info depth ");
            out_num(d);
            out_str(" score cp ");
            out_num(score);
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
stop:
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
    memset(g_hist, 0, sizeof g_hist);
    g_nrep = 0;
}

void engine_clear_rep(void)
{
    g_nrep = 0;
}

/* Unchecked: a 32 KB line holds ~6500 moves, g_rep 8192. */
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
