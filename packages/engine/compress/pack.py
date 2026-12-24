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
TABLE_BIT = 27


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


def weight_count(elf):
    for line in run(["nm", "-S", elf]).splitlines():
        fields = line.split()
        if len(fields) == 4 and fields[3] == "g_eval_w":
            return int(fields[1], 16)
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
    build = os.path.dirname(os.path.abspath(args.output))
    if syms["__bss_end"] > 1 << TABLE_BIT:
        sys.exit("pack.py: .bss overlaps the decoder's table")
    stream = cm.compress(data, models)
    image = assemble("stub.S", PACKED_BASE, {
        "PAYLOAD_BASE": syms["__payload_start"],
        "PAYLOAD_END": syms["__payload_end"],
        "TABLE_BIT": TABLE_BIT,
        "MEM_END": (1 << TABLE_BIT) + (1 << cm.TABLE_BITS) + 1,
        "MODELS": cm.pack_models(models),
        "NUM_MODELS": len(models),
        "HASH_SHIFT": 32 - cm.TABLE_BITS,
        "HASH_MUL": cm.HASH_MUL,
        "PRIOR": cm.PRIOR,
    }, {"stream.bin": stream}, args.output)

    # The decoder reads up to 4 bytes past the stream: keep them off its output.
    if PACKED_BASE + len(image) + 8 > syms["__payload_start"]:
        sys.exit("pack.py: packed image overlaps the payload area")
    if not image.endswith(stream):
        sys.exit("pack.py: unexpected image layout")

    stub = len(image) - PACKED_HEADER_SIZE - len(stream)
    report = {
        "payload": len(data),
        "bss": syms["__bss_end"] - syms["__payload_end"],
        "elf_header": PACKED_HEADER_SIZE,
        "decoder": stub,
        "stream": len(stream),
        "total": len(image),
        "limit": args.limit,
        "model_list": models,
        "table_bits": cm.TABLE_BITS,
        "weight_count": weight_count(args.elf),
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
        f"  evaluation weights         {r['weight_count']:6d} s8",
        "  build/t1n1 breakdown:",
        f"    ELF header                {r['elf_header']:6d}",
        f"    CM decoder stub           {r['decoder']:6d}",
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
    print(f"searching models for {len(data)} bytes (this takes a minute)...")
    models = cm.search(data)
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
            p.add_argument("--models", help='JSON list of 4-bit context masks')
            p.add_argument("--limit", type=int, default=QR_LIMIT,
                           help=f"maximum file size (default {QR_LIMIT}, QR 40-L)")
    p = sub.add_parser("size")
    p.add_argument("--build", default=os.path.join(ROOT, "build"))
    p = sub.add_parser("search")
    p.add_argument("--bin", required=True)
    args = ap.parse_args()
    {"raw": cmd_raw, "packed": cmd_packed, "size": cmd_size,
     "search": cmd_search}[args.cmd](args)


if __name__ == "__main__":
    main()
