/* The assembly already contains the ELF header: only resolve addresses at
 * IMAGE_BASE and write the bytes out verbatim. */
OUTPUT_FORMAT(binary)

SECTIONS
{
    . = IMAGE_BASE;
    .image : { *(.text) }
    /DISCARD/ : { *(*) }
}
