/* SPDX-License-Identifier: MIT */
/* The iOS SDK has no such header: what the random source would be there (an experiment) */
#pragma once
#include <stdlib.h>
static inline int snk_getentropy(void *p, size_t n) { arc4random_buf(p, n); return 0; }
#define getentropy snk_getentropy
