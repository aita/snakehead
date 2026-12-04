/* A tiny C library for snakehead.ffi's tests (tests/ffi_test.py builds it): one function per
   scalar C type of tier 1's first step (tiny.h), each exact in its own type (the wrapping is done
   in unsigned arithmetic, which C defines). tiny_absent is declared in tiny.h and left out here. */
#define TINY_BUILD
#include "tiny.h"

static int stored;

int8_t tiny_add_i8(int8_t a, int8_t b) { return (int8_t)(uint8_t)((uint8_t)a + (uint8_t)b); }
uint8_t tiny_add_u8(uint8_t a, uint8_t b) { return (uint8_t)(a + b); }
int16_t tiny_add_i16(int16_t a, int16_t b) { return (int16_t)(uint16_t)((uint16_t)a + (uint16_t)b); }
uint16_t tiny_add_u16(uint16_t a, uint16_t b) { return (uint16_t)(a + b); }
int32_t tiny_add_i32(int32_t a, int32_t b) { return (int32_t)((uint32_t)a + (uint32_t)b); }
uint32_t tiny_add_u32(uint32_t a, uint32_t b) { return a + b; }
int64_t tiny_add_i64(int64_t a, int64_t b) { return (int64_t)((uint64_t)a + (uint64_t)b); }
uint64_t tiny_mul_u64(uint64_t a, uint64_t b) { return a * b; }
uint64_t tiny_u64_max(void) { return UINT64_MAX; }
size_t tiny_twice(size_t n) { return n * 2; }
ptrdiff_t tiny_negate(ptrdiff_t n) { return (ptrdiff_t)(0 - (size_t)n); }
unsigned int tiny_uint(unsigned int n) { return n; }
unsigned long tiny_ulong(unsigned long n) { return n; }
short tiny_short(short n) { return n; }
signed char tiny_schar(signed char n) { return n; }
float tiny_half(float x) { return x / 2.0f; }
double tiny_mix(int a, double b, long long c) { return (double)a * b + (double)c; }
bool tiny_not(bool b) { return !b; }
void tiny_store(int v) { stored = v; }
int tiny_load(void) { return stored; }
tiny_flags tiny_flip(tiny_flags f) { return ~f; }
