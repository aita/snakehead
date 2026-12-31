// SPDX-License-Identifier: MIT
// The host of every load of this directory (<load>_run.cpp includes it after the imports, with
// LOAD the script's module): the script's frame() under a host entry, once a frame, and a step
// of the collector between two, as an engine does; it uses the script's objects inside entries alone and
// says so (build(host_enters=True)). Prints report() on stdout (run.py is the CPython twin); with a second argument, the frames' times on stderr.
//     <load> FRAMES [time]
namespace {

int frames = 100;
bool timed = false;

void run()
{
    snakehead::Handle<LOAD::World*> world;
    if (snakehead::guarded_call([&] { world = LOAD::setup(); }))
        std::exit(3);
    std::vector<double> times(static_cast<std::size_t>(frames));
    for (double& t : times) {
        const auto start = std::chrono::steady_clock::now();
        if (snakehead::guarded_call([&] { LOAD::frame(world.get()); }))
            std::exit(3);
        snakehead::collect_step();
        t = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - start).count();
    }
    if (snakehead::guarded_call([&] { std::printf("%lld\n", static_cast<long long>(LOAD::report(world.get()).value())); }))
        std::exit(3);
    if (timed && frames > 0) {
        std::sort(times.begin(), times.end());
        std::fprintf(stderr, "median frame: %.3f us\n", times[times.size() / 2]);
    }
}

}  // namespace

int main(int argc, char** argv)
{
    if (argc > 1)
        frames = std::atoi(argv[1]);
    timed = argc > 2;
    return snakehead::run_host(run, argc, argv);
}
