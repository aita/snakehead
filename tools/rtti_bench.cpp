// SPDX-License-Identifier: MIT
// Micro-benchmark of the subtype test (COMPILER.md, "Runtime type information"): the walk of
// `base` that is_instance did before, against the display test of snakehead::is_subtype, on a
// chain of eight classes (depth 0 to 7), for each pair (type, target) in turn.
//
//     clang++ -O2 -std=c++20 -fno-exceptions -fno-rtti -I runtime/include tools/rtti_bench.cpp -o rtti_bench.exe
//     cl /O2 /std:c++20 /EHsc /GR- /I runtime\include tools\rtti_bench.cpp
#include <chrono>
#include <cstdint>
#include <cstdio>

#include "snakehead/core.hpp"

namespace {

using snakehead::Descriptor;

struct D0 { static const Descriptor descriptor; };
struct D1 { static const Descriptor descriptor; };
struct D2 { static const Descriptor descriptor; };
struct D3 { static const Descriptor descriptor; };
struct D4 { static const Descriptor descriptor; };
struct D5 { static const Descriptor descriptor; };
struct D6 { static const Descriptor descriptor; };
struct D7 { static const Descriptor descriptor; };

// as the compiler writes them (a generated class's descriptor)
const Descriptor D0::descriptor{"D0", nullptr, nullptr, "bench", snakehead::type_id("bench", "D0")};
const Descriptor D1::descriptor{"D1", &D0::descriptor, nullptr, "bench", snakehead::type_id("bench", "D1"), snakehead::Kind::Class, 0, 0, 1,
                                snakehead::ancestors<D0>};
const Descriptor D2::descriptor{"D2", &D1::descriptor, nullptr, "bench", snakehead::type_id("bench", "D2"), snakehead::Kind::Class, 0, 0, 2,
                                snakehead::ancestors<D0, D1>};
const Descriptor D3::descriptor{"D3", &D2::descriptor, nullptr, "bench", snakehead::type_id("bench", "D3"), snakehead::Kind::Class, 0, 0, 3,
                                snakehead::ancestors<D0, D1, D2>};
const Descriptor D4::descriptor{"D4", &D3::descriptor, nullptr, "bench", snakehead::type_id("bench", "D4"), snakehead::Kind::Class, 0, 0, 4,
                                snakehead::ancestors<D0, D1, D2, D3>};
const Descriptor D5::descriptor{"D5", &D4::descriptor, nullptr, "bench", snakehead::type_id("bench", "D5"), snakehead::Kind::Class, 0, 0, 5,
                                snakehead::ancestors<D0, D1, D2, D3, D4>};
const Descriptor D6::descriptor{"D6", &D5::descriptor, nullptr, "bench", snakehead::type_id("bench", "D6"), snakehead::Kind::Class, 0, 0, 6,
                                snakehead::ancestors<D0, D1, D2, D3, D4, D5>};
const Descriptor D7::descriptor{"D7", &D6::descriptor, nullptr, "bench", snakehead::type_id("bench", "D7"), snakehead::Kind::Class, 0, 0, 7,
                                snakehead::ancestors<D0, D1, D2, D3, D4, D5, D6>};

const Descriptor* const all[8] = {&D0::descriptor, &D1::descriptor, &D2::descriptor, &D3::descriptor,
                                  &D4::descriptor, &D5::descriptor, &D6::descriptor, &D7::descriptor};

// the test before: a walk up the base chain
[[gnu::noinline]] bool walk(const Descriptor* d, const Descriptor* c)
{
    for (const Descriptor* t = d; t != nullptr; t = t->base)
        if (t == c)
            return true;
    return false;
}

[[gnu::noinline]] bool display(const Descriptor* d, const Descriptor* c) { return snakehead::is_subtype(d, c); }

// the loop alone (the pair's choice and the call)
[[gnu::noinline]] bool nothing(const Descriptor* d, const Descriptor* c) { return d == c; }

// [fixed]: always the pair (D7, D1), the walk's six steps (a loop over objects of one type,
// tested against one class); otherwise a pseudo-random pair, so the branch predictor cannot
// learn the answers
template <class F>
double run(F test, std::uint64_t& hits, bool fixed)
{
    constexpr int rounds = 2000000;
    const auto start = std::chrono::steady_clock::now();
    std::uint32_t x = 12345;
    for (int r = 0; r < rounds; r++) {
        x = x * 1664525u + 1013904223u;
        const std::uint32_t y = fixed ? 0x0107u : x;
        hits += test(all[(y >> 8) & 7], all[(y >> 16) & 7]) ? 1 : 0;
    }
    const auto end = std::chrono::steady_clock::now();
    return std::chrono::duration<double, std::nano>(end - start).count() / rounds;
}

}  // namespace

int main()
{
    // the compiler's ids (OCaml's Hir.type_id) are the runtime's: FNV-1a of "module.name"
    std::printf("type_id(builtins.int) = 0x%016llx\n", static_cast<unsigned long long>(snakehead::type_id("builtins", "int")));
    for (int i = 0; i < 8; i++)
        for (int j = 0; j < 8; j++)
            if (walk(all[i], all[j]) != display(all[i], all[j])) {
                std::printf("mismatch %d %d\n", i, j);
                return 1;
            }
    std::uint64_t hits = 0;
    for (bool fixed : {false, true}) {
        double best_walk = 1e9, best_display = 1e9, best_loop = 1e9;
        for (int k = 0; k < 7; k++) {
            const double w = run(walk, hits, fixed), d = run(display, hits, fixed), n = run(nothing, hits, fixed);
            best_walk = w < best_walk ? w : best_walk;
            best_display = d < best_display ? d : best_display;
            best_loop = n < best_loop ? n : best_loop;
        }
        std::printf("%s (best of 7 runs of 2M tests)\n",
                    fixed ? "one pair, D7 against D1" : "random pairs of depth 0-7");
        std::printf("  loop alone:   %.2f ns per test\n", best_loop);
        std::printf("  base walk:    %.2f ns per test\n", best_walk);
        std::printf("  display test: %.2f ns per test\n", best_display);
    }
    std::printf("(%llu hits)\n", static_cast<unsigned long long>(hits));
    return 0;
}
