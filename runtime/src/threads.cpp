// SPDX-License-Identifier: MIT
#if defined(SNAKEHEAD_THREADS)   // only in a program that imports threading
// Snakehead runtime: threads (threads.hpp; SPEC.md 5.3 T1, T4, T5, T7).
//
// - **Records.** One per thread that runs the program's code: the main thread's, and one for each
//   thread started, from its start() until its region was handed over. They are linked in the
//   World, whose one lock guards the list, the threads' states and the stop. It is taken where a
//   thread starts, ends, blocks or stops: never by an operation of the program that does not wait.
// - **The states.** running; blocked (Blocked: a wait), its references in roots or not; stopped
//   (at a stopping point, a stop under way). A thread leaves blocked only while no stop is under
//   way.
// - **The stop.** The thread that asks sets the stop and its bit of interrupt_state, waits until no
//   other thread runs, does the work, and lets them go. A thread that blocks, or passes a stopping
//   point, with references in no root withdraws the stop instead: waiting for it could deadlock
//   (a key function that waits for a Lock whose holder is stopped). The next one is asked for
//   once more was promoted.
// - **The parking lot.** What a thread waits for is a word of an object: a Lock's state, a
//   Thread's end, an object's lock byte. The waiters are in a table by the word's address, so an
//   object needs no lock of the system's, and nothing to free.
#ifndef SNAKEHEAD_IN_MODULE
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <pthread.h>
#endif
#if defined(__linux__)
#include <linux/membarrier.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif

#include "snakehead/any.hpp"
#include "snakehead/str.hpp"
#include "snakehead/threads.hpp"
#endif

#include "fault_state.hpp"
#include "message.hpp"
#include "pauses.hpp"

// (the runtime's own macros do not cross a module's boundary)
#if defined(_MSC_VER) && !defined(__clang__)
#define SNK_APART __declspec(noinline)
#else
#define SNK_APART [[gnu::cold]] [[gnu::noinline]]
#endif

namespace snakehead {
namespace {
// (the processor told that this is a loop that waits)
inline void spin_pause() noexcept
{
#if defined(__x86_64__) || defined(__i386__)
    __builtin_ia32_pause();
#elif defined(__aarch64__) && !defined(_MSC_VER)
    __asm__ volatile("yield");
#endif
}
}  // namespace
}  // namespace snakehead

#if defined(SNAKEHEAD_PAUSE_REPORT)
#define SNK_TIMED(name, cause) snakehead::detail::Timed name(snakehead::detail::Pause::cause)
#define SNK_TIMED_ENDS(name, how) name.how()
#else
#define SNK_TIMED(name, cause) static_cast<void>(0)
#define SNK_TIMED_ENDS(name, how) static_cast<void>(0)
#endif

namespace snakehead::threading {

namespace {

using Clock = std::chrono::steady_clock;

std::uint64_t ns_between(Clock::time_point a, Clock::time_point b)
{
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(b - a).count());
}

// blocked: what it holds is in roots, unrooted: not (a stop has to be withdrawn); claimed: blocked, and another
// thread marks its region.
enum class State : std::uint8_t { running, stopped, blocked, unrooted, claimed };

// A small int as a field of the program's holds it (a Lock's _state, a Thread's _done).
constexpr Word::value_type int_word(std::int64_t n)
{
#if SNAKEHEAD_BIGINT
    return Int(n).word();
#else
    return static_cast<Word::value_type>(n);
#endif
}

}  // namespace

struct Record {
    snakehead::gc::Heap own;                    // its region, but the main thread's
    snakehead::gc::Heap* heap = &own;
    Context* context = nullptr;                 // its thread's, once it runs
    snakehead::gc::detail::ThreadAtomic<bool>* due = nullptr;         // and what its safe points test (snakehead::gc::ask_to_stop)
    std::int64_t ident = 0;
    // what it runs, and the Thread object with the word its end sets: roots of its heap
    fn<void()> run;
    Object* thread = nullptr;
    Word* done = nullptr;
    std::string name;
    snakehead::gc::Region region;               // (the collecting thread's list)
    // Its own thread goes from running to blocked and back without the World's lock (enter_blocked, leave_blocked);
    // every other change is under it.
    std::atomic<State> state{State::running};
    std::atomic<std::uint64_t> passed{0};       // the last wait_for_readers() that it was at a safe point in
    std::atomic<bool> waits_here{false};        // in the middle of a wait for others that holds no element (WaitsHere)
    std::atomic<bool> collects{false};          // outside its entries, a host's: in a step of the shared heap's (shared_step)
    // under the World's lock:
    std::uint64_t promoted_seen = 0;            // promoted_here() at its last step (its own thread's)
    bool ending = false;                        // its region is being handed over
    bool hosts = false;                         // a thread that the host made (open_other)
    Record* imports_from = nullptr;             // the thread whose import it waits for (the imports' lock)
    Record* prev = nullptr;
    Record* next = nullptr;
};

namespace {

struct World {
    std::mutex lock;
    std::condition_variable changed;   // a thread blocked, stopped, ended, or withdrew the stop
    std::condition_variable resumed;   // the stop is over
    Record* first = nullptr;
    std::uint32_t threads = 0;         // in the list
    std::uint32_t hosts = 0;           // of them, the host's own
    bool others = false;               // a host's threads may be there as well, which are in no list
    std::atomic<bool> stopping{false};   // (written under the lock)
    bool withdrawn = false;
    std::atomic<std::uint64_t> passes{0};   // wait_for_readers() so far (written under the lock)
    std::uint32_t passes_waited = 0;        // of them, under way
    PauseStats stats;
};

World& world()
{
    static World* w = new World;       // (never destroyed: a thread may end during exit)
    return *w;
}

thread_local Record* self = nullptr;
// The thread is a host's, between two outermost entries (leave_outermost). Its record's state is `unrooted`, as it may use its heap there,
// so that a stop is withdrawn; of a thread that the host made, `blocked`: that one touches no object outside an entry.
thread_local bool outside = false;
std::atomic<std::int64_t> next_ident{1};
// No stop is asked for before this much was promoted (after one was withdrawn).
std::atomic<std::uint64_t> retry_at{0};

// A job runs on the calling thread (Aside) above frames that hold references in no root.
thread_local bool held_below = false;

// Whether what the calling thread holds is all in roots: at an idle point, or under frames that
// are all compiled code's.
bool rooted_here() noexcept
{
    if (held_below)
        return false;
    const std::uint32_t frames = snakehead::gc::unrooted_frames();
    return frames == 0 || frames == ctx().rooted_depth;
}

// (the World's lock held)
void withdraw(World& w)
{
    if (!w.stopping || w.withdrawn)
        return;
    w.withdrawn = true;
    w.changed.notify_all();
}

void link(World& w, Record* r)
{
    r->next = w.first;
    if (w.first != nullptr)
        w.first->prev = r;
    w.first = r;
    w.hosts += r->hosts ? 1 : 0;
    if (++w.threads > 1)
        snakehead::gc::several_threads_are(true);
}

void unlink(World& w, Record* r)
{
    (r->prev != nullptr ? r->prev->next : w.first) = r->next;
    if (r->next != nullptr)
        r->next->prev = r->prev;
    r->prev = r->next = nullptr;
    w.hosts -= r->hosts ? 1 : 0;
    if (--w.threads <= 1 && !w.others)
        snakehead::gc::several_threads_are(false);
}

// The two ends of a wait take the lock only while a stop or a claim is under way: a call of C that takes a few
// nanoseconds passes both (docs/design/threads-gc.md section 3). The thread writes its state and then reads
// `stopping`; who asks for a stop writes `stopping` and then reads the states; all in the one order of the
// sequentially consistent operations, so one of the two sees the other's.
// (errno is the program's C's, before the call and after it: these alone may change it)
struct SavedErrno {
    int value = errno;
    ~SavedErrno() { errno = value; }
};

SNK_APART void blocked_in_a_stop(Record& r) noexcept
{
    const SavedErrno saved;
    World& w = world();
    std::lock_guard<std::mutex> hold(w.lock);
    if (!w.stopping)
        return;
    if (r.state == State::unrooted)
        withdraw(w);
    else
        w.changed.notify_all();
}

void enter_blocked(Record& r, State state) noexcept
{
    r.state.exchange(state, std::memory_order_seq_cst);
    if (world().stopping.load(std::memory_order_seq_cst)) [[unlikely]]
        blocked_in_a_stop(r);
}

void enter_blocked(Record& r) noexcept { enter_blocked(r, rooted_here() ? State::blocked : State::unrooted); }
void enter_outside(Record& r) noexcept { enter_blocked(r, r.hosts ? State::blocked : State::unrooted); }

// (`was`: blocked or unrooted, what it goes back to while it has to wait on)
SNK_APART void leave_in_a_stop(Record& r, State was) noexcept
{
    const SavedErrno saved;
    World& w = world();
    std::unique_lock<std::mutex> hold(w.lock);
    if (r.state == State::running) {
        // It had left when it saw the stop, which may have counted it as blocked: it touched nothing since.
        r.state = was;
        if (w.stopping) {
            if (was == State::unrooted)
                withdraw(w);
            else
                w.changed.notify_all();
        }
    }
    if (w.stopping || r.state == State::claimed) {
        // (its own wait is over: from here on it stands still for the collector)
        const snakehead::detail::PauseTimer pause;
        while (w.stopping || r.state == State::claimed)
            w.resumed.wait(hold);
    }
    r.state = State::running;
}

void leave_blocked(Record& r) noexcept
{
    State was = r.state.load(std::memory_order_relaxed);
    const State before = was == State::unrooted ? State::unrooted : State::blocked;
    if (was != before || !r.state.compare_exchange_strong(was, State::running, std::memory_order_seq_cst)
        || world().stopping.load(std::memory_order_seq_cst)) [[unlikely]]
        leave_in_a_stop(r, before);
}

// A stop is over in less time than the system takes to put a thread to sleep and to wake it (some
// 50 microseconds each way): who waits for one looks again for this long first.
constexpr std::int64_t look_ns = 50'000;

void pause_a_little() noexcept
{
    for (int i = 0; i < 32; ++i)
        spin_pause();
}

// The World's lock held, its stop under way: waits until it is over.
void wait_out(World& w, std::unique_lock<std::mutex>& hold)
{
    hold.unlock();
    const Clock::time_point until = Clock::now() + std::chrono::nanoseconds(look_ns);
    while (stop_wanted() && Clock::now() < until)
        pause_a_little();
    hold.lock();
    while (w.stopping)
        w.resumed.wait(hold);
}

// While it lives this thread waits for others at a place that is no safe point (a lock that another has, a list that is closed, the
// others' stop), in no use of an open list's elements: who closes one does not wait for it.
struct WaitsHere {
    Record* const me = self;
    const bool before = me != nullptr && me->waits_here.exchange(true, std::memory_order_seq_cst);
    WaitsHere() = default;
    ~WaitsHere()
    {
        if (me != nullptr && !before)
            me->waits_here.exchange(false, std::memory_order_seq_cst);   // (and then reads what it shows: closed since)
    }
    WaitsHere(const WaitsHere&) = delete;
    WaitsHere& operator=(const WaitsHere&) = delete;
};

// Every other thread stopped: true, and the World's lock let go (no thread leaves its stop until
// resume_world()). False: another thread's stop came first, and is over; or this one was withdrawn.
bool stop_world(Record& me)
{
    const WaitsHere waits;
    World& w = world();
    std::unique_lock<std::mutex> hold(w.lock);
    if (w.stopping) {
        const State mine = me.state;
        me.state = State::stopped;
        w.changed.notify_all();
        wait_out(w, hold);
        me.state = mine;
        return false;
    }
    // (a host's thread outside its entries: nobody is asked to stop for what would be withdrawn)
    for (const Record* r = w.first; r != nullptr; r = r->next)
        if (r != &me && r->state.load(std::memory_order_seq_cst) == State::unrooted) {
            w.stats.withdrawn += 1;
            return false;
        }
    w.stopping = true;
    w.withdrawn = false;
    snakehead::gc::cut_steps(true);
    snakehead::detail::interrupt_state.fetch_or(snakehead::detail::interrupt_stop, std::memory_order_seq_cst);
    for (Record* r = w.first; r != nullptr; r = r->next)
        if (r != &me && r->due != nullptr)
            snakehead::gc::ask_to_stop(*r->due);
    const Clock::time_point until = Clock::now() + std::chrono::nanoseconds(look_ns);
    for (;;) {
        bool all = true;
        for (Record* r = w.first; r != nullptr; r = r->next) {
            if (r == &me)
                continue;
            const State state = r->state.load(std::memory_order_seq_cst);
            if (state == State::running)
                all = false;
            else if (state == State::unrooted)
                w.withdrawn = true;
        }
        if (w.withdrawn) {
            snakehead::detail::interrupt_state.fetch_and(~snakehead::detail::interrupt_stop, std::memory_order_seq_cst);
            snakehead::gc::cut_steps(false);
            w.stopping = false;
            w.stats.withdrawn += 1;
            w.resumed.notify_all();
            return false;
        }
        if (all)
            return true;
        if (Clock::now() < until) {
            hold.unlock();
            pause_a_little();
            hold.lock();
        } else {
            w.changed.wait(hold);
        }
    }
}

// What a stop was for (PauseStats).
enum class Stop : std::uint8_t { full, begin, end };

void resume_world(std::uint64_t waited, std::uint64_t total, Stop why)
{
    World& w = world();
    std::lock_guard<std::mutex> hold(w.lock);
    const std::uint32_t over = snakehead::detail::interrupt_stop
                               | (snakehead::gc::shared_mark_under_way() ? 0u : snakehead::detail::interrupt_mark);
    snakehead::detail::interrupt_state.fetch_and(~over, std::memory_order_seq_cst);
    snakehead::gc::cut_steps(false);
    w.stopping = false;
    PauseStats& s = w.stats;
    s.stops += 1;
    s.total_ns += total;
    s.wait_ns += waited;
    s.longest_ns = total > s.longest_ns ? total : s.longest_ns;
    s.longest_wait_ns = waited > s.longest_wait_ns ? waited : s.longest_wait_ns;
    std::uint64_t& longest = why == Stop::full ? s.longest_full_ns : why == Stop::begin ? s.longest_begin_ns : s.longest_end_ns;
    longest = total > longest ? total : longest;
    w.resumed.notify_all();
}

// The roots of a started thread's region.
void trace_record(Tracer& t, void* data) noexcept
{
    const auto* r = static_cast<const Record*>(data);
    trace(t, r->run);
    if (r->thread != nullptr)
        t.edge(r->thread);
    if (r->context != nullptr)
        snakehead::detail::trace_context(t, *r->context);
}

// The main thread's region is the default heap, whose root tracers ask roots_context().
void enter_region(void* data) noexcept { snakehead::detail::traced_context = static_cast<Record*>(data)->context; }
void leave_region(void*) noexcept { snakehead::detail::traced_context = nullptr; }

// -- the parking lot --------------------------------------------------------------------------

struct Waiter {
    const void* key;
    Waiter* next = nullptr;
    bool woken = false;
    std::condition_variable wake;
};

struct Bucket {
    std::mutex lock;
    Waiter* first = nullptr;
};

constexpr std::size_t buckets = 64;
Bucket* all_buckets()
{
    static Bucket* all = new Bucket[buckets];
    return all;
}
Bucket& bucket_of(const void* key)
{
    const auto a = reinterpret_cast<std::uintptr_t>(key);
    return all_buckets()[((a >> 3) ^ (a >> 9) ^ (a >> 16)) % buckets];
}

enum class Woken : std::uint8_t { woken, changed, timed_out, interrupted };

// Waits until unpark() of the key, if `word` still holds `expected`; at most until the deadline
// (with one). A thread that takes interrupts looks for one every 50 ms: a signal's handler may
// wake nobody.
// (`seen`: how many holders were stopped when the caller looked at who holds it: one more since, and it looks again)
std::atomic<std::uint32_t> holders_stopped{0};
template <class W>
Woken park(std::atomic<W>& word, W expected, const Clock::time_point* deadline, bool interruptible, const std::uint32_t* seen = nullptr)
{
    Bucket& b = bucket_of(&word);
    std::unique_lock<std::mutex> hold(b.lock);
    if (word.load(std::memory_order_acquire) != expected || (seen != nullptr && holders_stopped.load(std::memory_order_acquire) != *seen))
        return Woken::changed;
    Waiter me{&word, nullptr, false, {}};
    Waiter** at = &b.first;
    while (*at != nullptr)
        at = &(*at)->next;
    *at = &me;
    const auto leave = [&] {
        for (Waiter** p = &b.first; *p != nullptr; p = &(*p)->next)
            if (*p == &me) {
                *p = me.next;
                break;
            }
    };
    while (!me.woken) {
        if (interruptible && interrupt_pending()) {
            leave();
            return Woken::interrupted;
        }
        if (!interruptible && deadline == nullptr) {
            me.wake.wait(hold);
            continue;
        }
        const Clock::time_point now = Clock::now();
        if (deadline != nullptr && now >= *deadline) {
            leave();
            return Woken::timed_out;
        }
        Clock::time_point until = now + std::chrono::milliseconds(50);
        if (!interruptible || (deadline != nullptr && *deadline < until))
            until = *deadline;
        me.wake.wait_until(hold, until);
    }
    return Woken::woken;
}

void unpark(const void* key, bool all)
{
    Bucket& b = bucket_of(key);
    std::lock_guard<std::mutex> hold(b.lock);
    for (Waiter** p = &b.first; *p != nullptr;) {
        Waiter* w = *p;
        if (w->key != key) {
            p = &w->next;
            continue;
        }
        *p = w->next;
        w->woken = true;
        w->wake.notify_one();   // (under the lock: the waiter's frame is there until it takes it)
        if (!all)
            return;
    }
}

// Every waiter looks again at what it waits for.
void unpark_everyone()
{
    for (std::size_t i = 0; i < buckets; ++i) {
        Bucket& b = all_buckets()[i];
        std::lock_guard<std::mutex> hold(b.lock);
        while (Waiter* const w = b.first) {
            b.first = w->next;
            w->woken = true;
            w->wake.notify_one();
        }
    }
}

// -- who holds a Lock --------------------------------------------------------------------------

// The number that the thread's locks bear, given at its first one and anew after a fatal error stopped it; 0: none.
thread_local std::int64_t holder_number = 0;
std::atomic<std::int64_t> next_holder{1};
struct Stopped {
    std::mutex lock;
    std::vector<std::int64_t> numbers;
};
Stopped& stopped_holders()
{
    static Stopped* s = new Stopped;   // (never destroyed, as the World)
    return *s;
}
std::int64_t my_number() noexcept
{
    if (holder_number == 0) [[unlikely]]
        holder_number = next_holder.fetch_add(1, std::memory_order_relaxed);
    return holder_number;
}
bool was_stopped(std::int64_t number)
{
    if (holders_stopped.load(std::memory_order_acquire) == 0) [[likely]]
        return false;
    Stopped& s = stopped_holders();
    std::lock_guard<std::mutex> hold(s.lock);
    for (const std::int64_t n : s.numbers)
        if (n == number)
            return true;
    return false;
}

// -- a thread's run ---------------------------------------------------------------------------

// Its region handed over, and out of the World's list. (Running until then: no stop finds its region half handed over.)
void end_region(Record* r)
{
    World& w = world();
    {
        std::lock_guard<std::mutex> hold(w.lock);
        r->ending = true;
    }
    snakehead::gc::hand_over(r->own);
    snakehead::detail::hand_over_cleanups();
    std::lock_guard<std::mutex> hold(w.lock);
    // Out of the list before who waits in join() is woken: that is a call of the system's, in which another thread may run on
    // for long, and as long as this one counts (one_thread_left()) it would lock whatever it does. (After the store the
    // Thread may be gone: its word's address is a key alone to unpark().)
    Word* const done = r->done;
    if (done != nullptr)
        done->store(int_word(1), std::memory_order_release);
    unlink(w, r);
    if (done != nullptr)
        unpark(done, true);
    w.changed.notify_all();
}

void thread_main(Record* r)
{
    self = r;
    snakehead::set_takes_interrupts(false);   // as CPython, the main thread takes Ctrl+C
    snakehead::detail::register_kept_states();
    leave_blocked(*r);
    // (written once it runs: until then a stopped world's collector may be reading the record)
    r->context = &ctx();
    {
        // (raised as every thread's is at first: a stop asked for before this is found all the same)
        std::lock_guard<std::mutex> hold(world().lock);
        r->due = &snakehead::gc::detail::step_due;
    }
    {
        snakehead::gc::Heap::Scope in(r->own);
        const bool failed = guarded_call([r] {
            // its frames are all compiled code's (Context::rooted_depth, put back by the entry)
            ctx().rooted_depth = snakehead::gc::unrooted_frames();
            r->run();
        });
        flush_partial_lines();
        if (stopped() != Fatal::none) [[unlikely]]
            fatal_exit(stopped());   // (its report is written: no thread runs on after one)
        if (failed)
            snakehead::detail::report_thread(r->name);
        ctx().raised = nullptr;
        ctx().fault_object = nullptr;
        r->run = nullptr;
        // the generators its frames let go of, suspended where a cleanup waits (5.2 A8)
        snakehead::detail::close_unreached_generators();
        snakehead::detail::finish_cleanups();
        if (stopped() != Fatal::none) [[unlikely]]
            fatal_exit(stopped());
        ctx().raised = nullptr;
        ctx().fault_object = nullptr;
        snakehead::gc::remove_root_tracer(&trace_record, r);
    }
    end_region(r);
    self = nullptr;
    delete r;
}

// A thread's stack: the main thread's 8 MiB (toolchain.ml's stack_reserve; Linux's usual limit), not
// what the system gives by default (512 KiB on macOS, 128 KiB with musl, or `ulimit -s`). It holds the
// recursion limit's 1000 activations (SPEC.md 4.3), up to 2.4 KB each in a dev build, with
// room for what they call. It is address space: pages are committed as the stack grows.
constexpr std::size_t thread_stack = std::size_t{8} << 20;

#if defined(_WIN32)
DWORD WINAPI thread_entry(LPVOID data)
{
    thread_main(static_cast<Record*>(data));
    return 0;
}
bool start_native(Record* r)
{
    const HANDLE h = CreateThread(nullptr, thread_stack, &thread_entry, r, STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
    if (h == nullptr)
        return false;
    CloseHandle(h);
    return true;
}
#else
void* thread_entry(void* data)
{
    thread_main(static_cast<Record*>(data));
    return nullptr;
}
bool start_native(Record* r)
{
    pthread_attr_t a;
    if (pthread_attr_init(&a) != 0)
        return false;
    pthread_t t;
    const bool made = pthread_attr_setstacksize(&a, thread_stack) == 0
                      && pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED) == 0
                      && pthread_create(&t, &a, &thread_entry, r) == 0;
    pthread_attr_destroy(&a);
    return made;
}
#endif

// A wait's deadline from a timeout in seconds (negative: none).
bool deadline_after(double timeout, Clock::time_point& deadline)
{
    if (timeout < 0)
        return false;
    // (threading.py refuses one past TIMEOUT_MAX: its nanoseconds fit)
    deadline = Clock::now() + std::chrono::nanoseconds(static_cast<std::int64_t>(timeout * 1e9));
    return true;
}

}  // namespace

Record* current() noexcept { return self; }

Aside::Aside() noexcept : was_(held_below) { held_below = self != nullptr && !rooted_here(); }
Aside::~Aside() { held_below = was_; }

Blocked::Blocked() noexcept : r_(self)
{
#if defined(SNAKEHEAD_GC_STRESS)
    if (r_ != nullptr && rooted_here())
        shadow::NoStep::none_here();
#endif
    if (r_ != nullptr)
        enter_blocked(*r_);
}

Blocked::~Blocked()
{
    if (r_ != nullptr) {
        leave_blocked(*r_);
        if (outside)
            enter_outside(*r_);
    }
}

// (its own state: no other thread makes a running one blocked, or a blocked one running)
Unblocked::Unblocked() noexcept : r_(self != nullptr && self->state.load(std::memory_order_relaxed) != State::running ? self : nullptr)
{
    if (r_ != nullptr)
        leave_blocked(*r_);
}

Unblocked::~Unblocked()
{
    if (r_ != nullptr) {
        if (outside)
            enter_outside(*r_);
        else
            enter_blocked(*r_);
    }
}

void open_main()
{
    if (self != nullptr)
        return;
    auto* r = new Record;
    r->heap = &snakehead::gc::current_heap();
    r->context = &ctx();
    r->due = &snakehead::gc::detail::step_due;
    r->ident = next_ident.fetch_add(1, std::memory_order_relaxed);
    r->name = "MainThread";
    snakehead::gc::set_lock_waits(&snakehead::detail::lock_wait, &snakehead::detail::lock_wake);
    snakehead::detail::register_kept_states();
    self = r;
    World& w = world();
    std::lock_guard<std::mutex> hold(w.lock);
    link(w, r);
}

namespace {
std::atomic<void (*)()> when_cut_short{nullptr};
}
extern "C" void snakehead_when_cut_short(void (*run)()) { when_cut_short.store(run); }
void cut_short() noexcept
{
    if (void (*const run)() = when_cut_short.load())
        run();
}

namespace {
fn<void()> end_work;
std::atomic<bool> has_end_work{false};
[[maybe_unused]] const bool end_work_rooted = (snakehead::add_module_roots([](Tracer& t, void*) noexcept {
    if (has_end_work.load(std::memory_order_acquire))
        trace(t, end_work);
}, nullptr), true);
}

void at_end(fn<void()> run)
{
    open_main();
    snakehead::detail::begin_sharing();
    snakehead::detail::publish(run);   // (the main thread calls it, whichever gave it)
    end_work = run;
    has_end_work.store(true, std::memory_order_release);
}

Int usable_cores() noexcept
{
#if defined(__linux__) && defined(CPU_COUNT)
    cpu_set_t set;
    if (sched_getaffinity(0, sizeof set, &set) == 0 && CPU_COUNT(&set) > 0)
        return CPU_COUNT(&set);
#endif
    const unsigned n = std::thread::hardware_concurrency();
    return n > 0 ? static_cast<std::int64_t>(n) : 1;
}

bool wait_all()
{
    if (self == nullptr)
        return true;
    if (has_end_work.load(std::memory_order_acquire)) {
        // (what ended the program was reported)
        ctx().raised = nullptr;
        ctx().fault_object = nullptr;
        auto work = [] { end_work(); };
        (void)enter(work);
    }
    const Blocked waiting;
    World& w = world();
    std::unique_lock<std::mutex> hold(w.lock);
    while (w.threads - w.hosts > 1) {   // (a host's own threads end when it likes)
        if (interrupt_pending())
            return false;
        w.changed.wait_for(hold, std::chrono::milliseconds(50));
    }
    return true;
}

void open_other()
{
    if (self != nullptr)
        return;
    // Its end: what its heap holds goes to the shared one, and the World forgets it.
    static thread_local struct AtEnd {
        bool opened = false;
        snakehead::gc::Heap::Scope* scope = nullptr;
        ~AtEnd()
        {
            if (!opened || self == nullptr)
                return;
            Record* const r = self;
            if (outside) {
                outside = false;
                leave_blocked(*r);
            }
            if (stopped() == Fatal::none) {
                ctx().raised = nullptr;
                ctx().fault_object = nullptr;
                snakehead::detail::close_unreached_generators();
                snakehead::detail::finish_cleanups();
            }
            ctx().raised = nullptr;
            ctx().fault_object = nullptr;
            snakehead::gc::remove_root_tracer(&trace_record, r);
            end_region(r);
            delete scope;
            self = nullptr;
            delete r;
        }
    } at_end;
    auto* r = new Record;
    r->hosts = true;
    r->context = &ctx();
    r->due = &snakehead::gc::detail::step_due;
    r->ident = next_ident.fetch_add(1, std::memory_order_relaxed);
    r->name = "a host's thread";
    snakehead::detail::register_kept_states();
    snakehead::detail::others_come();
    // (its own heap is the current one for as long as it runs)
    at_end.scope = new snakehead::gc::Heap::Scope(r->own);
    if (snakehead::gc::add_root_tracer(&trace_record, r) != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(snakehead::gc::Status::out_of_memory);
    self = r;
    at_end.opened = true;
    r->state = State::blocked;
    World& w = world();
    {
        std::lock_guard<std::mutex> hold(w.lock);
        link(w, r);
    }
    leave_blocked(*r);   // (once no stop is under way)
}

void at_safe_point() noexcept
{
    if (self != nullptr)
        self->passed.store(world().passes.load(std::memory_order_acquire), std::memory_order_release);
}

bool wait_for_readers() noexcept
{
    const Record* me = self;
    World& w = world();
    std::uint64_t mine = 0;
    {
        std::lock_guard<std::mutex> hold(w.lock);
        if (w.first == nullptr || (w.first == me && me->next == nullptr))
            return true;
        mine = w.passes.fetch_add(1, std::memory_order_acq_rel) + 1;
        w.passes_waited += 1;
        snakehead::detail::interrupt_state.fetch_or(snakehead::detail::interrupt_pass, std::memory_order_seq_cst);
        for (Record* r = w.first; r != nullptr; r = r->next)
            if (r != me && r->due != nullptr)
                snakehead::gc::ask_to_stop(*r->due);   // (its next allocation is a safe point)
    }
    bool all = false;
    {
        const Blocked waiting;   // (another thread may stop the world, or wait for this one, meanwhile)
        const Clock::time_point until = Clock::now() + std::chrono::nanoseconds(look_ns);
        while (!(interrupt_pending() && takes_interrupts())) {
            all = true;
            {
                std::lock_guard<std::mutex> hold(w.lock);
                for (Record* r = w.first; r != nullptr; r = r->next) {
                    std::uint64_t seen = r->passed.load(std::memory_order_acquire);
                    if (r == me || seen >= mine)
                        continue;
                    // One in a wait reads nothing. (The state is written, with what it was: the thread's own change of
                    // it comes after this one, and so it sees what was done before the call.)
                    State state = r->state.load(std::memory_order_seq_cst);
                    if (state != State::running && r->state.compare_exchange_strong(state, state, std::memory_order_seq_cst))
                        r->passed.compare_exchange_strong(seen, mine, std::memory_order_acq_rel);
                    else
                        all = false;
                }
            }
            if (all)
                break;
            if (Clock::now() < until)
                pause_a_little();
            else
                std::this_thread::sleep_for(std::chrono::nanoseconds(look_ns));
        }
    }
    std::lock_guard<std::mutex> hold(w.lock);
    if (--w.passes_waited == 0)
        snakehead::detail::interrupt_state.fetch_and(~snakehead::detail::interrupt_pass, std::memory_order_seq_cst);
    return all;
}

void wait_for_uses() noexcept
{
    const WaitsHere waits;
    const Record* me = self;
    World& w = world();
    std::uint64_t mine = 0;
    {
        std::lock_guard<std::mutex> hold(w.lock);
        if (w.first == nullptr || (w.first == me && me->next == nullptr))
            return;
        mine = w.passes.fetch_add(1, std::memory_order_seq_cst) + 1;
        w.passes_waited += 1;
        snakehead::detail::interrupt_state.fetch_or(snakehead::detail::interrupt_pass, std::memory_order_seq_cst);
        for (Record* r = w.first; r != nullptr; r = r->next)
            if (r != me && r->due != nullptr)
                snakehead::gc::ask_to_stop(*r->due);
    }
    const Clock::time_point until = Clock::now() + std::chrono::nanoseconds(look_ns);
    for (;;) {
        bool all = true;
        {
            std::lock_guard<std::mutex> hold(w.lock);
            for (const Record* r = w.first; r != nullptr; r = r->next)
                if (r != me && r->passed.load(std::memory_order_acquire) < mine
                    && (r->state.load(std::memory_order_seq_cst) == State::running || r->collects.load(std::memory_order_seq_cst))
                    && !r->waits_here.load(std::memory_order_seq_cst))
                    all = false;
            if (all) {
                if (--w.passes_waited == 0)
                    snakehead::detail::interrupt_state.fetch_and(~snakehead::detail::interrupt_pass, std::memory_order_seq_cst);
                return;
            }
        }
        if (Clock::now() < until)
            pause_a_little();
        else
            std::this_thread::sleep_for(std::chrono::nanoseconds(look_ns));
    }
}

bool may_open() noexcept
{
    World& w = world();
    std::lock_guard<std::mutex> hold(w.lock);
    return self != nullptr && !w.others;
}

void stopping_point(bool rooted) noexcept
{
    Record* me = self;
    if (me == nullptr)
        return;
    World& w = world();
    std::unique_lock<std::mutex> hold(w.lock);
    if (!w.stopping)
        return;
    if (!rooted || held_below) {
        withdraw(w);
        return;
    }
    SNK_TIMED(timed, stopped);
    const snakehead::detail::PauseTimer pause;
    const State mine = me->state;
    me->state = State::stopped;
    w.changed.notify_all();
    wait_out(w, hold);
    me->state = mine;
}

namespace {

// What one safe point gives to the collector.
constexpr std::int64_t step_ns = 100'000;
// The next one, while the shared heap is swept or marked, comes within this much allocated.
constexpr std::uint64_t step_every = 32 * 1024;

std::int64_t now_ns() noexcept
{
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now().time_since_epoch()).count();
}

// The last cycle's sweep, whole, outside a stop (another thread may be doing a part of it).
void finish_sweep()
{
    while (!snakehead::gc::shared_sweep(16)) {
        if (stop_wanted())
            stopping_point(true);
        else
            std::this_thread::yield();
    }
}

// Whether to ask for a stop now. A host's step always: nothing of its own withdraws it, and it comes once a frame, while a worker's
// attempts in the frame's entry each put off the next one.
bool may_ask() noexcept { return outside || snakehead::gc::shared_allocated() >= retry_at.load(std::memory_order_relaxed); }

// Whether a host's thread is outside its entries, whose own steps are then the ones that get a stop.
bool host_is_outside()
{
    World& w = world();
    std::lock_guard<std::mutex> hold(w.lock);
    for (const Record* r = w.first; r != nullptr; r = r->next)
        if (r->state.load(std::memory_order_seq_cst) == State::unrooted)
            return true;
    return false;
}

// Every thread stopped, fn(regions), the threads let go. False when the stop was not had: the next
// is asked for after a further part of the live size was promoted.
template <class F>
bool while_stopped(Record& me, Stop why, F&& fn)
{
    const Clock::time_point asked = Clock::now();
#if defined(SNAKEHEAD_PAUSE_REPORT)
    using snakehead::detail::Pause;
    snakehead::detail::Timed whole(why == Stop::begin ? Pause::first_stop : why == Stop::end ? Pause::last_stop : Pause::full_stop);
#endif
    if (!stop_world(me)) {
        SNK_TIMED_ENDS(whole, drop);
        // (the host's own next step may have it: a worker that could not says nothing of that)
        if (host_is_outside())
            return false;
        const std::uint64_t live = snakehead::gc::shared_live();
        retry_at.store(snakehead::gc::shared_allocated() + (live / 4 > (1u << 18) ? live / 4 : (1u << 18)), std::memory_order_relaxed);
        return false;
    }
    const Clock::time_point stopped_at = Clock::now();
    SNK_TIMED(held, held);
    snakehead::gc::Region* regions = nullptr;
    for (Record* r = world().first; r != nullptr; r = r->next) {
        r->region = snakehead::gc::Region{r->heap, &enter_region, &leave_region, r, regions};
        regions = &r->region;
    }
    const snakehead::gc::Status status = fn(regions);
    SNK_TIMED_ENDS(held, end);
    resume_world(ns_between(asked, stopped_at), ns_between(asked, Clock::now()), why);
    SNK_TIMED_ENDS(whole, end);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    return true;
}

}  // namespace

namespace {
struct Imports {
    std::mutex lock;
    std::condition_variable ended;
};
Imports& imports()
{
    static Imports* i = new Imports;   // (never destroyed, as the World)
    return *i;
}
void wake_importers()
{
    Imports& all = imports();
    const std::lock_guard<std::mutex> hold(all.lock);
    all.ended.notify_all();
}
}  // namespace

bool Import::begin_slow()
{
    open_main();
    Imports& all = imports();
    // (a wait: this thread's references are in its frames' slots, as at any call)
    const Blocked waiting;
    std::unique_lock<std::mutex> hold(all.lock);
    for (;;) {
        self->imports_from = nullptr;
        const std::uint8_t now = state_.load(std::memory_order_relaxed);
        if (now == run)
            return false;
        // (or its thread was stopped by a fatal error in the middle of it: the module's top runs again)
        if (now == fresh || (owner_ != self && was_stopped(owner_number_))) {
            state_.store(running, std::memory_order_relaxed);
            owner_ = self;
            owner_number_ = my_number();
            return true;
        }
        for (const Record* r = owner_; r != nullptr; r = r->imports_from)
            if (r == self)
                return false;
        self->imports_from = owner_;
        all.ended.wait(hold);
    }
}

void Import::end(bool ran)
{
    Imports& all = imports();
    std::lock_guard<std::mutex> hold(all.lock);
    owner_ = nullptr;
    state_.store(ran ? run : fresh, std::memory_order_release);
    all.ended.notify_all();
}

std::int64_t step_until() noexcept { return now_ns() + step_ns; }
std::int64_t region_share(std::int64_t until) noexcept
{
    const std::int64_t left = until - now_ns();
    return snakehead::gc::shared_mark_under_way() || snakehead::gc::shared_sweep_pending() ? left / 2 : left;
}

bool collect_shared()
{
    if (self == nullptr || held_below)
        return false;
    finish_sweep();
    return while_stopped(*self, Stop::full, [](snakehead::gc::Region* regions) {
        if (snakehead::gc::shared_mark_under_way()) {
            // the cycle the threads were marking ends here; what it kept too much the next one finds
            const snakehead::gc::Status st = snakehead::gc::collect_stopped(regions);
            if (st != snakehead::gc::Status::ok)
                return st;
        }
        (void)snakehead::gc::shared_sweep(~std::uint32_t{0});   // (of another thread's cycle since, if any)
        return snakehead::gc::collect_stopped(regions);
    });
}

#if defined(SNAKEHEAD_GC_FULL_STOP)

// (the full stop: the reference that the concurrent marking below is tested against)
void shared_step([[maybe_unused]] std::int64_t until)
{
    if (self == nullptr || held_below)
        return;
#if defined(SNAKEHEAD_GC_STRESS)
    (void)collect_shared();
#else
    if (snakehead::gc::shared_sweep_pending()) {
        SNK_TIMED(timed, sweeping);
        while (!snakehead::gc::shared_sweep(1) && !stop_wanted() && now_ns() < until) {
        }
        snakehead::gc::step_within(step_every);
    }
    if (snakehead::gc::shared_cycle_due() && may_ask())
        (void)collect_shared();
#endif
}

#else

// -- marking while the threads run (T5; snakehead/gc/shared.hpp) --------------------------------------

namespace {

std::atomic<std::uint64_t> noted{0};         // what the threads promoted in the cycle (bytes), each at its next step
std::atomic<std::uint64_t> late_at{0};       // `noted` past which the cycle is late
std::atomic<std::uint64_t> hurry_at{0};      // and past which each thread steps more often, and longer
std::atomic<std::uint32_t> cut_ends{0};      // the cycle's ends that had too much left

#if defined(SNAKEHEAD_GC_STRESS)
constexpr bool stress = true;
#else
constexpr bool stress = false;
#endif
// How soon the next safe point is that gives the marking a part.
constexpr std::uint64_t hurried_step_every = 8 * 1024;
// What the last stop may trace before it lets the threads go on and is tried again (references: a
// few tens of microseconds), and how often.
constexpr std::uint64_t end_marks = 8192;
constexpr std::uint32_t most_cut_ends = 32;

void begin_marking(Record& me)
{
    finish_sweep();
    if (snakehead::gc::shared_mark_under_way())
        return;   // (another thread's, meanwhile)
    (void)while_stopped(me, Stop::begin, [](snakehead::gc::Region* regions) {
        if (snakehead::gc::shared_mark_under_way() || snakehead::gc::shared_sweep_pending())
            return snakehead::gc::Status::ok;
        // late once the shared heap is twice what it holds now (what lived through the last cycle,
        // and what was promoted since)
        const std::uint64_t holds = snakehead::gc::shared_live() + snakehead::gc::shared_since_cycle();
        snakehead::gc::shared_mark_begin(regions);
        const std::uint64_t room = holds > (1u << 22) ? holds : (1u << 22);
        noted.store(0, std::memory_order_relaxed);
        for (Record* r = world().first; r != nullptr; r = r->next)
            r->promoted_seen = snakehead::gc::promoted_from(*r->heap);
        late_at.store(room, std::memory_order_relaxed);
        hurry_at.store(room / 4, std::memory_order_relaxed);
        cut_ends.store(0, std::memory_order_relaxed);
        return snakehead::gc::Status::ok;
    });
}

void end_marking(Record& me, bool whole)
{
    (void)while_stopped(me, Stop::end, [whole](snakehead::gc::Region* regions) {
        if (!snakehead::gc::shared_mark_under_way())
            return snakehead::gc::Status::ok;
        bool ended = false;
        std::uint32_t in_stop = 0;
        const snakehead::gc::Status st = snakehead::gc::shared_mark_end(
            regions, whole || cut_ends.load(std::memory_order_relaxed) >= most_cut_ends ? ~std::uint64_t{0} : end_marks, stress, &ended, &in_stop);
        World& w = world();
        const std::lock_guard<std::mutex> hold(w.lock);   // (a host in its wait may be reading them: pause_stats)
        w.stats.marked_in_stop += in_stop;
        if (ended) {
            w.stats.cycles += 1;
        } else {
            cut_ends.fetch_add(1, std::memory_order_relaxed);
        }
        return st;
    });
}

// A blocked thread's region, marked in its stead for as long as it stays blocked: a step of each.
// Whether a region still owes its mark (`running`: a running thread's).
bool help_blocked(Record& me, std::int64_t until, bool* running)
{
    World& w = world();
    std::unique_lock<std::mutex> hold(w.lock);
    bool owed = false;
    for (Record* r = w.first; r != nullptr; r = r->next) {
        if (r->ending || !snakehead::gc::region_owes_mark(*r->heap))
            continue;   // (one that ends owes nothing: what it leaves is the shared space's)
        owed = true;
        State state = r->state.load(std::memory_order_acquire);
        if (r == &me || state == State::claimed)
            continue;
        if (state == State::running || state == State::stopped) {
            *running = true;
            continue;
        }
        if (state == State::unrooted || now_ns() >= until)
            continue;
        if (!r->state.compare_exchange_strong(state, State::claimed, std::memory_order_seq_cst)) {   // (it left just now)
            *running = true;
            continue;
        }
        // (it stays in the list, blocked)
        hold.unlock();
        SNK_TIMED(timed, helping);
        snakehead::gc::Status st;
        {
            snakehead::gc::Heap::Scope in(*r->heap);
            const std::uint32_t frames = snakehead::gc::unrooted_frames();
            snakehead::gc::set_unrooted_frames(0);
            enter_region(r);
            st = snakehead::gc::collect_within(until - now_ns());
            leave_region(r);
            snakehead::gc::set_unrooted_frames(frames);
        }
        hold.lock();
        r->state.store(State::blocked, std::memory_order_seq_cst);
        w.resumed.notify_all();
        if (st != snakehead::gc::Status::ok) [[unlikely]]
            gc_failed(st);
    }
    return owed;
}

void mark_step(Record& me, std::int64_t until)
{
    SNK_TIMED(timed, marking);
    // What this thread promoted since its last step, in this cycle. Once the threads together promoted
    // a good part of what the cycle has room for (one stores a structure of a million objects where
    // others reach it), each traces as much as it promotes, about a nanosecond a byte, beside
    // its budget: or the cycle would fall behind and end in a long stop.
    const std::uint64_t promoted = snakehead::gc::promoted_from(*me.heap);
    const std::uint64_t mine = promoted - me.promoted_seen;
    const std::uint64_t so_far = noted.load(std::memory_order_relaxed) + mine, part = hurry_at.load(std::memory_order_relaxed);
    if (so_far > part) [[unlikely]]
        until += static_cast<std::int64_t>(so_far - part < mine ? so_far - part : mine);
    me.promoted_seen = promoted;
    bool done = false;
    do
        done = snakehead::gc::shared_mark_some(stress ? 4 : 64, stress ? 4 : 256);
    while (!stress && !done && !stop_wanted() && now_ns() < until);
    // (counted once its share is done: a thread in the middle of promoting much makes nobody late)
    noted.fetch_add(mine, std::memory_order_relaxed);
    const bool late = noted.load(std::memory_order_relaxed) > late_at.load(std::memory_order_relaxed);
    if (stop_wanted() || (!done && !late))
        return;
    bool running = false;
    const bool owed = help_blocked(me, until, &running);
    if (late)   // the program outran it: the rest inside the stop, or the heap would grow on
        end_marking(me, true);
    else if (!owed)
        end_marking(me, false);
    else if (running)
        snakehead::detail::interrupt_state.fetch_or(snakehead::detail::interrupt_mark, std::memory_order_seq_cst);
}

}  // namespace

void shared_step([[maybe_unused]] std::int64_t until)
{
    if (self == nullptr || held_below)
        return;
    // (between two entries, where nobody waits for this thread's next safe point: it may look at open lists all the same)
    struct Collects {
        Record* const me = outside ? self : nullptr;
        Collects()
        {
            if (me != nullptr)
                me->collects.exchange(true, std::memory_order_seq_cst);
        }
        ~Collects()
        {
            if (me != nullptr)
                me->collects.exchange(false, std::memory_order_seq_cst);
        }
        Collects(const Collects&) = delete;
        Collects& operator=(const Collects&) = delete;
    } const collects;
    if (snakehead::gc::shared_mark_under_way()) {
        mark_step(*self, until);
        snakehead::gc::step_within(noted.load(std::memory_order_relaxed) < hurry_at.load(std::memory_order_relaxed) ? step_every
                                                                                                            : hurried_step_every);
        return;
    }
    if (snakehead::gc::shared_sweep_pending()) {
        SNK_TIMED(timed, sweeping);
        while (!snakehead::gc::shared_sweep(1) && !stop_wanted() && now_ns() < until) {
        }
        snakehead::gc::step_within(step_every);
    }
    // (the next cycle begins once the last one's sweep is over: it is given its time above)
    if (stress || (!snakehead::gc::shared_sweep_pending() && snakehead::gc::shared_cycle_due() && may_ask()))
        begin_marking(*self);
}

#endif

PauseStats pause_stats() noexcept
{
    World& w = world();
    std::lock_guard<std::mutex> hold(w.lock);
    return w.stats;
}

#if defined(SNAKEHEAD_PAUSE_REPORT)
void report_pauses()
{
    const PauseStats s = pause_stats();
    char line[256];
    snakehead::detail::message(line, "stops ", s.stops, " (withdrawn ", s.withdrawn, "), cycles marked beside the threads ", s.cycles,
                               " (regions marked in their last stop ", s.marked_in_stop, ")\n");
    snakehead::detail::write_report(line);
    snakehead::detail::report_pauses();
}
#endif

Int get_ident() { return self != nullptr ? self->ident : 0; }

void detail::start(Object* thread, Word& started, Word& ident, Word& done, const str& name, fn<void()> run)
{
    Word::value_type was = int_word(0);
    if (!started.compare_exchange_strong(was, int_word(1), std::memory_order_acq_rel)) {
        raise_kind(FaultKind::RuntimeError, "threads can only be started once");
        return;
    }
#if defined(SNAKEHEAD_THREADS_ALONE)
    fatal(Fatal::host_contract, "a second thread starts in a program built for one: the compiler found nothing in it that makes a Thread (Thread_vars.find_alone)");
#endif
    open_main();
    snakehead::detail::begin_sharing();   // (the first start())
    // a Thread's arguments are a shared holder (T7): what the thread is given is promoted whole
    snakehead::detail::publish(run);
    snakehead::detail::publish(thread);
    auto* r = new Record;
    r->run = run;
    r->thread = thread;
    r->done = &done;
    r->name.assign(name.view());
    r->ident = next_ident.fetch_add(1, std::memory_order_relaxed);
    ident.store(int_word(r->ident), std::memory_order_release);
    // (until its thread runs it is blocked, and what it holds is in its region's root tracer)
    r->state = State::blocked;
    {
        snakehead::gc::Heap::Scope in(r->own);
        if (snakehead::gc::add_root_tracer(&trace_record, r) != snakehead::gc::Status::ok) [[unlikely]]
            gc_failed(snakehead::gc::Status::out_of_memory);
    }
    World& w = world();
    {
        std::lock_guard<std::mutex> hold(w.lock);
        link(w, r);
    }
    if (start_native(r))
        return;
    {
        std::unique_lock<std::mutex> hold(w.lock);
        while (r->state == State::claimed)   // (another thread is marking its region)
            w.resumed.wait(hold);
        unlink(w, r);
    }
    {
        snakehead::gc::Heap::Scope in(r->own);
        snakehead::gc::remove_root_tracer(&trace_record, r);
    }
    snakehead::gc::hand_over(r->own);
    delete r;
    // (as if start() had not been called: is_alive() false, and it may be tried again)
    ident.store(int_word(0), std::memory_order_release);
    started.store(int_word(0), std::memory_order_release);
    raise_kind(FaultKind::RuntimeError, "can't start new thread");
}

// A lock's word as a number (bit 0 held, bit 1 waited for, above them who holds it), and back
constexpr std::int64_t lock_held = 1, lock_waited = 2;
constexpr std::int64_t of_word(Word::value_type w)
{
#if SNAKEHEAD_BIGINT
    return static_cast<std::int64_t>(w) >> 1;   // (a small int's)
#else
    return w;
#endif
}
static_assert(of_word(int_word(7)) == 7);

bool detail::acquire(Word& w, bool blocking, double timeout, bool interruptible)
{
    const std::int64_t mine = my_number() << 2 | lock_held;
    Word::value_type was = int_word(0);
    if (w.compare_exchange_strong(was, int_word(mine), std::memory_order_acquire, std::memory_order_relaxed))
        return true;
    if (!blocking && !was_stopped(of_word(was) >> 2))
        return false;
    // What most programs do under a Lock takes less time than to sleep and be woken: a few looks first, some
    // four microseconds in all, each after twice the wait of the one before. (Still running: a stop asked for ends it.)
    for (int waits = 1; blocking && waits <= 32 && !stop_wanted(); waits *= 2) {
        for (int i = 0; i < waits; ++i)
            spin_pause();
        was = w.load(std::memory_order_relaxed);
        if (was == int_word(0) && w.compare_exchange_strong(was, int_word(mine), std::memory_order_acquire, std::memory_order_relaxed))
            return true;
    }
    Clock::time_point deadline;
    const bool timed = deadline_after(timeout, deadline);
    Woken how = Woken::woken;
    bool taken = false;
    {
        const Blocked waiting;
        for (;;) {
            const std::uint32_t seen = holders_stopped.load(std::memory_order_acquire);
            was = w.load(std::memory_order_relaxed);
            const std::int64_t now = of_word(was);
            if ((now & lock_held) == 0 || was_stopped(now >> 2)) {
                // (others may be waiting: its release wakes one)
                if (!w.compare_exchange_strong(was, int_word(mine | lock_waited), std::memory_order_acquire, std::memory_order_relaxed))
                    continue;
                taken = true;
                break;
            }
            if (!blocking)
                break;
            // held and waited for from here on, whoever holds it: its release wakes one waiter
            const Word::value_type waited = int_word(now | lock_waited);
            if (was != waited && !w.compare_exchange_strong(was, waited, std::memory_order_relaxed))
                continue;
            how = park(w, waited, timed ? &deadline : nullptr, interruptible && takes_interrupts(), &seen);
            if (how == Woken::timed_out || how == Woken::interrupted)
                break;
        }
    }
    if (!taken && how == Woken::interrupted)
        (void)snakehead::detail::safepoint_slow();   // KeyboardInterrupt
    return taken;
}

void detail::release(Word& w)
{
    const std::int64_t was = of_word(w.exchange(int_word(0), std::memory_order_release));
    if (was == 0) [[unlikely]] {
        raise_kind(FaultKind::RuntimeError, "release unlocked lock");
        return;
    }
    if ((was & lock_waited) != 0)
        unpark(&w, false);
}

void detail::holder_stopped() noexcept
{
    if (holder_number == 0)   // (it never held one)
        return;
    {
        Stopped& s = stopped_holders();
        std::lock_guard<std::mutex> hold(s.lock);
        s.numbers.push_back(holder_number);
    }
    holder_number = 0;
    holders_stopped.fetch_add(1, std::memory_order_release);
    unpark_everyone();
    wake_importers();
}

bool detail::wait_done(Word& done, double timeout)
{
    const Word::value_type not_yet = int_word(0);
    if (done.load(std::memory_order_acquire) != not_yet)
        return true;
    Clock::time_point deadline;
    const bool timed = deadline_after(timeout, deadline);
    Woken how = Woken::changed;
    {
        const Blocked waiting;
        while (done.load(std::memory_order_acquire) == not_yet) {
            how = park(done, not_yet, timed ? &deadline : nullptr, takes_interrupts());
            if (how == Woken::timed_out || how == Woken::interrupted)
                break;
        }
    }
    if (how == Woken::interrupted) {
        (void)snakehead::detail::safepoint_slow();
        return false;
    }
    return done.load(std::memory_order_acquire) != not_yet;
}

}  // namespace snakehead::threading

namespace snakehead::detail {

// (Of a thread that the host made, outside its entries, another may be marking the heap: its handles go to the queue then.)
bool on_own_heap() noexcept
{
    if (threading::outside && threading::self->hosts)
        return false;
    return threading::current() != nullptr || &snakehead::gc::current_heap() != &snakehead::gc::detail::the_default_heap.heap;
}

void raise_handle_elsewhere()
{
    raise_kind(FaultKind::RuntimeError, "a Handle is used on another thread than the one that made it: call its share() there first (SPEC.md 5.3 T6)");
}

void loop_stop()
{
    const bool rooted = snakehead::gc::unrooted_frames() == ctx().rooted_depth;
    if (threading::stop_wanted())
        threading::stopping_point(rooted);
    // (the region's mark, which a loop that allocates nothing would come to no safe point for)
    if (rooted && threading::current() != nullptr && snakehead::gc::region_owes_mark(snakehead::gc::current_heap())) {
        snakehead::gc::step_within(0);   // (step() takes a step that is due alone)
        shadow::step();
    }
}

#if defined(SNAKEHEAD_THREADS)
static_assert(lock_free == snakehead::gc::lock_free && lock_held == snakehead::gc::lock_held && lock_waited == snakehead::gc::lock_waited);
// (each may trace the whole container p points into, where the mark has not: a long one is a pause)
constexpr std::int64_t least_pause_ns = 10'000;
void timed_change(const void* p) noexcept
{
#if defined(SNAKEHEAD_PAUSE_REPORT)
    const Timed timed(Pause::change);
#endif
    PauseTimer pause;
    snakehead::gc::before_change(p);
    pause.end_of(least_pause_ns);
}
void timed_again(const void* p) noexcept
{
    PauseTimer pause;
    snakehead::gc::shared_mark_again(p);
    pause.end_of(least_pause_ns);
}
// An operation's lock that another thread holds: its operation is short (no user code, no wait, no
// stopping point under it), so a few tries first, each after twice the wait of the one before (a lock
// asked for all the time goes from core to core at every operation, and each trip costs more than
// the operation: who has it does several meanwhile), then the parking lot.
// Three threads that write and two that read one object's containers, on 4 cores: 2.9 s before, 1.0 to 1.6 s
// with these two numbers, the best of those tried.
namespace {

#if defined(SNAKEHEAD_LENDS_LOCKS)
// The threads that locks are lent to, by number. (Static: a thread that takes one back looks here, whoever has ended.)
constexpr std::uint32_t owners = 256;
static_assert(owners <= lock_open >> 2);
// How often a list was closed, and how often a thread came to open one
std::atomic<std::uint64_t> times_closed{0}, times_asked{0};
// An open list hidden again. (Its elements' type is not known here: every list has its length at the same place, but dynamic code's while it is no typed one)
void hide_again(std::atomic<LockWord>& b) noexcept
{
    char* const list = reinterpret_cast<char*>(&b) - offsetof(ContainerObject, lock_word);
    const snakehead::gc::Type* const t = reinterpret_cast<const Object*>(list)->type;
    const auto at = [&]<class T>(std::type_identity<T>) { return list + offsetof(ListObject<T>, items) + decltype(ListObject<T>::items)::shown_at(); };
    char* const size = t->size == sizeof(ListObject<Any>) && t->id != went_type_id ? at(std::type_identity<Any>{}) : at(std::type_identity<Int>{});
    word_ref(*reinterpret_cast<std::size_t*>(size)).exchange(0, std::memory_order_seq_cst);
}
LockOwner all_owners[owners];
struct OwnerNumbers {
    std::mutex lock;
    std::vector<std::uint32_t> back;   // of threads that ended
    std::uint32_t next = 1;            // (0 is what the note of a new object says)
};
OwnerNumbers& owner_numbers()
{
    static OwnerNumbers* n = new OwnerNumbers;   // (never destroyed, as the World)
    return *n;
}
// Whether the system has all threads of the process order their memory when one asks.
bool orders_memory() noexcept
{
#if defined(_WIN32)
    return true;
#else
    static const bool registered = ::syscall(SYS_membarrier, MEMBARRIER_CMD_REGISTER_PRIVATE_EXPEDITED, 0, 0) == 0;
    return registered;
#endif
}
void order_memory() noexcept
{
#if defined(_WIN32)
    ::FlushProcessWriteBuffers();
#else
    if (::syscall(SYS_membarrier, MEMBARRIER_CMD_PRIVATE_EXPEDITED, 0, 0) != 0) [[unlikely]]
        std::abort();   // (it is registered: nothing is lent otherwise)
#endif
}
// This thread's number, while it runs. What was lent to it stays so after it: who wants that finds it in no operation, and the
// next thread with the number, which got it under the lock, sees all that this one did.
struct OwnerNumber {
    std::uint32_t number = 0;
    OwnerNumber()
    {
        OwnerNumbers& n = owner_numbers();
        std::lock_guard<std::mutex> hold(n.lock);
        if (!n.back.empty()) {
            number = n.back.back();
            n.back.pop_back();
        } else if (n.next < owners) {
            number = n.next++;
        }
        if (number != 0) {
            all_owners[number].taken_back.store(0, std::memory_order_relaxed);
            lent_here.owner = &all_owners[number];
            lent_here.mine = number << 2 | lock_lent;
        }
    }
    ~OwnerNumber()
    {
        lent_here.mine = nobody;
        lent_here.owner = nullptr;
        if (number == 0)
            return;
        OwnerNumbers& n = owner_numbers();
        std::lock_guard<std::mutex> hold(n.lock);
        n.back.push_back(number);
    }
};
#endif

// A host that said enters = true in [host] and opens or closes a list on its main thread outside every entry broke its word. (What it
// reads and stores there with no look at a lock nobody notices.)
void inside_an_entry() noexcept
{
#if defined(SNAKEHEAD_HOST_ENTERS)
    if (threading::outside) [[unlikely]]
        fatal(Fatal::host_contract, "a host built with enters = true in [host] uses a list outside its entries while other threads are there: use it inside guarded_call() or enter()");
#endif
}

// The lock b, seen lent (`was`), becomes this thread's to hold, its state then `as`; false: its word changed.
bool take_back([[maybe_unused]] std::atomic<LockWord>& b, [[maybe_unused]] LockWord was, [[maybe_unused]] LockWord as) noexcept
{
#if defined(SNAKEHEAD_LENDS_LOCKS)
    if (was == lock_open)
        inside_an_entry();   // (before anything is held)
    if (!b.compare_exchange_strong(was, as, std::memory_order_seq_cst, std::memory_order_relaxed))
        return false;
    // (read once it is held: it may have been lent anew since `was`)
    std::atomic<LockWord>& note = lock_note(b);
    const LockWord kept = note.load(std::memory_order_relaxed);
    LockWord returns = kept & note_returns;
    b.fetch_or(snakehead::gc::count_after(kept), std::memory_order_relaxed);   // (a waiter may have set its state meanwhile)
    if (was == lock_open) {
        hide_again(b);
        threading::wait_for_uses();
        times_closed.fetch_add(1, std::memory_order_relaxed);
        if (returns < most_returns)
            ++returns;
    } else if (was != lent_here.mine && !snakehead::gc::shared_mark_under_way()) {
        LockOwner& owner = all_owners[was >> 2];
        order_memory();
        for (std::atomic<const void*>& in : owner.in)
            for (int looks = 0; in.load(std::memory_order_seq_cst) == &b; ++looks) {
                if (looks < 64)
                    spin_pause();
                else if (looks < 128)
                    std::this_thread::yield();
                else   // (it was put aside in the middle of its operation)
                    std::this_thread::sleep_for(std::chrono::microseconds(50));
            }
        owner.taken_back.fetch_add(1, std::memory_order_relaxed);
        if (returns < most_returns)
            ++returns;
    }
    note.store(returns, std::memory_order_relaxed);
    return true;
#else
    return false;
#endif
}

}  // namespace

// This thread used b often enough in a row: it is lent the lock, unless others wait for it.
void lend([[maybe_unused]] std::atomic<LockWord>& b, [[maybe_unused]] LockWord counted) noexcept
{
#if defined(SNAKEHEAD_LENDS_LOCKS)
    // Another's taking it back takes some microseconds, or a part of one; a lock some 20 ns. So one is lent for
    // each so many that this thread took the usual way.
    constexpr std::uint64_t locks_for_one = 512;
    static thread_local OwnerNumber number;
    LentHere& me = lent_here;
    std::atomic<LockWord>& at = lock_note(b);
    const LockWord returns = at.load(std::memory_order_relaxed) & note_returns;
    me.locked += uses_before(returns) / note_one;
    if (me.owner != nullptr && !snakehead::gc::shared_mark_under_way() && orders_memory()
        && (lends_soon || me.owner->taken_back.load(std::memory_order_relaxed) * locks_for_one <= me.locked)) {
        LockWord held = b.load(std::memory_order_relaxed);
        if ((held & lock_state) == lock_held) {
            at.store(snakehead::gc::count_kept(held + counted) | returns, std::memory_order_relaxed);
            if (b.compare_exchange_strong(held, me.mine, std::memory_order_release, std::memory_order_relaxed))
                return;
        }
    }
    at.store(returns | ((me.mine >> 2 << note_owner_shift) & note_owner) | uses_before(returns), std::memory_order_relaxed);
#endif
    lock_release(b, counted);
}

// The same with one thread left, which is this one.
void unlend_alone(std::atomic<LockWord>& b) noexcept
{
    std::atomic<LockWord>& note = lock_note(b);
    const LockWord kept = note.load(std::memory_order_relaxed);
#if defined(SNAKEHEAD_LENDS_LOCKS)
    if (b.load(std::memory_order_relaxed) == lock_open)
        hide_again(b);   // (no other thread is there to wait for)
#endif
    note.store(kept & note_returns, std::memory_order_relaxed);
    b.store(snakehead::gc::count_after(kept), std::memory_order_release);
}

#if defined(SNAKEHEAD_LENDS_LOCKS)
bool begin_opening(std::atomic<LockWord>& b) noexcept
{
    // Closing takes some 20 microseconds, or longer where a thread comes to no safe point soon. What opening saves is a nanosecond or two
    // for each element: so one more is opened for each 256 times that a thread asks, which is after 1024 elements.
    constexpr std::uint64_t asked_for_one = 256, first_ones = 8;
    const std::uint64_t asked = times_asked.fetch_add(1, std::memory_order_relaxed);
    if (!lends_soon && times_closed.load(std::memory_order_relaxed) > first_ones + asked / asked_for_one)
        return false;
    // (a host's thread may use the heap outside its entries, where it comes to no safe point, but for one that says it does not)
#if !defined(SNAKEHEAD_HOST_ENTERS)
    if (!stand_alone)
        return false;
#endif
    if (!threading::may_open())
        return false;
    inside_an_entry();
    LockWord was = b.load(std::memory_order_relaxed);
    if (was == lock_open)
        return false;
    if (lent_to_me(was))
        return take_back(b, was, lock_held);
    if ((was & lock_state) != lock_free || (!lends_soon && (lock_note(b).load(std::memory_order_relaxed) & note_returns) == most_returns))
        return false;
    return b.compare_exchange_strong(was, was | lock_held, std::memory_order_acquire, std::memory_order_relaxed);
}
void opened(std::atomic<LockWord>& b) noexcept
{
    std::atomic<LockWord>& note = lock_note(b);
    const LockWord count = b.load(std::memory_order_relaxed) & ~lock_state;   // (a waiter changes the state alone)
    note.store(snakehead::gc::count_kept(count + lock_count) | (note.load(std::memory_order_relaxed) & note_returns), std::memory_order_relaxed);
    if ((b.exchange(lock_open, std::memory_order_acq_rel) & lock_state) == lock_waited) [[unlikely]]
        lock_wake(b);
}
#endif

void lock_wait(std::atomic<LockWord>& b) noexcept
{
    const threading::WaitsHere waits;
    constexpr int most_tries = 10, longest_wait = 128;
    for (int waits = 1, tries = 0; tries < most_tries; ++tries) {
        for (int i = 0; i < waits; ++i)
            spin_pause();
        if (waits < longest_wait)
            waits *= 2;
        LockWord was = b.load(std::memory_order_relaxed);
        if ((was & lock_state) == lock_lent) {
            if (take_back(b, was, lock_held))
                return;
            continue;
        }
        if ((was & lock_state) == lock_free
            && b.compare_exchange_strong(was, was | lock_held, std::memory_order_acquire, std::memory_order_relaxed))
            return;
    }
    for (LockWord was = b.load(std::memory_order_relaxed);;) {
        if ((was & lock_state) == lock_lent) {
            // (waited for, as below: this one may have been woken in the place of all who sleep, and its release wakes the next)
            if (take_back(b, was, lock_waited))
                return;
            was = b.load(std::memory_order_relaxed);
            continue;
        }
        const LockWord waited = (was & ~lock_state) | lock_waited;
        if (was != waited && !b.compare_exchange_weak(was, waited, std::memory_order_acquire, std::memory_order_relaxed))
            continue;
        if ((was & lock_state) == lock_free)
            return;
        (void)threading::park(b, waited, nullptr, false);
        was = b.load(std::memory_order_relaxed);
    }
}

void read_again_after(int tries) noexcept
{
    for (int i = 0, n = 1 << (tries < 8 ? tries - 1 : 7); i < n; ++i)
        spin_pause();
}

void lock_wake(std::atomic<LockWord>& b) noexcept { threading::unpark(&b, false); }

void others_come() noexcept
{
    if (threading::self == nullptr && first_entered.load(std::memory_order_acquire) == &ctx()) {
        // (the first thread has a record from here on, which its shared_step() needs)
        threading::open_main();
        if (snakehead::gc::unrooted_frames() == 0)
            leave_outermost();
    }
    threading::World& w = threading::world();
    std::lock_guard<std::mutex> hold(w.lock);
    w.others = true;
    snakehead::gc::several_threads_are(true);
}
bool others_came() noexcept
{
    threading::World& w = threading::world();
    std::lock_guard<std::mutex> hold(w.lock);
    return w.others;
}

void leave_outermost() noexcept
{
    threading::Record* const r = threading::self;
    // (a job run on this thread has a heap and a depth of its own)
    if (r == nullptr || r->thread != nullptr || threading::outside || snakehead::gc::current_heap().state.apart)
        return;
    // (one thread left: nobody asks for a stop)
    if (snakehead::gc::one_thread_left())
        return;
    threading::outside = true;
    threading::enter_outside(*r);
}
void enter_outermost()
{
    if (!threading::outside)
        return;
    threading::outside = false;
    threading::leave_blocked(*threading::self);
    // What a thread of the host's dropped is collected as it comes back: nobody else takes its steps.
    static thread_local bool collecting = false;
    if (threading::self->hosts && !collecting) {
        collecting = true;
        (void)snakehead::collect_step();
        collecting = false;
        if (threading::outside) {   // (a generator's cleanup made an entry of its own)
            threading::outside = false;
            threading::leave_blocked(*threading::self);
        }
    }
}
bool begin_handle()
{
    if (threading::self == nullptr) {
        const Context* const first = first_entered.load(std::memory_order_acquire);
        if (first != nullptr && first != &ctx() && !snakehead::gc::current_heap().state.apart && others_came())
            threading::open_other();
        return false;
    }
    if (!threading::outside || !threading::self->hosts)
        return false;
    threading::leave_blocked(*threading::self);
    return true;
}
void end_handle(bool parked) noexcept
{
    if (parked)
        threading::enter_outside(*threading::self);
}

std::atomic<LockWord>& global_lock(const void* p) noexcept
{
    static std::atomic<LockWord> locks[64];
    return locks[(reinterpret_cast<std::uintptr_t>(p) >> 3) % 64];
}
#endif

}  // namespace snakehead::detail
#endif
