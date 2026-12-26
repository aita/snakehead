// SPDX-License-Identifier: MIT
// runtime_test: threads
// A bad SNAKEHEAD_HASH_SEED under a host (docs/design/core-tables.md, "The hashes, and their secret"): its process goes on with
// a secret drawn, and its sink is told once, whichever thread hashes first. The sink may itself hash a str.
#include <cstdio>
#include <cstdlib>
#include <string>
#include <thread>
#include <vector>

#include "snakehead/snakehead.hpp"

using namespace snakehead;

namespace {

std::string told;
int calls = 0;
std::int64_t in_sink = 0;

void sink(Stream stream, const std::string& line, void*)
{
    ++calls;
    told = (stream == Stream::err ? "err: " : "out: ") + line;
    in_sink = snk_hash_text("a text", 6);
}

}  // namespace

int main()
{
#if defined(_WIN32)
    _putenv_s("SNAKEHEAD_HASH_SEED", "-1");
#else
    setenv("SNAKEHEAD_HASH_SEED", "-1", 1);
#endif
    set_stream_sink(&sink, nullptr);
    std::vector<std::int64_t> found(8);
    std::vector<std::thread> threads;
    for (std::int64_t& f : found)
        threads.emplace_back([&f] { f = snk_hash_text("a text", 6); });
    for (std::thread& t : threads)
        t.join();
    bool same = in_sink == found[0];
    for (const std::int64_t f : found)
        same = same && f == found[0];
    const bool ok = same && calls == 1 && told == "err: SNAKEHEAD_HASH_SEED must be \"random\" or an integer in range [0; 4294967295]: a random secret is taken";
    std::printf("%s: %d calls, %s\n", ok ? "ok" : "FAIL", calls, told.c_str());
    return ok ? 0 : 1;
}
