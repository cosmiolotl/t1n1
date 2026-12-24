/* The assembly contains the ELF header: emit the bytes verbatim. */
OUTPUT_FORMAT(binary)

SECTIONS
{
    . = IMAGE_BASE;
    .image : { *(.text) }
    /DISCARD/ : { *(*) }
}
