// SPDX-License-Identifier: MIT
// Snakehead runtime: the threads of `threading` (SPEC.md 5.3 T1, T4, T5), in a program built with
// SNAKEHEAD_THREADS (one that imports threading; stdlib/threading.py is the Python side). What
// is in a program without it is only the two empty names at the end.
//
// - A thread is a region (snakehead/gc/shared.hpp): a Record holds its heap, its Context and its
//   state. What it is given, and what it stores where another thread can reach it, is promoted
//   (T7); its end hands its pages over to the shared space (snakehead::gc::hand_over).
// - The shared heap is collected with every thread stopped (T5; docs/design/threads-gc.md): at
//   a stopping point of compiled code (snakehead::shadow::step), or blocked (Blocked below) with
//   what it holds in roots. A stop is withdrawn, never waited out, when a thread that holds
//   references in no root blocks or arrives.
// - Blocked is for every wait of the runtime a thread may be in for long: a lock, a join, a
//   sleep, input(). A blocked thread needs no waking to be collected; it goes on only once a stop
//   under way is over.
#pragma once

#include "core.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::threading {

#if defined(SNAKEHEAD_THREADS)

struct Record;

// The calling thread's record: the program's main thread's or a started thread's; null on any
// other (a job's worker, a host's thread).
Record* current() noexcept;

// The program's main entry begins (run_main): the calling thread is the main one.
void open_main();
// The same of a thread that a host made, before it touches an object the first time (its first entry, its first Handle): it has a heap of
// its own from there on, whose objects are handed over when the thread ends.
void open_other();
// Its end: waits for every thread to end, as CPython's threading._shutdown does. False: Ctrl+C cut
// the wait short, and threads are running yet.
bool wait_all();
// What wait_all() runs first, on the main thread: one function, given once (stdlib/concurrent/futures/thread.py
// tells its idle threads to end).
SNAKEHEAD_RAISES void at_end(fn<void()> run);
// The cores this process may run on (os.process_cpu_count()), at least 1.
Int usable_cores() noexcept;
// Then, before the program ends under those threads: what C code asked for (snakehead_when_cut_short:
// the open files' unwritten bytes, stdlib/snakehead_system_build.py)
void cut_short() noexcept;

// -- the stop --

// A stop is asked for: tested at every stopping point.
inline bool stop_wanted() noexcept
{
    return (detail::interrupt_state.load(std::memory_order_relaxed) & detail::interrupt_stop) != 0;
}
// A stopping point of the calling thread: where a stop is asked for, waits until it is over, or,
// when a frame under way holds references in no root (`rooted` false), withdraws it.
void stopping_point(bool rooted) noexcept;
// Memory outside the heap that views read with no lock (snakehead::views) is given back in three steps: no view shows
// it any more, wait_for_readers(), and it is unmapped. A view's read has no safe point between the test of its place and
// the load, so a thread that was at a safe point, or in a wait, since the first step reads no more of it. Its callers
// are at a point where the thread may wait. Nobody is stopped, and roots do not matter.
// A thread that comes to no safe point (a long C function; with interrupt-checks = false a loop that neither allocates nor waits) is
// waited for as long. False: a request to interrupt came first, which this thread is to take, and nothing is known.
[[nodiscard]] bool wait_for_readers() noexcept;
// The same for who closes an open list (lock.hpp), in the middle of an operation: every other thread was at a safe point since, or in a wait,
// so that it uses no element that it found before. What this thread holds is in no root, so a stop waits for it meanwhile.
void wait_for_uses() noexcept;
// Whether all threads that use the heap are known, and use it between safe points alone.
bool may_open() noexcept;
inline bool pass_wanted() noexcept
{
    return (detail::interrupt_state.load(std::memory_order_relaxed) & detail::interrupt_pass) != 0;
}
// The calling thread is at a safe point: said where pass_wanted().
void at_safe_point() noexcept;
// Every other thread stopped, a whole shared cycle, the threads let go. False when the stop was
// withdrawn, or another thread's came first (this one then stopped for it). At a stopping point.
bool collect_shared();
// A safe point's work, its thread's own region's and the shared heap's together, has one budget of time:
// when it is over (nanoseconds of the clock), and what of it is the region's.
std::int64_t step_until() noexcept;
std::int64_t region_share(std::int64_t until) noexcept;
// The shared heap's part (rooted): a part of its marking or its sweep, a cycle when one is due.
void shared_step(std::int64_t until);

// The calling thread is in a wait, from here to the end of the scope.
class Blocked {
public:
    Blocked() noexcept;
    ~Blocked();
    Blocked(const Blocked&) = delete;
    Blocked& operator=(const Blocked&) = delete;

private:
    Record* r_;
};
}  // namespace snakehead::threading
SNAKEHEAD_EXPORT namespace snakehead {
// For a host, around what takes long and touches nothing of the program's (drawing, the wait for the screen, a sleep), outside every
// entry: the thread neither reads nor makes an object, a Handle included, until the scope ends, and the heap that threads
// share is collected without it meanwhile.
class HostWaits {
public:
    SNAKEHEAD_INLINE HostWaits() noexcept {}

private:
    threading::Blocked blocked_;
};
}  // namespace snakehead
SNAKEHEAD_EXPORT namespace snakehead::threading {

// The program's code called from inside a wait (a C function's callback), from here to the end of the
// scope: the thread runs, once no stop is under way, and is in its wait again afterwards. Nothing where the
// thread is in no wait.
class Unblocked {
public:
    Unblocked() noexcept;
    ~Unblocked();
    Unblocked(const Unblocked&) = delete;
    Unblocked& operator=(const Unblocked&) = delete;

private:
    Record* r_;
};

// A job run on the calling thread, from before its heap is current to the end of the scope: whether
// what the thread held before it is in roots is asked of the thread's own heap, here.
class Aside {
public:
    Aside() noexcept;
    ~Aside();
    Aside(const Aside&) = delete;
    Aside& operator=(const Aside&) = delete;

private:
    bool was_;
};

// What the stops took, for the tests and the benchmarks (nanoseconds).
struct PauseStats {
    std::uint64_t stops = 0;
    std::uint64_t withdrawn = 0;
    std::uint64_t total_ns = 0;     // from the request to the threads let go
    std::uint64_t longest_ns = 0;
    std::uint64_t wait_ns = 0;      // of total_ns, until every thread was stopped
    std::uint64_t longest_wait_ns = 0;
    std::uint64_t longest_full_ns = 0;    // the whole mark in one stop (collect_shared)
    std::uint64_t longest_begin_ns = 0;   // the two of a mark the threads make beside their work
    std::uint64_t longest_end_ns = 0;
    std::uint64_t cycles = 0;             // such marks
    std::uint64_t marked_in_stop = 0;     // regions whose own mark was left to the last stop
};
PauseStats pause_stats() noexcept;
#if defined(SNAKEHEAD_PAUSE_REPORT)
// (for the benchmarks, bench/threads: on stderr at the program's end)
void report_pauses();
#endif

// -- what threading.py is written on --

// A word of a Python object used as the state of a wait: an int field of it.
using Word = std::atomic<std::conditional_t<snakehead::detail::word_bits == 32, std::int32_t, std::int64_t>>;
inline Word& word_of(Int& field) noexcept
{
    static_assert(sizeof(Word) == sizeof(Int) && alignof(Word) == alignof(Int));
    return reinterpret_cast<Word&>(field);
}

namespace detail {
// The calling thread was stopped by a fatal error, and its host goes on: the locks it holds are anyone's.
void holder_stopped() noexcept;
void start(Object* thread, Word& started, Word& ident, Word& done, const str& name, fn<void()> run);
bool acquire(Word& w, bool blocking, double timeout, bool interruptible = true);
void release(Word& w);
bool wait_done(Word& done, double timeout);
// A claim that one thread at a time has, on a word of an object: waits for it (false: with
// KeyboardInterrupt pending), and lets it go.
inline bool claim(Word& w) { return acquire(w, true, -1.0); }
inline void unclaim(Word& w) { release(w); }
}  // namespace detail

// The object of a reference generated code holds in a local or, under threads = "racy", reads in
// place out of a field.
template <class T>
T* object_of(T* p) noexcept { return p; }
template <class T>
T* object_of(const snakehead::gc::Ref<T>& p) noexcept { return p.get(); }

// What a thread waits on is in a frame of its own while it waits: the caller may have it as a temporary alone (`L.acquire()`
// of a module variable L), and another thread may give the variable another object meanwhile.
template <class T>
using WaitedOn = snakehead::shadow::Kept<T*>;

// threading.Lock's: its state is the field _state (0 free; bit 0 held, bit 1 waited for, above them the number of who holds
// it: a thread that a fatal error stopped lets go of nothing, and who waits takes over what it held).
// acquire: false when it was not taken (not blocking, or the time ran out), or with
// KeyboardInterrupt pending. timeout < 0: none.
template <class L>
SNAKEHEAD_RAISES bool lock_acquire(const L& lock, bool blocking, double timeout)
{
    auto* const l = object_of(lock);
    const WaitedOn<std::remove_pointer_t<decltype(l)>> kept(l);
    return detail::acquire(word_of(l->_state), blocking, timeout);
}
// The lock again after a wait that gave it up: nothing cuts it short.
template <class L>
void lock_restore(const L& lock)
{
    auto* const l = object_of(lock);
    const WaitedOn<std::remove_pointer_t<decltype(l)>> kept(l);
    (void)detail::acquire(word_of(l->_state), true, -1.0, false);
}
// release: RuntimeError pending when it is not held
template <class L>
SNAKEHEAD_RAISES void lock_release(const L& lock)
{
    detail::release(word_of(object_of(lock)->_state));
}
template <class L>
bool lock_locked(const L& lock)
{
    return word_of(object_of(lock)->_state).load(std::memory_order_acquire) != 0;
}

// threading.Thread's: run() on a new thread, whose end sets the field _done (1). One caller has the
// start (the field _started, 0 to 1), the others RuntimeError; _ident is set before the thread runs.
template <class T>
SNAKEHEAD_RAISES void thread_start(const T& thread, const str& name, fn<void()> run)
{
    auto* const t = object_of(thread);
    detail::start(t, word_of(t->_started), word_of(t->_ident), word_of(t->_done), name, run);
}
// Whether it ended (false: the time ran out, or KeyboardInterrupt is pending).
template <class T>
SNAKEHEAD_RAISES bool thread_join(const T& thread, double timeout)
{
    auto* const t = object_of(thread);
    const WaitedOn<std::remove_pointer_t<decltype(t)>> kept(t);
    return detail::wait_done(word_of(t->_done), timeout);
}
template <class T>
bool thread_done(const T& thread)
{
    return word_of(object_of(thread)->_done).load(std::memory_order_acquire) != 0;
}
// The import of a module (its initialisation's static): the thread whose begin() gives true runs
// the module's top and calls end(); another one's waits for that, and gives false once it has run.
// False at once on the thread that is running it, and where waiting would close a circle of threads
// that wait for each other's modules: those see the module as far as it has come, as in CPython.
class Import {
public:
    bool begin()
    {
        return state_.load(std::memory_order_acquire) != run && begin_slow();
    }
    // `ran`: false when the top raised; the next import runs it again.
    void end(bool ran);

private:
    static constexpr std::uint8_t fresh = 0, running = 1, run = 2;
    bool begin_slow();
    std::atomic<std::uint8_t> state_{fresh};
    Record* owner_ = nullptr;   // (while it runs; under the imports' lock)
    std::int64_t owner_number_ = 0;   // (as a lock's holder)
};

// A number of the calling thread's own, never 0 (threading.get_ident()).
Int get_ident();

// What an operation of a file that reads holds (stdlib/io.py): the fields _held (a lock's state) and
// _holder (the thread that has it). claim: waits for it, a try first; false on the thread that has it
// already, whose signal handler uses the file again.
template <class F>
bool claim(const F& file)
{
    auto* const f = object_of(file);
    Int own = get_ident();
    const std::int64_t me = word_of(own).load(std::memory_order_relaxed);
    if (!detail::acquire(word_of(f->_held), false, 0.0, false)) [[unlikely]] {
        if (word_of(f->_holder).load(std::memory_order_relaxed) == me)
            return false;
        const WaitedOn<std::remove_pointer_t<decltype(f)>> kept(f);
        (void)detail::acquire(word_of(f->_held), true, -1.0, false);
    }
    word_of(f->_holder).store(me, std::memory_order_relaxed);
    return true;
}
template <class F>
void unclaim(const F& file)
{
    auto* const f = object_of(file);
    Int none = 0;
    word_of(f->_holder).store(word_of(none).load(std::memory_order_relaxed), std::memory_order_relaxed);
    detail::release(word_of(f->_held));
}
// The same for a few statements that raise and wait for nothing (no handler runs in them, so the
// thread is not noted): claim_now is false at once where another thread has the file.
template <class F>
SNAKEHEAD_INLINE bool claim_now(const F& file)
{
    Int is_free = 0, is_held = 1;
    std::int64_t was = word_of(is_free).load(std::memory_order_relaxed);
    return word_of(object_of(file)->_held).compare_exchange_strong(was, word_of(is_held).load(std::memory_order_relaxed),
                                                                   std::memory_order_acquire, std::memory_order_relaxed);
}
template <class F>
SNAKEHEAD_INLINE void unclaim_now(const F& file)
{
    detail::release(word_of(object_of(file)->_held));
}

#else   // a program without threads
}
SNAKEHEAD_EXPORT namespace snakehead {
class HostWaits {
public:
    SNAKEHEAD_INLINE HostWaits() noexcept {}
};
}
SNAKEHEAD_EXPORT namespace snakehead::threading {

#if defined(SNAKEHEAD_VM_THREADS)
// The register VM's threads, of which one runs at a time (runtime/vm/threads.inc): the others may during a wait. Null until
// the program starts one. wait_begins: false where the calling thread is none of them, or is in a wait already.
inline constinit bool (*wait_begins)() noexcept = nullptr;
inline constinit void (*wait_ends)() noexcept = nullptr;
inline constinit void (*turn_wanted)() noexcept = nullptr;   // (at a safe point: interrupt_turn)
inline constinit bool (*in_wait)() noexcept = nullptr;
inline constinit std::int64_t (*thread_here)() noexcept = nullptr;
inline Int get_ident() { return Int(thread_here != nullptr ? thread_here() : std::int64_t{1}); }
class Blocked {
public:
    Blocked() noexcept : waits_(wait_begins != nullptr && wait_begins()) {}
    ~Blocked()
    {
        if (waits_)
            wait_ends();
    }
    Blocked(const Blocked&) = delete;
    Blocked& operator=(const Blocked&) = delete;

private:
    bool waits_;
};
// The program's code called from inside a wait: with the turn, from here to the end of the scope
class Unblocked {
public:
    Unblocked() noexcept : waited_(in_wait != nullptr && in_wait())
    {
        if (waited_)
            wait_ends();
    }
    ~Unblocked()
    {
        if (waited_)
            wait_begins();
    }
    Unblocked(const Unblocked&) = delete;
    Unblocked& operator=(const Unblocked&) = delete;

private:
    bool waited_;
};
#else
struct Blocked {
    inline Blocked() noexcept {}
};
struct Unblocked {
    inline Unblocked() noexcept {}
};
#endif
struct Aside {
    inline Aside() noexcept {}
};
template <class F>
SNAKEHEAD_INLINE bool claim(const F&) { return true; }
template <class F>
SNAKEHEAD_INLINE void unclaim(const F&) {}
template <class F>
SNAKEHEAD_INLINE bool claim_now(const F&) { return true; }
template <class F>
SNAKEHEAD_INLINE void unclaim_now(const F&) {}

#endif

}  // namespace snakehead::threading
