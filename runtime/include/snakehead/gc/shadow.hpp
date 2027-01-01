// SPDX-License-Identifier: MIT
// The shadow stack (SPEC.md 10, Snakehead 0.2; 5.3 T5): compiled frames keep the references they
// hold across a call in frames of typed slots, linked from the thread's runtime context
// (Context::shadow_frames), so that the collector can trace them as roots while compiled code
// runs. Generated code declares a frame where the function first needs one (SNK_ROOTS) and
// writes a local into its slot where the local is declared or assigned (SNK_KEEP: root<k>). Objects do
// not move, so a slot is only written, never read back by the program.
//
// Built by the compiler by default (compiler/ocaml/src/lower/shadow.ml; SNAKEHEAD_SHADOW_STACK=off in
// its environment builds without frames or safe points, as Snakehead 0.1 did).
#pragma once

// Included at the end of core.hpp, which has included what it uses (<cstdint>, <cstring>,
// <tuple>, <type_traits>, <utility>, <variant>).

SNAKEHEAD_EXPORT namespace snakehead {
// (the type of a field, of a value that the compiler keeps of it: its pass Keep)
template <class T>
struct Kept {
    using type = T;
};
template <class T>
struct Kept<snakehead::gc::Ref<T>> {
    using type = T*;
};
template <class T>
using kept_t = typename Kept<std::remove_cvref_t<T>>::type;
}  // namespace snakehead
SNAKEHEAD_EXPORT namespace snakehead::shadow {

// A frame's head (struct Frame) is in errors.hpp, before the guards, whose frame of the
// exception they set aside (HeldException) is one too.

// Whether a value of T can refer to a heap object: what the collector traces, but numbers (an Int
// is one: a big int's word refers to its Big, unless SNAKEHEAD_BIGINT is 0). An Enum's members
// (enum_members_, which a loop over the class binds) are an array of numbers, of any length.
template <class T>
inline constexpr bool enum_array = false;
template <class E, std::size_t N>
inline constexpr bool enum_array<std::array<E, N>> = std::is_enum_v<E>;
template <class T>
concept rooted = !std::is_arithmetic_v<T> && !std::is_enum_v<T> && !enum_array<T> && (SNAKEHEAD_BIGINT != 0 || !std::is_same_v<T, Int>) &&
                 requires(Tracer& t, const T& v) { trace(t, v); };

template <class T>
struct is_stack : std::false_type {};
template <class T>
struct is_stack<snakehead::stack<T>> : std::true_type {};

// Whether a copy of a T's bytes is a copy of the T: its copy constructor and its destructor are
// trivial. MSVC's std::tuple<> has a copy constructor written out (it does nothing), so that no
// std::tuple there says so, nor a union of one (an Optional too) or a pair (a dict's item): these
// are asked of their parts.
template <class T>
struct copied_as_bytes : std::bool_constant<std::is_trivially_copy_constructible_v<T> && std::is_trivially_destructible_v<T>> {};
template <class... Ts>
struct copied_as_bytes<std::tuple<Ts...>> : std::conjunction<copied_as_bytes<Ts>...> {};
template <class T, class U>
struct copied_as_bytes<std::pair<T, U>> : std::conjunction<copied_as_bytes<T>, copied_as_bytes<U>> {};
template <class... Ts>
struct copied_as_bytes<std::variant<Ts...>> : std::conjunction<copied_as_bytes<Ts>...> {};

// A union's or a tuple's trace, in one function for all the frames that have such a slot, not a copy in each.
template <class T>
SNAKEHEAD_NOINLINE void trace_apart(Tracer& t, const T& v) noexcept
{
    trace(t, v);
}

// A slot of a C++ type: what the collector needs of a local of that type.
template <class T>
struct Slot {   // a type that refers to nothing: no storage
    template <class U>
    SNAKEHEAD_INLINE void set(const U&) noexcept
    {
    }
    SNAKEHEAD_INLINE void clear() noexcept {}
    SNAKEHEAD_INLINE void trace_slot(Tracer&) const noexcept {}
};

// A value that may refer to heap objects: a copy of its bytes (a reference is one word; a tuple,
// a union, an Any or a value class's value is copied whole). Bytes, not a T: a T made by its
// default constructor may allocate (an empty list), and a frame must not. All zeros until the
// local is stored: a null reference, or a union's first member holding zeros.
template <class T>
    requires(rooted<T> && !is_stack<T>::value)
struct Slot<T> {
    // (std::pair and std::tuple have assignments of their own, so they are not trivially
    // copyable; their copies are trivial, which the bytes need)
    static_assert(copied_as_bytes<T>::value, "a local the shadow stack keeps is copied as its bytes");
    alignas(T) unsigned char bytes[sizeof(T)] = {};
    template <class U>
    SNAKEHEAD_INLINE void set(const U& v) noexcept
    {
        const T& x = v;
        std::memcpy(bytes, static_cast<const void*>(&x), sizeof(T));
    }
    SNAKEHEAD_INLINE void clear() noexcept { std::memset(bytes, 0, sizeof(T)); }
    SNAKEHEAD_INLINE void trace_slot(Tracer& t) const noexcept
    {
        const T& v = *std::launder(reinterpret_cast<const T*>(bytes));
        if constexpr (sizeof(T) > sizeof(void*))
            trace_apart(t, v);
        else
            trace(t, v);
    }
};

// What a slot holds of a local that is one reference to an object, whatever its class: a T*, or a str, a list, a dict...
// (a class of one pointer, its object()). The slots of all such locals are of this one type, so that the frames of as many
// of them are one type too, with one function that traces them.
struct OneObject {
    const snakehead::gc::Object* o = nullptr;
    SNAKEHEAD_INLINE void trace_fields(Tracer& t) const noexcept { t.mark(o); }
};
template <class T>
inline constexpr bool one_object = false;
template <class T>
    requires std::is_base_of_v<Object, T>
inline constexpr bool one_object<T*> = true;
template <class T>
    requires(std::is_class_v<T> && !is_stack<T>::value && sizeof(T) == sizeof(void*)
             && requires(const T& v) { requires std::is_convertible_v<decltype(v.object()), const Object*>; })
inline constexpr bool one_object<T> = true;
template <>
inline constexpr bool one_object<OneObject> = true;
template <class T>
using held_t = std::conditional_t<one_object<T>, OneObject, T>;
SNAKEHEAD_INLINE OneObject held(std::nullptr_t) noexcept { return {}; }
SNAKEHEAD_INLINE OneObject held(OneObject r) noexcept { return r; }
template <class T>
    requires one_object<T*>
SNAKEHEAD_INLINE OneObject held(T* p) noexcept { return {p}; }
template <class T>
    requires(one_object<T> && !std::is_pointer_v<T>)
SNAKEHEAD_INLINE OneObject held(const T& v) noexcept { return {v.object()}; }
template <class T>
    requires(!one_object<T>)
SNAKEHEAD_INLINE const T& held(const T& v) noexcept { return v; }

template <>
struct Slot<OneObject> {
    OneObject r;
    template <class U>
    SNAKEHEAD_INLINE void set(const U& v) noexcept { r = snakehead::shadow::held(v); }
    SNAKEHEAD_INLINE void clear() noexcept { r = {}; }
    SNAKEHEAD_INLINE void trace_slot(Tracer& t) const noexcept { t.mark(r.o); }
};

// An object in its function's frame (SPEC.md 5.1, snakehead::stack<T>): the storage's address,
// written where it is declared, which also clears the storage's type until make() builds it; its
// fields are traced through its type, since the tracer's mark() passes by memory outside the heap.
template <class U>
struct Slot<snakehead::stack<U>> {
    const snakehead::stack<U>* storage = nullptr;
    SNAKEHEAD_INLINE void set(snakehead::stack<U>& s) noexcept
    {
        s.clear_type();
        storage = &s;
    }
    SNAKEHEAD_INLINE void trace_slot(Tracer& t) const noexcept
    {
        if (storage != nullptr)
            storage->trace_frame(t);
    }
};

// A local whose C++ type the compiler did not spell (auto), or a name that holds values of
// several types: the value's bytes and the function that traces them. A value wider than this
// does not compile.
template <std::size_t N>
struct ErasedN {
    alignas(8) unsigned char bytes[N] = {};
    void (*trace)(const void* p, Tracer& t) noexcept = nullptr;
};
using Erased = ErasedN<24>;
// A value the compiler bound to a local of its own (a structured binding's whole, a range):
// a tuple may be wider.
using ErasedWide = ErasedN<64>;
template <std::size_t N>
struct Slot<ErasedN<N>> {
    ErasedN<N> e;
    template <class U>
    SNAKEHEAD_INLINE void set(const U& v) noexcept
    {
        using V = std::remove_cvref_t<U>;
        if constexpr (rooted<V> && !is_stack<V>::value) {
            static_assert(sizeof(V) <= sizeof e.bytes && alignof(V) <= 8 && copied_as_bytes<V>::value,
                          "a local the shadow stack keeps as bytes is one of up to 24 bytes (64 for one the compiler bound), trivially copyable");
            std::memcpy(e.bytes, &v, sizeof(V));
            e.trace = [](const void* p, Tracer& t) noexcept { trace(t, *std::launder(static_cast<const V*>(p))); };
        }
    }
    SNAKEHEAD_INLINE void clear() noexcept { e.trace = nullptr; }
    SNAKEHEAD_INLINE void trace_slot(Tracer& t) const noexcept
    {
        if (e.trace != nullptr)
            e.trace(e.bytes, t);
    }
};

// Slot I of a frame, of the C++ type T. (Bases of the frame's, and not a std::tuple, whose every
// base names the rest of the list: a function with a hundred slots had megabytes of names in its
// debug information, and as many types to make.)
template <std::size_t I, class T>
struct Held {
    Slot<T> slot;
};
// one that refers to nothing takes no room
template <std::size_t I, class T>
    requires(std::is_empty_v<Slot<T>>)
struct Held<I, T> {
    static inline Slot<T> slot;
};
template <std::size_t I, class T>
SNAKEHEAD_INLINE void trace_held(const Held<I, T>& h, Tracer& t) noexcept
{
    h.slot.trace_slot(t);
}

// A frame of slots, one per local it keeps, of the locals' C++ types (cv and references dropped).
// Linked in at its declaration; SNK_ROOTS unlinks it (Unlink) where the function's scope ends.
template <std::size_t N>
void trace_words(const Frame* f, Tracer& t) noexcept
{
    const Object* o[N == 0 ? 1 : N];
    std::memcpy(o, reinterpret_cast<const char*>(f) + sizeof(Frame), N * sizeof o[0]);
    for (std::size_t i = 0; i < N; ++i)
        t.mark(o[i]);
}
template <class Is, class... Ts>
struct FrameOf;
template <std::size_t... Is, class... Ts>
struct FrameOf<std::index_sequence<Is...>, Ts...> : Frame, Held<Is, Ts>... {
    // (a frame of pointers alone, each to an object whose header comes first, is so many words: frames of as many share one function)
    static constexpr bool words = sizeof...(Ts) > 0 && ((plain_reference<Ts> || std::is_empty_v<Slot<Ts>>) && ...);
    static constexpr auto tracer() noexcept
    {
#if defined(__GNUC__) && !defined(_MSC_VER) && !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_MINI)
        if constexpr (words)
            return &trace_words<(std::size_t{0} + ... + (plain_reference<Ts> ? 1 : 0))>;
        else
#endif
            return &trace_roots;
    }
    SNAKEHEAD_INLINE explicit FrameOf(Context& c) noexcept : Frame{static_cast<Frame*>(c.shadow_frames), tracer()}, Held<Is, Ts>{}...
    {
        c.shadow_frames = static_cast<Frame*>(this);
    }
    FrameOf(const FrameOf&) = delete;
    FrameOf& operator=(const FrameOf&) = delete;

    static void trace_roots(const Frame* f, Tracer& t) noexcept
    {
        const FrameOf* r = static_cast<const FrameOf*>(f);
        // (a list, not a fold over the comma: clang nests that one's brackets, 256 at most)
        [[maybe_unused]] const int each[] = {0, (trace_held<Is>(*r, t), 0)...};
    }
};

// A frame of many slots (a function of a hundred cases has kilobytes of them, and a call comes to a few): none is
// cleared as the frame is made, and a bit for each says whether it holds anything.
template <std::size_t I, class T>
struct WideHeld {
    // no value until its first store: a Slot<T> made here would be cleared
    alignas(Slot<T>) unsigned char room[sizeof(Slot<T>)];
    SNAKEHEAD_INLINE Slot<T>& slot() noexcept { return *std::launder(reinterpret_cast<Slot<T>*>(room)); }
    SNAKEHEAD_INLINE const Slot<T>& slot() const noexcept { return *std::launder(reinterpret_cast<const Slot<T>*>(room)); }
};
template <std::size_t I, class T>
    requires(std::is_empty_v<Slot<T>>)
struct WideHeld<I, T> {
};
// 64 of the slots' bits
template <std::size_t W>
struct Filled {
    std::uint64_t bits = 0;
};
template <std::size_t I, class T>
SNAKEHEAD_INLINE void trace_wide(const WideHeld<I, T>& h, const Filled<I / 64>& filled, Tracer& t) noexcept
{
    if constexpr (!std::is_empty_v<Slot<T>>)
        if ((filled.bits >> (I % 64) & 1) != 0)
            h.slot().trace_slot(t);
}
// A wide frame's slots in a table, which one function reads (core.cpp): a function for each frame, with a test and a trace for each
// of its hundreds of slots, was the longest there is. Where a slot is, as the bases lie in these compilers' layout (the stress
// mode compares).
#if defined(__GNUC__) && !defined(_MSC_VER) && !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_MINI)
#define SNAKEHEAD_WIDE_BY_TABLE 1
struct WideSlot {
    void (*trace)(const void* slot, Tracer& t) noexcept;   // null: a pointer to an object whose header comes first
    std::size_t offset;
};
template <class T>
void trace_one(const void* slot, Tracer& t) noexcept
{
    static_cast<const Slot<T>*>(slot)->trace_slot(t);
}
inline void trace_nothing(const void*, Tracer&) noexcept {}
template <class... Ts>
constexpr std::array<WideSlot, sizeof...(Ts)> wide_slots(std::size_t at)
{
    std::array<WideSlot, sizeof...(Ts)> slots{};
    std::size_t i = 0;
    ([&] {
        if constexpr (std::is_empty_v<Slot<Ts>>) {
            slots[i] = {&trace_nothing, 0};
        } else {
            at = (at + alignof(Slot<Ts>) - 1) / alignof(Slot<Ts>) * alignof(Slot<Ts>);
            if constexpr (plain_reference<Ts>)
                slots[i] = {nullptr, at};
            else
                slots[i] = {&trace_one<Ts>, at};
            at += sizeof(Slot<Ts>);
        }
        ++i;
    }(), ...);
    return slots;
}
// The slots whose bits are set (after the head of the frame, one word for 64 of them)
void trace_filled(const Frame* f, const WideSlot* slots, std::size_t n, Tracer& t) noexcept;
#endif
template <class Is, class Ws, class... Ts>
struct WideFrameOf;
template <std::size_t... Is, std::size_t... Ws, class... Ts>
struct WideFrameOf<std::index_sequence<Is...>, std::index_sequence<Ws...>, Ts...> : Frame, Filled<Ws>..., WideHeld<Is, Ts>... {
    // (the slots are left as they are, on purpose: no initialiser names them)
    SNAKEHEAD_INLINE explicit WideFrameOf(Context& c) noexcept : Frame{static_cast<Frame*>(c.shadow_frames), &trace_roots}
    {
        c.shadow_frames = static_cast<Frame*>(this);
    }
    WideFrameOf(const WideFrameOf&) = delete;
    WideFrameOf& operator=(const WideFrameOf&) = delete;

    static void trace_roots(const Frame* f, Tracer& t) noexcept
    {
        const WideFrameOf* r = static_cast<const WideFrameOf*>(f);
#if defined(SNAKEHEAD_WIDE_BY_TABLE)
        static constexpr std::array<WideSlot, sizeof...(Ts)> slots = wide_slots<Ts...>(sizeof(Frame) + sizeof...(Ws) * sizeof(std::uint64_t));
#if defined(SNAKEHEAD_GC_STRESS)
        if (((!std::is_empty_v<Slot<Ts>> && reinterpret_cast<const char*>(static_cast<const WideHeld<Is, Ts>*>(r)) != reinterpret_cast<const char*>(f) + slots[Is].offset) || ...))
            std::abort();
#endif
        trace_filled(f, slots.data(), slots.size(), t);
#else
        [[maybe_unused]] const int each[] = {0, (trace_wide<Is>(*r, *r, t), 0)...};
#endif
    }
};

// More bytes of slots than this are not cleared but have their bits.
inline constexpr std::size_t cleared_slots = 192;
template <class... Ts>
constexpr std::size_t slot_bytes() noexcept
{
    // (an array, not a list: whoever imports the module has no <initializer_list>, which MSVC wants there)
    const std::size_t each[] = {0, (std::is_empty_v<Slot<Ts>> ? std::size_t{0} : sizeof(Slot<Ts>))...};
    std::size_t sum = 0;
    for (const std::size_t n : each)
        sum += n;
    return sum;
}
template <class... Ts>
using RootsOf = std::conditional_t<(slot_bytes<Ts...>() > cleared_slots),
                                   WideFrameOf<std::index_sequence_for<Ts...>, std::make_index_sequence<(sizeof...(Ts) + 63) / 64>, Ts...>,
                                   FrameOf<std::index_sequence_for<Ts...>, Ts...>>;
template <class... Ts>
using Roots = RootsOf<held_t<std::remove_cvref_t<Ts>>...>;
// (the frame of a safe point's own, in its slow path: cleared, however many it holds)
template <class... Ts>
using PointRoots = FrameOf<std::index_sequence_for<Ts...>, held_t<std::remove_cvref_t<Ts>>...>;

// The frame's link, also kept in a local of its own whose address does not escape, so that
// unlinking is one store and reads nothing back. A fatal error's jump runs no
// destructor of the frames it leaves: the record it lands on (Recovery::shadow_frames) puts the
// head back, as it puts back the depth.
struct Unlink {
    Context& c;
    Frame* prev;
    SNAKEHEAD_INLINE ~Unlink() { c.shadow_frames = prev; }
};

// The frame's type as SNK_ROOTS spells it (roots.hpp), whose list has a comma before each type.
template <class, class... Ts>
using RootsAfter = Roots<Ts...>;

// SNK_ROOT_SLOTS(context, T0, T1, ...): the frame of a function of the runtime, its slots of types T0, T1, ...,
// written by their numbers. (Generated code names them: SNK_ROOTS, roots.hpp.)
#define SNK_ROOT_SLOTS(C, ...)                                                                     \
    snakehead::Context& snk_roots_ctx_ = (C);                                                      \
    snakehead::shadow::Roots<__VA_ARGS__> snk_roots_{snk_roots_ctx_};                              \
    snakehead::shadow::Unlink snk_unlink_{snk_roots_ctx_, snk_roots_.prev}

// A value the runtime holds while it runs user code (a copy of a container another thread may
// change, an element out of one), kept in a frame of its own. A fatal error past it drops the frame, as
// it drops generated code's. In a program without threads what it would keep is in the container,
// which its caller keeps: nothing.
template <class T>
class Kept {
public:
#if defined(SNAKEHEAD_THREADS)
    SNAKEHEAD_INLINE explicit Kept(const T& v) noexcept : roots_(ctx()), unlink_{ctx(), roots_.prev}
    {
        root<0>(roots_, v);
    }

private:
    Roots<T> roots_;
    Unlink unlink_;
#else
    SNAKEHEAD_INLINE explicit Kept(const T&) noexcept {}
#endif
};

#if defined(SNAKEHEAD_GC_STRESS)
// A local goes into a slot with a value: a declaration that leaves a pointer unset (T x; with T a raw
// pointer) would give the collector what the stack held. In the stress mode it holds a pattern
// (detail::is_unset), and stops the program here, naming the function and the line of its C++.
[[noreturn]] void unset_local(const char* function, int line) noexcept;   // core.cpp
template <class T>
void refuse_unset(const T& v, const char* function, int line) noexcept
{
    if constexpr (rooted<T> && !is_stack<T>::value) {
        struct Where {
            const char* function;
            int line;
        } where{function, line};
        Tracer t(+[](const gc::Object* o, void* data) noexcept {
            if (snakehead::detail::is_unset(o))
                unset_local(static_cast<const Where*>(data)->function, static_cast<const Where*>(data)->line);
        }, &where);
        trace(t, v);
    }
}
#endif

// The store of a local into its slot k; gives the value back. (Of the frame, its slot alone: a
// function of the frame's type would have the whole list in its name.)
template <std::size_t K, class S, class T>
#if defined(SNAKEHEAD_GC_STRESS)
SNAKEHEAD_INLINE T&& root(Held<K, S>& f, T&& v, const char* function = __builtin_FUNCTION(), int line = __builtin_LINE()) noexcept
{
    refuse_unset<std::remove_cvref_t<T>>(v, function, line);
#else
SNAKEHEAD_INLINE T&& root(Held<K, S>& f, T&& v) noexcept
{
#endif
    f.slot.set(v);
    return std::forward<T>(v);
}

// The same as the generated code writes it (roots.hpp), whose frame may be a wide one: given twice, as the
// slot and as what holds its bit.
template <std::size_t K, class S, class T>
SNAKEHEAD_INLINE T&& root_in(Held<K, S>& f, const Frame&, T&& v
#if defined(SNAKEHEAD_GC_STRESS)
                             , const char* function = __builtin_FUNCTION(), int line = __builtin_LINE()
#endif
                             ) noexcept
{
#if defined(SNAKEHEAD_GC_STRESS)
    refuse_unset<std::remove_cvref_t<T>>(v, function, line);
#endif
    f.slot.set(v);
    return std::forward<T>(v);
}
template <class S>
inline constexpr bool is_erased = false;
template <std::size_t N>
inline constexpr bool is_erased<ErasedN<N>> = true;
template <std::size_t K, class S, class T>
SNAKEHEAD_INLINE T&& root_in([[maybe_unused]] WideHeld<K, S>& f, [[maybe_unused]] Filled<K / 64>& filled, T&& v
#if defined(SNAKEHEAD_GC_STRESS)
                             , const char* function = __builtin_FUNCTION(), int line = __builtin_LINE()
#endif
                             ) noexcept
{
    using V = std::remove_cvref_t<T>;
#if defined(SNAKEHEAD_GC_STRESS)
    refuse_unset<V>(v, function, line);
#endif
    // (a value that refers to nothing leaves a slot of any type as it was)
    if constexpr (!std::is_empty_v<Slot<S>> && !(is_erased<S> && (!rooted<V> || is_stack<V>::value))) {
        f.slot().set(v);
        filled.bits |= std::uint64_t{1} << (K % 64);
    }
    return std::forward<T>(v);
}

// The store again of a range() loop's snakehead::RangeLoop after its next(): needed only while its
// counter is past the small range, where it is an int made anew at each step.
template <std::size_t K, class S, class T>
SNAKEHEAD_INLINE void root_moved(Held<K, S>& f, const T& r) noexcept
{
    if (r.past_small()) [[unlikely]]
        f.slot.set(r);
}

template <std::size_t K, class F, class T>
SNAKEHEAD_INLINE void root_moved_in(F& f, const T& r) noexcept
{
    if (r.past_small()) [[unlikely]]
        root_in<K>(f, f, r);
}

// Slot k emptied: its local is not used again, so what it held is no root (the compiler writes
// it where a collection may still run under the frame).
template <std::size_t K, class S>
SNAKEHEAD_INLINE void unroot(Held<K, S>& f) noexcept
{
    f.slot.clear();
}

template <std::size_t K, class S>
SNAKEHEAD_INLINE void unroot_in(Held<K, S>& f, const Frame&) noexcept
{
    f.slot.clear();
}
template <std::size_t K, class S>
SNAKEHEAD_INLINE void unroot_in(WideHeld<K, S>&, Filled<K / 64>& filled) noexcept
{
    filled.bits &= ~(std::uint64_t{1} << (K % 64));
}

// A function the compiler gave no frame, as no collection can run while it does: a frame whose
// tracing ends the program. Only in the code SNAKEHEAD_SHADOW_STACK=check makes, for the stress mode,
// whose collections at every safe point then test that claim. In the list of frames, so that a fatal error
// past it takes it out as any other.
struct NoStep : Frame {
    SNAKEHEAD_INLINE explicit NoStep(const char* name) noexcept : Frame{static_cast<Frame*>(ctx().shadow_frames), &found}, name_(name)
    {
        ctx().shadow_frames = static_cast<Frame*>(this);
    }
    SNAKEHEAD_INLINE ~NoStep() { ctx().shadow_frames = prev; }
    NoStep(const NoStep&) = delete;
    NoStep& operator=(const NoStep&) = delete;

    // The same before the calling thread waits where others may collect what it holds: whether one does while
    // it waits is chance.
    static inline void none_here() noexcept
    {
        for (const auto* f = static_cast<const Frame*>(ctx().shadow_frames); f != nullptr; f = f->prev)
            if (f->trace == &found)
                waited_under(static_cast<const NoStep*>(f)->name_);
    }

    static inline bool is(const Frame* f) noexcept { return f != nullptr && f->trace == &found; }

private:
    [[noreturn]] static void waited_under(const char* name) noexcept;   // core.cpp
    static inline void found(const Frame* f, Tracer&) noexcept { collected_under(static_cast<const NoStep*>(f)->name_); }
    [[noreturn]] static void collected_under(const char* name) noexcept;   // core.cpp
    const char* name_;
};

// The two readings around a statement of which nothing is said to allocate, in the code
// SNAKEHEAD_SHADOW_STACK=check makes for the stress mode, which counts the allocations. One made for an exception, pending by
// then, is not counted; one that jumped is not here.
SNAKEHEAD_INLINE std::uint64_t allocations() noexcept
{
#if defined(SNAKEHEAD_GC_STRESS)
    return snakehead::gc::detail::allocations;
#else
    return 0;
#endif
}
[[noreturn]] void not_quiet(const char* function, int line) noexcept;   // core.cpp
SNAKEHEAD_INLINE void said_quiet(std::uint64_t before, const char* function, int line) noexcept
{
    if (allocations() != before && !raised()) [[unlikely]]
        not_quiet(function, line);
}

// The frames of this thread's shadow stack (or of the one a stopped world is collected for: roots_context()) above `base` (null: all of them).
inline void trace_frames_until(Tracer& t, const void* base) noexcept
{
    for (const Frame* f = static_cast<const Frame*>(roots_context().shadow_frames); f != nullptr && f != base; f = f->prev)
        f->trace(f, t);
}

// The collector's roots on the thread's own heap: every frame of its shadow stack (core.cpp
// registers it; a job's heap traces the frames above the job's start, jobs.cpp).
inline void trace_frames(Tracer& t, void*) noexcept { trace_frames_until(t, nullptr); }

// A safe point of compiled code (SPEC.md 10, Snakehead 0.2; the compiler emits one
// at the head of each loop's body and on each path that makes a call, in a function that may
// allocate: compiler/ocaml/src/lower/shadow.ml, safe_points). It tests one thread-local flag, which the
// allocation that makes a step due raises (snakehead::gc::step_wanted()); step() takes the step if every frame under way is
// rooted: the host entries under way (unrooted frames) are exactly those up to the entry
// whose frames are all compiled code (Context::rooted_depth, the program's main entry). Under
// an entry of a host, or a frame of the runtime that calls script code (an unrooted frame of
// its own), it lowers the flag alone, which the next allocation raises again,
// and the end of the unrooted frame. Built with SNAKEHEAD_GC_STRESS, a safe point takes a whole
// collection instead, at every one while the heap is small (the stress mode: with freed cells
// poisoned, a reference that no slot keeps reads poison; core.cpp).
void step();
SNAKEHEAD_INLINE void safe_point()
{
#if defined(SNAKEHEAD_GC_STRESS)
    step();
#else
    // (in a program with threads also when the shared heap's collector asks every thread to stop: ask_to_stop)
    if (snakehead::gc::step_wanted()) [[unlikely]]
        step();
#endif
}

// Whether a safe point here would take a step, as generated code asks it (the collector's own names are not in the
// module `snakehead`)
[[nodiscard]] SNAKEHEAD_INLINE bool step_due() { return snakehead::gc::step_wanted(); }

// The one after an int operator (b.n -= 1) in a loop's step that allocates nothing else: a small
// result took no memory. The stress mode collects at it all the same.
SNAKEHEAD_INLINE void safe_point_big([[maybe_unused]] const Int& made)
{
#if defined(SNAKEHEAD_GC_STRESS)
    step();
#else
    if (!made.is_small()) [[unlikely]]
        safe_point();
#endif
}

// The two with the references that the function holds here, uses later and has in no slot (`live`:
// compiler/ocaml/src/lower/shadow.ml, points_given). Only a step puts them into a frame, so that the way past the test stores none.
template <class F, std::size_t... I, class... Ts>
SNAKEHEAD_INLINE void root_each(F& f, std::index_sequence<I...>, const Ts&... live) noexcept
{
    (root_in<I>(f, f, live), ...);   // (of more than cleared_slots, a wide frame)
}
template <class... Ts>
SNAKEHEAD_COLD void step_with(Ts... live)
{
    PointRoots<Ts...> roots(ctx());
    const Unlink unlink{ctx(), roots.prev};
    if (NoStep::is(roots.prev))   // (of the function whose safe point this is)
        roots.prev = roots.prev->prev;
    snakehead::shadow::root_each(roots, std::index_sequence_for<Ts...>{}, live...);
    step();
}
// The same of a loop's interrupt check in a program with threads (SNK_POLLED_WITH), where the thread may stop for another's
// collection.
template <class... Ts>
SNAKEHEAD_COLD bool poll_with(Ts... live)
{
    PointRoots<Ts...> roots(ctx());
    const Unlink unlink{ctx(), roots.prev};
    if (NoStep::is(roots.prev))
        roots.prev = roots.prev->prev;
    snakehead::shadow::root_each(roots, std::index_sequence_for<Ts...>{}, live...);
#if defined(SNAKEHEAD_GC_STRESS)
    step();
#endif
    return safepoint();
}
template <class... Ts>
[[nodiscard]] SNAKEHEAD_INLINE bool polled_with(const Ts&... live)
{
#if !defined(SNAKEHEAD_GC_STRESS)
    if (snakehead::detail::interrupt_state.load(std::memory_order_relaxed) == 0) [[likely]]
        return true;
#endif
    return snakehead::shadow::poll_with<held_t<Ts>...>(snakehead::shadow::held(live)...);
}
template <class... Ts>
SNAKEHEAD_INLINE void safe_point_with(const Ts&... live)
{
#if defined(SNAKEHEAD_GC_STRESS)
    snakehead::shadow::step_with<held_t<Ts>...>(snakehead::shadow::held(live)...);
#else
    if (snakehead::gc::step_wanted()) [[unlikely]]
        snakehead::shadow::step_with<held_t<Ts>...>(snakehead::shadow::held(live)...);
#endif
}
template <class... Ts>
SNAKEHEAD_INLINE void safe_point_big_with([[maybe_unused]] const Int& made, const Ts&... live)
{
#if defined(SNAKEHEAD_GC_STRESS)
    snakehead::shadow::step_with<Ts...>(live...);
#else
    if (!made.is_small()) [[unlikely]]
        safe_point_with(live...);
#endif
}

// gc = "generational": no safe point takes a step between the two (compiler/ocaml/src/lower/shadow.ml, hold_still), as under an unrooted frame
SNAKEHEAD_INLINE void hold_still() noexcept { snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() + 1); }
SNAKEHEAD_INLINE void let_move() noexcept { snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() - 1); }

// A field's value that the compiler keeps from one use to the next (its pass Keep); and safe_point_big() of one that was
// just stored, with the others that are kept: after a safe point each is read again from its field, given after it.
#if defined(SNAKEHEAD_THREADS)
SNAKEHEAD_INLINE void read_kept() noexcept {}
template <class T, class F, class... More>
SNAKEHEAD_INLINE void read_kept(T& kept, const F& field, More&&... more)
{
    kept = snakehead::load(field);
    read_kept(std::forward<More>(more)...);
}
template <class F, class... More>
SNAKEHEAD_INLINE void safe_point_kept(Int& made, const F& field, More&&... more)
{
#if !defined(SNAKEHEAD_GC_STRESS)
    if (made.is_small()) [[likely]]
        return;
#endif
    safe_point_big(made);
    read_kept(made, field, std::forward<More>(more)...);
}
#endif

// x += n (Sub: x -= n), then x compared with m, for a field counted down and tested at once (the compiler
// joins `b.life -= 1` and the `if b.life <= 0` after it): as two statements the test asks again
// whether the new value is a small one, which the C++ compiler cannot tell once the paths of the
// update have met. n and m are small constants. Poll: with the safe point after a big result (above), `live` its references where the function has no
// frame.
enum class Cmp : unsigned char { Lt, Le, Gt, Ge, Eq, Ne };
template <Cmp C, class T, class U>
SNAKEHEAD_INLINE bool holds(const T& a, const U& b)
{
    if constexpr (C == Cmp::Lt)
        return a < b;
    else if constexpr (C == Cmp::Le)
        return a <= b;
    else if constexpr (C == Cmp::Gt)
        return a > b;
    else if constexpr (C == Cmp::Ge)
        return a >= b;
    else if constexpr (C == Cmp::Eq)
        return a == b;
    else
        return a != b;
}
template <bool Sub, Cmp C, bool Poll, class... Ts>
SNAKEHEAD_COLD bool update_slow(Int& x, std::int64_t n, std::int64_t m, Ts... live)
{
    x = Sub ? x - Int(n) : x + Int(n);
    if constexpr (Poll)
        safe_point_big_with(x, live...);
    else if constexpr (Poll)
        safe_point_big(x);
    return holds<C>(x, m);
}
template <bool Sub, Cmp C, bool Poll, class... Ts>
SNAKEHEAD_INLINE bool update_test(Int& x, std::int64_t n, std::int64_t m, const Ts&... live)
{
#if SNAKEHEAD_BIGINT != 0 && !defined(SNAKEHEAD_GC_STRESS)
    std::int64_t r;
    if (Sub ? detail::small_sub(x.word(), bigint::from_small(n), r) : detail::small_add(x.word(), bigint::from_small(n), r)) [[likely]] {
        x = Int::of_word(r);
        return holds<C>(r, bigint::from_small(m));
    }
#endif
    return update_slow<Sub, C, Poll, Ts...>(x, n, m, live...);
}
#if defined(SNAKEHEAD_THREADS)
// The same of a field of `holder` in a program with threads (Keep), with the values that are kept: in place where no
// other thread reaches the object.
template <bool Sub, Cmp C, bool Poll, class H>
SNAKEHEAD_NOINLINE bool update_slow_at(const H* holder, Int& x, std::int64_t n, std::int64_t m)
{
    const Int was = snakehead::load(x);
    const Int now = Sub ? was - Int(n) : was + Int(n);
    snakehead::store(holder, x, snakehead::stored<Int>(holder, now));
    const bool is = holds<C>(now, m);   // (before the safe point: it is in no frame)
    if constexpr (Poll)
        safe_point_big(now);
    return is;
}
template <bool Sub, Cmp C, bool Poll, class H, class... More>
SNAKEHEAD_INLINE bool update_test_at(const H* holder, Int& x, std::int64_t n, std::int64_t m, More&&... more)
{
#if SNAKEHEAD_BIGINT != 0 && !defined(SNAKEHEAD_GC_STRESS)
    // (a small int over a small one: whoever reaches the object, one whole word is all that it takes, snakehead::store)
    auto word = snakehead::detail::word_ref(reinterpret_cast<std::int64_t&>(x));
    std::int64_t r;
    if (Sub ? detail::small_sub(word.load(std::memory_order_relaxed), bigint::from_small(n), r)
            : detail::small_add(word.load(std::memory_order_relaxed), bigint::from_small(n), r)) [[likely]] {
        word.store(r, std::memory_order_relaxed);
        return holds<C>(r, bigint::from_small(m));
    }
#endif
    const bool is = update_slow_at<Sub, C, Poll>(holder, x, n, m);
    read_kept(std::forward<More>(more)...);
    return is;
}
#endif

}  // namespace snakehead::shadow

// snakehead::init (two-phase construction), for an __init__ that may allocate: while it runs,
// only this frame holds the new object, which it returns, so a slot keeps it (the compiler
// writes this one only then, and only with the shadow stack).
SNAKEHEAD_EXPORT namespace snakehead {
template <class T, class... A>
SNAKEHEAD_INLINE T* init_rooted(unbuilt<T> u, A&&... args)
{
    SNK_ROOT_SLOTS(snakehead::ctx(), T*);
    snakehead::shadow::root<0>(snk_roots_, u.object);
    u.object->init_(std::forward<A>(args)...);
    return u.object;
}
}  // namespace snakehead
