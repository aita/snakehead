// SPDX-License-Identifier: MIT
// A shadow stack, for measuring its cost only (docs/memory.md, "A shadow stack, measured"):
// generated code built with SNAKEHEAD_SHADOW_STACK set in the compiler's environment declares
// a frame of root slots in each function that needs one and stores each reference local into
// its slot when the local is set. Nothing reads the slots yet: no collector runs while compiled
// frames are live (SPEC.md 5.3 T5), so this costs what a shadow stack would and finds nothing.
// Objects do not move, so a slot is only written, never read back.
#pragma once

// Included at the end of core.hpp, which has included what it uses (<cstdint>, <cstring>,
// <type_traits>, <utility>).

SNAKEHEAD_EXPORT namespace snakehead::shadow {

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

// The same, its list's head in the thread's runtime context (Context::shadow_frames), which a
// function that counts its depth already holds (snakehead::activation): SNK_ROOTS(N, context).
// The frame's link is kept in a local of its own as well, whose address does not escape, so
// that unlinking is one store and reads nothing back.
// A fault's or a fatal error's jump runs no destructor of the frames it leaves: the record it
// lands on (Recovery::shadow_frames) puts the head back, as it puts back the depth.
template <unsigned N>
struct CRoots {
    Frame head;
    void* slots[N] = {};
    explicit CRoots(Context& c) : head{static_cast<Frame*>(c.shadow_frames), N} { c.shadow_frames = &head; }
    CRoots(const CRoots&) = delete;
    CRoots& operator=(const CRoots&) = delete;
};
struct Unlink {
    Context& c;
    Frame* prev;
    SNAKEHEAD_INLINE ~Unlink() { c.shadow_frames = prev; }
};
#define SNK_ROOTS(N, C)                                                                            \
    snakehead::Context& snk_roots_ctx_ = (C);                                                      \
    snakehead::shadow::CRoots<N> snk_roots_{snk_roots_ctx_};                                       \
    snakehead::shadow::Unlink snk_unlink_{snk_roots_ctx_, snk_roots_.head.prev}

template <unsigned N, class T>
[[gnu::always_inline]] inline T&& root(CRoots<N>& f, unsigned k, T&& v) noexcept
{
    using V = std::remove_cvref_t<T>;
    if constexpr (rooted<V>)
        std::memcpy(&f.slots[k], static_cast<const void*>(&v), sizeof(V) < sizeof(void*) ? sizeof(V) : sizeof(void*));
    return std::forward<T>(v);
}

}  // namespace snakehead::shadow
