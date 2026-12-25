// The program's driver (hand-written; run.py is its CPython twin): three threads of the host's and the first one, each 100 frames of a host
// entry, twice, so that the first three have ended and others come. The first thread collects between its frames.
#include <thread>
#include <vector>

#ifdef SNAKEHEAD_NO_MODULES
#include "own_threads.hpp"
#include "snakehead/snakehead.hpp"
#else
import snakehead;
import own_threads;
#endif

namespace {

void run()
{
    snakehead::Handle<snk::own_threads::Board*> board;
    if (snakehead::guarded_call([&] {
            snk::own_threads::snk_h_start();
            board = snk::own_threads::setup();
        }))
        return;
    snakehead::begin_sharing();
    board.share();
    const auto frames = [&board](int who, bool collects) {
        for (int frame = 0; frame < 100; ++frame) {
            if (snakehead::guarded_call([&] { snk::own_threads::work(board.get(), snakehead::Int(who), snakehead::Int(frame)); }))
                return;
            if (collects)
                snakehead::collect_step();
        }
    };
    for (int round = 0; round < 2; ++round) {
        std::vector<std::thread> others;
        for (int who = 1; who <= 3; ++who)
            others.emplace_back(frames, who, false);
        frames(0, true);
        for (std::thread& t : others)
            t.join();
    }
    if (snakehead::guarded_call([&] { snakehead::print(snk::own_threads::report(board.get())); }))
        return;
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
