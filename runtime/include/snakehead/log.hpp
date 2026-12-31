// SPDX-License-Identifier: MIT
// snakehead.log (docs/design/log.md): what a log call of compiled code becomes, and a host's API for
// its records. stdlib/_snakehead_log.py is the module a program sees; it holds everything that
// calls the program's own functions. Here is the rest: whether a call's level is wanted, the
// values of a record converted from any type, the redaction, the lines, and the built-in sinks.
//
//     if (snakehead::log::on<"app", 20>()) {
//         auto made = snakehead::log::emit("app", 20, "loaded", "path items", "app.py", 12, "load", path, n);
//         ...   // a sink of the program's is to see it: made holds the values
//     }
#pragma once

#include "any.hpp"
#include "dict.hpp"
#include "list.hpp"
#include "str.hpp"

#ifndef SNAKEHEAD_IN_MODULE
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>
#endif

#ifndef SNAKEHEAD_EXPORT
#define SNAKEHEAD_EXPORT
#endif

SNAKEHEAD_EXPORT namespace snakehead::log {

// (no ERROR: a macro of <windows.h>)
inline constexpr int level_debug = 10, level_info = 20, level_warning = 30, level_error = 40, level_critical = 50;

// -- whether a record is wanted -----------------------------------------------------------------

// The records of one level under one logger's name, as calls of the program make them. `on`: 0 none
// is wanted, 1 each is, 2 not known yet (the first call finds out). Every configure() sets it again.
struct Site {
    std::atomic<std::uint8_t> on{2};
    const char* name;   // "": calls on a Logger, whose name is known when they run
    int level;
    Site* next = nullptr;
};

// A logger's name as a template argument.
template <std::size_t N>
struct Name {
    char text[N];
    consteval Name(const char (&s)[N])
    {
        for (std::size_t i = 0; i < N; ++i)
            text[i] = s[i];
    }
};

template <Name Logger, int Level>
inline constinit Site site{{2}, Logger.text, Level, nullptr};

SNAKEHEAD_COLD bool settle(Site& s);   // registers it, sets its byte, and gives it

// Whether a record of this level is wanted: of the logger's name, or with "" of any name.
template <Name Logger, int Level>
SNAKEHEAD_INLINE bool on()
{
    Site& s = site<Logger, Level>;
    const std::uint8_t v = s.on.load(std::memory_order_relaxed);
    if (v == 0) [[likely]]
        return false;
    return v == 1 || settle(s);
}

// -- values -------------------------------------------------------------------------------------

// A text of generated code: a literal, or a str.
struct Text {
    const char* data;
    std::size_t size;
    inline Text(const char* s) : data(s), size(std::string_view(s).size()) {}
    inline Text(std::string_view s) : data(s.data()), size(s.size()) {}
    inline Text(const str& s) : Text(s.view()) {}
    inline std::string_view view() const { return {data, size}; }
};

// The same with a name or a level known only when the program runs.
bool wanted(Text logger, Int level);
bool wanted_of_any(Int level);   // of the logger that wants the most, as on<"", level>()

// A record's value (docs/design/log.md, section 3): data, no object. The texts and the items are
// the program's, or in the Store of the record.
struct Value {
    enum class Kind : std::uint8_t {
        none,
        boolean,
        integer,
        digits,    // an int past 64 bits: its digits, a text
        real,
        text,
        list,      // size items
        dict,      // size keys, each followed by its value
    };
    Kind kind = Kind::none;
    bool b = false;
    std::uint32_t size = 0;
    union {
        std::int64_t i = 0;
        double f;
        const char* s;
        Value* items;
    };

    static inline Value of(bool v)
    {
        Value x;
        x.kind = Kind::boolean;
        x.b = v;
        return x;
    }
    static inline Value of(std::int64_t v)
    {
        Value x;
        x.kind = Kind::integer;
        x.i = v;
        return x;
    }
    static inline Value of(double v)
    {
        Value x;
        x.kind = Kind::real;
        x.f = v;
        return x;
    }
    static inline Value of(std::string_view v, Kind k = Kind::text)
    {
        Value x;
        x.kind = k;
        x.size = static_cast<std::uint32_t>(v.size());
        x.s = v.data();
        return x;
    }
    inline std::string_view text() const { return {s, size}; }
};

// What a record's converted values are kept in until it is written: a piece of the stack first.
class Store {
public:
    Store() = default;
    Store(const Store&) = delete;
    Store& operator=(const Store&) = delete;
    ~Store();
    std::string_view copy(std::string_view s);
    Value* values(std::size_t n);

private:
    void* take(std::size_t size);
    struct Piece {
        Piece* next;
    };
    Piece* more_ = nullptr;
    char* at_ = here_;
    std::size_t left_ = sizeof here_;
    alignas(std::max_align_t) char here_[512];
};

// The lists, dicts and exceptions a conversion is inside of: one met again is "<cycle>".
struct Path {
    const void* object;
    const Path* outer;
    inline bool holds(const void* o) const
    {
        for (const Path* p = this; p != nullptr; p = p->outer)
            if (p->object == o)
                return true;
        return false;
    }
};

class Convert {
public:
    inline explicit Convert(Store& store) : store(store) {}
    Store& store;
    const Path* path = nullptr;
    int depth = 0;   // the lists, tuples, dicts and exceptions it is inside of
    // One deeper than this many is the text "<more>": what walks a value calls itself for each
    static constexpr int deepest = 64;

    Value integer(Int v);
    inline Value text(std::string_view s) { return Value::of(store.copy(s)); }
    // an object by its repr(); what that raises becomes "<repr failed: ValueError: ...>"
    Value shown(void (*make)(const void* from, std::string& out), const void* from);
    // an object of a class that standard_class() gives by its str(), a time's made ISO 8601 (or a timedelta's seconds)
    Value standard(const Descriptor* d, void (*make)(const void* from, std::string& out), const void* from);
    Value exception(const BaseException* e, int depth = 0);
    Value any(const Any& a);
    Value dynamic_dict(const Any& a, char (*pairs)(const Any& a, DynPair pair, void* data));
    Value member(std::string_view repr);   // an Enum's, from its repr(): Color.RED
};

// Items gathered before their number is known (a list may change while an item's __repr__ runs).
class Items {
public:
    inline void add(const Value& v)
    {
        if (size_ == room_)
            grow();
        items_[size_++] = v;
    }
    Value done(Store& store, Value::Kind kind) const;   // kept in the store
    Items() = default;
    Items(const Items&) = delete;
    Items& operator=(const Items&) = delete;
    inline ~Items()
    {
        if (items_ != here_)
            delete[] items_;
    }

private:
    void grow();
    Value here_[8];
    Value* items_ = here_;
    std::size_t size_ = 0, room_ = 8;
};

// The class of the standard library's, of those a record keeps as their str() (docs/design/log.md, section 3), that d is; or null
const Descriptor* standard_class(const Descriptor* d);

template <class T>
struct IsList : std::false_type {};
template <class T>
struct IsList<list<T>> : std::true_type {};
template <class T>
struct IsList<tuple_of<T>> : std::true_type {};
template <class T>
struct IsDict : std::false_type {};
template <class V>
struct IsDict<dict<str, V>> : std::true_type {};
template <class T>
struct IsTuple : std::false_type {};
template <class... Ts>
struct IsTuple<std::tuple<Ts...>> : std::true_type {};
template <class A, class B>
struct IsTuple<std::pair<A, B>> : std::true_type {};
template <class T>
struct IsUnion : std::false_type {};
template <class... Ts>
struct IsUnion<snakehead::Union<Ts...>> : std::true_type {};

// A value of any type the compiler lets a log call take, as a record keeps it.
template <class T>
Value value(Convert& c, const T& x)
{
    if constexpr (std::is_same_v<T, bool>) {
        return Value::of(x);
    } else if constexpr (std::is_same_v<T, Int>) {
        return c.integer(x);
    } else if constexpr (std::is_same_v<T, std::uint64_t>) {
        return c.integer(Int(x));
    } else if constexpr (std::is_integral_v<T>) {
        return Value::of(static_cast<std::int64_t>(x));
    } else if constexpr (std::is_floating_point_v<T>) {
        return Value::of(static_cast<double>(x));
    } else if constexpr (std::is_same_v<T, str>) {
        return Value::of(x.view());
    } else if constexpr (std::is_array_v<T>) {
        return Value::of(std::string_view(x, std::extent_v<T> - 1));   // a literal
    } else if constexpr (std::is_same_v<T, std::monostate> || std::is_same_v<T, NoneType> || std::is_same_v<T, std::nullptr_t>) {
        return Value();
    } else if constexpr (std::is_same_v<T, Any>) {
        return c.any(x);
    } else if constexpr (IsUnion<T>::value) {
        return snakehead::visit([&](const auto& held) { return value(c, held); }, x);
    } else if constexpr (IsList<T>::value) {
        if (c.path != nullptr && c.path->holds(x.object()))
            return c.text("<cycle>");
        if (c.depth >= Convert::deepest)
            return c.text("<more>");
        ++c.depth;
        const Path here{x.object(), c.path};
        c.path = &here;
        Items items;
        if constexpr (requires { x.at_now(std::int64_t{0}); }) {
            for (std::int64_t i = 0;; ++i) {   // (an item's own __repr__ may change the list)
                const auto item = x.at_now(i);
                if (!item)
                    break;
                items.add(value(c, *item));
            }
        } else {
            for (const auto& item : x)
                items.add(value(c, item));
        }
        c.path = here.outer;
        --c.depth;
        return items.done(c.store, Value::Kind::list);
    } else if constexpr (IsTuple<T>::value) {
        if (c.depth >= Convert::deepest)
            return c.text("<more>");
        ++c.depth;
        Items items;
        std::apply([&](const auto&... xs) { (items.add(value(c, xs)), ...); }, x);
        --c.depth;
        return items.done(c.store, Value::Kind::list);
    } else if constexpr (IsDict<T>::value) {
        if (c.path != nullptr && c.path->holds(x.object()))
            return c.text("<cycle>");
        if (c.depth >= Convert::deepest)
            return c.text("<more>");
        ++c.depth;
        const Path here{x.object(), c.path};
        c.path = &here;
        Items items;
        const T held = x.stable();   // (as print walks one)
        for (auto [k, v] : held.items()) {
            items.add(Value::of(k.view()));
            items.add(value(c, v));
        }
        c.path = here.outer;
        --c.depth;
        return items.done(c.store, Value::Kind::dict);
    } else if constexpr (std::is_enum_v<T>) {
        return c.member(repr_text(x));
    } else if constexpr (std::is_pointer_v<T> && std::is_base_of_v<BaseException, std::remove_cv_t<std::remove_pointer_t<T>>>) {
        return x == nullptr ? Value() : c.exception(x);
    } else if constexpr (std::is_pointer_v<T> && std::is_base_of_v<Object, std::remove_cv_t<std::remove_pointer_t<T>>>) {
        if (x == nullptr)
            return Value();
        if constexpr (requires { x->str_(); })
            if (const Descriptor* d = standard_class(descriptor_of(x)); d != nullptr)
                return c.standard(d, [](const void* p, std::string& out) { out = str_text(*static_cast<const T*>(p)); }, &x);
        return c.shown([](const void* p, std::string& out) { out = repr_text(*static_cast<const T*>(p)); }, &x);
    } else {
        return c.shown([](const void* p, std::string& out) { out = repr_text(*static_cast<const T*>(p)); }, &x);
    }
}

// A record's values, which are a dict: it is no level of theirs.
inline Value values_of(Convert& c, const dict<str, Any>& d)
{
    c.depth = -1;
    const Value v = value(c, d);
    c.depth = 0;
    return v;
}

// -- a record -----------------------------------------------------------------------------------

// A level as the runtime keeps one: of 64 bits, and never the end of them, which stands for none at all.
std::int64_t level_number(Int level);
// Any other int of a program's record: of 64 bits
std::int64_t number(Int v);

// A record's values by their keys, the first of a key winning; a value under a key of the redact
// list becomes "***", at any depth.
class Values {
public:
    inline explicit Values(Store& store) : store_(store) {}
    void add(std::string_view key, const Value& v);
    void add_all(const Value& dict);
    void add_record(const Value& dict);   // the same of a program's Record: a key that every line has gets another name
    inline std::size_t size() const { return size_; }
    inline std::string_view key(std::size_t i) const { return items_[2 * i].text(); }
    inline const Value& value(std::size_t i) const { return items_[2 * i + 1]; }
    Value dict() const;

private:
    Store& store_;
    Value here_[24];
    Value* items_ = here_;
    std::size_t size_ = 0, room_ = 12;
};

struct Record {
    std::int64_t time_ns;
    std::int64_t level;
    std::string_view logger, msg, file, func, span, trace_id, span_id;
    std::int64_t line;
    std::int64_t thread;
    bool main_thread;
    const Values* values;
};

// Converted values as the program's Record keeps them, and back.
dict<str, Any> to_dict(const Value& v);

// While one lives, the settings this thread has seen are not freed: a record may hold their values.
class Reading {
public:
    Reading();
    ~Reading();
    Reading(const Reading&) = delete;
    Reading& operator=(const Reading&) = delete;
};

// What the compiler's call hands over, before the values.
class Call {
public:
    inline Call(Text logger, Int level, Text msg, Text keys, Text file, Int line, Text func)
        : values_(store_), convert_(store_), logger_(logger), msg_(msg), file_(file), func_(func), keys_(keys.view()),
          level_(level_number(level)), line_(line.value())
    {
    }
    template <class T>
    void add(const T& x)
    {
        const std::size_t end = keys_.find(' ');
        values_.add(keys_.substr(0, end), value(convert_, x));
        keys_.remove_prefix(end == std::string_view::npos ? keys_.size() : end + 1);
    }
    inline void bound(const dict<str, Any>& d) { values_.add_all(values_of(convert_, d)); }
    // the record written, where only built-in sinks want it; else false, and values() are the record's
    bool written();
    bool dropped() const;   // made while this thread's sink handles a record
    inline snakehead::Union<dict<str, Any>, std::monostate> finish()
    {
        if (written())
            return std::monostate{};
        return to_dict(values_.dict());
    }
    // (the VM's, whose values it converts itself)
    inline Convert& convert() { return convert_; }
    inline Values& values() { return values_; }

private:
    Reading reading_;
    Store store_;
    Values values_;
    Convert convert_;
    Text logger_, msg_, file_, func_;
    std::string_view keys_;
    std::int64_t level_, line_;
};

template <class... Ts>
snakehead::Union<dict<str, Any>, std::monostate> emit(Text logger, Int level, Text msg, Text keys, Text file, Int line, Text func, const Ts&... xs)
{
    Call call(logger, level, msg, keys, file, line, func);
    if (call.dropped())
        return std::monostate{};
    {
        const Unrooted runtime_frame;   // (an object's __repr__ may run)
        (call.add(xs), ...);
    }
    return call.finish();
}

// The same on a Logger, whose own values come after the call's.
template <class... Ts>
snakehead::Union<dict<str, Any>, std::monostate> emit_bound(const dict<str, Any>& bound, Text logger, Int level, Text msg, Text keys, Text file, Int line,
                                                        Text func, const Ts&... xs)
{
    Call call(logger, level, msg, keys, file, line, func);
    if (call.dropped())
        return std::monostate{};
    {
        const Unrooted runtime_frame;
        (call.add(xs), ...);
        call.bound(bound);
    }
    return call.finish();
}

// bind(**values), logger(name, **values), r.with_values(**values): the values converted, not redacted.
template <class... Ts>
dict<str, Any> converted(Text keys, const Ts&... xs)
{
    Store store;
    Convert c(store);
    Items items;
    {
        const Unrooted runtime_frame;
        std::string_view left = keys.view();
        [[maybe_unused]] const auto one = [&](const auto& x) {
            const std::size_t end = left.find(' ');
            items.add(Value::of(left.substr(0, end)));
            items.add(value(c, x));
            left.remove_prefix(end == std::string_view::npos ? left.size() : end + 1);
        };
        (one(xs), ...);
    }
    return to_dict(items.done(store, Value::Kind::dict));
}

// -- what stdlib/_snakehead_log.py calls ----------------------------------------------------------

dict<str, Any> clean(const dict<str, Any>& values);   // converted again (a program may have put anything in) and redacted
void set_level(Int level);
void set_levels(Text spec);      // "app.db=10,app=20"; replaces what an earlier configure() gave
void set_redact(Text keys);      // the keys in lower case, a newline after each
void set_values(const dict<str, Any>& values);
// A plan of built-in sinks: a number, the same for the same plan. kind 1: stderr(), 2: Text, 3: Json
Int plan(Int kind, Int stream, bool color, bool time);
// One that appends to a file (docs/design/log.md, section 5, File), or the error it could not be opened with, below 0
Int file_plan(Text path, bool text, Int max_bytes, Int keep);
str error_text(Int code);        // os.strerror(code)
Int tee_plan(Text parts);        // "10:3 40:1": a level and a plan each
// Where records go: those below `low` to the plan (0: nowhere), the others to the program's sink
void set_route(Int plan, Int low);        // of the process
void push_route(Int plan, Int low);       // of this thread, for a `with`
void pop_route();
bool enter_sink();               // false where this thread's sink is handling a record already
void leave_sink();
void complain(Int kind, Text text);   // one line on stderr, the first time for each kind
bool same(const Object* a, const Object* b);
template <class R, class... A>
bool same_function(const fn<R(A...)>& a, const fn<R(A...)>& b) { return a.object() == b.object(); }
Int now();
Int thread();                    // threading.get_ident(), 1 in a program without threads
// A record of the program's written by a plan, or as a line of text (kind 2) or JSON (3)
void write(Int plan, Int time_ns, Int level, Text logger, Text msg, const dict<str, Any>& values, Text file, Int line, Text func, Int thread, Text span,
           Text trace_id, Text span_id);
str format(Int kind, bool color, bool time, Int time_ns, Int level, Text logger, Text msg, const dict<str, Any>& values, Text file, Int line, Text func,
           Int thread, Text span, Text trace_id, Text span_id);

// The same with the values converted already (the VM's, whose own are not C++'s)
void set_values(const Value& values);
Value clean(Store& store, const Value& values);
void write(Int plan, Record r, const Value& values);
std::string format(Int kind, bool color, bool time, Record r, const Value& values);

// -- a host's (docs/hosts.md, "A host's log") ------------------------------------------------------

// One record, as views that are valid during the call only. The values as JSON: to_json().
struct HostRecord {
    std::int64_t time_ns;   // since 1970, UTC
    int level;
    std::string_view logger, msg, file, func, span, trace_id, span_id;
    int line;
    std::int64_t thread;
    bool main_thread;
    std::span<const std::string_view> keys;
    std::span<const Value> values;   // one for each key
};
// Takes the place of stderr(), what a program has where it names no sink; null: stderr() again. Called on the
// thread that logs, inside the script's call, with no lock held: it must not run script code, enter the
// runtime or collect. A sink that waits holds up the other threads' collections: queue a copy, and return.
using HostSink = void (*)(const HostRecord& r, void* data);
void set_host_sink(HostSink sink, void* data);
void set_level(std::string_view prefix, int level);   // as configure(levels=)'s, "" for all: configure() may change it
void apply(std::string_view spec);                    // in SNAKEHEAD_LOG's syntax, and over configure() as it
// The record's line, with its newline: into out (size bytes at most, no NUL after it); how long it is.
std::size_t to_json(const HostRecord& r, char* out, std::size_t size);
std::size_t to_text(const HostRecord& r, char* out, std::size_t size);
// A record of the host's own, through the levels and the sinks of the program: inside a host entry, on the
// thread that runs script code, as it may reach a function of the program's (compiled code's: the VM's go to
// the built-in sinks alone). Its values: Value::of(...).
void emit(int level, std::string_view logger, std::string_view msg, std::span<const std::string_view> keys, std::span<const Value> values);

using Deliver = void (*)(dict<str, Any> values, str logger, Int level, str msg, str file, Int line, str func);
void set_deliver(Deliver f);   // stdlib/_snakehead_log.py's way to the program's sink
// (what the compiler writes for the declaration in that module, which nothing calls: a function value has no address)
inline void set_deliver(const fn<void(dict<str, Any>, str, Int, str, str, Int, str)>&) {}

// Set while a job runs on this thread: its records go to built-in sinks only.
class InJob {
public:
    InJob();
    ~InJob();
    InJob(const InJob&) = delete;
    InJob& operator=(const InJob&) = delete;

private:
    bool before_;
};

}  // namespace snakehead::log
