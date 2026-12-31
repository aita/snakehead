// SPDX-License-Identifier: MIT
// Snakehead runtime, snakehead.log (docs/design/log.md): the levels, SNAKEHEAD_LOG, values and their
// redaction, the lines of text and JSON, the built-in sinks.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <vector>
#if !defined(SNAKEHEAD_MCU)
#include <fcntl.h>
#endif
#if defined(_WIN32)
#include <io.h>
#include <sys/stat.h>
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN   // (else it defines `small`)
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#elif !defined(SNAKEHEAD_MCU)
#include <unistd.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/number.hpp"
#include "snakehead/core/text.hpp"
#include "snakehead/core/unicode.hpp"
#include "snakehead/dynamic.hpp"
#include "snakehead/host.h"
#include "snakehead/log.hpp"
#include "snakehead/modules.hpp"
#include "snakehead/os.hpp"
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_VM_THREADS)
#include "snakehead/threads.hpp"
#endif
#endif

namespace snakehead::log {

namespace {

// -- the settings --------------------------------------------------------------------------------

struct Level {
    std::string name;
    std::int64_t level;
};

struct Route {
    std::int64_t plan;   // for records below `low` (0: none)
    std::int64_t low;    // the program's sink takes the others
};

constexpr std::int64_t never = INT64_MAX;

// What configure() and SNAKEHEAD_LOG came to: never changed once other threads can see it. One that a
// change replaced is freed by the first change that finds no thread reading (Reading).
struct Config {
    std::int64_t level = level_info;          // as configure() was told
    std::vector<Level> levels;
    std::int64_t base = level_info;           // with SNAKEHEAD_LOG's over them
    std::vector<Level> names;
    std::vector<std::string> redact;
    int format = 0;                     // SNAKEHEAD_LOG's, of stderr(): 2 text, 3 JSON
    std::uint32_t redact_starts = 0;    // a bit for each first letter there is among them
    const Value* values = nullptr;      // a dict's, or null
    std::shared_ptr<Store> values_store;   // what holds it, with every settings that have the same
    Route route{1, never};
};

// A plan of built-in sinks (log.stderr(), Text(sys.stderr), a tee of them...): the same numbers for the
// same plan, so there are as many as the program writes different ones.
struct LogFile;
struct Plan {
    std::int64_t kind;   // 1 stderr(), 2 text, 3 JSON, 4 a tee
    std::int64_t stream = 2;
    bool color = false, time = true;
    struct Part {
        std::int64_t level, plan;
    };
    std::vector<Part> parts;
    std::string spelled;   // a tee's parts as they were given
    LogFile* file = nullptr;   // of File(): the lines go there
};

struct Environment {
    bool read = false;
    int format = 0;   // 2 text, 3 JSON
    bool has_level = false;
    std::int64_t level = level_info;
    std::vector<Level> names;
};

snakehead::os::mutex settings_lock;   // over the writes of all that follows
std::atomic<const Config*> current{nullptr};
std::atomic<std::uint32_t> readers{0};   // the threads with a Reading
std::vector<const Config*>* replaced = nullptr;
std::vector<const Plan*>* plans = nullptr;
std::vector<LogFile*>* files = nullptr;
Site* sites = nullptr;
Environment environment;
std::atomic<std::uint32_t> complained{0};

struct Host {
    HostSink sink;
    void* data;
};
std::atomic<const Host*> host{nullptr};   // (never freed: another thread may be calling it)
std::atomic<Deliver> deliver{nullptr};

struct Thread {
    std::vector<Route>* routes = nullptr;   // the `with log.to(...)` blocks this thread is in
    bool in_sink = false;
    bool in_job = false;
    std::uint32_t readings = 0;
    ~Thread() { delete routes; }
};
thread_local Thread here;

bool under(std::string_view name, std::string_view prefix)
{
    return name.size() >= prefix.size() && name.substr(0, prefix.size()) == prefix
           && (name.size() == prefix.size() || name[prefix.size()] == '.');
}

std::int64_t level_of(const Config& c, std::string_view name)
{
    std::int64_t level = c.base;
    std::size_t longest = 0;
    for (const Level& l : c.names)
        if (l.name.size() >= longest && under(name, l.name)) {
            longest = l.name.size();
            level = l.level;
        }
    return level;
}

std::int64_t lowest(const Config& c)
{
    std::int64_t level = c.base;
    for (const Level& l : c.names)
        level = std::min(level, l.level);
    return level;
}

int write_out(std::int64_t stream, std::string_view line) { return snakehead::detail::write_whole(stream == 2, line); }

// A line put together: on the stack while it is short.
class Line {
public:
    Line() = default;
    Line(const Line&) = delete;
    Line& operator=(const Line&) = delete;
    ~Line()
    {
        if (begin_ != here_)
            std::free(begin_);
    }
    // n bytes more to write to, which count as written
    char* more(std::size_t n)
    {
        if (static_cast<std::size_t>(end_ - at_) < n) [[unlikely]]
            grow(n);
        char* p = at_;
        at_ += n;
        return p;
    }
    void append(const char* s, std::size_t n) { std::memcpy(more(n), s, n); }
    void append(std::size_t n, char c) { std::memset(more(n), c, n); }
    Line& operator+=(char c)
    {
        *more(1) = c;
        return *this;
    }
    Line& operator+=(std::string_view s)
    {
        append(s.data(), s.size());
        return *this;
    }
    // what write(buffer) writes, n bytes at most, and says how many
    template <class Write>
    void put(std::size_t n, Write write)
    {
        char* p = more(n);
        at_ = p + write(p);
    }
    std::size_t size() const { return static_cast<std::size_t>(at_ - begin_); }
    bool empty() const { return at_ == begin_; }
    std::string_view view() const { return {begin_, size()}; }

private:
    void grow(std::size_t n)
    {
        const std::size_t used = size(), room = std::max(2 * static_cast<std::size_t>(end_ - begin_), used + n);
        auto* bigger = static_cast<char*>(std::malloc(room));
        if (bigger == nullptr)
            std::abort();
        std::memcpy(bigger, begin_, used);
        if (begin_ != here_)
            std::free(begin_);
        begin_ = bigger;
        at_ = bigger + used;
        end_ = bigger + room;
    }
    char here_[1024];
    char* begin_ = here_;
    char* at_ = here_;
    char* end_ = here_ + sizeof here_;
};

void append_escaped(Line& out, std::string_view s);

void complain_once(int kind, std::string_view text)
{
    const std::uint32_t bit = std::uint32_t{1} << kind;
    if ((complained.fetch_or(bit, std::memory_order_relaxed) & bit) != 0)
        return;
    Line line;
    line += "snakehead.log: ";
    append_escaped(line, text);
    line += '\n';
    write_out(2, line.view());
}

// -- SNAKEHEAD_LOG --------------------------------------------------------------------------------

std::string_view trimmed(std::string_view s)
{
    while (!s.empty() && (s.front() == ' ' || s.front() == '\t'))
        s.remove_prefix(1);
    while (!s.empty() && (s.back() == ' ' || s.back() == '\t'))
        s.remove_suffix(1);
    return s;
}

bool level_named(std::string_view word, std::int64_t& level)
{
    std::string w;
    for (const char c : word)
        w += c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c;
    static constexpr struct {
        const char* name;
        int level;
    } known[] = {{"debug", level_debug}, {"info", level_info}, {"warning", level_warning}, {"error", level_error}, {"critical", level_critical}};
    for (const auto& k : known)
        if (w == k.name) {
            level = k.level;
            return true;
        }
    return false;
}

void parse(Environment& e, std::string_view spec, Line& problems)
{
    while (!spec.empty()) {
        const std::size_t end = spec.find(',');
        const std::string_view word = trimmed(spec.substr(0, end));
        spec.remove_prefix(end == std::string_view::npos ? spec.size() : end + 1);
        if (word.empty())
            continue;
        const std::size_t eq = word.find('=');
        std::int64_t level = 0;
        if (eq == std::string_view::npos) {
            if (word == "json" || word == "text")
                e.format = word == "json" ? 3 : 2;
            else if (level_named(word, level)) {
                e.has_level = true;
                e.level = level;
            } else {
                problems += "snakehead.log: SNAKEHEAD_LOG: unknown level '";
                append_escaped(problems, word);
                problems += "'\n";
            }
            continue;
        }
        const std::string_view name = trimmed(word.substr(0, eq)), value = trimmed(word.substr(eq + 1));
        if (!level_named(value, level)) {
            problems += "snakehead.log: SNAKEHEAD_LOG: unknown level '";
            append_escaped(problems, value);
            problems += "'\n";
            continue;
        }
        std::erase_if(e.names, [&](const Level& l) { return l.name == name; });
        e.names.push_back({std::string(name), level});
    }
}

// What the program set with the environment's over it: what the variable says of a name holds for
// every name under it, and a level alone for all.
void merge(Config& c)
{
    c.base = environment.has_level ? environment.level : c.level;
    c.format = environment.format;
    c.names.clear();
    if (!environment.has_level)
        for (const Level& l : c.levels) {
            const bool taken = std::any_of(environment.names.begin(), environment.names.end(),
                                           [&](const Level& e) { return under(l.name, e.name); });
            if (!taken)
                c.names.push_back(l);
        }
    c.names.insert(c.names.end(), environment.names.begin(), environment.names.end());
}

void set_redact_keys(Config& c, std::string_view keys)
{
    c.redact.clear();
    c.redact_starts = 0;
    while (!keys.empty()) {
        const std::size_t end = keys.find('\n');
        c.redact.emplace_back(keys.substr(0, end));
        const std::string& k = c.redact.back();
        // (a key outside ASCII may be lowered from any letter: every key is looked at)
        c.redact_starts |= k.empty() || static_cast<unsigned char>(k[0]) >= 0x80 ? ~std::uint32_t{0} : std::uint32_t{1} << (k[0] & 31);
        keys.remove_prefix(end == std::string_view::npos ? keys.size() : end + 1);
    }
}

// (under settings_lock)
void publish(const Config* c)
{
    if (const Config* before = current.exchange(c, std::memory_order_seq_cst); before != nullptr) {
        if (replaced == nullptr)
            replaced = new std::vector<const Config*>;
        replaced->push_back(before);
        // (a thread that starts to read after this load counts itself first, and so finds c)
        if (readers.load(std::memory_order_seq_cst) == 0) {
            for (const Config* old : *replaced)
                delete old;
            replaced->clear();
        }
    }
    for (Site* s = sites; s != nullptr; s = s->next) {
        const std::int64_t from = s->name[0] == '\0' ? lowest(*c) : level_of(*c, s->name);
        s->on.store(s->level >= from ? 1 : 0, std::memory_order_relaxed);
    }
}

// The settings, made at the first record or configure(). (under settings_lock)
const Config& settings(Line& problems)
{
    const Config* c = current.load(std::memory_order_acquire);
    if (c != nullptr)
        return *c;
    if (!environment.read) {
        environment.read = true;
#if !defined(SNAKEHEAD_MCU) && !defined(__EMSCRIPTEN__)
        if (snakehead::detail::stand_alone)   // under a host the environment is the host's
            if (const char* spec = std::getenv("SNAKEHEAD_LOG"); spec != nullptr)
                parse(environment, spec, problems);
#endif
    }
    auto* made = new Config;
    set_redact_keys(*made, "password\npasswd\nsecret\nauthorization\ncookie\napi_key\naccess_token\nrefresh_token\nprivate_key\n");
    merge(*made);
    publish(made);
    return *made;
}

// The settings: good while a Reading of the caller's lives
const Config& config()
{
    if (const Config* c = current.load(std::memory_order_seq_cst); c != nullptr) [[likely]]
        return *c;
    Line problems;
    const Config* c;
    {
        std::lock_guard<snakehead::os::mutex> hold(settings_lock);
        c = &settings(problems);
    }
    if (!problems.empty())
        write_out(2, problems.view());
    return *c;
}

template <class Change>
void change(Change how)
{
    (void)config();
    Line none;
    std::lock_guard<snakehead::os::mutex> hold(settings_lock);
    auto* next = new Config(settings(none));
    how(*next);
    merge(*next);
    publish(next);
}

// -- lines ---------------------------------------------------------------------------------------

// s in a line of text: what str.isprintable() refuses is written as repr() writes it.
void append_escaped(Line& out, std::string_view s)
{
    for (std::size_t at = 0; at < s.size();) {
        const auto c = static_cast<unsigned char>(s[at]);
        if (c >= 0x20 && c < 0x7f) {
            out += s[at++];
            continue;
        }
        const snk_utf8_point p = snk_utf8_decode(s.data(), s.size(), at);
        if (snk_unicode_is_printable(p.code))
            out.append(s.data() + at, p.next - at);
        else
            out.put(snk_escape_max, [&](char* to) { return snk_escape(to, p.code); });
        at = p.next;
    }
}

bool plain(std::string_view s)
{
    if (s.empty())
        return false;
    for (std::size_t at = 0; at < s.size();) {
        const auto c = static_cast<unsigned char>(s[at]);
        if (c == ' ' || c == '=' || c == '\'' || c == '"')
            return false;
        if (c >= 0x20 && c < 0x7f) {
            ++at;
            continue;
        }
        const snk_utf8_point p = snk_utf8_decode(s.data(), s.size(), at);
        if (!snk_unicode_is_printable(p.code))
            return false;
        at = p.next;
    }
    return true;
}

void append_word(Line& out, std::string_view s)
{
    if (plain(s))
        out += s;
    else
        out += repr(str(s)).view();
}

void append_int(Line& out, std::int64_t v)
{
    out.put(snk_int_text_max, [&](char* to) { return snk_i64_text(to, v); });
}

// v in `width` digits (at least 0, and below 10 ** width)
void append_padded(Line& out, std::int64_t v, int width)
{
    char* p = out.more(static_cast<std::size_t>(width));
    auto left = static_cast<std::uint32_t>(v);
    while (width > 0) {
        p[--width] = static_cast<char>('0' + left % 10);
        left /= 10;
    }
}

void append_level(Line& out, std::int64_t level)
{
    static constexpr const char* names[] = {"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"};
    const std::int64_t k = level < level_debug ? 0 : level >= level_critical ? 4 : level / 10 - 1;
    out += names[k];
    const std::int64_t off = level - (k + 1) * 10;
    if (off != 0) {
        if (off > 0)
            out += '+';
        append_int(out, off);
    }
}

// An exception's dict (Convert::exception), by its first keys: a Record's values are plain dicts.
bool is_exception(const Value& v)
{
    return v.kind == Value::Kind::dict && v.size >= 3 && v.items[0].text() == "type" && v.items[1].kind == Value::Kind::text
           && v.items[2].text() == "message" && v.items[3].kind == Value::Kind::text && v.items[4].text() == "frames"
           && v.items[5].kind == Value::Kind::list;
}

const Value* find(const Value& dict, std::string_view key)
{
    for (std::uint32_t i = 0; i < dict.size; ++i)
        if (dict.items[2 * i].text() == key)
            return &dict.items[2 * i + 1];
    return nullptr;
}

// A value as repr() shows it, inside a list
void append_repr(Line& out, const Value& v)
{
    switch (v.kind) {
    case Value::Kind::none: out += "None"; break;
    case Value::Kind::boolean: out += v.b ? "True" : "False"; break;
    case Value::Kind::integer: append_int(out, v.i); break;
    case Value::Kind::digits: out += v.text(); break;
    case Value::Kind::real: out.put(snk_float_repr_max, [&](char* to) { return snk_float_repr(to, v.f); }); break;
    case Value::Kind::text: out += repr(str(v.text())).view(); break;
    case Value::Kind::list:
        out += '[';
        for (std::uint32_t i = 0; i < v.size; ++i) {
            if (i > 0)
                out += ", ";
            append_repr(out, v.items[i]);
        }
        out += ']';
        break;
    case Value::Kind::dict:
        out += '{';
        for (std::uint32_t i = 0; i < v.size; ++i) {
            if (i > 0)
                out += ", ";
            append_repr(out, v.items[2 * i]);
            out += ": ";
            append_repr(out, v.items[2 * i + 1]);
        }
        out += '}';
        break;
    }
}

struct TextLine {
    Line& out;
    bool color;
    Line below = {};   // the tracebacks' lines

    void paint(const char* code)
    {
        if (color) {
            out += "\x1b[";
            out += code;
            out += 'm';
        }
    }
    void plain_again() { paint("0"); }

    void headline(const Value& e, Line& to)
    {
        if (color)
            to += "\x1b[31m";
        append_escaped(to, e.items[1].text());
        if (color)
            to += "\x1b[0m";
        if (!e.items[3].text().empty()) {
            to += ": ";
            append_escaped(to, e.items[3].text());
        }
    }

    void begin_below() { below += color ? "\n\x1b[2m  " : "\n  "; }
    void end_below()
    {
        if (color)
            below += "\x1b[0m";
    }

    void traceback(const Value& e)
    {
        const Value& frames = e.items[5];
        if (frames.size > 0) {
            begin_below();
            below += "Traceback (most recent call last):";
            end_below();
        }
        for (std::uint32_t i = 0; i < frames.size; ++i) {
            const Value& f = frames.items[i];
            if (f.kind != Value::Kind::dict)
                continue;
            const Value *file = find(f, "file"), *line = find(f, "line"), *func = find(f, "func");
            begin_below();
            below += "  File \"";
            if (file != nullptr && file->kind == Value::Kind::text)
                append_escaped(below, file->text());
            below += "\", line ";
            if (line != nullptr)
                append_repr(below, *line);
            below += ", in ";
            if (func != nullptr && func->kind == Value::Kind::text)
                append_escaped(below, func->text());
            end_below();
        }
        if (const Value* notes = find(e, "notes"); notes != nullptr && notes->kind == Value::Kind::list)
            for (std::uint32_t i = 0; i < notes->size; ++i)
                if (notes->items[i].kind == Value::Kind::text) {
                    begin_below();
                    below += "note: ";
                    append_escaped(below, notes->items[i].text());
                    end_below();
                }
        for (const char* why : {"cause", "context"})
            if (const Value* next = find(e, why); next != nullptr) {
                below += "\n  ";
                below += why[1] == 'a' ? "caused by " : "while handling ";
                if (is_exception(*next)) {
                    headline(*next, below);
                    traceback(*next);
                } else if (next->kind == Value::Kind::text)
                    append_escaped(below, next->text());
                else
                    append_repr(below, *next);
            }
    }

    void pair(std::string_view key, const Value& v)
    {
        if (v.kind == Value::Kind::dict && v.size > 0 && !is_exception(v)) {
            for (std::uint32_t i = 0; i < v.size; ++i) {
                Line inner;
                inner += key;
                inner += '.';
                append_word(inner, v.items[2 * i].text());
                pair(inner.view(), v.items[2 * i + 1]);
            }
            return;
        }
        out += ' ';
        paint("2");
        out += key;
        out += '=';
        if (color)
            plain_again();
        if (is_exception(v)) {
            headline(v, out);
            traceback(v);
        } else if (v.kind == Value::Kind::text)
            append_word(out, v.text());
        else
            append_repr(out, v);
    }
};

void text_line(Line& out, const Record& r, bool color, bool time)
{
    TextLine line{out, color};
    if (time) {
        const std::int64_t second = r.time_ns / 1'000'000'000 - (r.time_ns % 1'000'000'000 < 0 ? 1 : 0);
        // (a zone's offset changes on a quarter of an hour at the earliest)
        static thread_local std::int64_t quarter = INT64_MIN, offset = 0;
        if (quarter != second / 900) {
            quarter = second / 900;
            (void)snakehead::time::local_offset_of(second, offset);
        }
        const std::int64_t day = ((second + offset) % 86400 + 86400) % 86400;
        line.paint("2");
        append_padded(out, day / 3600, 2);
        out += ':';
        append_padded(out, day / 60 % 60, 2);
        out += ':';
        append_padded(out, day % 60, 2);
        out += '.';
        append_padded(out, (r.time_ns - second * 1'000'000'000) / 1'000'000, 3);
        line.plain_again();
        out += ' ';
    }
    line.paint(r.level >= level_error ? "1;31" : r.level >= level_warning ? "33" : r.level >= level_info ? "32" : "90");
    const std::size_t before = out.size();
    append_level(out, r.level);
    const std::size_t width = out.size() - before;
    line.plain_again();
    out.append(width < 7 ? 8 - width : 1, ' ');
    line.paint("2");
    append_escaped(out, r.logger);
    if (!r.span.empty()) {
        out += '[';
        append_escaped(out, r.span);
        out += ']';
    }
    out += ':';
    line.plain_again();
    out += ' ';
    append_escaped(out, r.msg);
    for (std::size_t i = 0; i < r.values->size(); ++i) {
        Line key;
        append_word(key, r.values->key(i));
        line.pair(key.view(), r.values->value(i));
    }
    out += line.below.view();
    out += '\n';
}

// Whether one of eight bytes is a control character, a quote, a backslash or 0xED (which begins a lone surrogate)
bool escapes(std::uint64_t eight)
{
    constexpr std::uint64_t ones = 0x0101010101010101, highs = 0x8080808080808080;
    const auto has = [&](std::uint64_t c) {
        const std::uint64_t x = eight ^ (ones * c);
        return (x - ones) & ~x;
    };
    return ((((eight - ones * 0x20) & ~eight) | has('"') | has('\\') | has(0xED)) & highs) != 0;
}

struct Escaped {
    bool is[256] = {};
    constexpr Escaped()
    {
        for (int c = 0; c < 0x20; ++c)
            is[c] = true;
        is[static_cast<int>('"')] = is[static_cast<int>('\\')] = is[0xED] = true;
    }
};
constexpr Escaped escaped;

// The first such byte at or after `at`, or the end
std::size_t to_escape(std::string_view s, std::size_t at)
{
    for (std::uint64_t eight; at + 8 <= s.size(); at += 8) {
        std::memcpy(&eight, s.data() + at, 8);
        if (escapes(eight))
            break;
    }
    while (at < s.size() && !escaped.is[static_cast<unsigned char>(s[at])])
        ++at;
    return at;
}

// A text of 1 to 16 bytes with nothing to escape, quoted: most keys, names and values. Two pieces that overlap where it is not
// 8 or 16 long are looked at and stored.
template <class Piece>
bool append_short(Line& out, std::string_view s)
{
    Piece first, last;
    const std::size_t at = s.size() - sizeof(Piece);
    std::memcpy(&first, s.data(), sizeof first);
    std::memcpy(&last, s.data() + at, sizeof last);
    if constexpr (sizeof(Piece) == 8) {
        if (escapes(first) || escapes(last))
            return false;
    } else {
        // (the bytes neither has are no character that is escaped)
        constexpr std::uint64_t blank = sizeof(Piece) == 4 ? 0 : 0x2020202000000000;
        constexpr int shift = 8 * static_cast<int>(sizeof(Piece));
        std::uint64_t both = blank | std::uint64_t{first} | std::uint64_t{last} << shift;
        if constexpr (sizeof(Piece) == 1)
            both |= 0x20200000;
        if (escapes(both))
            return false;
    }
    char* to = out.more(s.size() + 2);
    to[0] = '"';
    std::memcpy(to + 1, &first, sizeof first);
    std::memcpy(to + 1 + at, &last, sizeof last);
    to[s.size() + 1] = '"';
    return true;
}

void append_json(Line& out, std::string_view s)
{
    static constexpr char hex[] = "0123456789abcdef";
    if (const std::size_t n = s.size(); n <= 16 && n > 0)
        if (n >= 8   ? append_short<std::uint64_t>(out, s)
            : n >= 4 ? append_short<std::uint32_t>(out, s)
            : n >= 2 ? append_short<std::uint16_t>(out, s)
                     : append_short<std::uint8_t>(out, s))
            return;
    out += '"';
    std::size_t kept = 0;   // where what is copied as it is begins
    for (std::size_t at = 0; at < s.size(); ++at) {
        at = to_escape(s, at);
        if (at == s.size())
            break;
        const auto c = static_cast<unsigned char>(s[at]);
        // (a lone surrogate: ED A0..BF and one more byte)
        const bool surrogate = c == 0xED && at + 2 < s.size() && static_cast<unsigned char>(s[at + 1]) >= 0xA0;
        if (c >= 0x20 && c != '"' && c != '\\' && !surrogate)
            continue;
        out.append(s.data() + kept, at - kept);
        out += '\\';
        std::uint32_t code = c;
        switch (c) {
        case '"': out += '"'; break;
        case '\\': out += '\\'; break;
        case '\n': out += 'n'; break;
        case '\t': out += 't'; break;
        case '\r': out += 'r'; break;
        case '\b': out += 'b'; break;
        case '\f': out += 'f'; break;
        default:
            if (surrogate) {
                code = snk_utf8_decode(s.data(), s.size(), at).code;
                at += 2;
            }
            out += 'u';
            for (int shift = 12; shift >= 0; shift -= 4)
                out += hex[(code >> shift) & 15];
        }
        kept = at + 1;
    }
    out.append(s.data() + kept, s.size() - kept);
    out += '"';
}

void append_json(Line& out, const Value& v)
{
    switch (v.kind) {
    case Value::Kind::none: out += "null"; break;
    case Value::Kind::boolean: out += v.b ? "true" : "false"; break;
    case Value::Kind::integer: append_int(out, v.i); break;
    case Value::Kind::digits: out += v.text(); break;
    case Value::Kind::real:
        if (std::isfinite(v.f))
            append_repr(out, v);
        else {
            out += '"';
            append_repr(out, v);
            out += '"';
        }
        break;
    case Value::Kind::text: append_json(out, v.text()); break;
    case Value::Kind::list:
        out += '[';
        for (std::uint32_t i = 0; i < v.size; ++i) {
            if (i > 0)
                out += ',';
            append_json(out, v.items[i]);
        }
        out += ']';
        break;
    case Value::Kind::dict:
        out += '{';
        for (std::uint32_t i = 0; i < v.size; ++i) {
            if (i > 0)
                out += ',';
            append_json(out, v.items[2 * i].text());
            out += ':';
            append_json(out, v.items[2 * i + 1]);
        }
        out += '}';
        break;
    }
}

// 2026-12-24T09:57:16.123456Z
void append_utc(Line& out, std::int64_t time_ns)
{
    const std::int64_t second = time_ns / 1'000'000'000 - (time_ns % 1'000'000'000 < 0 ? 1 : 0);
    // the last second's text, up to the dot: most records come many to a second
    static thread_local struct {
        std::int64_t second = INT64_MIN;
        char text[20];
    } last;
    if (last.second == second) {
        out.append(last.text, sizeof last.text);
        append_padded(out, (time_ns - second * 1'000'000'000) / 1000, 6);
        out += 'Z';
        return;
    }
    const std::size_t start = out.size();
    const std::int64_t days = second / 86400 - (second % 86400 < 0 ? 1 : 0), day = second - days * 86400;
    // (the proleptic Gregorian calendar, years from March)
    const std::int64_t z = days + 719468, era = (z >= 0 ? z : z - 146096) / 146097, doe = z - era * 146097;
    const std::int64_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const std::int64_t mp = (5 * doy + 2) / 153, month = mp < 10 ? mp + 3 : mp - 9;
    append_padded(out, yoe + era * 400 + (month <= 2 ? 1 : 0), 4);
    out += '-';
    append_padded(out, month, 2);
    out += '-';
    append_padded(out, doy - (153 * mp + 2) / 5 + 1, 2);
    out += 'T';
    append_padded(out, day / 3600, 2);
    out += ':';
    append_padded(out, day / 60 % 60, 2);
    out += ':';
    append_padded(out, day % 60, 2);
    out += '.';
    if (out.size() - start == sizeof last.text) {
        std::memcpy(last.text, out.view().data() + start, sizeof last.text);
        last.second = second;
    }
    append_padded(out, (time_ns - second * 1'000'000'000) / 1000, 6);
    out += 'Z';
}

void json_line(Line& out, const Record& r)
{
    out += "{\"time\":\"";
    append_utc(out, r.time_ns);
    out += "\",\"level\":\"";
    append_level(out, r.level);
    out += "\",\"logger\":";
    append_json(out, r.logger);
    out += ",\"msg\":";
    append_json(out, r.msg);
    for (std::size_t i = 0; i < r.values->size(); ++i) {
        out += ',';
        append_json(out, r.values->key(i));
        out += ':';
        append_json(out, r.values->value(i));
    }
    if (!r.span.empty()) {
        out += ",\"span\":";
        append_json(out, r.span);
        out += ",\"trace_id\":";
        append_json(out, r.trace_id);
        out += ",\"span_id\":";
        append_json(out, r.span_id);
    }
    if (!r.main_thread) {
        out += ",\"thread\":";
        append_int(out, r.thread);
    }
    out += ",\"file\":";
    append_json(out, r.file);
    out += ",\"line\":";
    append_int(out, r.line);
    out += ",\"func\":";
    append_json(out, r.func);
    out += "}\n";
}

// -- the built-in sinks ----------------------------------------------------------------------------

bool terminal_error()
{
#if defined(SNAKEHEAD_MCU) || defined(__EMSCRIPTEN__)
    return false;
#elif defined(_WIN32)
    return _isatty(2) != 0;
#else
    return ::isatty(2) != 0;
#endif
}

bool colored_error()
{
#if defined(SNAKEHEAD_MCU) || defined(__EMSCRIPTEN__)
    return false;
#else
    if (const char* no = std::getenv("NO_COLOR"); no != nullptr && *no != '\0')
        return false;
#if defined(_WIN32)
    // the escape sequences are the console's only in its VT mode
    const HANDLE console = GetStdHandle(STD_ERROR_HANDLE);
    DWORD mode = 0;
    return GetConsoleMode(console, &mode) != 0 && SetConsoleMode(console, mode | 0x0004 /* ENABLE_VIRTUAL_TERMINAL_PROCESSING */) != 0;
#else
    return true;
#endif
#endif
}

void write_line(std::int64_t stream, int kind, const Record& r, bool color, bool time)
{
    Line line;
    if (kind == 2)
        text_line(line, r, color, time);
    else
        json_line(line, r);
    if (const int code = write_out(stream, line.view()); code != 0 && stream != 2)
        complain_once(0, "a sink raised OSError: [Errno " + std::to_string(code) + "] " + std::strerror(code)
                             + "; later errors of sinks are not shown");
}

void to_host(const Host& h, const Record& r)
{
    std::vector<std::string_view> keys;
    std::vector<Value> values;
    for (std::size_t i = 0; i < r.values->size(); ++i) {
        keys.push_back(r.values->key(i));
        values.push_back(r.values->value(i));
    }
    h.sink({r.time_ns, static_cast<int>(r.level), r.logger, r.msg, r.file, r.func, r.span, r.trace_id, r.span_id, static_cast<int>(r.line), r.thread,
            r.main_thread, keys, values},
           h.data);
}

// -- files (File) ----------------------------------------------------------------------------------

// A file that File() opened: one for a path, whose directory is the one it was opened from.
struct LogFile {
    std::string path;    // absolute
    std::string shown;   // as the program wrote it
    snakehead::os::mutex lock{};   // over what follows, and the writes
    int fd = -1;
    std::int64_t size = 0, most = 0, keep = 0;
};

// The number of an error as Python sees it: the system's, on WebAssembly Linux's (stdlib/snakehead_system_build.py)
#if defined(__EMSCRIPTEN__)
constexpr short error_numbers[][2] = {{EPERM, 1}, {ENOENT, 2}, {EIO, 5}, {ENXIO, 6}, {EBADF, 9}, {ENOMEM, 12}, {EACCES, 13}, {EBUSY, 16}, {EEXIST, 17},
    {EXDEV, 18}, {ENODEV, 19}, {ENOTDIR, 20}, {EISDIR, 21}, {EINVAL, 22}, {ENFILE, 23}, {EMFILE, 24}, {EFBIG, 27}, {ENOSPC, 28}, {EROFS, 30},
    {EPIPE, 32}, {ENAMETOOLONG, 36}, {ENOSYS, 38}, {ELOOP, 40}};
int python_errno(int code)
{
    for (const auto& n : error_numbers)
        if (n[0] == code)
            return n[1];
    return code;
}
int native_errno(int code)
{
    for (const auto& n : error_numbers)
        if (n[1] == code)
            return n[0];
    return code;
}
#else
int python_errno(int code) { return code; }
int native_errno(int code) { return code; }
#endif

#if defined(SNAKEHEAD_MCU)
int open_append(const std::string&) { errno = ENOSYS; return -1; }
int close_file(int) { return 0; }
int rename_file(const std::string&, const std::string&) { errno = ENOSYS; return -1; }
std::int64_t file_size(int) { return 0; }
std::int64_t write_some(int, const char*, std::size_t) { errno = ENOSYS; return -1; }
std::string absolute(std::string_view path) { return std::string(path); }
#elif defined(_WIN32)
std::wstring wide(const std::string& s)
{
    std::wstring w(static_cast<std::size_t>(MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0)), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), static_cast<int>(w.size()));
    return w;
}
int open_append(const std::string& path) { return _wopen(wide(path).c_str(), _O_WRONLY | _O_CREAT | _O_APPEND | _O_BINARY | _O_NOINHERIT, _S_IREAD | _S_IWRITE); }
int close_file(int fd) { return _close(fd); }
int rename_file(const std::string& from, const std::string& to)
{
    if (MoveFileExW(wide(from).c_str(), wide(to).c_str(), MOVEFILE_REPLACE_EXISTING) != 0)
        return 0;
    const DWORD why = GetLastError();
    errno = why == ERROR_FILE_NOT_FOUND || why == ERROR_PATH_NOT_FOUND ? ENOENT : EACCES;
    return -1;
}
std::int64_t file_size(int fd) { return _lseeki64(fd, 0, SEEK_END); }
std::int64_t write_some(int fd, const char* s, std::size_t n) { return _write(fd, s, static_cast<unsigned>(std::min<std::size_t>(n, 1 << 30))); }
std::string absolute(std::string_view path)
{
    const std::wstring given = wide(std::string(path));
    const DWORD room = GetFullPathNameW(given.c_str(), 0, nullptr, nullptr);
    std::wstring full(room, L'\0');
    full.resize(GetFullPathNameW(given.c_str(), room, full.data(), nullptr));
    std::string out(static_cast<std::size_t>(WideCharToMultiByte(CP_UTF8, 0, full.data(), static_cast<int>(full.size()), nullptr, 0, nullptr, nullptr)), '\0');
    WideCharToMultiByte(CP_UTF8, 0, full.data(), static_cast<int>(full.size()), out.data(), static_cast<int>(out.size()), nullptr, nullptr);
    return out;
}
#else
int open_append(const std::string& path)
{
    int fd;
    do
        fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0666);
    while (fd < 0 && errno == EINTR);
    return fd;
}
int close_file(int fd) { return ::close(fd); }
int rename_file(const std::string& from, const std::string& to) { return std::rename(from.c_str(), to.c_str()); }
std::int64_t file_size(int fd) { return ::lseek(fd, 0, SEEK_END); }
std::int64_t write_some(int fd, const char* s, std::size_t n) { return ::write(fd, s, n); }
std::string absolute(std::string_view path)
{
    if (!path.empty() && path.front() == '/')
        return std::string(path);
    std::string at(256, '\0');
    while (::getcwd(at.data(), at.size()) == nullptr) {
        if (errno != ERANGE)
            return std::string(path);
        at.resize(2 * at.size());
    }
    at.resize(std::strlen(at.c_str()));
    return at + "/" + std::string(path);
}
#endif

// f open, at its end. (under f.lock)
bool open_file(LogFile& f)
{
    f.fd = open_append(f.path);
    if (f.fd < 0)
        return false;
    f.size = std::max<std::int64_t>(file_size(f.fd), 0);   // (a pipe or a device has none)
    return true;
}

void complain_of_file(int kind, const char* what, const LogFile& f, int code, const char* then)
{
    std::string text = "log.File could not ";
    text += what;
    text += " '" + f.shown + "': " + std::strerror(code) + then;
    complain_once(kind, text);
}

// path.1 becomes path.2, ... and path path.1; what was path.keep is gone. (under f.lock)
void rotate(LogFile& f)
{
    close_file(f.fd);
    f.fd = -1;
    for (std::int64_t i = f.keep - 1; i >= 0; --i) {
        const std::string from = i == 0 ? f.path : f.path + "." + std::to_string(i);
        if (rename_file(from, f.path + "." + std::to_string(i + 1)) != 0 && errno != ENOENT) {
            complain_of_file(4, "rename", f, errno, "; it is written on, and later errors of files are not shown");
            break;
        }
    }
}

void write_file(LogFile& f, std::string_view line)
{
    std::lock_guard<snakehead::os::mutex> hold(f.lock);
    const auto length = static_cast<std::int64_t>(line.size());
    if (f.fd >= 0 && f.most > 0 && f.size > 0 && f.size + length > f.most)
        rotate(f);
    int code = 0;
    if (f.fd < 0 && !open_file(f))
        code = errno;
    while (code == 0 && !line.empty()) {
        const std::int64_t n = write_some(f.fd, line.data(), line.size());
        if (n > 0) {
            line.remove_prefix(static_cast<std::size_t>(n));
            f.size += n;
        } else if (n == 0 || errno != EINTR)
            code = n == 0 ? EIO : errno;
    }
    if (code != 0)
        complain_of_file(5, "write", f, code, "; the record is lost, and later errors of files are not shown");
}

void write_plan(std::int64_t number, const Record& r)
{
    if (number <= 0)
        return;
    const Plan* p = nullptr;
    if (number > 1) {
        std::lock_guard<snakehead::os::mutex> hold(settings_lock);
        if (plans != nullptr && static_cast<std::size_t>(number) - 2 < plans->size())
            p = (*plans)[static_cast<std::size_t>(number) - 2];
        if (p == nullptr)
            return;
    }
    if (p == nullptr) {   // stderr()
        if (const Host* h = host.load(std::memory_order_acquire); h != nullptr && h->sink != nullptr) {
            to_host(*h, r);
            return;
        }
        static const bool terminal = terminal_error();
        const Reading reading;
        const int format = config().format, kind = format != 0 ? format : terminal ? 2 : 3;
        static const bool color = terminal && colored_error();
        write_line(2, kind, r, color, true);
        return;
    }
    if (p->kind == 4) {
        for (const Plan::Part& part : p->parts)
            if (r.level >= part.level)
                write_plan(part.plan, r);
        return;
    }
    if (p->file != nullptr) {
        Line line;
        if (p->kind == 2)
            text_line(line, r, false, true);
        else
            json_line(line, r);
        write_file(*p->file, line.view());
        return;
    }
    write_line(p->stream, static_cast<int>(p->kind), r, p->color, p->time);
}

const Route& route(const Config& c)
{
    return here.routes != nullptr && !here.routes->empty() ? here.routes->back() : c.route;
}

bool lowered_is(std::string_view key, const std::string& low)
{
    if (key.size() != low.size())
        return false;
    for (std::size_t i = 0; i < key.size(); ++i) {
        const char c = key[i];
        if ((c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c) != low[i])
            return false;
    }
    return true;
}

bool is_secret(const Config& c, std::string_view key)
{
    if (c.redact.empty())
        return false;
    if (!snk_bytes_is_ascii(key.data(), key.size())) {
        const str low = str(key).lower();
        return std::any_of(c.redact.begin(), c.redact.end(), [&](const std::string& k) { return low.view() == k; });
    }
    if (!key.empty() && (c.redact_starts >> (key[0] & 31) & 1) == 0)
        return false;
    return std::any_of(c.redact.begin(), c.redact.end(), [&](const std::string& k) { return lowered_is(key, k); });
}

bool holds_secret(const Config& c, const Value& v)
{
    if (v.kind == Value::Kind::list) {
        for (std::uint32_t i = 0; i < v.size; ++i)
            if (holds_secret(c, v.items[i]))
                return true;
    } else if (v.kind == Value::Kind::dict)
        for (std::uint32_t i = 0; i < v.size; ++i)
            if (is_secret(c, v.items[2 * i].text()) || holds_secret(c, v.items[2 * i + 1]))
                return true;
    return false;
}

Value redacted(const Config& c, Store& store, const Value& v)
{
    if (!holds_secret(c, v))
        return v;
    const bool pairs = v.kind == Value::Kind::dict;
    const std::uint32_t n = pairs ? 2 * v.size : v.size;
    Value out = v;
    out.items = store.values(n);
    for (std::uint32_t i = 0; i < n; ++i)
        out.items[i] = pairs && i % 2 == 0                               ? v.items[i]
                       : pairs && is_secret(c, v.items[i - 1].text()) ? Value::of(std::string_view("***"))
                                                                        : redacted(c, store, v.items[i]);
    return out;
}

Value deep_copy(Store& store, const Value& v)
{
    Value out = v;
    if (v.kind == Value::Kind::text || v.kind == Value::Kind::digits)
        out.s = store.copy(v.text()).data();
    else if (v.kind == Value::Kind::list || v.kind == Value::Kind::dict) {
        const std::uint32_t n = v.kind == Value::Kind::dict ? 2 * v.size : v.size;
        out.items = store.values(n);
        for (std::uint32_t i = 0; i < n; ++i)
            out.items[i] = deep_copy(store, v.items[i]);
    }
    return out;
}

Any to_any(const Value& v)
{
    switch (v.kind) {
    case Value::Kind::none: return Any();
    case Value::Kind::boolean: return box(v.b);
    case Value::Kind::integer: return box(Int(v.i));
    case Value::Kind::digits: return box(parse_int(str(v.text())));
    case Value::Kind::real: return box(v.f);
    case Value::Kind::text: return box(str(v.text()));
    case Value::Kind::list: {
        list<Any> out;
        for (std::uint32_t i = 0; i < v.size; ++i)
            out.append(to_any(v.items[i]));
        return box(out);
    }
    case Value::Kind::dict: return box(to_dict(v));
    }
    return Any();
}

// (a program without threads has one, whose number is 1; a job's thread is told by an address of its own)
std::int64_t thread_number()
{
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_VM_THREADS)
    if (const Int n = threading::get_ident(); n.value() != 0 && !here.in_job)
        return n.value();
#endif
    return here.in_job ? static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&here) >> 4) : 1;
}

}  // namespace

// -- values ----------------------------------------------------------------------------------------

Store::~Store()
{
    while (more_ != nullptr) {
        Piece* next = more_->next;
        ::operator delete(more_);
        more_ = next;
    }
}

void* Store::take(std::size_t size)
{
    size = (size + alignof(Value) - 1) & ~(alignof(Value) - 1);
    if (size > left_) {
        const std::size_t room = std::max<std::size_t>(size, 4096 - sizeof(std::max_align_t));
        auto* piece = static_cast<Piece*>(::operator new(sizeof(std::max_align_t) + room));
        piece->next = more_;
        more_ = piece;
        at_ = reinterpret_cast<char*>(piece) + sizeof(std::max_align_t);
        left_ = room;
    }
    void* p = at_;
    at_ += size;
    left_ -= size;
    return p;
}

std::string_view Store::copy(std::string_view s)
{
    if (s.empty())
        return {};
    auto* p = static_cast<char*>(take(s.size()));
    std::memcpy(p, s.data(), s.size());
    return {p, s.size()};
}

Value* Store::values(std::size_t n)
{
    auto* p = static_cast<Value*>(take(std::max<std::size_t>(n, 1) * sizeof(Value)));
    std::uninitialized_default_construct_n(p, n);
    return p;
}

void Items::grow()
{
    auto* bigger = new Value[2 * room_];
    std::copy(items_, items_ + size_, bigger);
    if (items_ != here_)
        delete[] items_;
    items_ = bigger;
    room_ *= 2;
}

Value Items::done(Store& store, Value::Kind kind) const
{
    Value v;
    v.kind = kind;
    v.size = static_cast<std::uint32_t>(kind == Value::Kind::dict ? size_ / 2 : size_);
    v.items = store.values(size_);
    std::copy(items_, items_ + size_, v.items);
    return v;
}

Value Convert::integer(Int v)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]] {
        // CPython's str(int) stops at 4300 digits (sys.get_int_max_str_digits()), about 14284 bits
        const std::int64_t bits = int_bit_length(v).value();
        std::string text;
        if (bits < 14281)
            text = to_text(v);
        else {
            BaseException* raised = nullptr;
            report_text([](const void* n, std::string& out) { out = to_text(*static_cast<const Int*>(n)); }, &v, text, &raised);
            if (raised != nullptr || snakehead::raised())
                return this->text("<int of " + std::to_string(bits) + " bits>");
        }
        return Value::of(store.copy(text), Value::Kind::digits);
    }
#endif
    return Value::of(v.value());
}

Value Convert::shown(void (*make)(const void* from, std::string& out), const void* from)
{
    std::string out;
    BaseException* raised = nullptr;
    report_text(make, from, out, &raised);
    if (snakehead::raised())   // (no Exception: a KeyboardInterrupt, a SystemExit)
        return Value();
    if (raised != nullptr) {
        out = "<repr failed: ";
        out += type_short_name(descriptor_of(raised));
        const str message = exception_report_str(raised);
        if (!message.view().empty()) {
            out += ": ";
            out += message.view();
        }
        out += ">";
    }
    return text(out);
}

const Descriptor* standard_class(const Descriptor* d)
{
    // (cpython-compat/snakehead/log.py, _SHOWN)
    static constexpr struct {
        const char *module, *name;
    } known[] = {{"datetime", "datetime"}, {"datetime", "date"}, {"datetime", "time"}, {"datetime", "timedelta"},
                 {"pathlib", "PurePath"},  {"uuid", "UUID"},     {"decimal", "Decimal"}};
    for (; d != nullptr; d = d->base)
        if (d->module != nullptr)
            for (const auto& k : known)
                if (std::strcmp(d->module, k.module) == 0 && std::strcmp(type_short_name(d), k.name) == 0)
                    return d;
    return nullptr;
}

Value Convert::standard(const Descriptor* d, void (*make)(const void* from, std::string& out), const void* from)
{
    Value v = shown(make, from);
    if (raised())
        return v;
    if (std::strcmp(d->module, "datetime") != 0)
        return v;
    const char* name = type_short_name(d);
    std::string text(v.text());
    if (std::strcmp(name, "datetime") == 0) {
        if (const std::size_t space = text.find(' '); space != std::string::npos)
            text[space] = 'T';   // (isoformat() of the same)
        return this->text(text);
    }
    if (std::strcmp(name, "timedelta") != 0)
        return v;
    // "-1 day, 23:59:58.500000": total_seconds(), as CPython divides the microseconds
    std::int64_t days = 0, part = 0;
    std::size_t at = 0;
    const auto number = [&] {
        std::int64_t n = 0;
        while (at < text.size() && text[at] >= '0' && text[at] <= '9')
            n = n * 10 + (text[at++] - '0');
        return n;
    };
    if (const std::size_t comma = text.find(", "); comma != std::string::npos) {
        const bool below = text[0] == '-';
        at = below ? 1 : 0;
        days = number() * (below ? -1 : 1);
        at = comma + 2;
    }
    part = number() * 3600;
    ++at;
    part += number() * 60;
    ++at;
    part += number();
    std::int64_t micros = 0;
    if (at < text.size() && text[at] == '.') {
        ++at;
        micros = number();
    }
    // (an Int: 999999999 days are 8.64e19 microseconds, more than 64 bits)
    const Int million(std::int64_t{1'000'000});
    double seconds = 0;
    (void)truediv(Int(days * 86400 + part) * million + Int(micros), million, seconds);
    return Value::of(seconds);
}

Value Convert::member(std::string_view repr)
{
    // <Color.RED: 1>, a combination of a Flag's <Perm.R|W: 3>, or one that has no name <Perm: 0>
    const std::size_t end = repr.find(':');
    if (repr.empty() || repr.front() != '<' || end == std::string_view::npos)
        return text(repr);
    const std::string_view name = repr.substr(1, end - 1);
    if (name.find('.') != std::string_view::npos)
        return text(name);
    std::string out(name);
    out += '(';
    out += repr.substr(end + 2, repr.size() - end - 3);
    out += ')';
    return text(out);
}

Value Convert::exception(const BaseException* e, int depth)
{
    if (raised())
        return Value();
    if (path != nullptr && path->holds(e))
        return text("<cycle>");
    if (depth > 8 || this->depth >= deepest)
        return text("<more>");
    ++this->depth;
    const Path inside{e, path};
    path = &inside;
    Items items;
    const auto put = [&](std::string_view key, const Value& v) {
        items.add(Value::of(key));
        items.add(v);
    };
    put("type", text(type_short_name(descriptor_of(e))));
    put("message", text(exception_report_str(e).view()));
    struct Gather {
        Convert* c;
        Items frames;
    } gather{this, {}};
    each_traceback_frame(e, [](void* data, const char* name, const char* file, std::int32_t line) {
        auto* g = static_cast<Gather*>(data);
        Items frame;
        frame.add(Value::of(std::string_view("file")));
        frame.add(g->c->text(file));
        frame.add(Value::of(std::string_view("line")));
        frame.add(Value::of(std::int64_t{line}));
        frame.add(Value::of(std::string_view("func")));
        frame.add(g->c->text(name));
        g->frames.add(frame.done(g->c->store, Value::Kind::dict));
    }, &gather);
    put("frames", gather.frames.done(store, Value::Kind::list));
    if (e->notes_ != nullptr) {
        Items notes;
        for (const str& n : list<str>::of_object(static_cast<ListObject<str>*>(e->notes_)))
            notes.add(text(n.view()));
        put("notes", notes.done(store, Value::Kind::list));
    }
    if (e->cause != nullptr)
        put("cause", exception(e->cause, depth + 1));
    else if (e->context != nullptr && !e->suppress_context)
        put("context", exception(e->context, depth + 1));
    path = inside.outer;
    --this->depth;
    return items.done(store, Value::Kind::dict);
}

// A dict of dynamic code, whose keys may be anything
Value Convert::dynamic_dict(const Any& a, char (*pairs)(const Any& a, DynPair pair, void* data))
{
    if (path != nullptr && path->holds(a.object()))
        return text("<cycle>");
    if (depth >= deepest)
        return text("<more>");
    ++depth;
    const Path here{a.object(), path};
    path = &here;
    struct Gather {
        Convert* c;
        Items items;
    } gather{this, {}};
    pairs(a, [](void* data, const Any& key, const Any& v) {
        auto* g = static_cast<Gather*>(data);
        // (kept: the pairs are of a copy of the dict)
        g->items.add(g->c->text(unbox_str(key).view()));
        g->items.add(g->c->any(v));
    }, &gather);
    path = here.outer;
    --depth;
    return gather.items.done(store, Value::Kind::dict);
}

Value Convert::any(const Any& a)
{
    if (raised())   // (by an item before it: the record is not made)
        return Value();
    if (a.is_none())
        return Value();
    if (any_is_bool(a))
        return Value::of(a.bool_value());
    if (any_is_int(a))
        return integer(a.int_value());
    if (any_is_float(a))
        return Value::of(a.float_value());
    if (any_is_str(a))
        return Value::of(unbox_str(a).view());
    if (a.type() == &ListObject<Any>::descriptor || a.type() == &FieldList::descriptor)
        return value(*this, unbox_list(a));
    if (a.type() == &DictObject<str, Any>::descriptor)
        return value(*this, unbox_dict(a));
    if (a.type() == &tuple_type) {
        const auto items = list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
        return value(*this, items);
    }
    if (a.kind() != Kind::Type && a.object() != nullptr) {
        if (is_instance(a.object(), &BaseException::descriptor))
            return exception(static_cast<const BaseException*>(a.object()));
        if (const Descriptor* d = standard_class(descriptor_of(a.object())); d != nullptr)
            return standard(d, [](const void* p, std::string& out) { out = any_object_str(*static_cast<const Any*>(p)); }, &a);
    }
    if (const auto pairs = dyn_pairs_hook.load(std::memory_order_relaxed); pairs != nullptr) {
        const char kind = pairs(a, nullptr, nullptr);
        if (kind == 's')
            return raise_kind(FaultKind::TypeError, "log: a set has no order; pass sorted(s)"), Value();
        if (kind == 'd')
            return dynamic_dict(a, pairs);
        if (kind == 'e') {   // an Enum's member: Color.RED, whatever its __str__ and __repr__
            std::string name;
            pairs(a, [](void* data, const Any& type, const Any& member) {
                if (any_is_str(member))
                    *static_cast<std::string*>(data) = std::string(unbox_str(type).view()) + "." + std::string(unbox_str(member).view());
            }, &name);
            if (!name.empty())
                return text(name);
        }
    }
    return shown([](const void* p, std::string& out) { out = any_repr_text(*static_cast<const Any*>(p)); }, &a);
}

void Values::add(std::string_view key, const Value& v)
{
    for (std::size_t i = 0; i < size_; ++i)
        if (this->key(i) == key)
            return;
    if (size_ == room_) {
        Value* bigger = store_.values(4 * room_);
        std::copy(items_, items_ + 2 * size_, bigger);
        items_ = bigger;
        room_ *= 2;
    }
    const Reading reading;
    const Config& c = config();
    items_[2 * size_] = Value::of(key);
    items_[2 * size_ + 1] = is_secret(c, key)                                             ? Value::of(std::string_view("***"))
                            : v.kind == Value::Kind::list || v.kind == Value::Kind::dict ? redacted(c, store_, v)
                                                                                          : v;
    ++size_;
}

namespace {

bool own_key(std::string_view key)
{
    static constexpr std::string_view own[] = {"time", "level", "logger", "msg", "file", "line", "func", "thread", "span", "trace_id", "span_id", "duration_ms"};
    return std::find(std::begin(own), std::end(own), key) != std::end(own);
}

// The key a value gets that a program (or a host) put under one of every record's own: `msg_`, or with as many
// underscores as no other key has.
template <class Has>
std::string_view renamed(Store& store, std::string_view key, Has has)
{
    std::string name(key);
    do
        name += '_';
    while (has(name));
    return store.copy(name);
}

}  // namespace

void Values::add_record(const Value& dict)
{
    for (std::uint32_t i = 0; i < dict.size; ++i) {
        const std::string_view key = dict.items[2 * i].text();
        add(own_key(key) ? renamed(store_, key, [&](std::string_view k) { return find(dict, k) != nullptr; }) : key, dict.items[2 * i + 1]);
    }
}

std::int64_t level_number(Int level)
{
    constexpr std::int64_t most = never - 1;
    return std::clamp(number(level), -most, most);
}

std::int64_t number(Int v)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]] {
        if (v > Int(std::numeric_limits<std::int64_t>::max()))
            return std::numeric_limits<std::int64_t>::max();
        if (v < Int(std::numeric_limits<std::int64_t>::min()))
            return std::numeric_limits<std::int64_t>::min();
    }
#endif
    return v.value();
}

void Values::add_all(const Value& dict)
{
    for (std::uint32_t i = 0; i < dict.size; ++i)
        add(dict.items[2 * i].text(), dict.items[2 * i + 1]);
}

Value Values::dict() const
{
    Value v;
    v.kind = Value::Kind::dict;
    v.size = static_cast<std::uint32_t>(size_);
    v.items = items_;
    return v;
}

dict<str, Any> to_dict(const Value& v)
{
    dict<str, Any> out;
    for (std::uint32_t i = 0; i < v.size; ++i)
        out.set(str(v.items[2 * i].text()), to_any(v.items[2 * i + 1]));
    return out;
}

// -- a call ----------------------------------------------------------------------------------------

// (an error that leaves a call without its end leaves it counted: settings are kept then, never freed early)
Reading::Reading()
{
    if (here.readings++ == 0)
        readers.fetch_add(1, std::memory_order_seq_cst);
}

Reading::~Reading()
{
    if (--here.readings == 0)
        readers.fetch_sub(1, std::memory_order_release);
}

bool settle(Site& s)
{
    (void)config();
    Line none;
    std::lock_guard<snakehead::os::mutex> hold(settings_lock);
    if (s.on.load(std::memory_order_relaxed) == 2) {
        s.next = sites;
        sites = &s;
        const Config& c = settings(none);
        s.on.store(s.level >= (s.name[0] == '\0' ? lowest(c) : level_of(c, s.name)) ? 1 : 0, std::memory_order_relaxed);
    }
    return s.on.load(std::memory_order_relaxed) == 1;
}

bool wanted_of_any(Int level)
{
    const Reading reading;
    return level_number(level) >= lowest(config());
}

bool wanted(Text logger, Int level)
{
    const Reading reading;
    return level_number(level) >= level_of(config(), logger.view());
}

bool Call::dropped() const
{
    if (!here.in_sink)
        return false;
    complain_once(1, "a sink logged while it handled a record; such records are dropped, and later ones are not shown");
    return true;
}

bool Call::written()
{
    if (raised())   // (by a value: there is no record)
        return true;
    const Config& c = config();
    if (c.values != nullptr)
        values_.add_all(*c.values);
    const Route& to = route(c);
    std::int64_t plan = to.plan;
    if (level_ >= to.low) {
        if (!here.in_job)
            return false;
        complain_once(2, "a job's records do not reach the program's sink: they are written to stderr");
        plan = 1;
    }
    const std::int64_t thread = thread_number();
    const Record r{snakehead::time::time_ns().value(), level_, logger_.view(), msg_.view(), file_.view(), func_.view(), {}, {}, {}, line_,
                   thread, thread == 1, &values_};
    write_plan(plan, r);
    return true;
}

// -- stdlib/_snakehead_log.py's -------------------------------------------------------------------

Value clean(Store& store, const Value& values)
{
    Values out(store);
    out.add_record(values);
    // (copied out: Values is a frame's)
    Value v = out.dict();
    Value* kept = store.values(2 * static_cast<std::size_t>(v.size));
    std::copy(v.items, v.items + 2 * v.size, kept);
    v.items = kept;
    return v;
}

namespace {

// A dict of the program's, converted: it may hold any values
Value read(Convert& c, const dict<str, Any>& values)
{
    const Unrooted runtime_frame;
    return values_of(c, values);
}

}  // namespace

dict<str, Any> clean(const dict<str, Any>& values)
{
    Store store;
    Convert convert(store);
    const Value v = read(convert, values);
    return raised() ? dict<str, Any>() : to_dict(clean(store, v));
}

namespace {

// digits after a "-" or none, of a number of 64 bits (stdlib/_snakehead_log.py's _level)
std::int64_t parsed(std::string_view text)
{
    std::int64_t n = 0;
    (void)std::from_chars(text.data(), text.data() + text.size(), n);
    return n;
}

}  // namespace

void set_level(Int level)
{
    const std::int64_t to = level_number(level);
    change([&](Config& c) { c.level = to; });
}

void set_levels(Text spec)
{
    change([&](Config& c) {
        c.levels.clear();
        // (a level and its name, a NUL after each: a name may hold any other character)
        std::string_view left = spec.view();
        while (!left.empty()) {
            const std::size_t eq = left.find('='), end = left.find('\0');
            c.levels.push_back({std::string(left.substr(eq + 1, end - eq - 1)), parsed(left.substr(0, eq))});
            left.remove_prefix(end + 1);
        }
    });
}

void set_redact(Text keys)
{
    change([&](Config& c) { set_redact_keys(c, keys.view()); });
}

void set_values(const Value& values)
{
    const std::shared_ptr<Store> kept(new Store);   // (make_shared asks for type_info, which a board's link has not)
    Value* all = kept->values(1);
    *all = deep_copy(*kept, values);
    change([&](Config& c) {
        c.values = all;
        c.values_store = kept;
    });
}

void set_values(const dict<str, Any>& values)
{
    Store store;
    Convert convert(store);
    if (const Value v = read(convert, values); !raised())
        set_values(v);
}

Int plan(Int kind, Int stream, bool color, bool time)
{
    if (kind.value() == 1)
        return Int(std::int64_t{1});
    std::lock_guard<snakehead::os::mutex> hold(settings_lock);
    if (plans == nullptr)
        plans = new std::vector<const Plan*>;
    for (std::size_t i = 0; i < plans->size(); ++i) {
        const Plan& p = *(*plans)[i];
        if (p.file == nullptr && p.kind == kind.value() && p.stream == stream.value() && p.color == color && p.time == time)
            return Int(static_cast<std::int64_t>(i) + 2);
    }
    plans->push_back(new Plan{kind.value(), stream.value(), color, time, {}, {}});
    return Int(static_cast<std::int64_t>(plans->size()) + 1);
}

Int file_plan(Text path, bool text, Int max_bytes, Int keep)
{
    const std::string full = absolute(path.view());
    const std::int64_t most = number(max_bytes), kept = number(keep);
    std::lock_guard<snakehead::os::mutex> hold(settings_lock);
    if (files == nullptr)
        files = new std::vector<LogFile*>;
    if (plans == nullptr)
        plans = new std::vector<const Plan*>;
    const auto at = std::find_if(files->begin(), files->end(), [&](const LogFile* f) { return f->path == full; });
    LogFile* f = at != files->end() ? *at : new LogFile{full, {}};
    {
        // opened again where it was open: it may have been moved or deleted since
        std::lock_guard<snakehead::os::mutex> hold_file(f->lock);
        const int before = f->fd;
        if (!open_file(*f)) {
            const int code = python_errno(errno);
            f->fd = before;
            if (at == files->end())
                delete f;
            return Int(std::int64_t{-code});
        }
        if (before >= 0)
            close_file(before);
        f->shown = path.view();
        f->most = most;
        f->keep = kept;
    }
    if (at == files->end())
        files->push_back(f);
    const std::int64_t kind = text ? 2 : 3;
    for (std::size_t i = 0; i < plans->size(); ++i)
        if ((*plans)[i]->file == f && (*plans)[i]->kind == kind)
            return Int(static_cast<std::int64_t>(i) + 2);
    plans->push_back(new Plan{kind, 0, false, true, {}, {}, f});
    return Int(static_cast<std::int64_t>(plans->size()) + 1);
}

str error_text(Int code) { return str(std::string_view(std::strerror(native_errno(static_cast<int>(code.value()))))); }

Int tee_plan(Text parts)
{
    std::lock_guard<snakehead::os::mutex> hold(settings_lock);
    if (plans == nullptr)
        plans = new std::vector<const Plan*>;
    for (std::size_t i = 0; i < plans->size(); ++i)
        if ((*plans)[i]->kind == 4 && (*plans)[i]->spelled == parts.view())
            return Int(static_cast<std::int64_t>(i) + 2);
    auto* p = new Plan{4, 2, false, true, {}, std::string(parts.view())};
    std::string_view left = parts.view();
    const auto number = [&](char end) {
        const std::size_t at = std::min(left.find(end), left.size());
        const std::int64_t n = parsed(left.substr(0, at));
        left.remove_prefix(std::min(at + 1, left.size()));
        return n;
    };
    while (!left.empty()) {
        const std::int64_t level = number(':');
        p->parts.push_back({level, number(' ')});
    }
    plans->push_back(p);
    return Int(static_cast<std::int64_t>(plans->size()) + 1);
}

void set_route(Int plan, Int low)
{
    change([&](Config& c) { c.route = {plan.value(), low.value()}; });
}

void push_route(Int plan, Int low)
{
    if (here.routes == nullptr)
        here.routes = new std::vector<Route>;
    here.routes->push_back({plan.value(), low.value()});
}

void pop_route()
{
    if (here.routes != nullptr && !here.routes->empty())
        here.routes->pop_back();
}

bool enter_sink()
{
    if (here.in_sink)
        return false;
    here.in_sink = true;
    return true;
}

void leave_sink() { here.in_sink = false; }

void complain(Int kind, Text text) { complain_once(static_cast<int>(kind.value()), text.view()); }

bool same(const Object* a, const Object* b) { return a == b; }

Int now() { return snakehead::time::time_ns(); }

Int thread() { return Int(thread_number()); }

void write(Int plan, Record r, const Value& values)
{
    Store store;
    Values out(store);
    out.add_record(values);
    r.values = &out;
    r.main_thread = r.thread == 1;
    write_plan(plan.value(), r);
}

std::string format(Int kind, bool color, bool time, Record r, const Value& values)
{
    Store store;
    Values out(store);
    out.add_record(values);
    r.values = &out;
    r.main_thread = r.thread == 1;
    Line line;
    if (kind.value() == 2)
        text_line(line, r, color, time);
    else
        json_line(line, r);
    return std::string(line.view());
}

void write(Int plan, Int time_ns, Int level, Text logger, Text msg, const dict<str, Any>& values, Text file, Int line, Text func, Int thread, Text span,
           Text trace_id, Text span_id)
{
    Store store;
    Convert convert(store);
    const Value converted = read(convert, values);
    if (raised())
        return;
    write(plan, {number(time_ns), level_number(level), logger.view(), msg.view(), file.view(), func.view(), span.view(), trace_id.view(), span_id.view(),
                 number(line), number(thread), true, nullptr},
          converted);
}

str format(Int kind, bool color, bool time, Int time_ns, Int level, Text logger, Text msg, const dict<str, Any>& values, Text file, Int line, Text func,
           Int thread, Text span, Text trace_id, Text span_id)
{
    Store store;
    Convert convert(store);
    const Value converted = read(convert, values);
    if (raised())
        return str();
    return str(std::string_view(format(kind, color, time,
                                       {number(time_ns), level_number(level), logger.view(), msg.view(), file.view(), func.view(), span.view(), trace_id.view(),
                                        span_id.view(), number(line), number(thread), true, nullptr},
                                       converted)));
}

// -- a host's ---------------------------------------------------------------------------------------

// A host that uses what follows has the program's log in its hands: SNAKEHEAD_LOG is not read then,
// whoever has main()
static void host_decides() { snakehead::detail::stand_alone = false; }

void set_host_sink(HostSink sink, void* data)
{
    host_decides();
    host.store(new Host{sink, data}, std::memory_order_release);
}

void set_deliver(Deliver f) { deliver.store(f, std::memory_order_relaxed); }

void set_level(std::string_view prefix, int level)
{
    host_decides();
    change([&](Config& c) {
        if (prefix.empty()) {
            c.level = level;
            return;
        }
        std::erase_if(c.levels, [&](const Level& l) { return l.name == prefix; });
        c.levels.push_back({std::string(prefix), level});
    });
}

void apply(std::string_view spec)
{
    host_decides();
    (void)config();
    Line problems;
    {
        std::lock_guard<snakehead::os::mutex> hold(settings_lock);
        environment = {};
        environment.read = true;
        parse(environment, spec, problems);
    }
    change([](Config&) {});
    if (!problems.empty())
        write_out(2, problems.view());
}

namespace {

std::size_t host_line(const HostRecord& r, bool json, char* out, std::size_t size)
{
    Store store;
    Values values(store);
    for (std::size_t i = 0; i < r.keys.size(); ++i)
        values.add(r.keys[i], r.values[i]);
    const Record record{r.time_ns, r.level, r.logger, r.msg, r.file, r.func, r.span, r.trace_id, r.span_id, r.line, r.thread, r.main_thread, &values};
    Line line;
    if (json)
        json_line(line, record);
    else
        text_line(line, record, false, true);
    std::memcpy(out, line.view().data(), std::min(size, line.size()));
    return line.size();
}

}  // namespace

std::size_t to_json(const HostRecord& r, char* out, std::size_t size) { return host_line(r, true, out, size); }
std::size_t to_text(const HostRecord& r, char* out, std::size_t size) { return host_line(r, false, out, size); }

void emit(int level, std::string_view logger, std::string_view msg, std::span<const std::string_view> keys, std::span<const Value> values)
{
    if (!wanted(logger, Int(std::int64_t{level})))
        return;
    Store store;
    Call call(logger, Int(std::int64_t{level}), msg, "", "", Int(std::int64_t{0}), "");
    if (call.dropped())
        return;
    for (std::size_t i = 0; i < keys.size(); ++i)
        call.values().add(own_key(keys[i]) ? renamed(store, keys[i], [&](std::string_view k) { return std::find(keys.begin(), keys.end(), k) != keys.end(); })
                                           : keys[i],
                          values[i]);
    if (call.written())
        return;
    if (const Deliver f = deliver.load(std::memory_order_relaxed); f != nullptr)
        f(to_dict(call.values().dict()), str(logger), Int(std::int64_t{level}), str(msg), str(""), Int(std::int64_t{0}), str(""));
}

InJob::InJob() : before_(here.in_job) { here.in_job = true; }
InJob::~InJob() { here.in_job = before_; }

}  // namespace snakehead::log

// The host's C API (snakehead/host.h).
namespace {

struct CSink {
    snakehead_log_fn fn;
    void* data;
};

struct snakehead_log_record c_record(const snakehead::log::HostRecord& r)
{
    const auto text = [](std::string_view s) { return snakehead_log_text{s.data(), s.size()}; };
    return {r.time_ns, r.level,      r.line,         r.thread,        text(r.logger), text(r.msg), text(r.file),
            text(r.func), text(r.span), text(r.trace_id), text(r.span_id), &r};
}

}  // namespace

extern "C" void snakehead_log_set_sink(snakehead_log_fn fn, void* data)
{
    if (fn == nullptr) {
        snakehead::log::set_host_sink(nullptr, nullptr);
        return;
    }
    // (never freed, as the C++ sink's record)
    snakehead::log::set_host_sink([](const snakehead::log::HostRecord& r, void* sink) {
        const auto* c = static_cast<const CSink*>(sink);
        const struct snakehead_log_record record = c_record(r);
        c->fn(&record, c->data);
    }, new CSink{fn, data});
}

extern "C" void snakehead_log_set_level(const char* prefix, int level) { snakehead::log::set_level(std::string_view(prefix), level); }
extern "C" void snakehead_log_apply(const char* spec) { snakehead::log::apply(spec); }
extern "C" size_t snakehead_log_json(const struct snakehead_log_record* r, char* out, size_t size)
{
    return snakehead::log::to_json(*static_cast<const snakehead::log::HostRecord*>(r->record), out, size);
}
extern "C" size_t snakehead_log_line(const struct snakehead_log_record* r, char* out, size_t size)
{
    return snakehead::log::to_text(*static_cast<const snakehead::log::HostRecord*>(r->record), out, size);
}
