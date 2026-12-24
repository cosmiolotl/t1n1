#ifndef T1N1_PARAMS_H
#define T1N1_PARAMS_H

#define T1N1_SEARCH_PARAMS(X) \
    X(RFP_DEPTH,    6,   1,  12, 1,   0.002) \
    X(RFP_MARGIN,  71,  20, 250, 10,  0.002) \
    X(NMP_MIN,      4,   1,   8, 1,   0.002) \
    X(NMP_BASE,     3,   2,   6, 1,   0.002) \
    X(NMP_DIV,      4,   2,  12, 1,   0.002) \
    X(LMR_MIN,      3,   2,   8, 1,   0.002) \
    X(LMR_MOVES,    3,   1,  12, 1,   0.002) \
    X(LMR_DIV,      8,   2,  24, 1,   0.002) \
    X(FUT_MARGIN, 100,  20, 300, 10,  0.002) \
    X(HIST_MAX,  1600, 200,4000, 100, 0.002) \
    X(ASP_MARGIN,  30,   5, 200, 10,  0.002) \
    X(ASP_SHIFT,    4,   1,   6, 1,   0.002) \
    X(BARE_DEPTH,   4,   1,  12, 1,   0.002)

#define T1N1_TIME_PARAMS(X) \
    X(TM_OVERHEAD,  0,   0, 200, 5,   0.002) \
    X(TM_SOFT_DIV,  8,   1,  20, 1,   0.002) \
    X(TM_INC_PCT, 100,   0, 100, 8,   0.002) \
    X(TM_HARD_DIV,  8,   2,  40, 1,   0.002)

#ifndef T1N1_F_TT
#define T1N1_F_TT   1
#endif
#ifndef T1N1_F_PVS
#define T1N1_F_PVS  1
#endif
#ifndef T1N1_F_RFP
#define T1N1_F_RFP  1
#endif
#ifndef T1N1_F_REP
#define T1N1_F_REP  1
#endif
#ifndef T1N1_F_HIST
#define T1N1_F_HIST 1
#endif
#ifndef T1N1_F_NMP
#define T1N1_F_NMP  1
#endif
#ifndef T1N1_F_LMR
#define T1N1_F_LMR  1
#endif

/* BEGIN t1n1-train eval */
/* s8 tables. Material order P, K, N, B, R, Q, tempo, bishop pair
 * POS has king shield, passer king  distance, passer neighbours, pawn attacks, 
 * threats and neighbouring pawns. FILE and PROT are per piece, P..Q: pawns ahead
 * on the file, defended by a pawn.
 * Rows run from the home rank up, P/K use a..h, N/B/R/Q use a..d */
#define EVAL_STEP 8
#define EVAL_MAT_MG 11, 0, 47, 50, 72, 127
#define EVAL_EXTRA_MG 5, 6
#define EVAL_POS_MG 2, 0, 1, -9, 7, 1
#define EVAL_MOB_MG 2, 2, 2, 1
#define EVAL_PASS_MG 0, -1, -2, 2, 6, 11
#define EVAL_PASS_FREE_MG 0, -1, 2, -1, 1, 6
#define EVAL_FILE_MG -2, 3, 1, 1, -2, 1
#define EVAL_PROT_MG 2, -7, 1, 1, 1, -2
#define EVAL_P_MG \
     -4,   0,  -2,  -2,  -2,   2,   4,   0, /* P2 */ \
     -4,   0,  -2,  -2,   0,   0,   4,   0, /* P3 */ \
     -4,   0,   0,   2,   2,   2,   2,   0, /* P4 */ \
     -2,   2,   2,   4,   6,   6,   4,   2, /* P5 */ \
     -2,   0,   4,   6,   6,   8,   4,   6, /* P6 */ \
      4,   4,   4,   4,   4,   4,   4,   4  /* P7 */
#define EVAL_K_MG \
     -6,   2,   0,  -6,  -2,  -4,   4,   4, /* K1 */ \
     -6,  -6,  -6,  -8,  -8,  -6,  -2,   0, /* K2 */ \
     -8,  -8,  -8, -12, -10,  -8,  -6,  -6, /* K3 */ \
     -8,  -8,  -8, -10, -10,  -8,  -8,  -8, /* K4 */ \
     -8,  -8,  -8,  -8,  -8,  -8,  -8,  -8, /* K5 */ \
     -8,  -8,  -8,  -8,  -8,  -8,  -8,  -8, /* K6 */ \
     -8,  -8,  -8,  -8,  -8,  -8,  -8,  -8, /* K7 */ \
     -8,  -8,  -8,  -8,  -8,  -8,  -8,  -8  /* K8 */
#define EVAL_N_MG \
      0,   0,   2,   2, /* N1 */ \
      2,   2,   2,   4, /* N2 */ \
      0,   2,   2,   4, /* N3 */ \
      2,   4,   6,   6, /* N4 */ \
      4,   4,   6,   8, /* N5 */ \
      2,   4,   6,   8, /* N6 */ \
     -2,   0,   4,   4, /* N7 */ \
    -14,   0,   4,   4  /* N8 */
#define EVAL_B_MG \
      0,   0,  -2,  -2, /* B1 */ \
      2,   2,   2,   0, /* B2 */ \
      0,   0,   0,   0, /* B3 */ \
      0,   0,   0,   4, /* B4 */ \
      0,   0,   2,   4, /* B5 */ \
      0,   0,   2,   4, /* B6 */ \
     -4,  -4,  -2,  -2, /* B7 */ \
     -4,  -4,  -2,  -2  /* B8 */
#define EVAL_R_MG \
      0,   0,   2,   2, /* R1 */ \
     -4,   0,   0,   0, /* R2 */ \
     -2,  -2,  -2,  -2, /* R3 */ \
     -2,  -2,   0,   0, /* R4 */ \
      0,   0,   0,   2, /* R5 */ \
      2,   2,   4,   4, /* R6 */ \
      2,   2,   4,   4, /* R7 */ \
      2,   2,   4,   4  /* R8 */
#define EVAL_Q_MG \
     12,  12,  12,  14, /* Q1 */ \
     12,  12,  14,  14, /* Q2 */ \
     12,  14,  14,  14, /* Q3 */ \
     12,  14,  14,  14, /* Q4 */ \
     12,  12,  14,  14, /* Q5 */ \
     12,  12,  14,  16, /* Q6 */ \
     10,  10,  12,  12, /* Q7 */ \
     10,  10,  12,  12  /* Q8 */
#define EVAL_MAT_EG 7, 0, 25, 29, 56, 105
#define EVAL_EXTRA_EG 1, 5
#define EVAL_POS_EG -1, 2, 2, -3, 4, 1
#define EVAL_MOB_EG 2, 1, 0, 2
#define EVAL_PASS_EG 1, 1, 2, 3, 7, 10
#define EVAL_PASS_FREE_EG 1, 2, 2, 5, 7, 13
#define EVAL_FILE_EG -1, -1, 0, 0, -1, -4
#define EVAL_PROT_EG 2, 4, 1, 2, 0, 5
#define EVAL_P_EG \
      2,   0,   2,   2,   2,   2,   0,   0, /* P2 */ \
      2,   0,   2,   2,   0,   0,   0,   0, /* P3 */ \
      2,   2,   0,   0,   0,   0,   2,   0, /* P4 */ \
      4,   2,   2,   0,   0,   0,   2,   0, /* P5 */ \
      4,   4,   2,   0,   0,   0,   0,   0, /* P6 */ \
      4,   4,   2,   0,   0,   0,   0,   0  /* P7 */
#define EVAL_K_EG \
      0,  -2,  -2,  -2,  -4,  -4,  -4,  -8, /* K1 */ \
      0,   2,   2,   2,   2,   2,   0,  -2, /* K2 */ \
      0,   2,   2,   2,   2,   2,   2,   0, /* K3 */ \
      0,   2,   2,   2,   2,   2,   2,   0, /* K4 */ \
      0,   2,   2,   2,   2,   2,   2,   0, /* K5 */ \
      0,   2,   2,   2,   2,   4,   2,   0, /* K6 */ \
      6,   6,   6,   6,   6,   6,   6,   0, /* K7 */ \
      6,   6,   6,   6,   6,   6,   6,   0  /* K8 */
#define EVAL_N_EG \
     -6,  -6,  -4,  -4, /* N1 */ \
     -4,  -4,  -4,  -4, /* N2 */ \
     -4,  -2,  -2,  -2, /* N3 */ \
     -2,  -2,  -2,  -2, /* N4 */ \
     -2,  -2,  -2,  -2, /* N5 */ \
     -2,  -2,  -2,  -2, /* N6 */ \
     -2,  -2,  -2,  -2, /* N7 */ \
     -2,  -2,  -2,  -2  /* N8 */
#define EVAL_B_EG \
     -4,  -4,  -4,  -2, /* B1 */ \
     -4,  -4,  -4,  -2, /* B2 */ \
     -2,  -2,  -2,  -2, /* B3 */ \
     -2,  -2,  -2,  -2, /* B4 */ \
     -2,  -2,  -2,  -2, /* B5 */ \
     -2,  -2,  -2,  -2, /* B6 */ \
     -2,  -2,  -2,  -2, /* B7 */ \
     -2,  -2,  -2,  -2  /* B8 */
#define EVAL_R_EG \
     -4,  -4,  -4,  -4, /* R1 */ \
     -4,  -4,  -4,  -4, /* R2 */ \
     -4,  -4,  -4,  -4, /* R3 */ \
     -2,  -2,  -2,  -2, /* R4 */ \
     -2,  -2,  -2,  -2, /* R5 */ \
     -2,  -2,  -2,  -2, /* R6 */ \
     -2,  -2,  -2,  -2, /* R7 */ \
     -2,  -2,  -2,  -2  /* R8 */
#define EVAL_Q_EG \
     -4,  -4,  -4,  -6, /* Q1 */ \
     -4,  -4,  -4,  -4, /* Q2 */ \
      0,   0,   0,  -2, /* Q3 */ \
      2,   2,   2,   2, /* Q4 */ \
      2,   2,   2,   2, /* Q5 */ \
      2,   2,   2,   2, /* Q6 */ \
      2,   2,   2,   2, /* Q7 */ \
      2,   2,   2,   2  /* Q8 */
/* END t1n1-train eval */

#endif
