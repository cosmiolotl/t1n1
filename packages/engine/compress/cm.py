"""
Context mixing and a 32-bit LZMA-style range coder, integer only.
stub.S mirrors decompress().

context: a 4-bit mask (bit j = the byte j + 1 back) and the bits decoded so
         far, hashed into one shared table; counters n0, n1 at slot, slot + 1
mix:     s_b = PRIOR + sum(n_b << weight), weight = popcount(mask) + 1,
         one more if n0 or n1 is 0; P(1) = s1 / (s0 + s1)
update:  n = (n + 1) mod 256 for both, then miss //= 2
stream:  bits are coded inverted; trailing zero bytes are dropped: the kernel
         zero-fills the page
"""

HASH_MUL = 0xE3AB9ADD
TABLE_BITS = 25
PRIOR = 7
MASK32 = 0xFFFFFFFF
HISTORY = 4

DEFAULT_MODELS = [2, 3, 5, 11, 0, 9, 6, 1]


def pack_models(models):
    """One mask per nibble, first model lowest."""
    if not 1 <= len(models) <= 8 or not models[-1]:
        raise ValueError("need 1..8 models, the last one nonzero")
    if any(not 0 <= m < 16 for m in models):
        raise ValueError("context masks must be 0..15")
    return sum(m << 4 * k for k, m in enumerate(models))


def history(data, i):
    """The bytes before data[i], nearest first."""
    return [data[i - 1 - j] if i > j else 0 for j in range(HISTORY)]


class _Model:
    def __init__(self, models):
        packed = pack_models(models)
        self.seeds = [packed >> 4 * k for k in range(len(models))]
        self.table = {}

    def predict(self, prev, c):
        s0 = s1 = PRIOR
        slots = []
        get = self.table.get
        for seed in self.seeds:
            mask = seed & 15
            weight = mask.bit_count() + 1
            h = seed ^ c << 8
            j = 0
            while True:
                if mask & 1:
                    h ^= prev[j]
                h = h * HASH_MUL & MASK32
                mask >>= 1
                j += 1
                if not mask:
                    break
            slot = h >> (32 - TABLE_BITS)
            slots.append(slot)
            a, b = get(slot, 0), get(slot + 1, 0)
            sh = weight + (a == 0 or b == 0)
            s0 += a << sh
            s1 += b << sh
        return s0, s1, slots

    def update(self, slots, bit):
        table = self.table
        for slot in reversed(slots):  # the stub pops slots in reverse
            for k in (slot, slot + 1):
                table[k] = table.get(k, 0) + 1 & 255
            table[slot + 1 - bit] >>= 1


class _RangeEncoder:
    # The decoder starts at range = 1 and reaches 2^24 after three bytes.
    # Starting at 2^24 makes the leading bytes 0: not emitted.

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
        # Value in [low, low + range) with the most trailing zeros: dropped below.
        for k in (32, 24, 16, 8, 0):
            v = -(-self.low >> k) << k
            if v < self.low + self.range:
                break
        self.low = v
        for _ in range(5):
            self._shift_low()
        # Virtual leading bytes: the initial cache and low's top byte.
        assert self.out[:2] == b"\0\0", "virtual leading bytes must be 0"
        out = self.out[2:]
        while out and out[-1] == 0:
            out.pop()
        return bytes(out)


def compress(data, models=DEFAULT_MODELS):
    data = bytes(data)
    model = _Model(models)
    rc = _RangeEncoder()
    for i, byte in enumerate(data):
        prev = history(data, i)
        c = 1
        for k in range(7, -1, -1):
            bit = ~byte >> k & 1
            s0, s1, slots = model.predict(prev, c)
            rc.encode(bit, s0, s1)
            model.update(slots, bit)
            c = c * 2 + 1 - bit
    stream = rc.finish()
    if decompress(stream, len(data), models) != data:
        raise AssertionError("CM round-trip failed (compressor bug)")
    return stream


def decompress(stream, n, models=DEFAULT_MODELS):
    model = _Model(models)
    pos = 0
    out = bytearray()
    rng, code = 1, 0
    for i in range(n):
        prev = history(out, i)
        c = 1
        while c < 256:
            while rng < 1 << 24:
                rng <<= 8
                code = ((code << 8) & MASK32) | (stream[pos] if pos < len(stream) else 0)
                pos += 1
            s0, s1, slots = model.predict(prev, c)
            bound = rng * s1 // (s0 + s1)
            if code < bound:
                bit, rng = 1, bound
            else:
                bit, code, rng = 0, code - bound, rng - bound
            model.update(slots, bit)
            c = c * 2 + 1 - bit
        out.append(c & 0xFF)
    return bytes(out)


def _mask_stats(data, mask):
    # Exact contexts instead of hashes: faster, ignores collisions.
    n0s, n1s = [], []
    t0, t1 = {}, {}
    for i, byte in enumerate(data):
        ctx = tuple(b for j, b in enumerate(history(data, i)) if mask >> j & 1)
        c = 1
        for k in range(7, -1, -1):
            bit = (byte >> k) & 1
            key = (ctx, c)
            a, b = t0.get(key, 0), t1.get(key, 0)
            n0s.append(a)
            n1s.append(b)
            a, b = a + 1 & 255, b + 1 & 255
            t0[key], t1[key] = (a >> 1, b) if bit else (a, b >> 1)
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


def search(data, log=print):
    data = bytes(data)
    bits = [(byte >> k) & 1 for byte in data for k in range(7, -1, -1)]
    contrib = [_contrib(_mask_stats(data, m), m.bit_count() + 1) for m in range(16)]

    def add(sums, mask, sign=1):
        return [[x + sign * y for x, y in zip(s, a)] for s, a in zip(sums, contrib[mask])]

    def best_mask(sums):
        return min((_cost_bits(bits, *add(sums, m)), m) for m in range(16))

    chosen = []
    sums = [[PRIOR] * len(bits)] * 2
    while len(chosen) < 8:
        best, mask = best_mask(sums)
        chosen.append(mask)
        sums = add(sums, mask)
        log(f"  + mask {mask:#03x}: ~{best / 8:.0f} bytes")
    improved = True
    while improved:
        improved = False
        for k, old in enumerate(chosen):
            rest = add(sums, old, -1)
            cost, mask = best_mask(rest)
            if cost < best:
                best, chosen[k], improved = cost, mask, True
                sums = add(rest, mask)
    chosen.sort()  # a nonzero mask must come last
    log(f"  search result: ~{best / 8:.0f} bytes")
    return chosen
