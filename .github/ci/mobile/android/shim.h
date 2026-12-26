/* SPDX-License-Identifier: MIT */
/* copy_file_range is in Android's C library from API 34 on: before, the answer of a kernel without it (an experiment) */
extern int *__errno(void);
static inline long snk_copy_file_range(int in, void *at, int out, void *to, unsigned long n, unsigned flags)
{
    (void)in, (void)at, (void)out, (void)to, (void)n, (void)flags;
    *__errno() = 38;
    return -1;
}
#define copy_file_range snk_copy_file_range
