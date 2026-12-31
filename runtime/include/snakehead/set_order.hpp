// SPDX-License-Identifier: MIT
// How a set's table grows and where its elements lie: what a | b, a & b and a - b need to make their result in one
// allocation with the order that CPython's has. For the tables of typed code (dict.hpp), of dynamic
// code (dynamic.cpp) and of the VM (runtime/vm/dynamic.inc).
#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>

namespace snakehead::detail {

// A new set of n elements known to be distinct is made in one allocation, with the order that CPython's has, which adds
// them one after another to a table that grows: what the smaller tables would do to the order is found out in
// memory that is no object, with the elements' numbers alone. Of keys whose comparison runs no code.
template <std::size_t Here>
class SetScratch {
public:
    explicit SetScratch(std::size_t n)
        : more_(n > Here ? new std::uint32_t[n] : nullptr), at_(n > Here ? more_.get() : here_) {}
    std::uint32_t& operator[](std::size_t i) { return at_[i]; }

private:
    std::uint32_t here_[Here];
    std::unique_ptr<std::uint32_t[]> more_;
    std::uint32_t* at_;
};
inline constexpr std::uint64_t set_linear_probes = 9;
inline constexpr std::size_t set_scratch_most = std::size_t{1} << 31;   // (slots, which the numbers of 32 bits are enough for)

// set_insert_clean: the slot, of a table without dummies, that an element which is not in it takes
template <class Free>
inline std::size_t set_clean_slot(std::uint64_t m, std::int64_t hash, Free&& free)
{
    std::uint64_t perturb = static_cast<std::uint64_t>(hash);
    for (std::uint64_t i = perturb & m;; perturb >>= 5, i = (i * 5 + 1 + perturb) & m) {
        const std::uint64_t end = i + set_linear_probes <= m ? i + set_linear_probes : i;
        for (std::uint64_t j = i; j <= end; ++j)
            if (free(static_cast<std::size_t>(j)))
                return static_cast<std::size_t>(j);
    }
}
// the smallest table of more than `need` slots (set_table_resize)
inline std::size_t set_table_size(std::uint64_t need)
{
    std::size_t size = 8;
    while (size <= need)
        size *= 2;
    return size;
}
// Whether a table of `size` slots of which `fill` are taken is too full (set_add_entry)
constexpr bool set_too_full(std::uint64_t fill, std::uint64_t size) { return fill * 5 >= (size - 1) * 3; }
// how many elements a table of `size` slots takes until it grows, the one that makes it grow counted
constexpr std::size_t set_grows_at(std::size_t size) { return ((size - 1) * 3 + 4) / 5; }
inline std::size_t set_next_size(std::size_t used) { return set_table_size(used > 50000 ? used * 2 : used * 4); }

// The numbers order[0] to order[n - 1], put into a table of `size` slots one after another, in the order they then lie in.
// table: `size` words
template <class Order, class Table, class Hash>
void set_lie(std::size_t size, std::size_t n, Order& order, Table& table, Hash&& hash)
{
    for (std::size_t j = 0; j < size; ++j)
        table[j] = 0;
    for (std::size_t k = 0; k < n; ++k)
        table[set_clean_slot(size - 1, hash(order[k]), [&](std::size_t j) { return table[j] == 0; })] = order[k] + 1;
    for (std::size_t j = 0, k = 0; k < n; ++j)
        if (table[j] != 0)
            order[k++] = table[j] - 1;
}

// The size of the table of a set to which n distinct elements were added one after another
inline std::size_t set_grown_size(std::size_t n)
{
    std::size_t size = 8;
    while (n >= set_grows_at(size))
        size = set_next_size(set_grows_at(size));
    return size;
}
// put(k) of each number from 0 to n - 1, in the order in which the elements of hash(k) came into that table: first
// those of the table before it, as they lay there
template <class Hash, class Put>
void set_grown(std::size_t n, Hash&& hash, Put&& put)
{
    std::size_t before = 0, last = 8;   // the table before the last one: its size, 0 for none
    while (n >= set_grows_at(last)) {
        before = last;
        last = set_next_size(set_grows_at(last));
    }
    std::size_t k = 0;
    if (before != 0) {
        const std::size_t moved = set_grows_at(before);
        SetScratch<96> order(moved);
        SetScratch<128> table(before);
        for (std::size_t size = 8;; size = set_next_size(set_grows_at(size))) {
            const std::size_t here = set_grows_at(size);
            for (; k < here; ++k)
                order[k] = static_cast<std::uint32_t>(k);
            set_lie(size, here, order, table, hash);
            if (size == before)
                break;
        }
        for (std::size_t i = 0; i < moved; ++i)
            put(static_cast<std::size_t>(order[i]));
    }
    for (; k < n; ++k)
        put(k);
}

}  // namespace snakehead::detail
