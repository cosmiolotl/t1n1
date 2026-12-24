/* 0x400078 = end of t1n1-raw's ELF header = where the t1n1 stub unpacks. */
ENTRY(_start)

SECTIONS
{
    /* `. = ...` would let input alignment move it. */
    .text 0x400078 : SUBALIGN(1) {
        __payload_start = .;
        KEEP(*(.text._start))          /* entry == base */
        /* Order found by trial: compresses best. */
        *(.text.search)
        *(.text.push_rep)
        *(.text.move_to_uci)
        *(.text.pos_hash)
        *(.text.hist_add)
        *(.rodata.uci_str)
        *(.rodata.PIECE_CHARS)
        *(.text.out)
        *(.text.elapsed)
        *(.text.pos_start)
        *(.text.attacked)
        *(.rodata.back_rank)
        *(.text.gen_moves)
        *(.text.evaluate)
        *(.text.hist_key)
        *(.text.eval_add)
        *(.text.eval_patk)
        *(.rodata.movegen)
        *(.text.eval_row3)
        *(.text .text.*)
        *(.rodata .rodata.*)
        *(.data .data.*)
        *(.eval_w)                     /* last: the stub undoes its delta coding */
        __payload_end = .;
    }

    .bss T1N1_GLOBALS (NOLOAD) : {
        KEEP(*(.bss.t1n1_globals))
        __globals_end = .;
        *(.bss .bss.*)
        *(COMMON)
        KEEP(*(.g_hist))               /* ucinewgame clears g_hist and g_tt as one block */
        KEEP(*(.g_tt))                 /* last: keeps other .bss in 0x41xxxx */
    }
    __bss_end = .;
    ASSERT(g_tt == g_hist + 0x2000000, "ucinewgame clears g_hist and g_tt together")
    ASSERT(g_globals == T1N1_GLOBALS, "g_globals must be first in .bss")
    ASSERT(_start == __payload_start, "decoder enters at payload base")
    ASSERT((__payload_start >> 16) == (__payload_end >> 16), "decoder uses 16-bit offsets")
    ASSERT(__payload_end <= T1N1_GLOBALS, "payload overlaps T1N1_GLOBALS")

    /DISCARD/ : {
        *(.comment) *(.note .note.*) *(.eh_frame .eh_frame_hdr)
        *(.gnu.hash) *(.hash) *(.dynsym) *(.dynstr) *(.interp)
    }
}
