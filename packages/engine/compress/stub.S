/*
 * An exact transcription of decompress() in compress/cm.py.  The payload is
 * rebuilt at its link address and entered by `ret` with the kernel's rsp.
 * rdi out, r12b bit prefix, r9d range, r10d code, ebx s0, ebp s1, rsi stream.
 */
    .intel_syntax noprefix

    .text
    .globl _start

    /* Overlapped ELF64 header: decoder setup hides in fields Linux ignores
     * and the Phdr starts inside the Ehdr. */
__elf_base:
    .byte   0x7f, 'E', 'L', 'F'
    .byte   2, 1, 1
_start:                             /* e_ident padding (9 bytes) */
    mov     edi, PAYLOAD_BASE
    push    rdi                     /* the final ret enters the payload */
    jmp     __stub_p2
    .org    0x10
    .short  2
    .short  62
    .long   1
    .quad   _start
    .quad   __elf_phdr - __elf_base
__stub_p2:                          /* e_shoff, e_flags, e_ehsize (14 bytes) */
    mov     esi, offset stream
    push    1
    pop     r9
    xor     r10d, r10d
    jmp     __stub_p2b
    .org    0x36
    .short  56
__elf_phdr:
    .short  1, 0                    /* 0x38: e_phnum=1 / p_type=PT_LOAD    */
    .short  7, 0                    /* 0x3c: e_shnum=7 / p_flags=PF_R|W|X  */
    .quad   0
    .quad   __elf_base
__stub_p2b:                         /* p_paddr (8 bytes) */
    mov     r11d, HASH_MUL
    jmp     next_byte
    .org    0x58
    .quad   __file_end - __elf_base
    .quad   MEM_END - __elf_base

next_byte:                          /* 0x68: overlaps p_align              */
    push    1
    pop     r12                     /* c = 1: leading 1 bit marks the byte length */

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
    shr     edx, 1                  /* CF = "byte [rcx] is in the context" */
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
    push    rax                     /* slots stay on the stack for the update */

    xchg    eax, edx
    lodsb                           /* weight; bit 7 marks the last model  */
    xchg    eax, ecx                /* shl ignores bit 7 of cl */
    movzx   eax, byte ptr [rdx]
    movzx   edx, byte ptr [rdx + 1]
    cmp     eax, 1                  /* boost if either count is zero */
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
    add     r10d, eax               /* bit 1: undo (wraps: sets CF = 1)    */
    mov     r9d, eax
got_bit:
    sbb     eax, eax
    neg     eax

    push    NUM_MODELS
    pop     rcx
update_loop:
    pop     rdx
    inc     byte ptr [rdx + rax]    /* saturate the hit count at 255 */
    jnz     no_saturate
    dec     byte ptr [rdx + rax]
no_saturate:
    xor     al, 1
    shr     byte ptr [rdx+rax], 1
    adc     byte ptr [rdx+rax], 0
    xor     al, 1
    loop    update_loop

    pop     rsi
    shr     al, 1                   /* CF = decoded bit, eax = 0           */
    adc     r12b, r12b              /* shift in bit, leading 1 exits on #8 */
    jnc     next_bit
    xchg    eax, r12d
    stosb
    /* The payload sits in one 64 KiB region (payload.ld): compare di only. */
    cmp     di, (PAYLOAD_END & 65535)
    jb      next_byte
    .if WEIGHT_COUNT
    /* The eval table is delta coded for compression; undo that here. */
    mov     di, (WEIGHTS & 65535)
    mov     cx, WEIGHT_COUNT        /* loop left rcx = 0 */
    xor     eax, eax
undelta:
    add     al, [rdi]
    stosb
    loop    undelta
    .endif
    ret                             /* enter the payload with rsp restored */

models:
    .incbin "models.bin"
stream:
    .incbin "stream.bin"
__file_end:
