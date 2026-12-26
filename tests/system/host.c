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
typedef struct {
    uint64_t dict[4], sip[2];
} secret;
secret snk_hash_secret_of_seed(uint32_t seed);
int64_t snk_hash_text(const char* t, size_t n);
uint64_t snk_hash_key_bytes(const char* s, size_t n);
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

// The secret of the hashes, asked for once: the seed 0's. (WebAssembly's core has that one by itself.)
static int secrets;
#ifdef __wasm__
static const int secrets_wanted = 0;
#else
static const int secrets_wanted = 1;
bool snk_hash_has_secret(void);
void snk_hash_set_secret(secret s);
void snk_rt_hash_secret(void)
{
    if (!snk_hash_has_secret())
        snk_hash_set_secret(snk_hash_secret_of_seed(0));
    ++secrets;
}
#endif

// The outputs' system: what was written, and an answer to each call: how many bytes it takes (less than 0: all)
// before the error, and whether the rest is kept.
typedef struct {
    size_t size;
    int32_t error;
    bool kept;
} written;
int32_t snk_output_put(int32_t which, const char* t, size_t n);
int32_t snk_output_end(int32_t which);
int32_t snk_output_line(int32_t which, const char* t, size_t n);
int32_t snk_output_flush(int32_t which);
void snk_output_set_mode(int32_t which, int32_t mode);
void snk_output_rescue(int32_t which);
static char out[1 << 20];
static size_t out_size;
static int out_calls;
static struct {
    long takes;
    int32_t error;
    bool kept;
} answer = {-1, 0, false};
static bool rescued;   // (another thread's rescue while the write is under way)
written snk_rt_output(int32_t which, const char* t, size_t n)
{
    const written w = {answer.takes < 0 || (size_t)answer.takes > n ? n : (size_t)answer.takes, answer.error, answer.kept};
    memcpy(out + out_size, t, w.size);
    out_size += w.size;
    ++out_calls;
    answer.takes = -1;
    answer.error = 0;
    if (rescued) {
        rescued = false;
        snk_output_rescue(which);
    }
    return w;
}
static void answers(long takes, int32_t error, bool kept)
{
    answer.takes = takes;
    answer.error = error;
    answer.kept = kept;
}
static bool wrote(const char* want, int calls)
{
    const bool ok = out_size == strlen(want) && memcmp(out, want, out_size) == 0 && out_calls == calls;
    out_size = 0;
    out_calls = 0;
    return ok;
}
static int32_t text(int32_t which, const char* t)
{
    const int32_t a = snk_output_put(which, t, strlen(t)), b = snk_output_end(which);
    return a != 0 ? a : b;
}

// the first check that fails, by its number; 0
static int outputs(void)
{
    int at = 0;
#define CHECK(c) do { ++at; if (!(c)) return at; } while (0)
    // kept until it is asked for; the errors' at once, a text of two pieces in one write
    CHECK(text(1, "a\n") == 0 && text(1, "b") == 0 && wrote("", 0) && snk_output_flush(1) == 0 && wrote("a\nb", 1) && snk_output_flush(1) == 0 && wrote("", 0));
    CHECK(snk_output_put(2, "x", 1) == 0 && snk_output_put(2, "y", 1) == 0 && wrote("", 0) && snk_output_end(2) == 0 && wrote("xy", 1));
    // by lines: at the end of a text with a "\n" or a "\r" in it, all of it
    snk_output_set_mode(1, 1);
    CHECK(text(1, "a") == 0 && wrote("", 0) && text(1, "b\nc") == 0 && wrote("ab\nc", 1) && text(1, "d\r") == 0 && wrote("d\r", 1) && text(1, "e") == 0 && wrote("", 0));
    snk_output_set_mode(1, 0);
    CHECK(snk_output_flush(1) == 0 && wrote("e", 1));
    CHECK(snk_output_line(1, "l", 1) == 0 && wrote("", 0) && snk_output_flush(1) == 0 && wrote("l\n", 1) && snk_output_line(2, "l", 1) == 0 && wrote("l\n", 1));
    // an error drops what is kept; one after which it may go out later leaves the rest, in its place
    text(1, "abcdef");
    answers(2, 28, false);
    CHECK(snk_output_flush(1) == 28 && wrote("ab", 1) && snk_output_flush(1) == 0 && wrote("", 0));
    text(1, "abcdef");
    answers(2, 11, true);
    CHECK(snk_output_flush(1) == 11 && text(1, "g") == 0 && wrote("ab", 1) && snk_output_flush(1) == 0 && wrote("cdefg", 1));
    // what does not fit: what is kept goes out first, a large text by itself, not copied
    static char big[200001], both[200004];
    memset(big, 'z', 200000);
    text(1, "one");
    CHECK(text(1, big) == 0);
    memcpy(both, "one", 3);
    memcpy(both + 3, big, 200001);
    CHECK(wrote(both, 2) && snk_output_flush(1) == 0 && wrote("", 0));
    CHECK(snk_output_line(1, big, 200000) == 0 && snk_output_flush(1) == 0 && out_size == 200001 && out[200000] == '\n' && out_calls == 2);
    out_size = 0;
    out_calls = 0;
    // ... with an error: as much of the rest is kept as fits, more is lost and the error says so
    answers(199990, 11, true);
    CHECK(text(1, big) == 11 && (out_size = 0, out_calls = 0, snk_output_flush(1) == 0) && wrote("zzzzzzzzzz", 1));
    answers(10, 11, true);
    CHECK(text(1, big) == 11 && wrote("zzzzzzzzzz", 1) && snk_output_flush(1) == 0);
    const size_t room = out_size;   // (the whole buffer)
    CHECK(out_calls == 1 && room > 100 && room < 199990 && memcmp(out, big, room) == 0);
    out_size = 0;
    out_calls = 0;
    text(1, "one");
    answers(1, 11, true);
    CHECK(text(1, big) == 11 && wrote("o", 1) && snk_output_flush(1) == 0 && out_calls == 1 && out_size == room
          && memcmp(out, "nezzz", 5) == 0);
    out_size = 0;
    out_calls = 0;
    // ... and when a Ctrl+C gave it up: none of either
    text(1, "one");
    answers(1, -1, false);
    CHECK(text(1, big) == -1 && wrote("o", 1) && snk_output_flush(1) == 0 && wrote("", 0));
    // without the lock: once, not again what a write under way has taken
    text(1, "saved");
    snk_output_rescue(1);
    snk_output_rescue(1);
    CHECK(wrote("saved", 1) && text(1, "more") == 0 && snk_output_flush(1) == 0 && wrote("more", 1));
    text(1, "under way");
    rescued = true;
    CHECK(snk_output_flush(1) == 0 && wrote("under way", 1) && text(1, "after") == 0 && snk_output_flush(1) == 0 && wrote("after", 1));
#undef CHECK
    return 0;
}

int main(void)
{
    const int failed = outputs();
    if (failed != 0) {
        printf("the outputs: check %d\n", failed);
        return 1;
    }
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
        || snk_float_round(2.675, 2) != 2.67 || snk_hash_text("abc", 3) != -4594863902769663758
        || snk_hash_key_bytes("abc", 3) == snk_hash_key_bytes("abd", 3) || secrets != secrets_wanted)
        return 1;
    char upper[32];
    const piece p = snk_text_map_case(upper, sizeof upper, "stra\xC3\x9F" "e", 7, 0, 0, false);
    const bool ok = q.status == 0 && snk_int_compare(q.value, a) == 0 && none.status == 1 && none.value == 0
                 && n == 21 && memcmp(hex, "-0x3635c9adc5dea00000", n) == 0 && snk_bytes_count("abcabc", 6, "bc", 2) == 2
                 && p.size == 7 && p.at == 7 && memcmp(upper, "STRASSE", 7) == 0;
    puts(ok ? "ok" : "the core's results are wrong");
    return ok ? 0 : 1;
}
