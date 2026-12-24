// SPDX-License-Identifier: MIT
// snakehead::dict<K, V> and snakehead::set<T>: handles to tables on the script heap, as
// list<T> is to a list. Keys and elements are Int, double, str, bool, an Enum, or a tuple of
// them (a nan faults: check_key).
//
// A dict keeps insertion order, as CPython's does, and iterating over one that
// gains or loses a key faults as CPython raises RuntimeError. A set keeps CPython's table
// (SetTable), so its text shows CPython's order; a program walks one through sorted(s) (the
// specification, section 3.1).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <initializer_list>
#include <string>
#include <utility>
#include <vector>
#endif

#include "core.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// A KeyError's args for key: the tuple (key,) as its heap object, or (its repr,) where Any cannot
// box the key or the exception may not keep it. Defined at the end of any.hpp, which this header includes
// at its end, so that every translation unit that faults on a key has it.
template <class K>
Object* key_args(const K& key);

template <class T>
class set;

namespace detail {

struct NoValue {
    inline void trace_fields(Tracer&) const {}
};

// The trace in pieces of a table (ListObject::trace_from): its blocks, then its entries from `from`, as
// many as max_marks. The program runs between two pieces, and changes the table. The rule for each
// operation of a table:
// - one that moves an entry without the write barrier (drops the dead ones, closes a gap, sorts, makes
//   the table anew, takes another's storage) calls snakehead::gc::before_move_inside(this) before it
//   writes anything: the rest of the table is traced then, as it stands. An entry moved from the part
//   not traced yet to the part that is would be freed while the table holds it;
//   A table that takes another's storage also shades that block and what its entries refer to, unless
//   they were all built under the barrier in the same operation: this one may be traced already;
// - one that adds an entry or replaces a key or a value, anywhere, stores it through the barrier
//   (shaded, stored), and one that marks an entry dead or drops the last ones does nothing more.
// `from` counts places of the array that is traced, never live entries, and may be past the end of an
// array that became shorter. A table with no trace_from is traced whole, in one piece that no step
// can cut: 10 to 20 ns an entry.
template <class Entries, class Index>
std::size_t trace_entries(const Entries& entries, const Index& index, Tracer& t, std::size_t from, std::uint64_t max_marks)
{
    if (from == 0) {
        entries.trace_buffer(t);
        index.trace_buffer(t);
    }
    std::size_t i = from;
    for (std::uint64_t n = 0; i < entries.size() && n < max_marks; ++i, ++n) {
        const auto& e = entries[i];
        if (!e.live)
            continue;
        trace(t, e.key);
        if constexpr (requires { trace(t, e.value); })
            trace(t, e.value);
    }
    return i < entries.size() ? i : snakehead::gc::trace_done;
}

// The table under dict and set, laid out as CPython's dict: the entries in
// insertion order, and an open-addressed index of their positions. A removed
// entry stays where it is, marked dead (and as a tombstone in the index), until
// an insertion rebuilds the table. An iteration watches `used`, as CPython's does.
template <class K, class V>
struct Table {
    struct Entry {
        K key;
        V value;
        bool live;
    };
    HeapVec<Entry> entries;
    HeapVec<std::int64_t> index;   // -1 empty, else a position in entries
    std::int64_t used = 0;             // live entries
    std::int64_t filled = 0;           // positions placed in the index: entries, and those pop_last dropped
    std::size_t front = 0;             // every entry before it is dead: where a walk starts (a queue's or a cache's dict)

    // The position of key's entry, or -1.
    std::int64_t find(const K& key) const { return index.empty() ? -1 : find(key, hash_key(key)); }
    std::int64_t find(const K& key, std::uint64_t hash) const
    {
        if (index.empty())
            return -1;
        const std::size_t mask = index.size() - 1;
        for (auto slot = static_cast<std::size_t>(hash) & mask;; slot = (slot + 1) & mask) {
            const std::int64_t at = index[slot];
            if (at < 0)
                return -1;
            if (static_cast<std::size_t>(at) >= entries.size()) [[unlikely]]
                continue;   // an entry pop_last dropped
            const Entry& e = entries[static_cast<std::size_t>(at)];
            if (e.live && key_equal(e.key, key))
                return at;
        }
    }

    // Insert or replace (a replaced key keeps its position); the entry's position.
    std::int64_t insert(const K& key, V value)
    {
        const std::uint64_t hash = hash_key(key);
        const std::int64_t at = find(key, hash);
        if (at >= 0) {
            (void)stored(this, value);   // the write barrier (and T7's store entry: the table is its dict's member)
            entries[static_cast<std::size_t>(at)].value = std::move(value);
            return at;
        }
        return append(key, std::move(value), hash);
    }
    // Insert a key that find() did not find.
    std::int64_t append(const K& key, V value, std::uint64_t hash)
    {
        (void)stored(this, key);
        (void)stored(this, value);
        if (static_cast<std::size_t>(filled + 1) * 3 > index.size() * 2)
            rebuild(used + 1);
        entries.push_back(Entry{key, std::move(value), true});
        const auto position = static_cast<std::int64_t>(entries.size() - 1);
        place(position, hash);
        used += 1;
        return position;
    }

    void remove_at(std::int64_t at)
    {
        entries[static_cast<std::size_t>(at)].live = false;
        used -= 1;
        if (static_cast<std::size_t>(at) == front)
            skip_dead();
    }
    void skip_dead()
    {
        while (front < entries.size() && !entries[front].live)
            ++front;
    }

    // Remove the last live entry and the dead ones after it, and give it (used > 0). Their
    // positions stay in the index, as CPython's popitem leaves dummies there: `filled` counts
    // them, so that an insertion rebuilds the index in time. A new entry may take such a
    // position; a lookup that meets it in the old slot compares its key as in any other.
    Entry pop_last()
    {
        while (!entries[entries.size() - 1].live)
            entries.pop_back();
        Entry e = entries[entries.size() - 1];
        entries.pop_back();
        used -= 1;
        front = std::min(front, entries.size());
        return e;
    }

    void clear()
    {
        entries.clear();
        index.clear();
        used = 0;
        filled = 0;
        front = 0;
    }

private:
    void place(std::int64_t position, std::uint64_t hash)
    {
        const std::size_t mask = index.size() - 1;
        auto slot = static_cast<std::size_t>(hash) & mask;
        while (index[slot] >= 0)
            slot = (slot + 1) & mask;
        index[slot] = position;
        filled += 1;
    }

    // Drop the dead entries and size the index for `need` keys at most a third full.
    void rebuild(std::int64_t need)
    {
        snakehead::gc::before_move_inside(this);
        entries.erase_if([](const Entry& e) { return !e.live; });
        front = 0;
        std::size_t size = 8;
        while (size < static_cast<std::size_t>(need) * 3)
            size *= 2;
        index.assign(size, -1);
        filled = 0;
        for (std::size_t i = 0; i < entries.size(); ++i)
            place(static_cast<std::int64_t>(i), hash_key(entries[i].key));
    }
};

// hash(x) of a set's element, as CPython gives it where the runtime knows it (builtins.hpp, at the
// end of the hashes): what a set's order comes from.
template <class T>
std::int64_t element_hash(const T& v);

// The table under set and frozenset: CPython 3.14's (Objects/setobject.c), slot for slot, so
// that a set's order is CPython's: its sizes, its probes (ten slots in a row, then a jump), its
// dummies and when it grows. An element's hash is taken once an operation and kept, and __eq__
// is called only of an element of the same hash that is not the same object. The slots hold
// positions of `entries`, where the elements are.
template <class K>
struct SetTable {
    static constexpr std::uint64_t linear_probes = 9;
    static constexpr std::int64_t unused = -1, dummy = -2;
    struct Entry {
        K key;
        bool live;
    };
    struct Slot {
        std::int64_t at;   // unused, dummy, or a position in entries
        std::int64_t hash;
    };
    HeapVec<Entry> entries;
    HeapVec<Slot> slots;      // empty: eight unused ones, made by the first add
    std::int64_t used = 0;    // live elements
    std::int64_t fill = 0;    // and dummies
    std::uint32_t tables = 0;   // counts the tables made, for a search that an __eq__ interrupts

    // whether hashing or comparing elements may run the program's code, which may raise
    static constexpr bool runs_code = !(std::is_arithmetic_v<K> || std::is_enum_v<K> || std::is_same_v<K, Int> || std::is_same_v<K, str>);
    static bool failed()
    {
        if constexpr (runs_code)
            return raised();
        else
            return false;
    }

    std::uint64_t mask() const { return slots.empty() ? 7 : slots.size() - 1; }

    // The slot of key, or -1 (also with an exception pending).
    std::int64_t find(const K& key) const
    {
        const std::int64_t h = element_hash(key);   // (of an empty set too: a __hash__ runs)
        return failed() ? -1 : find(key, h);
    }
    std::int64_t find(const K& key, std::int64_t h) const
    {
        for (;;) {   // again from the start when an __eq__ changed the table
            if (slots.empty())
                return -1;
            const Seek s = seek(key, h);
            if (s.what != Seek::Changed)
                return s.what == Seek::Found ? static_cast<std::int64_t>(s.slot) : -1;
        }
    }

    // Whether the element was added: not one that is there already.
    bool add(const K& key)
    {
        const std::int64_t h = element_hash(key);
        return !failed() && add(key, h);
    }
    bool add(const K& key, std::int64_t h)
    {
        if (slots.empty())
            slots.assign(8, Slot{unused, 0});
        Seek s = seek(key, h, true);
        while (s.what == Seek::Changed
               || (s.what == Seek::Free && s.dummy_slot >= 0 && slots[static_cast<std::size_t>(s.dummy_slot)].at != dummy)) {   // (an __eq__ took it)
            if (slots.empty())
                slots.assign(8, Slot{unused, 0});
            s = seek(key, h, true);
        }
        if (s.what != Seek::Free)
            return false;
        const std::int64_t at = place(key);
        used += 1;
        if (s.dummy_slot >= 0) {
            slots[static_cast<std::size_t>(s.dummy_slot)] = Slot{at, h};
            return true;
        }
        slots[s.slot] = Slot{at, h};
        fill += 1;
        if (static_cast<std::uint64_t>(fill) * 5 >= mask() * 3)
            resize(used > 50000 ? used * 2 : used * 4);
        return true;
    }

    // Whether the element was there.
    bool discard(const K& key)
    {
        const std::int64_t h = element_hash(key);
        return !failed() && discard(key, h);
    }
    bool discard(const K& key, std::int64_t h)
    {
        const std::int64_t slot = find(key, h);
        if (slot < 0)
            return false;
        Slot& s = slots[static_cast<std::size_t>(slot)];
        entries[static_cast<std::size_t>(s.at)].live = false;
        s = Slot{dummy, -1};
        used -= 1;
        return true;
    }

    void clear()
    {
        entries.clear();
        slots.clear();
        tables += 1;
        used = 0;
        fill = 0;
    }

    // f(element, its hash) in the table's order, until it gives false. f may change this table.
    template <class F>
    void each(F&& f) const
    {
        for (std::size_t i = 0; i < slots.size(); ++i)
            if (slots[i].at >= 0) {
                const std::int64_t h = slots[i].hash;
                const K key = entries[static_cast<std::size_t>(slots[i].at)].key;
                if (!f(key, h))
                    return;
            }
    }

    // room for n elements more, as set_update_dict makes it
    void expect(std::int64_t n)
    {
        if (static_cast<std::uint64_t>(fill + n) * 5 >= mask() * 3)
            resize((used + n) * 2);
    }

    // set_merge: other's elements added
    void merge(const SetTable& other)
    {
        if (&other == this || other.used == 0)
            return;
        expect(other.used);
        if (fill != 0) {
            other.each([&](const K& key, std::int64_t h) { return add(key, h), !failed(); });
            return;
        }
        if (slots.empty())
            slots.assign(8, Slot{unused, 0});
        if (mask() == other.mask() && other.fill == other.used) {
            copy_slots(other);
            return;
        }
        entries.clear();
        used = 0;
        other.each([&](const K& key, std::int64_t h) { return insert_clean(slots, Slot{place(key), h}), ++used, true; });
        fill = used;
    }

    // set_intersection: this table, empty, made a & b
    void intersection(const SetTable& a, const SetTable& b)
    {
        if (&a == &b)
            return merge(a);
        const SetTable& walked = b.used > a.used ? a : b;
        const SetTable& other = b.used > a.used ? b : a;
        walked.each([&](const K& key, std::int64_t h) {
            if (other.find(key, h) >= 0)
                add(key, h);
            return !failed();
        });
    }

    // set_difference_update_internal
    void difference_update(const SetTable& other)
    {
        if (&other == this)
            return clear();
        const auto remove = [&](const K& key, std::int64_t h) { return discard(key, h), !failed(); };
        if ((other.used >> 3) > used) {
            const set<K> both;   // (CPython discards the elements of the intersection, a set)
            both.object()->table.intersection(*this, other);
            if (failed())
                return;
            both.object()->table.each(remove);
        }
        else {
            other.each(remove);
        }
        if (failed() || static_cast<std::uint64_t>(fill - used) <= mask() / 4)
            return;
        resize(used > 50000 ? used * 2 : used * 4);
    }

    // set_difference: this table, empty, made a - b
    void difference(const SetTable& a, const SetTable& b)
    {
        if ((a.used >> 2) > b.used) {
            merge(a);
            return difference_update(b);
        }
        a.each([&](const K& key, std::int64_t h) {
            if (b.find(key, h) < 0 && !failed())
                add(key, h);
            return !failed();
        });
    }

    // set_symmetric_difference_update_set
    void symmetric_difference_update(const SetTable& other)
    {
        if (&other == this)
            return clear();
        other.each([&](const K& key, std::int64_t h) {
            if (!discard(key, h) && !failed())
                add(key, h);
            return !failed();
        });
    }

    // set_swap_bodies' effect on the set changed: other's table, slot for slot
    void become(const SetTable& other)
    {
        table_moved(other.mask());
        slots.clear();
        slots.assign(other.mask() + 1, Slot{unused, 0});
        copy_slots(other);
    }

    // each element of this in other (of as many elements: the two are equal)
    bool within(const SetTable& other) const
    {
        bool all = true;
        each([&](const K& key, std::int64_t h) { return all = other.find(key, h) >= 0; });
        return all;
    }

    void trace_table(Tracer& t) const
    {
        for (const Entry& e : entries)
            if (e.live)
                trace(t, e.key);
        entries.trace_buffer(t);   // (last: HeapVec::trace_buffer)
        slots.trace_buffer(t);
    }

private:
    struct Seek {
        enum What { Found, Free, Failed, Changed } what;   // Failed: an exception is pending
        std::size_t slot;
        std::int64_t dummy_slot;   // the last dummy passed, which an element added takes
    };

    // The probes of set_lookkey and set_add_entry: to key's slot, or the first unused one. Where an
    // __eq__ made the table anew or put another key in the slot, they start again, as CPython's;
    // but an equal element met while adding ends them first.
    Seek seek(const K& key, std::int64_t h, bool adding = false) const
    {
        const std::uint64_t m = mask();
        const std::uint32_t made = tables;
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        std::int64_t last_dummy = -1;
        for (std::uint64_t i = perturb & m;; perturb >>= 5, i = (i * 5 + 1 + perturb) & m) {
            const std::uint64_t end = i + linear_probes <= m ? i + linear_probes : i;
            for (std::uint64_t j = i; j <= end; ++j) {
                const Slot s = slots[j];
                if (s.at == unused)
                    return {Seek::Free, static_cast<std::size_t>(j), last_dummy};
                if (s.at == dummy) {
                    last_dummy = static_cast<std::int64_t>(j);
                    continue;
                }
                if (s.hash != h)
                    continue;
                const K held = entries[static_cast<std::size_t>(s.at)].key;
                if constexpr (std::is_pointer_v<K>)
                    if (held == key)   // the same object: no __eq__
                        return {Seek::Found, static_cast<std::size_t>(j), -1};
                const bool equal = key_equal(held, key);
                if constexpr (runs_code) {
                    if (raised())
                        return {Seek::Failed, 0, -1};
                    if (!(adding && equal)) {
                        const Slot now = tables == made ? slots[j] : Slot{unused, 0};
                        bool kept = now.at >= 0 && now.hash == h;
                        if constexpr (std::is_pointer_v<K>)
                            kept = kept && entries[static_cast<std::size_t>(now.at)].key == held;
                        else
                            kept = kept && now.at == s.at;
                        if (!kept)
                            return {Seek::Changed, 0, -1};
                    }
                }
                if (equal)
                    return {Seek::Found, static_cast<std::size_t>(j), -1};
            }
        }
    }

    static void insert_clean(HeapVec<Slot>& to, Slot s)
    {
        const std::uint64_t m = to.size() - 1;
        std::uint64_t perturb = static_cast<std::uint64_t>(s.hash);
        for (std::uint64_t i = perturb & m;; perturb >>= 5, i = (i * 5 + 1 + perturb) & m) {
            const std::uint64_t end = i + linear_probes <= m ? i + linear_probes : i;
            for (std::uint64_t j = i; j <= end; ++j)
                if (to[j].at == unused) {
                    to[j] = s;
                    return;
                }
        }
    }

    // A table of the mask `now` comes in place of this one: a search under way starts again, but for a
    // table of eight slots in place of another, which CPython keeps in the set itself (there only the
    // slot compared tells)
    void table_moved(std::uint64_t now) { tables += mask() != 7 || now != 7 ? 1 : 0; }

    // set_table_resize: the smallest table of more than `need` slots, without dummies
    void resize(std::int64_t need)
    {
        std::size_t size = 8;
        while (size <= static_cast<std::size_t>(need))
            size *= 2;
        if (size == 8 && mask() == 7 && fill == used)
            return;
        HeapVec<Slot> fresh;
        fresh.assign(size, Slot{unused, 0});
        for (const Slot& s : slots)
            if (s.at >= 0)
                insert_clean(fresh, s);
        table_moved(size - 1);
        slots.swap(fresh);
        fill = used;
    }

    // other's slots in this table, of as many slots and unused all
    void copy_slots(const SetTable& other)
    {
        snakehead::gc::before_move_inside(this);
        entries.clear();
        used = 0;
        for (std::size_t i = 0; i < other.slots.size(); ++i) {
            const Slot s = other.slots[i];
            slots[i] = s;
            if (s.at >= 0) {
                slots[i].at = unused;   // (place may move the entries the slots name)
                slots[i].at = place(other.entries[static_cast<std::size_t>(s.at)].key);
                ++used;
            }
        }
        fill = other.fill;
    }

    // key among the entries, its position; the dead ones dropped when they are more than half
    std::int64_t place(const K& key)
    {
        (void)stored(this, key);   // the write barrier (and T7's store entry: the table is its set's member)
        if (entries.size() >= 16 && entries.size() > 2 * static_cast<std::size_t>(used) && !slots.empty())
            compact();
        entries.push_back(Entry{key, true});
        return static_cast<std::int64_t>(entries.size() - 1);
    }

    void compact()
    {
        std::vector<std::int64_t> moved(entries.size(), 0);
        std::int64_t kept = 0;
        for (std::size_t i = 0; i < entries.size(); ++i)
            moved[i] = entries[i].live ? kept++ : -1;
        snakehead::gc::before_move_inside(this);
        entries.erase_if([](const Entry& e) { return !e.live; });
        for (Slot& s : slots)
            if (s.at >= 0)
                s.at = moved[static_cast<std::size_t>(s.at)];
    }
};

// KeyError with the key's repr, as CPython reports it.
template <class K>
[[noreturn]] SNAKEHEAD_INLINE void fault_key(const K& key)
{
    {   // the report's message, destroyed before the fault's longjmp (5.2 I1)
        // (a repr that raises, an int's past 4300 digits or a __repr__'s, is no KeyError's business)
        std::string message;
        report_text([](const void* k, std::string& out) { out = repr_text(*static_cast<const K*>(k)); }, &key, message);
        fault_stage(message.data(), message.size());
    }
    // the KeyError's args: (key,), the key itself (any.hpp; a key Any cannot box gives the text)
    fault_staged_args(FaultKind::KeyError, key_args(key));
}

}  // namespace detail

namespace detail {
// A key whose hash and equality are the runtime's own: no code of the program runs, and nothing
// raises.
template <class K>
constexpr bool plain_key = std::is_arithmetic_v<K> || std::is_enum_v<K> || std::is_same_v<K, Int> || std::is_same_v<K, str>;
template <class A, class B>
constexpr bool plain_key<std::pair<A, B>> = plain_key<A> && plain_key<B>;
template <class... Ts>
constexpr bool plain_key<std::tuple<Ts...>> = (plain_key<Ts> && ...);
template <class T>
constexpr bool plain_key<tuple_of<T>> = plain_key<T>;
template <class... Ts>
constexpr bool plain_key<std::variant<Ts...>> = ((plain_key<Ts> || std::is_same_v<Ts, std::monostate>) && ...);

// Whether two keys are the same object. Of keys that are not objects themselves (a tuple, a value
// dataclass) nobody can tell: a pair that is compares its items, by identity first.
template <class K>
bool same_key(const K& a, const K& b)
{
    if constexpr (std::is_pointer_v<K>)
        return a == b;
    else if constexpr (requires { a.same_as(b); })   // (dynamic code's AnyKey)
        return a.same_as(b);
    else
        return false;
}

// The table under a dict whose keys may run the program's __hash__ and __eq__: CPython 3.14's
// (Objects/dictobject.c), so that the calls are CPython's. The hash is taken once an operation
// and kept with the entry, and __eq__ is called only of a key of the same hash that is not the
// same object, in the order of CPython's probes. An exception (pending, or a jump) finds the
// table as it was.
template <class K, class V>
struct HashedTable {
    static constexpr std::int64_t unused = -1, dummy = -2;
    struct Entry {
        K key;
        V value;
        bool live;
        std::int64_t hash;
    };
    HeapVec<Entry> entries;
    HeapVec<std::int64_t> index;   // unused, dummy, or a position in entries
    std::int64_t used = 0;             // live entries
    std::int64_t spent = 0;            // entries placed since the index was made (dk_usable, counted up)
    std::size_t front = 0;             // every entry before it is dead: where a walk starts
    std::uint32_t changes = 0;         // counts the indexes made, for a lookup that an __eq__ interrupts

    // dict_new_presized: the index of an empty dict that is about to take n entries
    void presize(std::int64_t n)
    {
        if (n > 5)
            resize(std::min((n * 3 + 1) / 2, std::int64_t{1} << 17));
    }

    // The position of key's entry, or -1 (also with an exception pending).
    std::int64_t find(const K& key) const
    {
        const std::int64_t h = element_hash(key);   // (of an empty dict too: a __hash__ runs)
        return raised() ? -1 : find(key, h);
    }
    std::int64_t find(const K& key, std::int64_t h) const
    {
    again:
        if (index.empty())
            return unused;
        const std::uint64_t mask = index.size() - 1;
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        for (std::uint64_t i = perturb & mask;; perturb >>= 5, i = (i * 5 + perturb + 1) & mask) {
            const std::int64_t at = index[static_cast<std::size_t>(i)];
            if (at == unused)
                return -1;
            if (at == dummy || entries[static_cast<std::size_t>(at)].hash != h)
                continue;
            const K held = entries[static_cast<std::size_t>(at)].key;
            if (same_key(held, key))   // the same object: no __eq__
                return at;
            const std::uint32_t before = changes;
            const bool equal = key_equal(held, key);
            if (raised())
                return -1;
            // The __eq__ changed the dict: again from the start where CPython starts again, when the
            // table was made anew or this entry is another (not when others came or went).
            if (changes != before || static_cast<std::size_t>(at) >= entries.size())
                goto again;
            const Entry& e = entries[static_cast<std::size_t>(at)];
            if (!e.live || e.hash != h)
                goto again;
            if constexpr (std::is_pointer_v<K>) {
                if (e.key != held)
                    goto again;
            } else if constexpr (requires { held.replaced_by(held); }) {
                if (held.replaced_by(e.key))
                    goto again;
            }
            if (equal)
                return at;
        }
    }

    // Insert or replace (a replaced key keeps its position)
    void insert(const K& key, V value)
    {
        const std::int64_t h = element_hash(key);
        if (!raised())
            insert(key, std::move(value), h);
    }
    void insert(const K& key, V value, std::int64_t h)
    {
        const std::int64_t at = find(key, h);
        if (raised())
            return;
        if (at >= 0)
            entries[static_cast<std::size_t>(at)].value = stored(this, std::move(value));
        else
            append(key, std::move(value), h);
    }

    // d.setdefault: the position of key's entry, made with value where there is none; -1 with an
    // exception pending
    std::int64_t find_or_insert(const K& key, V value)
    {
        const std::int64_t h = element_hash(key);
        if (raised())
            return -1;
        const std::int64_t at = find(key, h);
        if (at >= 0 || raised())
            return at;
        append(key, std::move(value), h);
        return static_cast<std::int64_t>(entries.size()) - 1;
    }

    void remove_at(std::int64_t at)
    {
        Entry& e = entries[static_cast<std::size_t>(at)];
        index[slot_of(at, e.hash)] = dummy;
        e.live = false;
        used -= 1;
        while (front < entries.size() && !entries[front].live)
            ++front;
    }

    // Remove the last live entry and the dead ones after it, and give it (used > 0)
    Entry pop_last()
    {
        while (!entries[entries.size() - 1].live)
            entries.pop_back();
        Entry e = entries[entries.size() - 1];
        index[slot_of(static_cast<std::int64_t>(entries.size()) - 1, e.hash)] = dummy;
        entries.pop_back();
        used -= 1;
        front = std::min(front, entries.size());
        return e;
    }

    void clear()
    {
        entries.clear();
        index.clear();
        used = 0;
        spent = 0;
        front = 0;
        changes += 1;
    }

    // d.copy() into this table, empty: other's slot for slot, unless many are dead
    void copy(const HashedTable& other)
    {
        if (other.used == 0)
            return;
        if (other.used >= static_cast<std::int64_t>(other.entries.size()) * 2 / 3)
            clone(other);
        else
            merge(other);
    }

    // dict_dict_merge: other's entries inserted, with the hashes kept
    void merge(const HashedTable& other)
    {
        if (&other == this || other.used == 0)
            return;
        if (used == 0 && other.used == static_cast<std::int64_t>(other.entries.size())
            && (other.index.size() == 8 || usable(other.index.size() / 2) < other.used))
            return clone(other);
        if (usable(index.empty() ? 1 : index.size()) < other.used)
            resize(((used + other.used) * 3 + 1) / 2);
        const std::int64_t size = other.used;
        for (std::size_t i = 0; i < other.entries.size(); ++i) {
            if (!other.entries[i].live)
                continue;
            const K key = other.entries[i].key;
            insert(key, other.entries[i].value, other.entries[i].hash);
            if (raised())
                return;
            if (other.used != size) [[unlikely]]
                fault(FaultKind::RuntimeError, "dict mutated during update");
        }
    }

private:
    static std::int64_t usable(std::size_t size) { return static_cast<std::int64_t>((size << 1) / 3); }

    // The slot that holds position `at`, of an entry of hash h
    std::size_t slot_of(std::int64_t at, std::int64_t h) const
    {
        const std::uint64_t mask = index.size() - 1;
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        for (std::uint64_t i = perturb & mask;; perturb >>= 5, i = (i * 5 + perturb + 1) & mask)
            if (index[static_cast<std::size_t>(i)] == at)
                return static_cast<std::size_t>(i);
    }

    // `at` in the first slot free for h, an unused one or a dummy
    void place(std::int64_t at, std::int64_t h)
    {
        const std::uint64_t mask = index.size() - 1;
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        std::uint64_t i = perturb & mask;
        while (index[static_cast<std::size_t>(i)] >= 0) {
            perturb >>= 5;
            i = (i * 5 + perturb + 1) & mask;
        }
        index[static_cast<std::size_t>(i)] = at;
        spent += 1;
    }

    void append(const K& key, V value, std::int64_t h)
    {
        if (index.empty() || spent >= usable(index.size()))
            resize(used * 3);
        // the write barrier (and T7's store entry: the table is its dict's member), after the last
        // comparison: no code of the program runs between it and the store
        (void)stored(this, key);
        (void)stored(this, value);
        entries.push_back(Entry{key, std::move(value), true, h});
        place(static_cast<std::int64_t>(entries.size()) - 1, h);
        used += 1;
    }

    // dictresize: the smallest index of at least `need` slots, without the dead entries. The only
    // place that moves entries: erase_if moves references to lower places, and no code of the
    // program runs until the last of them has moved.
    void resize(std::int64_t need)
    {
        snakehead::gc::before_move_inside(this);   // (a trace of this table in pieces, ended first)
        entries.erase_if([](const Entry& e) { return !e.live; });
        std::size_t size = 8;
        while (size < static_cast<std::size_t>(need))
            size *= 2;
        index.assign(size, unused);
        spent = 0;
        front = 0;
        changes += 1;
        for (std::size_t i = 0; i < entries.size(); ++i)
            place(static_cast<std::int64_t>(i), entries[i].hash);
    }

    void clone(const HashedTable& other)
    {
        entries.clear();
        for (const Entry& e : other.entries) {
            if (e.live) {
                (void)stored(this, e.key);
                (void)stored(this, e.value);
            }
            entries.push_back(e);
        }
        index.assign(other.index.size(), unused);
        for (std::size_t i = 0; i < other.index.size(); ++i)
            index[i] = other.index[i];
        used = other.used;
        spent = other.spent;
        front = other.front;
        changes += 1;
    }
};

template <class K, class V>
using DictTable = std::conditional_t<plain_key<K>, Table<K, V>, HashedTable<K, V>>;
}  // namespace detail

template <class K, class V>
struct DictObject : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::DictTable<K, V> table;
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const { return detail::trace_entries(table.entries, table.index, t, from, max_marks); }
    void trace_fields(Tracer& t) const
    {
        for (const auto& e : table.entries)
            if (e.live) {
                trace(t, e.key);
                trace(t, e.value);
            }
        table.entries.trace_buffer(t);   // (last: HeapVec::trace_buffer)
        table.index.trace_buffer(t);
    }
};

template <class K, class V>
const GcType DictObject<K, V>::gc_type = heap_type<DictObject<K, V>>();
template <class K, class V>
const Descriptor DictObject<K, V>::descriptor = detail::runtime_descriptor<DictObject<K, V>>("dict", Kind::Dict);

template <class K, class V>
class dict_keys;
template <class K, class V>
class dict_values;
template <class K, class V>
class dict_items;

// The operators of dict::update: each gives the value's own type.
struct aug_add {
    template <class A, class B>
    A operator()(const A& a, const B& b) const { return A(a + b); }
};
struct aug_sub {
    template <class A, class B>
    A operator()(const A& a, const B& b) const { return A(a - b); }
};
struct aug_mul {
    template <class A, class B>
    A operator()(const A& a, const B& b) const { return A(a * b); }
};
struct aug_and {
    template <class A, class B>
    A operator()(const A& a, const B& b) const { return A(a & A(b)); }
};
struct aug_or {
    template <class A, class B>
    A operator()(const A& a, const B& b) const { return A(a | A(b)); }
};
struct aug_xor {
    template <class A, class B>
    A operator()(const A& a, const B& b) const { return A(a ^ A(b)); }
};

template <class K, class V>
class dict {
public:
    dict() : o_(make<DictObject<K, V>>()) {}
    dict(std::initializer_list<std::pair<K, V>> items) : dict()
    {
        display(static_cast<std::int64_t>(items.size()), [&](std::int64_t i) { return items.begin()[i].first; }, [&](std::int64_t i) { return items.begin()[i].second; });
    }

    // {key(0): value(0), ...}, n items, into this new dict as CPython makes it, which its probes, and so the
    // calls of __eq__, depend on: up to 15 at once, in a table sized for them (BUILD_MAP); more, one at a
    // time in groups of 17, each group after the first a dict of its own that is merged in
    template <class Key, class Value>
    void display(std::int64_t n, const Key& key, const Value& value) const
    {
        const auto fill = [&](const dict& d, std::int64_t from, std::int64_t to) {
            if constexpr (!detail::plain_key<K>)
                if (to - from <= 15)
                    d.o_->table.presize(to - from);
            for (std::int64_t i = from; i < to; ++i) {
                d.set(key(i), value(i));
                if constexpr (!detail::plain_key<K>)
                    if (raised())
                        return;
            }
        };
        if constexpr (detail::plain_key<K>)
            return fill(*this, 0, n);
        fill(*this, 0, std::min<std::int64_t>(n, 17));
        for (std::int64_t i = 17; i < n && !raised(); i += 17) {
            const dict part;
            fill(part, i, std::min(n, i + 17));
            if (!raised())
                update(part);
        }
    }

    Int size() const { return Int::of_size(static_cast<std::size_t>(o_->table.used)); }

    // d[key]: a KeyError fault when absent. A value, not a reference into the table, which an
    // insertion (another thread's too, SPEC.md 5.3 T7) may move.
    SNAKEHEAD_INLINE V operator[](const K& key) const
    {
        check_lookup(key);
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]] {
            if (failed())
                return V{};
            detail::fault_key(key);
        }
        return o_->table.entries[static_cast<std::size_t>(at)].value;
    }

    // d[key] = value
    SNAKEHEAD_INLINE void set(const K& key, V value) const
    {
        check_key(key);
        o_->table.insert(key, std::move(value));
    }

    // d[key] op= x in one lookup, for an operator (aug_add and the others below) that combines
    // the value with x without user code and without an error: an int's, a float's, a str's.
    // What runs here is what may run under the dict's lock (SPEC.md 5.3 T7); any other
    // augmented assignment reads d[key] and stores back with set(), as CPython does.
    template <class Op, class X>
    SNAKEHEAD_INLINE void update(const K& key, Op op, const X& x) const
    {
        if constexpr (!detail::plain_key<K>) {   // two lookups, as CPython makes: a __hash__ runs twice
            const V old = (*this)[key];
            if (!failed())
                set(key, op(old, x));
            return;
        }
        check_lookup(key);
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]]
            detail::fault_key(key);
        V& slot = o_->table.entries[static_cast<std::size_t>(at)].value;
        slot = stored(o_, op(static_cast<const V&>(slot), x));
    }
    SNAKEHEAD_INLINE bool contains(const K& key) const
    {
        check_lookup(key);
        return o_->table.find(key) >= 0;
    }

    // The value at key, or null when it is absent; never a fault, so host code can look a key up
    // (specification 5.2 B15; a nan key is never found). Valid until the next insertion of a new
    // key; a store through it is a store into the dict, so it goes through snakehead::shaded.
    V* find(const K& key) const
    {
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? nullptr : &o_->table.entries[static_cast<std::size_t>(at)].value;
    }

    SNAKEHEAD_INLINE V get(const K& key, V otherwise) const
    {
        check_lookup(key);
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? otherwise : o_->table.entries[static_cast<std::size_t>(at)].value;
    }

    // d.get(key): None when the key is absent. An object's None is the null pointer (V
    // itself); a value's is a std::variant with std::monostate (as a `T | None` union is).
    SNAKEHEAD_INLINE auto get_or_none(const K& key) const
        -> std::conditional_t<std::is_pointer_v<V>, V, std::variant<V, std::monostate>>
    {
        check_lookup(key);
        const std::int64_t at = o_->table.find(key);
        if constexpr (std::is_pointer_v<V>)
            return at < 0 ? V{} : o_->table.entries[static_cast<std::size_t>(at)].value;
        else {
            if (at < 0)
                return std::monostate{};
            return o_->table.entries[static_cast<std::size_t>(at)].value;
        }
    }

    // d.copy(): a new dict with the same entries
    SNAKEHEAD_INLINE dict copy() const
    {
        dict out;
        if constexpr (detail::plain_key<K>)
            for (auto [key, value] : items())
                out.set(key, value);
        else
            out.o_->table.copy(o_->table);
        return out;
    }

    // d.update(other): other's entries copied in, in its order; a key already here keeps its
    // position and takes other's value
    SNAKEHEAD_INLINE void update(const dict& other) const
    {
        if constexpr (detail::plain_key<K>)
            for (auto [key, value] : other.items())
                set(key, std::move(value));
        else
            o_->table.merge(other.o_->table);
    }

    // a | b: a copy of a with b's entries updated in; a |= b: a itself updated (an alias sees it)
    friend dict operator|(const dict& a, const dict& b)
    {
        dict out = a.copy();
        out.update(b);
        return out;
    }
    friend const dict& operator|=(const dict& a, const dict& b)
    {
        if (a.o_ != b.o_)
            a.update(b);
        return a;
    }

    // d.pop(key): a KeyError fault when absent
    SNAKEHEAD_INLINE V pop(const K& key) const
    {
        check_lookup(key);
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find(key);   // (an empty dict's hashes no key, as CPython's)
        if (at < 0) [[unlikely]] {
            if (failed())
                return V{};
            detail::fault_key(key);
        }
        return take(at);
    }
    SNAKEHEAD_INLINE V pop(const K& key, V otherwise) const
    {
        check_lookup(key);
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find(key);
        return at < 0 ? otherwise : take(at);
    }
    // d.pop(key, None) where V has no None of its own: get_or_none()'s result
    SNAKEHEAD_INLINE auto pop_or_none(const K& key) const -> decltype(this->get_or_none(key))
    {
        check_lookup(key);
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find(key);
        if constexpr (std::is_pointer_v<V>)
            return at < 0 ? V{} : take(at);
        else {
            if (at < 0)
                return std::monostate{};
            return take(at);
        }
    }

    // del d[key]: a KeyError fault when absent
    SNAKEHEAD_INLINE void erase(const K& key) const
    {
        check_lookup(key);
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]] {
            if (failed())
                return;
            detail::fault_key(key);
        }
        o_->table.remove_at(at);
    }

    void clear() const { o_->table.clear(); }

    // d.popitem(): the last item, removed; O(1) amortised.
    SNAKEHEAD_INLINE std::pair<K, V> popitem() const
    {
        if (o_->table.used == 0) [[unlikely]]
            detail::fault_key(str("popitem(): dictionary is empty"));
        const auto e = o_->table.pop_last();
        return {e.key, e.value};
    }

    // the first item removed (functools.lru_cache's oldest); O(1) amortised
    void drop_first() const
    {
        if (o_->table.used > 0)
            o_->table.remove_at(static_cast<std::int64_t>(o_->table.front));
    }

    SNAKEHEAD_INLINE V setdefault(const K& key, V otherwise) const
    {
        check_key(key);
        if constexpr (!detail::plain_key<K>) {
            const std::int64_t made = o_->table.find_or_insert(key, otherwise);
            return made >= 0 ? o_->table.entries[static_cast<std::size_t>(made)].value : otherwise;
        }
        else {
            const std::uint64_t h = hash_key(key);
            const std::int64_t at = o_->table.find(key, h);
            if (at >= 0)
                return o_->table.entries[static_cast<std::size_t>(at)].value;
            o_->table.append(key, otherwise, h);
            return otherwise;
        }
    }

    // Iteration in insertion order, checked as CPython's dictiter checks: a size other than at
    // the start faults when the iteration next steps ("changed size"); a key deleted and another
    // added keep the size and the iteration goes on, and only an entry found after as many
    // entries as the dict had at the start is "keys changed".
    template <class Project>
    class iterator {
    public:
        iterator() = default;  // a generator's field, set before it is used
        iterator(DictObject<K, V>* o) : o_(o), i_(o->table.front), used_(o->table.used), left_(o->table.used) {}
        SNAKEHEAD_INLINE bool operator!=(const iterator&)
        {
            const auto& table = o_->table;
            if (table.used != used_) [[unlikely]] {
                if (left_ < 0)   // ended by "keys changed", as CPython's (di_dict = NULL)
                    return false;
                fault(FaultKind::RuntimeError, "dictionary changed size during iteration");
            }
            while (i_ < table.entries.size() && !table.entries[i_].live)
                ++i_;
            if (i_ >= table.entries.size())
                return false;
            if (left_ == 0) [[unlikely]] {
                left_ = -1;   // ended: a later step stops
                i_ = static_cast<std::size_t>(-1);
                fault(FaultKind::RuntimeError, "dictionary keys changed during iteration");
            }
            return true;
        }
        decltype(auto) operator*() const { return Project{}(o_->table.entries[i_]); }
        iterator& operator++()
        {
            ++i_;
            --left_;
            return *this;
        }

        void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        DictObject<K, V>* o_ = nullptr;
        std::size_t i_ = 0;
        std::int64_t used_ = 0;
        std::int64_t left_ = 0;   // entries still to come, as CPython's di->len; -1: ended
    };

    using Entry = typename detail::DictTable<K, V>::Entry;
    struct Key {
        K operator()(const Entry& e) const { return e.key; }
    };
    struct Value {
        V& operator()(Entry& e) const { return e.value; }
    };
    struct Item {
        std::pair<K, V> operator()(const Entry& e) const { return {e.key, e.value}; }
    };

    template <class Project>
    struct view {
        DictObject<K, V>* o;
        void trace_fields(Tracer& t) const { t.edge(o); }
        iterator<Project> begin() const { return {o}; }
        iterator<Project> end() const { return {o}; }
    };

    // for key in d / d.keys() / d.values() / d.items(): `for (auto [k, v] : d.items())`
    iterator<Key> begin() const { return {o_}; }
    iterator<Key> end() const { return {o_}; }
    view<Key> keys() const { return {o_}; }
    view<Value> values() const { return {o_}; }
    view<Item> items() const { return {o_}; }

public:
    void trace_fields(Tracer& t) const { t.edge(o_); }

    // d.keys(), d.values(), d.items() as values (outside a for loop): live views
    dict_keys<K, V> keys_view() const;
    dict_values<K, V> values_view() const;
    dict_items<K, V> items_view() const;

    // Its heap object, and a dict of one: how snakehead::Any holds a dict[str, Any].
    DictObject<K, V>* object() const { return o_; }
    static dict of_object(DictObject<K, V>* o) { return dict(o, detail::Adopt{}); }

private:
    dict(DictObject<K, V>* o, detail::Adopt) : o_(o) {}
    // whether a key's __hash__ or __eq__ raised: the exception is pending
    static bool failed()
    {
        if constexpr (detail::plain_key<K>)
            return false;
        else
            return raised();
    }
    V take(std::int64_t at) const
    {
        V value = o_->table.entries[static_cast<std::size_t>(at)].value;
        o_->table.remove_at(at);
        return value;
    }

    DictObject<K, V>* o_;
};

// len(d)
template <class K, class V>
Int len(const dict<K, V>& d)
{
    return d.size();
}

// print({'a': 1})
template <class K, class V>
std::string to_text(const dict<K, V>& d)
{
    std::string out = "{";
    bool first = true;
    for (auto [key, value] : d.items()) {
        if (!first)
            out += ", ";
        out += repr_text(key);
        out += ": ";
        out += repr_text(value);
        first = false;
    }
    return out + "}";
}

// The views d.keys(), d.values() and d.items() give as values: live,
// as CPython's, holding the dict's heap object. They iterate as the dict does (gaining or losing
// a key meanwhile faults as CPython raises RuntimeError), print as CPython's repr
// (dict_keys(['a'])), and compare as CPython's: a keys or items view as a set, a values view by
// identity (each call makes a new one, so d.values() == d.values() is False: its serial).
template <class K, class V>
class dict_keys {
public:
    using iterator = typename dict<K, V>::template iterator<typename dict<K, V>::Key>;
    dict_keys() = default;   // a generator's field, set before it is used
    explicit dict_keys(DictObject<K, V>* o) : o_(o) {}
    iterator begin() const { return {o_}; }
    iterator end() const { return {o_}; }
    Int size() const { return Int::of_size(static_cast<std::size_t>(o_->table.used)); }
    SNAKEHEAD_INLINE bool contains(const K& key) const
    {
        check_lookup(key);
        return o_->table.find(key) >= 0;
    }
    dict<K, V> mapping() const { return dict<K, V>::of_object(o_); }
    ::snakehead::list<K> list() const
    {
        ::snakehead::list<K> out;
        for (const auto& e : o_->table.entries)
            if (e.live)
                out.append(e.key);
        return out;
    }
    void trace_fields(Tracer& t) const { t.edge(o_); }
    DictObject<K, V>* object() const { return o_; }
    using key_type = K;
    using mapped_type = V;

private:
    DictObject<K, V>* o_ = nullptr;
};

namespace detail {
// A values view's identity (dict_values): a number no other view had.
inline std::uint64_t next_view_serial()
{
    static std::atomic<std::uint64_t> next{0};
    return next.fetch_add(1, std::memory_order_relaxed) + 1;
}
}  // namespace detail

template <class K, class V>
class dict_values {
public:
    using iterator = typename dict<K, V>::template iterator<typename dict<K, V>::Value>;
    dict_values() = default;
    explicit dict_values(DictObject<K, V>* o) : o_(o), serial_(detail::next_view_serial()) {}
    iterator begin() const { return {o_}; }
    iterator end() const { return {o_}; }
    Int size() const { return Int::of_size(static_cast<std::size_t>(o_->table.used)); }
    std::uint64_t serial() const { return serial_; }
    ::snakehead::list<V> list() const
    {
        ::snakehead::list<V> out;
        for (const auto& e : o_->table.entries)
            if (e.live)
                out.append(e.value);
        return out;
    }
    void trace_fields(Tracer& t) const { t.edge(o_); }
    DictObject<K, V>* object() const { return o_; }
    using key_type = K;
    using mapped_type = V;

private:
    DictObject<K, V>* o_ = nullptr;
    std::uint64_t serial_ = 0;
};

template <class K, class V>
class dict_items {
public:
    using iterator = typename dict<K, V>::template iterator<typename dict<K, V>::Item>;
    dict_items() = default;
    explicit dict_items(DictObject<K, V>* o) : o_(o) {}
    iterator begin() const { return {o_}; }
    iterator end() const { return {o_}; }
    Int size() const { return Int::of_size(static_cast<std::size_t>(o_->table.used)); }
    // (k, v) in d.items(): the key's entry, its value equal (CPython compares the value by ==)
    bool contains(const std::pair<K, V>& kv) const;   // after py_eq, below
    ::snakehead::list<std::pair<K, V>> list() const
    {
        ::snakehead::list<std::pair<K, V>> out;
        for (const auto& e : o_->table.entries)
            if (e.live)
                out.append(std::pair<K, V>{e.key, e.value});
        return out;
    }
    void trace_fields(Tracer& t) const { t.edge(o_); }
    DictObject<K, V>* object() const { return o_; }
    using key_type = K;
    using mapped_type = V;

private:
    DictObject<K, V>* o_ = nullptr;
};

template <class K, class V>
dict_keys<K, V> dict<K, V>::keys_view() const
{
    return dict_keys<K, V>(o_);
}
template <class K, class V>
dict_values<K, V> dict<K, V>::values_view() const
{
    return dict_values<K, V>(o_);
}
template <class K, class V>
dict_items<K, V> dict<K, V>::items_view() const
{
    return dict_items<K, V>(o_);
}

template <class K, class V>
Int len(const dict_keys<K, V>& v)
{
    return v.size();
}
template <class K, class V>
Int len(const dict_values<K, V>& v)
{
    return v.size();
}
template <class K, class V>
Int len(const dict_items<K, V>& v)
{
    return v.size();
}

namespace detail {
template <class View>
std::string view_text(const char* name, const View& v)
{
    std::string out = name;
    out += "([";
    bool first = true;
    for (const auto& x : v.list()) {
        if (!first)
            out += ", ";
        // (+= and not +: MSVC does not find std::string's operator+ here in the module form)
        if constexpr (requires { x.first; x.second; }) {
            out += "(";
            out += repr_text(x.first);
            out += ", ";
            out += repr_text(x.second);
            out += ")";
        } else {
            out += repr_text(x);
        }
        first = false;
    }
    out += "])";
    return out;
}

// A set-like view (keys, items) or a set equal to another: the same size, each element of [a]
// in [b] (CPython's dictviews_richcompare / all_contained_in).
template <class A, class B>
bool set_like_equal(const A& a, const B& b)
{
    if (len(a) != len(b))
        return false;
    for (const auto& x : a.list())
        if (!b.contains(x))
            return false;
    return true;
}
}  // namespace detail

template <class K, class V>
std::string to_text(const dict_keys<K, V>& v)
{
    return detail::view_text("dict_keys", v);
}
template <class K, class V>
std::string to_text(const dict_values<K, V>& v)
{
    return detail::view_text("dict_values", v);
}
template <class K, class V>
std::string to_text(const dict_items<K, V>& v)
{
    return detail::view_text("dict_items", v);
}

// == of dict views, as CPython compares them: keys and items views as sets (with each other or
// with a set or frozenset of their elements), values views by identity.
template <class K, class V, class Other>
bool view_eq(const dict_keys<K, V>& a, const Other& b)
{
    return detail::set_like_equal(a, b);
}
template <class K, class V, class Other>
bool view_eq(const dict_items<K, V>& a, const Other& b)
{
    return detail::set_like_equal(a, b);
}
template <class K, class V>
bool view_eq(const dict_values<K, V>& a, const dict_values<K, V>& b)
{
    return a.serial() == b.serial();
}
template <class Other, class K, class V>
    requires(!std::is_same_v<Other, dict_keys<K, V>>)
bool view_eq(const Other& a, const dict_keys<K, V>& b)
{
    return detail::set_like_equal(b, a);
}
template <class Other, class K, class V>
    requires(!std::is_same_v<Other, dict_items<K, V>>)
bool view_eq(const Other& a, const dict_items<K, V>& b)
{
    return detail::set_like_equal(b, a);
}

template <class T>
struct SetObject : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::SetTable<T> table;
    void trace_fields(Tracer& t) const { table.trace_table(t); }
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const { return detail::trace_entries(table.entries, table.slots, t, from, max_marks); }
};

// A dict display's unpack ({**d}): other's entries merged into `into` in order, a key already
// there taking other's value, as CPython's dict display does; `into` is given back.
template <class K, class V>
SNAKEHEAD_INLINE dict<K, V> dict_merged(dict<K, V> into, const dict<K, V>& other)
{
    into.update(other);
    return into;
}

template <class T>
const GcType SetObject<T>::gc_type = heap_type<SetObject<T>>();
template <class T>
const Descriptor SetObject<T>::descriptor = detail::runtime_descriptor<SetObject<T>>("set", Kind::Set);

template <class T>
class set {
public:
    set() : o_(make<SetObject<T>>()) {}
    set(std::initializer_list<T> items) : set()
    {
        for (const T& item : items)
            add(item);
    }

    Int size() const { return Int::of_size(static_cast<std::size_t>(o_->table.used)); }
    SNAKEHEAD_INLINE bool contains(const T& item) const
    {
        check_key(item);
        return o_->table.find(item) >= 0;
    }
    SNAKEHEAD_INLINE void add(T item) const
    {
        check_key(item);
        o_->table.add(item);
    }

    // s.remove(item): a KeyError fault when absent
    SNAKEHEAD_INLINE void remove(const T& item) const
    {
        check_key(item);
        if (!o_->table.discard(item) && !o_->table.failed()) [[unlikely]]
            detail::fault_key(item);
    }

    SNAKEHEAD_INLINE void discard(const T& item) const
    {
        check_key(item);
        o_->table.discard(item);
    }

    void clear() const { o_->table.clear(); }

    // sorted(s): the one way to walk a set
    list<T> sorted() const
    {
        std::vector<T> items;
        each_([&](const T& item) { items.push_back(item); });
        std::sort(items.begin(), items.end(), [](const T& a, const T& b) { return a < b; });
        list<T> out;
        for (const T& item : items)
            out.append(item);
        return out;
    }

    // a | b, a & b, a ^ b, a - b: new sets, made as CPython makes them (their order is its)
    friend set operator|(const set& a, const set& b)
    {
        set out;
        out.o_->table.merge(a.o_->table);
        if (a.o_ != b.o_)
            out.o_->table.merge(b.o_->table);
        return out;
    }
    friend set operator&(const set& a, const set& b)
    {
        set out;
        out.o_->table.intersection(a.o_->table, b.o_->table);
        return out;
    }
    friend set operator^(const set& a, const set& b)
    {
        set out;
        out.o_->table.merge(b.o_->table);
        out.o_->table.symmetric_difference_update(a.o_->table);
        return out;
    }
    friend set operator-(const set& a, const set& b)
    {
        set out;
        out.o_->table.difference(a.o_->table, b.o_->table);
        return out;
    }

    // each element in other too (== of two sets, with their sizes)
    bool within(const set& other) const { return o_->table.within(other.o_->table); }

    // each element, in the table's order
    template <class F>
    void each_(F&& f) const
    {
        o_->table.each([&](const T& item, std::int64_t) { return f(item), true; });
    }

    // a == b (a dataclass's field): the same elements, which compare by their keys
    friend bool operator==(const set& a, const set& b) { return a.size() == b.size() && a.within(b); }

    // s |= b, s &= b, s ^= b, s -= b: the set itself changes (an alias sees it); b may be s
    // (CPython's update, intersection_update, symmetric_difference_update, difference_update)
    const set& operator|=(const set& b) const
    {
        o_->table.merge(b.o_->table);
        return *this;
    }
    // CPython builds the intersection, then replaces the contents with it: the set is unchanged
    // where a comparison raises while it is built
    const set& operator&=(const set& b) const
    {
        const set out = *this & b;
        if (!o_->table.failed())
            o_->table.become(out.o_->table);
        return *this;
    }
    const set& operator^=(const set& b) const
    {
        o_->table.symmetric_difference_update(b.o_->table);
        return *this;
    }
    const set& operator-=(const set& b) const
    {
        o_->table.difference_update(b.o_->table);
        return *this;
    }

    void trace_fields(Tracer& t) const { t.edge(o_); }

    // Its heap object, and a set of one (a global before its initialisation is null)
    SetObject<T>* object() const { return o_; }
    static set of_object(SetObject<T>* o) { return set(o, detail::Adopt{}); }

private:
    set(SetObject<T>* o, detail::Adopt) : o_(o) {}
    SetObject<T>* o_;
};

// len(s)
template <class T>
Int len(const set<T>& s)
{
    return s.size();
}

// print(s), str(s), repr(s): the elements in the table's order, as CPython's
template <class T>
std::string to_text(const set<T>& s)
{
    if (s.size() == 0)
        return "set()";
    std::string out = "{";
    bool first = true;
    s.each_([&](const T& item) {
        out += first ? "" : ", ";
        out += repr_text(item);
        first = false;
    });
    return out + "}";
}

// {1, 2, 3} of constants: CPython keeps the display as a frozenset and merges it into a new set,
// which gives another order than adding them in turn does
template <class T>
set<T> set_constant(std::initializer_list<T> items)
{
    const set<T> constant(items);
    set<T> out;
    out.object()->table.merge(constant.object()->table);
    return out;
}

// -- displays of literals: containers made from a constant table (docs/design/displays.md) ---------
//
// A large list, set or dict display of literals is a static constexpr array of rows, and of_rows makes the
// container in a loop: the display's items are never temporaries of one frame. No collection can run
// meanwhile (a safe point is none of these functions'), and nothing here raises or runs code of the program's.

// A str in a row: a literal without a NUL inside.
struct TextRow {
    const char* text;
    std::size_t size;
    template <std::size_t N>
    constexpr TextRow(const char (&literal)[N]) : text(literal), size(N - 1) {}
};

namespace detail {
// The value of type T a part of a row stands for.
template <class T>
struct RowValue {
    static T of(const T& part) { return part; }
};
template <>
struct RowValue<str> {
    static inline str of(const TextRow& part) { return str::of_literal(part.text, part.size); }
};
template <>
struct RowValue<Int> {
    static inline Int of(std::int64_t part) { return Int(part); }
};
template <class A, class B>
struct RowValue<std::pair<A, B>> {
    template <class P, class Q>
    static std::pair<A, B> of(const std::pair<P, Q>& row)
    {
        return {RowValue<A>::of(row.first), RowValue<B>::of(row.second)};
    }
};
template <class... Ts>
struct RowValue<std::tuple<Ts...>> {
    template <class... Ps>
    static std::tuple<Ts...> of(const std::tuple<Ps...>& row)
    {
        return std::apply([](const Ps&... parts) { return std::tuple<Ts...>{RowValue<Ts>::of(parts)...}; }, row);
    }
};

template <class T, class Row>
SNAKEHEAD_NOINLINE void add_rows(const list<T>& out, const Row* row, std::size_t n)
{
    out.object()->items.reserve(n);
    for (const Row* const end = row + n; row != end; ++row)
        out.append(RowValue<T>::of(*row));
}
// (as the display: each item in turn, the first of equal keys kept and the last value)
template <class T, class Row>
SNAKEHEAD_NOINLINE void add_rows(const set<T>& out, const Row* row, std::size_t n)
{
    for (const Row* const end = row + n; row != end; ++row)
        out.add(RowValue<T>::of(*row));
}
template <class K, class V, class Row>
SNAKEHEAD_NOINLINE void add_rows(const dict<K, V>& out, const Row* row, std::size_t n)
{
    for (const Row* const end = row + n; row != end; ++row)
        out.set(RowValue<K>::of(row->first), RowValue<V>::of(row->second));
}
}  // namespace detail

template <class Container, class Row, std::size_t N>
Container of_rows(const Row (&rows)[N])
{
    Container out;
    detail::add_rows(out, rows, N);
    return out;
}
// (set_constant's order)
template <class Container, class Row, std::size_t N>
Container constant_of_rows(const Row (&rows)[N])
{
    const Container constant = of_rows<Container>(rows);
    Container out;
    out.object()->table.merge(constant.object()->table);
    return out;
}

/// s.translate(table): each code point the table has replaced by its value (an int: that code
// point, a ValueError fault beyond range(0x110000); a str: that text; None: dropped), as
// CPython translates. The faults are raised by the inline functions, so that they are
// located in the generated code.
namespace detail {
inline bool append_translated(std::string& out, const Int& code)
{
    if (!code.is_small() || code.value() < 0 || code.value() > 0x10FFFF) [[unlikely]]
        return false;
    append_code_point(out, static_cast<char32_t>(code.value()));
    return true;
}
inline bool append_translated(std::string& out, const str& text)
{
    out += text.view();
    return true;
}
inline bool append_translated(std::string&, std::monostate) { return true; }
template <class... Ts>
bool append_translated(std::string& out, const std::variant<Ts...>& v)
{
    return std::visit([&](const auto& m) { return append_translated(out, m); }, v);
}
// false at a mapping beyond range(0x110000)
template <class V>
bool translate_into(std::string& out, const str& s, const dict<Int, V>& table)
{
    for (const char32_t c : code_points_of(s)) {
        const Int code = static_cast<std::int64_t>(c);
        if (!table.contains(code))
            append_code_point(out, c);
        else if (!append_translated(out, table[code]))
            return false;
    }
    return true;
}
template <class V>
dict<Int, V> maketrans_points(const str& x, const str& y)
{
    dict<Int, V> out;
    const std::vector<char32_t> from = code_points_of(x), to = code_points_of(y);
    for (std::size_t i = 0; i < from.size(); ++i)
        out.set(static_cast<std::int64_t>(from[i]), V(Int(static_cast<std::int64_t>(to[i]))));
    return out;
}
// false at a str key that is not one character
template <class V>
bool maketrans_keys(dict<Int, V>& out, const dict<str, V>& d)
{
    for (auto [key, value] : d.items()) {
        const std::int32_t code = single_code_point(key);
        if (code < 0)
            return false;
        out.set(static_cast<std::int64_t>(code), value);
    }
    return true;
}
}  // namespace detail

template <class V>
SNAKEHEAD_INLINE str str_translate(const str& s, const dict<Int, V>& table)
{
    std::string out;
    if (!detail::translate_into(out, s, table)) [[unlikely]]
        fault(FaultKind::ValueError, "character mapping must be in range(0x110000)");
    return str(std::move(out));
}

// str.maketrans(x, y): each code point of x to the one of y at its place
SNAKEHEAD_INLINE dict<Int, Int> str_maketrans(const str& x, const str& y)
{
    if (x.size() != y.size()) [[unlikely]]
        fault(FaultKind::ValueError, "the first two maketrans arguments must have equal length");
    return detail::maketrans_points<Int>(x, y);
}

// str.maketrans(x, y, z): and each code point of z to None
SNAKEHEAD_INLINE dict<Int, std::variant<Int, std::monostate>> str_maketrans(const str& x, const str& y, const str& z)
{
    if (x.size() != y.size()) [[unlikely]]
        fault(FaultKind::ValueError, "the first two maketrans arguments must have equal length");
    auto out = detail::maketrans_points<std::variant<Int, std::monostate>>(x, y);
    for (const char32_t c : detail::code_points_of(z))
        out.set(static_cast<std::int64_t>(c), std::monostate{});
    return out;
}

// str.maketrans(d): d's keys as code points (a str key must be one character: ValueError)
template <class V>
SNAKEHEAD_INLINE dict<Int, V> str_maketrans(const dict<str, V>& d)
{
    dict<Int, V> out;
    if (!detail::maketrans_keys(out, d)) [[unlikely]]
        fault(FaultKind::ValueError, "string keys in translatetable must be of length 1");
    return out;
}
template <class V>
dict<Int, V> str_maketrans(const dict<Int, V>& d)
{
    dict<Int, V> out;
    for (auto [key, value] : d.items())
        out.set(key, value);
    return out;
}

// == as Python's on what a dataclass's field or a list's element holds: the same object, or an
// object's __eq__ (eq_: a dataclass's, or its own), and otherwise identity; lists, dicts and
// pairs element by element; anything else by its ==.
template <class T>
bool py_eq(const T& a, const T& b);
template <class T>
bool py_eq(T* a, T* b);
template <class T>
bool py_eq(const list<T>& a, const list<T>& b);
template <class T>
bool py_eq(const tuple_of<T>& a, const tuple_of<T>& b);
template <class K, class V>
bool py_eq(const dict<K, V>& a, const dict<K, V>& b);
template <class A, class B>
bool py_eq(const std::pair<A, B>& a, const std::pair<A, B>& b);

template <class K, class V>
bool dict_items<K, V>::contains(const std::pair<K, V>& kv) const
{
    check_lookup(kv.first);
    const std::int64_t at = o_->table.find(kv.first);
    return at >= 0 && py_eq(o_->table.entries[static_cast<std::size_t>(at)].value, kv.second);
}
template <class... Ts>
bool py_eq(const std::tuple<Ts...>& a, const std::tuple<Ts...>& b);
template <class T>
bool py_eq(const set<T>& a, const set<T>& b);
template <class... Ts>
bool py_eq(const std::variant<Ts...>& a, const std::variant<Ts...>& b);

namespace detail {
// A host class that declares snakehead_operators (docs/hosts.md): its eq() is its __eq__ and its
// hash() its __hash__. Both run inside a list's or a dict's search, where nothing tests for an
// exception: one that raises, or allocates, is the fatal error of a host that broke its contract.
//
// A script class deriving from one names it (snk_host_): the methods asked are that class's own, not
// one of the script's that happens to be called eq or hash.
template <class T>
struct host_of {
    using type = T;
};
template <class T>
    requires requires { typename T::snk_host_; }
struct host_of<T> {
    using type = typename T::snk_host_;
};
template <class T>
using host_of_t = typename host_of<T>::type;
template <class T>
concept host_operators = requires { requires host_of_t<T>::snakehead_operators; };
template <class T>
concept host_has_eq = host_operators<T> && requires(host_of_t<T>* o) { o->eq(o); };
template <class T>
concept host_has_hash = host_operators<T> && requires(host_of_t<T>* o) { o->hash(); };
template <class T>
SNAKEHEAD_INLINE bool host_eq(T* a, T* b)
{
    using H = host_of_t<T>;
    return host_call(host_noraise([](H* x, H* y) { return x->eq(y); }), a, b);
}
}  // namespace detail

template <class T>
    requires detail::host_has_hash<T>
std::uint64_t hash_key(T* o)
{
    if (o == nullptr)
        return hash_key(std::monostate{});
    return hash_key(Int(host_call(host_noraise([](detail::host_of_t<T>* x) { return x->hash(); }), o)));
}
template <class T>
    requires detail::host_has_hash<T>
bool key_equal(T* a, T* b)
{
    return py_eq(a, b);
}

template <class T>
bool py_eq(T* a, T* b)
{
    if (a == b)
        return true;
    if (a == nullptr || b == nullptr) {
        // None and an object, on either side: CPython calls the object's __eq__ with None
        // (None's own answers NotImplemented). One whose other is Any is given it; one that
        // takes an object of its class only (other: object, narrowed) is not called, and the
        // answer is False (SPEC.md 8.1)
        T* x = a != nullptr ? a : b;
        if constexpr (!requires { x->eq_(x); } && requires { x->eq_(box(x)); })
            return x->eq_(box(static_cast<T*>(nullptr)));
        else
            return false;
    }
    const auto eq = [](T* x, T* y) {
        if constexpr (requires { x->eq_(y); })
            return x->eq_(y);
        else if constexpr (detail::host_has_eq<T>)
            return detail::host_eq(x, y);
        else if constexpr (requires { x->eq_(box(y)); })
            return x->eq_(box(y));   // __eq__(self, other: Any): y boxed (any.hpp's box, found by ADL)
        else
            return false;
    };
    // b's method first where its class is a proper subclass of a's, in a class with subclasses
    // and an __eq__ of its own (the compiler marks it: Decls.reflects_marker). The
    // containers pass the stored element as a, as CPython compares.
    if constexpr (requires { T::snk_reflects_eq_; })
        if (reflected_first(a, b))
            return eq(b, a);
    return eq(a, b);
}

// the same of two operands held differently (a local's pointer and a field's member<T>), or of a
// class and one it derives from: both as pointers to the base
template <class A, class B>
    requires (!std::is_same_v<A, B>)
             && (std::is_convertible_v<decltype(detail::raw_object(std::declval<const A&>())), decltype(detail::raw_object(std::declval<const B&>()))>
                 || std::is_convertible_v<decltype(detail::raw_object(std::declval<const B&>())), decltype(detail::raw_object(std::declval<const A&>()))>)
bool py_eq(const A& a, const B& b)
{
    using X = decltype(detail::raw_object(a));
    using Y = decltype(detail::raw_object(b));
    if constexpr (std::is_convertible_v<X, Y>)
        return py_eq(static_cast<Y>(detail::raw_object(a)), detail::raw_object(b));
    else
        return py_eq(detail::raw_object(a), static_cast<X>(detail::raw_object(b)));
}

template <class T>
bool py_eq(const member<T>& a, const member<T>& b)
{
    return py_eq(static_cast<T*>(a), static_cast<T*>(b));
}

template <class T>
bool py_eq(const list<T>& a, const list<T>& b)
{
    if (a.size() != b.size())
        return false;
    // (an element's __eq__ may shorten or lengthen either: the lengths read again, as CPython)
    for (std::int64_t i = 0; i < a.size().value() && i < b.size().value(); i++)
        if (!py_eq(a.unchecked(i), b.unchecked(i)))
            return false;
    return a.size() == b.size();
}

// a tuple[T, ...] as the list it is (the generic overload would take it as itself, exactly)
template <class T>
bool py_eq(const tuple_of<T>& a, const tuple_of<T>& b)
{
    return py_eq(static_cast<const list<T>&>(a), static_cast<const list<T>&>(b));
}

// < <= > >= of two lists (two tuple[T, ...]s: a tuple_of is a list) as CPython's list_richcompare
// orders them: the first position whose items are not equal decides, by the operator on those
// items; when one list is a prefix of the other, the lengths do. (CPython's identity test before
// == is not made: a float nan item compares by value, SPEC.md 4.3 row 8a.)
namespace detail {
enum class ListOrder { Lt, Le, Gt, Ge };
template <class T>
bool list_order(const list<T>& a, const list<T>& b, ListOrder op)
{
    const std::int64_t n = a.size().value(), m = b.size().value();
    std::int64_t i = 0;
    while (i < n && i < m && py_eq(a.unchecked(i), b.unchecked(i)))
        ++i;
    if (i >= n || i >= m) {
        switch (op) {
        case ListOrder::Lt: return n < m;
        case ListOrder::Le: return n <= m;
        case ListOrder::Gt: return n > m;
        case ListOrder::Ge: return n >= m;
        }
    }
    const T& x = a.unchecked(i);
    const T& y = b.unchecked(i);
    switch (op) {
    case ListOrder::Lt: return x < y;
    case ListOrder::Le: return x <= y;
    case ListOrder::Gt: return x > y;
    case ListOrder::Ge: return x >= y;
    }
    return false;
}
}  // namespace detail

template <class T>
bool operator<(const list<T>& a, const list<T>& b)
{
    return detail::list_order(a, b, detail::ListOrder::Lt);
}
template <class T>
bool operator<=(const list<T>& a, const list<T>& b)
{
    return detail::list_order(a, b, detail::ListOrder::Le);
}
template <class T>
bool operator>(const list<T>& a, const list<T>& b)
{
    return detail::list_order(a, b, detail::ListOrder::Gt);
}
template <class T>
bool operator>=(const list<T>& a, const list<T>& b)
{
    return detail::list_order(a, b, detail::ListOrder::Ge);
}

template <class K, class V>
bool py_eq(const dict<K, V>& a, const dict<K, V>& b)
{
    if (a.size() != b.size())
        return false;
    // by position, and by the hashes a keeps, as CPython's dict_equal: an __eq__ may change either
    const auto& of_a = a.object()->table;
    for (std::size_t i = 0; i < of_a.entries.size(); ++i) {
        if (!of_a.entries[i].live)
            continue;
        const K key = of_a.entries[i].key;
        const V value = of_a.entries[i].value;
        std::int64_t at;
        if constexpr (detail::plain_key<K>)
            at = b.object()->table.find(key);
        else
            at = b.object()->table.find(key, of_a.entries[i].hash);
        if (at < 0 || !py_eq(value, V(b.object()->table.entries[static_cast<std::size_t>(at)].value)))
            return false;
    }
    return true;
}

template <class A, class B>
bool py_eq(const std::pair<A, B>& a, const std::pair<A, B>& b)
{
    return py_eq(a.first, b.first) && py_eq(a.second, b.second);
}

template <class... Ts>
bool py_eq(const std::tuple<Ts...>& a, const std::tuple<Ts...>& b)
{
    return [&]<std::size_t... I>(std::index_sequence<I...>) {
        return (py_eq(std::get<I>(a), std::get<I>(b)) && ...);
    }(std::index_sequence_for<Ts...>{});
}

// x in (a, b) of a tuple whose items are of one type, compared by == as CPython's tuple
// containment is. The item type is not deduced from x, so that an int literal or a C string
// converts to the tuple's item type, as a list's contains() takes it.
template <class A>
bool py_contains(const std::pair<A, A>& t, std::type_identity_t<A> x)
{
    return py_eq(t.first, x) || py_eq(t.second, x);
}

template <class A, class... Ts>
bool py_contains(const std::tuple<A, Ts...>& t, std::type_identity_t<A> x)
{
    return std::apply([&](const auto&... e) { return (false || ... || py_eq(e, x)); }, t);
}

// sets: the same size, and each element of one in the other (by its hash and equality)
template <class T>
bool py_eq(const set<T>& a, const set<T>& b)
{
    if (a.size() != b.size())
        return false;
    return a.within(b);
}

// a union (a dataclass's field): the same member, holding equal values (the checker takes only
// unions no value of one member of which equals a value of another)
template <class... Ts>
bool py_eq(const std::variant<Ts...>& a, const std::variant<Ts...>& b)
{
    return a.index() == b.index() && std::visit([&](const auto& x) -> bool {
        using X = std::decay_t<decltype(x)>;
        if constexpr (std::is_same_v<X, std::monostate>)
            return true;
        else
            return py_eq(x, *std::get_if<X>(&b));
    }, a);
}

template <class T>
bool py_eq(const T& a, const T& b)
{
    if constexpr (requires { a.eq_(b); })
        return a.eq_(b);   // a frozen value dataclass
    else
        return a == b;
}

// `x in xs`, xs.index(x), xs.count(x) and xs.remove(x) where the elements compare by their
// __eq__ (dataclasses); x as the elements' type (a literal None: nullptr)
template <class T>
bool py_contains(const list<T>& xs, const std::type_identity_t<T>& x)
{
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x))
            return true;
    return false;
}

template <class T>
SNAKEHEAD_INLINE Int py_index(const list<T>& xs, const std::type_identity_t<T>& x)
{
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x))
            return i;
    fault(FaultKind::ValueError, "list.index(x): x not in list");
}

template <class T>
Int py_count(const list<T>& xs, const std::type_identity_t<T>& x)
{
    std::int64_t n = 0;
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x))
            ++n;
    return n;
}

template <class T>
SNAKEHEAD_INLINE void py_remove(const list<T>& xs, const std::type_identity_t<T>& x)
{
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x)) {
            xs.erase(i);
            return;
        }
    fault(FaultKind::ValueError, "list.remove(x): x not in list");
}

// A u64 where a container of ints compares it (`m in xs`, d[m], d.get(m, v), xs.count(m),
// s.discard(m)): one that fits is looked up as an int; one above 2**63 - 1 equals no int of
// today's 64-bit int, so the result is that of a missing key or element, as CPython gives.
namespace detail {
inline constexpr std::uint64_t int_max_u64 = 0x7fffffffffffffffULL;
[[noreturn]] SNAKEHEAD_INLINE void fault_key_u64(std::uint64_t m)
{
    if (m <= int_max_u64)
        fault_key(Int(static_cast<std::int64_t>(m)));
    fault_built(FaultKind::KeyError, [&] { return std::to_string(m); });
}
}  // namespace detail

template <class C>
SNAKEHEAD_INLINE bool contains_u64(const C& c, std::uint64_t m)
{
    return m <= detail::int_max_u64 && c.contains(static_cast<std::int64_t>(m));
}
template <class T>
SNAKEHEAD_INLINE Int count_u64(const list<T>& xs, std::uint64_t m)
{
    return m <= detail::int_max_u64 ? xs.count(static_cast<std::int64_t>(m)) : Int(0);
}
template <class T>
SNAKEHEAD_INLINE Int index_u64(const list<T>& xs, std::uint64_t m)
{
    if (m > detail::int_max_u64) [[unlikely]]
        fault(FaultKind::ValueError, "list.index(x): x not in list");
    return xs.index(static_cast<std::int64_t>(m));
}
template <class T>
SNAKEHEAD_INLINE void remove_u64(const list<T>& xs, std::uint64_t m)
{
    if (m > detail::int_max_u64) [[unlikely]]
        fault(FaultKind::ValueError, "list.remove(x): x not in list");
    xs.remove(static_cast<std::int64_t>(m));
}
template <class T>
SNAKEHEAD_INLINE void remove_u64(const set<T>& s, std::uint64_t m)
{
    if (m > detail::int_max_u64) [[unlikely]]
        detail::fault_key_u64(m);
    s.remove(static_cast<std::int64_t>(m));
}
template <class T>
SNAKEHEAD_INLINE void discard_u64(const set<T>& s, std::uint64_t m)
{
    if (m <= detail::int_max_u64)
        s.discard(static_cast<std::int64_t>(m));
}
template <class K, class V>
SNAKEHEAD_INLINE V getitem_u64(const dict<K, V>& d, std::uint64_t m)
{
    if (m > detail::int_max_u64) [[unlikely]]
        detail::fault_key_u64(m);
    return d[static_cast<std::int64_t>(m)];
}
// d[m] = v of a key read as a u64 that d[m] found (an augmented assignment's store)
template <class K, class V>
SNAKEHEAD_INLINE void setitem_u64(const dict<K, V>& d, std::uint64_t m, std::type_identity_t<V> value)
{
    if (m > detail::int_max_u64) [[unlikely]]
        detail::fault_key_u64(m);
    d.set(static_cast<std::int64_t>(m), std::move(value));
}
template <class K, class V>
SNAKEHEAD_INLINE void delitem_u64(const dict<K, V>& d, std::uint64_t m)
{
    if (m > detail::int_max_u64) [[unlikely]]
        detail::fault_key_u64(m);
    d.erase(static_cast<std::int64_t>(m));
}
template <class K, class V>
SNAKEHEAD_INLINE V get_u64(const dict<K, V>& d, std::uint64_t m, std::type_identity_t<V> otherwise)
{
    return m <= detail::int_max_u64 ? d.get(static_cast<std::int64_t>(m), std::move(otherwise)) : otherwise;
}
template <class K, class V>
SNAKEHEAD_INLINE V pop_u64(const dict<K, V>& d, std::uint64_t m)
{
    if (m > detail::int_max_u64) [[unlikely]]
        detail::fault_key_u64(m);
    return d.pop(static_cast<std::int64_t>(m));
}
template <class K, class V>
SNAKEHEAD_INLINE V pop_u64(const dict<K, V>& d, std::uint64_t m, std::type_identity_t<V> otherwise)
{
    return m <= detail::int_max_u64 ? d.pop(static_cast<std::int64_t>(m), std::move(otherwise)) : otherwise;
}

}  // namespace snakehead

#include "any.hpp"   // (key_args)
