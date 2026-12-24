// SPDX-License-Identifier: MIT
// The driver of the host's log test (run.py is its CPython twin): a host whose log is standard output.
#include <cstdint>
#include <cstdio>
#include <span>
#include <string>
#include <string_view>

#include "snakehead/host.h"
#ifdef SNAKEHEAD_NO_MODULES
#include "journal.hpp"
#include "snakehead/snakehead.hpp"
#else
import snakehead;
import journal;
#endif

namespace {

int taken = 0;

// by the runtime, whose buffer the program prints to: the lines of the two stay in order (docs/hosts.md)
template<class... Ts>
void say(const char* format, Ts... values)
{
    char text[8192];
    const int n = std::snprintf(text, sizeof text, format, values...);
    snakehead::write_text(snakehead::Stream::out, std::string(text, static_cast<std::size_t>(n)));
}

// the C++ sink: the views, and the record as JSON without its time
void to_log(const snakehead::log::HostRecord& r, void* data)
{
    ++*static_cast<int*>(data);
    std::string keys;
    for (const std::string_view k : r.keys)
        keys += std::string(" ") + std::string(k);
    char line[4096];
    const std::size_t n = snakehead::log::to_json(r, line, sizeof line);
    const std::string json(line, n);
    say("host: %d %.*s%s | %s", r.level, static_cast<int>(r.logger.size()), r.logger.data(), keys.c_str(),
                json.substr(json.find(',') + 1).c_str());
}

// the C sink: the record as text, without its time
void to_c_log(const struct snakehead_log_record* r, void*)
{
    char line[256];
    const std::size_t n = snakehead_log_line(r, line, sizeof line);
    say("C host: %d %.*s | %.*s", r->level, static_cast<int>(r->msg.size), r->msg.data, static_cast<int>(n - 13), line + 13);
}

void own(int level, const char* msg)
{
    const std::string_view keys[] = {"frame", "token", "secret"};
    const snakehead::log::Value values[] = {snakehead::log::Value::of(std::int64_t{7}), snakehead::log::Value::of(std::string_view("a b")),
                                            snakehead::log::Value::of(true)};
    snakehead::log::emit(level, "engine", msg, keys, values);
}

void run()
{
    snk::journal::snk_h_start();   // the modules' top level: mine() needs snakehead.log's
    snakehead::log::set_host_sink(&to_log, &taken);
    snk::journal::work(1);
    own(snakehead::log::level_info, "the host's");
    own(snakehead::log::level_debug, "off");
    snakehead::log::set_level("journal.db", snakehead::log::level_debug);
    snk::journal::work(2);
    snakehead::log::apply("debug,journal.db=error");
    snk::journal::work(3);
    snk::journal::mine(true);
    snk::journal::work(4);
    own(snakehead::log::level_error, "to the program's");
    own(snakehead::log::level_error, "dropped");
    snk::journal::mine(false);
    snakehead_log_set_sink(&to_c_log, nullptr);
    snakehead_log_apply("");
    snakehead_log_set_level("journal", 40);
    snk::journal::work(5);
    own(snakehead::log::level_warning, "through C");
    say("%d taken\n", taken);
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_main(run, argc, argv);
}
