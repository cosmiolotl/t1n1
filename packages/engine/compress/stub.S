/* decompress() of cm.py */
    .intel_syntax noprefix

    .text
    .globl _start

    /* Setup code sits in ELF fields Linux ignores; the Phdr overlaps the Ehdr. */
__elf_base:
    .byte   0x7f, 'E', 'L', 'F'
    .byte   2, 1, 1
_start:                             /* e_ident padding, 9 bytes */
    mov     edi, PAYLOAD_BASE
    push    rdi                     /* the final ret enters the payload */
    jmp     __stub_p2
    .org    0x10
    .short  2
    .short  62
    .long   1
    .quad   _start
    .quad   __elf_phdr - __elf_base
__stub_p2:                          /* e_shoff, e_flags, e_ehsize: 14 bytes */
    mov     esi, offset stream
    push    1
    pop     r9
    xor     r10d, r10d
    jmp     __stub_p2b
    .org    0x36
    .short  56
__elf_phdr:
    .short  1, 0                    /* e_phnum = 1 / PT_LOAD */
    .short  7, 0                    /* e_shnum = 7 / PF_R|W|X */
    .quad   0
    .quad   __elf_base
__stub_p2b:                         /* p_paddr, 8 bytes */
    mov     r11d, HASH_MUL
    jmp     next_byte
    .org    0x58
    .quad   __file_end - __elf_base
    .quad   MEM_END - __elf_base

next_byte:                          /* overlaps p_align */
    push    1
    pop     r12

next_bit:
normalize:
    mov     eax, r9d
    shr     eax, 24
    jnz     predict
    shl     r9d, 8
    shl     r10d, 8
    lodsb
    mov     r10b, al
    jmp     normalize

predict:
    push    rsi
    mov     esi, offset models
    push    PRIOR
    pop     rbx
    mov     ebp, ebx

model_loop:
    xor     eax, eax
    lodsb
    mov     edx, eax
    xchg    al, ah
    mov     ecx, edi
hash_loop:
    dec     ecx
    shr     edx, 1                  /* CF = byte [rcx] is in the context */
    jnc     hash_skip
    xor     al, [rcx]
    imul    eax, r11d
hash_skip:
    test    edx, edx
    jnz     hash_loop

    xor     eax, r12d
    imul    eax, r11d
    shr     eax, 32 - TABLE_BITS
    lea     eax, [rax * 2 + TABLE]
    push    rax                     /* popped by update_loop */

    xchg    eax, edx
    lodsb                           /* bit 7 = last model; shl ignores it */
    xchg    eax, ecx
    movzx   eax, byte ptr [rdx]
    movzx   edx, byte ptr [rdx + 1]
    cmp     eax, 1                  /* shift + 1 if either count is 0 */
    adc     cl, 0
    cmp     edx, 1
    adc     cl, 0
    shl     eax, cl
    add     ebx, eax
    shl     edx, cl
    add     ebp, edx
    test    cl, cl
    jns     model_loop

    add     ebx, ebp
    mov     eax, r9d
    mul     ebp
    div     ebx
    sub     r9d, eax
    sub     r10d, eax
    jnc     got_bit
    add     r10d, eax               /* bit 1: undo, sets CF */
    mov     r9d, eax
got_bit:
    sbb     eax, eax
    neg     eax

    push    NUM_MODELS
    pop     rcx
update_loop:
    pop     rdx
    inc     byte ptr [rdx + rax]    /* wraps mod 256, as in cm.py */
    xor     al, 1
    shr     byte ptr [rdx+rax], 1
    adc     byte ptr [rdx+rax], 0
    xor     al, 1
    loop    update_loop

    pop     rsi
    shr     al, 1                   /* CF = decoded bit, eax = 0 */
    adc     r12b, r12b              /* CF = leading 1, out after 8 bits */
    jnc     next_bit
    xchg    eax, r12d
    stosb
    /* One 64 KiB region (payload.ld): di is enough. */
    cmp     di, (PAYLOAD_END & 65535)
    jb      next_byte
    .if WEIGHT_COUNT
    /* Undo the delta coding of the eval table. */
    mov     di, (WEIGHTS & 65535)
    mov     cx, WEIGHT_COUNT        /* rcx = 0 here */
    xor     eax, eax
undelta:
    add     al, [rdi]
    stosb
    loop    undelta
    .endif
    ret

models:
    .incbin "models.bin"
stream:
    .incbin "stream.bin"
__file_end:
