"""
Crinkler-style context mixing: on ~3 KB of x86 code it beats LZ77 by 10-15 %
with a ~200-byte decoder.  compress/stub.S implements decompress() step for
step, so everything is integer arithmetic.

Model
=====
Each model k has a `mask` (which of the previous 8 bytes form its context:
bit j set = include the byte j+1 positions back) and a `weight` (a shift).

For every bit, with c = the bits of the current byte decoded so far plus a
leading 1 (1..255):

    h = mask << 8
    for j in 0..7 while (mask >> j) != 0:
        if mask bit j:  h = ((h ^ prev_byte[j+1]) * HASH_MUL) mod 2^32
    h    = ((h ^ c) * HASH_MUL) mod 2^32
    slot = h >> (32 - TABLE_BITS)        # one shared table of (n0, n1) bytes

    n0, n1 = table[slot]                  # how often 0 / 1 followed this context
    shift  = weight + (1 if n0 == 0 or n1 == 0 else 0)   # "deterministic" boost
    s0 += n0 << shift ; s1 += n1 << shift                 # s0 = s1 = PRIOR initially

    P(bit = 1) = s1 / (s0 + s1)

After the bit y is known, every model's counter is updated:

    n_y     = min(n_y + 1, 255)
    n_(1-y) = (n_(1-y) + 1) // 2        (halve, rounding up)

Range coder (LZMA-style, 32-bit, MSB-first bytes)
=================================================
Decoder state: range, code (code < range).  Per bit:

    while range < 2^24:  range <<= 8 ; code = code << 8 | next_byte
    bound = range * s1 // (s0 + s1)               # x86: mul + div
    if code < bound:  bit = 1 ; range = bound
    else:             bit = 0 ; code -= bound ; range -= bound

The decoder starts with range = 1, code = 0.  Bytes past the end of the
stream read as zero (the kernel zero-fills the rest of the page), so the
encoder flushes the shortest value it can and drops trailing zero bytes.
"""

HASH_MUL = 0x9E3779B1
TABLE_BITS = 24
PRIOR = 5
MASK32 = 0xFFFFFFFF

DEFAULT_MODELS = [
    (0x01, 2), (0x00, 0), (0x02, 1), (0x03, 3),
    (0x04, 0), (0x09, 3), (0x05, 2), (0x06, 1),
]


def delta_weights(data, offset, size, *, inverse=False):
    # The first weight is its own delta, so the decoder needs no context
    # outside the table.
    if offset < 0 or size <= 0 or offset + size > len(data):
        raise ValueError("weight table outside payload")
    out = bytearray(data)
    for i in range(offset + 1, offset + size):
        out[i] = (data[i] + out[i - 1] if inverse else data[i] - data[i - 1]) & 255
    return bytes(out)


def _byte_hashes(data, models):
    n = len(data)
    padded = bytes(8) + bytes(data)          # bytes before the start read as 0
    out = []
    for i in range(n):
        row = []
        for mask, _ in models:
            h = mask << 8
            j = 0
            m = mask
            while m:
                if m & 1:
                    h = ((h ^ padded[8 + i - 1 - j]) * HASH_MUL) & MASK32
                m >>= 1
                j += 1
            row.append(h)
        out.append(row)
    return out


class _Model:
    def __init__(self, models):
        if not 1 <= len(models) <= 255:
            raise ValueError("need 1..255 models")
        self.models = list(models)
        self.n0 = {}
        self.n1 = {}

    def predict(self, hashes, c):
        s0 = s1 = PRIOR
        slots = []
        shift_down = 32 - TABLE_BITS
        for (mask, weight), h in zip(self.models, hashes):
            slot = (((h ^ c) * HASH_MUL) & MASK32) >> shift_down
            slots.append(slot)
            a = self.n0.get(slot, 0)
            b = self.n1.get(slot, 0)
            sh = weight + (1 if a == 0 or b == 0 else 0)
            s0 += a << sh
            s1 += b << sh
        return s0, s1, slots

    def update(self, slots, bit):
        hit, miss = (self.n1, self.n0) if bit else (self.n0, self.n1)
        for slot in reversed(slots):     # the stub pops slots in reverse
            v = hit.get(slot, 0)
            hit[slot] = 255 if v == 255 else v + 1
            v = miss.get(slot, 0)
            if v > 1:
                miss[slot] = (v + 1) >> 1


class _RangeEncoder:
    # The decoder starts at range = 1, so its first normalisations load three
    # bytes and leave range = 2^24.  Starting here at 2^24 makes the bytes
    # above always 0, so they need not be emitted.

    def __init__(self):
        self.low = 0
        self.range = 1 << 24
        self.cache = 0
        self.cache_size = 1
        self.out = bytearray()

    def encode(self, bit, s0, s1):
        bound = self.range * s1 // (s0 + s1)
        if bit:
            self.range = bound
        else:
            self.low += bound
            self.range -= bound
        while self.range < 1 << 24:
            self.range <<= 8
            self._shift_low()

    def _shift_low(self):
        if self.low < 0xFF000000 or self.low >= 1 << 32:
            carry = self.low >> 32
            temp = self.cache
            while True:
                self.out.append((temp + carry) & 0xFF)
                temp = 0xFF
                self.cache_size -= 1
                if not self.cache_size:
                    break
            self.cache = (self.low >> 24) & 0xFF
        self.cache_size += 1
        self.low = (self.low & 0x00FFFFFF) << 8

    def finish(self):
        # Any value in [low, low + range) identifies the stream; pick the one
        # with the most trailing zero bits (bytes past the end read as 0).
        for k in (32, 24, 16, 8, 0):
            v = -(-self.low >> k) << k
            if v < self.low + self.range:
                break
        self.low = v
        for _ in range(5):
            self._shift_low()
        # Drop the two virtual leading bytes: the initial cache and low's top
        # byte (all values stay below 2^24 of the initial scale).
        assert self.out[:2] == b"\0\0", "virtual leading bytes must be 0"
        out = self.out[2:]
        while out and out[-1] == 0:
            out.pop()
        return bytes(out)


def compress(data, models=DEFAULT_MODELS):
    data = bytes(data)
    model = _Model(models)
    hashes = _byte_hashes(data, models)
    rc = _RangeEncoder()
    for i, byte in enumerate(data):
        c = 1
        for k in range(7, -1, -1):
            bit = (byte >> k) & 1
            s0, s1, slots = model.predict(hashes[i], c)
            rc.encode(bit, s0, s1)
            model.update(slots, bit)
            c = c * 2 + bit
    stream = rc.finish()
    if decompress(stream, len(data), models) != data:
        raise AssertionError("CM round-trip failed (compressor bug)")
    return stream


def decompress(stream, n, models=DEFAULT_MODELS):
    """A line-by-line model of compress/stub.S."""
    model = _Model(models)
    pos = 0
    out = bytearray()
    rng, code = 1, 0
    for i in range(n):
        row = []
        for mask, _ in models:
            h, j, m = mask << 8, 0, mask
            while m:
                if m & 1:
                    prev = out[i - 1 - j] if i - 1 - j >= 0 else 0
                    h = ((h ^ prev) * HASH_MUL) & MASK32
                m >>= 1
                j += 1
            row.append(h)
        c = 1
        while c < 256:
            while rng < 1 << 24:
                rng <<= 8
                code = ((code << 8) & MASK32) | (stream[pos] if pos < len(stream) else 0)
                pos += 1
            s0, s1, slots = model.predict(row, c)
            bound = rng * s1 // (s0 + s1)
            if code < bound:
                bit, rng = 1, bound
            else:
                bit, code, rng = 0, code - bound, rng - bound
            model.update(slots, bit)
            c = c * 2 + bit
        out.append(c & 0xFF)
    return bytes(out)


def _mask_stats(data, mask):
    # Exact contexts instead of hashing: ignoring collisions is fast and
    # very close.
    n0s, n1s = [], []
    t0, t1 = {}, {}
    for i, byte in enumerate(data):
        ctx = tuple(data[i - 1 - j] if i - 1 - j >= 0 else 0
                    for j in range(8) if mask >> j & 1)
        c = 1
        for k in range(7, -1, -1):
            bit = (byte >> k) & 1
            key = (ctx, c)
            a, b = t0.get(key, 0), t1.get(key, 0)
            n0s.append(a)
            n1s.append(b)
            if bit:
                t1[key] = 255 if b == 255 else b + 1
                t0[key] = (a + 1) >> 1
            else:
                t0[key] = 255 if a == 255 else a + 1
                t1[key] = (b + 1) >> 1
            c = c * 2 + bit
    return n0s, n1s


def _contrib(stats, weight):
    n0s, n1s = stats
    a0 = [a << (weight + (1 if a == 0 or b == 0 else 0)) for a, b in zip(n0s, n1s)]
    a1 = [b << (weight + (1 if a == 0 or b == 0 else 0)) for a, b in zip(n0s, n1s)]
    return a0, a1


def _cost_bits(bits, S0, S1):
    import math
    log2 = math.log2
    total = 0.0
    for y, s0, s1 in zip(bits, S0, S1):
        total -= log2((s1 if y else s0) / (s0 + s1))
    return total


def search(data, max_models=12, weights=range(0, 7), log=print):
    data = bytes(data)
    bits = [(byte >> k) & 1 for byte in data for k in range(7, -1, -1)]
    masks = [m for m in range(256) if bin(m).count("1") <= 4] + [0xFF]
    cache = {}

    def contrib(mask, w):
        if (mask, w) not in cache:
            if (mask, -1) not in cache:
                cache[(mask, -1)] = _mask_stats(data, mask)
            cache[(mask, w)] = _contrib(cache[(mask, -1)], w)
        return cache[(mask, w)]

    def sums(models):
        S0 = [PRIOR] * len(bits)
        S1 = [PRIOR] * len(bits)
        for m, w in models:
            a0, a1 = contrib(m, w)
            S0 = [x + y for x, y in zip(S0, a0)]
            S1 = [x + y for x, y in zip(S1, a1)]
        return S0, S1

    chosen = []
    best = _cost_bits(bits, *sums(chosen))
    while len(chosen) < max_models:
        S0, S1 = sums(chosen)
        cand = None
        for m in masks:
            if any(m == cm for cm, _ in chosen):
                continue
            for w in weights:
                a0, a1 = contrib(m, w)
                c = _cost_bits(bits, [x + y for x, y in zip(S0, a0)],
                               [x + y for x, y in zip(S1, a1)])
                if cand is None or c < cand[0]:
                    cand = (c, m, w)
        # Each model costs 2 header bytes (16 bits); require a real gain.
        if cand is None or cand[0] > best - 24:
            break
        best = cand[0]
        chosen.append((cand[1], cand[2]))
        log(f"  + mask {cand[1]:#04x} weight {cand[2]}: ~{best / 8:.0f} bytes")

        for idx in range(len(chosen)):
            for w in weights:
                trial = list(chosen)
                trial[idx] = (trial[idx][0], w)
                c = _cost_bits(bits, *sums(trial))
                if c < best:
                    best, chosen = c, trial
    log(f"  search result: ~{best / 8:.0f} bytes with {len(chosen)} models")
    return chosen
