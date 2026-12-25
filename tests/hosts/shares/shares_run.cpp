// The host of shares.py, by what its build defines: SHARES: a Handle is shared, and a thread of the host's uses it beside
// the first one; BEGINS: begin_sharing() alone; ENTERS: the second thread enters with neither; HOLDS: a fatal error stops the first thread, which
// has the lock that the second one waits for; none: one thread.
#include <atomic>
#include <chrono>
#include <thread>

import snakehead;
import shares;

namespace {

void run()
{
    snakehead::Handle<snk::shares::Counter*> counter;
    if (snakehead::guarded_call([&] {
            snk::shares::snk_h_start();
            counter = snk::shares::setup();
        }))
        return;
#if defined(BEGINS)
    snakehead::begin_sharing();
#endif
#if defined(SHARES) || defined(HOLDS)
    snakehead::begin_sharing();
    counter.share();
#endif
#if defined(HOLDS)
    std::atomic<bool> held{false};
    std::thread waits([&] {
        while (!held)
            std::this_thread::yield();
        if (snakehead::guarded_call([&] { snk::shares::add(counter.get(), "waits"); }))
            return;
    });
    const bool stopped = snakehead::guarded_call([&] {
        snk::shares::hold();
        held = true;
        std::this_thread::sleep_for(std::chrono::milliseconds(200));   // (the other sleeps by now)
        snakehead::fatal(snakehead::Fatal::memory, "under a Lock (test)");
    });
    waits.join();
    if (!stopped || snakehead::stopped() != snakehead::Fatal::memory)
        return;
    snakehead::restart();
#endif
#if defined(SHARES) || defined(ENTERS)
    std::thread other([&] {
        if (snakehead::guarded_call([&] { snk::shares::add(counter.get(), "other"); }))
            return;
    });
#endif
    if (snakehead::guarded_call([&] { snk::shares::add(counter.get(), "first"); }))
        return;
#if defined(SHARES) || defined(ENTERS)
    other.join();
#endif
    snakehead::print(snk::shares::report(counter.get()));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
