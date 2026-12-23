/* Elf64_Ehdr + one PT_LOAD Elf64_Phdr mapping the whole file RWX.  The image
 * is linked at its base, so label differences are file offsets. */
.macro ELF_HEADER entry, file_end, mem_end
__elf_base:
    .byte   0x7f, 'E', 'L', 'F'
    .byte   2
    .byte   1
    .byte   1
    .byte   0
    .quad   0
    .short  2
    .short  62
    .long   1
    .quad   \entry
    .quad   __elf_phdr - __elf_base
    .quad   0
    .long   0
    .short  64
    .short  56
    .short  1
    .short  0, 0, 0
__elf_phdr:
    .long   1
    .long   7
    .quad   0
    .quad   __elf_base
    .quad   __elf_base
    .quad   \file_end - __elf_base
    .quad   \mem_end - __elf_base
    .quad   0x1000
__elf_header_end:
    .if __elf_header_end - __elf_base != 120
    .error "ELF header must be exactly 120 bytes"
    .endif
.endm
