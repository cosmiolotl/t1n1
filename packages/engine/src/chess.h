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

typedef struct {
    u8  board[120];
    u8  side;
    u8  ep;
} Position;

typedef struct {
    u8 from, to, promo, pad;
} Move;

/* sc = ordering score, 0 once searched */
typedef struct {
    Position p;
    Move m;
    u16 sc;
} Child;

/* Reads 128 bytes from pos: 6 past its end. */
Child *gen_moves(const Position *pos, Child *list, int caps_only);

int attacked(const Position *pos);

typedef int (*MoveCb)(Position *pos, Move m, void *ctx);

int gen_legal(Position *pos, MoveCb cb, void *ctx);

static inline int in_check(Position *pos)
{
    pos->side ^= COLOR_MASK;
    int chk = attacked(pos);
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
