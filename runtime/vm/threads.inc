// SPDX-License-Identifier: MIT
// Part of vm.cpp: the threads of `threading` on the register VM (docs/design/vm-threads.md).
//
// Threads of the system's, of which one at a time runs the program: the one that holds the turn. The VM's state (the
// registers, the frames and what belongs to a run) is one set of globals, which compiled code and the interpreter reach
// where they always did; it is the state of the thread that ran last (`resident`), and another one that takes the turn puts
// that aside and its own in its place. All of them share the one heap: the collector runs on whichever has the turn, and
// traces the states put aside, the others' C stacks and their exceptions with its own.
//
// The turn is given up around every wait of the runtime's (snakehead::threading::Blocked: a lock, a sleep, a read) and, where
// another thread has waited 5 ms for it, at a safe point (interrupt_turn), as CPython's GIL is.
//
// What the program sees of a wait is a word of an object (a Lock's _state, a Thread's _done), read and written with the
// turn alone. Who waits for one stands in `waiters`, by the word's address.

namespace {
// -- the turn ---------------------------------------------------------------------------------------

struct Turn {
    std::mutex lock;
    std::condition_variable free;    // it was given up
    std::condition_variable taken;   // another thread has it
    bool held = true;                // (made by the thread that runs)
    int waiting = 0;
    std::uint64_t changes = 0;       // how often it went to another thread
    VmThread* last = nullptr;
};
Turn* turn = nullptr;   // (null until a thread is started: a program without threads pays one test of a pointer at a wait. Never destroyed)
thread_local VmThread* me = nullptr;
#if defined(SNAKEHEAD_GC_STRESS)
constexpr auto turn_time = std::chrono::microseconds(50);   // (tests: a turn at nearly every safe point)
#else
constexpr auto turn_time = std::chrono::milliseconds(5);
#endif

// The state in the globals put aside, as that of the thread it is
void put_aside(VmThread& t)
{
    t.regs.assign(regs, regs_used);
    t.frames.assign(frames, frames + nframes);
    t.loops = vm_loops;
    t.own_entries = own_entries;
    t.stack_top = c_stack_top;
    t.unrooted = snakehead::gc::unrooted_frames();
    t.vm_handling = vm_handling;
    t.native_image = native_image;
#if SNAKEHEAD_VM_JIT
    t.units = jit::change_units({});
#endif
#if SNAKEHEAD_VM_BORDER
    t.holding = Holding::innermost;
#endif
}
void put_in_place(VmThread& t)
{
    const std::size_t before = static_cast<std::size_t>(regs_used - regs);
    std::copy(t.regs.begin(), t.regs.end(), regs);
    for (std::size_t i = t.regs.size(); i < before; i++)   // (what is above the registers in use is 0: they are traced up to there)
        regs[i].u = 0;
    regs_used = regs + t.regs.size();
    std::copy(t.frames.begin(), t.frames.end(), frames);
    nframes = static_cast<int>(t.frames.size());
    vm_loops = t.loops;
    own_entries = t.own_entries;
    c_stack_top = t.stack_top;
    snakehead::gc::set_unrooted_frames(t.unrooted);
    vm_handling = t.vm_handling;
    native_image = t.native_image;
#if SNAKEHEAD_VM_JIT
    (void)jit::change_units(t.units);
#endif
#if SNAKEHEAD_VM_BORDER
    Holding::innermost = t.holding;
#endif
}

void take_turn(VmThread& t)
{
    {
        std::unique_lock<std::mutex> hold(turn->lock);
        turn->waiting++;
        while (turn->held) {
            const std::uint64_t changes = turn->changes;
            if (turn->free.wait_for(hold, turn_time) == std::cv_status::timeout && turn->held && turn->changes == changes)
                snakehead::detail::interrupt_state.fetch_or(snakehead::detail::interrupt_turn, std::memory_order_relaxed);
        }
        turn->waiting--;
        turn->held = true;
        if (turn->last != &t) {
            turn->last = &t;
            turn->changes++;
            turn->taken.notify_all();
        }
        snakehead::detail::interrupt_state.fetch_and(~snakehead::detail::interrupt_turn, std::memory_order_relaxed);
    }
    if (resident != &t) {
        if (resident != nullptr)
            put_aside(*resident);
        put_in_place(t);
        resident = &t;
    }
    raised_here = &ctx().raised;
    handling_here = &ctx().handling;
    if (!t.rooted) {
        t.rooted = true;
        unrooted_threads--;
    }
    t.stack_now = nullptr;
    // (the collector's flag is a thread's own: a step may be due that another thread's allocation made so)
    snakehead::gc::detail::set_step_due(true);
}

// Gives it up. What this thread's C++ holds is found from here on in its stack, from this frame up, and in a copy of the
// registers that a call saves.
#if defined(__clang__) || defined(__GNUC__)
__attribute__((no_sanitize("address"), noinline))
#endif
void give_turn(VmThread& t, bool until_taken)
{
    std::uintptr_t low[1] = {};
    __builtin_unwind_init();
    asm volatile("" : : "r"(low) : "memory");
    const auto* const top = static_cast<const std::uintptr_t*>(__builtin_frame_address(0));
    std::size_t n = 0;
    for (const std::uintptr_t* p = low; p < top + 24 && n < std::size(t.saved); p++)
        t.saved[n++] = *p;
    t.nsaved = n;
    t.stack_now = low;
    if (!may_collect_here()) {
        t.rooted = false;
        unrooted_threads++;
    }
    std::unique_lock<std::mutex> hold(turn->lock);
    const std::uint64_t changes = turn->changes;
    turn->held = false;
    turn->free.notify_one();
    // (else this thread, which runs, would have it again before the one that waits has woken)
    while (until_taken && turn->waiting > 0 && turn->changes == changes)
        turn->taken.wait(hold);
}

// (errno is the system call's, before a wait and after it)
struct SavedErrno {
    int value = errno;
    ~SavedErrno() { errno = value; }
};
bool wait_begins() noexcept
{
    if (me == nullptr || me->waits)
        return false;
    const SavedErrno saved;
    me->waits = true;
    give_turn(*me, false);
    return true;
}
void wait_ends() noexcept
{
    const SavedErrno saved;
    take_turn(*me);
    me->waits = false;
}
// At a safe point, another thread has waited long enough
void turn_wanted() noexcept
{
    if (me == nullptr || me->waits)
        return;
    // In the middle of a step of a built-in iterator (iter(), enumerate(): a generator of the compiler's own, as M_CLOSE says), which another
    // thread may step too: CPython's is one step for all. At the next safe point then
    if (nframes > 0 && frames[nframes - 1].gen != nullptr && frames[nframes - 1].fn->name.starts_with('$'))
        return;
    give_turn(*me, true);
    take_turn(*me);
}

// -- what the collector traces of the others -----------------------------------------------------------

#if defined(__clang__) || defined(__GNUC__)
__attribute__((no_sanitize("address")))
#endif
void trace_threads(Tracer& t) noexcept
{
    const auto range = [&](const void* from, const void* to) { snakehead::gc::conservative::mark_range(t, from, to, &snakehead::detail::Buffer::gc_type); };
    mark_raw(t, at_end_work);
    for (const VmThread* o : all_threads) {
        mark_raw(t, o->run);
        mark_raw(t, o->object);
        if (o == resident)   // (the one that has the turn)
            continue;
        trace_frames(t, const_cast<Word*>(o->regs.data()), static_cast<std::uint32_t>(o->regs.size()), o->frames.data(), static_cast<int>(o->frames.size()));
        if (o->stack_now != nullptr) {
            range(o->saved, o->saved + o->nsaved);
            if (o->stack_top != nullptr && o->stack_now < o->stack_top)
                range(o->stack_now, o->stack_top);
        }
        if (o->context != nullptr)
            snakehead::detail::trace_context(t, *o->context);
    }
}

// -- waits for a word of an object ----------------------------------------------------------------------

using WaitClock = std::chrono::steady_clock;
struct Waiter {
    const Word* key;
    std::mutex lock;
    std::condition_variable wake;
    bool woken = false;
};
std::vector<Waiter*> waiters;   // (changed with the turn alone, as the words are)

void wake(const Word* key, bool all)
{
    for (std::size_t i = 0; i < waiters.size();) {
        Waiter* const w = waiters[i];
        if (w->key != key) {
            i++;
            continue;
        }
        waiters.erase(waiters.begin() + static_cast<std::ptrdiff_t>(i));
        {
            const std::lock_guard<std::mutex> hold(w->lock);
            w->woken = true;
        }
        w->wake.notify_one();   // (its frame is there until it has the turn again)
        if (!all)
            return;
    }
}

enum class Waited : std::uint8_t { woken, timed_out, interrupted };
// Until wake(key), at most until the deadline (null: none). The main thread looks for a Ctrl+C every 50 ms
Waited wait_for(const Word* key, const WaitClock::time_point* deadline, bool interruptible)
{
    Waiter w{key, {}, {}, false};
    waiters.push_back(&w);
    interruptible = interruptible && snakehead::takes_interrupts();
    Waited how = Waited::woken;
    {
        const snakehead::threading::Blocked waiting;
        std::unique_lock<std::mutex> hold(w.lock);
        while (!w.woken) {
            const auto now = WaitClock::now();
            if (interruptible && snakehead::interrupt_pending()) {
                how = Waited::interrupted;
                break;
            }
            if (deadline != nullptr && now >= *deadline) {
                how = Waited::timed_out;
                break;
            }
            if (!interruptible && deadline == nullptr) {
                w.wake.wait(hold);
                continue;
            }
            auto until = interruptible ? now + std::chrono::milliseconds(50) : *deadline;
            if (deadline != nullptr && *deadline < until)
                until = *deadline;
            w.wake.wait_until(hold, until);
        }
    }
    std::erase(waiters, &w);
    return w.woken ? Waited::woken : how;
}
bool deadline_after(double timeout, WaitClock::time_point* deadline)
{
    if (timeout < 0)
        return false;
    *deadline = WaitClock::now() + std::chrono::nanoseconds(static_cast<std::int64_t>(timeout * 1e9));
    return true;
}

// The field of a class of stdlib/threading.py's or a file's that such a word is
Word* wait_word(Word object, std::string_view field)
{
    // (a private one has its name in <>, that no code finds it by)
    const VClass* const c = class_of(object.p);
    std::size_t i = 0;
    while (i < c->fields.size() && c->fields[i] != field && !(c->fields[i].size() == field.size() + 2 && c->fields[i].substr(1, field.size()) == field))
        i++;
    if (i == c->fields.size())
        vm_fatal("a class of threading's without the field its natives use");
    return &fields_of(object.p)[i];
}
bool is_zero(const Word* w) { return iv(*w) == Int(0); }

bool take_lock(Word* state, bool blocking, double timeout, bool interruptible)
{
    WaitClock::time_point until;
    const bool limited = blocking && deadline_after(timeout, &until);
    while (!is_zero(state)) {
        if (!blocking)
            return false;
        switch (wait_for(state, limited ? &until : nullptr, interruptible)) {
        case Waited::timed_out: return is_zero(state) ? (*state = wi(1), true) : false;
        case Waited::interrupted:
            if (!snakehead::detail::safepoint_slow())
                return false;
            break;
        case Waited::woken: break;
        }
    }
    *state = wi(1);
    return true;
}
void let_go(Word* state)
{
    if (is_zero(state))
        return raise_text<RuntimeError>("release unlocked lock");
    *state = wi(0);
    wake(state, false);
}

// A file's _held and _holder (snakehead::threading::claim): false on the thread that has it already
bool claim_file(Word file)
{
    const Word mine = wi(thread_number());
    Word* const held = wait_word(file, "_held");
    if (!is_zero(held)) {
        if (iv(*wait_word(file, "_holder")) == iv(mine))
            return false;
        (void)take_lock(held, true, -1.0, false);
    }
    *held = wi(1);
    *wait_word(file, "_holder") = mine;
    return true;
}
void unclaim_file(Word file)
{
    *wait_word(file, "_holder") = wi(0);
    Word* const held = wait_word(file, "_held");
    *held = wi(0);
    wake(held, false);
}
bool claim_file_now(Word file)
{
    Word* const held = wait_word(file, "_held");
    if (!is_zero(held))
        return false;
    *held = wi(1);
    return true;
}
void unclaim_file_now(Word file)
{
    Word* const held = wait_word(file, "_held");
    *held = wi(0);
    wake(held, false);
}

// -- the import of a module --------------------------------------------------------------------------------

// The modules whose top is running, each with its thread (0 as none: it is over, or raised)
struct Importing {
    std::string name;
    std::int64_t thread;
    Word running;   // (what the others wait for)
};
std::vector<Importing*> importing;
std::vector<std::string> ran_imports;   // those that have run
std::vector<std::pair<std::int64_t, std::int64_t>> import_waits;   // a thread, and the one whose import it waits for

// Whether the calling thread runs the module's top now; it says import_ends() then. Another one's is waited for: false once
// it has run. False at once on the thread that runs it, and where waiting would close a circle of threads that wait for each
// other's modules: those see the module as far as it has come, as in CPython.
bool import_begins(const std::string& name)
{
    const std::int64_t mine = thread_number();
    for (;;) {
        Importing* now = nullptr;
        for (Importing* i : importing)
            if (i->name == name)
                now = i;
        if (now == nullptr) {
            importing.push_back(new Importing{name, mine, wi(1)});
            return true;
        }
        for (std::int64_t t = now->thread; t != 0;) {
            if (t == mine)
                return false;
            std::int64_t next = 0;
            for (const auto& [who, whose] : import_waits)
                if (who == t)
                    next = whose;
            t = next;
        }
        import_waits.emplace_back(mine, now->thread);
        (void)wait_for(&now->running, nullptr, false);
        std::erase_if(import_waits, [&](const auto& w) { return w.first == mine; });
        if (std::find(ran_imports.begin(), ran_imports.end(), name) != ran_imports.end())
            return false;
    }
}
void import_ends(const std::string& name, bool ran)
{
    for (std::size_t i = 0; i < importing.size(); i++)
        if (Importing* const now = importing[i]; now->name == name) {
            importing.erase(importing.begin() + static_cast<std::ptrdiff_t>(i));
            if (ran)
                ran_imports.push_back(name);
            wake(&now->running, true);
            delete now;   // (its address was a key alone)
            return;
        }
}

// -- a thread's run --------------------------------------------------------------------------------------

std::int64_t thread_number() noexcept { return me != nullptr ? me->number : 1; }

void thread_main(VmThread* t)
{
    me = t;
    snakehead::set_takes_interrupts(false);   // (as CPython, the main thread takes Ctrl+C)
    snakehead::detail::register_kept_states();
    take_turn(*t);
    t->context = &ctx();
    {
        const StackTop top;
        (void)call_value(t->run, nullptr, 0);
        if (stopped() != Fatal::none) [[unlikely]]
            snakehead::fatal_exit(stopped());   // (its report is written: no thread runs on after one)
        if (raised()) {
            const BaseException* const e = take_raised();
            if (!is_instance(e, &SystemExit::descriptor))
                snakehead::detail::write_report("Exception in thread " + t->name + ":\n" + format_exception(e).text());
        }
        set_handling(nullptr);
        ctx().fault_object = nullptr;
        close_dropped_now();
        snakehead::detail::run_cleanups(false);
        snakehead::detail::hand_over_cleanups();
    }
    Word* const done = wait_word(t->object, "_done");
    *done = wi(1);
    wake(done, true);
    std::erase(all_threads, t);
    // (its registers are nobody's: the next one to take the turn clears them)
    resident = nullptr;
    me = nullptr;
    {
        const std::lock_guard<std::mutex> hold(turn->lock);
        turn->held = false;
        turn->last = nullptr;
        turn->changes++;
        turn->taken.notify_all();
        turn->free.notify_one();
    }
    delete t;
}

// The main thread's 8 MiB, not what the system gives by default (runtime/src/threads.cpp)
constexpr std::size_t thread_stack = std::size_t{8} << 20;
#if defined(_WIN32)
bool start_native(VmThread* t)
{
    const HANDLE h = CreateThread(nullptr, thread_stack, [](LPVOID data) -> DWORD { return thread_main(static_cast<VmThread*>(data)), 0; }, t, STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
    return h != nullptr && (CloseHandle(h), true);
}
#else
bool start_native(VmThread* t)
{
    pthread_attr_t a;
    if (pthread_attr_init(&a) != 0)
        return false;
    pthread_t made;
    const bool ok = pthread_attr_setstacksize(&a, thread_stack) == 0 && pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED) == 0
                    && pthread_create(&made, &a, [](void* data) -> void* { return thread_main(static_cast<VmThread*>(data)), nullptr; }, t) == 0;
    pthread_attr_destroy(&a);
    return ok;
}
#endif

// The first start: the thread that runs, the program's main one, gets a record too
void open_threads()
{
    if (turn != nullptr)
        return;
    turn = new Turn;
    auto* const first = new VmThread;
    first->number = 1;
    first->name = "MainThread";
    first->context = &ctx();
    snakehead::detail::register_kept_states();
    all_threads.push_back(first);
    turn->last = resident = me = first;
    snakehead::threading::wait_begins = &wait_begins;
    snakehead::threading::wait_ends = &wait_ends;
    snakehead::threading::turn_wanted = &turn_wanted;
    snakehead::threading::in_wait = []() noexcept { return me != nullptr && me->waits; };
    snakehead::threading::thread_here = &thread_number;
}

void start_thread(Word object, Word name, Word run)
{
    Word* const started = wait_word(object, "_started");
    if (!is_zero(started))
        return raise_text<RuntimeError>("threads can only be started once");
    open_threads();
    static std::int64_t last_number = 1;
    auto* const t = new VmThread;
    t->number = ++last_number;
    t->name = as_str_text(name);
    t->run = run;
    t->object = object;
    *started = wi(1);
    *wait_word(object, "_ident") = wi(t->number);
    all_threads.push_back(t);
    if (!start_native(t)) {
        std::erase(all_threads, t);
        delete t;
        *started = wi(0);
        *wait_word(object, "_ident") = wi(0);
        raise_text<RuntimeError>("can't start new thread");
    }
}

bool join_thread(Word object, double timeout)
{
    WaitClock::time_point until;
    const bool limited = deadline_after(timeout, &until);
    Word* const done = wait_word(object, "_done");
    while (is_zero(done))
        switch (wait_for(done, limited ? &until : nullptr, true)) {
        case Waited::timed_out: return !is_zero(done);
        case Waited::interrupted:
            if (!snakehead::detail::safepoint_slow())
                return false;
            break;
        case Waited::woken: break;
        }
    return true;
}

// What C code runs where the program ends under its threads (stdlib/snakehead_system_build.py: the open files' unwritten bytes)
void (*when_cut_short)() = nullptr;

// The program's end waits for every thread's (CPython's threading._shutdown). False: Ctrl+C cut the wait short
bool wait_for_threads()
{
    if (at_end_work.u != 0) {
        const Word work = at_end_work;
        at_end_work.u = 0;
        (void)call_value(work, nullptr, 0);
        if (raised())
            (void)take_raised();
    }
    while (all_threads.size() > 1) {
        Word* done = nullptr;
        for (const VmThread* t : all_threads)
            if (t != me)
                done = wait_word(t->object, "_done");
        if (wait_for(done, nullptr, true) == Waited::interrupted)
            return false;
    }
    return true;
}
}  // namespace
extern "C" void snakehead_when_cut_short(void (*run)()) { when_cut_short = run; }
