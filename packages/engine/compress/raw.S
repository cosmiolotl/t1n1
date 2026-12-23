    .include "elf.inc"

    .text
    ELF_HEADER PAYLOAD_ENTRY, __file_end, MEM_END

payload:
    .if payload - __elf_base != PAYLOAD_BASE - 0x400000
    .error "payload is not at its link address"
    .endif
    .incbin "payload.bin"
__file_end:
