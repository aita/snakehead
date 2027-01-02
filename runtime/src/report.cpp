// SPDX-License-Identifier: MIT
// Snakehead runtime, report: the report of an uncaught exception, and the frames of a fatal error's
// (debug information, the source map).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core/message.hpp"
#include "snakehead/os.hpp"
#include "snakehead/core.hpp"
#include "snakehead/any.hpp"
#include "snakehead/threads.hpp"
#include "snakehead/str.hpp"
#if defined(SNAKEHEAD_HOST_TRACE)
#include "snakehead/trace.hpp"
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <algorithm>
#include <bit>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string_view>
#include <string>
#include <tuple>
#include <unordered_set>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <dlfcn.h>
#include <execinfo.h>
#include <unistd.h>
#include <unwind.h>
#elif defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <dbghelp.h>
#include <malloc.h>
#endif
#endif

#include "fault_state.hpp"
#if defined(__linux__) || !defined(SNAKEHEAD_MCU)
#include "files.hpp"
#endif
#include "pauses.hpp"

#if defined(_WIN32)
#pragma comment(lib, "dbghelp.lib")
#endif

#if defined(__EMSCRIPTEN__)
// WebAssembly under node (the only environment the driver links for, -sENVIRONMENT=node): the
// stack is V8's JavaScript stack, and the files beside the program's .js are read with node's fs.
// In a browser these find nothing, and the report keeps its "wasm offset" lines.
// A text these functions answer is kept on the JavaScript side (the program links no malloc for
// JavaScript to call), its length in UTF-8 returned, and copied into the runtime's buffer by
// snakehead_wasm_take; -1: no answer.
EM_JS_DEPS(snakehead_report, "$UTF8ToString,$stringToUTF8,$lengthBytesUTF8");

EM_JS(void, snakehead_wasm_take, (char* out, int size), {
    stringToUTF8(globalThis.snakeheadAnswer || "", out, size);
    globalThis.snakeheadAnswer = undefined;
});

// V8's JavaScript stack, its innermost [limit] frames (Infinity: all).
EM_JS(void, snakehead_wasm_stack_init, (), {
    if (globalThis.snakeheadTakeStack !== undefined)
        return;
    globalThis.snakeheadTakeStack = function(limit) {
        var old = Error.stackTraceLimit;
        Error.stackTraceLimit = limit;
        var text = new Error().stack || "";
        Error.stackTraceLimit = old;
        return text;
    };
});

// The text of <program><ext> beside the program's .js (ext ".snkmap").
EM_JS(int, snakehead_wasm_beside_program, (const char* ext), {
    try {
        if (typeof require === "undefined" || typeof __filename === "undefined")
            return -1;
        var file = __filename.replace(/[.]js$/, "") + UTF8ToString(ext);
        globalThis.snakeheadAnswer = require("fs").readFileSync(file, "utf8");
        return lengthBytesUTF8(globalThis.snakeheadAnswer);
    } catch (e) {
        return -1;
    }
});

// The wasm offsets of the frames on the JavaScript stack, innermost first, at most [cap] of them
// in [out].
EM_JS(int, snakehead_wasm_walk, (std::uint32_t* out, int cap), {
    var n = 0;
    var lines = globalThis.snakeheadTakeStack(Infinity).split("\n");
    for (var i = 0; i < lines.length && n < cap; i++) {
        var w = lines[i].indexOf("wasm-function[");
        var off = w < 0 ? -1 : lines[i].indexOf(":0x", w);
        if (off < 0)
            continue;
        HEAPU32[(out >> 2) + n] = parseInt(lines[i].substring(off + 3), 16);
        n++;
    }
    return n;
});

// llvm-symbolizer's answer for the wasm offsets [list] (" 0x1 0x2 ..."), each address's line and
// then its frames' "file:line:column" lines, innermost first (--addresses); none where it cannot be
// run. The symboliser is emsdk's (EMSDK, which emsdk_env sets), else the first on the PATH.
// What an address counts from is the symboliser's own: from the start of the .wasm, as V8's offsets
// do (Emscripten 7.0.5's LLVM), or from its code section, whose offset --adjust-vma then gives
// (Emscripten 4.0.9's); read the wrong way an offset gives another function's line. So each run asks
// for one more address first, that of the call of this function, which is at report.cpp's line
// [line]: the way that finds it is the right one, kept for the later runs. (A build without debug
// information has no line for it either way: its answer has none for the others.)
EM_JS(int, snakehead_wasm_symbolize, (const char* list, int line), {
    try {
        if (typeof require === "undefined" || typeof __filename === "undefined")
            return -1;
        // the innermost wasm frame: the caller
        var own = /wasm-function[[][0-9]+]:(0x[0-9a-f]+)/.exec(globalThis.snakeheadTakeStack(10));
        if (own === null)
            return -1;
        var addresses = [own[1]].concat(UTF8ToString(list).split(" ").filter(function(a) { return a.length > 0; }));
        var wasm = __filename.replace(/[.]js$/, "") + ".wasm";
        var ask = function(way) {
            var out = require("child_process").execFileSync(way.tool, ["--obj=" + wasm, "--adjust-vma=" + way.base, "--functions=none", "--addresses"].concat(addresses),
                                                            {encoding: "utf8", stdio: ["ignore", "pipe", "ignore"]});
            // the first address's frames, and the answer for the others
            var next = out.indexOf("\n0x");
            var first = next < 0 ? out : out.substring(0, next);
            return {out: next < 0 ? "" : out.substring(next + 1), found: first.indexOf("report.cpp:" + line + ":") >= 0,
                    lines: /:[1-9][0-9]*:[0-9]+/.test(first)};
        };
        var answer = function(asked) {
            globalThis.snakeheadAnswer = asked.out;
            return lengthBytesUTF8(asked.out);
        };
        if (globalThis.snakeheadSymbolizer !== undefined)
            return answer(ask(globalThis.snakeheadSymbolizer));
        var bytes = require("fs").readFileSync(wasm);
        var p = 8;
        var code = -1;
        while (p < bytes.length) {
            var id = bytes[p++];
            var size = 0;
            var scale = 1;
            var b;
            do {
                b = bytes[p++];
                size += (b & 127) * scale;
                scale *= 128;
            } while (b & 128);
            if (id == 10) {
                code = p;
                break;
            }
            p += size;
        }
        if (code < 0)
            return -1;
        var exe = process.platform == "win32" ? "llvm-symbolizer.exe" : "llvm-symbolizer";
        var tools = [];
        if (process.env.EMSDK)
            tools.push(require("path").join(process.env.EMSDK, "upstream", "bin", exe));
        tools.push(exe);
        for (var i = 0; i < tools.length; i++) {
            try {
                var from_file = {tool: tools[i], base: 0};
                var from_code = {tool: tools[i], base: code};
                var by_file = ask(from_file);
                if (by_file.found) {
                    globalThis.snakeheadSymbolizer = from_file;
                    return answer(by_file);
                }
                var by_code = ask(from_code);
                if (by_code.found || (!by_file.lines && !by_code.lines)) {
                    globalThis.snakeheadSymbolizer = from_code;
                    return answer(by_code);
                }
            } catch (e) {
            }
        }
        return -1;
    } catch (e) {
        return -1;
    }
});

// The answer of the function that returned [length] (-1: none) into [out].
static bool snakehead_wasm_answer(int length, std::string& out)
{
    if (length < 0)
        return false;
    out.assign(static_cast<std::size_t>(length) + 1, '\0');
    snakehead_wasm_take(out.data(), length + 1);
    out.resize(static_cast<std::size_t>(length));
    return true;
}
#endif

#include "message.hpp"

namespace snakehead {

#if defined(_WIN32)
namespace {
snakehead::os::mutex dbghelp_mutex;   // DbgHelp is single-threaded: two threads may report at once

// (dbghelp_mutex held) DbgHelp, initialised once.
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

// (With SNAKEHEAD_MCU there is no symboliser and no file beside the program, so the source map's
// code is left out, 15 KB: a traceback's entries are all constants the compiler wrote.)

#if !defined(SNAKEHEAD_MCU)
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

// The number of this build's <program>.snkmap (Driver.Build.map_text; 0: not said, as in a program that a build of the user's own compiles)
constinit unsigned long long map_number = 0;

unsigned long long number_of(std::string_view text)
{
    unsigned long long h = 0xbf29ce484222325;
    for (const char c : text)
        h = (h ^ static_cast<unsigned char>(c)) * 0x100000001b3 & 0x3fffffffffffffff;
    return h;
}

// The text of <program>.snkmap beside the executable (beside the .js on WebAssembly); empty where
// there is none.
std::string source_map_text()
{
#if defined(__EMSCRIPTEN__)
    std::string out;
    snakehead_wasm_answer(snakehead_wasm_beside_program(".snkmap"), out);
    return out;
#else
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
#elif defined(__APPLE__)
    char exe[4096];
    std::uint32_t n = sizeof exe;
    if (_NSGetExecutablePath(exe, &n) == 0)
        path = exe;
#endif
    if (path.empty())
        return {};
    // <program>.exe (or <program> without an extension) -> <program>.snkmap
    const auto slash = path.find_last_of("\\/");
    const auto dot = path.find_last_of('.');
    if (dot != std::string::npos && (slash == std::string::npos || dot > slash))
        path.erase(dot);
    const int fd = detail::open_file((path + ".snkmap").c_str(), false);
    if (fd < 0)
        return {};
    std::string out = detail::read_rest(fd);
    detail::close_file(fd);
    return out;
#endif
}

// <program>.snkmap beside the executable, read once.
const std::vector<MapFile>& source_map()
{
    static std::vector<MapFile> files;
    static bool loaded = false;
    static snakehead::os::mutex loading;   // (faults on two threads: read once, by one of them)
    std::lock_guard<snakehead::os::mutex> hold(loading);
    if (loaded)
        return files;
    loaded = true;
    std::string text = source_map_text();
    if (map_number != 0 && number_of(text) != map_number)
        text.clear();   // (another build's, or damaged: its lines would be of another text. As where there is none)
    std::size_t start = 0;
    while (start < text.size()) {
        std::size_t end = text.find('\n', start);
        if (end == std::string::npos)
            end = text.size();
        std::string line = text.substr(start, end - start);
        start = end + 1;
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
    return files;
}

const char* base_name(const std::string& path)
{
    const auto slash = path.find_last_of("\\/");
    return path.c_str() + (slash == std::string::npos ? 0 : slash + 1);
}

}  // namespace

#endif

// -- a class's own __str__ (E3, SPEC.md 4.2) ----------------------------------------
//
// The report's last line and the traceback module use str(e), and a user __str__ is used
// everywhere (4.2). The runtime cannot call a generated method by itself (an exception class has
// no vtable of the runtime's), so each class that defines __str__ registers a function calling
// it (decls.ml writes the registration beside the class's descriptor); the nearest class from
// the object's up chooses, and the C++ call is virtual for the overrides below it.

extern bool (*own_text_hook)(BaseException* e, bool as_str, str& out);   // errors.cpp
extern bool (*object_text_hook)(Object* o, bool as_str, str& out);       // errors.cpp
#if defined(SNAKEHEAD_MCU)
extern std::string (*group_text_hook)(const BaseException* top);         // errors.cpp
#endif

namespace {

struct ExceptionStr {
    const Descriptor* cls;
    ExceptionStrFn call;
};

// Filled by static initializers (a library loaded later adds its classes too); never shrinks:
// a library unloaded would leave its entries (Snakehead unloads no program code today; one that
// does must take them out first).
std::vector<ExceptionStr>& exception_strs()
{
    static std::vector<ExceptionStr> table;
    return table;
}
std::vector<ExceptionStr>& exception_reprs()   // the same of __repr__
{
    static std::vector<ExceptionStr> table;
    return table;
}

snakehead::os::mutex& exception_strs_mutex()
{
    static snakehead::os::mutex m;
    return m;
}

ExceptionStrFn exception_str_of(const BaseException* e, const std::vector<ExceptionStr>& table = exception_strs())
{
    std::lock_guard<snakehead::os::mutex> hold(exception_strs_mutex());
    if (table.empty())
        return nullptr;
    for (const Descriptor* d = descriptor_of(e); d != nullptr; d = d->base)
        for (const ExceptionStr& x : table)
            if (x.cls == d)
                return x.call;
    return nullptr;
}

}  // namespace

namespace {

// (own_text_hook is errors.cpp's.) A finalizer may not run script code.
bool own_text(BaseException* e, bool as_str, str& out)
{
    const ExceptionStrFn call = snakehead::gc::in_finalizer() ? nullptr : exception_str_of(e, as_str ? exception_strs() : exception_reprs());
    if (call == nullptr)
        return false;
    out = call(e);
    return true;
}

// The registrations of other classes, whose objects an exception's args may hold
struct ObjectText {
    const Descriptor* cls;
    ObjectTextFn call;
    bool is_str;
};
std::vector<ObjectText>& object_texts()
{
    static std::vector<ObjectText> table;
    return table;
}

// str(o)'s function: the nearest __str__ from the object's class up, else the nearest __repr__
// (object.__str__ calls it)
ObjectTextFn object_text_of(const Object* o, bool as_str)
{
    std::lock_guard<snakehead::os::mutex> hold(exception_strs_mutex());
    for (const Descriptor* d = descriptor_of(o); d != nullptr; d = d->base)
        for (const ObjectText& x : object_texts())
            if (x.cls == d && x.is_str == as_str)
                return x.call;
    if (as_str)
        for (const Descriptor* d = descriptor_of(o); d != nullptr; d = d->base)
            for (const ObjectText& x : object_texts())
                if (x.cls == d && !x.is_str)
                    return x.call;
    return nullptr;
}

// (object_text_hook is errors.cpp's.)
bool object_text(Object* o, bool as_str, str& out)
{
    const ObjectTextFn call = snakehead::gc::in_finalizer() ? nullptr : object_text_of(o, as_str);
    if (call == nullptr)
        return false;
    out = call(o);
    return true;
}

#if SNAKEHEAD_BIGINT
bool big_int(const Int& v) { return !v.is_small(); }
#else
bool big_int(const Int&) { return false; }
#endif

// Whether the text of a value in an exception's args runs script code or may raise: an exception of a class
// with its own __str__ or __repr__, or another object whose class registered one, itself or inside
bool runs_own_text(const Any& a, std::unordered_set<const void*>& seen)
{
    if (any_is_int(a) && !any_is_bool(a))
        return big_int(unbox_int(a));   // past 4300 digits its text raises
    // (each object once: a value may be held many times, and inside itself)
    if (a.object() == nullptr || !seen.insert(a.object()).second)
        return false;
    if (seen.size() > repr_limit)
        return true;   // (it may be too deep: RecursionError)
    if (is_instance(a.object(), &BaseException::descriptor)) {
        const auto* e = static_cast<const BaseException*>(a.object());
        if (exception_str_of(e) != nullptr || exception_str_of(e, exception_reprs()) != nullptr)
            return true;
        return e->args() != nullptr && runs_own_text(Any::of_object(&tuple_type, e->args()), seen);
    }
    if (a.type() == &ListObject<Any>::descriptor || a.type() == &tuple_type || a.type() == &FieldList::descriptor) {
        for (const Any& x : a.type() == &FieldList::descriptor ? field_list_items(a) : list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())))
            if (runs_own_text(x, seen))
                return true;
    } else if (a.type() == &DictObject<str, Any>::descriptor) {
        for (auto [k, v] : unbox_dict(a).items())
            if (runs_own_text(v, seen))
                return true;
    } else if (object_text_hook != nullptr) {
        return object_text_of(a.object(), true) != nullptr;
    }
    return false;
}

}  // namespace

bool register_exception_str(const Descriptor* cls, ExceptionStrFn call)
{
    link_argument_texts();
    std::lock_guard<snakehead::os::mutex> hold(exception_strs_mutex());
    exception_strs().push_back({cls, call});
    own_text_hook = own_text;
    return true;
}

bool register_exception_repr(const Descriptor* cls, ExceptionStrFn call)
{
    link_argument_texts();
    std::lock_guard<snakehead::os::mutex> hold(exception_strs_mutex());
    exception_reprs().push_back({cls, call});
    own_text_hook = own_text;
    return true;
}

bool register_object_str(const Descriptor* cls, ObjectTextFn call)
{
    link_argument_texts();
    std::lock_guard<snakehead::os::mutex> hold(exception_strs_mutex());
    object_texts().push_back({cls, call, true});
    object_text_hook = object_text;
    return true;
}

bool register_object_repr(const Descriptor* cls, ObjectTextFn call)
{
    link_argument_texts();
    std::lock_guard<snakehead::os::mutex> hold(exception_strs_mutex());
    object_texts().push_back({cls, call, false});
    object_text_hook = object_text;
    return true;
}

str exception_own_str(BaseException* e)
{
    const ExceptionStrFn call = exception_str_of(e);
    return call != nullptr ? call(e) : exception_str(e);
}

str exception_own_repr(BaseException* e)
{
    const ExceptionStrFn call = exception_str_of(e, exception_reprs());
    return call != nullptr ? call(e) : exception_repr(e);
}

// str(e) as the report and the traceback module write it (traceback._safe_string): the class's
// own __str__ where it has one, run as script code under an entry of its own with the pending
// exception and the one being reported kept aside (so is that of an exception in its args); CPython's "<exception str() failed>" when it
// raises (or is stopped). BaseException's __str__ otherwise, and in a finalizer, which may not
// run script code.
#if defined(SNAKEHEAD_MCU)
// (as the hook, texts.hpp: errors.cpp) what a program whose exceptions hold a str or nothing leaves out
std::string whole_exception_text(const BaseException* e, Fatal* stopped);
std::string exception_text(const BaseException* e, Fatal* stopped)
{
    if (stopped != nullptr)
        *stopped = Fatal::none;
    if (whole_text_hook != nullptr)
        return whole_text_hook(e, stopped);
    // (a KeyError whose key had no text: str(e) would raise)
    constexpr std::string_view failed = "<exception str() failed>";
    if (const auto* kept = static_cast<const StrObject*>(e->key_text_);
        kept != nullptr && std::string_view(kept->data(), static_cast<std::size_t>(kept->size)) == failed)
        return std::string(failed);
    return std::string(exception_str(e).view());
}
std::string whole_exception_text(const BaseException* e, Fatal* stopped)
#else
std::string exception_text(const BaseException* e, Fatal* stopped)
#endif
{
    if (stopped != nullptr)
        *stopped = Fatal::none;
    const ExceptionStrFn call = exception_str_of(e);
    std::unordered_set<const void*> seen;
    const bool held = call == nullptr && e->args() != nullptr && runs_own_text(Any::of_object(&tuple_type, e->args()), seen);
    if ((call == nullptr && !held) || snakehead::gc::in_finalizer())
        return std::string(exception_str(e).view());
    Context& c = ctx();
    BaseException* const raised = c.raised;
    BaseException* const fault_object = c.fault_object;
    c.raised = nullptr;
    std::string text;
    bool ok = false;
    auto run = [&] {
        const str s = call != nullptr ? call(const_cast<BaseException*>(e)) : exception_str(e);
        if (!snakehead::raised()) {
            text = std::string(s.view());
            ok = true;
        }
    };
    const Outcome out = enter(run);
    c.raised = raised;
    c.fault_object = fault_object;
    if (stopped != nullptr)
        *stopped = out.stopped;   // (ctx().stopped stays set: every entry after this one refuses)
    return out && ok ? text : std::string("<exception str() failed>");
}

// (the traceback module's, from script code) A fatal error in the class's __str__ stops the script
// as it would have anywhere: at the innermost host entry, or the process stand-alone.
str exception_report_str(const BaseException* e)
{
    Fatal stopped = Fatal::none;
    const std::string text = exception_text(e, &stopped);
    if (stopped != Fatal::none)
        detail::stop_again(stopped);
    return str(std::string_view(text));
}

// -- the report of an exception (E3, SPEC.md 4.8) -------------------------------------
//
// A traceback's entries are the constants the generated tests add (tb_here). A fatal error's report
// has the frames of the native stack, read through the debug information (the C++ file and line of
// each frame, inline frames included) and the source map (the program's function a C++ line is in:
// its `f` records; a guard's lambda, which is part of the function around it: its `l` records).

namespace {

#if defined(__linux__) && !defined(__EMSCRIPTEN__)
struct WalkState {
    void** pcs;
    std::size_t n, cap;
};

_Unwind_Reason_Code walk_frame(_Unwind_Context* uc, void* arg)
{
    auto* s = static_cast<WalkState*>(arg);
    const std::uintptr_t pc = _Unwind_GetIP(uc);
    if (pc == 0 || s->n == s->cap)
        return _URC_END_OF_STACK;
    s->pcs[s->n++] = reinterpret_cast<void*>(pc);
    return _URC_NO_REASON;
}
#endif

}  // namespace

// The return addresses of the frames from the caller outward, innermost first. On WebAssembly the
// wasm offsets of V8's JavaScript stack (snakehead_wasm_walk); none where there is no such stack.
static std::size_t walk_stack(void** pcs, std::size_t cap)
{
#if defined(__linux__) && !defined(__EMSCRIPTEN__)
    WalkState s{pcs, 0, cap};
    _Unwind_Backtrace(walk_frame, &s);
    return s.n;
#elif defined(_WIN32) && (defined(_M_X64) || defined(_M_ARM64))
    CONTEXT context{};
    RtlCaptureContext(&context);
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
        if (pc == 0)
            break;
        pcs[n++] = reinterpret_cast<void*>(pc);
    }
    return n;
#elif defined(__EMSCRIPTEN__) && UINTPTR_MAX == 0xffffffffu
    // the wasm offsets in place of return addresses (a void* is a 32-bit slot here)
    snakehead_wasm_stack_init();
    const int n = snakehead_wasm_walk(reinterpret_cast<std::uint32_t*>(pcs), static_cast<int>(cap));
    return static_cast<std::size_t>(n < 0 ? 0 : n);
#else
    (void)pcs, (void)cap;
    return 0;
#endif
}

namespace {

#if !defined(SNAKEHEAD_MCU)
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
#if defined(_MSC_VER)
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
#endif
    IMAGEHLP_LINE64 line{};
    line.SizeOfStruct = sizeof line;
    DWORD displacement = 0;
    if (SymGetLineFromAddr64(process, pc, &displacement, &line))
        out.push_back({line.FileName, line.LineNumber});
}
#endif

// The C++ frames of each return address (innermost first), from the debug information: none
// without it; on WebAssembly from llvm-symbolizer run by node (snakehead_wasm_symbolize). failed[i]: the symboliser did not answer for pcs[i] (it
// could not be started, the address is in no object file, DbgHelp did not load), as apart from
// an answer of no line.
std::vector<std::vector<CppFrame>> symbolize_now(const std::vector<void*>& pcs, std::vector<bool>& failed)
{
    std::vector<std::vector<CppFrame>> out(pcs.size());
    failed.assign(pcs.size(), true);
    if (pcs.empty())
        return out;
#if defined(_WIN32)
    std::lock_guard<snakehead::os::mutex> hold(dbghelp_mutex);
    if (!dbghelp_ready())
        return out;
    for (std::size_t i = 0; i < pcs.size(); ++i) {
        dbghelp_frames(pcs[i], out[i]);
        failed[i] = false;
    }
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
            detail::message(hex, " 0x", detail::Hex{a.second});
            list += hex;
        }
        const std::string command =
            "for s in llvm-symbolizer llvm-symbolizer-21 llvm-symbolizer-20 llvm-symbolizer-19 llvm-symbolizer-18; do "
            "command -v $s >/dev/null && exec $s --obj='" + object + "' --functions=none --addresses" + list +
            "; done; exec addr2line -a -i -e '" + object + "'" + list;
        const std::string answer = detail::output_of(command.c_str());
        std::string_view rows = answer;
        std::size_t k = 0;
        bool started = false;
        std::string text;
        while (detail::next_line(rows, text)) {
            if (text.empty())
                continue;
            if (text.rfind("0x", 0) == 0) {   // the next address
                if (started)
                    ++k;
                started = true;
                if (k < addresses.size())
                    failed[addresses[k].first] = false;   // answered (perhaps with no line)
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
    }
#elif defined(__EMSCRIPTEN__)
    // one llvm-symbolizer run for all the offsets (walk_stack's), read as on Linux; no step back
    // into the call: V8's offset is the call instruction's own
    std::string list;
    for (void* pc : pcs) {
        char hex[24];
        detail::message(hex, " 0x", detail::Hex{reinterpret_cast<std::uintptr_t>(pc)});
        list += hex;
    }
    std::string rows;
    if (!snakehead_wasm_answer(snakehead_wasm_symbolize(list.c_str(), __LINE__), rows))
        return out;
    std::size_t k = 0;
    bool started = false;
    for (std::size_t start = 0; start < rows.size();) {
        std::size_t end = rows.find('\n', start);
        if (end == std::string::npos)
            end = rows.size();
        std::string text = rows.substr(start, end - start);
        start = end + 1;
        while (!text.empty() && text.back() == '\r')
            text.pop_back();
        if (text.empty())
            continue;
        if (text.rfind("0x", 0) == 0) {   // the next address
            if (started)
                ++k;
            started = true;
            if (k < pcs.size())
                failed[k] = false;
            continue;
        }
        if (!started || k >= pcs.size() || text.rfind("??", 0) == 0)
            continue;   // ("??:0:0": no line)
        // "path:line:column"
        auto colon = text.rfind(':');
        if (colon == std::string::npos || colon == 0)
            continue;
        const auto before = text.rfind(':', colon - 1);
        if (before != std::string::npos && std::isdigit(static_cast<unsigned char>(text[before + 1])))
            colon = before;   // past the column
        const unsigned long line = std::strtoul(text.c_str() + colon + 1, nullptr, 10);
        if (line != 0)
            out[k].push_back({text.substr(0, colon), line});
    }
#else
    failed.assign(pcs.size(), false);   // (nothing to ask: no frames)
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

// The source map's sections by generated file, each with its records, functions and lambdas
// sorted by their first C++ line, and the greatest last line up to each (where a scan back can
// stop): what in_program searches, built once.
struct SectionIndex {
    const MapFile* section;
    std::vector<const MapRecord*> records;
    std::vector<const MapFunction*> functions;
    std::vector<unsigned long> functions_reach;
    std::vector<std::pair<unsigned long, unsigned long>> lambdas;
    std::vector<unsigned long> lambdas_reach;
};

const std::map<std::string, std::vector<SectionIndex>, std::less<>>& map_index()
{
    static std::map<std::string, std::vector<SectionIndex>, std::less<>> index;
    static bool built = false;
    static snakehead::os::mutex building;
    std::lock_guard<snakehead::os::mutex> hold(building);
    if (built)
        return index;
    built = true;
    for (const MapFile& m : source_map()) {
        SectionIndex x{&m, {}, {}, {}, m.lambdas, {}};
        for (const MapRecord& r : m.records)
            x.records.push_back(&r);
        std::stable_sort(x.records.begin(), x.records.end(),
                         [](const MapRecord* a, const MapRecord* b) { return a->cpp_line < b->cpp_line; });
        for (const MapFunction& f : m.functions)
            x.functions.push_back(&f);
        std::stable_sort(x.functions.begin(), x.functions.end(),
                         [](const MapFunction* a, const MapFunction* b) { return a->first < b->first; });
        unsigned long reach = 0;
        for (const MapFunction* f : x.functions)
            x.functions_reach.push_back(reach = std::max(reach, f->last));
        std::stable_sort(x.lambdas.begin(), x.lambdas.end());
        reach = 0;
        for (const auto& l : x.lambdas)
            x.lambdas_reach.push_back(reach = std::max(reach, l.second));
        index[m.cpp_name].push_back(std::move(x));
    }
    return index;
}

bool in_program(const CppFrame& frame, InProgram& out)
{
    const auto& index = map_index();
    const auto it = index.find(std::string_view(base_name(frame.file)));
    if (it == index.end())
        return false;
    const unsigned long line = frame.line;
    for (const SectionIndex& x : it->second) {
        // the innermost function around the line: of those starting at or before it, the last
        // one that reaches it
        const MapFunction* best = nullptr;
        auto fs = std::upper_bound(x.functions.begin(), x.functions.end(), line,
                                   [](unsigned long l, const MapFunction* f) { return l < f->first; });
        for (std::size_t i = static_cast<std::size_t>(fs - x.functions.begin()); i-- > 0 && x.functions_reach[i] >= line;)
            if (x.functions[i]->last >= line) {
                best = x.functions[i];
                break;
            }
        if (best == nullptr)
            continue;
        bool lambda = false;
        auto ls = std::upper_bound(x.lambdas.begin(), x.lambdas.end(), line,
                                   [](unsigned long l, const std::pair<unsigned long, unsigned long>& p) { return l < p.first; });
        for (std::size_t i = static_cast<std::size_t>(ls - x.lambdas.begin());
             !lambda && i-- > 0 && x.lambdas[i].first > best->first && x.lambdas_reach[i] >= line;)
            lambda = x.lambdas[i].second >= line;
        auto rs = std::upper_bound(x.records.begin(), x.records.end(), line,
                                   [](unsigned long l, const MapRecord* r) { return l < r->cpp_line; });
        const MapRecord* record = rs == x.records.begin() ? nullptr : *(rs - 1);
        if (record == nullptr || record->generated)
            continue;
        out = {x.section, best, lambda || best->machine, static_cast<long>(record->py_line)};
        return true;
    }
    return false;
}

// One C++ frame of a return address, located: whether it is the program's, and where.
struct Located {
    bool in;
    InProgram at;
};

// The C++ frames of each return address, located in the program, innermost first; each address
// symbolised and located once for the process. An address the symboliser did not answer for is not
// kept, so that a later report asks again.
// (The addresses are the process's: a library unloaded and another loaded at its addresses
// would find stale answers here. Snakehead loads no program code after the start today.)
std::vector<std::vector<Located>> locate(const std::vector<void*>& pcs)
{
    static snakehead::os::mutex holding;
    static std::map<void*, std::vector<Located>> known;
    std::vector<std::vector<Located>> out(pcs.size());
    std::vector<void*> missing;
    {
        std::lock_guard<snakehead::os::mutex> hold(holding);
        for (void* pc : pcs)
            if (known.find(pc) == known.end())
                missing.push_back(pc);
    }
    std::sort(missing.begin(), missing.end());
    missing.erase(std::unique(missing.begin(), missing.end()), missing.end());
    std::vector<bool> missing_failed;
    const std::vector<std::vector<CppFrame>> found = symbolize_now(missing, missing_failed);
    std::map<void*, std::vector<Located>> fresh;
    for (std::size_t i = 0; i < missing.size(); ++i) {
        std::vector<Located> chain(found[i].size());
        for (std::size_t f = 0; f < found[i].size(); ++f)
            chain[f].in = in_program(found[i][f], chain[f].at);
        fresh.emplace(missing[i], std::move(chain));
    }
    std::lock_guard<snakehead::os::mutex> hold(holding);
    for (std::size_t i = 0; i < missing.size(); ++i)
        if (!missing_failed[i])
            known.emplace(missing[i], fresh[missing[i]]);
    for (std::size_t i = 0; i < pcs.size(); ++i) {
        const auto k = known.find(pcs[i]);
        out[i] = k != known.end() ? k->second : fresh[pcs[i]];
    }
    return out;
}
#endif

void append_number(std::string& out, std::int64_t n)
{
    char digits[24];
    out.append(digits, detail::message(digits, n));
}

// f(entry) of each entry the report shows, outermost first
template <class F>
void each_entry(const Traceback* tb, F f)
{
    const Traceback* top = nullptr;   // the main guard's <module> frame (run_main): the module top's own, if any, stands for it
    if (tb != nullptr && std::strcmp(tb->function->name, "<module>") == 0) {
        top = tb;
        tb = tb->next;
    }
    if (top != nullptr
        && (tb == nullptr || std::strcmp(tb->function->name, "<module>") != 0 || std::strcmp(tb->function->file, top->function->file) != 0))
        f(top);
    for (; tb != nullptr; tb = tb->next)
        f(tb);
}

#if defined(SNAKEHEAD_MCU)
// The whole of it on a microcontroller: every entry is a constant the compiler wrote, and the source
// text comes from an engine that carries it (add_source_line, add_source_lookup), whose code is
// linked with it.
const std::string* (*source_text_hook)(const char* file, long line) = nullptr;

// As format_frames below: each frame and its source line, one repeated more than three times counted
std::string frames_text(const Traceback* tb)
{
    std::string out;
    const Traceback* last = nullptr;
    long count = 0;
    const auto repeated = [&] {
        if (count > 3) {
            out += "  [Previous line repeated ";
            append_number(out, count - 3);
            out += count > 4 ? " more times]\n" : " more time]\n";
        }
    };
    each_entry(tb, [&](const Traceback* t) {
        const Function* f = t->function;
        if (last == nullptr || last->line != t->line || std::strcmp(last->function->file, f->file) != 0
            || std::strcmp(last->function->name, f->name) != 0) {
            repeated();
            last = t;
            count = 0;
        }
        if (++count > 3)
            return;
        out += "  File \"";
        out += f->file;
        out += "\", line ";
        append_number(out, t->line);
        out += ", in ";
        out += f->name;
        out += '\n';
        if (const std::string* text = detail::finalizing_globals || source_text_hook == nullptr ? nullptr : source_text_hook(f->file, t->line)) {
            out += "    ";
            out += *text;
            out += '\n';
        }
    });
    repeated();
    return out;
}
#endif

// The source text of a Python line, from the source map (null where it has none: a build shipped
// without its map prints the frames without their lines, as CPython does for a missing file).
std::map<std::pair<std::string, long>, std::string>& added_source_lines()
{
    static std::map<std::pair<std::string, long>, std::string> lines;
    return lines;
}
snakehead::os::mutex& source_lines_lock()
{
    static snakehead::os::mutex m;
    return m;
}
std::vector<SourceLookup>& source_lookups()
{
    static std::vector<SourceLookup> finds;
    return finds;
}

const std::string* source_text(const std::string& file, long line)
{
    std::lock_guard<snakehead::os::mutex> hold(source_lines_lock());
    if (const auto& added = added_source_lines(); !added.empty()) {
        if (const auto it = added.find({file, line}); it != added.end())
            return &it->second;
    }
    for (SourceLookup find : source_lookups()) {
        std::string_view text;
        if (find(file, line, &text)) {
            static std::string found;   // (read at once by the callers)
            found.assign(text);
            return &found;
        }
    }
#if defined(SNAKEHEAD_MCU)
    return nullptr;
#else
    static std::map<std::pair<std::string, long>, std::string> lines;
    static bool built = false;
    if (!built) {
        built = true;
        for (const MapFile& m : source_map())
            for (const MapRecord& r : m.records)
                if (!r.generated && !r.text.empty())
                    lines.emplace(std::make_pair(m.py_name, static_cast<long>(r.py_line)), r.text);
    }
    const auto it = lines.find({file, line});
    return it == lines.end() ? nullptr : &it->second;
#endif
}

#if !defined(SNAKEHEAD_MCU)
// The program's frames that return addresses (innermost first) are in, outermost first: a guard's
// lambda folded into the frame of its function; the runtime's and the standard modules' frames left
// out (SPEC.md 4.8).
std::vector<TracebackFrame> frames_at(const std::vector<void*>& pcs)
{
    std::vector<TracebackFrame> frames;
    bool open = false;   // the last frame came from a guard's lambda: its function's own follows
    for (const std::vector<Located>& chain : locate(pcs))
        for (const Located& x : chain) {
            if (!x.in)
                continue;
            const InProgram& at = x.at;
            const bool same = open && frames.back().def_line == static_cast<std::int32_t>(at.function->def_line)
                              && frames.back().name == at.function->name && frames.back().file == at.section->py_name;
            if (!same)
                frames.push_back({at.function->name, at.section->py_name, static_cast<std::int32_t>(at.py_line),
                                  static_cast<std::int32_t>(at.function->def_line)});
            open = at.lambda;
        }
    std::reverse(frames.begin(), frames.end());
    return frames;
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
#endif

// TracebackException.format_exception_only: the class's name (qualified by its module outside
// __main__, as the descriptor holds it) and str(e) (the class's own __str__: exception_text),
// then the notes, a line each.
std::string exception_only(const BaseException* e)
{
    std::string out = descriptor_of(e)->name;
    const std::string text = exception_text(e);
    if (!text.empty()) {
        out += ": ";
        out += text;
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
    std::vector<TracebackFrame> frames;
    each_entry(tb, [&](const Traceback* t) { frames.push_back({t->function->name, t->function->file, t->line, t->function->line}); });
    return frames;
}
#if !defined(SNAKEHEAD_MCU)
static std::string frames_text(const Traceback* tb) { return format_frames(traceback_frames(tb)); }
#endif

// -- __traceback__ as scripts read it (E3, SPEC.md 4.2) ------------------------------

Traceback* exception_traceback_read(BaseException* e) { return e != nullptr ? e->trace() : nullptr; }
Traceback* traceback_next(Traceback* tb) { return tb != nullptr ? tb->next : nullptr; }

Int traceback_lineno(Traceback* tb)
{
    return Int(tb != nullptr ? tb->line : 0);
}

str traceback_name(Traceback* tb)
{
    return str(std::string_view(tb != nullptr ? tb->function->name : ""));
}

str traceback_filename(Traceback* tb)
{
    return str(std::string_view(tb != nullptr ? tb->function->file : ""));
}

str traceback_source(Traceback* tb)
{
#if defined(SNAKEHEAD_MCU)
    const std::string* text = tb != nullptr && source_text_hook != nullptr ? source_text_hook(tb->function->file, tb->line) : nullptr;
#else
    const std::string* text = tb != nullptr ? source_text(tb->function->file, tb->line) : nullptr;
#endif
    return str(std::string_view(text != nullptr ? *text : std::string()));
}

str exception_type_name(const BaseException* e)
{
    return str(std::string_view(descriptor_of(e)->name));
}

// -- an exception with its chain, as traceback.TracebackException holds it

namespace {

constexpr std::size_t max_group_width = 15, max_group_depth = 10;

struct Shown {
    const BaseException* e;
    std::size_t cause = 0, context = 0;    // the places of those that are shown before it, or 0 (that is the first, which no other shows)
    std::size_t first = 0, count = 0;      // ... of a group's exceptions
};

// The exceptions met, each with the places of what it shows, in the order in which CPython's constructor meets them: a cause
// or a context met before ends the chain there
std::vector<Shown> shown_of(const BaseException* top)
{
    std::vector<Shown> all{{top}};
#if defined(SNAKEHEAD_MCU)
    const auto seen = [&all](const BaseException* x) {   // (in the list already: no set's code for a chain of a few)
        return std::any_of(all.begin(), all.end(), [x](const Shown& s) { return s.e == x; });
    };
    const auto add = [&all](const BaseException* x) {
        all.push_back({x});
        return all.size() - 1;
    };
#else
    std::unordered_set<const BaseException*> met{top};
    const auto seen = [&met](const BaseException* x) { return met.count(x) != 0; };
    const auto add = [&](const BaseException* x) {
        met.insert(x);
        all.push_back({x});
        return all.size() - 1;
    };
#endif
    std::vector<std::size_t> queue{0};
    while (!queue.empty()) {
        const std::size_t at = queue.back();
        queue.pop_back();
        const BaseException* const e = all[at].e;
        if (e->cause != nullptr && !seen(e->cause))
            all[at].cause = add(e->cause);
        else if (e->context != nullptr && !e->suppress_context && !seen(e->context))
            all[at].context = add(e->context);
        const std::size_t below = all[at].cause + all[at].context;   // (one of them, or none)
        if (e->is_group) {
            all[at].count = static_cast<std::size_t>(group_size(e).value());
            all[at].first = all.size();
            for (std::size_t i = 0; i < all[at].count; i++)
                add(group_item(e, Int(static_cast<std::int64_t>(i))));
        }
        if (below != 0)
            queue.push_back(below);
        for (std::size_t i = 0; i < all[at].count; i++)
            queue.push_back(all[at].first + i);
    }
    return all;
}

struct GroupText {
    const std::vector<Shown>& all;
    std::string out;
    std::size_t depth = 0;
    bool need_close = false;

    void emit(const std::string& text, char margin = '|')   // (each of its lines after the margin)
    {
        if (depth == 0) {
            out += text;
            return;
        }
        std::size_t at = 0;
        while (at < text.size()) {
            std::size_t end = text.find('\n', at);
            end = end == std::string::npos ? text.size() : end + 1;
            out.append(2 * depth, ' ');
            out += margin;
            out += ' ';
            out.append(text, at, end - at);
            at = end;
        }
    }

    void group(const Shown& s, const std::string& where)
    {
        const bool top = depth == 0;
        if (top)
            depth++;
        if (!where.empty()) {
            emit("Exception Group Traceback (most recent call last):\n", top ? '+' : '|');
            emit(where);
        }
        emit(exception_only(s.e));
        const std::size_t n = std::min(s.count, max_group_width + 1);
        need_close = false;
        for (std::size_t i = 0; i < n; i++) {
            const bool last = i == n - 1;
            if (last)
                need_close = true;   // (the last of its own exceptions may write the closing line)
            out.append(2 * depth, ' ');
            out += i == 0 ? "+-+---------------- " : "  +---------------- ";
            if (i < max_group_width)
                append_number(out, static_cast<long>(i + 1));
            else
                out += "...";
            out += " ----------------\n";
            depth++;
            if (i < max_group_width) {
                exception(s.first + i);
            } else {
                std::string more = "and ";
                append_number(more, static_cast<long>(s.count - max_group_width));
                emit(more + (s.count - max_group_width > 1 ? " more exceptions\n" : " more exception\n"));
            }
            if (last && need_close) {
                out.append(2 * depth, ' ');
                out += "+------------------------------------\n";
                need_close = false;
            }
            depth--;
        }
        if (top)
            depth = 0;
    }

    void exception(std::size_t top)
    {
        std::vector<std::size_t> chain{top};
        while (const std::size_t next = all[chain.back()].cause + all[chain.back()].context)
            chain.push_back(next);
        for (std::size_t k = chain.size(); k-- > 0;) {
            const Shown& s = all[chain[k]];
            if (s.cause != 0)
                emit("\nThe above exception was the direct cause of the following exception:\n\n");
            else if (s.context != 0)
                emit("\nDuring handling of the above exception, another exception occurred:\n\n");
            const std::string where = frames_text(s.e->trace());
            if (s.e->is_group && depth > max_group_depth) {
                emit("... (max_group_depth is 10)\n");
            } else if (s.e->is_group) {
                group(s, where);
            } else {
                if (!where.empty())
                    emit("Traceback (most recent call last):\n" + where);
                emit(exception_only(s.e));
            }
        }
    }
};

}  // namespace

// traceback.format_exception's text (what CPython's default excepthook writes): the chain from the
// first cause or context, each with its traceback, its last line and its notes, joined by
// CPython's sentences, and a group's exceptions below it. An exception met again in the chain ends it (TracebackException's _seen).
#if defined(SNAKEHEAD_MCU)
std::string format_exception_text(const BaseException* top)
{
    if (group_text_hook != nullptr)
        return group_text_hook(top);
    std::vector<std::pair<const char*, const BaseException*>> chain;
    const auto seen = [&chain](const BaseException* x) {
        return std::any_of(chain.begin(), chain.end(), [x](const auto& link) { return link.second == x; });
    };
    for (const BaseException* e = top; e != nullptr;) {
        chain.emplace_back(nullptr, e);
        const BaseException* next = nullptr;
        if (e->cause != nullptr && !seen(e->cause)) {
            next = e->cause;
            chain.back().first = "\nThe above exception was the direct cause of the following exception:\n\n";
        } else if (e->context != nullptr && !e->suppress_context && !seen(e->context)) {
            next = e->context;
            chain.back().first = "\nDuring handling of the above exception, another exception occurred:\n\n";
        }
        e = next;
    }
    std::string out;
    for (std::size_t k = chain.size(); k-- > 0;) {
        if (chain[k].first != nullptr)
            out += chain[k].first;
        const std::string where = frames_text(chain[k].second->trace());
        if (!where.empty())
            out += "Traceback (most recent call last):\n" + where;
        out += exception_only(chain[k].second);
    }
    return out;
}

std::string format_group_text(const BaseException* top)
#else
std::string format_exception_text(const BaseException* top)
#endif
{
    const std::vector<Shown> all = shown_of(top);
    GroupText text{all};
    text.exception(0);
    return std::move(text.out);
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
    for (const TracebackFrame& frame : traceback_frames(e->trace()))
        f(data, frame.name.c_str(), frame.file.c_str(), frame.line);
}

// (fault_state.hpp) The frames of a fatal error's report: the native stack from the caller of
// report_fatal outward, as far as the debug information names the program's frames; empty when
// none is named.
#if defined(SNAKEHEAD_MCU)
std::string fatal_frames() { return {}; }   // (no walk of the stack)
#else
std::string fatal_frames()
{
    std::vector<void*> pcs(4096);
    std::size_t n;
    while ((n = walk_stack(pcs.data(), pcs.size())) == pcs.size())   // (no frame is cut)
        pcs.resize(pcs.size() * 4);
    pcs.resize(n);
    const std::vector<TracebackFrame> frames = frames_at(pcs);
    return frames.empty() ? std::string() : "Traceback (most recent call last):\n" + format_frames(frames);
}
#endif

void fault_report(char* out, std::size_t size)
{
    detail::message_into(out, size, ctx().fault_object != nullptr ? format_exception_text(ctx().fault_object) : std::string());
}

namespace {

// An exception CPython reports as unraisable (its default sys.unraisablehook): the traceback,
// then the class and ": " and str(e) (the colon also when str(e) is empty), no chain, no notes.
void write_unraisable(const char* heading, const BaseException* e)
{
    std::string text = heading;
    const std::string where = frames_text(e->trace());
    if (!where.empty())
        text += "Traceback (most recent call last):\n" + where;
    text += descriptor_of(e)->name;
    text += ": ";
    text += exception_text(e);
    text += "\n";
    detail::write_report(text);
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
    write_report(heading + "RuntimeError: generator ignored GeneratorExit\n");
}

void report_unraisable(const char* heading, BaseException* e)
{
    if (e != nullptr)
        return write_unraisable(heading, e);
    write_report(heading);
}

}  // namespace detail

#if defined(SNAKEHEAD_THREADS)
// What left a thread's run (the host entry's outcome), as threading.excepthook writes it; nothing
// for SystemExit.
void detail::report_thread(const std::string& name)
{
    if (is<SystemExit>(ctx().fault_object))
        return;
    write_report("Exception in thread " + name + ":\n" + format_exception_text(ctx().fault_object));
}
#endif

void init_argv(int argc, char** argv);

int run_host(void (*body)(), int argc, char** argv)
{
    init_argv(argc, argv);
    body();
    flush_stream(Stream::out);
    return 0;
}

namespace {

// How main ended: its exit status, the report of an uncaught exception written.
int main_status(const BaseException* uncaught)
{
    // an uncaught SystemExit (sys.exit()): CPython's status, with no report (SPEC.md 4.2)
    if (uncaught != nullptr && is<SystemExit>(uncaught))
        return system_exit_status(uncaught);
    if (uncaught != nullptr) {
        // CPython's report (4.8); stdout first, as CPython flushes it at exit
        detail::write_report(format_exception_text(uncaught));
        return 1;
    }
    return 0;
}

}  // namespace

namespace {
fn<void()> exit_work;
bool has_exit_work = false;
void trace_exit_work(Tracer& t, void*) noexcept
{
    if (has_exit_work)
        trace(t, exit_work);
}
#if defined(SNAKEHEAD_THREADS)
[[maybe_unused]] const bool exit_work_rooted = (snakehead::add_module_roots(&trace_exit_work, nullptr), true);
#else
[[maybe_unused]] const bool exit_work_rooted = (snakehead::add_root_tracer(&trace_exit_work, nullptr), true);
#endif
}

void at_exit(fn<void()> run) noexcept
{
    exit_work = stored_global(run);
    has_exit_work = true;
}

int run_main(void (*body)(), int argc, char** argv)
{
    return run_main(body, argc, argv, nullptr, 0);
}

int run_main(void (*body)(), int argc, char** argv, const Function* top, std::int32_t line)
{
    detail::stand_alone = true;
    init_argv(argc, argv);
#if defined(SNAKEHEAD_THREADS)
    threading::open_main();
#endif
    set_stand_alone();
    catch_sigint();   // Ctrl+C: KeyboardInterrupt at the next safe point (SPEC.md 4.6)
#if defined(SNAKEHEAD_HOST_TRACE)
    host_trace::in_host() = false;   // the stand-alone program: script code from its start
#endif
    auto run = [&] { body(); };
    BaseException* const uncaught = detail::enter_as(true, run).raised;   // (a root: fault_object)
    flush_stream(Stream::out);
    // the main guard's frame, outermost (a <module> frame of the module's top inside it, when the
    // exception came from there, stands for it: traceback_frames)
    if (BaseException* const e = uncaught; e != nullptr && top != nullptr) {
        Traceback* tb = make<Traceback>();
        tb->next = stored(tb, e->trace());
        tb->function = top;
        tb->line = line;
        e->set_trace(tb);
    }
    if (stopped() != Fatal::none)   // a host entry inside the program (a driver) was stopped
        return 1;   // (status 1 for every kind, as an uncaught exception)
    const bool interrupted = uncaught != nullptr && is<KeyboardInterrupt>(uncaught);
    int status = main_status(uncaught);
#if defined(SNAKEHEAD_THREADS)
    // the program ends when its last thread does (CPython's threading._shutdown)
    const bool all_ended = threading::wait_all();
#if defined(SNAKEHEAD_PAUSE_REPORT)
    threading::report_pauses();
#endif
    if (!all_ended) {
        // Ctrl+C during that wait: CPython's note, and the program ends under the threads that run
        // yet (nothing of theirs, or that they may use, is closed or freed)
        detail::write_report("Exception ignored while joining a thread in _thread._shutdown():\nKeyboardInterrupt: \n");
        threading::cut_short();
        if (interrupted)
            status = detail::interrupted_exit();
        std::_Exit(status);
    }
#elif defined(SNAKEHEAD_PAUSE_REPORT)
    detail::report_pauses();
#endif
    // then the generators still suspended where a cleanup waits are closed, as CPython closes
    // them at its end (SPEC.md 5.2 A8): the exception that ended the program is done with
    ctx().raised = nullptr;
    ctx().fault_object = nullptr;
    if (has_exit_work && stopped() == Fatal::none) {
        auto work = [] { exit_work(); };
        (void)detail::enter_as(true, work);
        ctx().raised = nullptr;
        ctx().fault_object = nullptr;
    }
    close_suspended_generators();
    status = finish_output(status);
    if (stopped() != Fatal::none)   // a fatal error inside a close: status 1, as every fatal error
        return 1;
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    detail::check_store_entry();
#endif
    if (interrupted)   // as CPython ends after an uncaught KeyboardInterrupt
        status = detail::interrupted_exit();
    return status;
}

// A source line an engine without a source map carries (the VM's image): a traceback shows it.
void add_source_line(std::string_view file, long line, std::string_view text)
{
    std::lock_guard<snakehead::os::mutex> hold(source_lines_lock());
    added_source_lines()[{std::string(file), line}] = std::string(text);
#if defined(SNAKEHEAD_MCU)
    source_text_hook = [](const char* f, long l) { return source_text(f, l); };
#endif
}

void add_source_lookup(SourceLookup find)
{
    std::lock_guard<snakehead::os::mutex> hold(source_lines_lock());
    for (SourceLookup f : source_lookups())
        if (f == find)
            return;
    source_lookups().push_back(find);
#if defined(SNAKEHEAD_MCU)
    source_text_hook = [](const char* f, long l) { return source_text(f, l); };
#endif
}

}  // namespace snakehead

// (called by the build's <program>_map.cpp before main: Driver.Build.map_text)
extern "C" void snakehead_source_map_is(unsigned long long number);
#if defined(SNAKEHEAD_MCU)
extern "C" void snakehead_source_map_is(unsigned long long) {}   // (no map is read there)
#else
extern "C" void snakehead_source_map_is(unsigned long long number) { snakehead::map_number = number; }
#endif
