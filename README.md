<img src="t1n1.svg" width="256" height="256" alt="">

# t1n1

A chess engine that fits inside a single V40 QR code! Built and tested with GCC 16.2.1 on Linux x86-64.

You can play against T1N1 on lichess [here](https://lichess.org/?user=T1N1#friend).

## Quick Start

```bash
make build
make size

make qr
make decode-qr
```

## Known limitations

- **Some zugzwang mates are missed.** In `kbK5/pp6/1P6/8/8/8/8/R7 w - - 0 1`
  (Morphy's mate in two, `Ra6`), the win for white is cut by null-move pruning and razoring.