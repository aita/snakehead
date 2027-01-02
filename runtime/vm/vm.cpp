// SPDX-License-Identifier: MIT
// The register VM: the loader, the interpreter, its natives (docs/design/microcontroller.md
// sections 3 to 8; the opcodes are opcodes.def).
//
// - A register is an untagged 8-byte Word: the instruction says how to read it (an int64, a
//   double, or a heap reference). The register file is one static array, which the VM traces
//   itself (trace_register_file): a variable's register by its type (Func::rtypes), a
//   temporary conservatively.
// - Values are the runtime's: snakehead::Int for int (its wrapping and its errors), str's
//   StrObject, the exception classes. Lists and dicts are the runtime's ListObject and
//   DictObject over Words (keys: Int or str); an object of a script class is a VObj, its fields
//   Words. The heap's Words are traced by what records their kind (docs/design/moving_gc.md,
//   4.5): a VObj's fields by their declared types (trace_typed), a tuple's by its type (tref), a
//   list<Word>'s elements and dynamic code's dict values as Anys, typed code's dict values by the
//   dict's variant type. A closure's captures and a generator's registers as the registers they
//   go to; what has no type recorded is marked conservatively (mark_raw), which pins it.
// - Calls between VM functions use the frame stack, not the C++ stack; a native (CALLN) or a
//   __repr__ the VM calls from C++ to print an object runs a nested dispatch loop.
// - Exceptions: an instruction that leaves one pending ends the dispatch loop; the VM then walks
//   its frames for a handler (each function's table of pc ranges), adding a traceback entry per
//   frame it leaves, and runs the loop again from there.
#include "vm.hpp"
#include "image_format.hpp"

#include <algorithm>
#include <atomic>
#include <bit>
#include <functional>
#include <type_traits>
#include <memory>
#include <charconv>
#include <cmath>
#include <cstring>
#include <optional>
#include <string>
#if SNAKEHEAD_VM_BORDER
#include <unordered_set>
#endif
#include <vector>
// The record of the types that come (record.inc): for a desktop's VM, which has the image in RAM and the caches
#ifndef SNAKEHEAD_VM_RECORD
#if SNAKEHEAD_VM_IMAGE_RAM && SNAKEHEAD_VM_CACHES && !defined(SNAKEHEAD_VM_SWITCH) && defined(__GNUC__) && !defined(SNAKEHEAD_MCU) \
    && !defined(SNAKEHEAD_VM_USES) && !defined(__EMSCRIPTEN__)
#define SNAKEHEAD_VM_RECORD 1
#else
#define SNAKEHEAD_VM_RECORD 0
#endif
#endif
#if SNAKEHEAD_VM_RECORD
#include <csignal>
#include <cstdlib>
#include <filesystem>
#include <memory>
#if defined(_WIN32)
#include <process.h>
#else
#include <unistd.h>
#endif
#endif
#if SNAKEHEAD_VM_JIT
// (jit/jit.inc's, here before the module form's import)
#if defined(__x86_64__)   // (jit/mir.inc)
#include <emmintrin.h>
#endif
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <libkern/OSCacheControl.h>
#include <pthread.h>
#elif defined(__aarch64__)
#include <linux/membarrier.h>
#include <sys/syscall.h>
#endif

#include <array>
#include <atomic>
#include <bit>
#include <condition_variable>
#include <csignal>
#include <cstdlib>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <pthread.h>
#include <thread>
#include <tuple>
#endif
#if SNAKEHEAD_VM_THREADS
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>
#if !defined(_WIN32)
#include <pthread.h>
#endif
#endif

#include "snakehead/core/message.hpp"
#include "snakehead/gc/mini.hpp"
#if defined(SNAKEHEAD_VM_MODULES)
// the module form (a VM linked with hosts given as C++ modules, which import the runtime): the
// runtime as the module snakehead (the collector's headers stay plain, as in its global module fragment)
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/core/hash.hpp"
#include "snakehead/set_order.hpp"
import snakehead;
// (the runtime's macros this file reads, which a module does not carry: core.hpp's and int.hpp's)
#ifndef SNAKEHEAD_BIGINT
#define SNAKEHEAD_BIGINT 1
#endif
#define SNAKEHEAD_COLD [[gnu::cold]] [[gnu::noinline]]
#else
#include "snakehead/snakehead.hpp"
#include "snakehead/dynamic.hpp"
#endif

#include "../src/few.hpp"
#include "../src/pickle_text.hpp"
#include "vm_host.hpp"
#if SNAKEHEAD_VM_STD
#include "std_so.hpp"
#endif
#if SNAKEHEAD_VM_BORDER
#include "border.hpp"
#include "border_objects.hpp"
#endif
#if defined(_WIN32) && (SNAKEHEAD_VM_LOADING || SNAKEHEAD_VM_THREADS)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
// (excpt.h, through it, defines exception_code as _exception_code: the runtime's keeps its name)
#undef exception_code
#endif
#if SNAKEHEAD_VM_LOADING
#if defined(_WIN32)
#define SNAKEHEAD_VM_BACKSLASH true
#else
#include <fcntl.h>
#include <unistd.h>
#define SNAKEHEAD_VM_BACKSLASH false
#endif
#include "verify.hpp"
#endif
#if SNAKEHEAD_VM_LOADING || SNAKEHEAD_VM_RECORD
#include "../src/files.hpp"
#endif
// the natives of the standard modules over C libraries that shvm was built with
constinit snakehead::vm::host::Natives* snakehead::vm::host::added_natives = nullptr;

// The collector: the mini one (SNAKEHEAD_GC_MINI; the boards'), or the incremental one, which has to be told of what only
// the VM knows (docs/design/vm-in-programs.md, 4)
#if SNAKEHEAD_VM_BORDER && defined(SNAKEHEAD_GC_MINI)
#error "a program that holds the VM has the incremental collector: the mini one scans no stack at compiled code's safe points"
#endif
// Whether the VM traces all that it holds itself: not on the mini collector, which finds it by scanning the program's data, its C
// heap and its C stack; but where that one marks in steps, as the scan is the longest part of a mark's end
#if defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_MINI_STEPS)
#define SNAKEHEAD_VM_OWN_ROOTS 0
#else
#define SNAKEHEAD_VM_OWN_ROOTS 1
#endif
#if !defined(SNAKEHEAD_GC_MINI)
#if !defined(SNAKEHEAD_GC_CONSERVATIVE)
#error "the register VM on the incremental collector: build it, and gc.cpp, with SNAKEHEAD_GC_CONSERVATIVE"
#endif
#include "snakehead/gc/conservative.hpp"
#if defined(__has_feature)
#if __has_feature(address_sanitizer)
// (the C stack is scanned: the thread's own, with the locals in it; and objects that live to the end are no leaks)
extern "C" const char* __asan_default_options() { return "detect_stack_use_after_return=0:detect_leaks=0"; }  // NOLINT
#endif
#endif
#endif

namespace snakehead::vm {

// -- values ------------------------------------------------------------------------------

union Word {
    std::int64_t i;
    double f;
    Object* p;
    std::uint64_t u;
    // A container's element is an Any (dynamic code, list[Any]: docs/design/moving_gc.md, 4.5):
    // a reference when its NaN-box says so (anyw::is_ref, defined further on), a field a
    // compaction may rewrite. A Word whose kind the container does not know (a dict of typed
    // code's values, a temporary list of raw keys) is marked with mark_raw instead.
    void trace_fields(Tracer& t) const
    {
        if (u > 7 && u < (std::uint64_t{1} << 48))
            t.edge(p);
    }
    friend bool operator==(const Word& a, const Word& b) { return a.u == b.u; }
};
static_assert(sizeof(Word) == 8);

// The exception the VM's code handles (ctx().handling), kept here too for the collector:
BaseException* vm_handling = nullptr;   // (marked with the registers: pinned)

// A Word of no known kind (an int, a float or a reference): marked conservatively, which pins
// what it points at.
#if defined(SNAKEHEAD_GC_MINI)
inline void mark_raw(Tracer&, const Word& w) { snakehead::gc::mini::mark_maybe(static_cast<std::uintptr_t>(w.u)); }
#if defined(SNAKEHEAD_GC_MINI_STEPS)
// The write barrier (docs/design/mini-steps.md, 6). An object made while a mark is under way is marked at once: some stores of one
// just made are plain ones (a set's new table)
inline void shade_word(const Word& w)
{
    if (snakehead::gc::marking()) [[unlikely]]
        snakehead::gc::mini::mark_maybe(static_cast<std::uintptr_t>(w.u));
}
inline void adopt_new(void* p)
{
    if (snakehead::gc::marking()) [[unlikely]]
        snakehead::gc::mini::mark_maybe(reinterpret_cast<std::uintptr_t>(p));
}
#else
inline void shade_word(const Word&) {}
inline void adopt_new(void*) {}
#endif
// Whether p is null, outside the heap, or an object's start: what a typed reference must be
inline bool is_reference(const void* p) { return snakehead::gc::mini::is_reference(p); }
#else
inline void mark_raw(Tracer& t, const Word& w)
{
    if (const snakehead::gc::Object* const o = snakehead::gc::conservative::object_of(static_cast<std::uintptr_t>(w.u)); o != nullptr)
        t.mark(o);
}
// The write barrier: w goes into an object of the heap while a mark may be under way
SNAKEHEAD_COLD void shade_marked(const Word& w)
{
    Tracer t;
    mark_raw(t, w);
}
inline void shade_word(const Word& w)
{
    if (snakehead::gc::marking()) [[unlikely]]
        shade_marked(w);
}
// An object just made, its type written: known to a mark under way
inline void adopt_new(void* p)
{
    if (snakehead::gc::adopt(p, static_cast<Object*>(p)) != snakehead::gc::Status::ok) [[unlikely]]
        fatal(Fatal::memory, "out of memory");
}
inline bool is_reference(const void* p)
{
    return p == nullptr || !snakehead::gc::contains(snakehead::gc::current_heap(), p) || snakehead::gc::conservative::is_object(p);
}
#endif
// (A word stored into an object of the heap, a field or an item: shade_word(slot = w), at every such store of the VM's that
// is not one of the runtime's containers' own. An object just made needs none only as long as nothing between its allocation and
// the store can run code of the program: a safe point there may trace it, half filled.)

// A raw 64-bit value: a count or a hash a table keeps for itself, never an int of the program.
inline Word wraw(std::int64_t v) { Word w; w.u = 0; w.i = v; return w; }
// The int word (docs/design/integers.md, section 1; microcontroller.md, section 5): a
// register, a field, a tuple's item or a list[int]'s element that holds an int, a bool or a
// fixed-width integer holds the word of its snakehead::Int: with big integers (SNAKEHEAD_BIGINT,
// the default) twice a small value, or a Big's address + 1; a bool is the int 0 or 1. Without
// them, the 64-bit value itself.
#if SNAKEHEAD_BIGINT
inline Int iv(Word w) { return Int::of_word(w.i); }
inline Word wI(Int v) { return wraw(v.word()); }
#else
inline Int iv(Word w) { return Int(w.i); }
inline Word wI(Int v) { return wraw(v.value()); }
#endif
// a u64, which is an int up to 2**64 - 1: past 2**63 - 1 there is none where ints have 64 bits (int = 64), an OverflowError
inline Word u64_word(std::uint64_t v)
{
    if (!SNAKEHEAD_BIGINT && v > static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max())) [[unlikely]]
        return snakehead::raise_kind(snakehead::FaultKind::OverflowError, "a u64 value above 2**63 - 1 does not fit in an int"), wI(Int(0));
    return wI(Int::from_u64(v));
}
// the word of an int (a bool: 0 or 1) given as a machine integer
inline Word wi(std::int64_t v) { return wI(Int(v)); }
// A word that holds an int, traced where it is: a big int's word is an edge to its Big, which a
// moving collector rewrites (Tracer::tagged_edge, docs/design/moving_gc.md 4.2a).
inline void trace_int_word(snakehead::gc::Tracer& t, const Word& w) noexcept
{
#if SNAKEHEAD_BIGINT
    t.tagged_edge(const_cast<std::int64_t&>(w.i), 3, 1);
#else
    (void)t, (void)w;
#endif
}
// an int against a float, exactly: -1, 0, 1, or 2 when they are unordered (a nan)
inline int compare_int_float(Int i, double d)
{
#if SNAKEHEAD_BIGINT
    return snakehead::detail::compare_exact(i, d);
#else
    return snakehead::detail::compare_exact(i.value(), d);
#endif
}
inline Word wf(double v) { Word w; w.f = v; return w; }
// CMPIF's: an int against a float exactly, as w says (0 ==, 1 !=, 2 <, 3 <=, 4 >, 5 >= as written; bit 3: the float on the left)
inline bool compare_mixed(Word b, Word c, std::uint32_t w)
{
    const bool swapped = (w & 8) != 0;
    int r = compare_int_float(iv(swapped ? c : b), (swapped ? b : c).f);
    if (swapped && r != 2)
        r = -r;
    switch (w & 7) {
    case 0: return r == 0;
    case 1: return r != 0;
    case 2: return r == -1;
    case 3: return r == -1 || r == 0;
    case 4: return r == 1;
    default: return r == 1 || r == 0;
    }
}
inline Word wp(const void* p) { Word w; w.u = 0; w.p = static_cast<Object*>(const_cast<void*>(p)); return w; }

using VDictI = DictObject<Int, Word>;
using VDictS = DictObject<str, Word>;

}  // namespace snakehead::vm
// (a list of Anys that dynamic code gave typed code is not changed: list.hpp, changing)
template <>
inline constexpr bool snakehead::detail::Lendable<snakehead::vm::Word> = true;
// ... and one that typed code took is that code's in place (list.hpp, Went; dynamic.inc, take_list): a typed list, whose words these are, with the
// word aside for what an Any has for it
template <>
struct snakehead::detail::HeapVecWords<snakehead::vm::Word, false> {
protected:
    static constexpr bool aside = true;
    snakehead::vm::Word* data_ = nullptr;
    std::size_t size_ = 0;
    std::size_t capacity_ = 0;
    union {
        Object* buffer_ = nullptr;
        std::size_t behind_;
    };
    std::size_t aside_ = 0;
#if defined(SNAKEHEAD_VM_BORDER) && SNAKEHEAD_VM_BORDER
    std::size_t room_ = 0;   // (one that goes over to the program that holds the VM becomes the runtime's in place, which has so many words: border.inc, list_over)
#endif
};
namespace snakehead::vm {
extern const GcType went_words;
// The header of a list of dynamic code that typed code took as a list[T] (take_list)
template <class T>
struct TakenAs {
    static const GcType type;
};
}
template <>
struct snakehead::dyn::Went<snakehead::vm::Word> {
    using Word = snakehead::vm::Word;
    static const GcType* type() { return &snakehead::vm::went_words; }
    template <class U>
    static const GcType* as() { return &snakehead::vm::TakenAs<U>::type; }
    static bool known(const Kinds* k, const Word& x) noexcept;
    static bool same_kind(const Word& a, const Word& b) noexcept;
    static const Kinds* with(const Kinds* k, const Word& x);
    static void take_left(const Object* to, const Kinds* left);
    static std::int64_t size(const Object* l);
    static bool item(const Object* l, std::int64_t at, Word& out);
    static void copy(const Object* l, const list<Word>& out);
    static void append(const Object* l, const Word& x);
    static bool put(const Object* l, std::int64_t at, const Word& x);
    static bool take(const Object* l, std::int64_t at, Word* out);
    static bool splice(const Object* l, const Bound& lo, const Bound& hi, Int step, const list<Word>& xs, std::int64_t* given, std::int64_t* wanted);
    static void erase(const Object* l, const Bound& lo, const Bound& hi, Int step);
    static bool exchange(const Object* l, const list<Word>& was, const list<Word>& now);
};

namespace snakehead::vm {
// A dict of typed code holds its values raw (ints, floats or references, by the dict's static
// type): the plain types mark them conservatively, through this overload, which the dict's
// trace_fields finds by the Word's namespace. NEWDICT, which knows the values' kind, gives the
// dict a variant type that traces them precisely (vm::dict_variant).
inline void trace(Tracer& t, const Word& w) { mark_raw(t, w); }
}  // namespace snakehead::vm

namespace snakehead::vm {

// The variant types of VDictS and VDictI by what the values are (V): Anys or references (traced
// as Anys: a raw reference is an Any; v_refs), ints (their words: a big one's Big; v_ints), or
// floats or bools (not traced; v_none). An object's type is rewritten to one after it is made; it
// keeps the plain type's descriptor.
enum : int { v_none, v_refs, v_ints };
template <class K, int V>
void trace_dict_variant(snakehead::gc::Object* g, Tracer& t) noexcept
{
    const auto* o = static_cast<const DictObject<K, Word>*>(static_cast<Object*>(g));
    for (const auto& e : o->table.entries)
        if (e.live) {
            trace(t, e.key);
            if constexpr (V == v_refs)
                e.value.trace_fields(t);
            else if constexpr (V == v_ints)
                trace_int_word(t, e.value);
        }
    o->table.entries.trace_buffer(t);
    o->table.index.trace_buffer(t);
}
// A type like t, whose descriptor stays t's (snakehead::descriptor_of, in a program that holds the VM)
#if SNAKEHEAD_VM_BORDER
inline snakehead::gc::Type variant_of(snakehead::gc::Type t)
{
    t.id = snakehead::detail::variant_type;
    return t;
}
#else
#define variant_of(...) __VA_ARGS__   // (the type itself, which the compiler copies when it compiles: a board's flash has no code for it)
#endif
template <class K, int V>
const snakehead::gc::Type* dict_variant()
{
    static snakehead::gc::Type v = [] {
        snakehead::gc::Type x = variant_of(DictObject<K, Word>::gc_type);
        x.trace = &trace_dict_variant<K, V>;
        x.trace_range = nullptr;
        return x;
    }();
    return &v;
}
// A typed dict that dynamic code has: v_refs, with what its hint says (dynamic.inc, note_dict). It has this type from then on
struct Image;
struct NotedDictType {
    snakehead::gc::Type x;
    const Image* im;
    std::uint32_t t;   // the dict's type in im
    const NotedDictType* next;
};
inline bool is_dict_type_refs(const snakehead::gc::Type* t) { return t->trace == &trace_dict_variant<str, v_refs>; }
inline bool is_dict_type_s(const snakehead::gc::Type* t)
{
    return t == &VDictS::gc_type || is_dict_type_refs(t) || t == dict_variant<str, v_none>()
           || t == dict_variant<str, v_ints>();
}
inline bool is_dict_type_i(const snakehead::gc::Type* t)
{
    return t == &VDictI::gc_type || t == dict_variant<Int, v_refs>() || t == dict_variant<Int, v_none>()
           || t == dict_variant<Int, v_ints>();
}
// A dict for values of list kind `kind` (K_W ... K_R; -1: not known), by NEWDICT's C - 1
template <class K>
Object* new_dict_of(int kind, std::uint32_t size = 0)
{
    const dict<K, Word> d;
    d.object()->table.presize(size == 0 ? 0 : size == 1 ? 6 : 11);
    Object* o = d.object();
    if (kind == 1)                       // K_I
        o->type = dict_variant<K, v_ints>();
    else if (kind == 2 || kind == 3)     // K_F, K_B
        o->type = dict_variant<K, v_none>();
    else if (kind == 0 || kind == 4)     // K_W, K_R
        o->type = dict_variant<K, v_refs>();
    return o;
}

// An Any's word: a reference by what it says, not looked for as mark_raw does
inline void trace_any_word(Tracer& t, const Word& w)
{
    if (w.u > 7 && w.u < (std::uint64_t{1} << 48))   // anyw::is_ref (defined further on)
        t.edge(w.p);
}

// A key of a dict of dynamic code (dynamic.inc): an Any, hashed and compared as CPython does
// (1, 1.0 and True are one key; a list is unhashable). Its functions are in dynamic.inc.
namespace {
struct AnyKey {
#if SNAKEHEAD_VM_BORDER
    using becomes = void;   // (dict.hpp, Successor: a dict of the VM's has the runtime's size, border.inc)
#endif
    Word w;
    void trace_fields(Tracer& t) const { trace_any_word(t, w); }
    bool same_as(const AnyKey& k) const { return w.u == k.w.u; }   // (dict.hpp: the same object)
    bool replaced_by(const AnyKey& k) const { return w.u != k.w.u; }
};
std::uint64_t hash_key(const AnyKey& k);
bool key_equal(const AnyKey& a, const AnyKey& b);
std::string repr_text(const AnyKey& k);
snakehead::Any key_any(Word w);
// a KeyError's args hold the key itself (dict.hpp's key_args), as CPython's
inline snakehead::Any box(const AnyKey& k) { return key_any(k.w); }
// sets of dynamic code (dynamic.inc)
bool is_set_object(const Object* o);
bool is_frozenset_object(const Object* o);
Word executor_new(bool given, std::int64_t workers);
Word tview_new(Word dict);   // dynamic.inc
Word job_new(Word ex);
// member: into a union of typed code, where a tuple's list stays the same list
Word box_as(Word v, const Image* im, std::uint32_t t, bool member = false);
Word box_dynamic(Word v, const Image* im, std::uint32_t t);
Word box_field(Word v, const Image* im, std::uint32_t t);
// A typed list held by an Any, by reference (dynamic.inc's box_field): the VM's snakehead::FieldList. Its
// items are read one at a time from the list it is of; what takes a whole list (visit_list) has a list of
// Anys made for it.
bool is_typed_ref(const Object* o);
Object* any_list_of(Object* o);
Object* shared_words(Object* o);   // the typed list o as a list[Any] of typed code, the same list (Went)
Object* typed_ref_of(Object* o);   // (for typed code, which may have it any time from now on)
std::int64_t ref_size(const Object* o);
Word typed_ref_item(Object* o, std::int64_t i);
Word given_back(Object* o);
const Object* object_of_list(const Object* o);
Object* as_words(Object* o);
// w, an Any, as a value of type t; member: a union's member (of a tuple too), whose dict may be a
// typed one, held as it is
// The attributes dynamic code gave o after its __init__, a dict[str, Any], or null (dynamic.inc)
Object* extra_attrs(Object* o);
// ... and the attribute of its class there (class C: x = 1), or null
Word* class_attr_of(Object* o, std::string_view name);
Word of_class(Word o, Word x);
bool dyn_to(Word w, const Image* im, std::uint32_t t, Word* out, bool member = false);
Word pickle_classes();   // (dynamic.inc)
Word pickle_blank(Word type);
Word types_about(Word type);
Word function_attributes(Word f);
Word pickle_facts(Word type);
namespace {
Word pickle_plain_dumps(Word v, Int protocol, str modules);   // (pickle.inc)
Word pickle_plain_loads(bytes data, str modules);
}
std::string set_text(Object* s);
void throw_key(Word key);
bool sets_equal(Object* a, Object* b);
std::int64_t set_used(Object* s);
int dview_kind(const Object* o);
std::string dview_text(Object* v);
// d[k], d.get(k, x)... of a dict of Anys by a tuple of typed code's of type t
Word tuple_get(Word d, Word k, const Word* other, const Image* im, std::uint32_t t);
void tuple_set(Word d, Word k, Word x, const Image* im, std::uint32_t t);
bool tuple_in(Word d, Word k, const Image* im, std::uint32_t t);
void tuple_del(Word d, Word k, const Image* im, std::uint32_t t);
}  // namespace
using VDictA = DictObject<AnyKey, Word>;
// Typed code takes a dict of dynamic code whose keys are strs as its dict[str, Any], the object itself. It has this
// type from then on: it takes no other key.
void trace_dict_a_strs(snakehead::gc::Object* g, Tracer& t) noexcept { VDictA::gc_type.trace(g, t); }
const snakehead::gc::Type* dict_a_strs()
{
    static const snakehead::gc::Type t = [] {
        snakehead::gc::Type x = variant_of(VDictA::gc_type);
        x.trace = &trace_dict_a_strs;
        return x;
    }();
    return &t;
}
inline bool is_dict_a_strs(const Object* o) { return o->type->trace == &trace_dict_a_strs; }   // (noted ones too)
// What a dict that typed code and dynamic code both have is noted as, or null
inline const NotedDictType* noted_dict(const Object* o)
{
    static_assert(std::is_standard_layout_v<NotedDictType>);
    return (is_dict_type_refs(o->type) && o->type != dict_variant<str, v_refs>()) || (is_dict_a_strs(o) && o->type != dict_a_strs())
        ? reinterpret_cast<const NotedDictType*>(o->type) : nullptr;
}
#if SNAKEHEAD_VM_LOADING
// ... and as its dict[K, V], where the program loads modules (vmgen.ml, shared_dicts): what a new entry has to be. One for each such type.
struct HeldDict {
    snakehead::gc::Type type;
    const Image* im;
    std::uint32_t t;
};
inline bool is_a_dict(const Object* o) { return o->type == &VDictA::gc_type || o->type->trace == VDictA::gc_type.trace || is_dict_a_strs(o); }
inline const HeldDict* held_dict(const Object* o)
{
    return o->type == &VDictA::gc_type || !is_a_dict(o) || is_dict_a_strs(o) ? nullptr : reinterpret_cast<const HeldDict*>(o->type);
}
#else
inline bool is_a_dict(const Object* o) { return o->type == &VDictA::gc_type || is_dict_a_strs(o); }
#endif

// -- lists ----------------------------------------------------------------------------------
// A list keeps its elements at their type's own width, as the C++ path does (opcodes.def): the
// runtime's ListObject<T> of one of five element types. One of bool, Int or double has nothing
// for the collector to scan; one of Object* is traced precisely; one of Word (a value the
// compiler gives no narrower type, Optional[int] say) is scanned conservatively.
// (the fixed-width types narrower than an int or a float, K_I8 ... K_F32, at their width:
// open point 9; their registers hold them as ints and floats)
// (SNAKEHEAD_VM_NARROW_LISTS: see the build options below)
#ifndef SNAKEHEAD_VM_NARROW_LISTS
#define SNAKEHEAD_VM_NARROW_LISTS 1
#endif

inline Word to_w(const Word& w) { return w; }
inline Word to_w(Int x) { return wI(x); }
inline Word to_w(double x) { return wf(x); }
inline Word to_w(bool b) { return wi(b ? 1 : 0); }
inline Word to_w(Object* p) { return wp(p); }
inline Word to_w(std::int8_t x) { return wI(Int(x)); }
inline Word to_w(std::uint8_t x) { return wI(Int(x)); }
inline Word to_w(std::int16_t x) { return wI(Int(x)); }
inline Word to_w(std::uint16_t x) { return wI(Int(x)); }
inline Word to_w(std::int32_t x) { return wI(Int(x)); }
inline Word to_w(std::uint32_t x) { return wI(Int(static_cast<std::int64_t>(x))); }
inline Word to_w(float x) { return wf(static_cast<double>(x)); }
template <class T>
T from_w(Word w);
template <>
inline Word from_w<Word>(Word w) { return w; }
template <>
inline Int from_w<Int>(Word w) { return iv(w); }
template <>
inline double from_w<double>(Word w) { return w.f; }
template <>
inline bool from_w<bool>(Word w) { return w.i != 0; }
template <>
inline Object* from_w<Object*>(Word w) { return w.p; }
// (a value of the width already, as its register holds it: wrapped by the arithmetic)
template <>
inline std::int8_t from_w<std::int8_t>(Word w) { return static_cast<std::int8_t>(iv(w).value()); }
template <>
inline std::uint8_t from_w<std::uint8_t>(Word w) { return static_cast<std::uint8_t>(iv(w).value()); }
template <>
inline std::int16_t from_w<std::int16_t>(Word w) { return static_cast<std::int16_t>(iv(w).value()); }
template <>
inline std::uint16_t from_w<std::uint16_t>(Word w) { return static_cast<std::uint16_t>(iv(w).value()); }
template <>
inline std::int32_t from_w<std::int32_t>(Word w) { return static_cast<std::int32_t>(iv(w).value()); }
template <>
inline std::uint32_t from_w<std::uint32_t>(Word w) { return static_cast<std::uint32_t>(iv(w).value()); }
template <>
inline float from_w<float>(Word w) { return static_cast<float>(w.f); }
#if SNAKEHEAD_VM_BORDER
// A list of Anys that the program that holds this VM shares: the runtime's (border.inc), an element converted at each use
namespace {
Word back(const snakehead::Any& a);
snakehead::Any over(Word w);
}
inline Word to_w(const snakehead::Any& a) { return back(a); }
template <>
inline snakehead::Any from_w<snakehead::Any>(Word w) { return over(w); }
inline bool is_shared_list(const Object* o)
{
    return o->type == &ListObject<snakehead::Any>::gc_type || (o->type->id == snakehead::detail::went_type_id && o->type != &went_words)   // (a typed list now)
        || snakehead::dyn::is_lent(o, &ListObject<snakehead::Any>::gc_type);
}
// A list, a dict or a set of the VM's keeps its form while C++ of the VM works on it and code of the program may run (an
// element's __repr__, a sort's key, the iterator of an extend()): held by name it does not go over then (border.inc, can_go).
struct Holding {
    const Object* const o;
    const Holding* const outer = innermost;
    static inline const Holding* innermost = nullptr;
    explicit Holding(const Object* o_) : o(o_) { innermost = this; }
    ~Holding() { innermost = outer; }
    Holding(const Holding&) = delete;
    Holding& operator=(const Holding&) = delete;
};
// While a key is hashed or compared for a table, which the function that does it does not know, none goes over
// (named by its line: a function may hold two)
#define SNAKEHEAD_VM_HOLD_NAMED(o, line) const Holding holding_##line(o)
#define SNAKEHEAD_VM_HOLD_AT(o, line) SNAKEHEAD_VM_HOLD_NAMED(o, line)
#define SNAKEHEAD_VM_HOLD(o) SNAKEHEAD_VM_HOLD_AT(o, __LINE__)
#define SNAKEHEAD_VM_WALK() const Holding holding_all(nullptr)
#else
#define SNAKEHEAD_VM_HOLD(o) static_cast<void>(0)
#define SNAKEHEAD_VM_WALK() static_cast<void>(0)
#endif

template <class T>
inline list<T> list_at(Object* o) { return list<T>::of_object(static_cast<ListObject<T>*>(o)); }

// A list of dynamic code that typed code took (dynamic.inc, take_list): the same object, a typed list for that code from then on. Here it is one of T
// where nothing else is said (visit_own_list, list_get), as typed code's registers of a list[T] have it; the operations of a list[Any] (list<Word>) and
// those of an Any (is_typed_ref) go by its word aside, which has what dynamic code reads and changes it through (FieldListW)
inline constexpr std::uint64_t taken_type = 0x74616b65;
template <class T>
constexpr GcType taken_heap_type()
{
    GcType t = snakehead::heap_type<ListObject<T>>();
    t.size = sizeof(ListObject<Word>);
    t.extension = &ListObject<Word>::descriptor;
    t.id = taken_type;
    t.trace = [](snakehead::gc::Object* g, Tracer& tr) noexcept {
        static_cast<const ListObject<T>*>(static_cast<Object*>(g))->trace_fields(tr);
        static_cast<const ListObject<Word>*>(static_cast<Object*>(g))->items.trace_gone_to(tr);
    };
    if (t.trace_range != nullptr)
        t.trace_range = [](snakehead::gc::Object* g, Tracer& tr, std::size_t from, std::uint64_t max_marks) noexcept -> std::size_t {
            if (from == 0)
                static_cast<const ListObject<Word>*>(static_cast<Object*>(g))->items.trace_gone_to(tr);
            return static_cast<const ListObject<T>*>(static_cast<Object*>(g))->trace_from(tr, from, max_marks);
        };
    return t;
}
template <class T>
const GcType TakenAs<T>::type = taken_heap_type<T>();
// (objects that an Any does not hold as they are: a list, a tuple)
struct Inside;
template <>
struct TakenAs<Inside> {
    static const GcType type;
};
const GcType TakenAs<Inside>::type = taken_heap_type<Object*>();
inline const snakehead::gc::Type* taken_plain(const snakehead::gc::Type* t)
{
    return t == &TakenAs<Int>::type ? &ListObject<Int>::gc_type : t == &TakenAs<double>::type ? &ListObject<double>::gc_type
        : t == &TakenAs<bool>::type ? &ListObject<bool>::gc_type : t == &TakenAs<Word>::type ? &ListObject<Word>::gc_type : &ListObject<Object*>::gc_type;
}
// One taken as a list whose items are words of Anys too, each of which has to be a value of a union (a list[int | None]): list<Word> would ask it as a
// list of Anys that was taken. While this is there an operation finds the items
struct Uncovered {
    ListObject<Word>* const o;
    const std::size_t word;
    explicit Uncovered(Object* l) : o(static_cast<ListObject<Word>*>(l)), word(o->items.lift()) {}
    ~Uncovered() { o->items.put_back(word); }
    Uncovered(const Uncovered&) = delete;
    Uncovered& operator=(const Uncovered&) = delete;
};
inline bool is_taken(const Object* o) { return o->type->id == taken_type; }

// a list's type: of one that is typed code's copy of dynamic code's, the type it would have (dynamic.hpp, CopyType)
inline const snakehead::gc::Type* plain_type(const Object* o)
{
    const snakehead::gc::Type* const t = o->type;
    return t->id == snakehead::detail::copy_type ? static_cast<const snakehead::dyn::CopyType*>(t)->plain : t->id == taken_type ? taken_plain(t) : t;
}

// f(list<T>) for the list's element type; o is no typed list held by an Any, which typed code's registers never
// hold: its loops do not ask
template <class F>
decltype(auto) visit_own_list(Object* o, F&& f)
{
    const auto* t = o->type;
again:
    if (t == &ListObject<Int>::gc_type)
        return f(list_at<Int>(o));
    if (t == &ListObject<double>::gc_type)
        return f(list_at<double>(o));
    if (t == &ListObject<bool>::gc_type)
        return f(list_at<bool>(o));
    if (t == &ListObject<Object*>::gc_type)
        return f(list_at<Object*>(o));
#if SNAKEHEAD_VM_BORDER
    if (is_shared_list(o))
        return f(list_at<snakehead::Any>(o));
#endif
#if SNAKEHEAD_VM_NARROW_LISTS
    if (t == &ListObject<std::uint8_t>::gc_type)
        return f(list_at<std::uint8_t>(o));
    if (t == &ListObject<std::int8_t>::gc_type)
        return f(list_at<std::int8_t>(o));
    if (t == &ListObject<std::int16_t>::gc_type)
        return f(list_at<std::int16_t>(o));
    if (t == &ListObject<std::uint16_t>::gc_type)
        return f(list_at<std::uint16_t>(o));
    if (t == &ListObject<std::int32_t>::gc_type)
        return f(list_at<std::int32_t>(o));
    if (t == &ListObject<std::uint32_t>::gc_type)
        return f(list_at<std::uint32_t>(o));
    if (t == &ListObject<float>::gc_type)
        return f(list_at<float>(o));
#endif
    if (t != &ListObject<Word>::gc_type && (t->id == snakehead::detail::copy_type || t->id == taken_type)) [[unlikely]] {
        t = plain_type(o);   // (no call here: the callers stay leaves)
        if (t == &ListObject<Word>::gc_type && o->type->id == taken_type) {
            const Uncovered now(o);
            return f(list_at<Word>(o));
        }
        goto again;
    }
    SNAKEHEAD_VM_HOLD(o);
    return f(list_at<Word>(o));
}
// ... of any list
template <class F>
decltype(auto) visit_list(Object* o, F&& f)
{
    if (o->type == &went_words) [[unlikely]]   // (its operations see to where the items are)
        return f(list_at<Word>(o));
    return visit_own_list(!is_taken(o) && is_typed_ref(o) ? any_list_of(o) : o, static_cast<F&&>(f));
}

// the kind a list of kind `kind` is kept as: with SNAKEHEAD_VM_NARROW_LISTS 0, a list of a
// fixed-width type is a list of ints (of floats, for f32), whose values its registers have
// wrapped already, and the list operations have no instance for the narrow types
constexpr std::uint32_t stored_kind(std::uint32_t kind)
{
#if SNAKEHEAD_VM_NARROW_LISTS
    return kind;
#else
    return kind == K_F32 ? K_F : kind >= K_I8 && kind <= K_U32 ? K_I : kind;
#endif
}

inline Object* new_list(std::uint32_t kind)
{
    switch (stored_kind(kind)) {
    case K_I: return list<Int>().object();
    case K_F: return list<double>().object();
    case K_B: return list<bool>().object();
    case K_R: return list<Object*>().object();
    case K_I8: return list<std::int8_t>().object();
    case K_U8: return list<std::uint8_t>().object();
    case K_I16: return list<std::int16_t>().object();
    case K_U16: return list<std::uint16_t>().object();
    case K_I32: return list<std::int32_t>().object();
    case K_U32: return list<std::uint32_t>().object();
    case K_F32: return list<float>().object();
    default: return list<Word>().object();
    }
}

// NEWLIST's list of the n items it is about to have, in the list's own cell where they are few (list<T>::with_room);
// of [] the room to_fill gives
template <class T>
inline Object* list_for(std::size_t n) { return (n != 0 ? list<T>::with_room(n) : list<T>::to_fill()).object(); }
inline Object* new_list(std::uint32_t kind, std::size_t n)
{
    switch (stored_kind(kind)) {
    case K_I: return list_for<Int>(n);
    case K_F: return list_for<double>(n);
    case K_B: return list_for<bool>(n);
    case K_R: return list_for<Object*>(n);
    case K_I8: return list_for<std::int8_t>(n);
    case K_U8: return list_for<std::uint8_t>(n);
    case K_I16: return list_for<std::int16_t>(n);
    case K_U16: return list_for<std::uint16_t>(n);
    case K_I32: return list_for<std::int32_t>(n);
    case K_U32: return list_for<std::uint32_t>(n);
    case K_F32: return list_for<float>(n);
    default: return list_for<Word>(n);
    }
}

// the gc type of a list of kind `kind`
const snakehead::gc::Type* list_type_of(int kind);

// a list of ints (or of floats) as the runtime's own list<Int> (list<double>): itself, or a copy
// of a list at a narrower width
inline list<Int> ints_of(Object* o)
{
    if (plain_type(o) == &ListObject<Int>::gc_type)
        return list_at<Int>(o);
    list<Int> out;
    visit_list(o, [&](auto l) {
        for (const auto& x : l)
            out.append(iv(to_w(x)));
    });
    return out;
}
inline list<double> floats_of(Object* o)
{
    if (plain_type(o) == &ListObject<double>::gc_type)
        return list_at<double>(o);
    list<double> out;
    visit_list(o, [&](auto l) {
        for (const auto& x : l)
            out.append(to_w(x).f);
    });
    return out;
}

// A list<Word> of raw words (a sort's elements and keys, positions): its elements are marked
// conservatively, not as Anys (Word::trace_fields).
void trace_raw_list(snakehead::gc::Object* g, Tracer& t) noexcept
{
    const auto* o = static_cast<const ListObject<Word>*>(static_cast<Object*>(g));
    for (const auto& x : o->items)
        mark_raw(t, x);
    o->items.trace_buffer(t);
}
// What an Any's reference to a typed list says of it
enum Plain : std::uint32_t { Other, Ints, Floats, Strs, Bools, Objects };   // (what the items are; strs and objects: an Any's as they are)
struct RefPart {
    Object* of = nullptr;          // the list, as typed code has it: one that typed code made, or one of dynamic code's (is_taken)
    Object* home = nullptr;        // what dynamic code is given for it, where that is another: a list of the program's that holds the VM (border.inc)
    const GcType* own = nullptr;   // its type while no mark is on it
    const Image* im = nullptr;     // ... whose type t the list is of
    std::uint32_t t = 0;
    Plain plain = Other;
    bool loose = false;   // no typed code holds the list: a value of another type makes it a list of Anys (loosen)
    bool soft = false;    // dynamic code made the list: it is loose while no typed code holds it
    bool back = false;    // it is a list of Anys again, and this says nothing any more
    const snakehead::dyn::Kinds* left = nullptr;   // (soft) what kinds of values went out of it (kinds.hpp)
    std::uint32_t holds = 0;   // the calls of typed code that have it until they end (hold_ref)
    std::uint32_t touched = 0;   // the operations of dynamic code on it since none has it (touch_ref)
    Object* inside = nullptr;   // the lists in it that are held with it, each as often as it was: a list of them (hold_list)
};
struct FieldListW final : ListObject<Word> {
    static const GcType gc_type;
    static const Descriptor descriptor;
    RefPart ref;
    void trace_fields(Tracer& t) const
    {
        ListObject<Word>::trace_fields(t);
        t.edge(ref.of);
        t.edge(ref.home);
        t.edge(ref.inside);
    }
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const
    {
        if (from == 0) {
            t.edge(ref.of);
            t.edge(ref.home);
            t.edge(ref.inside);
        }
        return ListObject<Word>::trace_from(t, from, max_marks);
    }
};
// (one whose items are not its own words as Anys: taken, or one that stands for a list of typed code's, went_words; its word aside says through what)
inline bool is_gone(const Object* o) { return is_taken(o) || o->type == &went_words; }
inline const Object* ref_object(const Object* o) { return is_gone(o) ? static_cast<const ListObject<Word>*>(o)->items.gone_to() : o; }
inline const RefPart& ref_part(const Object* o) { return static_cast<const FieldListW*>(ref_object(o))->ref; }
inline RefPart& ref_part(Object* o) { return const_cast<RefPart&>(ref_part(static_cast<const Object*>(o))); }
// a list of Anys, lent to typed code or not (dynamic.hpp, lend)
inline bool is_lent_list(const Object* o)
{
    if (!snakehead::dyn::is_lent(o, &ListObject<Word>::gc_type))
        return false;
    snakehead::dyn::check_kept(o);   // (every operation on it asks here first)
    return true;
}
inline bool is_any_list(const Object* o) { return o->type == &ListObject<Word>::gc_type || is_lent_list(o); }
using snakehead::dyn::Given;
const GcType FieldListW::gc_type = snakehead::heap_type<FieldListW>();
const Descriptor FieldListW::descriptor = snakehead::detail::runtime_descriptor<FieldListW>("list", Kind::List);
inline void hold_raw(list<Word>& l)
{
    static snakehead::gc::Type v = [] {
        snakehead::gc::Type x = variant_of(ListObject<Word>::gc_type);
        x.trace = &trace_raw_list;
        x.trace_range = nullptr;
        return x;
    }();
    l.object()->type = &v;
}

inline std::int64_t own_list_size(Object* o) { return visit_own_list(o, [](auto l) { return l.size().value(); }); }
inline Word own_list_get(Object* o, std::int64_t i) { return visit_own_list(o, [&](auto l) { return to_w(l[Int(i)]); }); }
inline std::int64_t list_size(Object* o)
{
    if (is_typed_ref(o)) [[unlikely]]
        return ref_size(o);
    return visit_list(o, [](auto l) { return l.size().value(); });
}
inline Word list_get(Object* o, std::int64_t i)
{
    if (!is_taken(o) && is_typed_ref(o)) [[unlikely]]
        return typed_ref_item(o, i);
    return visit_list(o, [&](auto l) { return to_w(l[Int(i)]); });
}
inline void list_append(Object* o, Word w)
{
    visit_own_list(o, [&](auto l) {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        l.append(from_w<T>(w));
    });
}
// x[i] and x[i] = w of a list of any kind, i as Python indexes (IndexError where it is out of range)
inline Word list_get_checked(Object* o, Int i)
{
    return visit_own_list(o, [&](auto l) { return to_w(l[i]); });
}
inline void list_set_checked(Object* o, Int i, Word w)
{
    visit_own_list(o, [&](auto l) {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        l.set(i, from_w<T>(w));
    });
}
// Whether the list o is one of Anys to who has it so, as a list[Any] or as what a native was given for one (list.words). What typed code makes of it
// while a native calls back does not change that: the native goes on with visit_kept and list_get_kept
inline bool has_words(const Object* o) { return plain_type(o) == &ListObject<Word>::gc_type || o->type == &went_words; }
template <class F>
decltype(auto) visit_kept(Object* o, bool words, F&& f)
{
    if (words && is_taken(o)) [[unlikely]]
        return f(list_at<Word>(o));
    return visit_list(o, static_cast<F&&>(f));
}
inline Word list_get_kept(Object* o, bool words, std::int64_t i)
{
    if (words && is_taken(o)) [[unlikely]]
        return list_at<Word>(o)[Int(i)];
    return list_get(o, i);
}
// The elements, each as a Word.
template <class F>
void list_each(Object* o, F&& f)
{
    visit_list(o, [&](auto l) {
        for (const auto& x : l)
            f(to_w(x));
    });
}
inline str as_str(Word w) { return str::of_object(static_cast<StrObject*>(w.p)); }
inline Word of_str(const str& s) { return wp(s.object()); }
inline bool is_dict_s(const Object* o) { return is_dict_type_s(o->type); }
// A dict of dynamic code as typed code's dict[str, Any] (dict_a_strs): its keys, strs
struct StrsOfA {
    dict<AnyKey, Word> d;
    static AnyKey key(const str& s) { return AnyKey{of_str(s)}; }
    Word* find(const str& k) const { return d.find(key(k)); }
    void set(const str& k, Word v) const { d.set(key(k), v); }
    bool contains(const str& k) const { return d.contains(key(k)); }
    void erase(const str& k) const { d.erase(key(k)); }
    Word pop(const str& k) const { return d.pop(key(k)); }
    Word pop(const str& k, Word other) const { return d.pop(key(k), other); }
    Word setdefault(const str& k, Word v) const { return d.setdefault(key(k), v); }
    std::pair<str, Word> popitem() const
    {
        const auto e = d.popitem();
        return {as_str(e.first.w), e.second};
    }
    Int size() const { return d.size(); }
    void clear() const { d.clear(); }
};
inline bool has_strs(const Object* o) { return is_dict_s(o) || is_a_dict(o); }
// f of a dict whose keys are strs, of either storage
template <class F>
auto with_strs(Object* o, F f)
{
    return is_dict_s(o) ? f(dict<str, Word>::of_object(static_cast<VDictS*>(o))) : f(StrsOfA{dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o))});
}
// ... of each of its entries
template <class F>
void each_strs(Object* o, F f)
{
    if (is_dict_s(o))
        for (auto [k, v] : dict<str, Word>::of_object(static_cast<VDictS*>(o)).items())
            f(k, v);
    else
        for (auto [k, v] : dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o)).items())
            f(as_str(k.w), v);
}
void update_strs(Object* o, Object* other)
{
    if (is_dict_s(o) && is_dict_s(other))
        dict<str, Word>::of_object(static_cast<VDictS*>(o)).update(dict<str, Word>::of_object(static_cast<VDictS*>(other)));
    else if (is_a_dict(o) && is_a_dict(other))
        dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o)).update(dict<AnyKey, Word>::of_object(static_cast<VDictA*>(other)));
    else
        with_strs(o, [&](auto d) { each_strs(other, [&](const str& k, Word v) { d.set(k, v); }); });
}
// APPEND and SHARE: the str local's word and its room (snakehead::own)
inline Word str_append(Word s, Word piece, Word& room)
{
    std::uint64_t held = room.u;
    const Word r = of_str(snakehead::own::append(as_str(s), held, as_str(piece)));
    room.u = held;
    return r;
}
inline void str_share(Word s, Word& room)
{
    std::uint64_t held = room.u;
    snakehead::own::share(as_str(s), held);
    room.u = held;
}
inline std::string as_str_text(Word w) { return w.p == nullptr ? std::string("None") : as_str(w).text(); }

// -- the image (image_format.hpp has its numbers) ------------------------------------------

// A firmware for one program (runtime/mcu/build.py --vm PROGRAM) has the instructions and the natives
// its image uses and no others: SNAKEHEAD_VM_USES names the header that lists them (used_ops and
// used_natives, from `snakehead build --vm -X uses`). Another image's are refused when it is loaded.
#if defined(SNAKEHEAD_VM_USES)
#include SNAKEHEAD_VM_USES
template <std::size_t N>
constexpr bool is_listed(const std::string_view (&names)[N], std::string_view name)
{
    for (std::string_view n : names)
        if (n == name)
            return true;
    return false;
}
constexpr bool op_linked(Op op)
{
    constexpr std::string_view names[] = {
#define OP(name) #name,
#include "opcodes.def"
#undef OP
    };
    if (op == QDYN)   // (what the VM writes in their place)
        return op_linked(DYN) || op_linked(DYN2);
    return is_listed(used_ops, names[op]);
}
#else
constexpr bool op_linked(Op) { return true; }
#endif

struct TypeDesc {
    TypeTag tag;
    std::uint32_t a = 0, b = 0;        // LIST, TUPOF: elem; DICT: key, value; CLASS: classref; OPT: inner; ENUM
    std::vector<std::uint32_t> items;  // TUPLE; ENUM (name, value) const pairs; ANY: the types of its
                                       // list, dict and tuple members, for a union that may hold a
                                       // typed dict, whose words are no Anys (none: any Any)
    // a dict[K, V] that dynamic code has too (vmgen.ml, shared_dicts), of the types b and str_fn
    bool shared_dict() const { return tag == T_ANY && a == 5; }
    mutable struct HeldDict* held = nullptr;   // (dynamic.inc, held_type)
    // an Any of any value (not one that only a bytes or a bytearray fits: a is 1 or 2)
    bool any_value() const { return tag == T_ANY && a == 0; }
    std::uint32_t str_fn = 0, repr_fn = 0;   // ENUM: its own __str__'s, __repr__'s funcref + 1 (0 none)
    // ENUM: the name dynamic code's members of it are known by, a const + 1 (0: it has none), and once
    // that code gave them the global that holds the list of them, by position (enum_twins)
    std::uint32_t twin = 0;
    mutable const Word* members = nullptr;
    mutable std::int32_t place = -1;   // the field of theirs that keeps the position
    // UNION: the kinds of an Any (1 << AnyKind) that it takes with no more asked, its words being Anys (an object's: a str)
    std::uint8_t as_is = 0;
};

struct VClass;
struct Func;
struct Image;
#if SNAKEHEAD_VM_JIT
namespace jit {
extern bool on;
struct FnCode;
struct MirLoop;
void start();   // (jit/jit.inc)
void forget(const Func* f);
bool by_type(const Func* f);
void hides(const VClass* c);   // the calls that machine code makes for the class's objects go through the interpreter from now on
void forgotten();
void loaded_after(const Image* before, const Image* now);
// What MIR's code has under way on a thread's C stack (mir.inc): the last frame it may reach, and by how many frames, which are not written,
// the limits are lowered
struct Units {
    void* last = nullptr;
    int hidden = 0;
};
Units change_units(Units now);   // what it was; `now` is what goes on
}
#endif
#if SNAKEHEAD_VM_RECORD
namespace {
namespace record {
struct Rec;
void loaded(const Image* im, const std::uint8_t* bytes, std::size_t size);   // (record.inc)
}
}
#endif

// A handler of a try statement: pc in [start, end) and the exception an instance of the class
// (none: any) -> the exception into register reg, pc = target.
// (laid out as the image writes it: read where the image is, open point 10)
struct Handler {
    std::uint32_t start, end, target;
    std::int32_t cls;   // a classref, -1 for any exception, or goes_on
    std::uint16_t reg;   // or `dropped`: a clause that cannot tell whether there is an exception (image version 36)
    std::uint16_t pad_;
    static constexpr std::uint16_t dropped = 0xffff;
};
// Not a handler: an exception from the call it covers leaves the generator of an iterator built-in (map(),
// zip()) without ending it: it goes on at the target (image version 29)
constexpr std::int32_t goes_on = -2;
static_assert(sizeof(Handler) == 20 && alignof(Handler) == 4, "a handler as the image writes it");

// A table of a function's, read where the image is (in flash, on a microcontroller): its
// records are laid out as the image writes them, little-endian, on a 4-byte boundary
template <class T>
struct InPlace {
    const T* p = nullptr;
    std::uint32_t n = 0;
    const T* begin() const { return p; }
    const T* end() const { return p + n; }
    std::size_t size() const { return n; }
    bool empty() const { return n == 0; }
    const T& operator[](std::size_t i) const { return p[i]; }
    const T& back() const { return p[n - 1]; }
};
static_assert(std::endian::native == std::endian::little, "the image's tables are read in place: a little-endian target");

struct Func {
    // (where the image is, each with a NUL after it: open point 10)
    std::string_view name;   // qualified: "mod.f", "mod.C.m"
    std::string_view shown;  // as a traceback shows it
    std::string_view qualname;   // as a value's repr and the errors of a call name it (outer.<locals>.f, C.m)
    std::string_view file;
    bool lends = false;       // a parameter's list is lent until the function returns (dynamic.inc, Lent)
    bool varied = false;      // the first of the defs that a parameter of Iterable or Sequence makes (dynamic.inc, variant_for)
    bool typed_of = false;    // what typed code has for a function of dynamic code: that one is what it captured (dynamic.inc, typed_function)
    bool uncounted = false;   // made by the compiler (its name starts with $): no level of the recursion limit
    std::uint16_t nparams = 0, nregs = 0;
    // its parameters' and its result's types in the image's table, plus 1 (0: none that dynamic
    // code can pass, or a method's self): a dynamic call converts and boxes by them. (Read where
    // the image is, open point 10: words on no 4-byte boundary, each read with memcpy.)
    struct Words {
        const unsigned char* p = nullptr;
        std::uint32_t n = 0;
        std::uint32_t size() const { return n; }
        std::uint32_t operator[](std::uint32_t i) const
        {
            std::uint32_t v;
            std::memcpy(&v, p + std::size_t{i} * 4, 4);
            return v;
        }
    };
    Words ptypes;
    std::uint32_t rtype = 0;
    std::uint32_t ytype = 0;   // a generator function's: what it yields (the same encoding)
    std::uint32_t gtype = 0;   // and what it returns (its StopIteration's value)
    // its parameters as dynamic code's calls with keywords see them (a method's self first): the
    // name and the default where the image is (open point 10)
    struct Param {
        std::string_view name;
        std::uint8_t kind = 0;   // 0 by position or keyword, 1 by position only, 2 by keyword only, 3 *args
        std::uint8_t lent = 0;   // what becomes of a list that dynamic code passes for a typed one (dyn::Given)
        std::uint8_t dflt = 0;   // its default: 0 none, 1 None, 2 False, 3 True, 4 int, 5 float, 6 str, 7 not kept,
                                 // 8 omitted (dyn::omitted), 9 a global that holds it, and its type
        const unsigned char* value = nullptr;   // an int's or a float's 8 bytes, a str's length and bytes
        std::int64_t i() const
        {
            std::int64_t v;
            std::memcpy(&v, value, 8);
            return v;
        }
        std::uint32_t u(int k) const   // (9: the global, the type)
        {
            std::uint32_t v;
            std::memcpy(&v, value + 4 * k, 4);
            return v;
        }
        double f() const
        {
            double v;
            std::memcpy(&v, value, 8);
            return v;
        }
        std::string_view s() const
        {
            std::uint32_t n;
            std::memcpy(&n, value, 4);
            return {reinterpret_cast<const char*>(value) + 4, n};
        }
    };
    std::vector<Param> params;
    const std::uint32_t* code = nullptr;   // in the image's bytes (flash)
    std::uint32_t ncode = 0;
    // its tables, where the image is (open point 10): the source lines, the handlers and the
    // registers' types
    struct Line {
        std::uint32_t pc, line;
    };
    InPlace<Line> lines;   // pc ascending
    InPlace<Handler> handlers;
    // the registers that only hold one variable's values (or 0), by register number, with the
    // variable's type: the collector traces them by it, the others conservatively
    struct RegType {
        std::uint16_t reg;
        std::uint16_t pad_;
        std::uint32_t type1;   // 1 + the type's index, as the image writes it
        std::uint32_t type() const { return type1 - 1; }
    };
    InPlace<RegType> rtypes;
    struct Image* image = nullptr;
    mutable Object* value = nullptr;   // the function as a value, once it is read: one object (function_value)
    const Func* again = nullptr;       // the same function as a later image has it (relink), or null
#if SNAKEHEAD_VM_JIT
    // the JIT's (jit/jit.inc): its code and that code's first byte, and what counts towards it
    mutable const struct jit::FnCode* jit = nullptr;
    mutable const unsigned char* jit_code = nullptr;
    // ... and MIR's for the whole of it, which its like call (jit/mir.inc); no_unit: there will be none
    mutable const unsigned char* unit = nullptr;
    mutable bool no_unit = false;
    mutable std::uint64_t unit_form = 0;   // how the unit takes its arguments and gives its result (unit.py, form_number)
    mutable const unsigned char* any_unit = nullptr;   // the same for a call of dynamic code, which has Anys and wants one (null: there is none)
    mutable const unsigned char* gen_unit = nullptr;   // of a generator function: what runs a generator of it from where it is to its next yield
    mutable struct jit::MirLoop* gen_loop = nullptr;   // ... and how that came about (jit/mir.inc)
    // (the calls and loop rounds left before it is asked for: jit::ready)
    mutable std::uint32_t countdown = 1;
    mutable bool met = false;
    mutable std::uint8_t boxes = 0;   // how its result becomes an Any (jit::Boxes; 0: not asked yet)
#endif
#if SNAKEHEAD_VM_RECORD
    // what came to it (record.inc): its calls that were interpreted, and the counts until a window of the record opens
    mutable record::Rec* rec = nullptr;
    mutable std::uint64_t rec_calls = 0;
    mutable std::uint32_t rec_first = 0;   // its first instruction, where that is a trap
    mutable std::int32_t tick = 0;
#endif
    Function tb{nullptr, nullptr, 0};   // what a traceback entry names
    std::uint32_t line_at(std::uint32_t pc) const
    {
        std::uint32_t lo = 0, hi = lines.n;   // (as many entries as begin at or before pc)
        while (lo < hi) {
            const std::uint32_t mid = (lo + hi) / 2;
            if (lines.p[mid].pc <= pc)
                lo = mid + 1;
            else
                hi = mid;
        }
        return lo == 0 ? static_cast<std::uint32_t>(tb.line) : lines.p[lo - 1].line;
    }
    // Where the compiler put a function in the place of its call (compiler/ocaml/src/vm/inline.ml), line_at() answers
    // `taken_in` and the place in `lines` of two entries at their end: (`taken_in` and the function's reference, the line in it) and
    // (all bits, the call's line, or such an answer again, whose place is before this one)
    static constexpr std::uint32_t taken_in = 0x80000000;
    // the line in this function itself
    std::uint32_t own_line_at(std::uint32_t pc) const
    {
        std::uint32_t line = line_at(pc);
        for (std::uint32_t before = lines.n; (line & taken_in) != 0;) {
            const std::uint32_t k = line & ~taken_in;
            if (k + 1 >= before)
                return static_cast<std::uint32_t>(tb.line);
            before = k;
            line = lines.p[k + 1].line;
        }
        return line;
    }
};

// The length of the method's name in the hidden name of one behind a bridge (`$own_4_plus_B`: 4), 0 for another name
std::size_t own_name_length(std::string_view n)
{
    if (!n.starts_with("$own_"))
        return 0;
    std::size_t len = 0;
    for (std::size_t i = 5; i < n.size() && n[i] != '_'; i++)
        len = len * 10 + static_cast<std::size_t>(n[i] - '0');
    return len;
}

// A script class: its runtime descriptor (isinstance, exceptions, type names) and the
// collector's type of its objects.
// (gctype first: an object's VClass is its type's address, a descriptor's its type field's)
struct VClass {
    snakehead::gc::Type gctype{};
    Descriptor desc{};
    Descriptor* descp = &desc;   // its descriptor: desc, or one the glue defines (host::Class::bound)
    std::string name, module, qualname;
    std::string link;   // as the image names it ("mod.C"): its class attributes' globals are mod._dyncls_C$_attr
    std::vector<const Descriptor*> display;
    std::vector<std::string_view> fields;   // (where the image is, each with a NUL after it)
    std::vector<std::uint32_t> field_types;   // in the defining image's type table
    std::vector<std::pair<std::string_view, const Func*>> methods;   // its own, by name (dynamic code's lookups; the names where the image is)
    struct Image* image = nullptr;
    std::vector<Func*> vtable;
    Func* repr = nullptr;
    Func* str_ = nullptr;
    bool dataclass_repr = false;   // the generated __repr__ (a dataclass's, or its subclass's): repr_fields
    bool dataclass_eq = false;     // the generated __eq__: eq_fields compared
    bool dataclass_order = false;  // the generated __lt__ and the rest: eq_fields as tuples
    bool namedtuple = false;       // a NamedTuple (or below one): dynamic code takes it as the tuple of eq_fields
    std::string new_name;          // ... its "N.__new__", as CPython's errors name what makes it
    bool dataclass_hash = false;   // the generated __hash__ (eq and frozen): eq_fields' as a tuple's
    std::vector<std::uint32_t> repr_fields, eq_fields;   // indices of fields
    // reflection (docs/design/microcontroller.md, 9.12): closed (an absent name is CPython's
    // answer, else a TypeError), slots (vars() is a TypeError), vars()'s order where every
    // object has every field, and its other members by name (1 a method, 2 a ClassVar, 3 an
    // InitVar with a class default, 4 one without)
    bool closed = false, slots = false, has_vars_order = false;
    bool frozen = false;   // a frozen dataclass's (or below one): setattr() raises FrozenInstanceError
    std::vector<std::uint32_t> vars_order;
    // reflect.set()'s facts by field (none where the image gives none): its fixed width (0 i8 ...
    // 7 u64, 8 f32, 9 f64; 255 none) and whether its class body annotates it
    std::vector<std::uint8_t> field_width, field_annotated;
    // and its reflect.Kind (the position of Kind's member), and 1 it may be None, 2 reflection
    // reads it by name from step 2 on (opaque)
    std::vector<std::uint8_t> field_rkind, field_optional;
    std::vector<std::uint32_t> field_declared;   // a list or dict field: its declared type's text without `| None` (a constant)
    // a tag or a metadata value (N5): a constant (its word as a register holds it, and its
    // type), or a value struct made of them (its classref, its type and its fields' values)
    struct Tag {
        bool value = false;
        Word raw{};
        std::uint32_t type = 0xffffffff;   // (None: none)
        std::uint32_t cls = 0;
        std::vector<Tag> items;
    };
    // fields()' list (the nearest dataclass's fields): each its index, its field() options (1
    // init, 2 repr, 4 compare, 8 hash, 16 hash None, 32 kw_only), Annotated extras, metadata
    struct Listed {
        std::uint32_t index = 0;
        std::uint8_t opts = 0;
        std::vector<Tag> tags;
        std::vector<std::pair<std::string, Tag>> meta;
    };
    bool is_dataclass = false;
    std::vector<Listed> listed;
    std::vector<std::pair<std::string, std::uint8_t>> members;
    // a ClassVar's, an InitVar's or, in a program with dynamic code, a field's class default by name (getattr reads it):
    // the constant (None: 0) and its type; type 0xffffffff where it is no constant (of a field the name, then, of the
    // __init__ that has it as its parameter's default; or 0)
    std::vector<std::pair<std::string, std::pair<Word, std::uint32_t>>> member_values;
    // an object that records its fields' writes (item 6): its "<set>" bits (60 to a word, the
    // first word's field here, the others after it) and its "<order>" list
    int set_slot = -1, order_slot = -1;
    // a TypedDict's "<keys>": the list[int] of the fields it has, in the order they were
    // added (its repr and == are a dict's, over these)
    int keys_slot = -1;
    // "<attrs>": the attributes an object of dynamic code was given after __init__ (extra_attr)
    int attrs_slot = -1;
    // whether an object of it was given one of a method's name: a call asks the object first from then on (own_attr)
    mutable bool hides = false;
#if SNAKEHEAD_VM_JIT
    mutable std::uint8_t by_identity = 0;   // whether == of its objects is `is` (jit::by_identity): 1, 2 no, 0 not asked yet
#endif
    // whether a field or a class attribute of it hides a method of a base (hidden_methods): 0 no, 1 yes, -1 not asked yet
    mutable std::int8_t covers = -1;
    // the class defaults a read of a field not set finds (CPython's class attribute): by index
    struct Default { std::uint32_t field; Word value; std::uint32_t type; };   // (type: the constant's, where the field holds an Any; else 0xffffffff)
    std::vector<Default> defaults;
    bool exception = false;
    std::size_t field_offset = 0;   // where the fields start in the object
    // a class deriving from a host class: its objects are the glue's C++ objects (the host's,
    // its overrides, these fields after it), its collector type the glue's but for this class's
    // descriptor
    bool host_based = false;
    const VClass* base_vc = nullptr;   // its base, where that is a script class
    struct Derived* derived = nullptr;   // of a loaded module's class that derives from the program's (derived.inc)
};

// Its __name__: B of a class A.B, defined inside another
std::string short_name(const VClass* c) { return c->name.substr(c->name.rfind('.') + 1); }
// Where its link's module ends: the "." before its name, which has one for each class around it
std::size_t module_end(const VClass* c)
{
    std::size_t at = c->link.rfind('.');
    for (const char ch : c->name)
        if (ch == '.' && at != std::string::npos && at > 0)
            at = c->link.rfind('.', at - 1);
    return at;
}

// What a classref names: a script class, or a built-in exception class.
struct ClassRef {
    VClass* vc = nullptr;
    const Descriptor* desc = nullptr;
    BaseException* (*make)() = nullptr;   // a built-in or host exception class's
};

// (the dynamic operations' caches: dynamic.inc, entry_at)
struct FieldEntry {
    const VClass* c = nullptr;
    int i = -1;
    // where it can be read (a SetAttr's: written) with no more than the class compared: a field that holds an Any
    // word, by its offset in the object; or a class attribute's global, while the object has no attributes of
    // its own (their dict's offset, or -1)
    std::int32_t at = -1, own = -1;
    std::uint8_t how = 0;   // how a field that is read becomes an Any (field_boxes)
    const Word* global = nullptr;
    const Func* runs = nullptr;   // a property's getter (a SetAttr's: its setter), where nothing else answers to the name
};
inline Word& word_at(Object* o, std::int32_t offset) { return *reinterpret_cast<Word*>(reinterpret_cast<char*>(o) + offset); }
struct MethodEntry {
    const VClass* c = nullptr;
    const Func* f = nullptr;
    std::uint8_t flags = 0;
};
struct QSlot {
    std::uint32_t w;   // the DYN's own word: its operation and name
    FieldEntry field;
    MethodEntry method;
};

struct Image {
    std::vector<Word> consts;            // ints and floats as they are; strs and bytes made at load
    std::vector<TypeDesc> types;
    std::vector<Func*> funcrefs;
    std::vector<ClassRef> classrefs;
    std::vector<Word*> globals;          // each a slot of the global table
    std::vector<std::uint32_t> global_types;
    using Native = void (*)(Word* args, std::uint32_t n, Word* ret);
    std::vector<Native> natives;
    std::vector<Func*> funcs;            // its own
    Func* entry = nullptr;
    std::vector<std::uint32_t> trefs;    // a tuple type's entry in tuple_shapes, by type index
    std::vector<QSlot*> qslots;   // the quickened instructions' slots (QDYN's word)
#if SNAKEHEAD_VM_JIT
    const std::uint8_t* bytes = nullptr;   // as the file had it (jit/mir.inc)
    std::size_t nbytes = 0;
#endif
    // the source lines a traceback shows, where the image is (open point 10): each record a
    // file's name, a line's number and its text
    const std::uint8_t* src = nullptr;
    const std::uint8_t* src_end = nullptr;
#if SNAKEHEAD_VM_LOADING
    // its modules and their names, where the image is (vmgen.ml, exports_table; loading.inc): none for a program that loads no module
    const std::uint8_t* table = nullptr;
    const std::uint8_t* table_end = nullptr;
    bool loaded = false;   // a module that a program loads (Verifier)
#endif
};

// How the collector reads a field, an element or a register of a type (trace_typed): an Int's
// word, nothing (a float, a bool, None), an Any's NaN-box, a word marked conservatively, or a
// reference.
enum FieldKind : std::uint8_t { FK_INT, FK_NONE, FK_ANY, FK_RAW, FK_REF };

// What a tuple's fields hold, for the collector (VTuple::tref): the kinds of its fields. Equal
// shapes share an entry, so that the table stays as small as the program's tuple types, however
// many images (the REPL's chunks) name them. The first two entries are a tuple of unknown fields
// (marked conservatively) and one of Anys (dynamic code's).
std::vector<std::vector<FieldKind>> tuple_shapes{{}, {}};
constexpr std::uint32_t TREF_UNKNOWN = 0, TREF_ANY = 1;
// the tuple type an instruction names (NEWTUP's, DITEMS's word): out of the table, none
inline std::uint32_t tref_of(const Image* im, std::uint32_t type)
{
    return type < im->trefs.size() ? im->trefs[type] : TREF_UNKNOWN;
}

// -- objects of script classes -----------------------------------------------------------

// (the fields after it at its size rounded up to 8: on a 32-bit target 8 bytes, where the header
// takes its type pointer and nfields the 4 bytes after it; open point 2)
struct VObj : Object {
    std::uint32_t nfields;
};
// a tuple: its shape too (tuple_shapes), by which its fields are traced
struct VTuple : VObj {
    std::uint32_t tref = 0;
};
struct VExc : Exception {
    std::uint32_t nfields;
};

inline const VClass* class_of(const Object* o)
{
    return reinterpret_cast<const VClass*>(o->type);
}
inline Word* fields_of(Object* o) { return reinterpret_cast<Word*>(reinterpret_cast<char*>(o) + class_of(o)->field_offset); }
// a TypedDict's "<keys>" list, and whether it has field k
inline Object* td_keys(Object* o) { return static_cast<Object*>(fields_of(o)[class_of(o)->keys_slot].p); }
inline bool td_has(Object* o, std::int64_t k)
{
    list<Int> l = list_at<Int>(td_keys(o));
    for (std::int64_t i = 0; i < l.size().value(); i++)
        if (l[Int(i)].value() == k)
            return true;
    return false;
}


namespace {
void close_dropped_now();   // (below)
void scrub_stack();

Word hand_word(Word x, Int levels);   // (dynamic.inc)
bool holds_list_word(Word x, Int items);   // (dyn.holds_list, dyn.typed_list_of)
Word typed_list_word(Word x, Int items);
// Whether field i of o is set: always, but in an object that records its fields' writes (item
// 6), where its "<set>" bit says
bool field_is_set(Object* o, std::uint32_t i);
// Field i of o as a read finds it: set, or its class default; false where neither
bool read_field(Object* o, std::uint32_t i, Word* out);
// A write of field i of o, recorded where o records its fields' writes: its bit, and its place
// in "<order>" the first time (vars()'s order)
void record_set(Object* o, std::uint32_t i);

constexpr std::size_t align8(std::size_t n) { return (n + 7) & ~std::size_t{7}; }

// A Word of type ty (in im's type table), traced precisely where the type says what it holds
// (docs/design/moving_gc.md, 4.5): an int, a float, a bool or None holds no reference; a str,
// list, dict, tuple, object, exception, function or generator is one (or null), a field a
// compaction may rewrite; an Any (dynamic code) is one when its NaN-box says so. An Optional of
// an int, a float or a bool is marked conservatively, as an untyped Word is.
FieldKind field_kind(const Image* im, std::uint32_t ty) noexcept
{
    const TypeDesc* d = &im->types[ty];
    if (d->tag == T_OPT) {
        const TypeTag inner = im->types[d->a].tag;
        if (inner == T_INT || inner == T_FLOAT || inner == T_BOOL)
            return FK_RAW;
        d = &im->types[d->a];
    }
    switch (d->tag) {
    case T_INT: return FK_INT;
    case T_FLOAT: case T_BOOL: case T_NONE: case T_TYPE: return FK_NONE;
    case T_ANY: return FK_ANY;
    case T_OPT: return FK_RAW;   // (an Optional of an Optional: not made by the compiler)
    default: return FK_REF;
    }
}

void trace_kind(Tracer& t, const Word& w, FieldKind k) noexcept
{
    switch (k) {
    case FK_INT:
        trace_int_word(t, w);
        return;
    case FK_NONE:
        return;
    case FK_ANY:
        trace_any_word(t, w);
        return;
    case FK_RAW:
        mark_raw(t, w);
        return;
    case FK_REF:
        t.edge(w.p);
        return;
    }
}

void trace_typed(Tracer& t, const Word& w, const Image* im, std::uint32_t ty) noexcept
{
    trace_kind(t, w, field_kind(im, ty));
}

// A register of type ty (Func::rtypes), checked while marking: a reference must be null, outside
// the arena, or an object's start. Anything else is a register the compiler typed wrongly, which a
// move would corrupt: a fatal error rather than that.
void trace_register(Tracer& t, const Word& w, const Image* im, std::uint32_t ty) noexcept
{
    if (t.mode() == Tracer::Mode::mark) {
        TypeTag tag = im->types[ty].tag;
        if (tag == T_OPT)
            tag = im->types[im->types[ty].a].tag;
        const bool ref = tag == T_ANY ? w.u > 7 && w.u < (std::uint64_t{1} << 48)
                                      : !(tag == T_INT || tag == T_FLOAT || tag == T_BOOL || tag == T_NONE || tag == T_TYPE);
        // an int register: a big int's word must be a Big's address + 1
        const bool big = SNAKEHEAD_BIGINT && tag == T_INT && (w.u & 3) == 1;
        if ((ref && !is_reference(w.p))
            || (big && !is_reference(reinterpret_cast<const void*>(static_cast<std::uintptr_t>(w.u - 1))))) {   // (inside a collection: no unwinding)
            snakehead::detail::write_report("fatal: a register of the VM holds a value of another type than its variable's\n", true);
            std::abort();
        }
    }
    trace_typed(t, w, im, ty);
}

// The n registers from r of a call of f: the typed ones by their types, the others marked
// conservatively.
void trace_registers(Tracer& t, const Func* f, Word* r, std::uint32_t n) noexcept
{
    std::size_t k = 0;
    for (std::uint32_t i = 0; i < n; i++) {
        while (k < f->rtypes.size() && f->rtypes[k].reg < i)
            k++;
        if (k < f->rtypes.size() && f->rtypes[k].reg == i)
            trace_register(t, r[i], f->image, f->rtypes[k].type());
        else
            mark_raw(t, r[i]);
    }
}

extern VClass tuple_class;
void trace_vobj(snakehead::gc::Object* g, Tracer& t) noexcept
{
    auto* o = static_cast<Object*>(g);
    const VClass* c = class_of(o);
    if (c->exception)
        static_cast<BaseException*>(o)->trace_exception(t);
    const std::uint32_t n = c->exception ? static_cast<VExc*>(o)->nfields : static_cast<VObj*>(o)->nfields;
    Word* f = fields_of(o);
    // a script class's fields by their declared types; a tuple's (one class for every tuple) by
    // the type it was made with
    if (c == &tuple_class) {
        const std::uint32_t r = static_cast<VTuple*>(o)->tref;
        if (r == TREF_ANY) {
            for (std::uint32_t i = 0; i < n; i++)
                trace_any_word(t, f[i]);
            return;
        }
        if (r != TREF_UNKNOWN) {
            const std::vector<FieldKind>& shape = tuple_shapes[r];
            for (std::uint32_t i = 0; i < n; i++)
                trace_kind(t, f[i], i < shape.size() ? shape[i] : FK_RAW);
            return;
        }
    }
    const std::uint32_t typed = c->image != nullptr ? static_cast<std::uint32_t>(c->field_types.size()) : 0;
    for (std::uint32_t i = 0; i < n; i++) {
        if (i < typed)
            trace_typed(t, f[i], c->image, c->field_types[i]);
        else
            mark_raw(t, f[i]);
    }
}

Object* new_object(VClass* c)
{
    const std::size_t n = c->fields.size();
    const std::size_t bytes = c->field_offset + n * sizeof(Word);
    void* p = snakehead::allocate(bytes);
    // the cell is zeroed: every field None (or 0); the type written as typed_cell does
    const snakehead::gc::Type* t = &c->gctype;
    std::memcpy(p, &t, sizeof t);
    adopt_new(p);
    auto* o = static_cast<Object*>(p);
    if (c->exception)
        static_cast<VExc*>(o)->nfields = static_cast<std::uint32_t>(n);
    else
        static_cast<VObj*>(o)->nfields = static_cast<std::uint32_t>(n);
    return o;
}

// -- build options (docs/build.md, "The register VM's options"; docs/design/microcontroller.md,
// section 6). runtime/vm/build.py sets them by --profile and its options:
//   SNAKEHEAD_VM_CACHES     the per-instruction caches (a method found by name, by instruction
//                           and class: CALLM's, a dynamic call's), 256 entries each: 1, or 0 to
//                           save their RAM (3 KiB each on the RP2040)
//   SNAKEHEAD_VM_QUICKEN    DYN instructions rewritten in place into the forms for what they
//                           met (section 6); only an image whose code is in RAM
//   SNAKEHEAD_VM_IMAGE_RAM  the image copied into RAM when it is loaded (else used in place,
//                           where it is: in flash, on a microcontroller)
//   SNAKEHEAD_VM_NARROW_LISTS  lists of the fixed-width types at their width (a list[u8] one
//                           byte an element): 1, or 0 for lists of ints and floats, which
//                           saves the narrow types' instances of the list operations (45 KB of
//                           text on the Cortex-M3)
//   SNAKEHEAD_VM_HOT_SRAM   the dispatch loop and its hottest helpers in SRAM (a section
//                           .time_critical.shvm, which pico-sdk's linker script and qemu-mps2's
//                           link.ld place in RAM): out of the RP2040's 16 KiB XIP cache's way
#ifndef SNAKEHEAD_VM_CACHES
#define SNAKEHEAD_VM_CACHES 1
#endif
#ifndef SNAKEHEAD_VM_QUICKEN
#define SNAKEHEAD_VM_QUICKEN 0
#endif
#ifndef SNAKEHEAD_VM_IMAGE_RAM
#define SNAKEHEAD_VM_IMAGE_RAM 0
#endif
#if SNAKEHEAD_VM_QUICKEN && !SNAKEHEAD_VM_IMAGE_RAM
#error "SNAKEHEAD_VM_QUICKEN rewrites instructions: it needs the image in RAM (SNAKEHEAD_VM_IMAGE_RAM)"
#endif
#if defined(SNAKEHEAD_VM_HOT_SRAM) && SNAKEHEAD_VM_HOT_SRAM
#define SNAKEHEAD_VM_HOT __attribute__((section(".time_critical.shvm")))
#else
#define SNAKEHEAD_VM_HOT
#endif

// -- the global state ----------------------------------------------------------------------

#if !defined(SNAKEHEAD_VM_REGISTERS)
#if UINTPTR_MAX > 0xffffffffu
#define SNAKEHEAD_VM_REGISTERS 2097152   // (41 a frame at the most frames)
// CPython's recursion limit (1000), plus one: a program's start and its module's initialisation
// are two frames here where CPython has one (<module>)
#define SNAKEHEAD_VM_FRAMES 1001
// ... and after a higher sys.setrecursionlimit(): the room is address space until a recursion gets there
#define SNAKEHEAD_VM_MOST_FRAMES 50001
// (and as many for the functions that count no depth: Func::uncounted)
#define SNAKEHEAD_VM_FRAME_ROOM (2 * SNAKEHEAD_VM_MOST_FRAMES)
#else
#define SNAKEHEAD_VM_REGISTERS 512   /* 4 KiB: the RP2040's budget (section 4.3) */
#define SNAKEHEAD_VM_FRAMES 64
#endif
#endif

#if !defined(SNAKEHEAD_VM_MOST_FRAMES)
#define SNAKEHEAD_VM_MOST_FRAMES SNAKEHEAD_VM_FRAMES
#endif
#if !defined(SNAKEHEAD_VM_FRAME_ROOM)
#define SNAKEHEAD_VM_FRAME_ROOM SNAKEHEAD_VM_FRAMES
#endif

Word regs[SNAKEHEAD_VM_REGISTERS];   // in bss, left out of the scan: trace_register_file
// How far the registers have been used since the last run ended: run() clears them up to it,
// as a register left holding a dead list keeps it from the collector (scanned conservatively,
// all of bss is a root), across a REPL session's chunks.
Word* regs_used = regs;

struct GenObj;

// (without initialisers: its array is all zeros in bss, which takes no memory before a recursion gets there; with them it was
// filled in when the program started)
struct Frame {
    const Func* fn;
    const std::uint32_t* ip;   // the instruction under way (stored before each runs)
    Word* base;
    std::uint16_t ret;         // the caller's register (relative to its base) for the result
    ResumeMode mode;
    GenObj* gen;               // a generator's frame: the generator
#if SNAKEHEAD_VM_JIT
    void* jret;                // pushed by compiled code: where its RET goes on in the caller's
#endif
};
static_assert(std::is_trivially_default_constructible_v<Frame> && M_NEXT == 0);
Frame frames[SNAKEHEAD_VM_FRAME_ROOM];
// The frames there may be, more or fewer after sys.setrecursionlimit() (frames of a limit:
// the program's start is one more, as above); and the last one, which compiled code compares with
int frame_limit = SNAKEHEAD_VM_FRAMES;
Frame* frame_last = &frames[SNAKEHEAD_VM_FRAMES - 1];
int nframes = 0;
bool too_deep(const Func* f);

// The register file is a root the VM traces itself (docs/design/moving_gc.md, 4.5), left out of
// the conservative scan: each frame's typed registers by their types, every other register in use
// conservatively (a temporary, a native's arguments, what a frame that ended left). A register
// in two frames' windows (a caller's argument, the callee's parameter) is traced once, by the
// callee's type: the caller only passes it.
std::uint64_t typed_regs[(SNAKEHEAD_VM_REGISTERS + 63) / 64];
[[noreturn]] void vm_fatal(const char* what);

#if SNAKEHEAD_VM_OWN_ROOTS
void trace_frame_generator(Tracer& t, const Frame& f) noexcept;   // a generator that runs
void trace_statics(Tracer& t) noexcept;   // the globals and the images' constants
#if SNAKEHEAD_VM_LOADING
void trace_modules(Tracer& t) noexcept;   // loading.inc
#endif

int vm_loops = 0;                    // execute()'s under way
#if !defined(SNAKEHEAD_GC_MINI)
// The C stack under the VM's outermost loop, where a native that calls the program back holds references: scanned
// from the collector's step up to there, by any address in an object (conservative.hpp)
const void* c_stack_top = nullptr;
const void* c_stack_now = nullptr;   // null: no C++ frame between the VM's loops
bool vm_steps = false;               // the step is the VM's own (with_stack)
#if defined(__clang__) || defined(__GNUC__)
__attribute__((no_sanitize("address")))
#endif
void trace_c_stack(Tracer& t) noexcept
{
    std::uintptr_t saved[8] = {};
    const void* now = c_stack_now;
#if SNAKEHEAD_VM_BORDER
    // (a step of the program's compiled code, which the VM called: border.inc)
    if (now == nullptr && vm_loops != 0 && !vm_steps) {
        __builtin_unwind_init();
        asm volatile("" : : "r"(saved) : "memory");
        now = saved;
    }
#endif
    static_cast<void>(saved);
    if (now != nullptr && now < c_stack_top)
        snakehead::gc::conservative::mark_range(t, now, c_stack_top, &snakehead::detail::Buffer::gc_type);
}
#endif

// The host entries under way (gc::unrooted_frames) that are the VM's own: with one of another in between, a frame of the
// runtime that keeps to the collector's contract and says nothing of what it holds, no collection runs
constexpr std::uint32_t no_entry = ~std::uint32_t{0};
std::uint32_t own_entries = no_entry;

bool may_collect_here()
{
    const std::uint32_t n = snakehead::gc::unrooted_frames();
    return n == 0 || n == (vm_loops != 0 ? own_entries : ctx().rooted_depth);
}
#if SNAKEHEAD_VM_THREADS
// A thread of the program's (threads.inc), and what is its own of the VM's state while another one has the turn
struct VmThread {
    std::int64_t number = 0;
    std::string name;
    snakehead::Context* context = nullptr;   // (its own, once it runs)
    Word run{}, object{};             // what it runs, and its Thread
    std::vector<Word> regs;
    std::vector<Frame> frames;
    int loops = 0;
    std::uint32_t own_entries = no_entry, unrooted = 0;
    const void* stack_top = nullptr;
    const void* stack_now = nullptr;  // where its C stack ended when it gave up the turn
    std::uintptr_t saved[64] = {};    // what a call saves of the processor's registers, then
    std::size_t nsaved = 0;
    BaseException* vm_handling = nullptr;
    const struct Image* native_image = nullptr;
#if SNAKEHEAD_VM_JIT
    jit::Units units;
#endif
#if SNAKEHEAD_VM_BORDER
    const Holding* holding = nullptr;
#endif
    bool waits = false;               // it is in a wait of the runtime's
    bool rooted = true;               // all that it holds is found; false: no collection runs until it goes on
};
std::vector<VmThread*> all_threads;   // (with the turn)
VmThread* resident = nullptr;         // whose state the globals are
int unrooted_threads = 0;
Word at_end_work{};                   // what the program's end runs first (snakehead::threading::at_end)
void trace_threads(Tracer& t) noexcept;
std::int64_t thread_number() noexcept;
bool may_collect() { return unrooted_threads == 0 && may_collect_here(); }
#else
bool may_collect() { return may_collect_here(); }
#endif
// The VM's loop entered again from C++ of its own, and any loop of the VM's
struct Nested {
    Nested() { vm_loops++; }
    ~Nested() { vm_loops--; }
};
#if !defined(SNAKEHEAD_GC_MINI)
struct StackTop {
    const void* const before = c_stack_top;
    StackTop()
    {
        if (c_stack_top == nullptr)
            c_stack_top = __builtin_frame_address(0);
    }
    ~StackTop() { c_stack_top = before; }
};
#endif
struct VmLoop {
    const std::uint32_t before = own_entries;
    const int loops = vm_loops;
    const bool own = may_collect();
#if defined(SNAKEHEAD_GC_MINI)
    VmLoop() { vm_loops++; }
#else
    const void* const top = c_stack_top;
    VmLoop()
    {
        if (vm_loops++ == 0 && c_stack_top == nullptr)
            c_stack_top = __builtin_frame_address(0);
    }
#endif
    void entered() const { own_entries = own ? snakehead::gc::unrooted_frames() : no_entry; }
    ~VmLoop()   // (after a fatal error too, whose jump ran no other's)
    {
        own_entries = before;
        vm_loops = loops;
#if !defined(SNAKEHEAD_GC_MINI)
        c_stack_top = top;
#endif
    }
};
#if !defined(SNAKEHEAD_GC_MINI)
// f, which calls the collector, with the registers a call saves in this frame, above what is scanned
template <class F>
[[gnu::noinline]] snakehead::gc::Status with_stack(bool scan, F f)
{
    std::uintptr_t saved[8] = {};
    __builtin_unwind_init();
    asm volatile("" : : "r"(saved) : "memory");
    const std::uint32_t entries = snakehead::gc::unrooted_frames();
    snakehead::gc::set_unrooted_frames(0);
    c_stack_now = scan ? static_cast<const void*>(saved) : nullptr;
    vm_steps = true;
    const snakehead::gc::Status st = f();
    vm_steps = false;
    c_stack_now = nullptr;
    snakehead::gc::set_unrooted_frames(entries);
    return st;
}
#endif
#endif

// A whole collection now, where one may run
// (at_point: a safe point of the VM's loop, which holds nothing beside its registers; a loop under it may)
void collect_now(bool at_point = false, bool beneath = false)
{
#if defined(SNAKEHEAD_GC_MINI)
    static_cast<void>(at_point);
    static_cast<void>(beneath);
    (void)snakehead::gc::collect();
#else
    if (!may_collect())
        return;
    const auto whole = [] {
        // (a mark under way ends first, with what was dropped since it began still in the heap)
        const bool marking = snakehead::gc::marking();
        const auto st = snakehead::gc::collect();
        return marking && st == snakehead::gc::Status::ok ? snakehead::gc::collect() : st;
    };
    if (const auto st = with_stack(beneath || vm_loops > (at_point ? 1 : 0), whole); st != snakehead::gc::Status::ok)
        vm_fatal(st == snakehead::gc::Status::mark_missed ? "a store into the heap that the collector was not told of" : "the collector refused");
#endif
}
// A safe point: the step that is due, if any
#if defined(SNAKEHEAD_GC_MINI_STEPS)
SNAKEHEAD_COLD void step_now()
{
    if (snakehead::heap::held())
        return;
    // (beneath C++ that called the program back, or a host's entry, whose frames hold references, all of the memory is scanned)
    snakehead::gc::mini::set_roots_known(vm_loops <= 1 && may_collect());
    (void)snakehead::gc::collect_step();
    snakehead::gc::mini::set_roots_known(false);
}
#elif !defined(SNAKEHEAD_GC_MINI)
// Where the registers in use end, for a step that knows it: what is above was left by frames that ended. Code that keeps its values in the
// processor's registers writes little over it, so it stays for long, and a list or a node of a graph there keeps all that it leads to
Word* step_end = nullptr;
// (`units_end`: machine code is under way that holds references in its registers and on the C stack, and its VM registers end there: jit/mir.inc)
SNAKEHEAD_COLD void step_now(Word* units_end = nullptr)
{
    const bool beneath = units_end != nullptr;
    if (!may_collect()) {
        snakehead::gc::postpone_step();
        return;
    }
    if (snakehead::heap::held()) {
        snakehead::gc::postpone_step();
        return;
    }
    const struct Ends {
        explicit Ends(Word* units) { step_end = nframes > 0 ? std::max(units, frames[nframes - 1].base + frames[nframes - 1].fn->nregs) : nullptr; }
        ~Ends() { step_end = nullptr; }
    } ends{units_end};
#if defined(SNAKEHEAD_GC_STRESS)
    static const bool whole = std::getenv("SNAKEHEAD_VM_GC_STEPS") == nullptr;   // (else a step of test mode at each)
    if (whole)
        return collect_now(false, beneath);
#else
    if (!snakehead::gc::step_due()) {
        snakehead::gc::decline_step();
        return;
    }
#endif
    const snakehead::detail::PauseTimer pause;
    const auto steps = [] {
#if defined(SNAKEHEAD_GC_STRESS)
        // (a step of test mode traces one object: enough of them that a program that allocates does not outrun its mark)
        for (int i = 0; i < 24; i++)
            if (const auto st = snakehead::gc::collect_paced(0); st != snakehead::gc::Status::ok)
                return st;
#endif
        return snakehead::gc::collect_paced(100'000);
    };
    if (const auto st = with_stack(beneath || vm_loops > 1, steps); st != snakehead::gc::Status::ok)
        vm_fatal(st == snakehead::gc::Status::mark_missed ? "a store into the heap that the collector was not told of" : "the collector refused");
}
#endif
inline void gc_point()
{
#if !defined(SNAKEHEAD_GC_MINI)
#if defined(SNAKEHEAD_GC_STRESS)
    step_now();
#else
    if (snakehead::gc::step_wanted()) [[unlikely]]
        step_now();
#endif
#elif defined(SNAKEHEAD_GC_MINI_STEPS)
    if (snakehead::gc::step_wanted()) [[unlikely]]
        step_now();
#endif
}

std::uint64_t live_bytes()
{
#if defined(SNAKEHEAD_GC_MINI)
    return snakehead::gc::mini::figures().live_bytes;
#else
    return snakehead::gc::stats().live_bytes;
#endif
}
// What stands for a default that its def computed (snakehead::dyn::omitted) as an Any: one object, made where it is first asked for
Word omitted_box;
Word complex_zero = wp(nullptr);   // 0j, once the program has complex numbers (dyn_binary)
Word function_dicts = wp(nullptr);   // the attributes that the program gave its functions (dynamic.inc)
// The registers and the frames of a thread, at `file` and `stack`: its own where they lie, or those put aside (threads.inc)
void trace_frames(Tracer& t, Word* file, std::uint32_t used, const Frame* stack, int depth) noexcept
{
    for (std::uint32_t i = 0; i < (used + 63) / 64; i++)
        typed_regs[i] = 0;
    for (int fi = 0; fi < depth; fi++) {
        const Frame& fr = stack[fi];
        const auto at = static_cast<std::uint32_t>(fr.base - regs);
        for (const Func::RegType& rt : fr.fn->rtypes) {
            const std::uint32_t i = at + rt.reg;
            if (i >= used || ((typed_regs[i / 64] >> (i % 64)) & 1))
                continue;   // (each register updated once: a second update would move it twice)
            typed_regs[i / 64] |= std::uint64_t{1} << (i % 64);
            trace_register(t, file[i], fr.fn->image, rt.type());
        }
    }
    for (std::uint32_t i = 0; i < used; i++)
        if (!((typed_regs[i / 64] >> (i % 64)) & 1))
            mark_raw(t, file[i]);
#if SNAKEHEAD_VM_OWN_ROOTS
    for (int fi = 0; fi < depth; fi++)
        if (stack[fi].gen != nullptr)
            trace_frame_generator(t, stack[fi]);
#endif
}
Word exit_work{};   // what a program's end runs (snakehead::at_exit)
void trace_register_file(Tracer& t, void*) noexcept
{
    mark_raw(t, exit_work);
    if (omitted_box.p != nullptr)
        t.edge(omitted_box.p);
#if !defined(SNAKEHEAD_GC_MINI)
    if (step_end != nullptr && step_end < regs_used)   // (0, not passed over: a later frame finds them in its own registers)
        std::memset(static_cast<void*>(step_end), 0, static_cast<std::size_t>(regs_used - step_end) * sizeof(Word));
#endif
    if (function_dicts.p != nullptr)
        t.edge(function_dicts.p);
    if (complex_zero.p != nullptr)
        t.edge(complex_zero.p);
    trace_frames(t, regs, static_cast<std::uint32_t>(regs_used - regs), frames, nframes);
#if defined(SNAKEHEAD_GC_MINI)
    snakehead::gc::mini::mark_maybe(reinterpret_cast<std::uintptr_t>(vm_handling));
#endif
#if SNAKEHEAD_VM_OWN_ROOTS
    trace_statics(t);
#endif
#if SNAKEHEAD_VM_THREADS
    trace_threads(t);
#endif
#if !defined(SNAKEHEAD_GC_MINI)
    trace_c_stack(t);
#endif
}

void own_register_file()
{
    static bool done = false;
    if (done)
        return;
    done = true;
#if defined(SNAKEHEAD_GC_MINI)
    snakehead::gc::mini::exclude_range(regs, regs + SNAKEHEAD_VM_REGISTERS);
#endif
    if (snakehead::gc::add_root_tracer(trace_register_file, nullptr) != snakehead::gc::Status::ok)
        vm_fatal("the register VM could not add its registers' trace");
#if !defined(SNAKEHEAD_GC_MINI)
    snakehead::gc::conservative::collect_beneath = [] {
        if (vm_loops == 0 || !may_collect())
            return false;
        collect_now();
        return true;
    };
#endif
#if defined(SNAKEHEAD_GC_STRESS) && !defined(SNAKEHEAD_GC_MINI)
    if (std::getenv("SNAKEHEAD_VM_GC_STEPS") != nullptr)   // (step_now: each mark checked by a second one)
        snakehead::gc::set_test_mode(true);
#endif
}

// the linker's tables, by name, across images (a REPL's chunks): functions, classes, globals
struct Named {
    std::vector<std::pair<std::string, Func*>> funcs;
    std::vector<std::pair<std::string, VClass*>> classes;
    std::vector<std::pair<std::string, Word*>> globals;
    std::vector<const Word*> members;   // those of the globals that are class attributes of a known type, an Enum's members: nothing is stored over one by name
    std::vector<Image*> images;
} linker;

template <class T>
T find_named(std::vector<std::pair<std::string, T>>& v, const std::string& n)
{
    for (auto it = v.rbegin(); it != v.rend(); ++it)
        if (it->first == n)
            return it->second;
    return nullptr;
}

std::uint64_t loop_count = 0;   // LOOP's counter (where a JIT would look for hot loops)

// -- built-in exception classes by name ------------------------------------------------------

struct BuiltinExc {
    const char* name;
    const Descriptor* desc;
    BaseException* (*make)();
};

#define SH_EXC(N) {#N, &N::descriptor, []() -> BaseException* { return make<N>(); }},
const BuiltinExc builtin_excs[] = {
    SH_EXC(BaseException) SH_EXC(Exception) SH_EXC(ArithmeticError) SH_EXC(OverflowError)
    SH_EXC(ZeroDivisionError) SH_EXC(AssertionError) SH_EXC(AttributeError) SH_EXC(LookupError)
    SH_EXC(IndexError) SH_EXC(KeyError) SH_EXC(NameError) SH_EXC(UnboundLocalError) SH_EXC(OSError) SH_EXC(RuntimeError)
    SH_EXC(NotImplementedError) SH_EXC(RecursionError) SH_EXC(StopIteration) SH_EXC(TypeError)
    SH_EXC(ValueError) SH_EXC(UnicodeError) SH_EXC(UnicodeDecodeError) SH_EXC(UnicodeEncodeError) SH_EXC(MemoryError) SH_EXC(GeneratorExit) SH_EXC(KeyboardInterrupt) SH_EXC(SystemExit) SH_EXC(FrozenInstanceError)
    // (the rest of the runtime's, exceptions.hpp: the ones a host may raise by name)
    SH_EXC(FloatingPointError) SH_EXC(BufferError) SH_EXC(EOFError) SH_EXC(ImportError)
    SH_EXC(ModuleNotFoundError) SH_EXC(BlockingIOError) SH_EXC(ChildProcessError)
    SH_EXC(ConnectionError) SH_EXC(BrokenPipeError) SH_EXC(ConnectionAbortedError)
    SH_EXC(ConnectionRefusedError) SH_EXC(ConnectionResetError) SH_EXC(FileExistsError)
    SH_EXC(FileNotFoundError) SH_EXC(InterruptedError) SH_EXC(IsADirectoryError)
    SH_EXC(NotADirectoryError) SH_EXC(PermissionError) SH_EXC(ProcessLookupError)
    SH_EXC(TimeoutError) SH_EXC(ReferenceError) SH_EXC(PythonFinalizationError)
    SH_EXC(StopAsyncIteration) SH_EXC(SyntaxError) SH_EXC(IndentationError) SH_EXC(TabError)
    SH_EXC(SystemError) SH_EXC(UnicodeTranslateError) SH_EXC(Warning) SH_EXC(BytesWarning)
    SH_EXC(DeprecationWarning) SH_EXC(EncodingWarning) SH_EXC(FutureWarning) SH_EXC(ImportWarning)
    SH_EXC(PendingDeprecationWarning) SH_EXC(ResourceWarning) SH_EXC(RuntimeWarning)
    SH_EXC(SyntaxWarning) SH_EXC(UnicodeWarning) SH_EXC(UserWarning)
};
#undef SH_EXC

// (then a host's, from the glue's table: "host:<C++ name>")
const BuiltinExc* builtin_exc(const std::string& n)
{
    for (const auto& b : builtin_excs)
        if (n == b.name)
            return &b;
    static std::vector<std::unique_ptr<BuiltinExc>> hosts;
    for (const auto& h : hosts)
        if (n == h->name)
            return h.get();
    if (linked.classes != nullptr)
        for (const host::Class* c = linked.classes; c->name != nullptr; c++)
            if (n == c->name) {
                hosts.push_back(std::make_unique<BuiltinExc>(BuiltinExc{c->name, c->desc, c->make}));
                return hosts.back().get();
            }
    return nullptr;
}

// the glue's entry of name n (null: none)
const host::Class* host_entry(const std::string& n)
{
    if (linked.classes != nullptr)
        for (const host::Class* c = linked.classes; c->name != nullptr; c++)
            if (n == c->name)
                return c;
    return nullptr;
}

// a host exception class's object size (0: not a host's)
std::size_t host_exc_size(const std::string& n)
{
    if (linked.classes != nullptr)
        for (const host::Class* c = linked.classes; c->name != nullptr; c++)
            if (n == c->name)
                return c->size;
    return 0;
}

// -- natives -------------------------------------------------------------------------------

using Native = Image::Native;

Word list_of_strs(const list<str>& xs)
{
    if (raised())   // (no list then)
        return wp(nullptr);
    list<Object*> out;
    for (const str& s : xs)
        out.append(s.object());
    return wp(out.object());
}
// e.__notes__, the list that add_note() goes on with: made here a list of the VM's, whose items lie as a list[str]'s do,
// where it was none (an AttributeError pending where there are no notes)
Word notes_of(BaseException* e)
{
    static_assert(sizeof(str) == sizeof(Object*));
    if (e->notes_ != nullptr && e->notes_->type == &ListObject<Object*>::gc_type)
        return wp(e->notes_);
    const Word notes = list_of_strs(snakehead::exception_notes(e));
    if (!raised())
        e->notes_ = snakehead::stored(e, notes.p);
    return notes;
}
list<str> strs_of(Word xs)
{
    list<str> out;
    list_each(xs.p, [&](Word w) { out.append(as_str(w)); });
    return out;
}

void sort_with(Object* o, bool (*less)(const Word&, const Word&), bool reverse)
{
    // stable, as list.sort: the elements as words, sorted, stored back
    std::vector<Word> v;
    list_each(o, [&](Word w) { v.push_back(w); });
    // (CPython's sort, listsort.hpp: reversed, sorted and reversed again for reverse=True)
    if (reverse)
        std::reverse(v.begin(), v.end());
    if (v.size() > 1)
        snakehead::detail::listsort(v.data(), static_cast<std::ptrdiff_t>(v.size()), less);
    if (reverse)
        std::reverse(v.begin(), v.end());
    visit_list(o, [&](auto l) {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        for (std::size_t i = 0; i < v.size(); i++)
            l.set_unchecked(static_cast<std::int64_t>(i), from_w<T>(v[i]));
    });
}
Object* list_copy(Object* o)
{
    return visit_list(o, [](auto l) -> Object* { return l.copy().object(); });
}
// the minimum (or the maximum) of a non-empty list, by less
Word list_extreme(Object* o, bool (*less)(const Word&, const Word&), bool max, const char* what)
{
    if (list_size(o) == 0)
        return raise_text<ValueError>(what), wi(0);
    Word m = list_get(o, 0);
    list_each(o, [&](Word w) {
        if (max ? less(m, w) : less(w, m))
            m = w;
    });
    return m;
}
bool less_i(const Word& a, const Word& b) { return iv(a) < iv(b); }

// The image whose native runs (CALLN sets it): for a native that orders values of a type
const struct Image* native_image = nullptr;
BaseException* const* handling_here = nullptr;   // ctx().handling of the same
BaseException* const* raised_here = nullptr;   // ctx().raised of the thread that runs, for compiled code (set as it is entered, and where a thread takes the turn)

// A type named as a value (type.ref): a classref of the running image (n >= 0), or a built-in
// type (-1 int, -2 float, -3 bool, -4 str, -5 None, -6 list, -7 dict, -8 set, -9 tuple)
// a T_TYPE word's descriptor
inline const Descriptor* tdesc_of(Word w) { return reinterpret_cast<const Descriptor*>(w.p); }

const Descriptor* type_ref(std::int64_t n)
{
    static const Descriptor* const builtins[] = {&snakehead::int_type, &snakehead::float_type, &snakehead::bool_type,
                                                 &StrObject::descriptor, &snakehead::none_type, &snakehead::list_type,
                                                 &snakehead::dict_type, &snakehead::set_type, &snakehead::tuple_type,
                                                 &BytesObject::descriptor, &ByteArrayObject::descriptor};
    if (n < 0)
        return builtins[-n - 1];
    return native_image->classrefs[static_cast<std::size_t>(n)].desc;
}

// An enum's type object (type.enum): made once per image and type, kept for the program's run
// (module: the module's name, a str)
const Descriptor* enum_type_desc(const Image* im, std::uint32_t t, Word module)
{
    struct EnumType {
        const Image* im;
        std::uint32_t t;
        std::string name, module;
        Descriptor desc{};
    };
    static std::vector<std::unique_ptr<EnumType>> made;
    for (const auto& e : made)
        if (e->im == im && e->t == t)
            return &e->desc;
    auto e = std::make_unique<EnumType>();
    e->im = im;
    e->t = t;
    e->name = as_str(im->consts[im->types[t].a]).text();
    e->module = as_str(module).text();
    e->desc = Descriptor{e->name.c_str(), nullptr, nullptr, e->module.c_str(), 0, Kind::Enum, 0, 0, 0, nullptr};
    made.push_back(std::move(e));
    return &made.back()->desc;
}
int compare3(Word a, Word b, const Image* im, std::uint32_t t);
// sort, sorted, min and max of a list whose elements are tuples or lists (ORD's order)
void sort_t(Object* o, std::uint32_t t, bool reverse)
{
    std::vector<Word> v;
    list_each(o, [&](Word w) { v.push_back(w); });
    const Image* im = native_image;
    if (reverse)
        std::reverse(v.begin(), v.end());
    if (v.size() > 1)
        snakehead::detail::listsort(v.data(), static_cast<std::ptrdiff_t>(v.size()),
                                    [&](const Word& x, const Word& y) { return compare3(x, y, im, t) < 0; });
    if (reverse)
        std::reverse(v.begin(), v.end());
    visit_list(o, [&](auto l) {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        for (std::size_t i = 0; i < v.size(); i++)
            l.set_unchecked(static_cast<std::int64_t>(i), from_w<T>(v[i]));
    });
}
Word extreme_t(Object* o, std::uint32_t t, bool max)
{
    if (list_size(o) == 0)
        return raise_text<ValueError>(max ? "max() iterable argument is empty" : "min() iterable argument is empty"), wi(0);
    Word m = list_get(o, 0);
    list_each(o, [&](Word w) {
        if (max ? compare3(m, w, native_image, t) < 0 : compare3(w, m, native_image, t) < 0)
            m = w;
    });
    return m;
}
bool less_f(const Word& a, const Word& b) { return a.f < b.f; }
bool less_s(const Word& a, const Word& b) { return as_str(a) < as_str(b); }

// Calls a function value (a FnObj) from a native; an exception leaving it stays pending (raised())
Word call_value(Word fn, const Word* args, std::uint32_t n);
// The same from a native of typed code (a sort's key), whose words are not what a loaded module's function takes: a TypeError
#if SNAKEHEAD_VM_LOADING
Word call_typed(Word fn, const Word* args, std::uint32_t n);
#else
#define call_typed call_value
#endif

// The elements of a list that a sort sets aside, and whether the program changed the empty one since (CPython tests its allocated size). One that is a
// typed list for whoever has it so (Went) has no block that is its own to ask
template <class T>
void set_empty(const list<T>& l)
{
    if (l.went())
        l.clear();
    else
        std::remove_cvref_t<decltype(l.object()->items)>().swap(l.object()->items);
}
template <class T>
bool changed_meanwhile(const list<T>& l) { return l.went() ? l.size().value() != 0 : l.object()->items.capacity() != 0; }

// The keys of a list's elements, key(x) for each, until one raises (pending). The list is walked an element at a
// time, as CPython walks it: a key that makes it longer or shorter is asked of what is there then (list.hpp's
// list_max_by_ does the same on the C++ path)
void keys_of(Object* o, Word key, list<Word>& elems, list<Word>& keys)
{
    const bool words = has_words(o);
    for (std::int64_t i = 0; !raised(); i++) {
        Word x = wi(0);
        const bool there = visit_kept(o, words, [&](auto l) {
            const auto at = l.at_now(i);
            if (at)
                x = to_w(*at);
            return static_cast<bool>(at);
        });
        if (!there)
            break;
        elems.append(x);
        keys.append(call_typed(key, &x, 1));
    }
}

// sort(key=..., reverse=...): stable, by the keys (compared by less). As CPython's: the list is
// empty while the keys are computed (an exception in key() puts it back as it was), and a key
// that changed it (CPython tests its allocated size) is a ValueError after the sort.
template <class Less>
void sort_by(Object* o, Word key, Less less, bool reverse)
{
    list<Word> elems, keys;
    hold_raw(elems);
    hold_raw(keys);
    list_each(o, [&](Word w) { elems.append(w); });
    if (!snakehead::dyn::check_change(o))
        return;
    const bool words = has_words(o);
    visit_kept(o, words, [](auto l) { set_empty(l); });
    auto put_back = [&](const std::uint32_t* idx) {
        visit_kept(o, words, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            set_empty(l);
            for (std::int64_t i = 0; i < elems.size().value(); i++)
                l.append(from_w<T>(elems.unchecked(idx != nullptr ? idx[i] : static_cast<std::uint32_t>(i))));
        });
    };
    for (std::int64_t i = 0; i < elems.size().value(); i++) {
        Word x = elems.unchecked(i);
        const Word k = call_typed(key, &x, 1);
        if (raised()) {
            put_back(nullptr);
            return;
        }
        keys.append(k);
    }
    const bool modified = visit_kept(o, words, [](auto l) { return changed_meanwhile(l); });
    const std::size_t n = static_cast<std::size_t>(elems.size().value());
    std::vector<std::uint32_t> idx(n);
    for (std::size_t i = 0; i < n; i++)
        idx[i] = static_cast<std::uint32_t>(i);
    // (CPython's sort of the keys: reversed, sorted and reversed again for reverse=True)
    if (reverse)
        std::reverse(idx.begin(), idx.end());
    if (n > 1)
        snakehead::detail::listsort(idx.data(), static_cast<std::ptrdiff_t>(n), [&](std::uint32_t x, std::uint32_t y) {
            return less(keys.unchecked(x), keys.unchecked(y));
        });
    if (reverse)
        std::reverse(idx.begin(), idx.end());
    put_back(idx.data());
    if (modified)
        raise_text<ValueError>("list modified during sort");
}

// sort() of objects ordered by a method of their class, less(a, b) a function value: as
// snakehead::list's sort_less
void sort_less(Object* o, Word less, bool reverse)
{
    list<Word> elems;
    hold_raw(elems);
    list_each(o, [&](Word w) { elems.append(w); });
    if (!snakehead::dyn::check_change(o))
        return;
    const bool words = has_words(o);
    visit_kept(o, words, [](auto l) { set_empty(l); });
    bool modified = false;
    {
        const std::size_t n = static_cast<std::size_t>(elems.size().value());
        std::vector<std::uint32_t> idx(n);
        for (std::size_t i = 0; i < n; i++)
            idx[i] = static_cast<std::uint32_t>(reverse ? n - 1 - i : i);
        if (n > 1)
            snakehead::detail::listsort(idx.data(), static_cast<std::ptrdiff_t>(n), [&](std::uint32_t x, std::uint32_t y) {
                if (raised())
                    return false;   // (one before raised: nothing is compared after it)
                const Word two[2] = {elems.unchecked(x), elems.unchecked(y)};
                const Word r = call_typed(less, two, 2);
                return !raised() && r.i != 0;
            });
        const bool failed = raised();
        if (reverse && !failed)
            std::reverse(idx.begin(), idx.end());
        modified = !failed && visit_kept(o, words, [](auto l) { return changed_meanwhile(l); });
        visit_kept(o, words, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            set_empty(l);
            for (std::size_t i = 0; i < n; i++)
                l.append(from_w<T>(elems.unchecked(failed ? static_cast<std::int64_t>(i) : idx[i])));
        });
    }
    if (raised())
        return;
    if (modified)
        raise_text<ValueError>("list modified during sort");
}

// min(xs) or max(xs) of such objects: a later element replaces the best where first(it, best)
Word extreme_less(Object* o, Word first, bool max, const Word* dflt)
{
    if (list_size(o) == 0) {
        if (dflt != nullptr)
            return *dflt;
        return raise_text<ValueError>(max ? "max() iterable argument is empty" : "min() iterable argument is empty"), wi(0);
    }
    list<Word> best;   // (rooted: first() may change the list)
    hold_raw(best);
    const bool words = has_words(o);
    best.append(list_get_kept(o, words, 0));
    for (std::int64_t i = 1; i < list_size(o) && !raised(); i++) {
        const Word two[2] = {list_get_kept(o, words, i), best.unchecked(0)};
        if (call_typed(first, two, 2).i != 0 && !raised())
            best.set_unchecked(0, two[0]);
    }
    return best.unchecked(0);
}

// min(xs, key=...) or max: the first element whose key is least (greatest); with no element,
// the default when there is one
template <class Less>
Word extreme_by(Object* o, Word key, Less less, bool max, const Word* dflt)
{
    list<Word> elems, keys;
    hold_raw(elems);
    hold_raw(keys);
    keys_of(o, key, elems, keys);
    if (raised())
        return wi(0);
    const std::int64_t n = elems.size().value();
    if (n == 0) {
        if (dflt != nullptr)
            return *dflt;
        return raise_text<ValueError>(max ? "max() iterable argument is empty" : "min() iterable argument is empty"), wi(0);
    }
    std::int64_t m = 0;
    for (std::int64_t i = 1; i < n; i++)
        if (max ? less(keys.unchecked(m), keys.unchecked(i)) : less(keys.unchecked(i), keys.unchecked(m)))
            m = i;
    return elems.unchecked(m);
}

// i8(x) ... u32(x) and their arithmetic, which wraps modulo the width (snakehead::fixed_add<T>
// and the rest, as the C++ path has them): a register holds the value sign- or zero-extended.
// code is the operation times 16 plus the width (vmgen.ml's fixed_code); a shift's count, y, is
// an int, another operand converts to the width first.
template <class T>
std::int64_t fixed_apply(std::int64_t op, std::int64_t x, std::int64_t y)
{
    const T a = static_cast<T>(x);
    const T b = static_cast<T>(y);
    T v{};
    switch (op) {
    case 0: v = fixed_add<T>(a, b); break;
    case 1: v = fixed_sub<T>(a, b); break;
    case 2: v = fixed_mul<T>(a, b); break;
    case 3: v = fixed_floordiv<T>(a, b); break;
    case 4: v = fixed_mod<T>(a, b); break;
    case 5: v = fixed_and<T>(a, b); break;
    case 6: v = fixed_or<T>(a, b); break;
    case 7: v = fixed_xor<T>(a, b); break;
    case 8: v = fixed_lshift<T>(a, y); break;
    case 9: v = fixed_rshift<T>(a, y); break;
    case 10: v = fixed_neg<T>(a); break;
    default: v = a; break;   // 11: the value wrapped
    }
    return static_cast<std::int64_t>(v);
}

std::int64_t fixed_op(std::int64_t x, std::int64_t y, std::int64_t code)
{
    const std::int64_t op = code >> 4;
    switch (code & 15) {
    case 0: return fixed_apply<std::int8_t>(op, x, y);
    case 1: return fixed_apply<std::int16_t>(op, x, y);
    case 2: return fixed_apply<std::int32_t>(op, x, y);
    case 3: return fixed_apply<std::int64_t>(op, x, y);
    case 4: return fixed_apply<std::uint8_t>(op, x, y);
    case 5: return fixed_apply<std::uint16_t>(op, x, y);
    default: return fixed_apply<std::uint32_t>(op, x, y);
    }
}

// f32(x): x rounded to the nearest float; a finite x beyond float's range is an OverflowError,
// as CPython raises
double fixed_f32(double x)
{
    const float r = static_cast<float>(x);
    if (std::isinf(r) && !std::isinf(x)) {
        const std::string text = to_text(x) + " does not fit in f32";
        raise_text<OverflowError>(text.c_str(), text.size());
    }
    return r;
}

Word dyn_callmethod(Word* args, std::uint32_t n, std::string_view spec);   // dynamic.inc

// s |= t, s &= t, s -= t and s ^= t of a set[T] (a set of dynamic code): s changed in place
Word set_inplace(Word s, Word t, std::int64_t code)
{
    static const char* const names[] = {"update", "intersection_update", "difference_update",
                                        "symmetric_difference_update"};
    Word args[2] = {s, t};
    (void)dyn_callmethod(args, 2, names[code & 3]);
    return s;
}

snakehead::Any to_any(Word w);
void dyn_bump(Word d, Word key, Word v);
Word from_any(const snakehead::Any& a);
#if SNAKEHEAD_VM_BORDER
snakehead::Any argument_over(Word w);   // (border.inc)
#else
#define argument_over(w) to_any(w)
#endif

// A tuple of Anys, as the shared runtime holds an exception's args
Word any_of_element(Object* o, std::int64_t i);
Word dyn_aslist(Word v, const char* no_items);
snakehead::Any tuple_any_of(Word w)
{
    w = dyn_aslist(w, nullptr);
    tuple_of<snakehead::Any> t;
    const std::int64_t n = list_size(w.p);
    for (std::int64_t i = 0; i < n; i++)
        t.append(argument_over(any_of_element(w.p, i)));
    return snakehead::box(t);
}

// BaseException.__init__(self, *args) and an exception made with its arguments: args (a[1..n),
// Anys) become e's (a[0]) args, a tuple of Anys of the shared runtime; none, (). The tuple is
// made before e is read from its register, which a compaction may have updated meanwhile.
void set_exception_args_from(Word* a, std::uint32_t n)
{
    Object* args = nullptr;
    if (n == 2) {
        const snakehead::Any one = argument_over(a[1]);
        auto* const e = static_cast<BaseException*>(a[0].p);
        if (snakehead::detail::set_lone_argument(e, one))
            return;
        tuple_of<snakehead::Any> t;
        t.append(one);
        return e->set_args(t.object());
    }
    if (n > 1) {
        tuple_of<snakehead::Any> t;
        for (std::uint32_t i = 1; i < n; i++)
            t.append(argument_over(a[i]));
        args = t.object();
        // UnicodeEncodeError(encoding, object, start, end, reason): its own attributes too
        if (n == 6 && is_instance(static_cast<BaseException*>(a[0].p), &UnicodeError::descriptor))
            snakehead::detail::unicode_error_of_args(static_cast<UnicodeError*>(a[0].p), t);
        // OSError(errno, strerror...): the subclass of its errno, and an OSError's attributes
        if (n >= 3 && n <= 6) {
            if (snakehead::descriptor_of(static_cast<Object*>(a[0].p)) == &OSError::descriptor) {
                a[0] = wp(snakehead::os_error_for(t));
                return;
            }
            if (is_instance(static_cast<BaseException*>(a[0].p), &OSError::descriptor)) {
                snakehead::os_error_of_args(static_cast<BaseException*>(a[0].p), t);
                return;
            }
        }
    }
    static_cast<BaseException*>(a[0].p)->set_args(args);
}

// e.errno, e.strerror, e.filename and e.filename2 of an OSError; the typed ones raise as compiled
// code's do where the value is of another type
Word ose_attribute(Word* a, int which)
{
    const auto* e = static_cast<const BaseException*>(a[0].p);
    if (which == 0)
        (void)snakehead::os_error_errno(e);
    else if (which == 1)
        (void)snakehead::os_error_strerror(e);
    return raised() ? wp(nullptr) : from_any(snakehead::os_error_attribute(e, which));
}

// An except clause's body, or a finally or __exit__ run with an exception in flight: e is the
// exception being handled while it runs (sys.exception(), a bare raise, a later exception's
// __context__); what was handled before is the result, given back to handling_leave at the end
Word handling_enter(Word e);
// a Protocol's value's method and field by name (CALLM, attr.get, attr.set)
bool read_property(const Word* a, Word* r);
const Func* method_by_name(Object* o, const std::uint32_t* at, Word name);
int field_by_name(Object* o, Word name);
void handling_leave(Word prev);
// x = yield v where x's type (the send type) cannot hold None: TypeError if the generator was
// resumed with None (SPEC.md 7.4; the C++ path's take_sent), a[0] naming the type
void check_sent(Word* a);
Object* copy_gen(Object* gen, Object* like);

// raise e from cause: e (a[0]) with __cause__ (a[1], an exception or None) and __suppress_context__
Word exception_with_cause(Word* a)
{
    auto* e = static_cast<BaseException*>(a[0].p);
    e->cause = shaded(static_cast<BaseException*>(a[1].p));
    e->suppress_context = true;
    return a[0];
}

std::int64_t hash_builtin(Word w);   // dynamic.inc
std::string exc_repr(BaseException* e);
std::string exc_own_text(BaseException* e, bool to_str);

// vars(), hasattr(), getattr(), getattr() with a default, setattr() by name (op 0 to 4)
void reflect_native(int op, Word* a, Word* r);
void log_native(int which, Word* a, int n, Word* r);
// a Flag value's name by its type d (snakehead::flag_name over d's members): empty for none
std::string flag_value_name(const Image* im, const TypeDesc& d, std::int64_t v)
{
    const std::size_t n = d.items.size() / 2;
    std::vector<std::int64_t> values(n);
    std::vector<std::string> names(n);
    std::vector<const char*> cnames(n);
    for (std::size_t k = 0; k < n; k++) {
        values[k] = iv(im->consts[d.items[2 * k + 1]]).value();
        names[k] = as_str_text(im->consts[d.items[2 * k]]);
        cnames[k] = names[k].c_str();
    }
    return snakehead::flag_name(v, values.data(), cnames.data(), static_cast<int>(n));
}
void str_trans_native(int op, Word* a, std::uint32_t n, Word* r);
Object* new_tuple(std::uint32_t n, std::uint32_t tref);
// s.partition(sep) and s.rpartition(sep) as a tuple of the image's type (the last argument)
void partition_native(Word* a, Word* r, bool from_right)
{
    const str s = as_str(a[0]), sep = as_str(a[1]);
    const auto [x, y, z] = from_right ? s.rpartition(sep) : s.partition(sep);
    if (raised())
        return;
    Object* t = new_tuple(3, tref_of(native_image, static_cast<std::uint32_t>(iv(a[2]).value())));
    shade_word(fields_of(t)[0] = of_str(x));
    shade_word(fields_of(t)[1] = of_str(y));
    shade_word(fields_of(t)[2] = of_str(z));
    *r = wp(t);
}

// time.sleep(secs): Ctrl-C ends it, as CPython's (a compiled program takes it at the next safe point)
void sleep_float(double seconds)
{
#if !defined(SNAKEHEAD_MCU)
    constexpr double step = 0.02;
    if (seconds > step && seconds < 1e9) {
        const double end = snakehead::time::perf_counter() + seconds;
        for (double left = seconds; left > 0; left = end - snakehead::time::perf_counter()) {
            if (snakehead::interrupt_pending() && !snakehead::detail::safepoint_slow())
                return;
            snakehead::time::sleep_seconds(std::min(left, step));
        }
        return;
    }
#endif
    snakehead::time::sleep_float(seconds);
}

#if SNAKEHEAD_VM_THREADS
bool claim_file(Word file);
bool claim_file_now(Word file);
void unclaim_file(Word file);
void unclaim_file_now(Word file);
Word* wait_word(Word object, std::string_view field);
bool import_begins(const std::string& name);
void import_ends(const std::string& name, bool ran);
bool is_zero(const Word* w);
bool take_lock(Word* state, bool blocking, double timeout, bool interruptible);
void let_go(Word* state);
bool join_thread(Word object, double timeout);
void start_thread(Word object, Word name, Word run);
#endif

struct NativeEntry {
    const char* name;
    Native fn;
};
#if defined(SNAKEHEAD_VM_USES)
constexpr bool native_linked(std::string_view name) { return is_listed(used_natives, name); }
// The rows the image uses, picked when this is compiled: the functions of the others are not linked.
template <std::size_t N>
consteval std::size_t count_used(const NativeEntry (&all)[N])
{
    std::size_t n = 0;
    for (const NativeEntry& e : all)
        n += native_linked(e.name);
    return n;
}
template <std::size_t Kept, std::size_t N>
consteval std::array<NativeEntry, Kept> only_used(const NativeEntry (&all)[N])
{
    std::array<NativeEntry, Kept> out{};
    std::size_t n = 0;
    for (const NativeEntry& e : all)
        if (native_linked(e.name))
            out[n++] = e;
    return out;
}
#endif

Word struct_number(Word x, std::int64_t kind);   // dynamic.inc
#define NV(name) [](Word* a, std::uint32_t n, Word* r) { (void)a; (void)n; (void)r;
#define NE }

inline bool is_bytes_like(const Object* o) { return o->type == &BytesObject::gc_type || o->type == &ByteArrayObject::gc_type; }
// array.array registers (snakehead/array.hpp): the object; f called with its C++ handle, of floats for
// the typecodes f and d, and with the element of its type that a word holds
using snakehead::ArrayObject;
inline bool is_array(const Object* o) { return o->type == &ArrayObject::gc_type; }
template <class F>
void on_array(Word w, F&& f)
{
    auto* o = static_cast<ArrayObject*>(w.p);
    if (o->code == 'f' || o->code == 'd')
        f(snakehead::array<double>::of_object(o), [](Word v) { return v.f; });
    else
        f(snakehead::array<Int>::of_object(o), [](Word v) { return iv(v); });
}
template <class T>
Word element_word(const T& v)
{
    if constexpr (std::is_same_v<T, double>)
        return wf(v);
    else
        return wI(v);
}
template <class A>
auto items_of(const A&, Object* o)
{
    if constexpr (std::is_same_v<A, snakehead::array<double>>)
        return floats_of(o);
    else
        return ints_of(o);
}
// bytes and bytearray registers (snakehead/bytes.hpp): the object; f called with its C++ handle
template <class F>
void on_bytes(Word w, F&& f)
{
    if (w.p->type == &BytesObject::gc_type)
        f(bytes::of_object(static_cast<BytesObject*>(w.p)));
    else
        f(bytearray::of_object(static_cast<ByteArrayObject*>(w.p)));
}
inline snakehead::ByteView bview(Word w)
{
    snakehead::ByteView v;
    if (is_array(w.p))
        return snakehead::array<Int>::of_object(static_cast<ArrayObject*>(w.p));
    on_bytes(w, [&](auto b) { v = b; });
    return v;
}
inline bytearray ba(Word w) { return bytearray::of_object(static_cast<ByteArrayObject*>(w.p)); }
// f called with a bytearray or an array, whose bytes struct's writes change
template <class F>
void on_buffer(Word w, F f)
{
    if (is_array(w.p))
        f(snakehead::array<Int>::of_object(static_cast<ArrayObject*>(w.p)));
    else
        f(ba(w));
}
inline Word wbytes(const bytes& b) { return wp(b.object_or_empty()); }
inline Word wbytes(const bytearray& b) { return wp(b.object()); }
inline bytes as_bytes(Word w) { return bytes::of_object(static_cast<BytesObject*>(w.p)); }
// a text of the module re (snakehead/re.hpp), a str's or a bytes' object
inline snakehead::Any re_text(Word w) { return snakehead::Any::of_object(&StrObject::descriptor, static_cast<Object*>(w.p)); }
template <class S>
Word wparts(const list<S>& xs)
{
    list<Object*> out;
    if (raised())   // (no list then)
        return wp(nullptr);
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        out.append(wbytes(xs[Int(i)]).p);
    return wp(out.object());
}
// argument i of a native whose last argument flags the omitted ones: a bound, None if omitted
inline Bound bnd(Word* a, std::uint32_t n, std::uint32_t i)
{
    if (i >= n - 1 || ((iv(a[n - 1]).value() >> i) & 1) != 0)
        return Bound(nullptr);
    return Bound(iv(a[i]));
}

#if SNAKEHEAD_VM_BORDER
void set_recursion_limit(Int n);
#endif
#if SNAKEHEAD_VM_LOADING
bool foreign_to_typed(Word fn);
#endif
#if SNAKEHEAD_VM_LOADING
// importlib.import_module and what stands for a module (loading.inc)
Word import_module(const std::string& name, bool first);
Word import_from(const std::string& module, const std::string& name);
void import_star(const std::string& module, const std::string& taken);
bool star_has(const std::string& module, const std::string& name);
// The classes of a loaded module that derive from the program's (derived.inc)
const VClass* derived_class(const Descriptor* d);
void derivable_classes(const str& module, const str& facts, Word get);
Word derive_class(Word own, Word base, const std::string& name, const std::string& abstract);
Word above_get(Word cls, Word self, const std::string& name);
Word above_call(Word cls, Word self, const std::string& name, Word args, Word kws);
Word over_member(Word self, std::string_view name);
Word over_value(Object* self, std::string_view name, Word value);
std::string plain_object_text(Object* o);
Object* search_path();
const Image* image_giving(std::string_view module);
#if SNAKEHEAD_VM_BORDER
void provide_module(const str& name, const str& names, const snakehead::Any& get, const snakehead::Any& set);
#else
void provide_module(const str& name, const str& names, const Word& get, const Word& set);
#endif
#endif

constexpr NativeEntry native_table[] = {
    // bytes and bytearray (snakehead/bytes.hpp): a register holds the object (an empty bytes an
    // object too, not the C++ value's null); the last argument of each "b." native flags its
    // omitted (None) arguments, bit i for argument i
    {"bytes.new", NV(x) *r = wbytes(bytes()); NE},
    {"bytearray.new", NV(x) *r = wbytes(bytearray()); NE},
    {"bytes.of_count", NV(x) *r = wbytes(bytes::of_count(iv(a[0]))); NE},
    {"bytearray.of_count", NV(x) *r = wbytes(bytearray::of_count(iv(a[0]))); NE},
    {"bytes.of_ints", NV(x) *r = wbytes(bytes::of_ints(ints_of(a[0].p))); NE},
    {"bytearray.of_ints", NV(x) *r = wbytes(bytearray::of_ints(ints_of(a[0].p))); NE},
    {"bytes.of_view", NV(x) *r = wbytes(bytes(std::string(bview(a[0]).view()))); NE},
    {"bytearray.of_view", NV(x) *r = wbytes(bytearray(std::string(bview(a[0]).view()))); NE},
    {"bytes.maketrans", NV(x) *r = wbytes(snakehead::bytes_maketrans(bview(a[0]), bview(a[1]))); NE},
    {"bytes.fromhex", NV(x) *r = wbytes(bytes::fromhex(as_str(a[0]))); NE},
    {"bytearray.fromhex", NV(x) *r = wbytes(bytearray::fromhex(as_str(a[0]))); NE},
    {"encode_utf8", NV(x) *r = wbytes(snakehead::encode_utf8(as_str(a[0]))); NE},
    {"encode_ascii", NV(x) *r = wbytes(snakehead::encode_ascii(as_str(a[0]))); NE},
    {"encode_latin1", NV(x) *r = wbytes(snakehead::encode_latin1(as_str(a[0]))); NE},
    {"encode_named", NV(x) *r = wbytes(snakehead::encode_named(as_str(a[0]), as_str(a[1]), as_str(a[2]))); NE},
    // UnicodeDecodeError's and UnicodeEncodeError's attributes (bytes.hpp)
    {"ue.encoding", NV(x) *r = of_str(snakehead::unicode_error_encoding(static_cast<UnicodeError*>(a[0].p))); NE},
    {"ue.reason", NV(x) *r = of_str(snakehead::unicode_error_reason(static_cast<UnicodeError*>(a[0].p))); NE},
    {"ue.start", NV(x) *r = wI(snakehead::unicode_error_start(static_cast<UnicodeError*>(a[0].p))); NE},
    {"ue.end", NV(x) *r = wI(snakehead::unicode_error_end(static_cast<UnicodeError*>(a[0].p))); NE},
    {"ue.decode_object", NV(x) *r = wbytes(snakehead::unicode_error_decode_object(static_cast<UnicodeError*>(a[0].p))); NE},
    {"ose.errno", NV(x) *r = ose_attribute(a, 0); NE},
    {"ose.strerror", NV(x) *r = ose_attribute(a, 1); NE},
    {"ose.filename", NV(x) *r = ose_attribute(a, 2); NE},
    {"ose.filename2", NV(x) *r = ose_attribute(a, 3); NE},
    {"ose.winerror", NV(x) *r = wI(snakehead::os_error_winerror(static_cast<BaseException*>(a[0].p))); NE},
    {"ue.encode_object", NV(x) *r = of_str(snakehead::unicode_error_encode_object(static_cast<UnicodeError*>(a[0].p))); NE},
    // array.array: the typecode of a new one first; the last argument flags the omitted ones, as "b."'s
    {"arr.new", NV(x) *r = wp(snakehead::detail::array_make(static_cast<char>(iv(a[0]).value()))); NE},
    {"arr.of_list", NV(x) *r = wp(snakehead::detail::array_make(static_cast<char>(iv(a[0]).value()))); on_array(*r, [&](auto b, auto) { b.extend(items_of(b, a[1].p)); }); NE},
    {"arr.of_bytes", NV(x) *r = wp(snakehead::detail::array_make(static_cast<char>(iv(a[0]).value()))); on_array(*r, [&](auto b, auto) { b.frombytes(bview(a[1])); }); NE},
    {"arr.of_array", NV(x)
        *r = wp(snakehead::detail::array_make(static_cast<char>(iv(a[0]).value())));
        on_array(*r, [&](auto b, auto) { b.extend(decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p)).tolist()); }); NE},
    {"arr.len", NV(x) on_array(a[0], [&](auto b, auto) { *r = wI(b.size()); }); NE},
    {"arr.get", NV(x) on_array(a[0], [&](auto b, auto) { *r = element_word(b[iv(a[1])]); }); NE},
    {"arr.set", NV(x) on_array(a[0], [&](auto b, auto v) { b.set(iv(a[1]), v(a[2])); }); *r = wp(nullptr); NE},
    {"arr.append", NV(x) on_array(a[0], [&](auto b, auto v) { b.append(v(a[1])); }); *r = wp(nullptr); NE},
    {"arr.extend", NV(x) on_array(a[0], [&](auto b, auto) { b.extend(items_of(b, a[1].p)); }); *r = wp(nullptr); NE},
    {"arr.extend_ints", NV(x) snakehead::array<Int>::of_object(static_cast<ArrayObject*>(a[0].p)).extend(ints_of(a[1].p)); *r = wp(nullptr); NE},
    {"arr.extend_array", NV(x) on_array(a[0], [&](auto b, auto) { b.extend(decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p))); }); *r = wp(nullptr); NE},
    {"arr.insert", NV(x) on_array(a[0], [&](auto b, auto v) { b.insert(iv(a[1]), v(a[2])); }); *r = wp(nullptr); NE},
    {"arr.pop", NV(x) on_array(a[0], [&](auto b, auto) { *r = element_word(n > 2 ? b.pop(iv(a[1])) : b.pop()); }); NE},
    {"arr.remove", NV(x) on_array(a[0], [&](auto b, auto v) { b.remove(v(a[1])); }); *r = wp(nullptr); NE},
    {"arr.index", NV(x) on_array(a[0], [&](auto b, auto v) { *r = wI(b.index(v(a[1]), n > 3 ? iv(a[2]) : Int(0), n > 4 ? iv(a[3]) : Int(INT64_MAX))); }); NE},
    {"arr.count", NV(x) on_array(a[0], [&](auto b, auto v) { *r = wI(b.count(v(a[1]))); }); NE},
    {"arr.contains", NV(x) on_array(a[0], [&](auto b, auto v) { *r = wi(b.contains(v(a[1])) ? 1 : 0); }); NE},
    {"arr.reverse", NV(x) snakehead::detail::array_reverse(static_cast<ArrayObject*>(a[0].p)); *r = wp(nullptr); NE},
    {"arr.byteswap", NV(x) snakehead::detail::array_byteswap(static_cast<ArrayObject*>(a[0].p)); *r = wp(nullptr); NE},
    {"arr.clear", NV(x) on_array(a[0], [&](auto b, auto) { b.clear(); }); *r = wp(nullptr); NE},
    {"arr.tolist", NV(x) on_array(a[0], [&](auto b, auto) { *r = wp(b.tolist().object()); }); NE},
    {"arr.tobytes", NV(x) on_array(a[0], [&](auto b, auto) { *r = wbytes(b.tobytes()); }); NE},
    {"arr.frombytes", NV(x) on_array(a[0], [&](auto b, auto) { b.frombytes(bview(a[1])); }); *r = wp(nullptr); NE},
    {"arr.typecode", NV(x) on_array(a[0], [&](auto b, auto) { *r = of_str(b.typecode()); }); NE},
    {"arr.itemsize", NV(x) on_array(a[0], [&](auto b, auto) { *r = wI(b.itemsize()); }); NE},
    {"arr.slice", NV(x) on_array(a[0], [&](auto b, auto) { *r = wp((n > 4 ? b.slice(bnd(a, n, 1), bnd(a, n, 2), iv(a[3])) : b.slice(bnd(a, n, 1), bnd(a, n, 2))).object()); }); NE},
    {"arr.set_slice", NV(x)
        on_array(a[0], [&](auto b, auto) {
            const auto v = decltype(b)::of_object(static_cast<ArrayObject*>(a[n - 2].p));
            n > 5 ? b.set_slice(bnd(a, n, 1), bnd(a, n, 2), iv(a[3]), v) : b.set_slice(bnd(a, n, 1), bnd(a, n, 2), v);
        });
        *r = wp(nullptr); NE},
    {"arr.erase", NV(x) on_array(a[0], [&](auto b, auto) { b.erase(iv(a[1])); }); *r = wp(nullptr); NE},
    {"arr.erase_slice", NV(x)
        on_array(a[0], [&](auto b, auto) { n > 4 ? b.erase_slice(bnd(a, n, 1), bnd(a, n, 2), iv(a[3])) : b.erase_slice(bnd(a, n, 1), bnd(a, n, 2)); });
        *r = wp(nullptr); NE},
    {"arr.add", NV(x) on_array(a[0], [&](auto b, auto) { *r = wp((b + decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p))).object()); }); NE},
    {"arr.mul", NV(x) on_array(a[0], [&](auto b, auto) { *r = wp((b * iv(a[1])).object()); }); NE},
    {"arr.iadd", NV(x) on_array(a[0], [&](auto b, auto) { b += decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p)); }); *r = a[0]; NE},
    {"arr.imul", NV(x) on_array(a[0], [&](auto b, auto) { b *= iv(a[1]); }); *r = a[0]; NE},
    {"arr.eq", NV(x) on_array(a[0], [&](auto b, auto) { *r = wi(b.equals(decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p))) ? 1 : 0); }); NE},
    {"arr.ne", NV(x) on_array(a[0], [&](auto b, auto) { *r = wi(b.equals(decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p))) ? 0 : 1); }); NE},
    {"arr.lt", NV(x) on_array(a[0], [&](auto b, auto) { *r = wi(b < decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p)) ? 1 : 0); }); NE},
    {"arr.le", NV(x) on_array(a[0], [&](auto b, auto) { *r = wi(b <= decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p)) ? 1 : 0); }); NE},
    {"arr.gt", NV(x) on_array(a[0], [&](auto b, auto) { *r = wi(b > decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p)) ? 1 : 0); }); NE},
    {"arr.ge", NV(x) on_array(a[0], [&](auto b, auto) { *r = wi(b >= decltype(b)::of_object(static_cast<ArrayObject*>(a[1].p)) ? 1 : 0); }); NE},
    {"b.len", NV(x) *r = wI(static_cast<std::int64_t>(bview(a[0]).size)); NE},
    {"b.get", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b[iv(a[1])]); }); NE},
    {"b.set", NV(x) bytearray::of_object(static_cast<ByteArrayObject*>(a[0].p)).set(iv(a[1]), iv(a[2])); *r = wp(nullptr); NE},
    {"b.eq", NV(x) *r = wi(bview(a[0]).view() == bview(a[1]).view()); NE},
    {"b.cmp", NV(x) const int c = bview(a[0]).view().compare(bview(a[1]).view()); *r = wI(c < 0 ? -1 : c > 0 ? 1 : 0); NE},
    {"b.add", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(decltype(b)::from(std::string(b.view()) + std::string(bview(a[1]).view()))); }); NE},
    {"b.mul", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(b * iv(a[1])); }); NE},
    {"b.iadd", NV(x) bytearray::of_object(static_cast<ByteArrayObject*>(a[0].p)).extend(bview(a[1])); *r = a[0]; NE},
    {"b.imul", NV(x) bytearray b = bytearray::of_object(static_cast<ByteArrayObject*>(a[0].p)); b *= iv(a[1]); *r = a[0]; NE},
    {"b.decode_utf8", NV(x) on_bytes(a[0], [&](auto b) { *r = of_str(b.decode_utf8()); }); NE},
    {"b.decode_ascii", NV(x) on_bytes(a[0], [&](auto b) { *r = of_str(b.decode_ascii()); }); NE},
    {"b.decode_latin1", NV(x) on_bytes(a[0], [&](auto b) { *r = of_str(b.decode_latin1()); }); NE},
    {"b.decode_named", NV(x) on_bytes(a[0], [&](auto b) { *r = of_str(b.decode_named(as_str(a[1]), as_str(a[2]))); }); NE},
    {"b.hex", NV(x) on_bytes(a[0], [&](auto b) { *r = of_str(b.hex()); }); NE},
    {"b.find", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b.find(bview(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.find_i", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b.find(iv(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.index", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b.index(bview(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.index_i", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b.index(iv(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.count", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b.count(bview(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.count_i", NV(x) on_bytes(a[0], [&](auto b) { *r = wI(b.count(iv(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.contains", NV(x) on_bytes(a[0], [&](auto b) { *r = wi(b.contains(bview(a[1]))); }); NE},
    {"b.contains_i", NV(x) on_bytes(a[0], [&](auto b) { *r = wi(b.contains(iv(a[1]))); }); NE},
    {"b.startswith", NV(x) on_bytes(a[0], [&](auto b) { *r = wi(b.startswith(bview(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.endswith", NV(x) on_bytes(a[0], [&](auto b) { *r = wi(b.endswith(bview(a[1]), bnd(a, n, 2), bnd(a, n, 3))); }); NE},
    {"b.split", NV(x) on_bytes(a[0], [&](auto b) {
        *r = n <= 2 ? wparts(b.split()) : wparts(b.split(bview(a[1]), n > 3 ? iv(a[2]) : Int(-1))); }); NE},
    {"b.split_whitespace", NV(x) on_bytes(a[0], [&](auto b) { *r = wparts(b.split_whitespace(iv(a[1]))); }); NE},
    {"b.join", NV(x) on_bytes(a[0], [&](auto b) {
        const std::string sep(b.view());
        std::string s;
        const list<Object*> items = list_at<Object*>(a[1].p);
        for (std::int64_t i = 0; i < items.size().value(); i++) {
            if (i > 0)
                s += sep;
            s += std::string(bview(wp(items[Int(i)])).view());
        }
        *r = wbytes(decltype(b)::from(s)); }); NE},
    {"b.replace", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(b.replace(bview(a[1]), bview(a[2]), n > 4 ? iv(a[3]) : Int(-1))); }); NE},
    {"b.strip", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(n > 2 ? b.strip(bview(a[1])) : b.strip()); }); NE},
    {"b.lstrip", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(n > 2 ? b.lstrip(bview(a[1])) : b.lstrip()); }); NE},
    {"b.rstrip", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(n > 2 ? b.rstrip(bview(a[1])) : b.rstrip()); }); NE},
    {"b.translate", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(n > 3 ? b.translate(bview(a[1]), bview(a[2])) : b.translate(bview(a[1]))); }); NE},
    {"b.delete_bytes", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(b.delete_bytes(bview(a[1]))); }); NE},
    {"b.upper", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(b.upper()); }); NE},
    {"b.lower", NV(x) on_bytes(a[0], [&](auto b) { *r = wbytes(b.lower()); }); NE},
    {"b.slice", NV(x) on_bytes(a[0], [&](auto b) {
        *r = n <= 4 ? wbytes(b.slice(iv(a[1]), iv(a[2]))) : wbytes(b.slice(bnd(a, n, 1), bnd(a, n, 2), iv(a[3]))); }); NE},
    {"b.to_list", NV(x) on_bytes(a[0], [&](auto b) { *r = wp(b.to_list().object()); }); NE},
    {"b.append", NV(x) ba(a[0]).append(iv(a[1])); *r = wp(nullptr); NE},
    {"b.extend", NV(x) ba(a[0]).extend(bview(a[1])); *r = wp(nullptr); NE},
    {"b.extend_ints", NV(x) ba(a[0]).extend(ints_of(a[1].p)); *r = wp(nullptr); NE},
    {"b.pop", NV(x) *r = wI(n > 2 ? ba(a[0]).pop(iv(a[1])) : ba(a[0]).pop()); NE},
    {"b.erase", NV(x) ba(a[0]).erase(iv(a[1])); *r = wp(nullptr); NE},
    {"b.insert", NV(x) ba(a[0]).insert(iv(a[1]), iv(a[2])); *r = wp(nullptr); NE},
    {"b.remove", NV(x) ba(a[0]).remove(iv(a[1])); *r = wp(nullptr); NE},
    {"b.clear", NV(x) ba(a[0]).clear(); *r = wp(nullptr); NE},
    {"b.reverse", NV(x) ba(a[0]).reverse(); *r = wp(nullptr); NE},
    {"b.copy", NV(x) *r = wbytes(ba(a[0]).copy()); NE},
    {"binascii.hex_text", NV(x) *r = wbytes(snakehead::binascii::hex_text(as_bytes(a[0]))); NE},
    {"binascii.hex_data", NV(x) *r = wbytes(snakehead::binascii::hex_data(as_bytes(a[0]))); NE},
    {"binascii.qp_data", NV(x) *r = wbytes(snakehead::binascii::qp_data(as_bytes(a[0]), a[1].u != 0)); NE},
    {"binascii.qp_text", NV(x) *r = wbytes(snakehead::binascii::qp_text(as_bytes(a[0]), a[1].u != 0, a[2].u != 0, a[3].u != 0)); NE},
    {"binascii.base64_text", NV(x) *r = wbytes(snakehead::binascii::base64_text(as_bytes(a[0]), a[1].i != 0)); NE},
    {"binascii.base64_data", NV(x) *r = wbytes(snakehead::binascii::base64_data(as_bytes(a[0]))); NE},
    {"b.erase_slice", NV(x)
        if (n > 4)
            ba(a[0]).erase_slice(bnd(a, n, 1), bnd(a, n, 2), iv(a[3]));
        else
            ba(a[0]).erase_slice(bnd(a, n, 1), bnd(a, n, 2));
        *r = wp(nullptr); NE},
    {"b.set_slice", NV(x)
        if (n > 5)
            ba(a[0]).set_slice(bnd(a, n, 1), bnd(a, n, 2), iv(a[3]), bview(a[4]));
        else
            ba(a[0]).set_slice(bnd(a, n, 1), bnd(a, n, 2), bview(a[3]));
        *r = wp(nullptr); NE},
    {"str.chars", NV(x) *r = list_of_strs(as_str(a[0]).chars()); NE},
    {"str.upper", NV(x) *r = of_str(as_str(a[0]).upper()); NE},
    {"str.lower", NV(x) *r = of_str(as_str(a[0]).lower()); NE},
    {"str.strip", NV(x) *r = of_str(n > 1 ? as_str(a[0]).strip(as_str(a[1])) : as_str(a[0]).strip()); NE},
    {"str.lstrip", NV(x) *r = of_str(n > 1 ? as_str(a[0]).lstrip(as_str(a[1])) : as_str(a[0]).lstrip()); NE},
    {"str.rstrip", NV(x) *r = of_str(n > 1 ? as_str(a[0]).rstrip(as_str(a[1])) : as_str(a[0]).rstrip()); NE},
    {"str.split", NV(x) *r = list_of_strs(n > 2 ? as_str(a[0]).split(as_str(a[1]), iv(a[2])) : n > 1 ? as_str(a[0]).split(as_str(a[1])) : as_str(a[0]).split()); NE},
    {"str.join", NV(x) *r = of_str(as_str(a[0]).join(strs_of(a[1]))); NE},
    {"str.startswith", NV(x) *r = wi(as_str(a[0]).startswith(as_str(a[1]))); NE},
    {"flag.invert", NV(x)   // (v, the members' bits, an IntFlag)
        const std::int64_t v = iv(a[0]).value(), mask = iv(a[1]).value();
        *r = wi(a[2].i != 0 ? snakehead::flag_invert(v, mask) : v ^ mask); NE},
    {"flag.name_t", NV(x)   // a Flag value's .name: its name, or None (v, its type)
        const std::string name = flag_value_name(native_image, native_image->types[static_cast<std::uint32_t>(iv(a[n - 1]).value())], iv(a[0]).value());
        *r = name.empty() ? wp(nullptr) : of_str(str(name)); NE},
    {"flag.contains", NV(x) *r = wi((iv(a[0]).value() & iv(a[1]).value()) == iv(a[1]).value()); NE},
    {"flag.of", NV(x)   // Flag(value): (v, the members' bits, an IntFlag, the enum's name), enum_cpp.ml's
        const std::int64_t v = iv(a[0]).value(), mask = iv(a[1]).value();
        const bool int_flag = a[2].i != 0;
        if (int_flag ? v >= 0 : (v & ~mask) == 0) {
            *r = wi(v);
            return;
        }
        std::string message = "<flag '" + as_str(a[3]).text().substr(as_str(a[3]).text().rfind('.') + 1) + "'> invalid value " + std::to_string(v);
        if (!int_flag) {
            const auto length = [](std::int64_t x) {
                int k = 0;
                for (std::uint64_t m = x < 0 ? 0 - static_cast<std::uint64_t>(x) : static_cast<std::uint64_t>(x); m != 0; m >>= 1)
                    ++k;
                return k;
            };
            const auto bits = [&](std::int64_t x, int width) {
                const char sign = x < 0 ? '1' : '0';
                std::string digits;
                for (int k = length(x) - 1; k >= 0; --k)
                    digits += ((static_cast<std::uint64_t>(x) >> k) & 1) != 0 ? '1' : '0';
                if (static_cast<int>(digits.size()) < width)
                    digits.insert(0, static_cast<std::size_t>(width) - digits.size(), sign);
                return std::string("0b") + sign + ' ' + digits;
            };
            const int width = length(v) > length(mask) ? length(v) : length(mask);
            message += "\n    given " + bits(v, width) + "\n  allowed " + bits(mask, width);
        }
        raise_text<ValueError>(message.c_str()); NE},
    {"flag.members", NV(x)   // (v, its enum's members of one bit): those v has, a new list
        Object* out = new_list(K_I);
        const std::int64_t v = iv(a[0]).value();
        list_each(a[1].p, [&](Word m) {
            if ((iv(m).value() & v) == iv(m).value())
                list_append(out, m);
        });
        *r = wp(out); NE},
    {"int.from_bytes", NV(x) *r = wI(snakehead::int_from_bytes(bview(a[0]), as_str(a[1]), a[2].i != 0)); NE},
    {"int.to_bytes", NV(x) *r = wbytes(snakehead::int_to_bytes(iv(a[0]), iv(a[1]), as_str(a[2]), a[3].i != 0)); NE},
    {"int.bit_count", NV(x) *r = wI(snakehead::int_bit_count(iv(a[0]))); NE},
    {"int.bit_length", NV(x) *r = wI(snakehead::int_bit_length(iv(a[0]))); NE},
    {"bit_count", NV(x) *r = wi(__builtin_popcountll(static_cast<std::uint64_t>(iv(a[0]).value()))); NE},
    {"tuple.at", NV(x)   // (t, i, its length): negative from the end
        std::int64_t i = 0;
        if (!snakehead::detail::index_fits(iv(a[1]), i))
            return;   // (past 64 bits: raised)
        const std::int64_t len = iv(a[2]).value();
        if (i < 0)
            i += len;
        if (i < 0 || i >= len)
            return raise_text<IndexError>("tuple index out of range");
        *r = fields_of(a[0].p)[i]; NE},
    {"str.maketrans", NV(x) str_trans_native(0, a, n, r); NE},
    {"str.maketrans_d", NV(x) str_trans_native(1, a, n, r); NE},
    {"str.translate", NV(x) str_trans_native(2, a, n, r); NE},
    {"str.partition", NV(x) partition_native(a, r, false); NE},
    {"str.rpartition", NV(x) partition_native(a, r, true); NE},
    {"str.startswith_any", NV(x)   // (s, a tuple of strs, its length)
        bool hit = false;
        for (std::int64_t i = 0; i < iv(a[2]).value() && !hit; i++)
            hit = as_str(a[0]).startswith(as_str(fields_of(a[1].p)[i]));
        *r = wi(hit); NE},
    {"str.endswith_any", NV(x)
        bool hit = false;
        for (std::int64_t i = 0; i < iv(a[2]).value() && !hit; i++)
            hit = as_str(a[0]).endswith(as_str(fields_of(a[1].p)[i]));
        *r = wi(hit); NE},
    {"str.endswith", NV(x) *r = wi(as_str(a[0]).endswith(as_str(a[1]))); NE},
    {"str.find", NV(x) *r = wI(as_str(a[0]).find(as_str(a[1]))); NE},
    {"str.count", NV(x) *r = wI(as_str(a[0]).count(as_str(a[1]))); NE},
    {"str.replace", NV(x) *r = of_str(n > 3 ? as_str(a[0]).replace(as_str(a[1]), as_str(a[2]), iv(a[3])) : as_str(a[0]).replace(as_str(a[1]), as_str(a[2]))); NE},
    {"str.rfind", NV(x) *r = wI(as_str(a[0]).rfind(as_str(a[1]))); NE},
    {"str.index", NV(x) *r = wI(as_str(a[0]).index(as_str(a[1]))); NE},
    {"str.rindex", NV(x) *r = wI(as_str(a[0]).rindex(as_str(a[1]))); NE},
    {"str.removeprefix", NV(x) *r = of_str(as_str(a[0]).removeprefix(as_str(a[1]))); NE},
    {"str.removesuffix", NV(x) *r = of_str(as_str(a[0]).removesuffix(as_str(a[1]))); NE},
    {"str.expandtabs", NV(x) *r = of_str(n > 1 ? as_str(a[0]).expandtabs(iv(a[1])) : as_str(a[0]).expandtabs()); NE},
    {"str.rsplit", NV(x) *r = list_of_strs(n > 2 ? as_str(a[0]).rsplit(as_str(a[1]), iv(a[2])) : n > 1 ? as_str(a[0]).rsplit(as_str(a[1])) : as_str(a[0]).rsplit()); NE},
    {"str.isdigit", NV(x) *r = wi(as_str(a[0]).isdigit_()); NE},
    {"str.isalpha", NV(x) *r = wi(as_str(a[0]).isalpha_()); NE},
    {"str.isspace", NV(x) *r = wi(as_str(a[0]).isspace_()); NE},
    {"str.isupper", NV(x) *r = wi(as_str(a[0]).isupper_()); NE},
    {"str.islower", NV(x) *r = wi(as_str(a[0]).islower_()); NE},
    {"str.zfill", NV(x) *r = of_str(as_str(a[0]).zfill(iv(a[1]))); NE},
    {"str.ljust", NV(x) *r = of_str(n > 2 ? as_str(a[0]).ljust(iv(a[1]), as_str(a[2])) : as_str(a[0]).ljust(iv(a[1]))); NE},
    {"str.rjust", NV(x) *r = of_str(n > 2 ? as_str(a[0]).rjust(iv(a[1]), as_str(a[2])) : as_str(a[0]).rjust(iv(a[1]))); NE},
    {"str.center", NV(x) *r = of_str(n > 2 ? as_str(a[0]).center(iv(a[1]), as_str(a[2])) : as_str(a[0]).center(iv(a[1]))); NE},
    {"str.title", NV(x) *r = of_str(as_str(a[0]).title()); NE},
    {"str.capitalize", NV(x) *r = of_str(as_str(a[0]).capitalize()); NE},
    {"list.pop", NV(x) *r = visit_list(a[0].p, [&](auto l) { return to_w(n > 1 ? l.pop(iv(a[1])) : l.pop()); }); NE},
    {"dyn.bump", NV(x) dyn_bump(a[0], a[1], a[2]); *r = wp(nullptr); NE},
    {"dyn.has_vars", NV(x) *r = to_w(snakehead::dyn::has_vars(to_any(a[0]))); NE},
    {"dyn.note_vars", NV(x) snakehead::dyn::note_vars(to_any(a[0])); *r = wp(nullptr); NE},
    // (the VM's objects are not the runtime's: stdlib/_dyn_vars.py goes the general way)
    {"dyn.set_vars", NV(x) *r = to_w(false); NE},
    {"dyn.known_vars", NV(x) *r = wp(nullptr); NE},
    {"dyn.note_ordered", NV(x) *r = wp(nullptr); NE},
    {"dyn.module_is", NV(x) *r = to_w(snakehead::dyn::module_is(to_any(a[0]), as_str(a[1]))); NE},
    {"dyn.own_names", NV(x) *r = to_w(snakehead::dyn::own_names(to_any(a[0]))); NE},
    {"dyn.heap_down", NV(x) *r = wi(0); NE},   // (False, None: stdlib/_dyn_heapq.py and _dyn_itertools.py do it)
    {"dyn.heap_up", NV(x) *r = wi(0); NE},
    {"dyn.starmap", NV(x) *r = wp(nullptr); NE},
    {"dyn.chain", NV(x) *r = wp(nullptr); NE},
    {"dyn.zip_longest", NV(x) *r = wp(nullptr); NE},
    {"dyn.holds_list", NV(x) *r = to_w(holds_list_word(a[0], iv(a[1]))); NE},
    {"dyn.typed_list_of", NV(x) *r = typed_list_word(a[0], iv(a[1])); NE},
    {"list.words", NV(x) *r = wp(as_words(a[0].p)); NE},   // (a list[Any], for the native called next)
    {"dyn.hand", NV(x) *r = hand_word(a[0], iv(a[1])); NE},
    {"dyn.handed", NV(x) snakehead::handed_now = 0; *r = a[0]; NE},
    {"list.own", NV(x) if (a[0].p != nullptr) (void)snakehead::dyn::changing_typed(a[0].p); *r = wi(0); NE},
    {"list.erase", NV(x) visit_list(a[0].p, [&](auto l) { l.erase(iv(a[1])); }); *r = wi(0); NE},
    {"list.insert", NV(x)
        visit_list(a[0].p, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            l.insert(iv(a[1]), from_w<T>(a[2]));
        });
        *r = wi(0); NE},
    {"list.extend", NV(x)
        visit_list(a[0].p, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            if (plain_type(a[1].p) == &ListObject<T>::gc_type)
                l.extend(list_at<T>(a[1].p));
            else {   // (another kind: element by element)
                std::vector<Word> v;
                list_each(a[1].p, [&](Word w) { v.push_back(w); });
                for (const Word& w : v)
                    l.append(from_w<T>(w));
            }
        });
        *r = wi(0); NE},
    {"list.reverse", NV(x) visit_list(a[0].p, [](auto l) { l.reverse(); }); *r = wi(0); NE},
    {"list.clear", NV(x) visit_list(a[0].p, [](auto l) { l.clear(); }); *r = wi(0); NE},
    {"list.repeat", NV(x) *r = wp(visit_list(a[0].p, [&](auto l) -> Object* { return (l * iv(a[1])).object(); })); NE},
    {"list.fill", NV(x)   // [x] * n: x n times into the empty list just made (at once: one list, its items allocated once)
        visit_list(a[0].p, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            l.fill(iv(a[2]), from_w<T>(a[1]));
        });
        *r = wi(0); NE},
    {"list.irepeat", NV(x) visit_list(a[0].p, [&](auto l) { l *= iv(a[1]); }); *r = wi(0); NE},
    {"list.copy", NV(x) *r = wp(list_copy(a[0].p)); NE},
    {"list.sort_t", NV(x) sort_t(a[0].p, static_cast<std::uint32_t>(iv(a[n - 1]).value()), n > 2 && a[1].i != 0); *r = wi(0); NE},
    {"sorted_t", NV(x) Object* c = list_copy(a[0].p); sort_t(c, static_cast<std::uint32_t>(iv(a[n - 1]).value()), n > 2 && a[1].i != 0); *r = wp(c); NE},
    {"min_t", NV(x) *r = extreme_t(a[0].p, static_cast<std::uint32_t>(iv(a[1]).value()), false); NE},
    {"max_t", NV(x) *r = extreme_t(a[0].p, static_cast<std::uint32_t>(iv(a[1]).value()), true); NE},
    {"min_or_t", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : extreme_t(a[0].p, static_cast<std::uint32_t>(iv(a[n - 1]).value()), false); NE},
    {"max_or_t", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : extreme_t(a[0].p, static_cast<std::uint32_t>(iv(a[n - 1]).value()), true); NE},
    // jobs (dynamic.inc): an executor, a Future made (RuntimeError after shutdown), its value
    // or exception set, result() (what left the job raised again, each time), shutdown
    {"struct.snapshot", NV(x) *r = is_array(a[0].p) ? a[0] : wbytes(snakehead::structs::snapshot(ba(a[0]))); NE},
    {"struct.read_uint", NV(x) *r = wI(snakehead::structs::read_uint(bview(a[0]), iv(a[1]), iv(a[2]), a[3].i != 0)); NE},
    {"struct.read_int", NV(x) *r = wI(snakehead::structs::read_int(bview(a[0]), iv(a[1]), iv(a[2]), a[3].i != 0)); NE},
    {"struct.read_bool", NV(x) *r = wi(snakehead::structs::read_bool(bview(a[0]), iv(a[1])) ? 1 : 0); NE},
    {"struct.read_float", NV(x) *r = wf(snakehead::structs::read_float(bview(a[0]), iv(a[1]), iv(a[2]), a[3].i != 0)); NE},
    {"struct.read_bytes", NV(x) *r = wbytes(snakehead::structs::read_bytes(bview(a[0]), iv(a[1]), iv(a[2]))); NE},
    {"struct.read_pascal", NV(x) *r = wbytes(snakehead::structs::read_pascal(bview(a[0]), iv(a[1]), iv(a[2]))); NE},
    {"struct.write_int", NV(x) on_buffer(a[0], [&](auto b) { snakehead::structs::write_int(b, iv(a[1]), iv(a[2]), a[3].i != 0, iv(a[4])); }); *r = wp(nullptr); NE},
    {"struct.write_float", NV(x) on_buffer(a[0], [&](auto b) { snakehead::structs::write_float(b, iv(a[1]), iv(a[2]), a[3].i != 0, a[4].f); }); *r = wp(nullptr); NE},
    {"struct.write_bytes", NV(x) on_buffer(a[0], [&](auto b) { snakehead::structs::write_bytes(b, iv(a[1]), iv(a[2]), bview(a[3])); }); *r = wp(nullptr); NE},
    {"struct.write_pascal", NV(x) on_buffer(a[0], [&](auto b) { snakehead::structs::write_pascal(b, iv(a[1]), iv(a[2]), bview(a[3])); }); *r = wp(nullptr); NE},
    {"struct.byte_length", NV(x) *r = wI(snakehead::structs::byte_length(bview(a[0]))); NE},
    {"view.item", NV(x) *r = wI(snakehead::views::item(bytes::of_object(static_cast<BytesObject*>(a[0].p)), ba(a[1]), iv(a[2]), iv(a[3]), iv(a[4]), iv(a[5]))); NE},
    {"view.store", NV(x) *r = wi(snakehead::views::store(ba(a[0]), iv(a[1]), iv(a[2]), iv(a[3]), iv(a[4]), iv(a[5])) ? 1 : 0); NE},
    {"view.copied", NV(x) *r = wbytes(snakehead::views::copied(iv(a[0]), iv(a[1]))); NE},
    {"view.put", NV(x) snakehead::views::put(iv(a[0]), bytes::of_object(static_cast<BytesObject*>(a[1].p))); *r = wp(nullptr); NE},
    {"view.fill_from", NV(x) *r = wi(snakehead::views::fill_from(ba(a[0]), iv(a[1]), iv(a[2]), ba(a[3]), iv(a[4])) ? 1 : 0); NE},
    {"view.last_use", NV(x) *r = wi(snakehead::views::last_use(ba(a[0])) ? 1 : 0); NE},
    {"view.put_into", NV(x) *r = wi(snakehead::views::put_into(ba(a[0]), iv(a[1]), bytes::of_object(static_cast<BytesObject*>(a[2].p))) ? 1 : 0); NE},
    {"view.readers", NV(x) *r = wi(snakehead::views::wait_for_readers() ? 1 : 0); NE},
    {"view.word", NV(x) *r = wI(snakehead::views::word(bytes::of_object(static_cast<BytesObject*>(a[0].p)), ba(a[1]), iv(a[2]), iv(a[3]), iv(a[4]), iv(a[5]), iv(a[6]))); NE},
    {"view.word_there", NV(x) *r = wI(snakehead::views::word_there(bytes::of_object(static_cast<BytesObject*>(a[0].p)), ba(a[1]), iv(a[2]), iv(a[3]), iv(a[4]), iv(a[5]), iv(a[6]))); NE},
    {"view.store_word", NV(x) *r = wi(snakehead::views::store_word(ba(a[0]), iv(a[1]), iv(a[2]), iv(a[3]), iv(a[4]), iv(a[5]), iv(a[6])) ? 1 : 0); NE},
    {"struct.number", NV(x) *r = struct_number(a[0], iv(a[1]).value()); NE},
    {"struct.native_long", NV(x) *r = wI(snakehead::structs::native_long()); NE},
    {"struct.native_pointer", NV(x) *r = wI(snakehead::structs::native_pointer()); NE},
    {"random.seed", NV(x) snakehead::random::seed(iv(a[0])); *r = wp(nullptr); NE},
    {"random.random", NV(x) *r = wf(snakehead::random::random()); NE},
    {"random.word", NV(x) *r = wI(snakehead::random::word()); NE},
    {"random.entropy", NV(x) *r = wI(snakehead::random::entropy()); NE},
    {"decimal.product", NV(x) *r = of_str(snakehead::decimal::product(as_str(a[0]), as_str(a[1]))); NE},
    {"decimal.thread_number", NV(x) *r = wI(snakehead::decimal::thread_number()); NE},
    {"third_party_notices", NV(x) *r = of_str(snakehead::third_party_notices()); NE},
    // tracebacks (SPEC.md 4.2): the shared runtime's entries, added as an exception passes a frame
    {"exc.with_tb", NV(x) snakehead::with_traceback(static_cast<BaseException*>(a[0].p), static_cast<Traceback*>(a[1].p)); *r = a[0]; NE},
    {"exc.traceback", NV(x) *r = wp(snakehead::exception_traceback_read(static_cast<BaseException*>(a[0].p))); NE},
    {"tb.next", NV(x) *r = wp(snakehead::traceback_next(static_cast<Traceback*>(a[0].p))); NE},
    {"tb.lineno", NV(x) *r = wI(snakehead::traceback_lineno(static_cast<Traceback*>(a[0].p))); NE},
    {"tb.name", NV(x) *r = of_str(snakehead::traceback_name(static_cast<Traceback*>(a[0].p))); NE},
    {"tb.filename", NV(x) *r = of_str(snakehead::traceback_filename(static_cast<Traceback*>(a[0].p))); NE},
    {"tb.source", NV(x) *r = of_str(snakehead::traceback_source(static_cast<Traceback*>(a[0].p))); NE},
    {"tb.of", NV(x) *r = wp(snakehead::dyn::traceback_of(to_any(a[0]), a[1].i != 0)); NE},
    {"exc.type_name", NV(x) *r = of_str(snakehead::exception_type_name(static_cast<BaseException*>(a[0].p))); NE},
    {"exc.report_str", NV(x) *r = of_str(snakehead::exception_report_str(static_cast<BaseException*>(a[0].p))); NE},
    {"view.new", NV(x) *r = tview_new(a[0]); NE},
    {"view.dict", NV(x) *r = fields_of(a[0].p)[0]; NE},
    {"exec.new", NV(x) *r = executor_new(n > 0, n > 0 ? iv(a[0]).value() : 0); NE},
    {"job.new", NV(x) *r = job_new(a[0]); NE},
    {"job.set", NV(x) fields_of(a[0].p)[0] = wraw(1); shade_word(fields_of(a[0].p)[1] = a[1]); *r = wp(nullptr); NE},
    {"job.fail", NV(x) fields_of(a[0].p)[0] = wraw(2); shade_word(fields_of(a[0].p)[2] = a[1]); *r = wp(nullptr); NE},
    {"job.result", NV(x)
        Word* f = fields_of(a[0].p);
        if (f[0].i == 2) {
            snakehead::raise(static_cast<BaseException*>(f[2].p));
            *r = wp(nullptr);
        } else
            *r = f[1]; NE},
    {"job.done", NV(x) *r = wi(1); NE},
    {"exec.shutdown", NV(x) fields_of(a[0].p)[0] = wraw(1); *r = wp(nullptr); NE},
    // a typed list's elements boxed (their type the last argument): a new list[Any]
    {"list.boxed_t", NV(x)
        const auto t = static_cast<std::uint32_t>(iv(a[1]).value());
        list<Word> out;
        for (std::int64_t i = 0; i < list_size(a[0].p); i++)
            out.append(box_as(list_get(a[0].p, i), native_image, t));
        *r = wp(out.object()); NE},
    {"min2_t", NV(x) *r = compare3(a[1], a[0], native_image, static_cast<std::uint32_t>(iv(a[2]).value())) < 0 ? a[1] : a[0]; NE},
    {"max2_t", NV(x) *r = compare3(a[0], a[1], native_image, static_cast<std::uint32_t>(iv(a[2]).value())) < 0 ? a[1] : a[0]; NE},
    {"list.sort_i", NV(x) sort_with(a[0].p, less_i, n > 1 && a[1].i != 0); *r = wi(0); NE},
    {"list.sort_f", NV(x) sort_with(a[0].p, less_f, n > 1 && a[1].i != 0); *r = wi(0); NE},
    {"list.sort_s", NV(x) sort_with(a[0].p, less_s, n > 1 && a[1].i != 0); *r = wi(0); NE},
    {"sorted_by_i", NV(x) Object* c = list_copy(a[0].p); sort_by(c, a[1], less_i, n > 2 && a[2].i != 0); *r = wp(c); NE},
    {"list.sort_by_i", NV(x) sort_by(a[0].p, a[1], less_i, n > 2 && a[2].i != 0); *r = wi(0); NE},
    {"min_by_i", NV(x) *r = extreme_by(a[0].p, a[1], less_i, false, n > 2 ? &a[2] : nullptr); NE},
    {"max_by_i", NV(x) *r = extreme_by(a[0].p, a[1], less_i, true, n > 2 ? &a[2] : nullptr); NE},
    {"sorted_by_f", NV(x) Object* c = list_copy(a[0].p); sort_by(c, a[1], less_f, n > 2 && a[2].i != 0); *r = wp(c); NE},
    {"list.sort_by_f", NV(x) sort_by(a[0].p, a[1], less_f, n > 2 && a[2].i != 0); *r = wi(0); NE},
    {"min_by_f", NV(x) *r = extreme_by(a[0].p, a[1], less_f, false, n > 2 ? &a[2] : nullptr); NE},
    {"max_by_f", NV(x) *r = extreme_by(a[0].p, a[1], less_f, true, n > 2 ? &a[2] : nullptr); NE},
    {"sorted_by_s", NV(x) Object* c = list_copy(a[0].p); sort_by(c, a[1], less_s, n > 2 && a[2].i != 0); *r = wp(c); NE},
    {"list.sort_by_s", NV(x) sort_by(a[0].p, a[1], less_s, n > 2 && a[2].i != 0); *r = wi(0); NE},
    {"list.sort_less", NV(x) sort_less(a[0].p, a[1], n > 2 && a[2].i != 0); *r = wi(0); NE},
    {"sorted_less", NV(x) Object* c = list_copy(a[0].p); sort_less(c, a[1], n > 2 && a[2].i != 0); *r = wp(c); NE},
    {"min_less", NV(x) *r = extreme_less(a[0].p, a[1], false, n > 2 ? &a[2] : nullptr); NE},
    {"max_less", NV(x) *r = extreme_less(a[0].p, a[1], true, n > 2 ? &a[2] : nullptr); NE},
    // (a key of a tuple's or a list's type: ORD's order, the type the last argument)
    {"sorted_by_t", NV(x)
        const std::uint32_t t = static_cast<std::uint32_t>(iv(a[n - 1]).value());
        const Image* im = native_image;
        Object* c = list_copy(a[0].p);
        sort_by(c, a[1], [&](const Word& x, const Word& y) { return compare3(x, y, im, t) < 0; }, n > 3 && a[2].i != 0);
        *r = wp(c); NE},
    {"list.sort_by_t", NV(x)
        const std::uint32_t t = static_cast<std::uint32_t>(iv(a[n - 1]).value());
        const Image* im = native_image;
        sort_by(a[0].p, a[1], [&](const Word& x, const Word& y) { return compare3(x, y, im, t) < 0; }, n > 3 && a[2].i != 0);
        *r = wi(0); NE},
    {"min_by_t", NV(x)
        const std::uint32_t t = static_cast<std::uint32_t>(iv(a[n - 1]).value());
        const Image* im = native_image;
        *r = extreme_by(a[0].p, a[1], [&](const Word& x, const Word& y) { return compare3(x, y, im, t) < 0; }, false, n > 3 ? &a[2] : nullptr); NE},
    {"max_by_t", NV(x)
        const std::uint32_t t = static_cast<std::uint32_t>(iv(a[n - 1]).value());
        const Image* im = native_image;
        *r = extreme_by(a[0].p, a[1], [&](const Word& x, const Word& y) { return compare3(x, y, im, t) < 0; }, true, n > 3 ? &a[2] : nullptr); NE},
    {"min_by_s", NV(x) *r = extreme_by(a[0].p, a[1], less_s, false, n > 2 ? &a[2] : nullptr); NE},
    {"max_by_s", NV(x) *r = extreme_by(a[0].p, a[1], less_s, true, n > 2 ? &a[2] : nullptr); NE},
    {"sorted_i", NV(x) Object* c = list_copy(a[0].p); sort_with(c, less_i, n > 1 && a[1].i != 0); *r = wp(c); NE},
    {"sorted_f", NV(x) Object* c = list_copy(a[0].p); sort_with(c, less_f, n > 1 && a[1].i != 0); *r = wp(c); NE},
    {"sorted_s", NV(x) Object* c = list_copy(a[0].p); sort_with(c, less_s, n > 1 && a[1].i != 0); *r = wp(c); NE},
    // a list of ints or floats is the runtime's own list<Int> or list<double>: its sum is the C++
    // path's (list_fsum adds as CPython does, with compensation)
    {"sum_i", NV(x)
        Int start = n > 1 ? iv(a[1]) : Int(0);
        if (plain_type(a[0].p) == &ListObject<Int>::gc_type)
            *r = wI(list_sum(list_at<Int>(a[0].p), start));
        else {
            list_each(a[0].p, [&](Word w) { start = start + iv(w); });
            *r = wI(start);
        }
        NE},
    {"sum_f", NV(x)
        const double start = n > 1 ? a[1].f : 0.0;
        if (plain_type(a[0].p) == &ListObject<double>::gc_type)
            *r = wf(list_fsum(list_at<double>(a[0].p), start));
        else {
            double s = start;
            list_each(a[0].p, [&](Word w) { s += w.f; });
            *r = wf(s);
        }
        NE},
    {"min_i", NV(x) *r = list_extreme(a[0].p, less_i, false, "min() iterable argument is empty"); NE},
    {"max_i", NV(x) *r = list_extreme(a[0].p, less_i, true, "max() iterable argument is empty"); NE},
    {"min_f", NV(x) *r = list_extreme(a[0].p, less_f, false, "min() iterable argument is empty"); NE},
    {"max_f", NV(x) *r = list_extreme(a[0].p, less_f, true, "max() iterable argument is empty"); NE},
    {"min_or_i", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : list_extreme(a[0].p, less_i, false, ""); NE},
    {"max_or_i", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : list_extreme(a[0].p, less_i, true, ""); NE},
    {"min_or_f", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : list_extreme(a[0].p, less_f, false, ""); NE},
    {"max_or_f", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : list_extreme(a[0].p, less_f, true, ""); NE},
    {"min_or_s", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : list_extreme(a[0].p, less_s, false, ""); NE},
    {"max_or_s", NV(x) *r = list_size(a[0].p) == 0 ? a[1] : list_extreme(a[0].p, less_s, true, ""); NE},
    {"list.as_floats", NV(x)   // a list of ints or bools as one of floats (math.fsum's argument)
        visit_list(a[0].p, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            if constexpr (std::is_same_v<T, Int> || std::is_same_v<T, bool>)
                *r = wp(snakehead::list_as_floats(l).object());
            else
                *r = a[0];
        });
        NE},
    {"min2_i", NV(x) *r = iv(a[1]) < iv(a[0]) ? a[1] : a[0]; NE},
    {"max2_i", NV(x) *r = iv(a[0]) < iv(a[1]) ? a[1] : a[0]; NE},
    {"min2_f", NV(x) *r = a[1].f < a[0].f ? a[1] : a[0]; NE},   // (min_of: b < a ? b : a, as CPython keeps a nan first)
    {"max2_f", NV(x) *r = a[0].f < a[1].f ? a[1] : a[0]; NE},
    {"min_s", NV(x) *r = list_extreme(a[0].p, less_s, false, "min() iterable argument is empty"); NE},
    {"max_s", NV(x) *r = list_extreme(a[0].p, less_s, true, "max() iterable argument is empty"); NE},
    {"min2_s", NV(x) *r = !(as_str(a[1]) < as_str(a[0])) ? a[0] : a[1]; NE},
    {"max2_s", NV(x) *r = !(as_str(a[0]) < as_str(a[1])) ? a[0] : a[1]; NE},
    {"str.swapcase", NV(x) *r = of_str(as_str(a[0]).swapcase()); NE},
    {"str.split_whitespace", NV(x) *r = list_of_strs(as_str(a[0]).split_whitespace(iv(a[1]), n > 2 && a[2].i != 0)); NE},
    {"str.splitlines", NV(x) *r = list_of_strs(as_str(a[0]).splitlines(n > 1 && a[1].i != 0)); NE},
    {"math.gcd2", NV(x) *r = wI(snakehead::math::gcd2(iv(a[0]), iv(a[1]))); NE},
    {"math.floor", NV(x) *r = wI(snakehead::math::floor(a[0].f)); NE},
    {"math.ceil", NV(x) *r = wI(snakehead::math::ceil(a[0].f)); NE},
    {"math.trunc", NV(x) *r = wI(snakehead::math::trunc(a[0].f)); NE},
    {"math.sqrt", NV(x) *r = wf(snakehead::math::sqrt(a[0].f)); NE},
    {"math.nextafter_steps", NV(x) *r = wf(snakehead::math::nextafter_steps(a[0].f, a[1].f, iv(a[2]))); NE},
    {"math.erf", NV(x) *r = wf(snakehead::math::erf(a[0].f)); NE},
    {"math.erfc", NV(x) *r = wf(snakehead::math::erfc(a[0].f)); NE},
    {"math.fabs", NV(x) *r = wf(snakehead::math::fabs(a[0].f)); NE},
    {"math.ldexp", NV(x) *r = wf(snakehead::math::ldexp(a[0].f, iv(a[1]))); NE},
    {"math.frexp_mantissa", NV(x) *r = wf(snakehead::math::frexp_mantissa(a[0].f)); NE},
    {"math.frexp_exponent", NV(x) *r = wI(snakehead::math::frexp_exponent(a[0].f)); NE},
    {"math.modf_fraction", NV(x) *r = wf(snakehead::math::modf_fraction(a[0].f)); NE},
    {"math.modf_integer", NV(x) *r = wf(snakehead::math::modf_integer(a[0].f)); NE},
    {"math.isnan", NV(x) *r = wi(snakehead::math::isnan(a[0].f) ? 1 : 0); NE},
    {"math.isinf", NV(x) *r = wi(snakehead::math::isinf(a[0].f) ? 1 : 0); NE},
    {"math.isfinite", NV(x) *r = wi(snakehead::math::isfinite(a[0].f) ? 1 : 0); NE},
    {"math.nextafter", NV(x) *r = wf(snakehead::math::nextafter(a[0].f, a[1].f)); NE},
    {"math.ulp", NV(x) *r = wf(snakehead::math::ulp(a[0].f)); NE},
    {"math.atan2", NV(x) *r = wf(snakehead::math::atan2(a[0].f, a[1].f)); NE},
    {"math.copysign", NV(x) *r = wf(snakehead::math::copysign(a[0].f, a[1].f)); NE},
    {"math.fma", NV(x) *r = wf(snakehead::math::fma(a[0].f, a[1].f, a[2].f)); NE},
    {"re.lower", NV(x) *r = wI(snakehead::re::lower(iv(a[0]))); NE},
    // (an Any that holds a text is the word of its object)
    {"re.text_of_str", NV(x) *r = a[0]; NE},
    {"re.text_of_bytes", NV(x) *r = a[0]; NE},
    {"re.str_start", NV(x) *r = wi(snakehead::re::str_start()); NE},
    {"re.bytes_start", NV(x) *r = wi(snakehead::re::bytes_start()); NE},
    {"re.load", NV(x) *r = wi(snakehead::re::load(re_text(a[0]), iv(a[1]).value())); NE},
    {"re.code_at", NV(x) *r = wi(snakehead::re::code_at(re_text(a[0]), iv(a[1]).value())); NE},
    {"re.after", NV(x) *r = wi(snakehead::re::after(re_text(a[0]), iv(a[1]).value())); NE},
    {"re.before", NV(x) *r = wi(snakehead::re::before(re_text(a[0]), iv(a[1]).value())); NE},
    {"re.flag", NV(x) *r = wi(snakehead::re::flag(as_bytes(a[0]), iv(a[1]).value()) ? 1 : 0); NE},
    {"re.span", NV(x) *r = wi(snakehead::re::span(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), as_bytes(a[3]))); NE},
    {"re.skip", NV(x) *r = wi(snakehead::re::skip(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), as_bytes(a[3]))); NE},
    {"re.find_byte", NV(x) *r = wi(snakehead::re::find_byte(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), iv(a[3]).value())); NE},
    {"re.rfind_byte", NV(x) *r = wi(snakehead::re::rfind_byte(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), iv(a[3]).value())); NE},
    {"re.has_at", NV(x) *r = wi(snakehead::re::has_at(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), as_bytes(a[3])) ? 1 : 0); NE},
    {"re.find_part", NV(x) *r = wi(snakehead::re::find_part(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), as_bytes(a[3]))); NE},
    {"re.find_heads", NV(x) *r = wi(snakehead::re::find_heads(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), as_bytes(a[3]), iv(a[4]).value())); NE},
    {"re.same_bytes", NV(x) *r = wi(snakehead::re::same_bytes(re_text(a[0]), iv(a[1]).value(), iv(a[2]).value(), iv(a[3]).value()) ? 1 : 0); NE},
    {"re.in_category", NV(x) *r = wi(snakehead::re::in_category(iv(a[0]).value(), iv(a[1]).value()) ? 1 : 0); NE},
    {"re.lower_char", NV(x) *r = wi(snakehead::re::lower_char(iv(a[0]).value())); NE},
    {"re.upper_char", NV(x) *r = wi(snakehead::re::upper_char(iv(a[0]).value())); NE},
    {"re.offset_of_index", NV(x) *r = wi(snakehead::re::offset_of_index(as_str(a[0]), iv(a[1]).value())); NE},
    {"re.index_of_offset", NV(x) *r = wi(snakehead::re::index_of_offset(as_str(a[0]), iv(a[1]).value())); NE},
    {"re.poll", NV(x) snakehead::re::poll(); *r = wp(nullptr); NE},
    {"re.str_size", NV(x) *r = wi(snakehead::re::str_size(as_str(a[0]))); NE},
    {"re.part_of", NV(x) *r = of_str(snakehead::re::part_of(as_str(a[0]), iv(a[1]).value(), iv(a[2]).value())); NE},
    {"re.byte_or_none", NV(x) *r = wi(snakehead::re::byte_or_none(as_str(a[0]), iv(a[1]).value())); NE},
    {"re.json_name", NV(x) *r = of_str(snakehead::re::json_name(as_str(a[0]), iv(a[1]).value(), iv(a[2]).value(), list<Object*>::of_object(static_cast<ListObject<Object*>*>(a[3].p)))); NE},
    {"re.json_place", NV(x) *r = wi(snakehead::re::json_place(as_str(a[0]), iv(a[1]).value(), iv(a[2]).value(), list<Object*>::of_object(static_cast<ListObject<Object*>*>(a[3].p)))); NE},
    {"re.json_is_name", NV(x) *r = wi(snakehead::re::json_is_name(as_str(a[0]), iv(a[1]).value(), as_str(a[2])) ? 1 : 0); NE},
    {"re.json_room", NV(x) (void)a; *r = wp(nullptr); NE},
    {"re.json_put", NV(x) snakehead::re::json_put(ba(a[0]), as_str(a[1])); *r = wp(nullptr); NE},
    {"re.json_quote", NV(x) snakehead::re::json_quote(ba(a[0]), as_str(a[1]), a[2].i != 0); *r = wp(nullptr); NE},
    {"re.json_text", NV(x) *r = of_str(snakehead::re::json_text(ba(a[0]))); NE},
    {"re.xml_plain", NV(x) *r = wi(snakehead::re::xml_plain(as_str(a[0]), a[1].i != 0) ? 1 : 0); NE},
    {"re.json_plain_end", NV(x) *r = wi(snakehead::re::json_plain_end(as_str(a[0]), iv(a[1]).value(), a[2].i != 0)); NE},
    {"re.iscased", NV(x) *r = wi(snakehead::re::iscased(iv(a[0])) ? 1 : 0); NE},
    {"time.perf_counter", NV(x) *r = wf(snakehead::time::perf_counter()); NE},
    {"time.perf_counter_ns", NV(x) *r = wI(snakehead::time::perf_counter_ns()); NE},
    {"time.time", NV(x) *r = wf(snakehead::time::time()); NE},
    {"time.time_ns", NV(x) *r = wI(snakehead::time::time_ns()); NE},
    // snakehead.log (runtime/include/snakehead/log.hpp)
    {"log.on", NV(x) *r = wi(as_str(a[0]).size() == Int(0) ? snakehead::log::wanted_of_any(iv(a[1])) : snakehead::log::wanted(as_str(a[0]), iv(a[1]))); NE},
    {"log.wanted", NV(x) *r = wi(snakehead::log::wanted(as_str(a[0]), iv(a[1]))); NE},
    {"log.emit", NV(x) log_native(0, a, n, r); NE},
    {"log.emit_bound", NV(x) log_native(1, a, n, r); NE},
    {"log.converted", NV(x) log_native(2, a, n, r); NE},
    {"log.clean", NV(x) log_native(3, a, n, r); NE},
    {"log.set_values", NV(x) log_native(4, a, n, r); NE},
    {"log.write", NV(x) log_native(5, a, n, r); NE},
    {"log.format", NV(x) log_native(6, a, n, r); NE},
    {"log.set_level", NV(x) snakehead::log::set_level(iv(a[0])); *r = wp(nullptr); NE},
    {"log.set_levels", NV(x) snakehead::log::set_levels(as_str(a[0])); *r = wp(nullptr); NE},
    {"log.set_redact", NV(x) snakehead::log::set_redact(as_str(a[0])); *r = wp(nullptr); NE},
    {"log.plan", NV(x) *r = wI(snakehead::log::plan(iv(a[0]), iv(a[1]), a[2].i != 0, a[3].i != 0)); NE},
    {"log.file_plan", NV(x) *r = wI(snakehead::log::file_plan(as_str(a[0]), a[1].i != 0, iv(a[2]), iv(a[3]))); NE},
    {"log.error_text", NV(x) *r = of_str(snakehead::log::error_text(iv(a[0]))); NE},
    {"log.tee_plan", NV(x) *r = wI(snakehead::log::tee_plan(as_str(a[0]))); NE},
    {"log.set_route", NV(x) snakehead::log::set_route(iv(a[0]), iv(a[1])); *r = wp(nullptr); NE},
    {"log.push_route", NV(x) snakehead::log::push_route(iv(a[0]), iv(a[1])); *r = wp(nullptr); NE},
    {"log.pop_route", NV(x) snakehead::log::pop_route(); *r = wp(nullptr); NE},
    {"log.enter_sink", NV(x) *r = wi(snakehead::log::enter_sink() ? 1 : 0); NE},
    {"log.leave_sink", NV(x) snakehead::log::leave_sink(); *r = wp(nullptr); NE},
    {"log.complain", NV(x) snakehead::log::complain(iv(a[0]), as_str(a[1])); *r = wp(nullptr); NE},
    {"log.same_function", NV(x) *r = wi(a[0].p == a[1].p); NE},
    {"log.set_deliver", NV(x) *r = wp(nullptr); NE},   // (a host's own records reach the built-in sinks alone here)
    {"log.now", NV(x) *r = wI(snakehead::log::now()); NE},
    {"log.thread", NV(x) *r = wI(snakehead::log::thread()); NE},
    {"types.attributes", NV(x) *r = function_attributes(a[0]); NE},
    {"types.about", NV(x) *r = types_about(a[0]); NE},
    {"pickle.classes", NV(x) *r = pickle_classes(); NE},
    {"pickle.blank", NV(x) *r = pickle_blank(a[0]); NE},
    {"pickle.facts", NV(x) *r = pickle_facts(a[0]); NE},
    {"pickle.plain_dumps", NV(x) *r = pickle_plain_dumps(a[0], iv(a[1]), as_str(a[2])); NE},
    {"pickle.plain_loads", NV(x) *r = pickle_plain_loads(as_bytes(a[0]), as_str(a[1])); NE},
#if SNAKEHEAD_VM_LOADING
    {"import.module", NV(x) *r = import_module(as_str(a[0]).text(), false); NE},
    {"import.first", NV(x) *r = import_module(as_str(a[0]).text(), true); NE},
    {"import.from", NV(x) *r = import_from(as_str(a[0]).text(), as_str(a[1]).text()); NE},
    {"import.path", NV(x) *r = wp(search_path()); NE},
#if SNAKEHEAD_VM_BORDER
    {"import.provide", NV(x) provide_module(as_str(a[0]), as_str(a[1]), over(a[2]), over(a[3])); *r = wp(nullptr); NE},
#else
    {"import.provide", NV(x) provide_module(as_str(a[0]), as_str(a[1]), a[2], a[3]); *r = wp(nullptr); NE},
#endif
    {"import.derivable", NV(x) derivable_classes(as_str(a[0]), as_str(a[1]), a[2]); *r = wp(nullptr); NE},
    {"import.derive", NV(x) *r = derive_class(a[0], a[1], as_str(a[2]).text(), as_str(a[3]).text()); NE},
    {"import.above", NV(x) *r = above_get(a[0], a[1], as_str(a[2]).text()); NE},
    {"import.above_call", NV(x) *r = above_call(a[0], a[1], as_str(a[2]).text(), a[3], a[4]); NE},
    {"import.over", NV(x) *r = over_member(a[0], as_str(a[1]).view()); NE},
    {"import.over_value", NV(x) *r = over_value(a[0].p, as_str(a[1]).view(), a[2]); NE},
    {"import.plain_repr", NV(x) *r = of_str(str(std::string_view(plain_object_text(a[0].p)))); NE},
    {"import.keep", NV(x) *r = wp(nullptr); NE},
    {"import.same", NV(x) *r = a[0]; NE},
    {"import.star", NV(x) import_star(as_str(a[0]).text(), as_str(a[1]).text()); *r = wp(nullptr); NE},
    {"import.star_has", NV(x) *r = wi(star_has(as_str(a[0]).text(), as_str(a[1]).text()) ? 1 : 0); NE},
    {"import.refused", NV(x) *r = of_str(snakehead::loading::refused()); NE},
#endif
    {"heap.live_bytes", NV(x) *r = wI(snakehead::heap::live_bytes()); NE},
    {"heap.used_bytes", NV(x) *r = wI(snakehead::heap::used_bytes()); NE},
    {"heap.collections", NV(x) *r = wI(snakehead::heap::collections()); NE},
    {"heap.shared_bytes", NV(x) *r = wI(snakehead::heap::shared_bytes()); NE},
    {"heap.shared_collections", NV(x) *r = wI(snakehead::heap::shared_collections()); NE},
    {"heap.last_pause", NV(x) *r = wf(snakehead::heap::last_pause()); NE},
    {"heap.longest_pause", NV(x) *r = wf(snakehead::heap::longest_pause()); NE},
    {"heap.hold", NV(x) snakehead::heap::hold(a[0].u != 0); *r = wp(nullptr); NE},
    {"heap.held", NV(x) *r = wi(snakehead::heap::held() ? 1 : 0); NE},
    // (what the VM holds is in its registers, which are roots)
    {"heap.collect", NV(x)
        {
            const snakehead::detail::PauseTimer pause;
            // (the registers from a call's own on hold what earlier calls left there: a dropped generator, maybe)
            for (Word* w = a; w < regs_used; w++)
                w->u = 0;
            scrub_stack();
            collect_now(true);
        }
        close_dropped_now();   // (a generator dropped inside a try or a with: its cleanups run here)
        snakehead::detail::run_cleanups(false);
        *r = wp(nullptr); NE},
    {"at_exit", NV(x) exit_work = a[0]; *r = wp(nullptr); NE},
    {"heap.freeze", NV(x)
        {
            const snakehead::detail::PauseTimer pause;
            collect_now();
        }
        snakehead::detail::run_cleanups(false);
        snakehead::heap::keep_frozen();
        *r = wp(nullptr); NE},
    {"heap.unfreeze", NV(x) snakehead::heap::unfreeze(); *r = wp(nullptr); NE},
    {"heap.frozen", NV(x) *r = wI(snakehead::heap::frozen()); NE},
    {"heap.collect_for", NV(x)
        const Int us = iv(a[0]);
        if (us > Int(0)) {
            const snakehead::detail::PauseTimer pause;
            (void)snakehead::gc::collect_within((us < Int(1000000000) ? us.value() : 1000000000) * 1000);
            snakehead::detail::run_cleanups(false);
        }
        *r = wi(snakehead::detail::collecting() ? 0 : 1); NE},
    {"time.local_offset", NV(x) *r = wI(snakehead::time::local_offset(iv(a[0]))); NE},
    {"time.local_name", NV(x) *r = of_str(snakehead::time::local_name_of(iv(a[0]))); NE},
    {"time.sleep", NV(x) sleep_float(a[0].f); *r = wp(nullptr); NE},
#if SNAKEHEAD_VM_THREADS
    // threading's (stdlib/threading.py; threads.inc)
    {"threading.at_end", NV(x) at_end_work = a[0]; *r = wp(nullptr); NE},
    {"threading.claim", NV(x) *r = wi(claim_file(a[0])); NE},
    {"threading.claim_now", NV(x) *r = wi(claim_file_now(a[0])); NE},
    {"threading.get_ident", NV(x) *r = wi(thread_number()); NE},
    {"threading.import_begin", NV(x) *r = wi(import_begins(as_str_text(a[0]))); NE},
    {"threading.import_end", NV(x) import_ends(as_str_text(a[0]), a[1].i != 0); *r = wp(nullptr); NE},
    {"threading.lock_acquire", NV(x) *r = wi(take_lock(wait_word(a[0], "_state"), a[1].i != 0, a[2].f, true)); NE},
    {"threading.lock_locked", NV(x) *r = wi(!is_zero(wait_word(a[0], "_state"))); NE},
    {"threading.lock_release", NV(x) let_go(wait_word(a[0], "_state")); *r = wp(nullptr); NE},
    {"threading.lock_restore", NV(x) (void)take_lock(wait_word(a[0], "_state"), true, -1.0, false); *r = wp(nullptr); NE},
    {"threading.thread_done", NV(x) *r = wi(!is_zero(wait_word(a[0], "_done"))); NE},
    {"threading.thread_join", NV(x) *r = wi(join_thread(a[0], a[1].f)); NE},
    {"threading.thread_start", NV(x) start_thread(a[0], a[1], a[2]); *r = wp(nullptr); NE},
    {"threading.unclaim", NV(x) unclaim_file(a[0]); *r = wp(nullptr); NE},
    {"threading.unclaim_now", NV(x) unclaim_file_now(a[0]); *r = wp(nullptr); NE},
    {"threading.usable_cores", NV(x) *r = wi(std::max(1u, std::thread::hardware_concurrency())); NE},
#endif
    // time.sleep(secs) of an int | float (an Any word)
    {"time.sleep_any", NV(x)
        const snakehead::Any v = to_any(a[0]);
        if (v.kind() == Kind::Int)
            v.int_value().is_small() && v.int_value().value() < 1000000000 ? sleep_float(static_cast<double>(v.int_value().value()))
                                                                          : snakehead::time::sleep_int(v.int_value());
        else
            sleep_float(v.float_value());
        *r = wp(nullptr); NE},
    {"math.c_hypot", NV(x) *r = wf(snakehead::math::c_hypot(a[0].f, a[1].f)); NE},
    {"math.hypot2", NV(x) *r = wf(snakehead::math::hypot2(a[0].f, a[1].f)); NE},
    {"math.hypot3", NV(x) *r = wf(snakehead::math::hypot3(a[0].f, a[1].f, a[2].f)); NE},
    {"math.vector_norm", NV(x) *r = wf(snakehead::math::vector_norm(floats_of(a[0].p), a[1].f, a[2].i != 0)); NE},
    {"round_f_digits", NV(x) *r = wf(snakehead::round_float_digits(a[0].f, iv(a[1]))); NE},
    {"pow_mod", NV(x) *r = wI(snakehead::pow_mod(iv(a[0]), iv(a[1]), iv(a[2]))); NE},
    {"round_i_digits", NV(x) *r = wI(snakehead::round_int_digits(iv(a[0]), iv(a[1]))); NE},
    // a TypedDict's keys (its "<keys>" list, core.hpp's KeyOrder): made, read, added, removed
    {"td.init", NV(x)
        Object* l = new_list(K_I);
        for (std::uint32_t i = 1; i < n; i++)
            list_at<Int>(l).append(iv(a[i]));
        shade_word(fields_of(a[0].p)[class_of(a[0].p)->keys_slot] = wp(l));
        *r = wp(nullptr); NE},
    {"td.has", NV(x) *r = wi(td_has(a[0].p, iv(a[1]).value())); NE},
    {"td.count", NV(x) *r = wI(list_size(td_keys(a[0].p))); NE},
    {"td.add", NV(x)
        if (!td_has(a[0].p, iv(a[1]).value()))
            list_at<Int>(td_keys(a[0].p)).append(iv(a[1]));
        *r = a[0]; NE},
    {"td.check", NV(x)
        if (!td_has(a[0].p, iv(a[1]).value()))
            snakehead::raise_missing_key(as_str(a[2]).text().c_str());
        *r = a[0]; NE},
    {"td.del", NV(x)
        list<Int> l = list_at<Int>(td_keys(a[0].p));
        bool found = false;
        for (std::int64_t i = 0; i < l.size().value() && !found; i++)
            if (l[Int(i)].value() == iv(a[1]).value()) {
                l.pop(Int(i));
                found = true;
            }
        if (!found)
            snakehead::raise_missing_key(as_str(a[2]).text().c_str());
        *r = wp(nullptr); NE},
    {"exc.notes", NV(x)
        *r = notes_of(static_cast<BaseException*>(a[0].p)); NE},
    {"percent_chr", NV(x) *r = of_str(snakehead::percent_chr(iv(a[0]))); NE},
    {"exc.add_note", NV(x) snakehead::exception_add_note(static_cast<BaseException*>(a[0].p), as_str(a[1])); *r = wp(nullptr); NE},
    // id(x) of an object: its identity number (moving collectors keep it)
    {"id", NV(x) *r = wI(snakehead::id_number(object_of_list(a[0].p))); NE},
    {"math.exp", NV(x) *r = wf(snakehead::math::exp(a[0].f)); NE},
    {"math.exp2", NV(x) *r = wf(snakehead::math::exp2(a[0].f)); NE},
    {"math.expm1", NV(x) *r = wf(snakehead::math::expm1(a[0].f)); NE},
    {"math.log", NV(x) *r = wf(snakehead::math::log(a[0].f)); NE},
    {"math.log2", NV(x) *r = wf(snakehead::math::log2(a[0].f)); NE},
    {"math.log10", NV(x) *r = wf(snakehead::math::log10(a[0].f)); NE},
    {"math.log1p", NV(x) *r = wf(snakehead::math::log1p(a[0].f)); NE},
    {"math.sin", NV(x) *r = wf(snakehead::math::sin(a[0].f)); NE},
    {"math.cos", NV(x) *r = wf(snakehead::math::cos(a[0].f)); NE},
    {"math.tan", NV(x) *r = wf(snakehead::math::tan(a[0].f)); NE},
    {"math.asin", NV(x) *r = wf(snakehead::math::asin(a[0].f)); NE},
    {"math.acos", NV(x) *r = wf(snakehead::math::acos(a[0].f)); NE},
    {"math.atan", NV(x) *r = wf(snakehead::math::atan(a[0].f)); NE},
    {"math.sinh", NV(x) *r = wf(snakehead::math::sinh(a[0].f)); NE},
    {"math.cosh", NV(x) *r = wf(snakehead::math::cosh(a[0].f)); NE},
    {"math.tanh", NV(x) *r = wf(snakehead::math::tanh(a[0].f)); NE},
    {"math.asinh", NV(x) *r = wf(snakehead::math::asinh(a[0].f)); NE},
    {"math.acosh", NV(x) *r = wf(snakehead::math::acosh(a[0].f)); NE},
    {"math.atanh", NV(x) *r = wf(snakehead::math::atanh(a[0].f)); NE},
    {"math.cbrt", NV(x) *r = wf(snakehead::math::cbrt(a[0].f)); NE},
    {"math.gamma", NV(x) *r = wf(snakehead::math::gamma(a[0].f)); NE},
    {"math.lgamma", NV(x) *r = wf(snakehead::math::lgamma(a[0].f)); NE},
    {"math.fmod", NV(x) *r = wf(snakehead::math::fmod(a[0].f, a[1].f)); NE},
    {"math.remainder", NV(x) *r = wf(snakehead::math::remainder(a[0].f, a[1].f)); NE},
    {"math.pow", NV(x) *r = wf(snakehead::math::pow(a[0].f, a[1].f)); NE},
    {"str.isdecimal", NV(x) *r = wi(as_str(a[0]).isdecimal_()); NE},
    {"str.isnumeric", NV(x) *r = wi(as_str(a[0]).isnumeric_()); NE},
    {"str.digits_at", NV(x) *r = wI(snakehead::digits_at(as_str(a[0]), iv(a[1]), iv(a[2]))); NE},
    {"str.posix_normpath", NV(x) *r = of_str(snakehead::posix_normpath(as_str(a[0]))); NE},
    {"bytes.give_back", NV(x) *r = wp(nullptr); NE},   // (left to the collector)
    {"bytes.put", NV(x) snakehead::put_bytes(ba(a[0]), as_bytes(a[1]), iv(a[2]), iv(a[3])); *r = wp(nullptr); NE},
    {"bytes.of_ascii", NV(x) *r = wp(nullptr); NE},   // (none: the caller encodes it)
    {"bytes.unset", NV(x) *r = wbytes(snakehead::unset_bytes(iv(a[0]))); NE},
    {"str.isalnum", NV(x) *r = wi(as_str(a[0]).isalnum_()); NE},
    {"str.istitle", NV(x) *r = wi(as_str(a[0]).istitle_()); NE},
    {"str.isprintable", NV(x) *r = wi(as_str(a[0]).isprintable_()); NE},
    {"str.isidentifier", NV(x) *r = wi(as_str(a[0]).isidentifier_()); NE},
    {"str.isascii", NV(x) *r = wi(as_str(a[0]).isascii_()); NE},
    {"str.casefold", NV(x) *r = of_str(as_str(a[0]).casefold()); NE},
    {"format_int", NV(x) *r = of_str(snakehead::format_int(iv(a[0]), as_str(a[1]))); NE},
    {"format_float", NV(x) *r = of_str(snakehead::format_float(a[0].f, as_str(a[1]))); NE},
    {"format_str", NV(x) *r = of_str(snakehead::format_str(as_str(a[0]), as_str(a[1]))); NE},
    {"format_bool", NV(x) *r = of_str(snakehead::format_bool(a[0].i != 0, as_str(a[1]))); NE},
    // a %-format's spec made from its * arguments: flags, conversion, type, width, has precision, precision
    {"percent_spec", NV(x) *r = of_str(snakehead::percent_spec(as_str(a[0]), as_str(a[1]), as_str(a[2]), iv(a[3]), a[4].i != 0, iv(a[5]))); NE},
    {"int_base", NV(x) *r = wI(snakehead::parse_int_base(as_str(a[0]), iv(a[1]))); NE},
    // xs[lo:hi:step] of a str or a list: a[4]'s bit 0 (1) for an omitted lo, bit 1 for hi
    {"slice3", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        const Bound lo = (flags & 1) ? Bound(nullptr) : Bound(iv(a[1]));
        const Bound hi = (flags & 2) ? Bound(nullptr) : Bound(iv(a[2]));
        if (a[0].p->type == &StrObject::gc_type)
            *r = of_str(as_str(a[0]).slice(lo, hi, iv(a[3])));
        else
            *r = wp(visit_list(a[0].p, [&](auto l) -> Object* { return l.slice(lo, hi, iv(a[3])).object(); }));
    NE},
    // xs[lo:hi:step] = ys (a[4]) and del xs[lo:hi:step]: a[5]'s bit 0 (1) for an omitted lo, bit 1 for hi
    {"list.set_slice", NV(x)
        const std::int64_t flags = iv(a[5]).value();
        const Bound lo = (flags & 1) ? Bound(nullptr) : Bound(iv(a[1]));
        const Bound hi = (flags & 2) ? Bound(nullptr) : Bound(iv(a[2]));
        visit_list(a[0].p, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            l.set_slice(lo, hi, iv(a[3]), list_at<T>(a[4].p));
        });
        *r = wp(nullptr); NE},
    {"list.erase", NV(x) visit_list(a[0].p, [&](auto l) { l.erase(iv(a[1])); }); *r = wi(0); NE},
    {"list.erase_slice", NV(x)
        const std::int64_t flags = iv(a[5]).value();
        const Bound lo = (flags & 1) ? Bound(nullptr) : Bound(iv(a[1]));
        const Bound hi = (flags & 2) ? Bound(nullptr) : Bound(iv(a[2]));
        visit_list(a[0].p, [&](auto l) { l.erase_slice(lo, hi, iv(a[3])); });
        *r = wp(nullptr); NE},
    {"dict.setdefault", NV(x)
        if (has_strs(a[0].p))
            *r = with_strs(a[0].p, [&](auto d) { return d.setdefault(as_str(a[1]), a[2]); });
        else
            *r = dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).setdefault(iv(a[1]), a[2]);
    NE},
    // s.find(x, start, end) and the like: a[4]'s bit 0 (1) for an omitted start, bit 1 for end
    {"str.find_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wI(as_str(a[0]).find(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    {"str.rfind_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wI(as_str(a[0]).rfind(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    {"str.count_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wI(as_str(a[0]).count(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    {"str.startswith_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wi(as_str(a[0]).startswith(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    {"str.endswith_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wi(as_str(a[0]).endswith(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    {"str.index_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wI(as_str(a[0]).index(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    {"str.rindex_at", NV(x)
        const std::int64_t flags = iv(a[4]).value();
        *r = wI(as_str(a[0]).rindex(as_str(a[1]), (flags & 1) ? Bound(nullptr) : Bound(iv(a[2])), (flags & 2) ? Bound(nullptr) : Bound(iv(a[3]))));
    NE},
    // an enum's member (its position): e.name, e.value, Kind(value), Kind[name], the members
    // in order; the enum's type (its names and values) the last argument
    {"enum.name_t", NV(x)
        const TypeDesc& d = native_image->types[iv(a[1]).value()];
        *r = native_image->consts[d.items[2 * iv(a[0]).value()]]; NE},
    {"enum.value_t", NV(x)
        const TypeDesc& d = native_image->types[iv(a[1]).value()];
        *r = native_image->consts[d.items[2 * iv(a[0]).value() + 1]]; NE},
    {"enum.of_t", NV(x)
        const TypeDesc& d = native_image->types[iv(a[1]).value()];
        const bool strs = (d.b & 16) != 0;
        for (std::size_t i = 0; i < d.items.size() / 2; i++) {
            const Word v = native_image->consts[d.items[2 * i + 1]];
            if (strs ? as_str(v) == as_str(a[0]) : iv(v) == iv(a[0])) {
                *r = wi(static_cast<std::int64_t>(i));
                return;
            }
        }
        const std::string what = (strs ? repr(as_str(a[0])).text() : to_text(iv(a[0]))) + " is not a valid "
                                 + as_str_text(native_image->consts[d.a]);
        raise_text<ValueError>(what.c_str()); NE},
    {"enum.named_t", NV(x)
        const TypeDesc& d = native_image->types[iv(a[1]).value()];
        for (std::size_t i = 0; i < d.items.size() / 2; i++)
            if (as_str(native_image->consts[d.items[2 * i]]) == as_str(a[0])) {
                *r = wi(static_cast<std::int64_t>(i));
                return;
            }
        snakehead::detail::raise_key_of(as_str(a[0])); NE},
    {"enum.all_t", NV(x)
        const TypeDesc& d = native_image->types[iv(a[0]).value()];
        list<Int> l;
        for (std::size_t i = 0; i < d.items.size() / 2; i++)
            l.append(Int(static_cast<std::int64_t>(i)));
        *r = wp(l.object()); NE},
    // a field narrowed by isinstance() read again (NarrowedAs): a[0] the object, a[1] the
    // classref, a[2] what None or another object raises (0 TypeError, 1 an attribute's read, 2
    // its store, 3 an attribute only the class has), a[3] the field's name, a[4] the attribute's
    {"narrowed", NV(x)
        Object* o = a[0].p;
        const Descriptor* want = native_image->classrefs[iv(a[1]).value()].desc;
        *r = a[0];
        if (o != nullptr && is_instance(o, want))
            return;
        const std::int64_t mode = iv(a[2]).value();
        const std::string where = as_str_text(a[3]), attr = as_str_text(a[4]);
        if (mode == 3)
            snakehead::detail::raise_no_attribute(o, attr.c_str());
        else if (o == nullptr && mode == 1)
            snakehead::detail::raise_no_attribute(nullptr, attr.c_str());
        else if (o == nullptr && mode == 2)
            snakehead::detail::raise_none_store(attr.c_str());
        else
            snakehead::detail::raise_narrowed_type(snakehead::detail::NarrowForm::narrowed, where.empty() ? nullptr : where.c_str(),
                                                   type_short_name(want), nullptr, 0, o == nullptr ? "NoneType" : type_short_name(descriptor_of(o)));
    NE},
    // object.__format__: a[0] the object's str(), a[1] the spec, a[2] the object
    {"object.format", NV(x)
        *r = a[0];
        if (as_str(a[1]).size() != 0) {
            const std::string what = std::string("unsupported format string passed to ") + type_short_name(descriptor_of(a[2].p)) + ".__format__";
            raise_text<TypeError>(what.c_str());
        }
    NE},
    {"chr", NV(x) *r = of_str(chr(iv(a[0]))); NE},
    {"ord", NV(x) *r = wI(ord(as_str(a[0]))); NE},
    {"round", NV(x) *r = wI(round_float(a[0].f)); NE},
    // d.get(k) of a dict of ints, floats or bools: the value boxed (its type the last argument), or None
    {"dict.get_t", NV(x)
        Word* v = is_dict_s(a[0].p) ? dict<str, Word>::of_object(static_cast<VDictS*>(a[0].p)).find(as_str(a[1]))
                                    : dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).find(iv(a[1]));
        *r = v != nullptr ? box_as(*v, native_image, static_cast<std::uint32_t>(iv(a[2]).value()), true) : wp(nullptr); NE},
    {"dict.get", NV(x)
        if (has_strs(a[0].p)) {
            Word* v = with_strs(a[0].p, [&](auto d) { return d.find(as_str(a[1])); });
            *r = v != nullptr ? *v : (n > 2 ? a[2] : wi(0));
        } else {
            auto d = dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p));
            Word* v = d.find(iv(a[1]));
            *r = v != nullptr ? *v : (n > 2 ? a[2] : wi(0));
        } NE},
    // of a dict of Anys by a key that is a tuple of typed code's, its type the last argument (dynamic.inc, TupleKey)
    {"dict.tuple_item", NV(x) *r = tuple_get(a[0], a[1], nullptr, native_image, static_cast<std::uint32_t>(iv(a[2]).value())); NE},
    {"dict.tuple_get", NV(x) *r = tuple_get(a[0], a[1], &a[2], native_image, static_cast<std::uint32_t>(iv(a[3]).value())); NE},
    {"dict.tuple_set", NV(x) tuple_set(a[0], a[1], a[2], native_image, static_cast<std::uint32_t>(iv(a[3]).value())); *r = wi(0); NE},
    {"dict.tuple_in", NV(x) *r = wi(tuple_in(a[1], a[0], native_image, static_cast<std::uint32_t>(iv(a[2]).value())) ? 1 : 0); NE},   // (k, d)
    {"dict.tuple_del", NV(x) tuple_del(a[0], a[1], native_image, static_cast<std::uint32_t>(iv(a[2]).value())); *r = wi(0); NE},
    {"dict.pop", NV(x)
        if (has_strs(a[0].p))
            *r = with_strs(a[0].p, [&](auto d) { return n > 2 ? d.pop(as_str(a[1]), a[2]) : d.pop(as_str(a[1])); });
        else
            *r = n > 2 ? dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).pop(iv(a[1]), a[2])
                       : dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).pop(iv(a[1])); NE},
    {"dict.no_key", NV(x) throw_key(a[0]); NE},   // (the key an Any)
    // d.pop(k, None): the value taken out, or None; of ints, floats or bools it is boxed, as dict.get_t
    {"dict.pop_t", NV(x)
        const bool strs = is_dict_s(a[0].p);
        auto s = dict<str, Word>::of_object(static_cast<VDictS*>(a[0].p));
        auto i = dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p));
        Word* v = strs ? s.find(as_str(a[1])) : i.find(iv(a[1]));
        if (v == nullptr) {
            *r = wp(nullptr);
            return;
        }
        const Word found = strs ? s.pop(as_str(a[1])) : i.pop(iv(a[1]));
        *r = box_as(found, native_image, static_cast<std::uint32_t>(iv(a[2]).value()), true); NE},
    {"dict.pop_none", NV(x)
        *r = has_strs(a[0].p) ? with_strs(a[0].p, [&](auto d) { return d.pop(as_str(a[1]), wp(nullptr)); })
                               : dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).pop(iv(a[1]), wp(nullptr)); NE},
    {"dict.popitem", NV(x)   // (d, the tuple's type): the last item, removed
        Object* t = new_tuple(2, tref_of(native_image, static_cast<std::uint32_t>(iv(a[1]).value())));
        if (has_strs(a[0].p)) {
            const std::pair<str, Word> e = with_strs(a[0].p, [](auto d) -> std::pair<str, Word> { const auto i = d.popitem(); return {i.first, i.second}; });
            shade_word(fields_of(t)[0] = of_str(e.first));
            shade_word(fields_of(t)[1] = e.second);
        } else {
            const auto e = dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).popitem();
            shade_word(fields_of(t)[0] = wI(e.first));
            shade_word(fields_of(t)[1] = e.second);
        }
        *r = wp(t); NE},
    {"dict.copy", NV(x)   // the copy keeps the dict's variant (how its values are traced)
        Object* c = is_dict_s(a[0].p) ? static_cast<Object*>(dict<str, Word>::of_object(static_cast<VDictS*>(a[0].p)).copy().object())
                    : is_a_dict(a[0].p) ? static_cast<Object*>(dict<AnyKey, Word>::of_object(static_cast<VDictA*>(a[0].p)).copy().object())
                                      : static_cast<Object*>(dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).copy().object());
        c->type = a[0].p->type;
        *r = wp(c); NE},
    {"dict.update", NV(x)   // d.update(other) of a dict of the same key type
        if (has_strs(a[0].p))
            update_strs(a[0].p, a[1].p);
        else
            dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).update(dict<Int, Word>::of_object(static_cast<VDictI*>(a[1].p)));
        *r = wi(0); NE},
    {"dict.merge", NV(x)   // {**other} in a display: other merged into the display's dict, given back
        if (has_strs(a[0].p))
            update_strs(a[0].p, a[1].p);
        else
            dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).update(dict<Int, Word>::of_object(static_cast<VDictI*>(a[1].p)));
        *r = a[0]; NE},
    {"free_var", NV(x)   // (flag, name, global): NameError where the flag is not set
        if (a[0].i == 0)
            snakehead::free_var_unbound(as_str(a[1]).text().c_str(), a[2].i != 0);
        *r = wi(0); NE},
    {"module_var", NV(x)   // (flag, name, module): AttributeError where the module's top has not set it
        if (a[0].i == 0) {
            const std::string text = "module '" + as_str(a[2]).text() + "' has no attribute '" + as_str(a[1]).text() + "'";
            snakehead::raise_kind(snakehead::FaultKind::AttributeError, text.data(), text.size());
        }
        *r = wi(0); NE},
    {"dict.clear", NV(x)
        if (has_strs(a[0].p)) with_strs(a[0].p, [](auto d) { d.clear(); });
        else dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).clear();
        *r = wi(0); NE},
    // type(x).__name__ of an object (a class's instance or an exception)
    {"set.inplace", NV(x) *r = set_inplace(a[0], a[1], iv(a[2]).value()); NE},
    {"fixed.op", NV(x)
        const std::int64_t code = iv(a[2]).value();
        const bool shift = code >> 4 == 8 || code >> 4 == 9;   // (a count past 64 bits is past every width)
        const auto x = static_cast<std::int64_t>(iv(a[0]).low_bits());
        const auto y = shift ? iv(a[1]).clamped() : static_cast<std::int64_t>(iv(a[1]).low_bits());
        // a u64 (width 7): an int up to 2**64 - 1, a big one above 2**63 - 1
        *r = (code & 15) == 7 ? u64_word(static_cast<std::uint64_t>(fixed_apply<std::uint64_t>(code >> 4, x, y)))
                              : wi(fixed_op(x, y, code)); NE},
    {"fixed.f32", NV(x) *r = wf(fixed_f32(a[0].f)); NE},
    // a step of a for loop over a dict (dict.hpp's iterator, CPython's dictiter): whether there is one, and the next live
    // entry's key in a[5] and value in a[6]. a[1] is the position to look from, a[2] the entries left of the a[3] that the
    // dict a[4] had at the start; "changed size" and "keys changed" raised as CPython's
    {"dict.walk", NV(x)
        const auto step = [&](auto* o, const auto& key_word) -> bool {
            const auto& t = o->table;
            if (static_cast<std::int64_t>(t.used) != iv(a[3]).value()) [[unlikely]] {
                raise_text<RuntimeError>("dictionary changed size during iteration");
                return false;
            }
            std::size_t i = std::max(static_cast<std::size_t>(iv(a[1]).value()), t.front);
            const std::size_t size = t.entries.size();
            const auto* const all = t.entries.begin();
            while (i < size && !all[i].live)
                ++i;
            if (i >= size)
                return false;
            const std::int64_t left = iv(a[2]).value();
            if (left == 0) [[unlikely]] {
                raise_text<RuntimeError>("dictionary keys changed during iteration");
                return false;
            }
            a[1] = wi(static_cast<std::int64_t>(i) + 1);
            a[2] = wi(left - 1);
            a[5] = key_word(all[i].key);
            a[6] = all[i].value;
            return true;
        };
        Object* const d = a[4].p;
        if (d->type == &VDictA::gc_type)
            *r = wi(step(static_cast<VDictA*>(d), [](const AnyKey& k) { return k.w; }));
        else
            *r = wi(is_dict_s(d) ? step(static_cast<VDictS*>(d), [](const str& k) { return of_str(k); })
                    : is_a_dict(d) ? step(static_cast<VDictA*>(d), [](const AnyKey& k) { return k.w; })
                                   : step(static_cast<VDictI*>(d), [](Int k) { return wI(k); })); NE},
    // reversed() of a dict: its entries' end, then the live entry before position a[1] (-1 none),
    // its size still a[2] (CPython's dictreviter)
    {"dict.end_pos", NV(x)
        *r = wI(static_cast<std::int64_t>(is_dict_s(a[0].p) ? static_cast<VDictS*>(a[0].p)->table.entries.size()
                                          : is_a_dict(a[0].p) ? static_cast<VDictA*>(a[0].p)->table.entries.size()
                                                            : static_cast<VDictI*>(a[0].p)->table.entries.size())); NE},
    {"dict.prev_pos", NV(x)
        auto prev = [&](auto* o) -> std::int64_t {
            const auto& t = o->table;
            if (static_cast<std::int64_t>(t.used) != iv(a[2]).value()) {
                raise_text<RuntimeError>("dictionary changed size during iteration");
                return -1;
            }
            std::int64_t i = iv(a[1]).value() - 1;
            while (i >= 0 && (i >= static_cast<std::int64_t>(t.entries.size()) || !t.entries[static_cast<std::size_t>(i)].live))
                --i;
            return i;
        };
        *r = wI(is_dict_s(a[0].p) ? prev(static_cast<VDictS*>(a[0].p))
                : is_a_dict(a[0].p) ? prev(static_cast<VDictA*>(a[0].p)) : prev(static_cast<VDictI*>(a[0].p))); NE},
    // the entry at a[1]: its key (a[2] 0), value (1) or (key, value) tuple (2, of type a[3])
    {"dict.item_at", NV(x)
        const auto i = static_cast<std::size_t>(iv(a[1]).value());
        if (is_a_dict(a[0].p)) {   // (its keys and values Anys)
            const auto e = static_cast<VDictA*>(a[0].p)->table.entries[i];
            if (iv(a[2]).value() == 2) {
                // (of one that typed code walks: its own type's)
                const auto ty = static_cast<std::uint32_t>(iv(a[3]).value());
                const bool typed = is_dict_a_strs(a[0].p) && native_image->types[ty].tag == T_TUPLE && native_image->types[native_image->types[ty].items[0]].tag == T_STR;
                Object* t = new_tuple(2, typed ? tref_of(native_image, ty) : TREF_ANY);
                shade_word(fields_of(t)[0] = e.key.w);
                shade_word(fields_of(t)[1] = e.value);
                *r = wp(t);
            } else
                *r = iv(a[2]).value() == 0 ? e.key.w : e.value;
            return;
        }
        const bool ks = is_dict_s(a[0].p);
        const Word k = ks ? of_str(static_cast<VDictS*>(a[0].p)->table.entries[i].key) : wI(static_cast<VDictI*>(a[0].p)->table.entries[i].key);
        const Word v = ks ? static_cast<VDictS*>(a[0].p)->table.entries[i].value : static_cast<VDictI*>(a[0].p)->table.entries[i].value;
        const std::int64_t mode = iv(a[2]).value();
        if (mode == 2) {
            Object* t = new_tuple(2, tref_of(native_image, static_cast<std::uint32_t>(iv(a[3]).value())));
            shade_word(fields_of(t)[0] = k);
            shade_word(fields_of(t)[1] = v);
            *r = wp(t);
        } else
            *r = mode == 0 ? k : v; NE},
    {"dict.iter_check", NV(x)
        Object* d = a[0].p;
        if ((has_strs(d) ? with_strs(d, [](auto o) { return o.size().value(); })
                          : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).size().value()) != iv(a[1]).value())
            raise_text<RuntimeError>("dictionary changed size during iteration");
        *r = a[0]; NE},
    {"hash", NV(x) *r = wi(hash_builtin(a[0])); NE},
    {"object.field_set", NV(x) Word v; *r = wi(a[0].p != nullptr && read_field(a[0].p, static_cast<std::uint32_t>(iv(a[1]).value()), &v) ? 1 : 0); NE},
    {"reflect.vars", NV(x) reflect_native(0, a, r); NE},
    {"reflect.hasattr", NV(x) reflect_native(1, a, r); NE},
    {"reflect.getattr", NV(x) reflect_native(2, a, r); NE},
    {"reflect.getattr_or", NV(x) reflect_native(3, a, r); NE},
    {"reflect.setattr", NV(x) reflect_native(4, a, r); NE},
    {"reflect.set", NV(x) reflect_native(5, a, r); NE},
    {"reflect.fields", NV(x) reflect_native(6, a, r); NE},
    {"hash_result", NV(x) *r = wI(snakehead::hash_result(iv(a[0]))); NE},   // a __hash__'s -1 is -2, as CPython's
    {"len_result", NV(x) *r = wI(snakehead::len_result(iv(a[0]))); NE},   // a __len__'s: not below 0, nor past 64 bits
    {"decline", NV(x) *r = wi(snakehead::decline() ? 1 : 0); NE},   // `return NotImplemented` of a __eq__
    {"put_aside", NV(x) *r = wi(snakehead::put_aside() ? 1 : 0); NE},
    {"put_back", NV(x) *r = wi(snakehead::put_back(a[0].i != 0) ? 1 : 0); NE},
    {"undeclined", NV(x) *r = wi(snakehead::undeclined(a[0].i != 0) ? 1 : 0); NE},
    {"reflected_first", NV(x) *r = wi(snakehead::reflected_first(a[0].p, a[1].p) ? 1 : 0); NE},
    {"reflect.tag", NV(x) reflect_native(7, a, r); NE},
    {"reflect.tags", NV(x) reflect_native(8, a, r); NE},
    {"reflect.get", NV(x) reflect_native(9, a, r); NE},
    {"reflect.get_optional", NV(x) reflect_native(9, a, r); NE},
    {"reflect.get_list", NV(x) reflect_native(10, a, r); NE},
    {"reflect.get_dict", NV(x) reflect_native(10, a, r); NE},
    // a Protocol's attribute of an object of any class that conforms: its field by name, or its property (whose getter runs)
    {"attr.get", NV(x)
        const int i = read_property(a, r) ? -1 : field_by_name(a[0].p, a[1]);
        if (i >= 0 && !read_field(a[0].p, static_cast<std::uint32_t>(i), r))
            snakehead::detail::raise_no_attribute(a[0].p, class_of(a[0].p)->fields[i].data());
        NE},
    {"attr.set", NV(x)
        const int i = field_by_name(a[0].p, a[1]);
        if (i >= 0) {
            shade_word(fields_of(a[0].p)[i] = a[2]);
            record_set(a[0].p, static_cast<std::uint32_t>(i));
        }
        *r = wi(0); NE},
    // type objects (T_TYPE): a Descriptor's address
    {"type.ref", NV(x) *r = wp(const_cast<Descriptor*>(type_ref(iv(a[0]).value()))); NE},
    {"type.enum", NV(x) *r = wp(const_cast<Descriptor*>(enum_type_desc(native_image, static_cast<std::uint32_t>(iv(a[0]).value()), a[1]))); NE},
    {"type.of", NV(x) *r = wp(const_cast<Descriptor*>(snakehead::type_of(a[0].p))); NE},
    // isinstance(o, C) of a generic class C: o's class or one above it is an instance of C, a class
    // of its name and module
    {"type.generic", NV(x)
        bool found = false;
        if (a[0].p != nullptr) {
            const Descriptor* d = descriptor_of(a[0].p);
            const auto named = [&](const Descriptor* k) {
                return type_qual_name(k) == as_str(a[1]).view() && k->module != nullptr && k->module == as_str(a[2]).view();
            };
            found = named(d);
            for (std::uint32_t i = 0; i < d->depth && !found; i++)
                found = named(d->display[i]);
        }
        *r = wi(found ? 1 : 0);
        NE},
    {"tdesc.name", NV(x) *r = of_str(snakehead::type_attr_name(tdesc_of(a[0]))); NE},
    {"tdesc.qualname", NV(x) *r = of_str(snakehead::type_attr_qualname(tdesc_of(a[0]))); NE},
    {"tdesc.module", NV(x) *r = of_str(snakehead::type_attr_module(tdesc_of(a[0]))); NE},
    {"tdesc.repr", NV(x) *r = of_str(snakehead::type_repr(tdesc_of(a[0]))); NE},
    {"tdesc.sub", NV(x) *r = wi(snakehead::is_subtype(tdesc_of(a[0]), tdesc_of(a[1])) ? 1 : 0); NE},
    {"type.repr", NV(x) *r = of_str(snakehead::type_repr(descriptor_of(a[0].p))); NE},   // (an __exit__'s exc_type: the exception)
    {"type.name", NV(x) *r = of_str(str(a[0].p == nullptr ? "NoneType" : type_short_name(descriptor_of(a[0].p)))); NE},
    // exceptions' args (SPEC.md 4.2), shared with the C++ path's runtime
    // (gives the exception: OSError(errno, strerror) is an object of its errno's subclass)
    {"exc.setargs", NV(x) set_exception_args_from(a, n); *r = a[0]; NE},
    {"exc.with_cause", NV(x) *r = exception_with_cause(a); NE},
    // e.args: its tuple of the shared runtime's Anys as a tuple[Any, ...] (a list of Any words)
    // reversed(range(a, z, k))'s first value (a for loop's start)
    // (none: start - step, the loop's stop, so that it runs not at all)
    // sys.argv: the image's path and the arguments after it (shvm's), as CPython's script and its
    {"sys.argv", NV(x) *r = wp(snakehead::sys::argv.object()); NE},
    // how many values reversed(range(a, z, k)) gives
    {"range_count", NV(x)
        const Int start = iv(a[0]), stop = iv(a[1]), step = iv(a[2]);
        const bool up = Int(0) < step, empty = up ? !(start < stop) : !(stop < start);
        *r = wI(empty ? Int(0)
                      : snakehead::floordiv(up ? stop - start - Int(1) : start - stop - Int(1), up ? step : -step) + Int(1));
    NE},
    {"range_last", NV(x)
        const Int start = iv(a[0]), stop = iv(a[1]), step = iv(a[2]);
        const bool empty = Int(0) < step ? !(start < stop) : !(stop < start);
        *r = wI(empty ? start - step : snakehead::range_last(start, stop, step));
    NE},
    // divmod(a, b) of floats: the quotient (the remainder is MODF's), or divmod's ZeroDivisionError
    {"divmod_f", NV(x) *r = wf(snakehead::divmod_float(a[0].f, a[1].f).first); NE},
    {"exc.args", NV(x)
        list<Word> l;
        for (const snakehead::Any& x : exception_args(static_cast<BaseException*>(a[0].p)))
            l.append(from_any(x));
        *r = wp(l.object());
    NE},
    // t[i] of a tuple[T, ...] (a list): with a tuple's message
    {"tupleof.get", NV(x)
        *r = visit_list(a[0].p, [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            return to_w(tuple_of<T>(l)[iv(a[1])]);
        });
    NE},
    {"exc.system_exit", NV(x) *r = wp(system_exit(to_any(a[0]))); NE},
    // SystemExit.code: its one argument or None (the shared runtime's check: TypeError for another)
    {"exc.code", NV(x)
        auto* e = static_cast<BaseException*>(a[0].p);
        (void)snakehead::exception_code(e);
        *r = raised() ? wp(nullptr) : from_any(exception_value(e)); NE},
    {"exc.value", NV(x) *r = from_any(exception_value(static_cast<BaseException*>(a[0].p))); NE},
    {"type.form", NV(x) *r = wp(snakehead::type_form(as_str(a[0]))); NE},
    {"exc.cause", NV(x) *r = wp(static_cast<BaseException*>(a[0].p)->cause); NE},
    {"exc.context", NV(x) *r = wp(static_cast<BaseException*>(a[0].p)->context); NE},
    {"exc.set_value", NV(x)
        const Int which = iv(a[1]);
        const snakehead::Any v = which < Int(0) ? tuple_any_of(a[2]) : to_any(a[2]);
        snakehead::exception_set_value(static_cast<BaseException*>(a[0].p), which, v);
        *r = wp(nullptr);
    NE},
    {"exc.set_cause", NV(x) snakehead::exception_set_cause(static_cast<BaseException*>(a[0].p), static_cast<BaseException*>(a[1].p)); *r = wp(nullptr); NE},
    {"exc.set_context", NV(x) snakehead::exception_set_context(static_cast<BaseException*>(a[0].p), static_cast<BaseException*>(a[1].p)); *r = wp(nullptr); NE},
    {"exc.set_suppress", NV(x) snakehead::exception_set_suppress_context(static_cast<BaseException*>(a[0].p), a[1].i != 0); *r = wp(nullptr); NE},
    {"exc.suppress_context", NV(x) *r = wi(static_cast<BaseException*>(a[0].p)->suppress_context ? 1 : 0); NE},
    {"gen.check_sent", NV(x) check_sent(a); *r = wi(0); NE},
    {"gen.copy", NV(x) *r = wp(copy_gen(static_cast<Object*>(a[0].p), static_cast<Object*>(a[1].p))); NE},
    {"exc.enter", NV(x) *r = handling_enter(a[0]); NE},
    {"exc.leave", NV(x) handling_leave(a[0]); *r = wi(0); NE},
    {"sys.getrecursionlimit", NV(x) *r = wI(snakehead::sys::getrecursionlimit()); NE},
    {"sys.setrecursionlimit", NV(x)
#if SNAKEHEAD_VM_BORDER
        set_recursion_limit(iv(a[0]));
#else
        snakehead::sys::set_limit_at(iv(a[0]), static_cast<std::uint32_t>(nframes - 1));
        if (!raised()) {
            const std::uint32_t limit = snakehead::depth_limit.load(std::memory_order_relaxed);
            frame_limit = static_cast<int>((std::min)(limit, std::uint32_t{SNAKEHEAD_VM_MOST_FRAMES - 1})) + 1;
            frame_last = &frames[frame_limit - 1];
        }
#endif
        *r = wp(nullptr); NE},
    {"exc.group_begin", NV(x) snakehead::group_begin(static_cast<BaseException*>(a[0].p), as_str(a[1])); *r = wp(nullptr); NE},
    {"exc.group_add", NV(x) snakehead::group_add(static_cast<BaseException*>(a[0].p), static_cast<BaseException*>(a[1].p)); *r = wp(nullptr); NE},
    {"exc.group_size", NV(x) *r = wI(snakehead::group_size(static_cast<BaseException*>(a[0].p))); NE},
    {"exc.group_item", NV(x) *r = wp(snakehead::group_item(static_cast<BaseException*>(a[0].p), iv(a[1]))); NE},
    {"exc.copy_metadata", NV(x) snakehead::copy_metadata(static_cast<BaseException*>(a[0].p), static_cast<BaseException*>(a[1].p)); *r = wp(nullptr); NE},
    {"exc.same_metadata", NV(x) *r = wi(snakehead::same_metadata(static_cast<BaseException*>(a[0].p), static_cast<BaseException*>(a[1].p)) ? 1 : 0); NE},
    {"exc.handle_now", NV(x) snakehead::handle_now(static_cast<BaseException*>(a[0].p)); *r = wp(nullptr); NE},
    {"exc.handling", NV(x) *r = wp(ctx().handling); NE},
    // a bare raise outside an except clause: the exception being handled (RERAISE raises it on,
    // adding no traceback entry), or RuntimeError raised here where none is
    {"exc.reraise", NV(x)
        BaseException* e = ctx().handling;
        if (e == nullptr)
            raise(no_active_exception());
        *r = wp(e); NE},
    {"exc.repr", NV(x) *r = of_str(str(std::string_view(exc_repr(static_cast<BaseException*>(a[0].p))))); NE},
    {"exc.repr_or_none", NV(x) *r = of_str(exception_repr_or_none(static_cast<BaseException*>(a[0].p))); NE},
    {"exc.own_str", NV(x) *r = of_str(str(std::string_view(exc_own_text(static_cast<BaseException*>(a[0].p), true)))); NE},
    {"exc.own_repr", NV(x) *r = of_str(str(std::string_view(exc_own_text(static_cast<BaseException*>(a[0].p), false)))); NE},
    {"exc.str_or_none", NV(x) *r = of_str(exception_str_or_none(static_cast<BaseException*>(a[0].p))); NE},
    {"flush", NV(x) snakehead::flush_printed(a[0].u != 0); *r = wi(0); NE},   // print(flush=True)
#if SNAKEHEAD_VM_LOADING
    {"fn.typed", NV(x) (void)foreign_to_typed(a[0]); *r = wi(0); NE},   // (before typed code calls a function of types that no Any becomes)
#endif
    {"vm.collect", NV(x) collect_now(); snakehead::detail::run_cleanups(false); *r = wi(0); NE},
    {"vm.live_bytes", NV(x) *r = wi(static_cast<std::int64_t>(live_bytes())); NE},
};
#undef NV
#undef NE

Native native_named(const std::string& n)
{
#if defined(SNAKEHEAD_VM_USES)
    static constexpr auto used_natives = only_used<count_used(native_table)>(native_table);
    for (const auto& e : used_natives)
#else
    for (const auto& e : native_table)
#endif
        if (n == e.name)
            return e.fn;
    // a host function's ("host:" and its C++ name): the glue's (vm_host.hpp), where shvm was
    // built with one (its words are this file's)
    for (const host::Entry* e : {linked.natives, linked.system})
        for (; e != nullptr && e->name != nullptr; e++)
            if (n == e->name)
                return reinterpret_cast<Native>(e->fn);
    for (const host::Natives* t = host::added_natives; t != nullptr; t = t->next)
        for (const host::Entry* e = t->entries; e->name != nullptr; e++)
            if (n == e->name)
                return reinterpret_cast<Native>(e->fn);
    return nullptr;
}

// -- text of values ----------------------------------------------------------------------

struct Vm;
std::string text_of(Word w, const Image* im, std::uint32_t t, bool as_str);
// Whether the items of a list whose type says t for them are words of Anys: what reads such a list by its type reads Anys, whatever typed code took it as
inline bool word_items(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    return d.tag == T_ANY || d.tag == T_UNION || (d.tag == T_OPT && (im->types[d.a].tag == T_INT || im->types[d.a].tag == T_FLOAT || im->types[d.a].tag == T_BOOL));
}

std::string gen_text(Object* o);
std::string fn_text(Object* o);
bool equal(Word a, Word b, const Image* im, std::uint32_t t, bool direct = false);
struct FnObj;
Word call_function(const Func* f, Word* args, std::uint32_t n, FnObj* closure = nullptr);
#if SNAKEHEAD_VM_LOADING
bool is_module(Word w);
bool is_module_class(const VClass* c);
std::string module_text(Word w);
bool module_getattr(Word m, std::string_view name, Word* out);
struct Callee;
Callee* module_callee(Word m, std::string_view spec);
void module_setattr(Word m, std::string_view name, Word x);
std::vector<std::string> module_names(Word m);
void no_module_attribute(Word m, std::string_view name);
#endif
std::string any_text(Word w, bool as_str);
bool any_equal(Word a, Word b);
bool any_same(Word a, Word b);
bool same_nan(Word a, Word b);
std::int64_t first_apart(Object* a, Object* b, std::int64_t i);   // dynamic.inc
bool any_eq(Word a, Word b);     // a == b, by dyn_compare
int value_equal(Word a, Word b);   // dynamic.inc
#ifndef SNAKEHEAD_VM_C_STACK_MARGIN   // (c_stack_low)
#define SNAKEHEAD_VM_C_STACK_MARGIN 3072
#endif
// A comparison of two lists, tuples or dicts of Anys, counted as a call: of ones that hold
// themselves it is a RecursionError (pending), by the depth or by the C stack a microcontroller has left
struct CompareDepth {
    const snakehead::recursion_guard depth;
    CompareDepth()
    {
        if (depth && linked.stack_left != nullptr && linked.stack_left() < SNAKEHEAD_VM_C_STACK_MARGIN) [[unlikely]]
            snakehead::raise_recursion();
    }
};
#if SNAKEHEAD_VM_BORDER
// An object of the program that holds this VM, and the operations on one, which are the runtime's (border.inc)
bool foreign(Word w);
bool foreign_class(const Descriptor* d);
bool any_foreign(const Word* x, std::uint32_t n);
Word defer(snakehead::dyn::Op op, std::string_view name, const Word* x, std::uint32_t n);
Word defer(snakehead::dyn::Op op, std::string_view name, std::initializer_list<Word> x);
bool call_compiled(const Word* x, std::uint32_t n, Word* out);
bool defer_truth(snakehead::dyn::Op op, std::initializer_list<Word> x);
std::int64_t defer_len(Word v);
Word raw_result(snakehead::dyn::Op op, Word r);
bool hash_foreign(Word w, std::int64_t* out);
std::string text_foreign(Word w, bool as_str);
Word iter_foreign(Word v);
bool next_foreign(Word it, Word* out);
Word list_of_foreign(Word v);
bool step_foreign_dict(struct DynIter* it, Word* out);
bool step_foreign_set(struct DynIter* it, Word* out);
Word builtin_foreign(std::string_view spec, const Word* x, std::uint32_t n);
Word own_mapping(Word m);
Word own_container(Word w);
bool foreign_list(Word w);
Word own_behind(Word w);
Word list_of_any_foreign(Word w);
void loosen_foreign(Word w);
Word lend_foreign(Word w, const struct Image* im, std::uint32_t t, Word out, snakehead::dyn::Given how);
void give_back_foreign(Word w, const Object* of);
#if SNAKEHEAD_VM_LOADING
bool foreign_dict(Word w);
#else
#define foreign_dict(w) false
#endif
bool dict_from(Word w, snakehead::dyn::Given how, Word* out, bool (*take)(Word, const struct Image*, std::uint32_t, Word*, snakehead::dyn::Given), const struct Image* im, std::uint32_t t);
Word back(const snakehead::Any& a);
struct DynIter;
// w as the VM's own from here on: a mapping that is read, and a container that the program's code may have been given meanwhile
#define SNAKEHEAD_VM_OWN(make, w) static_cast<void>(w = make(w))
#define SNAKEHEAD_VM_DEFER(is, ...) \
    if (is) [[unlikely]]             \
        return __VA_ARGS__;
#else
#define SNAKEHEAD_VM_DEFER(is, ...)
#define SNAKEHEAD_VM_OWN(make, w) static_cast<void>(0)
#define foreign_list(w) false
#define foreign_dict(w) false
#endif
bool any_truth(Word w);
inline std::int64_t tuple_size(const Object* o);
// which of a union's named members (TypeDesc::items) the Any w holds: its type's index, or -1
std::int64_t any_member(Word w, const Image* im, const TypeDesc& d);
bool is_typed_dict(const Object* o, const Image* im, std::uint32_t t);
int dunder_equal(Word a, Word b);
int dicts_equal(Object* a, Object* b);
int dunder_truth(Word w);
const snakehead::gc::Type& gen_class_gctype();
[[maybe_unused]] bool yields_anys(const Object* gen);   // whether the values a generator yields and returns are Anys
const snakehead::gc::Type& fn_class_gctype();

Word from_any(const snakehead::Any& a);
bool is_tuple_object(const Object* o);
bool is_set_or_view(const Object* o);

#ifndef SNAKEHEAD_VM_C_STACK_MARGIN
#define SNAKEHEAD_VM_C_STACK_MARGIN 3072
#endif
// Whether the native stack is nearly used up, RecursionError pending: on a microcontroller by
// snakehead_stack_left(), elsewhere by the thread's bounds (snakehead::stack_short).
bool c_stack_low()
{
    if ((linked.stack_left == nullptr || linked.stack_left() >= SNAKEHEAD_VM_C_STACK_MARGIN)
        && !snakehead::stack_short(ctx())) [[likely]]
        return false;
    raise_recursion();
    return true;
}
// The same in a walk of nested values (text, ==, hash, order), which may have an exception pending already
inline bool nested_check() { return raised() || c_stack_low(); }

// A list of Anys, a dict, a set, an object of a class of the program's: what the runtime does not print
bool is_own_object(const Object* o)
{
    return is_any_list(o) || is_typed_ref(o) || is_a_dict(o) || is_dict_type_s(o->type) || is_dict_type_i(o->type)
        || is_tuple_object(o) || is_set_or_view(o)   // (dynamic code made them)
        || (o->type->trace == trace_vobj && !is_instance(o, &BaseException::descriptor));
}

// str(e), or the inside of repr(e), where an argument is an object of the VM's own,
// which the runtime does not print: printed as the VM prints it, as BaseException.__str__
// and __repr__ do. false where every argument is the runtime's to print.
bool vm_exception_text(BaseException* e, bool as_repr, std::string* out)
{
    if (e->args() == nullptr)
        return false;
    if (const unsigned there = as_repr || !is_instance(e, &OSError::descriptor) ? 0 : snakehead::os_error_there(e); (there & 4) != 0 || (there & 3) == 3) {   // OSError.__str__: its file names are not in its args
        const snakehead::Any win = os_error_attribute(e, 4), file = os_error_attribute(e, 2), file2 = os_error_attribute(e, 3);
        *out = (win.is_none() ? "[Errno " + any_text(from_any(os_error_attribute(e, 0)), true) : "[WinError " + any_text(from_any(win), true)) + "] ";
        *out += any_text(from_any(os_error_attribute(e, 1)), true);
        if ((there & 4) != 0)
            *out += ": " + any_text(from_any(file), false);
        if ((there & 4) != 0 && (there & 8) != 0)
            *out += " -> " + any_text(from_any(file2), false);
        return true;
    }
    const auto& items = static_cast<ListObject<snakehead::Any>*>(e->args())->items;
    bool own = false;
    for (const snakehead::Any& a : items)
#if SNAKEHEAD_VM_BORDER
        own = own || a.object() != nullptr;   // (the program's containers have a text of dynamic code's alone, too)
#else
        if (a.object() != nullptr && is_own_object(a.object()))
            own = true;
#endif
    if (!own)
        return false;
    const std::size_t n = items.size();
    std::string s;
    snakehead::repr_guard guard(e->args());
    if (n > 1 && guard.running())
        s = as_repr ? "..." : "(...)";
    else if (n == 1 && !as_repr)
        s = any_text(from_any(items[0]), !is_instance(e, &KeyError::descriptor));
    else {
        for (std::size_t i = 0; i < n; i++) {
            if (i > 0)
                s += ", ";
            s += any_text(from_any(static_cast<ListObject<snakehead::Any>*>(e->args())->items[i]), false);
        }
        if (!as_repr)
            s = "(" + s + ")";
    }
    *out = std::move(s);
    return true;
}

std::string exc_text(BaseException* e)
{
    std::string s;
    if (vm_exception_text(e, false, &s))
        return s;
    return exception_str(e).text();
}

std::string exc_repr(BaseException* e)
{
    if (std::string inner; vm_exception_text(e, true, &inner))
        return std::string(type_short_name(descriptor_of(e))) + "(" + inner + ")";
    return exception_repr(e).text();
}

// str(e) or repr(e) by the object's class (exc.own_str, exc.own_repr): its own method, whose raise
// is left pending, or its args; of None too
std::string exc_own_text(BaseException* e, bool to_str)
{
    if (e == nullptr)
        return "None";
    if (e->type->trace == trace_vobj) {
        const Func* f = to_str ? class_of(e)->str_ : class_of(e)->repr;
        if (f != nullptr) {
            Word arg = wp(e);
            const Word w = call_function(f, &arg, 1);
            return snakehead::raised() ? std::string() : as_str(w).text();
        }
    }
#if SNAKEHEAD_VM_LOADING
    if (derived_class(descriptor_of(e)) != nullptr)   // (its own is dynamic code: derive_class registered it)
        return (to_str ? snakehead::exception_own_str(e) : snakehead::exception_own_repr(e)).text();
#endif
#if SNAKEHEAD_VM_BORDER
    if (foreign_class(descriptor_of(e)))   // (compiled to C++)
        return (to_str ? snakehead::exception_own_str(e) : snakehead::exception_own_repr(e)).text();
#endif
    return to_str ? exc_text(e) : exc_repr(e);
}

// The generated __repr__ and __eq__ read each field: one not set is CPython's AttributeError (false: pending)
bool unset_field_check(Object* o, const std::uint32_t* fields, std::size_t n)
{
    if (class_of(o)->set_slot < 0)
        return true;
    Word v;
    for (std::size_t j = 0; j < n; j++)
        if (const std::uint32_t i = fields[j]; !read_field(o, i, &v))
            return snakehead::detail::raise_no_attribute(o, class_of(o)->fields[i].data()), false;
    return true;
}

// field i of o as a read finds it (unset_field_check has checked it can)
Word field_value(Object* o, std::uint32_t i)
{
    Word v = fields_of(o)[i];
    (void)read_field(o, i, &v);
    return v;
}

// str(e) of an exception whose script class has its own __str__ (the report, the traceback
// module: exception_text, which runs it under an entry of its own); a raise in it left pending
snakehead::str vm_exception_str(BaseException* e)
{
    Word arg = wp(e);
    const Word w = call_function(class_of(e)->str_, &arg, 1);
    if (snakehead::raised())
        return snakehead::str("");
    return as_str(w);
}

bool is_dynamic_iterator(const Object* o);   // dynamic.inc
bool is_script_object(const Object* o);

// repr(e) of one whose script class has its own __repr__ (snakehead::exception_own_repr)
snakehead::str vm_exception_repr(BaseException* e)
{
    Word arg = wp(e);
    const Word w = call_function(class_of(e)->repr, &arg, 1);
    if (snakehead::raised())
        return snakehead::str("");
    return as_str(w);
}

std::string object_text(Object* o, bool as_str);

// str(o) and repr(o) of an object in an exception's args (snakehead::register_object_str)
snakehead::str vm_object_text(Object* o, bool as_str)
{
    const VClass* c = class_of(o);
    const Func* f = as_str && c->str_ != nullptr ? c->str_ : c->repr;
    if (f == nullptr)
        return snakehead::str(std::string_view(object_text(o, as_str)));
    Word arg = wp(o);
    const Word w = call_function(f, &arg, 1);
    return snakehead::raised() ? snakehead::str("") : ::snakehead::vm::as_str(w);
}
snakehead::str vm_object_str(Object* o) { return vm_object_text(o, true); }
snakehead::str vm_object_repr(Object* o) { return vm_object_text(o, false); }

// what a class's own __str__ or __repr__ gave
std::string own_text(Word w) { return raised() ? std::string() : as_str_text(w); }
std::string object_text(Object* o, bool as_str)
{
    if (nested_check())
        return {};
    // (a built-in exception's object too, which dynamic code holds: its type is no VClass's)
    if (is_instance(o, &BaseException::descriptor)) {
        return exc_own_text(static_cast<BaseException*>(o), as_str);
    }
    if (!is_script_object(o))   // the runtime's own
        return snakehead::dyn::text(to_any(wp(o)), as_str);
    const VClass* c = class_of(o);
    const Func* f = as_str && c->str_ != nullptr ? c->str_ : c->repr;
    if (f != nullptr) {
        Word arg = wp(o);
        return own_text(call_function(f, &arg, 1));
    }
    if (c->keys_slot >= 0) {
        // a dict's repr, over its keys in the order they were added
        std::string s = "{";
        const list<Int> keys = list_at<Int>(td_keys(o));
        for (std::int64_t j = 0; j < keys.size().value(); j++) {
            const auto i = static_cast<std::uint32_t>(keys[Int(j)].value());
            if (j > 0)
                s += ", ";
            s += repr(str(c->fields[i])).text() + ": " + text_of(fields_of(o)[i], c->image, c->field_types[i], false);
        }
        return s + "}";
    }
    if (c->dataclass_repr) {
        if (!unset_field_check(o, c->repr_fields.data(), c->repr_fields.size()))
            return {};
        // a dataclass's repr guards against recursion, as CPython's recursive_repr: an object already being printed is "..."
        snakehead::repr_guard guard(o);
        if (guard.running())
            return "...";
        std::string s = (c->namedtuple ? short_name(c) : c->name) + "(";
        Word* fl = fields_of(o);
        for (std::size_t j = 0; j < c->repr_fields.size(); j++) {
            const std::uint32_t i = c->repr_fields[j];
            if (j > 0)
                s += ", ";
            s += std::string(c->fields[i]) + "=" + text_of(field_value(o, i), c->image, c->field_types[i], false);
        }
        return s + ")";
    }
    return "<" + (c->module == "builtins" ? std::string() : std::string(c->module) + ".") + c->name + " object at " + snakehead::detail::address_text(o) + ">";
}

}  // namespace


namespace {

// (a value's text, or "" with an exception pending, as those of the values after it)
std::string text_of(Word w, const Image* im, std::uint32_t t, bool as_str_)
{
    if (raised())
        return {};
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return to_text(iv(w));
    case T_FLOAT: return to_text(w.f);
    case T_BOOL: return w.i != 0 ? "True" : "False";
    case T_NONE: return "None";
    case T_STR: return as_str_ ? as_str_text(w) : repr(as_str(w)).text();
    case T_OPT: return w.p == nullptr ? std::string("None") : text_of(w, im, d.a, as_str_);
    case T_TYPE: return snakehead::type_repr(tdesc_of(w)).text();
    case T_ENUM: {
        // its own __str__ or __repr__ (a function of the member), called
        if (const std::uint32_t f = as_str_ ? d.str_fn : d.repr_fn; f != 0) {
            Word self = w;
            return own_text(call_function(im->funcrefs[f - 1], &self, 1));
        }
        if ((d.b & 32) != 0) {
            // a Flag's value (its bits, not a position): its name, a member's or its one-bit members'
            // joined by | (snakehead::flag_name); str() of an IntFlag its value (enum_cpp.ml's)
            const std::int64_t v = iv(w).value();
            const std::string name = flag_value_name(im, d, v);
            std::string ename = as_str_text(im->consts[d.a]);
            ename.erase(0, ename.rfind('.') + 1);   // (an inner class's __name__; npos + 1 is 0)
            if (as_str_) {
                if ((d.b & 64) != 0)
                    return std::to_string(v);
                return name.empty() ? ename + "(" + std::to_string(v) + ")" : ename + "." + name;
            }
            return "<" + ename + (name.empty() ? "" : "." + name) + ": " + std::to_string(v) + ">";
        }
        // str(): Enum's "Kind.RED", an IntEnum's or a StrEnum's value; repr(): "<Kind.RED: 1>"
        const std::int64_t i = iv(w).value();
        const Word name = im->consts[d.items[2 * i]], value = im->consts[d.items[2 * i + 1]];
        const bool is_str = (d.b & 16) != 0;
        const std::string vtext = is_str ? (as_str_ ? as_str_text(value) : repr(as_str(value)).text()) : to_text(iv(value));
        std::string qual = as_str_text(im->consts[d.a]);
        qual.erase(0, qual.rfind('.') + 1);
        qual += "." + as_str_text(name);
        if (as_str_)
            return (d.b & 15) == 0 ? qual : vtext;
        return "<" + qual + ": " + vtext + ">";
    }
    case T_LIST:
    case T_TUPOF: {
        snakehead::repr_guard guard(w.p);   // (one that holds itself)
        if (guard.running())
            return d.tag == T_LIST ? "[...]" : "(...)";
        std::string s = d.tag == T_LIST ? "[" : "(";
        std::int64_t n = 0;
        list_each(word_items(im, d.a) ? as_words(w.p) : w.p, [&](Word x) {
            if (n++ > 0)
                s += ", ";
            s += text_of(x, im, d.a, false);
        });
        if (d.tag == T_TUPOF)
            return s + (n == 1 ? ",)" : ")");
        return s + "]";
    }
    case T_DICT: {
        snakehead::repr_guard guard(w.p);
        if (guard.running())
            return "{...}";
        std::string s = "{";
        bool first = true;
        auto item = [&](const std::string& k, const Word& v) {
            if (!first)
                s += ", ";
            first = false;
            s += k + ": " + text_of(v, im, d.b, false);
        };
        if (is_dict_s(w.p)) {
            std::size_t at = 0;
            for (std::pair<str, Word> e{}; dict<str, Word>::of_object(static_cast<VDictS*>(w.p)).entry_from(at, e);) {
                const auto& [k, v] = e;
                item(repr(k).text(), v);
            }
        } else if (is_a_dict(w.p)) {   // (a dict of dynamic code whose values have a type to name)
            std::size_t at = 0;
            for (std::pair<AnyKey, Word> e{}; dict<AnyKey, Word>::of_object(static_cast<VDictA*>(w.p)).entry_from(at, e);) {
                const auto& [k, v] = e;
                item(text_of(k.w, im, d.a, false), v);
            }
        } else {
            std::size_t at = 0;
            for (std::pair<Int, Word> e{}; dict<Int, Word>::of_object(static_cast<VDictI*>(w.p)).entry_from(at, e);) {
                const auto& [k, v] = e;
                item(text_of(wI(k), im, d.a, false), v);
            }
        }
        return s + "}";
    }
    case T_TUPLE: {
        snakehead::repr_guard guard(w.p);
        if (guard.running())
            return "(...)";
        std::string s = "(";
        Word* f = fields_of(w.p);
        for (std::size_t i = 0; i < d.items.size(); i++) {
            if (i > 0)
                s += ", ";
            s += text_of(f[i], im, d.items[i], false);
        }
        if (d.items.size() == 1)
            s += ",";
        return s + ")";
    }
    case T_VIEW: {   // dict_keys(['a', 'b']), dict_values([1, 2]), dict_items([('a', 1)])
        static const char* const names[3] = {"dict_keys", "dict_values", "dict_items"};
        const TypeDesc& dd = im->types[d.a];
        const Word dw = fields_of(w.p)[0];
        std::string s = std::string(names[d.b]) + "([";
        bool first = true;
        auto item = [&](auto key_text, const Word& v) {
            if (!first)
                s += ", ";
            first = false;
            if (d.b == 0)
                s += key_text();
            else if (d.b == 1)
                s += text_of(v, im, dd.b, false);
            else
                s += "(" + key_text() + ", " + text_of(v, im, dd.b, false) + ")";
        };
        if (has_strs(dw.p)) {
            each_strs(dw.p, [&](const str& k, Word v) { item([&] { return repr(k).text(); }, v); });
        } else {
            for (auto [k, v] : dict<Int, Word>::of_object(static_cast<VDictI*>(dw.p)).items())
                item([&] { return text_of(wI(k), im, dd.a, false); }, v);
        }
        return s + "])";
    }
    case T_EXC:
        return exc_own_text(static_cast<BaseException*>(w.p), as_str_);
    case T_CLASS:
        if (w.p == nullptr)
            return "None";
        return object_text(w.p, as_str_);
    case T_GEN: return gen_text(w.p);
    case T_FUNC: return fn_text(w.p);
    case T_ANY:
        if (const std::int64_t m = any_member(w, im, d); m >= 0) {
            const TypeDesc& md = im->types[static_cast<std::size_t>(m)];
            if (md.tag != T_TUPOF)
                return text_of(w, im, static_cast<std::uint32_t>(m), false);
            std::string s = "(";   // (tuple[T, ...] held as a tuple of Anys)
            const std::int64_t n = tuple_size(w.p);
            for (std::int64_t i = 0; i < n; i++)
                s += (i > 0 ? ", " : "") + text_of(fields_of(w.p)[i], im, md.a, false);
            return s + (n == 1 ? ",)" : ")");
        }
        return any_text(w, as_str_);
    }
    return "?";
}

const Func* find_method(const VClass* c, std::string_view name);   // dynamic.inc
bool any_truth(Word w);

extern VClass tuple_class;
// an object of a script class (not a tuple)
bool is_script_object(const Object* o) { return o->type->trace == trace_vobj && o->type != &tuple_class.gctype; }

// a == b (name "__eq__") or a != b ("__ne__") of objects by a class's own method: a's, or b's
// first where b's class is a proper subclass of a's (CPython's reflected order, which asks the
// subclass first whether it overrides the method or inherits it), or b's where a's class has
// none. The other's where the first returns NotImplemented (snakehead::declined), and identity where
// both do. 1 or 0; -1 where neither class has the method.
//
// A typed __eq__'s `other: object` is the class (SPEC.md 8.1 item 28): it is not asked about an
// object of another one, or None.
bool eq_takes(const Func* f, Word other);
bool declines(Word w);   // whether an Any is NotImplemented
int user_compare(Object* a, Object* b, const char* name)
{
    if (!is_script_object(a))
        return -1;
    const VClass* ca = class_of(a);
    const bool eq = name[2] == 'e';
    // (object.__ne__, of a class without one: its __eq__ negated)
    bool a_negated = false, b_negated = false;
    const auto own = [&](const VClass* c, bool& negated) {
        const Func* f = find_method(c, name);
        negated = !eq && f == nullptr;
        return negated ? find_method(c, "__eq__") : f;
    };
    const Func* fa = own(ca, a_negated);
    if (fa != nullptr && !eq_takes(fa, wp(b)))
        fa = nullptr;
    const bool b_obj = b != nullptr && is_script_object(b);
    const Func* fb = b_obj ? own(class_of(b), b_negated) : nullptr;
    if (fb != nullptr && !eq_takes(fb, wp(a)))
        fb = nullptr;
    bool any = false;   // (one was asked, and declined)
    auto call = [](const Func* f, Object* self, Object* other) {
        Word args[2] = {wp(self), wp(other)};
        const Word r = call_function(f, args, 2);
        if (raised())
            return 0;
        if (f->rtype == 0 || f->image->types[f->rtype - 1].tag != T_ANY)
            return r.i != 0 ? 1 : 0;
        if (declines(r))   // (of a class of a loaded module)
            return snakehead::dyn::declined = true, 0;
        return any_truth(r) ? 1 : 0;
    };
    const bool b_first = fb != nullptr && class_of(b) != ca && is_instance(b, ca->descp);
    // (without a __ne__ of either, or with the __eq__ that a dataclass generates: the caller negates a == b)
    if (!eq && ((a_negated && (!b_obj || b_negated)) || (fa == nullptr && ca->dataclass_eq)))
        return -1;
    snakehead::Asking asking;
    for (const bool of_b : {b_first, !b_first}) {
        const Func* f = of_b ? fb : fa;
        if (f == nullptr)
            continue;
        const int r = of_b ? call(f, b, a) : call(f, a, b);
        if (!asking.no())
            return (r != 0) != (of_b ? b_negated : a_negated) ? 1 : 0;
        any = true;
    }
    return any ? ((a == b) == eq ? 1 : 0) : -1;
}

// two objects of script classes (or None): by the class's __eq__, the same one, or dataclasses
// of one class with equal fields. Inside a container (not direct) the same object is equal
// without a call, as CPython's list compares items.
bool object_equal(Object* a, Object* b, bool direct = false)
{
    if (a == b && (!direct || a == nullptr))
        return true;
    // (None's own == answers NotImplemented: the object's __eq__ is asked, reflected)
    if (a == nullptr || b == nullptr) {
        const int r = a == nullptr ? user_compare(b, a, "__eq__") : user_compare(a, b, "__eq__");
        return r > 0;
    }
    if (const int r = user_compare(a, b, "__eq__"); r >= 0)
        return r != 0;
    if (a == b)
        return true;
    // (any other object by identity: an object(), a built-in exception, whose type is no VClass's)
    if (a->type != b->type || a->type->extension == nullptr || !is_script_object(a))
        return false;
    const VClass* c = class_of(a);
    if (c->keys_slot >= 0) {
        // dicts': the same keys, each with an equal value
        const list<Int> ka = list_at<Int>(td_keys(a));
        if (ka.size().value() != list_size(td_keys(b)))
            return false;
        for (std::int64_t j = 0; j < ka.size().value(); j++) {
            const std::int64_t i = ka[Int(j)].value();
            if (!td_has(b, i))
                return false;
        }
        for (std::int64_t j = 0; j < ka.size().value(); j++) {
            const auto i = static_cast<std::uint32_t>(ka[Int(j)].value());
            if (!equal(fields_of(a)[i], fields_of(b)[i], c->image, c->field_types[i]))
                return false;
        }
        return true;
    }
    if (!c->dataclass_eq)
        return false;
    // field by field, as CPython 3.13's (self.x == other.x and ...): a field not set raises
    // AttributeError where the comparison reaches it; one object in both is asked all the same (but in a NamedTuple, a tuple)
    for (const std::uint32_t i : c->eq_fields) {
        if (!unset_field_check(a, &i, 1) || !unset_field_check(b, &i, 1) || !equal(field_value(a, i), field_value(b, i), c->image, c->field_types[i], !c->namedtuple))
            return false;
    }
    return true;
}

// (false too with an exception pending)
bool equal(Word a, Word b, const Image* im, std::uint32_t t, bool direct)
{
    if (nested_check())
        return false;
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return iv(a) == iv(b);   // (two Bigs of one value: one form per value is the library's)
    case T_BOOL:
    case T_NONE: return a.i == b.i;
    case T_FLOAT: return snakehead::detail::same_float(a.f, b.f) && (!direct || a.f == a.f);   // (a container's item: one nan is itself)
    case T_STR: return as_str(a) == as_str(b);
    case T_ENUM: case T_TYPE: return a.i == b.i;
    case T_OPT:
        if (im->types[d.a].tag == T_CLASS)
            return object_equal(a.p, b.p, direct);
        if (a.p == nullptr || b.p == nullptr)
            return a.p == b.p;
        return equal(a, b, im, d.a, direct);
    case T_LIST:
    case T_TUPOF: {
        if (list_size(a.p) != list_size(b.p))
            return false;
        const bool words = word_items(im, d.a);
        // (an element's __eq__ may change the lengths: read again, as CPython)
        for (std::int64_t i = 0; i < list_size(a.p) && i < list_size(b.p); i++)
            if (!equal(list_get_kept(a.p, words, i), list_get_kept(b.p, words, i), im, d.a))
                return false;
        return list_size(a.p) == list_size(b.p);
    }
    case T_TUPLE: {
        Word* x = fields_of(a.p);
        Word* y = fields_of(b.p);
        for (std::size_t i = 0; i < d.items.size(); i++)
            if (!equal(x[i], y[i], im, d.items[i]))
                return false;
        return true;
    }
    case T_CLASS: return object_equal(a.p, b.p, direct);
    case T_DICT: {   // the same keys, each with equal values (by the values' type), in any order
        if (a.p == b.p)
            return true;
        auto same = [&](auto x, auto y) {
            if (x.size() != y.size())
                return false;
            // by position: a value's __eq__ may change either dict (CPython's dict_equal)
            const auto& entries = x.object()->table.entries;
            for (std::size_t i = 0; i < entries.size(); i++) {
                if (!entries[i].live)
                    continue;
                const auto k = entries[i].key;
                const Word* w = y.find(k);
                if (w == nullptr || !equal(entries[i].value, *w, im, d.b))
                    return false;
            }
            return true;
        };
        if (is_a_dict(a.p) != is_a_dict(b.p))   // (a dict[str, Any] of either storage)
            return dicts_equal(a.p, b.p) > 0;
        if (is_a_dict(a.p)) {   // (looked up by the hashes a keeps)
            const auto& x = static_cast<VDictA*>(a.p)->table;
            const auto& y = static_cast<VDictA*>(b.p)->table;
            if (x.used != y.used)
                return false;
            for (std::size_t i = 0; i < x.entries.size(); ++i) {
                const auto e = x.entries[i];
                if (!e.live)
                    continue;
                const std::int64_t at = y.find(e.key, e.hash);
                if (at < 0 || !equal(e.value, y.entries[static_cast<std::size_t>(at)].value, im, d.b))
                    return false;
            }
            return true;
        }
        if (is_dict_s(a.p))
            return same(dict<str, Word>::of_object(static_cast<VDictS*>(a.p)), dict<str, Word>::of_object(static_cast<VDictS*>(b.p)));
        return same(dict<Int, Word>::of_object(static_cast<VDictI*>(a.p)), dict<Int, Word>::of_object(static_cast<VDictI*>(b.p)));
    }
    case T_ANY:
        if (direct)   // (one object in both is asked by its __eq__ all the same)
            if (const int r = dunder_equal(a, b); r >= 0)
                return r != 0;
        if (const std::int64_t m = any_member(a, im, d); m >= 0 && any_member(b, im, d) == m) {
            const TypeDesc& md = im->types[static_cast<std::size_t>(m)];
            if (md.tag != T_TUPLE && md.tag != T_TUPOF)
                return equal(a, b, im, static_cast<std::uint32_t>(m), direct);
            const std::int64_t n = tuple_size(a.p);
            if (n != tuple_size(b.p))
                return false;
            for (std::int64_t i = 0; i < n; i++)
                if (!equal(fields_of(a.p)[i], fields_of(b.p)[i], im, md.tag == T_TUPOF ? md.a : md.items[static_cast<std::size_t>(i)]))
                    return false;
            return true;
        }
        return direct ? any_eq(a, b) : any_same(a, b);   // (an object that is both is asked all the same)
    default: return a.p == b.p;
    }
}

bool truth(Word w, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT:
    case T_BOOL: return w.i != 0;
    case T_FLOAT: return w.f != 0.0;
    case T_NONE: return false;
    case T_STR: return w.p != nullptr && as_str(w).size() != 0;
    case T_LIST: case T_TUPOF: return list_size(w.p) != 0;
    case T_ENUM: {   // (an IntEnum's or a StrEnum's member as its value; an Enum's always true)
        if ((d.b & 32) != 0)   // (a Flag: its bits)
            return iv(w) != Int(0);
        const Word value = im->consts[d.items[2 * iv(w).value() + 1]];
        if ((d.b & 15) == 0)
            return true;
        return (d.b & 16) != 0 ? as_str(value).size() != 0 : iv(value) != Int(0);
    }
    case T_DICT:
        return has_strs(w.p) ? with_strs(w.p, [](auto d) { return d.size() != 0; })
                              : dict<Int, Word>::of_object(static_cast<VDictI*>(w.p)).size() != 0;
    case T_VIEW: return truth(fields_of(w.p)[0], im, d.a);
    case T_OPT: return w.p != nullptr && (im->types[d.a].tag == T_CLASS || truth(w, im, d.a));
    case T_ANY: return any_truth(w);
    default: return w.p != nullptr;
    }
}

// a and b of type t (an int, a float, a bool, a str, or a tuple or a list of those) in order: -1,
// 0 or 1, item by item and then by length, as CPython orders them (ORD); 2 where the first items
// that differ are unordered (a NaN), which no comparison holds for
int compare3(Word a, Word b, const Image* im, std::uint32_t t)
{
    if (raised())   // (by an __eq__)
        return 0;
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: case T_BOOL: { const Int x = iv(a), y = iv(b); return x < y ? -1 : y < x ? 1 : 0; }
    case T_ENUM: {   // (an IntFlag's values, in order)
        if ((d.b & 32) == 0)
            return 0;
        const Int x = iv(a), y = iv(b);
        return x < y ? -1 : y < x ? 1 : 0;
    }
    case T_FLOAT: return a.f < b.f ? -1 : b.f < a.f ? 1 : a.f == b.f ? 0 : 2;   // (2: unordered, a NaN)
    case T_STR: return as_str(a) < as_str(b) ? -1 : as_str(b) < as_str(a) ? 1 : 0;
    case T_TUPLE: {
        Word* x = fields_of(a.p);
        Word* y = fields_of(b.p);
        for (std::size_t i = 0; i < d.items.size(); i++) {
            // (items equal but unordered, as NaN: equal compares them first, as CPython does)
            if (equal(x[i], y[i], im, d.items[i]))
                continue;
            return compare3(x[i], y[i], im, d.items[i]);
        }
        return 0;
    }
    case T_CLASS: {   // an ordered dataclass's (its eq fields) or a NamedTuple's (its fields), in order
        const VClass* c = class_of(a.p);
        const std::size_t n = c->dataclass_eq ? c->eq_fields.size() : c->fields.size();
        for (std::size_t k = 0; k < n; k++) {
            const std::uint32_t i = c->dataclass_eq ? c->eq_fields[k] : static_cast<std::uint32_t>(k);
            if (!c->dataclass_eq && c->fields[i][0] == '<')
                continue;
            const Word x = field_value(a.p, i), y = field_value(b.p, i);
            if (equal(x, y, c->image, c->field_types[i]))
                continue;
            return compare3(x, y, c->image, c->field_types[i]);
        }
        return 0;
    }
    case T_LIST:
    case T_TUPOF: {
        const std::int64_t n = list_size(a.p), m = list_size(b.p);
        const bool words = word_items(im, d.a);
        for (std::int64_t i = 0; i < n && i < m; i++) {
            const Word x = list_get_kept(a.p, words, i), y = list_get_kept(b.p, words, i);
            if (equal(x, y, im, d.a))
                continue;
            return compare3(x, y, im, d.a);
        }
        return n < m ? -1 : m < n ? 1 : 0;
    }
    default: return 0;
    }
}

// -- the tuple class (fixed fields, built at start) ------------------------------------------

VClass tuple_class;

void init_tuple_class()
{
    if (tuple_class.gctype.trace != nullptr)
        return;
    tuple_class.name = "tuple";
    tuple_class.module = "builtins";
    tuple_class.field_offset = align8(sizeof(VTuple));
    tuple_class.gctype.trace = trace_vobj;
    tuple_class.gctype.extension = &tuple_class.desc;
    tuple_class.desc = Descriptor{"tuple", nullptr, &tuple_class.gctype, "builtins", 0, Kind::Class, 0, 0, 0, nullptr};
}

Object* new_tuple(std::uint32_t n, std::uint32_t tref)
{
    if (tuple_class.gctype.trace == nullptr) [[unlikely]]
        init_tuple_class();
    const std::size_t bytes = tuple_class.field_offset + n * sizeof(Word);
    void* p = snakehead::allocate(bytes);
    const snakehead::gc::Type* t = &tuple_class.gctype;
    std::memcpy(p, &t, sizeof t);
    adopt_new(p);
    static_cast<VObj*>(p)->nfields = n;
    static_cast<VTuple*>(p)->tref = tref;
    return static_cast<Object*>(p);
}

// A tuple held in an Any (dynamic code): its fields are Anys too (a typed tuple is boxed field
// by field, box_as)
inline bool is_tuple_object(const Object* o) { return o->type == &tuple_class.gctype; }
inline std::int64_t tuple_size(const Object* o) { return static_cast<const VObj*>(o)->nfields; }

// -- Any: one word (docs/design/microcontroller.md, 4.4) ---------------------------------------
// An Any (an explicit `Any`, and later every value of dynamic code) is one 8-byte word, boxed
// by NaN-boxing that favours pointers, as JavaScriptCore boxes its values:
//   - None (0) and a heap object's address are the word itself, as in typed registers, so the
//     collector's conservative scan sees them and boxing an object costs nothing;
//   - False and True are 6 and 7 (no object is there);
//   - an int of 48 bits has 0xFFFF in the top 16 bits; a larger one is boxed (an IntBox);
//   - any other word is a float: its bits plus 2**49 (every NaN made the canonical one first).
// The shared runtime's dynamic operations take a snakehead::Any (a 16-byte box); to_any and
// from_any convert, allocating only for an int beyond 48 bits.
namespace anyw {
constexpr std::uint64_t none = 0, false_ = 6, true_ = 7;
constexpr std::uint64_t int_tag = 0xFFFFull << 48;
constexpr std::uint64_t payload = (1ull << 48) - 1;
constexpr std::uint64_t float_offset = 1ull << 49;
constexpr std::int64_t int_min = -(std::int64_t{1} << 47), int_max = (std::int64_t{1} << 47) - 1;
inline bool is_int48(Word w) { return (w.u >> 48) == 0xFFFF; }
inline bool is_ref(Word w) { return w.u > true_ && w.u < (1ull << 48); }
inline bool is_float(Word w) { return w.u >= float_offset && !is_int48(w); }
}  // namespace anyw

VClass intbox_class;   // an int beyond 48 bits in an Any: one field, the int's word (iv)

void init_intbox_class()
{
    if (intbox_class.gctype.trace != nullptr)
        return;
    intbox_class.name = "int";
    intbox_class.module = "builtins";
    intbox_class.field_offset = align8(sizeof(VObj));
    // the word of a big int is the Big's address + 1: an edge the collector may move
    intbox_class.gctype.trace = [](snakehead::gc::Object* o, Tracer& t) noexcept { trace_int_word(t, fields_of(static_cast<Object*>(o))[0]); };
    intbox_class.gctype.extension = &intbox_class.desc;
    intbox_class.desc = Descriptor{"int", nullptr, &intbox_class.gctype, "builtins", 0, Kind::Int, 0, 0, 0, nullptr};
}

inline bool is_intbox(Word w) { return anyw::is_ref(w) && w.p->type == &intbox_class.gctype; }

// a type object in an Any (a T_TYPE word boxed): one field, the descriptor's address, which the
// collector does not follow (a descriptor is static, or the image's)
VClass typebox_class;

void init_typebox_class()
{
    if (typebox_class.gctype.trace != nullptr)
        return;
    typebox_class.name = "type";
    typebox_class.module = "builtins";
    typebox_class.field_offset = align8(sizeof(VObj));
    typebox_class.gctype.trace = [](snakehead::gc::Object*, Tracer&) noexcept {};
    typebox_class.gctype.extension = &snakehead::type_type;
#if SNAKEHEAD_VM_BORDER
    typebox_class.gctype.id = snakehead::detail::variant_type;   // (type_type is no type of objects: descriptor_of)
#endif
}

inline bool is_typebox(Word w) { return anyw::is_ref(w) && w.p->type == &typebox_class.gctype; }
inline bool is_typebox(const Object* o) { return o != nullptr && o->type == &typebox_class.gctype; }
Word box_type(const Descriptor* d);
// two type objects in Anys: the same class (`is` of two boxes)
inline bool same_typebox(Word x, Word y)
{
    return is_typebox(x) && is_typebox(y) && fields_of(x.p)[0].p == fields_of(y.p)[0].p;
}

enum AnyKind : std::uint8_t { A_NONE, A_BOOL, A_INT, A_FLOAT, A_OBJ };

inline AnyKind any_kind(Word w)
{
    if (w.u == anyw::none)
        return A_NONE;
    if (w.u == anyw::false_ || w.u == anyw::true_)
        return A_BOOL;
    if (anyw::is_int48(w))
        return A_INT;
    if (anyw::is_ref(w))
        return w.p->type == &intbox_class.gctype ? A_INT : A_OBJ;
    return A_FLOAT;
}

bool declines(Word w) { return is_typebox(w) && fields_of(w.p)[0].p == static_cast<const void*>(&snakehead::dyn::not_implemented); }
bool eq_takes(const Func* f, Word other)
{
    if (f->ptypes.size() < 2 || f->ptypes[1] == 0)
        return true;
    const auto& d = f->image->types[f->ptypes[1] - 1];
    if (d.tag == T_UNION) {
        Word x;
        return dyn_to(other, f->image, f->ptypes[1] - 1, &x);
    }
    return d.tag != T_CLASS || (any_kind(other) == A_OBJ && is_instance(other.p, f->image->classrefs[d.a].desc));
}

Word box_big_int(Int x);
inline Word box_int(Int x)
{
    Word w;
    if (x.is_small() && x.value() >= anyw::int_min && x.value() <= anyw::int_max) [[likely]] {
        w.u = anyw::int_tag | (static_cast<std::uint64_t>(x.value()) & anyw::payload);
        return w;
    }
    return box_big_int(x);
}
// (an int beyond 48 bits: an IntBox)
[[gnu::noinline]] Word box_big_int(Int x)
{
    init_intbox_class();
    void* p = snakehead::allocate(intbox_class.field_offset + sizeof(Word));
    const snakehead::gc::Type* t = &intbox_class.gctype;
    std::memcpy(p, &t, sizeof t);
    adopt_new(p);
    static_cast<VObj*>(p)->nfields = 1;
    shade_word(fields_of(static_cast<Object*>(p))[0] = wI(x));
    return wp(static_cast<Object*>(p));
}
Word box_type(const Descriptor* d)
{
    if (d == nullptr)
        return wp(nullptr);
    const bool marker = d == &snakehead::dyn::omitted;
    if (marker && omitted_box.p != nullptr)
        return omitted_box;
    init_typebox_class();
    void* p = snakehead::allocate(typebox_class.field_offset + sizeof(Word));
    const snakehead::gc::Type* t = &typebox_class.gctype;
    std::memcpy(p, &t, sizeof t);
    adopt_new(p);
    static_cast<VObj*>(p)->nfields = 1;
    shade_word(fields_of(static_cast<Object*>(p))[0] = wp(const_cast<Descriptor*>(d)));
    if (marker)
        omitted_box = wp(static_cast<Object*>(p));
    return wp(static_cast<Object*>(p));
}
inline Word box_int(std::int64_t v) { return box_int(Int(v)); }
inline Word box_float(double d)
{
    if (d != d)
        d = std::numeric_limits<double>::quiet_NaN();
    Word w;
    std::memcpy(&w.u, &d, sizeof d);
    if (d != d)
        w.u = 0x7ff8000000000000ull;
    w.u += anyw::float_offset;
    return w;
}
inline Word box_bool(bool b)
{
    Word w;
    w.u = b ? anyw::true_ : anyw::false_;
    return w;
}
inline Int any_Int(Word w)   // an A_INT word's int
{
    if (anyw::is_int48(w))
        return Int(static_cast<std::int64_t>(w.u << 16) >> 16);
    return iv(fields_of(w.p)[0]);
}
// an A_INT word's value as a machine integer (which is one: Int::value)
inline std::int64_t any_int(Word w) { return any_Int(w).value(); }
inline double any_float(Word w)   // an A_FLOAT word's value
{
    const std::uint64_t u = w.u - anyw::float_offset;
    double d;
    std::memcpy(&d, &u, sizeof d);
    return d;
}

// The dynamic operations' fast path (docs/design/microcontroller.md, 9.8, "Fast paths"): an
// arithmetic operation or a comparison of two ints of 48 bits, or of two floats, unary -, + and
// abs() of one, and the truth of a small value, done here without the shared runtime's
// snakehead::Any; false for anything else, a zero divisor included (an int result beyond 48 bits
// is boxed as box_int boxes one: an IntBox).
inline bool dyn_fast(snakehead::dyn::Op op, const Word* x, Word* out);
bool dyn_contains_fast(Word x, Word s, Word* out);   // dynamic.inc
// ... of two ints of 48 bits, in the loop itself: what most operands are
[[gnu::always_inline]] inline bool dyn_ints(snakehead::dyn::Op op, Word a, Word b, Word* out)
{
    using Op = snakehead::dyn::Op;
    if (((a.u & b.u) >> 48) != 0xFFFF)
        return false;
    const std::int64_t i = static_cast<std::int64_t>(a.u << 16) >> 16, j = static_cast<std::int64_t>(b.u << 16) >> 16;
    std::int64_t r;
    switch (op) {
    case Op::Add: case Op::IAdd: r = i + j; break;
    case Op::Sub: case Op::ISub: r = i - j; break;
    case Op::And: case Op::IAnd: r = i & j; break;
    case Op::Or: case Op::IOr: r = i | j; break;
    case Op::Eq: *out = wi(i == j); return true;
    case Op::Ne: *out = wi(i != j); return true;
    case Op::Lt: *out = wi(i < j); return true;
    case Op::Le: *out = wi(i <= j); return true;
    case Op::Gt: *out = wi(i > j); return true;
    case Op::Ge: *out = wi(i >= j); return true;
    default: return false;
    }
    if (r < anyw::int_min || r > anyw::int_max) [[unlikely]]
        return false;
    out->u = anyw::int_tag | (static_cast<std::uint64_t>(r) & anyw::payload);
    return true;
}
// == and != of two strs
inline bool dyn_strs(snakehead::dyn::Op op, Word a, Word b, Word* out)
{
    using Op = snakehead::dyn::Op;
    if ((op != Op::Eq && op != Op::Ne) || !anyw::is_ref(a) || !anyw::is_ref(b) || a.p->type != &StrObject::gc_type || b.p->type != &StrObject::gc_type)
        return false;
    *out = wi((a.p == b.p || as_str(a).view() == as_str(b).view()) == (op == Op::Eq));
    return true;
}
inline bool dyn_fast(snakehead::dyn::Op op, const Word* x, Word* out)
{
    using Op = snakehead::dyn::Op;
    const Word a = x[0];
    switch (op) {
    case Op::Pow:   // of two floats, the first above 0
        if (anyw::is_float(a) && anyw::is_float(x[1])) {
            const double base = any_float(a);
            if (base > 0.0)
                if (const double r = snakehead::library_pow(base, any_float(x[1])); std::isfinite(r)) {
                    *out = box_float(r);
                    return true;
                }
        }
        return false;
    case Op::Add: case Op::Sub: case Op::Mul: case Op::TrueDiv: case Op::FloorDiv: case Op::Mod:
    case Op::Eq: case Op::Ne: case Op::Lt: case Op::Le: case Op::Gt: case Op::Ge:
        break;
    case Op::IAdd: case Op::ISub: case Op::IMul: case Op::ITrueDiv: case Op::IFloorDiv: case Op::IMod:
        op = static_cast<Op>(static_cast<int>(op) - static_cast<int>(Op::IAdd));
        break;
    case Op::Truth:
        if (anyw::is_int48(a)) {
            *out = wi((a.u & anyw::payload) != 0 ? 1 : 0);
            return true;
        }
        if (a.u == anyw::none || a.u == anyw::false_ || a.u == anyw::true_) {
            *out = wi(a.u == anyw::true_ ? 1 : 0);
            return true;
        }
        return false;
    case Op::Contains:
        return dyn_contains_fast(a, x[1], out);
    case Op::NotContains:
        if (!dyn_contains_fast(a, x[1], out))
            return false;
        *out = wi(out->i == 0 ? 1 : 0);
        return true;
    case Op::Neg: case Op::Pos: case Op::Abs:
        if (anyw::is_int48(a)) {
            const std::int64_t i = static_cast<std::int64_t>(a.u << 16) >> 16;
            *out = box_int(op == Op::Pos ? i : op == Op::Neg ? -i : i < 0 ? -i : i);
            return true;
        }
        if (anyw::is_float(a)) {
            const double u = any_float(a);
            *out = box_float(op == Op::Pos ? u : op == Op::Neg ? -u : std::fabs(u));
            return true;
        }
        return false;
    default:
        return false;
    }
    const Word b = x[1];
    if (anyw::is_int48(a) && anyw::is_int48(b)) {
        const std::int64_t i = static_cast<std::int64_t>(a.u << 16) >> 16, j = static_cast<std::int64_t>(b.u << 16) >> 16;
        std::int64_t r;
        switch (op) {
        case Op::Add: r = i + j; break;   // (48-bit operands: no 64-bit overflow)
        case Op::Sub: r = i - j; break;
        case Op::Mul:
            if (__builtin_mul_overflow(i, j, &r))
                return false;
            break;
        case Op::FloorDiv:   // (floored, as CPython's; by zero: the shared runtime's error)
            if (j == 0)
                return false;
            r = i / j;
            if (i % j != 0 && (i < 0) != (j < 0))
                r--;
            break;
        case Op::Mod:
            if (j == 0)
                return false;
            r = i % j;
            if (r != 0 && (r < 0) != (j < 0))
                r += j;
            break;
        case Op::Eq: *out = wi(i == j); return true;
        case Op::Ne: *out = wi(i != j); return true;
        case Op::Lt: *out = wi(i < j); return true;
        case Op::Le: *out = wi(i <= j); return true;
        case Op::Gt: *out = wi(i > j); return true;
        case Op::Ge: *out = wi(i >= j); return true;
        case Op::TrueDiv:   // (48-bit ints are exact doubles: IEEE's division rounds as CPython's)
            if (j == 0)
                return false;
            *out = box_float(static_cast<double>(i) / static_cast<double>(j));
            return true;
        default: return false;
        }
        *out = box_int(r);
        return true;
    }
    // floats, or a float and an int of 48 bits (exact as a double, so its comparisons are CPython's)
    const bool fa = anyw::is_float(a), fb = anyw::is_float(b);
    if ((fa || fb) && (fa || anyw::is_int48(a)) && (fb || anyw::is_int48(b))) {
        const double u = fa ? any_float(a) : static_cast<double>(static_cast<std::int64_t>(a.u << 16) >> 16);
        const double v = fb ? any_float(b) : static_cast<double>(static_cast<std::int64_t>(b.u << 16) >> 16);
        switch (op) {
        case Op::Add: *out = box_float(u + v); return true;
        case Op::Sub: *out = box_float(u - v); return true;
        case Op::Mul: *out = box_float(u * v); return true;
        case Op::TrueDiv:
            if (v == 0.0)
                return false;   // (ZeroDivisionError: the shared runtime's)
            *out = box_float(u / v);
            return true;
        case Op::Eq: *out = wi(u == v); return true;
        case Op::Ne: *out = wi(u != v); return true;
        case Op::Lt: *out = wi(u < v); return true;
        case Op::Le: *out = wi(u <= v); return true;
        case Op::Gt: *out = wi(u > v); return true;
        case Op::Ge: *out = wi(u >= v); return true;
        default: return false;
        }
    }
    return false;
}

// type(x).__name__ of what an Any holds
// An enum's member held as an Any (a register keeps its position): an object of its type (an
// image's T_ENUM) and position, made at each boxing, with nothing for the collector to trace.
// It is equal to a member of its type at its position, and an IntEnum's or a StrEnum's to its
// value, as CPython's; it hashes as CPython's (Enum.__hash__ is its name's, IntEnum's and
// StrEnum's int's and str's) and shows as the member.
// (a position of 32 bits: 16 bytes on a 32-bit target, where an int64_t made it 24; open point 2)
struct EnumBox : Object {
    const Image* im;
    std::uint32_t t;
    std::uint32_t pos;
};
VClass enumbox_class;
void trace_nothing(snakehead::gc::Object*, Tracer&) noexcept {}
Word box_enum(const Image* im, std::uint32_t t, std::int64_t pos)
{
    VClass& c = enumbox_class;
    if (c.gctype.trace == nullptr) {
        c.name = "enum";
        c.module = "enum";
        c.gctype.trace = trace_nothing;
        c.gctype.extension = &c.desc;
        c.desc = Descriptor{"enum", nullptr, &c.gctype, "enum", 0, Kind::Class, 0, 0, 0, nullptr};
    }
    void* p = snakehead::allocate(sizeof(EnumBox));
    const snakehead::gc::Type* gt = &c.gctype;
    std::memcpy(p, &gt, sizeof gt);
    adopt_new(p);
    auto* e = static_cast<EnumBox*>(static_cast<Object*>(p));
    e->im = im;
    e->t = t;
    e->pos = static_cast<std::uint32_t>(pos);
    return wp(e);
}
const VClass* script_class(Word w);
// A typed module's Enum in dynamic code (compiler/ocaml/src/semantic/enum_twins.ml): the list of its members'
// objects there, by position, or null (dynamic code has none of it, or its module has not run yet)
Object* enum_twins(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    if (d.twin == 0)
        return nullptr;
    if (d.members == nullptr)
        d.members = find_named(linker.globals, "<enum>" + as_str_text(im->consts[d.twin - 1]));
    return d.members == nullptr ? nullptr : d.members->p;
}
inline const EnumBox* enum_box(Word w)
{
    return any_kind(w) == A_OBJ && w.p != nullptr && w.p->type == &enumbox_class.gctype ? static_cast<const EnumBox*>(w.p) : nullptr;
}
// its value, an IntEnum's or a StrEnum's (an int or a str Any), or none (a plain Enum's: 0 words)
inline bool enum_box_value(const EnumBox* e, Word* out)
{
    const TypeDesc& d = e->im->types[e->t];
    if ((d.b & 15) == 0)
        return false;
    const Word v = e->im->consts[d.items[2 * e->pos + 1]];
    *out = (d.b & 16) != 0 ? v : box_int(iv(v));
    return true;
}
// the position of w, a member of dynamic code's of Enum t; -1: it is none
std::int64_t enum_twin_position(Word w, const Image* im, std::uint32_t t)
{
    Object* all = any_kind(w) == A_OBJ ? enum_twins(im, t) : nullptr;
    if (all == nullptr)
        return -1;
    const VClass* c = script_class(w);
    if (c == nullptr || c != script_class(list_get(all, 0)))
        return -1;
    const TypeDesc& d = im->types[t];
    if (d.place < 0)
        for (std::size_t i = 0; i < c->fields.size(); i++)
            if (c->fields[i] == "_sort_order_")
                d.place = static_cast<std::int32_t>(i);
    const std::int64_t at = any_int(fields_of(w.p)[d.place]);   // (stdlib/_enum.py: its position)
    return at < list_size(all) && list_get(all, at).p == w.p ? at : -1;
}
// a member boxed before dynamic code had its own, as that one
Word enum_twin_of(Word w)
{
    if (const EnumBox* e = enum_box(w))
        if (Object* all = enum_twins(e->im, e->t))
            return list_get(all, e->pos);
    return w;
}
inline std::string enum_box_name(const EnumBox* e) { return as_str_text(e->im->consts[e->im->types[e->t].a]); }

bool is_bound_method(const Object* o);
bool same_method(const Object* a, const Object* b);
bool takes_any_eq(Word w);
int ranges_or_views_equal(Word a, Word b);

std::string any_tp_name(Word w) { return snakehead::dyn::tp_name(to_any(w)); }
const char* any_type_name(Word w)
{
    switch (any_kind(w)) {
    case A_NONE: return "NoneType";
    case A_BOOL: return "bool";
    case A_INT: return "int";
    case A_FLOAT: return "float";
    case A_OBJ:
        if (const EnumBox* e = enum_box(w)) {
            static thread_local std::string name;
            name = enum_box_name(e);
            return name.c_str();
        }
        if (is_typebox(w))
            return type_short_name(snakehead::dyn::type_of_value(to_any(w)));
        return is_bound_method(w.p) ? "method" : type_short_name(descriptor_of(w.p));
    }
    return "?";
}

snakehead::Any to_any(Word w)
{
    switch (any_kind(w)) {
    case A_NONE: return snakehead::Any();
    case A_BOOL: return snakehead::Any::of_bool(w.u == anyw::true_);
    case A_INT: return snakehead::Any::of_int(any_Int(w));
    case A_FLOAT: return snakehead::Any::of_float(any_float(w));
    case A_OBJ:
        if (is_typebox(w.p))
            return snakehead::Any::of_type(reinterpret_cast<const Descriptor*>(fields_of(w.p)[0].p));
        return snakehead::Any::of_object(descriptor_of(w.p), w.p);
    }
    return snakehead::Any();
}

Word from_any(const snakehead::Any& a)
{
    switch (a.kind()) {
    case Kind::None: return wp(nullptr);
    case Kind::Bool: return box_bool(a.bool_value());
    case Kind::Int: return box_int(a.int_value());
    case Kind::Float: return box_float(a.float_value());
    case Kind::Type: return box_type(a.type_value());
    default:
#if SNAKEHEAD_VM_BORDER
        if (a.object() != nullptr)
            return back(a);
#endif
        if (a.type() == &snakehead::tuple_type) {   // the runtime's tuple (a KeyError's key): the VM's
            const auto items = list<snakehead::Any>::of_object(static_cast<ListObject<snakehead::Any>*>(a.object()));
            const std::int64_t n = items.size().value();
            Object* t = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
            for (std::int64_t i = 0; i < n; i++)
                shade_word(fields_of(t)[i] = from_any(items[Int(i)]));
            return wp(t);
        }
        if (a.type() == &BytesObject::descriptor)   // (the empty one an object here too)
            return wbytes(bytes::of_object(static_cast<BytesObject*>(a.object())));
        return wp(a.object());
    }
    // a tuple of the runtime's (a KeyError's key: key_any), which is a list of Anys there
    if (Object* o = a.object(); a.type() == &snakehead::tuple_type && o->type == &ListObject<snakehead::Any>::gc_type) {
        const std::size_t n = static_cast<ListObject<snakehead::Any>*>(o)->items.size();
        Object* t = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        for (std::size_t i = 0; i < n; i++)
            shade_word(fields_of(t)[i] = from_any(static_cast<ListObject<snakehead::Any>*>(o)->items[i]));
        return wp(t);
    }
    return wp(a.object());
}

inline bool is_list_object(const Object* o)
{
    const auto* t = o->type;
    return t == &ListObject<Word>::gc_type || t == &ListObject<Int>::gc_type || t == &ListObject<double>::gc_type
        || t == &ListObject<bool>::gc_type || t == &ListObject<Object*>::gc_type || t == &ListObject<std::uint8_t>::gc_type
        || t == &ListObject<std::int8_t>::gc_type || t == &ListObject<std::int16_t>::gc_type
        || t == &ListObject<std::uint16_t>::gc_type || t == &ListObject<std::int32_t>::gc_type
        || t == &ListObject<std::uint32_t>::gc_type || t == &ListObject<float>::gc_type || is_typed_ref(o) || is_lent_list(o)
        || snakehead::dyn::is_copy(o) || is_taken(o);
}
inline bool is_dict_object(const Object* o) { return is_dict_type_s(o->type) || is_dict_type_i(o->type) || is_a_dict(o); }

// whether o is a dict of the storage a dict of type t has (by its keys: strs, or ints)
bool is_typed_dict(const Object* o, const Image* im, std::uint32_t t)
{
    return im->types[im->types[t].a].tag == T_STR ? is_dict_type_s(o->type) : is_dict_type_i(o->type);
}

std::int64_t any_member(Word w, const Image* im, const TypeDesc& d)
{
    if (d.items.empty() || any_kind(w) != A_OBJ)
        return -1;
    for (const std::uint32_t t : d.items) {
        const TypeTag tag = im->types[t].tag;
        if (tag == T_DICT ? is_dict_object(w.p) : tag == T_LIST ? is_list_object(w.p) : is_tuple_object(w.p))
            return t;
    }
    return -1;
}

// The element i of a list that is no reference to one, as an Any
Word any_of_item(Object* o, std::int64_t i)
{
    return visit_own_list(o, [&](auto l) -> Word {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        const auto x = l[Int(i)];
        if constexpr (std::is_same_v<T, Word>)
            return x;
        else if constexpr (std::is_same_v<T, Int>)
            return box_int(x);
        else if constexpr (std::is_same_v<T, double>)
            return box_float(x);
        else if constexpr (std::is_same_v<T, bool>)
            return box_bool(x);
        else if constexpr (std::is_same_v<T, float>)
            return box_float(static_cast<double>(x));
        else if constexpr (std::is_integral_v<T>)
            return box_int(static_cast<std::int64_t>(x));
        else
            return to_w(x);
    });
}
// ... and of any list
Word any_of_element(Object* o, std::int64_t i)
{
    if (is_typed_ref(o)) [[unlikely]]
        return typed_ref_item(o, i);
#if !defined(SNAKEHEAD_THREADS)   // (else under its lock)
    if (o->type == &ListObject<Word>::gc_type) {   // (what a loop walks)
        const auto& items = static_cast<ListObject<Word>*>(o)->items;
        if (static_cast<std::uint64_t>(i) < items.size()) [[likely]]
            return items[static_cast<std::size_t>(i)];
    }
#endif
    return any_of_item(o, i);
}

// The text of what an Any holds: its str() (as_str) or its repr(). A list's elements are read
// by its kind; a list of words (list[Any]) holds Anys.
// two dicts of dynamic code (dynamic.inc): equal (1), not (0), or not two dicts (-1)
int dicts_equal(Object* a, Object* b);
// a range of dynamic code (dynamic.inc): its text, and whether it is empty (-1: not a range)
bool range_text(Object* o, std::string* out);
int range_truth(Object* o);

bool is_set_or_view(const Object* o) { return is_set_object(o) || dview_kind(o) >= 0; }

// The text of an object of the VM's own, where one is held by an exception inside another's args (errors.cpp)
bool own_object_text(std::string& out, const snakehead::Any& a)
{
    if (a.object() == nullptr || !is_own_object(a.object()))
        return false;
    out += any_text(from_any(a), false);
    return true;
}

bool native_bound_text(Word w, std::string* out);   // the repr of a built-in type's method
// (as text_of: "" with an exception pending)
std::string any_text(Word w, bool as_str_)
{
    SNAKEHEAD_VM_DEFER(foreign(w), text_foreign(w, as_str_))
    if (nested_check())
        return {};
#if SNAKEHEAD_VM_LOADING
    if (is_module(w))
        return module_text(w);
#endif
    switch (any_kind(w)) {
    case A_NONE: return "None";
    case A_BOOL: return w.u == anyw::true_ ? "True" : "False";
    case A_INT: return to_text(any_Int(w));
    case A_FLOAT: return to_text(any_float(w));
    case A_OBJ: break;
    }
    Object* o = w.p;
    if (o->type == &StrObject::gc_type)
        return as_str_ ? as_str_text(w) : repr(as_str(w)).text();
    if (is_typebox(o))
        return snakehead::type_repr(reinterpret_cast<const Descriptor*>(fields_of(o)[0].p)).text();
    if (const EnumBox* e = enum_box(w))
        return text_of(wI(std::int64_t{e->pos}), e->im, e->t, as_str_);
    if (o->type == &BytesObject::gc_type)
        return snakehead::detail::bytes_repr(bview(w).view());
    if (is_array(o))
        return snakehead::detail::array_text(static_cast<ArrayObject*>(o));
    if (o->type == &ByteArrayObject::gc_type)
        return "bytearray(" + snakehead::detail::bytes_repr(bview(w).view(), true) + ")";
    if (is_list_object(o)) {
        snakehead::repr_guard guard(o);   // (one that holds itself)
        if (guard.running())
            return "[...]";
        std::string s = "[";
        bool first = true;
        visit_list(as_words(o), [&](auto l) {
            using T = std::remove_cvref_t<decltype(l.pop())>;
            for (const auto& x : l) {
                if (!first)
                    s += ", ";
                first = false;
                if constexpr (std::is_same_v<T, Word>)
                    s += any_text(x, false);
                else if constexpr (std::is_same_v<T, Int>)
                    s += to_text(x);
                else if constexpr (std::is_same_v<T, double>)
                    s += to_text(x);
                else if constexpr (std::is_same_v<T, bool>)
                    s += x ? "True" : "False";
                else if constexpr (std::is_same_v<T, float>)
                    s += to_text(static_cast<double>(x));
                else if constexpr (std::is_integral_v<T>)
                    s += to_text(Int(static_cast<std::int64_t>(x)));
                else
                    s += any_text(to_w(x), false);
            }
        });
        return s + "]";
    }
    if (std::string text; native_bound_text(w, &text))
        return text;
    if (is_set_object(o))
        return set_text(o);
    if (dview_kind(o) >= 0)
        return dview_text(o);
    if (is_a_dict(o)) {
        snakehead::repr_guard guard(o);   // (one that holds itself)
        if (guard.running())
            return "{...}";
        std::string s = "{";
        bool first = true;
        SNAKEHEAD_VM_HOLD(o);
        std::size_t at = 0;
        for (std::pair<AnyKey, Word> e{}; dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o)).entry_from(at, e);) {
            const auto& [k, v] = e;
            if (!first)
                s += ", ";
            first = false;
            s += any_text(k.w, false) + ": " + any_text(v, false);
        }
        return s + "}";
    }
    if (is_dict_s(o)) {
        snakehead::repr_guard guard(o);   // (one that holds itself)
        if (guard.running())
            return "{...}";
        std::string s = "{";
        bool first = true;
        SNAKEHEAD_VM_HOLD(o);
        std::size_t at = 0;
        for (std::pair<str, Word> e{}; dict<str, Word>::of_object(static_cast<VDictS*>(o)).entry_from(at, e);) {
            const auto& [k, v] = e;
            if (!first)
                s += ", ";
            first = false;
            s += repr(k).text() + ": " + any_text(v, false);
        }
        return s + "}";
    }
    if (std::string r; range_text(o, &r))
        return r;
    if (is_tuple_object(o)) {
        snakehead::repr_guard guard(o);   // (one that holds itself)
        if (guard.running())
            return "(...)";
        std::string s = "(";
        const std::int64_t n = tuple_size(o);
        for (std::int64_t i = 0; i < n; i++)
            s += (i > 0 ? ", " : "") + any_text(fields_of(o)[i], false);
        return s + (n == 1 ? ",)" : ")");
    }
    if (o->type == &gen_class_gctype())
        return gen_text(o);
    if (o->type == &fn_class_gctype())
        return fn_text(o);
    if (descriptor_of(o) != nullptr && is_instance(o, &BaseException::descriptor))   // (a class's own __str__ first)
        return object_text(o, as_str_);
    if (o->type->trace != trace_vobj && !is_dynamic_iterator(o))   // the runtime's own (object()): no VClass
        return snakehead::any_repr_text(to_any(wp(o)));
    return object_text(o, as_str_);
}

// -- snakehead.log: a record's values from the VM's (snakehead::log::value is C++'s) --------------------

namespace slog = snakehead::log;

slog::Value log_any(slog::Convert& c, Word w);
slog::Value log_typed(slog::Convert& c, Word w, const Image* im, std::uint32_t t);

// A value shown by its repr()
struct LogShown {
    Word w;
    const Image* im;   // null: an Any
    std::uint32_t t;
};
std::string log_text(const LogShown& s, bool as_str) { return s.im != nullptr ? text_of(s.w, s.im, s.t, as_str) : any_text(s.w, as_str); }
slog::Value log_shown(slog::Convert& c, const LogShown& s)
{
    return c.shown([](const void* p, std::string& out) { out = log_text(*static_cast<const LogShown*>(p), false); }, &s);
}

// The items of a container [o], each converted by [each](add), or "<cycle>"
template <class Each>
slog::Value log_items(slog::Convert& c, const Object* o, slog::Value::Kind kind, Each each)
{
    if (c.path != nullptr && c.path->holds(o))
        return c.text("<cycle>");
    if (c.depth >= slog::Convert::deepest)
        return c.text("<more>");
    ++c.depth;
    const slog::Path here{o, c.path};
    c.path = &here;
    slog::Items items;
    each(items);
    c.path = here.outer;
    --c.depth;
    return items.done(c.store, kind);
}

slog::Value log_object(slog::Convert& c, const LogShown& s)
{
    Object* o = s.w.p;
    const Descriptor* d = descriptor_of(o);
    if (d != nullptr && is_instance(o, &BaseException::descriptor))
        return c.exception(static_cast<BaseException*>(o));
    if (const Descriptor* m = slog::standard_class(d); m != nullptr)
        return c.standard(m, [](const void* p, std::string& out) { out = log_text(*static_cast<const LogShown*>(p), true); }, &s);
    return log_shown(c, s);
}

slog::Value log_typed(slog::Convert& c, Word w, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return c.integer(iv(w));
    case T_FLOAT: return slog::Value::of(w.f);
    case T_BOOL: return slog::Value::of(w.i != 0);
    case T_NONE: return slog::Value();
    case T_STR: return slog::Value::of(as_str(w).view());
    case T_OPT: return w.p == nullptr ? slog::Value() : log_typed(c, w, im, d.a);
    case T_ENUM: return c.member(text_of(w, im, t, false));
    case T_LIST:
    case T_TUPOF:
        return log_items(c, w.p, slog::Value::Kind::list, [&](slog::Items& items) {
            list_each(word_items(im, d.a) ? as_words(w.p) : w.p, [&](Word x) { items.add(log_typed(c, x, im, d.a)); });
        });
    case T_TUPLE:
        return log_items(c, w.p, slog::Value::Kind::list, [&](slog::Items& items) {
            for (std::size_t i = 0; i < d.items.size(); i++)
                items.add(log_typed(c, fields_of(w.p)[i], im, d.items[i]));
        });
    case T_DICT:
        if (is_a_dict(w.p))
            return log_any(c, w);
        if (!is_dict_s(w.p))
            break;
        return log_items(c, w.p, slog::Value::Kind::dict, [&](slog::Items& items) {
            for (auto [k, v] : dict<str, Word>::of_object(static_cast<VDictS*>(w.p)).items()) {
                items.add(slog::Value::of(k.view()));
                items.add(log_typed(c, v, im, d.b));
            }
        });
    case T_EXC:
    case T_CLASS: return w.p == nullptr ? slog::Value() : log_object(c, {w, im, t});
    case T_ANY:
        if (const std::int64_t m = any_member(w, im, d); m >= 0 && im->types[static_cast<std::size_t>(m)].tag != T_TUPOF)
            return log_typed(c, w, im, static_cast<std::uint32_t>(m));
        return log_any(c, w);
    default: break;
    }
    return log_shown(c, {w, im, t});
}

slog::Value log_any(slog::Convert& c, Word w)
{
    if (snakehead::raised())   // (by an item before it)
        return slog::Value();
    switch (any_kind(w)) {
    case A_NONE: return slog::Value();
    case A_BOOL: return slog::Value::of(w.u == anyw::true_);
    case A_INT: return c.integer(any_Int(w));
    case A_FLOAT: return slog::Value::of(any_float(w));
    case A_OBJ: break;
    }
    Object* o = w.p;
    if (o->type == &StrObject::gc_type)
        return slog::Value::of(as_str(w).view());
    if (enum_box(w) != nullptr)
        return c.member(any_text(w, false));
    if (is_typebox(o))
        return log_shown(c, {w, nullptr, 0});
    if (is_list_object(o))
        return log_items(c, o, slog::Value::Kind::list, [&](slog::Items& items) {
            for (std::int64_t i = 0; i < list_size(o); i++)
                items.add(log_any(c, any_of_element(o, i)));
        });
    if (is_dict_s(o))
        return log_items(c, o, slog::Value::Kind::dict, [&](slog::Items& items) {
            for (auto [k, v] : dict<str, Word>::of_object(static_cast<VDictS*>(o)).items()) {
                items.add(slog::Value::of(k.view()));
                items.add(log_any(c, v));
            }
        });
    if (is_a_dict(o))
        return log_items(c, o, slog::Value::Kind::dict, [&](slog::Items& items) {
            for (auto [k, v] : dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o)).items()) {
                if (snakehead::raised())
                    return;
                if (any_kind(k.w) != A_OBJ || k.w.p == nullptr || k.w.p->type != &StrObject::gc_type)
                    return snakehead::raise_built(FaultKind::TypeError, [&] { return std::string("log: a dict's keys must be strs, not ") + any_type_name(k.w); });
                items.add(slog::Value::of(as_str(k.w).view()));
                items.add(log_any(c, v));
            }
        });
    if (is_tuple_object(o))
        return log_items(c, o, slog::Value::Kind::list, [&](slog::Items& items) {
            for (std::int64_t i = 0; i < tuple_size(o); i++)
                items.add(log_any(c, fields_of(o)[i]));
        });
    if (is_set_object(o))
        return snakehead::raise_kind(FaultKind::TypeError, "log: a set has no order; pass sorted(s)"), slog::Value();
    // an Enum's member of dynamic code (stdlib/_enum.py): Color.RED, whatever its __str__ and __repr__
    if (const VClass* k = script_class(w); k != nullptr && std::ranges::find(k->fields, "_sort_order_") != k->fields.end())
        if (const auto at = std::ranges::find(k->fields, "_name_"); at != k->fields.end())
            if (const Word name = fields_of(o)[at - k->fields.begin()]; any_kind(name) == A_OBJ && name.p->type == &StrObject::gc_type)
                return c.text(std::string(any_type_name(w)) + "." + std::string(as_str(name).view()));
    return log_object(c, {w, nullptr, 0});
}

// A record's values: a dict, which is no level of theirs
slog::Value log_values(slog::Convert& c, Word w)
{
    c.depth = -1;
    const slog::Value v = log_any(c, w);
    c.depth = 0;
    return v;
}

// A record's value as the program's Record holds it: an Any's word
Word log_word(const slog::Value& v)
{
    switch (v.kind) {
    case slog::Value::Kind::none: return wp(nullptr);
    case slog::Value::Kind::boolean: return box_bool(v.b);
    case slog::Value::Kind::integer: return box_int(Int(v.i));
    case slog::Value::Kind::digits: return box_int(snakehead::parse_int(str(v.text())));
    case slog::Value::Kind::real: return box_float(v.f);
    case slog::Value::Kind::text: return of_str(str(v.text()));
    case slog::Value::Kind::list: {
        Object* out = new_list(K_W);
        for (std::uint32_t i = 0; i < v.size; ++i)
            list_append(out, log_word(v.items[i]));
        return wp(out);
    }
    case slog::Value::Kind::dict: {
        dict<str, Word> d;
        d.object()->type = dict_variant<str, v_refs>();   // (its values Anys)
        for (std::uint32_t i = 0; i < v.size; ++i)
            d.set(str(v.items[2 * i].text()), log_word(v.items[2 * i + 1]));
        return wp(d.object());
    }
    }
    return wp(nullptr);
}

void log_native(int which, Word* a, int n, Word* r)
{
    const Image* im = native_image;
    // (the values of a call: each a word and its type's index)
    const auto values = [&](slog::Convert& c, int from, std::string_view keys, auto add) {
        for (int i = from; i + 1 < n; i += 2) {
            const std::size_t end = keys.find(' ');
            add(keys.substr(0, end), log_typed(c, a[i], im, static_cast<std::uint32_t>(iv(a[i + 1]).value())));
            keys.remove_prefix(end == std::string_view::npos ? keys.size() : end + 1);
        }
    };
    *r = wp(nullptr);
    switch (which) {
    case 0:   // logger, level, msg, keys, file, line, func, the values
    case 1: {   // the logger's own values before them
        const Word* p = a + which;
        slog::Call call(as_str(p[0]), iv(p[1]), as_str(p[2]), as_str(p[3]), as_str(p[4]), iv(p[5]), as_str(p[6]));
        if (call.dropped())
            return;
        const str keys = as_str(p[3]);
        values(call.convert(), which + 7, keys.view(), [&](std::string_view k, const slog::Value& v) { call.values().add(k, v); });
        if (which == 1)
            if (const slog::Value own = log_values(call.convert(), a[0]); !snakehead::raised())
                call.values().add_all(own);
        if (!call.written())
            *r = log_word(call.values().dict());
        return;
    }
    default: break;
    }
    slog::Store store;
    slog::Convert c(store);
    const auto record = [&](const Word* p) {   // time_ns, level, logger, msg, (values), file, line, func, thread, span, trace_id, span_id
        return slog::Record{slog::number(iv(p[0])), slog::level_number(iv(p[1])), as_str(p[2]).view(), as_str(p[3]).view(), as_str(p[5]).view(), as_str(p[7]).view(),
                            as_str(p[9]).view(), as_str(p[10]).view(), as_str(p[11]).view(), slog::number(iv(p[6])), slog::number(iv(p[8])), true, nullptr};
    };
    switch (which) {
    case 2: {   // keys, the values
        const str keys = as_str(a[0]);
        slog::Items items;
        values(c, 1, keys.view(), [&](std::string_view k, const slog::Value& v) {
            items.add(slog::Value::of(k));
            items.add(v);
        });
        if (!snakehead::raised())
            *r = log_word(items.done(store, slog::Value::Kind::dict));
        return;
    }
    case 3:
        if (const slog::Value v = log_values(c, a[0]); !snakehead::raised())
            *r = log_word(slog::clean(store, v));
        return;
    case 4:
        if (const slog::Value v = log_values(c, a[0]); !snakehead::raised())
            slog::set_values(v);
        return;
    case 5:
        if (const slog::Value v = log_values(c, a[5]); !snakehead::raised())
            slog::write(iv(a[0]), record(a + 1), v);
        return;
    case 6:
        if (const slog::Value v = log_values(c, a[7]); !snakehead::raised())
            *r = of_str(str(std::string_view(slog::format(iv(a[0]), a[1].i != 0, a[2].i != 0, record(a + 3), v))));
        return;
    default: return;
    }
}

// x == y of two Anys, as CPython compares them: numbers by value (a bool is an int), strs by
// their text, lists element by element, objects by identity (a dataclass by its fields).
bool is_namedtuple_w(Word w);   // dynamic.inc
Word as_tuple_w(Word w);
const Func* find_method(const VClass* c, std::string_view name);
// (false too with an exception pending)
// (two items of a container: any_equal, and the same nan)
bool any_same(Word a, Word b) { return any_equal(a, b) || same_nan(a, b); }
bool any_equal(Word a, Word b)
{
    SNAKEHEAD_VM_DEFER(foreign(a) || foreign(b), defer_truth(snakehead::dyn::Op::Eq, {a, b}))
    if (nested_check())
        return false;
    // an enum's member: one of its type at its position; an IntEnum's or a StrEnum's as its value
    if (enum_box(a) != nullptr || enum_box(b) != nullptr) {
        a = enum_twin_of(a);
        b = enum_twin_of(b);
    }
    const EnumBox* ea = enum_box(a);
    const EnumBox* eb = enum_box(b);
    if (ea != nullptr && eb != nullptr && ea->im == eb->im && ea->t == eb->t)
        return ea->pos == eb->pos;
    if (ea != nullptr || eb != nullptr) {
        Word va, vb;
        if (ea != nullptr && !enum_box_value(ea, &va))
            return false;
        if (eb != nullptr && !enum_box_value(eb, &vb))
            return false;
        return any_equal(ea != nullptr ? va : a, eb != nullptr ? vb : b);
    }
    if (is_typebox(a) || is_typebox(b))   // type objects: the same class, or unions of the same types
        return is_typebox(a) && is_typebox(b)
               && snakehead::dyn::type_identity(reinterpret_cast<const Descriptor*>(fields_of(a.p)[0].p)) == snakehead::dyn::type_identity(reinterpret_cast<const Descriptor*>(fields_of(b.p)[0].p));
    if (is_namedtuple_w(a) || is_namedtuple_w(b)) {   // a tuple too, unless its class has an __eq__ of its own
        auto own = [](Word w) { return is_namedtuple_w(w) && find_method(class_of(w.p), "__eq__") != nullptr; };
        const Word s = as_tuple_w(a), t = as_tuple_w(b);
        if (any_kind(s) == A_OBJ && any_kind(t) == A_OBJ && is_tuple_object(s.p) && is_tuple_object(t.p) && !own(a) && !own(b))
            return any_equal(s, t);
    }
    const AnyKind ka = any_kind(a), kb = any_kind(b);
    // an object and a value of another kind: its class's __eq__, where that takes any value (one
    // written `other: object` takes its own class: SPEC.md 8.1 item 28)
    if ((ka == A_OBJ || kb == A_OBJ) && !(ka == kb && a.p->type == b.p->type) && takes_any_eq(a) != takes_any_eq(b))
        if (const int r = dunder_equal(a, b); r >= 0)
            return r != 0;
    // (ints as Int: a big one compared as it is)
    auto number = [](Word w, AnyKind k, double* f, Int* i) {
        if (k == A_BOOL) {
            *i = Int(w.u == anyw::true_ ? 1 : 0);
            return 1;
        }
        if (k == A_INT) {
            *i = any_Int(w);
            return 1;
        }
        if (k == A_FLOAT) {
            *f = any_float(w);
            return 2;
        }
        return 0;
    };
    double fa = 0, fb = 0;
    Int ia, ib;
    const int na = number(a, ka, &fa, &ia), nb = number(b, kb, &fb, &ib);
    if (na != 0 || nb != 0) {
        if (na == 0 || nb == 0)
            return false;
        if (na == 1 && nb == 1)
            return ia == ib;
        if (na == 2 && nb == 2)
            return fa == fb;
        return na == 1 ? ia == fb : ib == fa;
    }
    if (ka == A_NONE || kb == A_NONE)
        return ka == kb;
    if (a.p == b.p || same_method(a.p, b.p))
        return true;
    if (a.p->type == &StrObject::gc_type)
        return b.p->type == &StrObject::gc_type && as_str(a) == as_str(b);
    if (const int same = value_equal(a, b); same >= 0)
        return same > 0;
    if (is_array(a.p) || is_array(b.p)) {
        bool same = false;
        if (is_array(a.p) && is_array(b.p))
            on_array(a, [&](auto x, auto) { on_array(b, [&](auto y, auto) { same = x.equals(y); }); });
        return same;
    }
    if (is_bytes_like(a.p) || is_bytes_like(b.p))   // (a bytes equals a bytearray of its bytes)
        return is_bytes_like(a.p) && is_bytes_like(b.p) && bview(a).view() == bview(b).view();
    if (is_list_object(a.p) && is_list_object(b.p)) {
        if (list_size(a.p) != list_size(b.p))
            return false;
        const CompareDepth depth;
        for (std::int64_t i = first_apart(a.p, b.p, 0); i < list_size(a.p) && i < list_size(b.p); i = first_apart(a.p, b.p, i + 1))
            if (!any_same(any_of_element(a.p, i), any_of_element(b.p, i)))
                return false;
        return list_size(a.p) == list_size(b.p);
    }
    if (is_tuple_object(a.p) && is_tuple_object(b.p)) {
        const std::int64_t n = tuple_size(a.p);
        if (n != tuple_size(b.p))
            return false;
        const CompareDepth depth;
        for (std::int64_t i = first_apart(a.p, b.p, 0); i < n; i = first_apart(a.p, b.p, i + 1))
            if (!any_same(fields_of(a.p)[i], fields_of(b.p)[i]))
                return false;
        return true;
    }
    if (const int r = ranges_or_views_equal(a, b); r >= 0)
        return r != 0 && !raised();
    const CompareDepth depth;   // (of a dict's values and a class's __eq__)
    if (raised())
        return false;
    if (int r = dicts_equal(a.p, b.p); r >= 0)
        return r != 0 && !raised();
    if (is_set_object(a.p) || is_set_object(b.p))
        return is_set_object(a.p) && is_set_object(b.p) && sets_equal(a.p, b.p);
    if (const int r = dunder_equal(a, b); r >= 0)   // a class's __eq__ (dynamic.inc)
        return r != 0;
    return object_equal(a.p, b.p);
}

bool any_truth(Word w)
{
    SNAKEHEAD_VM_DEFER(foreign(w), defer_truth(snakehead::dyn::Op::Truth, {w}))
    switch (any_kind(w)) {
    case A_NONE: return false;
    case A_BOOL: return w.u == anyw::true_;
    case A_INT: return any_Int(w) != 0;
    case A_FLOAT: return any_float(w) != 0.0;
    case A_OBJ: break;
    }
    if (is_bytes_like(w.p) || is_array(w.p))
        return bview(w).size != 0;
    if (w.p->type == &StrObject::gc_type)
        return as_str(w).size() != 0;
    if (const EnumBox* e = enum_box(w))
        return truth(wI(std::int64_t{e->pos}), e->im, e->t);
    if (is_list_object(w.p))
        return list_size(w.p) != 0;
    if (is_tuple_object(w.p))
        return tuple_size(w.p) != 0;
    if (const int r = range_truth(w.p); r >= 0)
        return r != 0;
    if (is_dict_s(w.p))
        return dict<str, Word>::of_object(static_cast<VDictS*>(w.p)).size() != 0;
    if (is_a_dict(w.p))
        return dict<AnyKey, Word>::of_object(static_cast<VDictA*>(w.p)).size() != 0;
    if (is_set_object(w.p))
        return set_used(w.p) != 0;
    if (dview_kind(w.p) >= 0)
        return any_truth(fields_of(w.p)[0]);
    if (is_dict_type_i(w.p->type))
        return dict<Int, Word>::of_object(static_cast<VDictI*>(w.p)).size() != 0;
    if (const int r = dunder_truth(w); r >= 0)   // a class's __bool__ or __len__ (dynamic.inc)
        return r != 0;
    return true;
}

// whether w is of a type held as an Any word: any value, a bytes, a bytearray, an array of ints or of floats
inline bool fits_any(Word w, const TypeDesc& d)
{
    if (d.a == 5)
        return any_kind(w) == A_OBJ && w.p != nullptr && (has_strs(w.p) || foreign_dict(w));
    if (d.a > 2)
        return any_kind(w) == A_OBJ && is_array(w.p) && (static_cast<const ArrayObject*>(w.p)->code == 'f' || static_cast<const ArrayObject*>(w.p)->code == 'd') == (d.a == 4);
    return d.a == 0 || (any_kind(w) == A_OBJ && w.p->type == (d.a == 1 ? &BytesObject::gc_type : &ByteArrayObject::gc_type));
}

// an IntEnum's member of dynamic code (text: a StrEnum's), and the int or the str it is (dynamic.inc)
bool enum_prim(Word w, bool text, Word* out);
bool enum_value_read(const snakehead::Any& a, snakehead::Any& out);

// isinstance(w, what) of an Any: a type of the image's table, or (cls) a classref
bool is_type(Word w, const Image* im, std::uint32_t t);
bool any_isinstance(Word w, const Image* im, bool cls, std::uint32_t what)
{
    const AnyKind k = any_kind(w);
    if (cls)
        return k == A_OBJ && is_instance(w.p, im->classrefs[what].desc);
    switch (im->types[what].tag) {
    case T_INT: { Word x; return k == A_INT || k == A_BOOL || (k == A_OBJ && enum_prim(w, false, &x)); }
    case T_FLOAT: return k == A_FLOAT;
    case T_BOOL: return k == A_BOOL;
    case T_NONE: return k == A_NONE;
    case T_STR: { Word x; return k == A_OBJ && (w.p->type == &StrObject::gc_type || enum_prim(w, true, &x)); }
    case T_LIST: return k == A_OBJ && (is_list_object(w.p) || foreign_list(w));
    case T_DICT: return k == A_OBJ && (is_dict_object(w.p) || foreign_dict(w));
    case T_ENUM: { const EnumBox* e = enum_box(w); return (e != nullptr && e->im == im && e->t == what) || enum_twin_position(w, im, what) >= 0; }
    case T_TUPOF:
        if (im->types[im->types[what].a].tag == T_ANY)   // tuple[Any, ...]: any tuple
            return (k == A_OBJ && is_tuple_object(w.p)) || is_namedtuple_w(w);
        [[fallthrough]];
    case T_TUPLE: { Word x; return dyn_to(w, im, what, &x, true); }
    case T_KIND:
        return k == A_OBJ && (im->types[what].a == 0 ? is_dict_object(w.p) || foreign_dict(w)
                              : is_set_object(w.p) && is_frozenset_object(w.p) == (im->types[what].a == 2));
    case T_ANY: return fits_any(w, im->types[what]);
    default: return false;
    }
}

// what an UNBOX names, as a TypeError's text says it
const char* any_expected(const Image* im, bool cls, std::uint32_t what)
{
    if (cls)
        return type_short_name(im->classrefs[what].desc);
    switch (im->types[what].tag) {
    case T_INT: return "int";
    case T_FLOAT: return "float";
    case T_BOOL: return "bool";
    case T_STR: return "str";
    case T_LIST: return "list";
    case T_DICT: return "dict";
    case T_TUPLE: case T_TUPOF: return "tuple";
    case T_ANY: return im->types[what].a == 5 ? "dict" : im->types[what].a == 1 ? "bytes" : im->types[what].a == 2 ? "bytearray" : im->types[what].a == 3 ? "array[int]" : im->types[what].a == 4 ? "array[float]" : "object";
    default: return "object";
    }
}

// (where: K[where - 1] names the field read, 0: none)
// R[A] = an Any read as `what` (UNBOX): true with the value in *out; false with TypeError
// pending (snakehead.narrow()'s text when `narrow`), as the C++ path's unbox_* and narrow_any_*. `member`: of a union,
// which a bool of dynamic code is in as it was given: narrowed to int it is that int
bool any_unbox(Word w, const Image* im, bool cls, std::uint32_t what, bool narrow, std::uint32_t where, Word* out, bool member = false)
{
    const AnyKind k = any_kind(w);
    bool ok = false;
    if (cls) {
        ok = k == A_OBJ && is_instance(w.p, im->classrefs[what].desc);
        *out = w;
    } else {
        switch (im->types[what].tag) {
        case T_INT:
            ok = k == A_INT;
            if (member && k == A_BOOL) {
                *out = wI(w.u == anyw::true_ ? 1 : 0);
                return true;
            }
            if (Word x; !ok && k == A_OBJ && enum_prim(w, false, &x))
                ok = true, w = x;
            if (ok)
                *out = wI(any_Int(w));
            break;
        case T_FLOAT:
            ok = k == A_FLOAT;
            if (ok)
                *out = wf(any_float(w));
            break;
        case T_BOOL:
            ok = k == A_BOOL;
            *out = wi(w.u == anyw::true_ ? 1 : 0);
            break;
        case T_STR: *out = w; ok = k == A_OBJ && (w.p->type == &StrObject::gc_type || enum_prim(w, true, out)); break;
        case T_LIST: {
            // a typed list (a union's member: list[int] | None) as its elements' kind keeps them
            // (vmgen's list_kind: an Optional of an int, a float or a bool in words, of a reference
            // in references)
            const TypeDesc& ed = im->types[im->types[what].a];
            TypeTag e = ed.tag;
            const bool opt_word = e == T_OPT && (im->types[ed.a].tag == T_INT || im->types[ed.a].tag == T_FLOAT || im->types[ed.a].tag == T_BOOL);
            const snakehead::gc::Type* want = e == T_INT || e == T_ENUM ? &ListObject<Int>::gc_type
                : e == T_FLOAT ? &ListObject<double>::gc_type
                : e == T_BOOL ? &ListObject<bool>::gc_type
                : e == T_ANY || opt_word ? &ListObject<Word>::gc_type
                : &ListObject<Object*>::gc_type;
            // (or, of a fixed-width type, at its width)
            const snakehead::gc::Type* narrow = im->types[what].b != 0 ? list_type_of(static_cast<int>(im->types[what].b)) : want;
#if SNAKEHEAD_VM_BORDER
            if (e == T_ANY && k == A_OBJ && foreign_list(w)) {   // (the program's list of Anys as it is; a typed one's items now)
                *out = w.p->type == &ListObject<snakehead::Any>::gc_type ? w : list_of_foreign(w);
                ok = true;
                break;
            }
#endif
            if (k == A_OBJ && is_typed_ref(w.p))
                w = wp(e == T_ANY && ed.items.empty() ? shared_words(w.p) : want == &ListObject<Word>::gc_type ? any_list_of(w.p) : typed_ref_of(w.p));
            ok = k == A_OBJ && ((is_gone(w.p) && e == T_ANY) || plain_type(w.p) == want || plain_type(w.p) == narrow || is_any_list(w.p));   // (or a list of dynamic code)
            *out = w;
            break;
        }
        case T_DICT:   // (a dict of dynamic code where a dict[str, Any] is read: itself, if its keys are strs)
            *out = w;
            ok = k == A_OBJ && (is_typed_dict(w.p, im, what) || ((is_a_dict(w.p) || foreign_dict(w)) && dyn_to(w, im, what, out)));
            break;
        case T_ENUM:
            if (const EnumBox* e = enum_box(w); e != nullptr && e->im == im && e->t == what) {
                ok = true;
                *out = wI(std::int64_t{e->pos});
            } else if (const std::int64_t at = enum_twin_position(w, im, what); at >= 0) {
                ok = true;
                *out = wI(at);
            }
            break;
        case T_TUPLE: case T_TUPOF: ok = dyn_to(w, im, what, out, true); break;   // (a tuple of Anys: a typed copy)
        case T_FUNC: ok = dyn_to(w, im, what, out); break;   // (a union's Callable member)
        case T_ANY: ok = fits_any(w, im->types[what]); *out = w; break;
        default: break;
        }
    }
    if (ok || raised())
        return ok && !raised();
    const char* expected = any_expected(im, cls, what);
    if (narrow)
        snakehead::detail::narrow_any_failed(expected, to_any(w));
    else {
#if SNAKEHEAD_VM_LOADING
        snakehead::loading::note_hint(expected, any_type_name(w));
#endif
        const std::string field = where != 0 ? as_str_text(im->consts[where - 1]) : std::string();
        snakehead::detail::raise_unbox(to_any(w), expected, where != 0 ? field.c_str() : nullptr);
    }
    return false;
}

// -- generators ------------------------------------------------------------------------------

// A generator: its function's frame while it is suspended (docs/design/microcontroller.md,
// 9.4). A Python generator suspends only its own frame, so it needs no stack of its own: a
// YIELD copies the frame's registers here, and a RESUME copies them back into a window at the
// top of the register file. Its registers are traced by their types, as the register file's are.
enum GenState : std::uint8_t { G_CREATED, G_SUSPENDED, G_RUNNING, G_FINISHED };

struct GenObj : Object {
    const Func* fn;
    std::uint32_t pc;         // where it resumes: after its GEN, or after the YIELD it is at
    std::uint16_t nregs;
    std::uint16_t send_reg;   // the register the value sent goes into (0xffff: none)
    GenState state;
    // the exception it handles (CPython's gi_exc_state), kept across its suspensions, and while
    // it runs its resumer's, which shows through where it handles none (as the C++ path's
    // Generator::exc_ and caller_exc_)
    BaseException* exc;
    BaseException* caller_exc;
    bool resumed_none;   // its last resumption sent None (next(), a for loop): gen.check_sent
#if SNAKEHEAD_VM_BORDER
    Object* theirs;      // what the program that holds the VM has for it (border.inc)
#endif
    Word* regs() { return reinterpret_cast<Word*>(reinterpret_cast<char*>(this) + align8(sizeof(GenObj))); }
};

void trace_gen(snakehead::gc::Object* g, Tracer& t) noexcept
{
    auto* o = static_cast<GenObj*>(static_cast<Object*>(g));
    trace_registers(t, o->fn, o->regs(), o->nregs);   // (as it left them at its last yield)
    t.edge(o->exc);
    t.edge(o->caller_exc);
#if SNAKEHEAD_VM_BORDER
    t.edge(o->theirs);
#endif
}

// The collector's keep test (SPEC.md 5.2 A8): a generator suspended inside a handler's region
// (a try with a finally or an except, a with) is handed over when nothing reaches it, and the
// VM closes it (close_handed_over), as the C++ path's keep_suspended does.
bool gen_keep(const snakehead::gc::Object* o) noexcept
{
    const auto* g = static_cast<const GenObj*>(static_cast<const Object*>(o));
    if (g->state != G_SUSPENDED)
        return false;
    const std::uint32_t at = g->pc - 1;   // its YIELD
    for (const Handler& h : g->fn->handlers)
        if (at >= h.start && at < h.end)
            return true;
    return false;
}

VClass gen_class;
const snakehead::gc::Type& gen_class_gctype() { return gen_class.gctype; }
bool yields_anys(const Object* gen)
{
    const Func* const f = static_cast<const GenObj*>(gen)->fn;
    const auto any = [f](std::uint32_t t) { return t != 0 && f->image->types[t - 1].any_value(); };
    return any(f->ytype) && any(f->gtype);
}

void close_dropped_gen(GenObj* g);
void finish_gen(GenObj* g);
// the runtime's close of a dropped generator, when a host's collection hands one over (a driver
// calling the VM: snakehead::collect): the VM closes it, or only finishes it
void close_for_runtime(snakehead::gc::Object* o, bool run)
{
    auto* g = static_cast<GenObj*>(static_cast<Object*>(o));
    if (run)
        close_dropped_gen(g);
    else
        finish_gen(g);
}

void init_gen_class()
{
    if (gen_class.gctype.trace != nullptr)
        return;
    gen_class.name = "generator";
    gen_class.module = "builtins";
    gen_class.gctype.trace = trace_gen;
    gen_class.gctype.rescan = true;   // a yield copies its registers in without the barrier
    gen_class.gctype.keep = gen_keep;
    gen_class.gctype.extension = &gen_class.desc;
    gen_class.desc = Descriptor{"generator", nullptr, &gen_class.gctype, "builtins", 0, Kind::Class, 0, 0, 0, nullptr};
    snakehead::set_generator_closer(&gen_class.gctype, close_for_runtime);
}

GenObj* new_gen(const Func* f)
{
    init_gen_class();
    void* p = snakehead::allocate(align8(sizeof(GenObj)) + f->nregs * sizeof(Word));
    const snakehead::gc::Type* t = &gen_class.gctype;
    std::memcpy(p, &t, sizeof t);
    auto* g = static_cast<GenObj*>(static_cast<Object*>(p));
    if (snakehead::gc::adopt(snakehead::gc::current_heap(), p, g) != snakehead::gc::Status::ok)
        fatal(Fatal::memory, "out of memory");
    g->fn = f;
    g->nregs = f->nregs;
    g->send_reg = 0xffff;
    g->state = G_CREATED;
    g->exc = nullptr;
    g->caller_exc = nullptr;
    g->resumed_none = false;
    return g;
}

// (a generator's few registers, without a call)
inline void copy_words(Word* to, const Word* from, std::uint32_t n)
{
    for (std::uint32_t i = 0; i < n; i++) {
        to[i].u = from[i].u;
#if !defined(SNAKEHEAD_MCU) && defined(__GNUC__)
        __asm__("" : : : "memory");
#endif
    }
}

// a finished generator keeps nothing alive
void finish_gen(GenObj* g)
{
    g->state = G_FINISHED;
    std::memset(static_cast<void*>(g->regs()), 0, g->nregs * sizeof(Word));
}

void suspend_gen(GenObj* g, const Word* regs, std::uint32_t pc)
{
    std::memcpy(static_cast<void*>(g->regs()), regs, g->nregs * sizeof(Word));
    g->pc = pc;
    g->send_reg = 0xffff;
    g->state = G_SUSPENDED;
}

void set_handling(BaseException* e)  // (vm_handling's)
{
    vm_handling = e;
    ctx().handling = e;
}

// Its resumption makes the exception it handles the one being handled; its suspension or end
// gives its resumer's back.
void gen_resumed(GenObj* g)
{
    g->caller_exc = ctx().handling;
    if (g->exc != nullptr)
        set_handling(g->exc);
}
void gen_left(GenObj* g)
{
    set_handling(g->caller_exc);
    g->caller_exc = nullptr;
}

// (the native gen.copy) snakehead::copy_generator: a copy of a suspended generator, if the
// function that made `like` made it too, otherwise null
Object* copy_gen(Object* gen, Object* like)
{
    const auto* g = static_cast<const GenObj*>(gen);
    if (g->fn != static_cast<const GenObj*>(like)->fn)
        return nullptr;
    if (g->state == G_RUNNING) {
        snakehead::detail::already_executing();
        return nullptr;
    }
    GenObj* const copy = new_gen(g->fn);
    const auto* from = static_cast<const GenObj*>(gen);
    std::memcpy(static_cast<void*>(copy->regs()), const_cast<GenObj*>(from)->regs(), from->nregs * sizeof(Word));
    copy->pc = from->pc;
    copy->send_reg = from->send_reg;
    copy->state = from->state;
    copy->exc = from->exc;
    return copy;
}

void check_sent(Word* a)
{
    GenObj* g = nframes > 0 ? frames[nframes - 1].gen : nullptr;
    if (g != nullptr && g->resumed_none)
        snakehead::detail::sent_none(std::string(as_str(a[0]).view()).c_str());
}

// (the natives exc.enter and exc.leave) In a generator's frame, the exception it handles too.
Word handling_enter(Word e)
{
    GenObj* g = nframes > 0 ? frames[nframes - 1].gen : nullptr;
    BaseException* const prev = g != nullptr ? g->exc : ctx().handling;
    if (g != nullptr)
        g->exc = static_cast<BaseException*>(e.p);
    set_handling(static_cast<BaseException*>(e.p));
    return wp(prev);
}
void handling_leave(Word prev)
{
    auto* p = static_cast<BaseException*>(prev.p);
    GenObj* g = nframes > 0 ? frames[nframes - 1].gen : nullptr;
    if (g != nullptr) {
        g->exc = p;
        set_handling(p != nullptr ? p : g->caller_exc);
    } else {
        set_handling(p);
    }
}

std::string gen_text(Object* o)
{
    return "<generator object " + std::string(static_cast<GenObj*>(o)->fn->qualname) + " at " + snakehead::detail::address_text(o) + ">";
}

// -- function values -------------------------------------------------------------------------

// A function as a value (docs/design/microcontroller.md, 9.5): a function of the image and what
// it captured. A closure's captures are the values of the outer locals it reads, or the cells
// (1-tuples) of those that change; a call copies them into the registers after its parameters.
// A bound method (obj.m as a value) has the object instead, passed as the first argument.
struct FnObj : Object {
    const Func* fn;
    Object* self_;   // a bound method's object, else null
    std::uint32_t ncap;
    Object* wraps = nullptr;   // the function that functools.wraps() says it wraps, whose names it has, or null
    Object* of = nullptr;   // (with self_: the function value that a class attribute gave, by which its attributes are found, or null)
    Object* typed = nullptr;   // (of dynamic code's: the function that typed code has for it, made at the first crossing: typed_function)
    bool loose = false;   // (with self_: a function given as a class attribute that takes the object as any argument: in its *args, converted)
    Word* caps() { return reinterpret_cast<Word*>(reinterpret_cast<char*>(this) + align8(sizeof(FnObj))); }
};

void trace_fn(snakehead::gc::Object* g, Tracer& t) noexcept
{
    auto* o = static_cast<FnObj*>(static_cast<Object*>(g));
    while (o->fn->again != nullptr)   // (compiled again since the value was made: relink)
        o->fn = o->fn->again;
    t.edge(o->self_);
    t.edge(o->wraps);
    t.edge(o->of);
    t.edge(o->typed);
    // the captures go to the registers after the parameters (call_value, CALLF): typed as those
    Word* c = o->caps();
    const auto& rt = o->fn->rtypes;
    std::size_t k = 0;
    for (std::uint32_t i = 0; i < o->ncap; i++) {
        const std::uint32_t reg = o->fn->nparams + i;
        while (k < rt.size() && rt[k].reg < reg)
            k++;
        if (k < rt.size() && rt[k].reg == reg)
            trace_register(t, c[i], o->fn->image, rt[k].type());
        else
            mark_raw(t, c[i]);
    }
}

VClass fn_class;
const snakehead::gc::Type& fn_class_gctype() { return fn_class.gctype; }
bool is_bound_method(const Object* o) { return o->type == &fn_class.gctype && static_cast<const FnObj*>(o)->self_ != nullptr; }
const Object* behind_typed(const Object* o)
{
    if (o == nullptr || o->type != &fn_class.gctype || !static_cast<const FnObj*>(o)->fn->typed_of || static_cast<const FnObj*>(o)->ncap == 0)
        return o;
    const Word of = const_cast<FnObj*>(static_cast<const FnObj*>(o))->caps()[0];
    return any_kind(of) == A_OBJ ? of.p : o;
}
// the same method of the same object (CPython's method_richcompare)
bool same_method(const Object* a, const Object* b)
{
    a = behind_typed(a);
    b = behind_typed(b);
    if (a == b)
        return true;
    return is_bound_method(a) && is_bound_method(b) && static_cast<const FnObj*>(a)->self_ == static_cast<const FnObj*>(b)->self_
           && static_cast<const FnObj*>(a)->fn == static_cast<const FnObj*>(b)->fn;
}
Word dyn_call_loose(Word fn, const Word* args, std::uint32_t n);

FnObj* new_fn(const Func* f, Object* self, std::uint32_t ncap)
{
    if (fn_class.gctype.trace == nullptr) {
        fn_class.name = "function";
        fn_class.module = "builtins";
        fn_class.gctype.trace = trace_fn;
        fn_class.gctype.extension = &fn_class.desc;
        fn_class.desc = Descriptor{"function", nullptr, &fn_class.gctype, "builtins", 0, Kind::Class, 0, 0, 0, nullptr};
    }
    void* p = snakehead::allocate(align8(sizeof(FnObj)) + ncap * sizeof(Word));
    const snakehead::gc::Type* t = &fn_class.gctype;
    std::memcpy(p, &t, sizeof t);
    adopt_new(p);
    auto* o = static_cast<FnObj*>(static_cast<Object*>(p));
    o->fn = f;
    o->self_ = self;
    o->ncap = ncap;
    o->loose = false;
    o->wraps = nullptr;
    o->of = nullptr;
    o->typed = nullptr;
    return o;
}

// A module's function as a value: one object for all who read it, as CPython's (h is h)
std::vector<const Func*> read_functions;
void trace_functions(Tracer& t, void*) noexcept
{
    for (const Func* f : read_functions)
        t.edge(f->value);
}
Object* function_value(const Func* f)
{
    if (f->value == nullptr) {
        if (read_functions.empty() && snakehead::gc::add_root_tracer(trace_functions, nullptr) != snakehead::gc::Status::ok)
            vm_fatal("the register VM could not add its functions' trace");
        read_functions.push_back(f);
        f->value = new_fn(f, nullptr, 0);
    }
    return f->value;
}

std::string fn_text(Object* o)
{
    auto* f = static_cast<FnObj*>(o);
    if (f->self_ != nullptr)   // as CPython shows it: the object's repr
        return "<bound method " + std::string(f->fn->qualname) + " of " + any_text(wp(f->self_), false) + ">";
    if (f->fn->name.starts_with("_dyn_builtins."))   // (stdlib/_dyn_builtins.py)
        return "<built-in function " + std::string(f->fn->qualname) + ">";
    while (f->wraps != nullptr && f->wraps->type == &fn_class_gctype())
        f = static_cast<FnObj*>(f->wraps);
    return "<function " + std::string(f->fn->qualname) + " at " + snakehead::detail::address_text(o) + ">";
}

// -- verifying a function's registers at load ----------------------------------------------
//
// The collector reads a variable's register by its type (Func::rtypes): an int as Int's word, a
// reference as an address it may update, an Any as a NaN-box. A register the compiler typed
// wrongly would mislead it, and a move would then corrupt memory; trace_register catches that at
// the next collection, which may be long after. The loader checks it first: each instruction that
// writes a variable's register with a value of a fixed kind (an int, a float, a reference, an
// Any), and each MOV between two variables' registers, must agree with the register's type. The
// instructions whose result has the type of something else (a call, a field, an element, a
// global, a constant, None) are left to the collection's check.

// How a register is read: its value's kind
enum RegKind : std::uint8_t { RK_UNKNOWN, RK_INT, RK_FLOAT, RK_REF, RK_ANY };

RegKind kind_of_type(const Image* im, std::uint32_t ty) noexcept
{
    const TypeDesc& d = im->types[ty];
    switch (d.tag) {
    case T_INT: case T_BOOL: case T_ENUM: return RK_INT;
    case T_FLOAT: return RK_FLOAT;
    case T_STR: case T_LIST: case T_TUPOF: case T_DICT: case T_CLASS: case T_TUPLE: case T_EXC: case T_GEN: case T_FUNC: case T_VIEW: return RK_REF;
    case T_ANY: return RK_ANY;
    case T_OPT: return d.a < im->types.size() && kind_of_type(im, d.a) == RK_REF ? RK_REF : RK_UNKNOWN;
    default: return RK_UNKNOWN;
    }
}

// The kind of what an instruction writes into R[A] (RK_UNKNOWN: it writes nothing there, or a
// value whose kind the instruction does not fix)
RegKind result_kind(Op op) noexcept
{
    switch (op) {
    case LOADI: case LOADB:
    case ADDI: case SUBI: case MULI: case FDIVI: case MODI: case POWI: case BAND: case BOR: case BXOR: case SHL: case SHR:
    case NEGI: case INVI: case F2I: case PARSEI: case ABSI:
    case EQI: case NEI: case LTI: case LEI: case GTI: case GEI: case EQF: case NEF: case LTF: case LEF: case GTF: case GEF:
    case EQS: case NES: case LTS: case LES: case GTS: case GES: case CMPIF: case EQT: case ORD: case IS: case NOT:
    case LLEN: case LIN: case DIN: case DLEN: case STRLEN: case SIN: case TRUTH: case ISINST: case ANYIS:
    case FORLT: case FORGT:
        return RK_INT;
    case ADDF: case SUBF: case MULF: case DIVF: case FDIVF: case MODF: case POWF: case NEGF: case I2F: case DIVI:
    case PARSEF: case ABSF:
        return RK_FLOAT;
    case NEW: case NEWLIST: case LSLICE: case NEWDICT: case DKEYS: case DVALUES: case DITEMS: case NEWTUP:
    case SGET: case CONCAT: case APPEND: case STRMUL: case SLICE: case JOIN: case TOSTR: case REPR: case FIXED: case NEWEXC:
    case EXCSTR: case FUNC: case BIND: case BINDV:
        return RK_REF;
    case BOX:
        return RK_ANY;
    default:
        return RK_UNKNOWN;
    }
}

// nullptr, or what is wrong with f's code against its registers' types
const char* verify_registers(const Func* f, const Image* im)
{
    std::vector<RegKind> kinds(f->nregs, RK_UNKNOWN);
    for (const Func::RegType& rt : f->rtypes)
        kinds[rt.reg] = kind_of_type(im, rt.type());
    for (std::uint32_t pc = 0; pc < f->ncode;) {
        const std::uint32_t ins = f->code[pc];
        const auto op = static_cast<Op>(ins & 0xff);
        if ((ins & 0xff) >= op_count)
            return "an unknown opcode";
        if (op == QDYN)
            return "an instruction only the VM writes (QDYN)";
        if (!op_linked(op)) {
            static std::string text;   // (as below)
            text = std::string("the instruction ") + op_name(op) + ", which this VM was built without (it was built for another program's image)";
            return text.c_str();
        }
        pc += 1 + words_after(op);
        if (pc > f->ncode)
            return "an instruction cut off at the end of its function";
        const std::uint32_t a = (ins >> 8) & 0xff, b = (ins >> 16) & 0xff;
        if (a >= f->nregs)
            continue;
        const RegKind want = kinds[a];
        if (want == RK_UNKNOWN)
            continue;
        RegKind got = result_kind(op);
        if (op == MOV && b < f->nregs)
            got = kinds[b];
        // (a reference is an Any as it is: an object's Any is its address, None's is 0)
        if (got != RK_UNKNOWN && got != want && !(got == RK_REF && want == RK_ANY)) {
            static std::string text;   // (the loader's error: read before the next load)
            text = std::string(f->name.data()) + ": the instruction at " + std::to_string(pc - 1 - words_after(op)) + " (" + op_name(op)
                   + ") writes a value of another kind than its register's type";
            return text.c_str();
        }
    }
    return nullptr;
}

// -- the loader ------------------------------------------------------------------------------

struct Reader {
    const std::uint8_t* p;
    const std::uint8_t* end;
    const char* error = nullptr;
    bool need(std::size_t n)
    {
        if (static_cast<std::size_t>(end - p) < n) {
            if (error == nullptr)   // (the first error is the one to report)
                error = "the image is truncated";
            return false;
        }
        return true;
    }
    std::uint32_t u32()
    {
        if (!need(4))
            return 0;
        std::uint32_t v;
        std::memcpy(&v, p, 4);
        p += 4;
        return v;
    }
    std::uint16_t u16()
    {
        if (!need(2))
            return 0;
        std::uint16_t v;
        std::memcpy(&v, p, 2);
        p += 2;
        return v;
    }
    std::uint8_t u8()
    {
        if (!need(1))
            return 0;
        return *p++;
    }
    std::uint64_t u64()
    {
        if (!need(8))
            return 0;
        std::uint64_t v;
        std::memcpy(&v, p, 8);
        p += 8;
        return v;
    }
    std::string text()
    {
        const std::uint32_t n = u32();
        if (!need(n))
            return {};
        std::string s(reinterpret_cast<const char*>(p), n);
        p += n;
        return s;
    }
    void skip_text()
    {
        const std::uint32_t n = u32();
        if (need(n))
            p += n;
    }
    // a text read where it is (without a NUL after it: not a C string)
    std::string_view vtext()
    {
        const std::uint32_t n = u32();
        if (!need(n))
            return {};
        std::string_view s(reinterpret_cast<const char*>(p), n);
        p += n;
        return s;
    }
    // a text with a NUL after it, read where it is (a function's names: image version 20)
    std::string_view ztext()
    {
        const std::uint32_t n = u32();
        if (!need(std::size_t{n} + 1))
            return {};
        if (p[n] != 0) {
            error = "a text without its NUL";
            return {};
        }
        std::string_view s(reinterpret_cast<const char*>(p), n);
        p += n + 1;
        return s;
    }
};

// a reflection tag of a class record (below, with reflection)
VClass::Tag read_tag(Reader& r, const Image* im);

constexpr std::uint32_t magic = 0x43424853;   // "SHBC"
std::string load_error;

}  // namespace

namespace {
// the images whose source lines tracebacks show
std::vector<const Image*>& loaded_images()
{
    static std::vector<const Image*> images;
    return images;
}

// a source line of a loaded image (snakehead::add_source_lookup): its records walked, as they
// were checked when it was loaded
bool find_source_line(std::string_view file, long line, std::string_view* text)
{
    auto u32_at = [](const std::uint8_t* p) {
        std::uint32_t v;
        std::memcpy(&v, p, 4);
        return v;
    };
    // (the latest image first: a REPL chunk's lines are its own)
    for (auto it = loaded_images().rbegin(); it != loaded_images().rend(); ++it) {
        const Image* im = *it;
        for (const std::uint8_t* p = im->src; p < im->src_end;) {
            const std::uint32_t nf = u32_at(p);
            const std::string_view f(reinterpret_cast<const char*>(p + 4), nf);
            p += 4 + nf;
            const std::uint32_t l = u32_at(p);
            const std::uint32_t nt = u32_at(p + 4);
            p += 8;
            if (l == static_cast<std::uint32_t>(line) && f == file) {
                *text = std::string_view(reinterpret_cast<const char*>(p), nt);
                return true;
            }
            p += nt;
        }
    }
    return false;
}
}  // namespace

namespace {
#if SNAKEHEAD_VM_LOADING
void note_modules(const Image* im, const std::string& file);   // loading.inc
#endif
void forget_methods();   // the caches that hold a class's methods (after dynamic.inc, which has one)

// Functions an earlier image defined under the same name, compiled again because a name they use
// was bound anew (the REPL: `def f` typed a second time, and the g that calls it). The callers in
// the earlier images, the classes' tables and the values made of them go to the new code. The
// values change where the collector meets them (trace_fn), so a collection is part of it: a value
// it does not reach is never called. A generator that has started keeps the code it began in.
void relink(const Image* im, std::size_t before)
{
    std::vector<std::pair<const Func*, Func*>> moved;
    for (std::size_t i = 0; i < before; i++) {
        Func* const old = linker.funcs[i].second;
        for (Func* f : im->funcs)
            if (f->name == old->name) {
                old->again = f;
                // (a value made of the old code has its captures copied after the parameters: into
                // registers the frame must have, though the new code may read fewer)
                f->nregs = std::max(f->nregs, old->nregs);
                moved.emplace_back(old, f);
                break;
            }
    }
    if (moved.empty())
        return;
    auto forward = [&](auto& f) {
        if (f != nullptr && f->again != nullptr)
            for (const auto& [old, now] : moved)
                if (f == old)
                    f = now;
    };
    for (Image* i : linker.images) {
        [[maybe_unused]] bool calls = false;
        for (Func*& f : i->funcrefs) {
            const Func* const was = f;
            forward(f);
            calls |= f != was;
        }
#if SNAKEHEAD_VM_JIT
        // (machine code names the function it calls: made again from the bytecode)
        for (const Func* f : i->funcs)
            if (calls || f->again != nullptr || jit::by_type(f))
                jit::forget(f);
#endif
        for (QSlot* q : i->qslots)
            q->method = MethodEntry{};
    }
    for (auto& [link, c] : linker.classes) {
        for (Func*& f : c->vtable)
            forward(f);
        for (auto& [name, f] : c->methods)
            forward(f);
        forward(c->repr);
        forward(c->str_);
    }
    for (const auto& [old, now] : moved)
        if (old->value != nullptr) {   // (g is still the one object: h = g; h is g)
            now->value = old->value;
            read_functions.push_back(now);
        }
    std::erase_if(linker.funcs, [](const auto& n) { return n.second->again != nullptr; });
    forget_methods();
#if SNAKEHEAD_VM_JIT
    jit::forgotten();
#endif
    collect_now();
}

const char* load_image(const std::uint8_t* bytes, std::size_t size, Image** out);
}  // namespace

const char* load(const std::uint8_t* bytes, std::size_t size, Image** out)
{
    const std::size_t funcs = linker.funcs.size(), classes = linker.classes.size(), globals = linker.globals.size();
    const char* err = load_image(bytes, size, out);
    if (err != nullptr) {
        // refused: what it defined before the fault is not left behind for a later image to find
        linker.funcs.resize(funcs);
        linker.classes.resize(classes);
        linker.globals.resize(globals);
        return err;
    }
#if SNAKEHEAD_VM_JIT
    if (linker.images.empty())
        jit::start();
    else
        jit::loaded_after(linker.images.back(), *out);
#endif
#if SNAKEHEAD_VM_RECORD
    record::loaded(*out, bytes, size);
#endif
    linker.images.push_back(*out);
#if SNAKEHEAD_VM_LOADING
    note_modules(*out, "");
#endif
    if (funcs != 0)
        relink(*out, funcs);
    return nullptr;
}

namespace {
const char* load_image(const std::uint8_t* bytes, std::size_t size, Image** out)
{
    snakehead::set_dynamic_repr(own_object_text);
    if ((reinterpret_cast<std::uintptr_t>(bytes) & 3) != 0)
        return "the image is not aligned on 4 bytes";
#if SNAKEHEAD_VM_IMAGE_RAM
    // the image copied into RAM, where its code is read (and quickened); kept, as its functions
    // live on
    {
        auto* copy = new std::uint32_t[(size + 3) / 4];
        std::memcpy(copy, bytes, size);
        bytes = reinterpret_cast<const std::uint8_t*>(copy);
    }
#endif
    Reader r{bytes, bytes + size};
    if (r.u32() != magic)
        return "not an image (no SHBC header)";
    if (const std::uint32_t version = r.u16(); version != image_version) {
        load_error = "an image of another version: " + std::to_string(version) + ", where this VM runs "
                     + std::to_string(image_version) + " (compile the program again)";
        return load_error.c_str();
    }
    snakehead::dyn::enum_member_value = enum_value_read;
    [[maybe_unused]] const std::uint16_t form = r.u16();
    auto* im = new Image;
#if SNAKEHEAD_VM_JIT
    im->bytes = bytes;
    im->nbytes = size;
#endif
#if SNAKEHEAD_VM_LOADING
    im->loaded = form == 1;
#endif
    // constants
    const std::uint32_t nk = r.u32();
    for (std::uint32_t i = 0; i < nk && r.error == nullptr; i++) {
        const std::uint8_t tag = r.u8();
        Word w;
        w.u = 0;
        if (tag == 0)
            w = wi(static_cast<std::int64_t>(r.u64()));
        else if (tag == 1) {
            const std::uint64_t b = r.u64();
            std::memcpy(&w.f, &b, 8);
        } else if (tag == 2) {
            const std::string s = r.text();
            w = of_str(str(std::string_view(s)));
        } else {
            const std::string s = r.text();   // (a bytes literal)
            w = wbytes(snakehead::bytes(std::string_view(s)));
        }
        im->consts.push_back(w);
    }
    // types
    const std::uint32_t nt = r.u32();
    for (std::uint32_t i = 0; i < nt && r.error == nullptr; i++) {
        TypeDesc d;
        d.tag = static_cast<TypeTag>(r.u8());
        if (d.tag == T_LIST) {
            d.a = r.u32();
            d.b = r.u8();   // its storage: 0 its elements' kind, else a ListKind (K_I8 ... K_F32)
            if (d.b != 0 && (d.b < K_I8 || d.b > K_F32))
                r.error = "a list's storage out of range";
        } else if (d.tag == T_TUPOF || d.tag == T_CLASS || d.tag == T_OPT)
            d.a = r.u32();
        else if (d.tag == T_DICT) {
            d.a = r.u32();
            d.b = r.u32();
        } else if (d.tag == T_KIND) {
            d.a = r.u8();
        } else if (d.tag == T_VIEW) {
            d.a = r.u32();
            d.b = r.u32();
        } else if (d.tag == T_TUPLE) {
            const std::uint32_t n = r.u32();
            for (std::uint32_t j = 0; j < n; j++)
                d.items.push_back(r.u32());
        } else if (d.tag == T_ENUM) {
            d.a = r.u32();
            d.b = r.u32();
            const std::uint32_t n = r.u32();
            for (std::uint32_t j = 0; j < 2 * n; j++)
                d.items.push_back(r.u32());
            d.str_fn = r.u32();
            d.repr_fn = r.u32();
            d.twin = r.u32();
        } else if (d.tag == 23) {   // an iterator that a parameter takes, and of what (a: 1 + its type)
            d.tag = T_GEN;
            d.a = r.u32();
            if (d.a >= nt)
                r.error = "an iterator's type out of range";
            d.a++;
        } else if (d.tag == 24) {   // a dict that dynamic code has too: its keys' type and its values'
            d.tag = T_ANY;
            d.a = 5;
            d.b = r.u32();
            d.str_fn = r.u32();
            if (d.b >= nt || d.str_fn >= nt)
                r.error = "a dict's types out of range";
        } else if (d.tag == 25) {   // a function and its signature: 1 + its result's type, its parameters'
            d.tag = T_FUNC;
            d.a = r.u32() + 1;
            const std::uint32_t n = r.u32();
            for (std::uint32_t j = 0; j < n && r.error == nullptr; j++)
                d.items.push_back(r.u32());
            for (const std::uint32_t x : d.items)
                if (x >= nt || d.a > nt)
                    r.error = "a function's types out of range";
        } else if (d.tag == 20) {   // a bytes (a: 1) or a bytearray (2), held as an Any word
            d.tag = T_ANY;
            d.a = r.u8();
        } else if (d.tag == T_UNION || d.tag == T_PROTOCOL) {
            if (d.tag == T_PROTOCOL)
                d.a = r.u32();
            const std::uint32_t n = r.u32();
            for (std::uint32_t j = 0; j < n && r.error == nullptr; j++) {
                d.items.push_back(r.u32());
                if (d.tag == T_UNION && d.items.back() >= nt)
                    r.error = "a union's member type out of range";
            }
        } else if (d.tag == 18) {   // a union that may hold a typed dict: an Any with its members' types
            d.tag = T_ANY;
            const std::uint32_t n = r.u32();
            for (std::uint32_t j = 0; j < n && r.error == nullptr; j++) {
                d.items.push_back(r.u32());
                if (d.items.back() >= nt)
                    r.error = "a union's member type out of range";
            }
        }
        im->types.push_back(d);
    }
    for (TypeDesc& d : im->types)
        if (d.tag == T_UNION && r.error == nullptr)
            for (const std::uint32_t x : d.items) {
                const TypeTag m = im->types[x].tag;
                d.as_is |= static_cast<std::uint8_t>(m == T_NONE ? 1 << A_NONE : m == T_INT ? 1 << A_INT | 1 << A_BOOL : m == T_FLOAT ? 1 << A_FLOAT : m == T_BOOL ? 1 << A_BOOL : m == T_STR ? 1 << A_OBJ : 0);
            }
    im->trefs.assign(im->types.size(), TREF_UNKNOWN);
    for (std::uint32_t i = 0; i < im->types.size() && r.error == nullptr; i++)
        if (im->types[i].tag == T_TUPLE) {
            std::vector<FieldKind> shape;
            for (std::uint32_t item : im->types[i].items) {
                if (item >= im->types.size() || (im->types[item].tag == T_OPT && im->types[item].a >= im->types.size())) {
                    r.error = "a tuple type's item out of range";
                    break;
                }
                shape.push_back(field_kind(im, item));
            }
            auto at = std::find(tuple_shapes.begin() + 2, tuple_shapes.end(), shape);
            im->trefs[i] = static_cast<std::uint32_t>(at - tuple_shapes.begin());
            if (at == tuple_shapes.end())
                tuple_shapes.push_back(std::move(shape));
        }
    // functions (their names first: classes and funcrefs refer to them)
    const std::uint32_t nf = r.u32();
    for (std::uint32_t i = 0; i < nf && r.error == nullptr; i++) {
        auto* f = new Func;
        f->image = im;
        f->name = r.ztext();
        f->shown = r.ztext();
        f->typed_of = f->name.find("._snk_call@") != std::string_view::npos;
        f->uncounted = f->shown.starts_with("$cached_") || f->shown.starts_with("$value_") || f->shown.starts_with("$called_") || f->typed_of;
        f->qualname = r.ztext();
        // (a standard module's function as a value, called through one the compiler made: its own name)
        if (constexpr std::string_view made = "$called_"; f->qualname.starts_with(made))
            f->shown = f->qualname = f->qualname.substr(made.size(), f->qualname.rfind("_of_") - made.size());
        f->file = r.ztext();
        const std::uint32_t defline = r.u32();
        f->nparams = r.u16();
        f->nregs = r.u16();
        if (!r.need(std::size_t{f->nparams} * 4))
            break;
        f->ptypes = {r.p, f->nparams};
        r.p += std::size_t{f->nparams} * 4;
        f->rtype = r.u32();
        f->ytype = r.u32();
        f->gtype = r.u32();
        f->params.reserve(f->nparams);
        for (std::uint32_t j = 0; j < f->nparams; j++) {
            Func::Param p;
            p.name = r.vtext();
            p.kind = r.u8();
            p.lent = p.kind >> 4;
            f->lends = f->lends || p.lent == static_cast<std::uint8_t>(Given::Hold) || p.lent == static_cast<std::uint8_t>(Given::Back);
            p.kind &= 15;
            p.dflt = r.u8();
            p.value = r.p;
            if (p.dflt == 4 || p.dflt == 5)
                r.u64();
            else if (p.dflt == 6)
                r.vtext();
            else if (p.dflt == 9)
                r.u64();
            f->params.push_back(p);
        }
        f->ncode = r.u32();
        // the code on a 4-byte boundary (the writer pads): read in place, and a Cortex-M0+ has
        // no unaligned loads
        while ((reinterpret_cast<std::uintptr_t>(r.p) & 3) != 0 && r.need(1))
            r.p++;
        if (!r.need(std::size_t{f->ncode} * 4))
            break;
        f->code = reinterpret_cast<const std::uint32_t*>(r.p);
        r.p += std::size_t{f->ncode} * 4;
        // (the tables after the code, on its 4-byte boundary: each read where it is)
        auto table = [&r](auto& t, std::size_t record) {
            using T = std::remove_cvref_t<decltype(*t.p)>;
            const std::uint32_t n = r.u32();
            if (!r.need(std::size_t{n} * record))
                return false;
            t.p = reinterpret_cast<const T*>(r.p);
            t.n = n;
            r.p += std::size_t{n} * record;
            return true;
        };
        if (!table(f->lines, sizeof(Func::Line)) || !table(f->handlers, sizeof(Handler)) || !table(f->rtypes, sizeof(Func::RegType)))
            break;
        for (const Handler& h : f->handlers)
            if (h.start > h.end || h.end > f->ncode || h.target >= f->ncode || (h.reg >= f->nregs && h.reg != Handler::dropped))
                r.error = "a handler out of range";
        for (std::uint32_t j = 0; j < f->rtypes.n && r.error == nullptr; j++) {
            const Func::RegType& rt = f->rtypes[j];
            if (rt.type1 == 0 || rt.reg >= f->nregs || rt.type() >= im->types.size() || (j > 0 && rt.reg <= f->rtypes[j - 1].reg))
                r.error = "a register type out of range";
        }
        if (r.error == nullptr)
            r.error = verify_registers(f, im);
        f->tb = Function{f->shown.data(), f->file.data(), static_cast<std::int32_t>(defline)};
        im->funcs.push_back(f);
        linker.funcs.emplace_back(f->name, f);
    }
    // (one of several defs of one function has its name after "$ovN_")
    if (r.error == nullptr)
        for (const Func* const g : im->funcs)
            if (const auto at = g->name.rfind(".$ov1_"); at != std::string_view::npos)
                for (Func* const f : im->funcs)
                    if (f->name.size() + 5 == g->name.size() && f->name.starts_with(g->name.substr(0, at + 1)) && f->name.ends_with(g->name.substr(at + 6)))
                        f->varied = true;
    // classes
    const std::uint32_t nc = r.u32();
    for (std::uint32_t i = 0; i < nc && r.error == nullptr; i++) {
        auto* c = new VClass;
        c->image = im;
        const std::string link = r.text();
        c->name = r.text();
        c->module = r.text();
        c->qualname = r.text();
        const std::string base = r.text();
        const std::uint32_t nfl = r.u32();
        for (std::uint32_t j = 0; j < nfl; j++) {
            c->fields.push_back(r.ztext());
            c->field_types.push_back(r.u32());
        }
        const std::uint8_t flags = r.u8();
        c->dataclass_repr = (flags & 1) != 0;
        c->dataclass_eq = (flags & 2) != 0;
        c->closed = (flags & 4) != 0;
        c->slots = (flags & 8) != 0;
        c->frozen = (flags & 64) != 0;
        c->has_vars_order = (flags & 16) != 0;
        c->dataclass_hash = (flags & 32) != 0;
        for (int which = 0; which < 2; which++)
            if ((flags & (1 << which)) != 0) {
                std::uint32_t n = r.u32();
                if (which == 1 && (n & (1u << 30)) != 0) {
                    c->dataclass_order = true;
                    n &= ~(1u << 30);
                }
                if (which == 1 && (n & (1u << 29)) != 0) {
                    c->namedtuple = true;
                    n &= ~(1u << 29);
                }
                if (which == 1 && (n & (1u << 28)) != 0) {   // (its __eq__ is its class's own)
                    c->dataclass_eq = false;
                    n &= ~(1u << 28);
                }
                for (std::uint32_t j = 0; j < n && r.error == nullptr; j++) {
                    const std::uint32_t k = r.u32();
                    if (k >= nfl)
                        r.error = "a dataclass's field out of range";
                    else
                        (which == 0 ? c->repr_fields : c->eq_fields).push_back(k);
                }
            }
        if (c->has_vars_order) {
            const std::uint32_t n = r.u32();
            for (std::uint32_t j = 0; j < n && r.error == nullptr; j++) {
                const std::uint32_t k = r.u32();
                if (k >= nfl)
                    r.error = "a vars() field out of range";
                else
                    c->vars_order.push_back(k);
            }
        }
        if ((flags & 128) != 0) {
            const std::uint32_t n = r.u32();
            if (n != nfl)
                r.error = "reflection's field facts of another length";
            for (std::uint32_t j = 0; j < n && r.error == nullptr; j++) {
                c->field_width.push_back(r.u8());
                c->field_annotated.push_back(r.u8());
                c->field_rkind.push_back(r.u8());
                c->field_optional.push_back(r.u8());
                c->field_declared.push_back(r.u32());
            }
            c->is_dataclass = r.u8() != 0;
            const std::uint32_t nl = r.u32();
            for (std::uint32_t j = 0; j < nl && r.error == nullptr; j++) {
                VClass::Listed l;
                l.index = r.u32();
                l.opts = r.u8();
                if (l.index >= nfl)
                    r.error = "a listed field out of range";
                const std::uint32_t nt = r.u32();
                for (std::uint32_t t = 0; t < nt && r.error == nullptr; t++)
                    l.tags.push_back(read_tag(r, im));
                const std::uint32_t nmd = r.u32();
                for (std::uint32_t t = 0; t < nmd && r.error == nullptr; t++) {
                    std::string key = r.text();
                    l.meta.emplace_back(std::move(key), read_tag(r, im));
                }
                c->listed.push_back(std::move(l));
            }
        }
        const std::uint32_t nm = r.u32();
        for (std::uint32_t j = 0; j < nm && r.error == nullptr; j++) {
            std::string mn = r.text();
            const std::uint8_t k = r.u8();
            if (k == 2 || k == 3) {
                const std::uint32_t kc = r.u32(), kt = r.u32();
                if (kc > im->consts.size() || (kt != 0xffffffff && kt >= im->types.size()))
                    r.error = "a class attribute's constant out of range";
                else
                    c->member_values.emplace_back(mn, std::make_pair(kc == 0 ? Word{} : im->consts[kc - 1], kt));
            }
            c->members.emplace_back(std::move(mn), k);
        }
        const std::uint32_t ndf = r.u32();
        for (std::uint32_t j = 0; j < ndf && r.error == nullptr; j++) {
            const std::uint32_t k = r.u32(), kc = r.u32(), kt = r.u32();
            if (k >= nfl || kc > im->consts.size() || (kt != 0xffffffff && kt >= im->types.size()))
                r.error = "a class default out of range";
            else
                c->defaults.push_back({k, kc == 0 ? Word{} : im->consts[kc - 1], kt});
        }
        for (std::uint32_t j = 0; j < nfl; j++) {
            if (c->fields[j] == "<set>" && c->set_slot < 0)
                c->set_slot = static_cast<int>(j);
            else if (c->fields[j] == "<attrs>")
                c->attrs_slot = static_cast<int>(j);
            else if (c->fields[j] == "<order>")
                c->order_slot = static_cast<int>(j);
            else if (c->fields[j] == "<keys>")
                c->keys_slot = static_cast<int>(j);
        }
        if ((c->set_slot < 0) != (c->order_slot < 0)
            || (c->set_slot >= 0 && static_cast<std::uint32_t>(c->set_slot) + (c->set_slot + 59) / 60 != nfl))
            r.error = "a class's record of set fields is malformed";
        const std::uint32_t nv = r.u32();
        std::vector<std::string> vt;
        for (std::uint32_t j = 0; j < nv; j++)
            vt.push_back(r.text());
        const std::string reprf = r.text();
        const std::string strf = r.text();
        // (a generic class's instance that an earlier image has, Box[int]: one class, whose
        // objects the earlier chunks made)
        if (r.error == nullptr && find_named(linker.classes, link) != nullptr) {
            delete c;
            continue;
        }
        c->link = link;
        // its own methods: the image's functions named link.m
        for (const Func* f : im->funcs)
            if (f->name.size() > link.size() + 1 && f->name.compare(0, link.size(), link) == 0 && f->name[link.size()] == '.'
                && f->name.find_first_of(".@", link.size() + 1) == std::string::npos) {
                c->methods.emplace_back(f->name.substr(link.size() + 1), f);
                // the method behind a bridge (`$own_4_plus_B`: Hir.own_prefix): found by name before the bridge
                const std::string_view own = c->methods.back().first;
                if (const std::size_t n = own_name_length(own); n != 0)
                    c->methods.emplace(c->methods.begin(), own.substr(own.find('_', 5) + 1, n), f);
            }
        if (VClass* bc = c->namedtuple ? find_named(linker.classes, base) : nullptr; c->namedtuple && (bc == nullptr || !bc->namedtuple)) {
            c->new_name = std::string(c->name) + ".__new__";
            for (Func* f : im->funcs)
                if (find_method(c, "__init__") == f)
                    f->qualname = c->new_name;
        }
        // the base: a built-in exception class, or a script class loaded before
        const Descriptor* base_desc = nullptr;
        bool host_base = false;
        if (!base.empty()) {
            if (const BuiltinExc* b = builtin_exc(base)) {
                base_desc = b->desc;
                host_base = !is_subtype(base_desc, &BaseException::descriptor);
                // (a script class's exception object is the runtime's Exception and its fields:
                // a host's class with fields of its own has no such form)
                if (!host_base && host_exc_size(base) > sizeof(Exception)) {
                    load_error = "a script class deriving from the host exception class " + base + ", which has fields";
                    return load_error.c_str();
                }
            }
            else if (VClass* bc = find_named(linker.classes, base)) {
                base_desc = bc->descp;
                c->base_vc = bc;
                host_base = bc->host_based;
            } else {
                load_error = "unknown base class " + base;
                return load_error.c_str();
            }
        }
        c->exception = base_desc != nullptr && is_subtype(base_desc, &BaseException::descriptor);
        c->field_offset = c->exception ? align8(sizeof(VExc)) : align8(sizeof(VObj));
        if (base_desc != nullptr) {
            for (std::uint32_t j = 0; j < base_desc->depth; j++)
                c->display.push_back(base_desc->display[j]);
            c->display.push_back(base_desc);
            // (an ExceptionGroup is an Exception too, so its first base has depth 2: lower/decls.ml, the same display)
            if (link == "snakehead_groups.BaseExceptionGroup")
                c->display.push_back(base_desc);
            else if (link == "snakehead_groups.ExceptionGroup")
                c->display[1] = &Exception::descriptor;
        }
        std::uint32_t object_offset = 0;
        if (host_base) {
            // (a host class's subclass: its objects the glue's C++ class, which the glue makes)
            const host::Class* sub = host_entry("hostsub:" + link);
            if (sub == nullptr || sub->gctype == nullptr || sub->field_offset == nullptr) {
                load_error = "the script class " + link + " derives from a host class, and the glue has no class for it";
                return load_error.c_str();
            }
            c->host_based = true;
            if (sub->bound != nullptr)
                c->descp = sub->bound;
            c->gctype = *sub->gctype;
            c->field_offset = sub->field_offset();
            object_offset = sub->object_offset;
        } else {
            c->gctype.trace = trace_vobj;
        }
        c->gctype.extension = c->descp;
        *c->descp = Descriptor{c->qualname.c_str(), base_desc, &c->gctype, c->module.c_str(), 0, Kind::Class, 0, object_offset,
                               static_cast<std::uint32_t>(c->display.size()), c->display.empty() ? nullptr : c->display.data()};
        for (const std::string& n : vt) {
            Func* f = find_named(linker.funcs, n);
            if (f == nullptr) {
                load_error = "unknown method " + n;
                return load_error.c_str();
            }
            c->vtable.push_back(f);
        }
        if (!reprf.empty()) {
            c->repr = find_named(linker.funcs, reprf);
            if (c->exception && c->repr != nullptr)
                snakehead::register_exception_repr(c->descp, vm_exception_repr);
        }
        if (!strf.empty()) {
            c->str_ = find_named(linker.funcs, strf);
            if (c->exception && c->str_ != nullptr)
                snakehead::register_exception_str(c->descp, vm_exception_str);
        }
        if (!c->exception && (c->str_ != nullptr || c->repr != nullptr || c->dataclass_repr)) {
            snakehead::register_object_str(c->descp, vm_object_str);
            snakehead::register_object_repr(c->descp, vm_object_repr);
        }
        linker.classes.emplace_back(link, c);
    }
    // the references the code makes
    const std::uint32_t nfr = r.u32();
    for (std::uint32_t i = 0; i < nfr && r.error == nullptr; i++) {
        const std::string n = r.text();
        Func* f = find_named(linker.funcs, n);
        if (f == nullptr) {
            load_error = "unknown function " + n;
            return load_error.c_str();
        }
        im->funcrefs.push_back(f);
    }
    const std::uint32_t ncr = r.u32();
    for (std::uint32_t i = 0; i < ncr && r.error == nullptr; i++) {
        const std::string n = r.text();
        ClassRef cr;
        if (const BuiltinExc* b = builtin_exc(n)) {
            cr.desc = b->desc;
            cr.make = b->make;
        }
        else if (n == "tuple") {
            init_tuple_class();
            cr.vc = &tuple_class;
            cr.desc = &tuple_class.desc;
        } else if (VClass* c = find_named(linker.classes, n)) {
            cr.vc = c;
            cr.desc = c->descp;
        } else {
            load_error = "unknown class " + n;
            return load_error.c_str();
        }
        im->classrefs.push_back(cr);
    }
    const std::uint32_t ng = r.u32();
    for (std::uint32_t i = 0; i < ng && r.error == nullptr; i++) {
        const std::string n = r.text();
        const std::uint32_t t = r.u32();
        Word* slot = find_named(linker.globals, n);
        if (slot == nullptr) {
            slot = new Word;   // (the C heap: scanned as far as it is used)
            slot->u = 0;
            linker.globals.emplace_back(n, slot);
        }
        if (n.find("._dyncls_") != std::string::npos && t < im->types.size() && !im->types[t].any_value())
            linker.members.push_back(slot);
        im->globals.push_back(slot);
        im->global_types.push_back(t);
    }
    const std::uint32_t nn = r.u32();
    for (std::uint32_t i = 0; i < nn && r.error == nullptr; i++) {
        const std::string n = r.text();
        Native fn = native_named(n);
#if SNAKEHEAD_VM_STD
        if (fn == nullptr && n.starts_with("std:")) {
            fn = reinterpret_cast<Native>(host::std_native(n, &load_error));
            if (fn == nullptr)
                return load_error.c_str();
        }
#endif
        if (fn == nullptr) {
            const std::size_t colon = n.find(':');
            if (n.starts_with("threading."))
                load_error = "this image has threads (threading): build shvm for a desktop, with --gc incremental";
            else if (n.starts_with("import."))
                load_error = "this image loads modules while it runs: build shvm with --loading";
            else if (n.starts_with("std:"))
                load_error = "this image calls standard modules that are compiled to C++: build shvm with --std-key";
            else if (colon != std::string::npos && !n.starts_with("host"))   // (a module over a C library: "zlib:crc32")
                load_error = "this image needs the module " + n.substr(0, colon) + ": build shvm with --native " + n.substr(0, colon);
            else
                load_error = "unknown native " + n;
            return load_error.c_str();
        }
        im->natives.push_back(fn);
    }
    const std::string entry = r.text();
    // the source lines a traceback shows: checked here, read where they are when one is shown
    const std::uint32_t nsrc = r.u32();
    im->src = r.p;
    for (std::uint32_t i = 0; i < nsrc && r.error == nullptr; i++) {
        r.skip_text();
        r.u32();
        r.skip_text();
    }
    im->src_end = r.p;
#if SNAKEHEAD_VM_LOADING
    if (form != 0) {
        im->table = r.p;
        im->table_end = r.end;
    }
#endif
    if (nsrc != 0 && r.error == nullptr) {
        loaded_images().push_back(im);
        snakehead::add_source_lookup(find_source_line);
    }
    if (r.error != nullptr)
        return r.error;
    if (!entry.empty())
        im->entry = find_named(linker.funcs, entry);
    *out = im;
    return nullptr;
}
}  // namespace

std::size_t register_slots() { return SNAKEHEAD_VM_REGISTERS; }

// -- the interpreter -------------------------------------------------------------------------

// Dispatch by computed goto (GCC's and Clang's labels as values) unless SNAKEHEAD_VM_SWITCH asks
// for the plain switch.
#if !defined(SNAKEHEAD_VM_SWITCH) && defined(__GNUC__)
#define SNAKEHEAD_VM_GOTO 1
#else
#define SNAKEHEAD_VM_GOTO 0
#endif

namespace {

[[noreturn]] void vm_fatal(const char* what) { fatal(Fatal::host_contract, what); }

inline std::uint32_t opA(std::uint32_t i) { return (i >> 8) & 0xff; }
inline std::uint32_t opB(std::uint32_t i) { return (i >> 16) & 0xff; }
inline std::uint32_t opC(std::uint32_t i) { return i >> 24; }
inline std::uint32_t opBx(std::uint32_t i) { return i >> 16; }
inline std::int32_t opsBx(std::uint32_t i) { return static_cast<std::int32_t>(i >> 16) - 32768; }

// The text of register `at` raised: where it is an argument of a print(a, b, ...), whose conversions stand before
// its PRINT, the arguments before it go out, which CPython has written by then. (Not with sep= or end=.)
SNAKEHEAD_COLD void print_before(const Word* regs, std::uint32_t at, const std::uint32_t* ip)
{
    while ((*ip & 0xff) == TOSTR)
        ip += 2;
    const std::uint32_t base = opA(*ip);
    if ((*ip & 0xff) != PRINT || (opC(*ip) & 2) != 0 || at <= base || at >= base + opB(*ip))
        return;
    std::string line;
    for (std::uint32_t i = base; i < at; i++)
        line += as_str_text(regs[i]) + " ";
    snakehead::write_text((opC(*ip) & 1) != 0 ? Stream::err : Stream::out, line);
}

namespace {
void reflect_vars(Object* o, Word* r);
}
#include "dynamic.inc"
#if SNAKEHEAD_VM_BORDER
#include "border.inc"
#endif
#include "pickle.inc"

// The last value the prompt showed, in the variable the host reads as `_` ("repl.$last")
void keep_shown(Word v, const Image* im, std::uint32_t t)
{
    static Word* slot = nullptr;
    if (slot == nullptr) {
        // (the chunk's function is "module.$chunkN")
        const std::string name = std::string(im->entry->name.substr(0, im->entry->name.rfind('.'))) + ".$last";
        slot = find_named(linker.globals, name);
        if (slot == nullptr) {
            slot = new Word;
            slot->u = 0;
            linker.globals.emplace_back(name, slot);
        }
    }
    // (a typed dict of plain words is no Any: `_` is not bound then, rather than an earlier value)
    slot->u = UNBOUND;
    if (typed_dict_in(im, t) < 0)
        *slot = box_dynamic(v, im, t);
}

// CALLM's method: o's class's method named `name` (found once per instruction and class)
#if SNAKEHEAD_VM_CACHES
struct NamedMethod {
    const std::uint32_t* at;
    const VClass* c;
    const Func* f;
};
NamedMethod named_methods[256];
#endif
void forget_methods()
{
#if SNAKEHEAD_VM_CACHES
    std::fill(std::begin(named_methods), std::end(named_methods), NamedMethod{});
    std::fill(std::begin(keyed_entries<MethodEntry>), std::end(keyed_entries<MethodEntry>), Keyed<MethodEntry>{});
#endif
}
// (null: AttributeError pending)
const Func* method_by_name(Object* o, const std::uint32_t* at, Word name)
{
    if (o == nullptr)
        return snakehead::detail::raise_no_attribute(nullptr, as_str(name).text().c_str()), nullptr;
    const VClass* c = class_of(o);
#if SNAKEHEAD_VM_CACHES
    NamedMethod& e = named_methods[(reinterpret_cast<std::uintptr_t>(at) / sizeof(std::uint32_t) ^ reinterpret_cast<std::uintptr_t>(c) / 8) % 256];
    if (e.at == at && e.c == c)
        return e.f;
#endif
    const Func* f = find_method(c, as_str(name).view());
    if (f == nullptr)
        return snakehead::detail::raise_no_attribute(o, as_str(name).text().c_str()), nullptr;
#if SNAKEHEAD_VM_CACHES
    e = NamedMethod{at, c, f};
#else
    (void)at;
#endif
    return f;
}

// the property a[1] of a[0], whose getter runs, into *r; false where it is a field
bool is_property(const VClass* c, std::string_view name);
bool read_property(const Word* a, Word* r)
{
    const std::string_view name = as_str(a[1]).view();
    if (a[0].p == nullptr || !is_property(class_of(a[0].p), name))
        return false;
    Word self = a[0];
    *r = call_function(find_method(class_of(a[0].p), name), &self, 1);
    return true;
}

// a Protocol's attribute of o by name (attr.get, attr.set): its field's index, or -1 (raised)
int field_by_name(Object* o, Word name)
{
    if (o == nullptr)
        return snakehead::detail::raise_no_attribute(nullptr, as_str(name).text().c_str()), -1;
    const int i = field_of(class_of(o), as_str(name).view());
    if (i < 0)
        return snakehead::detail::raise_no_attribute(o, as_str(name).text().c_str()), -1;
    return i;
}

// str.maketrans and str.translate (dict.hpp's, over the VM's dicts of int keys):
// 0: maketrans(x, y[, z]), a dict of ints (of Anys with z: an int or None);
// 1: maketrans(d, kind): d's keys as code points, its values as they are, the result's values of
//    list kind `kind`; 2: s.translate(table, vk): the values ints (0), strs (1) or Anys (2).
void str_trans_native(int op, Word* a, std::uint32_t n, Word* r)
{
    if (op == 0) {
        const str x = as_str(a[0]), y = as_str(a[1]);
        if (x.size() != y.size())
            return raise_text<ValueError>("the first two maketrans arguments must have equal length");
        const std::vector<char32_t> from = snakehead::detail::code_points_of(x), to = snakehead::detail::code_points_of(y);
        Object* d = new_dict_of<Int>(n > 2 ? K_W : K_I);
        auto t = dict<Int, Word>::of_object(static_cast<VDictI*>(d));
        for (std::size_t i = 0; i < from.size(); ++i)
            t.set(Int(static_cast<std::int64_t>(from[i])), n > 2 ? box_int(static_cast<std::int64_t>(to[i])) : wI(Int(static_cast<std::int64_t>(to[i]))));
        if (n > 2)
            for (const char32_t c : snakehead::detail::code_points_of(as_str(a[2]))) {
                Word none;
                none.u = anyw::none;
                t.set(Int(static_cast<std::int64_t>(c)), none);
            }
        *r = wp(d);
        return;
    }
    if (op == 1) {
        Object* d = new_dict_of<Int>(static_cast<int>(iv(a[1]).value()));
        auto t = dict<Int, Word>::of_object(static_cast<VDictI*>(d));
        if (is_dict_s(a[0].p)) {
            for (auto [key, value] : dict<str, Word>::of_object(static_cast<VDictS*>(a[0].p)).items()) {
                const std::vector<char32_t> c = snakehead::detail::code_points_of(key);
                if (c.size() != 1)
                    return raise_text<ValueError>("string keys in translatetable must be of length 1");
                t.set(Int(static_cast<std::int64_t>(c[0])), value);
            }
        } else {
            for (auto [key, value] : dict<Int, Word>::of_object(static_cast<VDictI*>(a[0].p)).items())
                t.set(key, value);
        }
        *r = wp(d);
        return;
    }
    const auto table = dict<Int, Word>::of_object(static_cast<VDictI*>(a[1].p));
    const std::int64_t vk = iv(a[2]).value();
    std::string out;
    for (const char32_t c : snakehead::detail::code_points_of(as_str(a[0]))) {
        const Word* v = table.find(Int(static_cast<std::int64_t>(c)));
        if (v == nullptr) {
            snakehead::detail::append_code_point(out, c);
            continue;
        }
        Word w = *v;
        bool is_int = vk == 0, is_str = vk == 1;
        Int code;
        if (vk == 2) {
            const AnyKind k = any_kind(w);
            if (k == A_NONE)
                continue;
            is_int = k == A_INT;
            is_str = !is_int;
            if (is_int)
                code = any_Int(w);
        } else if (is_int)
            code = iv(w);
        if (is_int) {
            if (!code.is_small() || code.value() < 0 || code.value() > 0x10FFFF)
                return raise_text<ValueError>("character mapping must be in range(0x110000)");
            snakehead::detail::append_code_point(out, static_cast<char32_t>(code.value()));
        } else if (is_str)
            out += as_str(w).view();
    }
    *r = of_str(str(std::move(out)));
}

// -- reflection (docs/design/microcontroller.md, 9.12) ----------------------------------------
// What CPython answers, as the C++ path's runtime/src/reflect.cpp gives it (SPEC.md 4.3): a
// class that is not closed answers no absent name, and a dunder name is not looked up.

bool field_is_set(Object* o, std::uint32_t i)
{
    const VClass* c = class_of(o);
    return c->set_slot < 0 || ((iv(fields_of(o)[c->set_slot + i / 60]).value() >> (i % 60)) & 1) != 0;
}

bool read_field(Object* o, std::uint32_t i, Word* out)
{
    if (field_is_set(o, i)) {
        *out = fields_of(o)[i];
        return true;
    }
    for (const auto& [k, w, kt] : class_of(o)->defaults)
        if (k == i) {
            *out = kt == 0xffffffff ? w : box_dynamic(w, class_of(o)->image, kt);
            return true;
        }
    return false;
}

void record_set(Object* o, std::uint32_t i)
{
    const VClass* c = class_of(o);
    if (c->set_slot < 0)
        return;
    Word& w = fields_of(o)[c->set_slot + i / 60];
    const std::int64_t bits = iv(w).value();
    if (((bits >> (i % 60)) & 1) != 0)
        return;
    w = wi(bits | (std::int64_t{1} << (i % 60)));
    if (fields_of(o)[c->order_slot].p == nullptr) {
        Object* l = new_list(K_I);   // (o is held by the stack that called: the collector keeps it in place)
        shade_word(fields_of(o)[c->order_slot] = wp(l));
    }
    list_at<Int>(fields_of(o)[c->order_slot].p).append(Int(static_cast<std::int64_t>(i)));
}

namespace {

bool is_dunder_name(std::string_view n)
{
    return n.size() > 4 && n.substr(0, 2) == "__" && n.substr(n.size() - 2) == "__";
}

std::uint8_t member_kind(const VClass* c, std::string_view n)
{
    for (const auto& [m, k] : c->members)
        if (m == n && k != 9)   // (9: a field that an object may lack, for pickle)
            return k;
    return 0;
}

// a field by name (not the hidden ones, whose names are no identifiers)
int field_named(const VClass* c, std::string_view n)
{
    return n.empty() || n[0] == '<' ? -1 : field_of(c, n);
}

void reflect_type_error(std::string text) { raise_text<TypeError>(text.c_str(), text.size()); }

void reflect_attribute_error(std::string text) { raise_text<AttributeError>(text.c_str(), text.size()); }

void cannot_answer(const VClass* c, std::string_view n, bool dunder)
{
    reflect_type_error("cannot answer for '" + std::string(n) + "': " +
                       (dunder ? std::string("a dunder name is not looked up by name (SPEC.md 4.3)")
                               : "'" + short_name(c) + "' is not a closed class (SPEC.md 4.3)"));
}

void not_yet(const VClass* c, std::string_view n, const char* what)
{
    reflect_type_error("'" + std::string(n) + "' is " + what + " of '" + short_name(c) + "': not read by name in the VM yet");
}

void reflect_vars(Object* o, Word* r)
{
    const auto add_extras = [&] {
        if (extra_attrs(o) != nullptr)
            for (const str& k : dict<str, Word>::of_object(static_cast<VDictS*>(extra_attrs(o))).keys())
                dict<str, Word>::of_object(static_cast<VDictS*>(r->p)).set(k, *dict<str, Word>::of_object(static_cast<VDictS*>(extra_attrs(o))).find(k));
    };
    const VClass* c = class_of(o);
    if (!c->closed || c->slots) {
        reflect_type_error("vars() argument must have __dict__ attribute");
        return;
    }
    dict<str, Word> d;
    d.object()->type = dict_variant<str, v_refs>();   // (its values Anys)
    *r = wp(d.object());
    auto put = [&](std::uint32_t i) {
        // (not a private one of a standard module's that CPython's class has not)
        if (c->fields[i].starts_with('<') || c->fields[i].starts_with("_snk_"))
            return;
        const Word v = raised() ? Word() : box_field(fields_of(o)[i], c->image, c->field_types[i]);
        if (!raised())
            dict<str, Word>::of_object(static_cast<VDictS*>(r->p)).set(str(c->fields[i]), v);
    };
    if (c->set_slot >= 0) {   // the fields it set, as it first set them
        const Word l = fields_of(o)[c->order_slot];
        if (l.p != nullptr) {
            const std::int64_t n = list_size(l.p);
            for (std::int64_t j = 0; j < n; j++)
                put(static_cast<std::uint32_t>(list_at<Int>(fields_of(o)[c->order_slot].p)[j].value()));
        }
        add_extras();
        return;
    }
    if (!c->has_vars_order) {
        reflect_type_error("vars() argument must have __dict__ attribute");
        return;
    }
    for (const std::uint32_t i : c->vars_order)
        put(i);
    add_extras();
}

}  // namespace

// A tag as the image has it (VClass::Tag)
VClass::Tag read_tag(Reader& r, const Image* im)
{
    VClass::Tag t;
    const std::uint8_t code = r.u8();
    if (code == 0) {
        const std::uint32_t k = r.u32();
        t.type = r.u32();
        if (k > im->consts.size() || (t.type != 0xffffffff && t.type >= im->types.size()))
            r.error = "a tag's constant out of range";
        else
            t.raw = k == 0 ? wp(nullptr) : im->consts[k - 1];
        return t;
    }
    t.value = true;
    t.cls = r.u32();
    t.type = r.u32();
    const std::uint32_t n = r.u32();
    for (std::uint32_t j = 0; j < n && r.error == nullptr; j++)
        t.items.push_back(read_tag(r, im));
    return t;
}

// A tag's value as a register holds it (a value struct: a new object of its class)
Word tag_raw(const VClass::Tag& t, const Image* im)
{
    if (!t.value)
        return t.raw;
    VClass* vc = im->classrefs[t.cls].vc;
    Object* o = new_object(vc);   // (held by this stack: the collector keeps it in place)
    for (std::size_t i = 0; i < t.items.size() && i < vc->fields.size(); i++) {
        shade_word(fields_of(o)[i] = tag_raw(t.items[i], im));
        record_set(o, static_cast<std::uint32_t>(i));
    }
    return wp(o);
}

// ... and as an Any
Word tag_boxed(const VClass::Tag& t, const Image* im)
{
    if (t.value)
        return tag_raw(t, im);
    if (t.type == 0xffffffff)
        return wp(nullptr);
    return box_as(t.raw, im, t.type);
}

// reflect.fields(x) and dataclasses.fields(x) (x an object, or its class: a[2] 0 and 2, or 1 and
// 3): new records of the class a[1] (reflect.FieldInfo: name, kind, optional, metadata and its
// entry; dataclasses.Field: name, init, repr, compare, hash, kw_only, metadata), in a list
void reflect_fields(Word* a, Word* r)
{
    const std::int64_t mode = iv(a[2]).value();
    const VClass* c = mode == 0 || mode == 2 ? class_of(a[0].p) : reinterpret_cast<const VClass*>(tdesc_of(a[0])->type);
    VClass* rc = native_image->classrefs[static_cast<std::size_t>(iv(a[1]).value())].vc;
    if (mode >= 2 && !c->is_dataclass) {
        reflect_type_error("must be called with a dataclass type or instance");
        return;
    }
    Object* l = new_list(K_R);
    *r = wp(l);
    for (const VClass::Listed& f : c->listed) {
        Object* o = new_object(rc);
        list_append(r->p, wp(o));
        Word* w = fields_of(o);
        w[0] = of_str(str(c->fields[f.index]));
        dict<str, Word> md;
        md.object()->type = dict_variant<str, v_refs>();   // (its values Anys)
        Word mdw = wp(md.object());
        for (const auto& [k, t] : f.meta)
            dict<str, Word>::of_object(static_cast<VDictS*>(mdw.p)).set(str(k), tag_boxed(t, c->image));
        if (mode < 2) {
            w[1] = wi(f.index < c->field_rkind.size() ? c->field_rkind[f.index] : 15);
            w[2] = wi(f.index < c->field_optional.size() ? c->field_optional[f.index] & 1 : 0);
            w[3] = mdw;
            // cls: the class of a Class, Value or Enum field (a type object), else None
            w[4] = wp(nullptr);
            if (f.index < c->field_types.size()) {
                std::uint32_t t = c->field_types[f.index];
                while (c->image->types[t].tag == T_OPT)
                    t = c->image->types[t].a;
                const TypeDesc& td = c->image->types[t];
                if (td.tag == T_CLASS)
                    w[4] = wp(const_cast<Descriptor*>(c->image->classrefs[td.a].desc));
                else if (td.tag == T_ENUM)
                    w[4] = wp(const_cast<Descriptor*>(enum_type_desc(c->image, t, of_str(str(c->module)))));
            }
            w[5] = wi(static_cast<std::int64_t>(reinterpret_cast<std::intptr_t>(&f)));
        } else {
            w[1] = wi((f.opts & 1) != 0 ? 1 : 0);
            w[2] = wi((f.opts & 2) != 0 ? 1 : 0);
            w[3] = wi((f.opts & 4) != 0 ? 1 : 0);
            w[4] = (f.opts & 16) != 0 ? wp(nullptr) : box_bool((f.opts & 8) != 0);
            w[5] = wi((f.opts & 32) != 0 ? 1 : 0);
            w[6] = mdw;
        }
        for (std::size_t i = 0; i < rc->fields.size(); i++)
            record_set(o, static_cast<std::uint32_t>(i));
    }
}

// reflect.tag(f, T) (one: the first extra of type T as an Any, or None) and reflect.tags(f, T)
// (a list of T, a[4] the list's kind): a[2] T's type; the extras of the type exactly, as the
// C++ path's tag_find
void reflect_tags(bool one, Word* a, Word* r)
{
    Object* fi = a[0].p;
    const VClass* fc = class_of(fi);
    const auto* f = reinterpret_cast<const VClass::Listed*>(static_cast<std::intptr_t>(iv(fields_of(fi)[fc->fields.size() - 1]).value()));
    const auto t = static_cast<std::uint32_t>(iv(a[1]).value());
    if (one) {
        *r = wp(nullptr);
        for (const VClass::Tag& g : f->tags)
            if (g.type == t) {
                *r = tag_boxed(g, native_image);
                return;
            }
        return;
    }
    *r = wp(new_list(static_cast<std::uint32_t>(iv(a[4]).value())));
    for (const VClass::Tag& g : f->tags)
        if (g.type == t)
            list_append(r->p, tag_raw(g, native_image));
}

// reflect.get_list(o, n, T) and get_dict(o, n, K, V) (step 2): a[2] the container's text (the
// field's declared type, as the image has its text, is compared with it); the field's own list or dict where it is declared as one of
// them, as reflect.cpp's container_status
void reflect_container(Word* a, Word* r)
{
    Object* o = a[0].p;
    const VClass* c = class_of(o);
    const std::string n(as_str(a[1]).view());
    const std::string want_text(as_str(a[2]).view());
    const std::string q = "'" + n + "'";
    if (is_dunder_name(n)) {
        snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    const int i = field_named(c, n);
    if (i < 0) {
        if (member_kind(c, n) != 0)
            reflect_type_error(q + " of '" + short_name(c) + "' is not a field");
        else
            snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    const auto at = static_cast<std::size_t>(i);
    if (at >= c->field_annotated.size() || c->field_annotated[at] == 0) {
        reflect_type_error(q + " of '" + short_name(c) + "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)");
        return;
    }
    Word raw;
    if (!read_field(o, static_cast<std::uint32_t>(i), &raw)) {
        snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    const std::uint32_t decl = c->field_declared[at];
    if (decl >= c->image->consts.size() || as_str_text(c->image->consts[decl]) != want_text) {
        reflect_type_error("field " + q + " of '" + short_name(c) + "' is not a " + want_text);
        return;
    }
    if (raw.p == nullptr) {
        reflect_type_error("field " + q + " of '" + short_name(c) + "' is None, not a " + want_text);
        return;
    }
    *r = raw;
}

// reflect.get(o, n, T) and get_optional (a[6] 1): a[2] T's type, a[3] the Kind it is (a[4] its
// fixed width, 255 none); the field's value as an Any of a T, as reflect.cpp's get_status
void reflect_get(Word* a, Word* r)
{
    Object* o = a[0].p;
    const VClass* c = class_of(o);
    const std::string n(as_str(a[1]).view());
    const auto want_type = static_cast<std::uint32_t>(iv(a[2]).value());
    const auto want = static_cast<std::uint8_t>(iv(a[3]).value());
    const auto want_width = static_cast<std::uint8_t>(iv(a[4]).value());
    const bool optional = iv(a[5]).value() != 0;
    const std::string q = "'" + n + "'";
    enum : std::uint8_t { K_NONE, K_BOOL, K_INT, K_FLOAT, K_STR, K_FIXED, K_ENUM, K_CLASS, K_ANY = 15 };
    if (is_dunder_name(n)) {
        snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    const int i = field_named(c, n);
    if (i < 0) {
        if (member_kind(c, n) != 0)
            reflect_type_error(q + " of '" + short_name(c) + "' is not a field");
        else
            snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    const auto at = static_cast<std::size_t>(i);
    if (at >= c->field_annotated.size() || c->field_annotated[at] == 0) {
        reflect_type_error(q + " of '" + short_name(c) + "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)");
        return;
    }
    Word raw;
    if (!read_field(o, static_cast<std::uint32_t>(i), &raw)) {
        snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    if ((c->field_optional[at] & 2) != 0) {   // (a type reflection reads by name from step 2 on)
        reflect_type_error("field " + q + " of '" + short_name(c) + "' is of a type reflection reads by name from step 2 on (4.3)");
        return;
    }
    const std::uint8_t fk = c->field_rkind[at];
    const Word v = box_as(raw, c->image, c->field_types[at]);
    const AnyKind k = any_kind(v);
    auto not_wanted = [&] {
        reflect_type_error("field " + q + " of '" + short_name(c) + "' holds a " + any_type_name(v) +
                           ", not the type reflect.get() asked for (only an int converts, to a float: 4.2)");
    };
    if (k == A_NONE) {
        if (!optional || (fk != K_CLASS && fk != K_ANY && fk != K_NONE)) {
            reflect_type_error("field " + q + " of '" + short_name(c) + "' is None: read it with reflect.get_optional()");
            return;
        }
        *r = v;
        return;
    }
    const bool any = fk == K_ANY;
    const std::uint8_t width = c->field_width[at];
    switch (want) {
    case K_INT:
        if (!(k == A_INT && (any || fk == K_INT || (fk == K_FIXED && width < 8))))
            return not_wanted();
        *r = v;
        return;
    case K_FLOAT:
        if (k == A_FLOAT && (any || fk == K_FLOAT || fk == K_FIXED))
            *r = v;
        else if (k == A_INT && (any || fk == K_INT || fk == K_FIXED))
            *r = box_float(to_float(any_Int(v)));
        else
            return not_wanted();
        return;
    case K_BOOL:
        if (k != A_BOOL)
            return not_wanted();
        *r = v;
        return;
    case K_STR:
        if (!(k == A_OBJ && v.p->type == &StrObject::gc_type))
            return not_wanted();
        *r = v;
        return;
    case K_ENUM:
        if (fk != K_ENUM || c->field_types[at] != want_type)
            return not_wanted();
        *r = v;
        return;
    case K_FIXED: {
        if (want_width >= 8) {
            double x;
            if (k == A_FLOAT)
                x = any_float(v);
            else if (k == A_INT && fk != K_BOOL)
                x = to_float(any_Int(v));
            else
                return not_wanted();
            if (want_width == 8) {
                const float f32 = static_cast<float>(x);
                if (std::isfinite(x) && !std::isfinite(f32)) {
                    const std::string text = snakehead::to_text(x) + " does not fit in f32";
                    raise_text<OverflowError>(text.c_str(), text.size());
                    return;
                }
                x = static_cast<double>(f32);
            }
            *r = box_float(x);
            return;
        }
        if (k != A_INT)
            return not_wanted();
        const std::uint64_t x = any_Int(v).low_bits();
        std::int64_t y;
        switch (want_width) {
        case 0: y = static_cast<std::int8_t>(x); break;
        case 1: y = static_cast<std::int16_t>(x); break;
        case 2: y = static_cast<std::int32_t>(x); break;
        case 4: y = static_cast<std::uint8_t>(x); break;
        case 5: y = static_cast<std::uint16_t>(x); break;
        case 6: y = static_cast<std::uint32_t>(x); break;
        default: y = static_cast<std::int64_t>(x); break;
        }
        *r = box_int(y);
        return;
    }
    default:   // a class
        if (!(k == A_OBJ && native_image->types[want_type].tag == T_CLASS && is_instance(v.p, native_image->classrefs[native_image->types[want_type].a].desc)))
            return not_wanted();
        *r = v;
        return;
    }
}

// reflect.set(o, n, v) (reflect.cpp's setattr_status with convert, and its texts): an int into a
// float field, a float into an f32 rounded (OverflowError beyond it), an int into a fixed-width
// int kept modulo its width
void reflect_set(Object* o, const VClass* c, const std::string& n, Word v)
{
    const std::string q = "'" + n + "'";
    if (c->frozen) {
        const std::string text = "cannot assign to field " + q;
        raise_text<FrozenInstanceError>(text.c_str(), text.size());
        return;
    }
    if (is_dunder_name(n)) {
        snakehead::detail::raise_no_attribute(o, n.c_str());
        return;
    }
    const int i = field_named(c, n);
    if (i < 0) {
        const std::uint8_t k = member_kind(c, n);
        if (k != 0)
            reflect_type_error(q + " of '" + short_name(c) + "' is not a field");
        else
            reflect_attribute_error("'" + short_name(c) + "' object has no attribute " + q + " and no __dict__ for setting new attributes");
        return;
    }
    const auto at = static_cast<std::size_t>(i);
    if (at >= c->field_annotated.size() || c->field_annotated[at] == 0) {
        reflect_type_error(q + " of '" + short_name(c) + "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)");
        return;
    }
    const std::uint32_t t = c->field_types[at];
    Word w;
    if (!dyn_to(v, c->image, t, &w)) {
        if (raised())
            return;
        reflect_type_error("field " + q + " of '" + short_name(c) + "' takes " + type_text(c->image, t) + ", not " + any_type_name(v));
        return;
    }
    const std::uint8_t width = c->field_width[at];
    if (width <= 7) {   // stored modulo the width, as i32(x) is
        const std::uint64_t x = iv(w).low_bits();
        std::int64_t k;
        switch (width) {
        case 0: k = static_cast<std::int8_t>(x); break;
        case 1: k = static_cast<std::int16_t>(x); break;
        case 2: k = static_cast<std::int32_t>(x); break;
        case 4: k = static_cast<std::uint8_t>(x); break;
        case 5: k = static_cast<std::uint16_t>(x); break;
        case 6: k = static_cast<std::uint32_t>(x); break;
        default: k = static_cast<std::int64_t>(x); break;
        }
        w = width == 7 ? u64_word(x) : wi(k);   // (a u64: an int up to 2**64 - 1)
    } else if (width == 8) {
        const double x = w.f;
        const float f = static_cast<float>(x);
        if (std::isfinite(x) && !std::isfinite(f)) {
            const std::string text = snakehead::to_text(x) + " does not fit in f32";
            raise_text<OverflowError>(text.c_str(), text.size());
            return;
        }
        w.f = static_cast<double>(f);
    }
    shade_word(fields_of(o)[i] = w);
    record_set(o, static_cast<std::uint32_t>(i));
}

void reflect_native(int op, Word* a, Word* r)
{
    if (op == 6) {
        reflect_fields(a, r);
        return;
    }
    if (op == 7 || op == 8) {
        reflect_tags(op == 7, a, r);
        return;
    }
    if (op == 9) {
        reflect_get(a, r);
        return;
    }
    if (op == 10) {
        reflect_container(a, r);
        return;
    }
    Object* o = a[0].p;
    const VClass* c = class_of(o);
    if (op == 0) {
        reflect_vars(o, r);
        return;
    }
    const std::string n(as_str(a[1]).view());
    if (op == 5) {   // reflect.set: a converting store into an annotated field
        reflect_set(o, c, n, a[2]);
        *r = wp(nullptr);
        return;
    }
    if (op == 4) {   // setattr: a strict store
        if (c->frozen) {   // a frozen dataclass's __setattr__ refuses every name, before anything else
            const std::string text = "cannot assign to field '" + n + "'";
            raise_text<FrozenInstanceError>(text.c_str(), text.size());
            return;
        }
        if (is_dunder_name(n)) {
            snakehead::detail::raise_no_attribute(o, n.c_str());
            return;
        }
        const int i = field_named(c, n);
        if (i >= 0) {
            Word v;
            if (!dyn_to(a[2], c->image, c->field_types[static_cast<std::size_t>(i)], &v)) {
                if (raised())
                    return;
                reflect_type_error("field '" + n + "' of '" + short_name(c) + "' takes " +
                                   type_text(c->image, c->field_types[static_cast<std::size_t>(i)]) + ", not " + any_type_name(a[2]));
                return;
            }
            shade_word(fields_of(o)[i] = v);
            record_set(o, static_cast<std::uint32_t>(i));
            *r = wp(nullptr);
            return;
        }
        const std::uint8_t k = member_kind(c, n);
        if (k == 5)
            reflect_attribute_error("property '" + n + "' of '" + short_name(c) + "' object has no setter");
        else if (k == 1 || k == 2 || k == 3 || k == 6)
            reflect_attribute_error("'" + short_name(c) + "' object attribute '" + n + "' is read-only");
        else
            reflect_attribute_error("'" + short_name(c) + "' object has no attribute '" + n + "' and no __dict__ for setting new attributes");
        return;
    }
    // hasattr (1), getattr (2), getattr with a default (3)
    if (is_dunder_name(n)) {
        if (n == "__dict__" && c->closed) {
            if (op == 1)
                *r = wi(c->slots ? 0 : 1);
            else if (c->slots && op == 3)
                *r = a[2];
            else if (c->slots)
                snakehead::detail::raise_no_attribute(o, n.c_str());
            else
                not_yet(c, n, "the __dict__");
            return;
        }
        cannot_answer(c, n, true);
        return;
    }
    const int i = field_named(c, n);
    Word fv;
    bool found = i >= 0 && read_field(o, static_cast<std::uint32_t>(i), &fv);
    if (i >= 0 && found && op != 1)
        *r = box_field(fv, c->image, c->field_types[static_cast<std::size_t>(i)]);
    if (i < 0) {
        const std::uint8_t k = member_kind(c, n);
        // (before what the class has, but a property)
        if (Object* const more = k == 5 ? nullptr : extra_attrs(o); more != nullptr)
            if (const Word* v = dict<str, Word>::of_object(static_cast<VDictS*>(more)).find(as_str(a[1]))) {
                *r = op == 1 ? wi(1) : *v;
                return;
            }
        if (const Word* const v = k != 0 ? nullptr : class_attr_of(o, n); v != nullptr) {   // (dynamic code's x = 1 in a class)
            *r = op == 1 ? wi(1) : of_class(wp(o), *v);
            return;
        }
        if (k != 0) {
            found = k != 4;
            if (k == 5) {
                // a property: its getter runs (hasattr() too); an AttributeError it raises is
                // hasattr()'s False and getattr()'s default, as CPython's
                const Func* f = find_method(c, n);
                Word self = wp(o);
                const Word v = call_function(f, &self, 1);
                if (raised()) {
                    if (op == 2 || !snakehead::raised_is<snakehead::AttributeError>())
                        return;   // (pending: the CALLN's test)
                    snakehead::take_raised();
                    *r = op == 1 ? wi(0) : a[2];
                    return;
                }
                *r = op == 1 ? wi(1) : f->rtype == 0 ? wp(nullptr) : box_as(v, f->image, f->rtype - 1);
                return;
            }
            if (found && op != 1) {
                if (k == 1)
                    *r = wp(new_fn(find_method(c, n), o, 0));   // the bound method
                else {
                    // a ClassVar's or an InitVar's class default, as CPython finds it on the class
                    bool done = false;
                    for (const auto& [mn, value] : c->member_values)
                        if (mn == n && value.second != 0xffffffff) {
                            *r = box_as(value.first, c->image, value.second);
                            done = true;
                            break;
                        }
                    if (!done)
                        not_yet(c, n, k == 2 ? "a ClassVar" : "an InitVar");
                }
            }
        } else if (!c->closed) {
            cannot_answer(c, n, false);
            return;
        }
    }
    if (op == 1)
        *r = wi(found ? 1 : 0);
    else if (!found && op == 3)
        *r = a[2];
    else if (!found)
        snakehead::detail::raise_no_attribute(o, n.c_str());
}

// Whether a frame for f more passes the recursion limit: those of functions the compiler made
// (functools.cache's lookup, C in CPython) count for nothing.
[[gnu::noinline, gnu::cold]] bool past_limit(const Func* f)
{
    if (nframes >= SNAKEHEAD_VM_FRAME_ROOM)
        return true;
    if (f->uncounted)
        return false;
    int counted = 0;
    for (int i = 0; i < nframes; i++)
        counted += frames[i].fn->uncounted ? 0 : 1;
    return counted >= frame_limit;
}
bool too_deep(const Func* f) { return nframes >= frame_limit && past_limit(f); }

// The heavier instructions of typed containers, for the loop and for the JIT's helpers (at: the word after the
// instruction). False: an exception is pending
// x in a list of a typed element (LIN)
bool op_lin(Word* R, std::uint32_t ins, [[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] const Image* im)
{
    const std::uint32_t t = *at;
    const Word x = R[opB(ins)];
    // (an __eq__ it calls may change the list: its length read at each step)
    const bool words = word_items(im, t);
    bool found = false;
    for (std::int64_t i = 0; !found && i < own_list_size(R[opC(ins)].p); i++) {
        found = equal(list_get_kept(R[opC(ins)].p, words, i), x, im, t);   // (the element's __eq__ first)
        if (raised())
            return false;
    }
    R[opA(ins)] = wi(found ? 1 : 0);
    return true;
}
// del d[k] (DDEL)
bool op_ddel(Word* R, std::uint32_t ins, [[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] const Image* im)
{
    Object* d = R[opA(ins)].p;
    if (has_strs(d))
        with_strs(d, [&](auto o) { o.erase(as_str(R[opB(ins)])); });
    else
        dict<Int, Word>::of_object(static_cast<VDictI*>(d)).erase(iv(R[opB(ins)]));
    if (raised())
        return false;
    return true;
}
// a dict's keys, values or items as a list (DKEYS, DVALUES, DITEMS)
bool op_dlist(Word* R, std::uint32_t ins, [[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] const Image* im)
{
    Object* d = R[opB(ins)].p;
    const Op op = static_cast<Op>(ins & 0xff);
    const std::uint32_t tref = op == DITEMS ? tref_of(im, *at) : TREF_UNKNOWN;
    Object* l = new_list(op == DITEMS ? K_R : opC(ins));
    R[opA(ins)] = wp(l);   // (a root while the elements are made)
    auto add = [&](Word k, Word v) {
        if (op == DKEYS)
            list_append(l, k);
        else if (op == DVALUES)
            list_append(l, v);
        else {
            Object* t = new_tuple(2, tref);
            shade_word(fields_of(t)[0] = k);
            shade_word(fields_of(t)[1] = v);
            list_append(l, wp(t));
        }
    };
    if (has_strs(d)) {
        each_strs(d, [&](const str& k, Word v) { add(of_str(k), v); });
    } else {
        for (auto [k, v] : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).items())
            add(wI(k), v);
    }
    return true;
}
// the order of two values of a type (ORD)
bool op_ord(Word* R, std::uint32_t ins, [[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] const Image* im)
{
    // the word: the type, and in its top 3 bits the comparison (0: -1, 0 or 1; 1 <, 2 <=,
    // 3 >, 4 >=: a bool, false for items that are unordered, as a NaN is)
    const std::uint32_t w = *at;
    const int c = compare3(R[opB(ins)], R[opC(ins)], im, w & 0x1fffffffu);
    if (raised())
        return false;
    switch (w >> 29) {
    case 1: R[opA(ins)] = wi(c == -1); break;
    case 2: R[opA(ins)] = wi(c == -1 || c == 0); break;
    case 3: R[opA(ins)] = wi(c == 1); break;
    case 4: R[opA(ins)] = wi(c == 1 || c == 0); break;
    default: R[opA(ins)] = wi(c == 2 ? 0 : c); break;
    }
    return true;
}
// index(), count() and remove() of a list (LFIND)
bool op_lfind(Word* R, std::uint32_t ins, [[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] const Image* im)
{
    // W type | mode << 30: R[B] looked for in the list R[C] (each element compared by the
    // type's ==, its own __eq__ an object's): mode 0 its index (ValueError where it is
    // not there), 1 how many there are, 2 the first removed (ValueError where none is)
    const std::uint32_t w = *at;
    const std::uint32_t t = w & 0x3fffffffu, mode = w >> 30;
    const Word x = R[opB(ins)];
    const bool words = word_items(im, t);
    std::int64_t found = -1, count = 0;
    for (std::int64_t i = 0; i < own_list_size(R[opC(ins)].p); i++) {
        const bool eq = equal(list_get_kept(R[opC(ins)].p, words, i), x, im, t);   // (the element's __eq__ first)
        if (raised())
            return false;
        if (eq) {
            count++;
            if (found < 0)
                found = i;
            if (mode != 1)
                break;
        }
    }
    if (mode == 1) {
        R[opA(ins)] = wi(count);
        return true;
    }
    if (found < 0) {
        raise_kind(FaultKind::ValueError, mode == 0 ? "list.index(x): x not in list" : "list.remove(x): x not in list");
        return false;
    }
    if (mode == 2) {
        visit_kept(R[opC(ins)].p, words, [&](auto l) { (void)l.pop(Int(found)); });
        if (raised())   // (a list that typed code holds a copy of)
            return false;
        R[opA(ins)].u = 0;
    } else {
        R[opA(ins)] = wi(found);
    }
    return true;
}

// Pushes a frame for f with its arguments already at base. False (RecursionError pending,
// as raised) when there is no room.
SNAKEHEAD_VM_HOT bool push_frame(const Func* f, Word* base, std::uint16_t ret, ResumeMode mode = M_NEXT)
{
    if (too_deep(f) || base + f->nregs > regs + SNAKEHEAD_VM_REGISTERS) {
        raise_recursion();
        return false;
    }
    for (std::uint32_t i = f->nparams; i < f->nregs; i++)
        base[i].u = 0;
    if (base + f->nregs > regs_used)
        regs_used = base + f->nregs;
    frames[nframes++] = Frame{f, f->code, base, ret, mode, nullptr};
    return true;
}

// The dispatch loop, from the top frame until the frame at `stop` returns (then its result) or
// an exception is pending (then null in *exc's place: the caller unwinds).
std::uint32_t return_count = 0;

// Where the frame goes on when its instruction fails with an exception of class d that a clause which cannot tell takes
// (Handler::dropped): no exception is made. Null: it is made, and finds its handler as any does.
[[gnu::cold, gnu::noinline]] const std::uint32_t* unseen(const Frame& f, const snakehead::Descriptor* d) noexcept
{
    const auto pc = static_cast<std::uint32_t>(f.ip - f.fn->code);
    for (const Handler& h : f.fn->handlers)
        if (pc >= h.start && pc < h.end) {
            if (h.cls == goes_on)
                return nullptr;
            if (h.cls < 0 || snakehead::is_subtype(d, f.fn->image->classrefs[static_cast<std::size_t>(h.cls)].desc))
                return h.reg == Handler::dropped ? f.fn->code + h.target : nullptr;
        }
    return nullptr;
}

struct LoopEnd {
    bool returned;
    bool again;   // neither returned nor raised: a window of the record begins or ends here (VM_LEAVE)
    Word value;   // (so that it is given in two registers)
};

#if SNAKEHEAD_VM_RECORD
#include "record.inc"
#endif
#if SNAKEHEAD_VM_JIT
}  // namespace
}  // namespace snakehead::vm
#include "jit/jit.inc"
namespace snakehead::vm {
namespace {
#if !SNAKEHEAD_VM_GOTO
#error "the JIT's way in is a second jump table (SNAKEHEAD_VM_GOTO)"
#endif
#define VM_JIT_TABLE() do { if constexpr (counts) table = jit::counted(fr->fn) ? jit_table : jump_table; } while (0)
#else
#define VM_JIT_TABLE() ((void)0)
#endif
// (after a call, a return or a loop's back edge: the jump table for the frame's function, by whether
// it has compiled code, and whether a window of the record is open)
// While the VM records (record.inc), with the JIT: windows are another jump table of the same loop, by function. Without it the loop is the plain
// one, and in a window another copy (how == 4): the plain one leaves for it at a function's first instruction, which is a trap then, and
// at every so many rounds and returns, which it counts anyway (LoopEnd::again).
#if SNAKEHEAD_VM_RECORD
#if SNAKEHEAD_VM_JIT
#define VM_JIT_HERE() \
    do { \
        if constexpr (how != 3) { \
            VM_JIT_TABLE(); \
        } else { \
            const bool compiled = jit::counted(fr->fn); \
            table = compiled ? jit_table : jump_table; \
            if ((compiled ? record::open(fr->fn) : --fr->fn->tick < 0) && record::tick(fr->fn)) [[unlikely]] \
                table = record_table; \
        } \
    } while (0)
#else
#define VM_JIT_HERE() VM_JIT_TABLE()
#endif
#define VM_LEAVE() do { fr->ip = ip; return {false, true, {}}; } while (0)
// (the frame just pushed is one of a call)
#define VM_CALLED() \
    do { \
        if constexpr (how == 3) \
            ++fr->fn->rec_calls; \
        else if constexpr (how == 4) { \
            if ((*ip & 0xff) == record::trap) \
                record::first_call(fr->fn); \
            fr->fn->rec_calls += record::weight; \
            if (--record::window_left <= 0) \
                VM_LEAVE(); \
        } \
    } while (0)
// (a loop's end at `at` has jumped)
#define VM_ROUND(at) \
    do { \
        if constexpr (how == 3) { \
            ++record::of(fr->fn)->words[static_cast<std::size_t>((at) - fr->fn->code)]; \
        } else if constexpr (how == 4) { \
            record::of(fr->fn)->words[static_cast<std::size_t>((at) - fr->fn->code)] += record::weight; \
            if (--record::window_left <= 0) \
                VM_LEAVE(); \
        } else if constexpr (how == 0) { \
            if ((++loop_count & (record::rounds_between - 1)) == 0 && record::on) [[unlikely]] { \
                record::opens(record::rounds_between); \
                VM_LEAVE(); \
            } \
        } else { \
            ++loop_count; \
        } \
    } while (0)
#else
#define VM_JIT_HERE() VM_JIT_TABLE()
#define VM_CALLED() ((void)0)
#define VM_ROUND(at) (++loop_count)
#endif

#if SNAKEHEAD_VM_JIT || SNAKEHEAD_VM_RECORD
// `how`: 0 the plain loop, as of a VM that has neither; 1 with the JIT; 3 with it and the record; 4 in a window of the record, without the JIT.
// (no template without both: GCC leaves a template out of SNAKEHEAD_VM_HOT's section)
template <int how>
#endif
SNAKEHEAD_VM_HOT LoopEnd dispatch(int stop)
{
#if SNAKEHEAD_VM_JIT || SNAKEHEAD_VM_RECORD
    [[maybe_unused]] constexpr bool counts = (how & 1) != 0, records = how >= 2;
#endif
    Frame* fr = &frames[nframes - 1];
    const std::uint32_t* ip = fr->ip;
    Word* R = fr->base;
    const Image* im = fr->fn->image;
#if SNAKEHEAD_VM_GOTO
    static void* const jump_table[] = {
#define OP(name) &&L_##name,
#include "opcodes.def"
#undef OP
        // (every byte has an entry, so that none is tested for)
#define BAD_8 &&L_bad, &&L_bad, &&L_bad, &&L_bad, &&L_bad, &&L_bad, &&L_bad, &&L_bad
#define BAD_32 BAD_8, BAD_8, BAD_8, BAD_8
        BAD_32, BAD_32, BAD_32, BAD_32
#undef BAD_32
#undef BAD_8
    };
    static_assert(sizeof jump_table / sizeof jump_table[0] >= 256);
#endif
#if SNAKEHEAD_VM_JIT
    // while the frame's function has compiled code, every instruction's place is L_jit's
#define JIT_1 counts ? &&L_jit : &&L_bad
#define JIT_8 JIT_1, JIT_1, JIT_1, JIT_1, JIT_1, JIT_1, JIT_1, JIT_1
#define JIT_64 JIT_8, JIT_8, JIT_8, JIT_8, JIT_8, JIT_8, JIT_8, JIT_8
    static void* const jit_table[256] = {JIT_64, JIT_64, JIT_64, JIT_64};
#undef JIT_64
#undef JIT_8
#undef JIT_1
#endif
#if SNAKEHEAD_VM_RECORD
    // in a window of the record, every instruction's is L_record's
#define REC_1 records ? &&L_record : &&L_bad
#define REC_8 REC_1, REC_1, REC_1, REC_1, REC_1, REC_1, REC_1, REC_1
#define REC_64 REC_8, REC_8, REC_8, REC_8, REC_8, REC_8, REC_8, REC_8
    [[maybe_unused]] static void* const record_table[256] = {REC_64, REC_64, REC_64, REC_64};
#undef REC_64
#undef REC_8
#undef REC_1
#endif
#if SNAKEHEAD_VM_JIT || SNAKEHEAD_VM_RECORD
    void* const* table = jump_table;
#if SNAKEHEAD_VM_RECORD
    if constexpr (how == 4)
        table = record_table;
    if constexpr (records)
        if (ip == fr->fn->code)
            VM_CALLED();
#endif
    VM_JIT_HERE();
#elif SNAKEHEAD_VM_GOTO
    static constexpr void* const* table = jump_table;
#endif
    // The end of an instruction: on a desktop a jump of its own to the next one, which a processor
    // predicts better than one jump for all (and there is more code: not on a board)
#if SNAKEHEAD_VM_GOTO && !defined(SNAKEHEAD_MCU)
#define VM_NEXT do { fr->ip = ip; ins = *ip++; a = opA(ins); goto *table[ins & 0xff]; } while (0)
#else
#define VM_NEXT break
#endif
    for (;;) {
        fr->ip = ip;
        std::uint32_t ins = *ip++;
        std::uint32_t a = opA(ins);
#if SNAKEHEAD_VM_RECORD
        if (records)
            goto *table[ins & 0xff];
        goto L_plain;
    L_record:
        if constexpr (records)
            record::note(fr, ip - 1, R);
        goto L_interpret;
    L_plain:
#endif
#if SNAKEHEAD_VM_JIT
        if (!counts)
            goto L_interpret;
        goto *table[ins & 0xff];
        // compiled code from here on, until an instruction it leaves to this loop: that one runs
        // below, and the next comes back here
    L_jit:
        if (const jit::FnCode* const code = fr->fn->jit; code == nullptr) {
            table = jump_table;   // (a frame that compiled code pushed for a function without)
#if SNAKEHEAD_VM_RECORD
        L_called:
            if constexpr (records)
                if (ip - 1 == fr->fn->code) {
                    VM_CALLED();
                    if (--fr->fn->tick < 0 && record::tick(fr->fn)) [[unlikely]] {
                        table = record_table;
                        goto L_record;
                    }
                }
#endif
        } else if (const jit::FnCode::Entry e = code->entries[static_cast<std::size_t>(ip - 1 - fr->fn->code)]; e.at != 0) {
            const std::uint64_t r = jit::enter(e, R, fr);
            fr = &frames[nframes - 1];
            R = fr->base;
            im = fr->fn->image;
            if ((r & jit::raised_bit) != 0 && !raised()) {   // (jit.inc, goes_unseen)
                ip = fr->ip;
                continue;
            }
            ip = fr->fn->code + static_cast<std::uint32_t>(r);
            fr->ip = ip;
            if ((r & jit::raised_bit) != 0)
                return {false, false, {}};
            ins = *ip++;
            a = opA(ins);
#if SNAKEHEAD_VM_RECORD
            if constexpr (records)
                if (fr->fn->jit == nullptr)   // (that compiled code has just called)
                    goto L_called;
                else if (record::open(fr->fn)) [[unlikely]] {   // (record::sampled)
                    table = record_table;
                    goto L_record;
                }
#endif
        }
#endif
#if SNAKEHEAD_VM_JIT || SNAKEHEAD_VM_RECORD
    L_interpret:
#endif
#if SNAKEHEAD_VM_GOTO
        // each instruction's code by its address, not by the switch (on the RP2040 GCC compiles
        // the switch to a call of a helper, __gnu_thumb1_case_si, at every instruction)
        goto *jump_table[ins & 0xff];
#endif
        switch (static_cast<Op>(ins & 0xff)) {
        // an int operation that raises leaves the error pending (exceptions R1): unwound from here,
        // the instruction's ip saved above
#define VM_RAISED() do { if (raised()) [[unlikely]] return {false, false, {}}; } while (0)
        // An instruction that would raise an E: on at the clause that cannot tell, if one takes it
#define VM_UNSEEN(E)                                                                                   \
    if (const std::uint32_t* const to_ = unseen(*fr, &snakehead::E::descriptor); to_ != nullptr) {     \
        ip = to_;                                                                                      \
        VM_NEXT;                                                                                       \
    }
#define VM_DIVISOR(zero) if (zero) [[unlikely]] { VM_UNSEEN(ZeroDivisionError) }
        // The code of one instruction, or of two or three with the same: none where the firmware is
        // built without them (op_linked)
#define VM_LABEL(name) case name: L_##name:
#define VM_CASE(name) VM_LABEL(name) if constexpr (!op_linked(name)) goto L_bad;
#define VM_CASES_2(a, b) VM_LABEL(a) VM_LABEL(b) if constexpr (!op_linked(a) && !op_linked(b)) goto L_bad;
#define VM_CASES_3(a, b, c) VM_LABEL(a) VM_LABEL(b) VM_LABEL(c) if constexpr (!op_linked(a) && !op_linked(b) && !op_linked(c)) goto L_bad;
#define VM_CASES_OF(a, b, c, macro, ...) macro
#define VM_CASES(...) VM_CASES_OF(__VA_ARGS__, VM_CASES_3, VM_CASES_2, )(__VA_ARGS__)
        VM_CASE(NOP) VM_NEXT;
        VM_CASE(MOV) R[a] = R[opB(ins)]; VM_NEXT;
        VM_CASE(LOADK) R[a] = im->consts[opBx(ins)]; VM_NEXT;
        VM_CASE(LOADI) R[a] = wi(opsBx(ins)); VM_NEXT;
        VM_CASE(LOADNIL) R[a].u = 0; VM_NEXT;
        VM_CASE(LOADB) R[a] = wi(opB(ins)); VM_NEXT;
        VM_CASE(GETG) R[a] = *im->globals[opBx(ins)]; VM_NEXT;
        VM_CASE(SETG) *im->globals[opBx(ins)] = R[a]; VM_NEXT;
        VM_CASE(ADDI) { const Word v_ = wI(iv(R[opB(ins)]) + iv(R[opC(ins)])); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(SUBI) { const Word v_ = wI(iv(R[opB(ins)]) - iv(R[opC(ins)])); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(MULI) { const Word v_ = wI(iv(R[opB(ins)]) * iv(R[opC(ins)])); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(FDIVI) { VM_DIVISOR(iv(R[opC(ins)]) == Int(0)) const Word v_ = wI(floordiv(iv(R[opB(ins)]), iv(R[opC(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(MODI) { VM_DIVISOR(iv(R[opC(ins)]) == Int(0)) const Word v_ = wI(iv(R[opB(ins)]) % iv(R[opC(ins)])); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(POWI) { const Word v_ = wI(ipow(iv(R[opB(ins)]), iv(R[opC(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(BAND) R[a] = wI(iv(R[opB(ins)]) & iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(BOR) R[a] = wI(iv(R[opB(ins)]) | iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(BXOR) R[a] = wI(iv(R[opB(ins)]) ^ iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(SHL) { const Word v_ = wI(lshift(iv(R[opB(ins)]), iv(R[opC(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(SHR) { const Word v_ = wI(rshift(iv(R[opB(ins)]), iv(R[opC(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(NEGI) { const Word v_ = wI(-iv(R[opB(ins)])); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(INVI) R[a] = wI(~iv(R[opB(ins)])); VM_NEXT;
        VM_CASE(ADDF) R[a] = wf(R[opB(ins)].f + R[opC(ins)].f); VM_NEXT;
        VM_CASE(SUBF) R[a] = wf(R[opB(ins)].f - R[opC(ins)].f); VM_NEXT;
        VM_CASE(MULF) R[a] = wf(R[opB(ins)].f * R[opC(ins)].f); VM_NEXT;
        VM_CASE(DIVF) { VM_DIVISOR(R[opC(ins)].f == 0) const Word v_ = wf(div(R[opB(ins)].f, R[opC(ins)].f)); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(FDIVF) { VM_DIVISOR(R[opC(ins)].f == 0) const Word v_ = wf(floordiv(R[opB(ins)].f, R[opC(ins)].f)); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(MODF) { VM_DIVISOR(R[opC(ins)].f == 0) const Word v_ = wf(mod(R[opB(ins)].f, R[opC(ins)].f)); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(POWF) { const Word v_ = wf(fpow(R[opB(ins)].f, R[opC(ins)].f)); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(NEGF) R[a] = wf(-R[opB(ins)].f); VM_NEXT;
        VM_CASE(I2F) { const Word v_ = wf(to_float(iv(R[opB(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(DIVI) { VM_DIVISOR(iv(R[opC(ins)]) == Int(0)) const Word v_ = wf(truediv(iv(R[opB(ins)]), iv(R[opC(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(EQI) R[a] = wi(iv(R[opB(ins)]) == iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(NEI) R[a] = wi(iv(R[opB(ins)]) != iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(LTI) R[a] = wi(iv(R[opB(ins)]) < iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(LEI) R[a] = wi(iv(R[opB(ins)]) <= iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(GTI) R[a] = wi(iv(R[opB(ins)]) > iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(GEI) R[a] = wi(iv(R[opB(ins)]) >= iv(R[opC(ins)])); VM_NEXT;
        VM_CASE(EQF) R[a] = wi(R[opB(ins)].f == R[opC(ins)].f); VM_NEXT;
        VM_CASE(NEF) R[a] = wi(R[opB(ins)].f != R[opC(ins)].f); VM_NEXT;
        VM_CASE(LTF) R[a] = wi(R[opB(ins)].f < R[opC(ins)].f); VM_NEXT;
        VM_CASE(LEF) R[a] = wi(R[opB(ins)].f <= R[opC(ins)].f); VM_NEXT;
        VM_CASE(GTF) R[a] = wi(R[opB(ins)].f > R[opC(ins)].f); VM_NEXT;
        VM_CASE(GEF) R[a] = wi(R[opB(ins)].f >= R[opC(ins)].f); VM_NEXT;
        VM_CASE(EQS) R[a] = wi(as_str(R[opB(ins)]) == as_str(R[opC(ins)])); VM_NEXT;
        VM_CASE(NES) R[a] = wi(!(as_str(R[opB(ins)]) == as_str(R[opC(ins)]))); VM_NEXT;
        VM_CASE(LTS) R[a] = wi(as_str(R[opB(ins)]) < as_str(R[opC(ins)])); VM_NEXT;
        VM_CASE(LES) R[a] = wi(as_str(R[opB(ins)]) <= as_str(R[opC(ins)])); VM_NEXT;
        VM_CASE(GTS) R[a] = wi(as_str(R[opC(ins)]) < as_str(R[opB(ins)])); VM_NEXT;
        VM_CASE(GES) R[a] = wi(as_str(R[opC(ins)]) <= as_str(R[opB(ins)])); VM_NEXT;
        VM_CASE(EQT) {
            // W type | (1 << 31) for !=: a class's own __ne__, else not == | (1 << 30) for an item of a tuple (x in t),
            // which is itself, a nan too, before == is asked (image version 33)
            const std::uint32_t w = *ip++;
            const std::uint32_t t = w & 0x3fffffffu;
            const Word x = R[opB(ins)], y = R[opC(ins)];
            bool r;
            if ((w >> 31) != 0) {
                const TypeDesc& d = im->types[t].tag == T_OPT ? im->types[im->types[t].a] : im->types[t];
                const int ne = d.tag == T_CLASS && x.p != nullptr && y.p != nullptr ? user_compare(x.p, y.p, "__ne__") : -1;
                r = ne >= 0 ? ne != 0 : !equal(x, y, im, t, true);
            } else {
                r = equal(x, y, im, t, (w >> 30 & 1) == 0);
            }
            if (raised())
                return {false, false, {}};
            R[a] = wi(r ? 1 : 0);
            break;
        }
        VM_CASE(LFIND)
            if (!op_lfind(R, ins, ip, im)) [[unlikely]]
                return {false, false, {}};
            ip++;
            break;
        VM_CASE(ORD)
            if (!op_ord(R, ins, ip, im)) [[unlikely]]
                return {false, false, {}};
            ip++;
            break;
        VM_CASE(IS) R[a] = wi(R[opB(ins)].u == R[opC(ins)].u || same_typebox(R[opB(ins)], R[opC(ins)])); VM_NEXT;
        VM_CASE(NOT) R[a] = wi(R[opB(ins)].i == 0); VM_NEXT;
        VM_CASE(JMP) ip += opsBx(ins); VM_NEXT;
        VM_CASE(JFEQI) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(iv(R[a]) == iv(R[opB(ins)]))) ip += off; VM_NEXT; }
        VM_CASE(JFEQF) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(R[a].f == R[opB(ins)].f)) ip += off; VM_NEXT; }
        VM_CASE(JFNEI) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(iv(R[a]) != iv(R[opB(ins)]))) ip += off; VM_NEXT; }
        VM_CASE(JFNEF) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(R[a].f != R[opB(ins)].f)) ip += off; VM_NEXT; }
        VM_CASE(JFLTI) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(iv(R[a]) < iv(R[opB(ins)]))) ip += off; VM_NEXT; }
        VM_CASE(JFLTF) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(R[a].f < R[opB(ins)].f)) ip += off; VM_NEXT; }
        VM_CASE(JFLEI) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(iv(R[a]) <= iv(R[opB(ins)]))) ip += off; VM_NEXT; }
        VM_CASE(JFLEF) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(R[a].f <= R[opB(ins)].f)) ip += off; VM_NEXT; }
        VM_CASE(JFGTI) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(iv(R[a]) > iv(R[opB(ins)]))) ip += off; VM_NEXT; }
        VM_CASE(JFGTF) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(R[a].f > R[opB(ins)].f)) ip += off; VM_NEXT; }
        VM_CASE(JFGEI) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(iv(R[a]) >= iv(R[opB(ins)]))) ip += off; VM_NEXT; }
        VM_CASE(JFGEF) { const std::int32_t off = static_cast<std::int32_t>(*ip++); if (!(R[a].f >= R[opB(ins)].f)) ip += off; VM_NEXT; }
        VM_CASES(FORLT, FORGT) {
            // a range() loop's step and back edge (with LOOP's check for an interrupt)
            [[maybe_unused]] const std::uint32_t* const at = ip - 1;
            const std::int32_t off = static_cast<std::int32_t>(*ip++);
            const Int i = iv(R[a]) + iv(R[opC(ins)]);
            R[a] = wI(i);
            if ((ins & 0xff) == FORLT ? i < iv(R[opB(ins)]) : i > iv(R[opB(ins)])) {
                ip += off;
                VM_ROUND(at);
                VM_JIT_HERE();
                gc_point();
                if (snakehead::detail::interrupt_state.load(std::memory_order_relaxed) != 0) [[unlikely]]
                    if (!snakehead::detail::safepoint_slow())
                        return {false, false, {}};
            }
            VM_NEXT;
        }
        VM_CASE(LOOP) {
            [[maybe_unused]] const std::uint32_t* const at = ip - 1;
            ip += opsBx(ins);
            VM_ROUND(at);
            VM_JIT_HERE();
            gc_point();
            if (snakehead::detail::interrupt_state.load(std::memory_order_relaxed) != 0) [[unlikely]]
                if (!snakehead::detail::safepoint_slow())
                    return {false, false, {}};
            VM_NEXT;
        }
        VM_CASE(JT)
            if (R[a].i != 0)
                ip += opsBx(ins);
            VM_NEXT;
        VM_CASE(JF)
            if (R[a].i == 0)
                ip += opsBx(ins);
            VM_NEXT;
        VM_CASES(CALL, CALLV) {
            const std::uint32_t w = *ip++;
            const Func* f = (ins & 0xff) == CALL ? im->funcrefs[w] : class_of(R[a].p)->vtable[w];
            fr->ip = ip;
            if (!push_frame(f, R + a, static_cast<std::uint16_t>(a)))
                return {false, false, {}};
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = fr->base;
            im = f->image;
            VM_CALLED();
            VM_JIT_HERE();
            VM_NEXT;
        }
        VM_CASE(CALLM) {
            // a method of a Protocol's value: its class's by name (a cache by instruction and class)
            const std::uint32_t w = *ip++;
            const Func* f = method_by_name(R[a].p, ip, im->consts[w]);
            fr->ip = ip;
            if (f == nullptr || !push_frame(f, R + a, static_cast<std::uint16_t>(a)))
                return {false, false, {}};
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = fr->base;
            im = f->image;
            VM_CALLED();
            VM_JIT_HERE();
            VM_NEXT;
        }
        VM_CASE(CMPIF) { const std::uint32_t w = *ip++; R[a] = wi(compare_mixed(R[opB(ins)], R[opC(ins)], w) ? 1 : 0); } VM_NEXT;
        VM_CASE(NOTNONE)
            // a field narrowed by `is not None`, None again by now: CPython's error for the use
            if (R[a].p == nullptr) {
                std::string text = as_str(im->consts[*ip]).text();
                const std::size_t bar = text.find('|');
                switch (opB(ins)) {
                case 1: snakehead::detail::raise_no_attribute(nullptr, text.c_str()); break;
                case 2: snakehead::detail::raise_none_store(text.c_str()); break;
                case 3: snakehead::detail::raise_none_used(text.c_str()); break;
                case 4: snakehead::detail::raise_none_used(nullptr); break;
                default:
                    text[bar] = '\0';
                    snakehead::detail::raise_narrowed_type(snakehead::detail::NarrowForm::narrowed, text.c_str(),
                                                           text.c_str() + bar + 1, nullptr, 0, "NoneType");
                }
                return {false, false, {}};
            }
            ip++;
            break;
        VM_CASE(FUNC) {
            // R[A] = the function W with the captures R[B], ..., R[B+C-1]
            const Func* f = im->funcrefs[*ip++];
            const std::uint32_t b = opB(ins), n = opC(ins);
            if (n == 0 && b == 1) {   // a module's function
                R[a] = wp(function_value(f));
                break;
            }
            FnObj* o = new_fn(f, nullptr, n);
            for (std::uint32_t i = 0; i < n; i++)
                shade_word(o->caps()[i] = R[b + i]);
            R[a] = wp(o);
            break;
        }
        VM_CASES(BIND, BINDV) {
            // R[A] = R[B].m: the method W (BINDV: its vtable slot W) bound to the object
            const std::uint32_t w = *ip++;
            Object* self = R[opB(ins)].p;
            const Func* f = (ins & 0xff) == BIND ? im->funcrefs[w] : class_of(self)->vtable[w];
            R[a] = wp(new_fn(f, self, 0));
            break;
        }
        VM_CASE(CALLF) {
            // R[A] = R[A](R[A+1], ..., R[A+B])
            auto* o = static_cast<FnObj*>(R[a].p);
            const Func* f = o->fn;
            Word* base = R + a + 1;
            if (o->self_ != nullptr) {   // the object is the first argument, where the value was
                base = R + a;
                R[a] = wp(o->self_);
            }
            fr->ip = ip;
            if (!push_frame(f, base, static_cast<std::uint16_t>(a)))
                return {false, false, {}};
            for (std::uint32_t i = 0; i < o->ncap; i++)
                base[f->nparams + i] = o->caps()[i];
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = fr->base;
            im = f->image;
            VM_CALLED();
            VM_JIT_HERE();
            VM_NEXT;
        }
        VM_CASE(CALLN) {
            const std::uint32_t w = *ip++;
            Word out;
            out.u = 0;
            const Image* const outer = native_image;   // (a callback's natives may run inside: restored)
            native_image = im;
            im->natives[w](R + a, opB(ins), &out);
            native_image = outer;
            if (raised())
                return {false, false, {}};
            R[a] = out;
            VM_NEXT;
        }
        VM_CASES(RET, RET0) {
            Word v;
            v.u = 0;
            if ((ins & 0xff) == RET)
                v = R[a];
            const int done = nframes - 1;
            GenObj* const g = frames[done].gen;
            const ResumeMode mode = frames[done].mode;
            if (g != nullptr) {
                gen_left(g);
                finish_gen(g);
            }
            nframes -= 1;
            if (done == stop)
                return {true, false, v};
            const std::uint16_t ret = frames[done].ret;
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = fr->base;
            im = fr->fn->image;
            VM_JIT_HERE();
            if (g == nullptr || mode == M_FOR || mode == M_FORANY) {
#if SNAKEHEAD_VM_JIT
                if (mode == M_OPER || mode == M_OPERIN) [[unlikely]] {   // (a frame of compiled code's: h_oper)
                    fr->ip = ip - 2;   // the DYN or the DYN2
                    jit::operated(R, fr->ip, frames[done].fn, mode, v);
                    if (raised())
                        return {false, false, {}};
                } else
#endif
                R[ret] = mode == M_BOXRET ? box_dynamic(v, frames[done].fn->image, frames[done].fn->rtype - 1) : v;
                if (raised()) [[unlikely]] {   // (a typed dict that no Any holds)
                    fr->ip = ip - 2;   // the DYN
                    return {false, false, {}};
                }
                if (g != nullptr)
                    R[ret + 1] = wi(1);
                // between frames, as the C++ path (every 64th return, to keep calls cheap): a
                // collection once a quarter of the arena was allocated (with room left to
                // close what it hands over), and the dropped generators handed over closed here
                if ((++return_count & 63) == 0) [[unlikely]] {
#if defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_MINI_STEPS)
                    if (!snakehead::heap::held())
                        (void)snakehead::gc::collect_step();
#else
                    gc_point();
#endif
                    if (snakehead::gc::kept_count() != 0) {
                        fr->ip = ip;
                        close_dropped_now();
                    }
                    snakehead::detail::run_cleanups(false);   // (the files let go of, closed)
#if SNAKEHEAD_VM_RECORD
                    if constexpr (how == 0)
                        if ((return_count & (record::returns_between - 1)) == 0 && record::on) {
                            record::opens(record::returns_between);
                            VM_LEAVE();
                        }
#endif
                }
            } else if (mode == M_CLOSE || mode == M_DROP) {
                R[ret].u = 0;
            } else {
                // a generator's end, to next(), send() or throw(): StopIteration, its value the
                // generator's return value (none for None), as CPython's
                fr->ip = ip - 2;   // the RESUME
                StopIteration* const stop_exc = make<StopIteration>();
                const std::uint32_t gt = g->fn->gtype;
                if (gt != 0 && g->fn->image->types[gt - 1].tag != T_NONE) {
                    const Word boxed = box_as(v, g->fn->image, gt - 1);
                    if (boxed.u != 0) {   // (an Optional's None: no value)
                        tuple_of<snakehead::Any> args;
                        args.append(argument_over(boxed));
                        stop_exc->set_args(static_cast<Object*>(args.object()));
                    }
                }
                snakehead::raise(stop_exc);
                return {false, false, {}};
            }
            VM_NEXT;
        }
        VM_CASE(GEN) {
            // a generator function's call: its frame (the arguments) into a new generator, the
            // call's result; the body runs when it is resumed
            GenObj* g = new_gen(fr->fn);
            std::memcpy(static_cast<void*>(g->regs()), R, fr->fn->nregs * sizeof(Word));
            g->pc = static_cast<std::uint32_t>(ip - fr->fn->code);
            const int done = nframes - 1;
            nframes -= 1;
            if (done == stop)
                return {true, false, wp(g)};
            const std::uint16_t ret = frames[done].ret;
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = fr->base;
            im = fr->fn->image;
            VM_JIT_HERE();
            R[ret] = wp(g);
            VM_NEXT;
        }
        VM_CASE(YIELD) {
            GenObj* g = fr->gen;
            if (g == nullptr)
                vm_fatal("the register VM met a yield outside a generator");
            const Word v = R[a];
            suspend_gen(g, R, static_cast<std::uint32_t>(ip - fr->fn->code));
            g->send_reg = opC(ins) != 0 ? static_cast<std::uint16_t>(opB(ins)) : 0xffff;
            gen_left(g);
            const ResumeMode mode = fr->mode;
            const std::uint16_t ret = fr->ret;
            const int done = nframes - 1;
            nframes -= 1;
            if (done == stop)
                return {true, false, v};
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = fr->base;
            im = fr->fn->image;
            VM_JIT_HERE();
            if (mode == M_CLOSE) {
                fr->ip = ip - 2;   // the RESUME
                raise_text<RuntimeError>("generator ignored GeneratorExit");
                return {false, false, {}};
            }
            if (mode == M_DROP) {
                finish_gen(g);
                snakehead::detail::close_ignored(g->fn->qualname.data(), nullptr);
                R[ret].u = 0;
                break;
            }
            R[ret] = mode == M_FORANY && g->fn->ytype != 0 ? box_dynamic(v, g->fn->image, g->fn->ytype - 1) : v;
            if (raised()) [[unlikely]] {
                fr->ip = ip - 2;   // the RESUME
                return {false, false, {}};
            }
            if (mode == M_FOR || mode == M_FORANY)
                R[ret + 1] = wi(0);
            VM_NEXT;
        }
        VM_CASE(RESUME) {
            // (bit 7: yield from passing on what its own resumption sent, None or not)
            const std::uint32_t mode_word = *ip++;
            auto mode = static_cast<ResumeMode>(mode_word & 0x7f);
            Object* const resumed = R[opB(ins)].p;
            if (is_dyniter_type(resumed->type)) {
                // a for loop of dynamic code: a list, str or dict walked by index here, or a
                // generator resumed below with its values boxed
                auto* it = static_cast<DynIter*>(resumed);
                if (mode == M_DROP || mode == M_CLOSE) {
                    if (it->kind != DI_GEN) {
                        R[a].u = 0;
                        break;
                    }
                } else if (it->kind == DI_SEQ && !it->back && it->index >= 0 && it->src.p->type == &ListObject<Word>::gc_type) {
                    const auto& items = static_cast<ListObject<Word>*>(it->src.p)->items;
                    if (static_cast<std::size_t>(it->index) < items.size()) {
                        R[a] = items[static_cast<std::size_t>(it->index++)];
                        R[a + 1] = wi(0);
                    } else {
                        it->index = -1;   // (it stays ended)
                        R[a].u = 0;
                        R[a + 1] = wi(1);
                    }
                    break;
                } else if (it->kind != DI_GEN) {   // a list by index, or enumerate's and zip's iterators
                    Word x;
                    if ((mode_word & 0x200) != 0 ? step_apart(it, &x) : dyn_step(it, &x)) {
                        R[a] = x;
                        R[a + 1] = wi(0);
                    } else {
                        VM_RAISED();
                        R[a].u = 0;
                        R[a + 1] = wi(1);
                    }
                    break;
                } else {
                    mode = M_FORANY;
                }
            }
            auto* g = static_cast<GenObj*>(is_dyniter_type(resumed->type) ? static_cast<DynIter*>(resumed)->src.p : resumed);
            Word sent = R[opC(ins)];
            if ((mode_word & 0x100) != 0 && mode == M_FOR && sent.u != 0 && converts_sent(g)) [[unlikely]] {   // (an Any into another type)
                sent = sent_as(g, sent);
                VM_RAISED();
            }
            if ((mode == M_CLOSE || mode == M_FORTHROW) && g->fn->name.starts_with('$')) [[unlikely]] {
                // yield from a built-in iterator (iter(), map(), zip()...: the compiler's own), which has no close() or throw(): it goes on
                if (mode == M_CLOSE) {
                    R[a].u = 0;
                    break;
                }
                snakehead::raise(static_cast<BaseException*>(sent.p));
                return {false, false, {}};
            }
            const bool throwing = mode == M_THROW || mode == M_FORTHROW;
            if (mode == M_FORTHROW)
                mode = M_FOR;   // (its outcome's)
            if (g->state == G_RUNNING) {
                if (mode == M_DROP) {   // a loop over it inside itself: left alone
                    R[a].u = 0;
                    break;
                }
                snakehead::detail::already_executing();
                return {false, false, {}};
            }
            const bool closing = mode == M_CLOSE || mode == M_DROP;
            if (g->state == G_FINISHED || (g->state == G_CREATED && (throwing || closing))) {
                if (g->state != G_FINISHED)
                    finish_gen(g);
                if ((mode == M_FOR || mode == M_FORANY) && !throwing) {
                    R[a].u = 0;
                    R[a + 1] = wi(1);
                } else if (closing) {
                    R[a].u = 0;
                } else if (throwing) {
                    // into one not started or finished: e with no context of the resumer's
                    BaseException* const h = ctx().handling;
                    ctx().handling = nullptr;
                    snakehead::raise(static_cast<BaseException*>(sent.p));
                    ctx().handling = h;
                    return {false, false, {}};
                } else {
                    snakehead::raise(make<StopIteration>());
                    return {false, false, {}};
                }
                break;
            }
            if (g->state == G_CREATED && mode == M_SEND && sent.u != 0) {
                raise_text<TypeError>("can't send non-None value to a just-started generator");
                return {false, false, {}};
            }
            Word* base = R + fr->fn->nregs;   // above the resumer's registers
            if (too_deep(g->fn) || base + g->nregs > regs + SNAKEHEAD_VM_REGISTERS) {
                raise_recursion();
                return {false, false, {}};
            }
            std::memcpy(static_cast<void*>(base), g->regs(), g->nregs * sizeof(Word));
            if (g->state == G_SUSPENDED && g->send_reg != 0xffff)
                base[g->send_reg] = sent;   // x = yield v: what send() passed (None for next())
            g->resumed_none = (mode_word & 0x80) != 0 ? fr->gen == nullptr || fr->gen->resumed_none : mode != M_SEND;
            if (base + g->nregs > regs_used)
                regs_used = base + g->nregs;
            const bool started = g->state == G_SUSPENDED;
            g->state = G_RUNNING;
            gen_resumed(g);
            fr->ip = ip;
            frames[nframes++] = Frame{g->fn, g->fn->code + g->pc, base, static_cast<std::uint16_t>(a), mode, g};
            fr = &frames[nframes - 1];
            ip = fr->ip;
            R = base;
            im = g->fn->image;
            VM_JIT_HERE();
            if (throwing || closing) {
                fr->ip = ip - 1;   // its YIELD: the handlers around the yield see the exception
                // its context is what the generator handles where it is suspended, never the
                // resumer's (CPython's _PyErr_ChainStackItem; the C++ path's throw_into)
                BaseException* const h = ctx().handling;
                ctx().handling = started ? g->exc : nullptr;
                snakehead::raise(throwing ? static_cast<BaseException*>(sent.p) : make<GeneratorExit>());
                ctx().handling = h;
                return {false, false, {}};
            }
            VM_NEXT;
        }
        VM_CASE(NEW) {
            const ClassRef& c = im->classrefs[opBx(ins)];
            R[a] = wp(new_object(c.vc));
            VM_NEXT;
        }
        VM_CASE(GETF) R[a] = fields_of(R[opB(ins)].p)[opC(ins)]; VM_NEXT;
        VM_CASE(SETF) shade_word(fields_of(R[a].p)[opB(ins)] = R[opC(ins)]); VM_NEXT;
        VM_CASE(SETFS) {
            Object* o = R[a].p;
            shade_word(fields_of(o)[opB(ins)] = R[opC(ins)]);
            record_set(o, opB(ins));
            break;
        }
        VM_CASE(GETFC) {
            Object* o = R[opB(ins)].p;
            Word v;
            if (!read_field(o, opC(ins), &v))
                snakehead::detail::raise_no_attribute(o, class_of(o)->fields[opC(ins)].data());
            VM_RAISED();
            R[a] = v;
            break;
        }
        VM_CASE(NEWLIST) {
            const std::uint32_t b = opB(ins), n = opC(ins);
            Object* l = new_list(*ip++, n);
            if (l->type == &ListObject<Word>::gc_type && n != 0) {
                auto& items = static_cast<ListObject<Word>*>(l)->items;
                items.insert(items.end(), R + b, R + b + n);
            } else {
                for (std::uint32_t i = 0; i < n; i++)
                    list_append(l, R[b + i]);
            }
            R[a] = wp(l);
            break;
        }
#if SNAKEHEAD_VM_BORDER   // (a list that code without a test takes for one of Words may be the program's by now)
#define SH_SHARED_LIST(T, o, ...)                    \
    if constexpr (std::is_same_v<T, Word>)           \
        if (is_shared_list(o)) [[unlikely]] {        \
            __VA_ARGS__;                             \
            VM_RAISED();                             \
            break;                                   \
        }
#else
#define SH_SHARED_LIST(T, o, ...)
#endif
#define SH_LIST_OPS(SUFFIX, T)                                                                         \
    VM_CASE(LGET##SUFFIX) {                                                                            \
        SH_SHARED_LIST(T, R[opB(ins)].p, const Word s_ = list_get_checked(R[opB(ins)].p, iv(R[opC(ins)])); if (!raised()) R[a] = s_) \
        T v_ = snakehead::unfilled<T>();                                                               \
        if (!snakehead::detail::in_reach(iv(R[opC(ins)]), list_at<T>(R[opB(ins)].p).size().value())) [[unlikely]] { \
            VM_UNSEEN(IndexError)                                                                      \
        }                                                                                              \
        if (!list_at<T>(R[opB(ins)].p).item(iv(R[opC(ins)]), v_)) [[unlikely]]                         \
            return {false, false, {}};                                                                        \
        R[a] = to_w(v_);                                                                               \
        break;                                                                                         \
    }                                                                                                  \
    VM_CASE(LSET##SUFFIX)                                                                              \
        SH_SHARED_LIST(T, R[a].p, list_set_checked(R[a].p, iv(R[opB(ins)]), R[opC(ins)]))              \
        if (!list_at<T>(R[a].p).put(iv(R[opB(ins)]), from_w<T>(R[opC(ins)]))) [[unlikely]]             \
            return {false, false, {}};                                                                        \
        break;                                                                                         \
    VM_CASE(LAPPEND##SUFFIX)                                                                           \
        SH_SHARED_LIST(T, R[a].p, list_append(R[a].p, R[opB(ins)]))                                    \
        list_at<T>(R[a].p).append(from_w<T>(R[opB(ins)]));                        \
        if constexpr (snakehead::detail::Lendable<T>)                                                  \
            VM_RAISED();                                                                               \
        break;
        SH_LIST_OPS(, Word)
        SH_LIST_OPS(I, Int)
        SH_LIST_OPS(F, double)
        SH_LIST_OPS(B, bool)
        SH_LIST_OPS(R, Object*)
#undef SH_LIST_OPS
#undef SH_SHARED_LIST
        VM_CASE(FIX) R[a] = wi(fixed_op(static_cast<std::int64_t>(iv(R[opB(ins)]).low_bits()), static_cast<std::int64_t>(iv(R[opC(ins)]).low_bits()), *ip)); ip++; VM_NEXT;
        // a list of any kind, found from its object (a fixed-width type's at its width)
        VM_CASE(LGETV) if ((*ip & any_list) != 0) { if (!item_of_any(R[opB(ins)], iv(R[opC(ins)]), im, *ip & ~any_list, &R[a])) return {false, false, {}}; ip++; } else { if (!snakehead::detail::in_reach(iv(R[opC(ins)]), own_list_size(R[opB(ins)].p))) [[unlikely]] { VM_UNSEEN(IndexError) } const Word v_ = list_get_checked(R[opB(ins)].p, iv(R[opC(ins)])); VM_RAISED(); R[a] = v_; ip++; } VM_NEXT;
        VM_CASE(LSETV) if ((*ip & any_list) != 0) (void)set_item_of_any(R[a], iv(R[opB(ins)]), R[opC(ins)], im, *ip & ~any_list); else list_set_checked(R[a].p, iv(R[opB(ins)]), R[opC(ins)]); VM_RAISED(); ip++; VM_NEXT;
        VM_CASE(LAPPENDV) list_append(R[a].p, R[opB(ins)]); VM_RAISED(); ip++; VM_NEXT;
        VM_CASE(LLEN) R[a] = wi(own_list_size(R[opB(ins)].p)); VM_NEXT;
        VM_CASE(LIN)
            if (!op_lin(R, ins, ip, im)) [[unlikely]]
                return {false, false, {}};
            ip++;
            break;
        VM_CASE(LSLICE)
            R[a] = wp(visit_own_list(R[opB(ins)].p, [&](auto l) -> Object* {
                return l.slice(iv(R[opC(ins)]), iv(R[opC(ins) + 1])).object();
            }));
            break;
        VM_CASE(NEWDICT)
            // (B: 1 for str keys, and 2 or 4 for a display's table of 16 or 32 slots)
            R[a] = wp((opB(ins) & 1) != 0 ? new_dict_of<str>(static_cast<int>(opC(ins)) - 1, opB(ins) >> 1)
                                          : new_dict_of<Int>(static_cast<int>(opC(ins)) - 1, opB(ins) >> 1));
            break;
        VM_CASE(DGET) {
            Object* d = R[opB(ins)].p;
            Word v_;
            if (!(is_dict_s(d) ? dict<str, Word>::of_object(static_cast<VDictS*>(d)).found(as_str(R[opC(ins)]), v_)
                : is_a_dict(d) ? dict<AnyKey, Word>::of_object(static_cast<VDictA*>(d)).item(AnyKey{R[opC(ins)]}, v_)
                               : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).found(iv(R[opC(ins)]), v_))) [[unlikely]] {
                VM_RAISED();
                VM_UNSEEN(KeyError)
                if (is_dict_s(d))
                    snakehead::detail::raise_key_of(as_str(R[opC(ins)]));
                else
                    snakehead::detail::raise_key_of(iv(R[opC(ins)]));
                return {false, false, {}};
            }
            R[a] = v_;
            VM_NEXT;
        }
        VM_CASE(DSET) {
            Object* d = R[a].p;
            if (is_dict_s(d))
                dict<str, Word>::of_object(static_cast<VDictS*>(d)).set(as_str(R[opB(ins)]), R[opC(ins)]);
            else if (is_a_dict(d))
                StrsOfA{dict<AnyKey, Word>::of_object(static_cast<VDictA*>(d))}.set(as_str(R[opB(ins)]), R[opC(ins)]);
            else
                dict<Int, Word>::of_object(static_cast<VDictI*>(d)).set(iv(R[opB(ins)]), R[opC(ins)]);
            VM_NEXT;
        }
        VM_CASE(DIN) {
            Object* d = R[opC(ins)].p;
            R[a] = wi(has_strs(d) ? with_strs(d, [&](auto o) { return o.contains(as_str(R[opB(ins)])); })
                                   : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).contains(iv(R[opB(ins)])));
            VM_NEXT;
        }
        VM_CASE(DLEN) {
            Object* d = R[opB(ins)].p;
            R[a] = wi(is_dict_s(d) ? dict<str, Word>::of_object(static_cast<VDictS*>(d)).size().value()
                      : is_a_dict(d) ? static_cast<VDictA*>(d)->table.used
                                   : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).size().value());
            break;
        }
        VM_CASE(DDEL)
            if (!op_ddel(R, ins, ip, im)) [[unlikely]]
                return {false, false, {}};
            break;
        VM_CASES(DKEYS, DVALUES, DITEMS)
            if (!op_dlist(R, ins, ip, im)) [[unlikely]]
                return {false, false, {}};
            if ((ins & 0xff) == DITEMS)
                ip++;
            break;
        VM_CASE(NEWTUP) {
            const std::uint32_t b = opB(ins), n = opC(ins);
            Object* t = new_tuple(n, tref_of(im, *ip++));
            for (std::uint32_t i = 0; i < n; i++)
                shade_word(fields_of(t)[i] = R[b + i]);
            R[a] = wp(t);
            VM_NEXT;
        }
        VM_CASE(TGET) R[a] = fields_of(R[opB(ins)].p)[opC(ins)]; VM_NEXT;
        VM_CASE(STRLEN) R[a] = wi(as_str(R[opB(ins)]).size().value()); VM_NEXT;
        VM_CASE(SGET) {
            str v_ = snakehead::unfilled<str>();
            if (!snakehead::detail::in_reach(iv(R[opC(ins)]), as_str(R[opB(ins)]).size().value())) [[unlikely]] {
                VM_UNSEEN(IndexError)
            }
            if (!as_str(R[opB(ins)]).item(iv(R[opC(ins)]), v_)) [[unlikely]]
                return {false, false, {}};
            R[a] = of_str(v_);
            VM_NEXT;
        }
        VM_CASE(CONCAT) R[a] = of_str(as_str(R[opB(ins)]) + as_str(R[opC(ins)])); VM_NEXT;
        VM_CASE(APPEND) { const Word v_ = str_append(R[a], R[opB(ins)], R[opC(ins)]); R[a] = v_; } VM_NEXT;
        VM_CASE(SHARE) str_share(R[a], R[opB(ins)]); VM_NEXT;
        VM_CASE(STRMUL) { const Word v_ = of_str(as_str(R[opB(ins)]) * iv(R[opC(ins)])); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(SLICE) R[a] = of_str(as_str(R[opB(ins)]).slice(iv(R[opC(ins)]), iv(R[opC(ins) + 1]))); VM_NEXT;
        VM_CASE(SIN) R[a] = wi(as_str(R[opC(ins)]).contains(as_str(R[opB(ins)]))); VM_NEXT;
        VM_CASE(JOIN) {
            std::string s;
            const std::uint32_t b = opB(ins), n = opC(ins);
            for (std::uint32_t i = 0; i < n; i++)
                s += as_str(R[b + i]).view();
            R[a] = of_str(str(std::string_view(s)));
            break;
        }
        VM_CASES(TOSTR, REPR) {
            const std::uint32_t t = *ip++;
            const bool s = (ins & 0xff) == TOSTR;
            if (s && im->types[t].tag == T_STR) {
                R[a] = R[opB(ins)];
                break;
            }
            const std::string text = text_of(R[opB(ins)], im, t, s);
            if (raised()) {
                if (s && opB(ins) == a)
                    print_before(R, a, ip);
                return {false, false, {}};
            }
            R[a] = of_str(str(std::string_view(text)));
            break;
        }
        VM_CASE(FIXED) R[a] = of_str(str(std::string_view(fixed(R[opB(ins)].f, static_cast<int>(opC(ins)))))); VM_NEXT;
        VM_CASE(PRINT) {
            const std::uint32_t n = opB(ins), flags = opC(ins);
            const Stream stream = (flags & 1) != 0 ? Stream::err : Stream::out;
            const std::string sep = (flags & 2) != 0 ? as_str_text(R[a + n]) : std::string(" ");
            const std::string end = (flags & 2) != 0 ? as_str_text(R[a + n + 1]) : std::string("\n");
            std::string line;
            for (std::uint32_t i = 0; i < n; i++) {
                if ((i > 0 && !print_piece(stream, line, sep)) || !print_piece(stream, line, as_str_text(R[a + i]))) [[unlikely]]
                    return {false, false, {}};
            }
            if (end == "\n" && (flags & 2) == 0)
                write_line(stream, line);
            else {
                if (!print_piece(stream, line, end)) [[unlikely]]
                    return {false, false, {}};
                write_text(stream, line);
            }
            break;
        }
        VM_CASE(TRUTH) { const bool v_ = truth(R[opB(ins)], im, *ip++); VM_RAISED(); R[a] = wi(v_); } VM_NEXT;
        VM_CASES(RAISE, RERAISE) {
            auto* e = static_cast<BaseException*>(R[a].p);
            if ((ins & 0xff) == RAISE)
                snakehead::raise(e);
            else
                snakehead::detail::repend(e);
            return {false, false, {}};
        }
        VM_CASE(NEWEXC) {
            const ClassRef& c = im->classrefs[*ip++];
            BaseException* e = nullptr;
            if (c.vc != nullptr)
                e = static_cast<BaseException*>(new_object(c.vc));
            else
                e = c.make();
            if (opC(ins) != 0)
                set_str_args(e, as_str(R[opB(ins)]));
            R[a] = wp(e);
            break;
        }
        VM_CASE(EXCSTR) {
            const std::string text = exc_text(static_cast<BaseException*>(R[opB(ins)].p));
            VM_RAISED();
            R[a] = of_str(str(std::string_view(text)));
            break;
        }
        VM_CASE(F2I) { const Word v_ = wI(to_int(R[opB(ins)].f)); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(PARSEI) { const Word v_ = wI(parse_int(as_str(R[opB(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(PARSEF) { const Word v_ = wf(parse_float(as_str(R[opB(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(ABSI) { const Word v_ = wI(abs_int(iv(R[opB(ins)]))); VM_RAISED(); R[a] = v_; } VM_NEXT;
        VM_CASE(ABSF) R[a] = wf(std::fabs(R[opB(ins)].f)); VM_NEXT;
        VM_CASE(BOX) {
            const std::uint32_t t = *ip++;
            if (im->types[t].tag == T_INT) {
                R[a] = box_int(iv(R[opB(ins)]));
                break;
            }
            const Word v_ = opC(ins) == 2 ? box_field(R[opB(ins)], im, t) : box_as(R[opB(ins)], im, t, opC(ins) != 0);   // (2: a list, by reference)
            VM_RAISED();
            R[a] = v_;
            VM_NEXT;
        }
        VM_CASE(ANYIS) {
            const std::uint32_t what = *ip++;
            const bool v_ = opC(ins) == 2 ? is_type(R[opB(ins)], im, what) : any_isinstance(R[opB(ins)], im, (opC(ins) & 1) != 0, what);
            VM_RAISED();
            R[a] = wi(v_ ? 1 : 0);
            break;
        }
        VM_CASE(DYN)
        VM_CASE(QDYN) {
            std::uint32_t w = *ip++;
            QSlot* q = nullptr;
            if ((ins & 0xff) == QDYN) {
                q = im->qslots[w];
                w = q->w;
                if (const Word x = R[opB(ins)]; anyw::is_ref(x) && class_of(x.p) == q->field.c) {
                    const FieldEntry& e = q->field;
                    if (e.at >= 0) {
                        if (opC(ins) == 1) {
                            R[a] = word_at(x.p, e.at);
                        } else {
                            shade_word(word_at(x.p, e.at) = R[opB(ins) + 1]);
                            R[a].u = 0;
                        }
                        break;
                    }
                    if (e.global != nullptr && (e.own < 0 || word_at(x.p, e.own).p == nullptr) && !binds(*e.global)) {
                        R[a] = *e.global;
                        break;
                    }
                }
            } else if (SNAKEHEAD_VM_QUICKEN && quickens(static_cast<DOp>(w & 0xff))) {
                q = quicken(const_cast<Image*>(im), ip - 2, w);
            }
            const auto op = by_module(static_cast<DOp>(w & 0xff), R + opB(ins), im, &w);
            if (op == DOp::GetAttr || op == DOp::SetAttr) {
                const VClass* c = script_class(R[opB(ins)]);
                if (c != nullptr && dyn_attr_fast(op, R + opB(ins), const_name(im, w >> 8),
                                                  q != nullptr ? &q->field : entry_at<FieldEntry>(ip, c), &R[a])) {
                    VM_RAISED();
                    break;
                }
            } else if (op == DOp::GetItem) {
                if (dyn_item_fast(R + opB(ins), &R[a]))
                    break;
            } else if (op == DOp::SetItem) {
                if (dyn_setitem_fast(R + opB(ins))) {
                    R[a] = wp(nullptr);
                    break;
                }
            } else if (op == DOp::CallMethod || op == DOp::Call) {
                // a call pushed here, as a typed call's frame (no C++ recursion): its arguments
                // converted in their window, its result boxed by RET (M_BOXRET)
                std::uint32_t skip;
                bool fn_value;
                std::uint8_t flags;
                Word* const x = R + opB(ins);
                MethodEntry* e = q != nullptr && op == DOp::CallMethod ? &q->method
                                 : op == DOp::CallMethod && SNAKEHEAD_VM_CACHES ? entry_at<MethodEntry>(ip, script_class(x[0])) : nullptr;
                const Func* f = dyn_direct(op, x, opC(ins), im, w, e, &skip, &fn_value, &flags);
                FnObj* const o = f != nullptr && fn_value ? static_cast<FnObj*>(x[0].p) : nullptr;
                // (a bound method's object first, where the value was)
                Word* const base = o != nullptr && o->self_ == nullptr ? x + 1 : x;
                // (the defaults after the arguments given: room for them, and a root)
                if (f != nullptr && (flags & D_FILL) != 0 && base + f->nparams > regs + SNAKEHEAD_VM_REGISTERS)
                    f = nullptr;
                if (f != nullptr) {
                    if (o != nullptr && o->self_ != nullptr)
                        shade_word(x[0] = wp(o->self_));
                    if ((flags & D_FILL) != 0) {
                        const std::uint32_t given = fn_value ? opC(ins) - 1 + skip : opC(ins);
                        if (base + f->nparams > regs_used)
                            regs_used = base + f->nparams;
                        for (std::uint32_t i = given; i < f->nparams; i++)
                            base[i].u = 0;
                        for (std::uint32_t i = given; i < f->nparams; i++)
                            base[i] = default_word(f->params[i], f->image);
                        VM_RAISED();
                    }
                    if ((flags & D_CONVERT) != 0)
                        for (std::uint32_t i = skip; i < f->nparams; i++) {
                            if (f->image->types[f->ptypes[i] - 1].any_value())
                                continue;
                            const Word v_ = dyn_convert(base[i], f->image, f->ptypes[i] - 1, nullptr, lent_to(f, i));
                            VM_RAISED();
                            base[i] = v_;
                        }
                    fr->ip = ip;
                    if (!push_frame(f, base, static_cast<std::uint16_t>(a), (flags & D_BOX) != 0 ? M_BOXRET : M_NEXT))
                        return {false, false, {}};
                    if (o != nullptr)
                        for (std::uint32_t i = 0; i < o->ncap; i++)
                            base[f->nparams + i] = o->caps()[i];
                    fr = &frames[nframes - 1];
                    ip = fr->ip;
                    R = fr->base;
                    im = f->image;
                    VM_CALLED();
                    VM_JIT_HERE();
                    break;
                }
                // with keywords: bound here, and the frame pushed here too
                Word* kbase;
                FnObj* kfn;
                bool kbox;
                if (const Func* g = dyn_bind_kw(op, x, opC(ins), im, w, &kbase, &kfn, &kbox)) {
                    fr->ip = ip;
                    if (!push_frame(g, kbase, static_cast<std::uint16_t>(a), kbox ? M_BOXRET : M_NEXT))
                        return {false, false, {}};
                    if (kfn != nullptr)
                        for (std::uint32_t i = 0; i < kfn->ncap; i++)
                            kbase[g->nparams + i] = kfn->caps()[i];
                    fr = &frames[nframes - 1];
                    ip = fr->ip;
                    R = fr->base;
                    im = g->image;
                    VM_CALLED();
                    VM_JIT_HERE();
                    break;
                }
                VM_RAISED();
            } else if (dyn_fast(op, R + opB(ins), &R[a])) {
                break;
            }
            const Word v_ = dyn_exec(op, const_name(im, w >> 8), R + opB(ins), opC(ins));
            VM_RAISED();
            R[a] = v_;
            VM_NEXT;
        }
        VM_CASE(DYN2) {
            const std::uint32_t w = *ip++;
            const auto op = static_cast<DOp>(w & 0xff);
            if (dyn_ints(op, R[opB(ins)], R[opC(ins)], &R[a]))
                break;
            Word x[2] = {R[opB(ins)], R[opC(ins)]};
            if (dyn_fast(op, x, &R[a]) || dyn_strs(op, x[0], x[1], &R[a]))
                break;
#if SNAKEHEAD_VM_CACHES
            if (op == DOp::SetAttr && anyw::is_ref(x[0])) {
                const VClass* const c = class_of(x[0].p);
                if (const auto& k = keyed_entry<FieldEntry>(ip, c); k.at == ip && k.e.c == c && k.e.at >= 0) {
                    shade_word(word_at(x[0].p, k.e.at) = x[1]);
                    R[a].u = 0;
                    break;
                }
            }
#endif
            if (op == DOp::GetItem && dyn_item_fast(x, &R[a]))
                break;
            if (op == DOp::SetAttr && dyn_attr_fast(op, x, const_name(im, w >> 8), entry_at<FieldEntry>(ip, script_class(x[0])), &R[a])) {
                VM_RAISED();
                break;
            }
            const Word v_ = dyn_exec(op, const_name(im, w >> 8), x, 2);
            VM_RAISED();
            R[a] = v_;
            VM_NEXT;
        }
        VM_CASE(DYNTO) {
            const std::uint32_t t = *ip++;
            const Word v_ = dyn_convert(R[opB(ins)], im, t, nullptr, static_cast<Given>(opC(ins)));
            VM_RAISED();
            R[a] = v_;
            VM_NEXT;
        }
        VM_CASE(UNBOX) {
            const std::uint32_t what = *ip++;
            const std::uint32_t where = *ip++;
            Word out;
            bool ok;
            // (into the loop, as the compiler has it of itself where that is the function's one caller: a window's copy of the loop is another.
            // Up to 1.14 times the speed without the JIT)
#if SNAKEHEAD_VM_RECORD && !SNAKEHEAD_VM_JIT && defined(__clang__)
            if constexpr (how == 0) {
                [[clang::always_inline]] ok = any_unbox(R[opB(ins)], im, (opC(ins) & 1) != 0, what, (opC(ins) & 2) != 0, where, &out, (opC(ins) & 4) != 0);
            } else
#endif
                ok = any_unbox(R[opB(ins)], im, (opC(ins) & 1) != 0, what, (opC(ins) & 2) != 0, where, &out, (opC(ins) & 4) != 0);
            if (!ok)
                return {false, false, {}};
            R[a] = out;
            break;
        }
        VM_CASE(ISINST) {
            const ClassRef& c = im->classrefs[*ip++];
            Object* o = R[opB(ins)].p;
            R[a] = wi(o != nullptr && is_instance(o, c.desc));
            VM_NEXT;
        }
        VM_CASE(ECHO) {
            const std::uint32_t t = *ip++;
            const TypeDesc& d = im->types[t];
            if (d.tag == T_NONE || ((d.tag == T_OPT || d.tag == T_CLASS || d.tag == T_ANY) && R[a].u == 0))
                break;
            const std::string text = text_of(R[a], im, t, false);
            VM_RAISED();
            write_line(Stream::out, text);
            keep_shown(R[a], im, t);
            break;
        }
        VM_CASE(CHECK)
            if (R[a].i == 0) {
                AssertionError* e = make<AssertionError>();
                if (opC(ins) != 0)
                    set_str_args(e, as_str(R[opB(ins)]));   // (assert x, "": args ('',))
                snakehead::raise(e);
                return {false, false, {}};
            }
            break;
        VM_CASE(HALT) return {true, false, {}};
        default: L_bad:
#if SNAKEHEAD_VM_RECORD
            if (how == 0 && record::on && (ins & 0xff) == record::trap) {
                record::window_left = record::first_window;
                ip--;
                VM_LEAVE();
            }
#endif
            vm_fatal("the register VM met an unknown opcode");
        }
    }
}

// The traceback's entries of an instruction: of the functions taken in, the innermost first, then of its own
// (when something looks at the traceback)
void entries_of(BaseException* e, const snakehead::Function* tb, std::int32_t place)
{
    const auto& f = *reinterpret_cast<const Func*>(reinterpret_cast<const char*>(tb) - offsetof(Func, tb));
    const auto pc = static_cast<std::uint32_t>(place);
    std::uint32_t line = f.line_at(pc);
    for (std::uint32_t before = f.lines.n; (line & Func::taken_in) != 0;) {
        const std::uint32_t k = line & ~Func::taken_in;
        if (k + 1 >= before || (f.lines.p[k].pc & ~Func::taken_in) >= f.image->funcrefs.size())
            return;
        const Func* const in = f.image->funcrefs[f.lines.p[k].pc & ~Func::taken_in];
        if (in != nullptr && !in->file.empty())
            snakehead::detail::add_trace(e, &in->tb, static_cast<std::int32_t>(f.lines.p[k].line));
        before = k;
        line = f.lines.p[k + 1].line;
    }
    if (!f.file.empty())
        snakehead::detail::add_trace(e, &f.tb, static_cast<std::int32_t>(line));
}

void entries_at(const Func& f, std::uint32_t pc) { snakehead::detail::tb_later(&f.tb, static_cast<std::int32_t>(pc), &entries_of); }

// The innermost handler for the pending exception in the frames above `stop`: the frames it
// leaves get their traceback entries and are dropped. True: the top frame resumes there (the
// exception taken into the handler's register).
bool unwind(int stop)
{
    BaseException* e = ctx().raised;
    bool top = true;
    const Func* left = nullptr;   // the frame dropped before
    while (nframes > stop) {
        Frame& f = frames[nframes - 1];
        // (the program's start, out of whose module's top the exception came: one <module> frame to CPython, which adds no
        // entry to an exception raised again there)
        const bool entered = left != nullptr && left->file == f.fn->file && left->name.ends_with(".$init") && f.fn->name.ends_with(".$start");
        left = f.fn;
        std::uint32_t pc = static_cast<std::uint32_t>(f.ip - f.fn->code);
        // RERAISE raises on an exception that has this frame's entry already (CPython adds none)
        const bool again = top && pc < f.fn->ncode && (f.fn->code[pc] & 0xff) == RERAISE;
        if (!top && pc > 0)
            pc -= 1;   // a caller's ip is past its call: the call's last word
        top = false;
        const Handler* resume_at = nullptr;
        for (const Handler& h : f.fn->handlers) {
            if (pc < h.start || pc >= h.end)
                continue;
            if (h.cls == goes_on) {
                // (resumed by a built-in, which does not close it: the handler after this one lets go of
                // the generators it owns)
                resume_at = &h;
                if (f.mode == M_NEXT || nframes - 1 > stop)
                    break;
                continue;
            }
            const Image* im = f.fn->image;
            if (h.cls >= 0 && !is_instance(e, im->classrefs[static_cast<std::size_t>(h.cls)].desc))
                continue;
            if (!again)   // (also where the clause drops it: the program may hold the object from before)
                entries_at(*f.fn, pc);
            take_raised();
            if (h.reg != Handler::dropped)
                f.base[h.reg] = wp(e);
            f.ip = f.fn->code + h.target;
            return true;
        }
        if (!again && !entered && !f.fn->file.empty())   // (an iterator built-in's generator: none)
            entries_at(*f.fn, pc);
        if (f.gen != nullptr) {
            // an exception leaving a generator finishes it; a StopIteration becomes
            // RuntimeError (PEP 479), a GeneratorExit close() raised ends close()
            gen_left(f.gen);
            if (resume_at != nullptr)
                suspend_gen(f.gen, f.base, resume_at->target);   // map()'s goes on with the next item, as CPython's
            else
                finish_gen(f.gen);
            const ResumeMode mode = f.mode;
            const std::uint16_t ret = f.ret;
            nframes -= 1;
            // the function of a map() or a filter() (an iterator built-in's generator) raised
            // StopIteration: the iterator's end to a loop, the exception itself to a next()
            if (f.fn->file.empty() && is_instance(e, &StopIteration::descriptor)) {
                if (mode != M_FOR && mode != M_FORANY && mode != M_FORTHROW)
                    continue;
                take_raised();
                if (nframes <= stop)
                    return false;
                Word* const r = frames[nframes - 1].base + ret;
                r[0].u = 0;
                r[1] = wi(1);
                return true;
            }
            if (is_instance(e, &StopIteration::descriptor)) {
                // (stop_iteration_left's work, here outside a host entry: nothing raised, the
                // RuntimeError made pending with the StopIteration its cause and context)
                BaseException* stop = take_raised();
                RuntimeError* re = snakehead::exception_of<RuntimeError>("generator raised StopIteration", 30);
                re->cause = shaded(stop);
                re->context = shaded(stop);
                re->suppress_context = true;
                snakehead::detail::repend(re);
                e = re;
            }
            if ((mode == M_CLOSE || mode == M_DROP) && nframes > stop
                && (mode == M_DROP || is_instance(e, &GeneratorExit::descriptor))) {
                take_raised();
                if (!is_instance(e, &GeneratorExit::descriptor))
                    snakehead::detail::close_ignored(f.gen->fn->qualname.data(), e);
                frames[nframes - 1].base[ret].u = 0;
                return true;
            }
            continue;
        }
        nframes -= 1;
    }
    return false;
}

// Runs the frames above `stop` (the top one pushed by the caller) to the return of the
// bottom one. Its value; with an exception pending when one left it.
Word run_frames(int stop)
{
    for (;;) {
#if SNAKEHEAD_VM_RECORD
#if SNAKEHEAD_VM_JIT
        const LoopEnd end = !record::on ? jit::on ? dispatch<1>(stop) : dispatch<0>(stop)
                            : jit::on ? dispatch<3>(stop) : record::window_left > 0 ? dispatch<4>(stop) : dispatch<0>(stop);
#else
        const LoopEnd end = !record::on ? dispatch<0>(stop) : record::window_left > 0 ? dispatch<4>(stop) : dispatch<0>(stop);
#endif
        if (end.again)
            continue;
#elif SNAKEHEAD_VM_JIT
        const LoopEnd end = jit::on ? dispatch<1>(stop) : dispatch<0>(stop);
#else
        const LoopEnd end = dispatch(stop);
#endif
        if (end.returned && !raised())
            return end.value;
        if (!unwind(stop)) {
            Word w;
            w.u = 0;
            return w;   // pending: the caller's
        }
    }
}

// The same under a host entry: the VM's outermost frame, or code a host function called, opens one,
// where a fatal error ends; a loop inside another runs under that one's.
Word execute(int stop)
{
    const Recovery* const r = ctx().recovery;
    // (nor does the outermost one need its own where the program's main is the entry around it: a fatal error ends the process there)
#if SNAKEHEAD_VM_BORDER
    const bool within = stop > 0 || (vm_loops != 0 && r != nullptr && r->is_main);
#else
    const bool within = stop > 0;
#endif
    if (within && r != nullptr && r->host_calls == ctx().host_calls) {
#if SNAKEHEAD_VM_OWN_ROOTS
        const Nested nested;
#endif
        return run_frames(stop);
    }
    Word w;
    w.u = 0;
#if !SNAKEHEAD_VM_OWN_ROOTS
    const Outcome out = enter([&] { w = run_frames(stop); });
#else
    // (a loop of the VM's under its own ones alone, or under the program's rooted frames, may collect)
    const VmLoop loop;
    const Outcome out = enter([&] {
        loop.entered();
        w = run_frames(stop);
    });
#endif
    if (out.stopped != Fatal::none)
        nframes = stop;
    else if (out.raised != nullptr)
        snakehead::detail::repend(out.raised);
    return w;
}

}  // namespace

namespace {
// A call that enters the dispatch loop again from C++ (a native's callback, a dynamic call
// with keywords, next() of a generator) takes C stack of its own, a few hundred bytes a level,
// where a call in the loop takes none. On a microcontroller the task's stack (12 KiB on the
// Pico) runs out before the VM's frames (64): RecursionError, as CPython's C recursion limit,
// once less than SNAKEHEAD_VM_C_STACK_MARGIN bytes are left (open point 13).
// (closure: whose captures the frame has, or null)
Word call_function(const Func* f, Word* args, std::uint32_t n, FnObj* closure)
{
#if SNAKEHEAD_VM_LOADING
    if (n < f->nparams)   // (a method of a loaded module's that Python calls by its name, a __bool__ of two parameters)
        return throw_text<TypeError>(std::string(f->qualname) + "() missing " + std::to_string(f->nparams - n) + " required positional argument" + (f->nparams - n == 1 ? "" : "s")), Word();
#endif
    // the arguments above the top frame's registers
    Word* base = nframes > 0 ? frames[nframes - 1].base + frames[nframes - 1].fn->nregs : regs;
    for (std::uint32_t i = 0; i < n; i++)
        base[i] = args[i];
    const int stop = nframes;
    Word w;
    w.u = 0;
    if (c_stack_low() || !push_frame(f, base, 0))
        return w;
    if (closure != nullptr)
        for (std::uint32_t i = 0; i < closure->ncap; i++)
            base[f->nparams + i] = closure->caps()[i];
    return execute(stop);
}
}  // namespace

namespace {
// (fn a function's value)
Word call_value(Word fn, const Word* args, std::uint32_t n)
{
    auto* o = static_cast<FnObj*>(fn.p);
    if (o->loose) [[unlikely]]
        return dyn_call_loose(fn, args, n);
    Word* base = nframes > 0 ? frames[nframes - 1].base + frames[nframes - 1].fn->nregs : regs;
    std::uint32_t k = 0;
    if (o->self_ != nullptr)
        base[k++] = wp(o->self_);
    for (std::uint32_t i = 0; i < n; i++)
        base[k + i] = args[i];
    const int stop = nframes;
    Word w;
    w.u = 0;
    if (!c_stack_low() && push_frame(o->fn, base, 0)) {
        for (std::uint32_t i = 0; i < o->ncap; i++)
            base[o->fn->nparams + i] = o->caps()[i];
        w = execute(stop);
    }
    return w;
}
#if SNAKEHEAD_VM_LOADING
bool foreign_to_typed(Word fn)
{
    if (!static_cast<FnObj*>(fn.p)->fn->image->loaded || (native_image != nullptr && native_image->loaded))
        return false;
    throw_refused<TypeError>("typed code cannot give a loaded module's function to a function that calls it itself, a sort() or a min(), yet (Snakehead)");
    return true;
}
Word call_typed(Word fn, const Word* args, std::uint32_t n) { return foreign_to_typed(fn) ? Word() : call_value(fn, args, n); }
#endif
}  // namespace

// -- dropped generators (SPEC.md 5.2 A8; docs/design/microcontroller.md 9.4) ---------------

namespace {
// Closes a generator nothing reaches any more, as CPython does when it drops one: GeneratorExit
// at its yield, its cleanups run above the top frame; what they raise, or a yield answering the
// close, is reported as ignored ("Exception ignored while closing generator ...") and dropped.
void close_dropped_gen(GenObj* g)
{
    if (g->state != G_SUSPENDED || stopped() != Fatal::none) {
        finish_gen(g);
        return;
    }
    Word* base = nframes > 0 ? frames[nframes - 1].base + frames[nframes - 1].fn->nregs : regs;
    if (too_deep(g->fn) || base + g->nregs > regs + SNAKEHEAD_VM_REGISTERS
        || (linked.stack_left != nullptr && linked.stack_left() < SNAKEHEAD_VM_C_STACK_MARGIN)) {
        finish_gen(g);   // no room to run its cleanups
        return;
    }
    BaseException* const pending = ctx().raised;   // (none at the safe points that call this)
    ctx().raised = nullptr;
    std::memcpy(static_cast<void*>(base), g->regs(), g->nregs * sizeof(Word));
    if (base + g->nregs > regs_used)
        regs_used = base + g->nregs;
    g->state = G_RUNNING;
    gen_resumed(g);
    const int stop = nframes;
    frames[nframes++] = Frame{g->fn, g->fn->code + g->pc - 1, base, 0, M_DROP, g};
    const Outcome out = enter([&] {
        snakehead::raise(make<GeneratorExit>());
        if (unwind(stop))
            (void)execute(stop);   // a handler took it: its cleanups run
    });
    if (stopped() == Fatal::none) {
        BaseException* e = !out && out.raised != nullptr ? out.raised : raised() ? take_raised() : nullptr;
        if (e != nullptr) {
            if (!is_instance(e, &GeneratorExit::descriptor))
                snakehead::detail::close_ignored(g->fn->qualname.data(), e);
        } else if (g->state == G_SUSPENDED) {
            snakehead::detail::close_ignored(g->fn->qualname.data(), nullptr);   // it yielded
        }
    }
    nframes = stop;
    finish_gen(g);
    // its registers' copy too, and those of what it called (above the top frame nothing is
    // live): what it held (a generator it made) is dropped with it, as CPython drops a closed
    // generator's locals, and handed over at the next collection
    if (regs_used > base)
        std::memset(static_cast<void*>(base), 0, static_cast<std::size_t>(regs_used - base) * sizeof(Word));
    ctx().raised = pending;
}

// A generator that the collector keeps, closed (run) or only finished: the VM's own, or one of compiled C++ (a module of the standard
// library, or a loaded one)
void close_any_gen(snakehead::gc::Object* o, bool run)
{
    if (o->type == &gen_class.gctype) {
        auto* g = static_cast<GenObj*>(static_cast<Object*>(o));
        if (run)
            close_dropped_gen(g);
        else
            finish_gen(g);
        return;
    }
    BaseException* const pending = ctx().raised;
    ctx().raised = nullptr;
    snakehead::detail::close_kept(o, run);
    ctx().raised = pending;
}

// The generators a collection handed over, each closed while `budget` lasts (counted down),
// then only finished so that they are freed. How many were taken.
std::size_t close_handed_over(std::size_t& budget)
{
    std::size_t n = 0;
    while (snakehead::gc::Object* o = snakehead::gc::take_kept()) {
        const bool run = budget > 0;
        if (run)
            budget -= 1;
        close_any_gen(o, run);
        n += 1;
    }
    return n;
}

// At a function's return (RET): what the collections since handed over.
SNAKEHEAD_COLD void close_dropped_now()
{
    std::size_t unbounded = ~std::size_t{0};
    (void)close_handed_over(unbounded);
}

// Clears the C stack below the caller, where the dispatch loop's dead frames may still hold a
// generator's address that the collector scans conservatively (a dropped generator would then
// be closed a collection late, out of CPython's order).
[[gnu::noinline]] void scrub_stack()
{
#if defined(SNAKEHEAD_MCU)
    volatile std::uint8_t pad[1024];
#else
    volatile std::uint8_t pad[16384];
#endif
    for (auto& b : pad)
        b = 0;
}

// The end of a program, as the C++ path's close_suspended_generators: first what nothing reaches
// (a whole collection finds it; again until none is left), then what is still reached (module
// globals) in the order they were made; at most twice as many closes as were suspended.
void close_suspended_at_end()
{
    if (stopped() != Fatal::none)
        return;
    std::size_t suspended = 0;
    for (std::size_t i = 0; snakehead::gc::next_keeper(i) != nullptr;)
        suspended += 1;
    if (suspended == 0)
        return;
    std::size_t budget = 2 * suspended;
    while (budget > 0 && stopped() == Fatal::none) {
        const std::uint64_t before = snakehead::gc::stats().collections;
        scrub_stack();
        collect_now();
        if (snakehead::gc::stats().collections == before || close_handed_over(budget) == 0)
            break;
    }
    snakehead::detail::finalizing_globals = true;
    for (std::size_t i = 0; budget > 0 && stopped() == Fatal::none;) {
        snakehead::gc::Object* o = snakehead::gc::next_keeper(i);
        if (o == nullptr)
            break;
        budget -= 1;
        close_any_gen(o, true);
    }
    snakehead::detail::finalizing_globals = false;
}

// whether the image run last ended by an uncaught SystemExit, and its status
bool exit_asked = false;
int exit_code = 0;
}  // namespace

#if SNAKEHEAD_VM_THREADS
#include "threads.inc"
#endif

int run(Image* image, bool program)
{
#if !defined(SNAKEHEAD_GC_MINI)
    const StackTop top;   // (what this holds while a dropped generator's cleanup runs)
#endif
    exit_asked = false;
    own_register_file();   // (also of a program with nothing at its top: a host calls its functions)
    if (image->entry == nullptr)
        return 0;
    if (program)
        set_stand_alone();
    nframes = 0;
    if (!push_frame(image->entry, regs, 0)) {
        take_raised();
        return 1;
    }
    execute(0);
    set_handling(nullptr);   // (an exception may have left a clause without its exc.leave)
    for (Word* w = regs; w < regs_used; w++)
        w->u = 0;
    regs_used = regs;
    // the frames' records too: a generator's frame there would keep it from the collector (those that were used, which come
    // first: the others have no memory yet)
    for (Frame* f = frames; f < frames + SNAKEHEAD_VM_FRAME_ROOM && f->fn != nullptr; f++)
        *f = Frame{};
    if (stopped() != Fatal::none) {
        restart();
        return 2;
    }
    int status = 0;
    bool interrupted = false;
    if (raised()) {
        BaseException* e = take_raised();
        interrupted = program && is_instance(e, &KeyboardInterrupt::descriptor);
#if SNAKEHEAD_VM_RECORD
        if (interrupted && record::on)   // (such a program ends by the signal, without what runs at an exit)
            record::write();
#endif
        flush_stream(Stream::out);
        // an uncaught SystemExit (sys.exit()): its status, with no report, as CPython ends
        if (is_instance(e, &SystemExit::descriptor)) {
            // a program's status is the code's, as CPython's; a REPL chunk's only says whether
            // it ended well (its 2 and 3 mean stopped and refused; repl() tells the host the code)
            const int code = system_exit_status(e);
            status = program ? code : code == 0 ? 0 : 1;
            exit_asked = true;
            exit_code = code;
        } else {
            snakehead::detail::write_report(format_exception(e).text());
            status = 1;
        }
    }
#if SNAKEHEAD_VM_THREADS
    if (program && turn != nullptr && !wait_for_threads()) {
        // Ctrl+C during that wait: CPython's note, and the program ends under the threads that run yet
        snakehead::detail::write_report("Exception ignored while joining a thread in _thread._shutdown():\nKeyboardInterrupt: \n");
        if (when_cut_short != nullptr)
            when_cut_short();
        status = finish_output(status);
        std::_Exit(interrupted ? snakehead::detail::interrupted_exit() : status);
    }
#endif
    if (program && exit_work.u != 0) {   // (atexit's: stdlib/atexit.py)
        const Word work = exit_work;
        exit_work.u = 0;
        (void)call_value(work, nullptr, 0);
        if (raised())
            (void)take_raised();
        if (stopped() != Fatal::none) {
            restart();
            return 2;
        }
    }
    // the generators left suspended where a cleanup waits: at a program's end all of them (after
    // the report, as CPython closes them once the traceback lets go of the frames); after a
    // REPL chunk the ones nothing reaches any more
    if (program) {
        close_suspended_at_end();
    } else {
        std::size_t cursor = 0;
        if (snakehead::gc::next_keeper(cursor) != nullptr) {
            collect_now();
            close_dropped_now();
        }
    }
    snakehead::detail::run_cleanups(false);
    for (Word* w = regs; w < regs_used; w++)
        w->u = 0;
    regs_used = regs;
    if (program)
        status = finish_output(status);
    else
        flush_stream(Stream::out);
    if (stopped() != Fatal::none) {
        restart();
        return 2;
    }
    // an uncaught KeyboardInterrupt ends a program as CPython's ends: killed by SIGINT
    if (interrupted)
        return snakehead::detail::interrupted_exit();
    return status;
}

int resume(std::uint64_t gen, std::uint64_t* out)
{
    auto* g = reinterpret_cast<GenObj*>(static_cast<std::uintptr_t>(gen));
    // an exception pending at the resumption (the host's cancel) is thrown in where it waits
    BaseException* const thrown = raised() ? take_raised() : nullptr;
    *out = 0;
    if (g->state == G_RUNNING) {
        snakehead::detail::already_executing();
        return -1;
    }
    if (g->state == G_FINISHED || (g->state == G_CREATED && thrown != nullptr)) {
        if (g->state != G_FINISHED)
            finish_gen(g);
        if (thrown != nullptr) {
            snakehead::raise(thrown);
            return -1;
        }
        return 0;
    }
    Word* base = nframes > 0 ? frames[nframes - 1].base + frames[nframes - 1].fn->nregs : regs;
    if (c_stack_low())
        return -1;
    if (too_deep(g->fn) || base + g->nregs > regs + SNAKEHEAD_VM_REGISTERS) {
        raise_recursion();
        return -1;
    }
    own_register_file();
    std::memcpy(static_cast<void*>(base), g->regs(), g->nregs * sizeof(Word));
    const bool started = g->state == G_SUSPENDED;
    if (started && g->send_reg != 0xffff)
        base[g->send_reg].u = 0;   // (what next() sends: None)
    g->resumed_none = true;
    if (base + g->nregs > regs_used)
        regs_used = base + g->nregs;
    g->state = G_RUNNING;
    gen_resumed(g);
    const int stop = nframes;
    frames[nframes++] = Frame{g->fn, g->fn->code + g->pc, base, 0, M_FOR, g};
    Word w;
    w.u = 0;
    if (thrown != nullptr) {
        frames[nframes - 1].ip -= 1;   // its YIELD: the handlers around the yield see it
        BaseException* const h = ctx().handling;
        ctx().handling = g->exc;
        snakehead::raise(thrown);
        ctx().handling = h;
        if (unwind(stop))
            w = execute(stop);
    } else {
        w = execute(stop);
    }
    nframes = stop;
    if (raised() || stopped() != Fatal::none)
        return -1;
    *out = w.u;
    return g->state == G_SUSPENDED ? 1 : 0;
}

snakehead::Any host::any_of_word(std::uint64_t w)
{
    Word x;
    x.u = w;
    return to_any(x);
}
int frames_waiting() { return nframes; }
std::uint64_t host::word_of_any(const snakehead::Any& a) { return from_any(a).u; }
#if SNAKEHEAD_VM_STD
namespace {
Word tree_word(const snakehead::Any& a)
{
    if (a.kind() == Kind::List) {
        const snakehead::list<snakehead::Any> from = snakehead::dyn::to_list(a);
        if (raised() || c_stack_low())
            return wp(nullptr);
        auto to = list<Word>::of_object(static_cast<ListObject<Word>*>(new_list(0)));
        const std::size_t n = from.object()->items.size();
        for (std::size_t i = 0; i < n; i++)
            to.append(tree_word(from.object()->items[i]));
        return wp(to.object());
    }
    if (a.kind() == Kind::Dict) {
        const snakehead::dict<str, snakehead::Any> from = snakehead::dyn::to_dict(a);
        if (raised() || c_stack_low())
            return wp(nullptr);
        auto to = dict<str, Word>::of_object(static_cast<VDictS*>(new_dict_of<str>(0)));
        for (const auto& e : from.object()->table.entries)
            if (e.live)
                to.set(e.key, tree_word(e.value));
        return wp(to.object());
    }
    return from_any(a);
}
}  // namespace
std::uint64_t host::word_of_tree(const snakehead::Any& a) { return raised() ? 0 : tree_word(a).u; }
snakehead::Any host::any_of_plain(std::uint64_t w)
{
    Word x;
    x.u = w;
    if (any_kind(x) == A_OBJ && !is_typebox(x.p) && is_own_object(x.p)) [[unlikely]]
        vm_fatal("a container given to a standard module that is compiled to C++");
    return to_any(x);
}
#endif

// An int, a float, a bool or a str (kind 0 to 3, vm_host.hpp's) as an Any word (an `X | None` of
// the VM's), and back: false for None
std::uint64_t box_value(std::uint64_t w, int kind)
{
    Word x;
    x.u = w;
    switch (kind) {
    case 0: return box_int(iv(x)).u;
    case 1: return box_float(x.f).u;
    case 2: return box_bool(x.i != 0).u;
    default: return w;   // (a reference is an Any as it is)
    }
}
bool unbox_value(std::uint64_t any, int kind, std::uint64_t* out)
{
    Word w;
    w.u = any;
    if (w.u == anyw::none)
        return false;
    switch (any_kind(w)) {
    case A_BOOL: *out = kind == 1 ? wf(w.u == anyw::true_ ? 1.0 : 0.0).u : wi(w.u == anyw::true_ ? 1 : 0).u; break;
    case A_INT: *out = kind == 1 ? wf(snakehead::to_float(any_Int(w))).u : wI(any_Int(w)).u; break;
    case A_FLOAT: *out = wf(any_float(w)).u; break;
    default: *out = w.u; break;
    }
    return true;
}

// A tuple of the image's type `type` (an index of its types, as a native's last argument) with
// these items' words; an item of one
std::uint64_t make_tuple(const std::uint64_t* items, std::uint32_t n, std::uint64_t type)
{
    Word t;
    t.u = type;
    Object* o = new_tuple(n, tref_of(native_image, static_cast<std::uint32_t>(iv(t).value())));
    for (std::uint32_t i = 0; i < n; i++)
        fields_of(o)[i].u = items[i];
    return wp(o).u;
}
// a tuple of Anys (dynamic code's, as an Any holds a typed tuple: box_as) of these items' Anys
std::uint64_t make_any_tuple(const std::uint64_t* items, std::uint32_t n)
{
    Object* o = new_tuple(n, TREF_ANY);
    for (std::uint32_t i = 0; i < n; i++)
        fields_of(o)[i].u = items[i];
    return wp(o).u;
}

std::uint64_t tuple_item(std::uint64_t tuple, std::uint32_t i)
{
    Word t;
    t.u = tuple;
    return fields_of(t.p)[i].u;
}

template <class T>
void append_word(list<T> l, Word w) { l.append(from_w<T>(w)); }
const snakehead::gc::Type* list_type_of(int kind)
{
    switch (stored_kind(static_cast<std::uint32_t>(kind))) {
    case K_I: return &ListObject<Int>::gc_type;
    case K_F: return &ListObject<double>::gc_type;
    case K_B: return &ListObject<bool>::gc_type;
    case K_R: return &ListObject<Object*>::gc_type;
    case K_I8: return &ListObject<std::int8_t>::gc_type;
    case K_U8: return &ListObject<std::uint8_t>::gc_type;
    case K_I16: return &ListObject<std::int16_t>::gc_type;
    case K_U16: return &ListObject<std::uint16_t>::gc_type;
    case K_I32: return &ListObject<std::int32_t>::gc_type;
    case K_U32: return &ListObject<std::uint32_t>::gc_type;
    case K_F32: return &ListObject<float>::gc_type;
    default: return &ListObject<Word>::gc_type;
    }
}
template <class K>
const snakehead::gc::Type* dict_type_of(int kind)
{
    return kind == K_I ? dict_variant<K, v_ints>() : kind == K_F || kind == K_B ? dict_variant<K, v_none>() : dict_variant<K, v_refs>();
}

#if SNAKEHEAD_VM_OWN_ROOTS
namespace {
void trace_frame_generator(Tracer& t, const Frame& f) noexcept { t.mark(f.gen); }
void trace_statics(Tracer& t) noexcept
{
    for (const auto& [name, slot] : linker.globals)
        mark_raw(t, *slot);
    for (const Image* im : linker.images)
        for (const Word& w : im->consts)
            mark_raw(t, w);
#if SNAKEHEAD_VM_LOADING
    trace_modules(t);
#endif
}
}  // namespace
#endif

// The host glue's walk and build of the VM's containers (vm_host.hpp's crossing of the ones
// whose layout the host's does not share): a list's elements, a typed dict's keys and values
// (a str's or an int's word, the values raw), or a dict of other keys' and a set's (Anys)
void each_item(std::uint64_t c, void (*f)(void* ctx, std::uint64_t k, std::uint64_t v), void* ctx)
{
    Word w;
    w.u = c;
    Object* o = w.p;
    if (is_list_object(o)) {
        visit_list(o, [&](auto l) {
            for (std::int64_t i = 0; i < l.size().value(); i++)
                f(ctx, to_w(l[i]).u, 0);
        });
    } else if (is_dict_s(o)) {
        for (const auto& e : static_cast<VDictS*>(o)->table.entries)
            if (e.live)
                f(ctx, wp(e.key.object()).u, e.value.u);
    } else if (is_dict_type_i(o->type)) {
        for (const auto& e : static_cast<VDictI*>(o)->table.entries)
            if (e.live)
                f(ctx, wI(e.key).u, e.value.u);
    } else if (is_a_dict(o)) {
        for (const auto& e : static_cast<VDictA*>(o)->table.entries)
            if (e.live)
                f(ctx, e.key.w.u, e.value.u);
    } else if (is_set_object(o)) {
        set_each(o, [&](Word k, std::int64_t) { f(ctx, k.u, 0); });
    } else {
        vm_fatal("snakehead::vm::each_item: not a container");
    }
}

void clear_items(std::uint64_t c)
{
    Word w;
    w.u = c;
    Object* o = w.p;
    if (is_list_object(o))
        visit_list(o, [](auto l) { l.clear(); });
    else if (is_dict_s(o))
        dict<str, Word>::of_object(static_cast<VDictS*>(o)).clear();
    else if (is_dict_type_i(o->type))
        dict<Int, Word>::of_object(static_cast<VDictI*>(o)).clear();
    else if (is_a_dict(o))
        dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o)).clear();
    else if (is_set_object(o))
        set_clear(o);
}

void add_item(std::uint64_t c, std::uint64_t k, std::uint64_t v)
{
    Word w, kw, vw;
    w.u = c;
    kw.u = k;
    vw.u = v;
    Object* o = w.p;
    if (is_list_object(o))
        visit_list(o, [&](auto l) { append_word(l, kw); });
    else if (is_dict_s(o))
        dict<str, Word>::of_object(static_cast<VDictS*>(o)).set(as_str(kw), vw);
    else if (is_dict_type_i(o->type))
        dict<Int, Word>::of_object(static_cast<VDictI*>(o)).set(iv(kw), vw);
    else if (is_a_dict(o))
        set_dict_a(o, kw, vw);
    else if (is_set_object(o))
        set_add(o, kw);
}

// A new container (what: 0 a list, 1 a dict of strs, 2 of ints, 3 of other keys, 4 a set; kind:
// its elements' or values' list kind, K_W ... K_R)
std::uint64_t new_items(int what, int kind)
{
    switch (what) {
    case 0: return wp(new_list(static_cast<std::uint32_t>(kind))).u;
    case 1: return wp(new_dict_of<str>(kind)).u;
    case 2: return wp(new_dict_of<Int>(kind)).u;
    case 3: return wp(dict<AnyKey, Word>().object()).u;
    default: return wp(new_set()).u;
    }
}

// A list or dict the host made, of the layout the VM's has (adopt_items' what and kind as
// new_items'): the VM's type from now on, so that its operations know it
void adopt_items(std::uint64_t c, int what, int kind)
{
    Word w;
    w.u = c;
    if (w.p == nullptr)
        return;
    w.p->type = what == 0 ? list_type_of(kind) : what == 1 ? dict_type_of<str>(kind) : dict_type_of<Int>(kind);
}

std::uint64_t call_value_word(std::uint64_t fn, const std::uint64_t* args, std::uint32_t n)
{
    Word f;
    f.u = fn;
    Word w[16];
    if (n > 16)
        vm_fatal("snakehead::vm::call_value_word: too many arguments");
    for (std::uint32_t i = 0; i < n; i++)
        w[i].u = args[i];
    return call_typed(f, w, n).u;
}

std::uint64_t get_field(const Object* o, const char* name)
{
    const VClass* c = class_of(o);
    for (std::size_t i = 0; i < c->fields.size(); i++)
        if (c->fields[i] == name)
            return fields_of(const_cast<Object*>(o))[i].u;
    vm_fatal("snakehead::vm::get_field: no such field");
}
void set_field(Object* o, const char* name, std::uint64_t w)
{
    const VClass* c = class_of(o);
    for (std::size_t i = 0; i < c->fields.size(); i++)
        if (c->fields[i] == name) {
            Word x;
            x.u = w;
            shade_word(fields_of(o)[i] = x);
            return;
        }
    vm_fatal("snakehead::vm::set_field: no such field");
}

void adopt(Object* o, const char* link)
{
    VClass* c = find_named(linker.classes, link);
    if (c == nullptr || !c->host_based)
        vm_fatal("snakehead::vm::adopt: no script class of that name derives from a host class");
    o->type = &c->gctype;
}

std::uint64_t call_method(const Object* self, const char* name, const std::uint64_t* args, std::uint32_t n)
{
    // the method of self's class, or of the nearest script class above it that has one
    const Func* f = nullptr;
    for (const VClass* c = class_of(self); c != nullptr && f == nullptr; c = c->base_vc)
        for (const auto& [mn, mf] : c->methods)
            if (mn == name && mf->name.find(".$own_") == std::string::npos) {   // (a bridge, not the method behind it)
                f = mf;
                break;
            }
    if (f == nullptr || f->nparams != n + 1) {
        snakehead::detail::write_report(std::string("vm: no method ") + name + " of " + std::to_string(n) + " arguments\n");
        vm_fatal("snakehead::vm::call_method: unknown method");
    }
    Word w[16];
    if (n + 1 > 16)
        vm_fatal("snakehead::vm::call_method: too many arguments");
    w[0] = wp(const_cast<Object*>(self));
    for (std::uint32_t i = 0; i < n; i++)
        w[i + 1].u = args[i];
    return call_function(f, w, n + 1).u;
}

void trace_script_fields(Tracer& t, const Object* o)
{
    const VClass* c = class_of(o);
    Word* f = fields_of(const_cast<Object*>(o));
    const std::uint32_t n = static_cast<std::uint32_t>(c->fields.size());
    const std::uint32_t typed = static_cast<std::uint32_t>(c->field_types.size());
    for (std::uint32_t i = 0; i < n; i++) {
        if (i < typed)
            trace_typed(t, f[i], c->image, c->field_types[i]);
        else
            mark_raw(t, f[i]);
    }
}

void ensure_program();
std::uint64_t call(const char* name, const std::uint64_t* args, std::uint32_t n)
{
    ensure_program();
    Func* f = find_named(linker.funcs, name);
    if (f == nullptr || f->nparams != n) {
        snakehead::detail::write_report(std::string("vm: no function ") + name + " of " + std::to_string(n) + " arguments\n");
        vm_fatal("snakehead::vm::call: unknown function");
    }
    Word w[16];
    if (n > 16)
        vm_fatal("snakehead::vm::call: too many arguments");
    for (std::uint32_t i = 0; i < n; i++)
        w[i].u = args[i];
    const std::uint64_t r = call_function(f, w, n).u;
    if (nframes == 0) {
        // back in the driver: the registers are dead, so that they keep no object from the
        // collector (run() clears them too)
        for (Word* x = regs; x < regs_used; x++)
            x->u = 0;
        regs_used = regs;
    }
    return r;
}

// the program linked into the executable: loaded and its modules' top level run, the first time
void ensure_program()
{
    static Image* program = nullptr;
    if (program == nullptr) {
        std::size_t size = 0;
        const std::uint8_t* bytes = linked.program != nullptr ? linked.program(&size) : nullptr;
        if (bytes == nullptr)
            vm_fatal("snakehead::vm::call: no program is linked into this executable");
        if (const char* err = load(bytes, size, &program)) {
            snakehead::detail::write_report(std::string("vm: ") + err + "\n");
            vm_fatal("snakehead::vm::call: the program does not load");
        }
        const int status = run(program, false);
        if (status != 0)
            std::exit(status);
    }
}

// An object of the program's class `link` as a driver makes one (snakehead::make<T>() of the
// entry module's class): its fields not set, its __init__ not run (call_method runs it)
std::uint64_t make_object(const char* link)
{
    ensure_program();
    VClass* c = find_named(linker.classes, link);
    if (c == nullptr)
        vm_fatal("snakehead::vm::make_object: no class of that name");
    if (c->host_based) {
        // (the glue makes it, with the host class's default constructor)
        const Native nf = native_named(std::string("host:new:") + link + "/0");
        if (nf == nullptr)
            vm_fatal("snakehead::vm::make_object: the glue cannot make one");
        Word none[1];
        none[0].u = 0;
        Word out;
        out.u = 0;
        nf(none, 0, &out);
        return out.u;
    }
    return wp(new_object(c)).u;
}

void repl(bool (*read)(void* data, std::uint8_t* buf, std::size_t n), void* data, const char* features)
{
    std::vector<std::uint32_t> keep;   // (a chunk's code stays: its functions live on)
    for (;;) {
        std::uint8_t head[8];
        if (!read(data, head, 8))
            return;
        if (std::memcmp(head, "SHRP", 4) != 0) {
            snakehead::detail::write_mark("\x1e" "3\n");
            flush_stream(Stream::out);
            continue;
        }
        std::uint32_t n;
        std::memcpy(&n, head + 4, 4);
        if (n == 0) {
            // no image: the host asks what this device does beside running images (docs/design/repl.md,
            // 2); one from before the question answers that this is no image
            snakehead::detail::write_mark(std::string("features: exit shown escaped") + features + "\n\x1e" "0\n");
            snakehead::escape_marks(true);   // (a host that asks reads what a program writes so)
            flush_stream(Stream::out);
            continue;
        }
        auto* buf = new std::uint32_t[(n + 3) / 4];   // kept: the image's code is used in place
        if (!read(data, reinterpret_cast<std::uint8_t*>(buf), n))
            return;
        Image* im = nullptr;
        const char* err = load(reinterpret_cast<std::uint8_t*>(buf), n, &im);
        int status;
        if (err != nullptr) {
            snakehead::detail::write_report(std::string("vm: ") + err + "\n");
            status = 3;
        } else {
            status = run(im, false);
        }
        if (err == nullptr && exit_asked)
            snakehead::detail::write_mark("\x1e" "4 " + std::to_string(exit_code) + "\n");
        else
            snakehead::detail::write_mark("\x1e" + std::to_string(status) + "\n");
        flush_stream(Stream::out);
    }
}

#if SNAKEHEAD_VM_BORDER
namespace border {
const char* load(const std::uint8_t* bytes, std::size_t size)
{
    Image* im = nullptr;
    if (const char* wrong = vm::load(bytes, size, &im))
        return wrong;
    return vm::run(im, false) == 0 ? nullptr : "its top level ended by an exception";
}
snakehead::Any function(const char* name)
{
    const Func* const f = find_named(linker.funcs, name);
    return f == nullptr ? snakehead::Any() : over(wp(new_fn(f, nullptr, 0)));
}
}  // namespace border
#endif
#if SNAKEHEAD_VM_LOADING
namespace {
#include "loading.inc"
#include "derived.inc"
}  // namespace
std::string verify(const std::uint8_t* bytes, std::size_t size, const std::string& name) { return verify_image(bytes, size, name, known); }
#if SNAKEHEAD_VM_BORDER
namespace border {
constinit Native (*look_at_native)(const std::string& file, const std::string& name) = nullptr;
constinit std::string (*open_native)(const std::string& file) = nullptr;
snakehead::Any import_module(const str& name)
{
    const Entered entered;
    const Word m = vm::import_module(name.text(), false);
    return raised() ? snakehead::Any() : over(m);
}
snakehead::Any import_first(const str& name)
{
    const Entered entered;
    const Word m = vm::import_module(name.text(), true);
    return raised() ? snakehead::Any() : over(m);
}
snakehead::Any import_from(const str& module, const str& name)
{
    const Entered entered;
    const Word x = vm::import_from(module.text(), name.text());
    return raised() ? snakehead::Any() : over(x);
}
void star(const str& module, const str& taken)
{
    const Entered entered;
    vm::import_star(module.text(), taken.text());
}
bool star_has(const str& module, const str& name)
{
    const Entered entered;
    return vm::star_has(module.text(), name.text());
}
void derivable(const str& module, const str& facts, const Any& get) { derivable_facts(module, facts, get); }
Any over_of(const Any& self, const str& name)
{
    const Word x = self.kind() == Kind::Type ? box_type(self.type_value()) : wp(self.object());
    if (derived_or_class(x) == nullptr)
        return Any();
    const Entered entered;
    const Word f = over_member(x, name.view());
    return raised() || any_kind(f) == A_NONE ? Any() : over(f);
}
Any over_value_of(const Any& self, const str& name, const Any& value)
{
    Object* const o = self.object();
    if (derived_of(o) == nullptr)
        return value;
    const Entered entered;
    Word missing;
    missing.u = UNBOUND;
    const Word x = over_value(o, name.view(), missing);
    return raised() ? Any() : x.u == UNBOUND ? value : over(x);
}
}  // namespace border
#endif
#else
std::string verify(const std::uint8_t*, std::size_t, const std::string&) { return "this VM was built without the loading of modules"; }
#endif

}  // namespace snakehead::vm

#if SNAKEHEAD_VM_LOADING
namespace snakehead::loading {
namespace {
std::string& first_refused()
{
    static std::string why;
    return why;
}
}  // namespace
void note_refused(std::string_view why)
{
    if (first_refused().empty())
        first_refused() = why;
}
void note_hint(std::string_view type, std::string_view got)
{
    note_refused("expected " + std::string(type) + ", got " + std::string(got) + ": a hint says the type, which CPython does not look at");
}
str refused()
{
    snakehead::dyn::watch_lists();   // (the runner of `snakehead test` asks, before the first test too)
    snakehead::dyn::check_copies();
    const str why{std::string_view{first_refused()}};
    first_refused().clear();
    return why;
}
}  // namespace snakehead::loading
#endif

#if SNAKEHEAD_VM_BORDER && SNAKEHEAD_VM_LOADING
// importlib of a program compiled to C++ (modules.hpp)
namespace snakehead::loading {
Any import_module(const str& name) { return vm::border::import_module(name); }
Any import_first(const str& name) { return vm::border::import_first(name); }
Any import_from(const str& module, const str& name) { return vm::border::import_from(module, name); }
void star(const str& module, const str& taken) { vm::border::star(module, taken); }
bool star_has(const str& module, const str& name) { return vm::border::star_has(module, name); }
list<str> search_path() { return list<str>::of_object(static_cast<ListObject<str>*>(vm::search_path())); }
void provide(const str& name, const str& names, const Any& get, const Any& set) { vm::provide_module(name, names, get, set); }
void derivable(const str& module, const str& facts, const Any& get) { vm::border::derivable(module, facts, get); }
Any over(const Any& self, const str& name) { return vm::border::over_of(self, name); }
Any over_value(const Any& self, const str& name, const Any& value) { return vm::border::over_value_of(self, name, value); }
str plain_repr(const Any& self) { return str(std::string_view(vm::plain_object_text(self.object()))); }
void standard(const str& names, const str& refused)
{
    static std::string kept[2];
    kept[0] = names.text();
    kept[1] = refused.text();
    vm::standard.names = kept[0];
    vm::standard.refused = kept[1];
    vm::standard.bytes = vm::border::standard_image(&vm::standard.size);
}
}  // namespace snakehead::loading
#endif
