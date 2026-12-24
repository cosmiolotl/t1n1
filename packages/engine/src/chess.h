#ifndef T1N1_CHESS_H
#define T1N1_CHESS_H

#include "sys.h"

enum {
    EMPTY  = 0,
    PAWN_W = 1,
    PAWN_B = 2,
    KING   = 3,
    KNIGHT = 4,
    BISHOP = 5,
    ROOK   = 6,
    QUEEN  = 7,
};

enum { WHITE = 8, BLACK = 16, COLOR_MASK = 24, UNMOVED = 32 };

#define PIECE_TYPE(pc)  ((pc) & 7)
#define PIECE_COLOR(pc) ((pc) & COLOR_MASK)
#define OFF_BOARD(sq)   ((sq) & 0x88)
#define NO_SQUARE       0x88

/* side/ep sit right after the 0x88 board (POS_SIDE/POS_EP in movegen.S) so
 * every access uses a zero base and 1-byte displacements. */
typedef struct {
    u8  board[120];
    u8  side;
    u8  ep;
} Position;

/* 4 bytes so a Move travels in one 32-bit register.  gen_legal() puts the
 * captured piece in `pad`, so compare moves as (u32 & 0xFFFFFF). */
typedef struct {
    u8 from, to, promo, pad;
} Move;

/* Called with the move already applied in place.  Return 0: undo and
 * continue; 1: undo and stop; 2: keep the move applied and stop. */
typedef int (*MoveCb)(Position *pos, Move m, void *ctx);

/* One routine is generator, make/unmake and attack detector: with cb == 0
 * it returns 1 iff pos->side can capture a king. */
int gen_legal(Position *pos, MoveCb cb, void *ctx);

/* In quiescence generate captures and promotions. Reset after gen_legal(). */
extern u8 g_caps_only;

static inline int in_check(Position *pos)
{
    pos->side ^= COLOR_MASK;
    int chk = gen_legal(pos, 0, 0);
    pos->side ^= COLOR_MASK;
    return chk;
}

void pos_startpos(Position *pos);

const char *pos_set_fen(Position *pos, const char *fen);

const char *skip_spaces(const char *s);

const char *next_word(const char *s);

int move_to_uci(Move m, char *out);

int pos_play_uci(Position *pos, const char *s);

int make_move(Position *pos, Move m);

#endif
