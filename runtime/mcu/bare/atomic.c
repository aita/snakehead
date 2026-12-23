// SPDX-License-Identifier: MIT
/*
 * The atomic operations a core without atomic instructions calls functions for (ARMv4T has no
 * ldrex/strex, MIPS I no ll/sc), on a machine where one thread touches the runtime's data: each
 * is the plain operation. An interrupt handler of the board uses none of them.
 */
#include <stdbool.h>
#include <stdint.h>

#pragma GCC diagnostic ignored "-Wbuiltin-declaration-mismatch"

#define SNAKEHEAD_ATOMIC_RMW(N, T, NAME, OP)                         \
    T __atomic_fetch_##NAME##_##N(volatile void *p, T v, int order)  \
    {                                                                 \
        (void)order;                                                  \
        volatile T *a = (volatile T *)p;                              \
        const T old = *a;                                             \
        *a = (T)(OP);                                                 \
        return old;                                                   \
    }

#define SNAKEHEAD_ATOMIC_ALL(N, T)                                                              \
    SNAKEHEAD_ATOMIC_RMW(N, T, add, old + v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, sub, old - v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, and, old & v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, or, old | v)                                                     \
    SNAKEHEAD_ATOMIC_RMW(N, T, xor, old ^ v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, exchange_value, v)                                               \
    T __atomic_exchange_##N(volatile void *p, T v, int order)                                   \
    {                                                                                           \
        return __atomic_fetch_exchange_value_##N(p, v, order);                                  \
    }                                                                                           \
    bool __atomic_compare_exchange_##N(volatile void *p, void *expected, T desired, bool weak, \
                                       int success, int failure)                                \
    {                                                                                           \
        (void)weak, (void)success, (void)failure;                                               \
        volatile T *a = (volatile T *)p;                                                        \
        T *e = (T *)expected;                                                                   \
        const T old = *a;                                                                       \
        if (old == *e) {                                                                        \
            *a = desired;                                                                       \
            return true;                                                                        \
        }                                                                                       \
        *e = old;                                                                               \
        return false;                                                                           \
    }                                                                                           \
    T __atomic_load_##N(const volatile void *p, int order)                                      \
    {                                                                                           \
        (void)order;                                                                            \
        return *(const volatile T *)p;                                                          \
    }                                                                                           \
    void __atomic_store_##N(volatile void *p, T v, int order)                                   \
    {                                                                                           \
        (void)order;                                                                            \
        *(volatile T *)p = v;                                                                   \
    }

SNAKEHEAD_ATOMIC_ALL(1, uint8_t)
SNAKEHEAD_ATOMIC_ALL(2, uint16_t)
SNAKEHEAD_ATOMIC_ALL(4, uint32_t)
SNAKEHEAD_ATOMIC_ALL(8, uint64_t)

void __sync_synchronize(void) { __asm__ volatile("" ::: "memory"); }
