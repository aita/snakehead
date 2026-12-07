// The tasks test's host (hand-written host code): a mock of the engine's 0.2 scheduler as SPEC.md
// 9.4 C6 proposes it, before the core's own exists. A task runs a coroutine (an async def's
// call); resuming it gives waiting, done, failed or faulted; what it waits on is a host object
// deriving from snakehead::Awaitable, whose result generated code reads after the suspension
// (typed per awaitable: Sleep gives an int, Fetch a str, Task nothing). The core carries no
// script values: the coroutine yields the awaitable, and the result stays in it. A waiter of a
// task that failed gets its exception; of one that faulted, TaskFailed (decision D6); of one
// that was cancelled, TaskCancelled. Both are this host's own exception classes, declared in
// its stub as any host class is (Snakehead knows neither by name). Cancel is deferred to the
// end of the tasks stage. The scheduler keeps its tasks in a table the collector reaches
// through a root tracer.
module;

#include <cstddef>
#include <cstdint>
#include <string_view>
#include <vector>

export module mockcore;

import snakehead;

export namespace mockcore {

// What a waiter gets at its suspension when the task it waits on faulted (decision D6).
struct TaskFailed : snakehead::Exception {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
};

// What a cancelled task gets where it waits, and what its waiters get.
struct TaskCancelled : snakehead::Exception {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
};

// Wakes at a frame: ready once the scheduler reaches it; its result is that frame.
struct Sleep : snakehead::Awaitable {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    std::int64_t due = 0;

    bool ready() const noexcept override;
    snakehead::Int result() const noexcept { return snakehead::Int(due); }
};

// A load that completes some frames later (one per character of its name) with a text; an
// empty name fails at once, with the TaskFailed the host makes for it.
struct Fetch : snakehead::Awaitable {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    std::int64_t due = 0;
    char text[40] = {};
    std::size_t size = 0;

    bool ready() const noexcept override;
    std::string_view result() const noexcept { return std::string_view(text, size); }
};

// A task: ready (awaitable) once its coroutine has ended; awaiting it gives nothing, or what
// it failed with.
struct Task : snakehead::Awaitable {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    std::int64_t id = 0;
    std::int64_t state = 0;   // 0 waiting, 1 done, 2 failed, 3 faulted, 4 cancelled
    bool cancel_requested = false;

    bool ready() const noexcept override { return state != 0; }
    void result() const noexcept {}

    // Asks for the task to be cancelled: TaskCancelled is thrown into it where it waits at the
    // end of this frame's tasks stage, not now (deferred, as C6 says), so cancel() runs no
    // script code. A task that has ended is not changed.
    void cancel() noexcept { cancel_requested = true; }
    std::int64_t number() noexcept { return id; }
};

// Runs the coroutine as a task from the next frame on (a new task is resumed first in the
// frame after the one it was spawned in). Allocates the Task: @allocates (mockcore.snkstub).
Task* spawn(snakehead::Coroutine<snakehead::NoneType>* coroutine) noexcept;

// Waits until `frames` frames later (0: ready now). @allocates.
Sleep* sleep(std::int64_t frames) noexcept;

// Loads `name`: ready len(name) frames later with "name!"; an empty name fails. @allocates.
Fetch* fetch(std::string_view name) noexcept;

// The frame the scheduler is in.
std::int64_t frame() noexcept;

// -- the driver's side (left out of the stub) ------------------------------------------------

// One frame's tasks stage: each task that is not waiting on an awaitable that is not ready is
// resumed once, in spawn order, under a host entry of its own; then the cancels asked for in
// the stage are carried out; then the frame advances. Prints each task's end. False when no
// task is left waiting.
bool run_frame() noexcept;

// Called once before the first frame: the scheduler's root tracer.
void install() noexcept;

}  // namespace mockcore

namespace {

struct Entry {
    mockcore::Task* task;
    snakehead::Coroutine<snakehead::NoneType>* coroutine;
    snakehead::Awaitable* waiting;   // what the task's coroutine waits on
};

std::vector<Entry> entries;
std::int64_t now = 0;

void trace_entries(snakehead::Tracer& t, void*) noexcept
{
    for (const Entry& e : entries) {
        snakehead::trace(t, e.task);
        snakehead::trace(t, e.coroutine);
        snakehead::trace(t, e.waiting);
    }
}

const char* state_name(std::int64_t s)
{
    switch (s) {
    case 1: return "done";
    case 2: return "failed";
    case 3: return "faulted";
    default: return "cancelled";
    }
}

// The task ended: what a waiter gets, and the line the driver prints.
void finish(std::size_t i, std::int64_t state, snakehead::BaseException* error, const char* detail)
{
    Entry& e = entries[i];
    e.task->state = state;
    e.task->error = snakehead::shaded(error);
    e.waiting = nullptr;
    if (detail != nullptr)
        snakehead::print("task", snakehead::Int(e.task->id), snakehead::str(state_name(state)), snakehead::str(detail));
    else
        snakehead::print("task", snakehead::Int(e.task->id), snakehead::str(state_name(state)));
}

// What the CPython twin reports as a fault (mockcore.py's FAULTS): an operation's error that the
// runtime raised as a pending exception (a region's record turns a fault into one, C3) faults
// the task as one that jumped out does.
bool is_fault_class(snakehead::BaseException* e)
{
    static const snakehead::Descriptor* const faults[] = {
        &snakehead::IndexError::descriptor,     &snakehead::KeyError::descriptor,
        &snakehead::ZeroDivisionError::descriptor, &snakehead::OverflowError::descriptor,
        &snakehead::AssertionError::descriptor, &snakehead::RecursionError::descriptor,
        &snakehead::MemoryError::descriptor,    &snakehead::ValueError::descriptor,
        &snakehead::TypeError::descriptor,      &snakehead::RuntimeError::descriptor};
    for (const snakehead::Descriptor* d : faults)
        if (snakehead::is_instance(e, d))
            return true;
    return false;
}

// resume(task) -> waiting | done | failed | faulted (C6). With `cancelling`, TaskCancelled is
// raised where the coroutine waits first (a coroutine that has not started ends at once). The
// script code may spawn tasks, so the entry is found again after it ran.
void resume(std::size_t i, bool cancelling)
{
    snakehead::Coroutine<snakehead::NoneType>* coroutine = entries[i].coroutine;
    if (cancelling && coroutine->state == 0) {
        coroutine->state = -1;
        finish(i, 4, snakehead::make<mockcore::TaskCancelled>(), nullptr);
        return;
    }
    snakehead::Awaitable* waits = nullptr;
    bool suspended = false;
    snakehead::BaseException* failed = nullptr;
    const bool faulted = snakehead::guarded_call([&] {
        if (cancelling)
            snakehead::raise(snakehead::make<mockcore::TaskCancelled>());
        suspended = coroutine->next(waits);
        if (!suspended && snakehead::raised())
            failed = snakehead::take_raised();
    });
    if (faulted) {
        // dead: neither resumed nor closed again (its cleanups ran during the unwind)
        finish(i, 3, snakehead::make<mockcore::TaskFailed>(), snakehead::fault_name());
    } else if (suspended) {
        entries[i].waiting = snakehead::shaded(waits);
    } else if (failed != nullptr) {
        if (snakehead::is_instance(failed, &mockcore::TaskCancelled::descriptor))
            finish(i, 4, failed, nullptr);
        else if (is_fault_class(failed)) {
            mockcore::TaskFailed* err = snakehead::make<mockcore::TaskFailed>();
            err->cause = failed;
            finish(i, 3, err, snakehead::type_of(failed)->name);
        } else
            finish(i, 2, failed, snakehead::type_of(failed)->name);
    } else {
        finish(i, 1, nullptr, nullptr);
    }
}

}  // namespace

const snakehead::GcType mockcore::TaskFailed::gc_type = snakehead::heap_type<mockcore::TaskFailed>();
const snakehead::Descriptor mockcore::TaskFailed::descriptor =
    snakehead::describe<mockcore::TaskFailed, snakehead::BaseException, snakehead::Exception>("TaskFailed", "mockcore");
const snakehead::GcType mockcore::TaskCancelled::gc_type = snakehead::heap_type<mockcore::TaskCancelled>();
const snakehead::Descriptor mockcore::TaskCancelled::descriptor =
    snakehead::describe<mockcore::TaskCancelled, snakehead::BaseException, snakehead::Exception>("TaskCancelled", "mockcore");
const snakehead::GcType mockcore::Sleep::gc_type = snakehead::heap_type<mockcore::Sleep>();
const snakehead::Descriptor mockcore::Sleep::descriptor = snakehead::describe<mockcore::Sleep>("Sleep");
const snakehead::GcType mockcore::Fetch::gc_type = snakehead::heap_type<mockcore::Fetch>();
const snakehead::Descriptor mockcore::Fetch::descriptor = snakehead::describe<mockcore::Fetch>("Fetch");
const snakehead::GcType mockcore::Task::gc_type = snakehead::heap_type<mockcore::Task>();
const snakehead::Descriptor mockcore::Task::descriptor = snakehead::describe<mockcore::Task>("Task");

bool mockcore::Sleep::ready() const noexcept { return now >= due; }
bool mockcore::Fetch::ready() const noexcept { return error != nullptr || now >= due; }

mockcore::Task* mockcore::spawn(snakehead::Coroutine<snakehead::NoneType>* coroutine) noexcept
{
    Task* t = snakehead::make<Task>();
    t->id = static_cast<std::int64_t>(entries.size()) + 1;
    entries.push_back(Entry{t, coroutine, nullptr});
    return t;
}

mockcore::Sleep* mockcore::sleep(std::int64_t frames) noexcept
{
    Sleep* s = snakehead::make<Sleep>();
    s->due = now + frames;
    return s;
}

mockcore::Fetch* mockcore::fetch(std::string_view name) noexcept
{
    Fetch* f = snakehead::make<Fetch>();
    f->due = now + static_cast<std::int64_t>(name.size());
    if (name.empty()) {
        f->error = snakehead::shaded(static_cast<snakehead::BaseException*>(snakehead::make<mockcore::TaskFailed>()));
        return f;
    }
    for (char c : name) {
        if (f->size + 1 >= sizeof f->text)
            break;
        f->text[f->size++] = c;
    }
    f->text[f->size++] = '!';
    return f;
}

std::int64_t mockcore::frame() noexcept { return now; }

bool mockcore::run_frame() noexcept
{
    // tasks spawned during the stage wait for the next frame
    const std::size_t n = entries.size();
    for (std::size_t i = 0; i < n; i++) {
        const Entry& e = entries[i];
        if (e.task->state != 0 || (e.waiting != nullptr && !e.waiting->ready()))
            continue;
        resume(i, false);
    }
    for (std::size_t i = 0; i < entries.size(); i++) {
        if (entries[i].task->state == 0 && entries[i].task->cancel_requested) {
            entries[i].task->cancel_requested = false;
            resume(i, true);
        }
    }
    now += 1;
    for (const Entry& e : entries)
        if (e.task->state == 0)
            return true;
    return false;
}

void mockcore::install() noexcept { snakehead::add_root_tracer(trace_entries, nullptr); }
