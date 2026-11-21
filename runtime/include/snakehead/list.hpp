// snakehead::list<T>: a handle to a list on the script heap. Copying the handle copies
// the reference, as assigning a list does in Python. `xs[i]` takes Python's
// negative indexes and faults when out of range; where the compiler proves the
// index it writes `xs.unchecked(i)`.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <initializer_list>
#include <vector>
#endif

#include "core.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

template <class T>
struct ListObject : Object {
    static const Descriptor descriptor;
    std::vector<T> items;
};

template <class T>
const Descriptor ListObject<T>::descriptor{"list", nullptr, sizeof(ListObject<T>)};

template <class T>
class list {
public:
    list() : o_(make<ListObject<T>>()) {}
    list(std::initializer_list<T> items) : o_(make<ListObject<T>>()) { o_->items = items; }

    Int size() const { return static_cast<std::int64_t>(o_->items.size()); }

    SNAKEHEAD_INLINE T& operator[](Int index) const
    {
        const auto n = static_cast<std::int64_t>(o_->items.size());
        std::int64_t i = index.value();
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]]
            fault_index(index.value(), n);
        return o_->items[static_cast<std::size_t>(i)];
    }

    T& unchecked(std::int64_t i) const { return o_->items[static_cast<std::size_t>(i)]; }
    void append(T value) const { o_->items.push_back(value); }   // barrier: shade value

    // x in xs (heap objects by identity, which is what a class without __eq__ has)
    bool contains(const T& value) const
    {
        for (const T& item : o_->items)
            if (item == value)
                return true;
        return false;
    }

    // Iteration as CPython does it: by index, rereading the length each step, so
    // appending inside the loop is safe.
    class iterator {
    public:
        iterator(ListObject<T>* o, std::size_t i) : o_(o), i_(i) {}
        T& operator*() const { return o_->items[i_]; }
        iterator& operator++()
        {
            ++i_;
            return *this;
        }
        bool operator!=(const iterator&) const { return i_ < o_->items.size(); }

    private:
        ListObject<T>* o_;
        std::size_t i_;
    };
    iterator begin() const { return {o_, 0}; }
    iterator end() const { return {o_, 0}; }

private:
    ListObject<T>* o_;
};

// len(xs)
template <class T>
Int len(const list<T>& xs)
{
    return xs.size();
}

}  // namespace snakehead
