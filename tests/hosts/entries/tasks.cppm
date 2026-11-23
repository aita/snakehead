// The entries test's host (hand-written host code): a task class the script derives from;
// the driver (entries_run.cpp) runs each task under a host entry of its own, as an engine
// runs a script callback.
module;

export module tasks;

import snakehead;

export namespace tasks {

struct Task : snakehead::Object {
    static const snakehead::Descriptor descriptor;

    virtual void run() {}
};

// Runs task->run() with no host entry of its own, so the stub does not mark it @reenters:
// a fault in the script code it runs must stop the program (tests/expect/crossing).
void run_unmarked(Task* task) noexcept { task->run(); }

// A new task on the script heap: its stub marks it @allocates (tasks.snkstub).
Task* fresh_task() noexcept { return snakehead::make<Task>(); }

// The same without @allocates in its stub: calling it must stop the program
// (tests/expect/allocating).
Task* sneaky_task() noexcept { return snakehead::make<Task>(); }

}  // namespace tasks

const snakehead::Descriptor tasks::Task::descriptor{"Task", nullptr, sizeof(tasks::Task)};
