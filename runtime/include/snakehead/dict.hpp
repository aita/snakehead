// SPDX-License-Identifier: MIT
// snakehead::dict<K, V> and snakehead::set<T>: handles to tables on the script heap, as
// list<T> is to a list. Keys and elements are Int, double, str, bool, an Enum, or a tuple of
// them (a nan faults: check_key).
//
// A dict keeps insertion order, as CPython's does, and iterating over one that
// gains or loses a key faults as CPython raises RuntimeError. A set is never
// iterated in hash order (the specification, section 3.1): sorted(s) is how a
// program walks one, so no program depends on a hash function's order.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <initializer_list>
#include <new>
#include <optional>
#include <string>
#include <utility>
#include <vector>
#endif

#include "core.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// A KeyError's args for key: the tuple (key,) as its heap object, or null where Any cannot box the
// key (then the args are the message). Defined at the end of any.hpp, which this header includes
// at its end, so that every translation unit that faults on a key has it.
template <class K>
Object* key_args(const K& key);

namespace detail {

struct NoValue {
    inline void trace_fields(Tracer&) const {}
};

// The table under dict and set, laid out as CPython's dict: the entries in
// insertion order, and an open-addressed index of their positions. A removed
// entry stays where it is, marked dead (and as a tombstone in the index), until
// an insertion rebuilds the table. An iteration watches `used`, as CPython's does.
//
// In a program with threads (T7, SPEC.md 5.3) an operation on a table runs under its holder's lock
// (locked()), which no user code may run under. Where a key's __hash__ and __eq__ are the program's,
// the entries keep their hashes, and the key found is compared with the lock let go; `version`,
// which every change raises, then tells whether the table is still the one it was found in.
template <class K>
inline constexpr bool plain_key = std::is_arithmetic_v<K> || std::is_enum_v<K> || std::is_same_v<K, Int> || std::is_same_v<K, str>
                                  || std::is_same_v<K, std::monostate>;
template <class A, class B>
inline constexpr bool plain_key<std::pair<A, B>> = plain_key<A> && plain_key<B>;
template <class... Ts>
inline constexpr bool plain_key<std::tuple<Ts...>> = (plain_key<Ts> && ...);
template <class... Ts>
inline constexpr bool plain_key<std::variant<Ts...>> = (plain_key<Ts> && ...);

struct KeptHash {
    std::uint64_t hash;
};
struct NoHash {};
struct TableVersion {
    std::uint64_t version = 0;
};
struct NoVersion {};

template <class K, class V>
struct Table : std::conditional_t<atomic_operations && !plain_key<K>, TableVersion, NoVersion> {
    static constexpr bool keeps_hash = atomic_operations && !plain_key<K>;
    struct Entry : std::conditional_t<keeps_hash, KeptHash, NoHash> {
        K key;
        V value;
        bool live;
        Entry(const K& k, V v, bool l) : key(k), value(std::move(v)), live(l) {}
    };
    HeapVec<Entry> entries;
    HeapVec<std::int64_t> index;   // -1 empty, else a position in entries
    std::int64_t used = 0;             // live entries
    std::int64_t filled = 0;           // positions placed in the index: entries, and those pop_last dropped

    // The position of key's entry, or -1.
    std::int64_t find(const K& key) const
    {
        if (index.empty()) {
            (void)hash_key(key);   // CPython hashes the key first: a __hash__ runs (and may raise) (item 5)
            return -1;
        }
        const std::size_t mask = index.size() - 1;
        for (auto slot = static_cast<std::size_t>(hash_key(key)) & mask;; slot = (slot + 1) & mask) {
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

    // f(at) under the lock of the table's holder (an address inside the object), with at the
    // position of key's entry or -1, and the key's hash (0 for a key whose hash is not kept). f
    // reads or changes the table and raises nothing. (A program with threads.)
    template <class Lock, class F>
    SNAKEHEAD_INLINE void locked(const K& key, F&& f)
    {
        if constexpr (!keeps_hash) {
            const Lock hold(this);
            f(find(key), std::uint64_t{0});
        } else {
            locked_by_user_keys<Lock>(key, f);
        }
    }

    // Insert or replace (a replaced key keeps its position); the entry's position.
    std::int64_t insert(const K& key, V value)
    {
        (void)stored(this, key);   // the write barrier (and T7's store entry: the table is its dict's member)
        (void)stored(this, value);
        if constexpr (keeps_hash) {   // (the table of a new object, or one no other thread changes)
            const std::uint64_t h = hash_key(key);
            return put(find(key), h, key, std::move(value));
        } else {
            return put(find(key), 0, key, std::move(value));
        }
    }
    // The same, where find() gave `at` (what is stored is published and shaded already).
    std::int64_t put(std::int64_t at, [[maybe_unused]] std::uint64_t hash, const K& key, V value)
    {
        if (at >= 0) {
            V& slot = entries[static_cast<std::size_t>(at)].value;
            dropping(slot);
            slot = std::move(value);
            changed();
            return at;
        }
        if (static_cast<std::size_t>(filled + 1) * 3 > index.size() * 2)
            rebuild(used + 1);
        Entry e(key, std::move(value), true);
        if constexpr (keeps_hash)
            e.hash = hash;
        entries.push_back(e);
        const auto position = static_cast<std::int64_t>(entries.size() - 1);
        place(position);
        used += 1;
        changed();
        return position;
    }

    void remove_at(std::int64_t at)
    {
        Entry& e = entries[static_cast<std::size_t>(at)];
        dropping(e.key);
        dropping(e.value);
        e.live = false;
        used -= 1;
        changed();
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
        dropping(e.key);
        dropping(e.value);
        entries.pop_back();
        used -= 1;
        changed();
        return e;
    }

    void clear()
    {
        entries.clear();
        index.clear();
        used = 0;
        filled = 0;
        changed();
    }

    // The entries of another table, as they are (no key is hashed or compared): this one is new.
    void copy_from(const Table& from)
    {
        entries.assign(from.entries.begin(), from.entries.end());
        index.assign(from.index.begin(), from.index.end());
        used = from.used;
        filled = from.filled;
    }

#if defined(SNAKEHEAD_THREADS)
    // The trace in pieces, as a list's (ListObject::trace_from): in a program with threads the
    // trace of a shared one holds its lock, which the other threads wait for.
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const
    {
        if (from == 0) {
            entries.trace_buffer(t);
            index.trace_buffer(t);
        }
        std::size_t i = from;
        for (std::uint64_t n = 0; i < entries.size() && n < max_marks; ++i, ++n) {
            const Entry& e = entries[i];
            if (e.live) {
                trace(t, e.key);
                if constexpr (!std::is_empty_v<V>)
                    trace(t, e.value);
            }
        }
        return i < entries.size() ? i : snakehead::gc::trace_done;
    }
#endif

private:
    SNAKEHEAD_INLINE void changed()
    {
        if constexpr (keeps_hash)
            this->version += 1;
    }

    // locked() where comparing two keys runs the program's __eq__.
    template <class Lock, class F>
    void locked_by_user_keys(const K& key, F& f)
    {
        const std::uint64_t h = hash_key(key);
        for (;;) {   // (again from the start when the table changed while a key was compared)
            std::uint64_t seen = 0;
            std::size_t slot = 0;
            std::int64_t at = -1;
            bool again = false;   // slot, seen: where the key compared last was found
            for (;;) {
                std::optional<K> candidate;
                {
                    const Lock hold(this);
                    if (again && this->version != seen)
                        break;
                    if (index.empty()) {
                        f(std::int64_t{-1}, h);
                        return;
                    }
                    const std::size_t mask = index.size() - 1;
                    slot = again ? (slot + 1) & mask : static_cast<std::size_t>(h) & mask;
                    seen = this->version;
                    for (;; slot = (slot + 1) & mask) {
                        at = index[slot];
                        if (at < 0) {
                            f(std::int64_t{-1}, h);
                            return;
                        }
                        if (static_cast<std::size_t>(at) >= entries.size()) [[unlikely]]
                            continue;   // an entry pop_last dropped
                        const Entry& e = entries[static_cast<std::size_t>(at)];
                        if (e.live && e.hash == h) {
                            candidate = e.key;
                            break;
                        }
                    }
                }
                bool same;
                {
                    const shadow::Kept<K> kept(*candidate);   // (another thread may drop it meanwhile)
                    same = key_equal(*candidate, key);
                }
                again = true;
                if (!same)
                    continue;
                const Lock hold(this);
                if (this->version != seen)
                    break;
                f(at, h);
                return;
            }
        }
    }

    std::uint64_t hash_of(const Entry& e) const
    {
        if constexpr (keeps_hash)
            return e.hash;
        else
            return hash_key(e.key);
    }

    void place(std::int64_t position)
    {
        const std::size_t mask = index.size() - 1;
        auto slot = static_cast<std::size_t>(hash_of(entries[static_cast<std::size_t>(position)])) & mask;
        while (index[slot] >= 0)
            slot = (slot + 1) & mask;
        index[slot] = position;
        filled += 1;
    }

    // Drop the dead entries and size the index for `need` keys at most a third full.
    void rebuild(std::int64_t need)
    {
        shifting(this);
        entries.erase_if([](const Entry& e) { return !e.live; });
        std::size_t size = 8;
        while (size < static_cast<std::size_t>(need) * 3)
            size *= 2;
        index.assign(size, -1);
        filled = 0;
        for (std::size_t i = 0; i < entries.size(); ++i)
            place(static_cast<std::int64_t>(i));
    }
};

// KeyError with the key's repr, as CPython reports it.
template <class K>
[[noreturn]] SNAKEHEAD_INLINE void fault_key(const K& key)
{
    {   // the report's message, destroyed before the fault's longjmp (5.2 I1)
        const auto message = repr_text(key);
        fault_stage(message.data(), message.size());
    }
    // the KeyError's args: (key,), the key itself (any.hpp; a key Any cannot box gives the text)
    fault_staged_args(FaultKind::KeyError, key_args(key));
}

}  // namespace detail

template <class K, class V>
struct DictObject : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::Table<K, V> table;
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
#if defined(SNAKEHEAD_THREADS)
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const { return table.trace_from(t, from, max_marks); }
#endif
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
        for (const auto& [key, value] : items) {
            check_key(key);
            o_->table.insert(key, value);
        }
    }

    Int size() const
    {
        const Locked hold(o_);
        return o_->table.used;
    }

    // This dict, or, when another thread may change it, a copy as it is now (list::stable).
    dict stable() const
    {
        if constexpr (atomic_operations)
            if (detail::shared_now(o_)) [[unlikely]]
                return copy();
        return *this;
    }

    // d[key]: a KeyError fault when absent. A value, not a reference into the table, which an
    // insertion (another thread's too, SPEC.md 5.3 T7) may move.
    SNAKEHEAD_INLINE V operator[](const K& key) const
    {
        check_key(key);
        if constexpr (atomic_operations) {
            const std::optional<V> v = read(key);
            if (!v) [[unlikely]]
                detail::fault_key(key);
            return *v;
        }
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]]
            detail::fault_key(key);
        return o_->table.entries[static_cast<std::size_t>(at)].value;
    }

    // d[key] = value
    SNAKEHEAD_INLINE void set(const K& key, V value) const
    {
        check_key(key);
        if constexpr (atomic_operations)
            write(key, std::move(value));
        else
            o_->table.insert(key, std::move(value));
    }

    // d[key] op= x in one lookup, for an operator (aug_add and the others below) that combines
    // the value with x without user code and without an error: an int's, a float's, a str's.
    // What runs here is what may run under the dict's lock (SPEC.md 5.3 T7); any other
    // augmented assignment reads d[key] and stores back with set(), as CPython does.
    template <class Op, class X>
    SNAKEHEAD_INLINE void update(const K& key, Op op, const X& x) const
    {
        check_key(key);
        if constexpr (atomic_operations) {
            bool found = false;
            o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t) {
                if (at < 0)
                    return;
                V& slot = o_->table.entries[static_cast<std::size_t>(at)].value;
                detail::dropping(slot);
                slot = stored(o_, op(static_cast<const V&>(slot), x));
                found = true;
            });
            if (!found) [[unlikely]]
                detail::fault_key(key);
            return;
        }
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]]
            detail::fault_key(key);
        V& slot = o_->table.entries[static_cast<std::size_t>(at)].value;
        slot = stored(o_, op(static_cast<const V&>(slot), x));
    }
    SNAKEHEAD_INLINE bool contains(const K& key) const
    {
        check_key(key);
        if constexpr (atomic_operations)
            return has(key);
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
        check_key(key);
        if constexpr (atomic_operations)
            return read(key).value_or(std::move(otherwise));
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? otherwise : o_->table.entries[static_cast<std::size_t>(at)].value;
    }

    // d.get(key): None when the key is absent. An object's None is the null pointer (V
    // itself); a value's is a std::variant with std::monostate (as a `T | None` union is).
    SNAKEHEAD_INLINE auto get_or_none(const K& key) const
        -> std::conditional_t<std::is_pointer_v<V>, V, std::variant<V, std::monostate>>
    {
        check_key(key);
        if constexpr (atomic_operations) {
            const std::optional<V> v = read(key);
            if constexpr (std::is_pointer_v<V>)
                return v ? *v : V{};
            else {
                if (!v)
                    return std::monostate{};
                return *v;
            }
        }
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
        if constexpr (atomic_operations) {
            const Locked hold(o_);
            out.o_->table.copy_from(o_->table);
            return out;
        }
        for (auto [key, value] : items())
            out.set(key, value);
        return out;
    }

    // d.update(other): other's entries copied in, in its order; a key already here keeps its
    // position and takes other's value
    SNAKEHEAD_INLINE void update(const dict& other) const
    {
        if constexpr (atomic_operations) {
            if (other.o_ == o_)
                return;
            if constexpr (detail::plain_key<K>) {   // one operation on the two
                const LockedPairWrite hold(o_, other.o_);
                for (const auto& e : other.o_->table.entries)
                    if (e.live)
                        o_->table.insert(e.key, e.value);
                return;
            }
            const dict from = other.stable();
            const shadow::Kept<dict> kept(from);
            for (const auto& e : from.o_->table.entries)
                if (e.live)
                    write(e.key, e.value);
            return;
        }
        for (auto [key, value] : other.items())
            set(key, std::move(value));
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
        check_key(key);
        if constexpr (atomic_operations) {
            const std::optional<V> v = take_out(key);
            if (!v) [[unlikely]]
                detail::fault_key(key);
            return *v;
        }
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]]
            detail::fault_key(key);
        return take(at);
    }
    SNAKEHEAD_INLINE V pop(const K& key, V otherwise) const
    {
        check_key(key);
        if constexpr (atomic_operations)
            return take_out(key).value_or(std::move(otherwise));
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? otherwise : take(at);
    }

    // del d[key]: a KeyError fault when absent
    SNAKEHEAD_INLINE void erase(const K& key) const
    {
        check_key(key);
        if constexpr (atomic_operations) {
            if (!take_out(key)) [[unlikely]]
                detail::fault_key(key);
            return;
        }
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]]
            detail::fault_key(key);
        o_->table.remove_at(at);
    }

    void clear() const
    {
        const LockedWrite hold(o_);
        o_->table.clear();
    }

    // d.popitem(): the last item, removed; O(1) amortised.
    SNAKEHEAD_INLINE std::pair<K, V> popitem() const
    {
        {
            const Locked hold(o_);
            if (o_->table.used != 0) [[likely]] {
                const auto e = o_->table.pop_last();
                return {e.key, e.value};
            }
        }
        detail::fault_key(str("popitem(): dictionary is empty"));
    }

    SNAKEHEAD_INLINE V setdefault(const K& key, V otherwise) const
    {
        check_key(key);
        if constexpr (atomic_operations) {
            (void)stored(o_, key);
            (void)stored(o_, otherwise);
            o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t h) {
                if (at >= 0)
                    otherwise = o_->table.entries[static_cast<std::size_t>(at)].value;
                else
                    o_->table.put(at, h, key, otherwise);
            });
            return otherwise;
        }
        const std::int64_t at = o_->table.find(key);
        if (at >= 0)
            return o_->table.entries[static_cast<std::size_t>(at)].value;
        o_->table.insert(key, otherwise);
        return otherwise;
    }

    // Iteration in insertion order, checked as CPython's dictiter checks: a size other than at
    // the start faults when the iteration next steps ("changed size"); a key deleted and another
    // added keep the size and the iteration goes on, and only an entry found after as many
    // entries as the dict had at the start is "keys changed".
    template <class Project>
    class iterator {
    public:
        iterator() = default;  // a generator's field, set before it is used
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        iterator(DictObject<K, V>* o) : o_(o)
        {
            const Locked hold(o);
            used_ = left_ = o->table.used;
        }
        // The test and the read are one operation (T7): what the test found is what *it gives.
        SNAKEHEAD_INLINE bool operator!=(const iterator&)
        {
            switch (step()) {
            case Step::found: return true;
            case Step::ended: return false;
            case Step::size_changed: fault(FaultKind::RuntimeError, "dictionary changed size during iteration");
            case Step::keys_changed: fault(FaultKind::RuntimeError, "dictionary keys changed during iteration");
            }
            return false;
        }
        using value_type = std::decay_t<decltype(Project{}(std::declval<typename detail::Table<K, V>::Entry&>()))>;
        value_type operator*() const { return *std::launder(reinterpret_cast<const value_type*>(at_)); }
        iterator& operator++()
        {
            ++i_;
            --left_;
            return *this;
        }

        void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        enum class Step : std::uint8_t { found, ended, size_changed, keys_changed };
        Step step()
        {
            const Locked hold(o_);
            auto& table = o_->table;
            if (table.used != used_) [[unlikely]]
                return left_ < 0 ? Step::ended : Step::size_changed;
            while (i_ < table.entries.size() && !table.entries[i_].live)
                ++i_;
            if (i_ >= table.entries.size())
                return Step::ended;
            if (left_ == 0) [[unlikely]] {
                left_ = -1;
                i_ = static_cast<std::size_t>(-1);
                return Step::keys_changed;
            }
            ::new (static_cast<void*>(at_)) value_type(Project{}(table.entries[i_]));
            return Step::found;
        }
        alignas(value_type) unsigned char at_[sizeof(value_type)] = {};
#else
        iterator(DictObject<K, V>* o) : o_(o), used_(o->table.used), left_(o->table.used) {}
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
#endif
        DictObject<K, V>* o_ = nullptr;
        std::size_t i_ = 0;
        std::int64_t used_ = 0;
        std::int64_t left_ = 0;   // entries still to come, as CPython's di->len; -1: ended
    };

    using Entry = typename detail::Table<K, V>::Entry;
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
    // The operations of a program with threads, each under the dict's lock (detail::Table::locked).
    std::optional<V> read(const K& key) const
    {
        std::optional<V> v;
        o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t) {
            if (at >= 0)
                v = o_->table.entries[static_cast<std::size_t>(at)].value;
        });
        return v;
    }
    bool has(const K& key) const
    {
        bool found = false;
        o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t) { found = at >= 0; });
        return found;
    }
    void write(const K& key, V value) const
    {
        (void)stored(o_, key);
        (void)stored(o_, value);
        o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t h) {
            // (published again: comparing keys may have run code that shared the dict)
            if constexpr (!detail::plain_key<K>) {
                (void)stored(o_, key);
                (void)stored(o_, value);
            }
            o_->table.put(at, h, key, std::move(value));
        });
    }
    std::optional<V> take_out(const K& key) const
    {
        std::optional<V> v;
        o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t) {
            if (at < 0)
                return;
            v = o_->table.entries[static_cast<std::size_t>(at)].value;
            o_->table.remove_at(at);
        });
        return v;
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
std::string to_text(const dict<K, V>& given)
{
    const dict<K, V> d = given.stable();
    const shadow::Kept<dict<K, V>> kept(d);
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
    Int size() const { return mapping().size(); }
    SNAKEHEAD_INLINE bool contains(const K& key) const { return mapping().contains(key); }
    dict<K, V> mapping() const { return dict<K, V>::of_object(o_); }
    ::snakehead::list<K> list() const
    {
        ::snakehead::list<K> out;
        const Locked hold(o_);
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
    Int size() const { return dict<K, V>::of_object(o_).size(); }
    std::uint64_t serial() const { return serial_; }
    ::snakehead::list<V> list() const
    {
        ::snakehead::list<V> out;
        const Locked hold(o_);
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
    Int size() const { return dict<K, V>::of_object(o_).size(); }
    // (k, v) in d.items(): the key's entry, its value equal (CPython compares the value by ==)
    bool contains(const std::pair<K, V>& kv) const;   // after py_eq, below
    ::snakehead::list<std::pair<K, V>> list() const
    {
        ::snakehead::list<std::pair<K, V>> out;
        const Locked hold(o_);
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
    detail::Table<T, detail::NoValue> table;
    void trace_fields(Tracer& t) const
    {
        for (const auto& e : table.entries)
            if (e.live)
                trace(t, e.key);
        table.entries.trace_buffer(t);   // (last: HeapVec::trace_buffer)
        table.index.trace_buffer(t);
    }
#if defined(SNAKEHEAD_THREADS)
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const { return table.trace_from(t, from, max_marks); }
#endif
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

    Int size() const
    {
        const Locked hold(o_);
        return o_->table.used;
    }
    SNAKEHEAD_INLINE bool contains(const T& item) const
    {
        check_key(item);
        if constexpr (atomic_operations) {
            bool found = false;
            o_->table.template locked<Locked>(item, [&](std::int64_t at, std::uint64_t) { found = at >= 0; });
            return found;
        }
        return o_->table.find(item) >= 0;
    }
    SNAKEHEAD_INLINE void add(T item) const
    {
        check_key(item);
        if constexpr (atomic_operations)
            put(item);
        else
            o_->table.insert(item, {});
    }

    // s.remove(item): a KeyError fault when absent
    SNAKEHEAD_INLINE void remove(const T& item) const
    {
        check_key(item);
        if constexpr (atomic_operations) {
            if (!take_out(item)) [[unlikely]]
                detail::fault_key(item);
            return;
        }
        const std::int64_t at = o_->table.find(item);
        if (at < 0) [[unlikely]]
            detail::fault_key(item);
        o_->table.remove_at(at);
    }

    SNAKEHEAD_INLINE void discard(const T& item) const
    {
        check_key(item);
        if constexpr (atomic_operations) {
            (void)take_out(item);
            return;
        }
        const std::int64_t at = o_->table.find(item);
        if (at >= 0)
            o_->table.remove_at(at);
    }

    void clear() const
    {
        const LockedWrite hold(o_);
        o_->table.clear();
    }

    // sorted(s): the one way to walk a set
    list<T> sorted() const
    {
        std::vector<T> items;
        {
            const Locked hold(o_);
            for (const auto& e : o_->table.entries)
                if (e.live)
                    items.push_back(e.key);
        }
        std::sort(items.begin(), items.end(), [](const T& a, const T& b) { return a < b; });
        list<T> out;
        for (const T& item : items)
            out.append(item);
        return out;
    }

    // a | b, a & b, a - b: new sets
    friend set operator|(const set& a, const set& b)
    {
        set out;
        a.each([&](const T& item) { out.add(item); });
        b.each([&](const T& item) { out.add(item); });
        return out;
    }
    friend set operator&(const set& a, const set& b)
    {
        set out;
        a.each([&](const T& item) {
            if (b.contains(item))
                out.add(item);
        });
        return out;
    }
    friend set operator^(const set& a, const set& b)
    {
        set out;
        a.each([&](const T& item) {
            if (!b.contains(item))
                out.add(item);
        });
        b.each([&](const T& item) {
            if (!a.contains(item))
                out.add(item);
        });
        return out;
    }
    friend set operator-(const set& a, const set& b)
    {
        set out;
        a.each([&](const T& item) {
            if (!b.contains(item))
                out.add(item);
        });
        return out;
    }

    // each element in other too (== of two sets, with their sizes)
    bool within(const set& other) const
    {
        const set from = stable();
        const shadow::Kept<set> kept(from);
        for (const auto& e : from.o_->table.entries)
            if (e.live && !other.contains(e.key))
                return false;
        return true;
    }

    // This set, or, when another thread may change it, a copy as it is now (list::stable).
    set stable() const
    {
        if constexpr (atomic_operations)
            if (detail::shared_now(o_)) [[unlikely]] {
                set out;
                const Locked hold(o_);
                out.o_->table.copy_from(o_->table);
                return out;
            }
        return *this;
    }

private:
    template <class F>
    void each(F&& f) const
    {
        const set from = stable();
        const shadow::Kept<set> kept(from);
        for (const auto& e : from.o_->table.entries)
            if (e.live)
                f(e.key);
    }
    // The operations of a program with threads, each under the set's lock (detail::Table::locked).
    void put(const T& item) const
    {
        (void)stored(o_, item);
        o_->table.template locked<Locked>(item, [&](std::int64_t at, std::uint64_t h) {
            if constexpr (!detail::plain_key<T>)
                (void)stored(o_, item);
            o_->table.put(at, h, item, {});
        });
    }
    bool take_out(const T& item) const
    {
        bool found = false;
        o_->table.template locked<Locked>(item, [&](std::int64_t at, std::uint64_t) {
            found = at >= 0;
            if (found)
                o_->table.remove_at(at);
        });
        return found;
    }

public:
    // each element, in no order a program sees (frozenset(s) copies them)
    template <class F>
    void each_(F&& f) const
    {
        each(f);
    }

    // a == b (a dataclass's field): the same elements, which compare by their keys
    friend bool operator==(const set& a, const set& b)
    {
        if (a.size() != b.size())
            return false;
        bool all = true;
        a.each([&](const T& item) {
            if (all && !b.contains(item))
                all = false;
        });
        return all;
    }

    // s |= b, s &= b, s ^= b, s -= b: the set itself changes (an alias sees it); b may be s
    // (CPython's update, intersection_update, symmetric_difference_update, difference_update)
    const set& operator|=(const set& b) const
    {
        if (b.o_ != o_)
            b.each([&](const T& item) { add(item); });
        return *this;
    }
    // CPython builds the intersection, then replaces the contents with it: the set is unchanged
    // where a comparison raises while it is built
    const set& operator&=(const set& b) const
    {
        if (b.o_ == o_)
            return *this;
        set out;
        each([&](const T& item) {
            if (b.contains(item))
                out.add(item);
        });
        clear();
        out.each([&](const T& item) { add(item); });
        return *this;
    }
    const set& operator^=(const set& b) const
    {
        if (b.o_ == o_) {
            clear();
            return *this;
        }
        b.each([&](const T& item) {
            if constexpr (atomic_operations) {
                if (!take_out(item))
                    put(item);
                return;
            }
            const std::int64_t at = o_->table.find(item);
            if (at >= 0)
                o_->table.remove_at(at);
            else
                o_->table.insert(item, {});
        });
        return *this;
    }
    const set& operator-=(const set& b) const
    {
        if (b.o_ == o_) {
            clear();
            return *this;
        }
        b.each([&](const T& item) {
            if constexpr (atomic_operations) {
                (void)take_out(item);
                return;
            }
            const std::int64_t at = o_->table.find(item);
            if (at >= 0)
                o_->table.remove_at(at);
        });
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

/// s.translate(table): each code point the table has replaced by its value (an int: that code
// point, a ValueError fault beyond range(0x110000); a str: that text; None: dropped), as
// CPython translates. The faults are raised by the inline functions, so that they are
// located in the generated code.
namespace detail {
inline bool append_translated(std::string& out, const Int& code)
{
    if (code.value() < 0 || code.value() > 0x10FFFF) [[unlikely]]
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
    check_key(kv.first);
    if constexpr (atomic_operations) {
        std::optional<V> v;
        o_->table.template locked<Locked>(kv.first, [&](std::int64_t at, std::uint64_t) {
            if (at >= 0)
                v = o_->table.entries[static_cast<std::size_t>(at)].value;
        });
        if (!v)
            return false;
        const shadow::Kept<V> kept(*v);
        return py_eq(*v, kv.second);
    }
    const std::int64_t at = o_->table.find(kv.first);
    return at >= 0 && py_eq(o_->table.entries[static_cast<std::size_t>(at)].value, kv.second);
}
template <class... Ts>
bool py_eq(const std::tuple<Ts...>& a, const std::tuple<Ts...>& b);
template <class T>
bool py_eq(const set<T>& a, const set<T>& b);
template <class... Ts>
bool py_eq(const std::variant<Ts...>& a, const std::variant<Ts...>& b);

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

template <class T>
bool py_eq(const member<T>& a, const member<T>& b)
{
    return py_eq(static_cast<T*>(a), static_cast<T*>(b));
}

template <class T>
bool py_eq(const list<T>& given_a, const list<T>& given_b)
{
    const list<T> a = given_a.stable(), b = given_b.stable();
    const shadow::Kept<list<T>> kept_a(a), kept_b(b);
    if (a.size() != b.size())
        return false;
    for (std::int64_t i = 0; i < a.size().value(); i++)
        if (!py_eq(a.unchecked(i), b.unchecked(i)))
            return false;
    return true;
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
bool list_order(const list<T>& given_a, const list<T>& given_b, ListOrder op)
{
    const list<T> a = given_a.stable(), b = given_b.stable();
    const shadow::Kept<list<T>> kept_a(a), kept_b(b);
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
bool py_eq(const dict<K, V>& given_a, const dict<K, V>& given_b)
{
    const dict<K, V> a = given_a.stable(), b = given_b.stable();
    const shadow::Kept<dict<K, V>> kept_a(a), kept_b(b);
    if (a.size() != b.size())
        return false;
    for (auto [key, value] : a.items()) {
        if (!b.contains(key))
            return false;
        if (!py_eq(value, b[key]))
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
bool py_contains(const list<T>& given, const std::type_identity_t<T>& x)
{
    const list<T> xs = given.stable();
    const shadow::Kept<list<T>> kept(xs);
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x))
            return true;
    return false;
}

template <class T>
SNAKEHEAD_INLINE Int py_index(const list<T>& given, const std::type_identity_t<T>& x)
{
    const list<T> xs = given.stable();
    const shadow::Kept<list<T>> kept(xs);
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x))
            return i;
    fault(FaultKind::ValueError, "list.index(x): x not in list");
}

template <class T>
Int py_count(const list<T>& given, const std::type_identity_t<T>& x)
{
    const list<T> xs = given.stable();
    const shadow::Kept<list<T>> kept(xs);
    std::int64_t n = 0;
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (py_eq(xs.unchecked(i), x))
            ++n;
    return n;
}

template <class T>
SNAKEHEAD_INLINE void py_remove(const list<T>& xs, const std::type_identity_t<T>& x)
{
    if constexpr (atomic_operations) {
        const list<T> now = xs.stable();
        const shadow::Kept<list<T>> kept(now);
        for (std::int64_t i = 0; i < now.size().value(); i++)
            if (py_eq(now.unchecked(i), x)) {
                if (xs.erase_same(i, now.unchecked(i)))
                    return;
                break;   // (another thread took it out meanwhile)
            }
        fault(FaultKind::ValueError, "list.remove(x): x not in list");
    }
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
