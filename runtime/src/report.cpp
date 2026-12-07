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
#include <string_view>
#include <string>
#include <unordered_set>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <dlfcn.h>
#include <execinfo.h>
#include <unistd.h>
#include <unwind.h>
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

#if defined(_WIN32)
namespace {
std::mutex dbghelp_mutex;   // DbgHelp is single-threaded: a job's thread may fault while another reports

// (dbghelp_mutex held) DbgHelp, initialised once, for the fault's line and the report's frames.
bool dbghelp_ready()
{
    static bool tried = false, ready = false;
    if (!tried) {
        tried = true;
        SymSetOptions(SYMOPT_LOAD_LINES | SYMOPT_DEFERRED_LOADS);
        ready = SymInitialize(GetCurrentProcess(), nullptr, TRUE) != FALSE;
    }
    return ready;
}
}  // namespace
#endif

// The generated C++ line of the fault being unwound, from debug information:
// false without it. With [accept], the innermost inline frame outside the runtime's headers that
// it accepts (none: false).
bool cpp_line(void* address, std::string& file, unsigned long& line_number,
              bool (*accept)(const std::string&, unsigned long))
{
#if defined(_WIN32)
    std::lock_guard<std::mutex> hold(dbghelp_mutex);
    if (!dbghelp_ready())
        return false;
    HANDLE process = GetCurrentProcess();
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

// An `f` record: the C++ lines of a function of the program (its body, from its opening brace to
// its closing one), the Python function's name and its def line; an `l` record: the C++ lines of
// a guard's lambda (a try's body or clause, a with's body), which is no frame of its own in a
// traceback but part of the function around it.
struct MapFunction {
    unsigned long first, last;
    long def_line;
    std::string name;
    bool machine = false;   // a `c` record: a generator's machine function, part of its frame
};

struct MapFile {
    std::string cpp_name;
    std::string py_name;
    std::vector<MapRecord> records;
    std::vector<MapFunction> functions;
    std::vector<std::pair<unsigned long, unsigned long>> lambdas;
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
        } else if (!files.empty() && (line.rfind("f ", 0) == 0 || line.rfind("c ", 0) == 0)) {
            char* rest = nullptr;
            MapFunction f;
            f.machine = line[0] == 'c';
            f.first = std::strtoul(line.c_str() + 2, &rest, 10);
            f.last = std::strtoul(rest, &rest, 10);
            f.def_line = std::strtol(rest, &rest, 10);
            f.name = *rest == ' ' ? rest + 1 : rest;
            files.back().functions.push_back(std::move(f));
        } else if (!files.empty() && line.rfind("l ", 0) == 0) {
            char* rest = nullptr;
            const unsigned long first = std::strtoul(line.c_str() + 2, &rest, 10);
            files.back().lambdas.emplace_back(first, std::strtoul(rest, nullptr, 10));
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

// -- the report of an exception (E3, SPEC.md 4.8) -------------------------------------
//
// A traceback's entries are the constants the generated tests add (tb_here) and, for an
// operation's error that jumps to its guard, the return addresses of the frames the jump left
// (native_leg). The report reads the native ones through the debug information (the C++ file and
// line of each frame, inline frames included) and the source map (the program's function a C++
// line is in: its `f` records; a guard's lambda, which is part of the function around it: its `l`
// records).

namespace {

#if defined(__linux__) && !defined(__EMSCRIPTEN__)
struct WalkState {
    void** pcs;
    std::size_t n, cap;
    std::uintptr_t stop;
};

_Unwind_Reason_Code walk_frame(_Unwind_Context* uc, void* arg)
{
    auto* s = static_cast<WalkState*>(arg);
    const std::uintptr_t pc = _Unwind_GetIP(uc);
    if (pc == 0 || s->n == s->cap)
        return _URC_END_OF_STACK;
    s->pcs[s->n++] = reinterpret_cast<void*>(pc);
    // the first frame whose stack lies above the record (the guard holding it, or the program's
    // function the guard is inlined into) is the last one
    if (s->stop != 0 && _Unwind_GetCFA(uc) > s->stop)
        return _URC_END_OF_STACK;
    return _URC_NO_REASON;
}
#endif

}  // namespace

// The return addresses of the frames from the caller outward, innermost first, up to and including
// the first frame whose stack lies above [stop] (the frame holding the recovery record a jump goes
// to); every frame when stop is null. None where the stack is not walked (WebAssembly).
std::size_t walk_stack(void** pcs, std::size_t cap, const void* stop)
{
#if defined(__linux__) && !defined(__EMSCRIPTEN__)
    WalkState s{pcs, 0, cap, reinterpret_cast<std::uintptr_t>(stop)};
    _Unwind_Backtrace(walk_frame, &s);
    return s.n;
#elif defined(_WIN32) && (defined(_M_X64) || defined(_M_ARM64))
    CONTEXT context{};
    RtlCaptureContext(&context);
    const auto stop_at = reinterpret_cast<DWORD64>(stop);
    std::size_t n = 0;
    while (n < cap) {
#if defined(_M_X64)
        DWORD64& pc = context.Rip;
        DWORD64& sp = context.Rsp;
#else
        DWORD64& pc = context.Pc;
        DWORD64& sp = context.Sp;
#endif
        DWORD64 image = 0;
        PRUNTIME_FUNCTION f = RtlLookupFunctionEntry(pc, &image, nullptr);
        if (f == nullptr) {
#if defined(_M_X64)
            pc = *reinterpret_cast<DWORD64*>(sp);   // a leaf function: the return address on top
            sp += 8;
#else
            break;   // no function entry: the walk cannot go on (Lr would repeat)
#endif
        } else {
            void* handler_data = nullptr;
            DWORD64 establisher = 0;
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, image, pc, f, &context, &handler_data, &establisher, nullptr);
        }
        // pc is now a return address into the caller, sp the caller's stack: a caller whose stack
        // lies above the record is outside the jump (the record's own frame is still inside)
        if (pc == 0 || (stop_at != 0 && sp > stop_at))
            break;
        pcs[n++] = reinterpret_cast<void*>(pc);
    }
    return n;
#else
    (void)pcs, (void)cap, (void)stop;
    return 0;
#endif
}

namespace {

// The walk's buffer, kept for the thread (nothing with a destructor is live in native_leg's
// frame, which a jump may leave: 5.2 I1). It grows until the whole walk fits: no frame is cut.
thread_local std::vector<void*> walk_buffer;

std::size_t walk_all(const void* stop)
{
    if (walk_buffer.size() < 4096)
        walk_buffer.resize(4096);
    for (;;) {
        const std::size_t n = walk_stack(walk_buffer.data(), walk_buffer.size(), stop);
        if (n < walk_buffer.size())
            return n;
        walk_buffer.resize(walk_buffer.size() * 4);
    }
}

}  // namespace

// (fault_state.hpp) Called by unwind() before the jump to the record at [stop], which is still the
// innermost: the frames the jump leaves, as one native entry in front of e's traceback (its
// return addresses after the object, an allocation of exactly their size). Nothing in a finalizer
// (which may not allocate) or for a fault without an object; nothing either where the heap
// cannot give the cell (an allocation that fails here does not fault: the traceback lacks the
// leg's frames rather than the program losing the record it jumps to).
void native_leg(BaseException* e, const void* stop)
{
    if (e == nullptr || snakehead::gc::in_finalizer())
        return;
    const std::size_t n = walk_all(stop);
    if (n == 0)
        return;
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    void* p = nullptr;
    if (snakehead::gc::allocate(heap, sizeof(Traceback) + n * sizeof(void*), &p) != snakehead::gc::Status::ok)
        return;
    ctx().allocations += 1;
    Object* base = detail::typed_cell<Traceback>(p);
    detail::adopt(heap, p, base);
    Traceback* tb = detail::construct_typed<Traceback>(heap, p);
    tb->native = static_cast<std::uint32_t>(n);
    std::memcpy(tb->pcs(), walk_buffer.data(), n * sizeof(void*));
    tb->next = shaded(e->traceback);
    e->traceback = shaded(tb);
}

namespace {

// One C++ frame of a return address: the generated file and line (an inline frame each).
struct CppFrame {
    std::string file;
    unsigned long line;
};

#if defined(_WIN32)
// (dbghelp_mutex held) The inline frames of a return address, innermost first, then its function's.
void dbghelp_frames(void* address, std::vector<CppFrame>& out)
{
    HANDLE process = GetCurrentProcess();
    const auto pc = reinterpret_cast<DWORD64>(address) - 1;   // into the call
    const DWORD frames = SymAddrIncludeInlineTrace(process, pc);
    DWORD context = 0, frame_index = 0;
    if (frames > 0 && SymQueryInlineTrace(process, pc, 0, pc, pc, &context, &frame_index)) {
        for (DWORD f = 0; f <= frames; f++) {
            IMAGEHLP_LINE64 line{};
            line.SizeOfStruct = sizeof line;
            DWORD displacement = 0;
            if (SymGetLineFromInlineContext(process, pc, context + f, 0, &displacement, &line))
                out.push_back({line.FileName, line.LineNumber});
        }
        return;
    }
    IMAGEHLP_LINE64 line{};
    line.SizeOfStruct = sizeof line;
    DWORD displacement = 0;
    if (SymGetLineFromAddr64(process, pc, &displacement, &line))
        out.push_back({line.FileName, line.LineNumber});
}
#endif

// The C++ frames of each return address (innermost first), from the debug information: none
// without it, and none on WebAssembly.
std::vector<std::vector<CppFrame>> symbolize(const std::vector<void*>& pcs)
{
    std::vector<std::vector<CppFrame>> out(pcs.size());
    if (pcs.empty())
        return out;
#if defined(_WIN32)
    std::lock_guard<std::mutex> hold(dbghelp_mutex);
    if (!dbghelp_ready())
        return out;
    for (std::size_t i = 0; i < pcs.size(); ++i)
        dbghelp_frames(pcs[i], out[i]);
#elif defined(__linux__) && !defined(__EMSCRIPTEN__)
    // one symboliser run per object file, for all its addresses: llvm-symbolizer (which follows
    // clang's DWARF 5 inline chains), else GNU addr2line; each address's frames come after the
    // address itself (--addresses, -a)
    std::map<std::string, std::vector<std::pair<std::size_t, unsigned long long>>> by_object;
    for (std::size_t i = 0; i < pcs.size(); ++i) {
        Dl_info info{};
        if (dladdr(pcs[i], &info) == 0 || info.dli_fname == nullptr)
            continue;
        const auto offset = static_cast<unsigned long long>(reinterpret_cast<std::uintptr_t>(pcs[i]) -
                                                            reinterpret_cast<std::uintptr_t>(info.dli_fbase) - 1);
        by_object[info.dli_fname].emplace_back(i, offset);
    }
    for (const auto& [object, addresses] : by_object) {
        std::string list;
        for (const auto& a : addresses) {
            char hex[24];
            std::snprintf(hex, sizeof hex, " 0x%llx", a.second);
            list += hex;
        }
        const std::string command =
            "for s in llvm-symbolizer llvm-symbolizer-21 llvm-symbolizer-20 llvm-symbolizer-19 llvm-symbolizer-18; do "
            "command -v $s >/dev/null && exec $s --obj='" + object + "' --functions=none --addresses" + list +
            "; done; exec addr2line -a -i -e '" + object + "'" + list;
        std::FILE* pipe = popen(command.c_str(), "r");
        if (pipe == nullptr)
            continue;
        std::size_t k = 0;
        bool started = false;
        char row[4096];
        while (std::fgets(row, sizeof row, pipe) != nullptr) {
            std::string text(row);
            while (!text.empty() && (text.back() == '\n' || text.back() == '\r'))
                text.pop_back();
            if (text.empty())
                continue;
            if (text.rfind("0x", 0) == 0) {   // the next address
                if (started)
                    ++k;
                started = true;
                continue;
            }
            if (!started || k >= addresses.size() || text[0] != '/')
                continue;   // ("??:0": no line)
            if (const auto space = text.find(" ("); space != std::string::npos)
                text.erase(space);   // addr2line's " (discriminator N)"
            // "path:line:column" (llvm-symbolizer) or "path:line" (addr2line)
            auto colon = text.rfind(':');
            if (colon == std::string::npos)
                continue;
            const auto before = text.rfind(':', colon - 1);
            if (before != std::string::npos && std::isdigit(static_cast<unsigned char>(text[before + 1])))
                colon = before;   // past the column
            const unsigned long line = std::strtoul(text.c_str() + colon + 1, nullptr, 10);
            if (line != 0)
                out[addresses[k].first].push_back({text.substr(0, colon), line});
        }
        pclose(pipe);
    }
#endif
    return out;
}

// Where a C++ frame is in the program: its section of the source map, its function, whether the
// line is in one of the function's guard lambdas, and the Python line.
struct InProgram {
    const MapFile* section;
    const MapFunction* function;
    bool lambda;
    long py_line;
};

bool in_program(const CppFrame& frame, InProgram& out)
{
    const char* name = base_name(frame.file);
    for (const MapFile& m : source_map()) {
        if (m.cpp_name != name)
            continue;
        const MapFunction* best = nullptr;   // the innermost function around the line
        for (const MapFunction& f : m.functions)
            if (f.first <= frame.line && frame.line <= f.last && (best == nullptr || f.first >= best->first))
                best = &f;
        if (best == nullptr)
            continue;
        bool lambda = false;
        for (const auto& [first, last] : m.lambdas)
            if (first > best->first && first <= frame.line && frame.line <= last)
                lambda = true;
        const MapRecord* record = nullptr;
        for (const MapRecord& r : m.records)
            if (r.cpp_line <= frame.line && (record == nullptr || r.cpp_line >= record->cpp_line))
                record = &r;
        if (record == nullptr || record->generated)
            continue;
        out = {&m, best, lambda || best->machine, static_cast<long>(record->py_line)};
        return true;
    }
    return false;
}

// The source text of a Python line, from the source map (null where it has none: a build shipped
// without its map prints the frames without their lines, as CPython does for a missing file).
const std::string* source_text(const std::string& file, long line)
{
    static std::map<std::pair<std::string, long>, std::string> lines;
    static bool built = false;
    static std::mutex building;
    std::lock_guard<std::mutex> hold(building);
    if (!built) {
        built = true;
        for (const MapFile& m : source_map())
            for (const MapRecord& r : m.records)
                if (!r.generated && !r.text.empty())
                    lines.emplace(std::make_pair(m.py_name, static_cast<long>(r.py_line)), r.text);
    }
    const auto it = lines.find({file, line});
    return it == lines.end() ? nullptr : &it->second;
}

// One entry before it is resolved: a constant one (function), or a native run (the return
// addresses one jump left, innermost first; bounded: it ends at the frame holding the record).
struct RawEntry {
    const Function* function;
    std::int32_t line;
    void* const* pcs;
    std::size_t count;
    bool bounded;
};

// The frames of raw entries (outermost first), outermost first, as the report shows them: a native
// run becomes the program's frames its return addresses are in (a guard's lambda folded into the
// frame of its function; the runtime's and the standard modules' frames left out, SPEC.md 4.8).
// At the start of a jump's run (leg), a frame of the function the entry inside it is of is that
// frame (raise_onward walks from inside the frame whose entry is there already). A bounded run
// ends at the frame of the function that owns the guard holding the record: the inline frames of
// its last address past that function are its callers' (an optimiser inlines the guard's function
// into them), whose own entries follow.
std::vector<TracebackFrame> resolve(const std::vector<RawEntry>& entries)
{
    std::vector<void*> pcs;
    for (const RawEntry& e : entries)
        if (e.function == nullptr)
            pcs.insert(pcs.end(), e.pcs, e.pcs + e.count);
    const auto symbols = symbolize(pcs);
    std::vector<TracebackFrame> inner_first;
    bool open = false;          // the last frame came from a guard's lambda: its function's own follows
    bool leg_start = false;     // the next frame of the program starts a jump's run
    std::size_t k = pcs.size();
    const auto same = [](const TracebackFrame& a, const InProgram& b) {
        return a.def_line == b.function->def_line && a.name == b.function->name && a.file == b.section->py_name;
    };
    for (std::size_t i = entries.size(); i-- > 0;) {
        const RawEntry& e = entries[i];
        if (e.function != nullptr) {
            inner_first.push_back({e.function->name, e.function->file, e.line, e.function->line});
            open = false;
            leg_start = false;
            continue;
        }
        k -= e.count;
        for (std::size_t j = 0; j < e.count; ++j) {
            const std::vector<CppFrame>& chain = symbols[k + j];
            if (j == 0)
                leg_start = true;
            // the run's last address: where the record's holder (a runtime frame) is followed by
            // the program's frames, only the first of them is the run's (the guard's function)
            std::size_t end = chain.size();
            const bool last = e.bounded && j == e.count - 1;
            std::vector<InProgram> where(chain.size());
            std::vector<bool> in(chain.size());
            for (std::size_t f = 0; f < chain.size(); ++f)
                in[f] = in_program(chain[f], where[f]);
            if (last) {
                bool lambda = false;
                for (std::size_t f = 0; f < chain.size(); ++f)
                    lambda = lambda || (in[f] && where[f].lambda);
                if (e.count > 1 || lambda)
                    for (std::size_t f = chain.size(); f-- > 1;)
                        if (!in[f - 1] && in[f]) {
                            bool before = false;   // a program frame inside the holder: the holder is a runtime frame between
                            for (std::size_t g = 0; g + 1 < f; ++g)
                                before = before || in[g];
                            if (before || e.count > 1) {
                                end = f + 1;
                                break;
                            }
                        }
            }
            for (std::size_t f = 0; f < end; ++f) {
                if (!in[f])
                    continue;
                const InProgram& at = where[f];
                if (!inner_first.empty() && (open || leg_start) && same(inner_first.back(), at)) {
                    open = at.lambda;   // the same frame, further out
                    leg_start = false;
                    continue;
                }
                leg_start = false;
                inner_first.push_back({at.function->name, at.section->py_name, static_cast<std::int32_t>(at.py_line),
                                       static_cast<std::int32_t>(at.function->def_line)});
                open = at.lambda;
            }
        }
    }
    std::vector<TracebackFrame> frames(inner_first.rbegin(), inner_first.rend());
    // the main guard's <module> frame (run_main) before the module top's own: one frame
    if (frames.size() >= 2 && frames[0].name == "<module>" && frames[1].name == "<module>" && frames[0].file == frames[1].file)
        frames.erase(frames.begin());
    return frames;
}

std::vector<RawEntry> raw_entries(const Traceback* tb)
{
    std::vector<RawEntry> entries;
    for (const Traceback* t = tb; t != nullptr; t = t->next)
        if (t->function != nullptr || t->native != 0)
            entries.push_back({t->function, t->line, t->pcs(), t->function != nullptr ? 0 : t->native, true});
    return entries;
}

// StackSummary.format: each frame and its source line; a frame repeated more than three times
// in a row is printed three times, then counted.
std::string format_frames(const std::vector<TracebackFrame>& frames)
{
    std::string out;
    const TracebackFrame* last = nullptr;
    long count = 0;
    const auto repeated = [&] {
        if (count > 3) {
            const long more = count - 3;
            out += "  [Previous line repeated " + std::to_string(more) + " more time" + (more > 1 ? "s" : "") + "]\n";
        }
    };
    for (const TracebackFrame& f : frames) {
        if (last == nullptr || last->file != f.file || last->line != f.line || last->name != f.name) {
            repeated();
            last = &f;
            count = 0;
        }
        if (++count > 3)
            continue;
        out += "  File \"" + f.file + "\", line " + std::to_string(f.line) + ", in " + f.name + "\n";
        if (const std::string* text = detail::finalizing_globals ? nullptr : source_text(f.file, f.line))
            out += "    " + *text + "\n";
    }
    repeated();
    return out;
}

// TracebackException.format_exception_only: the class's name (qualified by its module outside
// __main__, as the descriptor holds it) and str(e), then the notes, a line each.
std::string exception_only(const BaseException* e)
{
    std::string out = descriptor_of(e)->name;
    const str text = exception_str(e);
    if (!text.view().empty()) {
        out += ": ";
        out += text.view();
    }
    out += "\n";
    if (e->notes_ != nullptr) {
        const auto* notes = static_cast<const ListObject<str>*>(e->notes_);
        for (const auto& slot : notes->items) {
            out += detail::ListSlot<str>::get(slot).view();
            out += "\n";
        }
    }
    return out;
}

}  // namespace

std::vector<TracebackFrame> traceback_frames(const Traceback* tb)
{
    return resolve(raw_entries(tb));
}

// traceback.format_exception's text (what CPython's default excepthook writes): the chain from the
// first cause or context, each with its traceback, its last line and its notes, joined by
// CPython's sentences. An exception met again in the chain ends it (TracebackException's _seen).
std::string format_exception_text(const BaseException* top)
{
    std::vector<std::pair<const char*, const BaseException*>> chain;
    std::unordered_set<const BaseException*> seen;
    for (const BaseException* e = top; e != nullptr && seen.insert(e).second;) {
        const BaseException* next = nullptr;
        const char* sentence = nullptr;
        if (e->cause != nullptr && seen.count(e->cause) == 0) {
            next = e->cause;
            sentence = "\nThe above exception was the direct cause of the following exception:\n\n";
        } else if (e->context != nullptr && !e->suppress_context && seen.count(e->context) == 0) {
            next = e->context;
            sentence = "\nDuring handling of the above exception, another exception occurred:\n\n";
        }
        chain.emplace_back(sentence, e);
        e = next;
    }
    std::string out;
    for (auto it = chain.rbegin(); it != chain.rend(); ++it) {
        if (it->first != nullptr)
            out += it->first;
        const BaseException* e = it->second;
        std::string where = format_frames(traceback_frames(e->traceback));
#if defined(__EMSCRIPTEN__)
        // no stack to walk: an operation's error that jumped names its innermost frame by the
        // generated function and wasm offset, which snakehead run and snakehead symbolize rewrite
        if (e->fault_text_ != nullptr && e->raised_in[0] != '\0')
            where += std::string("  in ") + e->raised_in + " (wasm offset " + e->raised_offset + ")\n";
#endif
        if (!where.empty())
            out += "Traceback (most recent call last):\n" + where;
        out += exception_only(e);
    }
    return out;
}

str format_exception(const BaseException* e)
{
    return str(std::string_view(format_exception_text(e)));
}

void each_traceback_frame(const BaseException* e, void (*f)(void* data, const char* name, const char* file, std::int32_t line),
                          void* data)
{
    if (e == nullptr)
        return;
    for (const TracebackFrame& frame : traceback_frames(e->traceback))
        f(data, frame.name.c_str(), frame.file.c_str(), frame.line);
}

// (fault_state.hpp) The frames of a fatal error's report: the native stack from the caller of
// report_fatal outward, as far as the debug information names the program's frames; empty when
// none is named.
std::string fatal_frames()
{
    const std::size_t n = walk_all(nullptr);
    const std::vector<void*> pcs(walk_buffer.begin(), walk_buffer.begin() + static_cast<std::ptrdiff_t>(n));
    const std::vector<RawEntry> entries{{nullptr, 0, pcs.data(), n, false}};
    const std::vector<TracebackFrame> frames = resolve(entries);
    return frames.empty() ? std::string() : "Traceback (most recent call last):\n" + format_frames(frames);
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

// The whole report, however long; fault_report copies it into the host's buffer: the exception's
// (format_exception_text), or for a fault without an object (the heap ran out) its kind, message
// and place.
std::string fault_report_text()
{
    const Context& c = ctx();
    if (c.fault_object != nullptr)
        return format_exception_text(c.fault_object);
    const std::string none;
    std::string text;
#if defined(__EMSCRIPTEN__)
    if (c.fault.has_context)
        text = one_report(c.fault.context_kind, context_text.c_str(), c.fault.context_address, context_wasm_file,
                          context_wasm_offset) +
               "\nDuring handling of the above exception, another exception occurred:\n\n";
    text += one_report(c.fault.kind, c.fault.message, c.fault.address, wasm_file, wasm_offset);
#else
    if (c.fault.has_context)
        text = one_report(c.fault.context_kind, context_text.c_str(), c.fault.context_address, none, none) +
               "\nDuring handling of the above exception, another exception occurred:\n\n";
    text += one_report(c.fault.kind, c.fault.message, c.fault.address, none, none);
#endif
    return text;
}

void fault_report(char* out, std::size_t size)
{
    std::snprintf(out, size, "%s", fault_report_text().c_str());
}

namespace {

// An exception CPython reports as unraisable (its default sys.unraisablehook): the traceback,
// then the class and ": " and str(e) (the colon also when str(e) is empty), no chain, no notes.
void write_unraisable(const char* heading, const BaseException* e)
{
    std::string text = heading;
    const std::vector<TracebackFrame> frames = traceback_frames(e->traceback);
    std::string where = format_frames(frames);
#if defined(__EMSCRIPTEN__)
    if (e->fault_text_ != nullptr && e->raised_in[0] != '\0')
        where += std::string("  in ") + e->raised_in + " (wasm offset " + e->raised_offset + ")\n";
#endif
    if (!where.empty())
        text += "Traceback (most recent call last):\n" + where;
    text += descriptor_of(e)->name;
    text += ": ";
    text += exception_str(e).view();
    text += "\n";
    std::fflush(stdout);
    std::fputs(text.c_str(), stderr);
    std::fflush(stderr);
}

}  // namespace

namespace detail {

bool finalizing_globals = false;

void close_ignored(const char* generator, BaseException* e)
{
    const std::string heading = std::string("Exception ignored while closing generator <generator object ") + generator + ">:\n";
    if (e != nullptr) {
        write_unraisable(heading.c_str(), e);
        return;
    }
    std::fflush(stdout);
    std::fprintf(stderr, "%sRuntimeError: generator ignored GeneratorExit\n", heading.c_str());
}

// A dropped generator's close left by a fault (an operation's error in its cleanups, which the
// runtime raises by a jump to the close's host entry): reported as ignored, as CPython reports
// it.
void close_fault_ignored(const char* generator)
{
    const Context& c = ctx();
    const std::string heading = std::string("Exception ignored while closing generator <generator object ") + generator + ">:\n";
    if (c.fault_object != nullptr) {
        write_unraisable(heading.c_str(), c.fault_object);
        return;
    }
#if defined(__EMSCRIPTEN__)
    const std::string text = one_report(c.fault.kind, c.fault.message, c.fault.address, wasm_file, wasm_offset);
#else
    const std::string none;
    const std::string text = one_report(c.fault.kind, c.fault.message, c.fault.address, none, none);
#endif
    std::fflush(stdout);
    std::fprintf(stderr, "%s%s", heading.c_str(), text.c_str());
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
    if (faulted || raised()) {
        // CPython's report (4.8); stdout first, as CPython flushes it at exit
        std::fflush(stdout);
        const std::string text = faulted ? fault_report_text() : format_exception_text(ctx().raised);
        std::fputs(text.c_str(), stderr);
        std::fflush(stderr);
        return 1;
    }
    return 0;
}

}  // namespace

int run_main(void (*body)(), int argc, char** argv)
{
    return run_main(body, argc, argv, nullptr, 0);
}

int run_main(void (*body)(), int argc, char** argv, const Function* top, std::int32_t line)
{
    init_argv(argc, argv);
    catch_sigint();   // Ctrl+C: KeyboardInterrupt at the next safe point (SPEC.md 4.6)
    auto run = [&] { body(); };
    const bool faulted = !detail::enter_as(RecoveryRole::main, run);
    std::fflush(stdout);
    // the main guard's frame, outermost (a <module> frame of the module's top inside it, when the
    // exception came from there, stands for it: traceback_frames)
    if (BaseException* e = faulted ? ctx().fault_object : ctx().raised; e != nullptr && top != nullptr) {
        Traceback* tb = make<Traceback>();
        tb->next = shaded(e->traceback);
        tb->function = top;
        tb->line = line;
        e->traceback = shaded(tb);
    }
    if (stopped() != Fatal::none)   // a host entry inside the program (a driver) was stopped
        return 1;   // (status 1 for every kind, as an uncaught exception)
    const BaseException* uncaught = faulted ? (ctx().fault.kind == FaultKind::Uncaught ? ctx().fault_object : nullptr) : ctx().raised;
    const bool interrupted = uncaught != nullptr && is<KeyboardInterrupt>(uncaught);
    int status = main_status(faulted);
    // then the generators still suspended where a cleanup waits are closed, as CPython closes
    // them at its end (SPEC.md 5.2 A8): the exception that ended the program is done with
    ctx().raised = nullptr;
    ctx().fault_object = nullptr;
    close_suspended_generators();
    std::fflush(stdout);
    if (stopped() != Fatal::none)   // a fatal error inside a close: status 1, as every fatal error
        return 1;
    if (interrupted)   // as CPython ends after an uncaught KeyboardInterrupt
        status = detail::interrupted_exit();
    return status;
}

}  // namespace snakehead
