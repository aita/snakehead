// SPEC.md 4.3's memory rule (M1): the size check of one request (a MemoryError above 2**60
// bytes, the fatal error beyond what the heap can ever hold), sizes computed without wrapping,
// the collector's out-of-memory status as the fatal error, and the host's low-memory warning.
// Built and run by tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"
#include "snakehead/host.h"

#include <cstdint>
#include <cstdio>
#include <string>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::fprintf(stderr, "FAIL: %s\n", what);
        ++failures;
    }
}

bool is_memory_error(const Outcome& o)
{
    return !o && o.stopped == Fatal::none && o.raised != nullptr && descriptor_of(o.raised) == &MemoryError::descriptor &&
           o.raised->args() == nullptr;   // MemoryError(): no message, as CPython's PyErr_NoMemory
}

bool stopped_for_memory(const Outcome& o)
{
    const bool ok = !o && o.stopped == Fatal::memory && o.raised == nullptr && snakehead_stopped() == 1;
    snakehead_restart();
    return ok;
}

void sizes()
{
    expect(request_bytes(3, 5) == 15, "request_bytes multiplies");
    expect(request_bytes(std::uint64_t(1) << 61, 8) == UINT64_MAX, "2**61 * 8 saturates (it would wrap to 0)");
    expect(request_bytes(std::uint64_t(1) << 62, 4) == UINT64_MAX, "2**62 * 4 saturates");
    expect(request_bytes(UINT64_MAX, 1) == UINT64_MAX && request_bytes(0, UINT64_MAX) == 0, "the edges");

    // a 32-bit target's figures (wasm32): its range is 2**32 bytes, which size_t cannot hold
    constexpr std::uint64_t limit32 = detail::own_bytes_limit(std::uint64_t(1) << 32, UINT32_MAX);
    static_assert(limit32 == (std::uint64_t(1) << 31) - 1, "half of size_t on 32 bits");
    expect(request_bytes((std::uint64_t(1) << 29) - 1, 8) > limit32, "[0] * (2**29 - 1) is refused on 32 bits");
    expect(std::uint64_t(1) << 32 > limit32 && (std::uint64_t(1) << 32) - 8 > limit32, "bytes(2**32), bytearray(2**32 - 8) too");
    expect(detail::grown_capacity(std::uint64_t(1) << 28, (std::uint64_t(1) << 28) + 1, 8, limit32) == 0,
           "a capacity past the limit: refused, not wrapped");
    expect(detail::grown_capacity(std::uint64_t(1) << 27, (std::uint64_t(1) << 27) + 1, 8, limit32) == (std::uint64_t(1) << 28) - 1,
           "doubling is clamped at the limit");
    expect(detail::grown_capacity(0, 1, 8, detail::max_own_bytes) == 4 && detail::grown_capacity(10, 11, 8, detail::max_own_bytes) == 20,
           "otherwise it doubles, at least 4");
    expect(detail::max_own_bytes == snakehead::gc::space_bytes || detail::max_own_bytes == SIZE_MAX / 2, "this target's limit");

    expect(static_cast<bool>(enter([] { check_request(max_request, 0); })), "2**60 bytes exactly is not refused");
    expect(is_memory_error(enter([] { check_request(max_request + 1, 0); })), "above 2**60 bytes: MemoryError");
    expect(stopped_for_memory(enter([] { check_request(1024, detail::max_own_bytes + 1); })),
           "more than the heap can hold, below 2**60: the fatal error");
}

void repetitions()
{
    // near the wrap: the naive products are 0 (2**61 * 8, 4 * 2**62) or small
    expect(is_memory_error(enter([] { (void)(list<Int>{Int(0)} * Int(std::int64_t(1) << 61)); })),
           "[0] * 2**61: MemoryError, not a wrapped size");
    list<Int> xs{Int(1), Int(2)};
    expect(is_memory_error(enter([&] { xs *= Int(std::int64_t(1) << 62); })), "xs *= 2**62: MemoryError");
    expect(xs.size().value() == 2, "the list is unchanged after the refused *=");
    expect(stopped_for_memory(enter([] { (void)(list<Int>{Int(0)} * Int(std::int64_t(1) << 36)); })),
           "[0] * 2**36 (2**39 bytes, past the heap's range): the fatal error at once");

    Outcome o = enter([] { (void)(str("abcd") * Int(std::int64_t(1) << 62)); });
    expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &OverflowError::descriptor,
           "'abcd' * 2**62: OverflowError (4 * 2**62 wraps to 0)");
    expect(is_memory_error(enter([] { (void)(str("a") * Int(std::int64_t(1) << 61)); })), "'a' * 2**61: MemoryError");
    expect(stopped_for_memory(enter([] { (void)(str("a") * Int(std::int64_t(1) << 59)); })),
           "'a' * 2**59 (below 2**60 as CPython stores it): the fatal error");
    // a code point past U+FFFF takes 4 bytes in CPython: 2**59 of them are 2**61 bytes
    expect(is_memory_error(enter([] { (void)(str("\xF0\x9F\x98\x80") * Int(std::int64_t(1) << 59)); })),
           "an emoji * 2**59: MemoryError (CPython's 4 bytes a code point)");

    o = enter([] { (void)(bytes(std::string_view("ab")) * Int(std::int64_t(1) << 62)); });
    expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &OverflowError::descriptor, "b'ab' * 2**62: OverflowError");
    expect(is_memory_error(enter([] { (void)(bytearray(std::string_view("ab")) * Int(std::int64_t(1) << 62)); })),
           "bytearray(b'ab') * 2**62: MemoryError");
    expect(is_memory_error(enter([] { (void)bytes::of_count(Int(std::int64_t(1) << 61)); })), "bytes(2**61): MemoryError");
    o = enter([] { (void)bytes::of_count(Int(INT64_MAX)); });
    expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &OverflowError::descriptor, "bytes(2**63 - 1): OverflowError");
    expect(is_memory_error(enter([] { (void)bytearray::of_count(Int(INT64_MAX)); })), "bytearray(2**63 - 1): MemoryError");
}

void exhaustion()
{
    // the collector's out-of-memory status is the fatal error, never a MemoryError
    expect(stopped_for_memory(enter([] { gc_failed(snakehead::gc::Status::out_of_memory); })),
           "out_of_memory stops the script code");
}

int calls = 0;
MemoryFigures last{};
void on_low(const MemoryFigures& f, void* data)
{
    ++calls;
    last = f;
    *static_cast<int*>(data) += 1;
}

int nested = 0;
void on_low_collects(const MemoryFigures&, void*)
{
    ++nested;
    (void)collect();   // a callback that collects: not called again inside
}

unsigned long long c_live = 0;
void on_low_c(unsigned long long live, unsigned long long, unsigned long long, void*)
{
    c_live = live;
}

void low_memory()
{
    Handle<list<Int>> keep;
    for (int i = 0; i < 200000; ++i)
        keep.get().append(Int(i));   // about 1.6 MB live
    int seen = 0;
    set_low_memory(1 << 30, 0.5, &on_low, &seen);   // half of 1 GiB: not passed
    expect(collect(), "a collection at depth 0");
    expect(calls == 0, "below the fraction: no call");
    set_low_memory(2 << 20, 0.5, &on_low, &seen);   // half of 2 MiB: passed
    expect(!check_low_memory(), "no mark since the last check: no call");
    expect(collect(), "another collection");
    expect(calls == 1 && seen == 1, "past the fraction after a mark: one call");
    expect(last.limit == (2u << 20) && last.live_bytes > (1u << 20) && last.in_use >= last.live_bytes,
           "the figures: the limit, live after the mark, in use");
    expect(!check_low_memory(), "once for each mark");
    expect(collect() && calls == 2, "the next mark calls again");
    const MemoryFigures f = memory_figures();
    expect(f.live_bytes == heap_stats().live_bytes && f.limit == (2u << 20), "memory_figures()");

    snakehead_set_low_memory(2 << 20, 0.5, &on_low_c, nullptr);
    expect(collect() && c_live > (1u << 20) && calls == 2, "the C entry's callback replaces the C++ one");
    unsigned long long live = 0, in_use = 0, limit = 0;
    snakehead_memory_figures(&live, &in_use, &limit);
    expect(live == c_live && limit == (2u << 20) && in_use >= live, "snakehead_memory_figures");
    snakehead_set_low_memory(0, 0.5, nullptr, nullptr);
    c_live = 0;
    expect(collect() && c_live == 0, "limit 0: no warning");

    set_low_memory(2 << 20, 0.5, &on_low_collects, nullptr);
    expect(collect() && nested == 1, "a callback that collects is not called again inside (no recursion)");
    expect(collect() && nested == 2, "the next mark calls it again");

    // in_use counts what was allocated since the last mark, however often it is read
    set_low_memory(0, 0.5, nullptr, nullptr);
    (void)collect();
    const std::uint64_t before = memory_figures().in_use;
    const str text("some text to allocate");
    for (int i = 0; i < 1000; ++i)
        (void)(text + text);   // (a literal's own object is made once)
    (void)memory_figures();
    expect(memory_figures().in_use > before, "in_use grows with what was allocated since the mark");
}

}  // namespace

int main()
{
    sizes();
    repetitions();
    exhaustion();
    low_memory();
    if (failures != 0) {
        std::fprintf(stderr, "%d failures\n", failures);
        return 1;
    }
    return 0;
}
