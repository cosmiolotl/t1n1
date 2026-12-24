#include "engine.h"

#define LINE_MAX 32768

#define g_pos (G->pos)

/* The slack keeps short look-ahead (e.g. a move's 5th char) in bounds. */
__attribute__((used)) char g_line[LINE_MAX + 8];

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)

/* One byte per read() needs no buffering across pipe chunks; UCI traffic is
 * tiny.  Control characters (incl. '\r') become spaces. */
static int read_line(void)
{
    char *p = g_line;
    long got;
    while ((got = sys_read(0, p, 1)) == 1 && *p != '\n') {
        if (*p < ' ')
            *p = ' ';
        if (p < g_line + LINE_MAX)
            p++;
    }
    *p = 0;
    return got == 1 || p != g_line;
}

#if defined(T1N1_PERFT) || defined(T1N1_TUNE)
static const char *match_word(const char *s, const char *word)
{
    while (*word)
        if (*s++ != *word++)
            return 0;
    return *s > ' ' ? 0 : skip_spaces(s);
}
#endif

static void cmd_position(const char *s)
{
    if (*s == 's') {
        pos_startpos(&g_pos);
        s = next_word(s);
    } else if (*s == 'f') {
        s = pos_set_fen(&g_pos, next_word(s));
    } else {
        return;
    }

    /* The first next_word() skips "moves"; replay stops at the first move
     * that is not legal. */
    engine_clear_rep();
    do {
        engine_push_rep(&g_pos);
        s = next_word(s);
    } while (*s && pos_play_uci(&g_pos, s));
}

#ifdef T1N1_TUNE
static const char *parse_num(const char *s, int *out)
{
    int neg = *s == '-', n = 0;

    s += neg;
    while (*s >= '0' && *s <= '9')
        n = n * 10 + (*s++ - '0');
    *out = neg ? -n : n;
    return s;
}
#endif

/* Keywords map to SearchLimits fields by perfect hash (GO_SLOT); unknown
 * words land in padding slots. */
static void cmd_go(const char *s)
{
    SearchLimits lim;
    char buf[8];

    memset(&lim, 0, sizeof lim);
    while (*s) {
        u32 *slot = (u32 *)&lim + GO_SLOT(s);
        u32 n = 0;
        for (s = next_word(s); *s >= '0' && *s <= '9'; s++)
            n = n * 10 + (u32)(*s - '0');
        *slot = n;
        s = skip_spaces(s);
    }

    move_to_uci(engine_search(&g_pos, &lim, 0), buf);
    out_str("bestmove ");
    out_str(buf);
}

#if defined(T1N1_PERFT) || defined(T1N1_TUNE)
void out_num(long n)
{
    char buf[24];
    int i = sizeof buf;
    unsigned long v = n < 0 ? 0UL - (unsigned long)n : (unsigned long)n;

    do
        buf[--i] = (char)('0' + v % 10);
    while (v /= 10);
    if (n < 0)
        buf[--i] = '-';
    sys_write(1, buf + i, sizeof buf - (usize)i);
}
#endif

#ifdef T1N1_TUNE
#include "eval.h"

#define T1N1_X_NAME(N, d, lo, hi, c, r) #N,
static const char *const PARAM_NAMES[] = {
    T1N1_SEARCH_PARAMS(T1N1_X_NAME) T1N1_TIME_PARAMS(T1N1_X_NAME)
};
#define T1N1_X_SPIN(N, d, lo, hi, c, r) { d, lo, hi },
static const int PARAM_SPIN[][3] = {
    T1N1_SEARCH_PARAMS(T1N1_X_SPIN) T1N1_TIME_PARAMS(T1N1_X_SPIN)
};
#define NUM_PARAMS ((int)(sizeof PARAM_NAMES / sizeof PARAM_NAMES[0]))

static void cmd_uci_options(void)
{
    for (int i = 0; i < NUM_PARAMS; i++) {
        out_str("option name ");
        out_str(PARAM_NAMES[i]);
        out_str(" type spin default ");
        out_num(PARAM_SPIN[i][0]);
        out_str(" min ");
        out_num(PARAM_SPIN[i][1]);
        out_str(" max ");
        out_num(PARAM_SPIN[i][2]);
        out_str("\n");
    }
}

static void cmd_setoption(const char *s)
{
    const char *v;
    int val, idx;

    if (!(s = match_word(s, "name")))
        return;
    for (v = s; *v > ' '; v++)
        ;
    if (!(v = match_word(skip_spaces(v), "value")))
        return;
    parse_num(v, &val);
    for (int i = 0; i < NUM_PARAMS; i++)
        if (match_word(s, PARAM_NAMES[i]))
            g_par[i] = val;
    if (s[0] == 'E' && s[1] == 'v' && s[2] == 'a' && s[3] == 'l' && s[4] == '_') {
        parse_num(s + 5, &idx);
        if (idx >= 0 && idx < EVAL_NUM_PARAMS)
            g_eval_w[idx] = (s8)val;
    }
}

static const char *const BENCH_FENS[] = {
    "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
    "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
    "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
    "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10",
    "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
    "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP1B1PPP/R2QKB1R w KQ - 0 8",
    "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1",
    "8/8/4k3/8/2p5/8/B2K4/8 w - - 0 1",
};

static void cmd_bench(const char *s)
{
    SearchLimits lim;
    Position pos;
    u64 nodes = 0;
    int depth;

    parse_num(s, &depth);
    memset(&lim, 0, sizeof lim);
    lim.depth = depth > 0 ? (u32)depth : 5;
    engine_new_game();
    G->quiet = 1;
    for (usize i = 0; i < sizeof BENCH_FENS / sizeof BENCH_FENS[0]; i++) {
        pos_set_fen(&pos, BENCH_FENS[i]);
        engine_clear_rep();
        engine_push_rep(&pos);
        engine_search(&pos, &lim, 0);
        nodes += g_nodes;
    }
    G->quiet = 0;
    out_num((long)nodes);
    out_str(" nodes\n");
}
#endif

#ifdef T1N1_PERFT
static void out_u64(u64 n)
{
    out_num((long)n);
    out_str("\n");
}

typedef struct {
    u64 nodes;
    int depth;
    int print;
} PerftCtx;

static u64 perft(Position *pos, int depth);

static int perft_cb(Position *pos, Move m, void *ctx)
{
    PerftCtx *c = ctx;
    u64 n = c->depth > 1 ? perft(pos, c->depth - 1) : 1;
    c->nodes += n;
    if (c->print) {
        char mv[8];
        mv[move_to_uci(m, mv)] = 0;
        out_str(mv);
        out_str(": ");
        out_u64(n);
    }
    return 0;
}

static u64 perft(Position *pos, int depth)
{
    PerftCtx c = { 0, depth, 0 };
    gen_legal(pos, perft_cb, &c);
    return c.nodes;
}

static void cmd_perft(const char *s)
{
    int depth = 0;

    while (*s >= '0' && *s <= '9')
        depth = depth * 10 + (*s++ - '0');
    if (depth < 1)
        depth = 1;

    PerftCtx c = { 0, depth, 1 };
    gen_legal(&g_pos, perft_cb, &c);
    out_str("\nNodes searched: ");
    out_u64(c.nodes);
}
#endif

/* `used`: only the _start assembly references main. */
__attribute__((used)) int main(void)
{
new_game:
    pos_startpos(&g_pos);

    while (read_line()) {
        const char *cmd = skip_spaces(g_line), *args = next_word(cmd);

#ifdef T1N1_PERFT
        if (match_word(cmd, "perft")) {
            cmd_perft(args);
            continue;
        }
#endif
#if defined(T1N1_PERFT) || defined(T1N1_TUNE)
        if (match_word(cmd, "eval")) {
            out_num(evaluate(&g_pos));
            out_str("\n");
            continue;
        }
#endif
#ifdef T1N1_TUNE
        if (match_word(cmd, "setoption")) {
            cmd_setoption(args);
            continue;
        }
        if (match_word(cmd, "bench")) {
            cmd_bench(args);
            continue;
        }
#endif
        /* Dispatch on the first letter (uci/ucinewgame differ in the 4th);
         * unknown commands fall through. */
        switch (*cmd) {
        case 'u':
            if (cmd[3] > ' ') {
                engine_new_game();
                goto new_game;
            } else {
#ifdef T1N1_TUNE
                out_str("id name t1n1\nid author t1n1\n");
                cmd_uci_options();
                out_str("uciok\n");
#else
                out_str("id name t1n1\nid author t1n1\nuciok\n");
#endif
            }
            break;
        case 'i':
            out_str("readyok\n");
            break;
        case 'p':
            cmd_position(args);
            break;
        case 'g':
            cmd_go(args);
            break;
        case 'q':
            goto done;
        }
    }
done:
    sys_exit(0);
}
#endif
