// SPDX-License-Identifier: MIT
// Snakehead runtime: hashlib over HACL* (stdlib/hashlib.py; runtime/native/hacl; docs/design/native-libs.md).
// Built only for a program that imports hashlib.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <array>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <new>
#include <string>
#include <string_view>

#include "Hacl_Hash_Blake2b.h"
#include "Hacl_Hash_Blake2s.h"
#include "Hacl_Hash_MD5.h"
#include "Hacl_Hash_SHA1.h"
#include "Hacl_Hash_SHA2.h"
#include "Hacl_Hash_SHA3.h"

#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::hashlib {

namespace {

using native::Resource;

// (the numbers are stdlib/hashlib.py's too)
enum Algorithm { md5, sha1, sha224, sha256, sha384, sha512, sha3_224, sha3_256, sha3_384, sha3_512, shake_128, shake_256, blake2b, blake2s };

struct Shape {
    std::uint32_t digest, block;
};
constexpr Shape shapes[] = {{16, 64},  {20, 64},  {28, 64},  {32, 64},  {48, 128}, {64, 128}, {28, 144},
                            {32, 136}, {48, 104}, {64, 72},  {0, 168},  {0, 136},  {64, 128}, {32, 64}};

// One of HACL*'s states, which malloc made.
class Hash {
public:
    Hash(Algorithm a, void* p) : a_(a), p_(p) {}
    Hash(const Hash&) = delete;
    Hash& operator=(const Hash&) = delete;
    ~Hash()
    {
        if (p_ == nullptr)
            return;
        switch (a_) {
        case md5: Hacl_Hash_MD5_free(as32()); break;
        case sha1: Hacl_Hash_SHA1_free(as32()); break;
        case sha224: Hacl_Hash_SHA2_free_224(as32()); break;
        case sha256: Hacl_Hash_SHA2_free_256(as32()); break;
        case sha384: Hacl_Hash_SHA2_free_384(as64()); break;
        case sha512: Hacl_Hash_SHA2_free_512(as64()); break;
        case blake2b: Hacl_Hash_Blake2b_free(as_2b()); break;
        case blake2s: Hacl_Hash_Blake2s_free(as_2s()); break;
        default: Hacl_Hash_SHA3_free(as_3()); break;
        }
    }

    static void* fresh(Algorithm a)
    {
        switch (a) {
        case md5: return Hacl_Hash_MD5_malloc();
        case sha1: return Hacl_Hash_SHA1_malloc();
        case sha224: return Hacl_Hash_SHA2_malloc_224();
        case sha256: return Hacl_Hash_SHA2_malloc_256();
        case sha384: return Hacl_Hash_SHA2_malloc_384();
        case sha512: return Hacl_Hash_SHA2_malloc_512();
        case sha3_224: return Hacl_Hash_SHA3_malloc(Spec_Hash_Definitions_SHA3_224);
        case sha3_256: return Hacl_Hash_SHA3_malloc(Spec_Hash_Definitions_SHA3_256);
        case sha3_384: return Hacl_Hash_SHA3_malloc(Spec_Hash_Definitions_SHA3_384);
        case sha3_512: return Hacl_Hash_SHA3_malloc(Spec_Hash_Definitions_SHA3_512);
        case shake_128: return Hacl_Hash_SHA3_malloc(Spec_Hash_Definitions_Shake128);
        case shake_256: return Hacl_Hash_SHA3_malloc(Spec_Hash_Definitions_Shake256);
        case blake2b: return Hacl_Hash_Blake2b_malloc();
        case blake2s: return Hacl_Hash_Blake2s_malloc();
        }
        return nullptr;
    }
    void* copied() const
    {
        switch (a_) {
        case md5: return Hacl_Hash_MD5_copy(as32());
        case sha1: return Hacl_Hash_SHA1_copy(as32());
        case sha224:   // (one state and one copy for the two)
        case sha256: return Hacl_Hash_SHA2_copy_256(as32());
        case sha384:
        case sha512: return Hacl_Hash_SHA2_copy_512(as64());
        case blake2b: return Hacl_Hash_Blake2b_copy(as_2b());
        case blake2s: return Hacl_Hash_Blake2s_copy(as_2s());
        default: return Hacl_Hash_SHA3_copy(as_3());
        }
    }
    void update(std::string_view data)
    {
        while (!data.empty()) {
            const auto n = static_cast<std::uint32_t>(std::min<std::size_t>(data.size(), UINT32_MAX));
            auto* const p = reinterpret_cast<std::uint8_t*>(const_cast<char*>(data.data()));
            // (each fails past 2^61 bytes at least)
            switch (a_) {
            case md5: (void)Hacl_Hash_MD5_update(as32(), p, n); break;
            case sha1: (void)Hacl_Hash_SHA1_update(as32(), p, n); break;
            case sha224: (void)Hacl_Hash_SHA2_update_224(as32(), p, n); break;
            case sha256: (void)Hacl_Hash_SHA2_update_256(as32(), p, n); break;
            case sha384: (void)Hacl_Hash_SHA2_update_384(as64(), p, n); break;
            case sha512: (void)Hacl_Hash_SHA2_update_512(as64(), p, n); break;
            case blake2b: (void)Hacl_Hash_Blake2b_update(as_2b(), p, n); break;
            case blake2s: (void)Hacl_Hash_Blake2s_update(as_2s(), p, n); break;
            default: (void)Hacl_Hash_SHA3_update(as_3(), p, n); break;
            }
            data.remove_prefix(n);
        }
    }
    // The digest into `out`, which has room for it; `length` is a shake's.
    void digest(std::uint8_t* out, std::uint32_t length) const
    {
        switch (a_) {
        case md5: Hacl_Hash_MD5_digest(as32(), out); break;
        case sha1: Hacl_Hash_SHA1_digest(as32(), out); break;
        case sha224: Hacl_Hash_SHA2_digest_224(as32(), out); break;
        case sha256: Hacl_Hash_SHA2_digest_256(as32(), out); break;
        case sha384: Hacl_Hash_SHA2_digest_384(as64(), out); break;
        case sha512: Hacl_Hash_SHA2_digest_512(as64(), out); break;
        case blake2b: (void)Hacl_Hash_Blake2b_digest(as_2b(), out); break;
        case blake2s: (void)Hacl_Hash_Blake2s_digest(as_2s(), out); break;
        case shake_128:
        case shake_256:
            if (length != 0)
                (void)Hacl_Hash_SHA3_squeeze(as_3(), out, length);
            break;
        default: (void)Hacl_Hash_SHA3_digest(as_3(), out); break;
        }
    }
    Algorithm algorithm() const { return a_; }
    // The digest's size, of a blake2 with what it was made with.
    std::uint32_t size() const
    {
        return a_ == blake2b ? Hacl_Hash_Blake2b_info(as_2b()).digest_length
               : a_ == blake2s ? Hacl_Hash_Blake2s_info(as_2s()).digest_length
                               : shapes[a_].digest;
    }
    bool made() const { return p_ != nullptr; }

    os::mutex lock;

private:
    Hacl_Streaming_MD_state_32* as32() const { return static_cast<Hacl_Streaming_MD_state_32*>(p_); }
    Hacl_Streaming_MD_state_64* as64() const { return static_cast<Hacl_Streaming_MD_state_64*>(p_); }
    Hacl_Hash_SHA3_state_t* as_3() const { return static_cast<Hacl_Hash_SHA3_state_t*>(p_); }
    Hacl_Hash_Blake2b_state_t* as_2b() const { return static_cast<Hacl_Hash_Blake2b_state_t*>(p_); }
    Hacl_Hash_Blake2s_state_t* as_2s() const { return static_cast<Hacl_Hash_Blake2s_state_t*>(p_); }

    Algorithm a_;
    void* p_;
};

void release(void* p) noexcept { delete static_cast<Hash*>(p); }

Any handle(Algorithm a, void* state)
{
    auto* const h = new (std::nothrow) Hash(a, state);
    if (h == nullptr || !h->made()) {
        delete h;
        raise_kind(FaultKind::MemoryError, "");
        return Any();
    }
    auto* const r = make<Resource>();
    r->p = h;
    r->release = &release;
    r->bytes = 512;   // (the largest state and its block)
    ffi::detail::outside_taken(r->bytes);
    return Any::of_object(&Resource::descriptor, r);
}

// f(the hash) with its lock held. The lock is waited for, and `long_call` made, with the others free to
// stop the world. False: another object, a TypeError raised.
template <class F>
bool in_hash(const Any& hash, bool long_call, F&& f)
{
    Resource* const resource = native::resource_of(hash, &release);
    if (resource == nullptr)
        return false;
    auto& h = *static_cast<Hash*>(resource->p);
    if (!long_call) {
        const std::unique_lock<os::mutex> hold(h.lock, std::try_to_lock);
        if (hold.owns_lock()) {
            f(h);
            return true;
        }
    }
    const shadow::Kept<Resource*> kept(resource);
    const threading::Blocked waiting;
    const std::lock_guard<os::mutex> hold(h.lock);
    f(h);
    return true;
}

// (CPython's HASHLIB_GIL_MINSIZE)
constexpr std::size_t long_input = 2048;

// HMAC (RFC 2104) with the key's two states ready.
class Hmac {
public:
    Hmac(Algorithm a, std::string_view key) : a_(a), inner_(a, Hash::fresh(a)), outer_(a, Hash::fresh(a))
    {
        if (!made())
            return;
        std::array<char, 168> pad{};
        const std::size_t block = shapes[a].block;
        if (key.size() > block) {
            Hash h(a, Hash::fresh(a));
            if (!h.made()) {
                failed_ = true;
                return;
            }
            h.update(key);
            h.digest(reinterpret_cast<std::uint8_t*>(pad.data()), 0);
        }
        else if (!key.empty())
            std::memcpy(pad.data(), key.data(), key.size());
        for (std::size_t i = 0; i < block; ++i)
            pad[i] = static_cast<char>(pad[i] ^ 0x36);
        inner_.update({pad.data(), block});
        for (std::size_t i = 0; i < block; ++i)
            pad[i] = static_cast<char>(pad[i] ^ 0x36 ^ 0x5C);
        outer_.update({pad.data(), block});
    }
    bool made() const { return inner_.made() && outer_.made() && !failed_; }
    // The code of a then b into `out`; false: no memory
    bool code(std::string_view a, std::string_view b, std::uint8_t* out) const
    {
        Hash inner(a_, inner_.copied()), outer(a_, outer_.copied());
        if (!inner.made() || !outer.made())
            return false;
        inner.update(a);
        inner.update(b);
        inner.digest(out, 0);
        outer.update({reinterpret_cast<const char*>(out), shapes[a_].digest});
        outer.digest(out, 0);
        return true;
    }

private:
    Algorithm a_;
    Hash inner_, outer_;
    bool failed_ = false;
};

}  // namespace

Any open(Int algorithm)
{
    const auto a = static_cast<Algorithm>(std::clamp<std::int64_t>(algorithm.value(), md5, blake2s));
    return handle(a, Hash::fresh(a));
}

Any open_blake2(bool big, Int digest_size, const bytes& key, const bytes& salt, const bytes& person, Int fanout, Int depth, Int leaf_size,
                Int node_offset_high, Int node_offset_low, Int node_depth, Int inner_size, bool last_node)
{
    // (hashlib.py has checked them: what HACL* must not be given is cut here too)
    const std::size_t most = big ? 64 : 32;
    const auto small = [](Int v) { return static_cast<std::uint8_t>(v.value()); };
    std::array<std::uint8_t, 64> k{};
    std::array<std::uint8_t, 16> s{}, p{};
    const auto copy = [](auto& to, std::string_view from, std::size_t limit) {
        const std::size_t n = std::min(from.size(), limit);
        if (n != 0)
            std::memcpy(to.data(), from.data(), n);
        return static_cast<std::uint8_t>(n);
    };
    const std::uint8_t key_length = copy(k, key.view(), most);
    (void)copy(s, salt.view(), most / 4);
    (void)copy(p, person.view(), most / 4);
    const auto length = static_cast<std::uint8_t>(std::clamp<std::int64_t>(digest_size.value(), 1, static_cast<std::int64_t>(most)));
    const std::uint64_t node_offset = static_cast<std::uint64_t>(node_offset_high.value()) << 32 | static_cast<std::uint32_t>(node_offset_low.value());
    const auto leaf = static_cast<std::uint32_t>(leaf_size.value());
    if (big) {
        Hacl_Hash_Blake2b_blake2_params params{length, key_length, small(fanout), small(depth), leaf, node_offset, small(node_depth), small(inner_size), s.data(), p.data()};
        return handle(blake2b, Hacl_Hash_Blake2b_malloc_with_params_and_key(&params, last_node, k.data()));
    }
    Hacl_Hash_Blake2b_blake2_params params{length, key_length, small(fanout), small(depth), leaf, node_offset, small(node_depth), small(inner_size), s.data(), p.data()};
    return handle(blake2s, Hacl_Hash_Blake2s_malloc_with_params_and_key(&params, last_node, k.data()));
}

void update(const Any& hash, const bytes& data)
{
    const shadow::Kept<bytes> kept(data);
    in_hash(hash, data.view().size() >= long_input, [&](Hash& h) { h.update(data.view()); });
}

// The digest; `length`: a shake's.
bytes digest(const Any& hash, Int length)
{
    const auto wanted = static_cast<std::uint32_t>(std::clamp<std::int64_t>(length.value(), 0, UINT32_MAX));
    std::array<std::uint8_t, 64> some{};
    std::uint8_t* out = some.data();
    std::size_t n = 0;
    bool memory = true;
    if (!in_hash(hash, wanted >= long_input, [&](Hash& h) {
            n = h.algorithm() == shake_128 || h.algorithm() == shake_256 ? wanted : h.size();
            if (n > some.size()) {
                out = new (std::nothrow) std::uint8_t[n];
                memory = out != nullptr;
            }
            if (memory)
                h.digest(out, wanted);
        }))
        return bytes{};
    if (!memory) {
        raise_kind(FaultKind::MemoryError, "");
        return bytes{};
    }
    const bytes made(std::string_view(reinterpret_cast<const char*>(out), n));
    if (out != some.data())
        delete[] out;
    return made;
}

Any copy(const Any& hash)
{
    void* state = nullptr;
    auto a = md5;
    if (!in_hash(hash, false, [&](Hash& h) {
            a = h.algorithm();
            state = h.copied();
        }))
        return Any();
    return handle(a, state);
}

// PBKDF2 (RFC 8018, 5.2) with HMAC of a hash that has a digest size.
bytes pbkdf2(Int algorithm, const bytes& password, const bytes& salt, Int iterations, Int dklen)
{
    const auto a = static_cast<Algorithm>(std::clamp<std::int64_t>(algorithm.value(), md5, sha3_512));
    const std::size_t size = shapes[a].digest;
    const auto wanted = static_cast<std::size_t>(std::clamp<std::int64_t>(dklen.value(), 1, INT_MAX));
    auto* const out = new (std::nothrow) std::uint8_t[wanted];
    bool memory = out != nullptr;
    if (memory) {
        const shadow::Kept<bytes> kept(password), kept_salt(salt);
        const threading::Blocked waiting;
        const Hmac hmac(a, password.view());
        memory = hmac.made();
        std::uint32_t number = 0;
        for (std::size_t at = 0; memory && at < wanted; at += size) {
            ++number;
            const char block[4] = {static_cast<char>(number >> 24), static_cast<char>(number >> 16), static_cast<char>(number >> 8), static_cast<char>(number)};
            std::array<std::uint8_t, 64> u{}, sum{};
            memory = hmac.code(salt.view(), {block, 4}, u.data());
            sum = u;
            for (std::int64_t i = 1; memory && i < iterations.value(); ++i) {
                memory = hmac.code({reinterpret_cast<const char*>(u.data()), size}, {}, u.data());
                for (std::size_t k = 0; k < size; ++k)
                    sum[k] ^= u[k];
            }
            std::memcpy(out + at, sum.data(), std::min(size, wanted - at));
        }
    }
    if (!memory) {
        delete[] out;
        raise_kind(FaultKind::MemoryError, "");
        return bytes{};
    }
    const bytes made(std::string_view(reinterpret_cast<const char*>(out), wanted));
    delete[] out;
    return made;
}

// HMAC's pad: the key with zeros after it to a block of `size` bytes, each XORed with `with`.
bytes padded(const bytes& key, Int size, Int with)
{
    std::string out(key.view().substr(0, 168));
    out.resize(static_cast<std::size_t>(std::clamp<std::int64_t>(size.value(), 1, 168)));
    for (char& c : out)
        c = static_cast<char>(c ^ static_cast<char>(with.value()));
    return bytes(std::string_view(out));
}

// Whether two are equal, in a time that depends on the second's length alone (hmac.compare_digest).
bool same(const bytes& a, const bytes& b)
{
    const std::string_view x = a.view(), y = b.view();
    volatile unsigned char difference = x.size() == y.size() ? 0 : 1;
    const std::string_view with = x.size() == y.size() ? x : y;
    for (std::size_t i = 0; i < y.size(); ++i)
        difference = static_cast<unsigned char>(difference | (static_cast<unsigned char>(with[i]) ^ static_cast<unsigned char>(y[i])));
    return difference == 0;
}

namespace {
// HACL*'s code is in each program that imports hashlib: so is its licence
const bool noted = (add_third_party_notices(
#include "hashlib_notice.inc"
                        ),
                    true);
}

}  // namespace snakehead::hashlib
