// A host of the runtime's core in C (tests/system_profile_test.py): it gives the core what the C++
// runtime gives it, cells from malloc, and asks for a little of each part. It declares what it calls
// itself: the core's headers are C++'s.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const void* type;
    uint32_t capacity;
    int32_t size;
} big;
typedef struct {
    int64_t value;
    int32_t status;
} result;
typedef struct {
    size_t size;
    size_t at;
    bool cased;
} piece;

typedef struct {
    char type;
    bool alt;
    int32_t precision;
} form;
typedef struct {
    double value;
    int32_t status;
} parsed;

int64_t snk_int_from_i64(int64_t v);
size_t snk_float_repr(char* out, double v);
size_t snk_float_text(char* out, double v, form f);
parsed snk_text_parse_float(const char* t, size_t n);
double snk_float_round(double v, int64_t places);
int64_t snk_hash_text(const char* t, size_t n);
int64_t snk_int_pow(int64_t a, int64_t n);
int64_t snk_int_mul(int64_t a, int64_t b);
result snk_int_floordiv(int64_t a, int64_t b);
int snk_int_compare(int64_t a, int64_t b);
size_t snk_int_base_length(int64_t a, int base, bool prefix);
void snk_int_base_write(int64_t a, int base, bool prefix, char* out);
int64_t snk_bytes_count(const char* s, size_t n, const char* p, size_t np);
piece snk_text_map_case(char* out, size_t room, const char* t, size_t n, int32_t how, size_t at, bool cased);

_Noreturn void snk_rt_out_of_memory(void) { exit(3); }
big* snk_rt_big_new(size_t digits)
{
    big* b = calloc(1, 16 + digits * 4);   // (never given back: the program is over in a moment)
    if (b == NULL)
        snk_rt_out_of_memory();
    b->capacity = (uint32_t)digits;
    return b;
}
void snk_rt_big_release(big* b) { free(b); }
bool snk_rt_big_owned(const big* b) { return b != NULL; }

int main(void)
{
    // 3**9000 * 7**5000 // 7**5000: Karatsuba's product and the recursive division
    const int64_t a = snk_int_pow(snk_int_from_i64(3), snk_int_from_i64(9000));
    const int64_t b = snk_int_pow(snk_int_from_i64(7), snk_int_from_i64(5000));
    const result q = snk_int_floordiv(snk_int_mul(a, b), b);
    const result none = snk_int_floordiv(a, snk_int_from_i64(0));
    char hex[64];
    const int64_t c = snk_int_pow(snk_int_from_i64(-10), snk_int_from_i64(21));
    const size_t n = snk_int_base_length(c, 16, true);
    if (n >= sizeof hex)
        return 1;
    snk_int_base_write(c, 16, true, hex);
    char floats[2][64];
    const form fixed = {'f', false, 30};
    const size_t nr = snk_float_repr(floats[0], -0.1), nf = snk_float_text(floats[1], 0.1, fixed);
    if (nr != 4 || memcmp(floats[0], "-0.1", nr) != 0 || nf != 32 || memcmp(floats[1], "0.100000000000000005551115123126", nf) != 0
        || snk_text_parse_float("9007199254740993.00000000000000000001", 37).value != 9007199254740994.0
        || snk_float_round(2.675, 2) != 2.67 || snk_hash_text("abc", 3) != -4594863902769663758)
        return 1;
    char upper[32];
    const piece p = snk_text_map_case(upper, sizeof upper, "stra\xC3\x9F" "e", 7, 0, 0, false);
    const bool ok = q.status == 0 && snk_int_compare(q.value, a) == 0 && none.status == 1 && none.value == 0
                 && n == 21 && memcmp(hex, "-0x3635c9adc5dea00000", n) == 0 && snk_bytes_count("abcabc", 6, "bc", 2) == 2
                 && p.size == 7 && p.at == 7 && memcmp(upper, "STRASSE", 7) == 0;
    puts(ok ? "ok" : "the core's results are wrong");
    return ok ? 0 : 1;
}
