// pyrt modules: random (CPython's MT19937), time.perf_counter, sys.argv, int().
#include <chrono>
#include <cstdint>
#include <cstdlib>

#include "pyrt/modules.hpp"

namespace py::random {

namespace {

// The Mersenne Twister exactly as CPython's _randommodule.c uses it.
struct MT {
    static constexpr int N = 624;
    static constexpr int M = 397;
    std::uint32_t state[N];
    int index = N + 1;

    void init_genrand(std::uint32_t s)
    {
        state[0] = s;
        for (int i = 1; i < N; i++)
            state[i] = 1812433253U * (state[i - 1] ^ (state[i - 1] >> 30)) + static_cast<std::uint32_t>(i);
        index = N;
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
        index = N;
    }

    std::uint32_t next()
    {
        static constexpr std::uint32_t mag01[2] = {0x0U, 0x9908b0dfU};
        if (index >= N) {
            int kk = 0;
            for (; kk < N - M; kk++) {
                std::uint32_t y = (state[kk] & 0x80000000U) | (state[kk + 1] & 0x7fffffffU);
                state[kk] = state[kk + M] ^ (y >> 1) ^ mag01[y & 0x1U];
            }
            for (; kk < N - 1; kk++) {
                std::uint32_t y = (state[kk] & 0x80000000U) | (state[kk + 1] & 0x7fffffffU);
                state[kk] = state[kk + (M - N)] ^ (y >> 1) ^ mag01[y & 0x1U];
            }
            std::uint32_t y = (state[N - 1] & 0x80000000U) | (state[0] & 0x7fffffffU);
            state[N - 1] = state[M - 1] ^ (y >> 1) ^ mag01[y & 0x1U];
            index = 0;
        }
        std::uint32_t y = state[index++];
        y ^= (y >> 11);
        y ^= (y << 7) & 0x9d2c5680U;
        y ^= (y << 15) & 0xefc60000U;
        y ^= (y >> 18);
        return y;
    }
};

MT& generator()
{
    static MT mt = [] {
        MT m;
        m.init_genrand(5489U);   // unseeded; CPython seeds from the OS, so unseeded runs never match anyway
        return m;
    }();
    return mt;
}

}  // namespace

void seed(std::int64_t n)
{
    // CPython: the absolute value, split into 32-bit words, least significant first.
    std::uint64_t a = n < 0 ? static_cast<std::uint64_t>(-(n + 1)) + 1 : static_cast<std::uint64_t>(n);
    std::uint32_t key[2];
    std::size_t length = 0;
    do {
        key[length++] = static_cast<std::uint32_t>(a & 0xffffffffU);
        a >>= 32;
    } while (a != 0);
    generator().init_by_array(key, length);
}

double random()
{
    MT& mt = generator();
    const std::uint32_t a = mt.next() >> 5;
    const std::uint32_t b = mt.next() >> 6;
    return (a * 67108864.0 + b) * (1.0 / 9007199254740992.0);
}

}  // namespace py::random

namespace py::time {

double perf_counter()
{
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

}  // namespace py::time

namespace py::sys {

py::list<py::str> argv{};

}  // namespace py::sys

namespace py {

void init_argv(int argc, char** argv)
{
    sys::argv = py::list<py::str>();
    for (int i = 0; i < argc; i++)
        sys::argv.append(py::str(argv[i]));
}

std::int64_t parse_int(const str& s)
{
    return std::strtoll(s.text().c_str(), nullptr, 10);
}

}  // namespace py
