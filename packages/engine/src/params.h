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
    X(TM_INC_PCT,  50,   0, 100, 8,   0.002) \
    X(TM_HARD_DIV, 16,   2,  40, 1,   0.002)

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
 * threats and pawn support.
 * Rows run from the home rank up, P/K use a..h, N/B/R/Q use a..d */
#define EVAL_STEP 8
#define EVAL_MAT_MG 10, 0, 47, 49, 62, 127
#define EVAL_EXTRA_MG 4, 5
#define EVAL_POS_MG 1, -2, -1, -7, 6, 1
#define EVAL_MOB_MG 1, 1, 2, 1
#define EVAL_PASS_MG -1, -3, -3, -3, 0, 7
#define EVAL_PASS_FREE_MG 0, 0, 0, 0, 0, 0
#define EVAL_P_MG \
     -2,   0,   0,  -2,  -2,   2,   2,   0, /* P2 */ \
     -2,   0,   0,   0,   0,   2,   4,   0, /* P3 */ \
     -2,   0,   2,   2,   2,   2,   0,   0, /* P4 */ \
     -2,   2,   2,   4,   4,   4,   4,   0, /* P5 */ \
      2,   2,   2,   4,   4,   4,   4,   4, /* P6 */ \
      2,   2,   2,   4,   4,   4,   4,   4  /* P7 */
#define EVAL_K_MG \
     -6,  -2,  -4,  -6,  -2,  -6,   0,  -4, /* K1 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -4,  -4, /* K2 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K3 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K4 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K5 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K6 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6, /* K7 */ \
     -6,  -6,  -6,  -6,  -6,  -6,  -6,  -6  /* K8 */
#define EVAL_N_MG \
     -2,   0,   0,   0, /* N1 */ \
     -2,   0,   0,   2, /* N2 */ \
     -2,   0,   2,   2, /* N3 */ \
      0,   0,   4,   4, /* N4 */ \
      2,   2,   4,   6, /* N5 */ \
      2,   2,   4,   6, /* N6 */ \
     -6,   0,   0,   0, /* N7 */ \
     -8,   0,   0,   0  /* N8 */
#define EVAL_B_MG \
      0,   0,  -2,  -2, /* B1 */ \
      0,   2,   2,   0, /* B2 */ \
      0,   2,   2,   0, /* B3 */ \
      0,   0,   2,   4, /* B4 */ \
      0,   0,   2,   4, /* B5 */ \
      0,   0,   2,   4, /* B6 */ \
      0,   0,   0,   0, /* B7 */ \
      0,   0,   0,   0  /* B8 */
#define EVAL_R_MG \
     -2,  -2,   2,   2, /* R1 */ \
     -4,  -2,   0,   0, /* R2 */ \
     -4,  -2,   0,   0, /* R3 */ \
     -2,  -2,   0,   0, /* R4 */ \
      0,   0,   2,   4, /* R5 */ \
      2,   2,   2,   4, /* R6 */ \
      2,   2,   4,   4, /* R7 */ \
      2,   2,   4,   4  /* R8 */
#define EVAL_Q_MG \
      6,   6,   6,   8, /* Q1 */ \
      6,   6,   8,   8, /* Q2 */ \
      6,   6,   8,   8, /* Q3 */ \
      6,   6,   8,   8, /* Q4 */ \
      6,   6,   8,   8, /* Q5 */ \
      6,   6,   8,   8, /* Q6 */ \
      6,   6,   8,   8, /* Q7 */ \
      6,   6,   8,   8  /* Q8 */
#define EVAL_MAT_EG 8, 0, 31, 33, 62, 109
#define EVAL_EXTRA_EG 1, 6
#define EVAL_POS_EG 0, 3, 3, -3, 2, 2
#define EVAL_MOB_EG 2, 1, 0, 1
#define EVAL_PASS_EG 2, 2, 4, 7, 11, 12
#define EVAL_PASS_FREE_EG 1, 1, 2, 4, 7, 14
#define EVAL_P_EG \
      0,   0,   0,   0,   0,   2,   0,   0, /* P2 */ \
      0,   0,   0,   0,   0,   0,   0,   0, /* P3 */ \
      0,   0,   0,   0,   0,   0,   2,   2, /* P4 */ \
      2,   2,   0,   0,   0,   0,   2,   2, /* P5 */ \
      2,   2,   2,   2,   2,   2,   2,   2, /* P6 */ \
      2,   2,   2,   2,   2,   2,   2,   2  /* P7 */
#define EVAL_K_EG \
      0,   0,   0,  -2,  -2,  -2,  -2,  -2, /* K1 */ \
      0,   0,   0,   0,   0,   0,   0,   0, /* K2 */ \
      0,   0,   0,   0,   2,   2,   2,   0, /* K3 */ \
      0,   0,   2,   2,   2,   2,   2,   2, /* K4 */ \
      2,   2,   2,   2,   2,   2,   2,   2, /* K5 */ \
      2,   2,   2,   2,   2,   2,   2,   2, /* K6 */ \
      2,   2,   2,   2,   2,   2,   2,   2, /* K7 */ \
      2,   2,   2,   2,   2,   2,   2,   2  /* K8 */
#define EVAL_N_EG \
     -6,  -6,  -4,  -4, /* N1 */ \
     -4,  -4,  -4,  -4, /* N2 */ \
     -4,  -4,  -4,  -4, /* N3 */ \
     -2,  -2,  -2,  -2, /* N4 */ \
     -2,  -2,  -2,  -2, /* N5 */ \
     -2,  -2,  -2,  -2, /* N6 */ \
     -2,  -2,  -2,  -2, /* N7 */ \
     -2,  -2,  -2,  -2  /* N8 */
#define EVAL_B_EG \
     -4,  -4,  -4,  -2, /* B1 */ \
     -4,  -4,  -4,  -2, /* B2 */ \
     -2,  -2,  -2,   0, /* B3 */ \
     -2,  -2,  -2,  -2, /* B4 */ \
     -2,  -2,  -2,  -2, /* B5 */ \
     -2,  -2,  -2,  -2, /* B6 */ \
     -2,  -2,  -2,  -2, /* B7 */ \
     -2,  -2,  -2,  -2  /* B8 */
#define EVAL_R_EG \
     -6,  -4,  -4,  -4, /* R1 */ \
     -4,  -4,  -4,  -4, /* R2 */ \
     -4,  -4,  -4,  -4, /* R3 */ \
     -2,  -2,  -2,  -2, /* R4 */ \
     -2,  -2,  -2,  -2, /* R5 */ \
      0,   0,   0,   0, /* R6 */ \
      0,   0,   0,   0, /* R7 */ \
      0,   0,   0,   0  /* R8 */
#define EVAL_Q_EG \
     -4,  -4,  -4,  -4, /* Q1 */ \
     -4,  -4,  -4,  -4, /* Q2 */ \
     -2,  -2,  -2,  -2, /* Q3 */ \
      2,   2,   2,   2, /* Q4 */ \
      2,   2,   2,   2, /* Q5 */ \
      2,   2,   2,   2, /* Q6 */ \
      2,   2,   2,   2, /* Q7 */ \
      2,   2,   2,   2  /* Q8 */
/* END t1n1-train eval */

#endif
