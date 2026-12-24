#include "sys.h"

#if defined(T1N1_TUNE) || defined(T1N1_PERFT) || defined(T1N1_HOST)
/* The call pushes the return slot the ABI expects: the kernel enters 16-byte aligned. */
__asm__(".section .text._start,\"ax\",@progbits\n"
        ".globl _start\n"
        "_start: call main\n"
        ".previous\n");
#endif

/* `used`: GCC emits calls to these after LTO has dropped them. */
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
