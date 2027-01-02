// SPDX-License-Identifier: MIT
// A host function's std::span<const X> parameter, an *args or a `T | list[T]` (docs/hosts.md): the
// items a call writes out as an array in the caller's frame, `host_array<X, N>{{a, b}}.span()`; or
// those of a list, `host_items<X>(xs).span()`: the list's own storage where it holds X as the host
// takes it (a double, a fixed-width number, an object), otherwise converted into a buffer (a str as its
// view, an int as host_int converts it), in the frame up to 16 of them. A temporary of the call either
// way, so the span lives as long as the call. Nothing is made on the script heap. A list that another
// thread may change (T7) is never seen in place: its items are taken under its lock.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <new>
#include <span>
#include <string_view>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#endif

#include "core.hpp"
#include "int.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

template <class X, std::size_t N>
struct host_array {
    X items[N];
    inline std::span<const X> span() const { return std::span<const X>(items, N); }
};
template <class X>
inline std::span<const X> host_none()
{
    return {};
}
struct HostParts {};   // several parts: values, and lists spread

template <class X>
class host_items {
public:
    template <class T>
    explicit host_items(const list<T>& xs) { all(xs); }
    template <class A, class B>
    explicit host_items(const std::variant<A, B>& v)
    {
        std::visit([this](const auto& x) {
            if constexpr (requires { x.slots(); })
                all(x);
            else
                add(x);
        }, v);
    }
    template <class... Parts>
    explicit host_items(HostParts, const Parts&... parts)
    {
        reserve((std::size_t{0} + ... + count(parts)));
        (add(parts), ...);
    }
    ~host_items() { std::free(own_); }
    host_items(const host_items&) = delete;
    host_items& operator=(const host_items&) = delete;
    std::span<const X> span() const { return std::span<const X>(data_, n_); }

private:
    static constexpr std::size_t inline_items = 16;
    static_assert(std::is_trivially_copyable_v<X> && std::is_trivially_destructible_v<X>);

    template <class T>
    static std::size_t count(const T&) { return 1; }
    template <class S>
    static std::size_t count(const Spread<S>& s)
    {
        if constexpr (requires { s.items.slots(); })
            return static_cast<std::size_t>(s.items.size().value());
        else
            return std::tuple_size_v<S>;
    }

    void reserve(std::size_t n)
    {
        if (n > room_) {
            X* const more = static_cast<X*>(std::realloc(own_, n * sizeof(X)));
            if (more == nullptr)
                fatal(Fatal::memory, "out of memory for the arguments of a host call");
            if (own_ == nullptr && n_ != 0)
                std::memcpy(static_cast<void*>(more), small_, n_ * sizeof(X));
            data_ = own_ = more;
            room_ = n;
        }
    }
    X* buffer() { return own_ != nullptr ? own_ : reinterpret_cast<X*>(small_); }
    static X value(const str& s) requires std::is_same_v<X, std::string_view> { return s.view(); }
    static X value(Int v) requires std::is_same_v<X, std::int64_t> { return host_int(v); }
    template <class T>
        requires(std::is_convertible_v<T, X> && !std::is_same_v<T, Int> && !std::is_same_v<T, str>)
    static X value(T v) { return v; }
    template <class T>
        requires(!requires(const T& v) { v.slots(); })   // (a tuple_of too is a list)
    void add(const T& v)
    {
        if constexpr (atomic_operations)   // (a shared list may have grown since its items were counted)
            if (n_ == room_) [[unlikely]]
                reserve(2 * room_);
        ::new (static_cast<void*>(buffer() + n_++)) X(value(v));
    }
    template <class T>
    void add(const list<T>& xs)
    {
        if constexpr (atomic_operations)
            if (detail::shared_now(xs.object())) [[unlikely]] {
                xs.each_locked([this](const T& x) { add(x); });
                return;
            }
        for (std::int64_t i = 0, n = xs.size().value(); i < n; i++)
            add(xs.unchecked(i));
    }
    template <class S>
    void add(const Spread<S>& s)
    {
        if constexpr (requires { s.items.slots(); })
            add(s.items);
        else
            std::apply([this](const auto&... x) { (add(x), ...); }, s.items);
    }
    template <class T>
    void all(const list<T>& xs)
    {
        if constexpr (std::is_same_v<T, X> && !std::is_same_v<X, bool>) {
            if constexpr (atomic_operations)
                if (detail::shared_now(xs.object())) [[unlikely]]
                    return add(xs);
            if (xs.went()) [[unlikely]]   // (its items are a typed list's: no block of Anys)
                return add(xs);
            data_ = xs.slots();
            n_ = static_cast<std::size_t>(xs.size().value());
        } else {
            reserve(static_cast<std::size_t>(xs.size().value()));
            add(xs);
        }
    }

    alignas(X) unsigned char small_[inline_items * sizeof(X)];
    X* own_ = nullptr;
    std::size_t room_ = inline_items;
    const X* data_ = reinterpret_cast<const X*>(small_);
    std::size_t n_ = 0;
};

}  // namespace snakehead
