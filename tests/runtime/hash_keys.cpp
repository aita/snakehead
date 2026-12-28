// SPDX-License-Identifier: MIT
// A plain dict's hash of a str's and a bytes' keys (snk_hash_key_bytes; docs/design/core-tables.md, "The hashes, and
// their secret"): regular keys spread as random ones would, and a key that holds the secret's own words, where a factor
// of the product is 0, does not make the others alike.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "snakehead/core/hash.hpp"

namespace {

constexpr int count = 1 << 17;
int failures = 0;

std::string word(std::uint64_t w) { return std::string(reinterpret_cast<const char*>(&w), sizeof w); }

// how many of the keys' hashes, by the bits of `mask`, are another's too
std::size_t alike(const std::vector<std::string>& keys, std::uint64_t mask)
{
    std::vector<std::uint64_t> hashes;
    for (const std::string& k : keys)
        hashes.push_back(snk_hash_key_bytes(k.data(), k.size()) & mask);
    std::sort(hashes.begin(), hashes.end());
    return static_cast<std::size_t>(hashes.end() - std::unique(hashes.begin(), hashes.end()));
}

template <class F>
void family(const char* name, F key, bool own = false)
{
    std::vector<std::string> keys;
    for (int i = 0; i < count; ++i)
        keys.push_back(key(i));
    if (own) {   // (one factor of a product is the same for all: they stay apart, no more is asked)
        if (const std::size_t n = alike(keys, ~std::uint64_t{0}); n != 0) {
            std::printf("FAIL %s: %zu equal hashes\n", name, n);
            ++failures;
        }
        return;
    }
    // of 2**17 random hashes some 2 have equal low 32 bits, and 4,096 slots' worth of low bits are all in use
    const std::size_t low = alike(keys, 0xFFFFFFFFu), slots = count - alike(keys, 4095);
    if (low > 16 || slots != 4096) {
        std::printf("FAIL %s: %zu equal tags, %zu slots\n", name, low, slots);
        ++failures;
    }
}

}  // namespace

int main()
{
    static_cast<void>(snk_hash_key_bytes("", 0));   // (the process's own secret first, then those of the test)
    for (std::uint32_t seed = 0; seed < 4; ++seed) {
        const snk_hash_secret secret = snk_hash_secret_of_seed(seed);
        snk_hash_set_secret(secret);
        family("numbers", [](int i) { return std::to_string(i); });
        family("a long text and a number", [](int i) { return "a text of more than sixteen letters " + std::to_string(i) + " and an end"; });
        family("low bits", [](int i) { return word(static_cast<std::uint64_t>(i)); });
        family("high bits", [](int i) { return word(static_cast<std::uint64_t>(i) << 47); });
        family("two words", [](int i) { return word(static_cast<std::uint64_t>(i & 255)) + word(static_cast<std::uint64_t>(i >> 8)); });
        family("three bytes", [](int i) { return word(static_cast<std::uint64_t>(i)).substr(0, 3); });
        family("the secret's first word", [&](int i) { return word(secret.dict[0]) + word(static_cast<std::uint64_t>(i)); }, true);
        family("the secret's second word", [&](int i) { return word(static_cast<std::uint64_t>(i)) + word(secret.dict[1]); }, true);
        family("the secret's words after others", [&](int i) { return word(static_cast<std::uint64_t>(i)) + word(1) + word(secret.dict[0]) + word(secret.dict[1]); }, true);
    }
    std::puts(failures == 0 ? "ok" : "the hash of a dict's keys is not spread");
    return failures == 0 ? 0 : 1;
}
