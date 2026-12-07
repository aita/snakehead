// Snakehead runtime, report: the location of a fault (debug information, the source map), and the
// report of the fault being unwound or of an uncaught exception. (core.cpp's code, moved here.)
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core.hpp"
#include "snakehead/any.hpp"
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <bit>
#include <cstring>
#include <map>
#include <mutex>
#include <string>
#include <unordered_set>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <dlfcn.h>
#include <execinfo.h>
#include <unistd.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dbghelp.h>
#include <malloc.h>
#endif
#endif

#include "fault_state.hpp"

#if defined(_WIN32)
#pragma comment(lib, "dbghelp.lib")
#endif

namespace snakehead {

#if defined(__EMSCRIPTEN__)
// WebAssembly has no return address to resolve later, so the location is taken
// at the fault from the JavaScript stack, whose wasm frames read
// "    at <program>.wasm.<function> (wasm://wasm/<id>:wasm-function[<n>]:0x<offset>)". With -g
// the functions have their C++ names; the first frame outside the runtime is
// the generated function. Its offset turns into a file and line with
// Emscripten's emsymbolizer (Emscripten 4 no longer resolves source maps here).
std::string wasm_file;   // the generated function's name
unsigned long wasm_line = 0;   // unused: no line without a symboliser
std::string wasm_offset;
// Set by unset_fault_in_caller: the fault's location lists the offset of every frame outside the
// runtime, innermost first ("0x1,0x2,..."), for the driver to pass the methods CPython generates
// (Driver.Wasm, the source map's `g` records), as the native walk does.
bool wasm_all_frames = false;

void wasm_location()
{
    wasm_file.clear();
    wasm_offset.clear();
    char stack[16384];
    if (emscripten_get_callstack(EM_LOG_JS_STACK, stack, sizeof stack) <= 0)
        return;
    for (char* line = std::strtok(stack, "\n"); line != nullptr; line = std::strtok(nullptr, "\n")) {
        const std::string text(line);
        const auto wasm = text.find("wasm-function[");
        if (wasm == std::string::npos)
            continue;
        const auto at = text.find("at ");
        const auto open = text.rfind(" (", wasm);
        if (at == std::string::npos || open == std::string::npos || open < at)
            continue;
        std::string function = text.substr(at + 3, open - at - 3);
        const auto module_name = function.find(".wasm.");   // "<program>.wasm.<function>"
        if (module_name != std::string::npos)
            function = function.substr(module_name + 6);
        // the runtime's own frames, but not a function value's call: the closure it runs is
        // inlined into it, so its offset is the closure's line
        const bool runtime_frame = function.rfind("snakehead::", 0) == 0 && function.rfind("snakehead::FnImpl", 0) != 0;
        if (runtime_frame || function.find("emscripten") != std::string::npos ||
            function.find("$") == 0)
            continue;   // the runtime's own frames
        if (wasm_file.empty())
            wasm_file = function;
        const auto off = text.find(":0x", wasm);
        if (off != std::string::npos) {
            if (!wasm_offset.empty())
                wasm_offset += ",";
            wasm_offset += text.substr(off + 1, text.find(')', off) - off - 1);
        }
        if (!wasm_all_frames)
            return;
    }
}
#endif

// The generated C++ line of the fault being unwound, from debug information:
// false without it. With [accept], the innermost inline frame outside the runtime's headers that
// it accepts (none: false).
bool cpp_line(void* address, std::string& file, unsigned long& line_number,
              bool (*accept)(const std::string&, unsigned long))
{
#if defined(_WIN32)
    // (DbgHelp is single-threaded: a job's thread may fault while another reports)
    static std::mutex dbghelp;
    std::lock_guard<std::mutex> hold(dbghelp);
    static bool ready = false;
    HANDLE process = GetCurrentProcess();
    if (!ready) {
        SymSetOptions(SYMOPT_LOAD_LINES | SYMOPT_DEFERRED_LOADS);
        ready = SymInitialize(process, nullptr, TRUE) != FALSE;
    }
    if (!ready)
        return false;
    // The return address is just after the call; step back into it.
    const auto pc = reinterpret_cast<DWORD64>(address) - 1;
    // The check was inlined (into a guard's lambda, into the generated
    // function...): walk the inline frames from the innermost outward and take
    // the first one outside the runtime's own headers.
    const DWORD frames = SymAddrIncludeInlineTrace(process, pc);
    DWORD context = 0, frame_index = 0;
    if (frames > 0 && SymQueryInlineTrace(process, pc, 0, pc, pc, &context, &frame_index)) {
        for (DWORD f = 0; f <= frames; f++) {
            IMAGEHLP_LINE64 line{};
            line.SizeOfStruct = sizeof line;
            DWORD displacement = 0;
            if (!SymGetLineFromInlineContext(process, pc, context + f, 0, &displacement, &line))
                continue;
            if (std::strstr(line.FileName, "include\\snakehead\\") != nullptr ||
                std::strstr(line.FileName, "include/snakehead/") != nullptr)
                continue;
            if (accept != nullptr && !accept(line.FileName, line.LineNumber))
                continue;
            file = line.FileName;
            line_number = line.LineNumber;
            return true;
        }
    }
    IMAGEHLP_LINE64 line{};
    line.SizeOfStruct = sizeof line;
    DWORD displacement = 0;
    if (SymGetLineFromAddr64(process, pc, &displacement, &line) &&
        (accept == nullptr || accept(line.FileName, line.LineNumber))) {
        file = line.FileName;
        line_number = line.LineNumber;
        return true;
    }
#elif defined(__linux__)
    // The return address as an offset into its file (dladdr), turned into lines
    // by a symboliser that follows inline frames from the innermost outward
    // (llvm-symbolizer; GNU addr2line 2.42 does not follow clang's DWARF 5
    // inline chains, so it is only the fallback). The first frame outside the
    // runtime's own headers is the generated code. A development aid: the
    // symboliser must be installed and the program built with debug information.
    Dl_info info{};
    if (dladdr(address, &info) == 0 || info.dli_fname == nullptr)
        return false;
    const auto offset = static_cast<unsigned long long>(reinterpret_cast<std::uintptr_t>(address) -
                                                        reinterpret_cast<std::uintptr_t>(info.dli_fbase) - 1);
    char command[2048];
    std::snprintf(command, sizeof command,
                  "for s in llvm-symbolizer llvm-symbolizer-21 llvm-symbolizer-20 llvm-symbolizer-19 "
                  "llvm-symbolizer-18; do command -v $s >/dev/null && exec $s --obj='%s' 0x%llx; done; "
                  "exec addr2line -i -e '%s' 0x%llx",
                  info.dli_fname, offset, info.dli_fname, offset);
    std::FILE* pipe = popen(command, "r");
    if (pipe == nullptr)
        return false;
    bool found = false;
    char row[4096];
    while (!found && std::fgets(row, sizeof row, pipe) != nullptr) {
        std::string text(row);
        while (!text.empty() && (text.back() == '\n' || text.back() == '\r'))
            text.pop_back();
        if (text.empty() || text[0] != '/' || text.find("include/snakehead/") != std::string::npos)
            continue;   // a function name, or a frame in the runtime
        // "path:line:column" (llvm-symbolizer) or "path:line" (addr2line)
        auto colon = text.rfind(':');
        if (colon == std::string::npos)
            continue;
        const auto before = text.rfind(':', colon - 1);
        if (before != std::string::npos && std::isdigit(static_cast<unsigned char>(text[before + 1])))
            colon = before;   // skip the column
        file = text.substr(0, colon);
        line_number = std::strtoul(text.c_str() + colon + 1, nullptr, 10);
        found = line_number != 0 && (accept == nullptr || accept(file, line_number));
    }
    pclose(pipe);
    return found;
#else
    (void)file, (void)line_number, (void)accept;
#endif
    return false;
}

namespace {

// -- the source map (tools/sourcemap.py writes it; the compiler will) -----------------

struct MapRecord {
    unsigned long cpp_line;
    unsigned long py_line;
    std::string text;
    bool generated = false;   // a `g` record: a method CPython generates, no line of the program
};

struct MapFile {
    std::string cpp_name;
    std::string py_name;
    std::vector<MapRecord> records;
};

// <program>.snkmap beside the executable, read once.
const std::vector<MapFile>& source_map()
{
    static std::vector<MapFile> files;
    static bool loaded = false;
    static std::mutex loading;   // (faults on two threads: read once, by one of them)
    std::lock_guard<std::mutex> hold(loading);
    if (loaded)
        return files;
    loaded = true;
    std::string path;
#if defined(_WIN32)
    char exe[MAX_PATH];
    const DWORD n = GetModuleFileNameA(nullptr, exe, MAX_PATH);
    path.assign(exe, n);
#elif defined(__linux__)
    char exe[4096];
    const ssize_t n = readlink("/proc/self/exe", exe, sizeof exe);
    if (n > 0)
        path.assign(exe, static_cast<std::size_t>(n));
#endif
    if (path.empty())
        return files;
    // <program>.exe (or <program> without an extension) -> <program>.snkmap
    const auto slash = path.find_last_of("\\/");
    const auto dot = path.find_last_of('.');
    if (dot != std::string::npos && (slash == std::string::npos || dot > slash))
        path.erase(dot);
    std::FILE* f = nullptr;
    const std::string name = path + ".snkmap";
#if defined(_MSC_VER)
    if (fopen_s(&f, name.c_str(), "rb") != 0)
        f = nullptr;
#else
    f = std::fopen(name.c_str(), "rb");
#endif
    if (f == nullptr)
        return files;
    char buf[1024];
    while (std::fgets(buf, sizeof buf, f) != nullptr) {
        std::string line(buf);
        while (!line.empty() && (line.back() == '\n' || line.back() == '\r'))
            line.pop_back();
        if (line.rfind("file ", 0) == 0) {
            const auto space = line.find(' ', 5);
            files.push_back({line.substr(5, space - 5), line.substr(space + 1), {}});
        } else if (!files.empty() && !line.empty() && line[0] >= '0' && line[0] <= '9') {
            char* rest = nullptr;
            const unsigned long cpp = std::strtoul(line.c_str(), &rest, 10);
            const unsigned long py = std::strtoul(rest, &rest, 10);
            files.back().records.push_back({cpp, py, std::string(*rest == ' ' ? rest + 1 : rest)});
        } else if (!files.empty() && line.rfind("g ", 0) == 0) {
            // reads as the record before it (the class's line), marked generated
            MapRecord r = files.back().records.empty() ? MapRecord{0, 0, ""} : files.back().records.back();
            r.cpp_line = std::strtoul(line.c_str() + 2, nullptr, 10);
            r.generated = true;
            files.back().records.push_back(r);
        }
    }
    std::fclose(f);
    return files;
}

const char* base_name(const std::string& path)
{
    const auto slash = path.find_last_of("\\/");
    return path.c_str() + (slash == std::string::npos ? 0 : slash + 1);
}

// The record of C++ line [line] of the generated file [name]: the nearest at or before it, in
// every section naming that file (an import cycle's unit holds the code of several Python
// files, each with a section of its own); [in], when given, gets the section it is in.
const MapRecord* nearest_record(const char* name, unsigned long line, const MapFile** in)
{
    const MapRecord* best = nullptr;
    for (const MapFile& m : source_map()) {
        if (m.cpp_name != name)
            continue;
        for (const MapRecord& r : m.records)
            if (r.cpp_line <= line && (best == nullptr || r.cpp_line >= best->cpp_line)) {
                best = &r;
                if (in != nullptr)
                    *in = &m;
            }
    }
    return best;
}

}  // namespace

// Whether a C++ line is the program's own: in a generated file the source map covers, and not in
// a method CPython generates (a `g` record: a dataclass's __repr__ or __eq__, object's __str__).
bool program_line(const std::string& file, unsigned long line)
{
    const MapRecord* best = nearest_record(base_name(file), line, nullptr);
    return best != nullptr && !best->generated;
}

// The address unset_fault_in_caller reports at: its frames' lines are read past the methods
// CPython generates too (program_line), as the walk that found it read them. (Each thread's own:
// a job's thread reports its faults.)
thread_local void* past_generated_at = nullptr;

// The traceback's frame for a return address in the generated code: the Python line (and
// the C++ one) where debug information and the source map have them.
std::string location_lines(void* address)
{
    char out[1024];
    std::string file;
    unsigned long line = 0;
    if (!(address != nullptr && address == past_generated_at && cpp_line(address, file, line, program_line)) &&
        !cpp_line(address, file, line)) {
        std::snprintf(out, sizeof out, "  at address %p (no debug information)\n", address);
        return out;
    }
    const char* name = base_name(file);
    const MapFile* in = nullptr;
    if (const MapRecord* best = nearest_record(name, line, &in)) {
        std::snprintf(out, sizeof out, "  File \"%s\", line %lu\n    %s\n  (generated C++: %s, line %lu)\n",
                      in->py_name.c_str(), best->py_line, best->text.c_str(), name, line);
        return out;
    }
    std::snprintf(out, sizeof out, "  File \"%s\", line %lu (no source map)\n", file.c_str(), line);
    return out;
}

#if defined(__EMSCRIPTEN__)
// the context fault's wasm location (wasm_file and wasm_offset hold the last fault's)
std::string context_wasm_file;
std::string context_wasm_offset;
#endif

namespace {

// One traceback: where, then "IndexError: list index out of range" (or an uncaught exception's
// type alone, and a fault's type alone when its message is empty, as `raise ValueError()`).
std::string one_report(FaultKind kind, const char* message, void* address, const std::string& wfile,
                       const std::string& woffset)
{
    std::string text = "Traceback (most recent call last):\n";
    if (!wfile.empty())
        text += "  in " + wfile + " (wasm offset " + woffset + ")\n";
    else
        text += location_lines(address);
    if (kind == FaultKind::Uncaught || *message == '\0')   // CPython: the type alone when str(e) is empty
        text += kind == FaultKind::Uncaught ? message : kind_name(kind);   // (Uncaught: uncaught_message's)
    else
        text += std::string(kind_name(kind)) + ": " + message;
    return text + "\n";
}

}  // namespace

// The whole report, however long; fault_report copies it into the host's buffer.
std::string fault_report_text()
{
    const Context& c = ctx();
    const std::string none;
    std::string text;
    const std::string uncaught =
        c.fault.kind == FaultKind::Uncaught && c.fault_object != nullptr ? detail::uncaught_message(c.fault_object) : std::string();
    const char* message = uncaught.empty() ? c.fault.message : uncaught.c_str();
#if defined(__EMSCRIPTEN__)
    if (c.fault.has_context)
        text = one_report(c.fault.context_kind, context_text.c_str(), c.fault.context_address, context_wasm_file,
                          context_wasm_offset) +
               "\nDuring handling of the above exception, another exception occurred:\n\n";
    text += one_report(c.fault.kind, message, c.fault.address, wasm_file, wasm_offset);
#else
    if (c.fault.has_context)
        text = one_report(c.fault.context_kind, context_text.c_str(), c.fault.context_address, none, none) +
               "\nDuring handling of the above exception, another exception occurred:\n\n";
    text += one_report(c.fault.kind, message, c.fault.address, none, none);
#endif
    return text;
}

void fault_report(char* out, std::size_t size)
{
    std::snprintf(out, size, "%s", fault_report_text().c_str());
}

namespace detail {

void close_ignored(const char* generator, BaseException* e)
{
    std::string where;
    if (e != nullptr) {
#if defined(__EMSCRIPTEN__)
        if (e->raised_in[0] != '\0')
            where = std::string("  in ") + e->raised_in + " (wasm offset " + e->raised_offset + ")\n";
#else
        if (e->raised_at != nullptr)
            where = location_lines(e->raised_at);
#endif
    }
    std::fflush(stdout);
    std::fprintf(stderr,
                 "Exception ignored while closing generator <generator object %s>:\nTraceback (most recent call last):\n%s%s\n",
                 generator, where.c_str(), e != nullptr ? descriptor_of(e)->name : "RuntimeError: generator ignored GeneratorExit");
}

// A dropped generator's close left by a fault (an operation's error in its cleanups, which the
// runtime raises by a jump to the close's host entry): reported as ignored, as CPython reports
// it, with the fault's place and message (the context's fault, as the report of an uncaught one).
void close_fault_ignored(const char* generator)
{
    const Context& c = ctx();
    const std::string uncaught =
        c.fault.kind == FaultKind::Uncaught && c.fault_object != nullptr ? detail::uncaught_message(c.fault_object) : std::string();
    const char* message = uncaught.empty() ? c.fault.message : uncaught.c_str();
#if defined(__EMSCRIPTEN__)
    const std::string text = one_report(c.fault.kind, message, c.fault.address, wasm_file, wasm_offset);
#else
    const std::string none;
    const std::string text = one_report(c.fault.kind, message, c.fault.address, none, none);
#endif
    std::fflush(stdout);
    std::fprintf(stderr, "Exception ignored while closing generator <generator object %s>:\n%s", generator, text.c_str());
}

}  // namespace detail

void init_argv(int argc, char** argv);

int run_host(void (*body)(), int argc, char** argv)
{
    init_argv(argc, argv);
    body();
    std::fflush(stdout);
    return 0;
}

namespace {

// How main ended: its exit status, the report of an uncaught exception written.
int main_status(bool faulted)
{
    // an uncaught SystemExit (sys.exit()): CPython's status, with no report (SPEC.md 4.2)
    const BaseException* uncaught = faulted ? (ctx().fault.kind == FaultKind::Uncaught ? ctx().fault_object : nullptr) : ctx().raised;
    if (uncaught != nullptr && is<SystemExit>(uncaught))
        return system_exit_status(uncaught);
    if (faulted) {
        std::fputs(fault_report_text().c_str(), stderr);
        std::fflush(stderr);
        return 1;
    }
    if (raised()) {
        // an uncaught user exception: where it was first raised, as CPython's innermost frame
        const BaseException* e = ctx().raised;
        std::string where;
#if defined(__EMSCRIPTEN__)
        if (e->raised_in[0] != '\0')
            where = std::string("  in ") + e->raised_in + " (wasm offset " + e->raised_offset + ")\n";
#else
        if (e->raised_at != nullptr)
            where = location_lines(e->raised_at);
#endif
        std::fprintf(stderr, "Traceback (most recent call last):\n%s%s\n", where.c_str(), descriptor_of(e)->name);
        std::fflush(stderr);
        return 1;
    }
    return 0;
}

}  // namespace

int run_main(void (*body)(), int argc, char** argv)
{
    init_argv(argc, argv);
    auto run = [&] { body(); };
    const bool faulted = !detail::enter_as(RecoveryRole::main, run);
    std::fflush(stdout);
    if (stopped() != Fatal::none)   // a host entry inside the program (a driver) was stopped
        return 1;   // (status 1 for every kind, as an uncaught exception)
    const int status = main_status(faulted);
    // then the generators still suspended where a cleanup waits are closed, as CPython closes
    // them at its end (SPEC.md 5.2 A8): the exception that ended the program is done with
    ctx().raised = nullptr;
    ctx().fault_object = nullptr;
    close_suspended_generators();
    std::fflush(stdout);
    if (stopped() != Fatal::none)   // a fatal error inside a close: status 1, as every fatal error
        return 1;
    return status;
}

}  // namespace snakehead
