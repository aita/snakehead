// A fault leaves by longjmp, which runs no destructor: a std::string that holds memory where the
// fault starts is lost (SPEC.md 4.3; errors.hpp's fault_built). The allocations of the faults of
// format() and of the padding refused are counted here: each is freed. Built and run by
// tests/runtime_test.py. And ord()'s fault, whose message the runtime makes, is located at the caller.
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <cstdlib>
#include <new>

using namespace snakehead;

namespace {
long live = 0;
int failures = 0;
}

void* operator new(std::size_t n)
{
    ++live;
    if (void* p = std::malloc(n != 0 ? n : 1))
        return p;
    std::abort();
}
void operator delete(void* p) noexcept
{
    if (p != nullptr)
        --live;
    std::free(p);
}
void operator delete(void* p, std::size_t) noexcept { operator delete(p); }

namespace {

// f() faults; after the first time (which may grow a buffer the runtime keeps) nothing stays
template <class F>
void frees(const char* what, F f)
{
    long before = 0;
    for (int i = 0; i < 5; ++i) {
        if (i == 1)
            before = live;
        if (!guarded_call(f)) {
            std::printf("FAIL %s: no fault\n", what);
            ++failures;
            return;
        }
    }
    if (live != before) {
        std::printf("FAIL %s: %ld allocations lost in 4 faults\n", what, live - before);
        ++failures;
    }
}

// ord()'s fault is located where ord() is called, not in the runtime: two callers, two places
void ord_located()
{
    const str two("ab");
    std::int64_t sum = 0;
    const bool first = guarded_call([&] { sum += ord(two).value(); });
    const void* const a = ctx().fault.address;
    const bool second = guarded_call([&] { sum -= 3 * ord(two).value(); });
    if (!first || !second || a == nullptr || a == ctx().fault.address) {
        std::printf("FAIL ord(): the fault's place is not the caller's\n");
        ++failures;
    }
}

}  // namespace

int main()
{
    ord_located();
    frees("a bad specifier", [] { (void)format_float(1.5, str("Qxxxxxxxxxxxxxxxxxxxxxxxxxxxx")); });
    frees("an int's", [] { (void)format_int(Int(3), str("Qxxxxxxxxxxxxxxxxxxxxxxxxxxxx")); });
    frees("a bool's", [] { (void)format_bool(true, str("Qxxxxxxxxxxxxxxxxxxxxxxxxxxxx")); });
    frees("a str's", [] { (void)format_str(str("s"), str("Qxxxxxxxxxxxxxxxxxxxxxxxxxxxx")); });
    frees("too many digits", [] { (void)format_str(str("s"), str("99999999999999999999999")); });
    frees("a width past a str, a long body", [] { (void)format_float(1.5, str("9223372036854775000.300f")); });
    frees("a str's width past a str", [] { (void)format_str(str("a text longer than fifteen bytes"), str("9223372036854775000")); });
    frees("binary digits", [] { (void)format_int(Int(1LL << 40), str("+#9223372036854775000_b")); });
    frees("ljust", [] { (void)str("a text longer than fifteen bytes").ljust(Int(9223372036854775000LL)); });
    // dynamic code's errors, whose messages are made when they are raised
    frees("a multiplication", [] {
        Any out;
        (void)dyn::binary(dyn::Op::Mul, box(str("a text")), box(str("another")), out);
    });
    frees("a slice refused", [] {
        const dyn::BytesHost none{};
        const Any b = box(bytearray(std::string_view("0123456789")));
        dyn::bytes_setslice(b, nullptr, nullptr, Int(2), box(bytes(std::string_view("a longer value than the five places it is given"))), none);
    });
    if (failures == 0)
        std::printf("ok\n");
    return failures == 0 ? 0 : 1;
}
