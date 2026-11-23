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

}  // namespace tasks

const snakehead::Descriptor tasks::Task::descriptor{"Task", nullptr, sizeof(tasks::Task)};
