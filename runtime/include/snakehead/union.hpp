// SPDX-License-Identifier: MIT
// A union's value (int | str | None, A | B): which member it holds, and the member's bytes. What std::variant gives,
// for members whose copy is a copy of their bytes, as every value of generated code is: one class with nothing below it,
// so that a union costs the compiler one instantiation, where std::variant costs some twenty.
#pragma once
#include <cstddef>
#include <cstdint>
#include <new>
#include <type_traits>
#include <utility>
#include <variant>   // (std::monostate: a union's None)

// (0: every union has its member's index beside it, to compare the two)
#ifndef SNAKEHEAD_UNION_WORD
#define SNAKEHEAD_UNION_WORD 1
#endif
#ifndef SNAKEHEAD_EXPORT
#define SNAKEHEAD_EXPORT
#endif

SNAKEHEAD_EXPORT namespace snakehead {
namespace detail {
template <class T, class... Ts>
consteval std::size_t union_index()
{
    std::size_t at = 0, found = sizeof...(Ts);
    ((std::is_same_v<T, Ts> && found == sizeof...(Ts) ? void(found = at++) : void(at++)), ...);
    return found;
}
consteval std::size_t union_max(std::size_t a) { return a; }
template <class... N>
consteval std::size_t union_max(std::size_t a, std::size_t b, N... rest) { return union_max(a > b ? a : b, rest...); }

// The member that a value of another type is converted to: the one overload that takes it, with no narrowing.
template <std::size_t I, class T>
struct UnionTakes {
    template <class X>
        requires requires(X&& x, void (&f)(T (&&)[1])) { f({static_cast<X&&>(x)}); }
    static std::integral_constant<std::size_t, I> take(T, X&&);
};
template <class S, class... Ts>
struct UnionTaking;
template <std::size_t... I, class... Ts>
struct UnionTaking<std::index_sequence<I...>, Ts...> : UnionTakes<I, Ts>... {
    using UnionTakes<I, Ts>::take...;
};
// Whether every member is an object's address or says nothing but which it is (None, a value class of no fields), and there
// are no more than an address has bits free (objects are 8-aligned): the union is then that address with the member's
// index in its low three bits.
template <class T>
inline constexpr bool union_address = std::is_empty_v<T> && std::is_trivially_copyable_v<T>;
template <class T>
inline constexpr bool union_address<T*> = std::is_class_v<T>;
template <class... Ts>
inline constexpr bool union_in_word = SNAKEHEAD_UNION_WORD && sizeof(void*) == 8 && sizeof...(Ts) <= 8 && (union_address<Ts> && ...);

// What get_if gives of a member that is not kept as itself: *p is its value
template <class T>
struct UnionHeld {
    T value;
    bool holds;
    SNAKEHEAD_INLINE T operator*() const noexcept { return value; }
    SNAKEHEAD_INLINE explicit operator bool() const noexcept { return holds; }
};
}  // namespace detail

template <class... Ts>
class Union;

template <class... Ts>
    requires detail::union_in_word<Ts...>
class Union<Ts...> {
public:
    template <std::size_t I>
    using member = __type_pack_element<I, Ts...>;

    SNAKEHEAD_INLINE Union() noexcept : word_(0) {}
    // (an object of a subclass is given as the member's class: its address there)
    template <std::size_t I, class... A>
    SNAKEHEAD_INLINE explicit Union(std::in_place_index_t<I>, const A&... x) noexcept : word_(word_of(member<I>(x...)) | I)
    {
    }
    template <class T>
        requires((std::is_same_v<T, Ts> || ...))
    SNAKEHEAD_INLINE explicit Union(std::in_place_type_t<T>, const T& x = {}) noexcept : word_(word_of(x) | detail::union_index<T, Ts...>()) {}
    template <class X, class T = std::remove_cvref_t<X>>
        requires((std::is_same_v<T, Ts> || ...))
    SNAKEHEAD_INLINE Union(X&& x) noexcept : word_(word_of(x) | detail::union_index<T, Ts...>())
    {
    }
    template <class X, class T = std::remove_cvref_t<X>, class At = decltype(detail::UnionTaking<std::index_sequence_for<Ts...>, Ts...>::take(std::declval<X>(), std::declval<X>()))>
        requires(!(std::is_same_v<T, Ts> || ...) && !std::is_same_v<T, Union>)
    SNAKEHEAD_INLINE Union(X&& x) : Union(std::in_place_index<At::value>, static_cast<X&&>(x))
    {
    }
    template <std::size_t I, class... A>
    SNAKEHEAD_INLINE void emplace(const A&... x) noexcept
    {
        word_ = word_of(member<I>(x...)) | I;
    }

    SNAKEHEAD_INLINE std::size_t index() const noexcept { return word_ & 7; }
    template <std::size_t I>
    SNAKEHEAD_INLINE member<I> at() const noexcept
    {
        if constexpr (std::is_pointer_v<member<I>>)
            return reinterpret_cast<member<I>>(static_cast<std::uintptr_t>(word_ - I));   // (a constant that a field's offset takes in)
        else
            return {};
    }
    // (a None's word has no address, and neither has a null member's: nothing to mark. The collector is given the address
    // of the Object part, which stands after the vtable in a class that has one.)
    template <class Object, class Tracer>
    SNAKEHEAD_INLINE void trace_word(Tracer& t) const
    {
#if defined(SNAKEHEAD_THREADS)
        // (another thread may be storing into the field: it is read once)
        std::uint64_t word = __atomic_load_n(&word_, __ATOMIC_ACQUIRE);
#else
        auto& word = const_cast<std::uint64_t&>(word_);
#endif
        if (word > 7)
            t.tagged_edge_at(word, (word & 7) - after_vtable<Object>(word & 7, std::index_sequence_for<Ts...>{}));
    }
    friend bool operator==(const Union& a, const Union& b) noexcept { return a.word_ == b.word_; }

private:
    template <class Object, std::size_t... I>
    SNAKEHEAD_INLINE static std::uint64_t after_vtable(std::uint64_t at, std::index_sequence<I...>) noexcept
    {
        std::uint64_t offset = 0;
        ((at == I ? void(offset = object_offset<Object, Ts>()) : void()), ...);
        return offset;
    }
    template <class Object, class T>
    SNAKEHEAD_INLINE static std::uint64_t object_offset() noexcept
    {
        if constexpr (std::is_pointer_v<T>) {
            if constexpr (std::is_polymorphic_v<std::remove_pointer_t<T>>)
                return reinterpret_cast<std::uintptr_t>(static_cast<const Object*>(reinterpret_cast<T>(std::uintptr_t{64}))) - 64;
        }
        return 0;
    }
    template <class T>
    SNAKEHEAD_INLINE static std::uintptr_t word_of(T* x) noexcept { return reinterpret_cast<std::uintptr_t>(x); }
    template <class T>
    SNAKEHEAD_INLINE static std::uintptr_t word_of(const T&) noexcept { return 0; }
    std::uint64_t word_;
};

template <class... Ts>
class Union {
    static constexpr std::size_t size = detail::union_max(sizeof(Ts)...), align = detail::union_max(alignof(Ts)...);
    static_assert((std::is_trivially_copy_constructible_v<Ts> && ...) && (std::is_trivially_destructible_v<Ts> && ...), "a union's members are copied as bytes");
    static_assert(sizeof...(Ts) < 256);

public:
    template <std::size_t I>
    using member = __type_pack_element<I, Ts...>;

    SNAKEHEAD_INLINE Union() noexcept : at_(0) { ::new (static_cast<void*>(held_)) member<0>(); }
    template <std::size_t I, class... A>
    SNAKEHEAD_INLINE explicit Union(std::in_place_index_t<I>, A&&... a) : at_(I)
    {
        ::new (static_cast<void*>(held_)) member<I>(static_cast<A&&>(a)...);
    }
    template <class T, class... A>
        requires((std::is_same_v<T, Ts> || ...))
    SNAKEHEAD_INLINE explicit Union(std::in_place_type_t<T>, A&&... a) : at_(detail::union_index<T, Ts...>())
    {
        ::new (static_cast<void*>(held_)) T(static_cast<A&&>(a)...);
    }
    template <class X, class T = std::remove_cvref_t<X>>
        requires((std::is_same_v<T, Ts> || ...))
    SNAKEHEAD_INLINE Union(X&& x) : at_(detail::union_index<T, Ts...>())
    {
        ::new (static_cast<void*>(held_)) T(static_cast<X&&>(x));
    }
    template <class X, class T = std::remove_cvref_t<X>, class At = decltype(detail::UnionTaking<std::index_sequence_for<Ts...>, Ts...>::take(std::declval<X>(), std::declval<X>()))>
        requires(!(std::is_same_v<T, Ts> || ...) && !std::is_same_v<T, Union>)
    SNAKEHEAD_INLINE Union(X&& x) : at_(At::value)
    {
        ::new (static_cast<void*>(held_)) member<At::value>(static_cast<X&&>(x));
    }
    template <std::size_t I, class... A>
    SNAKEHEAD_INLINE member<I>& emplace(A&&... a)
    {
        at_ = I;
        return *::new (static_cast<void*>(held_)) member<I>(static_cast<A&&>(a)...);
    }

    SNAKEHEAD_INLINE std::size_t index() const noexcept { return at_; }
    // The member I, which the union holds
    template <std::size_t I>
    SNAKEHEAD_INLINE member<I>& at() noexcept { return *std::launder(reinterpret_cast<member<I>*>(held_)); }
    template <std::size_t I>
    SNAKEHEAD_INLINE const member<I>& at() const noexcept { return *std::launder(reinterpret_cast<const member<I>*>(held_)); }

    friend bool operator==(const Union& a, const Union& b)
    {
        return a.at_ == b.at_ && same(a, b, std::index_sequence_for<Ts...>{});
    }

private:
    template <std::size_t... I>
    static bool same(const Union& a, const Union& b, std::index_sequence<I...>)
    {
        bool is = false;
        ((a.at_ == I ? void(is = a.template at<I>() == b.template at<I>()) : void()), ...);
        return is;
    }
    alignas(align) unsigned char held_[size];
    std::uint8_t at_;
};

template <class T>
inline constexpr std::size_t union_size_v = 0;
template <class... Ts>
inline constexpr std::size_t union_size_v<Union<Ts...>> = sizeof...(Ts);
template <class T>
inline constexpr std::size_t union_size_v<const T> = union_size_v<T>;
template <std::size_t I, class U>
using union_member_t = typename U::template member<I>;

template <std::size_t I, class... Ts>
SNAKEHEAD_INLINE auto get_if(const Union<Ts...>* u) noexcept
{
    if constexpr (detail::union_in_word<Ts...>)
        return detail::UnionHeld<__type_pack_element<I, Ts...>>{u->template at<I>(), u->index() == I};
    else
        return u->index() == I ? &u->template at<I>() : nullptr;
}
template <std::size_t I, class... Ts>
    requires(!detail::union_in_word<Ts...>)
SNAKEHEAD_INLINE __type_pack_element<I, Ts...>* get_if(Union<Ts...>* u) noexcept
{
    return u->index() == I ? &u->template at<I>() : nullptr;
}
template <class T, class... Ts>
    requires((std::is_same_v<T, Ts> || ...))
SNAKEHEAD_INLINE auto get_if(const Union<Ts...>* u) noexcept { return snakehead::get_if<detail::union_index<T, Ts...>()>(u); }
template <class T, class... Ts>
SNAKEHEAD_INLINE bool holds_alternative(const Union<Ts...>& u) noexcept { return u.index() == detail::union_index<T, Ts...>(); }

// f(the member held), by one switch
template <std::size_t From = 0, class F, class... Ts>
SNAKEHEAD_INLINE decltype(auto) visit(F&& f, const Union<Ts...>& u)
{
    constexpr std::size_t n = sizeof...(Ts);
#define SNAKEHEAD_UNION_CASE(K) \
    case From + K: \
        if constexpr (From + K < n) \
            return f(u.template at<From + K>()); \
        else \
            __builtin_unreachable();
    switch (u.index()) {
        SNAKEHEAD_UNION_CASE(0)
        SNAKEHEAD_UNION_CASE(1)
        SNAKEHEAD_UNION_CASE(2)
        SNAKEHEAD_UNION_CASE(3)
        SNAKEHEAD_UNION_CASE(4)
        SNAKEHEAD_UNION_CASE(5)
        SNAKEHEAD_UNION_CASE(6)
        SNAKEHEAD_UNION_CASE(7)
    default:
        if constexpr (From + 8 < n)
            return snakehead::visit<From + 8>(static_cast<F&&>(f), u);
        else
            __builtin_unreachable();
    }
#undef SNAKEHEAD_UNION_CASE
}
template <class F, class... As, class... Bs>
SNAKEHEAD_INLINE decltype(auto) visit(F&& f, const Union<As...>& a, const Union<Bs...>& b)
{
    return snakehead::visit([&](const auto& x) -> decltype(auto) { return snakehead::visit([&](const auto& y) -> decltype(auto) { return f(x, y); }, b); }, a);
}
}  // namespace snakehead
