// The tables test's host (hand-written host code): dicts and sets across the boundary, both
// ways, as arguments and results (SPEC.md 5.2 B13-B16), and a host class's methods called
// through snakehead::host_call (B17-B19): a fault the host reports, the allocation check, str as
// std::string_view. A snakehead::dict or snakehead::set is a handle to the script's own table on the
// script heap: nothing is copied, so a change either side makes is the other's too. The host
// keeps one past the call only in a Handle (here) or a root tracer.
module;

#include <cmath>
#include <cstdint>
#include <map>
#include <optional>
#include <string_view>
#include <utility>

#include "snakehead/host.h"

export module tables;

import snakehead;

export namespace tables {

using Counts = snakehead::dict<snakehead::str, snakehead::Int>;
using Grid = snakehead::dict<std::pair<snakehead::Int, snakehead::Int>, snakehead::str>;

// -- dicts both ways ----------------------------------------------------------------------

// A new dict of how often each word occurs, in first-seen order: @allocates (tables.snkstub).
Counts tally(snakehead::list<snakehead::str> words) noexcept;

// The sum of the counts.
std::int64_t total(Counts counts) noexcept;

// Adds `by` to the count of key, adding the key when it is new: the script's dict changes in
// place. @allocates, since a new key may grow the table.
void bump(Counts counts, std::string_view key, std::int64_t by) noexcept;

// The count of key: KeyError (reported, snakehead/host.h) when it has none. Host code looks keys up
// with find(), which never faults.
std::int64_t lookup(Counts counts, std::string_view key) noexcept;

// Removes key: true when it was there. Removing allocates nothing.
bool drop(Counts counts, std::string_view key) noexcept;

// The length of the longest run (a dict of lists).
std::int64_t longest(snakehead::dict<snakehead::str, snakehead::list<snakehead::Int>> runs) noexcept;

// Tuple keys: what is at (x, y) becomes `what` (@allocates).
void place(Grid grid, std::int64_t x, std::int64_t y, std::string_view what) noexcept;

// How many cells of the grid are in row y.
std::int64_t row_count(Grid grid, std::int64_t y) noexcept;

// Float keys: the value at `at`, 0.0 when absent. A nan key is checked by the host itself
// (ValueError, as the script's own lookup faults): contains() and get() would fault by longjmp,
// which host code must never do.
double weigh(snakehead::dict<double, double> table, double at) noexcept;

// Fixed-width keys, spelled as generated code spells them.
double mean(snakehead::dict<std::int32_t, double> samples) noexcept;

// -- sets both ways -----------------------------------------------------------------------

// A new set of the multiples of step below `below`: @allocates.
snakehead::set<snakehead::Int> multiples(std::int64_t step, std::int64_t below) noexcept;

// The sum of the elements (the host walks a set in no defined order: a sum does not care).
std::int64_t set_sum(snakehead::set<snakehead::Int> s) noexcept;

// Adds a tag (@allocates) / removes one (true when it was there).
void tag(snakehead::set<snakehead::str> tags, std::string_view t) noexcept;
bool untag(snakehead::set<snakehead::str> tags, std::string_view t) noexcept;

// -- kept by the host ---------------------------------------------------------------------

// Keeps counts in a Handle (a root), so later calls see the script's changes to it.
void watch(Counts counts) noexcept;

// The total of the dict watch() kept (0 before any).
std::int64_t watched_total() noexcept;

// The dict watch() kept, the same table (an empty new one before any: @allocates).
Counts watched() noexcept;

// -- a host class's methods ---------------------------------------------------------------

// A shelf of `capacity` slots. Its non-virtual methods are called through snakehead::host_call:
// counted (a fault in script code cannot jump over them), checked for allocations, str both
// ways as std::string_view.
struct Shelf : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    std::int64_t capacity = 4;
    std::int64_t used = 0;
    std::int64_t label_id = 0;

    std::int64_t room() const noexcept { return capacity - used; }

    // Puts n items on the shelf: ValueError (reported) when they do not fit.
    void put(std::int64_t n) noexcept;

    // A view into the host's own storage: the stub copies it into a new str.
    std::string_view label() const noexcept;
    void relabel(std::int64_t id) noexcept { label_id = id; }

    // How many times the label occurs in text (a view, valid for the call).
    std::int64_t mentions(std::string_view text) const noexcept;

    // A new dict of what is on the shelf: @allocates (tables.snkstub).
    Counts contents() noexcept;

    // Takes what fits of wanted (a dict of counts) and leaves the rest in it: the script's dict
    // changes in place. Only existing keys change, so it allocates nothing.
    void take(Counts wanted) noexcept;

    // Makes a dict without @allocates in its stub: calling it stops the program
    // (tests/expect/allocating_method).
    std::int64_t sneaky_count() noexcept;

    // Virtual: a script class may override them, so they are called as the override would be
    // (snakehead::host_method_virtual), spelled as generated code spells its types (std::int64_t
    // is the stub's i64). The host's own audit() reports a ValueError for an empty shelf.
    virtual snakehead::Int audit();
    virtual double score() { return static_cast<double>(used) / static_cast<double>(capacity); }
    virtual void grow(std::int64_t by) { capacity += by; }

    // Left out of the stub, each with why:
    static Shelf* make_default() noexcept { return nullptr; }   // static
    std::int64_t risky() { return 0; }                          // not noexcept
    bool replay() noexcept { return false; }                    // @reenters (tables.snkstub)
};

// Left out of the stub, each with why (the stub's closing comment, checked by stubgen --check):
std::int64_t from_map(const std::map<int, int>& m) noexcept;   // a std::map is not the script's dict
void keyed_by_shelf(snakehead::dict<Shelf*, snakehead::Int> d) noexcept;   // a host class has no __hash__
void frozen(snakehead::frozenset<snakehead::Int> s) noexcept;   // frozensets do not cross yet
void unhashable(snakehead::set<snakehead::list<snakehead::Int>> s) noexcept;   // a list is not hashable
void views_inside(snakehead::dict<std::string_view, snakehead::Int> d) noexcept;   // not generated code's spelling

}  // namespace tables

const snakehead::GcType tables::Shelf::gc_type = snakehead::heap_type<tables::Shelf>();
const snakehead::Descriptor tables::Shelf::descriptor = snakehead::describe<tables::Shelf>("Shelf", "tables");

namespace tables {

// (not in the unnamed namespace: members the importers compile call it, which MSVC then does not link)
void host_fault(const char* kind, std::string_view text)
{
    snakehead_host_fault(kind, text.data(), text.size());
}

namespace {

// The dict watch() keeps: a Handle in the host's own memory is a root.
std::optional<snakehead::Handle<Counts>> kept;

}  // namespace

Counts tally(snakehead::list<snakehead::str> words) noexcept
{
    Counts out;
    for (const snakehead::str& w : words) {
        if (snakehead::Int* n = out.find(w))
            *n = snakehead::Int(n->value() + 1);
        else
            out.set(w, snakehead::Int(1));
    }
    return out;
}

std::int64_t total(Counts counts) noexcept
{
    std::int64_t sum = 0;
    for (auto [key, n] : counts.items())
        sum += n.value();
    return sum;
}

void bump(Counts counts, std::string_view key, std::int64_t by) noexcept
{
    const snakehead::str k(key);
    if (snakehead::Int* n = counts.find(k))
        *n = snakehead::Int(n->value() + by);
    else
        counts.set(k, snakehead::Int(by));
}

std::int64_t lookup(Counts counts, std::string_view key) noexcept
{
    // the key as a str to look it up by: a host function that makes one is @allocates, so
    // compare by view instead (no allocation)
    for (auto [k, n] : counts.items())
        if (k.view() == key)
            return n.value();
    host_fault("KeyError", key);
    return 0;
}

bool drop(Counts counts, std::string_view key) noexcept
{
    for (auto [k, n] : counts.items())
        if (k.view() == key) {
            counts.pop(k, snakehead::Int(0));
            return true;
        }
    return false;
}

std::int64_t longest(snakehead::dict<snakehead::str, snakehead::list<snakehead::Int>> runs) noexcept
{
    std::int64_t best = 0;
    for (auto [name, run] : runs.items())
        if (snakehead::len(run).value() > best)
            best = snakehead::len(run).value();
    return best;
}

void place(Grid grid, std::int64_t x, std::int64_t y, std::string_view what) noexcept
{
    grid.set({snakehead::Int(x), snakehead::Int(y)}, snakehead::str(what));
}

std::int64_t row_count(Grid grid, std::int64_t y) noexcept
{
    std::int64_t n = 0;
    for (auto [at, what] : grid.items())
        if (at.second.value() == y)
            n += 1;
    return n;
}

double weigh(snakehead::dict<double, double> table, double at) noexcept
{
    if (std::isnan(at)) {
        host_fault("ValueError", "a nan as a dict key or set element (CPython finds one only as the same float object)");
        return 0.0;
    }
    const double* v = table.find(at);
    return v != nullptr ? *v : 0.0;
}

double mean(snakehead::dict<std::int32_t, double> samples) noexcept
{
    double sum = 0.0;
    std::int64_t n = 0;
    for (auto [k, v] : samples.items()) {
        sum += v * static_cast<double>(k);
        n += k;
    }
    return n == 0 ? 0.0 : sum / static_cast<double>(n);
}

snakehead::set<snakehead::Int> multiples(std::int64_t step, std::int64_t below) noexcept
{
    snakehead::set<snakehead::Int> out;
    for (std::int64_t k = 0; k < below; k += step)
        out.add(snakehead::Int(k));
    return out;
}

std::int64_t set_sum(snakehead::set<snakehead::Int> s) noexcept
{
    std::int64_t sum = 0;
    s.each_([&](const snakehead::Int& v) { sum += v.value(); });
    return sum;
}

void tag(snakehead::set<snakehead::str> tags, std::string_view t) noexcept { tags.add(snakehead::str(t)); }

bool untag(snakehead::set<snakehead::str> tags, std::string_view t) noexcept
{
    std::optional<snakehead::str> found;
    tags.each_([&](const snakehead::str& s) {
        if (s.view() == t)
            found = s;
    });
    if (!found)
        return false;
    tags.discard(*found);
    return true;
}

void watch(Counts counts) noexcept
{
    if (kept)
        kept->get() = counts;
    else
        kept.emplace(counts);
}

std::int64_t watched_total() noexcept { return kept ? total(kept->get()) : 0; }

Counts watched() noexcept { return kept ? kept->get() : Counts(); }

void Shelf::put(std::int64_t n) noexcept
{
    if (n > room()) {
        host_fault("ValueError", "the shelf is full");
        return;
    }
    used += n;
}

std::string_view Shelf::label() const noexcept
{
    static const char* const names[] = {"pantry", "garage", "atelier"};
    return label_id >= 0 && label_id < 3 ? names[label_id] : "other";
}

std::int64_t Shelf::mentions(std::string_view text) const noexcept
{
    const std::string_view part = label();
    std::int64_t n = 0;
    for (std::size_t at = text.find(part); at != std::string_view::npos; at = text.find(part, at + part.size()))
        n += 1;
    return n;
}

Counts Shelf::contents() noexcept
{
    Counts out;
    out.set(snakehead::str(label()), snakehead::Int(used));
    out.set(snakehead::str("free"), snakehead::Int(room()));
    return out;
}

void Shelf::take(Counts wanted) noexcept
{
    for (auto [name, n] : wanted.items()) {
        const std::int64_t fits = n.value() < room() ? n.value() : room();
        used += fits;
        *wanted.find(name) = snakehead::Int(n.value() - fits);   // an existing key: no allocation
    }
}

std::int64_t Shelf::sneaky_count() noexcept { return snakehead::len(contents()).value(); }

// inline: a class of a named module with a key function (its first virtual function not
// inline) gets no vtable from clang 18, in its own object or an importer's (docs/hosts.md;
// clang 19 emits it in the module's object)
inline snakehead::Int Shelf::audit()
{
    if (used == 0) {
        host_fault("ValueError", "an empty shelf");
        return snakehead::Int(0);
    }
    return snakehead::Int(used);
}

std::int64_t from_map(const std::map<int, int>& m) noexcept { return static_cast<std::int64_t>(m.size()); }
void keyed_by_shelf(snakehead::dict<Shelf*, snakehead::Int>) noexcept {}
void frozen(snakehead::frozenset<snakehead::Int>) noexcept {}
void unhashable(snakehead::set<snakehead::list<snakehead::Int>>) noexcept {}
void views_inside(snakehead::dict<std::string_view, snakehead::Int>) noexcept {}

}  // namespace tables
