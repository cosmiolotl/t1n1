/*
 * Micro-Max style: piece = type (1 PAWN_W, 2 PAWN_B, 3 K, 4 N, 5 B, 6 R, 7 Q)
 * | colour (8/16) | UNMOVED (32).  One loop generates moves and detects king
 * captures (cb == NULL).  Castling is a second king step that reaches our own
 * UNMOVED rook; phantom kings left on from, mid and to let one recursive call
 * test check, transit and landing.  Moves are applied in place around the
 * callback, with self-inverse XOR castling do/undo.
 */
    .intel_syntax noprefix

    .equ POS_SIDE,   0x78
    .equ POS_EP,     0x79
    .equ NO_SQUARE,  0x88
    .equ COLOR_MASK, 24
    .equ UNMOVED,    32
    .equ KING,       3
    .equ KNIGHT,     4
    .equ QUEEN,      7

    .section .text.gen_legal,"ax",@progbits
    .globl gen_legal
    .type  gen_legal,@function

/*
 * Legacy registers avoid REX prefixes: rbx pos, rbp cb, rdi from, rsi p (into
 * D; lodsb advances, step = [rsi - 1]), rdx to, r8 origin/castle mid square,
 * cl piece type, ch captured piece.  [rsp] = ctx.
 */
gen_legal:
    push    rbx
    push    rbp
    push    rdx
    mov     rbx, rdi
    mov     rbp, rsi
    xor     edi, edi

sq_loop:
    movzx   eax, byte ptr [rbx + rdi]
    test    al, [rbx + POS_SIDE]
    jz      next_sq
    and     al, 7
    mov     cl, al
    movzx   esi, byte ptr [O - 1 + rax]
    add     esi, offset D
    jmp     dir_loop

next_sq:
    add     edi, 9                  /* (f + 9) & ~8 skips mailbox gaps */
    and     edi, -9
    cmp     edi, 0x78
    jb      sq_loop
    xor     eax, eax
    jmp     epilogue

try_castle:
    mov     al, [rbx + rdi]
    test    al, UNMOVED
    jz      dir_loop
    xor     al, 5                   /* KING | UNMOVED ^ 5 = ROOK | UNMOVED */
    mov     ch, al
    mov     eax, edx
    movsx   r9d, byte ptr [rsi - 1]
castle_scan:
    add     eax, r9d
    test    al, 0x88
    jnz     dir_loop
    cmp     byte ptr [rbx + rax], 0
    jz      castle_scan
    cmp     [rbx + rax], ch
    jne     dir_loop
    mov     r8d, edx
    jmp     step_loop

dir_loop:
    lodsb
    test    al, al
    jz      next_sq
    mov     edx, edi
    mov     r8d, edi

step_loop:
    movsx   eax, byte ptr [rsi - 1]
    add     edx, eax
    test    dl, 0x88
    jnz     dir_loop

    mov     eax, edx
    mov     ch, [rbx + rax]
    cmp     cl, KING
    jae     check_own

    test    byte ptr [rsi - 1], 1   /* odd step = diagonal */
    jnz     pawn_cap
    test    ch, ch
    jnz     dir_loop
    jmp     cap_ok

pawn_cap:
    cmp     al, [rbx + POS_EP]
    jne     ep_done
    xor     al, 16                  /* en passant victim */
    mov     ch, [rbx + rax]
ep_done:
    test    ch, ch
    jz      dir_loop

check_own:
    test    ch, [rbx + POS_SIDE]
    jnz     dir_loop

cap_ok:
    test    rbp, rbp
    jz      atk_check
    /* Quiet promotions join captures in quiescence. */
    cmp     ch, byte ptr [g_caps_only]
    jae     1f
    cmp     cl, KING
    jae     after_move
    sub     al, 16
    cmp     al, 96
    jb      after_move
    mov     eax, edx
1:  call    do_legal
    jc      ret_one
    jmp     after_move

atk_check:
    mov     al, ch
    and     al, 7
    cmp     al, KING
    je      ret_one

after_move:
    test    ch, ch
    jnz     dir_loop
    cmp     cl, KNIGHT
    ja      step_loop
    movsx   eax, byte ptr [rsi - 1]
    add     eax, edi
    cmp     eax, edx                /* only 1st step may extend */
    jne     dir_loop
    cmp     cl, KING
    jae     try_castle
    test    byte ptr [rsi - 1], 1
    jnz     dir_loop
    lea     eax, [rdi - 32]         /* start rank (2 or 7)? */
    cmp     al, 64
    jae     step_loop
    jmp     dir_loop

ret_one:
    push    1
    pop     rax
epilogue:
    pop     rdx
    pop     rbp
    pop     rbx
    ret

/* Returns CF = 1 to stop generating. */
do_legal:
    /* 7 pushes + retaddr = 64B keeps rsp 16-byte aligned.  Frame: [rsp] =
     * old_ep, pc, pr bytes; [rsp+8] = tp, cap; then r, q, t, p, f; [rsp+64] = ctx. */
    push    rdi
    push    rsi
    push    rdx
    push    r8
    push    rax
    push    rcx
    mov     byte ptr [rbx + rax], 0
    mov     ah, [rbx + rdi]
    mov     al, [rbx + POS_EP]
    push    rax

    /* Update ep BEFORE king-capture test so stale ep can never false-match */
    mov     al, NO_SQUARE
    cmp     cl, KING
    jae     set_ep
    movsx   ecx, byte ptr [rsi - 1]
    add     ecx, edi
    cmp     ecx, edx
    je      set_ep
    mov     al, cl
set_ep:
    mov     [rbx + POS_EP], al

    mov     cl, ah
    xor     [rbx + r8], cl
    mov     al, cl
    and     al, 31
    mov     [rbx + rdx], al
    xor     byte ptr [rbx + POS_SIDE], COLOR_MASK

    mov     rdi, rbx
    xor     esi, esi
    call    gen_legal
    xor     r10d, r10d
    test    eax, eax
    jnz     undo_move

    call    toggle_castle

    /* Promotion iff tp < KING && (u8)(t - 16) >= 96. */
    xor     eax, eax
    cmp     byte ptr [rsp + 8], KING
    jae     promo_loop
    mov     dl, [rsp + 32]
    sub     dl, 16
    cmp     dl, 96
    jb      promo_loop
    mov     al, QUEEN

promo_loop:
    mov     [rsp + 2], al
    mov     edx, [rsp + 32]
    test    al, al
    jz      no_promo_wr
    and     byte ptr [rbx + rdx], COLOR_MASK
    or      [rbx + rdx], al
no_promo_wr:
    mov     ah, [rsp + 9]
    shl     eax, 16
    mov     ah, dl
    mov     al, [rsp + 48]
    xchg    eax, esi
    mov     rdi, rbx
    mov     rdx, [rsp + 64]
    call    rbp
    test    eax, eax
    xchg    eax, r10d               /* xchg preserves flags */
    jnz     promo_done
    movzx   eax, byte ptr [rsp + 2]
    dec     al
    cmp     al, KNIGHT
    jge     promo_loop

promo_done:
    cmp     r10d, 2
    jne     no_keep
    add     rsp, 56
    stc
    ret

no_keep:
    call    toggle_castle

undo_move:
    pop     rax
    mov     [rbx + POS_EP], al
    shr     eax, 8
    xchg    eax, r9d
    pop     rcx
    pop     rax
    pop     r8
    pop     rdx
    pop     rsi
    pop     rdi
    xor     byte ptr [rbx + POS_SIDE], COLOR_MASK
    mov     byte ptr [rbx + rdx], 0
    xor     [rbx + r8], r9b
    mov     [rbx + rax], ch
    test    r10d, r10d              /* clears CF */
    jnz     ret_carry
    ret
ret_carry:
    stc
    ret

/* Self-inverse castling toggle: the same XORs do and undo the rook move. */
toggle_castle:
    mov     edx, [rsp + 32]
    cmp     edx, [rsp + 56]
    je      2f
    mov     eax, [rsp + 40]
    test    al, 4
    jnz     1f
    sub     al, 3
1:  inc     al
    mov     cl, [rsp + 9]
    xor     byte ptr [rbx + rdx], 0x25 /* board[q] ^= pc ^ (col|ROOK) */
    mov     edx, [rsp + 56]
    xor     [rbx + rdx], cl
    xor     cl, 5
    xor     [rbx + rax], cl         /* board[rk] ^= col|UNMOVED|ROOK */
2:  ret

    .section .bss.g_caps_only,"aw",@nobits
    .globl g_caps_only
    .type  g_caps_only,@object
    .size  g_caps_only, 1
g_caps_only:
    .zero   1

    .section .note.GNU-stack,"",@progbits

    .section .rodata.movegen,"a",@progbits
O:
    .byte 23, 27, 14, 0, 18, 9      /* tp 1..6; tp 7 (Q) reads D[0] = 14 */
D:
    .byte  14, -14,  18, -18,  31, -31,  33, -33,   0   /*  0: N */
    .byte   1,  -1,  16, -16,   0                       /*  9: R */
    .byte   1,  -1,  16, -16,  15,  17, -15, -17,   0   /* 14: K/Q; 18: B */
    .byte  16,  15,  17,   0                            /* 23: WP */
    .byte -16, -15, -17,   0                            /* 27: BP */

    .section .text.move_to_uci,"ax",@progbits
    .globl move_to_uci
    .type move_to_uci,@function
move_to_uci:
    mov     edx, edi
    mov     rdi, rsi
    cmp     dl, dh
    jne     1f
    mov     eax, 0x30303030
    stosd
    jmp     3f
1:  push    2
    pop     rcx
2:  mov     eax, edx
    mov     ah, al
    shr     ah, 4
    and     al, 7
    add     ax, 0x3161
    stosw
    shr     edx, 8
    loop    2b
    movzx   eax, dl
    test    al, al
    jz      3f
    mov     al, [PIECE_CHARS + 8 + rax]
    stosb
3:  mov     word ptr [rdi], 10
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

/*
 * eval.h counterpart. rdi pos, rbx sq, rbp t, r14 mg, r15 eg,
 * r13 phase | bishops << 8, r8 sign,
 * r10 own rank, r11 own pawn (9/18; ^27 = enemy pawn, &24 = colour).
 */
    .equ EVAL_HALF, 270

    .section .text.evaluate,"ax",@progbits
    .globl evaluate
    .type  evaluate,@function
evaluate:
    push    rbx
    push    rbp
    push    r13
    push    r14
    push    r15

    xor     r13d, r13d
    xor     r14d, r14d
    xor     r15d, r15d
    push    r15                     /* one fixed slot for the king gap */
    push    0x77
    pop     rbx

.Le_loop:
    movzx   edx, byte ptr [rdi + rbx]
    test    dl, dl
    jz      .Le_next

    push    1
    pop     r8
    push    9
    pop     r11
    mov     eax, ebx
    shr     eax, 4
    test    dl, 16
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
    lea     eax, [rax + rcx + 22]
    test    dl, dl
    jz      4f
    add     eax, 56
    jmp     4f
3:  cmp     cl, 4
    jb      5f
    xor     cl, 7
5:  lea     eax, [rcx + rax*4 + 78]
    shl     edx, 5
    add     eax, edx
4:  call    .Le_add

    imul    esi, r8d, 16
    cmp     ebp, 1
    jbe     .Le_pk

    mov     al, 1
    cmp     ebp, 3
    jne     13f
    xor     ecx, ecx
    inc     ch
    test    r11b, 16
    jz      14f
    shl     ecx, 4
14: add     r13d, ecx
13: cmp     ebp, 4
    jb      15f
    lea     eax, [rax + rax]
    je      15f
    add     al, al
15: add     r13b, al

    mov     eax, ebx
    call    .Le_patk_opp
    jnz     16f
    mov     al, 11                  /* PATK */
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
    cmp     cl, dl                  /* ebp>=2 => dl>=4 > KING(3) */
    jbe     .Le_mdir
    mov     al, 12                  /* THREAT */
    call    .Le_addb
    jmp     .Le_mdir
22: cmp     ebp, 2
    jne     .Le_mstep
    jmp     .Le_mdir

.Le_mdone:
    cmp     ebp, 5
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
    mov     ebp, ecx                /* same-rank neighbours, excluding self */
    jnz     1f
    call    .Le_patk_own
    jnz     6f
1:  mov     al, 13                  /* PPROT */
    call    .Le_addb
6:  mov     eax, ebx
    mov     edx, r11d
    xor     dl, 27                  /* opp_p */
7:  add     eax, esi
    test    al, 0x88
    jnz     8f
    call    .Le_row3
    jz      7b
    jmp     .Le_next
8:  lea     eax, [r10 + 17]         /* EVAL_I_PASS(18) + (rank - 1) */
    call    .Le_add
    add     esi, ebx                /* next square */
    cmp     byte ptr [rdi + rsi], 0
    jne     9f
    add     eax, 6                  /* EVAL_I_PASS_FREE(24) + (rank - 1) */
    call    .Le_add
9:  cmp     r10d, 3
    jb      .Le_next
    mov     ecx, ebp
    mov     al, 10                  /* PASS_CHAIN */
    call    .Le_addc
    push    0x77
    pop     rbp
/* Only advanced passers need the two king distances. With 0x88 squares,
 * abs(king - target) + 8 separates rank distance and biased file delta.
 * The coefficient is black distance minus white distance for either pawn. */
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
    test    byte ptr [rdi + rbp], 16
    jnz     12f
    neg     eax
12: mov     r8d, eax
    mov     al, 9                   /* PASS_KING */
    call    .Le_addb
.Le_kdnext:
    dec     ebp
    jns     .Le_kdist
    jmp     .Le_next

.Le_king:
    /* Descending scan leaves lower square minus higher square. */
    pop     rax
    neg     eax
    add     eax, ebx
    push    rax
    lea     eax, [rbx + rsi]
    test    al, 0x88
    jnz     .Le_next
    mov     edx, r11d
    call    .Le_row3
    mov     al, 8                   /* KSH1 */
    call    .Le_addc

.Le_next:
    dec     ebx
    jns     .Le_loop

    mov     eax, r13d
    shr     eax, 8
    xor     r8d, r8d
    test    al, 14
    setnz   r8b
    cmp     al, 32
    jb      25f
    dec     r8d
25: mov     al, 7
    call    .Le_addb

    /* Tempo leaves r8d = side sign for the taper. */
    push    1
    pop     r8
    cmp     byte ptr [rdi + POS_SIDE], 8
    je      26f
    neg     r8d
26: mov     al, 6
    call    .Le_addb

    movzx   eax, r13b
    cmp     al, 24
    jbe     27f
    push    24
    pop     rax
27: sub     r14d, r15d
    imul    r14d, eax
    imul    r15d, r15d, 24
    lea     eax, [r14 + r15]
    pop     rcx
    add     ecx, 1024 + 0x70
    imul    eax, ecx
    .if EVAL_STEP == 8
    mov     ecx, 3 * 1024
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
    pop     rbp
    pop     rbx
    ret

.Le_addc:                           /* count is the last term for this piece */
    imul    r8d, ecx
.Le_addb:                           /* al = idx (<256), r8d = coeff */
    movzx   eax, al
.Le_add:                            /* eax = idx, r8d = coeff; clobbers r9d */
    movsx   r9d, byte ptr [g_eval_w + rax]
    imul    r9d, r8d
    add     r14d, r9d
    movsx   r9d, byte ptr [g_eval_w + rax + EVAL_HALF]
    imul    r9d, r8d
    add     r15d, r9d
    ret

/* ZF set if either diagonal holds the requested pawn. Padding between
 * 0x88 ranks is zero. A two-square probe must fit within board[0..119].
 * The two excluded corner centres are on ranks without pawns. */
.Le_patk_opp:
    mov     edx, r11d
    xor     dl, 27
    imul    ecx, r8d, 16
    add     ecx, eax
    jmp     .Le_diag
.Le_patk_own:                       /* dl still holds our pawn after row3 */
    mov     ecx, eax
    sub     ecx, esi
.Le_diag:
    dec     ecx
    cmp     ecx, 117
    ja      1f
    cmp     dl, [rdi + rcx]
    je      1f
    cmp     dl, [rdi + rcx + 2]
1:  ret

/* Count pawns of type dl on this square and its horizontal neighbours.
 * Only ranks 2 through 7 can hold pawns. Return ecx = count, ZF if zero. */
.Le_row3:
    xor     ecx, ecx
    lea     r9d, [rax - 16]
    cmp     r9d, 88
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

    .section .text.now_ms,"ax",@progbits
    .globl now_ms
    .type  now_ms,@function
now_ms:
    push    rax
    push    rax
    mov     eax, 228                /* SYS_CLOCK_GETTIME */
    push    1
    pop     rdi                     /* CLOCK_MONOTONIC */
    mov     rsi, rsp
    syscall
    pop     rcx                     /* tv_sec */
    pop     rax                     /* tv_nsec */
    cdq
    mov     esi, 1000000
    div     esi
    imul    ecx, ecx, 1000
    add     eax, ecx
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

    .globl pos_set_fen
    .type  pos_set_fen,@function
pos_set_fen:
    push    rbx
#if !defined(T1N1_PERFT)
    mov     rdi, r15
#endif
    mov     ebx, edi
    xor     eax, eax
    push    122
    pop     rcx
    rep     stosb

    call    .Lskip_sp
    push    0x70
    pop     rdx
.Lf_board:
    lodsb
    cmp     al, ' '
    jle     .Lf_side
    cmp     al, '/'
    jne     2f
    sub     edx, 0x18
    jmp     .Lf_board
2:
    mov     edi, offset PIECE_CHARS + 1
    push    15
    pop     rcx
    repne   scasb
    je      3f
    sub     al, '0'
    cmp     al, 9
    jae     .Lf_board
    add     edx, eax
    jmp     .Lf_board
3:
    test    dl, 0x88
    jnz     .Lf_board
    mov     al, 23
    sub     al, cl                  /* i + 8 = (15 - rcx) + 8 = 23 - rcx */
    mov     [rbx + rdx], al
    inc     edx
    jmp     .Lf_board

.Lf_side:
    dec     esi
    call    .Lskip_sp
    mov     al, 8
    cmp     byte ptr [rsi], 'b'
    jne     4f
    mov     al, 16
4:
    mov     [rbx + POS_SIDE], al

    call    .Lnext_w
.Lf_castle:
    lodsb
    cmp     al, ' '
    jle     .Lf_ep
    cmp     al, '-'
    jle     .Lf_castle
    mov     edx, ebx
    test    al, 32
    jz      5f
    add     edx, 0x70
5:
    xor     ecx, ecx
    test    al, 2
    jz      6f
    mov     cl, 7
6:
    mov     al, [rdx + 4]
    and     al, 7
    cmp     al, KING
    jne     .Lf_castle
    mov     al, [rdx + rcx]
    and     al, 7
    cmp     al, 6
    jne     .Lf_castle
    or      byte ptr [rdx + 4], UNMOVED
    or      byte ptr [rdx + rcx], UNMOVED
    jmp     .Lf_castle

.Lf_ep:
    dec     esi
    call    .Lskip_sp
    mov     al, NO_SQUARE
    cmp     byte ptr [rsi], '-'
    jle     7f
    mov     al, [rsi + 1]
    shl     al, 4
    add     al, [rsi]
    sub     al, 0x71                /* ((r - '1') << 4) + (f - 'a') mod 256 */
7:
    mov     [rbx + POS_EP], al

.Lf_tail:
    call    .Lnext_w
    mov     al, [rsi]
    sub     al, '0'
    cmp     al, 10
    jb      .Lf_tail
#ifdef T1N1_PERFT
    mov     rax, rsi
#endif
    pop     rbx
    ret

#if !defined(T1N1_PERFT)
/* rbx stays at g_globals + 0x7c for the whole run so every hot global is a
 * signed disp8 away (the G_* offsets below). */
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
    .equ G_CAPS,   0x18

    .section .text._start,"ax",@progbits
    .globl _start
    .type  _start,@function
_start:
    sub     rsp, 80                 /* [rsp+0..63]=lim[16], [rsp+64..71]=buf */
    mov     ebx, offset g_globals + 0x7c
    lea     r15, [rbx + G_POS]      /* r15 = &g_pos for the whole run */

    .globl main
    .type  main,@function
main:
.Lu_new_game:
    mov     esi, offset START_FEN
    call    pos_set_fen

.Lu_read_loop:
    mov     ebp, offset g_line
    mov     esi, ebp
    xor     edi, edi
    push    1
    pop     rdx
.Lu_rd:
    xor     eax, eax                /* SYS_READ */
    syscall
    dec     eax
    jnz     .Lu_rd_done             /* ZF=0 on EOF/error */
    mov     al, [rsi]
    cmp     al, 10                  /* '\n' (sets ZF=1) */
    je      .Lu_rd_done
    cmp     al, ' '
    jae     1f
    mov     byte ptr [rsi], ' '
1:
    cmp     esi, offset g_line + 32768
    jae     .Lu_rd
    inc     esi
    jmp     .Lu_rd
.Lu_rd_done:
    mov     byte ptr [rsi], 0       /* preserves ZF */
    jz      .Lu_parse
    cmp     esi, ebp
    jne     .Lu_parse
.Lu_exit:
    push    60                      /* SYS_EXIT (single-threaded) */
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
    mov     edi, offset g_tt
    mov     ecx, 0x4000000          /* 16 * (1 << 22) */
    xor     eax, eax
    rep     stosb
    mov     [rbx + G_NREP], eax
    jmp     .Lu_new_game
3:
    cmp     al, 'g'
    je      .Lu_go
    cmp     al, 'p'
    jne     .Lu_mv_done

.Lu_pos:
    mov     al, [rsi]
    cmp     al, 's'
    jne     6f
    push    rsi
    mov     esi, offset START_FEN
    call    pos_set_fen
    pop     rsi
    call    .Lnext_w
    jmp     .Lu_moves
6:
    cmp     al, 'f'
    jne     .Lu_mv_done
    call    .Lnext_w
    call    pos_set_fen
.Lu_moves:
    and     dword ptr [rbx + G_NREP], 0
.Lu_mv_loop:
    push    rsi
    mov     rdi, r15
    call    pos_hash
    pop     rsi
    call    .Lpush_rep
    call    .Lnext_w
    cmp     byte ptr [rsi], 0
    je      .Lu_mv_done
    mov     edx, esi
    push    rsi
    mov     esi, offset match_uci_cb
    call    gen_legal
    pop     rsi
    test    eax, eax
    jnz     .Lu_mv_loop
.Lu_mv_done:
    jmp     .Lu_read_loop

.Lu_go:
    /* GO_SLOT perfect hash: (s[0] ^ s[4]) >> 1 & 15. */
    mov     rdi, rsp
    xor     eax, eax
    push    64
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
    push    3
    pop     rbp
    cmp     byte ptr [rbx + G_SIDE], 8
    jne     4f
    mov     bpl, 9
4:
    mov     r12d, [rsp + rbp*4]
    mov     r13d, [rsp + 24]
    call    now_ms
    mov     [rbx + G_START], eax
    mov     r14d, 0x7fffffff
    mov     [rbx + G_HARD], r14d
    push    P_TM_SOFT_DIV
    pop     rcx
    mov     eax, [rsp + 48]
    test    eax, eax
    jz      5f
    imul    r12d, eax, P_TM_HARD_DIV
    push    1
    pop     rcx
5:
    test    r12d, r12d
    jz      .Lu_noclock
    mov     eax, r12d
    .if P_TM_HARD_DIV == 16
    shr     eax, 4
    .else
    xor     edx, edx
    push    P_TM_HARD_DIV
    pop     rdi
    div     edi
    .endif
    .if P_TM_OVERHEAD != 0
    sub     eax, P_TM_OVERHEAD
    .endif
    mov     [rbx + G_HARD], eax
    cdq
    idiv    ecx
    mov     r14d, eax
    xor     ebp, 2                  /* slot ^ 2 = inc */
    .if P_TM_INC_PCT == 75
    imul    eax, dword ptr [rsp + rbp*4], 3
    sar     eax, 2
    .else
    imul    eax, dword ptr [rsp + rbp*4], P_TM_INC_PCT
    push    100
    pop     rcx
    cdq
    idiv    ecx
    .endif
    add     r14d, eax
    jmp     .Lu_check_maxd
.Lu_noclock:
    test    r13d, r13d
    jnz     .Lu_start_id
    push    P_BARE_DEPTH
    pop     r13
.Lu_check_maxd:
    test    r13d, r13d
    jnz     .Lu_start_id
    push    64
    pop     r13
.Lu_start_id:
    xor     eax, eax
    mov     [rbx + G_NODES], eax
    mov     [rbx + G_BEST], rax     /* g_best = 0, g_stop = 0 */
    mov     edi, offset g_ord
    mov     ecx, 0x1e104
    rep     stosb

    push    1
    pop     rbp
.Lu_id_loop:
    cmp     ebp, r13d
    jg      .Lu_id_done
    mov     rdi, r15
    mov     esi, -30000
    mov     edx, 30000
    mov     ecx, ebp
    xor     r8d, r8d
    call    search
    cmp     dword ptr [rbx + G_STOP], 0
    jne     .Lu_id_done
    call    now_ms
    sub     eax, [rbx + G_START]
    cmp     eax, r14d
    jge     .Lu_id_done
    inc     ebp
    jmp     .Lu_id_loop
.Lu_id_done:
    mov     esi, offset .Ls_bm
    call    .Lu_out
    mov     edi, [rbx + G_BEST]
    lea     rsi, [rsp + 64]
    call    move_to_uci
    jmp     .Lu_out_loop

.Lpush_rep:
    mov     ecx, [rbx + G_NREP]
    mov     [g_rep + rcx*8], rax
    inc     dword ptr [rbx + G_NREP]
    ret

.Lu_out:
    xor     edx, edx
7:  cmp     byte ptr [rsi + rdx], 0
    je      8f
    inc     edx
    jmp     7b
8:  push    1
    pop     rax
    mov     edi, eax
    syscall
    ret

    .section .rodata.uci_str,"a",@progbits
.Ls_uci:
    .asciz  "id name t1n1\nid author t1n1\nuciok\n"
.Ls_ready:
    .asciz  "readyok\n"
.Ls_bm:
    .asciz  "bestmove "

/* The shipped search; engine.c / chess.c hold the bit-for-bit identical C
 * reference used by the tune and host builds. */
    .section .text.search,"ax",@progbits
    .globl pos_hash
    .type  pos_hash,@function
pos_hash:
    mov     rsi, rdi
    xor     eax, eax
    push    61
    pop     rcx
1:  xor     ax, [rsi]
    add     rsi, 2
    imul    rax, rax, -0x61c8864f
    dec     ecx
    jnz     1b
    ret

    .globl match_uci_cb
    .type  match_uci_cb,@function
match_uci_cb:
    push    rax
    mov     r8, rdx
    mov     edi, esi
    mov     rsi, rsp
    call    move_to_uci
    mov     rdi, rsp
    mov     rsi, r8
1:  lodsb
    scasb
    je      1b
    xor     ecx, ecx
    cmp     byte ptr [rdi - 1], 10
    jne     2f
    cmp     al, ' '
    jg      2f
    mov     cl, 2
2:  mov     eax, ecx
    pop     rdx
    ret

.Ls_collect:
    push    1
    pop     rcx
#if T1N1_F_HIST
    movzx   eax, si
    mov     eax, [g_ord + 260 + rax*4]
    shr     eax, 4
    add     ecx, eax
#endif
#if T1N1_F_KILLER
    cmp     [rdx + 8], esi
    jne     1f
    mov     ecx, 0x20000000
1:
#endif
    mov     eax, esi
    shr     eax, 16
    jz      2f
    and     eax, 0x7ff
    lea     ecx, [rax*8 + 0x20000000]
    mov     eax, esi
    movzx   eax, ah
    movzx   eax, byte ptr [rdi + rax]
    and     al, 7
    sub     ecx, eax
2:
#if T1N1_F_TT
    cmp     [rdx + 4], esi
    jne     3f
    or      ecx, -1
3:
#endif
    mov     eax, [rdx]
    inc     dword ptr [rdx]
    mov     [rdx + rax*8 + 16], esi
    mov     [rdx + rax*8 + 20], ecx
    mov     rsi, rdi
    shl     eax, 7
    lea     rdi, [rdx + rax + 0x700]
    push    122
    pop     rcx
    rep     movsb
    xor     eax, eax
    ret

    .globl search
    .type  search,@function
search:
    /* rbx is still g_globals + 0x7c: every callee preserves it. */
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 0x7540
    mov     r12, rdi
    mov     [rsp + 0x10], esi
    mov     [rsp + 0x14], esi
    mov     r15d, edx
    mov     r14d, ecx
    mov     r13d, r8d

    call    pos_hash
    mov     [rsp], rax

    inc     dword ptr [rbx + G_NODES]
    test    dword ptr [rbx + G_NODES], 1023
    jnz     1f
    call    now_ms
    sub     eax, [rbx + G_START]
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
    and     dword ptr [rsp + 0x44], 0
#if T1N1_F_TT
    mov     eax, [rsp + 4]
    shr     eax, 6
    and     al, -16
    add     eax, offset g_tt
    mov     [rsp + 0x08], rax
    mov     edx, [rsp]
    cmp     [rax], edx
    jne     .Ls_check
    mov     edx, [rax + 4]
    mov     [rsp + 0x44], edx
    movsx   ebp, word ptr [rax + 8]
    test    r13d, r13d
    jz      .Ls_check
    movsx   edx, byte ptr [rax + 10]
    cmp     edx, r14d
    jl      .Ls_check
    movzx   ecx, byte ptr [rax + 11]
    cmp     ebp, r15d
    jl      2f
    or      cl, 2
    jmp     3f
2:  cmp     ebp, [rsp + 0x10]
    jg      3f
    or      cl, 1
3:  cmp     cl, 3
    je      .Ls_ret_ebp
#endif

.Ls_check:
    test    r14d, r14d
    jns     4f
    xor     r14d, r14d
4:
    xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     rdi, r12
    xor     esi, esi
    call    gen_legal
    xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     [rsp + 0x18], eax
    add     r14d, eax
    cmp     r14d, 4
    jl      5f
    cmp     dword ptr [rsp + 0x44], 1
    sbb     r14d, 0                 /* no TT move at depth >= 4 */
5:
    mov     rdi, r12
    call    evaluate
    mov     ebp, eax
    cmp     r13d, 64
    jge     .Ls_ret_ebp

    test    r14d, r14d
    jg      .Ls_prune
    cmp     ebp, r15d
    jge     .Ls_ret_ebp
    cmp     ebp, [rsp + 0x10]
    jle     .Ls_gen
    mov     [rsp + 0x10], ebp
    jmp     .Ls_gen

.Ls_prune:
    cmp     dword ptr [rsp + 0x18], 0
    jne     .Ls_init_best
    cmp     r15d, -29000 + 64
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
    movzx   eax, byte ptr [r12 + POS_EP]
    push    rax
    xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     byte ptr [r12 + POS_EP], NO_SQUARE
    mov     eax, r14d
    .if P_NMP_DIV == 4
    shr     eax, 2
    .else
    xor     edx, edx
    push    P_NMP_DIV
    pop     rcx
    div     ecx
    .endif
    mov     ecx, r14d
    sub     ecx, P_NMP_BASE
    sub     ecx, eax
    mov     rdi, r12
    mov     esi, r15d
    neg     esi
    lea     edx, [rsi + 1]
    lea     r8d, [r13 + 1]
    call    search
    pop     rdx
    xor     byte ptr [r12 + POS_SIDE], COLOR_MASK
    mov     [r12 + POS_EP], dl
    neg     eax
    cmp     eax, r15d
    jl      .Ls_init_best
    mov     ebp, eax
    jmp     .Ls_ret_ebp
#endif
.Ls_init_best:
    mov     ebp, -30000

.Ls_gen:
    and     dword ptr [rsp + 0x40], 0
    mov     eax, [g_ord + r13*4]
    mov     [rsp + 0x48], eax
    test    r14d, r14d
    setle   byte ptr [rbx + G_CAPS]
    mov     rdi, r12
    mov     esi, offset .Ls_collect
    lea     rdx, [rsp + 0x40]
    call    gen_legal
    mov     byte ptr [rbx + G_CAPS], 0
#if T1N1_F_REP
    mov     rax, [rsp]
    call    .Lpush_rep
#endif
    mov     eax, [rsp + 0x44]
    mov     [rsp + 0x20], rax       /* bm = l->ttm, i = 0 */
    mov     r12d, [rsp + 0x10]      /* pos is dead; alpha lives in r12d */

.Ls_mv_loop:
    mov     ecx, [rsp + 0x40]
    xor     eax, eax
    xor     edx, edx
.Ls_pick:
    cmp     edx, ecx
    jae     .Ls_picked
    cmp     [rsp + 0x54 + rdx*8], eax
    jbe     5f
    mov     eax, [rsp + 0x54 + rdx*8]
    mov     esi, edx
5:  inc     edx
    jmp     .Ls_pick
.Ls_picked:
    test    eax, eax
    jz      .Ls_mv_done
    and     dword ptr [rsp + 0x54 + rsi*8], 0
    mov     eax, [rsp + 0x50 + rsi*8]
    mov     [rsp + 0x28], eax
    shl     esi, 7
    lea     rdi, [rsp + 0x740 + rsi]
    mov     [rsp + 0x38], rdi

    xor     edx, edx
#if T1N1_F_LMR
    cmp     r14d, P_LMR_MIN
    jl      .Ls_no_lmr
    mov     ecx, [rsp + 0x24]
    cmp     ecx, P_LMR_MOVES
    jl      .Ls_no_lmr
    test    eax, 0xffff0000
    jnz     .Ls_no_lmr
    cmp     dword ptr [rsp + 0x18], 0
    jne     .Ls_no_lmr
    mov     eax, ecx
    .if P_LMR_DIV == 16
    sar     eax, 4
    .else
    cdq
    push    P_LMR_DIV
    pop     rcx
    idiv    ecx
    .endif
    lea     edx, [rax + 1]
.Ls_no_lmr:
#endif
    lea     ecx, [r14 - 1]
    sub     ecx, edx
    mov     [rsp + 0x2c], ecx
    mov     eax, r15d
#if T1N1_F_PVS
    cmp     dword ptr [rsp + 0x24], 0
    je      6f
    lea     eax, [r12 + 1]
6:
#endif
    mov     [rsp + 0x30], eax

.Ls_research:
    mov     rdi, [rsp + 0x38]
    mov     esi, [rsp + 0x30]
    neg     esi
    mov     edx, r12d
    neg     edx
    mov     ecx, [rsp + 0x2c]
    lea     r8d, [r13 + 1]
    call    search
    cmp     dword ptr [rbx + G_STOP], 0
    jne     .Ls_mv_done
    neg     eax
    cmp     eax, r12d
    jle     .Ls_got_s
    lea     ecx, [r14 - 1]
    cmp     [rsp + 0x2c], ecx
    jne     .Ls_full
    cmp     [rsp + 0x30], r15d
    je      .Ls_got_s
    cmp     eax, r15d
    jge     .Ls_got_s
.Ls_full:
    mov     [rsp + 0x30], r15d
    mov     [rsp + 0x2c], ecx
    jmp     .Ls_research

.Ls_got_s:
    cmp     eax, ebp
    jle     7f
    mov     ebp, eax
7:  cmp     eax, r12d
    jle     .Ls_mv_next
    mov     r12d, eax
    mov     edx, [rsp + 0x28]
    mov     [rsp + 0x20], edx
    test    r13d, r13d
    jnz     8f
    mov     [rbx + G_BEST], edx     /* best fully searched root move */
8:  cmp     eax, r15d
    jl      .Ls_mv_next
    test    edx, 0xffff0000
    jnz     .Ls_mv_done
    mov     [g_ord + r13*4], edx
    mov     eax, r14d
    imul    eax, eax
    movzx   edx, dx
    add     [g_ord + 260 + rdx*4], eax
    jmp     .Ls_mv_done

.Ls_mv_next:
    inc     dword ptr [rsp + 0x24]
    jmp     .Ls_mv_loop

.Ls_mv_done:
#if T1N1_F_REP
    dec     dword ptr [rbx + G_NREP]
#endif
    cmp     ebp, -30000
    jne     9f
    xor     ebp, ebp
    cmp     dword ptr [rsp + 0x18], 0
    je      9f
    lea     ebp, [r13 - 29000]
9:  cmp     dword ptr [rbx + G_STOP], 0
    jne     .Ls_ret_zero
#if T1N1_F_TT
    mov     rax, [rsp + 0x08]
    mov     edx, [rsp]
    mov     [rax], edx
    mov     edx, [rsp + 0x20]
    mov     [rax + 4], edx
    mov     [rax + 8], bp
    mov     edx, r14d
    sub     edx, [rsp + 0x18]       /* depth - inchk */
    mov     [rax + 10], dl
    cmp     ebp, [rsp + 0x14]
    setg    cl
    cmp     ebp, r15d
    jge     10f
    or      cl, 2
10: mov     [rax + 11], cl
#endif
.Ls_ret_ebp:
    mov     eax, ebp
    jmp     .Ls_epi
.Ls_ret_zero:
    xor     eax, eax
.Ls_epi:
    add     rsp, 0x7540
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    ret
#endif
#endif
