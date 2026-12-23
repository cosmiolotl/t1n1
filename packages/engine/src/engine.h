#ifndef T1N1_ENGINE_H
#define T1N1_ENGINE_H

#include "chess.h"

/* `go` keywords are parsed by perfect hash: the number after `word` goes to
 * ((u32 *)&limits)[GO_SLOT(word)], so each field sits at its keyword's slot
 * and _N fields are padding. */
typedef struct {
    u32 _0, binc, _2, btime, _4, _5, depth, _7,
        _8, wtime, _10, winc, movetime, _13, nodes, movestogo;
} SearchLimits;

#define GO_SLOT(w) ((((u8)(w)[0] ^ (u8)(w)[4]) >> 1) & 15)

Move engine_search(Position *pos, const SearchLimits *lim, int *out_score);

Move engine_choose_move(Position *pos);

void engine_new_game(void);

void engine_clear_rep(void);
void engine_push_rep(const Position *pos);

int evaluate(const Position *pos);

/* Hot globals live at the fixed address T1N1_GLOBALS (checked by
 * linker/payload.ld): RIP-relative displacements differ at every use and
 * hardly compress, while a repeated constant address compresses well. */
typedef struct {
    Position pos;
#ifdef T1N1_TUNE
    u64 nodes;
    u64 maxnodes;
    int quiet;
#else
    u32 nodes;          /* only ever tested with `& 1023` */
#endif
    u32 start;
    int hard;
    u32 best;
    u32 stop;
    int nrep;
} Globals;

extern Globals g_globals;
#ifdef T1N1_GLOBALS
#define G ((Globals *)(T1N1_GLOBALS))
#else
#define G (&g_globals)
#endif

#define g_nodes (G->nodes)

#ifdef T1N1_TUNE
extern int g_par[];
#endif

#ifdef T1N1_HOST
int qsearch_eval(Position *pos);
#endif

#if defined(T1N1_TUNE) || defined(T1N1_PERFT)
void out_num(long n);
#endif

#endif
