// snakehead::list<T>: a handle to a list on the script heap. Copying the handle copies
// the reference, as assigning a list does in Python. `xs[i]` takes Python's
// negative indexes and faults when out of range; where the compiler proves the
// index it writes `xs.unchecked(i)`.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <initializer_list>
#include <type_traits>
#include <vector>
#endif

#include "core.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

namespace detail {
// How a list keeps an element: as itself, except a bool, which std::vector<bool> would
// pack into bits that no bool& can refer to.
template <class T>
struct ListSlot {
    using type = T;
    static T& get(type& s) { return s; }
    static const T& get(const type& s) { return s; }
};
template <>
struct ListSlot<bool> {
    struct type {
        bool v;
        type(bool b) : v(b) {}
    };
    static bool& get(type& s) { return s.v; }
    static const bool& get(const type& s) { return s.v; }
};
}  // namespace detail

template <class T>
struct ListObject : Object {
    static const Descriptor descriptor;
    std::vector<typename detail::ListSlot<T>::type> items;
    void trace_fields(Tracer& t) const
    {
        for (const auto& x : items)
            trace(t, detail::ListSlot<T>::get(x));
    }
};

template <class T>
const Descriptor ListObject<T>::descriptor{"list", nullptr, sizeof(ListObject<T>), &trace_object<ListObject<T>>,
                                           &finalize_object<ListObject<T>>};

template <class T>
class list {
    using Slot = detail::ListSlot<T>;

public:
    list() : o_(make<ListObject<T>>()) {}
    list(std::initializer_list<T> items) : o_(make<ListObject<T>>()) { o_->items.assign(items.begin(), items.end()); }

    Int size() const { return static_cast<std::int64_t>(o_->items.size()); }

    SNAKEHEAD_INLINE T& operator[](Int index) const
    {
        const auto n = static_cast<std::int64_t>(o_->items.size());
        std::int64_t i = index.value();
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]]
            fault_index(index.value(), n);
        return Slot::get(o_->items[static_cast<std::size_t>(i)]);
    }

    T& unchecked(std::int64_t i) const { return Slot::get(o_->items[static_cast<std::size_t>(i)]); }
    void append(T value) const { o_->items.push_back(shaded(value)); }

    // x in xs (heap objects by identity, which is what a class without __eq__ has)
    bool contains(const T& value) const { return find(value) >= 0; }

    // xs.pop() and xs.pop(i): IndexError on an empty list or an index past either end
    T pop() const
    {
        if (o_->items.empty()) [[unlikely]]
            fault(FaultKind::IndexError, "pop from empty list");
        T v = Slot::get(o_->items.back());
        o_->items.pop_back();
        return v;
    }
    T pop(Int index) const
    {
        const std::size_t i = position(index, "pop index out of range");
        T v = Slot::get(o_->items[i]);
        o_->items.erase(o_->items.begin() + static_cast<std::ptrdiff_t>(i));
        return v;
    }

    // del xs[i]
    void erase(Int index) const
    {
        const std::size_t i = position(index, "list assignment index out of range");
        o_->items.erase(o_->items.begin() + static_cast<std::ptrdiff_t>(i));
    }

    // xs.insert(i, x): the index is clamped to the list, as CPython does
    void insert(Int index, T value) const
    {
        const auto n = static_cast<std::int64_t>(o_->items.size());
        std::int64_t i = index.value();
        if (i < 0)
            i = std::max<std::int64_t>(i + n, 0);
        i = std::min(i, n);
        o_->items.insert(o_->items.begin() + static_cast<std::ptrdiff_t>(i), shaded(value));
    }

    // xs.extend(ys), safe when ys is xs
    void extend(const list& other) const
    {
        shaded(other);   // its elements come into this list: traced with it
        const auto copy = other.o_->items;
        o_->items.insert(o_->items.end(), copy.begin(), copy.end());
    }

    // xs.remove(x) and xs.index(x): ValueError when x is not there
    void remove(const T& value) const
    {
        const std::int64_t i = find(value);
        if (i < 0) [[unlikely]]
            fault(FaultKind::ValueError, "list.remove(x): x not in list");
        o_->items.erase(o_->items.begin() + static_cast<std::ptrdiff_t>(i));
    }
    Int index(const T& value) const
    {
        const std::int64_t i = find(value);
        if (i < 0) [[unlikely]]
            fault(FaultKind::ValueError, "value is not in list");
        return i;
    }

    Int count(const T& value) const
    {
        std::int64_t n = 0;
        for (auto& s : o_->items)
            if (Slot::get(s) == value)
                ++n;
        return n;
    }

    void clear() const { o_->items.clear(); }
    void reverse() const { std::reverse(o_->items.begin(), o_->items.end()); }
    list copy() const { return slice(0, size()); }

    // xs.sort(), xs.sort(reverse=True): stable, as CPython's sort is. Floats with a nan
    // fault (ValueError): CPython's order for them depends on its algorithm.
    void sort(bool descending = false) const
    {
        if constexpr (std::is_floating_point_v<T>) {
            for (auto& s : o_->items)
                if (std::isnan(Slot::get(s))) [[unlikely]]
                    fault(FaultKind::ValueError, "sorting floats with a nan (CPython's order depends on its algorithm)");
        }
        auto& v = o_->items;
        if (descending)
            std::stable_sort(v.begin(), v.end(), [](const auto& a, const auto& b) { return Slot::get(b) < Slot::get(a); });
        else
            std::stable_sort(v.begin(), v.end(), [](const auto& a, const auto& b) { return Slot::get(a) < Slot::get(b); });
    }

    // xs[start:stop]: a new list, the bounds clamped as CPython does
    list slice(Int start, Int stop) const
    {
        const auto n = static_cast<std::int64_t>(o_->items.size());
        auto clamp = [n](std::int64_t i) {
            if (i < 0)
                i = std::max<std::int64_t>(i + n, 0);
            return std::min(i, n);
        };
        const std::int64_t a = clamp(start.value()), b = clamp(stop.value());
        list out;
        if (a < b)
            out.o_->items.assign(o_->items.begin() + a, o_->items.begin() + b);
        return out;
    }

    // xs + ys and xs * n (n < 0 gives an empty list)
    friend list operator+(const list& a, const list& b)
    {
        list out = a.copy();
        out.o_->items.insert(out.o_->items.end(), b.o_->items.begin(), b.o_->items.end());
        return out;
    }
    friend list operator*(const list& a, Int n)
    {
        list out;
        for (std::int64_t k = 0; k < n.value(); ++k)
            out.o_->items.insert(out.o_->items.end(), a.o_->items.begin(), a.o_->items.end());
        return out;
    }
    friend list operator*(Int n, const list& a) { return a * n; }

    // xs += ys and xs *= n change the list itself, as in Python (other names for it see the
    // change); xs += xs doubles it
    friend const list& operator+=(const list& a, const list& b)
    {
        shaded(b);
        const auto copy = b.o_->items;
        a.o_->items.insert(a.o_->items.end(), copy.begin(), copy.end());
        return a;
    }
    friend const list& operator*=(const list& a, Int n)
    {
        const auto copy = a.o_->items;
        a.o_->items.clear();
        for (std::int64_t k = 0; k < n.value(); ++k)
            a.o_->items.insert(a.o_->items.end(), copy.begin(), copy.end());
        return a;
    }

    // Iteration as CPython does it: by index, rereading the length each step, so
    // appending inside the loop is safe.
    class iterator {
    public:
        iterator() = default;  // a generator's field, set before it is used
        iterator(ListObject<T>* o, std::size_t i) : o_(o), i_(i) {}
        T& operator*() const { return Slot::get(o_->items[i_]); }
        iterator& operator++()
        {
            ++i_;
            return *this;
        }
        bool operator!=(const iterator&) const { return i_ < o_->items.size(); }
        void trace_fields(Tracer& t) const { t.mark(o_); }

    private:
        ListObject<T>* o_ = nullptr;
        std::size_t i_ = 0;
    };
    iterator begin() const { return {o_, 0}; }
    iterator end() const { return {o_, 0}; }

private:
    std::int64_t find(const T& value) const
    {
        for (std::size_t i = 0; i < o_->items.size(); ++i)
            if (Slot::get(o_->items[i]) == value)
                return static_cast<std::int64_t>(i);
        return -1;
    }
    std::size_t position(Int index, const char* message) const
    {
        const auto n = static_cast<std::int64_t>(o_->items.size());
        std::int64_t i = index.value();
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]]
            fault(FaultKind::IndexError, message);
        return static_cast<std::size_t>(i);
    }

public:
    void trace_fields(Tracer& t) const { t.mark(o_); }

private:
    ListObject<T>* o_;
};

// len(xs)
template <class T>
Int len(const list<T>& xs)
{
    return xs.size();
}

// sorted(xs), sorted(xs, reverse=True): a new list
template <class T>
list<T> sorted(const list<T>& xs, bool descending = false)
{
    list<T> out = xs.copy();
    out.sort(descending);
    return out;
}

// min(xs) and max(xs) as CPython's min_max walks them: the first element, replaced by a
// later one that compares less (min) or greater (max); ValueError on an empty list.
template <class T>
T list_min(const list<T>& xs)
{
    if (xs.size().value() == 0) [[unlikely]]
        fault(FaultKind::ValueError, "min() arg is an empty sequence");
    T best = xs.unchecked(0);
    for (std::int64_t i = 1; i < xs.size().value(); ++i)
        if (xs.unchecked(i) < best)
            best = xs.unchecked(i);
    return best;
}
template <class T>
T list_max(const list<T>& xs)
{
    if (xs.size().value() == 0) [[unlikely]]
        fault(FaultKind::ValueError, "max() arg is an empty sequence");
    T best = xs.unchecked(0);
    for (std::int64_t i = 1; i < xs.size().value(); ++i)
        if (best < xs.unchecked(i))
            best = xs.unchecked(i);
    return best;
}

// min(a, b) and max(a, b): b replaces a only when it compares less (greater), as CPython
// walks its arguments; min(a, b, c) is min_of(min_of(a, b), c)
template <class T>
T min_of(T a, T b)
{
    return b < a ? b : a;
}
template <class T>
T max_of(T a, T b)
{
    return a < b ? b : a;
}

// sum(xs) of ints: overflow faults
inline Int list_sum(const list<Int>& xs)
{
    Int total = 0;
    for (const Int& x : xs)
        total = total + x;
    return total;
}

}  // namespace snakehead
