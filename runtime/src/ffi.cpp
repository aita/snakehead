// SPDX-License-Identifier: MIT
// Snakehead runtime, snakehead.ffi (ffi.hpp; tier 1): the loader, the one
// translation unit that sees <windows.h> or <dlfcn.h>, so that generated code never does; and
// cdata's memory, texts and errors.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <string>
#include <unordered_set>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#elif !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
#include <dlfcn.h>
#include <unistd.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core/message.hpp"
#include "snakehead/ffi.hpp"
#include "snakehead/os.hpp"
#endif

// host.h's C API (defined in core.cpp): a fault the caller raises when the wrapper returns
extern "C" void snakehead_host_fault(const char* kind, const char* text, std::size_t size);

namespace snakehead {
std::string any_repr_text(const Any& a);   // errors.cpp

const GcType FfiError::gc_type = heap_type<FfiError>();
const Descriptor FfiError::descriptor = describe<FfiError, BaseException, Exception>("ffi.error", "ffi", 0);
}  // namespace snakehead

#include "message.hpp"

namespace snakehead::ffi {

namespace {

// A library the program was built against and cannot find is the host's side of the contract
// (SPEC 4.4): host_contract (status 1 stand-alone). fatal() may jump to a host entry, past the
// frames under it, so no std::string may be alive there: open() keeps the path and the reason in
// fixed buffers of its own (try_open's strings have ended).
[[noreturn]] void cannot_load(const char* path, const char* key, const char* why)
{
    char text[4096 + 512];
    snakehead::detail::message(text, "snakehead.ffi: the library '", key, "' (", path, ") could not be loaded: ", why);
    fatal(Fatal::host_contract, text);
}

// Where try_open writes the path it tried and why it failed.
struct LoadError {
    char path[4096];
    char why[256];
};
void keep_error(LoadError& e, const std::string& path, const char* why)
{
    snakehead::detail::message(e.path, path);
    snakehead::detail::message(e.why, why);
}

// The directory of the executable, with a separator at its end ("" when it is not known).
std::string executable_dir();

std::string full_path(const char* name, bool beside)
{
    return beside ? executable_dir() + name : std::string(name);
}

}  // namespace

#if defined(_WIN32)

namespace {

std::string executable_dir()
{
    std::wstring w(32768, L'\0');
    DWORD n = GetModuleFileNameW(nullptr, w.data(), static_cast<DWORD>(w.size()));
    if (n == 0 || n >= w.size())
        return "";
    w.resize(n);
    std::size_t slash = w.find_last_of(L"\\/");
    w.resize(slash == std::wstring::npos ? 0 : slash + 1);
    int k = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    std::string out(k > 0 ? static_cast<std::size_t>(k) : 0u, '\0');
    if (k > 0)
        WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), out.data(), k, nullptr, nullptr);
    return out;
}

}  // namespace

namespace {

void* try_open(const char* name, bool beside, LoadError& error)
{
    const std::string full = full_path(name, beside);
    const char* path = full.c_str();
    // UTF-8 to UTF-16, and backslashes: LoadLibraryEx wants them in a path
    std::string p = path;
    for (char& c : p)
        if (c == '/')
            c = '\\';
    int n = MultiByteToWideChar(CP_UTF8, 0, p.c_str(), -1, nullptr, 0);
    std::wstring w(n > 0 ? static_cast<std::size_t>(n) : 1u, L'\0');
    if (n > 0)
        MultiByteToWideChar(CP_UTF8, 0, p.c_str(), -1, w.data(), n);
    // the safe search, never the current directory or PATH (DLL planting): the executable's
    // directory, System32 and the directories added with AddDllDirectory; for a path, also its
    // directory, for the library's own dependencies, as CPython's ctypes does
    bool is_path = std::strchr(p.c_str(), '\\') != nullptr;
    HMODULE h = LoadLibraryExW(w.c_str(), nullptr,
                               is_path ? (LOAD_LIBRARY_SEARCH_DEFAULT_DIRS | LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR) : LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    if (h == nullptr)
        keep_error(error, full, ("Windows error " + std::to_string(GetLastError())).c_str());
    return reinterpret_cast<void*>(h);
}

}  // namespace

void* open(const char* name, const char* key, bool beside)
{
    LoadError error;
    void* h = try_open(name, beside, error);
    if (h == nullptr)
        cannot_load(error.path, key, error.why);
    return h;
}

void* symbol(void* library, const char* name)
{
    return reinterpret_cast<void*>(GetProcAddress(reinterpret_cast<HMODULE>(library), name));
}

#elif defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)   // (linked statically, as a microcontroller program is)

namespace {

std::string executable_dir()
{
    return "";
}

}  // namespace

// Not called: a WebAssembly build links every function statically (Ffi.looked_up is false there).
void* open(const char* name, const char* key, bool)
{
    cannot_load(name, key, "no run-time loading in a WebAssembly build");
}

void* symbol(void*, const char*)
{
    return nullptr;
}

#else

namespace {

std::string executable_dir()
{
    std::string exe;
#if defined(__linux__)
    char buf[4096];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof buf - 1);
    if (n > 0)
        exe.assign(buf, static_cast<std::size_t>(n));
#else
    // the runtime is linked into the executable: the object holding this function is it
    Dl_info info;
    if (dladdr(reinterpret_cast<void*>(&executable_dir), &info) != 0 && info.dli_fname != nullptr)
        exe = info.dli_fname;
#endif
    std::size_t slash = exe.find_last_of('/');
    return slash == std::string::npos ? std::string() : exe.substr(0, slash + 1);
}

}  // namespace

namespace {

void* try_open(const char* name, bool beside, LoadError& error)
{
    const std::string full = full_path(name, beside);
    void* h = ::dlopen(full.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (h == nullptr) {
        const char* why = dlerror();
        keep_error(error, full, why != nullptr ? why : "dlopen failed");
    }
    return h;
}

}  // namespace

void* open(const char* name, const char* key, bool beside)
{
    LoadError error;
    void* h = try_open(name, beside, error);
    if (h == nullptr)
        cannot_load(error.path, key, error.why);
    return h;
}

void* symbol(void* library, const char* name)
{
    return dlsym(library, name);
}

#endif

void missing(const char* mod, const char* name)
{
    std::string text = std::string("cffi library '") + mod + "' has no function '" + name + "': its libraries do not define it";
    snakehead_host_fault("AttributeError", text.data(), text.size());
}

void overflow(std::int64_t v, int bits, bool is_unsigned, const char* name)
{
    const std::string type = name != nullptr ? name : std::to_string(bits) + (is_unsigned ? "-bit unsigned int" : "-bit int");
    const std::string text = "integer " + std::to_string(v) + " does not fit '" + type + "'";
    snakehead_host_fault("OverflowError", text.data(), text.size());
}

void negative_unsigned()
{
    static const char text[] = "can't convert negative number to unsigned";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

void too_big()
{
    static const char text[] = "int too big to convert";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

void result_overflow()
{
    static const char text[] = "a C result past 2**63 - 1 does not fit in an int (ints past 64 bits:)";
    snakehead_host_fault("OverflowError", text, sizeof text - 1);
}

// -- cdata ---------------------------------------------------------------------------------

const GcType CMemory::gc_type = heap_type<CMemory, &CMemory::finalize>();
const Descriptor CMemory::descriptor = snakehead::detail::runtime_descriptor<CMemory>("_cffi_backend.CMemory");
const GcType CGuard::gc_type = heap_type<CGuard, &CGuard::finalize>();
const Descriptor CGuard::descriptor = snakehead::detail::runtime_descriptor<CGuard>("_cffi_backend.CGuard");
const GcType Lent::gc_type = heap_type<Lent, &Lent::finalize>();
const Descriptor Lent::descriptor = snakehead::detail::runtime_descriptor<Lent>("_cffi_backend.Lent");
const GcType Handle::gc_type = heap_type<Handle, &Handle::finalize>();
const Descriptor Handle::descriptor = snakehead::detail::runtime_descriptor<Handle>("_cffi_backend.Handle");
const GcType CData::gc_type = heap_type<CData>();
const Descriptor CData::descriptor = snakehead::detail::runtime_descriptor<CData>("_cffi_backend._CDataBase");
const GcType Buffer::gc_type = heap_type<Buffer>();
const Descriptor Buffer::descriptor = snakehead::detail::runtime_descriptor<Buffer>("_cffi_backend.buffer");

constinit const CType void_type{"void", CKind::void_, 0, nullptr, -1, nullptr};
constinit const CType char_type{"char", CKind::number, 1, nullptr, -1, nullptr};
constinit const CType void_pointer_type{"void *", CKind::pointer, sizeof(void*), &void_type, -1, nullptr};
constinit const CType char_pointer_type{"char *", CKind::pointer, sizeof(void*), &char_type, -1, nullptr};

namespace {

// C's heap does not pace the collector, so ffi.new does (and what a standard
// module's C library takes: native.hpp): once as much was asked for since the
// last collection as was live after it (4 MiB at least), a mark is due. Per thread, as heaps are
// (a job's blocks may be freed by the heap that took them in: `live` is a hint, not an account).
struct OutsideMemory {
    std::int64_t live = 0;
    std::int64_t since = 0;
    std::int64_t limit = std::int64_t{4} << 20;
    std::uint64_t collections = 0;
};
thread_local OutsideMemory outside;

}  // namespace

void detail::outside_taken(std::size_t bytes)
{
    outside.live += static_cast<std::int64_t>(bytes);
    outside.since += static_cast<std::int64_t>(bytes);
    if (outside.since < outside.limit)
        return;
    if (const std::uint64_t n = snakehead::gc::stats().collections; n != outside.collections) {
        outside.collections = n;
        outside.since = static_cast<std::int64_t>(bytes);
        outside.limit = outside.live > (std::int64_t{4} << 20) ? outside.live : std::int64_t{4} << 20;
        if (outside.since < outside.limit)
            return;
    }
    snakehead::gc::request_mark();
}

void detail::outside_freed(std::size_t bytes) noexcept { outside.live -= static_cast<std::int64_t>(bytes); }

void CMemory::finalize(Object* o) noexcept
{
    CMemory* m = static_cast<CMemory*>(o);
    std::free(m->block);
    detail::outside_freed(m->bytes);
}

// -- destructors (ffi.gc) --------------------------------------------------------------------
//
// What the destructor needs is in C's memory, apart from the cdata: a finalizer hands it over
// (snakehead::Cleanup), and the destructor runs after the collection, when the cdata is gone. What the
// pointer was made from is a root as long as the destructor may run: without it, ffi.new's memory
// would be freed by the collection that finds both. (So a cdata that what it was made from
// reaches, a handle's object that holds it, is not collected: its destructor runs at the program's end.)
struct Guarded : Cleanup {
    Destructor destroy;
    // the function's cdata, of a library opened by ffi.dlopen: `callee` keeps it, `function` is read by whichever
    // thread calls the destructor, which a Handle is not
    std::optional<snakehead::Handle<Object*>> callee;
    const CData* function = nullptr;
    void* data = nullptr;
    const CType* type = nullptr;
    std::int64_t size = 0;                              // ffi.gc's size
    std::optional<snakehead::Handle<Object*>> owner;    // (none: C's own memory)
    std::atomic<bool> taken{false};                     // the destructor ran, or was taken away
    Guarded* newer = nullptr;                           // the program's, for its end
    Guarded* older = nullptr;
};

namespace {

struct AllGuarded {
    snakehead::os::mutex lock;
    Guarded* newest = nullptr;
};
AllGuarded& all_guarded()
{
    static AllGuarded* const all = new AllGuarded;   // (never destroyed, as handles() below)
    return *all;
}

// Whoever calls the destructor, or drops it, takes it first: true for one of them, once.
bool take(Guarded* g)
{
    if (g->taken.exchange(true, std::memory_order_acq_rel))
        return false;
    if (g->destroy.runs != Destructor::Runs::system) {
        AllGuarded& all = all_guarded();
        const std::lock_guard<snakehead::os::mutex> hold(all.lock);
        (g->newer != nullptr ? g->newer->older : all.newest) = g->older;
        if (g->older != nullptr)
            g->older->newer = g->newer;
    }
    outside.live -= g->size;
    return true;
}

// The call itself. An error of the wrapper's (a function no library has) is reported, as cffi does.
void destroy(Guarded* g)
{
    Context& c = ctx();
    ++c.host_calls;
    CData function;   // (on the stack, as the pointer's own: the wrapper may keep what it is given in a frame)
#if defined(SNAKEHEAD_GC_MINI)
    if (g->callee)   // (it may have moved)
        g->function = static_cast<const CData*>(g->callee->get());
#endif
    if (g->function != nullptr) {
        function.type = g->function->type;
        function.data = g->function->data;
        function.owner = g->function->owner;
    }
    g->destroy.call(g->destroy.function, g->data, &function);
    --c.host_calls;
    if (c.host_fault) [[unlikely]] {
        char text[64];
        snakehead::detail::message(text, "0x", snakehead::detail::Hex{reinterpret_cast<std::uintptr_t>(g->data)});
        const std::string heading = std::string("Exception ignored from callback for ffi.gc <cdata '") + g->type->name + "' " + text + ">:\n";
        snakehead::detail::report_unraisable(heading.c_str(), snakehead::detail::take_host_exception());
    }
    g->owner.reset();
    g->callee.reset();
}

void run_guarded(Cleanup* c)
{
    Guarded* g = static_cast<Guarded*>(c);
    if (take(g))
        destroy(g);
    delete g;
}

// The program's end: the destructors of the cdata still reached, the last made first, so that what was
// made with the help of another object goes before it. (The memory of each stays the cdata's.) Bounded: a
// destructor's callback may make another.
void destroy_the_rest()
{
    AllGuarded& all = all_guarded();
    std::size_t budget = 0;
    {
        const std::lock_guard<snakehead::os::mutex> hold(all.lock);
        for (const Guarded* g = all.newest; g != nullptr; g = g->older)
            budget += 2;
    }
    for (; budget > 0 && stopped() == Fatal::none; --budget) {
        Guarded* g;
        {
            const std::lock_guard<snakehead::os::mutex> hold(all.lock);
            g = all.newest;
        }
        if (g == nullptr)
            break;
        auto work = [g] {
            if (take(g))
                destroy(g);
        };
        (void)enter(work);
    }
}

}  // namespace

void CGuard::finalize(Object* o) noexcept
{
    Guarded* g = static_cast<CGuard*>(o)->record;
    if (g == nullptr)
        return;
    if (g->taken.load(std::memory_order_acquire))
        delete g;
    else
        snakehead::detail::defer_cleanup(g);
}

const Object* made_from(const Object* owner)
{
    while (owner != nullptr && owner->type == &CGuard::gc_type)
        owner = static_cast<const CGuard*>(owner)->owner;
    return owner;
}

CData* Destructor::operator()(const CData* c, Int size) const { return (*this)(c, nullptr, size); }

CData* Destructor::operator()(const CData* c, const CData* callee, Int size) const
{
    CGuard* g = make<CGuard>();
    g->owner = snakehead::stored_new(g, c->owner);
    CData* d = make_cdata(*c->type, c->data, c->length, g);
    d->guard = true;
    Guarded* r = new (std::nothrow) Guarded;
    if (r == nullptr) [[unlikely]]
        gc_failed(snakehead::gc::Status::out_of_memory);   // (as for the cdata itself)
    r->run = &run_guarded;
    r->calls_script = runs == Runs::program;
    r->destroy = *this;
    r->data = c->data;
    r->type = c->type;
    if (c->owner != nullptr)
        r->owner.emplace(c->owner);
    if (callee != nullptr) {
        r->callee.emplace(const_cast<CData*>(callee));
        r->function = callee;
    }
    snakehead::detail::note_cleanup();
    if (runs != Runs::system) {
        AllGuarded& all = all_guarded();
        const std::lock_guard<snakehead::os::mutex> hold(all.lock);
        snakehead::detail::end_cleanups = &destroy_the_rest;
        r->older = all.newest;
        if (all.newest != nullptr)
            all.newest->newer = r;
        all.newest = r;
    }
    if (size.is_small() && size.value() > 0) {
        r->size = size.value();
        detail::outside_taken(static_cast<std::size_t>(r->size));
    }
    g->record = r;
    return d;
}

void no_destructor(CData* c)
{
    if (!c->guard)
        return raise_kind(FaultKind::TypeError, "Can remove destructor only on a object previously returned by ffi.gc()");
    Guarded* g = static_cast<CGuard*>(c->owner)->record;
    if (g != nullptr && take(g)) {
        g->owner.reset();
        g->callee.reset();
    }
}

void Lent::finalize(Object* o) noexcept
{
    Lent* l = static_cast<Lent*>(o);
    if (l->array != nullptr)
        snakehead::detail::count_lent(l->array, -1);
}

namespace {
// The handles alive, by address: a `void *` that C gives back is told from any other. A program's threads
// and its jobs' workers share it. The addresses are kept complemented: the mini collector scans C's
// memory for what looks like a reference, which none of these is.
struct Handles {
    snakehead::os::mutex lock;
    std::unordered_set<std::uintptr_t> alive;
    static std::uintptr_t key(const void* handle) { return ~reinterpret_cast<std::uintptr_t>(handle); }
};
Handles& handles()
{
    static Handles* const h = new Handles;   // (never destroyed: a heap may be swept after the statics' end)
    return *h;
}
}  // namespace

void Handle::finalize(Object* o) noexcept
{
    Handles& all = handles();
    const std::lock_guard<snakehead::os::mutex> hold(all.lock);
    all.alive.erase(Handles::key(o));
}

CData* new_handle(const Any& x)
{
    Handle* h = make<Handle>();
    // (as a module variable's: another thread may be given the address, through C)
    h->value = snakehead::stored_global(x);
    {
        Handles& all = handles();
        const std::lock_guard<snakehead::os::mutex> hold(all.lock);
        all.alive.insert(Handles::key(h));
    }
    return make_cdata(void_pointer_type, h, -1, h);
}

Any from_handle(const CData* c)
{
    if (c->data == nullptr)
        return raise_kind(FaultKind::RuntimeError, "cannot use from_handle() on NULL pointer"), Any();
    Handles& all = handles();
    const std::lock_guard<snakehead::os::mutex> hold(all.lock);
    if (!all.alive.contains(Handles::key(c->data)))
        return raise_kind(FaultKind::RuntimeError, "ffi.from_handle(): the address is no handle's: the cdata that ffi.new_handle() gave has to be kept while C has it"), Any();
    return reinterpret_cast<const Handle*>(c->data)->value;
}

CData* make_cdata(const CType& type, void* data, std::int64_t length, Object* owner)
{
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    snakehead::gc::keep_still(data);   // (a buffer's own bytes, ffi.from_buffer's)
#endif
    CData* c = make<CData>();
    c->type = &type;
    c->data = static_cast<unsigned char*>(data);
    c->length = length;
    c->owner = snakehead::stored_new(c, owner);
    if (owner != nullptr) {
        const Object* const from = made_from(owner);
        c->lent = from != nullptr && from->type == &Lent::gc_type;
    }
    return c;
}

std::uint64_t truncated_bits(double v)
{
    if (std::isnan(v))
        return raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer"), 0;
    if (std::isinf(v))
        return raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer"), 0;
    const double r = std::fmod(std::trunc(v), 18446744073709551616.0);   // exact
    return r < 0 ? 0 - static_cast<std::uint64_t>(-r) : static_cast<std::uint64_t>(r);
}

CData* make_number(const CType& type, std::uint64_t bits)
{
    CData* c = make<CData>();
    c->type = &type;
    c->number = bits;
    return c;
}

namespace {

// A zeroed block of C's heap and the object that owns it, made first: when the block is there,
// nothing between can fail and leave it unowned. One byte more than asked for: a NUL after a
// `char *`'s one char, as cffi gives it.
CMemory* new_memory(std::size_t bytes)
{
    CMemory* memory = make<CMemory>();
    memory->block = std::calloc(bytes + 1, 1);
    if (memory->block == nullptr)
        return raise_kind(FaultKind::MemoryError, ""), nullptr;
    memory->bytes = bytes;
    detail::outside_taken(bytes);
    return memory;
}

}  // namespace

CData* read_cdata(const CType& type, unsigned char* p, Object* owner)
{
    if (type.kind != CKind::pointer)   // an array or a struct where it is: part of the owner's memory
        return make_cdata(type, p, type.kind == CKind::array ? type.length : -1, owner);
    void* v;
    std::memcpy(&v, p, sizeof v);
    return make_cdata(type, v, -1, nullptr);
}

CData* new_record(const CType& type)
{
    CMemory* memory = new_memory(type.size());
    if (memory == nullptr)
        return nullptr;
    CData* c = make_cdata(type, memory->block, -1, memory);
    c->owns = true;
    return c;
}

CData* copied_record(const CType& type, const void* from)
{
    CData* c = new_record(type);
    if (c != nullptr)
        std::memcpy(c->data, from, type.size());
    return c;
}

void callback_failed(const char* name, bool converting, BaseException* e)
{
    std::string heading = std::string("Exception ignored from cffi callback <function ") + name + ">";
    heading += converting ? ", trying to convert the result back to C:\n" : ":\n";
    snakehead::detail::report_unraisable(heading.c_str(), e);
}

CData* new_cdata(const CType& type, Int length)
{
    const std::size_t each = type.item->size();
    std::int64_t n = 1;
    if (type.kind == CKind::array) {
#if SNAKEHEAD_BIGINT
        if (!length.is_small() && !bigint::to_i64(length.word(), n))
            return raise_kind(FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer"), nullptr;
        if (length.is_small())
#endif
            n = length.value();
        if (n < 0)
            return raise_kind(FaultKind::ValueError, "negative array length"), nullptr;
        if (each != 0 && static_cast<std::uint64_t>(n) > static_cast<std::uint64_t>(PTRDIFF_MAX) / each)
            return raise_kind(FaultKind::OverflowError, "array size would overflow a Py_ssize_t"), nullptr;
    }
    CMemory* memory = new_memory(static_cast<std::size_t>(n) * each);
    if (memory == nullptr)
        return nullptr;
    CData* c = make_cdata(type, memory->block, type.kind == CKind::array ? n : -1, memory);
    c->owns = true;
    return c;
}

namespace {
// what ffi.from_buffer() itself gave: not a pointer made from it
bool is_lent(const CData* c)
{
    return c->owner != nullptr && c->owner->type == &Lent::gc_type && c->buffer;
}
}  // namespace

CData* lend_bytes(const CType& type, Object* lent, unsigned char* data, std::size_t size)
{
    std::int64_t length = -1;
    if (type.kind == CKind::array) {
        const std::size_t each = type.item->size();
        length = type.length >= 0 ? type.length : each == 0 ? 0 : static_cast<std::int64_t>(size / each);
        if (type.length >= 0 && type.size() > size) {
            snakehead::detail::count_lent(lent, -1);
            const std::string text = "buffer is too small (" + std::to_string(size) + " bytes) for '" + type.name + "' (" + std::to_string(type.size()) + " bytes)";
            return raise_kind(FaultKind::ValueError, text.data(), text.size()), nullptr;
        }
    }
    static unsigned char none[8];   // an empty one's: no byte to point to
    Lent* l = make<Lent>();
    l->array = lent != nullptr ? snakehead::stored(l, lent) : l;   // (an empty bytes is no object: what is there is not released)
    if (size == 0)
        data = none;
    l->data = data;
    CData* c = make_cdata(type, data, length, l);
    c->buffer = true;
    return c;
}

CData* lend_constant(const CType& type, const bytes& b)
{
    if (b.object() != nullptr)
        snakehead::detail::count_lent(b.object(), 1);
    return lend_bytes(type, b.object(), reinterpret_cast<unsigned char*>(const_cast<char*>(b.c_str())), b.view().size());
}

namespace {
// p[lo:hi]: false when an exception is pending
bool span_of(const CData* c, Int lo, Int hi, std::size_t size, Span& out)
{
    std::int64_t a = 0, b = 0;
    if (!snakehead::detail::value_fits(lo, a) || !snakehead::detail::value_fits(hi, b))
        return false;
    if (a > b)
        return raise_kind(FaultKind::IndexError, "slice start > stop"), false;
    if (c->length >= 0) {
        if (a < 0)
            return raise_kind(FaultKind::IndexError, "negative index"), false;
        if (b > c->length) {
            const std::string text = "index too large (expected " + std::to_string(b) + " <= " + std::to_string(c->length) + ")";
            return raise_kind(FaultKind::IndexError, text.data(), text.size()), false;
        }
    }
    if (released(c))
        return detail::raise_released(), false;
    out = {reinterpret_cast<unsigned char*>(reinterpret_cast<std::uintptr_t>(c->data) + static_cast<std::uintptr_t>(a) * size), b - a};
    return true;
}
}  // namespace

Span span_to_write(const CData* c, Int lo, Int hi, std::size_t size)
{
    Span s;
    if (span_of(c, lo, hi, size, s) && s.data == nullptr)
        detail::raise_null(c);
    return s;
}

CData* slice(const CType& type, const CData* c, Int lo, Int hi)
{
    Span s;
    if (!span_of(c, lo, hi, type.item->size(), s))
        return nullptr;
    CData* r = make_cdata(type, s.data, s.length, c->owner);
    r->sliced = true;
    return r;
}

void set_slice_cdata(CData* c, Int lo, Int hi, const CData* v)
{
    const std::size_t size = v->type->item->size();
    const Span s = span_to_write(c, lo, hi, size);
    if (s.data == nullptr)
        return;
    if (released(v))
        return detail::raise_released();
    if (v->length != s.length)
        return detail::raise_slice_count(s.length, v->length);
    if (s.length != 0)
        std::memmove(s.data, v->data, static_cast<std::size_t>(s.length) * size);
}

bool can_unpack(const CData* c, Int n)
{
    if (n.sign() < 0)
        return raise_kind(FaultKind::ValueError, "'length' cannot be negative"), false;
#if SNAKEHEAD_BIGINT
    if (!n.is_small())
        return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C ssize_t"), false;
#endif
    if (c->data == nullptr) {
        const std::string text = std::string("cannot use unpack() on <cdata '") + c->type->name + "' NULL>";
        return raise_kind(FaultKind::RuntimeError, text.data(), text.size()), false;
    }
    if (released(c))
        return detail::raise_released(), false;
    return true;
}

bytes unpack_bytes(const CData* c, Int n)
{
    if (!can_unpack(c, n))
        return bytes();
    return bytes(std::string_view(reinterpret_cast<const char*>(c->data), static_cast<std::size_t>(n.value())));
}

namespace {
// what ffi.release() takes, besides a buffer lent and a cdata of ffi.gc's (ffi.new's memory: freed with
// the last cdata that uses it)
bool may_release(const CData* c)
{
    return c->guard || is_lent(c) || (!c->sliced && (c->owns || (c->type->kind == CKind::array && c->owner != nullptr)));
}
void refuse_release()
{
    raise_kind(FaultKind::ValueError, "only 'cdata' object from ffi.new(), ffi.gc(), ffi.from_buffer() or ffi.new_allocator()() can be used with the 'with' keyword or ffi.release()");
}
}  // namespace

CData* entered(CData* c)
{
    if (!may_release(c))
        return refuse_release(), nullptr;
    return c;
}

void release(CData* c)
{
    if (c->guard) {
        Guarded* g = static_cast<CGuard*>(c->owner)->record;
        if (g != nullptr && take(g)) {
            destroy(g);
            called_back();
        }
    }
    else if (is_lent(c)) {
        Lent* l = static_cast<Lent*>(c->owner);
        {
            const LockedWrite hold(l);
            if (l->array != nullptr) {
                snakehead::detail::count_lent(l->array, -1);
                l->array = nullptr;
            }
        }
        c->data = nullptr;
        if (c->length > 0)
            c->length = 0;
    }
    else if (!may_release(c))
        refuse_release();
}

str CData::repr_() const
{
    if (is_lent(this)) {
        const auto* l = static_cast<const Lent*>(owner);
        return str(std::string("<cdata '") + type->name + "' buffer "
                   + (l->array == nullptr ? "RELEASED>" : (type->kind == CKind::array ? "len " + std::to_string(length) + " " : std::string()) + (l->array == l || l->array->type == &BytesObject::gc_type ? "from 'bytes' object>"
                        : l->array->type == &ByteArrayObject::gc_type                   ? "from 'bytearray' object>"
                                                                                        : "from 'array.array' object>")));
    }
    if (const Object* const from = made_from(owner); from != nullptr && from->type == &Handle::gc_type && type == &void_pointer_type)
        return str(std::string("<cdata 'void *' handle to ") + snakehead::any_repr_text(static_cast<const Handle*>(from)->value) + ">");
    if (sliced)
        return str(std::string("<cdata '") + type->name + "' sliced length " + std::to_string(length) + ">");
    std::string out = std::string("<cdata '") + type->name + (type->kind == CKind::record && !owns ? " &' " : "' ");
    char text[64];
    if (type->kind == CKind::number) {
        const std::string_view n = type->name;
        double d;
        std::memcpy(&d, &number, sizeof d);
        if (n == "float" || n == "double")
            out += to_text(d);
        else if (n == "_Bool")
            out += number != 0 ? "True" : "False";
        else if (n == "char") {
            const char ch = static_cast<char>(number);
            out += to_text(bytes(std::string_view(&ch, 1)));
        }
        else {
            out += type->is_unsigned ? std::to_string(number) : std::to_string(static_cast<std::int64_t>(number));
            // an enum's: the first enumerator of that value
            for (const EnumName* e = type->names; e != nullptr && e->name != nullptr; ++e) {
                int negative = 0;
                const std::int64_t v = e->header != nullptr ? static_cast<std::int64_t>(e->header(&negative)) : e->value;
                if (v == static_cast<std::int64_t>(number)) {
                    out += std::string(": ") + e->name;
                    break;
                }
            }
        }
    }
    else if (owns) {
        snakehead::detail::message(text, "owning ", target_size(), " bytes");
        out += text;
    }
    else if (data == nullptr)
        out += "NULL";
    else {
        snakehead::detail::message(text, "0x", snakehead::detail::Hex{reinterpret_cast<std::uintptr_t>(data)});
        out += text;
    }
    return str(out + ">");
}

str Buffer::repr_() const
{
    char text[80];
    snakehead::detail::message(text, "<_cffi_backend.buffer object at 0x", snakehead::detail::Hex{reinterpret_cast<std::uintptr_t>(this)}, ">");
    return str(std::string_view(text));
}

namespace {

void raise_text(FaultKind kind, const std::string& text)
{
    raise_kind(kind, text.data(), text.size());
}

}  // namespace

namespace detail {

void raise_bad_bool(unsigned value)
{
    raise_text(FaultKind::ValueError, "got a _Bool of value " + std::to_string(value) + ", expected 0 or 1");
}

void raise_slice_count(std::int64_t wanted, std::int64_t given)
{
    raise_text(FaultKind::ValueError, given > wanted ? "got more than " + std::to_string(wanted) + " values to unpack"
                                                     : "need " + std::to_string(wanted) + " values to unpack, got " + std::to_string(given));
}

void raise_slice_bytes(std::int64_t wanted, std::int64_t given)
{
    raise_text(FaultKind::ValueError, "need a string of length " + std::to_string(wanted) + ", got " + std::to_string(given));
}

void raise_released() { raise_text(FaultKind::RuntimeError, "cdata used after ffi.release() of the buffer it is in"); }

void raise_null(const CData* c)
{
    if (c->data != nullptr)
        return raise_released();
    raise_text(FaultKind::RuntimeError, std::string("cannot dereference null pointer from cdata '") + c->type->name + "'");
}

void raise_bad_index(const CData* c, Int i)
{
#if SNAKEHEAD_BIGINT
    std::int64_t w = 0;
    if (!i.is_small() && !bigint::to_i64(i.word(), w))
        return raise_text(FaultKind::IndexError, "cannot fit 'int' into an index-sized integer");
#endif
    const std::int64_t k = i.value();
    const std::string name = std::string("cdata '") + c->type->name + "'";
    if (c->length >= 0)
        return raise_text(FaultKind::IndexError, k < 0 ? std::string("negative index")
                                                       : "index too large for " + name + " (expected " + std::to_string(k) + " < " + std::to_string(c->length) + ")");
    if (c->owns && k != 0)
        return raise_text(FaultKind::IndexError, name + " can only be indexed by 0");
    raise_null(c);
}

void raise_does_not_fit(Int v, bool is_unsigned, const char* name)
{
    if (is_unsigned && v.sign() < 0)
        return raise_text(FaultKind::OverflowError, "can't convert negative number to unsigned");
#if SNAKEHEAD_BIGINT
    std::int64_t w = 0;
    std::uint64_t u = 0;
    if (!v.is_small() && !(is_unsigned ? bigint::to_u64(v.word(), u) : bigint::to_i64(v.word(), w)))
        return raise_text(FaultKind::OverflowError, "int too big to convert");
#endif
    raise_text(FaultKind::OverflowError, "integer " + to_text(v) + " does not fit '" + name + "'");
}

void raise_not_one_byte(const char* name)
{
    raise_text(FaultKind::TypeError, std::string("initializer for ctype '") + name + "' must be a bytes of length 1, not bytes");
}

void raise_too_many(const char* what, const CType* type, std::int64_t given)
{
    raise_text(FaultKind::IndexError, std::string(what) + type->name + "' (got " + std::to_string(given) + ")");
}

void raise_result_overflow()
{
    raise_text(FaultKind::OverflowError, snakehead::detail::word_bits == 32 ? "a C value past 32 bits does not fit in an int (--int 32)" : "a C value past 2**63 - 1 does not fit in an int (--int 64)");
}

}  // namespace detail

bool fill_bytes(unsigned char* p, const CType* type, std::int64_t length, std::string_view v)
{
    const auto n = static_cast<std::int64_t>(v.size());
    if (n > length) {
        raise_text(FaultKind::IndexError, std::string("initializer bytes is too long for '") + type->name + "' (got " + std::to_string(n) + " characters)");
        return false;
    }
    if (n != 0)
        std::memcpy(p, v.data(), v.size());
    if (n < length)
        p[n] = 0;
    return true;
}

bool fill_pointers(unsigned char* p, const CType* type, std::int64_t length, const list<CData*>& given)
{
    const list<CData*> xs = given.stable();
    if (xs.size().value() > length)
        return detail::raise_too_many("too many initializers for '", type, xs.size().value()), false;
    for (const CData* x : xs) {
        std::memcpy(p, &x->data, sizeof(void*));
        p += sizeof(void*);
    }
    return true;
}

bool one_byte(const bytes& b)
{
    if (b.view().size() == 1)
        return true;
    static const char text[] = "initializer for ctype 'char' must be a bytes of length 1, not bytes";
    snakehead_host_fault("TypeError", text, sizeof text - 1);
    return false;
}

void refuse_released()
{
    static const char text[] = "cdata used after ffi.release() of the buffer it is in";
    snakehead_host_fault("RuntimeError", text, sizeof text - 1);
}

Int distance(const CData* a, const CData* b)
{
    const auto size = static_cast<std::int64_t>(a->type->item->kind == CKind::void_ ? 1 : a->type->item->size());
    const auto d = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(a->data) - reinterpret_cast<std::uintptr_t>(b->data));
    if (size > 1 && d % size != 0)
        return raise_kind(FaultKind::ValueError, "pointer subtraction: the distance between the two pointers is not a multiple of the item size"), Int{};
    return Int(size > 1 ? d / size : d);
}

bytes string(const CData* c, Int maxlen)
{
    if (c->data == nullptr) {
        raise_text(FaultKind::RuntimeError, std::string("cannot use string() on <cdata '") + c->type->name + "' NULL>");
        return bytes();
    }
    if (released(c))
        return detail::raise_released(), bytes();
    std::int64_t limit = 0;
    if (!snakehead::detail::value_fits(maxlen, limit))
        return bytes();
    if (c->length >= 0 && (limit < 0 || limit > c->length))
        limit = c->length;
    const char* p = reinterpret_cast<const char*>(c->data);
    std::size_t n = 0;
    if (limit < 0)
        n = std::strlen(p);
    else
        while (n < static_cast<std::size_t>(limit) && p[n] != 0)
            ++n;
    return bytes(std::string_view(p, n));
}

void move_bytes(void* to, const void* from, Int n)
{
    if (n.sign() < 0)
        return raise_kind(FaultKind::ValueError, "negative size");
    if (n.sign() > 0)
        std::memmove(to, from, static_cast<std::size_t>(n.value()));
}

void move_bytes(const bytearray& to, const void* from, Int n)
{
    bool fits = false;
    if (n.sign() >= 0) {
        const LockedWrite hold(to.object());
        fits = n <= Int(static_cast<std::int64_t>(to.object()->items.size()));
        if (fits && n.sign() > 0)
            std::memmove(to.object()->items.begin(), from, static_cast<std::size_t>(n.value()));
    }
    if (!fits)
        raise_kind(FaultKind::ValueError, n.sign() < 0 ? "negative size" : "memmove() past the end of a bytearray");
}

Buffer* buffer(const CData* c, Int size)
{
    if (released(c) && c->data != nullptr)   // (of the released cdata itself: no bytes)
        return detail::raise_released(), nullptr;
    std::int64_t given = 0;
    if (!snakehead::detail::value_fits(size, given))
        return nullptr;
    Buffer* b = make<Buffer>();
    b->data = c->data;
    b->lent = c->lent;
    b->size = given < 0 ? static_cast<std::int64_t>(c->target_size()) : given;
    b->owner = snakehead::stored_new(b, c->owner);
    return b;
}

namespace {

// a slice's bound: past 64 bits, the nearest
std::int64_t bound(Int i)
{
#if SNAKEHEAD_BIGINT
    if (!i.is_small())
        return i.sign() < 0 ? std::numeric_limits<std::int64_t>::min() : std::numeric_limits<std::int64_t>::max();
#endif
    return i.value();
}

// a buffer's slice bounds, clamped as CPython clamps a sequence's
void clamp(const Buffer* b, std::int64_t& start, std::int64_t& stop)
{
    const auto one = [b](std::int64_t i) {
        if (i < 0)
            i += b->size;
        return i < 0 ? 0 : (i > b->size ? b->size : i);
    };
    start = one(start);
    stop = one(stop);
    if (stop < start)
        stop = start;
}

unsigned char* buffer_at(const Buffer* b, Int i)
{
#if SNAKEHEAD_BIGINT
    if (!i.is_small())
        return raise_kind(FaultKind::IndexError, "buffer index out of range"), nullptr;
#endif
    std::int64_t k = i.value();
    if (k < 0)
        k += b->size;
    if (k < 0 || k >= b->size)
        return raise_kind(FaultKind::IndexError, "buffer index out of range"), nullptr;
    if (released(b))
        return detail::raise_released(), nullptr;
    return b->data + k;
}

}  // namespace

bytes buffer_slice(const Buffer* b, Int start, Int stop)
{
    std::int64_t i = bound(start), j = bound(stop);
    clamp(b, i, j);
    if (released(b))
        return detail::raise_released(), bytes();
    return bytes(std::string_view(reinterpret_cast<const char*>(b->data) + i, static_cast<std::size_t>(j - i)));
}

bytes buffer_item(const Buffer* b, Int i)
{
    const unsigned char* p = buffer_at(b, i);
    return p != nullptr ? of_char(static_cast<char>(*p)) : bytes();
}

void set_buffer_item(const Buffer* b, Int i, const bytes& v)
{
    unsigned char* p = buffer_at(b, i);
    if (p == nullptr)
        return;
    if (v.view().size() != 1)
        return raise_kind(FaultKind::TypeError, "must assign a bytes of length 1, not bytes");
    *p = static_cast<unsigned char>(v.view()[0]);
}

void set_buffer_slice(const Buffer* b, Int start, Int stop, ByteView v)
{
    std::int64_t i = bound(start), j = bound(stop);
    clamp(b, i, j);
    if (static_cast<std::int64_t>(v.size) != j - i)
        return raise_kind(FaultKind::ValueError, "right operand length must match slice length");
    if (released(b))
        return detail::raise_released();
    if (v.size != 0)
        std::memmove(b->data + i, v.data, v.size);
}

// -- a library chosen while the program runs (ffi.dlopen) --------------------------------------

namespace {

// The systems whose programs load no library while they run: ffi.dlopen raises OSError. (1 anywhere, for the tests.)
#ifndef SNAKEHEAD_FFI_NO_LIBRARIES
#if defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU) || (defined(__APPLE__) && TARGET_OS_IPHONE)
#define SNAKEHEAD_FFI_NO_LIBRARIES 1
#else
#define SNAKEHEAD_FFI_NO_LIBRARIES 0
#endif
#endif

// The system's loader, with cffi's flags and its text of what went wrong
#if defined(_WIN32)

std::string system_error()
{
    char text[32];
    snakehead::detail::message(text, "error 0x", snakehead::detail::Hex{GetLastError()});
    return text;
}

void* load_library(const char* path, std::string& why)
{
    LoadError error;
    void* h = try_open(path, false, error);
    if (h == nullptr)
        why = system_error();
    return h;
}

void* find_symbol(void* library, const char* name, std::string& why)
{
    void* const f = symbol(library, name);
    if (f == nullptr)
        why = system_error();
    return f;
}

bool unload_library(void* library, std::string& why)
{
    if (FreeLibrary(reinterpret_cast<HMODULE>(library)) != 0)
        return true;
    why = system_error();
    return false;
}

#elif SNAKEHEAD_FFI_NO_LIBRARIES

void* load_library(const char*, std::string& why)
{
    why = "a program loads no C library while it runs on this system";
    return nullptr;
}
void* find_symbol(void*, const char*, std::string&) { return nullptr; }
bool unload_library(void*, std::string&) { return true; }

#else

std::string system_error()
{
    const char* const why = dlerror();
    return why != nullptr ? why : "(null)";
}

void* load_library(const char* path, std::string& why)
{
    void* const h = ::dlopen(path, RTLD_NOW);
    if (h == nullptr)
        why = system_error();
    return h;
}

void* find_symbol(void* library, const char* name, std::string& why)
{
    dlerror();
    void* const f = dlsym(library, name);
    if (f == nullptr)
        why = system_error();
    return f;
}

bool unload_library(void* library, std::string& why)
{
    if (::dlclose(library) == 0)
        return true;
    why = system_error();
    return false;
}

#endif

std::string closed_text(const Library* l) { return std::string("library '") + l->name + "' has been closed"; }

}  // namespace

// Two locks, for two threads that look a function up and close the library at once. A thread takes `loading` only
// as one that waits (threading::Blocked): the system's loader may run a library's own code meanwhile, or
// have another thread do so, and a collection does not wait for it. `storing` is held for a few loads and stores.
struct OpenLibrary {
    snakehead::os::mutex loading;
    void* handle = nullptr;   // null once closed: no lookup uses it from then on
    snakehead::os::mutex storing;   // Library::open and the functions' slots
};

Library* detail::open_library(const LibraryType& of, const str* path)
{
    std::string name = "<None>";
    if (path != nullptr) {
        const bytes encoded = encode_utf8(*path);   // (a lone surrogate: UnicodeEncodeError)
        if (raised())
            return nullptr;
        name = encoded.view();
        if (name.find('\0') != std::string::npos)
            return raise_kind(FaultKind::TypeError, "load_library() argument 1 must be encoded string without null bytes, not str"), nullptr;
    }
#if defined(_WIN32)
    else
        return snakehead::raise_text<OSError>("dlopen(None) not supported on Windows"), nullptr;
#endif
    std::string why;
    void* handle;
    {
        const snakehead::threading::Blocked waiting;   // (the library's own constructors run here)
        handle = load_library(path != nullptr ? name.c_str() : nullptr, why);
    }
    if (handle == nullptr) {
        const std::string text = "cannot load library '" + name + "': " + why;
        return snakehead::raise_text<OSError>(text.data(), text.size()), nullptr;
    }
    static_assert(sizeof(OpenLibrary) % alignof(CData*) == 0);
    const std::size_t slots = static_cast<std::size_t>(of.count) * sizeof(CData*);
    char* block = static_cast<char*>(std::calloc(sizeof(OpenLibrary) + slots + name.size() + 1, 1));
    if (block == nullptr) [[unlikely]]
        gc_failed(snakehead::gc::Status::out_of_memory);
    auto* const opened = new (block) OpenLibrary;
    opened->handle = handle;
    block += sizeof(OpenLibrary);
    std::memcpy(block + slots, name.data(), name.size());
    Library* l = make<Library>();
    l->opened = opened;
    l->of = &of;
    l->functions = reinterpret_cast<CData**>(block);
    l->name = block + slots;
    l->open.store(true, std::memory_order_release);
    return l;
}

CData* detail::find_function(const Library* l, int k)
{
    const LibraryFunction& f = l->of->functions[k];
    OpenLibrary& opened = *l->opened;
    std::string why;
    void* address = nullptr;
    bool closed;
    {
        const snakehead::threading::Blocked waiting;
        const std::lock_guard<snakehead::os::mutex> hold(opened.loading);
        closed = opened.handle == nullptr;
        if (!closed)
            address = find_symbol(opened.handle, f.name, why);
    }
    if (!closed && address == nullptr) {
        const std::string text = std::string("symbol '") + f.name + "' not found in library '" + l->name + "': " + why;
        return snakehead::raise_text<FfiError>(text.data(), text.size()), nullptr;
    }
    if (!closed) {
        CData* const c = make_cdata(*f.type, address, -1, const_cast<Library*>(l));
        const std::lock_guard<snakehead::os::mutex> hold(opened.storing);
        closed = !l->open.load(std::memory_order_acquire);
        if (!closed) {
            if (CData* const first = snakehead::load(l->functions[k]); first != nullptr)   // (another thread's lookup)
                return first;
            snakehead::store(l->functions[k], snakehead::stored(l, c));
            return c;
        }
    }
    const std::string text = closed_text(l);
    return snakehead::raise_text<FfiError>(text.data(), text.size()), nullptr;
}

void dlclose(const Library* l)
{
    OpenLibrary& opened = *l->opened;
    {
        const std::lock_guard<snakehead::os::mutex> hold(opened.storing);
        if (!l->open.exchange(false, std::memory_order_acq_rel))
            return;
        for (int k = 0; k < l->of->count; ++k)
            snakehead::store(l->functions[k], nullptr);
    }
    std::string why;
    bool closed;
    {
        const snakehead::threading::Blocked waiting;   // (the library's own destructors run here)
        void* handle;
        {
            const std::lock_guard<snakehead::os::mutex> hold(opened.loading);
            handle = opened.handle;
            opened.handle = nullptr;
        }
        closed = unload_library(handle, why);
    }
    if (!closed) {
        const std::string text = std::string("closing library '") + l->name + "': " + why;
        snakehead::raise_text<FfiError>(text.data(), text.size());
    }
}

bool detail::refuse_call(const CData* f)
{
    if (f->data == nullptr) {
        const std::string text = std::string("cannot call null pointer pointer from cdata '") + f->type->name + "'";
        snakehead_host_fault("RuntimeError", text.data(), text.size());
        return false;
    }
    const Object* const from = made_from(f->owner);
    if (from == nullptr || from->type != &Library::gc_type)
        return true;
    const Library* const l = static_cast<const Library*>(from);
    if (l->open.load(std::memory_order_acquire))
        return true;
    const std::string text = closed_text(l);
    host_raise(exception_of<FfiError>(text.data(), text.size()));
    return false;
}

str Library::repr_() const { return str(std::string("<Lib object for '") + name + "'>"); }

void Library::finalize(Object* o) noexcept
{
    if (OpenLibrary* const opened = static_cast<Library*>(o)->opened; opened != nullptr) {
        opened->~OpenLibrary();
        std::free(opened);
    }
}

const GcType Library::gc_type = heap_type<Library, &Library::finalize>();
const Descriptor Library::descriptor = snakehead::detail::runtime_descriptor<Library>("_cffi_backend.Lib");

}  // namespace snakehead::ffi

// The C of a generated module calls it for a function extern "Python" declares and nothing in
// the program defines, as cffi reports it.
extern "C" void snakehead_ffi_no_python(const char* mod, const char* name)
{
    snakehead::detail::write_report(std::string("extern \"Python\": function ") + mod + "." + name
                                    + "() called, but no code was attached to it yet with @ffi.def_extern().  Returning 0.\n");
}
