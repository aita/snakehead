// The program's driver (hand-written; run.py is its CPython twin): each of the script's
// tasks, then raise_boom(), under a host entry each, then the script's after(). An
// ordinary translation unit, so it may import both the host and the script module.
import snakehead;
import tasks;
import entries;

namespace {

void run()
{
    for (tasks::Task* t : entries::tasks()) {
        if (snakehead::guarded_call([&] { t->run(); }))
            snakehead::print("entry:", snakehead::str(snakehead::fault_name()));
        else
            snakehead::print("entry: returned");
    }
    if (snakehead::guarded_call([] { entries::raise_boom(); }))
        snakehead::print("entry:", snakehead::str(snakehead::fault_name()));
    else
        snakehead::print("entry: returned");
    entries::after();
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_main(run, argc, argv);
}
