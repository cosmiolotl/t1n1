/*
 * 0x400078 follows the 120-byte ELF header of t1n1-raw at 0x400000, and is
 * also where the t1n1 stub (mapped at 0x3ff000) unpacks the payload.  .bss
 * costs no file bytes: p_memsz extends past the file image.
 */
ENTRY(_start)

SECTIONS
{
    /* An explicit address, not `. = ...`, so input alignment cannot move it. */
    .text 0x400078 : SUBALIGN(1) {
        __payload_start = .;
        KEEP(*(.text._start))          /* entry point first: entry == base */
        *(.text .text.*)
        *(.rodata .rodata.*)
        *(.data .data.*)
        *(.eval_w)                     /* weights last: clean split & undelta */
        __payload_end = .;
    }

    /* g_globals sits at the constant T1N1_GLOBALS (see src/engine.h). */
    .bss T1N1_GLOBALS (NOLOAD) : {
        KEEP(*(.bss.t1n1_globals))
        __globals_end = .;
        KEEP(*(.bss.g_caps_only))      /* reached as G + 1 (src/engine.c) */
        *(.bss .bss.*)
        *(COMMON)
        *(.g_tt)                       /* largest array last so other .bss stays in 0x41xxxx */
    }
    __bss_end = .;
    ASSERT(g_globals == T1N1_GLOBALS, "g_globals must be first in .bss")
    ASSERT(g_caps_only == __globals_end, "g_caps_only must follow g_globals")
    ASSERT(_start == __payload_start, "decoder enters at payload base")
    ASSERT((__payload_start >> 16) == (__payload_end >> 16), "decoder uses 16-bit offsets")
    ASSERT(__payload_end <= T1N1_GLOBALS, "payload overlaps T1N1_GLOBALS")

    /DISCARD/ : {
        *(.comment) *(.note .note.*) *(.eh_frame .eh_frame_hdr)
        *(.gnu.hash) *(.hash) *(.dynsym) *(.dynstr) *(.interp)
    }
}
