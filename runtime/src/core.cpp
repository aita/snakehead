// Snakehead runtime, core: the context, what the collector reports as faults, faults.
//
// slice_range is adapted from CPython 3.14's Objects/sliceobject.c (PySlice_Unpack and
// PySlice_AdjustIndices; written by Jim Hugunin and Chris Chase), and neumaier's last step (the
// compensation added only when it is non-zero and finite) from Python/bltinmodule.c
// (cs_to_double): Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under
// the PSF License Agreement, with the rest of CPython's LICENSE
// (snakehead/runtime/LICENSE-CPYTHON). Changes: C++ over 64-bit ints, the bounds given or not
// (Bound) and the step already checked, one function giving the first, the step and the count;
// the compensated sum as one loop over a list of doubles.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core.hpp"
#include "snakehead/list.hpp"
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

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/str.hpp"
#endif

#if defined(_WIN32)
#pragma comment(lib, "dbghelp.lib")
#endif

#if defined(_MSC_VER) && !defined(__clang__)
#define SNAKEHEAD_RETURN_ADDRESS() _ReturnAddress()
#elif defined(__EMSCRIPTEN__)
// WebAssembly has no addressable return address (Emscripten emulates one only
// with -sUSE_OFFSET_CONVERTER, which is large); the location is taken from the
// JavaScript stack instead (wasm_location).
#define SNAKEHEAD_RETURN_ADDRESS() nullptr
#else
#define SNAKEHEAD_RETURN_ADDRESS() __builtin_return_address(0)
#endif

namespace snakehead {

const GcType BaseException::gc_type = heap_type<BaseException>();
const Descriptor BaseException::descriptor = describe<BaseException>("BaseException", "builtins", 0);
const GcType Exception::gc_type = heap_type<Exception>();
const Descriptor Exception::descriptor = describe<Exception, BaseException>("Exception", "builtins", 0);
const GcType GeneratorExit::gc_type = heap_type<GeneratorExit>();
const Descriptor GeneratorExit::descriptor = describe<GeneratorExit, BaseException>("GeneratorExit", "builtins", 0);
const GcType StopIteration::gc_type = heap_type<StopIteration>();
const Descriptor StopIteration::descriptor = describe<StopIteration, BaseException, Exception>("StopIteration", "builtins", 0);
const GcType TaskFailed::gc_type = heap_type<TaskFailed>();
const Descriptor TaskFailed::descriptor = describe<TaskFailed, BaseException, Exception>("TaskFailed", "engine", 0);
const GcType TaskCancelled::gc_type = heap_type<TaskCancelled>();
const Descriptor TaskCancelled::descriptor = describe<TaskCancelled, BaseException, Exception>("TaskCancelled", "engine", 0);

// the built-in types without a heap class of their own (type(3), type(None)...)
namespace {
constexpr Descriptor builtin_type(const char* name, Kind kind)
{
    return Descriptor{name, nullptr, nullptr, "builtins", type_id("builtins", name), kind};
}
}  // namespace
const Descriptor none_type = builtin_type("NoneType", Kind::None);
const Descriptor int_type = builtin_type("int", Kind::Int);
const Descriptor float_type = builtin_type("float", Kind::Float);
const Descriptor bool_type = builtin_type("bool", Kind::Bool);
const Descriptor list_type = builtin_type("list", Kind::List);
const Descriptor dict_type = builtin_type("dict", Kind::Dict);
const Descriptor set_type = builtin_type("set", Kind::Set);
const Descriptor tuple_type = builtin_type("tuple", Kind::Tuple);

void detail::descriptor_without_display(const Descriptor* d)
{
    std::fprintf(stderr, "fatal: the descriptor of %s names a base but has no display (write it with snakehead::describe<T, Ancestors...>)\n",
                 d->name);
    std::abort();
}

void detail::unseen_type(const snakehead::gc::Type* t)
{
    if (t->extension == nullptr)
        std::fprintf(stderr, "fatal: script code received an object of a type it cannot see (its snakehead::gc::Type has no "
                             "extension pointer)\n");
    else
        std::fprintf(stderr, "fatal: the descriptor of %s names another snakehead::gc::Type than its objects have\n",
                     static_cast<const Descriptor*>(t->extension)->name);
    std::abort();
}

namespace {

// Fault messages made at the fault, of any length (CPython's KeyError shows the whole key):
// the fault's, the one it replaced in a cleanup (its context), one being staged by
// fault_built, and one a host function reported. Globals, so no longjmp skips them.
std::string fault_text;
std::string context_text;
std::string staged_text;
std::string host_text;

}  // namespace

void object_layout_fatal()
{
    std::fputs("fatal: an object's Object part is not where make() wrote its type\n", stderr);
    std::abort();
}

void finalizer_misuse(const char* what)
{
    std::fflush(stdout);
    std::fprintf(stderr, "fatal: a finalizer %s: it may only free what its object owns outside the heap\n", what);
    std::abort();
}

void gc_failed(snakehead::gc::Status status)
{
    switch (status) {
    case snakehead::gc::Status::out_of_memory:
        fault(FaultKind::MemoryError, "out of memory");
    case snakehead::gc::Status::in_finalizer:
        finalizer_misuse("allocates");
    case snakehead::gc::Status::bad_layout:
        std::fputs("fatal: an object's Object part is not where the collector expects it\n", stderr);
        std::abort();
    case snakehead::gc::Status::mark_missed:
        std::fputs("fatal: the incremental mark missed an object a stop-the-world mark reaches\n", stderr);
        std::abort();
    case snakehead::gc::Status::cross_heap:
        std::fputs("fatal: an object refers to an object of another heap\n", stderr);
        std::abort();
    case snakehead::gc::Status::ok:
    case snakehead::gc::Status::not_idle:
        break;
    }
    std::fprintf(stderr, "fatal: the collector failed: %s\n", snakehead::gc::status_text(status));
    std::abort();
}

const GcType detail::Buffer::gc_type = heap_type<detail::Buffer>();
const Descriptor detail::Buffer::descriptor = detail::runtime_descriptor<detail::Buffer>("buffer");

void* detail::new_buffer(std::size_t bytes)
{
    void* p = allocate(buffer_header + bytes);   // zeroed
    Object* b = detail::typed_cell<Buffer>(p);
    detail::adopt(p, b);
    detail::construct_typed<Buffer>(p);
    return p;
}

namespace {
// The pending user exception is a root of the collector.
void trace_raised(Tracer& t, void*) noexcept
{
    t.mark(ctx().raised);
}
[[maybe_unused]] const bool raised_rooted = (snakehead::add_root_tracer(&trace_raised, nullptr), true);
}  // namespace

void add_root_tracer(RootTracerFn fn, void* data)
{
    const snakehead::gc::Status status = snakehead::gc::add_root_tracer(fn, data);
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
}

bool collect_step()
{
    const snakehead::gc::Status status = snakehead::gc::collect_step();
    if (status == snakehead::gc::Status::not_idle)
        return false;
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
    return true;
}

bool collect()
{
    const snakehead::gc::Status status = snakehead::gc::collect();
    if (status == snakehead::gc::Status::not_idle)
        return false;
    if (status != snakehead::gc::Status::ok)
        gc_failed(status);
    return true;
}

void gc_test_mode(bool on)
{
    snakehead::gc::set_test_mode(on);
}

HeapStats heap_stats()
{
    return snakehead::gc::stats();
}

namespace {

const char* kind_name(FaultKind kind)
{
    switch (kind) {
    case FaultKind::IndexError: return "IndexError";
    case FaultKind::KeyError: return "KeyError";
    case FaultKind::ZeroDivisionError: return "ZeroDivisionError";
    case FaultKind::OverflowError: return "OverflowError";
    case FaultKind::AssertionError: return "AssertionError";
    case FaultKind::RecursionError: return "RecursionError";
    case FaultKind::MemoryError: return "MemoryError";
    case FaultKind::ValueError: return "ValueError";
    case FaultKind::RuntimeError: return "RuntimeError";
    case FaultKind::TypeError: return "TypeError";
    case FaultKind::AttributeError: return "AttributeError";
    case FaultKind::NotImplementedError: return "NotImplementedError";
    case FaultKind::Uncaught: return "Exception";
    }
    return "Fault";
}

}  // namespace

const char* fault_name()
{
    const Context& c = ctx();
    return c.fault.kind == FaultKind::Uncaught ? c.fault.message : kind_name(c.fault.kind);
}

namespace {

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
              bool (*accept)(const std::string&, unsigned long) = nullptr)
{
#if defined(_WIN32)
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
    // The program's source map: its path with the suffix .snkmap
    static const char* const suffixes[] = {".snkmap"};
    std::FILE* f = nullptr;
    for (const char* suffix : suffixes) {
        const std::string name = path + suffix;
#if defined(_MSC_VER)
        if (fopen_s(&f, name.c_str(), "rb") != 0)
            f = nullptr;
#else
        f = std::fopen(name.c_str(), "rb");
#endif
        if (f != nullptr)
            break;
    }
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

// Whether a C++ line is the program's own: in a generated file the source map covers, and not in
// a method CPython generates (a `g` record: a dataclass's __repr__ or __eq__, object's __str__).
bool program_line(const std::string& file, unsigned long line)
{
    const char* name = base_name(file);
    for (const MapFile& m : source_map()) {
        if (m.cpp_name != name)
            continue;
        const MapRecord* best = nullptr;
        for (const MapRecord& r : m.records)
            if (r.cpp_line <= line)
                best = &r;
        return best != nullptr && !best->generated;
    }
    return false;
}

// The address unset_fault_in_caller reports at: its frames' lines are read past the methods
// CPython generates too (program_line), as the walk that found it read them.
void* past_generated_at = nullptr;

}  // namespace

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
    for (const MapFile& m : source_map()) {
        if (m.cpp_name != name)
            continue;
        const MapRecord* best = nullptr;
        for (const MapRecord& r : m.records)
            if (r.cpp_line <= line)
                best = &r;
        if (best != nullptr) {
            std::snprintf(out, sizeof out, "  File \"%s\", line %lu\n    %s\n  (generated C++: %s, line %lu)\n",
                          m.py_name.c_str(), best->py_line, best->text.c_str(), name, line);
            return out;
        }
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
        text += kind == FaultKind::Uncaught ? message : kind_name(kind);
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

namespace detail {

void host_allocated()
{
    std::fflush(stdout);
    std::fputs("fatal: a host function allocated on the script heap but its stub does not mark it "
               "@allocates (realtime code may call it)\n",
               stderr);
    std::abort();
}

}  // namespace detail

bool entry_uncaught()
{
    Context& c = ctx();
    BaseException* e = c.raised;
    if (e == nullptr)
        return false;
    c.raised = nullptr;
    c.fault.kind = FaultKind::Uncaught;
    c.fault.message = descriptor_of(e)->name;
#if defined(__EMSCRIPTEN__)
    c.fault.address = nullptr;
    wasm_file = e->raised_in;   // where it was first raised, for fault_report
    wasm_offset = e->raised_offset;
#else
    c.fault.address = e->raised_at;
#endif
    return true;
}

namespace {

// Jump to the innermost recovery record, popping it.
[[noreturn]] void unwind()
{
    Context& c = ctx();
    snakehead::gc::set_constructing(nullptr);   // a constructor the fault left (make restores it only on return)
    Recovery* r = c.recovery;
    if (r == nullptr) {   // no recovery point at all (not under run_main): report and exit
        const std::string report = fault_report_text();
        std::fflush(stdout);
        std::fputs(report.c_str(), stderr);
        std::exit(1);
    }
    if (r->host_calls != c.host_calls) {
        // the jump would skip the frames of a host function under way (specification 4.3)
        const std::string report = fault_report_text();
        std::fflush(stdout);
        std::fputs("fatal: a fault crossed a host function: a host function that calls script code "
                   "must be marked @reenters (and push its own host entry), and host code must not fault\n",
                   stderr);
        std::fputs(report.c_str(), stderr);
        std::abort();
    }
    c.recovery = r->outer;
    c.depth = r->depth;
    snakehead::gc::set_unrooted_frames(r->script_depth);
    c.raised = nullptr;   // a fault replaces a pending user exception (specification 4.3)
    std::longjmp(r->jump, 1);
}

// copy: the message is in a buffer of its caller's, copied into the fault's own.
[[noreturn]] void fault_at(FaultKind kind, const char* message, void* address, bool copy = false)
{
    Context& c = ctx();
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer())
        finalizer_misuse("faults");
#endif
    if (c.fault.pending) {
        // a fault in a cleanup on the way out of another: that one becomes the context
        c.fault.has_context = true;
        c.fault.context_kind = c.fault.kind;
        c.fault.context_address = c.fault.address;
        context_text = c.fault.message;   // it may be fault_text: copied before that changes
#if defined(__EMSCRIPTEN__)
        context_wasm_file = wasm_file;
        context_wasm_offset = wasm_offset;
#endif
    } else {
        c.fault.has_context = false;
    }
    c.fault.pending = true;
    c.fault.kind = kind;
    if (copy) {
        fault_text = message;
        message = fault_text.c_str();
    }
    c.fault.message = message;
    c.fault.address = address;
#if defined(__EMSCRIPTEN__)
    wasm_location();
    wasm_all_frames = false;
#endif
    unwind();
}

}  // namespace

void raise(BaseException* e)
{
    ctx().raised = e;
    if (e->raised_at != nullptr)
        return;   // raised again (a bare raise, or after a finally): CPython's frame stays the first
#if defined(__EMSCRIPTEN__)
    e->raised_at = e;   // marked as located
    // wasm_file and wasm_offset hold a fault's location, which a cleanup on its way out (a
    // finally, a generator's close()) may raise during: kept as they were
    std::string fault_file = std::move(wasm_file), fault_offset = std::move(wasm_offset);
    wasm_location();
    std::snprintf(e->raised_in, sizeof e->raised_in, "%s", wasm_file.c_str());
    std::snprintf(e->raised_offset, sizeof e->raised_offset, "%s", wasm_offset.c_str());
    wasm_file = std::move(fault_file);
    wasm_offset = std::move(fault_offset);
#else
    e->raised_at = SNAKEHEAD_RETURN_ADDRESS();
#endif
}

void fault(FaultKind kind, const char* message)
{
    fault_at(kind, message, SNAKEHEAD_RETURN_ADDRESS());
}

void fault_message(FaultKind kind, const char* text, std::size_t size)
{
    // staged first: fault_text may still hold the message of a fault this one replaces
    staged_text.assign(text, size);
    fault_at(kind, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_stage(const char* text, std::size_t size)
{
    staged_text.assign(text, size);
}

void fault_staged(FaultKind kind)
{
    fault_at(kind, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_from_host()
{
    Context& c = ctx();
    c.host_fault = false;
    staged_text = host_text;
    fault_at(c.host_fault_kind, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_index(std::int64_t, std::int64_t)
{
    // The index and length could go into the message; CPython's own has neither.
    fault_at(FaultKind::IndexError, "list index out of range", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_store_index(std::int64_t, std::int64_t)
{
    fault_at(FaultKind::IndexError, "list assignment index out of range", SNAKEHEAD_RETURN_ADDRESS());
}

// located at the caller (narrowed_as and attr_as are inlined into the generated function)
void detail::narrowed_fault(const Object* o, const Descriptor* to, const char* attr)
{
    (void)to;
    if (attr == nullptr)
        fault_at(FaultKind::TypeError, "a field narrowed by isinstance() holds another type where it is read",
                 SNAKEHEAD_RETURN_ADDRESS());
    {   // destroyed before the fault's longjmp, which skips no destructor (4.3)
        std::string message = "'";
        message += type_name(o);
        message += "' object has no attribute '";
        message += attr;
        message += "'";
        staged_text.assign(message);
    }
    fault_at(FaultKind::AttributeError, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

// The return address where the program's own code called the generated method calling
// unset_fault_in_caller: the first frame out from it, inline frames included, that is the
// program's line (program_line), passing the runtime's templates (to_text for repr()) and the
// other generated methods between (object's __str__ for print(x), a dataclass's __repr__ of a
// field). Where the stack cannot be walked, or no frame qualifies, the generated method itself
// (fallback): its class's line.
namespace {
#if defined(_MSC_VER) && !defined(__clang__)
__declspec(noinline)
#else
[[gnu::noinline]]
#endif
void* caller_of_caller(void* fallback)
{
    // [0] here, [1] unset_fault_in_caller, [2] the generated method (with what it is inlined
    // into), [3] ...
    void* frames[16] = {};
#if defined(_WIN32)
    const int n = CaptureStackBackTrace(0, 16, frames, nullptr);
#elif defined(__linux__) && !defined(__EMSCRIPTEN__)
    const int n = backtrace(frames, 16);
#else
    const int n = 0;
#endif
    for (int i = 2; i < n; ++i) {
        std::string file;
        unsigned long line = 0;
        if (cpp_line(frames[i], file, line, program_line))
            return frames[i];
    }
    return fallback;
}
}  // namespace

void detail::unset_fault_in_caller(const Object* o, const char* attr)
{
#if defined(__EMSCRIPTEN__)
    wasm_all_frames = true;   // cleared once fault_at has taken the location
#endif
    void* at = caller_of_caller(SNAKEHEAD_RETURN_ADDRESS());
    past_generated_at = at;
    {   // destroyed before the fault's longjmp, which skips no destructor (4.3)
        std::string message = "'";
        message += type_name(o);
        message += "' object has no attribute '";
        message += attr;
        message += "'";
        staged_text.assign(message);
    }
    fault_at(FaultKind::AttributeError, staged_text.c_str(), at, true);
}

void fault_slice_size(std::int64_t given, std::int64_t positions)
{
    char text[120];
    const int n = std::snprintf(text, sizeof text, "attempt to assign sequence of size %lld to extended slice of size %lld",
                                static_cast<long long>(given), static_cast<long long>(positions));
    staged_text.assign(text, static_cast<std::size_t>(n));
    fault_at(FaultKind::ValueError, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_overflow()
{
    fault_at(FaultKind::OverflowError, "integer overflow", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_zero_division()
{
    fault_at(FaultKind::ZeroDivisionError, "division by zero", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_float_division()
{
    fault_at(FaultKind::ZeroDivisionError, "division by zero", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_recursion()
{
    fault_at(FaultKind::RecursionError, "maximum recursion depth exceeded", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_math_domain()
{
    fault_at(FaultKind::ValueError, "math domain error", SNAKEHEAD_RETURN_ADDRESS());
}

void refault()
{
    unwind();
}

// Int against C++ integers compares as integers, never through double (each compiler that
// builds the runtime checks it here): 2**53 and 2**53 + 1 differ, the int64 limits hold, and
// an unsigned 64-bit operand above 2**63 - 1 is above every Int.
namespace {
constexpr std::int64_t two53 = std::int64_t(1) << 53;
constexpr std::int64_t int64_max = 0x7fffffffffffffffLL;
constexpr std::int64_t int64_min = -int64_max - 1;
static_assert(!(Int(two53) == two53 + 1) && Int(two53) != two53 + 1 && Int(two53) < two53 + 1);
static_assert(!(two53 + 1 == Int(two53)) && two53 + 1 != Int(two53) && two53 + 1 > Int(two53));
static_assert(Int(two53 + 1) > two53 && Int(two53 + 1) >= two53 && !(Int(two53 + 1) <= two53));
static_assert(Int(int64_max) == int64_max && Int(int64_max) > int64_max - 1 && int64_max - 1 < Int(int64_max));
static_assert(Int(int64_min) == int64_min && Int(int64_min) < int64_min + 1 && int64_min <= Int(int64_min));
static_assert(Int(-two53 - 1) < -two53 && -two53 > Int(-two53 - 1) && Int(-1) != -2 && Int(-1) == -1);
static_assert(Int(0) == 0 && Int(1) != 0 && Int(1) == true && Int(0) == false && true > Int(0));
static_assert(Int(int64_max) < 0x8000000000000000ULL && 0x8000000000000000ULL > Int(int64_max));
static_assert(Int(int64_max) != 0x8000000000000000ULL && Int(int64_max) == 0x7fffffffffffffffULL);
static_assert(Int(-1) < 0xffffffffffffffffULL && Int(-1) != 0xffffffffffffffffULL && !(Int(-1) >= 0ULL));
static_assert(Int(-1) < std::size_t(0) && Int(3) == std::size_t(3) && std::uint32_t(4000000000u) == Int(std::int64_t{4000000000}));
static_assert(Int(-1) < 0u && Int(-128) == std::int8_t(-128) && Int(255) == std::uint8_t(255));
}  // namespace

namespace detail {

// a / b correctly rounded to double (round half to even), for when |a| or |b|
// exceeds 2^53: long division on the magnitudes until the quotient has 55
// significant bits, then one rounding with the remainder as the sticky bit.
// The quotient lies within [2^-63, 2^63], so it never overflows or goes subnormal.
double truediv_rounded(std::int64_t a, std::int64_t b)
{
    return truediv_magnitudes(magnitude_(a), magnitude_(b), (a < 0) != (b < 0));
}

// n / d (d > 0) correctly rounded, the same long division; d may exceed 2^63 (a u64), so the
// remainder is doubled only when 2r cannot overflow (r < d - r)
double truediv_magnitudes(std::uint64_t n, std::uint64_t d, bool negative)
{
    if (n == 0)
        return negative ? -0.0 : 0.0;
    if (n <= std::uint64_t(1) << 53 && d <= std::uint64_t(1) << 53) {
        const double q = static_cast<double>(n) / static_cast<double>(d);
        return negative ? -q : q;
    }
    const auto bits = [](std::uint64_t v) {
        int count = 0;
        for (; v != 0; v >>= 1)
            ++count;
        return count;
    };
    std::uint64_t q = n / d, r = n % d;
    int exponent = 0;
    while (bits(q) < 55) {
        q <<= 1;
        if (r >= d - r) {   // 2r >= d, without forming 2r
            r -= d - r;
            q |= 1;
        } else
            r <<= 1;
        --exponent;
    }
    const int shift = bits(q) - 53;
    std::uint64_t mantissa = q >> shift;
    const std::uint64_t rest = q & ((std::uint64_t(1) << shift) - 1);
    const std::uint64_t half = std::uint64_t(1) << (shift - 1);
    if (rest > half || (rest == half && (r != 0 || (mantissa & 1) != 0)))
        ++mantissa;
    const double result = std::ldexp(static_cast<double>(mantissa), exponent + shift);
    return negative ? -result : result;
}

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

}  // namespace detail

void init_argv(int argc, char** argv);

int run_host(void (*body)(), int argc, char** argv)
{
    init_argv(argc, argv);
    body();
    std::fflush(stdout);
    return 0;
}

int run_main(void (*body)(), int argc, char** argv)
{
    init_argv(argc, argv);
    const bool faulted = guarded_call([&] { body(); });
    std::fflush(stdout);
    if (faulted) {
        std::fputs(fault_report_text().c_str(), stderr);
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
        return 1;
    }
    return 0;
}

// -- sum() of floats ----------------------------------------------------------------------

namespace {
// Neumaier's compensated sum from f over xs[from:], as CPython's builtin_sum_impl adds floats
double neumaier(const list<double>& xs, std::int64_t from, double f)
{
    double c = 0.0;
    for (std::int64_t i = from; i < xs.size().value(); ++i) {
        const double x = xs.unchecked(i);
        const double t = f + x;
        if (std::fabs(f) >= std::fabs(x))
            c += (f - t) + x;
        else
            c += (x - t) + f;
        f = t;
    }
    // keeps the sign of a negative zero, and an infinite or overflowed sum from becoming nan
    if (c != 0.0 && std::isfinite(c))
        f += c;
    return f;
}
}  // namespace

namespace detail {
double fsum_after_first(const list<double>& xs, Int start)
{
    // CPython adds ints exactly until the first float: start + xs[0] is one rounding
    return neumaier(xs, 1, static_cast<double>(start.value()) + xs.unchecked(0));
}
}  // namespace detail

double list_fsum(const list<double>& xs, double start) { return neumaier(xs, 0, start); }

// -- slices ------------------------------------------------------------------------------

SliceRange slice_range(Bound start, Bound stop, Int step_, std::int64_t n)
{
    std::int64_t step = step_.value();
    constexpr std::int64_t max = INT64_MAX;
    if (step < -max)
        step = -max;   // so that -step does not overflow, as CPython clamps it
    std::int64_t a = start.given ? start.value : (step < 0 ? max : 0);
    std::int64_t b = stop.given ? stop.value : (step < 0 ? INT64_MIN : max);
    const auto adjust = [n, step](std::int64_t& i) {
        if (i < 0) {
            i += n;
            if (i < 0)
                i = step < 0 ? -1 : 0;
        } else if (i >= n) {
            i = step < 0 ? n - 1 : n;
        }
    };
    adjust(a);
    adjust(b);
    std::int64_t count = 0;
    if (step < 0) {
        if (b < a)
            count = (a - b - 1) / (-step) + 1;
    } else if (a < b) {
        count = (b - a - 1) / step + 1;
    }
    return {a, step, count};
}

}  // namespace snakehead

// The host's C API (snakehead/host.h).
extern "C" void snakehead_host_fault(const char* kind, const char* text, std::size_t size)
{
    snakehead::Context& c = snakehead::ctx();
    c.host_fault_kind = snakehead::FaultKind::RuntimeError;
    for (int k = 0; k <= static_cast<int>(snakehead::FaultKind::NotImplementedError); k++)
        if (std::strcmp(snakehead::kind_name(static_cast<snakehead::FaultKind>(k)), kind) == 0)
            c.host_fault_kind = static_cast<snakehead::FaultKind>(k);
    snakehead::host_text.assign(text, size);
    c.host_fault = true;
}
