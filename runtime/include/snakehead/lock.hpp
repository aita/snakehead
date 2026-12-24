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
// The rule of a lock: while a Locked lives, no user code runs, nothing is raised and nothing
// faults (a jump would leave the lock taken), no safe point is passed, and no other lock is
// taken but the second of a LockedPair. A fault all the same (no memory for a list that grows) lets
// go of what its thread holds (held_locks), so that the object stays usable by the others.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// Whether no other thread reaches a container, where a loop that shares nothing asked before it
// (unshared(); Analysis.find_asks): the last argument of an operation in it, which then asks no more.
struct Asked {
    bool unshared = false;
};

#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
inline constexpr bool atomic_operations = true;

namespace detail {
// (the values of snakehead/gc/shared.hpp, whose collector takes the byte too: threads.cpp checks it)
using LockWord = std::uint32_t;
inline constexpr LockWord lock_free = 0, lock_held = 1, lock_waited = 2, lock_state = 3, lock_count = 4;
SNAKEHEAD_COLD void lock_wait(std::atomic<LockWord>& b) noexcept;   // threads.cpp
// (a read without the lock that met a change: a pause that grows with the tries)
SNAKEHEAD_COLD void read_again_after(int tries) noexcept;
SNAKEHEAD_COLD void lock_wake(std::atomic<LockWord>& b) noexcept;
// The locks this thread holds, the last one taken last: a LockedPair's two, one more for each level
// of containers that a comparison goes into (a list of lists sorted). Past the array they are
// counted alone.
struct HeldLocks {
    static constexpr std::uint32_t most = 16;
    std::uint32_t n;
    std::atomic<LockWord>* at[most];
};
inline constinit thread_local HeldLocks held_locks = {};
SNAKEHEAD_INLINE void lock_take(std::atomic<LockWord>& b) noexcept
{
    LockWord was = b.load(std::memory_order_relaxed);
    if ((was & lock_state) != lock_free || !b.compare_exchange_strong(was, was | lock_held, std::memory_order_acquire, std::memory_order_relaxed)) [[unlikely]]
        lock_wait(b);
    HeldLocks& held = held_locks;
    if (held.n < HeldLocks::most) [[likely]]
        held.at[held.n] = &b;
    ++held.n;
}
// (the last one taken)
SNAKEHEAD_INLINE void lock_drop(std::atomic<LockWord>& b) noexcept
{
    --held_locks.n;
    const LockWord free = (b.load(std::memory_order_relaxed) & ~lock_state) + lock_count;
    if ((b.exchange(free, std::memory_order_release) & lock_state) == lock_waited) [[unlikely]]
        lock_wake(b);
}
// The same after an operation that changed nothing: the count stays, and a read without the lock that
// was under way holds.
SNAKEHEAD_INLINE void lock_drop_unchanged(std::atomic<LockWord>& b) noexcept
{
    --held_locks.n;
    const LockWord free = b.load(std::memory_order_relaxed) & ~lock_state;
    if ((b.exchange(free, std::memory_order_release) & lock_state) == lock_waited) [[unlikely]]
        lock_wake(b);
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
// On a fault's way out, before the jump: no Locked that it leaves is destroyed.
inline void drop_held_locks() noexcept
{
    if (held_locks.n > HeldLocks::most) [[unlikely]]
        held_locks.n = HeldLocks::most;
    while (held_locks.n != 0)
        lock_drop(*held_locks.at[held_locks.n - 1]);
}
// Whether another thread may reach the object p points into.
SNAKEHEAD_INLINE bool shared_now(const void* p) noexcept { return snakehead::gc::shared_at(p); }
// The lock of a module variable of several words, which is in no heap: one of a few, by address.
std::atomic<LockWord>& global_lock(const void* p) noexcept;
}  // namespace detail

// The lock of the object p points into (its start, or a member's address), while it lives.
class Locked {
public:
    SNAKEHEAD_INLINE explicit Locked(const void* p, Asked asked = {}) noexcept : b_(asked.unshared ? nullptr : snakehead::gc::lock_byte(p))
    {
        if (b_ != nullptr) [[unlikely]]
            detail::lock_take(*b_);
    }
    SNAKEHEAD_INLINE ~Locked()
    {
        if (b_ != nullptr) [[unlikely]]
            detail::lock_drop(*b_);
    }
    Locked(const Locked&) = delete;
    Locked& operator=(const Locked&) = delete;

    // (the object is shared, and its lock taken)
    SNAKEHEAD_INLINE bool taken() const noexcept { return b_ != nullptr; }

private:
    std::atomic<detail::LockWord>* b_;
};
// The same, for an operation that only reads.
class LockedRead {
public:
    SNAKEHEAD_INLINE explicit LockedRead(const void* p, Asked asked = {}) noexcept : b_(asked.unshared ? nullptr : snakehead::gc::lock_byte(p))
    {
        if (b_ != nullptr) [[unlikely]]
            detail::lock_take(*b_);
    }
    SNAKEHEAD_INLINE ~LockedRead()
    {
        if (b_ != nullptr) [[unlikely]]
            detail::lock_drop_unchanged(*b_);
    }
    LockedRead(const LockedRead&) = delete;
    LockedRead& operator=(const LockedRead&) = delete;

private:
    std::atomic<detail::LockWord>* b_;
};

// The locks of two objects, in address order; one when they are the same object.
class LockedPair {
public:
    SNAKEHEAD_INLINE LockedPair(const void* a, const void* b) noexcept
        : a_(snakehead::gc::lock_byte(a)), b_(snakehead::gc::lock_byte(b))
    {
        if (a_ == b_)
            b_ = nullptr;
        if (a_ != nullptr && b_ != nullptr && b_ < a_)
            std::swap(a_, b_);
        if (a_ != nullptr)
            detail::lock_take(*a_);
        if (b_ != nullptr)
            detail::lock_take(*b_);
    }
    SNAKEHEAD_INLINE ~LockedPair()
    {
        if (b_ != nullptr)
            detail::lock_drop(*b_);
        if (a_ != nullptr)
            detail::lock_drop(*a_);
    }
    LockedPair(const LockedPair&) = delete;
    LockedPair& operator=(const LockedPair&) = delete;

private:
    std::atomic<detail::LockWord>* a_;
    std::atomic<detail::LockWord>* b_;
};
namespace detail {
#if defined(SNAKEHEAD_PAUSE_REPORT)
void timed_change(const void* p) noexcept;
#endif
// The object p points into, just locked, is about to change: while the shared heap is being
// marked, the collector first notes what it refers to (snakehead::gc::before_change).
SNAKEHEAD_INLINE void changing(const void* p) noexcept
{
    if (snakehead::gc::shared_mark_under_way()) [[unlikely]] {
#if defined(SNAKEHEAD_PAUSE_REPORT)
        timed_change(p);   // (threads.cpp)
#else
        snakehead::gc::before_change(p);
#endif
    }
}
}  // namespace detail
// The same, for an operation that changes the object in more than a value or two. One that adds
// values, or replaces or removes one, takes Locked and calls dropping() (core.hpp) for what goes and
// shifting() before elements move.
class LockedWrite : public Locked {
public:
    SNAKEHEAD_INLINE explicit LockedWrite(const void* p) noexcept : Locked(p)
    {
        if (taken()) [[unlikely]]
            detail::changing(p);
    }
};
// a is changed, b only read.
class LockedPairWrite : public LockedPair {
public:
    SNAKEHEAD_INLINE LockedPairWrite(const void* a, const void* b) noexcept : LockedPair(a, b)
    {
        if (snakehead::gc::lock_byte(a) != nullptr) [[unlikely]]
            detail::changing(a);
    }
};
#else
inline constexpr bool atomic_operations = false;
namespace detail {
inline void drop_held_locks() noexcept {}
inline constexpr bool shared_now(const void*) noexcept { return false; }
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
