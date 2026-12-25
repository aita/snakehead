// The program's driver (hand-written; run.py is its CPython twin): 2500 frames under a host entry each, the collector's step
// after each, once by collect_step() and once by collect_within(). The script's thread has ended, so
// nobody but the host gives the shared heap its time. "bounded" when the process grew by a part of what the frames
// dropped, some 26 MB each time (tested where the system says how large a process was at most, and not with a sanitizer, which
// keeps freed memory of its own).
#include <cstdint>
#if __has_include(<sys/resource.h>)
#include <sys/resource.h>
#endif

#ifdef SNAKEHEAD_NO_MODULES
#include "shared_frames.hpp"
#include "snakehead/snakehead.hpp"
#else
import snakehead;
import shared_frames;
#endif

#if defined(__has_feature)
#if __has_feature(address_sanitizer) || __has_feature(thread_sanitizer)
#define SANITIZED
#endif
#endif

namespace {

// The most memory the process had, in KiB
std::int64_t most_memory()
{
#if __has_include(<sys/resource.h>) && !defined(__SANITIZE_ADDRESS__) && !defined(__SANITIZE_THREAD__) && !defined(SANITIZED)
    rusage u{};
    getrusage(RUSAGE_SELF, &u);
#if defined(__APPLE__)
    return u.ru_maxrss / 1024;
#else
    return u.ru_maxrss;
#endif
#else
    return 0;
#endif
}

template <class Step>
void frames(const char* name, Step step)
{
    snakehead::Handle<snk::shared_frames::World*> world;
    if (snakehead::guarded_call([&] { world = snk::shared_frames::setup(); }))
        return;
    const std::int64_t before = most_memory();
    for (int i = 0; i < 2500; ++i) {
        if (snakehead::guarded_call([&] { snk::shared_frames::frame(world.get()); }))
            return;
        step();
    }
    snakehead::print(snk::shared_frames::report(world.get()));
    const std::int64_t grown = most_memory() - before;
    snakehead::print(snakehead::str(name), snakehead::str(grown < 12 * 1024 ? "bounded" : "not bounded"));
    snakehead::print_stderr(snakehead::format("grown by ", grown, " KiB"));
}

void run()
{
    if (snakehead::guarded_call([] { snk::shared_frames::snk_h_start(); }))
        return;
    frames("collect_step", [] { snakehead::collect_step(); });
    frames("collect_within", [] { snakehead::collect_within(200'000); });
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
