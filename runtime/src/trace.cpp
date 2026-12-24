// SPDX-License-Identifier: MIT
// Snakehead runtime, the host trace (trace.hpp): the file, the objects' numbers, and the events
// the runtime itself writes (a host's line on stdout, a fatal error).

#if defined(SNAKEHEAD_HOST_TRACE)   // (snakehead-formal build alone: any other build has nothing of it)
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <cstdlib>
#include <string>
#include <unordered_map>
#endif

namespace snakehead::host_trace {

namespace {

struct State {
    bool checked = false;
    std::FILE* file = nullptr;
    // host code runs until script code is called (a host's own main or runner, or run_main's
    // call of the program's entry: its B event)
    bool in_host = true;
    // each object's number, and whether it was first seen coming from the host
    std::unordered_map<const Object*, std::pair<std::uint64_t, bool>> numbers;
    // the safe points taken out of line since the last event
    std::uint64_t safepoints = 0;
};

State& state()
{
    static State s;
    return s;
}

}  // namespace

bool active()
{
    State& s = state();
    if (!s.checked) {
        s.checked = true;
        std::string path;
#if defined(_MSC_VER)
        char* env = nullptr;
        std::size_t len = 0;
        if (_dupenv_s(&env, &len, "SNAKEHEAD_HOST_TRACE") == 0 && env != nullptr) {
            path = env;
            std::free(env);
        }
        if (!path.empty() && fopen_s(&s.file, path.c_str(), "wb") != 0)
            s.file = nullptr;
#else
        const char* env = std::getenv("SNAKEHEAD_HOST_TRACE");
        if (env != nullptr)
            path = env;
        if (!path.empty())
            s.file = std::fopen(path.c_str(), "wb");
#endif
    }
    return s.file != nullptr;
}

void event(const std::string& line)
{
    if (!active())
        return;
    State& s = state();
    std::fputs(line.c_str(), s.file);
    std::fputc('\n', s.file);
    std::fflush(s.file);   // a fatal error ends the process with _Exit
    s.safepoints = 0;
}

void safepoint_seen()
{
    if (active())
        ++state().safepoints;
}

void interrupted()
{
    if (active())
        event("I\t" + std::to_string(state().safepoints));
}

bool& in_host() { return state().in_host; }

std::string escaped(std::string_view text)
{
    std::string out;
    for (char ch : text) {
        if (ch == '\\')
            out += "\\\\";
        else if (ch == '\t')
            out += "\\t";
        else if (ch == '\n')
            out += "\\n";
        else
            out += ch;
    }
    return out;
}

std::string object_value(const Object* o, bool from_host)
{
    State& s = state();
    const auto found = s.numbers.find(o);
    if (found != s.numbers.end())
        return (found->second.second ? "h:" : "o:") + std::to_string(found->second.first);
    const std::uint64_t n = s.numbers.size() + 1;
    s.numbers.emplace(o, std::make_pair(n, from_host));
    if (!from_host)
        return "o:" + std::to_string(n);
    const snakehead::gc::Type* t = o->type;
    const auto* d = t != nullptr ? static_cast<const Descriptor*>(t->extension) : nullptr;
    return "h:" + std::to_string(n) + ":" + (d != nullptr && d->type == t ? escaped(d->name) : std::string("?"));
}

void raised_event()
{
    const BaseException* e = ctx().raised;
    event(std::string("E\t") + escaped(descriptor_of(e)->name) + "\t" + escaped(exception_report_str(e).text()));
}

Entry::~Entry()
{
    if (!called_)
        return;
    const BaseException* e = ctx().raised;
    event(e != nullptr ? std::string("X\t") + escaped(descriptor_of(e)->name) : std::string("Q"));
    in_host() = true;
}

// (text.cpp, errors.cpp) a line host code writes on stdout; a fatal error's report
void host_line(Stream stream, const std::string& line)
{
    if (stream == Stream::out && active() && in_host())
        event("O\t" + escaped(line));
}

void fatal_event(const char* kind, const char* text)
{
    if (active())
        event(std::string("F\t") + escaped(std::string("Fatal error: ") + kind + "\n" + text));
}

}  // namespace snakehead::host_trace
#endif
