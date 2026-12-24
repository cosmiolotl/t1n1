<img src="t1n1.svg" width="256" height="256" alt="">

# t1n1

A chess engine that fits inside a single V40 QR code! Built and tested with GCC 16.2.1 on Linux x86-64.

You can play against T1N1 on lichess [here](https://lichess.org/?user=T1N1#friend).

An earlier build scored an estimated 2370 ± 43 Elo (95% confidence interval)
against Stockfish 19 on one AMD EPYC 9R14 thread. 

## Quick Start

```bash
make build
make size

make qr
make decode-qr
```
