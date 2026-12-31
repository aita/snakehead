// SPDX-License-Identifier: MIT
// What the two writers of plain values to pickle's streams share, that of compiled code (dynamic.cpp) and the register VM's (runtime/vm/pickle.inc),
// whose values have another form: the frames, the opcodes of ints, strs and batches, and the memo. stdlib/pickle.py's _Writer does the same for every value.
// (Included after the runtime's headers.)
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <bit>
#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#endif

namespace snakehead::pickle {
namespace {
constexpr std::size_t frame_target = 64 * 1024;
constexpr std::int64_t batch = 1000;
constexpr int deepest = 200;   // (deeper values are left to pickle.py, whose stack is its own)

inline void put_number(std::string& out, std::uint64_t v, int bytes)
{
    for (int i = 0; i < bytes; i++)
        out += static_cast<char>(v >> (8 * i) & 0xFF);
}
inline std::uint64_t number_at(const char* p, int bytes)
{
    if (bytes == 1)
        return static_cast<unsigned char>(*p);
    std::uint64_t v = 0;
    for (int i = 0; i < bytes; i++)
        v |= static_cast<std::uint64_t>(static_cast<unsigned char>(p[i])) << (8 * i);
    return v;
}

// Whether t is UTF-8, a surrogate allowed as "surrogatepass" does
inline bool utf8_or_surrogates(std::string_view t)
{
    for (std::size_t i = 0; i < t.size();) {
        if (std::uint64_t eight; i + 8 <= t.size() && (std::memcpy(&eight, t.data() + i, 8), (eight & 0x8080808080808080u) == 0)) {
            i += 8;
            continue;
        }
        const auto b = static_cast<unsigned char>(t[i]);
        if (b < 0x80) {
            i++;
            continue;
        }
        const std::size_t n = b < 0xC2 ? 0 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : b < 0xF5 ? 4 : 0;
        if (n == 0 || i + n > t.size())
            return false;
        for (std::size_t k = 1; k < n; k++)
            if ((static_cast<unsigned char>(t[i + k]) & 0xC0) != 0x80)
                return false;
        const auto c = static_cast<unsigned char>(t[i + 1]);
        if ((b == 0xE0 && c < 0xA0) || (b == 0xF0 && c < 0x90) || (b == 0xF4 && c > 0x8F))
            return false;
        i += n;
    }
    return true;
}


class PlainText {
public:
    explicit PlainText(int protocol) : out_{'\x80', static_cast<char>(protocol)}, places_(64) {}
    std::string finish()
    {
        buf_ += '.';
        commit_frame();
        return std::move(out_);
    }

protected:
    void commit_frame()
    {
        if (buf_.size() >= 4) {
            out_ += '\x95';
            put_number(out_, buf_.size(), 8);
        }
        out_ += buf_;
        buf_.clear();
    }
    void sized(std::string_view t, char small, char large, char huge)
    {
        const std::size_t n = t.size();
        std::string& to = n >= frame_target ? (commit_frame(), out_) : buf_;
        if (n <= 0xFF) {
            to += small;
            to += static_cast<char>(n);
        } else if (n <= 0xFFFFFFFF) {
            to += large;
            put_number(to, n, 4);
        } else {
            to += huge;
            put_number(to, n, 8);
        }
        to += t;
    }
    void integer(const Int& x)
    {
        if (x.is_small()) {
            const std::int64_t v = x.value();
            if (v >= 0 && v <= 0xFFFF) {
                buf_ += v <= 0xFF ? 'K' : 'M';
                return put_number(buf_, static_cast<std::uint64_t>(v), v <= 0xFF ? 1 : 2);
            }
            if (v >= INT32_MIN && v <= INT32_MAX) {
                buf_ += 'J';
                return put_number(buf_, static_cast<std::uint64_t>(v), 4);
            }
            const int n = std::bit_width(static_cast<std::uint64_t>(v < 0 ? ~v : v)) / 8 + 1;
            buf_ += '\x8a';
            buf_ += static_cast<char>(n);
            return put_number(buf_, static_cast<std::uint64_t>(v), n);
        }
        const Int bits = int_bit_length(x < 0 ? -x - 1 : x);
        const std::size_t n = static_cast<std::size_t>(bits.value()) / 8 + 1;
        if (n < 256) {
            buf_ += '\x8a';
            buf_ += static_cast<char>(n);
        } else {
            buf_ += '\x8b';
            put_number(buf_, n, 4);
        }
        buf_ += int_to_bytes(x, Int(static_cast<std::int64_t>(n)), "little", true).view();
    }
    // n values, `size` items each, as CPython's batches: one alone without a mark
    template <class F>
    bool batches(std::int64_t n, int size, char one, char many, F each)
    {
        if (n == 0)
            return true;
        if (n == 1) {
            if (!each(0))
                return false;
            buf_ += one;
            return true;
        }
        for (std::int64_t i = 0; i < n;) {
            buf_ += '(';
            const std::int64_t end = std::min(i + batch, n);
            const bool full = end - i == batch;
            for (; i < end; i++)
                if (!each(i))
                    return false;
            buf_ += many;
            if (i == n && full && size == 2)   // (a dict ends with a batch that is not full: one of none)
                (buf_ += '(') += many;
        }
        return true;
    }
    // -- the memo: the objects' addresses, by open addressing --
    struct Slot {
        const Object* object = nullptr;
        std::int64_t index = -1;   // -1: free
    };
    // (the empty str's address and the empty bytes', one of each)
    static const Object* empty(int which)
    {
        alignas(16) static constexpr char at[2][16] = {};
        return reinterpret_cast<const Object*>(at[which]);
    }
    std::size_t slot_of(const Object* o) const
    {
        std::size_t i = static_cast<std::size_t>((reinterpret_cast<std::uintptr_t>(o) >> 4) * 0x9E3779B97F4A7C15u >> 20) & (places_.size() - 1);
        while (places_[i].index >= 0 && places_[i].object != o)
            i = (i + 1) & (places_.size() - 1);
        return i;
    }
    std::int64_t find(const Object* o) const { return places_[slot_of(o)].index; }
    bool known(const Object* o)
    {
        const std::int64_t at = find(o);
        if (at < 0)
            return false;
        buf_ += at < 256 ? 'h' : 'j';
        put_number(buf_, static_cast<std::uint64_t>(at), at < 256 ? 1 : 4);
        return true;
    }
    void memoize(const Object* o)   // (null: of nothing that comes again)
    {
        buf_ += '\x94';
        if (o == nullptr) {
            count_++;
            return;
        }
        if (static_cast<std::size_t>(count_ + 1) * 2 > places_.size()) {
            const std::vector<Slot> before = std::exchange(places_, std::vector<Slot>(places_.size() * 4));
            for (const Slot& s : before)
                if (s.index >= 0)
                    places_[slot_of(s.object)] = s;
        }
        places_[slot_of(o)] = {o, count_++};
    }

    std::string out_, buf_;   // what is written; the frame under way
    std::vector<Slot> places_;
    std::int64_t count_ = 0;
};
}  // namespace
}  // namespace snakehead::pickle
