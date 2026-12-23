#ifndef T1N1_SYS_H
#define T1N1_SYS_H

typedef unsigned char      u8;
typedef signed char        s8;
typedef unsigned short     u16;
typedef unsigned int       u32;
typedef unsigned long long u64;
typedef unsigned long      usize;

#define SYS_READ        0
#define SYS_WRITE       1
#define SYS_CLOCK_GETTIME 228
#define SYS_EXIT_GROUP  231
#define CLOCK_MONOTONIC_ID 1

static inline long sys_call3(long nr, long a, long b, long c)
{
    long ret;
    __asm__ volatile("syscall"
                     : "=a"(ret)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return ret;
}

static inline long sys_read(int fd, void *buf, usize len)
{
    return sys_call3(SYS_READ, fd, (long)buf, (long)len);
}

static inline long sys_write(int fd, const void *buf, usize len)
{
    return sys_call3(SYS_WRITE, fd, (long)buf, (long)len);
}

static inline __attribute__((noreturn)) void sys_exit(int code)
{
    for (;;)
        sys_call3(SYS_EXIT_GROUP, code, 0, 0);
}

#ifdef T1N1_HOST
#include <string.h>
#include <time.h>

static inline u64 now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (u64)ts.tv_sec * 1000 + (u64)ts.tv_nsec / 1000000;
}
#else
/* Out-of-line, not macros: GCC emits its own calls to these (e.g. for
 * struct copies). */
void *memcpy(void *dst, const void *src, usize n);
void *memset(void *dst, int c, usize n);

/* The shipped build implements now_ms in movegen.S. */
#ifdef T1N1_TUNE
static inline u64 now_ms(void)
{
    u64 ts[2];
    sys_call3(SYS_CLOCK_GETTIME, CLOCK_MONOTONIC_ID, (long)ts, 0);
    return ts[0] * 1000 + ts[1] / 1000000;
}
#else
u32 now_ms(void);
#endif
#endif

static inline usize str_len(const char *s)
{
    usize n = 0;
    while (s[n])
        n++;
    return n;
}

static inline void out_str(const char *s)
{
    sys_write(1, s, str_len(s));
}

#endif
