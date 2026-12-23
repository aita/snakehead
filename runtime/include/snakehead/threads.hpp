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
// Its end: waits for every thread to end, as CPython's threading._shutdown does.
void wait_all();

// -- the stop --

// A stop is asked for: tested at every stopping point.
inline bool stop_wanted() noexcept
{
    return (detail::interrupt_state.load(std::memory_order_relaxed) & detail::interrupt_stop) != 0;
}
// A stopping point of the calling thread: where a stop is asked for, waits until it is over, or,
// when a frame under way holds references in no root (`rooted` false), withdraws it.
void stopping_point(bool rooted) noexcept;
// Every other thread stopped, a whole shared cycle, the threads let go. False when the stop was
// withdrawn, or another thread's came first (this one then stopped for it). At a stopping point.
bool collect_shared();
// The shared heap's part of a safe point (rooted): a part of its sweep, a cycle when one is due.
void shared_step();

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
// the time a thread spent in one safe point, a wait for a stop's end included
void note_step(std::uint64_t ns) noexcept;
// the time one change of a shared object took to shade what it refers to
void note_change(std::uint64_t ns) noexcept;
#endif

// -- what threading.py is written on --

// A word of a Python object used as the state of a wait: an int field of it.
using Word = std::atomic<std::int64_t>;
inline Word& word_of(Int& field) noexcept
{
    static_assert(sizeof(Word) == sizeof(Int) && alignof(Word) == alignof(Int));
    return reinterpret_cast<Word&>(field);
}

namespace detail {
Int start(Object* thread, Word& done, const str& name, fn<void()> run);
bool acquire(Word& w, bool blocking, double timeout);
void release(Word& w);
bool wait_done(Word& done, double timeout);
}  // namespace detail

// The object of a reference generated code holds in a local or, under --threads=racy, reads in
// place out of a field.
template <class T>
T* object_of(T* p) noexcept { return p; }
template <class T>
T* object_of(const snakehead::gc::Ref<T>& p) noexcept { return p.get(); }

// threading.Lock's: its state is the field _state (0 free, 1 held, 2 held and waited for).
// acquire: false when it was not taken (not blocking, or the time ran out), or with
// KeyboardInterrupt pending. timeout < 0: none.
template <class L>
SNAKEHEAD_RAISES bool lock_acquire(const L& lock, bool blocking, double timeout)
{
    return detail::acquire(word_of(object_of(lock)->_state), blocking, timeout);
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

// threading.Thread's: run() on a new thread, whose end sets the field _done (1); its ident.
template <class T>
SNAKEHEAD_RAISES Int thread_start(const T& thread, const str& name, fn<void()> run)
{
    return detail::start(object_of(thread), word_of(object_of(thread)->_done), name, run);
}
// Whether it ended (false: the time ran out, or KeyboardInterrupt is pending).
template <class T>
SNAKEHEAD_RAISES bool thread_join(const T& thread, double timeout)
{
    return detail::wait_done(word_of(object_of(thread)->_done), timeout);
}
template <class T>
bool thread_done(const T& thread)
{
    return word_of(object_of(thread)->_done).load(std::memory_order_acquire) != 0;
}
// A number of the calling thread's own, never 0 (threading.get_ident()).
Int get_ident();

#else   // a program without threads

struct Blocked {
    inline Blocked() noexcept {}
};

#endif

}  // namespace snakehead::threading
