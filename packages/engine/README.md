# t1n1 engine

A UCI chess engine for Linux x86-64 that fits in a single QR code.

The engine is ordinary, readable C with no libc. Its size comes from the
build: the code is linked into one flat blob, compressed with a small
context-mixing coder, and wrapped in a hand-written 120-byte ELF header with
a ~230-byte decompressor. The result, `build/t1n1`, runs directly with no
interpreter or loader. It must stay at or under **2,953 bytes**, the binary
capacity of a version 40-L QR code.

```
$ make all size
  payload (flat code+data)      4030 bytes  (+50614670 bss, zero-filled)
  build/t1n1-raw                4150 bytes
  evaluation weights            496 s8 (delta)
  build/t1n1 breakdown:
    ELF header                   120
    CM decoder stub              230
    model list (11 models)        22
    compressed stream           2581  ( 64.0% of payload)
  build/t1n1 total              2953 bytes  = 100.0% of the 2953-byte QR limit
  headroom                         0 bytes

$ printf 'uci\nposition startpos moves e2e4\ngo\nquit\n' | ./build/t1n1
id name t1n1
id author t1n1
uciok
bestmove d7d5
```

## Building

You need `gcc`, GNU binutils (`as`, `ld`, `objcopy`, `nm`), `python3` and
`make`. Nothing else: no nasm, no upx, no Python packages.

| Target            | What it does                                                    |
|-------------------|-----------------------------------------------------------------|
| `make` / `make all` | builds `build/t1n1-raw` and `build/t1n1`                      |
| `make raw`        | uncompressed executable only, for debugging and benchmarking     |
| `make compressed` | self-extracting executable only                                  |
| `make tune`       | `build/t1n1-tune`: the tuning build (see below), never shipped   |
| `make size`       | size breakdown against the 2,953-byte limit                      |
| `make test`       | builds everything, including `build/t1n1-debug` and `build/t1n1-tune`, and runs the tests |
| `make disasm`     | disassembles the payload                                          |
| `make clean`      | removes `build/`                                                  |

The build fails if `build/t1n1` goes over the limit. Variables:
`BUILD=dir` (output directory, default `build`), `PARAMS=file.h` (an
alternative `src/params.h`, e.g. tuned weights), `LIMIT=n` (size limit,
default 2953).

## Layout

```
src/
  sys.h  sys.c     syscalls (read/write/exit_group/clock_gettime), _start,
                   memcpy/memset
  chess.h chess.c  board, FEN, make_move, UCI move parsing
  movegen.S        legal move generator, attack test, in-place make/unmake,
                   UCI move formatting
  engine.h engine.c  search, time management, engine API for host tools
  eval.h           the evaluation (shared with the Texel tuner)
  params.h         every tunable number: search/time parameters, feature
                   switches, evaluation weights
  uci.c            UCI command loop and main()
linker/
  payload.ld       links the engine as one flat blob at 0x400078
  image.ld         lays out the hand-assembled ELF images (binary output)
compress/
  elf.inc          the 120-byte ELF64 header (Ehdr + one RWX PT_LOAD Phdr)
  raw.S            uncompressed image: header + payload
  stub.S           compressed image: header + CM decoder + models + stream
  cm.py            context-mixing compressor, reference decoder, model search
  pack.py          build driver: assemble, compress, check size, report
test/
  chessref.py      independent Python rules implementation (the test oracle)
  test_engine.py   end-to-end tests of t1n1-raw, t1n1, t1n1-debug, t1n1-tune
                   and of the host (libc) build
```

## Engine architecture

**Board.** The board is a 0x88 mailbox (`u8 board[120]`, square =
`rank * 16 + file`), so `sq & 0x88` is the off-board test. A piece is
`colour | type` in the Micro-Max layout: types 1..7 = white pawn, black pawn,
king, knight, bishop, rook, queen; `WHITE = 8`, `BLACK = 16`; bit 5
(`UNMOVED`) marks a king or rook that still has its castling right.
`Position` (122 bytes) adds the side to move and the en passant square.

**Moves.** A `Move` is `{from, to, promo, pad}`, 4 bytes, so it moves
around in a single register. Castling is stored as the king's two-square
move and en passant as the pawn's diagonal move, the same way UCI writes
them. The null move (`from == to`) prints as `0000`. Moves from the
generator carry the captured piece in `pad`.

**Legal moves** (`movegen.S`, `gen_legal(pos, cb, ctx)`): one Micro-Max
style loop generates moves and also serves as the attack test (can the side
to move capture the king?). Each legal move is applied in place and handed
to the callback, which may undo it and continue, stop, or keep it. Castling
is a second king step when a ray reaches an unmoved rook; its legality check
puts phantom kings on the from, transit and destination squares at once.

**UCI.** `uci.c` reads stdin one byte per `read()`, so any pipe chunking
works. It accepts `\n` and `\r\n` line endings, tabs and extra spaces, and
exits with status 0 on `quit` or EOF. Supported commands: `uci`, `isready`,
`ucinewgame`, `position startpos|fen ... [moves ...]`, `go ...` and `quit`.
Other commands are ignored. A move in a `moves` list is only played if it
matches a generated legal move, and replay stops at the first one that
doesn't.

## Search and evaluation

**Search.** The engine uses iterative deepening and fail-soft negamax.
It probes the transposition table before checking for attacks or evaluating
the board. At the horizon it searches captures after a stand-pat evaluation,
except in check. A checked side must search legal evasions, including quiet
moves, even when a reduction brings the depth below zero.

The engine orders the transposition move first, then captures and promotions,
then the killer move and other quiet moves ranked by history. Captures are
ranked by victim type, with promotion and attacker type breaking ties.
Starting at depth three, the engine reduces late quiet moves outside check
after the first three moves. A reduced move that beats alpha gets a full-depth
search. The feature switches are in `src/params.h`.

| Switch          | Feature                                   | Shipped |
|-----------------|-------------------------------------------|---------|
| `T1N1_F_TT`     | transposition table (4M x 12 B, in `.bss`) | on     |
| (always)        | check extension, mate/stalemate scores    | on      |
| `T1N1_F_PVS`    | principal variation search                | on      |
| `T1N1_F_RFP`    | reverse futility pruning                  | on      |
| `T1N1_F_REP`    | repetition (game history + search path) = draw | on |
| `T1N1_F_KILLER` | one killer move per ply                   | on      |
| `T1N1_F_HIST`   | history heuristic                         | on      |
| `T1N1_F_LMR`    | late move reductions                      | on  |
| `T1N1_F_NMP`    | null move pruning                         | on |

**Time.** With a clock, the hard limit in milliseconds is
`left / TM_HARD_DIV - TM_OVERHEAD`. The engine starts no new iteration once
it reaches `hard / TM_SOFT_DIV + inc * TM_INC_PCT / 100`. At 30 minutes plus
2 seconds per move, the initial thresholds are **29.425 s** to stop starting
iterations and **112.500 s** to interrupt an ongoing search. The engine checks
the hard limit every 1,024 nodes. Both thresholds decrease as the clock runs down.

`go movetime T` uses `T - TM_OVERHEAD` as the deadline. A bare `go` searches
to `BARE_DEPTH` (4) with no clock, which makes self-play tests deterministic.

**Evaluation** ([eval.h](src/eval.h)) uses 496 signed bytes in units of
`EVAL_STEP` (8 cp). Middlegame indices are below. Add 248 for endgame.
Ranks count from the piece's home side, so a black pawn on a7 and a white
pawn on a2 use the same entry.

| Indices | Feature | Layout |
|---|---|---|
| 0–5 | Material | P, K, N, B, R, Q. King material stays zero. |
| 6–7 | Tempo and bishop pair | One value each |
| 8–55 | Pawn | Ranks 2–7 × files a–h |
| 56–119 | King | Ranks 1–8 × files a–h |
| 120–247 | Knight, bishop, rook, queen | 32 each, ranks 1–8 × mirrored files a–d |

A pawn on its fifth, sixth or seventh rank with a piece directly ahead
uses the square value one rank back on the same file. The engine adds the
material and square values before applying the colour sign. The tuner traces
both terms through the same `eval_terms` loop.

**Parameters** (`src/params.h`): search and time parameters are X-macros
`X(NAME, default, min, max, spsa_c_end, spsa_r_end)`; the evaluation weights
sit between `/* BEGIN t1n1-train eval */` and `/* END t1n1-train eval */`,
which the tuner rewrites. In the shipped build all of them are compile-time
constants.

**Tuning build** (`build/t1n1-tune`, `-DT1N1_TUNE`, uncompressed, never
shipped): the parameters become variables, and it adds

- `uci`: `option name <NAME> type spin default D min MIN max MAX` for every
  search/time parameter;
- `setoption name <NAME> value V`, and `setoption name Eval_<i> value V` for
  evaluation weight `i`;
- `eval`: the static evaluation (cp, side to move);
- `bench [depth]`: fixed-depth searches of 8 positions, prints `<n> nodes`;
- `info depth D score cp S nodes N time T pv M` after every iteration, and
  `go nodes N` / `movestogo`.

**Host build:** the training tools compile the engine into ordinary
programs:

```
gcc -O3 -march=native -no-pie -DT1N1_HOST -DT1N1_TUNE -Ipackages/engine/src \
    chess.c engine.c movegen.S your_tool.c
```

and call `pos_set_fen`, `gen_legal`, `make_move`, `evaluate`,
`qsearch_eval`, `engine_search`, `engine_choose_move`, `g_par[]` and
`g_eval_w[]` (see `engine.h`, `eval.h`).

Size budget tips:

- Run `make size` after every change. Each byte of code costs about 0.7
  bytes after compression, but the coder is chaotic: an unrelated change can
  move the total by 10-20 bytes either way.
- `.bss` is free. It is not stored in the file, because the ELF header's
  `p_memsz` makes the kernel zero-fill it. Large hash tables and history
  arrays cost nothing.
- Hot globals live in one struct at a fixed address (`T1N1_GLOBALS`), since
  constant addresses compress much better than RIP-relative ones.
- Prefer 4-byte or register-sized structs, and pass them by value. Watch
  for 3-byte or odd-sized types.
- `make disasm` shows what the compiler generated.

## How the compression works

### 1. Flat payload

`linker/payload.ld` links all code, read-only data and data into one
section at `0x400078`, with `_start` first. `objcopy -O binary` turns that
into `build/payload.bin`, which is raw bytes with no headers. `.bss` follows
the payload in memory but is not part of the file.

### 2. Raw executable (`build/t1n1-raw`)

`compress/raw.S` is the ELF header from `elf.inc`, then `.incbin
"payload.bin"`, linked at `0x400000`. Because the header is exactly 120
bytes, the payload lands at its link address `0x400078`. One RWX `PT_LOAD`
maps the file, and its `p_memsz` adds the zeroed `.bss`.

### 3. Compressed executable (`build/t1n1`)

```
file / memory at 0x3ff000                      0x400078 (link address)        TABLE
[ELF hdr 120][decoder 230][models][stream]  →  [decoded payload][.bss]  ...  [32 MB counters]
```

The image is mapped one page below the payload. The `PT_LOAD` segment's
`p_memsz` reaches past the payload, its `.bss` and the decoder's counter
table, so all of that is zero-filled by the kernel. The stub decodes the
payload to `0x400078` and jumps to `_start` with the original `rsp`. From
the engine's point of view it was started directly by the kernel.

**Weight encoding.** The packer locates `g_eval_w` in the linked ELF with
`nm -S`. It compares the complete compressed executable for two encodings.
The plain version uses a 215 B decoder. The delta version stores the first
weight followed by consecutive differences modulo 256. Its decoder spends
15 B on a single prefix sum after decompression, before entering the engine.
Both versions recover the original signed bytes, with no extra work during
search. The raw executable always contains the original table.

### The coder (`compress/cm.py`, `compress/stub.S`)

This is a small Crinkler-style context-mixing coder. Each bit of the
payload is predicted by 11 context models by default. A model's context is a
chosen subset of the previous 8 bytes (a bit mask) plus the bits of the
current byte decoded so far. Each model keeps a pair of counts `(n0, n1)`
in a shared hash table. The counts are combined with per-model weights:

```
s0 = 5 + sum(n0 << w)      s1 = 5 + sum(n1 << w)      P(1) = s1 / (s0 + s1)
```

A model whose context has never been contradicted (`n0 == 0` or `n1 == 0`)
gets one extra shift. An LZMA-style range coder (one `mul` and one `div`
per bit) codes each bit with that probability. After each bit, the matching
count rises to a maximum of 255 and the other one decays (`n -> (n + 1) // 2`).

Everything is integer arithmetic, so the Python encoder and the assembly
decoder agree bit for bit. `cm.decompress()` mirrors `stub.S` step by step,
and `pack.py` runs a full round trip on every build.

**Tuning.** The model list (masks and weights) is stored in the file, so
the decoder never changes. After large changes to the engine, run:

```
python3 compress/pack.py search --bin build/payload.bin   # a few minutes
```

Add `--plain` if `make size` reports plain weights. The default search uses
weight deltas when the linked ELF is available alongside the payload.
Paste the result into `DEFAULT_MODELS` in `compress/cm.py`, or try it with
`pack.py packed --models '[[1,1],[2,0],...]'`. `TABLE_BITS` (24, 32 MB of
counters; 22 bits would cost about 15 bytes) trades memory for size.

## Tests

`make test` runs `test/test_engine.py`. It covers:

- **Artifacts:** `build/t1n1` starts with `\x7fELF`, is executable, and is
  at most 2,953 bytes. The raw build is an executable ELF too.
- **UCI:** the handshake, `quit`, exit on EOF, CRLF line endings, tabs and
  extra whitespace, unknown commands, input written to the pipe one byte at
  a time, `ucinewgame`, and a 200-ply `moves` list.
- **Rules,** checked against `test/chessref.py`, an independent
  implementation that is itself validated with perft:
  - the standard perft suite run on the debug build (startpos to depth 5,
    Kiwipete to depth 4, and others);
  - complete legal-move lists compared at every ply of 12 random games;
  - castling: both sides and wings; blocked; in check; through or into an
    attacked square; b1 attacked (still legal); rights lost to rook moves
    and captures;
  - en passant: normal; expired; the only legal move; horizontal pins by a
    rook and by a queen;
  - promotions: all four pieces, capture-promotions, under-promotion replay,
    forced promotion;
  - check evasions, single interpositions, absolute pins;
  - checkmate and stalemate, which give `bestmove 0000`.
- **Self-play:** both shipped binaries play the same 120-ply games through
  one long-running process each. Every move is checked for legality and the
  two binaries must agree.
- **Search:** `go movetime 50` and 500 ms clocks return legal moves in
  time. The engine finds back-rank mates at depth one and forced mates in
  two, searches quiet check evasions, and scores repetition as a draw.
- **Tuning build:** `uci` spin options, `setoption`, `eval`, `bench`, `info`
  lines, and the same bare-`go` moves as the shipped engine.
- **Host build:** the engine compiles with the host `gcc` and libc
  (`-DT1N1_HOST -DT1N1_TUNE`), and a small program using its API agrees
  with the shipped engine.

`build/t1n1-debug` is the same engine compiled with `-DT1N1_PERFT`, which
adds a `perft <depth>` command (a per-move breakdown plus a node count). It
is only used by the tests and is never shipped.
