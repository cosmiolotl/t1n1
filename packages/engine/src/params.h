#ifndef T1N1_PARAMS_H
#define T1N1_PARAMS_H

#define T1N1_SEARCH_PARAMS(X) \
    X(RFP_DEPTH,    6,   1,  12, 1,   0.002) \
    X(RFP_MARGIN,  71,  20, 250, 10,  0.002) \
    X(RAZ_MARGIN, 200,  50, 600, 25,  0.002) \
    X(NMP_MIN,      4,   1,   8, 1,   0.002) \
    X(NMP_BASE,     3,   2,   6, 1,   0.002) \
    X(NMP_DIV,      4,   2,  12, 1,   0.002) \
    X(LMR_MIN,      3,   2,   8, 1,   0.002) \
    X(LMR_MOVES,    3,   1,  12, 1,   0.002) \
    X(LMR_DIV,     16,   2,  24, 1,   0.002) \
    X(BARE_DEPTH,   4,   1,  12, 1,   0.002)

#define T1N1_TIME_PARAMS(X) \
    X(TM_OVERHEAD,  0,   0, 200, 5,   0.002) \
    X(TM_SOFT_DIV,  6,   1,  20, 1,   0.002) \
    X(TM_INC_PCT,  60,   0, 100, 8,   0.002) \
    X(TM_HARD_DIV, 16,   2,  40, 1,   0.002)

#ifndef T1N1_F_TT
#define T1N1_F_TT     1
#endif
#ifndef T1N1_F_PVS
#define T1N1_F_PVS    1
#endif
#ifndef T1N1_F_RFP
#define T1N1_F_RFP    1
#endif
#ifndef T1N1_F_REP
#define T1N1_F_REP    1
#endif
#ifndef T1N1_F_KILLER
#define T1N1_F_KILLER 1
#endif
#ifndef T1N1_F_HIST
#define T1N1_F_HIST   1
#endif
#ifndef T1N1_F_NMP
#define T1N1_F_NMP    1
#endif
#ifndef T1N1_F_LMR
#define T1N1_F_LMR    1
#endif

/* BEGIN t1n1-train eval */
/* Phase-major s8 tables. Material order P, K, N, B, R, Q.
 * Extras are tempo and bishop pair. Rows run from the home rank up.
 * P and K use files a..h, N/B/R/Q use a..d mirrored about the centre. */
#define EVAL_STEP 8
#define EVAL_MAT_MG 9, 0, 45, 45, 58, 127
#define EVAL_EXTRA_MG 3, 3
#define EVAL_POS_MG 2, 1, 2, -6, 5, 2
#define EVAL_MOB_MG 0, 1, 1, 1
#define EVAL_PASS_MG 0, -2, -2, 0, 4, 6
#define EVAL_PASS_FREE_MG 0, 0, 1, 0, 0, 3
#define EVAL_P_MG \
     -4,   0,   0,  -4,  -1,   2,   4,  -2, /* P2 */ \
     -4,  -2,   0,  -2,   0,   0,   2,  -2, /* P3 */ \
     -4,  -1,   5,   3,   4,   2,   2,  -2, /* P4 */ \
     -2,   2,   2,   4,   4,   4,   4,   0, /* P5 */ \
      0,   2,   2,   4,   4,   4,   4,   0, /* P6 */ \
      2,   2,   2,   4,   4,   4,   0,   0  /* P7 */
#define EVAL_K_MG \
      2,   4,   2,  -6,  -2,  -4,   2,   2, /* K1 */ \
      2,   0,  -4,  -8,  -8,  -4,  -2,   0, /* K2 */ \
     -6,  -6,  -6, -10, -10, -10,  -6,  -6, /* K3 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K4 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K5 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K6 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K7 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6  /* K8 */
#define EVAL_N_MG \
     -4,  -3,  -2,   0, /* N1 */ \
     -2,   0,   0,   0, /* N2 */ \
     -2,   2,   2,   2, /* N3 */ \
      0,   1,   4,   4, /* N4 */ \
      2,   1,   4,   5, /* N5 */ \
      2,   4,   4,   4, /* N6 */ \
      0,   2,   2,   2, /* N7 */ \
    -10,   2,   2,   2  /* N8 */
#define EVAL_B_MG \
      0,   0,  -1,  -2, /* B1 */ \
      0,   2,   0,   0, /* B2 */ \
      0,   0,   0,   0, /* B3 */ \
      0,   0,   0,   0, /* B4 */ \
      0,   1,   2,   2, /* B5 */ \
      0,   0,   2,   2, /* B6 */ \
      0,   0,   0,   0, /* B7 */ \
      0,   0,   0,   0  /* B8 */
#define EVAL_R_MG \
     -2,  -2,   0,   0, /* R1 */ \
     -4,  -2,   0,   0, /* R2 */ \
     -4,  -2,   0,   0, /* R3 */ \
     -4,  -2,   0,   0, /* R4 */ \
      0,   0,   0,   0, /* R5 */ \
      2,   2,   2,   2, /* R6 */ \
      2,   2,   2,   2, /* R7 */ \
      2,   2,   2,   2  /* R8 */
#define EVAL_Q_MG \
      2,   2,   2,   2, /* Q1 */ \
      2,   2,   4,   2, /* Q2 */ \
      2,   2,   2,   2, /* Q3 */ \
      2,   2,   2,   2, /* Q4 */ \
      2,   2,   2,   1, /* Q5 */ \
      2,   2,   2,   2, /* Q6 */ \
      2,   2,   2,   2, /* Q7 */ \
      2,   2,   2,   2  /* Q8 */
#define EVAL_MAT_EG 9, 0, 32, 33, 58, 102
#define EVAL_EXTRA_EG 1, 6
#define EVAL_POS_EG 0, 0, -2, -3, 2, 2
#define EVAL_MOB_EG 1, 1, 1, 1
#define EVAL_PASS_EG 0, 2, 3, 2, 4, 10
#define EVAL_PASS_FREE_EG 1, 3, 2, 6, 10, 13
#define EVAL_P_EG \
      2,   2,   2,   2,   2,   1,   2,   0, /* P2 */ \
      0,   2,   0,   0,   0,   0,   0,   0, /* P3 */ \
      2,   2,  -1,   0,  -2,   0,   2,   2, /* P4 */ \
      2,   2,   0,  -2,   0,   0,   2,   2, /* P5 */ \
      4,   4,   2,   0,   0,   2,   4,   4, /* P6 */ \
      4,   4,   2,   0,   0,   2,   4,   4  /* P7 */
#define EVAL_K_EG \
     -4,  -4,  -4,  -4,  -4,  -4,  -4,  -6, /* K1 */ \
     -4,  -2,   0,   0,   0,   0,  -2,  -4, /* K2 */ \
     -2,   0,   0,   2,   2,   2,   0,  -2, /* K3 */ \
      0,   0,   2,   2,   2,   2,   0,   0, /* K4 */ \
      2,   2,   4,   4,   4,   4,   4,   0, /* K5 */ \
      2,   4,   4,   4,   4,   4,   4,   2, /* K6 */ \
      2,   4,   4,   4,   4,   4,   4,   2, /* K7 */ \
      2,   4,   4,   4,   4,   4,   2,   2  /* K8 */
#define EVAL_N_EG \
     -4,  -4,  -4,  -4, /* N1 */ \
     -4,  -4,  -2,  -2, /* N2 */ \
     -4,  -4,  -2,  -2, /* N3 */ \
     -2,  -2,  -2,  -2, /* N4 */ \
     -2,  -2,  -2,  -2, /* N5 */ \
     -2,  -2,  -2,  -2, /* N6 */ \
     -2,  -2,  -2,  -2, /* N7 */ \
     -2,  -2,  -4,  -2  /* N8 */
#define EVAL_B_EG \
     -4,  -4,  -4,  -4, /* B1 */ \
     -4,  -4,  -4,  -4, /* B2 */ \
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
     -6,  -6,  -6,  -6, /* Q1 */ \
     -6,  -6,  -6,  -6, /* Q2 */ \
     -2,  -2,  -2,  -2, /* Q3 */ \
      0,   0,   0,   0, /* Q4 */ \
      2,   2,   2,   2, /* Q5 */ \
      2,   2,   2,   2, /* Q6 */ \
      2,   2,   2,   2, /* Q7 */ \
      2,   2,   2,   2  /* Q8 */
/* END t1n1-train eval */

#endif
