// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, modules: random (CPython's MT19937), time's clocks, sys.argv, int().
//
// random's generator (struct MT below: init_genrand, init_by_array, the generator step) and
// random() (the original genrand_res53, CPython's random_random) are Makoto Matsumoto and
// Takuji Nishimura's MT19937 as CPython 3.14's Modules/_randommodule.c carries it, under the
// notice below. seed() follows that file's random_seed (the absolute value as 32-bit words for
// init_by_array): Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under
// the PSF License Agreement, with the rest of CPython's LICENSE (snakehead/runtime/
// LICENSE-CPYTHON). Changes: the state and functions as a C++ struct, the generator step without its
// table and counting down, and an unseeded generator seeded from the clocks (CPython asks the OS). The original MT19937 notice, as CPython keeps it:
/*
   A C-program for MT19937, with initialization improved 2002/1/26.
   Coded by Takuji Nishimura and Makoto Matsumoto.

   Before using, initialize the state by using init_genrand(seed)
   or init_by_array(init_key, key_length).

   Copyright (C) 1997 - 2002, Makoto Matsumoto and Takuji Nishimura,
   All rights reserved.

   Redistribution and use in source and binary forms, with or without
   modification, are permitted provided that the following conditions
   are met:

     1. Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.

     2. Redistributions in binary form must reproduce the above copyright
    notice, this list of conditions and the following disclaimer in the
    documentation and/or other materials provided with the distribution.

     3. The names of its contributors may not be used to endorse or promote
    products derived from this software without specific prior written
    permission.

   THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
   "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
   LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
   A PARTICULAR PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE COPYRIGHT OWNER OR
   CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
   EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
   PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
   PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
   LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
   NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
   SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.


   Any feedback is very welcome.
   http://www.math.sci.hiroshima-u.ac.jp/~m-mat/MT/emt.html
   email: m-mat @ math.sci.hiroshima-u.ac.jp (remove space)
*/
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <ctime>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#if defined(_MSC_VER)
#include <corecrt_startup.h>  // _configure_wide_argv
#elif defined(__MINGW32__)
#include <windows.h>
#include <shellapi.h>         // CommandLineToArgvW
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/modules.hpp"
#include "snakehead/core/decimal.hpp"
#include "snakehead/any.hpp"
#include "snakehead/threads.hpp"
#include "snakehead/os.hpp"
#endif

namespace snakehead::random {

namespace {

// The Mersenne Twister exactly as CPython's _randommodule.c uses it.
struct MT {
    static constexpr int N = 624;
    static constexpr int M = 397;
    std::uint32_t state[N] = {};
    int left = 0;   // the numbers of `state` not given yet
    bool seeded = false;

    void init_genrand(std::uint32_t s)
    {
        state[0] = s;
        for (int i = 1; i < N; i++)
            state[i] = 1812433253U * (state[i - 1] ^ (state[i - 1] >> 30)) + static_cast<std::uint32_t>(i);
    }

    void init_by_array(const std::uint32_t* key, std::size_t length)
    {
        init_genrand(19650218U);
        std::size_t i = 1, j = 0;
        for (std::size_t k = (N > length ? N : length); k; k--) {
            state[i] = (state[i] ^ ((state[i - 1] ^ (state[i - 1] >> 30)) * 1664525U)) + key[j] +
                       static_cast<std::uint32_t>(j);
            i++;
            j++;
            if (i >= N) {
                state[0] = state[N - 1];
                i = 1;
            }
            if (j >= length)
                j = 0;
        }
        for (std::size_t k = N - 1; k; k--) {
            state[i] = (state[i] ^ ((state[i - 1] ^ (state[i - 1] >> 30)) * 1566083941U)) -
                       static_cast<std::uint32_t>(i);
            i++;
            if (i >= N) {
                state[0] = state[N - 1];
                i = 1;
            }
        }
        state[0] = 0x80000000U;
        left = 0;
        seeded = true;
    }

    // Unseeded: seeded from the clocks and where the program was loaded, so that a run differs from
    // the last, as CPython's (which asks the OS) does.
    void seed_from_clocks()
    {
        const auto wall = static_cast<std::uint64_t>(std::chrono::system_clock::now().time_since_epoch().count());
        const auto tick = static_cast<std::uint64_t>(std::chrono::steady_clock::now().time_since_epoch().count());
        const auto here = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(&wall));
        const std::uint32_t key[4] = {static_cast<std::uint32_t>(wall), static_cast<std::uint32_t>(wall >> 32),
                                      static_cast<std::uint32_t>(tick), static_cast<std::uint32_t>(here >> 4)};
        init_by_array(key, 4);
    }

    // The next N numbers' state, seeded first where nothing has: apart from next(), which is then
    // short enough to be inlined, and without a table, so that it is compiled to vectors.
    void refill()
    {
        if (!seeded)
            seed_from_clocks();
        const auto step = [](std::uint32_t high, std::uint32_t low, std::uint32_t ahead) {
            const std::uint32_t y = (high & 0x80000000U) | (low & 0x7fffffffU);
            return ahead ^ (y >> 1) ^ ((0U - (y & 1U)) & 0x9908b0dfU);
        };
        int kk = 0;
        for (; kk < N - M; kk++)
            state[kk] = step(state[kk], state[kk + 1], state[kk + M]);
        for (; kk < N - 1; kk++)
            state[kk] = step(state[kk], state[kk + 1], state[kk + (M - N)]);
        state[N - 1] = step(state[N - 1], state[0], state[M - 1]);
        left = N;
    }

    std::uint32_t next()
    {
        if (left == 0) [[unlikely]]
            refill();
        std::uint32_t y = state[N - left--];
        y ^= (y >> 11);
        y ^= (y << 7) & 0x9d2c5680U;
        y ^= (y << 15) & 0xefc60000U;
        y ^= (y >> 18);
        return y;
    }
};

constinit MT generator;

}  // namespace

#if defined(SNAKEHEAD_THREADS)
// (the word that a container's lock is, not a mutex: a number takes less time than a mutex's two calls)
static std::atomic<snakehead::detail::LockWord> generator_lock{0};
struct HoldGenerator {
    HoldGenerator() noexcept { snakehead::detail::lock_acquire(generator_lock); }
    ~HoldGenerator() { snakehead::detail::lock_release(generator_lock, 0); }
    HoldGenerator(const HoldGenerator&) = delete;
    HoldGenerator& operator=(const HoldGenerator&) = delete;
};
#endif

void seed(Int seed_value)
{
    // CPython: the absolute value, of any size, split into 32-bit words, least significant first.
    std::vector<std::uint32_t> key;
#if SNAKEHEAD_INT_BITS == 32
    key.push_back(seed_value.value() < 0 ? 0U - static_cast<std::uint32_t>(seed_value.value()) : static_cast<std::uint32_t>(seed_value.value()));
#elif !SNAKEHEAD_BIGINT   // (that of the smallest int is no int of 64 bits)
    std::uint64_t a = seed_value.value() < 0 ? 0U - static_cast<std::uint64_t>(seed_value.value()) : static_cast<std::uint64_t>(seed_value.value());
    do {
        key.push_back(static_cast<std::uint32_t>(a));
        a >>= 32;
    } while (a != 0);
#else
    Int a = seed_value < Int(0) ? -seed_value : seed_value;
    do {
        key.push_back(static_cast<std::uint32_t>((a & Int(0xffffffffLL)).value()));
        a = rshift(a, Int(32));
    } while (a != Int(0));
#endif
#if defined(SNAKEHEAD_THREADS)
    const HoldGenerator hold;
#endif
    generator.init_by_array(key.data(), key.size());
}

Int word()
{
#if defined(SNAKEHEAD_THREADS)
    const HoldGenerator hold;
#endif
    return Int::wrapped(static_cast<std::int64_t>(generator.next()));
}

Int entropy()
{
    // the clocks alone are not enough: two calls within one of their steps (a millisecond on
    // WebAssembly, 100ns on Windows) would give one seed. A count of the calls sets them apart.
    static std::uint64_t calls = 0;
    const auto wall = static_cast<std::uint64_t>(std::chrono::system_clock::now().time_since_epoch().count());
    const auto tick = static_cast<std::uint64_t>(std::chrono::steady_clock::now().time_since_epoch().count());
    std::uint64_t n;
    {
#if defined(SNAKEHEAD_THREADS)
        const HoldGenerator hold;
#endif
        n = ++calls;
    }
    // (splitmix64's finalizer, which is one to one: with the same clocks, another count is another seed)
    std::uint64_t x = wall + (tick << 32) + n * 0x9e3779b97f4a7c15ULL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return Int::wrapped(static_cast<std::int64_t>((x ^ (x >> 31)) >> 1));
}

double random()
{
#if defined(SNAKEHEAD_THREADS)
    // (one generator for the program: a number is one operation, as CPython's)
    const HoldGenerator hold;
#endif
    const std::uint32_t a = generator.next() >> 5;
    const std::uint32_t b = generator.next() >> 6;
    return (a * 67108864.0 + b) * (1.0 / 9007199254740992.0);
}

}  // namespace snakehead::random

namespace snakehead::decimal {

Int thread_number()
{
#if defined(SNAKEHEAD_THREADS)
    static std::atomic<std::int64_t> given{0};
    thread_local const std::int64_t mine = ++given;
    return Int(mine);
#elif defined(SNAKEHEAD_VM_THREADS)
    return threading::get_ident();
#else
    return Int(std::int64_t{1});
#endif
}

str product(const str& a, const str& b)
{
    const std::string_view x = a.view(), y = b.view();
    std::string out(x.size() + y.size(), '0');
    snk_decimal_product(x.data(), x.size(), y.data(), y.size(), out.data());
    std::string_view digits(out);
    while (digits.size() > 1 && digits.front() == '0')
        digits.remove_prefix(1);
    return str::of_counted(digits, static_cast<std::int64_t>(digits.size()));
}

}  // namespace snakehead::decimal

namespace snakehead::time {

double perf_counter()
{
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

Int perf_counter_ns()
{
    using clock = std::chrono::steady_clock;
    return Int::fit(static_cast<std::int64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(clock::now().time_since_epoch()).count()));
}

double time()
{
    using clock = std::chrono::system_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

Int time_ns()
{
    using clock = std::chrono::system_clock;
    return Int::fit(static_cast<std::int64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(clock::now().time_since_epoch()).count()));
}

#if !defined(SNAKEHEAD_MCU)
static bool local_tm(std::int64_t t, std::tm& out)
{
    const std::time_t when = static_cast<std::time_t>(t);
    if (static_cast<std::int64_t>(when) != t)
        return false;
#if defined(_WIN32)
    return localtime_s(&out, &when) == 0;
#else
    return localtime_r(&when, &out) != nullptr;
#endif
}
#endif

bool local_offset_of(std::int64_t t, std::int64_t& offset)
{
#if defined(SNAKEHEAD_MCU)
    (void)t;
    offset = 0;   // (a microcontroller knows no time zone: UTC)
    return true;
#else
    std::tm tm{};
    if (!local_tm(t, tm))
        return false;
    // the days from 1970-01-01 to tm's date (the proleptic Gregorian calendar, years from March)
    const std::int64_t y = static_cast<std::int64_t>(tm.tm_year) + 1900 - (tm.tm_mon < 2 ? 1 : 0);
    const std::int64_t era = (y >= 0 ? y : y - 399) / 400;
    const std::int64_t yoe = y - era * 400;
    const std::int64_t doy = (153 * ((tm.tm_mon + 10) % 12) + 2) / 5 + tm.tm_mday - 1;
    const std::int64_t days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
    offset = days * 86400 + tm.tm_hour * 3600 + tm.tm_min * 60 + tm.tm_sec - t;
    return true;
#endif
}

str local_name_of(Int at)
{
    const std::int64_t t = at.clamped();
#if defined(SNAKEHEAD_MCU)
    (void)t;
    return str("UTC");
#else
    std::tm tm{};
    char name[64] = "";
    if (local_tm(t, tm))
        std::strftime(name, sizeof name, "%Z", &tm);
    return str(std::string_view(name));
#endif
}

#if defined(SNAKEHEAD_MCU)
extern "C" void snakehead_os_sleep_micros(std::uint64_t micros);   // the OS's (runtime/mcu/freertos)
#endif

bool sleep_seconds(double seconds)
{
    // a length already checked (sleep): its nanoseconds fit a 64-bit int
#if defined(SNAKEHEAD_MCU)
    // (a microcontroller's C library has no sleep: the task waits on the OS's clock)
    snakehead_os_sleep_micros(static_cast<std::uint64_t>(seconds * 1e6));
    return true;
#else
    const threading::Blocked waiting;   // (a thread that sleeps holds up no collection)
    std::int64_t left = static_cast<std::int64_t>(seconds * 1e9);
    if (!takes_interrupts()) {
        std::this_thread::sleep_for(std::chrono::nanoseconds(left));
        return true;
    }
    // Ctrl+C ends it, looked for as often as a wait for a lock does (threads.cpp)
    constexpr std::int64_t slice = 50'000'000;
    using clock = std::chrono::steady_clock;
    const clock::time_point start = clock::now();
    const std::int64_t all = left;
    for (;;) {
        if (interrupt_pending())
            return false;
        std::this_thread::sleep_for(std::chrono::nanoseconds(left < slice ? left : slice));
        left = all - std::chrono::duration_cast<std::chrono::nanoseconds>(clock::now() - start).count();
        if (left <= 0)
            return true;
    }
#endif
}

}  // namespace snakehead::time

namespace snakehead::views {

bool put_into(const bytearray& data, structs::At at, const bytes& from)
{
    const ByteView b(from);
    const LockedWrite hold(data.object());
    auto& items = data.object()->items;
    if (at.value() < 0 || static_cast<std::uint64_t>(at.value()) + b.size > items.size())
        return false;
    if (b.size != 0)
        std::memcpy(items.begin() + at.value(), b.data, b.size);
    return true;
}

bool wait_for_readers()
{
#if defined(SNAKEHEAD_THREADS)
    return threading::wait_for_readers();
#else
    return true;
#endif
}

bool fill_from(const bytearray& data, structs::At where, structs::At at, const bytearray& from, structs::At n)
{
    const auto count = static_cast<std::uint64_t>(n.value());
    const auto& source = from.object()->items;
    if (n.value() < 0 || at.value() < 0 || count > source.size())
        return false;
    if (where.value() == at_address) {
        if (count != 0)
            std::memcpy(address(at.value()), source.begin(), count);
        return true;
    }
    const LockedWrite hold(data.object());
    auto& items = data.object()->items;
    if (static_cast<std::uint64_t>(at.value()) + count > items.size())
        return false;
    if (count != 0)
        std::memcpy(items.begin() + at.value(), source.begin(), count);
    return true;
}

bool last_use(const bytearray& live)
{
    std::uint8_t& one = *live.object()->items.begin();
#if defined(SNAKEHEAD_THREADS)
    return detail::word_ref(one).exchange(std::uint8_t{0}, std::memory_order_acq_rel) != 0;
#else
    const bool first = one != 0;
    one = 0;
    return first;
#endif
}

}  // namespace snakehead::views

namespace snakehead::sys {

snakehead::list<snakehead::str> argv{};

namespace {
// sys.argv is a root of the collector (a global)
#if defined(SNAKEHEAD_THREADS)
[[maybe_unused]] const bool argv_rooted = (snakehead::add_module_roots([](Tracer& t, void*) noexcept { trace(t, argv); }, nullptr), true);
#else
[[maybe_unused]] const bool argv_rooted = (snakehead::add_root_tracer([](Tracer& t, void*) noexcept { trace(t, argv); }, nullptr), true);
#endif
}  // namespace

}  // namespace snakehead::sys

namespace snakehead {

namespace {

#if defined(_WIN32)

// A UTF-16 argument in UTF-8; a surrogate with no partner as its three bytes, as a str holds one.
std::string utf8_of(const wchar_t* w)
{
    std::string out;
    for (; *w != 0; w++) {
        std::uint32_t c = static_cast<std::uint16_t>(*w);
        if (c >= 0xD800 && c < 0xDC00 && w[1] >= 0xDC00 && w[1] < 0xE000) {
            c = 0x10000 + ((c - 0xD800) << 10) + (static_cast<std::uint32_t>(w[1]) - 0xDC00);
            w++;
        }
        if (c < 0x80)
            out += static_cast<char>(c);
        else {
            if (c < 0x800)
                out += static_cast<char>(0xC0 | (c >> 6));
            else {
                if (c < 0x10000)
                    out += static_cast<char>(0xE0 | (c >> 12));
                else {
                    out += static_cast<char>(0xF0 | (c >> 18));
                    out += static_cast<char>(0x80 | ((c >> 12) & 0x3F));
                }
                out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
            }
            out += static_cast<char>(0x80 | (c & 0x3F));
        }
    }
    return out;
}

#else

// The length of the UTF-8 character that starts s; 0 if none does.
std::size_t utf8_char(std::string_view s)
{
    const auto at = [&](std::size_t i) { return static_cast<unsigned char>(s[i]); };
    const unsigned char c = at(0);
    if (c < 0x80)
        return 1;
    const std::size_t n = c >= 0xC2 && c < 0xE0 ? 2 : c >= 0xE0 && c < 0xF0 ? 3 : c >= 0xF0 && c < 0xF5 ? 4 : 0;
    if (n == 0 || s.size() < n)
        return 0;
    for (std::size_t i = 1; i < n; i++)
        if ((at(i) & 0xC0) != 0x80)
            return 0;
    if ((c == 0xE0 && at(1) < 0xA0) || (c == 0xED && at(1) >= 0xA0) || (c == 0xF0 && at(1) < 0x90) || (c == 0xF4 && at(1) >= 0x90))
        return 0;
    return n;
}

// An argument's bytes, those that are no UTF-8 as CPython's surrogateescape gives them: byte b is
// the lone surrogate U+DC00 + b. (A str's bytes are taken to be well formed everywhere else.)
std::string utf8_of(std::string_view s)
{
    std::string out;
    while (!s.empty()) {
        const std::size_t n = utf8_char(s);
        if (n == 0) {
            const auto b = static_cast<unsigned char>(s[0]);
            out += static_cast<char>(0xED);
            out += static_cast<char>(0xB0 | (b >> 6));
            out += static_cast<char>(0x80 | (b & 0x3F));
            s.remove_prefix(1);
        }
        else {
            out += s.substr(0, n);
            s.remove_prefix(n);
        }
    }
    return out;
}

#endif

}  // namespace

void init_argv(int argc, char** argv)
{
#if defined(SNAKEHEAD_THREADS)
    sys::argv = stored_global(snakehead::list<snakehead::str>());
#else
    sys::argv = snakehead::list<snakehead::str>();   // (a root of the program's one heap)
#endif
#if defined(__MINGW32__)
    // (as below; the arguments as Windows' own parser divides the command line, with no * expanded.
    // main's array is a copy of __argv)
    if (argc >= 1 && argv[0] != nullptr && __argv != nullptr && __argv[0] != nullptr && std::string_view(argv[0]) == __argv[0]) {
        int n = 0;
        if (wchar_t** const wide = CommandLineToArgvW(GetCommandLineW(), &n); wide != nullptr) {
            for (int i = 0; i < n; i++)
                sys::argv.append(snakehead::str(utf8_of(wide[i])));
            LocalFree(wide);
            return;
        }
    }
    for (int i = 0; i < argc; i++)
        sys::argv.append(snakehead::str(argv[i]));
#elif defined(_MSC_VER)
    // main's own argv is in the system's code page, which has not every character: the arguments
    // are read as Windows gives them. A host's own array is UTF-8 already.
    if (argv == __argv && _configure_wide_argv(_crt_argv_unexpanded_arguments) == 0 && __wargv != nullptr) {
        for (int i = 0; i < argc; i++)
            sys::argv.append(snakehead::str(utf8_of(__wargv[i])));
        return;
    }
    for (int i = 0; i < argc; i++)
        sys::argv.append(snakehead::str(argv[i]));
#else
    for (int i = 0; i < argc; i++)
        sys::argv.append(snakehead::str(utf8_of(argv[i])));
#endif
}


namespace structs {
Any (*number_of_object)(const Any& value, std::int64_t kind) = nullptr;
Any number(const Any& value, Int kind)
{
    const std::int64_t k = kind.value();
    if (number_of_object != nullptr)
        return number_of_object(value, k);
    return k == 3 ? box(str(value.is_none() ? "NoneType" : type_short_name(value.type()))) : value;
}
}  // namespace structs

}  // namespace snakehead
