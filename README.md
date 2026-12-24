<img src="t1n1.svg" width="256" height="256" alt="">

# t1n1

A chess engine that fits inside a single V40 QR code! Built and tested with GCC 16.2.1 on Linux x86-64.

You can play against T1N1 on lichess [here](https://lichess.org/?user=T1N1#friend).

An earlier build scored an estimated 2344 ± 39 Elo (95% confidence interval)
against Stockfish 19 on one AMD EPYC 9R14 thread. The current build has only
been benchmarked against its predecessor.

## Quick Start

```bash
make build
make size

make qr
make decode-qr
```

## Search and evaluation

Quiescence includes captures, quiet promotions and all legal check evasions.
Removing razoring lets the engine find `Ra6` in Morphy’s mate in two
(`kbK5/pp6/1P6/8/8/8/8/R7 w - - 0 1`). At depth four or greater, a node
without a transposition-table move gets one less ply. Separately, a late move
that raises alpha after a reduced search gets a full-depth search.

Mobility counts destinations outside enemy pawn attacks. For passed pawns on
the fourth rank or beyond, the evaluator counts friendly pawns alongside them
and compares each king’s distance to the square ahead. These two terms use the
slots formerly assigned to rook files. A small score multiplier rewards bringing
the kings closer when ahead. Texel tuning on 1,011,883 Stockfish 19 labels
followed by integer refinement kept the weights within 540 signed bytes.

## Tactical checks

On 4,337 held-out [Lichess puzzles](https://database.lichess.org/#puzzles),
the first move matched the solution 3,787 times, up from 3,671 at revision
`5f62146`. Each search started with an empty table and a 75,000-node budget.
On a separate set of 1,000 puzzles rated 2,000 or higher, a million nodes
per search gave 872 matches versus 867. That difference is inconclusive.

To replay Black’s choices in [kybot–T1N1](https://lichess.org/game/rD4QPKPW),
use the tuning build, which supports fixed node limits.

```bash
make tune-build
python3 packages/engine/test/replay_game.py
python3 packages/engine/test/replay_game.py --nodes 1000000 11 45 52 53 54
```

The script replays the moves leading to each decision. For move 45 it also
searches move 44 to depth 11 to test reuse of the transposition table.
At eight million nodes the engine finds `11...Ng3`, `45...Ke8`, `52...Rc8`,
`53...Rc8` and `54...Rh8`. The original search reduced quiet replies such as
`12.g4` after `11...Bxh4` and `53.Bd5` after `52...e5`. After the latter,
`53...exf4 54.c6 Rxd6 55.c7 Rxd5 56.c8=Q` shows the danger of the passers.
At one million nodes the new build still chooses `52...e5`. It also misses
`34...f6` at eight million nodes, choosing `34...c4` and giving up an edge.

The 2,947-byte executable scored 513 wins, 293 draws and 394 losses against the
original packed build at 3 seconds plus 30 ms per move. The engines played
each of 600 openings with both colors. The paired estimate was +34.6 ± 16.9
Elo (95% confidence interval) at this time control.
