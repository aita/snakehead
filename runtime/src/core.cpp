// Snakehead runtime, core: the context, the allocator's slow path, faults.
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

const Descriptor BaseException::descriptor{"BaseException", nullptr, sizeof(BaseException), nullptr, nullptr, false,
                                           "builtins", type_id("builtins", "BaseException")};
const Descriptor Exception::descriptor{"Exception", &BaseException::descriptor, sizeof(Exception), nullptr, nullptr, false,
                                       "builtins", type_id("builtins", "Exception"), 1, ancestors<BaseException>};
const Descriptor GeneratorExit::descriptor{"GeneratorExit", &BaseException::descriptor, sizeof(GeneratorExit), nullptr, nullptr,
                                           false, "builtins", type_id("builtins", "GeneratorExit"), 1, ancestors<BaseException>};
const Descriptor StopIteration::descriptor{"StopIteration", &Exception::descriptor, sizeof(StopIteration), nullptr, nullptr,
                                           false, "builtins", type_id("builtins", "StopIteration"), 2,
                                           ancestors<BaseException, Exception>};
const Descriptor TaskFailed::descriptor{"TaskFailed", &Exception::descriptor, sizeof(TaskFailed), nullptr, nullptr, false,
                                        "snakehead", type_id("snakehead", "TaskFailed"), 2, ancestors<BaseException, Exception>};
const Descriptor TaskCancelled::descriptor{"TaskCancelled", &Exception::descriptor, sizeof(TaskCancelled), nullptr, nullptr,
                                           false, "snakehead", type_id("snakehead", "TaskCancelled"), 2,
                                           ancestors<BaseException, Exception>};

// the built-in types without a heap class of their own (type(3), type(None)...)
namespace {
constexpr Descriptor builtin_type(const char* name)
{
    return Descriptor{name, nullptr, 0, nullptr, nullptr, false, "builtins", type_id("builtins", name)};
}
}  // namespace
const Descriptor none_type = builtin_type("NoneType");
const Descriptor int_type = builtin_type("int");
const Descriptor float_type = builtin_type("float");
const Descriptor bool_type = builtin_type("bool");
const Descriptor list_type = builtin_type("list");
const Descriptor dict_type = builtin_type("dict");
const Descriptor set_type = builtin_type("set");
const Descriptor tuple_type = builtin_type("tuple");

void detail::descriptor_without_display(const Descriptor* d)
{
    std::fprintf(stderr, "fatal: the descriptor of %s names a base but has no display (write it with snakehead::describe<T, Ancestors...>)\n",
                 d->name);
    std::abort();
}

constinit Context context;

namespace {

// Fault messages made at the fault, of any length (CPython's KeyError shows the whole key):
// the fault's, the one it replaced in a cleanup (its context), one being staged by
// fault_built, and one a host function reported. Globals, so no longjmp skips them.
std::string fault_text;
std::string context_text;
std::string staged_text;
std::string host_text;

}  // namespace

namespace {

// The heap's own records: every page, and every large object by its address.
struct Large {
    std::size_t size;
    std::size_t offset;   // of its Object part
    bool mark;
};
std::vector<PageHeader*>& pages()
{
    static std::vector<PageHeader*> all;
    return all;
}
std::unordered_set<std::uintptr_t>& page_set()
{
    static std::unordered_set<std::uintptr_t> all;
    return all;
}
std::map<std::uintptr_t, Large>& larges()
{
    static std::map<std::uintptr_t, Large> all;
    return all;
}
std::vector<Object*>& grey()
{
    static std::vector<Object*> stack;
    return stack;
}
HeapStats stats;
std::vector<Object*>& rescans()
{
    static std::vector<Object*> all;
    return all;
}
bool test_mode = false;
std::vector<Object*>& finalizables()
{
    static std::vector<Object*> all;
    return all;
}
std::uint64_t allocated_at_cycle = 0;   // allocated_bytes when the last mark ended
std::uint64_t allocated_at_step = 0;
// the lazy sweep: its number (a page it passed records it), and the pages still to sweep
std::uint64_t sweep_number = 0;
std::size_t sweep_next = 0;
std::size_t sweep_end = 0;
std::uint64_t sweep_objects = 0;
std::uint64_t sweep_bytes = 0;

void* aligned_page()
{
#if defined(_WIN32)
    return _aligned_malloc(heap_page, heap_page);
#else
    return std::aligned_alloc(heap_page, heap_page);
#endif
}

}  // namespace

void* allocate_slow(std::size_t bytes)
{
    if (bytes > heap_small) {
        void* p = std::calloc(1, bytes);   // zeroed, as every cell (specification 5.2 A1)
        if (p == nullptr)
            fault(FaultKind::MemoryError, "out of memory");
        larges()[reinterpret_cast<std::uintptr_t>(p)] = Large{bytes, 0, false};
        return p;
    }
    // the class's page is full and nothing is free: a new page
    const std::size_t k = (bytes - 1) / heap_step;
    const std::size_t cell = (k + 1) * heap_step;
    auto* pg = static_cast<PageHeader*>(aligned_page());
    if (pg == nullptr)
        fault(FaultKind::MemoryError, "out of memory");
    std::memset(static_cast<void*>(pg), 0, heap_page_header);
    pg->cell = static_cast<std::uint32_t>(cell);
    pg->cells = static_cast<std::uint32_t>((heap_page - heap_page_header) / cell);
    pg->swept = sweep_number;   // made after the mark: nothing in it to sweep
    pages().push_back(pg);
    page_set().insert(reinterpret_cast<std::uintptr_t>(pg));
    HeapClass& h = ctx().heap[k];
    h.cursor = reinterpret_cast<char*>(pg) + heap_page_header;
    h.limit = h.cursor + pg->cells * cell;
    Context& c = ctx();   // allocate counts it again
    c.allocations -= 1;
    c.allocated_bytes -= bytes;
    return allocate(bytes);
}

void object_layout_fatal()
{
    std::fputs("fatal: an object's Object part is not where make() wrote its type\n", stderr);
    std::abort();
}

void note_shifted(void* p, std::size_t offset)
{
    if (offset != sizeof(void*)) {
        std::fputs("fatal: an object's Object part is not where the collector expects it\n", stderr);
        std::abort();
    }
    const auto a = reinterpret_cast<std::uintptr_t>(p);
    auto large = larges().find(a);
    if (large != larges().end()) {
        large->second.offset = offset;
        return;
    }
    PageHeader* pg = page_of(p);
    const std::size_t i = (a - reinterpret_cast<std::uintptr_t>(pg) - heap_page_header) / pg->cell;
    pg->shifted[i >> 6] |= std::uint64_t{1} << (i & 63);
}

const Descriptor detail::Buffer::descriptor{"buffer", nullptr, sizeof(detail::Buffer)};

void* detail::new_buffer(std::size_t bytes)
{
    void* p = allocate(buffer_header + bytes);   // zeroed
    Object* b = detail::typed_cell<Buffer>(p);
    if (ctx().marking)
        born_grey(b);
    detail::construct_typed<Buffer>(p);
    return p;
}

void taken_while_sweeping(PageHeader* pg, std::size_t i)
{
    if (pg->swept != sweep_number)
        pg->mark[i >> 6] |= std::uint64_t{1} << (i & 63);
}

void born_grey(Object* o)
{
    Tracer t;
    t.mark(o);
}

void note_rescan(Object* o)
{
    rescans().push_back(o);
}

void note_finalizable(Object* o)
{
    finalizables().push_back(o);
}

void finalizer_misuse(const char* what)
{
    std::fflush(stdout);
    std::fprintf(stderr, "fatal: a finalizer %s: it may only free what its object owns outside the heap\n", what);
    std::abort();
}

void Tracer::mark(const Object* o)
{
    if (o == nullptr)
        return;
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(heap_page - 1);
    if (page_set().count(base) != 0) {
        auto* pg = reinterpret_cast<PageHeader*>(base);
        if (a < base + heap_page_header)
            return;
        const std::size_t i = (a - base - heap_page_header) / pg->cell;
        const std::uint64_t bit = std::uint64_t{1} << (i & 63);
        if (i >= pg->cells || (pg->alloc[i >> 6] & bit) == 0 || (pg->mark[i >> 6] & bit) != 0)
            return;
        pg->mark[i >> 6] |= bit;
        grey().push_back(const_cast<Object*>(o));
        return;
    }
    auto& all = larges();
    auto it = all.upper_bound(a);
    if (it == all.begin())
        return;   // not on the script heap (the host's own memory)
    --it;
    if (a >= it->first + it->second.size || it->second.mark)
        return;
    it->second.mark = true;
    grey().push_back(const_cast<Object*>(o));
}

namespace {

RootNode& root_list()
{
    static RootNode head{&head, &head, nullptr};
    return head;
}
std::vector<std::pair<void (*)(Tracer&, void*), void*>>& root_tracers()
{
    static std::vector<std::pair<void (*)(Tracer&, void*), void*>> all;
    return all;
}

// One page: its unreached cells into its class's free list, its marks cleared.
void sweep_page(PageHeader* pg)
{
    Context& c = ctx();
    char* cells = reinterpret_cast<char*>(pg) + heap_page_header;
    HeapClass& h = c.heap[pg->cell / heap_step - 1];
    for (std::size_t w = 0; w < heap_bitmap_words; w++) {
        std::uint64_t dead = pg->alloc[w] & ~pg->mark[w];
        while (dead != 0) {
            const int b = std::countr_zero(dead);
            const std::uint64_t bit = std::uint64_t{1} << b;
            dead &= ~bit;
            char* cell = cells + (w * 64 + static_cast<std::size_t>(b)) * pg->cell;
            pg->alloc[w] &= ~bit;
            pg->shifted[w] &= ~bit;
            *reinterpret_cast<void**>(cell) = h.free;
            h.free = cell;
        }
        pg->mark[w] = 0;
        const auto live = static_cast<std::uint64_t>(std::popcount(pg->alloc[w]));
        sweep_objects += live;
        sweep_bytes += live * pg->cell;
    }
    pg->swept = sweep_number;
}

// After a mark: the large objects now, the pages over the next steps.
void start_sweep()
{
    sweep_number += 1;
    sweep_next = 0;
    sweep_end = pages().size();
    sweep_objects = 0;
    sweep_bytes = 0;
    auto& all = larges();
    for (auto it = all.begin(); it != all.end();) {
        if (it->second.mark) {
            it->second.mark = false;
            sweep_objects += 1;
            sweep_bytes += it->second.size;
            ++it;
            continue;
        }
        std::free(reinterpret_cast<void*>(it->first));
        it = all.erase(it);
    }
    ctx().sweeping = sweep_end > 0;
    if (sweep_end == 0) {
        stats.live_objects = sweep_objects;
        stats.live_bytes = sweep_bytes;
    }
}

// Up to `budget` pages (-1: all that are left).
void sweep_some(std::int64_t budget)
{
    while (sweep_next < sweep_end && budget != 0) {
        sweep_page(pages()[sweep_next++]);
        if (budget > 0)
            budget -= 1;
    }
    if (sweep_next == sweep_end && ctx().sweeping) {
        ctx().sweeping = false;
        stats.live_objects = sweep_objects;
        stats.live_bytes = sweep_bytes;
        stats.pages = pages().size();
    }
}

}  // namespace

void link_root(RootNode* n)
{
#if defined(SNAKEHEAD_DEBUG)
    if (ctx().in_finalizer)
        finalizer_misuse("makes a Handle");
#endif
    RootNode& head = root_list();
    n->next = head.next;
    n->prev = &head;
    head.next->prev = n;
    head.next = n;
}

void unlink_root(RootNode* n)
{
    n->prev->next = n->next;
    n->next->prev = n->prev;
}

void add_root_tracer(void (*fn)(Tracer&, void*), void* data)
{
    root_tracers().push_back({fn, data});
}

namespace {

void mark_roots(Tracer& t)
{
    for (RootNode* n = root_list().next; n != &root_list(); n = n->next)
        n->trace_root(n, t);
    for (auto& [fn, data] : root_tracers())
        fn(t, data);
    t.mark(ctx().raised);
}

// Trace grey objects: at most `budget` of them (-1: all).
void drain(Tracer& t, std::int64_t budget)
{
    while (!grey().empty() && budget != 0) {
        Object* o = grey().back();
        grey().pop_back();
        if (o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
        if (budget > 0)
            budget -= 1;
    }
}

bool is_marked(const Object* o)
{
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(heap_page - 1);
    if (page_set().count(base) != 0) {
        auto* pg = reinterpret_cast<PageHeader*>(base);
        const std::size_t i = (a - base - heap_page_header) / pg->cell;
        return (pg->mark[i >> 6] & (std::uint64_t{1} << (i & 63))) != 0;
    }
    auto& all = larges();
    auto it = all.upper_bound(a);
    if (it == all.begin())
        return true;   // not on the heap
    --it;
    return it->second.mark;
}

void start_mark()
{
    Context& c = ctx();
    grey().clear();
    c.marking = true;
    Tracer t;
    mark_roots(t);
}

// Test mode: every object a stop-the-world mark reaches must be marked already.
void verify_mark()
{
    std::vector<std::uint64_t> saved;
    for (PageHeader* pg : pages())
        saved.insert(saved.end(), pg->mark, pg->mark + heap_bitmap_words);
    std::vector<bool> saved_large;
    for (auto& [a, l] : larges())
        saved_large.push_back(l.mark);
    for (PageHeader* pg : pages())
        std::memset(pg->mark, 0, sizeof pg->mark);
    for (auto& [a, l] : larges())
        l.mark = false;
    Tracer t;
    mark_roots(t);   // from the roots only: what the incremental mark kept beyond is floating garbage
    drain(t, -1);
    std::size_t k = 0;
    bool missed = false;
    for (PageHeader* pg : pages())
        for (std::size_t w = 0; w < heap_bitmap_words; w++, k++) {
            if ((pg->mark[w] & ~saved[k]) != 0)
                missed = true;
            pg->mark[w] |= saved[k];
        }
    std::size_t j = 0;
    for (auto& [a, l] : larges()) {
        if (l.mark && !saved_large[j])
            missed = true;
        l.mark = l.mark || saved_large[j];
        j++;
    }
    if (missed) {
        std::fputs("fatal: the incremental mark missed an object a stop-the-world mark reaches\n", stderr);
        std::abort();
    }
}

void finish_mark()
{
    Context& c = ctx();
    Tracer t;
    drain(t, -1);
    // what changed without a barrier: the roots, and the generators still alive
    mark_roots(t);
    for (Object* o : rescans())
        if (is_marked(o) && o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
    drain(t, -1);
    if (test_mode)
        verify_mark();
    auto& rs = rescans();
    rs.erase(std::remove_if(rs.begin(), rs.end(), [](Object* o) { return !is_marked(o); }), rs.end());
    c.marking = false;
    // finalizers, once, at depth 0, before the sweep frees the memory:
    // only the registry is scanned, so the sweep itself never visits a dead object's type
    auto& fs = finalizables();
    std::size_t kept = 0;
    c.in_finalizer = true;
    for (Object* o : fs) {
        if (is_marked(o))
            fs[kept++] = o;
        else
            o->type->finalize(o);
    }
    c.in_finalizer = false;
    fs.resize(kept);
    start_sweep();
    stats.collections += 1;
    allocated_at_cycle = c.allocated_bytes;
}

}  // namespace

bool collect_step()
{
    Context& c = ctx();
    if (c.script_depth != 0)
        return false;
    const std::uint64_t since_step = c.allocated_bytes - allocated_at_step;
    allocated_at_step = c.allocated_bytes;
    if (c.sweeping) {
        // a few pages: about one per 4 KiB allocated since the last step, at least 16
        sweep_some(test_mode ? 1 : static_cast<std::int64_t>(since_step / 4096 > 16 ? since_step / 4096 : 16));
        return true;
    }
    if (!c.marking) {
        // a mark once as much was allocated as is live (at least 1 MiB)
        const std::uint64_t threshold = stats.live_bytes > (1u << 20) ? stats.live_bytes : (1u << 20);
        if (!test_mode && c.allocated_bytes - allocated_at_cycle < threshold)
            return true;
        start_mark();
    }
    Tracer t;
    // paced by allocation: about one object traced per 16 bytes allocated, at least 256
    const std::int64_t budget = test_mode ? 1 : static_cast<std::int64_t>(since_step / 16 > 256 ? since_step / 16 : 256);
    drain(t, budget);
    if (grey().empty())
        finish_mark();
    return true;
}

bool collect()
{
    Context& c = ctx();
    if (c.script_depth != 0)
        return false;
    sweep_some(-1);   // a sweep under way first
    if (!c.marking)
        start_mark();
    finish_mark();
    sweep_some(-1);
    return true;
}

void gc_test_mode(bool on)
{
    test_mode = on;
}

HeapStats heap_stats()
{
    return stats;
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
        wasm_file = function;
        const auto off = text.find(":0x", wasm);
        if (off != std::string::npos)
            wasm_offset = text.substr(off + 1, text.find(')', off) - off - 1);
        return;
    }
}
#endif

// The generated C++ line of the fault being unwound, from debug information:
// false without it.
bool cpp_line(void* address, std::string& file, unsigned long& line_number)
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
            file = line.FileName;
            line_number = line.LineNumber;
            return true;
        }
    }
    IMAGEHLP_LINE64 line{};
    line.SizeOfStruct = sizeof line;
    DWORD displacement = 0;
    if (SymGetLineFromAddr64(process, pc, &displacement, &line)) {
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
        found = line_number != 0;
    }
    pclose(pipe);
    return found;
#else
    (void)file, (void)line_number;
#endif
    return false;
}

// -- the source map (tools/sourcemap.py writes it; the compiler will) -----------------

struct MapRecord {
    unsigned long cpp_line;
    unsigned long py_line;
    std::string text;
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
    path += ".snkmap";
    std::FILE* f = nullptr;
#if defined(_MSC_VER)
    if (fopen_s(&f, path.c_str(), "rb") != 0)
        f = nullptr;
#else
    f = std::fopen(path.c_str(), "rb");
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

}  // namespace

// The traceback's frame for a return address in the generated code: the Python line (and
// the C++ one) where debug information and the source map have them.
std::string location_lines(void* address)
{
    char out[1024];
    std::string file;
    unsigned long line = 0;
    if (!cpp_line(address, file, line)) {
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
// type alone).
std::string one_report(FaultKind kind, const char* message, void* address, const std::string& wfile,
                       const std::string& woffset)
{
    std::string text = "Traceback (most recent call last):\n";
    if (!wfile.empty())
        text += "  in " + wfile + " (wasm offset " + woffset + ")\n";
    else
        text += location_lines(address);
    if (kind == FaultKind::Uncaught)
        text += message;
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
    c.fault.message = e->type->name;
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
    c.constructing = nullptr;   // a constructor the fault left (make restores it only on return)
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
    c.script_depth = r->script_depth;
    c.raised = nullptr;   // a fault replaces a pending user exception (specification 4.3)
    std::longjmp(r->jump, 1);
}

// copy: the message is in a buffer of its caller's, copied into the fault's own.
[[noreturn]] void fault_at(FaultKind kind, const char* message, void* address, bool copy = false)
{
    Context& c = ctx();
#if defined(SNAKEHEAD_DEBUG)
    if (c.in_finalizer)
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

namespace detail {

// a / b correctly rounded to double (round half to even), for when |a| or |b|
// exceeds 2^53: long division on the magnitudes until the quotient has 55
// significant bits, then one rounding with the remainder as the sticky bit.
// The quotient lies within [2^-63, 2^63], so it never overflows or goes subnormal.
double truediv_rounded(std::int64_t a, std::int64_t b)
{
    const bool negative = (a < 0) != (b < 0);
    if (a == 0)
        return negative ? -0.0 : 0.0;
    const auto magnitude = [](std::int64_t v) {
        return v < 0 ? std::uint64_t(0) - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
    };
    const auto bits = [](std::uint64_t v) {
        int count = 0;
        for (; v != 0; v >>= 1)
            ++count;
        return count;
    };
    const std::uint64_t n = magnitude(a), d = magnitude(b);
    std::uint64_t q = n / d, r = n % d;   // r < d <= 2^63, so 2r fits
    int exponent = 0;
    while (bits(q) < 55) {
        r <<= 1;
        q <<= 1;
        if (r >= d) {
            r -= d;
            q |= 1;
        }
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
                 generator, where.c_str(), e != nullptr ? e->type->name : "RuntimeError: generator ignored GeneratorExit");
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
        std::fprintf(stderr, "Traceback (most recent call last):\n%s%s\n", where.c_str(), e->type->name);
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
    for (int k = 0; k <= static_cast<int>(snakehead::FaultKind::AttributeError); k++)
        if (std::strcmp(snakehead::kind_name(static_cast<snakehead::FaultKind>(k)), kind) == 0)
            c.host_fault_kind = static_cast<snakehead::FaultKind>(k);
    snakehead::host_text.assign(text, size);
    c.host_fault = true;
}
