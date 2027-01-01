// The entries test's host (hand-written host code): a task class the script derives from;
// the driver (entries_run.cpp) runs each task under a host entry of its own, as an engine
// runs a script callback.
module;

export module tasks;

import snakehead;

export namespace tasks {

struct Task : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    virtual void run() {}
};

// A host class with a script list as a field: stubgen leaves it out (only snakehead::member<T> and
// snakehead::member_vec<T> fields are traced, by the trace function stubgen generates; SPEC.md 5.2
// B3, tests/hosts/tree).
struct Holder : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    snakehead::list<Task*> tasks;
};

// Runs task->run() with no host entry of its own, so the stub does not mark it @reenters:
// a fault in the script code it runs must stop the program (tests/expect/crossing).
void run_unmarked(Task* task) noexcept { task->run(); }

// A new task on the script heap: its stub marks it @allocates (tasks.stubgen.py).
Task* fresh_task() noexcept { return snakehead::make<Task>(); }

// The same without @allocates in its stub: calling it must stop the program
// (tests/expect/allocating).
Task* sneaky_task() noexcept { return snakehead::make<Task>(); }

}  // namespace tasks

const snakehead::GcType tasks::Task::gc_type = snakehead::heap_type<tasks::Task>();
const snakehead::Descriptor tasks::Task::descriptor = snakehead::describe<tasks::Task>("Task", "tasks");
const snakehead::GcType tasks::Holder::gc_type = snakehead::heap_type<tasks::Holder>();
const snakehead::Descriptor tasks::Holder::descriptor = snakehead::describe<tasks::Holder>("Holder", "tasks");
