/* decompress() of cm.py */
    .intel_syntax noprefix

    .text
    .globl _start

    /* Code sits in ELF fields Linux ignores; the Phdr overlaps the Ehdr. */
    /* execve zeroes the registers: rbx, rbp and r10 start at 0. */
__elf_base:
    .byte   0x7f, 'E', 'L', 'F'
    .byte   2, 1, 1
_start:                             /* e_ident padding, 9 bytes */
    mov     edi, PAYLOAD_BASE
    inc     ebp
    jmp     __stub_p2
    .org    0x10
    .short  2
    .short  62
    .long   1
    .quad   _start
    .quad   __elf_phdr - __elf_base
__stub_p2:                          /* e_shoff, e_flags, e_ehsize: 14 bytes */
    mov     esi, offset stream
    push    rdi                     /* the final ret enters the payload */
    jmp     __stub_p3
predict:
    push    PRIOR
    pop     r8
    jmp     __predict_p2
    .org    0x36
    .short  56
__elf_phdr:
    .short  1, 0                    /* e_phnum = 1 / PT_LOAD */
    .short  7, 0                    /* e_shnum = 7 / PF_R|W|X */
    .quad   0
    .quad   __elf_base
__load_p2:                          /* p_paddr, 8 bytes */
    movzx   edx, byte ptr [rdx + 1]
    cmp     al, 1
    jmp     __load_p3
    .org    0x58
    .quad   __file_end - __elf_base
    .quad   MEM_END - __elf_base

__predict_p2:                       /* overlaps p_align */
    mov     r9d, MODELS             /* one context mask per nibble */
    mov     r12d, r8d
model_loop:
    mov     edx, r9d
    mov     eax, edx
    and     edx, 15
    xor     ah, bl
    popcnt  ecx, edx                /* weight = popcount + 1 */
    push    rdi
hash_loop:
    dec     edi
    shr     edx, 1
    jnc     1f
    xor     al, [rdi]
1:  imul    eax, eax, HASH_MUL
    test    edx, edx
    jnz     hash_loop
    pop     rdi
    shr     eax, HASH_SHIFT
    bts     eax, TABLE_BIT
    push    rax
    xchg    eax, edx
    movzx   eax, byte ptr [rdx]
    jmp     __load_p2
__stub_p3:                          /* trampolines: keep the jumps short */
    jmp     next_byte
__predict:
    jmp     predict
__load_p3:
    adc     cl, 1
    cmp     edx, 1
    adc     cl, 0
    shl     eax, cl
    add     r8d, eax
    shl     edx, cl
    add     r12d, edx
    shr     r9d, 4
    jnz     model_loop

    add     r8d, r12d
    mov     eax, ebp
    mul     r12d
    div     r8d
    sub     ebp, eax
    sub     r10d, eax
    jnc     got_bit
    add     r10d, eax
    mov     ebp, eax
got_bit:
    sbb     eax, eax
    inc     eax                     /* bit = the counter that missed */
    mov     cl, NUM_MODELS
update_loop:
    pop     rdx
    inc     byte ptr [rdx]
    inc     byte ptr [rdx + 1]
    shr     byte ptr [rdx + rax], 1
    loop    update_loop
    shr     al, 1
    adc     bl, bl
    jnc     normalize
    xchg    eax, ebx
    stosb
    cmp     di, (PAYLOAD_END & 65535)
    jae     done
next_byte:
    inc     ebx
normalize:
    mov     eax, ebp
    shr     eax, 24
    jnz     __predict
    shl     ebp, 8
    shl     r10d, 8
    lodsb
    mov     r10b, al
    jmp     normalize
done:
    ret
stream:
    .incbin "stream.bin"
__file_end:
