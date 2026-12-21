// SPDX-License-Identifier: MIT
/*
 * The atomic read-modify-writes an ARMv6-M core (the RP2040's Cortex-M0+) has no
 * instructions for: it has no ldrex/strex, so GCC calls __atomic_* functions for
 * std::atomic's fetch_add, exchange, compare_exchange and the rest, and for every
 * access of 8 bytes. Here each is done with the core's interrupts masked
 * (PRIMASK), which makes it atomic on one core: the program's tasks run on one
 * core (snakehead_freertos.h), and an interrupt handler that touches the same
 * atomic sees it before or after, never halfway. pico-sdk's pico_atomic does the
 * same with its hardware spinlock as well, for two cores: the Pico build links
 * that instead (boards/pico/CMakeLists.txt). docs/design/microcontroller.md,
 * open point 3.
 *
 * Built by runtime/mcu/build.py --cpu cortex-m0plus (qemu-mps2), where only the
 * functions the runtime calls are linked in (--gc-sections).
 */
#include <stdbool.h>
#include <stdint.h>

#if defined(__ARM_ARCH_6M__)

static inline uint32_t mask(void)
{
    uint32_t primask;
    __asm__ volatile("mrs %0, primask\n cpsid i" : "=r"(primask)::"memory");
    return primask;
}

static inline void unmask(uint32_t primask)
{
    __asm__ volatile("msr primask, %0" ::"r"(primask) : "memory");
}

#define SNAKEHEAD_ATOMIC_RMW(N, T, NAME, OP)                                \
    T __atomic_fetch_##NAME##_##N(volatile void *p, T v, int order)         \
    {                                                                        \
        (void)order;                                                         \
        volatile T *a = (volatile T *)p;                                     \
        const uint32_t m = mask();                                           \
        const T old = *a;                                                    \
        *a = (T)(OP);                                                        \
        unmask(m);                                                           \
        return old;                                                          \
    }

#define SNAKEHEAD_ATOMIC_ALL(N, T)                                                              \
    SNAKEHEAD_ATOMIC_RMW(N, T, add, old + v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, sub, old - v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, and, old & v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, or, old | v)                                                     \
    SNAKEHEAD_ATOMIC_RMW(N, T, xor, old ^ v)                                                    \
    SNAKEHEAD_ATOMIC_RMW(N, T, nand, ~(old & v))                                                \
    T __atomic_exchange_##N(volatile void *p, T v, int order)                                   \
    {                                                                                           \
        (void)order;                                                                            \
        volatile T *a = (volatile T *)p;                                                        \
        const uint32_t m = mask();                                                              \
        const T old = *a;                                                                       \
        *a = v;                                                                                 \
        unmask(m);                                                                              \
        return old;                                                                             \
    }                                                                                           \
    bool __atomic_compare_exchange_##N(volatile void *p, void *expected, T desired, bool weak, \
                                       int success, int failure)                                \
    {                                                                                           \
        (void)weak;                                                                             \
        (void)success;                                                                          \
        (void)failure;                                                                          \
        volatile T *a = (volatile T *)p;                                                        \
        T *e = (T *)expected;                                                                   \
        const uint32_t m = mask();                                                              \
        const T old = *a;                                                                       \
        const bool same = old == *e;                                                            \
        if (same)                                                                               \
            *a = desired;                                                                       \
        unmask(m);                                                                              \
        if (!same)                                                                              \
            *e = old;                                                                           \
        return same;                                                                            \
    }                                                                                           \
    T __atomic_load_##N(const volatile void *p, int order)                                      \
    {                                                                                           \
        (void)order;                                                                            \
        const uint32_t m = mask();                                                              \
        const T v = *(const volatile T *)p;                                                     \
        unmask(m);                                                                              \
        return v;                                                                               \
    }                                                                                           \
    void __atomic_store_##N(volatile void *p, T v, int order)                                   \
    {                                                                                           \
        (void)order;                                                                            \
        const uint32_t m = mask();                                                              \
        *(volatile T *)p = v;                                                                   \
        unmask(m);                                                                              \
    }

/* (GCC's own prototypes for these builtins differ in their pointer types: the
 * definitions are what the calls link to, by name) */
#pragma GCC diagnostic ignored "-Wbuiltin-declaration-mismatch"
SNAKEHEAD_ATOMIC_ALL(1, uint8_t)
SNAKEHEAD_ATOMIC_ALL(2, uint16_t)
SNAKEHEAD_ATOMIC_ALL(4, uint32_t)
SNAKEHEAD_ATOMIC_ALL(8, uint64_t)

#endif
