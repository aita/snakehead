// SPDX-License-Identifier: MIT
// Snakehead runtime, report: the location of a fault (debug information, the source map), and the
// report of the fault being unwound or of an uncaught exception. (core.cpp's code, moved here.)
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
#include <cstdio>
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

// V8's JavaScript stack, its innermost [limit] frames (Infinity: all): {text, whole}, whole when
// no frame was left out. Taking it costs about a microsecond a frame (V8 names each wasm frame),
// most of what a raise costs here, so the innermost 10 are taken first (V8's default, which a
// fault's location took before the walk): enough for the location, and for the walk at a jump
// whose record's holder is near. Measured (WSL, node 24, a KeyError caught with `as e`): 40 us a
// raise in the dev profile and 20 us in release without the walk; 44 and 23 with it, 67 and 33
// taking every frame.
EM_JS(void, snakehead_wasm_stack_init, (), {
    if (globalThis.snakeheadTakeStack !== undefined)
        return;
    globalThis.snakeheadTakeStack = function(limit) {
        var old = Error.stackTraceLimit;
        Error.stackTraceLimit = limit;
        var text = new Error().stack || "";
        Error.stackTraceLimit = old;
        return {text: text, whole: text.split("\n").length - 1 < limit};
    };
});

// The stack kept for a fault (snakehead_wasm_keep: its location and the walk at its jump read the
// one stack), or taken now (snakehead_wasm_stack, when none is kept).
EM_JS(void, snakehead_wasm_keep, (), {
    globalThis.snakeheadStack = globalThis.snakeheadTakeStack(10);
});

EM_JS(void, snakehead_wasm_forget, (), {
    globalThis.snakeheadStack = undefined;
});

EM_JS(int, snakehead_wasm_stack, (), {
    var stack = globalThis.snakeheadStack;
    if (stack === undefined)
        stack = globalThis.snakeheadTakeStack(10);
    globalThis.snakeheadAnswer = stack.text;
    return lengthBytesUTF8(stack.text);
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
// in [out]. With [holder] (not 0), the walk ends at the holder-th frame, from the innermost, of a
// function that holds a recovery record (errors.hpp and generators.hpp: every setjmp is in one of
// these, each SNAKEHEAD_NOINLINE, so each is a wasm function of its own): that frame is the last
// one, as the native walk ends at the frame whose stack lies above the record.
EM_JS(int, snakehead_wasm_walk, (std::uint32_t* out, int cap, int holder), {
    // the stack kept at the fault, if any (its innermost frames are the runtime's, which the
    // report leaves out), else its innermost frames now; the whole stack where the holder is not
    // among them (and for a walk to the end)
    var stack = globalThis.snakeheadStack;
    globalThis.snakeheadStack = undefined;
    if (stack === undefined)
        stack = globalThis.snakeheadTakeStack(holder > 0 ? 10 : Infinity);
    // a holder's name: "[<return type> ]<holder><...>(...)"; what comes before the first "<" or
    // "(" is the return type and the qualified name
    var holders = ["snakehead::try_finally", "snakehead::detail::catching_faults", "snakehead::detail::with_entered",
                   "snakehead::detail::enter_as", "snakehead::enter_each", "snakehead::region_step"];
    var holds = function(name) {
        var end = name.length;
        var lt = name.indexOf("<");
        var paren = name.indexOf("(");
        if (lt >= 0)
            end = lt;
        if (paren >= 0 && paren < end)
            end = paren;
        var head = name.substring(0, end);
        var qualified = head.substring(head.lastIndexOf(" ") + 1);
        return holders.indexOf(qualified) >= 0;
    };
    var seen = 0;
    var n = 0;
    var lines = stack.text.split("\n");
    var found = false;
    for (var i = 0; i < lines.length && n < cap && !found; i++) {
        var line = lines[i];
        var w = line.indexOf("wasm-function[");
        var off = w < 0 ? -1 : line.indexOf(":0x", w);
        if (off < 0)
            continue;
        HEAPU32[(out >> 2) + n] = parseInt(line.substring(off + 3), 16);
        n++;
        if (holder > 0) {
            // "    at <program>.wasm.<function> (wasm://wasm/<id>:wasm-function[<n>]:0x<offset>)"
            var at = line.indexOf("at ");
            var open = line.lastIndexOf(" (", w);
            if (at >= 0 && open > at) {
                var name = line.substring(at + 3, open);
                var dot = name.indexOf(".wasm.");
                if (dot >= 0)
                    name = name.substring(dot + 6);
                if (holds(name) && ++seen == holder)
                    found = true;
            }
        }
        if (i == lines.length - 1 && holder > 0 && !found && !stack.whole) {
            stack = globalThis.snakeheadTakeStack(Infinity);   // the holder is further out
            lines = stack.text.split("\n");
            seen = 0;
            n = 0;
            i = -1;
        }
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
        var own = /wasm-function[[][0-9]+]:(0x[0-9a-f]+)/.exec(globalThis.snakeheadTakeStack(10).text);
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

void wasm_keep_stack()
{
    snakehead_wasm_stack_init();
    snakehead_wasm_keep();
}

void wasm_forget_stack() { snakehead_wasm_forget(); }

void wasm_location()
{
    wasm_file.clear();
    wasm_offset.clear();
    std::string stack;
    snakehead_wasm_stack_init();
    if (!snakehead_wasm_answer(snakehead_wasm_stack(), stack) || stack.empty())
        return;
    for (char* line = std::strtok(stack.data(), "\n"); line != nullptr; line = std::strtok(nullptr, "\n")) {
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
snakehead::os::mutex dbghelp_mutex;   // DbgHelp is single-threaded: a job's thread may fault while another reports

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

// (With SNAKEHEAD_MCU there is no symboliser and no file beside the program, so the source map's
// code is left out, 15 KB: a traceback has the entries whose place the compiler wrote, and a
// return address stays the "at address" line.)

// The generated C++ line of the fault being unwound, from debug information:
// false without it. With [accept], the innermost inline frame outside the runtime's headers that
// it accepts (none: false).
bool cpp_line(void* address, std::string& file, unsigned long& line_number,
              bool (*accept)(const std::string&, unsigned long))
{
#if defined(_WIN32)
    std::lock_guard<snakehead::os::mutex> hold(dbghelp_mutex);
    if (!dbghelp_ready())
        return false;
    HANDLE process = GetCurrentProcess();
    // The return address is just after the call; step back into it.
    const auto pc = reinterpret_cast<DWORD64>(address) - 1;
    // The check was inlined (into a guard's lambda, into the generated
    // function...): walk the inline frames from the innermost outward and take
    // the first one outside the runtime's own headers. MinGW's DbgHelp has no
    // inline-trace API: there the fallback below reads the function's own line.
#if defined(_MSC_VER)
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
#endif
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
    const detail::Hex at{offset};
    detail::message(command,
                    "for s in llvm-symbolizer llvm-symbolizer-21 llvm-symbolizer-20 llvm-symbolizer-19 "
                    "llvm-symbolizer-18; do command -v $s >/dev/null && exec $s --obj='", info.dli_fname, "' 0x", at, "; done; "
                    "exec addr2line -i -e '", info.dli_fname, "' 0x", at);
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
#endif
    if (path.empty())
        return {};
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
        return {};
    std::string out;
    char buf[4096];
    for (std::size_t got; (got = std::fread(buf, 1, sizeof buf, f)) > 0;)
        out.append(buf, got);
    std::fclose(f);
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
    const std::string text = source_map_text();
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
#endif

// The address unset_fault_in_caller reports at: its frames' lines are read past the methods
// CPython generates too (program_line), as the walk that found it read them. (Each thread's own:
// a job's thread reports its faults.)
thread_local void* past_generated_at = nullptr;

// The traceback's frame for a return address in the generated code: the Python line (and
// the C++ one) where debug information and the source map have them.
std::string location_lines(void* address)
{
#if defined(SNAKEHEAD_MCU)
    char out[64];
    detail::message(out, "  at address 0x", detail::Hex{reinterpret_cast<std::uintptr_t>(address)}, " (no debug information)\n");
    return out;
#else
    char out[1024];
    std::string file;
    unsigned long line = 0;
    if (!(address != nullptr && address == past_generated_at && cpp_line(address, file, line, program_line)) &&
        !cpp_line(address, file, line)) {
        detail::message(out, "  at address 0x", detail::Hex{reinterpret_cast<std::uintptr_t>(address)}, " (no debug information)\n");
        return out;
    }
    const char* name = base_name(file);
    const MapFile* in = nullptr;
    if (const MapRecord* best = nearest_record(name, line, &in)) {
        detail::message(out, "  File \"", in->py_name, "\", line ", best->py_line, "\n    ", best->text, "\n  (generated C++: ", name, ", line ", line, ")\n");
        return out;
    }
    detail::message(out, "  File \"", file, "\", line ", line, " (no source map)\n");
    return out;
#endif
}

// -- a class's own __str__ (E3, SPEC.md 4.2) ----------------------------------------
//
// The report's last line and the traceback module use str(e), and a user __str__ is used
// everywhere (4.2). The runtime cannot call a generated method by itself (an exception class has
// no vtable of the runtime's), so each class that defines __str__ registers a function calling
// it (decls.ml writes the registration beside the class's descriptor); the nearest class from
// the object's up chooses, and the C++ call is virtual for the overrides below it.

extern bool (*own_text_hook)(BaseException* e, bool as_str, str& out);   // errors.cpp
extern bool (*object_text_hook)(Object* o, bool as_str, str& out);       // errors.cpp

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
        return e->args_ != nullptr && runs_own_text(Any::of_object(&tuple_type, e->args_), seen);
    }
    if (a.type() == &ListObject<Any>::descriptor || a.type() == &tuple_type) {
        for (const Any& x : list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())))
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
// exception and the fault being reported kept aside (so is that of an exception in its args); CPython's "<exception str() failed>" when it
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
    if (const auto* kept = static_cast<const StrObject*>(e->fault_text_);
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
    const bool held = call == nullptr && e->args_ != nullptr && runs_own_text(Any::of_object(&tuple_type, e->args_), seen);
    if ((call == nullptr && !held) || snakehead::gc::in_finalizer())
        return std::string(exception_str(e).view());
    Context& c = ctx();
    BaseException* const raised = c.raised;
    BaseException* const fault_object = c.fault_object;
    const FaultInfo fault = c.fault;
    const std::string held_context_text = context_text;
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
    c.fault = fault;
    context_text = held_context_text;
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
// to); every frame when stop is null. On WebAssembly the wasm offsets of V8's JavaScript stack
// (snakehead_wasm_walk); none where there is no such stack.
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
#elif defined(__EMSCRIPTEN__) && UINTPTR_MAX == 0xffffffffu
    // the wasm offsets in place of return addresses (a void* is a 32-bit slot here); the record's
    // holder is the frame of a holder past the ones entered since it was pushed (HolderFrame)
    int holder = 0;
    if (stop != nullptr)
        holder = static_cast<int>(ctx().holders - static_cast<const Recovery*>(stop)->holders) + 1;
    snakehead_wasm_stack_init();
    const int n = snakehead_wasm_walk(reinterpret_cast<std::uint32_t*>(pcs), static_cast<int>(cap), holder);
    return static_cast<std::size_t>(n < 0 ? 0 : n);
#else
    (void)pcs, (void)cap, (void)stop;
    return 0;
#endif
}

#if defined(SNAKEHEAD_MCU)
// (no walk of the stack on a microcontroller, so no buffer for one: 16 KB of the C heap)
void native_leg(BaseException*, const void*) {}
#else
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
    tb->line = leaves_refused ? 1 : 0;
    std::memcpy(tb->pcs(), walk_buffer.data(), n * sizeof(void*));
    tb->next = stored(tb, load(e->traceback));
    store(e->traceback, stored(e, tb));
}
#endif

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
        pclose(pipe);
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
// symbolised and located once for the process (a script that reads __traceback__ in a loop, or
// prints many reports, starts the symboliser only for addresses it has not met). An address the
// symboliser did not answer for is not kept, so that a later read asks again; failed[i] says so.
// (The addresses are the process's: a library unloaded and another loaded at its addresses
// would find stale answers here. Snakehead loads no program code after the start today.)
std::vector<std::vector<Located>> locate(const std::vector<void*>& pcs, std::vector<bool>& failed)
{
    static snakehead::os::mutex holding;
    static std::map<void*, std::vector<Located>> known;
    std::vector<std::vector<Located>> out(pcs.size());
    failed.assign(pcs.size(), false);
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
        if (k != known.end()) {
            out[i] = k->second;
        } else {
            out[i] = fresh[pcs[i]];
            failed[i] = true;
        }
    }
    return out;
}
#endif

#if defined(SNAKEHEAD_MCU)
// The whole of it on a microcontroller: every entry is a constant the compiler wrote, and the source
// text comes from an engine that carries it (add_source_line, add_source_lookup), whose code is
// linked with it.
const std::string* (*source_text_hook)(const char* file, long line) = nullptr;

// f(entry) of each entry the report shows, outermost first
template <class F>
void each_entry(const Traceback* tb, F f)
{
    const Traceback* top = nullptr;   // the main guard's <module> frame (run_main): the module top's own, if any, stands for it
    bool first = true;
    for (; tb != nullptr; tb = tb->next) {
        if (tb->function == nullptr)
            continue;
        if (std::exchange(first, false) && std::strcmp(tb->function->name, "<module>") == 0) {
            top = tb;
            continue;
        }
        if (top != nullptr
            && (std::strcmp(tb->function->name, "<module>") != 0 || std::strcmp(tb->function->file, top->function->file) != 0))
            f(top);
        top = nullptr;
        f(tb);
    }
    if (top != nullptr)
        f(top);
}

void append_number(std::string& out, std::int64_t n)
{
    char digits[24];
    out.append(digits, detail::message(digits, n));
}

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
// One entry before it is resolved: a constant one (function), or a native run (the return
// addresses one jump left, innermost first; bounded: it ends at the frame holding the record).
struct RawEntry {
    const Function* function;
    std::int32_t line;
    void* const* pcs;
    std::size_t count;
    bool bounded;
    Traceback* node;   // the entry it was read from (null: the native stack of a fatal error)
    bool refused = false;   // its innermost frame of the program is of a call that did not begin (raise_refused)
};

// The frames of raw entries (outermost first), outermost first, as the report shows them: a native
// run becomes the program's frames its return addresses are in (a guard's lambda folded into the
// frame of its function; the runtime's and the standard modules' frames left out, SPEC.md 4.8).
// At the start of a jump's run (leg), a frame of the function the entry inside it is of is that
// frame (raise_onward walks from inside the frame whose entry is there already). A bounded run
// ends at the frame of the function that owns the guard holding the record: the inline frames of
// its last address past that function are its callers' (an optimiser inlines the guard's function
// into them), whose own entries follow. With [owners], the index of the entry each frame came
// from, in the frames' order (materialize: a native entry becomes its own frames); with
// [failed], for each entry whether an address of it had no answer from the symboliser.
// What the program frames after an innermost holder at a bounded run's last address are (resolve).
// With CodeView (Windows: MSVC, and clang there) they are the guard's function's own inline chain:
// cut at the first, rep_tb_reread lost middle and first in the release profile. With DWARF
// (Linux, macOS) they are the guard's function and the callers it was inlined into: kept,
// rep_tb_reread, rep_tb_shared, rep_except_other and rep_note_reraise repeated the callers,
// already at the first read of __traceback__, before any caller's entry exists to compare with.
#if defined(_WIN32)
constexpr bool inline_chain_after_holder = true;
#else
constexpr bool inline_chain_after_holder = false;
#endif

std::vector<TracebackFrame> resolve(const std::vector<RawEntry>& entries, std::vector<std::size_t>* owners = nullptr,
                                    std::vector<bool>* failed = nullptr)
{
    std::vector<TracebackFrame> inner_first;
    std::vector<std::size_t> owner_inner;   // (inner_first's entries)
    if (failed != nullptr)
        failed->assign(entries.size(), false);
    std::vector<void*> pcs;
    for (const RawEntry& e : entries)
        if (e.function == nullptr)
            pcs.insert(pcs.end(), e.pcs, e.pcs + e.count);
    std::vector<bool> pc_failed;
    const auto symbols = locate(pcs, pc_failed);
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
            owner_inner.push_back(i);
            open = false;
            leg_start = false;
            continue;
        }
        k -= e.count;
        bool dropped = false;
        for (std::size_t j = 0; j < e.count; ++j) {
            const std::vector<Located>& chain = symbols[k + j];
            if (failed != nullptr && pc_failed[k + j])
                (*failed)[i] = true;
            if (j == 0)
                leg_start = true;
            // the run's last address: where the record's holder (a runtime frame) lies between the
            // program's frames, only the first past it is the run's (the guard's function); the ones
            // outside belong to the callers, whose own entries follow. When the holder is innermost,
            // the symbolisers differ (inline_chain_after_holder): DWARF gives the guard's function
            // and then the callers it was inlined into, so with several addresses (the inner frames
            // came from the earlier ones) only the first is the run's, as above; CodeView gives the
            // guard's function's own inline chain (first, middle and inner in one physical frame),
            // all of them the run's.
            std::size_t end = chain.size();
            const bool last = e.bounded && j == e.count - 1;
            std::vector<InProgram> where(chain.size());
            std::vector<bool> in(chain.size());
            for (std::size_t f = 0; f < chain.size(); ++f) {
                in[f] = chain[f].in;
                where[f] = chain[f].at;
            }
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
                            if (before || (e.count > 1 && !inline_chain_after_holder)) {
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
                if (e.refused && !dropped) {   // (a call that did not begin)
                    dropped = true;
                    continue;
                }
                inner_first.push_back({at.function->name, at.section->py_name, static_cast<std::int32_t>(at.py_line),
                                       static_cast<std::int32_t>(at.function->def_line)});
                owner_inner.push_back(i);
                open = at.lambda;
            }
        }
    }
    std::vector<TracebackFrame> frames(inner_first.rbegin(), inner_first.rend());
    if (owners != nullptr)
        owners->assign(owner_inner.rbegin(), owner_inner.rend());
    // the main guard's <module> frame (run_main) before the module top's own: one frame
    if (frames.size() >= 2 && frames[0].name == "<module>" && frames[1].name == "<module>" && frames[0].file == frames[1].file) {
        frames.erase(frames.begin());
        if (owners != nullptr)
            owners->erase(owners->begin());
    }
    return frames;
}

std::vector<RawEntry> raw_entries(const Traceback* tb)
{
    std::vector<RawEntry> entries;
    for (const Traceback* t = tb; t != nullptr; t = t->next)
        if (t->function != nullptr || t->native != 0)
            // (a native entry's return addresses: t->pcs() of an entry without them points past
            // the object, at the next one, which a conservative scan would then keep alive)
            entries.push_back({t->function, t->line, t->function == nullptr && t->native != 0 ? t->pcs() : nullptr,
                               t->function != nullptr ? 0 : t->native, true,
                               const_cast<Traceback*>(t), t->function == nullptr && t->native != 0 && t->line == 1});
    return entries;
}

#if defined(__EMSCRIPTEN__)
// Whether a traceback's frames [where] were read from the stack: there are some, and the symboliser
// runs (the walk and the symboliser need node; snakehead_wasm_symbolize).
bool wasm_frames_read(const std::string& where)
{
    static const bool runs = [] {
        std::string answer;
        return snakehead_wasm_answer(snakehead_wasm_symbolize("", __LINE__), answer);
    }();
    return runs && !where.empty();
}
#endif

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

#if defined(SNAKEHEAD_MCU)
std::vector<TracebackFrame> traceback_frames(const Traceback* tb)
{
    std::vector<TracebackFrame> frames;
    each_entry(tb, [&](const Traceback* t) { frames.push_back({t->function->name, t->function->file, t->line, t->function->line}); });
    return frames;
}
#else
std::vector<TracebackFrame> traceback_frames(const Traceback* tb)
{
    return resolve(raw_entries(tb));
}
static std::string frames_text(const Traceback* tb) { return format_frames(traceback_frames(tb)); }
#endif

// -- __traceback__ as scripts read it (E3, SPEC.md 4.2) ------------------------------
//
// A script reads tb_next and tb_lineno of one entry per frame, as CPython's. A native entry holds
// the frames of a whole jump, unresolved (symbolising costs a run of the symboliser, which the
// raise must not pay), so the first read of a chain resolves it in place (materialize): each
// native entry becomes the constant entries of its frames, the first in the entry itself and the
// others after it, so that an entry a script or an __exit__ already holds stays where it was in
// the chain. An entry none of whose frames is the program's is left empty (no function), and the
// reads pass over it.

namespace {

// The constant of a frame a native entry resolved to: one per function, kept for the process.
#if defined(SNAKEHEAD_MCU)
void materialize(Traceback*) {}   // (no native entry)
#else
const Function* frame_function(const TracebackFrame& frame)
{
    struct Held {
        std::string name, file;
        Function function;
    };
    static snakehead::os::mutex holding;
    static std::map<std::tuple<std::string, std::string, std::int32_t>, std::unique_ptr<Held>> held;
    std::lock_guard<snakehead::os::mutex> hold(holding);
    auto& slot = held[{frame.name, frame.file, frame.def_line}];
    if (slot == nullptr) {
        slot = std::make_unique<Held>();
        slot->name = frame.name;
        slot->file = frame.file;
        slot->function = Function{slot->name.c_str(), slot->file.c_str(), frame.def_line};
    }
    return &slot->function;
}

void materialize(Traceback* head)
{
    bool native = false;
    for (const Traceback* t = head; t != nullptr && !native; t = t->next)
        native = t->function == nullptr && t->native != 0;
    if (!native)
        return;
    const std::vector<RawEntry> entries = raw_entries(head);
    std::vector<std::size_t> owners;
    std::vector<bool> failed;
    const std::vector<TracebackFrame> frames = resolve(entries, &owners, &failed);
    std::vector<std::vector<const TracebackFrame*>> of_entry(entries.size());
    for (std::size_t k = 0; k < frames.size(); ++k)
        of_entry[owners[k]].push_back(&frames[k]);
    for (std::size_t i = 0; i < entries.size(); ++i) {
        Traceback* node = entries[i].node;
        if (node->function != nullptr || failed[i])
            continue;   // a constant entry stays as it is; so does one the symboliser did not answer for
        node->native = 0;
        Traceback* at = node;
        for (std::size_t j = 0; j < of_entry[i].size(); ++j) {
            const TracebackFrame& frame = *of_entry[i][j];
            if (j > 0) {
                Traceback* t = make<Traceback>();
                t->next = stored(t, at->next);
                at->next = stored(at, t);
                at = t;
            }
            at->function = frame_function(frame);
            at->line = frame.line;
        }
    }
}
#endif

// The entry a script sees at tb: the first one from it that names a frame (the chain was resolved
// where the script got it: exception_traceback_read, an __exit__'s argument).
Traceback* seen_entry(Traceback* tb)
{
    while (tb != nullptr && tb->function == nullptr)
        tb = tb->next;
    return tb;
}

}  // namespace

Traceback* exception_traceback_read(BaseException* e)
{
    if (e == nullptr)
        return nullptr;
    materialize(e->traceback);
    return seen_entry(e->traceback);
}

Traceback* traceback_next(Traceback* tb)
{
    tb = seen_entry(tb);
    return tb != nullptr ? seen_entry(tb->next) : nullptr;
}

Int traceback_lineno(Traceback* tb)
{
    tb = seen_entry(tb);
    return Int(tb != nullptr ? tb->line : 0);
}

str traceback_name(Traceback* tb)
{
    tb = seen_entry(tb);
    return str(std::string_view(tb != nullptr ? tb->function->name : ""));
}

str traceback_filename(Traceback* tb)
{
    tb = seen_entry(tb);
    return str(std::string_view(tb != nullptr ? tb->function->file : ""));
}

str traceback_source(Traceback* tb)
{
    tb = seen_entry(tb);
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

// traceback.format_exception's text (what CPython's default excepthook writes): the chain from the
// first cause or context, each with its traceback, its last line and its notes, joined by
// CPython's sentences. An exception met again in the chain ends it (TracebackException's _seen).
std::string format_exception_text(const BaseException* top)
{
    std::vector<std::pair<const char*, const BaseException*>> chain;
#if defined(SNAKEHEAD_MCU)
    const auto seen = [&chain](const BaseException* x) {   // (in the list already: no set's code for a chain of a few)
        return std::any_of(chain.begin(), chain.end(), [x](const auto& link) { return link.second == x; });
    };
    for (const BaseException* e = top; e != nullptr && !seen(e);) {
#else
    std::unordered_set<const BaseException*> met;
    const auto seen = [&met](const BaseException* x) { return met.count(x) != 0; };
    for (const BaseException* e = top; e != nullptr && met.insert(e).second;) {
#endif
        const BaseException* next = nullptr;
        const char* sentence = nullptr;
        if (e->cause != nullptr && e->cause != e && !seen(e->cause)) {
            next = e->cause;
            sentence = "\nThe above exception was the direct cause of the following exception:\n\n";
        } else if (e->context != nullptr && !e->suppress_context && e->context != e && !seen(e->context)) {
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
        std::string where = frames_text(e->traceback);
#if defined(__EMSCRIPTEN__)
        // where the frames could not be read (no symboliser): an operation's error that jumped
        // names its innermost frame by the generated function and wasm offset, which snakehead run
        // and snakehead symbolize rewrite
        if (e->fault_text_ != nullptr && e->raised_in[0] != '\0' && !wasm_frames_read(where))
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
#if defined(SNAKEHEAD_MCU)
std::string fatal_frames() { return {}; }   // (no walk of the stack)
#else
std::string fatal_frames()
{
    const std::size_t n = walk_all(nullptr);
    const std::vector<void*> pcs(walk_buffer.begin(), walk_buffer.begin() + static_cast<std::ptrdiff_t>(n));
    const std::vector<RawEntry> entries{{nullptr, 0, pcs.data(), n, false, nullptr}};
    const std::vector<TracebackFrame> frames = resolve(entries);
    return frames.empty() ? std::string() : "Traceback (most recent call last):\n" + format_frames(frames);
}
#endif

#if defined(__EMSCRIPTEN__)
// the context fault's wasm location (wasm_file and wasm_offset hold the last fault's)
std::string context_wasm_file;
std::string context_wasm_offset;
#endif

namespace {

// One traceback: where, then "IndexError: list index out of range" (or an uncaught exception's
// type alone, and a fault's type alone when its message is empty, as `raise ValueError()`).
std::string one_report(FaultKind kind, std::string_view message, void* address, const std::string& wfile,
                       const std::string& woffset)
{
    std::string text = "Traceback (most recent call last):\n";
    if (!wfile.empty())
        text += "  in " + wfile + " (wasm offset " + woffset + ")\n";
    else
        text += location_lines(address);
    if (kind == FaultKind::Uncaught || message.empty())   // CPython: the type alone when str(e) is empty
    {
        // (Uncaught: uncaught_message's)
        if (kind == FaultKind::Uncaught)
            text.append(message);
        else
            text += kind_name(kind);
    }
    else
        text += std::string(kind_name(kind)) + ": " + std::string(message);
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
        text = one_report(c.fault.context_kind, context_text, c.fault.context_address, context_wasm_file,
                          context_wasm_offset) +
               "\nDuring handling of the above exception, another exception occurred:\n\n";
    text += one_report(c.fault.kind, std::string_view(c.fault.message, c.fault.message_size), c.fault.address, wasm_file, wasm_offset);
#else
    if (c.fault.has_context)
        text = one_report(c.fault.context_kind, context_text, c.fault.context_address, none, none) +
               "\nDuring handling of the above exception, another exception occurred:\n\n";
    text += one_report(c.fault.kind, std::string_view(c.fault.message, c.fault.message_size), c.fault.address, none, none);
#endif
    return text;
}

void fault_report(char* out, std::size_t size)
{
    detail::message_into(out, size, fault_report_text());
}

namespace {

// An exception CPython reports as unraisable (its default sys.unraisablehook): the traceback,
// then the class and ": " and str(e) (the colon also when str(e) is empty), no chain, no notes.
void write_unraisable(const char* heading, const BaseException* e)
{
    std::string text = heading;
    std::string where = frames_text(e->traceback);
#if defined(__EMSCRIPTEN__)
    if (e->fault_text_ != nullptr && e->raised_in[0] != '\0' && !wasm_frames_read(where))
        where += std::string("  in ") + e->raised_in + " (wasm offset " + e->raised_offset + ")\n";
#endif
    if (!where.empty())
        text += "Traceback (most recent call last):\n" + where;
    text += descriptor_of(e)->name;
    text += ": ";
    text += exception_text(e);
    text += "\n";
    std::fflush(stdout);
    std::fwrite(text.data(), 1, text.size(), stderr);   // str(e) may hold a NUL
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

void report_unraisable(const char* heading, BaseException* e)
{
    if (e != nullptr)
        return write_unraisable(heading, e);
    std::fflush(stdout);
    std::fputs(heading, stderr);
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
    const std::string text = one_report(c.fault.kind, std::string_view(c.fault.message, c.fault.message_size), c.fault.address, wasm_file, wasm_offset);
#else
    const std::string none;
    const std::string text = one_report(c.fault.kind, std::string_view(c.fault.message, c.fault.message_size), c.fault.address, none, none);
#endif
    std::fflush(stdout);
    std::fprintf(stderr, "%s%s", heading.c_str(), text.c_str());
}

}  // namespace detail

#if defined(SNAKEHEAD_THREADS)
// What left a thread's run (the host entry's outcome), as threading.excepthook writes it; nothing
// for SystemExit.
void detail::report_thread(const std::string& name)
{
    if (ctx().fault.kind == FaultKind::Uncaught && ctx().fault_object != nullptr && is<SystemExit>(ctx().fault_object))
        return;
    std::fflush(stdout);
    const std::string text = "Exception in thread " + name + ":\n" + fault_report_text();
    std::fwrite(text.data(), 1, text.size(), stderr);
    std::fflush(stderr);
}
#endif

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
        flush_stream(stdout);
        const std::string text = faulted ? fault_report_text() : format_exception_text(ctx().raised);
        // the bytes as they are: str(e) may hold a NUL
        std::fwrite(text.data(), 1, text.size(), stderr);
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
    const bool faulted = !detail::enter_as(RecoveryRole::main, run);
    flush_stream(stdout);
    // the main guard's frame, outermost (a <module> frame of the module's top inside it, when the
    // exception came from there, stands for it: traceback_frames)
    if (BaseException* e = faulted ? ctx().fault_object : ctx().raised; e != nullptr && top != nullptr) {
        Traceback* tb = make<Traceback>();
        tb->next = stored(tb, load(e->traceback));
        tb->function = top;
        tb->line = line;
        store(e->traceback, stored(e, tb));
    }
    if (stopped() != Fatal::none)   // a host entry inside the program (a driver) was stopped
        return 1;   // (status 1 for every kind, as an uncaught exception)
    const BaseException* uncaught = faulted ? (ctx().fault.kind == FaultKind::Uncaught ? ctx().fault_object : nullptr) : ctx().raised;
    const bool interrupted = uncaught != nullptr && is<KeyboardInterrupt>(uncaught);
    int status = main_status(faulted);
#if defined(SNAKEHEAD_THREADS)
    // the program ends when its last thread does (CPython's threading._shutdown)
    const bool all_ended = threading::wait_all();
#if defined(SNAKEHEAD_PAUSE_REPORT)
    threading::report_pauses();
#endif
    if (!all_ended) {
        // Ctrl+C during that wait: CPython's note, and the program ends under the threads that run
        // yet (nothing of theirs, or that they may use, is closed or freed)
        std::fflush(stdout);
        std::fputs("Exception ignored while joining a thread in _thread._shutdown():\nKeyboardInterrupt: \n", stderr);
        std::fflush(stderr);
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
