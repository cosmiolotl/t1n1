<img src="t1n1.svg" width="256" height="256" alt="">

# t1n1

A chess engine that fits inside a single V40 QR code! Built and tested with GCC 16.2.1 on Linux x86-64.

You can play against T1N1 on lichess [here](https://lichess.org/?user=T1N1#friend).

T1N1 plays at an estimated 2504 ± 24 (95% CI) elo against Stockfish benchmarked on a single AMD EPYC 9R14 thread.

## Quick Start

```bash
make build
make size

make qr
make decode-qr
```

## Lichess build

The QR engine always plays from the initial position and does not support the `position fen` UCI command. The Lichess bot runs a patched copy that has support for `position fen <FEN> [moves ...]`, so it can accept "From Position" challenges. You can build a copy of the lichess-supporting engine using the following commands:

```bash
make lichess-engine   # builds packages/lichess/build/t1n1-lichess
make lichess          # builds it and starts the bot with it
```

This patched build is 3,143 bytes. The bot will decline start positions with more material than a normal game can reach, because they can crash the engine.
