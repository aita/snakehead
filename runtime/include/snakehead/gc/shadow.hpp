// SPDX-License-Identifier: MIT
// A shadow stack, for measuring its cost only (docs/memory.md, "A shadow stack, measured"):
// generated code built with SNAKEHEAD_SHADOW_STACK set in the compiler's environment declares
// a frame of root slots in each function that needs one and stores each reference local into
// its slot when the local is set. Nothing reads the slots yet: no collector runs while compiled
// frames are live (SPEC.md 5.3 T5), so this costs what a shadow stack would and finds nothing.
// Objects do not move, so a slot is only written, never read back.
#pragma once

#include <cstdint>
#include <cstring>
#include <type_traits>
#include <utility>

namespace snakehead::shadow {

struct Frame {
    Frame* prev;
    std::uint32_t n;
};

constinit inline thread_local Frame* top = nullptr;

template <unsigned N>
struct Roots {
    Frame head;
    void* slots[N] = {};
    Roots() : head{top, N} { top = &head; }
    ~Roots() { top = head.prev; }
    Roots(const Roots&) = delete;
    Roots& operator=(const Roots&) = delete;
};

// Whether a value of T can refer to a heap object, as far as the measurement goes: what the
// collector traces, but numbers.
template <class T>
concept rooted = !std::is_arithmetic_v<T> && !std::is_enum_v<T> && !std::is_same_v<T, Int> &&
                 requires(Tracer& t, const T& v) { trace(t, v); };

// The slot's store: one word (a reference, or the first word of a wider value).
template <unsigned N, class T>
[[gnu::always_inline]] inline T&& root(Roots<N>& f, unsigned k, T&& v) noexcept
{
    using V = std::remove_cvref_t<T>;
    if constexpr (rooted<V> && std::is_trivially_copyable_v<V>) {
        std::memcpy(&f.slots[k], &v, sizeof(V) < sizeof(void*) ? sizeof(V) : sizeof(void*));
    } else if constexpr (rooted<V>) {
        std::memcpy(&f.slots[k], static_cast<const void*>(&v), sizeof(void*));
    }
    return std::forward<T>(v);
}

}  // namespace snakehead::shadow
