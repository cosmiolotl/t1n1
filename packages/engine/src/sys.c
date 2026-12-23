#include "sys.h"

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
/* Enter C by a call so the kernel's 16-byte aligned stack gains the ABI
 * return address slot. */
__asm__(".section .text._start,\"ax\",@progbits\n"
        ".globl _start\n"
        "_start: call main\n"
        ".previous\n");
#endif

/* `used`: GCC may emit calls to these after LTO decided what is referenced.
 * rep movsb/stosb are the smallest form and, with ERMS, fast enough to clear
 * the 48 MB transposition table. */
__attribute__((used)) void *memcpy(void *dst, const void *src, usize n)
{
    void *d = dst;
    __asm__ volatile("rep movsb" : "+D"(d), "+S"(src), "+c"(n) : : "memory");
    return dst;
}

__attribute__((used)) void *memset(void *dst, int c, usize n)
{
    void *d = dst;
    __asm__ volatile("rep stosb" : "+D"(d), "+c"(n) : "a"(c) : "memory");
    return dst;
}
