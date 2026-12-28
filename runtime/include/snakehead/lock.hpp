// SPDX-License-Identifier: MIT
// Snakehead runtime: the lock of one operation on a shared object (SPEC.md 5.3 T7), and the reads
// and writes of a shared object's fields. Included by core.hpp, before the containers, not on its
// own.
//
// In a program that imports threading (built with SNAKEHEAD_THREADS), each operation of a
// container, and each read and store of a field, is atomic, as in CPython. An object that is not
// promoted is reached by one thread and takes no lock: Locked asks the collector for the
// object's lock byte (snakehead::gc::lock_byte), which only a promoted one has. In any other
// program, and under --threads=racy (SNAKEHEAD_THREADS_RACY, T2), Locked is empty and a field is
// read as it is.
//
// The rule of a lock: while a Locked lives, no user code runs, nothing is raised, no safe point is passed, and no other lock is
// taken but the second of a LockedPair. A fatal error (no memory for a list that grows) lets
// go of what its thread holds (held_locks), so that the object stays usable by the others.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// Whether no other thread reaches a container, where a loop that shares nothing asked before it
// (unshared(); Analysis.find_asks): the last argument of an operation in it, which then asks no more.
struct Asked {
    bool unshared = false;
};

#if defined(SNAKEHEAD_THREADS)
inline constexpr bool atomic_operations = true;

namespace detail {
// (the values of snakehead/gc/shared.hpp, whose collector takes the byte too: threads.cpp checks it)
using LockWord = std::uint32_t;
inline constexpr LockWord lock_free = 0, lock_held = 1, lock_waited = 2, lock_state = 3, lock_count = 4;
SNAKEHEAD_COLD void lock_wait(std::atomic<LockWord>& b) noexcept;   // threads.cpp
// (a read without the lock that met a change: a pause that grows with the tries)
SNAKEHEAD_COLD void read_again_after(int tries) noexcept;
SNAKEHEAD_COLD void lock_wake(std::atomic<LockWord>& b) noexcept;
// A lock this thread holds, in the frame of the operation that took it, and the one it took before:
// what a fatal error inside the operation (the heap ran out) lets go (drop_held_locks).
struct HeldLock {
    std::atomic<LockWord>* b;
    HeldLock* before;
};
inline constinit thread_local HeldLock* held_locks = nullptr;
SNAKEHEAD_INLINE void lock_acquire(std::atomic<LockWord>& b) noexcept
{
    LockWord was = b.load(std::memory_order_relaxed);
    if ((was & lock_state) != lock_free || !b.compare_exchange_strong(was, was | lock_held, std::memory_order_acquire, std::memory_order_relaxed)) [[unlikely]]
        lock_wait(b);
}
SNAKEHEAD_INLINE void lock_release(std::atomic<LockWord>& b, LockWord counted) noexcept
{
    const LockWord free = (b.load(std::memory_order_relaxed) & ~lock_state) + counted;
    if ((b.exchange(free, std::memory_order_release) & lock_state) == lock_waited) [[unlikely]]
        lock_wake(b);
}
// While one thread is there an object's lock is not taken: nobody would look at it (snakehead::gc::one_thread_left(),
// which becomes false in a call that makes the second thread, a Thread's start() or a host's begin_sharing() and
// Handle::share(): so inside no operation that found it true).
void others_come() noexcept;   // threads.cpp: a host's threads may be there from now on
bool others_came() noexcept;
SNAKEHEAD_INLINE void lock_take(HeldLock& h) noexcept
{
    if (snakehead::gc::one_thread_left()) {
        h.b = nullptr;   // (nothing to let go)
        return;
    }
    lock_acquire(*h.b);
    h.before = held_locks;
    held_locks = &h;
}
// (the last one taken)
SNAKEHEAD_INLINE void lock_drop(HeldLock& h) noexcept
{
    held_locks = h.before;
    lock_release(*h.b, lock_count);
}
// The same after an operation that changed nothing: the count stays, and a read without the lock that
// was under way holds.
SNAKEHEAD_INLINE void lock_drop_unchanged(HeldLock& h) noexcept
{
    held_locks = h.before;
    lock_release(*h.b, 0);
}

// A read without the lock (docs/design/threads-gc.md section 10) looks at the count before and after, and
// has to do it again when a change came between. Of an object that is written all the time most
// reads fail, and the lock is the shorter way: each thread notes of the last object it failed on how
// that goes, and takes its lock for a while when too many did. (The thread's own, not a note beside the
// lock: that would be one more write to the line they all ask for.)
struct FailedReads {
    const std::atomic<LockWord>* of;
    std::int32_t failed;   // the failures, less the reads that went well since
    std::int32_t locked;   // the reads still to be made with the lock
};
inline constinit thread_local FailedReads failed_reads = {};
// (a failure worth two, four or sixteen reads that go well was no better with many writes, and worse with one in ten)
inline constexpr std::int32_t most_failures = 32, reads_with_lock = 256;
SNAKEHEAD_INLINE bool read_with_lock(const std::atomic<LockWord>* b) noexcept
{
    FailedReads& f = failed_reads;
    if (f.of != b || f.locked == 0) [[likely]]
        return false;
    --f.locked;
    return true;
}
inline void read_failed(const std::atomic<LockWord>* b) noexcept
{
    FailedReads& f = failed_reads;
    if (f.of != b)
        f = {b, 0, 0};
    if (++f.failed >= most_failures)
        f = {b, most_failures / 2, reads_with_lock};
}
SNAKEHEAD_INLINE void read_went_well(const std::atomic<LockWord>* b) noexcept
{
    FailedReads& f = failed_reads;
    if (f.of == b && --f.failed <= 0) [[unlikely]]
        f = {};
}
// Before a fatal error's jump to the host entry: no Locked that it leaves is destroyed.
inline void drop_held_locks() noexcept
{
    while (held_locks != nullptr)
        lock_drop(*held_locks);
}
// Under --threads=racy the program keeps its own threads apart, and the collector alone has to be kept out of
// a change: an operation that changes a container asks this in place of "may another thread reach it", and is the plain
// one but while a shared cycle marks. (That begins and ends in a stop, and no thread stops inside an operation, so
// the answer holds to the operation's end. An operation that only reads asks nothing: the collector only reads too.)
// (A plain read of the flag: it is written while every thread is stopped alone, which orders it, so the C++ compiler may
// ask once for several operations between two safe points.)
#if defined(SNAKEHEAD_THREADS_RACY)
SNAKEHEAD_INLINE bool apart_now() noexcept
{
    static_assert(sizeof(std::atomic<bool>) == sizeof(bool));
    return *reinterpret_cast<const bool*>(&snakehead::gc::detail::shared_marking);
}
#else
SNAKEHEAD_INLINE constexpr bool apart_now() noexcept { return true; }
#endif
// The lock of the object p points into, or null: no other thread can be at it.
template <class T>
SNAKEHEAD_INLINE std::atomic<LockWord>* lock_of(const T* p) noexcept
{
    if (!apart_now()) [[likely]]
        return nullptr;
    if constexpr (requires { typename T::in_container; }) {
        return snakehead::gc::lock_byte(container_of(p));
    } else if constexpr (std::is_base_of_v<snakehead::gc::Object, T>) {
        if (!snakehead::gc::shared_at(p)) [[likely]]
            return nullptr;
    } else if (one_thread_yet()) {
        return nullptr;
    }
    return snakehead::gc::lock_byte(p);
}
// Whether another thread may reach the object p points into.
// (T: a heap class, whose header answers, or whatever lies inside an object)
template <class T>
SNAKEHEAD_INLINE bool shared_now(const T* p) noexcept
{
    if (!apart_now()) [[likely]]
        return false;
    if constexpr (requires { typename T::in_container; })
        return snakehead::gc::shared_at(container_of(p));
    else if constexpr (!std::is_base_of_v<snakehead::gc::Object, T>)
        if (one_thread_yet())
            return false;
    return snakehead::gc::shared_at(p);
}
// The same before an operation that only reads: under racy no other thread is changing the object.
template <class T>
SNAKEHEAD_INLINE bool shared_for_read([[maybe_unused]] const T* p) noexcept
{
#if defined(SNAKEHEAD_THREADS_RACY)
    return false;
#else
    return shared_now(p);
#endif
}
// Under racy, before a change made in place: whether it has to go the way of a shared object, as a cycle marks. (Otherwise a
// shared container shows itself empty, and the change finds out by that: HeapVec, Hides.)
template <class T>
SNAKEHEAD_INLINE bool marked_now([[maybe_unused]] const T* p) noexcept
{
#if defined(SNAKEHEAD_THREADS_RACY)
    return shared_now(p);
#else
    return false;
#endif
}
// The lock of a module variable of several words, which is in no heap: one of a few, by address.
std::atomic<LockWord>& global_lock(const void* p) noexcept;
}  // namespace detail

// The lock of the object p points into (its start, or a member's address), while it lives.
class Locked {
public:
    template <class T>
    SNAKEHEAD_INLINE explicit Locked(const T* p, Asked asked = {}) noexcept : held_{asked.unshared ? nullptr : detail::lock_of(p), nullptr}
    {
        if (held_.b != nullptr) [[unlikely]]
            detail::lock_take(held_);
    }
    SNAKEHEAD_INLINE ~Locked()
    {
        if (held_.b != nullptr) [[unlikely]]
            detail::lock_drop(held_);
    }
    Locked(const Locked&) = delete;
    Locked& operator=(const Locked&) = delete;

    // Whether it is held here: the object is shared, and more than one thread may be there
    SNAKEHEAD_INLINE bool taken() const noexcept { return held_.b != nullptr; }

private:
    detail::HeldLock held_;
};
// The same, for an operation that only reads.
#if defined(SNAKEHEAD_THREADS_RACY)
class LockedRead {
public:
    SNAKEHEAD_INLINE explicit LockedRead(const void*, Asked = {}) noexcept {}
};
#else
class LockedRead {
public:
    template <class T>
    SNAKEHEAD_INLINE explicit LockedRead(const T* p, Asked asked = {}) noexcept : held_{asked.unshared ? nullptr : detail::lock_of(p), nullptr}
    {
        if (held_.b != nullptr) [[unlikely]]
            detail::lock_take(held_);
    }
    SNAKEHEAD_INLINE ~LockedRead()
    {
        if (held_.b != nullptr) [[unlikely]]
            detail::lock_drop_unchanged(held_);
    }
    LockedRead(const LockedRead&) = delete;
    LockedRead& operator=(const LockedRead&) = delete;

private:
    detail::HeldLock held_;
};

#endif
// The locks of two objects, in address order; one when they are the same object.
class LockedPair {
public:
    template <class A, class B>
    SNAKEHEAD_INLINE LockedPair(const A* a, const B* b) noexcept
        : a_{detail::lock_of(a), nullptr}, b_{detail::lock_of(b), nullptr}
    {
        if (a_.b == b_.b)
            b_.b = nullptr;
        if (a_.b != nullptr && b_.b != nullptr && b_.b < a_.b)
            std::swap(a_.b, b_.b);
        if (a_.b != nullptr)
            detail::lock_take(a_);
        if (b_.b != nullptr)
            detail::lock_take(b_);
    }
    SNAKEHEAD_INLINE ~LockedPair()
    {
        if (b_.b != nullptr)
            detail::lock_drop(b_);
        if (a_.b != nullptr)
            detail::lock_drop(a_);
    }
    LockedPair(const LockedPair&) = delete;
    LockedPair& operator=(const LockedPair&) = delete;

private:
    detail::HeldLock a_, b_;
};
namespace detail {
void timed_change(const void* p) noexcept;   // (threads.cpp: gc::before_change, a pause where it is long)
// The object p points into, just locked, is about to change: while the shared heap is being
// marked, the collector first notes what it refers to (snakehead::gc::before_change).
SNAKEHEAD_INLINE void changing(const void* p) noexcept
{
    if (snakehead::gc::shared_mark_under_way()) [[unlikely]] {
        timed_change(p);
    }
}
}  // namespace detail
// The same, for an operation that changes the object in more than a value or two. One that adds
// values, or replaces or removes some, takes Locked and calls dropping() (core.hpp) for what goes, and
// has what moves over the place a trace has come to shaded (list<T>::moving_down, rearranging()).
class LockedWrite : public Locked {
public:
    template <class T>
    SNAKEHEAD_INLINE explicit LockedWrite(const T* p) noexcept : Locked(p)
    {
        if (detail::apart_now() && snakehead::gc::shared_at(p)) [[unlikely]]   // (locked or not: a mark may be under way)
            detail::changing(p);
    }
};
// a is changed, b only read.
class LockedPairWrite : public LockedPair {
public:
    template <class A, class B>
    SNAKEHEAD_INLINE LockedPairWrite(const A* a, const B* b) noexcept : LockedPair(a, b)
    {
        if (detail::apart_now() && snakehead::gc::shared_at(a)) [[unlikely]]
            detail::changing(a);
    }
};
#else
inline constexpr bool atomic_operations = false;
namespace detail {
inline void drop_held_locks() noexcept {}
inline constexpr bool shared_now(const void*) noexcept { return false; }
inline constexpr bool apart_now() noexcept { return false; }
inline constexpr bool shared_for_read(const void*) noexcept { return false; }
inline constexpr bool marked_now(const void*) noexcept { return false; }
}  // namespace detail
class Locked {
public:
    SNAKEHEAD_INLINE explicit Locked(const void*, Asked = {}) noexcept {}
};
class LockedPair {
public:
    SNAKEHEAD_INLINE LockedPair(const void*, const void*) noexcept {}
};
using LockedWrite = Locked;
using LockedRead = Locked;
using LockedPairWrite = LockedPair;
#endif

}  // namespace snakehead

// How the program is built with threads, for the linker: names that say it, as of the int's size (int.hpp), which
// the runtime defines (core.cpp) and each object of the header form refers to. A host's library
// compiled another way would lay out a list, or take an object's lock, as the rest of the program does not.
// (the texts hold no comma: a linker option's value on Windows, which link.exe refuses with one)
#if defined(SNAKEHEAD_NO_MODULES) && !defined(SNAKEHEAD_MCU)
#if !defined(SNAKEHEAD_THREADS)
#define SNAKEHEAD_THREADS_NAME snakehead_program_does_not_import_threading
#define SNAKEHEAD_THREADS_TEXT "threading is not imported"
#elif defined(SNAKEHEAD_THREADS_ALONE)
#define SNAKEHEAD_THREADS_NAME snakehead_program_imports_threading_and_starts_no_thread
#define SNAKEHEAD_THREADS_TEXT "threading is imported but no thread started"
#elif defined(SNAKEHEAD_THREADS_RACY)
#define SNAKEHEAD_THREADS_NAME snakehead_option_threads_racy
#define SNAKEHEAD_THREADS_TEXT "--threads=racy"
#else
#define SNAKEHEAD_THREADS_NAME snakehead_option_threads_atomic
#define SNAKEHEAD_THREADS_TEXT "--threads=atomic"
#endif
#if defined(SNAKEHEAD_HOST_KEEPS)
#define SNAKEHEAD_SHARES_NAME snakehead_build_without_host_shares
#define SNAKEHEAD_SHARES_TEXT "False"
#else
#define SNAKEHEAD_SHARES_NAME snakehead_build_with_host_shares
#define SNAKEHEAD_SHARES_TEXT "True"
#endif
extern "C" const char SNAKEHEAD_THREADS_NAME;
#if defined(SNAKEHEAD_THREADS)
extern "C" const char SNAKEHEAD_SHARES_NAME;
#endif
#if defined(_MSC_VER)
#pragma detect_mismatch("snakehead --threads", SNAKEHEAD_THREADS_TEXT)
#if defined(SNAKEHEAD_THREADS)
#pragma detect_mismatch("snakehead build(host_shares=)", SNAKEHEAD_SHARES_TEXT)
#endif
#else
#if defined(__ELF__) && defined(__has_attribute)
#if __has_attribute(retain)
[[gnu::retain]]   // (or --gc-sections drops it, and with it the check)
#endif
#endif
[[gnu::used]] static const char* const snakehead_threads_wanted[] = {
    &SNAKEHEAD_THREADS_NAME,
#if defined(SNAKEHEAD_THREADS)
    &SNAKEHEAD_SHARES_NAME,
#endif
};
#endif
#endif
