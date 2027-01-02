// SPDX-License-Identifier: MIT
// snakehead::list<T>: a handle to a list on the script heap. Copying the handle copies
// the reference, as assigning a list does in Python. `xs[i]` takes Python's
// negative indexes and faults when out of range; where the compiler proves the
// index it writes `xs.unchecked(i)`.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <initializer_list>
#include <memory>
#include <new>
#include <optional>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>
#endif

#include "core.hpp"
#include "listsort.hpp"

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
        inline type(bool b) : v(b) {}
    };
    static inline bool& get(type& s) { return s.v; }
    static inline const bool& get(const type& s) { return s.v; }
};

}  // namespace detail

namespace detail {
// Two floats of containers, or two keys: equal, or the same nan. CPython asks whether the two are one object before
// it asks ==, which of numbers alone a nan shows; a float here is no object, and is the same where its bits are, as
// PyPy's is (SPEC.md 4.3 rows 7 to 8a).
template <class T>
    requires std::is_floating_point_v<T>
SNAKEHEAD_INLINE bool same_float(T a, T b)
{
    if (a < b || a > b)   // (one test and one jump, as == of two that differ takes)
        return false;
    return a == b || std::memcmp(&a, &b, sizeof a) == 0;   // (equal, or one of them a nan)
}
// Whether a T is a union that a float may be a member of
template <class T>
inline constexpr bool union_with_float = false;
template <class... Ts>
inline constexpr bool union_with_float<std::variant<Ts...>> = (std::is_same_v<Ts, double> || ...);
// == of two items of a container whose type compares by its C++ ==, and a float among them, or in a tuple, as above
template <class T>
SNAKEHEAD_INLINE bool same_item(const T& a, const T& b)
{
    if constexpr (std::is_floating_point_v<T>)
        return same_float(a, b);
    else if constexpr (requires { std::tuple_size<T>::value; })
        return [&]<std::size_t... I>(std::index_sequence<I...>) {
            return (same_item(std::get<I>(a), std::get<I>(b)) && ...);
        }(std::make_index_sequence<std::tuple_size_v<T>>{});
    else if constexpr (std::is_same_v<T, std::optional<double>>)
        return a == b || (a && b && same_float(*a, *b));
    else if constexpr (union_with_float<T>) {
        const double *x = std::get_if<double>(&a), *y = std::get_if<double>(&b);
        return a == b || (x != nullptr && y != nullptr && same_float(*x, *y));
    } else
        return a == b;
}

// Whether a T is a tuple that holds a float, or a tuple with one
template <class T>
inline constexpr bool tuple_with_float = false;
template <class A, class B>
inline constexpr bool tuple_with_float<std::pair<A, B>> = std::is_same_v<A, double> || std::is_same_v<B, double> || tuple_with_float<A> || tuple_with_float<B>;
template <class... Ts>
inline constexpr bool tuple_with_float<std::tuple<Ts...>> = ((std::is_same_v<Ts, double> || tuple_with_float<Ts>) || ...);

// op(a, b), op one of < <= > >=, of two items or two keys. Of tuples the first items that are not the same decide, as CPython
// looks for them: the same nan is one item (SPEC.md 4.3 row 8). std::pair's and std::tuple's own operators (through
// <=>) do that where no float is held; they stop at a nan, which is not equal to itself.
template <class T, class Op>
SNAKEHEAD_INLINE bool ordered(const T& a, const T& b, Op op);
template <class T>
SNAKEHEAD_INLINE bool same_place(const T& a, const T& b)
{
    if constexpr (std::is_floating_point_v<T>)
        return same_float(a, b);
    else if constexpr (tuple_with_float<T>)
        return [&]<std::size_t... I>(std::index_sequence<I...>) {
            return (same_place(std::get<I>(a), std::get<I>(b)) && ...);
        }(std::make_index_sequence<std::tuple_size_v<T>>{});
    else if constexpr (!requires { std::tuple_size<T>::value; } && requires { a == b; })
        return a == b;
    else   // (a list, or a tuple with one: of a type with an order only)
        return !(a < b) && !(b < a);
}
template <std::size_t I, class T, class Op>
SNAKEHEAD_INLINE bool ordered_from(const T& a, const T& b, Op op)
{
    if constexpr (I == std::tuple_size_v<T>)
        return op(0, 0);
    else
        return same_place(std::get<I>(a), std::get<I>(b)) ? ordered_from<I + 1>(a, b, op) : ordered(std::get<I>(a), std::get<I>(b), op);
}
template <class T, class Op>
SNAKEHEAD_INLINE bool ordered(const T& a, const T& b, Op op)
{
    if constexpr (tuple_with_float<T>)
        return ordered_from<0>(a, b, op);
    else
        return op(a, b);
}

// a < b of two elements or two keys of a sort, of min() and max(). A float alone: CPython's sort and min_max use only <,
// and listsort.hpp makes the same comparisons.
//
// A pair (a dict's items) stops at the first items that are not equal as <=> does: MSVC's module form does not find
// the items' own < from std::pair's <=> when the pairs come from a dict view.
template <class A, class B>
bool sort_less(const std::pair<A, B>& a, const std::pair<A, B>& b);
template <class T>
bool sort_less(const T& a, const T& b)
{
    return ordered(a, b, [](const auto& x, const auto& y) { return x < y; });
}
template <class A, class B>
bool sort_less(const std::pair<A, B>& a, const std::pair<A, B>& b)
{
    if constexpr (tuple_with_float<std::pair<A, B>>)
        return ordered(a, b, [](const auto& x, const auto& y) { return x < y; });
    else {
        if (!(a.first == b.first))
            return sort_less(a.first, b.first);
        return sort_less(a.second, b.second);
    }
}
}  // namespace detail

// a < b and the others of two values of a type parameter, or of two tuples with a float
template <class T>
SNAKEHEAD_INLINE bool py_lt(const T& a, const T& b) { return detail::ordered(a, b, [](const auto& x, const auto& y) { return x < y; }); }
template <class T>
SNAKEHEAD_INLINE bool py_le(const T& a, const T& b) { return detail::ordered(a, b, [](const auto& x, const auto& y) { return x <= y; }); }
template <class T>
SNAKEHEAD_INLINE bool py_gt(const T& a, const T& b) { return detail::ordered(a, b, [](const auto& x, const auto& y) { return x > y; }); }
template <class T>
SNAKEHEAD_INLINE bool py_ge(const T& a, const T& b) { return detail::ordered(a, b, [](const auto& x, const auto& y) { return x >= y; }); }

namespace detail {
// A container handle made from its heap object (list::of_object, dict::of_object).
struct Adopt {};
template <class T>
struct Unfilled {
    static SNAKEHEAD_INLINE T make()
    {
        if constexpr (requires { T(T::of_object(nullptr)); })
            return T(T::of_object(nullptr));
        else
            return T{};
    }
};
template <class... Ts>
struct Unfilled<std::tuple<Ts...>> {
    static SNAKEHEAD_INLINE std::tuple<Ts...> make() { return {Unfilled<Ts>::make()...}; }
};
template <class A, class B>
struct Unfilled<std::pair<A, B>> {
    static SNAKEHEAD_INLINE std::pair<A, B> make() { return {Unfilled<A>::make(), Unfilled<B>::make()}; }
};
template <class T, class... Ts>
struct Unfilled<std::variant<T, Ts...>> {
    static SNAKEHEAD_INLINE std::variant<T, Ts...> make() { return std::variant<T, Ts...>(std::in_place_index<0>, Unfilled<T>::make()); }
};
}  // namespace detail
// The value of a variable of type T until an operation gives it one (list::item): a container with no
// object, where T{} makes one.
template <class T>
SNAKEHEAD_INLINE T unfilled()
{
    return detail::Unfilled<T>::make();
}

class Any;
template <class T>
class list;
namespace dyn {
bool check_change(const Object* list);
// A list of Anys that typed code took as a list[int] (docs/design/list-item-types.md): the same object, a list of ints from then on for everybody,
// at the same address. Its header says so, and its words are those of a typed list (HeapVec, Goes). What an operation on Anys looks at first shows it
// empty, with no room; it then asks, a change again under the list's lock, and goes on with the typed list. These are they, by the list of Anys:
// (T: what the list holds: an Any, or the register VM's word for one, vm.cpp)
// went_type: the header of one whose items are another object's, a list that typed code made and another typed code takes as a list[Any]
extern const GcType went_type;
bool has_gone(const Object* l) noexcept;   // (any.hpp)
template <class T>
struct Went;
// The header of one that is a list<U> now: traced as that one is, and with what an Any has for it
template <class U>
struct WentAs {
    static const GcType type;
};
struct WentOps {
    std::int64_t (*size)(const Object* l);
    bool (*item)(const Object* l, std::int64_t at, Any& out);    // (from the end, if negative) false: outside
    void (*copy)(const Object* l, const list<Any>& out);          // all of them, as they are at one moment, into an empty list
    // (a value that the typed list does not take: the TypeError, or the list is one of Anys again where no typed code holds it)
    void (*append)(const Object* l, const Any& x);
    bool (*put)(const Object* l, std::int64_t at, const Any& x);
    bool (*take)(const Object* l, std::int64_t at, Any* out);     // (out: null where it is only taken out) false: outside
    bool (*splice)(const Object* l, const Bound& lo, const Bound& hi, Int step, const list<Any>& xs, std::int64_t* given, std::int64_t* wanted);
    void (*erase)(const Object* l, const Bound& lo, const Bound& hi, Int step);
    bool (*exchange)(const Object* l, const list<Any>& was, const list<Any>& now);   // false: it is not as it `was`
};
// (dynamic.cpp's, which sets them before it makes such a list: a program without dynamic code has none of it)
extern std::atomic<const WentOps*> went_ops;
template <>
struct Went<Any> {
    static const GcType* type() { return &went_type; }
    template <class U>
    static const GcType* as() { return &WentAs<U>::type; }
    static bool has(const Object* l) { return has_gone(l); }
    static const WentOps& ops() { return *went_ops.load(std::memory_order_acquire); }
    static std::int64_t size(const Object* l) { return ops().size(l); }
    static bool item(const Object* l, std::int64_t at, Any& out) { return ops().item(l, at, out); }
    static void copy(const Object* l, const list<Any>& out) { ops().copy(l, out); }
    static void append(const Object* l, const Any& x) { ops().append(l, x); }
    static bool put(const Object* l, std::int64_t at, const Any& x) { return ops().put(l, at, x); }
    static bool take(const Object* l, std::int64_t at, Any* out) { return ops().take(l, at, out); }
    static bool splice(const Object* l, const Bound& lo, const Bound& hi, Int step, const list<Any>& xs, std::int64_t* given, std::int64_t* wanted)
    {
        return ops().splice(l, lo, hi, step, xs, given, wanted);
    }
    static void erase(const Object* l, const Bound& lo, const Bound& hi, Int step) { ops().erase(l, lo, hi, step); }
    static bool known(const Kinds* k, const Any& x) noexcept;   // (any.hpp)
    static bool same_kind(const Any& a, const Any& b) noexcept;
    static const Kinds* with(const Kinds* k, const Any& x) { return kinds_with_value(k, x); }
    static void take_left(const Object* to, const Kinds* left);   // (`to`: what an Any has for it)
    static bool exchange(const Object* l, const list<Any>& was, const list<Any>& now) { return ops().exchange(l, was, now); }
};
}
namespace detail {
// The items of dynamic code's lists, which may be lent to typed code
template <class T>
inline constexpr bool Lendable = std::is_same_v<T, Any>;
// ... and those that keep the words of Anys and of a typed list apart in the object (HeapVec). The VM's (Lendable, vm.cpp) has the same ones for both
template <class T>
inline constexpr bool Goes = std::is_same_v<T, Any>;
}

template <class T>
struct ListObject : ContainerObject {
    static constexpr bool made_plainly = true;
    static const GcType gc_type;
    static constexpr bool made_of_zeros = true;   // (make_larger)
    static const Descriptor descriptor;
    detail::HeapVec<typename detail::ListSlot<T>::type, true, detail::Goes<T>> items;
    void relocated(std::ptrdiff_t by) noexcept { items.relocated(by); }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    void hide() noexcept { items.hide(); }   // (promoted: HeapVec, Hides)
#endif
    void trace_fields(Tracer& t) const
    {
#if defined(SNAKEHEAD_THREADS)
        if (!unshared_ones(t))
#endif
            for (const auto& x : items)
                trace(t, detail::ListSlot<T>::get(traced(x)));
        items.trace_buffer(t);   // (last: HeapVec::trace_buffer)
    }
#if defined(SNAKEHEAD_THREADS)
    // The elements traced where the list is being published, which asks for the ones that are not shared yet: of a list made anew of
    // what a shared one held most are, and say so themselves. False: this is another trace, or the elements are no plain references.
    bool unshared_ones(Tracer& t) const
    {
        if constexpr (std::is_pointer_v<T> && std::is_convertible_v<T, const snakehead::gc::Object*>)
            if (t.promotes()) {
                for (const auto& x : items)
                    if (const snakehead::gc::Object* const o = x; o != nullptr && !o->type.may_be_shared())
                        trace(t, x);
                return true;
            }
        return false;
    }
#endif
    // An element as a trace reads it: of an open list another thread may be storing a small int over another
    static decltype(auto) traced(const typename detail::ListSlot<T>::type& x)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::one_word<typename detail::ListSlot<T>::type>)
            return detail::load_word_after(x);
        else
#endif
            return (x);
    }
    // The trace in pieces (snakehead::gc::Type::trace_range): a long list is traced over several
    // slices of a time box. The block first, then the elements from `from` until max_marks
    // more marks were made, or eight times as many elements looked at (at least one a call). An operation that moves elements
    // down or around without the barrier calls list<T>::moving_down or detail::rearranging first.
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const
    {
        const std::uint64_t start = t.marks();
        if (from == 0)
            items.trace_buffer(t);
        if constexpr (std::is_arithmetic_v<T> || std::is_enum_v<T>)
            return snakehead::gc::trace_done;   // (nothing in it is a reference)
        if (from >= items.size())
            return snakehead::gc::trace_done;   // (shorter since)
        // (an int is looked at and mostly no reference: those take their time too)
        const std::size_t left = items.size() - from;
        const std::size_t end = left / 8 > max_marks ? from + static_cast<std::size_t>(max_marks) * 8 : items.size();
        std::size_t i = from;
#if defined(SNAKEHEAD_THREADS)
        if (unshared_ones(t))
            return snakehead::gc::trace_done;
#endif
        while (i < end) {
            if constexpr (requires(const T* p) { T::past_numbers(p, p); }) {
                i = static_cast<std::size_t>(T::past_numbers(&items[i], &items[0] + end) - &items[0]);
                if (i == end)
                    break;
            }
            trace(t, detail::ListSlot<T>::get(traced(items[i])));
            ++i;
            if (t.marks() - start >= max_marks)
                break;
        }
        return i < items.size() ? i : snakehead::gc::trace_done;
    }
};

template <class T>
const GcType ListObject<T>::gc_type = heap_type<ListObject<T>>();
template <class T>
const Descriptor ListObject<T>::descriptor = detail::runtime_descriptor<ListObject<T>>("list", Kind::List);
namespace dyn {
template <class U, class A = Any>   // (A: that class is not whole yet here)
constexpr GcType went_heap_type()
{
    GcType t = heap_type<ListObject<U>>();
    t.size = sizeof(ListObject<A>);
    t.extension = &ListObject<A>::descriptor;
    t.id = detail::went_type_id;
    t.trace = [](snakehead::gc::Object* g, Tracer& tr) noexcept {
        static_cast<const ListObject<U>*>(static_cast<Object*>(g))->trace_fields(tr);
        static_cast<const ListObject<A>*>(static_cast<Object*>(g))->items.trace_gone_to(tr);
    };
    if (t.trace_range != nullptr)
        t.trace_range = [](snakehead::gc::Object* g, Tracer& tr, std::size_t from, std::uint64_t max_marks) noexcept -> std::size_t {
            if (from == 0)
                static_cast<const ListObject<A>*>(static_cast<Object*>(g))->items.trace_gone_to(tr);
            return static_cast<const ListObject<U>*>(static_cast<Object*>(g))->trace_from(tr, from, max_marks);
        };
    return t;
}
template <class U>
const GcType WentAs<U>::type = went_heap_type<U>();
}

namespace detail {
// list.sort(key=)'s scratch: the elements set aside and their keys, in a heap object of their
// own, so that a collection inside a key traces both precisely through it. The frame refers to
// it, and where the mini collector scans the stack that keeps (and pins) the object, and its blocks are found
// through it and may move (moving_gc.md). After a fatal error's jump over the frame it is garbage.
template <class T, class K>
struct SortScratch final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    HeapVec<typename ListSlot<T>::type, true, Goes<T>> items;
    HeapVec<K, true> keys;   // (one kind of storage for both, as a sort without a key swaps either into the list)
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    void hide() noexcept
    {
        items.hide();
        keys.hide();
    }
#endif
    void trace_fields(Tracer& t) const
    {
        for (const auto& x : items)
            trace(t, ListSlot<T>::get(x));
        trace_key(t, 0, keys.size());
        items.trace_buffer(t);   // (last: HeapVec::trace_buffer)
        keys.trace_buffer(t);
    }
    // In pieces, as a list's: a safe point in a key function may step a mark while a long list's
    // keys are computed. The elements' places come first, then the keys', which are added at the end and
    // shaded; the sort, which moves both, shades every element after it (sort_keyed_).
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const
    {
        if (from == 0) {
            items.trace_buffer(t);
            keys.trace_buffer(t);
        }
        const std::uint64_t start = t.marks();
        const std::size_t n = items.size() + keys.size();
        for (std::size_t i = from, looked = 0; i < n; ++looked) {
            if (looked != 0 && (t.marks() - start >= max_marks || looked >= max_marks * 8))
                return i;
            if (i < items.size())
                trace(t, ListSlot<T>::get(items[i]));
            else
                trace_key(t, i - items.size(), i - items.size() + 1);
            ++i;
        }
        return snakehead::gc::trace_done;
    }

private:
    void trace_key(Tracer& t, std::size_t from, std::size_t end) const
    {
        if constexpr (requires(Tracer& u, const K& k) { trace(u, k); })   // (a host's key may hold no references)
            for (std::size_t i = from; i < end; ++i)
                trace(t, keys[i]);
    }
};
template <class T, class K>
const GcType SortScratch<T, K>::gc_type = heap_type<SortScratch<T, K>>();
template <class T, class K>
const Descriptor SortScratch<T, K>::descriptor = runtime_descriptor<SortScratch<T, K>>("sort scratch");

// less(a, b) of a sort: from an exception on (it stays pending) nothing is compared.
template <class F, class T>
bool less_or_stop(F& less, const T& a, const T& b)
{
    if (raised()) [[unlikely]]
        return false;
    const bool r = less(a, b);
    return r && !raised();
}

// Whether a slot of the shadow stack keeps all that a key function refers to: a closure's struct and a function
// value are traced, a plain function and a closure without captures refer to nothing. A host's lambda
// that captures anything is none of these: the frame that calls it counts as unrooted.
template <class F>
inline constexpr bool key_kept = shadow::rooted<F> || std::is_empty_v<F> || std::is_pointer_v<F>;
}  // namespace detail

template <class T>
class list {
    using Slot = detail::ListSlot<T>;
    using HeapItems = detail::HeapVec<typename Slot::type, true, detail::Goes<T>>;
    static constexpr bool may_go = detail::Lendable<T>;

public:
    list() : o_(make<ListObject<T>>()) {}
    list(std::initializer_list<T> items) : list(with_room(items.size()))
    {
        for (const T& x : items)
            o_->items.push_back_unshared(x);
    }
    // A new list with room for n items, which a short one has in its own cell (HeapVec::start_inside)
    // (`zeroed`: the place of the items is all 0, for fill_new())
    static list with_room(std::size_t n, [[maybe_unused]] bool zeroed = false)
    {
#if defined(SNAKEHEAD_ITEMS_INSIDE)
        using Item = typename Slot::type;
        if constexpr (alignof(Item) <= 8 && sizeof(ListObject<T>) % 8 == 0)
            if (n != 0 && n * sizeof(Item) <= 512) {
                auto* const o = make_larger<ListObject<T>>(n * sizeof(Item));
                o->items.start_inside(reinterpret_cast<Item*>(o + 1), n);
                return list(o, detail::Adopt{});
            }
#endif
        list out;
        out.o_->items.reserve(n, zeroed);
        return out;
    }

    // []: a list that is appended to soon, nearly always. Its first 4 items have their place in its own cell,
    // where they are small (64 bytes of them at most: one that stays empty holds that room for nothing)
    static list to_fill()
    {
#if defined(SNAKEHEAD_ITEMS_INSIDE)
        using Item = typename Slot::type;
        if constexpr (alignof(Item) <= 8 && sizeof(Item) <= 16)
            return with_room(4);
        else
            return list();
#else
        return list();
#endif
    }

    // Each operation holds the list's lock while it reads or changes it (Locked, LockedWrite: T7,
    // in a program with threads; nothing otherwise), and raises only after it let go.
    Int size() const
    {
        const std::size_t n = o_->items.shown_size();
        if constexpr (HeapItems::hides)
            if (n == 0) [[unlikely]]   // (shared, or empty: the read below is right of both)
                return size_read();
        if constexpr (may_go && !HeapItems::hides)
            if (n == 0 && went()) [[unlikely]]
                return Int(dyn::Went<T>::size(o_));
        return Int::of_size(n);
    }
    // The length of a list that another thread may change: the read without the lock in place, as at_read()
    SNAKEHEAD_INLINE Int size_read() const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        std::int64_t n;
        if (read_once<false>(o_->lock_word, 0, n, nullptr) == Read::found && !(n == 0 && went())) [[likely]]
            return Int::of_size(static_cast<std::size_t>(n));
#endif
        return Int::of_size(itself().size_shared());   // (a small int on every way here)
    }
    SNAKEHEAD_NOINLINE std::size_t size_shared() const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        // (one word, but a change may write it twice: an assignment empties the list first)
        std::int64_t n;
        if (!went() && read_unlocked<false>(0, n, nullptr) != Read::not_now && !(n == 0 && went()))
            return static_cast<std::size_t>(n);
#endif
        LockedRead hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), static_cast<std::size_t>(dyn::Went<T>::size(o_));
        return o_->items.size();
    }

    // This list, or, when another thread may change it, a copy as it is now: for an operation that
    // reads all of it, or runs user code over it. (The caller keeps the copy in a frame while
    // user code runs: stable_frame.)
    list stable() const
    {
        if constexpr (atomic_operations)
            if (detail::shared_for_read(o_)) [[unlikely]]
                return copy();
        return went() ? copy() : *this;
    }
    // The list an operation walks one element at a time (at_now): this one, where what it asks of an element runs
    // the program's code (`Runs`), which may change it on the way, as CPython's walk sees; and otherwise, where
    // the operation is one step for every other thread, as it is now.
    template <bool Runs>
    list walked() const
    {
        if constexpr (Runs)
            return *this;
        else
            return stable();
    }
    // the storage, for a host call that sees it in place (host_items)
    const typename Slot::type* slots() const { return o_->items.begin(); }
    // each item, as the list is at one moment: what `item` does may neither run user code nor raise
    template <class F>
    void each_locked(F item) const
    {
        LockedRead hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), copy().each_locked(item);
        for (const auto& slot : o_->items)
            item(Slot::get(slot));
    }

    // Elements are given and taken as values, never as references into the storage, which a
    // resize or a pop (another thread's too, SPEC.md 5.3 T7) would leave pointing at a stale slot.
    // (of an int, or a machine integer as it is: a literal, a range() counter)
    template <class I>
    SNAKEHEAD_INLINE T operator[](I index) const { return at_asked(true, index); }
    // Its element at `at` into out; false where it has none (a list that another thread may change)
    bool find_shared(std::int64_t at, T& out) const
    {
        std::int64_t n;
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::one_word<typename Slot::type>) {
            alignas(typename Slot::type) unsigned char bytes[sizeof(typename Slot::type)];
            const Read r = read_unlocked<true>(at, n, bytes);
            if (r == Read::found) [[likely]] {
                out = Slot::get(*std::launder(reinterpret_cast<const typename Slot::type*>(bytes)));
                return true;
            }
            if (r == Read::outside && !went()) [[unlikely]]
                return false;
        }
#endif
        {
            LockedRead hold(o_);
            if constexpr (may_go)
                if (went()) [[unlikely]]
                    return hold.let_go(), dyn::Went<T>::item(o_, at, out);
            n = static_cast<std::int64_t>(o_->items.size());
            std::int64_t i;
            if (!detail::placed(at, n, i)) [[unlikely]]
                return false;
            out = Slot::get(o_->items[static_cast<std::size_t>(i)]);
        }
        return true;
    }

    // xs[i] = v, with CPython's message for an index out of range in a store; through the barrier
    template <class I>
    SNAKEHEAD_INLINE void set(I index, T value) const
    {
        (void)put(index, std::move(value));
    }
    // (A change of one element, here and in append() and pop(): of a list that no other thread reaches it is the plain
    // one, in place, and of another apart, under the lock. In one, the lock's two ends and what a mark
    // under way asks for were tested at each store.)
    SNAKEHEAD_INLINE bool store_element(std::int64_t at, T value) const
    {
        if (marked_now()) [[unlikely]]
            return itself().store_shared(at, std::move(value));
        const auto n = static_cast<std::int64_t>(o_->items.shown_size());
        std::int64_t i;
        if (!detail::placed(at, n, i)) [[unlikely]] {
            if constexpr (atomic_operations) {
#if defined(SNAKEHEAD_LENDS_LOCKS)
                if (stores_open && --detail::until_open < 0) [[unlikely]]
                    return itself().store_opening(at, std::move(value));
                if (store_lent(at, value)) [[likely]]
                    return true;
#endif
                return itself().store_shared(at, std::move(value));   // (shared, or outside)
            } else {
                if constexpr (may_go)
                    if (went()) [[unlikely]]
                        return dyn::Went<T>::put(o_, at, value);
                return false;
            }
        }
#if defined(SNAKEHEAD_LENDS_LOCKS)
        if (o_->items.open_to_all()) {
            if (store_open(static_cast<std::size_t>(i), value)) [[likely]]
                return true;
            return itself().store_shared(at, std::move(value));
        }
#endif
        (void)in_place(value);
        overwritten(static_cast<std::size_t>(i), value);
        o_->items.in_place(static_cast<std::size_t>(i)) = typename Slot::type(std::move(value));
        return true;
    }
#if defined(SNAKEHEAD_LENDS_LOCKS)
    // The store of a list whose lock is lent to this thread, in place; false: nothing was done.
    SNAKEHEAD_INLINE bool store_lent(std::int64_t at, const T& value) const
    {
        if constexpr (stores_open) {
#if SNAKEHEAD_BIGINT
            if constexpr (std::is_same_v<T, Int>)
                if (!value.is_small()) [[unlikely]]
                    return false;   // (an object, which is published first)
#endif
            if (detail::HeldLock lent{&o_->lock_word}; detail::use_lent(lent)) [[likely]] {
                const auto n = static_cast<std::int64_t>(o_->items.size_now());
                std::int64_t i;
                const bool there = detail::placed(at, n, i);
                if (there) [[likely]]
                    o_->items.write_item(&o_->items.in_place(static_cast<std::size_t>(i)), typename Slot::type(value));
                detail::leave_lent(lent);
                return there;
            }
        }
        return false;
    }
#endif
#if defined(SNAKEHEAD_LENDS_LOCKS)
    // The store of an element of an open list, in place, where neither it nor what it replaces is an object: nothing to publish, and
    // nothing that a mark under way would miss.
    static constexpr bool stores_open = detail::one_word<typename Slot::type> && (std::is_arithmetic_v<T> || std::is_enum_v<T> || std::is_same_v<T, Int>);
    SNAKEHEAD_INLINE bool store_open(std::size_t i, const T& value) const
    {
        if constexpr (stores_open) {
            auto& at = o_->items.in_place(i);
#if SNAKEHEAD_BIGINT
            if constexpr (std::is_same_v<T, Int>)
                if (!value.is_small() || !detail::load_word_after(at).is_small()) [[unlikely]]
                    return false;
#endif
            o_->items.write_item(&at, typename Slot::type(value));
            return true;
        } else {
            return false;
        }
    }
    // Many elements were read or stored one by one, the last of them of this list: it is opened (lock.hpp, "Open").
    SNAKEHEAD_NOINLINE void open_sometimes() const
    {
        detail::until_open = detail::until_open_look;
        if constexpr (detail::one_word<typename Slot::type>)
            if (o_->type.may_be_shared() && o_->items.size_now() != 0 && detail::begin_opening(o_->lock_word)) {
                o_->items.open();
                detail::opened(o_->lock_word);
            }
    }
#endif
#if defined(SNAKEHEAD_LENDS_LOCKS)
    SNAKEHEAD_NOINLINE bool store_opening(std::int64_t at, T value) const
    {
        open_sometimes();
        return store_element(at, std::move(value));
    }
#endif
    SNAKEHEAD_NOINLINE bool store_shared(std::int64_t at, T value) const
    {
        (void)stored(o_, value);   // (published before the lock is taken)
#if defined(SNAKEHEAD_LENDS_LOCKS)
        if constexpr (detail::one_word<typename Slot::type>)
            if (detail::HeldLock lent{&o_->lock_word}; !went() && o_->type.may_be_shared() && detail::use_lent(lent)) {
                // (no cycle marks, and nothing here is fatal)
                const auto n = static_cast<std::int64_t>(o_->items.size_now());
                std::int64_t i;
                const bool there = detail::placed(at, n, i);
                if (there) [[likely]] {
                    overwritten(static_cast<std::size_t>(i), value);
                    o_->items.write_item(&o_->items.in_place(static_cast<std::size_t>(i)), typename Slot::type(std::move(value)));
                }
                detail::leave_lent(lent);
                return there;
            }
#endif
        LockedElement hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), dyn::Went<T>::put(o_, at, value);
        const auto n = static_cast<std::int64_t>(o_->items.size());
        std::int64_t i;
        if (!detail::placed(at, n, i)) [[unlikely]]
            return false;
        detail::dropping(Slot::get(o_->items[static_cast<std::size_t>(i)]));
        overwritten(static_cast<std::size_t>(i), value);
        o_->items.write_item(&o_->items.in_place(static_cast<std::size_t>(i)), typename Slot::type(std::move(value)));
        return true;
    }

    // xs[i] and xs[i] = v that say whether they failed, with the IndexError pending: what the compiler
    // writes, tested at once (SNK_REQUIRE), so that the error has its line in the traceback.
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, T& out) const { return item_asked(true, index, out); }
    template <class I>
    SNAKEHEAD_INLINE bool item_asked([[maybe_unused]] bool unshared, I index, T& out) const
    {
        std::int64_t at;
        if (!detail::index_fits(index, at)) [[unlikely]]
            return false;
        const auto n = static_cast<std::int64_t>(o_->items.shown_size());
        std::int64_t i;
        if (!detail::placed(at, n, i)) [[unlikely]] {
            if constexpr (atomic_operations)
                return item_read(at, out);   // (shared, or outside)
            if constexpr (may_go)
                if (went() && dyn::Went<T>::item(o_, at, out)) [[unlikely]]
                    return true;
            raise_index_error();
            return false;
        }
        out = Slot::get(shown_item(static_cast<std::size_t>(i)));
        return true;
    }
    // An element of a list that showed its length: open, perhaps, and then stored to by others at the same time
    SNAKEHEAD_INLINE typename Slot::type shown_item(std::size_t i) const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::one_word<typename Slot::type>)
            return detail::load_word_after(o_->items[i]);
#endif
        return o_->items[i];
    }
    // xs[i][K] of tuples: item(), of the one value that is read (a list that no other thread changes)
    template <std::size_t K, class I, class P>
    SNAKEHEAD_INLINE bool item_part(I index, P& out) const
    {
        std::int64_t at;
        if (!detail::index_fits(index, at)) [[unlikely]]
            return false;
        const auto n = static_cast<std::int64_t>(o_->items.shown_size());
        std::int64_t i;
        if (!detail::placed(at, n, i)) [[unlikely]] {
            raise_index_error();
            return false;
        }
        out = std::get<K>(o_->items[static_cast<std::size_t>(i)]);
        return true;
    }
    // (an index proven in range, as long as no other thread changes the list: unchecked_asked)
    SNAKEHEAD_INLINE bool item_proven(bool unshared, std::int64_t at, T& out) const
    {
        if (!unshared)
            return item_read(at, out);
        out = unchecked(at);
        return true;
    }
    // The same of a list that another thread may change: one read without the lock in place, which goes well where
    // no thread is changing the list, and what else there is to do apart.
    SNAKEHEAD_INLINE bool item_read(std::int64_t at, T& out) const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::one_word<typename Slot::type>) {
            std::int64_t n;
            alignas(typename Slot::type) unsigned char bytes[sizeof(typename Slot::type)];
            if (read_once<true>(o_->lock_word, at, n, bytes) == Read::found) [[likely]] {
#if defined(SNAKEHEAD_LENDS_LOCKS)
                if (--detail::until_open < 0) [[unlikely]]
                    itself().open_sometimes();
#endif
                out = Slot::get(*std::launder(reinterpret_cast<const typename Slot::type*>(bytes)));
                return true;
            }
        }
#endif
        T own = unfilled<T>();   // (as detail::by_way)
        if (!itself().item_shared(at, own)) [[unlikely]]
            return false;
        out = own;
        return true;
    }
    // (Apart: inline, the calls on the way to a lock
    // made what the loop around it computes be kept in memory.)
    SNAKEHEAD_NOINLINE bool item_shared(std::int64_t at, T& out) const
    {
        if (!find_shared(at, out)) [[unlikely]] {
            raise_index_error();
            return false;
        }
        return true;
    }
    template <class I>
    SNAKEHEAD_INLINE bool put(I index, T value, [[maybe_unused]] Asked asked = {}) const
    {
        std::int64_t at;
        if (!detail::index_fits(index, at) || !changing()) [[unlikely]]
            return false;
        if (!store_element(at, std::move(value))) [[unlikely]] {
            raise_store_index();
            return false;
        }
        return true;
    }

    // What a change in place stores: past the barrier; and published where a shared list may be changed in place as well,
    // under racy (apart_now) and in a build with the store entry and no threads, whose lists do not hide.
    SNAKEHEAD_INLINE const T& in_place(const T& value) const
    {
#if defined(SNAKEHEAD_THREADS_RACY) || !defined(SNAKEHEAD_THREADS)
        return stored(o_, value);
#elif defined(SNAKEHEAD_GC_FREEZE)
        if constexpr (refers)
            return stored(o_, value);
        else
            return value;
#else
        return detail::only_shaded(value);
#endif
    }

    // What goes out of a list of Anys, whose kind it notes (dyn::Kinds): a list[T] of typed code takes the list only where every value that it ever
    // held is a T. (A way out that does not say so lets a value be forgotten, and nothing worse: what is in a list is looked at where it is taken)
    SNAKEHEAD_INLINE void leaves([[maybe_unused]] const T& was) const
    {
        if constexpr (may_go)
            if (const dyn::Kinds* const before = o_->items.left(); before != &dyn::unasked && !dyn::Went<T>::known(before, was)) [[unlikely]]
                o_->items.set_left(dyn::Went<T>::with(before, was));
    }
    void leave_all([[maybe_unused]] std::size_t lo, [[maybe_unused]] std::size_t n) const
    {
        if constexpr (may_go)
            for (std::size_t k = 0; k < n; ++k)
                leaves(Slot::get(o_->items[lo + k]));
    }
    // (nothing is forgotten where one of the same kind comes in its place)
    SNAKEHEAD_INLINE void overwritten([[maybe_unused]] std::size_t i, [[maybe_unused]] const T& now) const
    {
        if constexpr (may_go)
            if (const T was = Slot::get(o_->items[i]); o_->items.left() != &dyn::unasked && !dyn::Went<T>::same_kind(was, now)) [[unlikely]]
                leaves(was);
    }
    // Before a change in place, under racy (detail::marked_now)
    SNAKEHEAD_INLINE bool marked_now() const noexcept
    {
#if defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::kept_apart<T>())
            return false;
#endif
        return detail::marked_now(o_);
    }

    // Whether no other thread reaches it. A loop that shares nothing asks once, before it, and gives the
    // operations below the answer (Analysis.find_asks): where it is yes they are a list's of a
    // program without threads, and unchecked_asked's index is proven in range.
    bool unshared() const { return !detail::shared_now(o_); }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    // What a loop notes of a list before it: that no other thread reaches it, or else where its elements are, and how many, with the
    // stamp that says whether that still holds (detail::Stamp; docs/design/threads-gc.md section 15). A read then looks at the
    // stamp, the element and the stamp. The first look comes before the block is touched, which may be gone after a safe
    // point if the list has another; the second says that the element is of one moment.
    using Seen = ListNote;
    static constexpr bool notes = detail::one_word<typename Slot::type>;
    Seen look() const
    {
        if constexpr (notes)
            return detail::shared_now(o_) ? look_shared() : Seen{true};
        else
            return Seen{unshared()};
    }
    // (an empty one while somebody changes the list: every read then goes the long way, and looks again)
    SNAKEHEAD_INLINE Seen look_shared() const
    {
        const detail::Stamp before = detail::stamp_of(o_->lock_word, std::memory_order_acquire);
        const detail::LockWord word = detail::word_in(before);
        if (!detail::readable(word)) [[unlikely]]
            return {};
        const Seen now{false, before, o_->items.data_now(), static_cast<std::int64_t>(o_->items.size_now())};
        if (detail::stamp_of(o_->lock_word, std::memory_order_acquire) != before) [[unlikely]]
            return {};
        return now;
    }
    SNAKEHEAD_INLINE bool read_seen(const Seen& seen, std::int64_t at, void* out) const
    {
        if (static_cast<std::uint64_t>(at) >= static_cast<std::uint64_t>(seen.size)
            || detail::stamp_of(o_->lock_word, std::memory_order_acquire) != seen.stamp) [[unlikely]]
            return false;
        ::new (out) typename Slot::type(detail::load_word_after(static_cast<const typename Slot::type*>(seen.data)[at]));
        return detail::stamp_of(o_->lock_word, std::memory_order_relaxed) == seen.stamp;
    }
    template <class I>
    SNAKEHEAD_INLINE bool item_asked(Seen& seen, I index, T& out) const
        requires(notes)
    {
        std::int64_t at;
        if (!detail::index_fits(index, at)) [[unlikely]]
            return false;
        // (as of any list, first: one that is shared shows no elements there)
        const auto n = static_cast<std::int64_t>(o_->items.shown_size());
        std::int64_t i;
        if (!detail::placed(at, n, i)) [[unlikely]]
            return item_seen(seen, at, out);
        out = Slot::get(shown_item(static_cast<std::size_t>(i)));
        return true;
    }
    SNAKEHEAD_INLINE bool item_seen(Seen& seen, std::int64_t at, T& out) const
    {
        alignas(typename Slot::type) unsigned char slot[sizeof(typename Slot::type)];
        if (read_seen(seen, at, slot)) {
#if defined(SNAKEHEAD_LENDS_LOCKS)
            if (--detail::until_open < 0) [[unlikely]]
                itself().open_sometimes();
#endif
            out = Slot::get(*std::launder(reinterpret_cast<const typename Slot::type*>(slot)));
            return true;
        }
        const bool there = item_read(at, out);
        seen = itself().look_again();
        return there;
    }
    SNAKEHEAD_NOINLINE Seen look_again() const { return look_shared(); }
    SNAKEHEAD_INLINE bool item_proven(Seen& seen, std::int64_t at, T& out) const
        requires(notes) { return seen.unshared ? item_proven(true, at, out) : item_seen(seen, at, out); }
    template <class I>
    SNAKEHEAD_INLINE T at_asked(Seen& seen, I index) const
        requires(notes)
    {
        T out = unfilled<T>();
        (void)item_asked(seen, index, out);
        return out;
    }
    SNAKEHEAD_INLINE T unchecked_asked(Seen& seen, std::int64_t i) const
        requires(notes)
    {
        if (seen.unshared)
            return unchecked_asked(true, i);
        T out = unfilled<T>();
        (void)item_seen(seen, i, out);
        return out;
    }
    SNAKEHEAD_INLINE Int size_asked(Seen& seen) const
        requires(notes)
    {
        if (const std::size_t n = o_->items.shown_size(); n != 0) [[likely]]
            return Int::of_size(n);
        if (detail::stamp_of(o_->lock_word, std::memory_order_acquire) != seen.stamp) [[unlikely]] {
            const Int n = size_read();
            seen = itself().look_again();
            return n;
        }
        if (seen.size == 0 && went()) [[unlikely]]
            return size_read();
        return Int::of_size(static_cast<std::size_t>(seen.size));
    }
#else
    ListNote look() const { return ListNote{unshared()}; }
#endif
    template <class I>
    SNAKEHEAD_INLINE T at_asked(bool unshared, I index) const
    {
        T out = unfilled<T>();
        (void)item_asked(unshared, index, out);
        return out;
    }
    SNAKEHEAD_INLINE T unchecked_asked(bool unshared, std::int64_t i) const
    {
        if (!unshared) {
            T out = unfilled<T>();
            (void)item_read(i, out);
            return out;
        }
        return unchecked(i);
    }
    SNAKEHEAD_INLINE Int size_asked(bool unshared) const
    {
        (void)unshared;
        return size();
    }
    template <class I>
    SNAKEHEAD_INLINE void set_asked(bool unshared, I index, T value) const
    {
        (void)put(index, std::move(value), Asked{unshared});
    }

    // The element at i, if the list has one now: the question and the read are one operation.
    SNAKEHEAD_INLINE bool read_at(std::int64_t i, T& out) const
    {
        LockedRead hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), i >= 0 && dyn::Went<T>::item(o_, i, out);
        if (i < 0 || static_cast<std::uint64_t>(i) >= o_->items.size())
            return false;
        out = Slot::get(o_->items[static_cast<std::size_t>(i)]);
        return true;
    }

    // The same as a value, for a walk that runs user code between two elements: that code may shorten the
    // list, or give it to another thread.
    SNAKEHEAD_INLINE std::optional<T> at_now(std::int64_t i) const
    {
        LockedRead hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]] {
                hold.let_go();
                T out{};
                return i >= 0 && dyn::Went<T>::item(o_, i, out) ? std::optional<T>(out) : std::nullopt;
            }
        if (static_cast<std::uint64_t>(i) >= o_->items.size())
            return std::nullopt;
        return Slot::get(o_->items[static_cast<std::size_t>(i)]);
    }

    // (an index proven in range: of a list no other thread can reach, in a program with threads)
    T unchecked(std::int64_t i) const
    {
        if constexpr (may_go)
            if (went()) [[unlikely]] {
                T out{};
                (void)dyn::Went<T>::item(o_, i, out);
                return out;
            }
        return Slot::get(o_->items[static_cast<std::size_t>(i)]);
    }
    // xs[i] = v for an index proven in range
    void set_unchecked(std::int64_t i, T value) const 
    {
        if constexpr (may_go)
            if (went()) [[unlikely]] {
                (void)dyn::Went<T>::put(o_, i, value);
                return;
            }
        if (changing()) [[likely]] {
            overwritten(static_cast<std::size_t>(i), value);
            Slot::get(o_->items.in_place(static_cast<std::size_t>(i))) = stored(o_, std::move(value));
        }
    }
    SNAKEHEAD_INLINE void append(T value, [[maybe_unused]] Asked asked = {}) const
    {
        if (!changing()) [[unlikely]]
            return;
        if (o_->items.shown_full() || marked_now()) [[unlikely]] {
            itself().append_full(std::move(value));
            return;
        }
        o_->items.push_back_room(in_place(value));
    }
    // (no room, or shared: HeapVec, Hides)
    SNAKEHEAD_NOINLINE void append_full(T value) const
    {
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return dyn::Went<T>::append(o_, value);
        if constexpr (atomic_operations)
            if (detail::shared_now(o_)) {
#if defined(SNAKEHEAD_LENDS_LOCKS)
                // (one whose lock is lent to this thread, with room for it: the steps of append_shared() that are left then)
                if constexpr (detail::one_word<typename Slot::type>) {
                    (void)stored(o_, value);   // (published before the lock is taken)
                    // (lent to this thread, or taken from it first: no other makes it go meanwhile)
                    if (detail::HeldLock lent{&o_->lock_word}; detail::use_lent(lent)) [[likely]] {
                        const bool room = o_->items.append_room(typename Slot::type(value));
                        detail::lock_drop(lent, room ? detail::lock_count : 0);
                        if (room) [[likely]]
                            return;
                    }
                }
#endif
                append_shared(std::move(value));
                return;
            }
        o_->items.push_back_unshared(in_place(value));
    }
    SNAKEHEAD_NOINLINE void append_shared(T value) const
    {
        Locked hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), dyn::Went<T>::append(o_, value);
        o_->items.push_back(detail::only_shaded(value));   // (published by the HeapVec)
    }

    // x in xs (heap objects by identity, which is what a class without __eq__ has)
    bool contains(const T& value) const { return find(value) >= 0; }

    // xs.pop() and xs.pop(i): IndexError on an empty list or an index past either end
    SNAKEHEAD_INLINE T pop([[maybe_unused]] Asked asked = {}) const
    {
        if (!changing()) [[unlikely]]
            return unfilled<T>();
        const std::size_t n = o_->items.shown_size();
        if (n == 0 || o_->items.open_to_all() || marked_now()) [[unlikely]]
            return itself().pop_shared();   // (or it is empty)
        T v = Slot::get(o_->items[n - 1]);
        leaves(v);
        o_->items.pop_back_unshared();
        return v;
    }
    SNAKEHEAD_NOINLINE T pop_shared() const
    {
        if constexpr (may_go)
            if (T v{}; went()) [[unlikely]] {
                if (!dyn::Went<T>::take(o_, -1, &v))
                    raise_kind(FaultKind::IndexError, "pop from empty list");
                return v;
            }
#if defined(SNAKEHEAD_LENDS_LOCKS)
        if constexpr (detail::one_word<typename Slot::type>)
            if (detail::HeldLock lent{&o_->lock_word}; o_->type.may_be_shared() && detail::use_lent(lent)) [[likely]] {
                // (no cycle marks: nobody has to be told what goes)
                if (const std::size_t n = o_->items.size(); n != 0) [[likely]] {
                    T v = Slot::get(o_->items[n - 1]);
                    leaves(v);
                    o_->items.write_size(n - 1);
                    detail::lock_drop(lent);
                    return v;
                }
                detail::lock_drop_unchanged(lent);
            }
#endif
        {
            Locked hold(o_);
            if (went()) [[unlikely]]
                return hold.let_go(), pop_shared();
            if (!o_->items.empty()) [[likely]] {
                T v = Slot::get(o_->items.back());
                detail::dropping(v);
                leaves(v);
                o_->items.pop_back();
                return v;
            }
        }
        raise_kind(FaultKind::IndexError, "pop from empty list");
        return unfilled<T>();
    }
    SNAKEHEAD_INLINE T pop(Int index, Asked asked = {}) const
    {
        std::int64_t given;
        if (!changing() || !detail::value_fits(index, given)) [[unlikely]]
            return unfilled<T>();
        bool empty;
        {
            Locked hold(o_, asked);
            if constexpr (may_go)
                if (T v{}; went()) [[unlikely]] {
                    hold.let_go();
                    if (!dyn::Went<T>::take(o_, given, &v))
                        raise_kind(FaultKind::IndexError, dyn::Went<T>::size(o_) == 0 ? "pop from empty list" : "pop index out of range");
                    return v;
                }
            empty = o_->items.empty();
            const std::int64_t i = position(given);
            if (i >= 0) [[likely]] {
                T v = Slot::get(o_->items[static_cast<std::size_t>(i)]);
                take_out(static_cast<std::size_t>(i));
                return v;
            }
        }
        raise_kind(FaultKind::IndexError, empty ? "pop from empty list" : "pop index out of range");
        return unfilled<T>();
    }

    // The element at i (from the end, if negative) out of the list, and given: false where it has none
    bool take_at(std::int64_t at, T& out) const
    {
        const Locked hold(o_);
        const std::int64_t i = position(at);
        if (i < 0)
            return false;
        out = Slot::get(o_->items[static_cast<std::size_t>(i)]);
        take_out(static_cast<std::size_t>(i));
        return true;
    }

    // del xs[i]
    SNAKEHEAD_INLINE void erase(Int index) const
    {
        std::int64_t given;
        if (!changing() || !detail::index_fits(index, given)) [[unlikely]]
            return;
        {
            Locked hold(o_);
            if constexpr (may_go)
                if (went()) [[unlikely]] {
                    hold.let_go();
                    if (!dyn::Went<T>::take(o_, given, nullptr) && !raised())
                        raise_store_index();
                    return;
                }
            const std::int64_t i = position(given);
            if (i >= 0) [[likely]] {
                take_out(static_cast<std::size_t>(i));
                return;
            }
        }
        raise_store_index();
    }

    // The element now at i taken out, if there is one (list.remove(), whose comparison may have changed the list)
    void erase_at(std::int64_t i) const
    {
        if (!changing()) [[unlikely]]
            return;
        Locked hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]] {
                hold.let_go();
                if (i >= 0)
                    (void)dyn::Went<T>::take(o_, i, nullptr);
                return;
            }
        if (static_cast<std::uint64_t>(i) >= o_->items.size())
            return;
        take_out(static_cast<std::size_t>(i));
    }

    // xs.insert(i, x): the index is clamped to the list, as CPython does
    void insert(Int index, T value) const
    {
        std::int64_t i;
        if (!changing() || !detail::value_fits(index, i)) [[unlikely]]
            return;
        Locked hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), set_slice(Bound(Int(i)), Bound(Int(i)), list{value});
        const auto n = static_cast<std::int64_t>(o_->items.size());
        if (i < 0)
            i = std::max<std::int64_t>(i + n, 0);
        i = std::min(i, n);
        o_->items.insert(o_->items.begin() + static_cast<std::ptrdiff_t>(i), detail::only_shaded(value));
    }

    // xs.extend(ys), safe when ys is xs
    void extend(const list& other) const
    {
        if (!changing()) [[unlikely]]
            return;
        LockedPair hold(o_, other.o_);
        if (went() || other.went()) [[unlikely]] {
            hold.let_go();
            const list more = other.copy();
            return went() ? set_slice(Bound(Int(INT64_MAX >> 2)), nullptr, more) : extend(more);
        }
        shaded_items(other);   // its elements come into this list
        o_->items.insert(o_->items.end(), other.o_->items.begin(), other.o_->items.end());
    }

    // xs.remove(x) and xs.index(x): ValueError when x is not there
    void remove(const T& value) const
    {
        if (!changing()) [[unlikely]]
            return;
        {
            Locked hold(o_);
            if (went()) [[unlikely]]
                return hold.let_go(), went_changed([&](const list& l) { l.remove(value); });
            const std::int64_t i = find_held(value);
            if (i >= 0) [[likely]] {
                take_out(static_cast<std::size_t>(i));
                return;
            }
        }
        raise_kind(FaultKind::ValueError, "list.remove(x): x not in list");
    }
    Int index(const T& value) const
    {
        const std::int64_t i = find(value);
        if (i < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "list.index(x): x not in list");
        return Int::fit(i);
    }

    Int count(const T& value) const
    {
        LockedRead hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), copy().count(value);
        std::int64_t n = 0;
        if constexpr (std::is_floating_point_v<T>)
            if (value != value) [[unlikely]] {   // (a nan: asked for once, not at each item)
                for (auto& s : o_->items)
                    n += detail::same_float(Slot::get(s), value) ? 1 : 0;
                return Int::fit(n);
            }
        for (auto& s : o_->items)
            if (plain_same(Slot::get(s), value))
                ++n;
        return Int::fit(n);
    }

    void clear() const
    {
        if (!changing()) [[unlikely]]
            return;
        Locked hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), dyn::Went<T>::erase(o_, nullptr, nullptr, Int(1));
        if (going(0, o_->items.size()) > at_once) [[unlikely]]
            leave_all(0, o_->items.size()), set_apart([&](HeapItems& gone) { gone.swap(o_->items); });
        else
            dropping_all(0, o_->items.size());
        o_->items.clear();
    }
    void reverse() const
    {
        if (!changing()) [[unlikely]]
            return;
        Locked hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), went_changed([](const list& l) { l.reverse(); });
        detail::rearranging(o_);
        o_->items.reverse();
    }
    list copy() const
    {
        LockedRead hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]] {
                hold.let_go();
                const list out;
                dyn::Went<T>::copy(o_, out);
                return out;
            }
        list out = with_room(o_->items.size());
        if (!o_->items.empty())
            out.o_->items.assign(o_->items.begin(), o_->items.end());
        return out;
    }
    // Whether x (as in a list's storage) is an element: looked for at i first, then before it, where it is once others are taken out
    bool has_same(std::int64_t i, const typename Slot::type& x) const
    {
        LockedRead hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), copy().has_same(i, x);
        const auto n = static_cast<std::int64_t>(o_->items.size());
        const auto same = [&](std::int64_t k) {
            return std::memcmp(static_cast<const void*>(&o_->items[static_cast<std::size_t>(k)]), static_cast<const void*>(&x), sizeof(x)) == 0;
        };
        for (std::int64_t k = std::min(i, n - 1); k >= 0; --k)
            if (same(k))
                return true;
        for (std::int64_t k = i + 1; k < n; ++k)
            if (same(k))
                return true;
        return false;
    }
    // Takes the element at i out if it is x, or else the first that is x (the same bits as in a list's
    // storage): whether there was one. (py_remove, which compared the elements with no lock.)
    bool erase_same(std::int64_t i, const typename Slot::type& x) const
    {
        if (!changing()) [[unlikely]]
            return true;
        Locked hold(o_);
        if (went()) [[unlikely]] {
            hold.let_go();
            bool there = false;
            went_changed([&](const list& l) { there = l.erase_same(i, x); });
            return there;
        }
        const auto n = static_cast<std::int64_t>(o_->items.size());
        const auto same = [&](std::int64_t k) {
            return std::memcmp(static_cast<const void*>(&o_->items[static_cast<std::size_t>(k)]), static_cast<const void*>(&x), sizeof(x)) == 0;
        };
        if (i >= n || !same(i))
            for (i = 0; i < n && !same(i); ++i) {
            }
        if (i >= n)
            return false;
        take_out(static_cast<std::size_t>(i));
        return true;
    }

    // xs.sort(), xs.sort(reverse=True): CPython's sort (listsort.hpp), so its comparisons and
    // the order of a float list with a nan are CPython's. With reverse=True the list is reversed,
    // sorted and reversed again, as CPython does it (equal elements keep their order). Tuples
    // compare by value (row 8).
    void sort(bool descending = false) const
    {
        if (!changing()) [[unlikely]]
            return;
        // (a comparison of its elements runs no user code: under the lock)
        Locked hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), went_changed([&](const list& l) { l.sort(descending); });
        detail::rearranging(o_);
        rearranged([descending](typename Slot::type* first, std::ptrdiff_t n) {
            if (n < 2)
                return;
            if (descending)
                std::reverse(first, first + n);
            detail::listsort(first, n, [](const auto& a, const auto& b) { return detail::sort_less(Slot::get(a), Slot::get(b)); });
            if (descending)
                std::reverse(first, first + n);
        });
    }

    // xs[start:stop]: a new list, the bounds clamped as CPython does
    list slice(Int start, Int stop) const
    {
        list out;
        LockedRead hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), copy().slice(start, stop);
        const auto n = static_cast<std::int64_t>(o_->items.size());
        auto clamp = [n](std::int64_t i) {
            if (i < 0)
                i = std::max<std::int64_t>(i + n, 0);
            return std::min(i, n);
        };
        // (xs[a:] has the largest index for its stop, an int past the small ones: past any list too)
        const std::int64_t a = clamp(start.clamped()), b = stop.is_small() ? clamp(stop.clamped()) : stop.sign() < 0 ? 0 : n;
        if (a < b)
            out.o_->items.assign(o_->items.begin() + a, o_->items.begin() + b);
        return out;
    }

    // xs[start:stop:step]: a new list; an omitted bound is nullptr, a zero step a ValueError
    SNAKEHEAD_INLINE list slice(Bound start, Bound stop, Int step) const
    {
        return step_ok(step) ? slice_stepped(start, stop, step) : unfilled<list>();
    }
    list slice_stepped(Bound start, Bound stop, Int step) const
    {
        LockedRead hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), copy().slice_stepped(start, stop, step);
        const SliceRange r = slice_range(start, stop, step, static_cast<std::int64_t>(o_->items.size()));
        list out = with_room(static_cast<std::size_t>(r.count));
        if (r.step == 1) {
            const auto* const from = o_->items.begin() + r.start;
            out.o_->items.insert(out.o_->items.end(), from, from + r.count);
            return out;
        }
        for (std::int64_t k = 0; k < r.count; ++k)
            out.o_->items.push_back(o_->items[static_cast<std::size_t>(r.start + k * r.step)]);
        return out;
    }

    // xs[start:stop] = values: the part replaced by the values, of any length; with a step
    // other than 1 the values must be as many as the positions (ValueError otherwise)
    void set_slice(Bound start, Bound stop, const list& values) const { replace_slice(start, stop, 1, values); }
    SNAKEHEAD_INLINE void set_slice(Bound start, Bound stop, Int step, const list& values) const
    {
        std::int64_t given = 0, wanted = 0;
        if (step_ok(step) && !replace_slice(start, stop, step, values, &given, &wanted)) [[unlikely]]
            raise_slice_size(given, wanted);
    }
    // xs[start:stop] = from[a:b:step], without the list between where the part keeps its length and is short
    SNAKEHEAD_INLINE void set_part(Bound start, Bound stop, const list& from, Bound a, Bound b, Int step) const
    {
        if (step_ok(step) && !replace_part(start, stop, from, a, b, step))
            replace_slice(start, stop, 1, from.slice_stepped(a, b, step));
    }
    bool replace_part(Bound start, Bound stop, const list& from, Bound a, Bound b, Int step) const
    {
        using Item = typename Slot::type;
        if constexpr (std::is_trivially_copyable_v<Item> && std::is_default_constructible_v<Item>) {
            constexpr std::int64_t most = 32;
            if (!changing()) [[unlikely]]
                return true;
            LockedPair hold(o_, from.o_);
            if (went() || from.went()) [[unlikely]]
                return false;
            const SliceRange to = slice_range(start, stop, 1, static_cast<std::int64_t>(o_->items.size()));
            if (to.count > most)
                return false;
            const SliceRange of = slice_range(a, b, step, static_cast<std::int64_t>(from.o_->items.size()));
            if (of.count != to.count)
                return false;
            Item part[most];
            const Item* at = from.o_->items.begin() + of.start;
            for (std::int64_t k = 0; k < of.count; ++k, at += of.step) {
                part[k] = *at;
                (void)stored(o_, Slot::get(part[k]));
            }
            dropping_all(static_cast<std::size_t>(to.start), static_cast<std::size_t>(to.count));
            o_->items.overwrite(static_cast<std::size_t>(to.start), part, static_cast<std::size_t>(to.count));
            return true;
        } else {
            return false;
        }
    }
    // from[a:b], as a part of a join
    struct Part {
        const list& from;
        Bound a, b;
        SliceRange range() const { return slice_range(a, b, 1, static_cast<std::int64_t>(from.o_->items.size())); }
    };
    // this[a:b] + y[c:d] + ...: one new list, without one for each part and each sum (every part is read at once,
    // as its own slice would be)
    template <class... Rest>
    SNAKEHEAD_INLINE list join_parts(Bound a, Bound b, const Rest&... rest) const
    {
        return with_parts([](auto... part) { return list::joined_of({part...}); }, *this, a, b, rest...);
    }
    // this[start:stop] = x[a:b] + y[c:d] + ...: in place where the part keeps its length
    template <class... Rest>
    SNAKEHEAD_INLINE void set_parts(Bound start, Bound stop, const Rest&... rest) const
    {
        with_parts([&](auto... part) {
            if (!replace_joined(start, stop, {part...}))
                replace_slice(start, stop, 1, list::joined_of({part...}));
        }, rest...);
    }
    template <class F, class... Rest>
    static SNAKEHEAD_INLINE auto with_parts(const F& f, const list& from, const Bound& a, const Bound& b, const Rest&... rest)
    {
        return with_parts([&](auto... more) { return f(Part{from, a, b}, more...); }, rest...);
    }
    template <class F>
    static SNAKEHEAD_INLINE auto with_parts(const F& f) { return f(); }
    static list joined_of(std::initializer_list<Part> parts)
    {
        std::size_t n = 0;
        for (const Part& p : parts) {
            const LockedRead hold(p.from.o_);
            n += static_cast<std::size_t>(p.range().count);
        }
        list out = with_room(n);
        for (const Part& p : parts) {
            LockedRead hold(p.from.o_);
            if (p.from.went()) [[unlikely]] {
                hold.let_go();
                out.extend(p.from.slice_stepped(p.a, p.b, Int(1)));
                continue;
            }
            const SliceRange r = p.range();
            const auto* const at = p.from.o_->items.begin() + r.start;
            out.o_->items.insert(out.o_->items.end(), at, at + r.count);
        }
        return out;
    }
    // false, with nothing changed: another length, a long one, or threads
    bool replace_joined(Bound start, Bound stop, std::initializer_list<Part> parts) const
    {
        using Item = typename Slot::type;
        if constexpr (std::is_trivially_copyable_v<Item> && std::is_default_constructible_v<Item> && sizeof(Item) <= 16) {
            constexpr std::int64_t most = 512;
            if (detail::apart_now())
                return false;
            if (!changing()) [[unlikely]]
                return true;
            if constexpr (may_go)
                if (went() || std::any_of(parts.begin(), parts.end(), [](const Part& p) { return p.from.went(); })) [[unlikely]]
                    return false;
            const SliceRange to = slice_range(start, stop, 1, static_cast<std::int64_t>(o_->items.size()));
            std::int64_t n = 0;
            for (const Part& p : parts)
                n += p.range().count;
            if (n != to.count || n > most)
                return false;
            alignas(Item) std::byte room[static_cast<std::size_t>(most) * sizeof(Item)];   // (no item made before its value)
            Item* const all = reinterpret_cast<Item*>(room);
            Item* next = all;
            for (const Part& p : parts) {
                const SliceRange r = p.range();
                next = std::uninitialized_copy_n(p.from.o_->items.begin() + r.start, r.count, next);
            }
            for (const Item* x = all; x != next; ++x)
                (void)stored(o_, Slot::get(*x));
            dropping_all(static_cast<std::size_t>(to.start), static_cast<std::size_t>(to.count));
            o_->items.overwrite(static_cast<std::size_t>(to.start), all, static_cast<std::size_t>(n));
            return true;
        } else {
            return false;
        }
    }
    // false, with nothing changed: a step other than 1, and not as many values as positions
    bool replace_slice(Bound start, Bound stop, Int step, const list& values, std::int64_t* given = nullptr,
                       std::int64_t* wanted = nullptr) const
    {
        bool gone = false;
        const bool done = replace_slice_if([](const auto&) { return true; }, start, stop, step, values, given, wanted, &gone);
        if constexpr (may_go)
            if (gone) [[unlikely]] {
                const list now = values.copy();
                return went() ? dyn::Went<T>::splice(o_, start, stop, step, now, given, wanted) : replace_slice(start, stop, step, now, given, wanted);
            }
        return done;
    }
    // ... where the elements are as `as` wants them, asked under the lock: it runs no code of the program's. (gone: one of the two is a typed
    // list's by now, and nothing was done)
    template <class As>
    bool replace_slice_if(As as, Bound start, Bound stop, Int step, const list& values, std::int64_t* given = nullptr, std::int64_t* wanted = nullptr,
                          [[maybe_unused]] bool* gone = nullptr) const
    {
        if (!changing()) [[unlikely]]
            return true;
        LockedPair hold(o_, values.o_);
        if constexpr (may_go)
            if (went() || values.went()) [[unlikely]] {
                if (gone != nullptr)
                    *gone = true;
                return false;
            }
        if (!as(o_->items))
            return false;
        const auto n = static_cast<std::int64_t>(o_->items.size());
        const SliceRange r = slice_range(start, stop, step, n);
        shaded_items(values);   // its elements come into this list
        // (a copy first when the values are this list)
        std::vector<typename Slot::type> copy;
        if (values.o_ == o_)
            copy.assign(o_->items.begin(), o_->items.end());
        const typename Slot::type* const v = values.o_ == o_ ? copy.data() : values.o_->items.begin();
        const auto m = static_cast<std::int64_t>(values.o_->items.size());
        if (r.step == 1) {
            const auto lo = static_cast<std::size_t>(r.start), out = static_cast<std::size_t>(r.count), in = static_cast<std::size_t>(m);
            dropping_all(lo, out);
            if (in > out) {   // (first what may need a new block)
                o_->items.insert(o_->items.begin() + lo + out, v + out, v + in);
            } else if (in < out) {
                moving_down(lo + in, out - in);
                o_->items.erase(lo + in, out - in);
            }
            o_->items.overwrite(lo, v, std::min(in, out));
            return true;
        }
        if (m != r.count) [[unlikely]] {
            if (given != nullptr) {
                *given = m;
                *wanted = r.count;
            }
            return false;
        }
        for (std::int64_t k = 0; k < r.count; ++k) {
            const std::int64_t i = r.start + k * r.step;
            detail::dropping(Slot::get(o_->items[static_cast<std::size_t>(i)]));
            leaves(Slot::get(o_->items[static_cast<std::size_t>(i)]));
            (void)stored(o_, Slot::get(v[k]));
            o_->items.write_item(&o_->items.in_place(static_cast<std::size_t>(i)), v[k]);
        }
        return true;
    }

    // del xs[start:stop] and del xs[start:stop:step]
    void erase_slice(Bound start, Bound stop) const { erase_stepped(start, stop, 1); }
    // del xs[start:]: the end cut off
    void erase_slice(Bound start, std::nullptr_t) const
    {
        if (!changing()) [[unlikely]]
            return;
        Locked hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), dyn::Went<T>::erase(o_, start, nullptr, Int(1));
        const std::size_t size = o_->items.size();
        const std::int64_t n = static_cast<std::int64_t>(size);
        const std::int64_t from = !start.given ? 0 : start.value < 0 ? std::max<std::int64_t>(start.value + n, 0) : start.value;
        if (from >= n)
            return;
        const auto lo = static_cast<std::size_t>(from);
        moving_down(lo, size - lo);
        dropping_all(lo, size - lo);
        o_->items.erase(lo, size - lo);
    }
    SNAKEHEAD_INLINE void erase_slice(Bound start, Bound stop, Int step) const
    {
        if (step_ok(step)) [[likely]]
            erase_stepped(start, stop, step);
    }
    void erase_stepped(Bound start, Bound stop, Int step) const
    {
        if (!changing()) [[unlikely]]
            return;
        Locked hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), dyn::Went<T>::erase(o_, start, stop, step);
        const SliceRange r = slice_range(start, stop, step, static_cast<std::int64_t>(o_->items.size()));
        if (r.count == 0)
            return;
        // the positions from the lowest up
        const std::int64_t first = r.step > 0 ? r.start : r.start + r.step * (r.count - 1);
        const std::int64_t by = r.step > 0 ? r.step : -r.step;
        const auto lo = static_cast<std::size_t>(first), out = static_cast<std::size_t>(r.count);
        moving_down(lo, out);
        if (by == 1) {
            dropping_all(lo, out);
            o_->items.erase(lo, out);
            return;
        }
        if (going(lo, o_->items.size() - lo) != 0)
            for (std::size_t j = 0; j < out; ++j)
                detail::dropping(Slot::get(o_->items[lo + j * static_cast<std::size_t>(by)]));
        if constexpr (may_go)
            for (std::size_t j = 0; j < out; ++j)
                leaves(Slot::get(o_->items[lo + j * static_cast<std::size_t>(by)]));
        std::int64_t k = 0;
        o_->items.erase_if([&](const auto&) {
            const std::int64_t i = k++;
            return i >= first && (i - first) % by == 0 && (i - first) / by < r.count;
        });
    }

    // xs.sort(key=f, reverse=...): the keys computed first, in order, while the list is empty
    // (CPython empties it during a sort: a key that looks at it sees no elements, and one that
    // adds to it is a ValueError, raised after the sort, the list sorted); then CPython's sort of
    // the keys, the elements moved with them, reversed before and after for reverse=True as in
    // sort(). A key that raises leaves the list as it was, its exception pending (the caller
    // tests). Tuple keys compare by value (row 8). The ValueError comes after sort_keyed_ has
    // returned.
    template <class F>
    void sort_by(F key, bool descending = false) const
    {
        if (!changing()) [[unlikely]]
            return;
        if (went()) [[unlikely]]
            return went_sorted([&](const list& l) { l.sort_by(key, descending); });
        // (the elements and their keys, set aside in a heap object: sort_keyed_'s frame)
        const Unrooted held(!detail::key_kept<F>);
        if (const char* error = sort_keyed_(key, descending)) [[unlikely]]
            raise_kind(FaultKind::ValueError, error);
    }

    // xs.sort() of objects ordered by a method of their class (__lt__): less(a, b) runs code of the
    // program's, which may raise, collect or change the list. As in CPython the list is empty while
    // it runs, and a list it changed is a ValueError after the sort. The sort moves the elements in
    // a block of its own beside theirs, which stays as it was: so each is in a root whatever the
    // sort has moved, and a comparison that raises leaves the list as it was (CPython's is left
    // partly sorted), its exception pending; no comparison runs after it.
    template <class F>
    void sort_less(F less, bool descending = false) const
    {
        if (!changing()) [[unlikely]]
            return;
        if (went()) [[unlikely]]
            return went_sorted([&](const list& l) { l.sort_less(less, descending); });
        const Unrooted held;
        if (const char* error = sort_less_(less, descending)) [[unlikely]]
            raise_kind(FaultKind::ValueError, error);
    }
    template <class F>
    const char* sort_less_(F& less, bool descending) const
    {
        using E = typename Slot::type;
        auto* scratch = make<detail::SortScratch<T, E>>();
        auto& items = scratch->items;
        auto& sorted = scratch->keys;
        {
            LockedWrite hold(o_);
            if (went()) [[unlikely]]
                return hold.let_go(), sort_less(less, descending), nullptr;
            if (o_->items.size() < 2)   // (nothing to compare; the list may be empty because another thread sorts it)
                return nullptr;
            snakehead::gc::before_move(o_);
            items.swap(o_->items);
        }
        // `block` as the list's elements: whether a comparison changed the list, as in sort_keyed_
        const auto put_back = [&](auto& block) {
            (void)stored(o_, static_cast<Object*>(scratch));
            if (went()) [[unlikely]]
                return put_back_items(block);
            const LockedPairWrite hold(o_, scratch);
            const bool modified = o_->items.capacity() != 0;
            o_->items.swap(block);
            return modified;
        };
        sorted.reserve(items.size());
        for (const auto& x : items)
            sorted.push_back(x);
        if (descending)
            std::reverse(sorted.begin(), sorted.end());
        if (sorted.size() >= 2)
            detail::listsort(&*sorted.begin(), static_cast<std::ptrdiff_t>(sorted.size()), [&](const E& a, const E& b) {
                return detail::less_or_stop(less, Slot::get(a), Slot::get(b));
            });
        if (raised()) [[unlikely]] {
            (void)put_back(items);
            return nullptr;
        }
        if (descending)
            std::reverse(sorted.begin(), sorted.end());
        return put_back(sorted) ? "list modified during sort" : nullptr;
    }

    // Dynamic code's sort: every element taken out of the list, which is left empty and with no block; and
    // the elements of `from` put into it, whether something came into it meanwhile.
    list set_aside() const
    {
        if (!changing()) [[unlikely]]
            return list();
        const list out;
        LockedPairWrite hold(o_, out.o_);
        if (went()) [[unlikely]] {
            hold.let_go();
            const list all = copy();
            return replace_slice(nullptr, nullptr, 1, list()), all;
        }
        snakehead::gc::before_move(o_);
        out.o_->items.swap(o_->items);
        return out;
    }
    bool put_back(const list& from) const
    {
        const list back = from.copy();
        (void)stored(o_, static_cast<Object*>(back.o_));
        LockedPairWrite hold(o_, back.o_);
        if (went()) [[unlikely]] {   // (typed code was given it meanwhile, and empty: what it has is replaced, as what a key added is dropped)
            hold.let_go();
            const bool changed = size().value() != 0;
            (void)replace_slice(nullptr, nullptr, 1, back);
            return changed;
        }
        const bool modified = o_->items.capacity() != 0;
        o_->items.swap(back.o_->items);
        return modified;
    }

    // ... of elements whose comparisons run no code of the program's, where other threads have the list too: it stays as it
    // is while `was`, a copy of it, is sorted, and gets the elements of `sorted` at once. What others put behind them meanwhile
    // stays there, as if it came after the sort; false where they changed something else: the list is as they left it.
    bool put_sorted(const list& was, const list& sorted) const
    {
        LockedWrite hold(o_);
        if constexpr (may_go)
            if (went()) [[unlikely]]
                return hold.let_go(), dyn::Went<T>::exchange(o_, was, sorted);
        const std::size_t n = was.o_->items.size();
        if (o_->items.size() < n)
            return false;
        for (std::size_t k = 0; k < n; ++k)
            if (std::memcmp(static_cast<const void*>(&o_->items[k]), static_cast<const void*>(&was.o_->items[k]), sizeof(typename Slot::type)) != 0)
                return false;
        detail::rearranging(o_);
        for (std::size_t k = 0; k < n; ++k)
            o_->items.write_item(o_->items.begin() + k, sorted.o_->items[k]);
        return true;
    }

    // sort_by's work: null, or the text of its ValueError.
    //
    // The list's elements are set aside while the keys are computed: its block is swapped into a
    // local HeapVec (CPython sets ob_item aside the same way), and swapped back at the end. A key
    // may raise (1 // 0): the elements are then put back and this returns with its exception pending. The
    // elements and the keys are in HeapVecs of a heap object (SortScratch), whose blocks are the
    // collector's. A fatal error leaves the list empty: the program ends, or a host entry stops until
    // the host's restart(), after which the list is still empty.
    template <class F>
    const char* sort_keyed_(F& key, bool descending) const
    {
        using K = std::decay_t<decltype(key(std::declval<T&>()))>;
        // the program's safe points in the key function may collect: this list, the key function and
        // the scratch are kept in a frame
        SNK_ROOT_SLOTS(ctx(), list, F, detail::SortScratch<T, K>*);
        shadow::root<0>(snk_roots_, *this);
        shadow::root<1>(snk_roots_, key);
        auto* scratch = make<detail::SortScratch<T, K>>();
        shadow::root<2>(snk_roots_, scratch);
        auto& items = scratch->items;
        auto& keys = scratch->keys;
        {
            // (the scratch is this thread's: the list's lock covers both ends of the swap)
            LockedWrite hold(o_);
            if (went()) [[unlikely]]
                return hold.let_go(), sort_by(key, descending), nullptr;
            if (o_->items.empty())   // (no key to ask; the list may be empty because another thread sorts it)
                return nullptr;
            snakehead::gc::before_move(o_);
            items.swap(o_->items);
        }
        // Back into the list: whether the keys changed it, as CPython tests that its allocated (-1
        // during the sort) has changed: an element added and taken out again, the list empty at
        // the end, is a change too. A key may also have made the list shared, without the
        // elements that were here.
        const auto put_back = [&] {
            (void)stored(o_, static_cast<Object*>(scratch));
            if (went()) [[unlikely]]
                return put_back_items(items);
            const LockedPairWrite hold(o_, scratch);
            const bool modified = o_->items.capacity() != 0;
            o_->items.swap(items);   // (what a key added is dropped)
            // the mark under way may have traced the list already, and a part of the scratch: each is shaded
            if (snakehead::gc::marking()) {
                shaded_items(*this);
                o_->items.shade_buffer();
            }
            return modified;
        };
        keys.reserve(items.size());
        // (by number: a collection under the key function may move the block, where the collector moves)
        for (std::size_t at = 0, n_items = items.size(); at < n_items; ++at) {
            auto x = items[at];   // (a host's key may take a T&)
            if constexpr (requires(Tracer& t, const K& k) { trace(t, k); })
                keys.push_back(stored(scratch, key(Slot::get(x))));
            else
                keys.push_back(key(Slot::get(x)));   // (a host's key, of no references)
            if (raised()) [[unlikely]] {   // the key's exception
                (void)put_back();
                return nullptr;
            }
        }
        const auto n = static_cast<std::ptrdiff_t>(items.size());
        if (n >= 2)
            // (moved about in the scratch without finishing its trace: put_back() shades every element;
            // a read without the lock that began before they were set aside may still look at the block)
            rearranged(items, [&](typename Slot::type* first, std::ptrdiff_t) {
                if (descending) {
                    std::reverse(keys.begin(), keys.end());
                    std::reverse(first, first + n);
                }
                detail::listsort(keys.begin(), first, n, [](const K& a, const K& b) { return detail::sort_less(a, b); });
                if (descending)
                    std::reverse(first, first + n);
            });
        return put_back() ? "list modified during sort" : nullptr;
    }

    // (a + b where one of them is a typed list now)
    SNAKEHEAD_NOINLINE list joined_apart(const list& b) const
    {
        const list a = copy(), other = b.copy();
        return a.joined(other);
    }
    // xs + ys and xs * n (n < 0 gives an empty list): the operators are after the class for MSVC, whose module form
    // loses the class of a friend that another module's template is the first to need (error C2028, then a crash)
    SNAKEHEAD_INLINE list joined(const list& b) const
    {
        LockedPair hold(o_, b.o_);
        if (went() || b.went()) [[unlikely]]
            return hold.let_go(), itself().joined_apart(b);
        list out = with_room(o_->items.size() + b.o_->items.size());
        out.o_->items.insert(out.o_->items.end(), o_->items.begin(), o_->items.end());
        out.o_->items.insert(out.o_->items.end(), b.o_->items.begin(), b.o_->items.end());
        return out;
    }
    SNAKEHEAD_INLINE list times(Int n) const
    {
        const list from = stable();
        std::int64_t rounds;
        std::uint64_t count;
        if (!checked_repeat(from.o_->items.size(), n, rounds, count)) [[unlikely]]
            return unfilled<list>();
        return repeated(from, rounds, count);
    }
#if !defined(_MSC_VER) || defined(__clang__)
    friend list operator+(const list& a, const list& b) { return a.joined(b); }
    friend SNAKEHEAD_INLINE list operator*(const list& a, Int n) { return a.times(n); }
    friend list operator*(Int n, const list& a) { return a.times(n); }
#endif
    // SPEC.md 4.3: above 2**60 bytes as CPython asks for them (8 per element) a MemoryError (also
    // CPython's past 2**63 - 1 elements), beyond the heap's range the fatal error; checked here,
    // at the program's line, before anything is allocated
    // (false: the error is pending)
    static SNAKEHEAD_INLINE bool checked_repeat(std::size_t size, Int n, std::int64_t& times, std::uint64_t& count)
    {
        using Slot = typename detail::ListSlot<T>::type;   // (MSVC 19.44 refuses it inside sizeof in a module)
        if (!detail::count_fits(n, times)) [[unlikely]]
            return false;
        count = request_bytes(size, times > 0 ? static_cast<std::uint64_t>(times) : 0);
        return check_request(request_bytes(count, 8), request_bytes(count, sizeof(Slot)));
    }
    // [x] * n of a constant x
    static SNAKEHEAD_INLINE list filled(Int n, const T& x)
    {
        std::int64_t times;
        std::uint64_t count;
        if (!checked_repeat(1, n, times, count)) [[unlikely]]
            return unfilled<list>();
        list out = with_room(static_cast<std::size_t>(count), true);
        if (count != 0)
            out.o_->items.fill_new(static_cast<std::size_t>(count), x);
        return out;
    }
    // The same into this list, which is empty and which nothing else has yet
    SNAKEHEAD_INLINE void fill(Int n, const T& x) const
    {
        std::int64_t times;
        std::uint64_t count;
        if (!checked_repeat(1, n, times, count)) [[unlikely]]
            return;
        if (count != 0)
            o_->items.assign(static_cast<std::size_t>(count), x);
    }
    // [x for _ in range(n)] of a constant x: raises nothing, and more than the memory holds is the fatal error
    static SNAKEHEAD_INLINE list same(Int n, const T& x)
    {
        constexpr std::int64_t most = std::int64_t{1} << 57;
        const std::int64_t count = n.is_small() ? std::min(n.value(), most) : Int(0) < n ? most : 0;
        if (count <= 0)
            return list();
        list out = with_room(static_cast<std::size_t>(count), true);
        out.o_->items.fill_new(static_cast<std::size_t>(count), x);
        return out;
    }
    static list repeated(const list& a, std::int64_t n, std::uint64_t count)
    {
        list out;
        if (count == 0)
            return out;   // (an empty list times 10**18: no loop, as CPython)
        if (a.o_->items.size() == 1) {   // [x] * n
            out.o_->items.assign(static_cast<std::size_t>(count), a.o_->items[0]);
            return out;
        }
        out.o_->items.reserve(static_cast<std::size_t>(count));
        for (std::int64_t k = 0; k < n; ++k)
            out.o_->items.insert(out.o_->items.end(), a.o_->items.begin(), a.o_->items.end());
        return out;
    }

    // xs += ys and xs *= n change the list itself, as in Python (other names for it see the
    // change); xs += xs doubles it
    friend const list& operator+=(const list& a, const list& b)
    {
        if (!a.changing()) [[unlikely]]
            return a;
        LockedPair hold(a.o_, b.o_);
        if (a.went() || b.went()) [[unlikely]]
            return hold.let_go(), a.extend(b), a;
        shaded_items(b);   // its elements come into this list
        // by index: with b the same list, insert's own range would move under it
        const std::size_t n = b.o_->items.size();
        a.o_->items.reserve(a.o_->items.size() + n);
        for (std::size_t i = 0; i < n; ++i)
            a.o_->items.push_back(b.o_->items[i]);
        return a;
    }
    friend SNAKEHEAD_INLINE const list& operator*=(const list& a, Int n)
    {
        std::int64_t times;
        std::uint64_t count;
        if (!checked_repeat(static_cast<std::size_t>(a.size().value()), n, times, count)) [[unlikely]]
            return a;
        return repeat_in_place(a, times, count);
    }
    static const list& repeat_in_place(const list& a, std::int64_t n, std::uint64_t count)
    {
        if (!a.changing()) [[unlikely]]
            return a;
        LockedWrite hold(a.o_);
        if (a.went()) [[unlikely]]
            return hold.let_go(), a.went_changed([&](const list& l) { (void)repeat_in_place(l, n, count); }), a;
        if constexpr (atomic_operations)   // (as many as it holds now)
            count = a.o_->items.size() * static_cast<std::uint64_t>(n > 0 ? n : 0);
        if (count == 0) {
            a.leave_all(0, a.o_->items.size());
            a.o_->items.clear();
            return a;
        }
        // (no moving(): each element stays where it was, the copies go after it)
        const std::vector<typename detail::ListSlot<T>::type> copy(a.o_->items.begin(), a.o_->items.end());
        a.o_->items.clear();
        a.o_->items.reserve(static_cast<std::size_t>(count));
        for (std::int64_t k = 0; k < n; ++k)
            a.o_->items.insert(a.o_->items.end(), copy.begin(), copy.end());
        return a;
    }

    // Iteration as CPython does it: by index, rereading the length each step, so
    // appending inside the loop is safe.
    class iterator {
        struct Empty {};

    public:
        iterator() = default;  // a generator's field, set before it is used
        iterator(ListObject<T>* o, std::size_t i, [[maybe_unused]] bool unshared = false) : o_(o), i_(i)
        {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
            unshared_ = unshared;
#endif
        }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        // The test and the read are one operation (T7): the element the test found is what *it gives.
        T operator*() const { return Slot::get(*std::launder(reinterpret_cast<const typename Slot::type*>(at_))); }
        iterator& operator++()
        {
            ++i_;
            filled_ = false;
            return *this;
        }
        SNAKEHEAD_INLINE bool operator!=(const iterator&)
        {
            if (i_ < o_->items.shown_size()) [[likely]] {
                ::new (static_cast<void*>(at_)) typename Slot::type(list(o_, detail::Adopt{}).shown_item(i_));
                return filled_ = true;
            }
            if constexpr (may_go)
                if (list(o_, detail::Adopt{}).went()) [[unlikely]]
                    return next_apart();
            // (shared, or at its end)
            if (!o_->type.may_be_shared())
                return false;
            if constexpr (notes) {
                alignas(typename Slot::type) unsigned char slot[sizeof(typename Slot::type)];
                if (list(o_, detail::Adopt{}).read_seen(seen_, static_cast<std::int64_t>(i_), slot)) [[likely]] {
                    std::memcpy(at_, slot, sizeof slot);
                    return filled_ = true;
                }
                const bool there = next_apart();
#if defined(SNAKEHEAD_LENDS_LOCKS)
                // (a loop's first step, mostly: the elements to come count at once, lock.hpp, "Open")
                const std::size_t left = o_->items.size_now() - i_;
                if (there && (detail::until_open -= static_cast<std::int32_t>(std::min<std::size_t>(left, detail::until_open_look))) < 0) [[unlikely]]
                    list(o_, detail::Adopt{}).open_sometimes();
#endif
                seen_ = list(o_, detail::Adopt{}).look_again();
                return there;
            }
            return next_apart();
        }
        // (a generator's: a collection may come between the test and *it, and the list have let go of
        // the element by then)
        void trace_fields(Tracer& t) const
        {
            if (filled_)
                trace(t, Slot::get(*std::launder(reinterpret_cast<const typename Slot::type*>(at_))));
            t.edge(o_);
        }

    private:
        // (a function apart that is given this iterator itself would keep it in memory for the whole loop)
        SNAKEHEAD_INLINE bool next_apart()
        {
            alignas(typename Slot::type) unsigned char now[sizeof(typename Slot::type)];
            filled_ = next_shared(o_, i_, now);
            if (filled_)
                std::memcpy(at_, now, sizeof now);
            return filled_;
        }
        SNAKEHEAD_NOINLINE static bool next_shared(ListObject<T>* o, std::size_t i, unsigned char* now)
        {
            if constexpr (detail::one_word<typename Slot::type>) {
                std::int64_t n;
                const Read r = list(o, detail::Adopt{}).template read_unlocked<true>(static_cast<std::int64_t>(i), n, now);
                if (r == Read::found || (r == Read::outside && !list(o, detail::Adopt{}).went())) [[likely]]
                    return r == Read::found;
            }
            LockedRead hold(o);
            if constexpr (may_go)
                if (list(o, detail::Adopt{}).went()) [[unlikely]] {
                    hold.let_go();
                    T out{};
                    if (!dyn::Went<T>::item(o, static_cast<std::int64_t>(i), out))
                        return false;
                    ::new (static_cast<void*>(now)) typename Slot::type(out);
                    return true;
                }
            if (i >= o->items.size())
                return false;
            ::new (static_cast<void*>(now)) typename Slot::type(o->items[i]);
            return true;
        }
        ListObject<T>* o_ = nullptr;
        std::size_t i_ = 0;
        bool filled_ = false;     // at_ holds an element: from the test to the step
        bool unshared_ = false;   // (asked before the loop: each_asked)
        [[no_unique_address]] std::conditional_t<notes, Seen, Empty> seen_;   // of a shared list, from its first step on
        alignas(typename Slot::type) unsigned char at_[sizeof(typename Slot::type)] = {};
#else
        T operator*() const
        {
            if constexpr (may_go)
                return list(o_, detail::Adopt{}).unchecked(static_cast<std::int64_t>(i_));
            else
                return Slot::get(o_->items[i_]);
        }
        iterator& operator++()
        {
            ++i_;
            return *this;
        }
        bool operator!=(const iterator&) const
        {
            if constexpr (may_go)
                if (i_ >= o_->items.size() && list(o_, detail::Adopt{}).went()) [[unlikely]]
                    return static_cast<std::int64_t>(i_) < dyn::Went<T>::size(o_);
            return i_ < o_->items.size();
        }
        void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        ListObject<T>* o_ = nullptr;
        std::size_t i_ = 0;
#endif
    };
    // The same loop over a list asked of before it (unshared()).
    struct Each {
        ListObject<T>* o;
        bool unshared;
        iterator begin() const { return {o, 0, unshared}; }
        iterator end() const { return {o, 0}; }
    };
    Each each_asked(bool unshared) const { return {o_, unshared}; }
    iterator begin() const { return {o_, 0}; }
    iterator end() const { return {o_, 0}; }

private:
    // f(first, n) puts the elements in another order, the list's lock held. Of a shared list it does so
    // in a copy, and each then goes to its place whole: a read without the lock may be looking at it.
    template <class F>
    void rearranged(F&& f) const { rearranged(o_->items, std::forward<F>(f)); }
    template <class F>
    void rearranged(HeapItems& v, F&& f) const
    {
        const std::size_t n = v.size();
        if constexpr (atomic_operations && detail::one_word<typename Slot::type>) {
            if (detail::shared_for_read(o_)) [[unlikely]] {
                std::vector<typename Slot::type> copy(v.begin(), v.end());
                f(copy.data(), static_cast<std::ptrdiff_t>(n));
                for (std::size_t k = 0; k < n; ++k)
                    v.write_item(v.begin() + k, copy[k]);
                return;
            }
        }
        f(v.begin(), static_cast<std::ptrdiff_t>(n));
    }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    // A shared list's length, and its element at `at` (from the end, if negative) into `out`, without the
    // lock (docs/design/threads-gc.md section 10): what was read counts if the lock's word was free
    // before and is the same after. not_now: the lock is to be taken.
    enum class Read { found, outside, not_now };
    template <bool Element>
    SNAKEHEAD_INLINE Read read_unlocked(std::int64_t at, std::int64_t& n, void* out) const
    {
        const std::atomic<detail::LockWord>* const lock = detail::lock_of(o_);
        if (lock == nullptr) [[unlikely]]
            return Read::not_now;
        const Read r = read_once<Element>(*lock, at, n, out);
        return r != Read::not_now ? r : itself().template read_again<Element>(*lock, at, n, out);
    }
    // One such read: not_now, a change was under way or came between.
    template <bool Element>
    SNAKEHEAD_INLINE Read read_once(const std::atomic<detail::LockWord>& lock, std::int64_t at, std::int64_t& n, void* out) const
    {
        // (one thread left: nobody changes it meanwhile, and the word says nothing)
        if (snakehead::gc::one_thread_left()) {
            n = static_cast<std::int64_t>(o_->items.size_now());
            if constexpr (Element) {
                const std::int64_t i = at < 0 ? at + n : at;
                if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]]
                    return Read::outside;
                ::new (out) typename Slot::type(o_->items[static_cast<std::size_t>(i)]);
            }
            return Read::found;
        }
        const detail::LockWord before = lock.load(std::memory_order_acquire);
        if (!detail::readable(before)) [[unlikely]]
            return Read::not_now;
        if constexpr (!Element) {
            n = static_cast<std::int64_t>(o_->items.size_now());
            return lock.load(std::memory_order_relaxed) == before ? Read::found : Read::not_now;
        } else {
            const auto* const data = o_->items.data_now();
            n = static_cast<std::int64_t>(o_->items.size_now());
            if (lock.load(std::memory_order_acquire) != before) [[unlikely]]   // (the two are of one moment: i is inside the block)
                return Read::not_now;
            std::int64_t i;
            if (!detail::placed(at, n, i)) [[unlikely]]
                return Read::outside;
            const typename Slot::type v = detail::load_word_after(data[i]);
            if (lock.load(std::memory_order_relaxed) != before) [[unlikely]]
                return Read::not_now;
            ::new (out) typename Slot::type(v);
            return Read::found;
        }
    }
    // The first try failed: more of them, unless this list's reads fail often (read_with_lock).
    template <bool Element>
    SNAKEHEAD_NOINLINE Read read_again(const std::atomic<detail::LockWord>& lock, std::int64_t at, std::int64_t& n, void* out) const
    {
        if (detail::read_with_lock(&lock))
            return Read::not_now;
        for (int tries = 1; tries < 12; ++tries) {
            if ((lock.load(std::memory_order_relaxed) & detail::lock_state) == detail::lock_lent)
                return Read::not_now;   // (to another thread: taking the lock takes it back)
            detail::read_failed(&lock);
            detail::read_again_after(tries);
            if (const Read r = read_once<Element>(lock, at, n, out); r != Read::not_now) {
                detail::read_went_well(&lock);
                return r;
            }
        }
        return Read::not_now;
    }
#endif
    // Before each change: a list of dynamic code that typed code has a copy of is not changed (dynamic.hpp, lend)
    // (false: its TypeError is pending)
    [[nodiscard]] SNAKEHEAD_INLINE bool changing() const
    {
        if constexpr (detail::Lendable<T>)
            if (o_->type != &ListObject<T>::gc_type) [[unlikely]]
                return dyn::check_change(o_);
        return true;
    }
    // Whether the elements are those of this one, just as they are there (the list's lock held)
    bool as_was(const list& was) const
    {
        const std::size_t n = was.o_->items.size();
        return o_->items.size() == n && (n == 0 || std::memcmp(static_cast<const void*>(&o_->items[0]), static_cast<const void*>(&was.o_->items[0]), n * sizeof(typename Slot::type)) == 0);
    }
    // A change of all of a list whose items are a typed list's: f changes a list of them, which then are the typed one's.
    // (again where another thread changed it meanwhile; f runs no code of the program's)
    template <class F>
    void went_changed([[maybe_unused]] F f) const
    {
        if constexpr (may_go)
            for (;;) {
                const list was = copy(), now = was.copy();
                f(now);
                if (raised() || dyn::Went<T>::exchange(o_, was, now) || raised())
                    return;
            }
    }
    // ... where f sorts it by code of the program's: one that is changed meanwhile is the ValueError
    template <class F>
    void went_sorted([[maybe_unused]] F f) const
    {
        if constexpr (may_go) {
            const list was = copy(), now = was.copy();
            f(now);
            if (!raised() && !dyn::Went<T>::exchange(o_, was, now) && !raised()) [[unlikely]]
                raise_kind(FaultKind::ValueError, "list modified during sort");
        }
    }
    bool put_back_items([[maybe_unused]] HeapItems& block) const
    {
        const list back = with_room(block.size());
        for (const auto& x : block)
            back.o_->items.push_back(x);
        return put_back(back);
    }
    // What changes the places of elements or takes some out, while a mark is under way: a long list may be
    // partway traced (ListObject::trace_from), its elements up to some place and none after it.
    // An element that moves down over that place would be missed, and in a shared list one that goes
    // out, which another thread may hold, as well. Those are shaded here, and nothing else is looked
    // at: a list of a million elements takes some 50 ms to trace. (A removal needs nothing under the
    // insertion barrier of a thread's own heap, whose mark ends with the roots traced again; a deletion
    // barrier there, decision 2 (a2), must revisit it.)
    //
    // Before the elements from first + by on go down by `by` places, or by up to as many.
    SNAKEHEAD_INLINE void moving_down(std::size_t first, std::size_t by) const
    {
        if constexpr (refers) {
            if (const std::size_t at = snakehead::gc::mark_goes_on_from(o_); at != snakehead::gc::trace_done) [[unlikely]]
                shade_moving(at, first, by);
#if defined(SNAKEHEAD_THREADS)
            if (snakehead::gc::shared_mark_under_way()) [[unlikely]]
                if (const std::size_t at = snakehead::gc::shared_mark_reached(o_); at != snakehead::gc::trace_done)
                    shade_moving(at, first, by);
#endif
        }
    }
    SNAKEHEAD_NOINLINE void shade_moving(std::size_t at, std::size_t first, std::size_t by) const
    {
        const std::size_t n = o_->items.size();
        if (at <= first || at >= n)
            return;
        for (const std::size_t end = n - at > by ? at + by : n; at < end; ++at) {
            (void)detail::only_shaded(Slot::get(o_->items[at]));
            detail::dropping(Slot::get(o_->items[at]));
        }
    }
    // The element at i goes out, those after it down over it.
    SNAKEHEAD_INLINE void take_out(std::size_t i) const
    {
        leaves(Slot::get(o_->items[i]));
        detail::dropping(Slot::get(o_->items[i]));
        moving_down(i, 1);
        o_->items.erase(o_->items.begin() + static_cast<std::ptrdiff_t>(i));
    }
    // How many of the n elements from lo on, which are to go out, the shared mark under way has not shaded yet.
    std::size_t going([[maybe_unused]] std::size_t lo, [[maybe_unused]] std::size_t n) const
    {
#if defined(SNAKEHEAD_THREADS)
        if constexpr (refers)
            if (snakehead::gc::shared_mark_under_way()) [[unlikely]] {
                const std::size_t at = snakehead::gc::shared_mark_reached(o_);
                return at >= lo + n ? 0 : at > lo ? lo + n - at : n;
            }
#endif
        return 0;
    }
    // They go out: few are shaded, and many go into a list made for them, which the cycle traces in pieces.
#if defined(SNAKEHEAD_GC_STRESS)
    static constexpr std::size_t at_once = 2;
#else
    static constexpr std::size_t at_once = 1024;
#endif
    void dropping_all(std::size_t lo, std::size_t n) const
    {
        leave_all(lo, n);
        const std::size_t left = going(lo, n);
        if (left == 0) [[likely]]
            return;
        const auto* const first = o_->items.begin() + (lo + n - left);
        if (left > at_once)
            set_apart([&](HeapItems& gone) { gone.assign(first, first + left); });
        else
            for (std::size_t k = 0; k < left; ++k)
                detail::dropping(Slot::get(first[k]));
    }
    template <class F>
    static void set_apart([[maybe_unused]] F&& fill)
    {
#if defined(SNAKEHEAD_THREADS)
        // (the collector's own list, made while it marks: no collection comes of it, so the statement it is made in, `xs.clear()`, needs
        // no roots for it and is still one of which nothing is said to allocate: shadow::said_quiet)
#if defined(SNAKEHEAD_GC_STRESS)
        const auto counted = snakehead::gc::detail::allocations;
#endif
        const list gone;
        fill(gone.o_->items);
        snakehead::gc::publish_whole(gone.o_->items.block());
        snakehead::gc::publish_whole(gone.o_);
#if defined(SNAKEHEAD_GC_STRESS)
        snakehead::gc::detail::allocations = counted;
#endif
#endif
    }
    static constexpr bool refers = !std::is_arithmetic_v<T> && !std::is_enum_v<T> && !std::is_empty_v<T>;
    // Another list's elements coming into this one: each shaded while a mark is under way
    // (shading the other list alone misses them if it loses them before it is traced).
    static void shaded_items(const list& other)
    {
        if (snakehead::gc::marking()) [[unlikely]] {
            Tracer t;
            for (const auto& x : other.o_->items)
                trace(t, Slot::get(x));
        }
    }

    std::int64_t find(const T& value) const
    {
        LockedRead hold(o_);
        if (went()) [[unlikely]]
            return hold.let_go(), copy().find(value);
        return find_held(value);
    }
    std::int64_t find_held(const T& value) const
    {
        if constexpr (std::is_floating_point_v<T>)
            if (value != value) [[unlikely]] {   // (a nan: asked for once, not at each item)
                for (std::size_t i = 0; i < o_->items.size(); ++i)
                    if (detail::same_float(Slot::get(o_->items[i]), value))
                        return static_cast<std::int64_t>(i);
                return -1;
            }
        for (std::size_t i = 0; i < o_->items.size(); ++i)
            if (plain_same(Slot::get(o_->items[i]), value))
                return static_cast<std::int64_t>(i);
        return -1;
    }
    // (value is no nan, but may be a tuple with one)
    static SNAKEHEAD_INLINE bool plain_same(const T& a, const T& value)
    {
        if constexpr (std::is_floating_point_v<T>)
            return a == value;
        else
            return detail::same_item(a, value);
    }
    // the place index names, or -1 (the list's lock held)
    SNAKEHEAD_INLINE std::int64_t position(std::int64_t i) const
    {
        const auto n = static_cast<std::int64_t>(o_->items.size());
        if (i < 0)
            i += n;
        return static_cast<std::uint64_t>(i) < static_cast<std::uint64_t>(n) ? i : -1;
    }

public:
    void trace_fields(Tracer& t) const { t.edge(o_); }

    // Whether its items are a typed list's by now (dyn::Went)
    SNAKEHEAD_INLINE bool went() const noexcept
    {
        if constexpr (!may_go)
            return false;
        else
            return o_->items.gone();
    }
    // This object is the typed list of the items `typed`, which nobody else has, from now on, and `to` what an Any has for it: where the elements
    // are still as they `were`, and it is no typed list yet
    template <class U>
    bool go(const list& were, const Object* to, const list<U>& typed) const
        requires(may_go)
    {
        (void)stored(o_, const_cast<Object*>(to));
        const LockedWrite hold(o_);
        if (o_->type != &ListObject<T>::gc_type || !as_was(were))
            return false;
        dyn::Went<T>::take_left(to, o_->items.left());
        snakehead::gc::before_move(o_);
        to_typed(o_, const_cast<Object*>(to), typed.object());
        snakehead::gc::replace_type(o_->type, dyn::Went<T>::template as<U>());
        return true;
    }
    // ... for the items of a list that is another object (went_type): a typed one that is no list of dynamic code's, or one of the VM's
    bool stand_for(const list& were, const Object* to) const
        requires(may_go)
    {
        (void)stored(o_, const_cast<Object*>(to));
        const LockedWrite hold(o_);
        if (o_->type != &ListObject<T>::gc_type || !as_was(were))
            return false;
        dyn::Went<T>::take_left(to, o_->items.left());
        snakehead::gc::before_move(o_);
        o_->items.go(const_cast<Object*>(to));
        snakehead::gc::replace_type(o_->type, dyn::Went<T>::type());
        return true;
    }
    // ... and a list of Anys again, with the elements of `now`, which nobody else has; `left`: what kinds went out of it, or did before it was taken
    void come_back(const list& now, const dyn::Kinds* left) const
        requires(may_go)
    {
        const LockedWrite hold(o_);
        snakehead::gc::before_move(o_);
        to_anys(o_, now.o_);
        o_->items.set_left(left);
        snakehead::gc::replace_type(o_->type, &ListObject<T>::gc_type);
    }
    // Its heap object, and a list of one: how snakehead::Any holds a list[Any].
    ListObject<T>* object() const { return o_; }
    // (what a function apart is called on: this handle's own address, given away, would keep it in memory)
    SNAKEHEAD_INLINE list itself() const { return list(o_, detail::Adopt{}); }
    static constexpr list of_object(ListObject<T>* o) { return list(o, detail::Adopt{}); }

private:
    // (apart, and with nothing moved over it: the same words are another class's before and after)
    template <class U>
    SNAKEHEAD_COLD static void to_typed(ListObject<T>* o, Object* to, ListObject<U>* from)
    {
        o->items.go(to);
        std::atomic_signal_fence(std::memory_order_seq_cst);
        static_cast<ListObject<U>*>(static_cast<Object*>(o))->items.swap(from->items);
        std::atomic_signal_fence(std::memory_order_seq_cst);
    }
    SNAKEHEAD_COLD static void to_anys(ListObject<T>* o, ListObject<T>* from)
    {
        std::atomic_signal_fence(std::memory_order_seq_cst);
        o->items.come_back();
        o->items.swap(from->items);
        std::atomic_signal_fence(std::memory_order_seq_cst);
    }
    constexpr list(ListObject<T>* o, detail::Adopt) : o_(o) {}
    ListObject<T>* o_;
};

#if defined(_MSC_VER) && !defined(__clang__)
template <class T>
list<T> operator+(const list<T>& a, const std::type_identity_t<list<T>>& b)
{
    return a.joined(b);
}
template <class T>
list<T> operator*(const list<T>& a, Int n)
{
    return a.times(n);
}
template <class T>
list<T> operator*(Int n, const list<T>& a)
{
    return a.times(n);
}
#endif

// len(xs)
template <class T>
Int len(const list<T>& xs)
{
    return xs.size();
}

// What a comprehension over xs has room for from its start (list<T>::with_room)
template <class T>
SNAKEHEAD_INLINE std::size_t room_of(const list<T>& xs)
{
    return static_cast<std::size_t>(xs.size().value());
}

// sorted(xs), sorted(xs, reverse=True): a new list
template <class T>
list<T> sorted(const list<T>& xs, bool descending = false)
{
    list<T> out = xs.copy();
    out.sort(descending);
    return out;
}

// sorted(xs, key=f, reverse=...): a copy, sorted by the keys (the copy is what is emptied
// while they are computed, not xs)
template <class T, class F>
list<T> sorted_by(const list<T>& xs, F key, bool descending = false)
{
    list<T> out = xs.copy();
    out.sort_by(key, descending);
    return out;
}

// sorted(xs) of objects ordered by a method of their class
template <class T, class F>
list<T> sorted_less(const list<T>& xs, F less, bool descending = false)
{
    list<T> out = xs.copy();
    out.sort_less(less, descending);
    return out;
}

// min(xs) (first(a, b) is a < b) and max(xs) (a > b) of such objects: a later element replaces the
// best where first(it, best); the exception of one that raises is pending
template <class T, class F>
T list_first(const list<T>& given, F first)
{
    const list<T> xs = given.stable();
    const shadow::Kept<list<T>> kept(xs);
    const Unrooted held;   // (best may be in no root while first runs: it may change the list)
    T best = xs.unchecked(0);
    for (std::int64_t i = 1; i < xs.size().value(); ++i) {
        T x = xs.unchecked(i);
        const bool replaces = first(x, best);
        if (raised()) [[unlikely]]
            return best;
        if (replaces)
            best = x;
    }
    return best;
}
template <class T, class F>
T list_min_less(const list<T>& xs, F less)
{
    if (xs.size().value() == 0) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "min() iterable argument is empty");
        return unfilled<T>();
    }
    return list_first(xs, less);
}
template <class T, class F>
T list_max_less(const list<T>& xs, F greater)
{
    if (xs.size().value() == 0) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "max() iterable argument is empty");
        return unfilled<T>();
    }
    return list_first(xs, greater);
}
template <class T, class F>
T list_min_less(const list<T>& xs, F less, std::type_identity_t<T> fallback)
{
    return xs.size().value() == 0 ? fallback : list_first(xs, less);
}
template <class T, class F>
T list_max_less(const list<T>& xs, F greater, std::type_identity_t<T> fallback)
{
    return xs.size().value() == 0 ? fallback : list_first(xs, greater);
}

// min(xs) and max(xs) as CPython's min_max walks them: the first element, replaced by a
// later one that compares less (min) or greater (max), so a float nan is the result only
// where it is first; ValueError on an empty list.
template <class T>
T list_min(const list<T>& given)
{
    const list<T> xs = given.stable();
    if (xs.size().value() == 0) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "min() iterable argument is empty");
        return unfilled<T>();
    }
    T best = xs.unchecked(0);
    for (std::int64_t i = 1; i < xs.size().value(); ++i)
        if (detail::sort_less<T>(xs.unchecked(i), best))
            best = xs.unchecked(i);
    return best;
}
template <class T>
T list_max(const list<T>& given)
{
    const list<T> xs = given.stable();
    if (xs.size().value() == 0) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "max() iterable argument is empty");
        return unfilled<T>();
    }
    T best = xs.unchecked(0);
    for (std::int64_t i = 1; i < xs.size().value(); ++i)
        if (detail::sort_less<T>(best, xs.unchecked(i)))
            best = xs.unchecked(i);
    return best;
}

// A list of ints or bools as a list of floats: what a standard module's function taking an
// Iterable[float] (math.fsum) is given a list[int] as; CPython's C code converts each element as
// it reads it.
template <class T>
list<double> list_as_floats(const list<T>& given)
{
    const list<T> xs = given.stable();
    list<double> out;
    for (std::int64_t i = 0; i < xs.size().value(); ++i) {
        if constexpr (std::is_same_v<T, bool>)
            out.append(xs.unchecked(i) ? 1.0 : 0.0);
        else
            out.append(static_cast<double>(xs.unchecked(i).value()));
    }
    return out;
}

// min(xs, key=f) and max(xs, key=f): the key of each element once, in order; a later element
// replaces the best only when its key compares less (greater). With default=, an empty list
// gives it; without, ValueError.
template <class T, class F>
T list_min_by_(const list<T>& xs, T best, F key)   // (best: its first; the key may change the list on the way)
{
    using K = std::decay_t<decltype(key(std::declval<T&>()))>;
    const Unrooted held(!detail::key_kept<F>);
    SNK_ROOT_SLOTS(ctx(), list<T>, F, T, K, T);   // (kept while the next key runs)
    shadow::root<0>(snk_roots_, xs);
    shadow::root<1>(snk_roots_, key);
    shadow::root<2>(snk_roots_, best);
    K best_key = key(best);
    if (raised()) [[unlikely]]
        return best;   // the key raised: pending, the caller tests
    shadow::root<3>(snk_roots_, best_key);
    for (std::int64_t i = 1;; ++i) {
        const std::optional<T> at = xs.at_now(i);
        if (!at)
            break;
        T x = shadow::root<4>(snk_roots_, *at);
        auto k = key(x);
        if (raised()) [[unlikely]]
            return best;
        if (detail::sort_less(k, best_key)) {
            best = shadow::root<2>(snk_roots_, x);
            best_key = shadow::root<3>(snk_roots_, k);
        }
    }
    return best;
}
template <class T, class F>
T list_max_by_(const list<T>& xs, T best, F key)   // (best: its first; the key may change the list on the way)
{
    using K = std::decay_t<decltype(key(std::declval<T&>()))>;
    const Unrooted held(!detail::key_kept<F>);
    SNK_ROOT_SLOTS(ctx(), list<T>, F, T, K, T);   // (kept while the next key runs)
    shadow::root<0>(snk_roots_, xs);
    shadow::root<1>(snk_roots_, key);
    shadow::root<2>(snk_roots_, best);
    K best_key = key(best);
    if (raised()) [[unlikely]]
        return best;   // the key raised: pending, the caller tests
    shadow::root<3>(snk_roots_, best_key);
    for (std::int64_t i = 1;; ++i) {
        const std::optional<T> at = xs.at_now(i);
        if (!at)
            break;
        T x = shadow::root<4>(snk_roots_, *at);
        auto k = key(x);
        if (raised()) [[unlikely]]
            return best;
        if (detail::sort_less(best_key, k)) {
            best = shadow::root<2>(snk_roots_, x);
            best_key = shadow::root<3>(snk_roots_, k);
        }
    }
    return best;
}
template <class T, class F>
SNAKEHEAD_INLINE T list_min_by(const list<T>& xs, F key)
{
    const std::optional<T> first = xs.at_now(0);
    if (!first) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "min() iterable argument is empty");
        return unfilled<T>();
    }
    return list_min_by_(xs, *first, key);
}
template <class T, class F>
SNAKEHEAD_INLINE T list_max_by(const list<T>& xs, F key)
{
    const std::optional<T> first = xs.at_now(0);
    if (!first) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "max() iterable argument is empty");
        return unfilled<T>();
    }
    return list_max_by_(xs, *first, key);
}
template <class T, class F>
T list_min_by(const list<T>& xs, F key, std::type_identity_t<T> fallback)
{
    const std::optional<T> first = xs.at_now(0);
    return first ? list_min_by_(xs, *first, key) : fallback;
}
template <class T, class F>
T list_max_by(const list<T>& xs, F key, std::type_identity_t<T> fallback)
{
    const std::optional<T> first = xs.at_now(0);
    return first ? list_max_by_(xs, *first, key) : fallback;
}
template <class T>
T list_min_or(const list<T>& given, std::type_identity_t<T> fallback)
{
    const list<T> xs = given.stable();
    return xs.size().value() == 0 ? fallback : list_min(xs);
}
template <class T>
T list_max_or(const list<T>& given, std::type_identity_t<T> fallback)
{
    const list<T> xs = given.stable();
    return xs.size().value() == 0 ? fallback : list_max(xs);
}

namespace detail {
template <class T, class U>
using same_as_first = T;   // (each of the others is converted to the first one's type)
}
// min(a, b, c, key=f) and max(...): each key once, in order. The key may return a tuple
// holding a float (builtins.ml, key_comparable), compared by value (row 8).
template <class F, class T, class... Ts>
T min_by(F key, T first, Ts... rest)
{
    using K = std::decay_t<decltype(key(first))>;
    const Unrooted held(!detail::key_kept<F>);
    SNK_ROOT_SLOTS(ctx(), F, std::tuple<T, detail::same_as_first<T, Ts>...>, K);   // (kept while the next key runs)
    shadow::root<0>(snk_roots_, key);
    shadow::root<1>(snk_roots_, std::tuple<T, detail::same_as_first<T, Ts>...>(first, rest...));
    T best = first;
    K best_key = key(best);
    if (raised()) [[unlikely]]
        return best;   // the key raised: pending, the caller tests
    shadow::root<2>(snk_roots_, best_key);
    ([&](T x) {
        if (raised()) [[unlikely]]
            return;    // an earlier key raised: no more calls
        auto k = key(x);
        if (raised()) [[unlikely]]
            return;
        if (detail::sort_less(k, best_key)) {
            best = x;
            best_key = shadow::root<2>(snk_roots_, k);
        }
    }(rest), ...);
    return best;
}
template <class F, class T, class... Ts>
T max_by(F key, T first, Ts... rest)
{
    using K = std::decay_t<decltype(key(first))>;
    const Unrooted held(!detail::key_kept<F>);
    SNK_ROOT_SLOTS(ctx(), F, std::tuple<T, detail::same_as_first<T, Ts>...>, K);   // (kept while the next key runs)
    shadow::root<0>(snk_roots_, key);
    shadow::root<1>(snk_roots_, std::tuple<T, detail::same_as_first<T, Ts>...>(first, rest...));
    T best = first;
    K best_key = key(best);
    if (raised()) [[unlikely]]
        return best;   // the key raised: pending, the caller tests
    shadow::root<2>(snk_roots_, best_key);
    ([&](T x) {
        if (raised()) [[unlikely]]
            return;    // an earlier key raised: no more calls
        auto k = key(x);
        if (raised()) [[unlikely]]
            return;
        if (detail::sort_less(best_key, k)) {
            best = x;
            best_key = shadow::root<2>(snk_roots_, k);
        }
    }(rest), ...);
    return best;
}

// min(a, b) and max(a, b): b replaces a only when it compares less (greater), as CPython
// walks its arguments (so a float nan is kept where it is first and passed over after);
// min(a, b, c) is min_of(min_of(a, b), c). Only ints, floats and strs come here (check.ml,
// builtin_min_max), so no tuple check.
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

// sum(xs) and sum(xs, start) of ints: wraps modulo 2**64, as + does
inline Int list_sum(const list<Int>& given, Int start = 0)
{
    const list<Int> xs = given.stable();
    Int total = start;
    for (const Int& x : xs)
        total = total + x;
    return total;
}

// f(a, *xs): a list or tuple spread out into *args (tuple_of::of)
template <class S>
struct Spread {
    const S& items;
};
template <class S>
Spread<S> spread(const S& items)
{
    return {items};
}

// list::item_part, as a function: K is an argument of its own where the list's type is a template's
template <std::size_t K, class T, class I, class P>
[[nodiscard]] SNAKEHEAD_INLINE bool item_part(const list<T>& xs, I index, P& out)
{
    return xs.template item_part<K>(index, out);
}

// tuple[T, ...]: what *args collects (SPEC.md 3.4). A list that no code changes (the
// checker allows only reading it: an index, `in`, len(), a loop...), printed as CPython
// prints a tuple; a slice of it is one too.
template <class T>
class tuple_of : public list<T> {
public:
    tuple_of() = default;
    tuple_of(std::initializer_list<T> items) : list<T>(items) {}
    explicit constexpr tuple_of(const list<T>& items) : list<T>(items) {}   // takes that list's object

    // the items in order, each spread one (snakehead::spread) by its elements
    template <class... Parts>
    static tuple_of of(const Parts&... parts)
    {
        tuple_of t;
        (t.add(parts), ...);
        return t;
    }

    // ... of one list or tuple alone: its items at once
    static tuple_of of(const Spread<list<T>>& s) { return tuple_of(s.items.copy()); }
    static tuple_of of(const Spread<tuple_of>& s) { return s.items; }

    // args[i]: with CPython's message for a tuple
    // (a tuple never changes: read with no lock)
    Int size() const { return Int::of_size(this->object()->items.size()); }
    SNAKEHEAD_INLINE T operator[](Int index) const
    {
        T out = unfilled<T>();
        (void)item(index, out);
        return out;
    }
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, T& out) const   // (as list's)
    {
        const std::int64_t n = this->size().value();
        std::int64_t i;
        if (!detail::index_fits(index, i)) [[unlikely]]
            return false;
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]] {
            raise_kind(FaultKind::IndexError, "tuple index out of range");
            return false;
        }
        out = this->unchecked(i);
        return true;
    }

    // t + u and t * n: a new tuple (list's + and *, kept a tuple_of)
    friend tuple_of operator+(const tuple_of& a, const tuple_of& b)
    {
        return tuple_of(static_cast<const list<T>&>(a) + static_cast<const list<T>&>(b));
    }
    friend SNAKEHEAD_INLINE tuple_of operator*(const tuple_of& a, Int n) { return tuple_of(static_cast<const list<T>&>(a) * n); }
    friend tuple_of operator*(Int n, const tuple_of& a) { return a * n; }

    tuple_of slice(Int start, Int stop) const { return tuple_of(list<T>::slice(start, stop)); }
    SNAKEHEAD_INLINE tuple_of slice(Bound start, Bound stop, Int step) const { return tuple_of(list<T>::slice(start, stop, step)); }

private:
    void add(const T& x) const { this->append(x); }
    template <class S>
    void add(const Spread<S>& s) const
    {
        if constexpr (requires { s.items.stable(); }) {   // (as it is at one moment, T7)
            const auto items = s.items.stable();
            if (this->object()->items.size() == 0)
                this->object()->items.reserve(items.object()->items.size());
            for (const auto& x : items)
                this->append(x);
        } else {
            for (const auto& x : s.items)
                this->append(x);
        }
    }
    template <class... Ts>
    void add(const Spread<std::tuple<Ts...>>& s) const
    {
        std::apply([this](const auto&... xs) { (this->append(xs), ...); }, s.items);
    }
    template <class A, class B>
    void add(const Spread<std::pair<A, B>>& s) const
    {
        this->append(s.items.first);
        this->append(s.items.second);
    }
};

// tuple(xs) of a list: a new tuple holding the items as they are then, as CPython's tuple()
// copies them (a later change to the list does not reach it).
template <class T>
SNAKEHEAD_INLINE tuple_of<T> to_tuple(const list<T>& xs)
{
    return tuple_of<T>::of(spread(xs));
}

// sum(xs, start) of floats with a float start, as CPython 3.12 and later add them: Neumaier's
// compensated sum from the start over every element, the compensation added at the end when it
// is not zero and finite (the compiler rejects sum() of floats without a float start, SPEC.md 4.3
// row 6)
double list_fsum(const list<double>& xs, double start);

// len(o) of an object: what its __len__ gave, which CPython refuses below 0 and past 64 bits.
SNAKEHEAD_INLINE Int len_result(Int n)
{
    std::int64_t fits;
    if (n < Int(0)) [[unlikely]]
        raise_kind(FaultKind::ValueError, "__len__() should return >= 0");
    else
        (void)detail::count_fits(n, fits);
    return n;
}

// t[i] of a tuple whose items are of one type, i known only when the program runs: negative
// indexes count from the end; an IndexError past either end, left pending.
template <class Tuple>
SNAKEHEAD_INLINE auto tuple_index(const Tuple& t, Int index)
{
    constexpr std::int64_t n = static_cast<std::int64_t>(std::tuple_size_v<Tuple>);
    std::int64_t i = 0;
    const bool fits = detail::index_fits(index, i);
    if (i < 0)
        i += n;
    if (!fits || i < 0 || i >= n) [[unlikely]] {
        if (fits)
            raise_kind(FaultKind::IndexError, "tuple index out of range");
        i = 0;   // (an item, which nothing reads)
    }
    return std::apply([i](const auto&... items) {
        using T = std::common_type_t<std::decay_t<decltype(items)>...>;
        const T* all[] = {&items...};
        return *all[i];
    }, t);
}

}  // namespace snakehead
