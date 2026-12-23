#!/usr/bin/env python3
"""
pack.py - turn the linked engine payload into the two final executables.

    pack.py raw    --elf build/payload.elf --bin build/payload.bin -o build/t1n1-raw
    pack.py packed --elf build/payload.elf --bin build/payload.bin -o build/t1n1
    pack.py size   [--build build]            # print the size report again
    pack.py search --bin build/payload.bin    # re-tune the context models

`raw`    wraps the flat payload in a 120-byte ELF header (compress/raw.S).
`packed` compresses it with the context-mixing coder (compress/cm.py) and
         wraps the result together with the decoder (compress/stub.S).
         Fails (exit 1) if the result exceeds the QR code limit.

Both images are assembled with GNU as and laid out with GNU ld
(linker/image.ld), so every address in the headers and the stub is
resolved by the toolchain rather than patched by hand.
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import cm  # noqa: E402

QR_LIMIT = 2953
ELF_HEADER_SIZE = 120
PACKED_HEADER_SIZE = 104
RAW_BASE = 0x400000
PACKED_BASE = 0x3FF000


def run(cmd):
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        sys.stderr.write(" ".join(cmd) + "\n" + res.stdout + res.stderr)
        sys.exit(1)
    return res.stdout


def payload_symbols(elf):
    syms = {}
    for line in run(["nm", elf]).splitlines():
        parts = line.split()
        if len(parts) == 3:
            syms[parts[2]] = int(parts[0], 16)
    need = ["_start", "__payload_start", "__payload_end", "__bss_end"]
    missing = [s for s in need if s not in syms]
    if missing:
        sys.exit(f"pack.py: {elf} lacks symbols {missing}")
    return syms


def load_payload(elf, binfile):
    syms = payload_symbols(elf)
    data = open(binfile, "rb").read()
    base = syms["__payload_start"]
    if base != RAW_BASE + ELF_HEADER_SIZE:
        sys.exit(f"pack.py: payload must be linked at {RAW_BASE + ELF_HEADER_SIZE:#x}")
    if len(data) != syms["__payload_end"] - base:
        sys.exit("pack.py: payload.bin does not match payload.elf")
    return data, syms


def weight_span(elf):
    for line in run(["nm", "-S", elf]).splitlines():
        fields = line.split()
        if len(fields) == 4 and fields[3] == "g_eval_w":
            return int(fields[0], 16) - RAW_BASE - ELF_HEADER_SIZE, int(fields[1], 16)
    sys.exit(f"pack.py: {elf} lacks g_eval_w")


def assemble(source, image_base, defsyms, incbins, out):
    with tempfile.TemporaryDirectory() as tmp:
        for name, blob in incbins.items():
            with open(os.path.join(tmp, name), "wb") as f:
                f.write(blob)
        obj = os.path.join(tmp, "image.o")
        cmd = ["as", "--64", "-o", obj, os.path.join(HERE, source),
               "-I", HERE, "-I", tmp]
        for k, v in defsyms.items():
            cmd += ["--defsym", f"{k}={v:#x}"]
        run(cmd)
        run(["ld", "-m", "elf_x86_64", "--no-warn-rwx-segments",
             "-T", os.path.join(ROOT, "linker", "image.ld"),
             "--defsym", f"IMAGE_BASE={image_base:#x}", "-o", out, obj])
    os.chmod(out, 0o755)
    return open(out, "rb").read()


def cmd_raw(args):
    data, syms = load_payload(args.elf, args.bin)
    image = assemble("raw.S", RAW_BASE, {
        "PAYLOAD_BASE": syms["__payload_start"],
        "PAYLOAD_ENTRY": syms["_start"],
        "MEM_END": syms["__bss_end"],
    }, {"payload.bin": data}, args.output)
    assert image[:4] == b"\x7fELF"
    print(f"raw ELF:        {len(image):5d} bytes  -> {args.output}")


def cmd_packed(args):
    data, syms = load_payload(args.elf, args.bin)
    models = json.loads(args.models) if args.models else cm.DEFAULT_MODELS
    models = [tuple(m) for m in models]
    offset, size = weight_span(args.elf)
    coded = cm.delta_weights(data, offset, size)
    if cm.delta_weights(coded, offset, size, inverse=True) != data:
        raise AssertionError("eval delta round-trip failed")

    build = os.path.dirname(os.path.abspath(args.output))

    if any(not 0 <= w < 24 for _, w in models):
        sys.exit("pack.py: model weights must be 0..23")
    # Bit 7 of the last weight marks the end of the model list.
    models_bin = bytearray(b for m in models for b in m)
    models_bin[-1] |= 0x80
    models_bin = bytes(models_bin)

    table = (syms["__bss_end"] + 0xFFF) & ~0xFFF
    table_size = 2 << cm.TABLE_BITS
    symbols = {
        "PAYLOAD_BASE": syms["__payload_start"],
        "PAYLOAD_END": syms["__payload_end"],
        "PAYLOAD_ENTRY": syms["_start"],
        "TABLE": table,
        "TABLE_BITS": cm.TABLE_BITS,
        "MEM_END": table + table_size,
        "NUM_MODELS": len(models),
        "HASH_MUL": cm.HASH_MUL,
        "PRIOR": cm.PRIOR,
        "WEIGHTS": syms["__payload_start"] + offset,
    }

    # Deltas help smooth weight tables and hurt sparse ones; compare complete
    # images so the undelta loop pays for itself.
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        candidates = []
        for encoding, payload in (("plain", data), ("delta", coded)):
            stream = cm.compress(payload, models)
            path = os.path.join(tmp, encoding)
            symbols["WEIGHT_COUNT"] = size if encoding == "delta" else 0
            image = assemble("stub.S", PACKED_BASE, symbols,
                             {"models.bin": models_bin, "stream.bin": stream}, path)
            candidates.append((image, stream, encoding, path))
        image, stream, encoding, path = min(candidates, key=lambda c: len(c[0]))
        os.replace(path, args.output)

    # The decoder reads up to 4 bytes past the stream and must never read
    # memory it is overwriting.
    if PACKED_BASE + len(image) + 8 > syms["__payload_start"]:
        sys.exit("pack.py: packed image overlaps the payload area")
    if not image.endswith(models_bin + stream):
        sys.exit("pack.py: unexpected image layout")

    stub = len(image) - PACKED_HEADER_SIZE - len(models_bin) - len(stream)
    report = {
        "payload": len(data),
        "bss": syms["__bss_end"] - syms["__payload_end"],
        "elf_header": PACKED_HEADER_SIZE,
        "decoder": stub,
        "models": len(models_bin),
        "stream": len(stream),
        "total": len(image),
        "limit": args.limit,
        "model_list": models,
        "table_bits": cm.TABLE_BITS,
        "weight_encoding": encoding,
        "weight_offset": offset,
        "weight_count": size,
    }
    with open(os.path.join(build, "pack-report.json"), "w") as f:
        json.dump(report, f, indent=2)
    print_report(report, build)
    if len(image) > args.limit:
        sys.stderr.write(f"pack.py: ERROR: {len(image)} bytes exceeds the "
                         f"{args.limit}-byte limit by {len(image) - args.limit}\n")
        os.remove(args.output)
        sys.exit(1)


def print_report(r, build):
    raw = os.path.join(build, "t1n1-raw")
    pct = lambda n, d: f"{100.0 * n / d:5.1f}%"
    lines = [
        "t1n1 size report",
        "----------------------------------------------------------",
        f"  payload (flat code+data)    {r['payload']:6d} bytes  (+{r['bss']} bss, zero-filled)",
    ]
    if os.path.exists(raw):
        lines.append(f"  build/t1n1-raw              {os.path.getsize(raw):6d} bytes")
    lines += [
        f"  evaluation weights         {r['weight_count']:6d} s8 ({r['weight_encoding']})",
        "  build/t1n1 breakdown:",
        f"    ELF header                {r['elf_header']:6d}",
        f"    CM decoder stub           {r['decoder']:6d}",
        f"    model list ({len(r['model_list']):2d} models)    {r['models']:6d}",
        f"    compressed stream         {r['stream']:6d}  "
        f"({pct(r['stream'], r['payload'])} of payload)",
        f"  build/t1n1 total            {r['total']:6d} bytes  "
        f"= {pct(r['total'], r['limit'])} of the {r['limit']}-byte QR limit",
        f"  headroom                    {r['limit'] - r['total']:6d} bytes",
        "----------------------------------------------------------",
    ]
    print("\n".join(lines))


def cmd_size(args):
    path = os.path.join(args.build, "pack-report.json")
    if not os.path.exists(path):
        sys.exit("pack.py: no report yet - run `make` first")
    report = json.load(open(path))
    packed = os.path.join(args.build, "t1n1")
    if not os.path.exists(packed) or os.path.getsize(packed) != report["total"]:
        sys.exit("pack.py: build/t1n1 is stale - run `make` first")
    print_report(report, args.build)
    if report["total"] > report["limit"]:
        sys.exit(1)


def cmd_search(args):
    data = open(args.bin, "rb").read()
    elf = args.elf or os.path.splitext(args.bin)[0] + ".elf"
    if not args.plain and os.path.isfile(elf):
        data = cm.delta_weights(data, *weight_span(elf))
    print(f"searching models for {len(data)} bytes (this takes a few minutes)...")
    models = cm.search(data, max_models=args.max_models)
    print("models:", json.dumps(models))
    print(f"exact size with these models: {len(cm.compress(data, models))} bytes "
          f"(defaults: {len(cm.compress(data))})")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("raw", "packed"):
        p = sub.add_parser(name)
        p.add_argument("--elf", required=True, help="linked payload ELF (symbols)")
        p.add_argument("--bin", required=True, help="flat payload (objcopy -O binary)")
        p.add_argument("-o", "--output", required=True)
        if name == "packed":
            p.add_argument("--models", help='JSON list of [mask, weight] pairs')
            p.add_argument("--limit", type=int, default=QR_LIMIT,
                           help=f"maximum file size (default {QR_LIMIT}, QR 40-L)")
    p = sub.add_parser("size")
    p.add_argument("--build", default=os.path.join(ROOT, "build"))
    p = sub.add_parser("search")
    p.add_argument("--bin", required=True)
    p.add_argument("--elf", help="linked ELF (default: .elf next to --bin)")
    p.add_argument("--plain", action="store_true", help="search without weight deltas")
    p.add_argument("--max-models", type=int, default=12)
    args = ap.parse_args()
    {"raw": cmd_raw, "packed": cmd_packed, "size": cmd_size,
     "search": cmd_search}[args.cmd](args)


if __name__ == "__main__":
    main()
