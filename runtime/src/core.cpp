// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, core: the descriptors of the built-in types, the heap's entry points, int division, slices.
// (The exceptions are errors.cpp's, their report report.cpp's.)
// slice_range is adapted from CPython 3.14's Objects/sliceobject.c (PySlice_Unpack and
// PySlice_AdjustIndices; written by Jim Hugunin and Chris Chase), and neumaier's last step (the
// compensation added only when it is non-zero and finite) from Python/bltinmodule.c
// (cs_to_double): Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under
// the PSF License Agreement, with the rest of CPython's LICENSE
// (snakehead/runtime/LICENSE-CPYTHON). Changes: C++ over 64-bit ints, the bounds given or not
// (Bound) and the step already checked, one function giving the first, the step and the count;
// the compensated sum as one loop over a list of doubles.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core/message.hpp"
#include "snakehead/core.hpp"
#include "snakehead/list.hpp"
#include "snakehead/threads.hpp"
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/host.h"   // (its C entries are defined at the end)
#if defined(SNAKEHEAD_GC_MINI)
#include "snakehead/gc/mini.hpp"
#endif
#include <cctype>
#include <cmath>
#include <cstdint>
#include <chrono>
#include <cstdlib>
#include <algorithm>
#include <atomic>
#include <bit>
#include <cstring>
#include <map>
#include <string>
#include <unordered_set>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <dlfcn.h>
#include <execinfo.h>
#include <unistd.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dbghelp.h>
#include <malloc.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/str.hpp"
#endif

#include "pauses.hpp"
#if defined(SNAKEHEAD_PAUSE_REPORT)
#include <ctime>
#endif

namespace snakehead {
// -- what make<T>() and the frames share ------------------------------------------------------
// (by the conditions of SNAKEHEAD_MAKE_IN_PLACE and SNAKEHEAD_WIDE_BY_TABLE: a unit of the module does not see its macros)
#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_STRESS) && !defined(SNAKEHEAD_GC_DEBUG) && !defined(SNAKEHEAD_POISON_FRAMES) \
    && !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_STORE_ENTRY)
namespace detail {
void* object_cell(std::size_t bytes, const GcType* type, std::size_t offset)
{
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    void* p = allocate(heap, bytes);
    char* at = static_cast<char*>(p) + offset;
    std::memcpy(at, &type, sizeof type);
    adopt(heap, p, reinterpret_cast<Object*>(at));
    return p;
}
void* cell_in_place(std::size_t bytes, const GcType* type)
{
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    if (snakehead::gc::detail::logs_new(heap.state) || type->rescan || type->finalize != nullptr) [[unlikely]]
        return object_cell(bytes, type, 0);
    void* p = snakehead::gc::detail::take_cell(heap, bytes);
    if (p == nullptr) [[unlikely]]
        return object_cell(bytes, type, 0);
    return p;
}
}  // namespace detail
#endif

#if defined(__GNUC__) && !defined(_MSC_VER) && !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_MINI)
namespace shadow {
void trace_filled(const Frame* f, const WideSlot* slots, std::size_t n, Tracer& t) noexcept
{
    const char* const at = reinterpret_cast<const char*>(f);
    for (std::size_t word = 0; word * 64 < n; ++word) {
        std::uint64_t bits;
        std::memcpy(&bits, at + sizeof(Frame) + word * sizeof bits, sizeof bits);
        for (; bits != 0; bits &= bits - 1) {
            const WideSlot& s = slots[word * 64 + static_cast<std::size_t>(std::countr_zero(bits))];
            if (s.trace != nullptr) {
                s.trace(at + s.offset, t);
            } else {
                const Object* o;
                std::memcpy(&o, at + s.offset, sizeof o);
                t.mark(o);
            }
        }
    }
}
}  // namespace shadow
#endif
}  // namespace snakehead

#include "message.hpp"

namespace snakehead {
#if defined(SNAKEHEAD_WHOLE_PAIRS)
namespace detail {
bool whole_pairs = (__builtin_cpu_init(), __builtin_cpu_supports("avx") != 0);
}
#endif

// the built-in types without a heap class of their own (type(3), type(None)...)
namespace {
constexpr Descriptor builtin_type(const char* name, Kind kind)
{
    return Descriptor{name, nullptr, nullptr, "builtins", type_id("builtins", name), kind};
}
}  // namespace
const Descriptor none_type = builtin_type("NoneType", Kind::None);
const Descriptor int_type = builtin_type("int", Kind::Int);
const Descriptor float_type = builtin_type("float", Kind::Float);
const Descriptor bool_type = builtin_type("bool", Kind::Bool);
const Descriptor list_type = builtin_type("list", Kind::List);
const Descriptor dict_type = builtin_type("dict", Kind::Dict);
const Descriptor set_type = builtin_type("set", Kind::Set);
const Descriptor tuple_type = builtin_type("tuple", Kind::Tuple);
const Descriptor type_type = builtin_type("type", Kind::Type);

void detail::descriptor_without_display(const Descriptor* d)
{
    char text[240];
    detail::message(text, "the descriptor of ", d->name, " names a base but has no display (write it with snakehead::describe<T, Ancestors...>)");
    fatal(Fatal::host_contract, text);
}

void detail::unseen_type(const snakehead::gc::Type* t)
{
    if (t->extension == nullptr)
        fatal(Fatal::host_contract, "script code received an object of a type it cannot see (its snakehead::gc::Type has no "
                                    "extension pointer)");
    char text[240];
    detail::message(text, "the descriptor of ", static_cast<const Descriptor*>(t->extension)->name, " names another snakehead::gc::Type than its objects have");
    fatal(Fatal::host_contract, text);
}


#if defined(SNAKEHEAD_GC_MINI)
void* detail::new_cell_of(snakehead::gc::Heap& heap, const GcType* type, std::size_t bytes, std::size_t offset)
{
    void* p = allocate(heap, bytes);
    char* at = static_cast<char*>(p) + offset;
    std::memcpy(at, &type, sizeof type);
    adopt(heap, p, reinterpret_cast<Object*>(at));
    return p;
}
#endif

const GcType detail::Buffer::gc_type = heap_type<detail::Buffer>();
const Descriptor detail::Buffer::descriptor = detail::runtime_descriptor<detail::Buffer>("buffer");

namespace {
[[gnu::noinline]] void* new_buffer_aside(std::size_t bytes, [[maybe_unused]] bool zeroed)
{
    if (bytes > detail::max_own_bytes) [[unlikely]]   // (buffer_header + bytes would wrap on a 32-bit target)
        gc_failed(snakehead::gc::Status::out_of_memory);
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_GC_STORE_ENTRY)
    void* p = allocate(detail::buffer_header + bytes);   // zeroed (a reader beside may meet an element not written yet)
#else
    void* p = zeroed ? allocate(detail::buffer_header + bytes)
                     : allocate_headed(detail::buffer_header + bytes, detail::buffer_header);   // (its owner writes an element before it counts it)
#endif
    Object* b = detail::typed_cell<detail::Buffer>(p);
    detail::adopt(p, b);
    detail::construct_typed<detail::Buffer>(p);
    return p;
}
}  // namespace
void* detail::new_buffer(std::size_t bytes, bool zeroed)
{
#if defined(SNAKEHEAD_MAKE_IN_PLACE)
    if (bytes <= snakehead::gc::small_max - buffer_header && !zeroed) [[likely]]
        if (void* at = cell_in_place(buffer_header + bytes); at != nullptr) [[likely]] {
            std::memset(at, 0, buffer_header);
            ::new (at) Object(&Buffer::gc_type);
            return at;
        }
#endif
    return new_buffer_aside(bytes, zeroed);
}
void* detail::new_buffer_unfilled(std::size_t bytes)
{
    if (bytes > max_own_bytes) [[unlikely]]
        gc_failed(snakehead::gc::Status::out_of_memory);
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_GC_STORE_ENTRY)
    void* p = allocate_text(buffer_header + bytes, buffer_header, bytes);
#else
    void* p = buffer_header + bytes <= snakehead::gc::small_max ? allocate_headed(buffer_header + bytes, buffer_header) : allocate_text(buffer_header + bytes, buffer_header, bytes);
#endif
    Object* b = detail::typed_cell<Buffer>(p);
    detail::adopt(p, b);
    detail::construct_typed<Buffer>(p);
    return p;
}

namespace {
// The pending user exception is a root of the collector.
void trace_raised(Tracer& t, void*) noexcept
{
    t.edge(roots_context().raised);
}
[[maybe_unused]] const bool raised_rooted = (snakehead::add_root_tracer(&trace_raised, nullptr), true);
// The compiled frames' references (the shadow stack, snakehead/gc/shadow.hpp).
[[maybe_unused]] const bool frames_rooted = (snakehead::add_root_tracer(&snakehead::shadow::trace_frames, nullptr), true);
}  // namespace

void add_root_tracer(RootTracerFn fn, void* data)
{
    const snakehead::gc::Status status = snakehead::gc::add_root_tracer(fn, data);
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
}

#if defined(SNAKEHEAD_THREADS)
namespace {
struct ModuleRoots {
    RootTracerFn fn;
    void* data;
    snakehead::gc::Heap* heap;   // whose roots they are until begin_sharing()
};
std::vector<ModuleRoots>& module_roots(bool own = false)
{
    static std::vector<ModuleRoots> all[2];
    return all[own ? 1 : 0];
}
void add_shared_roots(RootTracerFn fn, void* data)
{
    const snakehead::gc::Status status = snakehead::gc::add_shared_root_tracer(fn, data);
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
}
}  // namespace

void add_module_roots(RootTracerFn fn, void* data)
{
    if (!detail::one_thread_yet()) {
        add_shared_roots(fn, data);
        return;
    }
    snakehead::add_root_tracer(fn, data);
    module_roots().push_back({fn, data, &snakehead::gc::current_heap()});
}

void add_own_roots(RootTracerFn fn, void* data)
{
    if (detail::all_shared.load(std::memory_order_relaxed)) {
        add_shared_roots(fn, data);
        return;
    }
    snakehead::add_root_tracer(fn, data);
    module_roots(true).push_back({fn, data, &snakehead::gc::current_heap()});
}

namespace {
// The module variables of one of the lists: published, and roots of the shared heap from now on.
void share_roots(std::vector<ModuleRoots>& roots)
{
    for (const ModuleRoots& m : roots) {
        const snakehead::gc::Heap::Scope in(*m.heap);   // (whose objects they hold)
        Tracer t(&snakehead::gc::detail::publish_visit, nullptr);
        m.fn(t, m.data);
    }
    for (const ModuleRoots& m : roots) {
        add_shared_roots(m.fn, m.data);
        const snakehead::gc::Heap::Scope in(*m.heap);
        snakehead::gc::remove_root_tracer(m.fn, m.data);
    }
    roots.clear();
}
}  // namespace

void detail::begin_sharing(bool all)
{
    const bool met = !one_thread_yet();
    if (met && (!all || all_shared.load(std::memory_order_acquire)))
        return;
    if (in_poll)
        fatal(Fatal::host_contract, "begin_sharing() in an interrupt poll's callback: call it, or Handle::share(), before the script runs");
    if (snakehead::gc::in_finalizer())   // (at a safe point too)
        fatal(Fatal::host_contract, "begin_sharing() in a finalizer: call it, or Handle::share(), before the script runs");
    const Context* const first = first_entered.load(std::memory_order_acquire);
    if ((first != nullptr && first != &ctx()) || snakehead::gc::current_heap().state.apart)
        fatal(Fatal::host_contract, "begin_sharing() on another thread than the one that has run the program, or in a job");
    if (!met)
        share_roots(module_roots());
    if (all) {
        share_roots(module_roots(true));
        all_shared.store(true, std::memory_order_seq_cst);
    }
    threads_met.store(true, std::memory_order_seq_cst);
}

#if defined(SNAKEHEAD_HOST_KEEPS)
void detail::sharing_not_declared()
{
    fatal(Fatal::host_contract, "begin_sharing() of a program that was built to keep its objects on one thread: say shares = true in [host] in its snakehead.toml");
}
#endif

void detail::not_the_main_thread()
{
    fatal(Fatal::host_contract, "a started thread touches a module variable that was left to the main thread (the compiler's Thread_vars)");
}

#if defined(SNAKEHEAD_SHARE_AT_CALL)
void detail::share_sometimes()
{
    static long left = [] {
        const char* const at = std::getenv("SNAKEHEAD_SHARE_AT");
        return at != nullptr ? std::atol(at) : 1;
    }();
    if (one_thread_yet() && first_entered.load(std::memory_order_relaxed) == &ctx() && !snakehead::gc::current_heap().state.apart && --left <= 0)
        begin_sharing();
}
#endif

void detail::other_thread_entered(const Context* c)
{
    const Context* first = nullptr;
    if (first_entered.compare_exchange_strong(first, c, std::memory_order_seq_cst) || first == c || threading::current() != nullptr)
        return;
    // (a started thread's own entries; and, once a host shared an object, of a program that leaves no variable to the main thread)
    if (snakehead::gc::current_heap().state.apart)   // (a job's: nothing of the program's is shared with it)
        return;
    if (all_shared.load(std::memory_order_acquire) || (others_came() && module_roots(true).empty())) {
        threading::open_other();   // (a heap and a record of its own)
        return;
    }
    fatal(Fatal::host_contract, "a second thread enters script code: call snakehead::begin_sharing() on the first one before"
#if defined(SNAKEHEAD_HOST_KEEPS)
          ", and say shares = true in [host] in the program's snakehead.toml"
#endif
    );
}
#endif

#if defined(SNAKEHEAD_GC_STORE_ENTRY)
namespace {
// T7's store entry (SPEC.md 5.3): a refused publication (a value that may not be shared) is the
// runtime's broken invariant.
[[noreturn]] void publish_fault(snakehead::gc::Access, const snakehead::gc::Object*)
{
    fatal(Fatal::host_contract, "a store into a shared object refused its value (the store entry)");
}
[[maybe_unused]] const bool publish_fault_set = (snakehead::gc::set_publish_fault(&publish_fault), true);
// The same found by the shared heap's collector afterwards: stopped here, before the value is freed.
const char* name_of(const snakehead::gc::Object* o)
{
    if (o == nullptr)
        return "a root";
    if (o->type == nullptr)
        return "a freed object";
    const auto* d = static_cast<const Descriptor*>(o->type->extension);
    return d != nullptr && d->name != nullptr ? d->name : "a buffer";
}
[[noreturn]] void unshared_below(const snakehead::gc::Object* holder, const snakehead::gc::Object* value)
{
    static char text[256];
    detail::message(text, "a shared object (", name_of(holder), ") refers to an unshared one (", name_of(value), "): a store passed the store entry by");
    fatal(Fatal::host_contract, text);
}
[[maybe_unused]] const bool violation_fault_set = (snakehead::gc::set_violation_fault(&unshared_below), true);

// The shared heap's work at a boundary where the program's one region is idle: a cycle begun if
// one is due (or `force`), run to its end, then its sweep.
void shared_boundary(bool force)
{
    namespace gc = snakehead::gc;
    gc::shared_boundary_begin(force);
    for (int round = 0; round < 8 && gc::shared_marking(); ++round) {
        if (gc::owes_shared_mark()) {
            const gc::Status status = gc::collect();
            if (status != gc::Status::ok)
                gc_failed(status);
        }
        gc::shared_collect_until(INT64_MAX);
        gc::shared_boundary_end();
    }
    gc::SharedBoxReport rep;
    do {
        gc::shared_collect_until(INT64_MAX, &rep);
    } while (rep.sweeping);
}
}  // namespace

void detail::shared_against_proof(snakehead::gc::Object* o) noexcept
{
    const auto* const d = static_cast<const Descriptor*>(o->type->extension);
    char text[320];
    message(text, "an object of the class ", d != nullptr ? d->name : "?", " becomes any thread's, which the compiler had proven impossible (Thread_types)"
#if defined(SNAKEHEAD_HOST_KEEPS)
            ": a host that shares objects says shares = true in [host] in the program's snakehead.toml"
#endif
    );
    fatal(Fatal::host_contract, text);
}
void detail::new_holder_shared()
{
    fatal(Fatal::host_contract, "stored_new() into an object that other threads reach: stored() is for that");
}

#if defined(SNAKEHEAD_GC_STORE_ENTRY) && (defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS))
void detail::not_shared_after_all()
{
    fatal(Fatal::host_contract, "a reference to an object whose header says shared, and which its region took back");
}
#endif

void detail::check_store_entry()
{
#if defined(SNAKEHEAD_THREADS)
    // (at the program's end: the main thread alone, idle)
    while (!threading::collect_shared()) {
    }
    while (!snakehead::gc::shared_sweep(~std::uint32_t{0})) {
    }
#else
    shared_boundary(true);
#endif
    if (snakehead::gc::shared_stats().violations != 0)
        fatal(Fatal::host_contract, "a shared object refers to an unshared one: a store passed the store entry by");
}
#endif

namespace {
thread_local bool whole_collection_asked = false;
}
void request_collection() noexcept
{
    whole_collection_asked = true;
    snakehead::gc::request_mark();   // (the next safe point calls step())
}

void shadow::not_quiet(const char* function, int line) noexcept
{
    static char text[256];
    detail::message(text, function, " allocates in the C++ statement before line ", line, ", which is said to allocate nothing (Shadow.no_room, Builtin_facts)");
    fatal(Fatal::host_contract, text);
}

void shadow::NoStep::waited_under(const char* name) noexcept
{
    static char text[256];
    detail::message(text, name, " waits, and has no frame because it is said not to (@cpp's waits=, Effects.find_stops)");
    fatal(Fatal::host_contract, text);
}

void shadow::NoStep::collected_under(const char* name) noexcept
{
    static char text[256];
    detail::message(text, "a collection runs under ", name, ", which has no frame because none can (Effects.func_steps)");
    fatal(Fatal::host_contract, text);
}

#if defined(SNAKEHEAD_GC_STRESS)
void detail::unset_member(const char* type) noexcept
{
    static char text[512];
    detail::message(text, "a member of a new object has no value after its constructor: ", type);
    fatal(Fatal::host_contract, text);
}

void shadow::unset_local(const char* function, int line) noexcept
{
    static char text[256];
    detail::message(text, "a slot of the shadow stack takes a local of ", function, " that has no value yet (line ", line, " of the C++)");
    fatal(Fatal::host_contract, text);
}
#endif

// A safe point's step (snakehead/gc/shadow.hpp): taken only where every frame under way is
// rooted. The unrooted frames are set to 0 for it, as the collector refuses otherwise, and put
// back. Nothing here runs script code: the generators it finds dropped are closed at an idle
// point or at the program's end, and the low-memory callback is called there too.
//
// It is a pause of the program: a time, however much is live.
namespace {
[[maybe_unused]] constexpr std::int64_t step_ns = 100'000;
}  // namespace
#if defined(SNAKEHEAD_PAUSE_REPORT)
namespace detail {
namespace {
std::uint64_t clock_ns(clockid_t which) noexcept
{
    timespec t;
    clock_gettime(which, &t);
    return static_cast<std::uint64_t>(t.tv_sec) * 1'000'000'000u + static_cast<std::uint64_t>(t.tv_nsec);
}

// Counts by time, sixteen to each power of two (a figure read from it is at most 1/16 too long).
struct Times {
    static constexpr int fine = 16;
    std::atomic<std::uint64_t> at[64 * fine];
    std::atomic<std::uint64_t> longest;
    static int index(std::uint64_t ns) noexcept
    {
        if (ns < fine)
            return static_cast<int>(ns);
        const int top = std::bit_width(ns) - 1;
        return (top - 3) * fine + static_cast<int>((ns >> (top - 4)) - fine);
    }
    static std::uint64_t upper(int i) noexcept
    {
        if (i < fine)
            return static_cast<std::uint64_t>(i);
        const int top = i / fine + 3;
        return (static_cast<std::uint64_t>(i % fine + fine + 1) << (top - 4)) - 1;
    }
    void add(std::uint64_t ns) noexcept
    {
        at[index(ns)].fetch_add(1, std::memory_order_relaxed);
        std::uint64_t was = longest.load(std::memory_order_relaxed);
        while (ns > was && !longest.compare_exchange_weak(was, ns, std::memory_order_relaxed)) {
        }
    }
    std::uint64_t count() const noexcept
    {
        std::uint64_t n = 0;
        for (const auto& c : at)
            n += c.load(std::memory_order_relaxed);
        return n;
    }
    // the time that `share` of them took no longer than
    double ms(double share) const noexcept
    {
        const auto need = static_cast<std::uint64_t>(static_cast<double>(count()) * share);
        std::uint64_t n = 0;
        for (int i = 0; i < 64 * fine; ++i) {
            n += at[i].load(std::memory_order_relaxed);
            if (n > need || (share == 1.0 && n == need))
                return static_cast<double>(std::min(upper(i), longest.load())) / 1e6;
        }
        return static_cast<double>(longest.load()) / 1e6;
    }
};
Times wall_times[static_cast<int>(Pause::count)], cpu_times[static_cast<int>(Pause::count)];
}  // namespace

Timed::Timed(Pause cause) noexcept : cause_(cause), wall_(clock_ns(CLOCK_MONOTONIC)), cpu_(clock_ns(CLOCK_THREAD_CPUTIME_ID)) {}
void Timed::end() noexcept
{
    if (cause_ == Pause::count)
        return;
    cpu_times[static_cast<int>(cause_)].add(clock_ns(CLOCK_THREAD_CPUTIME_ID) - cpu_);
    wall_times[static_cast<int>(cause_)].add(clock_ns(CLOCK_MONOTONIC) - wall_);
    cause_ = Pause::count;
}

void report_pauses()
{
    static constexpr const char* names[] = {"safe point", "region step", "marking", "helping", "sweeping", "stopped",
                                            "first stop", "last stop", "full stop", "stop, held", "change"};
    // (a word in a column so wide, to its left or its right end)
    const auto left = [](std::string t, std::size_t width) { return t.size() < width ? t + std::string(width - t.size(), ' ') : t; };
    const auto right = [](std::string t, std::size_t width) { return t.size() < width ? std::string(width - t.size(), ' ') + t : t; };
    std::string out = left("ms", 12) + ' ' + right("times", 9) + " | " + left("clock: p50, p99, p99.9, longest", 39)
        + " | the thread's CPU: the same\n";
    for (int i = 0; i < static_cast<int>(Pause::count); ++i) {
        const Times &w = wall_times[i], &c = cpu_times[i];
        if (w.count() == 0)
            continue;
        out += left(names[i], 12) + ' ' + right(std::to_string(w.count()), 9) + " |";
        for (const Times* t : {&w, &c}) {
            for (const double ms : {t->ms(0.5), t->ms(0.99), t->ms(0.999), static_cast<double>(t->longest.load()) / 1e6})
                out += ' ' + right(fixed(ms, 4), 9);
            out += t == &w ? " |" : "\n";
        }
    }
    write_report(out);
}
}  // namespace detail
#endif
namespace {
thread_local std::int64_t last_pause = 0, longest_pause = 0;
thread_local bool in_pause = false;
}  // namespace

detail::PauseTimer::PauseTimer() noexcept
{
    if (in_pause)
        return;
    in_pause = true;
    began_ = snakehead::gc::now_ns();
}

void detail::PauseTimer::end() noexcept
{
    if (began_ < 0)
        return;
    last_pause = snakehead::gc::now_ns() - began_;
    longest_pause = (std::max)(longest_pause, last_pause);
    drop();
}

void detail::PauseTimer::end_of(std::int64_t least) noexcept
{
    if (began_ >= 0 && snakehead::gc::now_ns() - began_ < least)
        drop();
    else
        end();
}

void detail::PauseTimer::drop() noexcept
{
    if (began_ < 0)
        return;
    began_ = -1;
    in_pause = false;
}

bool detail::collecting() noexcept
{
    if (snakehead::gc::marking() || snakehead::gc::sweeping())
        return true;
#if defined(SNAKEHEAD_THREADS)
    return snakehead::gc::shared_mark_under_way() || snakehead::gc::shared_sweep_pending();
#else
    return false;
#endif
}

// -- the work finalizers leave (Cleanup) -----------------------------------------------------
namespace {
// (no default member initializers: with them MSVC does not constant-initialize the thread_local, C2127)
struct Cleanups {
    Cleanup* plain;
    Cleanup* script;
    bool running;   // one is under way: what it leads to waits for its end
    bool made;      // the thread made an object that leaves one (since finish_cleanups)
};
thread_local constinit Cleanups cleanups{};
// what threads left that have ended
constinit std::atomic<Cleanup*> left_cleanups{nullptr};

void take_left_cleanups() noexcept
{
    if (left_cleanups.load(std::memory_order_relaxed) == nullptr) [[likely]]
        return;
    // (each put in front: the last one left comes out last, as it was made by no order known)
    for (Cleanup* c = left_cleanups.exchange(nullptr, std::memory_order_acquire); c != nullptr;) {
        Cleanup* const next = c->next;
        detail::defer_cleanup(c);
        c = next;
    }
}
}  // namespace

constinit void (*detail::end_cleanups)() = nullptr;

void detail::note_cleanup() noexcept { cleanups.made = true; }

void detail::defer_cleanup(Cleanup* c) noexcept
{
    Cleanup*& list = c->calls_script ? cleanups.script : cleanups.plain;
    c->next = list;
    list = c;
}

bool detail::cleanups_wait(bool script) noexcept
{
    return (script ? cleanups.script : cleanups.plain) != nullptr || left_cleanups.load(std::memory_order_relaxed) != nullptr;
}

void detail::run_cleanups(bool script)
{
    if (cleanups.running)
        return;
    take_left_cleanups();
    Cleanup*& list = script ? cleanups.script : cleanups.plain;
    if (list == nullptr)
        return;
    cleanups.running = true;
    while (list != nullptr) {
        // (after a fatal error no script code runs: they stay for a host's restart())
        if (script && stopped() != Fatal::none)
            break;
        Cleanup* const c = list;
        list = c->next;
        if (!script) {
            c->run(c);
            continue;
        }
        // (a fatal error stops here, and goes on from the caller)
        auto work = [c] { c->run(c); };
        (void)enter(work);
    }
    cleanups.running = false;
}

void detail::run_all_cleanups()
{
    run_cleanups(false);
    run_cleanups(true);
}

void detail::finish_cleanups()
{
    run_all_cleanups();
    if (!cleanups.made)
        return;
    cleanups.made = false;
    // (bounded: a destructor may make another object that has one)
    for (int round = 0; round < 8 && stopped() == Fatal::none; ++round) {
        const snakehead::gc::Status status = snakehead::gc::collect();
        if (status != snakehead::gc::Status::ok)
            gc_failed(status);
        if (cleanups.plain == nullptr && cleanups.script == nullptr)
            break;
        run_all_cleanups();
    }
}

void detail::hand_over_cleanups() noexcept
{
    for (Cleanup** list : {&cleanups.plain, &cleanups.script})
        while (Cleanup* const c = *list) {
            *list = c->next;
            c->next = left_cleanups.load(std::memory_order_relaxed);
            while (!left_cleanups.compare_exchange_weak(c->next, c, std::memory_order_release, std::memory_order_relaxed)) {
            }
        }
}

namespace {
std::atomic<bool> program_holds{false};   // gc.disable(), of all the program's threads
thread_local bool in_job = false;
void tell_allocator() noexcept
{
#if defined(SNAKEHEAD_GC_MINI)
    snakehead::gc::detail::grow_first = heap::held();
#endif
}
}
void heap::hold(bool held) noexcept
{
    program_holds.store(held, std::memory_order_relaxed);
    tell_allocator();
}
namespace {
std::atomic<std::size_t> frozen_objects{0};   // (a word of the target: a Cortex-M has no atomic of 64 bits)
}
void heap::keep_frozen() noexcept
{
#if defined(SNAKEHEAD_GC_FREEZE)
    frozen_objects.store(static_cast<std::size_t>(snakehead::gc::mini::freeze()), std::memory_order_relaxed);
#else
    frozen_objects.store(static_cast<std::size_t>(heap_stats().live_objects), std::memory_order_relaxed);
#endif
}
void heap::freeze()
{
    collect();
    if (!raised())
        keep_frozen();
}
void heap::unfreeze() noexcept
{
#if defined(SNAKEHEAD_GC_FREEZE)
    snakehead::gc::mini::unfreeze();
#endif
    frozen_objects.store(0, std::memory_order_relaxed);
}
Int heap::frozen() noexcept { return Int(static_cast<std::int64_t>(frozen_objects.load(std::memory_order_relaxed))); }
bool heap::held() noexcept { return !in_job && program_holds.load(std::memory_order_relaxed); }

detail::JobCollections::JobCollections() noexcept : was_in_job_(in_job)
{
    in_job = true;
    tell_allocator();
}
detail::JobCollections::~JobCollections()
{
    in_job = was_in_job_;
    tell_allocator();
}

static void collector_step();

void shadow::step()
{
    collector_step();
    // (where every frame is rooted: a destructor that waits lets another thread collect)
    if (detail::cleanups_wait(false) && snakehead::gc::unrooted_frames() == ctx().rooted_depth) [[unlikely]]
        detail::run_cleanups(false);
}

namespace {
// A collection at a safe point, where every frame under way is rooted: the mini collector scans no stack for it
struct RootsKnown {
#if defined(SNAKEHEAD_GC_MINI)
    // (but in a job: it runs on its caller's thread, whose C++ holds the Future it is of, and there is one heap)
    RootsKnown() { snakehead::gc::mini::set_roots_known(&snakehead::gc::current_heap() == &snakehead::gc::default_heap()); }
    ~RootsKnown() { snakehead::gc::mini::set_roots_known(false); }
#else
    RootsKnown() {}
#endif
    RootsKnown(const RootsKnown&) = delete;
    RootsKnown& operator=(const RootsKnown&) = delete;
};
}  // namespace

static void collector_step()
{
#if defined(SNAKEHEAD_PAUSE_REPORT)
    const detail::Timed timed(detail::Pause::step);
#endif
    const std::uint32_t depth = snakehead::gc::unrooted_frames();
#if defined(SNAKEHEAD_THREADS)
    if (threading::pass_wanted())
        threading::at_safe_point();
    if (threading::stop_wanted())
        threading::stopping_point(depth == ctx().rooted_depth);
#endif
    if (depth != ctx().rooted_depth) {
        // (under a rooted entry the step stays due: a method that allocates and declines at each
        // call would else put it off for ever)
        if (ctx().rooted_depth == ~std::uint32_t{0})   // (no rooted entry)
            snakehead::gc::postpone_step();
        else
            snakehead::gc::decline_step();
        return;
    }
    if (heap::held() && !whole_collection_asked) [[unlikely]] {
        snakehead::gc::postpone_step();
        return;
    }
#if defined(SNAKEHEAD_GC_STRESS_STEPS) && !defined(SNAKEHEAD_GC_MINI)
    // With SNAKEHEAD_GC_STRESS, the marks by steps in place of whole ones: a few steps at every safe point, each of which marks one object or
    // sweeps one page, so that nearly every store of the program is one beside a mark; and each mark is checked by a whole one as it
    // ends (Status::mark_missed). What the write barrier leaves out is found so: a whole collection never sees a store.
    snakehead::gc::set_unrooted_frames(0);
    snakehead::gc::set_test_mode(true);
    const detail::PauseTimer pause;
    const bool whole = whole_collection_asked;
    whole_collection_asked = false;
    snakehead::gc::Status status = whole ? snakehead::gc::collect() : snakehead::gc::collect_step();
    for (int i = 1; i < 6 && !whole && (status == snakehead::gc::Status::ok || status == snakehead::gc::Status::cross_heap); ++i)   // (more than a statement allocates, or no mark would end)
        status = snakehead::gc::collect_step();
    snakehead::gc::set_test_mode(false);   // (a shared cycle marks regions too)
    if (status == snakehead::gc::Status::cross_heap)   // (a job that its caller's thread runs has its frames, of its own heap, on that thread's stack)
        status = snakehead::gc::Status::ok;
#elif defined(SNAKEHEAD_GC_STRESS)
    // The stress mode: a whole collection at every safe point while the heap is small (4 MiB
    // live); past that, once a quarter of what is live was allocated since the last one, so that a
    // program that builds a large heap (a chain of a million objects) stays linear.
    static thread_local std::uint64_t stressed_at = 0;
    const std::uint64_t live = snakehead::gc::stats().live_bytes;
    if (live > (std::uint64_t{4} << 20) && snakehead::gc::allocated_bytes() - stressed_at < live / 4)
        return;
    stressed_at = snakehead::gc::allocated_bytes();
    snakehead::gc::set_unrooted_frames(0);
    const detail::PauseTimer pause;
    const snakehead::gc::Status status = snakehead::gc::collect();
#else
    const bool whole = whole_collection_asked;
    if (!whole && !snakehead::gc::step_due()) {
        snakehead::gc::decline_step();
        return;
    }
    const detail::PauseTimer pause;
    snakehead::gc::set_unrooted_frames(0);
    const RootsKnown roots_known;
    whole_collection_asked = false;
#if defined(SNAKEHEAD_PAUSE_REPORT)
    detail::Timed region(detail::Pause::region);
#endif
#if defined(SNAKEHEAD_THREADS)
    // (one time for the thread's own heap and the shared one)
    const std::int64_t until = threading::step_until();
    const snakehead::gc::Status status = whole ? snakehead::gc::collect() : snakehead::gc::collect_paced(threading::region_share(until));
#else
    const snakehead::gc::Status status = whole ? snakehead::gc::collect() : snakehead::gc::collect_paced(step_ns);
#endif
#if defined(SNAKEHEAD_PAUSE_REPORT)
    region.end();
#endif
#endif
    snakehead::gc::set_unrooted_frames(depth);
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
#if defined(SNAKEHEAD_THREADS)
#if defined(SNAKEHEAD_GC_STRESS)
    const std::int64_t until = threading::step_until();
#endif
    threading::shared_step(until);
#endif
}

namespace {
// A call of the collector's by the host, timed: dropped where it had nothing to do. False when script
// code runs.
template <class F>
bool host_step(F&& f)
{
    detail::PauseTimer pause;
    const std::uint64_t before = snakehead::gc::stats().collections;
    const bool under_way = detail::collecting();
    const snakehead::gc::Status status = f();
    if (status == snakehead::gc::Status::not_idle || (!under_way && !detail::collecting() && snakehead::gc::stats().collections == before))
        pause.drop();
    if (status == snakehead::gc::Status::not_idle)
        return false;
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
    return true;
}
#if defined(SNAKEHEAD_THREADS)
// What is left of a step for the shared heap, of the thread that runs script code. Without it nobody would collect that in a
// program whose host takes the steps: the thread's own heap is never due at a safe point then, which is
// where a thread gives the shared one its time.
void shared_part(std::int64_t until)
{
    if (threading::current() == nullptr || snakehead::gc::now_ns() >= until)
        return;
    detail::PauseTimer pause;
    const bool under_way = detail::collecting();
    threading::shared_step(until);
    if (!under_way && !detail::collecting())
        pause.drop();
}
#endif
}  // namespace

bool collect_step()
{
    if (!host_step([] { return snakehead::gc::collect_step(); }))
        return false;
#if defined(SNAKEHEAD_THREADS)
    shared_part(threading::step_until());
#endif
    close_dropped_generators();
    check_low_memory();
    return true;
}

bool collect_within(std::int64_t ns)
{
#if defined(SNAKEHEAD_THREADS)
    const std::int64_t until = snakehead::gc::now_ns() + ns;
    if (!host_step([until] { return snakehead::gc::collect_within(threading::region_share(until)); }))
        return false;
    shared_part(until);
#else
    if (!host_step([ns] { return snakehead::gc::collect_within(ns); }))
        return false;
#endif
    close_dropped_generators();
    check_low_memory();
    return true;
}

bool collect_for(Int us)
{
    expect_clear();
    // (a frame's rest that is spent already gives nothing; more than an hour is an hour)
    constexpr std::int64_t hour = 3'600'000'000;
    const std::int64_t ns = us <= Int(0) ? 0 : (us < hour ? us.value() : hour) * 1000;
    const std::uint32_t depth = snakehead::gc::unrooted_frames();
    if (depth != ctx().rooted_depth)
        return false;
    if (ns > 0) {
#if defined(SNAKEHEAD_THREADS)
        const std::int64_t until = snakehead::gc::now_ns() + ns;
#endif
        snakehead::gc::set_unrooted_frames(0);
        const RootsKnown roots_known;
        (void)host_step([ns] { return snakehead::gc::collect_within(ns); });
        snakehead::gc::set_unrooted_frames(depth);
#if defined(SNAKEHEAD_THREADS)
        shared_part(until);
#endif
    }
    if (!safepoint()) [[unlikely]]   // (it may take a while: KeyboardInterrupt, as a sleep's)
        return false;
    return !detail::collecting();
}

static std::size_t close_handed_over(std::size_t& budget);
void heap::collect()
{
    expect_clear();
    const std::uint32_t depth = snakehead::gc::unrooted_frames();
    if (depth != ctx().rooted_depth) {
        request_collection();
        return;
    }
    {
#if defined(SNAKEHEAD_THREADS)
        // the shared heap first, its sweep too, which the steps would do: the thread's own collection then
        // frees the objects of its pages that were shared and are dead
        if (threading::current() != nullptr) {
            const detail::PauseTimer pause;
            if (threading::collect_shared())
                while (!snakehead::gc::shared_sweep(64) && !threading::stop_wanted()) {
                }
        }
#endif
        snakehead::gc::set_unrooted_frames(0);
        const RootsKnown roots_known;
        (void)host_step([] { return snakehead::gc::collect(); });
        snakehead::gc::set_unrooted_frames(depth);
    }
    std::size_t unbounded = ~std::size_t{0};
    (void)close_handed_over(unbounded);   // (the generators dropped inside a try or a with: their cleanups run here)
    if (detail::cleanups_wait(false))
        detail::run_cleanups(false);   // (the files let go of, closed)
    static_cast<void>(safepoint());   // (it may take a while: KeyboardInterrupt, as a sleep's)
}

bool collect()
{
    detail::PauseTimer pause;
    const snakehead::gc::Status status = snakehead::gc::collect();
    if (status == snakehead::gc::Status::not_idle)
        pause.drop();
    if (status == snakehead::gc::Status::not_idle)
        return false;
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
#if defined(SNAKEHEAD_THREADS)
    if (threading::current() != nullptr)
        (void)threading::collect_shared();
    else
#endif
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    shared_boundary(false);
#endif
    pause.end();
    close_dropped_generators();
    check_low_memory();
    return true;
}

namespace {

// A dropped generator's close (SPEC.md 5.2 A8): under a host entry of its own, at depth 0. After
// a fatal error none runs (4.4): the generator is only marked finished, so that it is freed.
const snakehead::gc::Type* foreign_type = nullptr;
void (*foreign_close)(snakehead::gc::Object*, bool) = nullptr;

void close_dropped(snakehead::gc::Object* o)
{
    if (o->type == foreign_type && foreign_type != nullptr) {
        foreign_close(o, stopped() == Fatal::none);
        return;
    }
    // (only generators set the keep test: keep_suspended)
    auto* g = static_cast<IteratorBase*>(static_cast<Object*>(o));
    if (stopped() != Fatal::none) {
        g->state = -1;
        return;
    }
    auto close = [g] { g->close_dropped(); };
    (void)enter(close);   // (close_generator reports what its cleanups raise as ignored)
    g->state = -1;
}

}  // namespace

void detail::close_kept(snakehead::gc::Object* o, bool run)
{
    if (run || o->type == foreign_type)
        close_dropped(o);
    else
        static_cast<IteratorBase*>(static_cast<Object*>(o))->state = -1;
}

// The handed-over generators taken: each closed while `budget` lasts (counted down), then only
// marked finished, so that they are freed. How many were taken.
static std::size_t close_handed_over(std::size_t& budget)
{
    std::size_t n = 0;
    while (snakehead::gc::Object* o = snakehead::gc::take_kept()) {
        if (budget > 0) {
            budget -= 1;
            close_dropped(o);
        } else if (o->type == foreign_type && foreign_type != nullptr) {
            foreign_close(o, false);
        } else {
            static_cast<IteratorBase*>(static_cast<Object*>(o))->state = -1;
        }
        n += 1;
    }
    return n;
}

void set_generator_closer(const snakehead::gc::Type* type, void (*close)(snakehead::gc::Object* o, bool run))
{
    foreign_type = type;
    foreign_close = close;
}

std::size_t close_dropped_generators()
{
    if (snakehead::gc::unrooted_frames() != 0)
        return 0;
    std::size_t unbounded = ~std::size_t{0};
    const std::size_t n = close_handed_over(unbounded);
    detail::run_all_cleanups();
    return n;
}

#if defined(SNAKEHEAD_GC_MINI)
// Clears the C stack below the caller, where the program's dead frames may still hold a
// generator's address that the mini collector scans conservatively (a dropped generator would
// then be closed a collection late, out of CPython's order).
[[gnu::noinline]] static void scrub_stack()
{
#if defined(SNAKEHEAD_MCU)
    volatile unsigned char pad[1024];
#else
    volatile unsigned char pad[16384];
#endif
    for (auto& b : pad)
        b = 0;
}
#endif

#if defined(SNAKEHEAD_THREADS)
void detail::close_unreached_generators()
{
    std::size_t suspended = 0;
    for (std::size_t i = 0; snakehead::gc::next_keeper(i) != nullptr;)
        suspended += 1;
    // (bounded as close_suspended_generators below)
    for (std::size_t budget = 2 * suspended; budget > 0 && stopped() == Fatal::none;) {
        const bool under_way = snakehead::gc::marking();   // (as in close_all_suspended below)
        const snakehead::gc::Status status = snakehead::gc::collect();
        if (status != snakehead::gc::Status::ok)
            gc_failed(status);
        if (close_handed_over(budget) == 0 && !under_way)
            break;
    }
}
#endif

static void close_all_suspended();

void close_suspended_generators()
{
    if (snakehead::gc::unrooted_frames() != 0 || stopped() != Fatal::none)
        return;
    close_all_suspended();
    // (the generators first: their cleanups may use what a destructor would take away)
    detail::run_all_cleanups();
    if (detail::end_cleanups != nullptr)
        detail::end_cleanups();
}

static void close_all_suspended()
{
    // Bounded: at most twice as many closes as there are generators suspended in a cleanup now
    // (each one, and as many as their cleanups make), as CPython's finalization goes one level
    // past what is left (SPEC.md 8.1 item 1); one made beyond that is not closed.
    std::size_t suspended = 0;
    for (std::size_t i = 0; snakehead::gc::next_keeper(i) != nullptr;)
        suspended += 1;
    if (suspended == 0)
        return;   // none suspended where a cleanup waits: no collection
    std::size_t budget = 2 * suspended;
    // What nothing reaches any more (a finished function's locals) first, as CPython closes them
    // when they are dropped: each collection hands those over, and one that another dropped
    // generator holds waits for the next collection, after its holder was closed.
    while (budget > 0 && stopped() == Fatal::none) {
        const std::uint64_t before = snakehead::gc::stats().collections;
        // (a mark under way ends in this collection, and keeps what was dropped since it began: another follows)
        const bool under_way = snakehead::gc::marking();
#if defined(SNAKEHEAD_GC_MINI)
        scrub_stack();
#endif
        const snakehead::gc::Status status = snakehead::gc::collect();
        if (status != snakehead::gc::Status::ok)
            gc_failed(status);
        if (snakehead::gc::stats().collections == before || (close_handed_over(budget) == 0 && !under_way))
            break;
    }
    // Then what is still reached (module globals), in the order they were made, as CPython's
    // finalization clears a module's names in the order they were bound.
    detail::finalizing_globals = true;
    for (std::size_t i = 0; budget > 0 && stopped() == Fatal::none;) {
        snakehead::gc::Object* o = snakehead::gc::next_keeper(i);
        if (o == nullptr)
            break;
        budget -= 1;
        close_dropped(o);
    }
    detail::finalizing_globals = false;
}

void gc_test_mode(bool on)
{
    snakehead::gc::set_test_mode(on);
}

HeapStats heap_stats()
{
    return snakehead::gc::stats();
}

// -- the low-memory warning (SPEC.md 4.3) --------------------------------------------------

namespace {
// The host's setting, one for the process (set before script code or jobs run); the marks
// checked so far and whether the callback runs, per thread (each heap is a thread's).
struct LowMemory {
    std::uint64_t limit = 0;
    double fraction = 1.0;
    LowMemoryFn fn = nullptr;
    void* data = nullptr;
};
LowMemory low_memory;
thread_local std::uint64_t seen_collections = 0;
thread_local bool in_low_memory = false;   // a callback that collects does not call itself again
}  // namespace

MemoryFigures memory_figures()
{
    const snakehead::gc::Stats st = snakehead::gc::stats();
    MemoryFigures f;
    f.live_bytes = st.live_bytes;
    f.in_use = st.live_bytes + snakehead::gc::allocated_since_mark() + st.spare_bytes;
    f.limit = low_memory.limit;
    f.collections = st.collections;
#if defined(SNAKEHEAD_THREADS)
    f.shared_bytes = snakehead::gc::shared_live() + snakehead::gc::shared_since_cycle();
    f.shared_collections = snakehead::gc::shared_stats().cycles;
#endif
#if defined(SNAKEHEAD_GC_MINI)
    // (the mini collector collects inside an allocation too, which no PauseTimer sees, and times itself)
    const snakehead::gc::mini::Figures own = snakehead::gc::mini::figures();
    f.last_pause_ns = static_cast<std::int64_t>(own.last_pause_us) * 1000;
    f.longest_pause_ns = (std::max)(longest_pause, static_cast<std::int64_t>(own.longest_pause_us) * 1000);
#else
    f.last_pause_ns = last_pause;
    f.longest_pause_ns = longest_pause;
#endif
    return f;
}

Int heap::live_bytes() { return static_cast<std::int64_t>(memory_figures().live_bytes); }
Int heap::used_bytes() { return static_cast<std::int64_t>(memory_figures().in_use); }
Int heap::collections() { return static_cast<std::int64_t>(memory_figures().collections); }
Int heap::shared_bytes() { return static_cast<std::int64_t>(memory_figures().shared_bytes); }
Int heap::shared_collections() { return static_cast<std::int64_t>(memory_figures().shared_collections); }
double heap::last_pause() { return static_cast<double>(memory_figures().last_pause_ns) / 1000.0; }
double heap::longest_pause() { return static_cast<double>(memory_figures().longest_pause_ns) / 1000.0; }

void set_low_memory(std::uint64_t limit, double fraction, LowMemoryFn fn, void* data)
{
    if (!(fraction > 0.0))   // (a nan too)
        fraction = 1.0;
    low_memory = LowMemory{limit, fraction > 1.0 ? 1.0 : fraction, fn, data};
}

bool check_low_memory()
{
    if (snakehead::gc::unrooted_frames() != 0 || in_low_memory)
        return false;
    const snakehead::gc::Stats st = snakehead::gc::stats();
    if (st.collections == seen_collections)
        return false;   // no mark finished since the last check
    seen_collections = st.collections;
    const LowMemory l = low_memory;
    if (l.fn == nullptr || l.limit == 0 || static_cast<double>(st.live_bytes) <= l.fraction * static_cast<double>(l.limit))
        return false;
    in_low_memory = true;
    l.fn(memory_figures(), l.data);
    in_low_memory = false;
    seen_collections = snakehead::gc::stats().collections;   // (the marks the callback ran are checked)
    return true;
}

// Int against C++ integers compares as integers, never through double (each compiler that
// builds the runtime checks it here): 2**53 and 2**53 + 1 differ, the int64 limits hold, and
// an unsigned 64-bit operand above 2**63 - 1 is above every Int. (With big integers the limits
// are big words, made when the program runs: tests/runtime/int_word.cpp checks the same there.)
#if SNAKEHEAD_INT_BITS == 64
namespace {
constexpr std::int64_t two53 = std::int64_t(1) << 53;
constexpr std::int64_t int64_max = 0x7fffffffffffffffLL;
constexpr std::int64_t int64_min = -int64_max - 1;
static_assert(!(Int(two53) == two53 + 1) && Int(two53) != two53 + 1 && Int(two53) < two53 + 1);
static_assert(!(two53 + 1 == Int(two53)) && two53 + 1 != Int(two53) && two53 + 1 > Int(two53));
static_assert(Int(two53 + 1) > two53 && Int(two53 + 1) >= two53 && !(Int(two53 + 1) <= two53));
static_assert(Int(int64_max) == int64_max && Int(int64_max) > int64_max - 1 && int64_max - 1 < Int(int64_max));
static_assert(Int(int64_min) == int64_min && Int(int64_min) < int64_min + 1 && int64_min <= Int(int64_min));
static_assert(Int(-two53 - 1) < -two53 && -two53 > Int(-two53 - 1) && Int(-1) != -2 && Int(-1) == -1);
static_assert(Int(0) == 0 && Int(1) != 0 && Int(1) == true && Int(0) == false && true > Int(0));
static_assert(Int(int64_max) < 0x8000000000000000ULL && 0x8000000000000000ULL > Int(int64_max));
static_assert(Int(int64_max) != 0x8000000000000000ULL && Int(int64_max) == 0x7fffffffffffffffULL);
static_assert(Int(-1) < 0xffffffffffffffffULL && Int(-1) != 0xffffffffffffffffULL && !(Int(-1) >= 0ULL));
static_assert(Int(-1) < std::size_t(0) && Int(3) == std::size_t(3) && std::uint32_t(4000000000u) == Int(std::int64_t{4000000000}));
static_assert(Int(-1) < 0u && Int(-128) == std::int8_t(-128) && Int(255) == std::uint8_t(255));
}  // namespace
#endif

namespace detail {

// a / b correctly rounded to double (round half to even), for when |a| or |b|
// exceeds 2^53: long division on the magnitudes until the quotient has 55
// significant bits, then one rounding with the remainder as the sticky bit.
// The quotient lies within [2^-63, 2^63], so it never overflows or goes subnormal.
double truediv_rounded(std::int64_t a, std::int64_t b)
{
    return truediv_magnitudes(magnitude_(a), magnitude_(b), (a < 0) != (b < 0));
}

// n / d (d > 0) correctly rounded, the same long division; d may exceed 2^63 (a u64), so the
// remainder is doubled only when 2r cannot overflow (r < d - r)
double truediv_magnitudes(std::uint64_t n, std::uint64_t d, bool negative)
{
    if (n == 0)
        return negative ? -0.0 : 0.0;
    if (n <= std::uint64_t(1) << 53 && d <= std::uint64_t(1) << 53) {
        const double q = static_cast<double>(n) / static_cast<double>(d);
        return negative ? -q : q;
    }
    const auto bits = [](std::uint64_t v) {
        int count = 0;
        for (; v != 0; v >>= 1)
            ++count;
        return count;
    };
    std::uint64_t q = n / d, r = n % d;
    int exponent = 0;
    while (bits(q) < 55) {
        q <<= 1;
        if (r >= d - r) {   // 2r >= d, without forming 2r
            r -= d - r;
            q |= 1;
        } else
            r <<= 1;
        --exponent;
    }
    const int shift = bits(q) - 53;
    std::uint64_t mantissa = q >> shift;
    const std::uint64_t rest = q & ((std::uint64_t(1) << shift) - 1);
    const std::uint64_t half = std::uint64_t(1) << (shift - 1);
    if (rest > half || (rest == half && (r != 0 || (mantissa & 1) != 0)))
        ++mantissa;
    const double result = std::ldexp(static_cast<double>(mantissa), exponent + shift);
    return negative ? -result : result;
}
}  // namespace detail

// -- sum() of floats ----------------------------------------------------------------------

namespace {
// Neumaier's compensated sum from f over xs[from:], as CPython's builtin_sum_impl adds floats
double neumaier(const list<double>& xs, std::int64_t from, double f)
{
    double c = 0.0;
    for (std::int64_t i = from; i < xs.size().value(); ++i) {
        const double x = xs.unchecked(i);
        const double t = f + x;
        if (std::fabs(f) >= std::fabs(x))
            c += (f - t) + x;
        else
            c += (x - t) + f;
        f = t;
    }
    // keeps the sign of a negative zero, and an infinite or overflowed sum from becoming nan
    if (c != 0.0 && std::isfinite(c))
        f += c;
    return f;
}
}  // namespace

double list_fsum(const list<double>& xs, double start) { return neumaier(xs.stable(), 0, start); }

// -- slices ------------------------------------------------------------------------------

SliceRange slice_range(Bound start, Bound stop, Int step_, std::int64_t n)
{
    std::int64_t step = step_.clamped();
    constexpr std::int64_t max = INT64_MAX;
    if (step < -max)
        step = -max;   // so that -step does not overflow, as CPython clamps it
    std::int64_t a = start.given ? start.value : (step < 0 ? max : 0);
    std::int64_t b = stop.given ? stop.value : (step < 0 ? INT64_MIN : max);
    const auto adjust = [n, step](std::int64_t& i) {
        if (i < 0) {
            i += n;
            if (i < 0)
                i = step < 0 ? -1 : 0;
        } else if (i >= n) {
            i = step < 0 ? n - 1 : n;
        }
    };
    adjust(a);
    adjust(b);
    std::int64_t count = 0;
    if (step < 0) {
        if (b < a)
            count = (a - b - 1) / (-step) + 1;
    } else if (a < b) {
        count = (b - a - 1) / step + 1;
    }
    if (count <= 1 && (step > 2 || step < -2))
        step = step < 0 ? -2 : 2;   // (one position: a loop that adds the step after it stays in 64 bits)
    return {a, step, count};
}

}  // namespace snakehead

namespace {
struct CLowMemory {
    snakehead_low_memory_fn fn = nullptr;
    void* data = nullptr;
};
CLowMemory c_low_memory;
void call_c_low_memory(const snakehead::MemoryFigures& f, void*)
{
    c_low_memory.fn(f.live_bytes, f.in_use, f.limit, c_low_memory.data);
}
}  // namespace

extern "C" void snakehead_set_low_memory(unsigned long long limit, double fraction, snakehead_low_memory_fn fn, void* data)
{
    c_low_memory = CLowMemory{fn, data};
    snakehead::set_low_memory(limit, fraction, fn != nullptr ? &call_c_low_memory : nullptr, nullptr);
}

extern "C" void snakehead_heap_info(struct snakehead_heap_info* out)
{
    const snakehead::MemoryFigures f = snakehead::memory_figures();
    out->live_bytes = f.live_bytes;
    out->used_bytes = f.in_use;
    out->collections = f.collections;
    out->shared_bytes = f.shared_bytes;
    out->shared_collections = f.shared_collections;
    out->last_pause_ns = f.last_pause_ns;
    out->longest_pause_ns = f.longest_pause_ns;
}

extern "C" int snakehead_collect_within(long long ns) { return snakehead::collect_within(ns) ? 1 : 0; }

extern "C" void snakehead_memory_figures(unsigned long long* live_bytes, unsigned long long* in_use, unsigned long long* limit)
{
    const snakehead::MemoryFigures f = snakehead::memory_figures();
    *live_bytes = f.live_bytes;
    *in_use = f.in_use;
    *limit = f.limit;
}

#ifdef SNAKEHEAD_INT_SIZE_NAME   // the int's size for the linker (int.hpp)
extern "C" const char SNAKEHEAD_INT_SIZE_NAME = 0;
#endif
#ifdef SNAKEHEAD_THREADS_NAME   // and how it is built with threads (lock.hpp)
extern "C" const char SNAKEHEAD_THREADS_NAME = 0;
#if defined(SNAKEHEAD_THREADS)
extern "C" const char SNAKEHEAD_SHARES_NAME = 0;
#endif
#endif
