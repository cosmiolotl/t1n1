    .intel_syntax noprefix

    .equ POS_SIDE,   0x78           /* struct Position */
    .equ POS_EP,     0x79
    .equ NO_SQUARE,  0x88
    .equ COLOR_MASK, 24
    .equ UNMOVED,    32
    .equ KING,       3
    .equ KNIGHT,     4
    .equ QUEEN,      7
    .equ CH_MOVE,    122            /* struct Child */
    .equ CH_SC,      126

/* Writes each pseudo-legal move as a whole child position: no make/unmake.
 * The caller tests legality with attacked(child).  edx = 1: captures and promotions only. */
    .section .text.gen_moves,"ax",@progbits
    .globl gen_moves
    .type  gen_moves,@function
gen_moves:
    push    rbx
    push    rbp
    push    rdx
    mov     rbx, rdi
    mov     rdi, rsi
    xor     ebp, ebp

.Lg_sq:
    movzx   eax, byte ptr [rbx + rbp]
    test    al, [rbx + POS_SIDE]
    jz      .Lg_next
    and     al, 7
    mov     cl, al
    movzx   esi, byte ptr [O - 1 + rax]
    add     esi, offset D
.Lg_dir:
    lodsb
    movsx   r8d, al
    mov     edx, ebp
    xor     r9d, r9d
    test    al, al
    jnz     .Lg_step
.Lg_next:
    add     ebp, 9                  /* (sq + 9) & ~8 skips the 0x88 gap */
    and     ebp, -9
    cmp     ebp, 0x78
    jb      .Lg_sq
    xchg    rax, rdi
    pop     rdx
    pop     rbp
    pop     rbx
    ret

.Lg_castle:
    mov     ch, [rbx + rbp]
    test    ch, UNMOVED
    jz      .Lg_dir
    xor     ch, 5                   /* KING ^ 5 = ROOK, UNMOVED kept */
    mov     eax, edx
1:  add     eax, r8d
    test    al, 0x88
    jnz     .Lg_dir
    cmp     byte ptr [rbx + rax], 0
    jz      1b
    cmp     [rbx + rax], ch
    jne     .Lg_dir
    mov     r9d, edx
    mov     r11d, eax

.Lg_step:
    add     edx, r8d
    test    dl, 0x88
    jnz     .Lg_dir
    mov     eax, edx
    mov     ch, [rbx + rdx]
    xor     r10d, r10d
    cmp     cl, KING
    jae     .Lg_own
    lea     r10d, [rdx - 16]        /* unsigned to - 16 >= 96: rank 1 or 8 */
    cmp     r10b, 96
    sbb     r10d, r10d
    not     r10d
    and     r10d, QUEEN
    test    r8b, 1                  /* odd step = diagonal */
    jnz     1f
    test    ch, ch
    jnz     .Lg_dir
    jmp     .Lg_filter
1:  cmp     al, [rbx + POS_EP]
    jne     2f
    xor     al, 16                  /* ep victim = square ^ 16 */
    mov     ch, [rbx + rax]
2:  test    ch, ch
    jz      .Lg_dir
.Lg_own:
    test    ch, [rbx + POS_SIDE]
    jnz     .Lg_dir

.Lg_filter:
    cmp     ch, [rsp]
    jae     .Lg_emit
    test    r10d, r10d
    jz      .Lg_after

/* r10d counts 7..4: one child per promotion piece. */
.Lg_emit:
    push    rsi
    push    rcx
    push    32                      /* sizeof(Child) / 4 */
    pop     rcx
    mov     rsi, rbx
    rep     movsd
    pop     rcx
    mov     byte ptr [rdi - 128 + rax], 0
    xor     byte ptr [rdi - 128 + POS_SIDE], COLOR_MASK
    mov     byte ptr [rdi - 128 + POS_EP], NO_SQUARE
    lea     eax, [rbp + r8]
    cmp     eax, edx
    je      1f
    cmp     cl, KING
    jae     1f
    mov     [rdi - 128 + POS_EP], al
1:  mov     al, [rbx + rbp]
    and     al, 31                  /* drop UNMOVED */
    test    r10d, r10d
    jz      2f
    and     al, COLOR_MASK
    or      al, r10b
2:  mov     [rdi - 6], ebp          /* Child.m: from */
    mov     [rdi - 5], dl           /* to */
    mov     [rdi - 4], r10b         /* promo */
    mov     [rdi - 3], ch           /* captured */
    mov     [rdi - 128 + rdx], al
    mov     byte ptr [rdi - 128 + rbp], 0
    test    r9d, r9d
    jz      4f
    /* Kings on from, through and to: one attacked() call tests all three. */
    mov     [rdi - 128 + rbp], al
    mov     [rdi - 128 + r9], al
    push    rcx
    push    rax
    push    r9
    push    r11
    add     rdi, -128
    call    attacked
    test    eax, eax
    pop     r11
    pop     r9
    pop     rax
    pop     rcx
    jnz     3f
    xor     al, 5
    mov     [rdi + r9], al
    mov     byte ptr [rdi + rbp], 0
    mov     byte ptr [rdi + r11], 0
    sub     rdi, -128
3:  xor     r10d, r10d
4:  pop     rsi
    mov     eax, edx
    dec     r10d
    cmp     r10d, KNIGHT
    jge     .Lg_emit

.Lg_after:
    test    ch, ch
    jnz     .Lg_dir
    cmp     cl, KNIGHT
    ja      .Lg_step
    lea     eax, [rbp + r8]
    cmp     eax, edx
    jne     .Lg_dir
    cmp     cl, KING
    jae     .Lg_castle
    test    r8b, 1
    jnz     .Lg_dir
    lea     eax, [rbp - 32]         /* unsigned from - 32 >= 64: rank 2 or 7 */
    cmp     al, 64
    jae     .Lg_step
    jmp     .Lg_dir

    .section .text.attacked,"ax",@progbits
/* Scans outward from every enemy king: castling places three. */
    .globl attacked
    .type  attacked,@function
attacked:
    movzx   r11d, byte ptr [rdi + POS_SIDE]
    mov     r8d, r11d
    xor     r8b, COLOR_MASK | KING
    push    0x77                    /* h8 */
    pop     rcx
.La_king:
    mov     al, [rdi + rcx]
    xor     al, r8b
    test    al, 31                  /* ignore UNMOVED */
    jz      .La_found
.La_nk:
    dec     ecx
    test    cl, 8
    jz      .La_king
    sub     ecx, 8                  /* skip the 0x88 gap */
    jns     .La_king
    xor     eax, eax
    ret
.La_found:
    mov     esi, offset D
.La_dir:
    lodsb
    movsx   r9d, al
    mov     edx, ecx
    test    al, al
    jnz     .La_step
    cmp     esi, offset D + 9
    jne     .La_nk
    add     esi, 5                  /* knight steps done: D + 14, K/Q rays */
    jmp     .La_dir
.La_step:
    add     edx, r9d
    test    dl, 0x88
    jnz     .La_dir
    mov     al, [rdi + rdx]
    and     al, 31                  /* ignore UNMOVED */
    cmp     esi, offset D + 9
    ja      1f
    sub     al, r11b
    cmp     al, KNIGHT
    jne     .La_dir
.La_hit:
    push    1
    pop     rax
    ret
1:  test    al, al
    jz      .La_step
    sub     al, r11b
    cmp     al, QUEEN
    ja      .La_dir
    je      .La_hit
    cmp     esi, offset D + 19      /* CF = orthogonal ray */
    sbb     r10d, r10d
    add     r10d, eax               /* ROOK - 1 = BISHOP - 0 = 5 */
    cmp     r10b, 5
    je      .La_hit
    sub     edx, r9d
    cmp     edx, ecx
    jne     .La_dir
    cmp     al, KING
    je      .La_hit
    ja      .La_dir
    cmp     esi, offset D + 19
    jb      .La_dir
    bt      r9d, 31                 /* pawn 1 (white) or 2 (black), + 1 if step < 0 */
    adc     al, 0
    cmp     al, 2
    je      .La_hit
    jmp     .La_dir

/* GCC would write these sections to the file as zeros; @nobits does not. */
    .section .g_hist,"aw",@nobits
    .balign 64
    .globl g_hist
g_hist:
    .zero   0x2000000               /* 4096 * 4096 * 2 */
    .section .g_tt,"aw",@nobits
    .balign 64
    .globl g_tt
g_tt:
    .zero   0x4000000               /* (1 << TT_BITS) * 16 */

    .section .note.GNU-stack,"",@progbits

    .section .rodata.movegen,"a",@progbits
O:
    .byte 23, 27, 14, 0, 18, 9      /* Q reads D[0] = 14; B (18) is the tail of K/Q (14) */
D:
    .byte  14, -14,  18, -18,  31, -31,  33, -33,   0  /* 0: N */
    .byte   1,  -1,  16, -16,   0   /* 9: R */
    .byte   1,  -1,  16, -16,  15,  17, -15, -17,   0  /* 14: K/Q; 18: B */
    .byte  16,  15,  17,   0        /* 23: WP */
    .byte -16, -15, -17,   0        /* 27: BP */

    .section .text.move_to_uci,"ax",@progbits
    .globl move_to_uci
    .type move_to_uci,@function
move_to_uci:
    mov     edx, edi
    mov     rdi, rsi
    cmp     dl, dh
    jne     1f
    mov     eax, 0x30303030         /* "0000" */
    stosd
    jmp     3f
1:  push    2
    pop     rcx
2:  mov     eax, edx
    mov     ah, al
    shr     ah, 4
    and     al, 7
    add     ax, 0x3161              /* 'a' | '1' << 8 */
    stosw
    shr     edx, 8
    loop    2b
    movzx   eax, dl
    test    al, al
    jz      3f
    mov     al, [PIECE_CHARS + 8 + rax]
    stosb
3:  mov     word ptr [rdi], 10      /* '\n', 0 */
#if defined(T1N1_PERFT) || defined(T1N1_TUNE) || defined(T1N1_HOST)
    sub     rdi, rsi
    mov     eax, edi
#endif
    ret

#if !defined(T1N1_TUNE) && !defined(T1N1_HOST)
#ifdef T1N1_PARAMS
#include T1N1_PARAMS
#else
#include "params.h"
#endif

/* r13 = phase | bishop seen: bit 9 white, bit 18 black
 * r11 = own pawn (9/18), ^ 27 = enemy pawn, & 24 = own colour */
    .equ EVAL_HALF, 282             /* EVAL_HALF_PARAMS */

    .section .text.evaluate,"ax",@progbits
    .globl evaluate
    .type  evaluate,@function
evaluate:                           /* clobbers rbp: search reloads it */
#ifdef T1N1_PERFT
    push    rbp
#endif
    push    rbx
    push    r13
    push    r14
    push    r15

    xor     r13d, r13d
    xor     r14d, r14d
    xor     r15d, r15d
    push    r15
    push    0x77                    /* h8 */
    pop     rbx

.Le_loop:
    movzx   edx, byte ptr [rdi + rbx]
    test    dl, dl
    jz      .Le_next

    push    1
    pop     r8
    push    9                       /* WHITE | PAWN_W; doubled: BLACK | PAWN_B */
    pop     r11
    mov     eax, ebx
    shr     eax, 4
    test    dl, 16                  /* BLACK */
    jz      1f
    neg     r8
    add     r11d, r11d
    xor     al, 7
1:  mov     r10d, eax
    and     edx, 7
    sub     edx, 2
    jns     2f
    inc     edx
2:  mov     ebp, edx

    mov     eax, edx
    call    .Le_add

    mov     eax, r10d
    mov     ecx, ebx
    and     ecx, 7
    cmp     dl, 2
    jae     3f
    shl     eax, 3
    lea     eax, [rax + rcx + 34]   /* P table */
    test    dl, dl
    jz      4f
    add     eax, 56                 /* K table: 34 + 56 */
    jmp     4f
3:  cmp     cl, 4
    jb      5f
    xor     cl, 7
5:  lea     eax, [rcx + rax*4 + 90] /* N/B/R/Q tables: 90 + t * 32 */
    shl     edx, 5
    add     eax, edx
4:  call    .Le_add

    imul    esi, r8d, 16
    mov     ecx, ebx
.Le_file:                           /* each pawn ahead on the file */
    add     ecx, esi
    test    cl, 0x88
    jnz     1f
    movzx   eax, byte ptr [rdi + rcx]
    and     al, 7
    dec     eax
    cmp     al, 2                   /* PAWN_W, PAWN_B */
    jae     .Le_file
    lea     eax, [rbp + 30]         /* EVAL_I_FILE */
    call    .Le_add
    jmp     .Le_file
1:  mov     eax, ebx
    mov     edx, r11d
    call    .Le_patk_own
    jnz     1f
    lea     eax, [rbp + 36]         /* EVAL_I_PROT */
    call    .Le_add
1:  cmp     ebp, 1
    jbe     .Le_pk

    mov     al, 1                   /* phase: N/B 1, R 2, Q 4 */
    cmp     ebp, 4                  /* R */
    jb      15f
    lea     eax, [rax + rax]
    je      15f
    add     al, al
15: add     r13b, al
    cmp     ebp, 3                  /* B */
    jne     13f
    bts     r13d, r11d              /* CF = not the first */
    jnc     13f
    mov     al, 7                   /* EVAL_I_BPAIR */
    call    .Le_addb
13:

    mov     eax, ebx
    call    .Le_patk_opp
    jnz     16f
    mov     al, 11                  /* EVAL_I_PATK */
    call    .Le_addb
16:
    movzx   esi, byte ptr [O + 1 + rbp]
    add     esi, offset D
    xor     r10d, r10d
.Le_mdir:
    lodsb
    test    al, al
    jz      .Le_mdone
    movsx   r9d, al
    mov     eax, ebx
.Le_mstep:
    add     eax, r9d
    test    al, 0x88
    jnz     .Le_mdir
    movzx   ecx, byte ptr [rdi + rax]
    mov     edx, r11d
    and     dl, 24
    test    cl, dl
    jnz     .Le_mdir
    call    .Le_patk_opp
    jz      23f
    inc     r10d
23: mov     cl, [rdi + rax]
    test    cl, cl
    jz      22f
    and     cl, 7
    lea     edx, [rbp + 2]
    cmp     cl, dl                  /* dl >= 4 > KING: skips kings */
    jbe     .Le_mdir
    mov     al, 12                  /* EVAL_I_THREAT */
    call    .Le_addb
    jmp     .Le_mdir
22: cmp     ebp, 2                  /* N: single step */
    jne     .Le_mstep
    jmp     .Le_mdir

.Le_mdone:
    cmp     ebp, 5                  /* Q */
    jne     24f
    shr     r10d, 1
24: lea     ecx, [r10 + 1]
    shr     ecx, 1
    lea     eax, [rbp + 12]         /* EVAL_I_MOB(14) + (t - 2) */
    call    .Le_addc
    jmp     .Le_next

.Le_pk:
    je      .Le_king

    mov     eax, ebx
    mov     edx, r11d
    call    .Le_row3
    dec     ecx
    mov     ebp, ecx
    jz      6f
    mov     al, 13                  /* EVAL_I_PHALANX */
    call    .Le_addb
6:  mov     eax, ebx
    mov     edx, r11d
    xor     dl, 27
7:  add     eax, esi
    test    al, 0x88
    jnz     8f
    call    .Le_row3
    jz      7b
    jmp     .Le_next
8:  lea     eax, [r10 + 17]         /* EVAL_I_PASS(18) + (rank - 1) */
    call    .Le_add
    add     esi, ebx
    cmp     byte ptr [rdi + rsi], 0
    jne     9f
    add     eax, 6                  /* EVAL_I_PASS_FREE - EVAL_I_PASS */
    call    .Le_add
9:  cmp     r10d, 3                 /* rank 4 and up */
    jb      .Le_next
    mov     ecx, ebp
    mov     al, 10                  /* EVAL_I_PASS_CHAIN */
    call    .Le_addc
    push    0x77                    /* h8 */
    pop     rbp
/* 0x88 difference + 8: high nibble = ranks, low nibble - 8 = files. */
.Le_kdist:
    mov     al, [rdi + rbp]
    and     al, 7
    cmp     al, KING
    jne     .Le_kdnext
    mov     eax, ebp
    sub     eax, esi
    jns     10f
    neg     eax
10: add     eax, 8
    mov     ecx, eax
    shr     ecx, 4
    and     eax, 15
    sub     eax, 8
    jns     11f
    neg     eax
11: cmp     eax, ecx
    cmovb   eax, ecx
    test    byte ptr [rdi + rbp], 16  /* BLACK */
    jnz     12f
    neg     eax
12: mov     r8d, eax
    mov     al, 9                   /* EVAL_I_PASS_KING */
    call    .Le_addb
.Le_kdnext:
    dec     ebp
    jns     .Le_kdist
    jmp     .Le_next

.Le_king:
    /* slot = sq - slot: lower - higher after both kings */
    pop     rax
    neg     eax
    add     eax, ebx
    push    rax
    lea     eax, [rbx + rsi]
    mov     edx, r11d
    call    .Le_row3
    mov     al, 8                   /* EVAL_I_KSH1 */
    call    .Le_addc

.Le_next:
    dec     ebx
    jns     .Le_loop

    /* r8d = side sign, reused by the taper */
    push    1
    pop     r8
    cmp     byte ptr [rdi + POS_SIDE], 8
    je      26f
    neg     r8d
26: mov     al, 6                   /* EVAL_I_TEMPO */
    call    .Le_addb

    movzx   eax, r13b
    sub     r14d, r15d
    imul    r14d, eax
    imul    r15d, r15d, 24
    lea     eax, [r14 + r15]
    pop     rcx
    add     ecx, 1024 + 0x70        /* EVAL_GAP_ONE + 0x70 - gap */
    imul    eax, ecx
    .if EVAL_STEP == 8
    mov     ecx, 3 * 1024           /* 24 * EVAL_GAP_ONE / EVAL_STEP */
    .else
    imul    eax, eax, EVAL_STEP
    mov     ecx, 24 * 1024
    .endif
    cdq
    idiv    ecx
    imul    eax, r8d

    pop     r15
    pop     r14
    pop     r13
    pop     rbx
#ifdef T1N1_PERFT
    pop     rbp
#endif
    ret

    .section .text.eval_add,"ax",@progbits
.Le_addc:                           /* fall-through entries: r8d *= ecx, destroyed */
    imul    r8d, ecx
.Le_addb:                           /* index in al */
    movzx   eax, al
.Le_add:                            /* index in eax, r8d = coefficient, clobbers r9d */
    movsx   r9d, byte ptr [g_eval_w + rax]
    imul    r9d, r8d
    add     r14d, r9d
    movsx   r9d, byte ptr [g_eval_w + rax + EVAL_HALF]
    imul    r9d, r8d
    add     r15d, r9d
    ret

    .section .text.eval_patk,"ax",@progbits
/* ZF = pawn dl on either diagonal.  One bounds check covers both squares:
 * 0x88 padding is 0, and the squares it excludes never hold pawns. */
.Le_patk_opp:
    mov     edx, r11d
    xor     dl, 27
    imul    ecx, r8d, 16
    add     ecx, eax
    jmp     .Le_diag
.Le_patk_own:                       /* dl = own pawn, left by row3 */
    mov     ecx, eax
    sub     ecx, esi
.Le_diag:
    dec     ecx
    cmp     ecx, 117                /* sizeof board - 3 */
    ja      1f
    cmp     dl, [rdi + rcx]
    je      1f
    cmp     dl, [rdi + rcx + 2]
1:  ret

    .section .text.eval_row3,"ax",@progbits
/* ecx = pawns dl on eax - 1 .. eax + 1, ZF if none */
.Le_row3:
    xor     ecx, ecx
    lea     r9d, [rax - 16]
    cmp     r9d, 88                 /* ranks 2..7 */
    jae     3f
    cmp     dl, [rdi + rax - 1]
    sete    cl
    cmp     dl, [rdi + rax]
    jne     1f
    inc     ecx
1:  cmp     dl, [rdi + rax + 1]
    jne     3f
    inc     ecx
3:  test    ecx, ecx
    ret

    .section .text.elapsed,"ax",@progbits
#if defined(T1N1_PERFT)
    .globl now_ms
    .type  now_ms,@function
now_ms:
    push    rbx
    mov     ebx, offset g_zero - 0x04  /* G_START */
    call    elapsed
    pop     rbx
    ret
    .section .bss.g_zero,"aw",@nobits
g_zero:
    .zero   4
    .section .text.elapsed,"ax",@progbits
#endif
/* rbx = g_globals + 0x7c */
elapsed:
    push    rax
    push    rax
    mov     eax, 228                /* SYS_CLOCK_GETTIME */
    push    1                       /* CLOCK_MONOTONIC */
    pop     rdi
    mov     rsi, rsp
    syscall
    pop     rcx
    pop     rax
    cdq
    mov     esi, 1000000            /* ns per ms */
    div     esi
    imul    ecx, ecx, 1000
    add     eax, ecx
    sub     eax, [rbx + 0x04]       /* G_START */
    ret

    .section .text.pos_set_fen,"ax",@progbits
#ifdef T1N1_PERFT
    .globl skip_spaces
    .type  skip_spaces,@function
skip_spaces:
    mov     rsi, rdi
    call    .Lskip_sp
    mov     rax, rsi
    ret

    .globl next_word
    .type  next_word,@function
next_word:
    mov     rsi, rdi
    call    .Lnext_w
    mov     rax, rsi
    ret
#endif

.Lnext_w:
    cmp     byte ptr [rsi], ' '
    jle     .Lskip_sp
    inc     esi
    jmp     .Lnext_w
.Lskip_sp:
    cmp     byte ptr [rsi], ' '
    jne     1f
    inc     esi
    jmp     .Lskip_sp
1:
    ret

#if !defined(T1N1_PERFT)
/* rbx = g_globals + 0x7c throughout: hot globals within disp8 */
#define T1N1_EQU(N, d, lo, hi, c, r) .equ P_##N, d ;
T1N1_SEARCH_PARAMS(T1N1_EQU)
T1N1_TIME_PARAMS(T1N1_EQU)

    .equ G_POS,   -0x7c
    .equ G_SIDE,  -0x04
    .equ G_NODES,  0x00
    .equ G_START,  0x04
    .equ G_HARD,   0x08
    .equ G_BEST,   0x0c
    .equ G_STOP,   0x10
    .equ G_NREP,   0x14

    .section .text._start,"ax",@progbits
    .globl _start
    .type  _start,@function
_start:
    sub     rsp, 80                 /* [0..63] = SearchLimits, [64..71] = move text */
    mov     ebx, offset g_globals + 0x7c
    lea     r15, [rbx + G_POS]      /* r15 = g_pos throughout */

    .globl main
    .type  main,@function
main:
.Lu_new_game:
    call    .Lpos_start

.Lu_read_loop:
    mov     ebp, offset g_line
    mov     esi, ebp
    xor     edi, edi
    push    1                       /* read one byte */
    pop     rdx
.Lu_rd:
    xor     eax, eax                /* SYS_READ */
    syscall
    dec     eax
    jnz     .Lu_rd_done
    mov     al, [rsi]
    cmp     al, 10                  /* '\n' */
    je      .Lu_rd_done
    cmp     al, ' '
    jae     1f
    mov     byte ptr [rsi], ' '
1:
    cmp     esi, offset g_line + 32768  /* LINE_MAX */
    jae     .Lu_rd
    inc     esi
    jmp     .Lu_rd
.Lu_rd_done:
    mov     byte ptr [rsi], 0       /* mov keeps ZF: 1 = newline, 0 = EOF */
    jz      .Lu_parse
    cmp     esi, ebp
    jne     .Lu_parse
.Lu_exit:
    push    60                      /* SYS_EXIT */
    pop     rax
    xor     edi, edi
    syscall

.Lu_out_loop:
    call    .Lu_out
    jmp     .Lu_read_loop

.Lu_parse:
    mov     esi, ebp
    call    .Lskip_sp
    mov     ebp, esi
    call    .Lnext_w
    mov     al, [rbp]
    cmp     al, 'q'
    je      .Lu_exit
    cmp     al, 'i'
    jne     2f
    mov     esi, offset .Ls_ready
    jmp     .Lu_out_loop
2:
    cmp     al, 'u'
    jne     3f
    mov     esi, offset .Ls_uci
    cmp     byte ptr [rbp + 3], ' '
    jle     .Lu_out_loop
    mov     edi, offset g_hist      /* g_hist and g_tt, adjacent */
    mov     ecx, 0x6000000          /* sizeof g_hist + sizeof g_tt */
    xor     eax, eax
    rep     stosb
    jmp     .Lu_new_game
3:
    cmp     al, 'g'
    je      .Lu_go
    cmp     al, 'p'
    jne     .Lu_read_loop

.Lu_pos:
    call    .Lpos_start             /* `position fen` is not supported: always startpos */
    call    .Lnext_w
    and     dword ptr [rbx + G_NREP], 0
.Lu_moves:
    push    rsi
    mov     rdi, r15
    call    pos_hash
    call    .Lpush_rep
    pop     rsi
    call    .Lnext_w
    cmp     byte ptr [rsi], 0
.Lu_mv_done:
    je      .Lu_read_loop
    mov     r12, rsi
    mov     rdi, r15
    mov     ebp, offset g_list
    mov     esi, ebp
    xor     edx, edx
    call    gen_moves
    xchg    r13, rax
1:  cmp     rbp, r13
    jae     .Lu_read_loop
    mov     edi, [rbp + CH_MOVE]
    lea     rsi, [rsp + 64]
    call    move_to_uci
    mov     eax, [rsp + 64]
    cmp     eax, [r12]
    jne     2f
    mov     al, [rsp + 68]
    cmp     al, [r12 + 4]
    je      3f
    cmp     al, 10                  /* '\n' */
    je      3f
2:  sub     rbp, -128
    jmp     1b
3:  mov     rdi, rbp
    call    attacked
    test    eax, eax
    jnz     .Lu_read_loop
    mov     rsi, rbp
    mov     rdi, r15
    push    32                      /* sizeof(Child) / 4 */
    pop     rcx
    rep     movsd
    mov     rsi, r12
    jmp     .Lu_moves

    .section .text.pos_start,"ax",@progbits
.Lpos_start:
    mov     edi, r15d
    xor     eax, eax
    push    120                     /* sizeof board */
    pop     rcx
    rep     stosb
    mov     word ptr [rdi], NO_SQUARE << 8 | 8  /* ep = none, side = WHITE */
    mov     cl, 8                   /* files */
1:  mov     al, [BACK_RANK - 1 + rcx]
    mov     [r15 + rcx - 1], al
    xor     al, COLOR_MASK
    mov     [r15 + rcx + 0x6f], al  /* rank 8 */
    mov     byte ptr [r15 + rcx + 0x0f], 9  /* rank 2: WHITE | PAWN_W */
    mov     byte ptr [r15 + rcx + 0x5f], 18  /* rank 7: BLACK | PAWN_B */
    loop    1b
    ret

    .section .text._start
.Lu_go:
    /* GO_SLOT perfect hash: (s[0] ^ s[4]) >> 1 & 15 */
    mov     rdi, rsp
    xor     eax, eax
    push    64                      /* sizeof(SearchLimits) */
    pop     rcx
    rep     stosb
.Lu_go_tok:
    cmp     byte ptr [rsi], 0
    je      .Lu_go_run
    movzx   ebp, byte ptr [rsi]
    xor     bpl, [rsi + 4]
    shr     ebp, 1
    and     ebp, 15
    call    .Lnext_w
    xor     edx, edx
.Lu_num:
    movzx   eax, byte ptr [rsi]
    sub     al, '0'
    cmp     al, 10
    jae     .Lu_num_done
    imul    edx, edx, 10
    add     edx, eax
    inc     esi
    jmp     .Lu_num
.Lu_num_done:
    mov     [rsp + rbp*4], edx
    call    .Lskip_sp
    jmp     .Lu_go_tok

.Lu_go_run:
    and     dword ptr [rbx + G_START], 0
    call    elapsed
    mov     [rbx + G_START], eax
    push    3                       /* btime; ^ 2 = binc */
    pop     rbp
    cmp     byte ptr [rbx + G_SIDE], 8  /* WHITE */
    jne     1f
    mov     bpl, 9                  /* wtime; ^ 2 = winc */
1:  mov     eax, [rsp + rbp*4]
    xor     ebp, 2
    mov     r14d, [rsp + rbp*4]     /* TM_INC_PCT = 100 */
    push    64                      /* MAXPLY */
    pop     r13
    shr     eax, 3                  /* TM_HARD_DIV = 8 */
    mov     [rbx + G_HARD], eax
    shr     eax, 3                  /* TM_SOFT_DIV = 8 */
    add     r14d, eax
    mov     eax, [rsp + 48]         /* movetime */
    or      eax, [rbx + G_HARD]
    jnz     2f
    mov     r13b, P_BARE_DEPTH
    dec     eax
    shr     eax, 1
2:  cmp     dword ptr [rbx + G_HARD], 0
    jne     3f
    mov     [rbx + G_HARD], eax
    mov     r14d, eax
3:  mov     eax, [rsp + 24]         /* depth */
    test    eax, eax
    jz      4f
    xchg    r13d, eax
4:  xor     ebp, ebp
    mov     [rbx + G_BEST], rbp     /* also clears g_stop */
    xor     r12d, r12d

.Lu_deepen:
    inc     ebp
    push    P_ASP_MARGIN
    pop     rcx
.Lu_window:
    push    rcx
    mov     rdi, r15
    mov     esi, r12d
    sub     esi, ecx
    lea     edx, [r12 + rcx]
    mov     ecx, ebp
    xor     r8d, r8d
    call    search
    pop     rcx
    cmp     dword ptr [rbx + G_STOP], 0
    jne     .Lu_id_done
    xchg    r12d, eax
    sub     eax, r12d
    cdq
    xor     eax, edx
    sub     eax, edx
    cmp     eax, ecx
    jl      5f
    shl     ecx, P_ASP_SHIFT
    jmp     .Lu_window
5:  call    elapsed
    cmp     eax, r14d
    jge     .Lu_id_done
    cmp     ebp, r13d
    jl      .Lu_deepen
.Lu_id_done:
    mov     esi, offset .Ls_bm
    call    .Lu_out
    mov     edi, [rbx + G_BEST]
    lea     rsi, [rsp + 64]
    call    move_to_uci
    jmp     .Lu_out_loop

    .section .text.push_rep,"ax",@progbits
.Lpush_rep:
    mov     ecx, [rbx + G_NREP]
    mov     [g_rep + rcx*8], rax
    inc     dword ptr [rbx + G_NREP]
    ret

    .section .text.out,"ax",@progbits
.Lu_out:
    xor     edx, edx
7:  cmp     byte ptr [rsi + rdx], 0
    je      8f
    inc     edx
    jmp     7b
8:  push    1                       /* SYS_WRITE, stdout */
    pop     rax
    mov     edi, eax
    syscall
    ret

    .section .rodata.uci_str,"a",@progbits
    .section .rodata.back_rank,"a",@progbits
BACK_RANK:
    .byte 46, 12, 13, 15, 43, 13, 12, 46  /* RNBQKBNR | WHITE, K and R | UNMOVED */
    .section .rodata.uci_str,"a",@progbits
.Ls_uci:
    .asciz  "id name t1n1\nid author t1n1\nuciok\n"
.Ls_ready:
    .asciz  "readyok\n"
.Ls_bm:
    .asciz  "bestmove "

    .section .text.pos_hash,"ax",@progbits
    .globl pos_hash
    .type  pos_hash,@function
pos_hash:
    mov     rsi, rdi
    xor     eax, eax
    push    61                      /* sizeof(Position) / 2 */
    pop     rcx
1:  xor     ax, [rsi]
    add     rsi, 2
    imul    rax, rax, -0x61c8864f   /* (int)0x9E3779B1 */
    dec     ecx
    jnz     1b
    ret

    .section .text.hist_key,"ax",@progbits
/* rdx = child.  eax = piece << 7 | to, ecx = to */
.Ls_key:
    movzx   ecx, byte ptr [rdx + CH_MOVE + 1]
    movzx   eax, byte ptr [rdx + rcx]
    shl     eax, 7
    add     eax, ecx
    ret

    .section .text.hist_add,"ax",@progbits
/* g_hist[eax] += edi - g_hist[eax] * |edi| / 8192 */
.Ls_bump:
    movsx   ecx, word ptr [rax*2 + g_hist]
    imul    ecx, edi
    test    edi, edi
    jns     1f
    neg     ecx
1:  sar     ecx, 13
    sub     ecx, edi
    sub     [rax*2 + g_hist], cx
    ret

    .section .text.search,"ax",@progbits
    .if P_LMR_DIV != 8 || P_TM_INC_PCT != 100 || P_TM_HARD_DIV != 8 || P_TM_SOFT_DIV != 8 || P_TM_OVERHEAD != 0
    .error "the assembly has these five built in"
    .endif

/* r12 = pos until gen_moves, then alpha */
    .equ L_HASH,  0x00
    .equ L_TT,    0x08
    .equ L_ALPHA, 0x10
    .equ L_ALPHA0, 0x14
    .equ L_CHECK, 0x18
    .equ L_TTM,   0x1c
    .equ L_BM,    0x20              /* L_BM and L_I are written as one qword */
    .equ L_I,     0x24
    .equ L_MOVE,  0x28
    .equ L_D,     0x2c
    .equ L_A,     0x30
    .equ L_EVAL,  0x34
    .equ L_CHILD, 0x38
    .equ L_END,   0x40
    .equ L_CONT,  0x48
    .equ L_LIST,  0x50
    .equ L_SIZE,  0x8058            /* 256 Children + locals */

    .globl search
    .type  search,@function
search:
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, L_SIZE
    mov     r12, rdi
    mov     [rsp + L_ALPHA], esi
    mov     [rsp + L_ALPHA0], esi
    mov     r15d, edx
    mov     r14d, ecx
    mov     r13d, r8d

    call    pos_hash
    mov     [rsp], rax

    inc     dword ptr [rbx + G_NODES]
    test    dword ptr [rbx + G_NODES], 1023  /* every 1024 nodes */
    jnz     1f
    call    elapsed
    cmp     eax, [rbx + G_HARD]
    jle     1f
    mov     eax, [rbx + G_BEST]
    mov     [rbx + G_STOP], eax
1:
#if T1N1_F_REP
    test    r13d, r13d
    jz      .Ls_tt
    mov     ecx, [rbx + G_NREP]
    mov     rax, [rsp]
.Ls_rep:
    dec     ecx
    js      .Ls_tt
    cmp     [g_rep + rcx*8], rax
    je      .Ls_ret_zero
    jmp     .Ls_rep
#endif

.Ls_tt:
    and     dword ptr [rsp + L_TTM], 0
#if T1N1_F_TT
    mov     eax, [rsp + 4]
    shr     eax, 6                  /* (h >> (64 - TT_BITS)) * 16 */
    and     al, -16
    add     eax, offset g_tt
    mov     [rsp + L_TT], rax
    mov     edx, [rsp]
    cmp     [rax], edx
    jne     .Ls_check
    mov     edx, [rax + 4]          /* TTEntry.move */
    mov     [rsp + L_TTM], edx
    movsx   ebp, word ptr [rax + 8] /* score */
    test    r13d, r13d
    jz      .Ls_check
    movsx   edx, byte ptr [rax + 10]  /* depth */
    cmp     edx, r14d
    jl      .Ls_check
    movzx   ecx, byte ptr [rax + 11]  /* flag */
    cmp     ebp, r15d
    jl      2f
    or      cl, 2
    jmp     3f
2:  cmp     ebp, [rsp + L_ALPHA]
    jg      3f
    or      cl, 1
3:  cmp     cl, 3
    je      .Ls_ret_ebp
#endif

.Ls_check:
    test    r14d, r14d
    jns     4f
    xor     r14d, r14d
4:  xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     rdi, r12
    call    attacked
    xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     [rsp + L_CHECK], eax
    add     r14d, eax
#if T1N1_F_TT
    cmp     r14d, 4
    jl      5f
    cmp     dword ptr [rsp + L_TTM], 1
    sbb     r14d, 0                 /* CF = no TT move */
5:
#endif
    mov     rdi, r12
    call    evaluate
    xchg    ebp, eax
#if T1N1_F_TT
    mov     rdx, [rsp + L_TT]
    mov     eax, [rsp + L_HASH]
    cmp     [rdx], eax
    jne     6f
    movsx   eax, word ptr [rdx + 8] /* score */
    mov     cl, [rdx + 11]          /* flag */
    cmp     eax, ebp
    jg      5f
    shr     ecx, 1
5:  test    cl, 1
    jz      6f
    xchg    ebp, eax
6:
#endif
    cmp     r13d, 64                /* MAXPLY */
    jge     .Ls_ret_ebp
    mov     [rsp + L_EVAL], ebp

    test    r14d, r14d
    jg      .Ls_prune
    cmp     ebp, r15d
    jge     .Ls_ret_ebp
    cmp     ebp, [rsp + L_ALPHA]
    jle     .Ls_gen
    mov     [rsp + L_ALPHA], ebp
    jmp     .Ls_gen

.Ls_prune:
    cmp     dword ptr [rsp + L_CHECK], 0
    jne     .Ls_init_best
    cmp     r15d, -29000 + 64       /* -MATE + MAXPLY */
    jle     .Ls_init_best
    cmp     ebp, r15d
    jl      .Ls_init_best
#if T1N1_F_RFP
    cmp     r14d, P_RFP_DEPTH
    jg      .Ls_nmp
    imul    eax, r14d, P_RFP_MARGIN
    add     eax, r15d
    cmp     ebp, eax
    jge     .Ls_ret_ebp
#endif
.Ls_nmp:
#if T1N1_F_NMP
    cmp     r14d, P_NMP_MIN
    jl      .Ls_init_best
    push    qword ptr [r12 + POS_SIDE]
    xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     byte ptr [r12 + POS_EP], NO_SQUARE
    and     dword ptr [g_path + 4 + r13*4], 0
    mov     eax, r14d
    .if P_NMP_DIV == 4
    shr     eax, 2
    .else
    xor     edx, edx
    push    P_NMP_DIV
    pop     rcx
    div     ecx
    .endif
    lea     ecx, [r14 - P_NMP_BASE]
    sub     ecx, eax
    mov     rdi, r12
    mov     esi, r15d
    neg     esi
    lea     edx, [rsi + 1]
    lea     r8d, [r13 + 1]
    call    search
    pop     qword ptr [r12 + POS_SIDE]
    neg     eax
    cmp     eax, r15d
    jge     .Ls_epi
#endif
.Ls_init_best:
    mov     ebp, -30000             /* -INF */

.Ls_gen:
    mov     rdi, r12
    lea     rsi, [rsp + L_LIST]
    xor     edx, edx
    test    r14d, r14d
    setle   dl
    call    gen_moves
    mov     [rsp + L_END], rax

    mov     r12d, [rsp + L_ALPHA]
    mov     r8d, [g_path + r13*4]
    mov     [rsp + L_CONT], r8
    lea     rdx, [rsp + L_LIST]
.Ls_score:
    cmp     rdx, [rsp + L_END]
    jae     .Ls_scored
    call    .Ls_key
#if T1N1_F_HIST
    movsx   edi, word ptr [rax*2 + g_hist]
    add     eax, r8d
    movsx   eax, word ptr [rax*2 + g_hist]
    lea     edi, [rdi + rax + 0x5000]  /* quiet base */
#else
    mov     edi, 0x5000             /* quiet base */
#endif
    mov     esi, [rdx + CH_MOVE]
    mov     eax, esi
    shr     eax, 16
    jz      2f
    and     eax, 0x7ff              /* promo | victim type << 8 */
    lea     edi, [rax*8 + 0xa000]   /* capture base, above any quiet */
    mov     al, [rdx + rcx]
    and     eax, 7
    sub     edi, eax
2:  cmp     esi, [rsp + L_TTM]
    jne     3f
    or      edi, -1
3:  mov     [rdx + CH_SC], di
    sub     rdx, -128
    jmp     .Ls_score
.Ls_scored:

    mov     rax, [rsp]
    call    .Lpush_rep
    mov     eax, [rsp + L_TTM]
    mov     [rsp + L_BM], rax       /* bm = ttm, i = 0 */

.Ls_mv_loop:
    xor     eax, eax
    lea     rdi, [rsp + L_LIST]
.Ls_pick:
    cmp     rdi, [rsp + L_END]
    jae     .Ls_picked
    cmp     [rdi + CH_SC], ax
    jbe     5f
    mov     ax, [rdi + CH_SC]
    mov     rsi, rdi
5:  sub     rdi, -128
    jmp     .Ls_pick
.Ls_picked:
    test    eax, eax
    jz      .Ls_mv_done
    and     word ptr [rsi + CH_SC], 0
    mov     [rsp + L_CHILD], rsi
    mov     rdi, rsi
    call    attacked
    test    eax, eax
    jnz     .Ls_mv_loop

    mov     rdx, rdi
    call    .Ls_key
    shl     eax, 12                 /* row of g_hist */
    mov     [g_path + 4 + r13*4], eax
    mov     eax, [rdi + CH_MOVE]
    mov     [rsp + L_MOVE], eax

    lea     edx, [r14 - 1]
    test    eax, 0xffff0000         /* capture or promotion */
    jnz     .Ls_no_lmr
    mov     ecx, [rsp + L_I]
    jecxz   .Ls_no_lmr
    cmp     dword ptr [rsp + L_CHECK], 0
    jne     .Ls_no_lmr
    cmp     ebp, -29000 + 64        /* -MATE + MAXPLY */
    jle     1f
    imul    eax, r14d, P_FUT_MARGIN
    add     eax, [rsp + L_EVAL]
    cmp     eax, r12d
    jle     .Ls_mv_next
1:
#if T1N1_F_LMR
    cmp     r14d, P_LMR_MIN
    jl      .Ls_no_lmr
    cmp     ecx, P_LMR_MOVES
    jl      .Ls_no_lmr
    shr     ecx, 3                  /* LMR_DIV = 8 */
    mov     eax, r14d
    shr     eax, 3
    add     eax, ecx
    sub     edx, eax
    dec     edx
#endif
.Ls_no_lmr:
    mov     [rsp + L_D], edx
    mov     eax, r15d
#if T1N1_F_PVS
    cmp     dword ptr [rsp + L_I], 0
    je      6f
    lea     eax, [r12 + 1]
6:
#endif
    mov     [rsp + L_A], eax

.Ls_research:
    mov     rdi, [rsp + L_CHILD]
    mov     esi, [rsp + L_A]
    neg     esi
    mov     edx, r12d
    neg     edx
    mov     ecx, [rsp + L_D]
    lea     r8d, [r13 + 1]
    call    search
    cmp     dword ptr [rbx + G_STOP], 0
    jne     .Ls_mv_done
    neg     eax
    cmp     eax, r12d
    jle     .Ls_got_s
    lea     ecx, [r14 - 1]
    cmp     [rsp + L_D], ecx
    jne     .Ls_full
    cmp     [rsp + L_A], r15d
    je      .Ls_got_s
    cmp     eax, r15d
    jge     .Ls_got_s
.Ls_full:
    mov     [rsp + L_A], r15d
    mov     [rsp + L_D], ecx
    jmp     .Ls_research

.Ls_got_s:
    cmp     eax, ebp
    jle     7f
    mov     ebp, eax
7:  cmp     eax, r12d
    jle     .Ls_mv_next
    mov     r12d, eax
    mov     edx, [rsp + L_MOVE]
    mov     [rsp + L_BM], edx
    test    r13d, r13d
    jnz     8f
    mov     [rbx + G_BEST], edx
8:  cmp     eax, r15d
    jge     .Ls_cutoff
.Ls_mv_next:
    inc     dword ptr [rsp + L_I]
    jmp     .Ls_mv_loop

.Ls_cutoff:
#if T1N1_F_HIST
    test    edx, 0xffff0000         /* capture or promotion */
    jnz     .Ls_mv_done
    test    r14d, r14d
    jle     .Ls_mv_done
    mov     esi, r14d
    imul    esi, esi
    shl     esi, 4                  /* 16 * depth^2 */
    mov     ecx, P_HIST_MAX
    cmp     esi, ecx
    cmovg   esi, ecx
    lea     rdx, [rsp + L_LIST]
.Ls_hist:
    cmp     rdx, [rsp + L_END]
    jae     .Ls_mv_done
    cmp     dword ptr [rdx + CH_MOVE + 2], 0    /* promo, captured, sc all 0: searched quiet */
    jne     2f
    mov     edi, esi
    cmp     rdx, [rsp + L_CHILD]
    je      1f
    neg     edi
1:  call    .Ls_key
    call    .Ls_bump
    add     eax, [rsp + L_CONT]
    call    .Ls_bump
2:  sub     rdx, -128
    jmp     .Ls_hist
#endif

.Ls_mv_done:
    dec     dword ptr [rbx + G_NREP]
    cmp     ebp, -30000             /* -INF */
    jne     9f
    xor     ebp, ebp
    cmp     dword ptr [rsp + L_CHECK], 0
    je      9f
    lea     ebp, [r13 - 29000]      /* ply - MATE */
9:  cmp     dword ptr [rbx + G_STOP], 0
    jne     .Ls_ret_zero
#if T1N1_F_TT
    mov     rax, [rsp + L_TT]
    mov     edx, [rsp]
    mov     [rax], edx
    mov     edx, [rsp + L_BM]
    mov     [rax + 4], edx          /* TTEntry.move */
    mov     [rax + 8], bp           /* score */
    mov     edx, r14d
    sub     edx, [rsp + L_CHECK]
    mov     [rax + 10], dl          /* depth */
    cmp     ebp, [rsp + L_ALPHA0]
    setg    cl
    cmp     ebp, r15d
    jge     10f
    or      cl, 2
10: mov     [rax + 11], cl          /* flag */
#endif
.Ls_ret_ebp:
    xchg    eax, ebp
    jmp     .Ls_epi
.Ls_ret_zero:
    xor     eax, eax
.Ls_epi:
    add     rsp, L_SIZE
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    ret
#endif
#endif
