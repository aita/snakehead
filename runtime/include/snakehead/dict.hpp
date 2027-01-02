// SPDX-License-Identifier: MIT
// snakehead::dict<K, V> and snakehead::set<T>: handles to tables on the script heap, as
// list<T> is to a list. Keys and elements are Int, double, str, bool, an Enum, or a tuple of
// them (a nan by its bits: detail::same_float).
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
#include <new>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
#endif

#include "core.hpp"
#include "set_order.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// A KeyError's args for key: the tuple (key,) as its heap object, or (its repr,) where Any cannot
// box the key or the exception may not keep it. Defined at the end of any.hpp, which this header includes
// at its end, so that every translation unit that raises for a key has it.
template <class K>
Object* key_args(const K& key);

template <class T>
class set;
class bytes;       // (bytes.hpp; py_eq of a union of the two)
class bytearray;

namespace detail {

struct NoValue {
    inline void trace_fields(Tracer&) const {}
};

// The trace in pieces of a table (ListObject::trace_from): its blocks, then its entries from `from`, as
// many as max_marks. The program runs between two pieces, and changes the table. The rule for each
// operation of a table:
// - one that moves an entry without the write barrier (drops the dead ones, closes a gap, sorts, makes
//   the table anew) calls rearranging(this) before it writes anything: a trace partway through the table
//   starts anew. An entry moved from the part not traced yet to the part that is would be freed while
//   the table holds it. One that takes another's storage calls snakehead::gc::before_move_inside(this):
//   the rest of the table is traced then, as it stands;
//   A table that takes another's storage also shades that block and what its entries refer to, unless
//   they were all built under the barrier in the same operation: this one may be traced already;
// - one that adds an entry or replaces a key or a value, anywhere, stores it through the barrier
//   (shaded, stored), and one that marks an entry dead or drops the last ones does nothing more.
// In a program with threads the trace of a shared table holds its lock, piece by piece, which the other
// threads wait for.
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

// A key whose hash and equality are the runtime's own: no code of the program runs, and nothing
// raises.
template <class K>
constexpr bool plain_key = std::is_arithmetic_v<K> || std::is_enum_v<K> || std::is_same_v<K, Int> || std::is_same_v<K, str> || std::is_same_v<K, bytes>;
template <class A, class B>
constexpr bool plain_key<std::pair<A, B>> = plain_key<A> && plain_key<B>;
template <class... Ts>
constexpr bool plain_key<std::tuple<Ts...>> = (plain_key<Ts> && ...);
template <class T>
constexpr bool plain_key<tuple_of<T>> = plain_key<T>;
template <class... Ts>
constexpr bool plain_key<std::variant<Ts...>> = ((plain_key<Ts> || std::is_same_v<Ts, std::monostate>) && ...);

// The table under dict and set, laid out as CPython's dict: the entries in
// insertion order, and an open-addressed index of their positions. A removed
// entry stays where it is, marked dead (and as a tombstone in the index), until
// an insertion rebuilds the table. An iteration watches `used`, as CPython's does.
// While CPython's index has eight slots, of five entries at most, there is no index: they are looked at one by one,
// and no key is hashed.
//
// In a program with threads (T7, SPEC.md 5.3) an operation on a table runs under its holder's lock
// (locked()), which no user code may run under. Where a key's __hash__ and __eq__ are the program's
// (HashedTable, SetTable), the key found is compared with the lock let go, and looked at again after.
struct TableVersion {
    std::uint64_t version = 0;
};
struct NoVersion {};

// shadow::Kept of an element that is being compared, where that may run the program's code.
struct NotKept {
    template <class T>
    explicit NotKept(const T&) noexcept {}
};
template <class T>
using KeptItem = std::conditional_t<!atomic_operations || plain_key<T>, NotKept, shadow::Kept<T>>;

#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
// len(d) of a shared dict without its lock, or -1
template <class T>
std::int64_t used_unlocked(const T& table)
{
    // (one word that a change writes once, but for clear() and update(), whose end alone counts)
    const std::atomic<LockWord>* const lock = lock_of(&table);
    for (int tries = 0; lock != nullptr && tries < 12; ++tries) {
        if (tries > 0) [[unlikely]]
            read_again_after(tries);
        const LockWord before = lock->load(std::memory_order_acquire);
        if ((before & lock_state) != lock_free && !lent_to_me(before)) {
            if ((before & lock_state) == lock_lent)
                return -1;   // (to another thread: taking the lock takes it back)
            continue;
        }
        const std::int64_t n = load_word_after(table.used);
        if (lock->load(std::memory_order_relaxed) == before)
            return n;
    }
    return -1;
}
#endif

// The index of a dict's table: the entries' positions by their hashes, 4 bytes a slot. A slot is 0 where nothing was,
// `gone` where the entry was removed, else position + 1 in as many bits as the table's mask has, bits of the hash that
// the mask does not take in those above (the tag: an entry of another key is mostly not looked at), and the top bit.
// So a block fresh from the heap is an empty index, and one has at most 2**31 slots.
using Slots = HeapVec<std::uint32_t>;
struct Slot {
    static constexpr std::uint32_t unused = 0, gone = 1, taken = std::uint32_t{1} << 31;
    static SNAKEHEAD_INLINE std::uint32_t of(std::int64_t at, std::uint32_t hash, std::uint32_t mask)
    {
        return taken | (hash & ~mask) | static_cast<std::uint32_t>(at + 1);
    }
    // whether the slot s may be of a key of this hash (never an unused one, nor one that is gone)
    static SNAKEHEAD_INLINE bool may_be(std::uint32_t s, std::uint32_t hash, std::uint32_t mask) { return ((s ^ (hash | taken)) & ~mask) == 0; }
    static SNAKEHEAD_INLINE std::int64_t position(std::uint32_t s, std::uint32_t mask) { return static_cast<std::int64_t>(s & mask) - 1; }
};
constexpr std::size_t most_slots = std::size_t{1} << 31;
// (`size` slots of CPython's, or as many as there can be; more entries than those take are the heap's end)
inline std::size_t slots_within(std::uint64_t size, std::int64_t used)
{
    if (size <= most_slots) [[likely]]
        return static_cast<std::size_t>(size);
    if (static_cast<std::uint64_t>(used) >= most_slots / 3 * 2)
        gc_failed(snakehead::gc::Status::out_of_memory);
    return most_slots;
}
// this table's entries and index made copies of another's
template <class T>
void copy_blocks(T& to, const T& other)
{
    to.entries.clear();
    to.index.clear();
    to.entries.reserve_unfilled(other.entries.size());
    to.index.reserve_unfilled(other.index.size());
    // (nothing is allocated from here on: whether a mark is under way does not change)
#if !defined(SNAKEHEAD_GC_STORE_ENTRY) && !defined(SNAKEHEAD_GC_FREEZE) && !defined(SNAKEHEAD_GC_GENERATIONAL)
    if (snakehead::gc::marking())
#endif
        for (const auto& e : other.entries)
            if (e.live) {
                (void)stored(&to, e.key);
                (void)stored(&to, e.value);
            }
    to.entries.assign(other.entries.begin(), other.entries.end());
    to.index.assign(other.index.begin(), other.index.end());
}

// A key's hash in Table, which nothing shows: of an int its bits' product with a constant, the halves folded, one
// multiplication for each int of a tuple (where 128 bits of it are one instruction); of another key hash_key's
SNAKEHEAD_INLINE std::uint64_t fold_bits(std::uint64_t x)
{
#if defined(__SIZEOF_INT128__) && !defined(__wasm__)
    __extension__ using Wide = unsigned __int128;
    const Wide w = static_cast<Wide>(x ^ 0x2d358dccaa6c78a5ULL) * 0x9e3779b97f4a7c15ULL;
    return static_cast<std::uint64_t>(w) ^ static_cast<std::uint64_t>(w >> 64);
#else
    return key_mix(x);
#endif
}
template <class K>
struct TableHash {
    static SNAKEHEAD_INLINE std::uint64_t of(const K& k) { return with(0, k); }
    static SNAKEHEAD_INLINE std::uint64_t with(std::uint64_t h, const K& k)
    {
        if constexpr (std::is_same_v<K, Int>) {
#if SNAKEHEAD_BIGINT
            if (!k.is_small()) [[unlikely]]
                return fold_bits(h ^ hash_key(k));
#endif
            return fold_bits(h ^ static_cast<std::uint64_t>(k.value()));
        } else if constexpr (std::is_integral_v<K> || std::is_enum_v<K>)
            return fold_bits(h ^ static_cast<std::uint64_t>(k));
        else
            return h == 0 ? hash_key(k) : fold_bits(h ^ hash_key(k));
    }
};
template <class A, class B>
struct TableHash<std::pair<A, B>> {
    static SNAKEHEAD_INLINE std::uint64_t of(const std::pair<A, B>& k) { return with(0, k); }
    static SNAKEHEAD_INLINE std::uint64_t with(std::uint64_t h, const std::pair<A, B>& k)
    {
        h = TableHash<A>::with(h, k.first);
        return TableHash<B>::with(h, k.second);
    }
};
template <class... Ts>
struct TableHash<std::tuple<Ts...>> {
    static SNAKEHEAD_INLINE std::uint64_t of(const std::tuple<Ts...>& k) { return with(0, k); }
    static SNAKEHEAD_INLINE std::uint64_t with(std::uint64_t h, const std::tuple<Ts...>& k)
    {
        std::apply([&](const Ts&... xs) { static_cast<void>(((h = TableHash<Ts>::with(h, xs)), ...)); }, k);
        return h;
    }
};

struct NoHash {
    SNAKEHEAD_INLINE NoHash(std::uint32_t = 0) {}
};
// Whether an entry keeps its key's hash (in what is padding on most targets): where that costs more than a multiplication or two
template <class K>
constexpr bool entry_keeps_hash = !(std::is_arithmetic_v<K> || std::is_enum_v<K> || std::is_same_v<K, Int>);

template <class K, class V>
struct Table {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    using in_container = void;   // (container_of)
#endif
    // Whether d[k], k in d and len(d) of a shared dict look without its lock: keys of one word.
    static constexpr bool reads_unlocked = atomic_operations && one_word<K>;
    struct Entry {
        K key;
        V value;
        bool live;
        SNK_EMPTY_MEMBER std::conditional_t<entry_keeps_hash<K>, std::uint32_t, NoHash> hash = 0;   // (0 too while there is no index)
        // word by word, for read_unlocked()
        static void write_whole(Entry* at, const Entry& e)
            requires(atomic_operations && one_word<K>)
        {
            if constexpr (one_word<V>)
                detail::write_whole(at->value, e.value);
            else
                ::new (static_cast<void*>(&at->value)) V(e.value);
            detail::write_whole(at->key, e.key);
            at->hash = e.hash;
            detail::write_whole(at->live, e.live);
        }
    };
    static_assert(!reads_unlocked || HeapVec<Entry>::whole_item);
    HeapVec<Entry> entries;
    Slots index;                       // twice as many as CPython's, or 0: at most `few` entries
    std::int64_t used = 0;             // live entries
    std::int64_t size = 0;             // the slots CPython's index has now: when the entries move depends on them
    std::int64_t filled = 0;           // entries placed since the table was made, those removed too
    std::size_t front = 0;             // every entry before it is dead: where a walk starts (a queue's or a cache's dict)

    static SNAKEHEAD_INLINE std::uint64_t hash_of(const K& key) { return TableHash<K>::of(key); }
    // The bits of a key's hash that the table uses
    static SNAKEHEAD_INLINE std::uint32_t short_hash(std::uint64_t hash) { return static_cast<std::uint32_t>(hash); }

    // The position of key's entry, or -1.
    SNAKEHEAD_INLINE std::int64_t find(const K& key) const { return index.empty() ? find_few(key) : find_hashed(key, hash_of(key)); }
    SNAKEHEAD_INLINE std::int64_t find(const K& key, std::uint64_t hash) const { return index.empty() ? find_few(key) : find_hashed(key, hash); }
    SNAKEHEAD_INLINE std::int64_t find_hashed(const K& key, std::uint64_t hash) const
    {
        if constexpr (one_word_same) {
            if (is_one_word(key)) [[likely]]
                return find_by(hash, [w = word_of(key)](const K& held) { return word_of(held) == w; });
        }
        return find_other(key, hash);
    }
    SNAKEHEAD_NOINLINE std::int64_t find_other(const K& key, std::uint64_t hash) const
    {
        return find_by(hash, [&](const K& held) { return key_equal(held, key); });
    }
    // Whether a key is mostly equal to what has the same word and to nothing else: a small int
#if SNAKEHEAD_BIGINT
    static constexpr bool one_word_same = std::is_same_v<K, Int>;
#else
    static constexpr bool one_word_same = false;
#endif
    static SNAKEHEAD_INLINE bool is_one_word([[maybe_unused]] const K& key)
    {
        if constexpr (one_word_same)
            return key.is_small();
        else
            return false;
    }
    static SNAKEHEAD_INLINE auto word_of(const K& key)
    {
        if constexpr (one_word_same)
            return key.word();
        else
            return 0;
    }
    template <class Same>
    SNAKEHEAD_INLINE std::int64_t find_by(std::uint64_t hash, Same same) const
    {
        const std::uint32_t* const slots = index.begin();
        const Entry* const all = entries.begin();
        const auto mask = static_cast<std::uint32_t>(index.size() - 1);
        const std::uint32_t h = short_hash(hash);
        for (std::uint32_t slot = h & mask;; slot = (slot + 1) & mask) {
            const std::uint32_t s = slots[slot];
            if (Slot::may_be(s, h, mask)) {
                const std::int64_t at = Slot::position(s, mask);
                if (same(all[at].key)) [[likely]]
                    return at;
            } else if (s == Slot::unused)
                return -1;
        }
    }

    static constexpr std::int64_t few = 5;   // usable(8)
    SNAKEHEAD_INLINE std::int64_t find_few(const K& key) const
    {
        if constexpr (one_word_same) {
            if (is_one_word(key)) [[likely]]
                return find_few_by([w = word_of(key)](const K& held) { return word_of(held) == w; });
        }
        return find_few_other(key);
    }
    SNAKEHEAD_NOINLINE std::int64_t find_few_other(const K& key) const
    {
        return find_few_by([&](const K& held) { return key_equal(held, key); });
    }
    template <class Same>
    SNAKEHEAD_INLINE std::int64_t find_few_by(Same same) const
    {
        const Entry* const all = entries.begin();
        for (std::size_t i = front, n = entries.size(); i < n; ++i)
            if (all[i].live && same(all[i].key))
                return static_cast<std::int64_t>(i);
        return -1;
    }
    // The key's hash for find() and put(), or 0 where neither will look at it
    std::uint64_t hash_wanted(const K& key) const { return index.empty() && filled < few ? 0 : hash_of(key); }
    // find(), and the hash remove_at() is to have
    std::int64_t find_to_remove(const K& key, std::uint64_t& hash) const
    {
        hash = index.empty() ? 0 : hash_of(key);
        return find(key, hash);
    }

    // f(at, the key's hash) under the lock of the table's holder (an address inside the object), with
    // at the position of key's entry or -1. f reads or changes the table and raises nothing. (A
    // program with threads.)
    template <class Lock, class F>
    SNAKEHEAD_INLINE void locked(const K& key, F&& f, [[maybe_unused]] Asked asked = {})
    {
        const std::uint64_t hash = hash_of(key);
        const Lock hold(this, asked);
        f(find(key, hash), hash);
    }
    // (a HashedTable's: with the hash it keeps)
    template <class Lock, class F>
    SNAKEHEAD_INLINE void locked_hashed(const K& key, std::uint64_t, F&& f) { locked<Lock>(key, f); }

    // Insert or replace (a replaced key keeps its position); the entry's position.
    SNAKEHEAD_INLINE std::int64_t insert(const K& key, V value)
    {
        const std::uint64_t hash = hash_wanted(key);
        const std::int64_t at = find(key, hash);
        if (at < 0)
            return append(key, std::move(value), hash);
        (void)stored(this, value);   // the write barrier (and T7's store entry: the table is its dict's member)
        V& slot = entries.in_place(static_cast<std::size_t>(at)).value;
        dropping(slot);
        put_value(slot, std::move(value));
        return at;
    }
    // Insert a key that find() did not find.
    SNAKEHEAD_NOINLINE std::int64_t append(const K& key, V value, std::uint64_t hash)
    {
        (void)stored(this, key);
        (void)stored(this, value);
        return put(-1, hash, key, std::move(value));
    }
    // The same two, where find() gave `at` (what is stored is published and shaded already).
    std::int64_t put(std::int64_t at, std::uint64_t hash, const K& key, V value)
    {
        if (at >= 0) {
            V& slot = entries.in_place(static_cast<std::size_t>(at)).value;
            dropping(slot);
            put_value(slot, std::move(value));
            return at;
        }
        if (filled >= usable(size))
            resize(used * 3);
        entries.push_back(Entry{key, std::move(value), true, short_hash(hash)});
        const auto position = static_cast<std::int64_t>(entries.size() - 1);
        place(position, short_hash(hash));
        set_used(used + 1);
        return position;
    }
    // a value in its place, whole where a read without the lock may look at it
    SNAKEHEAD_INLINE static void put_value(V& slot, V value)
    {
        if constexpr (reads_unlocked && one_word<V>)
            write_whole(slot, value);
        else
            slot = std::move(value);
    }

    void remove_at(std::int64_t at) { remove_at(at, index.empty() ? 0 : hash_at(static_cast<std::size_t>(at))); }
    void remove_at(std::int64_t at, std::uint64_t hash)
    {
        Entry& e = entries.in_place(static_cast<std::size_t>(at));
        dropping(e.key);
        dropping(e.value);
        write_whole(e.live, false);
        if (!index.empty())
            forget(at, hash);
        set_used(used - 1);
        if (static_cast<std::size_t>(at) == front)
            skip_dead();
    }
    void skip_dead()
    {
        while (front < entries.size() && !entries[front].live)
            ++front;
    }

    // Remove the last live entry and the dead ones after it, and give it (used > 0). `filled` counts
    // them still, as CPython counts the dummies its popitem leaves, so that an insertion moves the entries when its does.
    Entry pop_last()
    {
        while (!entries[entries.size() - 1].live)
            entries.pop_back();
        Entry e = entries[entries.size() - 1];
        dropping(e.key);
        dropping(e.value);
        if (!index.empty())
            forget(static_cast<std::int64_t>(entries.size()) - 1, hash_at(entries.size() - 1));
        entries.pop_back();
        set_used(used - 1);
        front = std::min(front, entries.size());
        return e;
    }

    void clear()
    {
        entries.clear();
        index.clear();
        set_used(0);
        size = 0;
        filled = 0;
        front = 0;
    }

    // dict_new_presized: the index of an empty dict that is about to take n entries
    void presize(std::int64_t n)
    {
        if (n > 5)
            resize(std::min((n * 3 + 1) / 2, std::int64_t{1} << 17));
    }

    // The entries of another table, slot for slot: this one is new.
    void copy_from(const Table& other)
    {
        if (other.used != 0)
            clone(other);
    }

    // d.copy() into this table, empty: other's entry for entry, unless many are dead
    void copy(const Table& other)
    {
        if (other.used == 0)
            return;
        if (other.used >= static_cast<std::int64_t>(other.entries.size()) * 2 / 3)
            clone(other);
        else
            merge(other);
    }

    // dict_dict_merge: other's entries inserted (in a program with threads under the locks of both)
    void merge(const Table& other)
    {
        if (&other == this || other.used == 0)
            return;
        if (used == 0 && other.used == static_cast<std::int64_t>(other.entries.size())
            && (other.size == 8 || usable(other.size / 2) < other.used))
            return clone(other);
        if (usable(size) < other.used)
            resize(((used + other.used) * 3 + 1) / 2);
        for (std::size_t i = 0; i < other.entries.size(); ++i)
            if (other.entries[i].live) {
                const K key = other.entries[i].key;   // (held: an insertion may collect)
                insert(key, other.entries[i].value);
            }
    }

#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    // Whether the table of a shared object has key, and its value into `out` (null: not asked for),
    // without the lock (docs/design/threads-gc.md section 10). What is met on the way may be of two
    // moments, but every word is one that was written, a block is as long as the length read
    // with it, and a key an object that is still there (nothing is freed before this thread stops);
    // whether it belongs together the lock's word says at the end. not_now: the lock is to be taken.
    enum class Read { found, absent, not_now };
    Read read_unlocked(const K& key, V* out) const
        requires(reads_unlocked)
    {
        const std::atomic<LockWord>* const lock = lock_of(this);
        if (lock == nullptr || read_with_lock(lock)) [[unlikely]]
            return Read::not_now;
        const std::uint32_t h = short_hash(hash_of(key));
        for (int tries = 0; tries < 12; ++tries) {
            if (tries > 0) [[unlikely]] {
                read_failed(lock);
                read_again_after(tries);
            }
            const LockWord before = lock->load(std::memory_order_acquire);
            if ((before & lock_state) != lock_free && !lent_to_me(before)) {
                if ((before & lock_state) == lock_lent)
                    return Read::not_now;   // (to another thread: taking the lock takes it back)
                continue;
            }
            const std::uint32_t* const slots = index.data_now();
            const std::size_t size = index.size_now();
            const Entry* const all = entries.data_now();
            const std::size_t count = entries.size_now();
            if (lock->load(std::memory_order_acquire) != before)   // (the four are of one moment)
                continue;
            Read r = Read::absent;
            const bool all_of_them = size == 0;   // (find_few)
            std::size_t left = all_of_them ? count : size;   // (a table seen while it changes may have no empty place)
            const auto mask = static_cast<std::uint32_t>(size - 1);
            for (std::size_t slot = all_of_them ? 0 : h & mask; left != 0; slot = all_of_them ? slot + 1 : (slot + 1) & mask, --left) {
                std::int64_t at = static_cast<std::int64_t>(slot);
                if (!all_of_them) {
                    const std::uint32_t s = load_word_after(slots[slot]);
                    if (s == Slot::unused)
                        break;
                    if (!Slot::may_be(s, h, mask))
                        continue;
                    at = Slot::position(s, mask);
                }
                if (static_cast<std::size_t>(at) >= count) [[unlikely]]
                    continue;
                const Entry& e = all[static_cast<std::size_t>(at)];
                if (!load_word_after(e.live) || !key_equal(load_word_after(e.key), key))
                    continue;
                r = Read::found;
                if constexpr (one_word<V>)
                    if (out != nullptr)
                        ::new (static_cast<void*>(out)) V(load_word_after(e.value));
                break;
            }
            if (lock->load(std::memory_order_relaxed) != before)
                continue;
            read_went_well(lock);
            return r;
        }
        return Read::not_now;
    }
#endif

    // The first n items, few or 15 at most, into this new table, which has room for them and nothing else knows
    template <class Item>
    SNAKEHEAD_INLINE void begin(const Item* items, std::size_t n)
    {
        if (n > static_cast<std::size_t>(few))
            return begin_hashed(items, n);
        for (const Item* x = items; x != items + n; ++x) {
            if (const std::int64_t at = find_few(x->first); at >= 0) [[unlikely]]
                entries.in_place(static_cast<std::size_t>(at)).value = x->second;
            else
                entries.push_back_unshared(Entry{x->first, x->second, true});
        }
        used = filled = static_cast<std::int64_t>(entries.size());
        size = n != 0 ? 8 : 0;
    }
    template <class Item>
    void begin_hashed(const Item* items, std::size_t n)
    {
        presize(static_cast<std::int64_t>(n));
        entries.reserve(n);
        for (const Item* x = items; x != items + n; ++x) {
            const std::uint64_t hash = hash_of(x->first);
            if (const std::int64_t at = find(x->first, hash); at >= 0) [[unlikely]] {
                entries.in_place(static_cast<std::size_t>(at)).value = x->second;
                continue;
            }
            entries.push_back_unshared(Entry{x->first, x->second, true, short_hash(hash)});
            place(used, short_hash(hash));
            used += 1;
        }
    }
    // What a new table of n entries, 15 at most, takes: places for entries, and the index's slots
    static std::size_t places_for(std::size_t n) { return n; }
    static std::size_t slots_for(std::size_t n) { return n <= static_cast<std::size_t>(few) ? 0 : n <= 10 ? 16 : 32; }

private:
    SNAKEHEAD_INLINE void set_used(std::int64_t n) { write_whole(used, n); }
    static std::int64_t usable(std::int64_t slots) { return slots * 2 / 3; }

    void clone(const Table& other)
    {
        copy_blocks(*this, other);
        set_used(other.used);
        size = other.size;
        filled = other.filled;
        front = other.front;
    }

    // The hash of the entry at i, where there is an index
    SNAKEHEAD_INLINE std::uint32_t hash_at(std::size_t i) const
    {
        if constexpr (entry_keeps_hash<K>)
            return entries[i].hash;
        else
            return short_hash(hash_of(entries[i].key));
    }

    SNAKEHEAD_INLINE void place(std::int64_t position, std::uint32_t h)
    {
        filled += 1;
        if (index.empty())
            return;
        const auto mask = static_cast<std::uint32_t>(index.size() - 1);
        std::uint32_t slot = h & mask;
        while (index[slot] > Slot::gone)
            slot = (slot + 1) & mask;
        index.write_item(&index[slot], Slot::of(position, h, mask));
    }
    // `at` out of the index. Its place is free for a new entry; with nothing after it, for a search to end at too: a key
    // that is taken out and put back over and over leaves no trail that each search walks.
    void forget(std::int64_t at, std::uint64_t hash)
    {
        const auto mask = static_cast<std::uint32_t>(index.size() - 1);
        const std::uint32_t h = short_hash(hash), own = Slot::of(at, h, mask);
        std::uint32_t slot = h & mask;
        while (index[slot] != own)
            slot = (slot + 1) & mask;
        if (index[(slot + 1) & mask] != Slot::unused) {
            index.write_item(&index[slot], Slot::gone);
            return;
        }
        do {
            index.write_item(&index[slot], Slot::unused);
            slot = (slot - 1) & mask;
        } while (index[slot] == Slot::gone);
    }

    // CPython's dictresize: the smallest size of at least `need` slots, without the dead entries.
    // The index itself has twice the slots from the first growth on: of the keys that are not there most are told by the
    // first slot looked at. One of eight slots has none.
    void resize(std::int64_t need)
    {
        const bool first = size == 0;
        size = 8;
        while (size < need)
            size *= 2;
        const bool dead = filled != static_cast<std::int64_t>(entries.size()) || used != filled;
        if (!dead && (size == 8 ? index.empty() : index.size() >= slots_within(static_cast<std::uint64_t>(size) * 2, used)))
            return;   // (no entry moves)
        rearranging(this);
        if (used != static_cast<std::int64_t>(entries.size()))
            entries.erase_if([](const Entry& e) { return !e.live; });
        front = 0;
        filled = 0;
        if (size == 8) {
            index.clear();
            filled = used;
            return;
        }
        if constexpr (entry_keeps_hash<K>)
            if (index.empty())   // (none was hashed yet)
                for (std::size_t i = 0; i < entries.size(); ++i)
                    entries.in_place(i).hash = short_hash(hash_of(entries[i].key));
        index.assign_zero(slots_within(static_cast<std::uint64_t>(first ? size : size * 2), used));
        for (std::size_t i = 0; i < entries.size(); ++i)
            place(static_cast<std::int64_t>(i), hash_at(i));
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
// positions of `entries`, where the elements are. In a program with threads its operations run under
// the set's lock, as Table's do: locked(), `version`.
template <class K>
struct SetTable : std::conditional_t<atomic_operations && !plain_key<K>, TableVersion, NoVersion> {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    using in_container = void;   // (container_of)
#endif
    static constexpr std::uint64_t linear_probes = set_linear_probes;
    static constexpr std::int64_t unused = 0, dummy = -1;
    struct Entry {
        K key;
        bool live;
    };
    struct Slot {
        std::int64_t at;   // unused, dummy, or one more than a position in entries (zeroed storage is unused slots)
        std::int64_t hash;
        bool live() const { return at > 0; }
        std::size_t position() const { return static_cast<std::size_t>(at) - 1; }
    };
    HeapVec<Entry> entries;
    HeapVec<Slot> slots;      // empty: eight unused ones, made by the first add
    std::int64_t used = 0;    // live elements
    std::int64_t fill = 0;    // and dummies
    std::uint32_t tables = 0;   // counts the tables made, for a search that an __eq__ interrupts
    std::uint32_t finger = 0;   // the slot at which the next pop() begins to look

    // whether hashing or comparing elements may run the program's code, which may raise
    static constexpr bool runs_code = !plain_key<K>;
    static bool failed()
    {
        if constexpr (runs_code)
            return raised();
        else
            return false;
    }

    struct Seek {
        enum What { Found, Free, Failed, Changed } what;   // Failed: an exception is pending
        std::size_t slot;
        std::int64_t dummy_slot;   // the last dummy passed, which an element added takes
    };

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
            slots.assign_zero(8);
        Seek s = seek(key, h, true);
        while (s.what == Seek::Changed
               || (s.what == Seek::Free && s.dummy_slot >= 0 && slots[static_cast<std::size_t>(s.dummy_slot)].at != dummy)) {   // (an __eq__ took it)
            if (slots.empty())
                slots.assign_zero(8);
            s = seek(key, h, true);
        }
        if (s.what != Seek::Free)
            return false;
        add_at(s, key, h);
        return true;
    }
    // The first of n ints or strs, into this new table, until five are in it: the table of eight slots, which the fifth
    // replaces, is on the stack. How many of the n those were.
    static constexpr bool begins = std::is_same_v<K, Int> || std::is_same_v<K, str>;
    std::size_t begin(const K* from, std::size_t n)
    {
        Slot small[8];
        for (Slot& s : small)
            s = Slot{unused, 0};
        entries.reserve(n < 32 ? n : 32);
        std::size_t i = 0;
        for (; i < n && used < 5; ++i) {
            const std::int64_t h = element_hash(from[i]);
            std::uint64_t perturb = static_cast<std::uint64_t>(h), at = perturb & 7;
            while (small[at].at != unused && !(small[at].hash == h && key_equal(entries[small[at].position()].key, from[i]))) {
                perturb >>= 5;
                at = (at * 5 + 1 + perturb) & 7;
            }
            if (small[at].at != unused)
                continue;
            (void)stored(this, from[i]);
            entries.push_back(Entry{from[i], true});
            used += 1;
            small[at] = Slot{used, h};   // (its position, and one)
        }
        const bool full = used == 5;
        slots.assign_zero(full ? 32 : 8);
        for (std::size_t k = 0; k < 8; ++k)
            if (small[k].at != unused) {
                if (full)
                    insert_clean(slots, small[k]);
                else
                    slots.in_place(k) = small[k];
            }
        fill = used;
        changed();
        return i;
    }
    // key added where seek() found room for it
    void add_at(const Seek& s, const K& key, std::int64_t h)
    {
        if (slots.empty())
            slots.assign_zero(8);
        const std::int64_t at = place(key);
        used += 1;
        if (s.dummy_slot >= 0 && slots[static_cast<std::size_t>(s.dummy_slot)].at == dummy) {   // (an __eq__ after it may have filled it)
            slots.in_place(static_cast<std::size_t>(s.dummy_slot)) = Slot{at, h};
            changed();
            return;
        }
        slots.in_place(s.slot) = Slot{at, h};
        fill += 1;
        if (static_cast<std::uint64_t>(fill) * 5 >= mask() * 3)
            resize(used > 50000 ? used * 2 : used * 4);
        changed();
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
        discard_at(static_cast<std::size_t>(slot));
        return true;
    }
    void discard_at(std::size_t slot)
    {
        Slot& s = slots.in_place(slot);
        Entry& e = entries.in_place(s.position());
        dropping(e.key);
        e.live = false;
        s = Slot{dummy, -1};
        used -= 1;
        changed();
    }
    // set_pop: the element at the finger or next after it, taken out (there is one)
    K pop()
    {
        std::size_t i = static_cast<std::size_t>(finger & mask());
        while (!slots[i].live())
            i = i + 1 > mask() ? 0 : i + 1;
        const K key = entries[slots[i].position()].key;
        discard_at(i);
        finger = static_cast<std::uint32_t>(i + 1);
        return key;
    }

    void clear()
    {
        entries.clear();
        slots.clear();
        tables += 1;
        used = 0;
        fill = 0;
        changed();
    }

    // f(element, its hash) in the table's order, until it gives false. f may change this table.
    template <class F>
    void each(F&& f) const
    {
        for (std::size_t i = 0; i < slots.size(); ++i)
            if (slots[i].live()) {
                const std::int64_t h = slots[i].hash;
                const K key = entries[slots[i].position()].key;
                if (!f(key, h))
                    return;
            }
    }

    // room for n elements more, as set_update_dict makes it
    void expect(std::int64_t n)
    {
        if (!set_too_full(static_cast<std::uint64_t>(fill + n), mask() + 1))
            return;
        entries.reserve(entries.size() + static_cast<std::size_t>(n));   // (the slots grow by doubling, and so does this)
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
            slots.assign_zero(8);
        if (mask() == other.mask() && other.fill == other.used) {
            copy_slots(other);
            return;
        }
        entries.clear();
        used = 0;
        other.each([&](const K& key, std::int64_t h) { return insert_clean(slots, Slot{place(key), h}), ++used, true; });
        fill = used;
    }

    // An element that is not in this new table yet put into its slots `to`: there is room for it, in the entries too
    SNAKEHEAD_INLINE void put_new(Slot& to, const K& key, std::int64_t h)
    {
        (void)stored(this, key);
        entries.push_back_room(Entry{key, true});
        to = Slot{++used, h};   // (as many entries as live)
    }
    SNAKEHEAD_INLINE void put_clean(Slot* to, std::uint64_t m, const K& key, std::int64_t h)
    {
        put_new(to[set_clean_slot(m, h, [&](std::size_t j) { return to[j].at == unused; })], key, h);
    }
    // merge() of b into this new table, which has the room and no dummies
    void join(const SetTable& b)
    {
        if constexpr (runs_code) {
            fill = used;
            merge(b);
        } else {
            Slot* const to = slots.begin();
            const std::uint64_t m = mask();
            for (const Slot& s : b.slots) {
                if (!s.live())
                    continue;
                const K& key = b.entries[s.position()].key;
                bool there = false;
                const std::size_t at = set_clean_slot(m, s.hash, [&](std::size_t j) {
                    if (to[j].at == unused)
                        return true;
                    return there = to[j].hash == s.hash && key_equal(entries[to[j].position()].key, key);
                });
                if (!there)
                    put_new(to[at], key, s.hash);
            }
            fill = used;
        }
    }
    // find() of a key whose comparison runs no code
    SNAKEHEAD_INLINE bool holds(const K& key, std::int64_t h) const
    {
        if (slots.empty())
            return false;
        const Slot* const in = slots.begin();
        bool there = false;
        (void)set_clean_slot(slots.size() - 1, h, [&](std::size_t j) {
            if (in[j].at == unused)
                return true;
            return there = in[j].live() && in[j].hash == h && key_equal(entries[in[j].position()].key, key);
        });
        return there;
    }

    // set_or: this table, empty, made a | b. CPython copies a, makes room for b and adds it; where that room is another table,
    // this one has it from the start, with a's elements in the order in which they would come out of the copy.
    void union_of(const SetTable& a, const SetTable& b)
    {
        if (&a == &b || b.used == 0)
            return merge(a);
        const auto mine = static_cast<std::uint64_t>(a.used), both = mine + static_cast<std::uint64_t>(b.used);
        const std::size_t copy = set_too_full(mine, 8) ? set_table_size(mine * 2) : 8;
        if (mine == 0 || !set_too_full(both, copy) || a.slots.size() > set_scratch_most) {
            entries.reserve(static_cast<std::size_t>(both));
            merge(a);
            return merge(b);
        }
        const std::size_t size = set_table_size(both * 2);
        entries.reserve(static_cast<std::size_t>(both));
        slots.assign_zero(size);
        Slot* const to = slots.begin();
        const auto take = [&](const Slot& s) { put_clean(to, size - 1, a.entries[s.position()].key, s.hash); };
        if (a.slots.size() == copy && a.fill == a.used) {   // (the copy is slot for slot)
            for (const Slot& s : a.slots)
                if (s.live())
                    take(s);
        } else {
            SetScratch<128> order(static_cast<std::size_t>(mine));   // (the places in a)
            SetScratch<256> table(copy);
            std::size_t n = 0;
            for (std::size_t i = 0; i < a.slots.size(); ++i)
                if (a.slots[i].live())
                    order[n++] = static_cast<std::uint32_t>(i);
            set_lie(copy, n, order, table, [&](std::uint32_t i) { return a.slots[i].hash; });
            for (std::size_t k = 0; k < n; ++k)
                take(a.slots[order[k]]);
        }
        join(b);
        changed();
    }

    // This table, empty, made of walked's elements that are in `other`, or that are not
    void sifted(const SetTable& walked, const SetTable& other, bool in)
    {
        if constexpr (!runs_code)
            if (walked.slots.size() <= set_scratch_most) {
                SetScratch<128> found(static_cast<std::size_t>(walked.used));   // (the places in walked)
                std::size_t n = 0;
                for (std::size_t i = 0; i < walked.slots.size(); ++i)
                    if (const Slot s = walked.slots[i]; s.live() && other.holds(walked.entries[s.position()].key, s.hash) == in)
                        found[n++] = static_cast<std::uint32_t>(i);
                if (n == 0)
                    return;
                entries.reserve(n);
                const std::size_t size = set_grown_size(n);
                slots.assign_zero(size);
                Slot* const to = slots.begin();
                set_grown(n, [&](std::size_t k) { return walked.slots[found[k]].hash; }, [&](std::size_t k) {
                    const Slot& s = walked.slots[found[k]];
                    put_clean(to, size - 1, walked.entries[s.position()].key, s.hash);
                });
                fill = used;
                return changed();
            }
        walked.each([&](const K& key, std::int64_t h) {
            if ((other.find(key, h) >= 0) == in && !failed())
                add(key, h);
            return !failed();
        });
    }

    // set_intersection: this table, empty, made a & b
    void intersection(const SetTable& a, const SetTable& b)
    {
        if (&a == &b)
            return merge(a);
        if (b.used > a.used)
            sifted(a, b, true);
        else
            sifted(b, a, true);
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
        sifted(a, b, false);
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
        slots.assign_zero(other.mask() + 1);
        copy_slots(other);
        changed();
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

    // f(where key is or an element added goes, its hash), under the set's lock, key's __hash__ and
    // the __eq__ of the elements it meets run without it; not called with an exception pending.
    template <class F>
    SNAKEHEAD_INLINE void locked(const K& key, F&& f, [[maybe_unused]] bool adding = false)
    {
        const std::int64_t h = element_hash(key);
        if constexpr (plain_key<K>) {
            const Locked hold(this);
            f(slots.empty() ? Seek{Seek::Free, static_cast<std::size_t>(static_cast<std::uint64_t>(h) & 7), -1} : seek(key, h), h);
        } else {
            if (!failed())
                locked_by_own_keys(key, h, f, adding);
        }
    }

private:
    void changed()
    {
        if constexpr (atomic_operations && !plain_key<K>)
            this->version += 1;
    }

    // The probes of seek(), one element at a time.
    struct Probe {
        std::uint64_t perturb, i, j;
        std::int64_t last_dummy = -1;
    };
    // seek() with the lock let go for each comparison, after which the search goes on, starts again or ends by
    // the same rules: from the start where the table was made anew or the slot has another key.
    template <class F>
    void locked_by_own_keys(const K& key, std::int64_t h, F& f, bool adding)
    {
        Probe p{};
        std::optional<K> held;   // the element compared last, of slot p.j; none: from the start
        std::int64_t held_at = -1;
        std::uint32_t made = 0;
        bool same = false;
        for (;;) {
            {
                const Locked hold(this);
                if (held) {
                    const Slot now = tables == made && !slots.empty() ? slots[p.j] : Slot{unused, 0};
                    bool there = now.live() && now.hash == h;
                    if constexpr (std::is_pointer_v<K>)
                        there = there && entries[now.position()].key == *held;
                    else
                        there = there && now.at == held_at;
                    if (!there)
                        held.reset();
                }
                if (held && same) {
                    f(Seek{Seek::Found, static_cast<std::size_t>(p.j), -1}, h);
                    return;
                }
                if (held) {
                    step(p);
                } else {
                    p = Probe{};
                    p.perturb = static_cast<std::uint64_t>(h);
                    p.i = p.j = p.perturb & mask();
                }
                made = tables;
                if (slots.empty()) {
                    f(Seek{Seek::Free, static_cast<std::size_t>(p.i), -1}, h);
                    return;
                }
                for (;; step(p)) {
                    const Slot s = slots[p.j];
                    if (s.at == unused) {
                        f(Seek{Seek::Free, static_cast<std::size_t>(p.j), p.last_dummy}, h);
                        return;
                    }
                    if (s.at == dummy) {
                        p.last_dummy = static_cast<std::int64_t>(p.j);
                    } else if (s.hash == h) {
                        held = entries[s.position()].key;
                        held_at = s.at;
                        break;
                    }
                }
                if constexpr (std::is_pointer_v<K>)
                    if (*held == key) {   // the same object: no __eq__
                        f(Seek{Seek::Found, static_cast<std::size_t>(p.j), -1}, h);
                        return;
                    }
            }
            const shadow::Kept<K> kept(*held);   // (another thread may drop it meanwhile)
            same = key_equal(*held, key);
            if (failed() || (adding && same))   // (an equal element met: nothing to add, whatever the table is now)
                return;
        }
    }
    void step(Probe& p) const
    {
        const std::uint64_t m = mask();
        if (p.j < (p.i + linear_probes <= m ? p.i + linear_probes : p.i)) {
            ++p.j;
            return;
        }
        p.perturb >>= 5;
        p.i = p.j = (p.i * 5 + 1 + p.perturb) & m;
    }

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
                const K held = entries[s.position()].key;
                if constexpr (std::is_pointer_v<K>)
                    if (held == key)   // the same object: no __eq__
                        return {Seek::Found, static_cast<std::size_t>(j), -1};
                const bool equal = key_equal(held, key);
                if constexpr (runs_code) {
                    if (raised())
                        return {Seek::Failed, 0, -1};
                    if (!(adding && equal)) {
                        const Slot now = tables == made ? slots[j] : Slot{unused, 0};
                        bool kept = now.live() && now.hash == h;
                        if constexpr (std::is_pointer_v<K>)
                            kept = kept && entries[now.position()].key == held;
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
        const std::size_t at = set_clean_slot(to.size() - 1, s.hash, [&](std::size_t j) { return to[j].at == unused; });
        to.in_place(at) = s;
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
        fresh.assign_zero(size);
        for (const Slot& s : slots)
            if (s.live())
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
            slots.in_place(i) = s;
            if (s.live()) {
                slots.in_place(i).at = unused;   // (place may move the entries the slots name)
                slots.in_place(i).at = place(other.entries[s.position()].key);
                ++used;
            }
        }
        fill = other.fill;
    }

    // key among the entries, what its slot has as `at`; the dead ones dropped when they are more than half
    std::int64_t place(const K& key)
    {
        (void)stored(this, key);   // the write barrier (and T7's store entry: the table is its set's member)
        if (entries.size() >= 16 && entries.size() > 2 * static_cast<std::size_t>(used) && !slots.empty())
            compact();
        entries.push_back(Entry{key, true});
        return static_cast<std::int64_t>(entries.size());
    }

    void compact()
    {
        std::vector<std::int64_t> moved(entries.size(), 0);
        std::int64_t kept = 0;
        for (std::size_t i = 0; i < entries.size(); ++i)
            moved[i] = entries[i].live ? kept++ : -1;
        rearranging(this);
        entries.erase_if([](const Entry& e) { return !e.live; });
        for (Slot& s : slots)
            if (s.live())
                s.at = moved[s.position()] + 1;
    }
};

SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_lone_key(const str& key);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_lone_key(std::int64_t key);
// KeyError with the key's repr, as CPython reports it, left pending. Its args: (key,), the key itself (any.hpp; a
// key Any cannot box gives the text).
template <class K>
SNAKEHEAD_RAISES SNAKEHEAD_COLD SNAKEHEAD_NOINLINE void raise_key_of(const K& key)
{
#if !defined(SNAKEHEAD_MCU)   // (link_key_text: a board's program without it has the text made here)
    if constexpr (std::is_same_v<K, str>) {
        return raise_lone_key(key);
    } else if constexpr (std::is_same_v<K, Int>) {
        if (key.is_small())
            return raise_lone_key(key.value());
    }
#endif
    std::string message;   // (a repr that raises, an int's past 4300 digits or a __repr__'s, is no KeyError's business)
    report_text([](const void* k, std::string& out) { out = repr_text(*static_cast<const K*>(k)); }, &key, message);
    raise_key_with_text(message.data(), message.size(), key_args(key));
}

}  // namespace detail

namespace detail {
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

// The hash of a dict's key in its table. A dict's order is that of its insertions, so nothing shows this one: an
// object of a class that hashes by identity has its address here, mixed, where the collector moves nothing. A set's
// order comes of the hash, and hash() and id() print it: they keep the collector's number (element_hash), which is the
// same in each run, as an address is not. (Code that shares its tables with the VM hashes as the VM does.)
template <class K>
SNAKEHEAD_INLINE std::int64_t place_hash(const K& key)
{
#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_VM_BORDER) && !defined(SNAKEHEAD_GC_GENERATIONAL)
    if constexpr (requires { hashes_by_identity(key); }) {
        const std::uint64_t h = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(key)) * 0x9e3779b97f4a7c15ULL;
        return static_cast<std::int64_t>(h ^ (h >> 32));
    } else
#endif
        return element_hash(key);
}

// The table under a dict whose keys may run the program's __hash__ and __eq__: CPython 3.14's
// (Objects/dictobject.c), so that the calls are CPython's. The hash is taken once an operation
// and kept with the entry, and __eq__ is called only of a key of the same hash that is not the
// same object, in the order of CPython's probes. A pending exception finds the
// table as it was. In a program with threads its operations run under the dict's lock, and __eq__
// without it: locked_hashed().
template <class K, class V>
struct HashedTable {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    using in_container = void;   // (container_of)
#endif
    static constexpr bool reads_unlocked = false;
    struct Entry {
        K key;
        V value;
        bool live;
        std::int64_t hash;
    };
    HeapVec<Entry> entries;
    Slots index;                       // (as many as CPython's)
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
    // (Table's: resize() takes room for as many entries as the index has)
    static std::size_t slots_for(std::size_t n) { return n <= 5 ? 8 : n <= 10 ? 16 : 32; }
    static std::size_t places_for(std::size_t n) { return static_cast<std::size_t>(usable(slots_for(n))); }

    // The bits of a hash for the slots' tags: all of it counts in them (an int is its own hash)
    static SNAKEHEAD_INLINE std::uint32_t tag_of(std::int64_t h) { return static_cast<std::uint32_t>(static_cast<std::uint64_t>(h) * 0x9e3779b97f4a7c15ULL >> 32); }

    // The position of key's entry, or -1 (also with an exception pending).
    std::int64_t find(const K& key) const
    {
        const std::int64_t h = place_hash(key);   // (of an empty dict too: a __hash__ runs)
        return raised() ? -1 : find(key, h);
    }
    std::int64_t find(const K& key, std::int64_t h) const
    {
    again:
        if (index.empty())
            return -1;
        const std::uint64_t mask = index.size() - 1;
        const std::uint32_t tag = tag_of(h), low = static_cast<std::uint32_t>(mask);
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        for (std::uint64_t i = perturb & mask;; perturb >>= 5, i = (i * 5 + perturb + 1) & mask) {
            const std::uint32_t s = index[static_cast<std::size_t>(i)];
            if (s == Slot::unused)
                return -1;
            if (!Slot::may_be(s, tag, low))
                continue;
            const std::int64_t at = Slot::position(s, low);
            if (entries[static_cast<std::size_t>(at)].hash != h)
                continue;
            const K held = entries[static_cast<std::size_t>(at)].key;
            if (same_key(held, key))   // the same object: no __eq__
                return at;
            const std::uint32_t before = changes;
            const bool equal = key_equal(held, key);
            if (raised())
                return -1;
            if (changes != before || !still(at, h, held))
                goto again;
            if (equal)
                return at;
        }
    }

    // The same where no code of the program may run, for a table no other thread reaches: same(held) says
    // whether a key of the hash h is the one asked for (1), is not (0), or that only find() can tell (-1);
    // then the result is ask.
    static constexpr std::int64_t ask = -2;
    template <class Same>
    SNAKEHEAD_INLINE std::int64_t find_at_once(std::int64_t h, Same&& same) const
    {
        if (index.empty())
            return -1;
        const std::uint64_t mask = index.size() - 1;
        const std::uint32_t tag = tag_of(h), low = static_cast<std::uint32_t>(mask);
        const std::uint32_t* const slots = index.begin();
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        for (std::uint64_t i = perturb & mask;; perturb >>= 5, i = (i * 5 + perturb + 1) & mask) {
            const std::uint32_t s = slots[static_cast<std::size_t>(i)];
            if (!Slot::may_be(s, tag, low)) {
                if (s == Slot::unused)
                    return -1;
                continue;
            }
            const std::int64_t at = Slot::position(s, low);
            const Entry& e = entries[static_cast<std::size_t>(at)];
            if (e.hash != h)
                continue;
            if (const int is = same(e.key); is > 0) [[likely]]
                return at;
            else if (is < 0)
                return ask;
        }
    }

    // f(at, the key's hash) under the lock of the table's holder, as Table::locked(); f is not called
    // where __hash__ or __eq__ raised: the exception is pending. They run without the lock.
    template <class Lock, class F>
    void locked(const K& key, F&& f, Asked = {})
    {
        const std::int64_t h = place_hash(key);
        if (!raised())
            locked_hashed<Lock>(key, static_cast<std::uint64_t>(h), f);
    }
    template <class Lock, class F>
    void locked_hashed(const K& key, std::uint64_t hash, F&& f)
    {
        const auto h = static_cast<std::int64_t>(hash);
        std::optional<K> held;   // the key compared last, of the entry at `at`; none: from the start
        bool equal = false;
        std::uint64_t perturb = 0, i = 0;
        std::uint32_t before = 0;
        std::int64_t at = -1;
        for (;;) {   // find()'s probes, the lock let go for each comparison
            {
                const Lock hold(this);
                if (held && (changes != before || !still(at, h, *held)))
                    held.reset();
                if (held && equal) {
                    f(at, hash);
                    return;
                }
                if (index.empty()) {
                    f(std::int64_t{-1}, hash);
                    return;
                }
                const std::uint64_t mask = index.size() - 1;
                const std::uint32_t tag = tag_of(h), low = static_cast<std::uint32_t>(mask);
                if (held) {
                    perturb >>= 5;
                    i = (i * 5 + perturb + 1) & mask;
                } else {
                    perturb = static_cast<std::uint64_t>(h);
                    i = perturb & mask;
                }
                before = changes;
                for (;; perturb >>= 5, i = (i * 5 + perturb + 1) & mask) {
                    const std::uint32_t s = index[static_cast<std::size_t>(i)];
                    if (s == Slot::unused) {
                        f(std::int64_t{-1}, hash);
                        return;
                    }
                    if (!Slot::may_be(s, tag, low))
                        continue;
                    at = Slot::position(s, low);
                    if (entries[static_cast<std::size_t>(at)].hash == h)
                        break;
                }
                held = entries[static_cast<std::size_t>(at)].key;
                if (same_key(*held, key)) {   // the same object: no __eq__
                    f(at, hash);
                    return;
                }
            }
            const shadow::Kept<K> kept(*held);   // (another thread may drop it meanwhile)
            equal = key_equal(*held, key);
            if (raised())
                return;
        }
    }
    // The same of a find() that gave `at` (what is stored is published and shaded already).
    std::int64_t put(std::int64_t at, std::uint64_t hash, const K& key, V value)
    {
        if (at >= 0) {
            V& slot = entries.in_place(static_cast<std::size_t>(at)).value;
            dropping(slot);
            slot = std::move(value);
            return at;
        }
        if (index.empty() || spent >= usable(index.size()))
            resize(used * 3);
        const auto h = static_cast<std::int64_t>(hash);
        entries.push_back(Entry{key, std::move(value), true, h});
        at = static_cast<std::int64_t>(entries.size()) - 1;
        place(at, h);
        set_used(used + 1);
        return at;
    }
    static void put_value(V& slot, V value) { slot = std::move(value); }
    // The entries of another table, slot for slot (no key is hashed or compared): this one is new.
    void copy_from(const HashedTable& other)
    {
        if (other.used != 0)
            clone(other);
    }

    // Insert or replace (a replaced key keeps its position)
    void insert(const K& key, V value)
    {
        const std::int64_t h = place_hash(key);
        if (!raised())
            insert(key, std::move(value), h);
    }
    void insert(const K& key, V value, std::int64_t h)
    {
        const std::int64_t at = find(key, h);
        if (raised())
            return;
        if (at >= 0) {
            (void)stored(this, value);
            (void)put(at, static_cast<std::uint64_t>(h), key, std::move(value));
        } else {
            append(key, std::move(value), h);
        }
    }

    // d.setdefault: the position of key's entry, made with value where there is none; -1 with an
    // exception pending
    std::int64_t find_or_insert(const K& key, V value)
    {
        const std::int64_t h = place_hash(key);
        if (raised())
            return -1;
        const std::int64_t at = find(key, h);
        if (at >= 0 || raised())
            return at;
        append(key, std::move(value), h);
        return static_cast<std::int64_t>(entries.size()) - 1;
    }

    std::int64_t find_to_remove(const K& key, std::uint64_t&) const { return find(key); }
    void remove_at(std::int64_t at, std::uint64_t) { remove_at(at); }
    void remove_at(std::int64_t at)
    {
        Entry& e = entries.in_place(static_cast<std::size_t>(at));
        dropping(e.key);
        dropping(e.value);
        index[slot_of(at, e.hash)] = Slot::gone;
        e.live = false;
        set_used(used - 1);
        while (front < entries.size() && !entries[front].live)
            ++front;
    }

    // Remove the last live entry and the dead ones after it, and give it (used > 0)
    Entry pop_last()
    {
        while (!entries[entries.size() - 1].live)
            entries.pop_back();
        Entry e = entries[entries.size() - 1];
        dropping(e.key);
        dropping(e.value);
        index[slot_of(static_cast<std::int64_t>(entries.size()) - 1, e.hash)] = Slot::gone;
        entries.pop_back();
        set_used(used - 1);
        if constexpr (atomic_operations && !std::is_pointer_v<K>)
            changes += 1;   // (another thread's insert may put another key there, which still() cannot tell)
        front = std::min(front, entries.size());
        return e;
    }

    void clear()
    {
        entries.clear();
        index.clear();
        set_used(0);
        spent = 0;
        front = 0;
        changes += 1;
    }

    // d.copy() into this table, empty: other's slot for slot, unless many are dead
    void copy(const HashedTable& other)
    {
        if (other.used == 0)
            return;
        if (other.sparse())
            merge(other);
        else
            clone(other);
    }
    bool sparse() const { return used != 0 && used < static_cast<std::int64_t>(entries.size()) * 2 / 3; }

    // How a merge begins, which runs no user code: an empty dict becomes a copy of other (true: that was
    // all), and one with too little room is made larger at once.
    bool begin_merge(const HashedTable& other)
    {
        if (used == 0 && other.used == static_cast<std::int64_t>(other.entries.size())
            && (other.index.size() == 8 || usable(other.index.size() / 2) < other.used)) {
            clone(other);
            return true;
        }
        if (usable(index.empty() ? 1 : index.size()) < other.used)
            resize(((used + other.used) * 3 + 1) / 2);
        return false;
    }

    // dict_dict_merge: other's entries inserted, with the hashes kept
    void merge(const HashedTable& other)
    {
        if (&other == this || other.used == 0)
            return;
        if (begin_merge(other))
            return;
        const std::int64_t size = other.used;
        for (std::size_t i = 0; i < other.entries.size(); ++i) {
            if (!other.entries[i].live)
                continue;
            const K key = other.entries[i].key;
            insert(key, other.entries[i].value, other.entries[i].hash);
            if (raised())
                return;
            if (other.used != size) [[unlikely]]
                return raise_kind(FaultKind::RuntimeError, "dict mutated during update");
        }
    }

private:
    void set_used(std::int64_t n) { write_whole(used, n); }

    // Whether the entry at `at`, whose key an __eq__ was asked of, is the same still: where it is not, or
    // the index was made anew (changes), CPython's search starts again (not when others came or went).
    bool still(std::int64_t at, std::int64_t h, const K& held) const
    {
        if (static_cast<std::size_t>(at) >= entries.size())
            return false;
        const Entry& e = entries[static_cast<std::size_t>(at)];
        if (!e.live || e.hash != h)
            return false;
        if constexpr (std::is_pointer_v<K>)
            return e.key == held;
        else if constexpr (requires { held.replaced_by(held); })
            return !held.replaced_by(e.key);
        else
            return true;
    }

    static std::int64_t usable(std::size_t size) { return static_cast<std::int64_t>((size << 1) / 3); }

    // The slot that holds position `at`, of an entry of hash h
    std::size_t slot_of(std::int64_t at, std::int64_t h) const
    {
        const std::uint64_t mask = index.size() - 1;
        const std::uint32_t own = Slot::of(at, tag_of(h), static_cast<std::uint32_t>(mask));
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        for (std::uint64_t i = perturb & mask;; perturb >>= 5, i = (i * 5 + perturb + 1) & mask)
            if (index[static_cast<std::size_t>(i)] == own)
                return static_cast<std::size_t>(i);
    }

    // `at` in the first slot free for h, an unused one or a dummy
    void place(std::int64_t at, std::int64_t h)
    {
        const std::uint64_t mask = index.size() - 1;
        std::uint64_t perturb = static_cast<std::uint64_t>(h);
        std::uint64_t i = perturb & mask;
        while (index[static_cast<std::size_t>(i)] > Slot::gone) {
            perturb >>= 5;
            i = (i * 5 + perturb + 1) & mask;
        }
        index[static_cast<std::size_t>(i)] = Slot::of(at, tag_of(h), static_cast<std::uint32_t>(mask));
        spent += 1;
    }

    void append(const K& key, V value, std::int64_t h)
    {
        // the write barrier (and T7's store entry: the table is its dict's member), after the last
        // comparison: no code of the program runs between it and the store
        (void)stored(this, key);
        (void)stored(this, value);
        (void)put(-1, static_cast<std::uint64_t>(h), key, std::move(value));
    }

    // dictresize: the smallest index of at least `need` slots, without the dead entries. The only
    // place that moves entries: erase_if moves references to lower places, and no code of the
    // program runs until the last of them has moved.
    void resize(std::int64_t need)
    {
        rearranging(this);
        if (used != static_cast<std::int64_t>(entries.size()))
            entries.erase_if([](const Entry& e) { return !e.live; });
        std::size_t size = 8;
        while (size < static_cast<std::size_t>(need))
            size *= 2;
        size = slots_within(size, used);
        entries.reserve_unfilled(usable(size));   // (as many as the index takes)
        index.assign_zero(size);
        spent = 0;
        front = 0;
        changes += 1;
        for (std::size_t i = 0; i < entries.size(); ++i)
            place(static_cast<std::int64_t>(i), entries[i].hash);
    }

    void clone(const HashedTable& other)
    {
        copy_blocks(*this, other);
        set_used(other.used);
        spent = other.spent;
        front = other.front;
        changes += 1;
    }
};

template <class K, class V>
using DictTable = std::conditional_t<plain_key<K>, Table<K, V>, HashedTable<K, V>>;
}  // namespace detail

namespace detail {
// Where the dict went that a dict of dynamic code became when typed code took it as a dict[str, Any]
// (dynamic.cpp, take_strs), or null; of a key type that has such dicts (its `becomes`)
template <class K>
struct Successor {};
template <class K>
    requires requires { typename K::becomes; }
struct Successor<K> {
    Object* now = nullptr;
    // (by one thread, beside others that ask)
    std::atomic<Object*>& word() const
    {
        static_assert(sizeof(std::atomic<Object*>) == sizeof(Object*));
        return reinterpret_cast<std::atomic<Object*>&>(const_cast<Object*&>(now));
    }
};
}  // namespace detail

template <class K, class V>
struct DictObject : ContainerObject {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::DictTable<K, V> table;   // (the first member: detail::container_of)
    SNK_EMPTY_MEMBER detail::Successor<K> successor;
    std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const
    {
        if constexpr (requires { successor.now; })
            if (from == 0)
                t.edge(successor.now);
        return detail::trace_entries(table.entries, table.index, t, from, max_marks);
    }
    void trace_fields(Tracer& t) const
    {
        for (const auto& e : table.entries)
            if (e.live) {
                trace(t, e.key);
                trace(t, e.value);
            }
        if constexpr (requires { successor.now; })
            t.edge(successor.now);
        table.entries.trace_buffer(t);   // (last: HeapVec::trace_buffer)
        table.index.trace_buffer(t);
    }
    void relocated(std::ptrdiff_t by) noexcept
    {
        if constexpr (requires { table.index.relocated(by); }) {
            table.entries.relocated(by);
            table.index.relocated(by);
        }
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
    dict(std::initializer_list<std::pair<K, V>> items) : o_(made_for(items.size()))
    {
        if constexpr (detail::plain_key<K> && !atomic_operations)
            if (items.size() <= 15) {
                o_->table.begin(items.begin(), items.size());
                return;
            }
        display(static_cast<std::int64_t>(items.size()), [&](std::int64_t i) { return items.begin()[i].first; }, [&](std::int64_t i) { return items.begin()[i].second; });
    }

    // {key(0): value(0), ...}, n items, into this new dict as CPython makes it, which its probes, and so the
    // calls of __eq__, depend on: up to 15 at once, in a table sized for them (BUILD_MAP); more, one at a
    // time in groups of 17, each group after the first a dict of its own that is merged in
    template <class Key, class Value>
    void display(std::int64_t n, const Key& key, const Value& value) const
    {
        const auto fill = [&](const dict& d, std::int64_t from, std::int64_t to) {
            if (to - from <= 15)
                d.o_->table.presize(to - from);
            for (std::int64_t i = from; i < to; ++i) {
                d.set(key(i), value(i));
                if constexpr (!std::is_same_v<K, Int> && !std::is_same_v<K, str>)   // (its own code; a nan)
                    if (raised())
                        return;
            }
        };
        fill(*this, 0, std::min<std::int64_t>(n, 17));
        for (std::int64_t i = 17; i < n && !failed(); i += 17) {
            const dict part;
            fill(part, i, std::min(n, i + 17));
            if (!failed())
                update(part);
        }
    }

    // room for n entries in this new dict, which nothing else knows yet
    void reserve(std::int64_t n) const
    {
        o_->table.presize(n);
        o_->table.entries.reserve(static_cast<std::size_t>(n));
    }

    Int size() const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if (detail::shared_for_read(o_)) [[unlikely]] {
            const std::int64_t n = detail::used_unlocked(o_->table);
            if (n >= 0)
                return Int::of_size(static_cast<std::size_t>(n));
        }
#endif
        const LockedRead hold(o_);
        return Int::of_size(static_cast<std::size_t>(o_->table.used));
    }

    // The first entry at i or after it, and i past it: the walk of repr(d), which a change of the dict meanwhile does not end
    bool entry_from(std::size_t& i, std::pair<K, V>& out) const
    {
        const LockedRead hold(o_);
        const auto& entries = o_->table.entries;
        while (i < entries.size() && !entries[i].live)
            ++i;
        if (i >= entries.size())
            return false;
        out.first = entries[i].key;
        out.second = entries[i].value;
        ++i;
        return true;
    }

    // This dict, or, when another thread may change it, a copy as it is now (list::stable).
    dict stable() const
    {
        if constexpr (atomic_operations)
            if (detail::shared_for_read(o_)) [[unlikely]]
                return as_it_is();
        return *this;
    }
    // A copy with the same table, which no key is asked about.
    dict as_it_is() const
    {
        dict out;
        if constexpr (atomic_operations) {
            const LockedRead hold(o_);
            out.o_->table.copy_from(o_->table);
        }
        return out;
    }

    // d[key]: KeyError when absent. A value, not a reference into the table, which an
    // insertion (another thread's too, SPEC.md 5.3 T7) may move.
    SNAKEHEAD_INLINE V operator[](const K& key) const { return at_asked({}, key); }
    // (asked: whether no other thread reaches the dict is known, here and in the operations below)
    bool unshared() const { return !detail::shared_now(o_); }
    SNAKEHEAD_INLINE V at_asked([[maybe_unused]] Asked asked, const K& key) const
    {
        V v = unfilled<V>();
        (void)item_asked(asked, key, v);
        return v;
    }

    // ... and whether it found it: false with the KeyError pending, or what the key's __hash__ or __eq__
    // raised (list::item)
    SNAKEHEAD_INLINE bool item(const K& key, V& out) const { return item_asked({}, key, out); }
    SNAKEHEAD_INLINE bool item_asked([[maybe_unused]] Asked asked, const K& key, V& out) const
    {
        if constexpr (atomic_operations) {
            std::optional<V> v = read(key, asked);
            if (!v) [[unlikely]]
                return missing(key);
            out = *std::move(v);
            return true;
        } else {
            const std::int64_t at = o_->table.find(key);
            if (at < 0) [[unlikely]]
                return missing(key);
            out = o_->table.entries[static_cast<std::size_t>(at)].value;
            return true;
        }
    }

    // ... and false alone where the key is not there: for a try whose clause cannot tell (branch: docs/design/exceptions.md)
    SNAKEHEAD_INLINE bool found(const K& key, V& out, [[maybe_unused]] Asked asked = {}) const
    {
        if constexpr (atomic_operations) {
            std::optional<V> v = read(key, asked);
            if (!v) [[unlikely]]
                return false;
            out = *std::move(v);
        } else {
            const std::int64_t at = o_->table.find(key);
            if (at < 0) [[unlikely]]
                return false;
            out = o_->table.entries[static_cast<std::size_t>(at)].value;
        }
        return true;
    }

    // d[key] = value
    SNAKEHEAD_INLINE void set(const K& key, V value, [[maybe_unused]] Asked asked = {}) const
    {
        if constexpr (atomic_operations)
            write(key, std::move(value), asked);
        else
            o_->table.insert(key, std::move(value));
    }

    // d[key] op= x in one lookup, for an operator (aug_add and the others below) that combines
    // the value with x without user code and without an error: an int's, a float's, a str's.
    // What runs here is what may run under the dict's lock (SPEC.md 5.3 T7); any other
    // augmented assignment reads d[key] and stores back with set(), as CPython does.
    // False: the key is not there, its KeyError pending (item()).
    template <class Op, class X>
    SNAKEHEAD_INLINE bool update(const K& key, Op op, const X& x, Asked asked = {}) const
    {
        return update_or(key, op, x, asked, [&] { return missing(key); });
    }
    // ... (found(); keys that the runtime alone compares)
    template <class Op, class X>
    SNAKEHEAD_INLINE bool update_found(const K& key, Op op, const X& x, Asked asked = {}) const
        requires(detail::plain_key<K>)
    {
        return update_or(key, op, x, asked, [] { return false; });
    }
    template <class Op, class X, class Missing>
    SNAKEHEAD_INLINE bool update_or(const K& key, Op op, const X& x, [[maybe_unused]] Asked asked, Missing absent) const
    {
        // (two lookups, as CPython makes: a __hash__ runs twice; with threads the one operation T7 promises)
        if constexpr (!detail::plain_key<K> && !atomic_operations) {
            V old = unfilled<V>();
            if (!item(key, old))
                return false;
            set(key, op(old, x));
            return !failed();
        }
        if constexpr (atomic_operations) {
            if (!detail::plain_key<K> || detail::apart_now()) {
                bool found = false;
                o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t) {
                    if (at < 0)
                        return;
                    V& slot = o_->table.entries.in_place(static_cast<std::size_t>(at)).value;
                    detail::dropping(slot);
                    o_->table.put_value(slot, stored(o_, op(static_cast<const V&>(slot), x)));
                    found = true;
                }, asked);
                if (!found) [[unlikely]]
                    return absent();
                return true;
            }
        }
        const std::int64_t at = o_->table.find(key);
        if (at < 0) [[unlikely]]
            return absent();
        V& slot = o_->table.entries.in_place(static_cast<std::size_t>(at)).value;
        slot = stored(o_, op(static_cast<const V&>(slot), x));
        return true;
    }
    // d[key] = d.get(key, otherwise) + x in one lookup, for an int's, a float's or a str's + (as
    // update()'s operators)
    SNAKEHEAD_INLINE void add_or(const K& key, const V& otherwise, const V& x, [[maybe_unused]] Asked asked = {}) const
        requires(detail::plain_key<K>)
    {
        if constexpr (atomic_operations) {
            const auto published = [&](V v) { return asked.unshared ? detail::only_shaded(v) : stored(o_, v); };
            if (asked.unshared)
                (void)detail::only_shaded(key);
            else
                (void)stored(o_, key);
            o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t hash) {
                if (at < 0) {
                    o_->table.put(at, hash, key, published(V(otherwise + x)));
                    return;
                }
                V& slot = o_->table.entries.in_place(static_cast<std::size_t>(at)).value;
                detail::dropping(slot);
                o_->table.put_value(slot, published(V(static_cast<const V&>(slot) + x)));
            }, asked);
            return;
        }
        auto& table = o_->table;
        const std::uint64_t hash = table.hash_wanted(key);
        const std::int64_t at = table.find(key, hash);
        if (at >= 0) {
            V& slot = table.entries.in_place(static_cast<std::size_t>(at)).value;
            slot = stored(o_, V(static_cast<const V&>(slot) + x));
        } else
            table.append(key, V(otherwise + x), hash);
    }
    SNAKEHEAD_INLINE bool contains(const K& key, [[maybe_unused]] Asked asked = {}) const
    {
        if constexpr (atomic_operations)
            return has(key, asked);
        return o_->table.find(key) >= 0;
    }

    // The value at key, or null when it is absent; never a fault, so host code can look a key up
    // (specification 5.2 B15; a nan key is never found). Valid until the next insertion of a new
    // key; a store through it is a store into the dict, so it goes through snakehead::shaded. With
    // threads there is no such place, which another thread may move or free: found().
    V* find(const K& key) const
        requires(!atomic_operations)
    {
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? nullptr : &o_->table.entries.in_place(static_cast<std::size_t>(at)).value;
    }
    // The same as a value (none with an exception of the key's pending too)
    std::optional<V> found(const K& key) const
    {
        if constexpr (atomic_operations)
            return read(key, {});
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? std::nullopt : std::optional<V>(o_->table.entries[static_cast<std::size_t>(at)].value);
    }

    SNAKEHEAD_INLINE V get(const K& key, V otherwise, [[maybe_unused]] Asked asked = {}) const
    {
        if constexpr (atomic_operations)
            return read(key, asked).value_or(std::move(otherwise));
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? otherwise : o_->table.entries[static_cast<std::size_t>(at)].value;
    }

    // d.get(key): None when the key is absent. An object's None is the null pointer (V
    // itself); a value's is a std::variant with std::monostate (as a `T | None` union is), a
    // union's the same variant with it as one member more.
    SNAKEHEAD_INLINE auto get_or_none(const K& key, [[maybe_unused]] Asked asked = {}) const -> Optional<V>
    {
        if constexpr (atomic_operations) {
            const std::optional<V> v = read(key, asked);
            return v ? some_of<V>(*v) : none_of<V>();
        }
        const std::int64_t at = o_->table.find(key);
        return at < 0 ? none_of<V>() : some_of<V>(o_->table.entries[static_cast<std::size_t>(at)].value);
    }

    // d.copy(): a new dict with the same entries
    SNAKEHEAD_INLINE dict copy() const
    {
        if constexpr (atomic_operations && !detail::plain_key<K>) {
            const dict now = as_it_is();
            if (now.o_->table.sparse()) [[unlikely]] {
                // (inserted one by one, as CPython does, which asks __eq__: of the copy, no lock held)
                const shadow::Kept<dict> kept(now);
                const dict out;
                const shadow::Kept<dict> kept_out(out);
                out.o_->table.merge(now.o_->table);
                return out;
            }
            return now;
        }
        if constexpr (atomic_operations) {
            dict out;
            const LockedRead hold(o_);
            out.o_->table.copy(o_->table);
            return out;
        } else {
            const dict out(made_with(o_->table.used == 0 ? 0 : o_->table.index.size(), o_->table.entries.size()), detail::Adopt{});
            out.o_->table.copy(o_->table);
            return out;
        }
    }

    // The first live entry from place i on, which i then names, as one operation; and the value of a key whose hash is known: for a walk that runs user code between two entries.
    std::optional<typename detail::DictTable<K, V>::Entry> entry_from(std::size_t& i) const
    {
        const LockedRead hold(o_);
        const auto& entries = o_->table.entries;
        while (i < entries.size() && !entries[i].live)
            ++i;
        if (i >= entries.size())
            return std::nullopt;
        return entries[i];
    }
    // where a walk backwards starts (-1: nowhere)
    std::int64_t last_place() const
    {
        const LockedRead hold(o_);
        return static_cast<std::int64_t>(o_->table.entries.size()) - 1;
    }
    // the hash kept with an entry (0: none is)
    template <class E>
    static std::uint64_t kept_hash([[maybe_unused]] const E& e)
    {
        if constexpr (detail::plain_key<K>)
            return 0;
        else
            return static_cast<std::uint64_t>(e.hash);
    }
    std::optional<V> value_hashed(const K& key, std::uint64_t hash) const
    {
        std::optional<V> v;
        o_->table.template locked_hashed<LockedRead>(key, hash, [&](std::int64_t at, std::uint64_t) {
            if (at >= 0)
                v = o_->table.entries[static_cast<std::size_t>(at)].value;
        });
        return v;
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
                o_->table.merge(other.o_->table);
                return;
            }
            const dict from = other.stable();
            const shadow::Kept<dict> kept(from);
            const Int n = from.size();
            if (n == 0)
                return;
            if constexpr (!detail::plain_key<K>) {
                const LockedWrite hold(o_);
                if (o_->table.begin_merge(from.o_->table))
                    return;
            }
            for (std::size_t i = 0; const auto e = from.entry_from(i); ++i) {
                const shadow::Kept<K> kept_key(e->key);
                const shadow::Kept<V> kept_value(e->value);
                write_hashed(e->key, e->value, kept_hash(*e));
                if (failed())
                    return;
                if (from.size() != n) [[unlikely]]
                    return raise_kind(FaultKind::RuntimeError, "dict mutated during update");
            }
            return;
        }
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

    // d.pop(key): a KeyError when absent
    SNAKEHEAD_INLINE V pop(const K& key) const
    {
        if constexpr (atomic_operations) {
            const std::optional<V> v = take_out(key);
            if (!v) [[unlikely]]
                return (void)missing(key), unfilled<V>();
            return *v;
        }
        std::uint64_t hash = 0;
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find_to_remove(key, hash);   // (an empty dict's hashes no key, as CPython's)
        if (at < 0) [[unlikely]]
            return (void)missing(key), unfilled<V>();
        return take(at, hash);
    }
    SNAKEHEAD_INLINE V pop(const K& key, V otherwise) const
    {
        if constexpr (atomic_operations)
            return take_out(key).value_or(std::move(otherwise));
        std::uint64_t hash = 0;
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find_to_remove(key, hash);
        return at < 0 ? otherwise : take(at, hash);
    }
    // d.pop(key, None) where V has no None of its own: get_or_none()'s result
    SNAKEHEAD_INLINE auto pop_or_none(const K& key) const -> decltype(this->get_or_none(key))
    {
        if constexpr (atomic_operations) {
            const std::optional<V> v = take_out(key);
            return v ? some_of<V>(*v) : none_of<V>();
        }
        std::uint64_t hash = 0;
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find_to_remove(key, hash);
        return at < 0 ? none_of<V>() : some_of<V>(take(at, hash));
    }
    // d.pop(key) of dynamic code: the value, which may be None, or nothing where the key is absent
    SNAKEHEAD_INLINE std::optional<V> pop_found(const K& key) const
    {
        if constexpr (atomic_operations)
            return take_out(key);
        std::uint64_t hash = 0;
        const std::int64_t at = o_->table.used == 0 ? -1 : o_->table.find_to_remove(key, hash);
        return at < 0 ? std::optional<V>() : std::optional<V>(take(at, hash));
    }

    // del d[key]: a KeyError when absent
    SNAKEHEAD_INLINE void erase(const K& key) const
    {
        if constexpr (atomic_operations) {
            if (!take_out(key, false)) [[unlikely]]
                (void)missing(key);
            return;
        }
        std::uint64_t hash = 0;
        const std::int64_t at = o_->table.find_to_remove(key, hash);
        if (at < 0) [[unlikely]]
            return (void)missing(key);
        o_->table.remove_at(at, hash);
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
        detail::raise_key_of(str("popitem(): dictionary is empty"));
        return unfilled<std::pair<K, V>>();
    }

    // the value of the key taken out, none where it is not there
    std::optional<V> taken(const K& key) const { return take_out(key, false); }

    // the first item removed (functools.lru_cache's oldest); O(1) amortised
    void drop_first() const
    {
        const Locked hold(o_);
        if (o_->table.used > 0)
            o_->table.remove_at(static_cast<std::int64_t>(o_->table.front));
    }

    // key's entry, if it is there, made the last (functools.lru_cache in a program with threads: a use)
    void to_end(const K& key) const
    {
        const auto move = [&](std::int64_t at, std::uint64_t h) {
            if (at < 0 || static_cast<std::size_t>(at) + 1 == o_->table.entries.size())
                return;
            const auto& e = o_->table.entries[static_cast<std::size_t>(at)];
            const K own = detail::only_shaded(e.key);   // (of this dict: published)
            const V value = detail::only_shaded(e.value);
            if constexpr (!detail::plain_key<K>)
                h = kept_hash(e);
            o_->table.remove_at(at);
            o_->table.put(-1, h, own, value);
        };
        if constexpr (atomic_operations)
            o_->table.template locked<Locked>(key, move);
        else
            move(o_->table.find(key), [&] {
                if constexpr (detail::plain_key<K>)
                    return o_->table.hash_of(key);
                else
                    return std::uint64_t{0};
            }());
    }

    SNAKEHEAD_INLINE V setdefault(const K& key, V otherwise) const
    {
        if constexpr (atomic_operations) {
            (void)stored(o_, key);
            (void)stored(o_, otherwise);
            o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t h) {
                if (at >= 0) {
                    otherwise = o_->table.entries[static_cast<std::size_t>(at)].value;
                    return;
                }
                // (published again: comparing keys may have run code that shared the dict)
                if constexpr (!detail::plain_key<K>) {
                    (void)stored(o_, key);
                    (void)stored(o_, otherwise);
                }
                o_->table.put(at, h, key, otherwise);
            });
            return otherwise;
        }
        if constexpr (!detail::plain_key<K>) {
            const std::int64_t made = o_->table.find_or_insert(key, otherwise);
            return made >= 0 ? o_->table.entries[static_cast<std::size_t>(made)].value : otherwise;
        }
        else {
            const std::uint64_t h = o_->table.hash_wanted(key);
            const std::int64_t at = o_->table.find(key, h);
            if (at >= 0)
                return o_->table.entries[static_cast<std::size_t>(at)].value;
            o_->table.append(key, otherwise, h);
            return otherwise;
        }
    }

    // Iteration in insertion order, checked as CPython's dictiter checks: a size other than at
    // the start is a RuntimeError when the iteration next steps ("changed size"), which ends the loop; a key deleted and another
    // added keep the size and the iteration goes on, and only an entry found after as many
    // entries as the dict had at the start is "keys changed".
    template <class Project>
    class iterator {
    public:
        iterator() = default;  // a generator's field, set before it is used
        // One step in two parts (also for an iterator that keeps this one and puts it back between them):
        // what the test finds, and the error it is told by, left pending: the loop ends.
        enum class Step : std::uint8_t { found, ended, size_changed, keys_changed };
        static SNAKEHEAD_INLINE bool told(Step s)
        {
            if (s >= Step::size_changed) [[unlikely]]
                raise_kind(FaultKind::RuntimeError, change_text(s));
            return s == Step::found;
        }
        static const char* change_text(Step s)
        {
            return s == Step::size_changed ? "dictionary changed size during iteration" : "dictionary keys changed during iteration";
        }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        iterator(DictObject<K, V>* o) : o_(o)
        {
            const LockedRead hold(o);
            i_ = o->table.front;
            used_ = left_ = o->table.used;
        }
        // The test and the read are one operation (T7): what the test found is what *it gives.
        SNAKEHEAD_INLINE bool operator!=(const iterator&) { return told(step()); }
        using value_type = std::decay_t<decltype(Project{}(std::declval<typename detail::DictTable<K, V>::Entry&>()))>;
        value_type operator*() const { return *std::launder(reinterpret_cast<const value_type*>(at_)); }
        iterator& operator++()
        {
            ++i_;
            --left_;
            filled_ = false;
            return *this;
        }

        void trace_fields(Tracer& t) const   // (at_: as a list's iterator)
        {
            if (filled_)
                trace(t, *std::launder(reinterpret_cast<const value_type*>(at_)));
            t.edge(o_);
        }

        Step step()
        {
            const LockedRead hold(o_);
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
            filled_ = true;
            return Step::found;
        }

    private:
        alignas(value_type) unsigned char at_[sizeof(value_type)] = {};
        bool filled_ = false;
#else
        iterator(DictObject<K, V>* o) : o_(o), i_(o->table.front), used_(o->table.used), left_(o->table.used) {}
        SNAKEHEAD_INLINE bool operator!=(const iterator&) { return told(step()); }
        SNAKEHEAD_INLINE Step step()
        {
            const auto& table = o_->table;
            if (table.used != used_) [[unlikely]]
                return left_ < 0 ? Step::ended : Step::size_changed;   // (ended by "keys changed", as CPython's: di_dict = NULL)
            while (i_ < table.entries.size() && !table.entries[i_].live)
                ++i_;
            if (i_ >= table.entries.size())
                return Step::ended;
            if (left_ == 0) [[unlikely]] {
                left_ = -1;   // ended: a later step stops
                i_ = static_cast<std::size_t>(-1);
                return Step::keys_changed;
            }
            return Step::found;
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

    using Entry = typename detail::DictTable<K, V>::Entry;
    struct Key {
        K operator()(const Entry& e) const { return e.key; }
    };
    struct Value {
        V& operator()(Entry& e) const { return e.value; }
        const V& operator()(const Entry& e) const { return e.value; }
    };
    struct Item {
        std::pair<K, V> operator()(const Entry& e) const { return {e.key, e.value}; }
    };

    template <class Project>
    struct view {
        DictObject<K, V>* o = nullptr;  // (a generator's field, traced before it is set)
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
    static constexpr dict of_object(DictObject<K, V>* o) { return dict(o, detail::Adopt{}); }

private:
    constexpr dict(DictObject<K, V>* o, detail::Adopt) : o_(o) {}
    // whether a key's __hash__ or __eq__ raised: the exception is pending
    static bool failed()
    {
        if constexpr (detail::plain_key<K>)
            return false;
        else
            return raised();
    }
    // The operations of a program with threads, each under the dict's lock (detail::Table::locked).
    // key was not found: the KeyError, where its __hash__ or __eq__ left no exception
    SNAKEHEAD_COLD SNAKEHEAD_NOINLINE static bool missing(const K& key)
    {
        if (!failed())
            detail::raise_key_of(key);
        return false;
    }
    SNAKEHEAD_INLINE std::optional<V> read(const K& key, Asked asked) const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::DictTable<K, V>::reads_unlocked && detail::one_word<V>)
            if (!asked.unshared && detail::shared_for_read(o_)) [[unlikely]]
                return dict(o_, detail::Adopt{}).read_shared(key);
#endif
        return read_locked(key, asked);
    }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    // (apart, as list::item_shared)
    SNAKEHEAD_NOINLINE std::optional<V> read_shared(const K& key) const
        requires(detail::DictTable<K, V>::reads_unlocked && detail::one_word<V>)
    {
        using Read = typename detail::DictTable<K, V>::Read;
        alignas(V) unsigned char bytes[sizeof(V)];
        const Read r = o_->table.read_unlocked(key, reinterpret_cast<V*>(bytes));
        if (r == Read::found) [[likely]]
            return *std::launder(reinterpret_cast<const V*>(bytes));
        if (r == Read::absent)
            return std::nullopt;
        return read_locked(key, {});
    }
    SNAKEHEAD_NOINLINE bool has_shared(const K& key) const
        requires(detail::DictTable<K, V>::reads_unlocked)
    {
        using Read = typename detail::DictTable<K, V>::Read;
        const Read r = o_->table.read_unlocked(key, nullptr);
        return r == Read::not_now ? has_locked(key, {}) : r == Read::found;
    }
#endif
    SNAKEHEAD_INLINE std::optional<V> read_locked(const K& key, Asked asked) const
    {
        std::optional<V> v;
        o_->table.template locked<LockedRead>(key, [&](std::int64_t at, std::uint64_t) {
            if (at >= 0)
                v = o_->table.entries[static_cast<std::size_t>(at)].value;
        }, asked);
        return v;
    }
    SNAKEHEAD_INLINE bool has(const K& key, Asked asked) const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (detail::DictTable<K, V>::reads_unlocked)
            if (!asked.unshared && detail::shared_for_read(o_)) [[unlikely]]
                return dict(o_, detail::Adopt{}).has_shared(key);
#endif
        return has_locked(key, asked);
    }
    SNAKEHEAD_INLINE bool has_locked(const K& key, Asked asked) const
    {
        bool found = false;
        o_->table.template locked<LockedRead>(key, [&](std::int64_t at, std::uint64_t) { found = at >= 0; }, asked);
        return found;
    }
    void write_hashed(const K& key, V value, std::uint64_t hash) const
    {
        (void)stored(o_, key);
        (void)stored(o_, value);
        o_->table.template locked_hashed<Locked>(key, hash, [&](std::int64_t at, std::uint64_t h) {
            (void)stored(o_, key);   // (published again, as below)
            (void)stored(o_, value);
            o_->table.put(at, h, key, std::move(value));
        });
    }
    void write(const K& key, V value, Asked asked = {}) const
    {
        (void)stored(o_, key);   // (published: that no other thread reaches the dict yet, as asked says, is not enough)
        (void)stored(o_, value);
        o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t h) {
            // (published again: comparing keys may have run code that shared the dict)
            if constexpr (!detail::plain_key<K>) {
                (void)stored(o_, key);
                (void)stored(o_, value);
            }
            o_->table.put(at, h, key, std::move(value));
        }, asked);
    }
    std::optional<V> take_out(const K& key, bool popped = true) const
    {
        std::optional<V> v;
        if constexpr (!detail::plain_key<K>)
            if (popped && size() == Int(0))   // (an empty dict's pop() hashes no key, its del does, as CPython's)
                return v;
        o_->table.template locked<Locked>(key, [&](std::int64_t at, std::uint64_t hash) {
            if (at < 0)
                return;
            v = o_->table.entries[static_cast<std::size_t>(at)].value;
            o_->table.remove_at(at, hash);
        });
        return v;
    }
    V take(std::int64_t at, std::uint64_t hash) const
    {
        V value = o_->table.entries[static_cast<std::size_t>(at)].value;
        o_->table.remove_at(at, hash);
        return value;
    }

    // A new dict for n entries, a small one with its table in its own cell (HeapVec::start_inside)
    static DictObject<K, V>* made_for([[maybe_unused]] std::size_t n)
    {
        using Table = detail::DictTable<K, V>;
        return n != 0 && n <= 15 ? made_with(Table::slots_for(n), Table::places_for(n)) : make<DictObject<K, V>>();
    }
    // ... with an index of so many slots and so many places for entries
    static DictObject<K, V>* made_with([[maybe_unused]] std::size_t slots, [[maybe_unused]] std::size_t places)
    {
#if defined(SNAKEHEAD_ITEMS_INSIDE)
        using Entry = typename detail::DictTable<K, V>::Entry;
        if constexpr (alignof(Entry) <= 8 && sizeof(DictObject<K, V>) % 8 == 0)
            if (places != 0 && slots <= 32 && places <= 21) {
                if (const std::size_t more = slots * sizeof(std::uint32_t) + places * sizeof(Entry); more <= 512) {
                    auto* const o = make_larger<DictObject<K, V>>(more);
                    auto* const at = reinterpret_cast<std::uint32_t*>(o + 1);
                    if (slots != 0)
                        o->table.index.start_inside(at, slots);
                    o->table.entries.start_inside(reinterpret_cast<Entry*>(at + slots), places);
                    return o;
                }
            }
#endif
        return make<DictObject<K, V>>();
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
    const detail::text_guard<K, V> guard(given.object());
    if (guard.running())
        return "{...}";
    const dict<K, V> d = given;   // (itself, with threads too: each step takes one entry under its lock)
    const shadow::Kept<dict<K, V>> kept(d);
    std::string out = "{";
    bool first = true;
    std::size_t at = 0;
    std::pair<K, V> e{};
    shadow::Roots<K, V> roots{ctx()};   // (a __repr__ may take the entry out)
    const shadow::Unlink unlink{ctx(), roots.prev};
    while (d.entry_from(at, e)) {   // (... or add some, which are shown too)
        shadow::root<0>(roots, e.first);
        shadow::root<1>(roots, e.second);
        if (!first)
            out += ", ";
        if (!detail::add_repr(out, e.first))
            break;
        out += ": ";
        if (!detail::add_repr(out, e.second))
            break;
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
            if (!detail::add_repr(out, x.first))
                break;
            out += ", ";
            if (!detail::add_repr(out, x.second))
                break;
            out += ")";
        } else if (!detail::add_repr(out, x)) {
            break;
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
struct SetObject : ContainerObject {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::SetTable<T> table;   // (the first member: detail::container_of)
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
        for (const T& item : items) {
            add(item);
            if (raised()) [[unlikely]]
                break;
        }
    }

    Int size() const
    {
        const Locked hold(o_);
        return Int::of_size(static_cast<std::size_t>(o_->table.used));
    }
    // (Each of these is one operation under the set's lock, in a program with threads:
    // SetTable::locked lets it go while a key's own __eq__ runs.)
    SNAKEHEAD_INLINE bool contains(const T& item) const
    {
        if constexpr (atomic_operations) {
            bool found = false;
            o_->table.locked(item, [&](const typename detail::SetTable<T>::Seek& s, std::int64_t) { found = s.what == s.Found; });
            return found;
        } else {
            return o_->table.find(item) >= 0;
        }
    }
    SNAKEHEAD_INLINE void add(T item) const
    {
        if constexpr (atomic_operations) {
            (void)stored(o_, item);   // (published before the lock is taken)
            o_->table.locked(item, [&](const typename detail::SetTable<T>::Seek& s, std::int64_t h) {
                if (s.what == s.Free) {
                    if constexpr (!detail::plain_key<T>)
                        (void)stored(o_, item);   // (its __eq__ may have shared the set)
                    o_->table.add_at(s, item, h);
                }
            }, true);
        } else {
            o_->table.add(item);
        }
    }

    // s.remove(item): a KeyError when absent
    SNAKEHEAD_INLINE void remove(const T& item) const
    {
        if (!take_out(item) && !o_->table.failed()) [[unlikely]]
            detail::raise_key_of(item);
    }

    SNAKEHEAD_INLINE void discard(const T& item) const
    {
        (void)take_out(item);
    }
    // ... and whether it was there
    bool discarded(const T& item) const { return take_out(item); }

    void clear() const
    {
        const LockedWrite hold(o_);
        o_->table.clear();
    }

    // dynamic code's s.pop() (typed code has none): the element, or nothing where there is none
    std::optional<T> pop_found() const
    {
        const LockedWrite hold(o_);
        return o_->table.used == 0 ? std::nullopt : std::optional<T>(o_->table.pop());
    }
    // other's table in the place of this one, slot for slot
    void become(const set& other) const
    {
        change(other, [](detail::SetTable<T>& mine, const detail::SetTable<T>& now) { mine.become(now); });
    }

    // ... if this one is still as `was`, a copy of it (stable), slot for slot; false: it is not, and stays as it is
    bool become(const set& was, const set& other) const
    {
        const set from = other.stable();
        from.o_->table.each([&](const T& item, std::int64_t) { return (void)stored(o_, item), true; });
        const LockedWrite hold(o_);
        const auto &mine = o_->table, &then = was.o_->table;
        if (mine.mask() != then.mask() || mine.used != then.used || mine.fill != then.fill)
            return false;
        for (std::size_t i = 0; i < mine.slots.size(); i++) {
            const auto &a = mine.slots[i], &b = then.slots[i];
            if (a.live() != b.live() || (a.at == mine.dummy) != (b.at == then.dummy)
                || (a.live() && (a.hash != b.hash || std::memcmp(static_cast<const void*>(&mine.entries[a.position()].key), static_cast<const void*>(&then.entries[b.position()].key), sizeof(T)) != 0)))
                return false;
        }
        o_->table.become(from.o_->table);
        return true;
    }

    // its items as they lie in it (a set of a thread pool's Futures, whose order says nothing in CPython either)
    list<T> items() const
    {
        std::vector<T> found;
        each_([&](const T& item) { found.push_back(item); });
        list<T> out;
        for (const T& item : found)
            out.append(item);
        return out;
    }

    // sorted(s): the one way to walk a set
    list<T> sorted() const
    {
        std::vector<T> items;
        each_([&](const T& item) { items.push_back(item); });
        list<T> out;
        for (const T& item : items)
            out.append(item);
        out.sort();   // (CPython's sort: a float that is no number is in no order with the others, which std::sort may not be given)
        return out;
    }

    // a | b, a & b, a ^ b, a - b: new sets, made as CPython makes them (their order is its)
    friend set operator|(const set& a, const set& b)
    {
        const Unrooted held(detail::SetTable<T>::runs_code);   // (the copies, while a key's __eq__ runs)
        const auto [x, y] = stable(a, b);
        set out;
        if (a.o_ == b.o_)
            out.o_->table.merge(x.o_->table);
        else
            out.o_->table.union_of(x.o_->table, y.o_->table);
        return out;
    }
    friend set operator&(const set& a, const set& b)
    {
        const Unrooted held(detail::SetTable<T>::runs_code);
        const auto [x, y] = stable(a, b);
        set out;
        out.o_->table.intersection(x.o_->table, y.o_->table);
        return out;
    }
    friend set operator^(const set& a, const set& b)
    {
        const Unrooted held(detail::SetTable<T>::runs_code);
        const auto [x, y] = stable(a, b);
        set out;
        out.o_->table.merge(y.o_->table);
        out.o_->table.symmetric_difference_update(x.o_->table);
        return out;
    }
    friend set operator-(const set& a, const set& b)
    {
        const Unrooted held(detail::SetTable<T>::runs_code);
        const auto [x, y] = stable(a, b);
        set out;
        out.o_->table.difference(x.o_->table, y.o_->table);
        return out;
    }

    // each element in other too (== of two sets, with their sizes)
    bool within(const set& other) const
    {
        const Unrooted held(detail::SetTable<T>::runs_code);
        const auto [x, y] = stable(*this, other);
        return x.o_->table.within(y.o_->table);
    }

    // This set, or, when another thread may change it, a copy as it is now (list::stable), slot for
    // slot. (The caller keeps the copy in a frame while the program's code runs.) A set whose elements
    // have an __eq__ of the program's is copied always: that code may give it to another thread
    // in the middle of what the copy is for.
    static constexpr bool shares_itself = !detail::plain_key<T>;
    set stable() const
    {
        if constexpr (atomic_operations)
            if (shares_itself || detail::shared_for_read(o_)) [[unlikely]] {
                set out;
                const Locked hold(o_);
                out.o_->table.become(o_->table);
                return out;
            }
        return *this;
    }
    // Two sets as they are at one moment.
    static std::pair<set, set> stable(const set& a, const set& b)
    {
        if constexpr (atomic_operations)
            if (shares_itself || detail::shared_for_read(a.o_) || detail::shared_for_read(b.o_)) [[unlikely]] {
                set x, y;
                const LockedPair hold(a.o_, b.o_);
                x.o_->table.become(a.o_->table);
                y.o_->table.become(b.o_->table);
                return {x, y};
            }
        return {a, b};
    }

    // each element, in the table's order
    template <class F>
    void each_(F&& f) const
    {
        const set from = stable();
        const shadow::Kept<set> kept(from);
        from.o_->table.each([&](const T& item, std::int64_t) { return f(item), !raised(); });
    }

    // a == b (a dataclass's field): the same elements, which compare by their keys
    friend bool operator==(const set& a, const set& b)
    {
        const auto [x, y] = stable(a, b);
        return x.size() == y.size() && x.within(y);
    }

    // s |= b, s &= b, s ^= b, s -= b: the set itself changes (an alias sees it); b may be s
    // (CPython's update, intersection_update, symmetric_difference_update, difference_update)
    const set& operator|=(const set& b) const
    {
        change(b, [](detail::SetTable<T>& mine, const detail::SetTable<T>& other) { mine.merge(other); });
        return *this;
    }
    // CPython builds the intersection, then replaces the contents with it: the set is unchanged
    // where a comparison raises while it is built
    const set& operator&=(const set& b) const
    {
        change(b, [](detail::SetTable<T>& mine, const detail::SetTable<T>& other) {
            const set out;
            out.o_->table.intersection(mine, other);
            if (!mine.failed())
                mine.become(out.o_->table);
        });
        return *this;
    }
    const set& operator^=(const set& b) const
    {
        change(b, [](detail::SetTable<T>& mine, const detail::SetTable<T>& other) { mine.symmetric_difference_update(other); });
        return *this;
    }
    const set& operator-=(const set& b) const
    {
        change(b, [](detail::SetTable<T>& mine, const detail::SetTable<T>& other) { mine.difference_update(other); });
        return *this;
    }

    void trace_fields(Tracer& t) const { t.edge(o_); }

    // Its heap object, and a set of one (a global before its initialisation is null)
    SetObject<T>* object() const { return o_; }
    static constexpr set of_object(SetObject<T>* o) { return set(o, detail::Adopt{}); }

private:
    bool take_out(const T& item) const
    {
        if constexpr (atomic_operations) {
            bool found = false;
            o_->table.locked(item, [&](const typename detail::SetTable<T>::Seek& s, std::int64_t) {
                found = s.what == s.Found;
                if (found)
                    o_->table.discard_at(s.slot);
            });
            return found;
        } else {
            return o_->table.discard(item);
        }
    }

    // op(this set's table, b's): the whole of an operation in place. Of a set that another thread
    // may change it is one operation (T7): under the two sets' locks; or, where comparing two
    // keys runs the program's code, made on a copy, which takes the table's place unless
    // another thread changed that meanwhile (then again, on what it is now).
    template <class Op>
    void change(const set& b, Op op) const
    {
        const Unrooted held(detail::SetTable<T>::runs_code);
        if constexpr (atomic_operations) {
            if constexpr (detail::plain_key<T>) {
                if (detail::shared_now(o_)) [[unlikely]] {
                    if (!detail::shared_now(b.o_))   // (what comes into this set, published)
                        b.o_->table.each([&](const T& item, std::int64_t) { return (void)stored(o_, item), true; });
                    const LockedPairWrite hold(o_, b.o_);
                    op(o_->table, b.o_->table);
                    return;
                }
            } else {
                for (;;) {
                    set copy;
                    std::uint64_t seen;
                    {
                        const Locked hold(o_);
                        seen = o_->table.version;
                        copy.o_->table.become(o_->table);
                    }
                    const set other = b.o_ == o_ ? copy : b.stable();
                    op(copy.o_->table, other.o_->table);
                    copy.o_->table.each([&](const T& item, std::int64_t) { return (void)stored(o_, item), true; });
                    const LockedWrite hold(o_);
                    if (o_->table.version != seen)
                        continue;
                    o_->table.become(copy.o_->table);   // (as far as it came, with an exception pending)
                    return;
                }
            }
        }
        op(o_->table, b.stable().o_->table);   // (b may be another thread's too)
    }

    constexpr set(SetObject<T>* o, detail::Adopt) : o_(o) {}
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
    const detail::text_guard<T> guard(s.object());
    if (guard.running())
        return "set(...)";
    std::string out = "{";
    bool first = true, whole = true;
    s.each_([&](const T& item) {
        if (!whole) [[unlikely]]
            return;
        out += first ? "" : ", ";
        whole = detail::add_repr(out, item);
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
    const auto append = [&](std::string& to, char32_t c) {
        const Int code = static_cast<std::int64_t>(c);
        if (!table.contains(code))
            return append_code_point(to, c), true;
        return append_translated(to, table[code]);
    };
    return translate_text(out, s, append);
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
        return raise_kind(FaultKind::ValueError, "character mapping must be in range(0x110000)"), str();
    return str(std::move(out));
}

// str.maketrans(x, y): each code point of x to the one of y at its place
SNAKEHEAD_INLINE dict<Int, Int> str_maketrans(const str& x, const str& y)
{
    if (x.size() != y.size()) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "the first two maketrans arguments must have equal length"), dict<Int, Int>();
    return detail::maketrans_points<Int>(x, y);
}

// str.maketrans(x, y, z): and each code point of z to None
SNAKEHEAD_INLINE dict<Int, std::variant<Int, std::monostate>> str_maketrans(const str& x, const str& y, const str& z)
{
    if (x.size() != y.size()) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "the first two maketrans arguments must have equal length"), dict<Int, std::variant<Int, std::monostate>>();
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
        raise_kind(FaultKind::ValueError, "string keys in translatetable must be of length 1");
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
// The same of two items of a container (or of a dict's values), where one nan equals itself, in a union or beside a None
// too; py_eq of two floats is their ==.
template <class T>
bool item_eq(const T& a, const T& b);

template <class K, class V>
bool dict_items<K, V>::contains(const std::pair<K, V>& kv) const
{
    if constexpr (atomic_operations) {
        std::optional<V> v;
        o_->table.template locked<Locked>(kv.first, [&](std::int64_t at, std::uint64_t) {
            if (at >= 0)
                v = o_->table.entries[static_cast<std::size_t>(at)].value;
        });
        if (!v)
            return false;
        const shadow::Kept<V> kept(*v);
        return item_eq(*v, kv.second);
    }
    const std::int64_t at = o_->table.find(kv.first);
    return at >= 0 && item_eq(o_->table.entries[static_cast<std::size_t>(at)].value, kv.second);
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

// The values of a Protocol are compared as the objects they were made from: two values of one object are not one
// (each store as a Protocol makes a wrapper).
template <class T>
bool objects_eq(T* a, T* b);
namespace detail {
template <class T>
concept protocol_value = requires(const T* p, Object* o) { p->snk_equal_(o, false); };
template <class T>
concept object_has_eq = requires(T* x) { x->eq_(x); } || requires(T* x) { x->eq_(box(x)); } || host_has_eq<T>;
}  // namespace detail
// What the __eq__ of obj's class says of obj and the object y, 1 or 0 (obj the right operand where `right`); -1 where
// it has none, or one that does not take y.
template <class T>
int object_equal(T* obj, Object* y, bool right)
{
    if constexpr (detail::protocol_value<T>) {
        return obj->snk_equal_(y, right);
    } else if constexpr (detail::object_has_eq<T>) {
        if (y == nullptr || is<T>(y)) {
            T* const other = static_cast<T*>(y);
            return right ? objects_eq(other, obj) : objects_eq(obj, other);
        }
        if constexpr (!requires { obj->eq_(obj); } && requires { obj->eq_(box(obj)); }) {   // (it takes any object)
            Asking asking;
            const bool same = obj->eq_(box_object(descriptor_of(y), static_cast<std::conditional_t<true, Object, T>*>(y)));
            return asking.no() ? -1 : same;
        }
    }
    return -1;
}
template <class T>
bool protocol_values_eq(T* a, T* b)
{
    Object *const x = proto_object(a), *const y = proto_object(b);
    if (x == y)
        return true;
    if (x != nullptr)
        if (const int said = a->snk_equal_(y, false); said >= 0)
            return said != 0;
    return y != nullptr && b->snk_equal_(x, true) > 0;
}

// a == b of two objects, or None: the class's __eq__, asked of one object and itself too. (A container, a tuple among
// them, asks whether the two are one object first: py_eq.)
template <class T>
bool objects_eq(T* a, T* b)
{
    if constexpr (detail::protocol_value<T>)
        return protocol_values_eq(a, b);
    if (a == nullptr && b == nullptr)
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
            return x == y;
    };
    // b's method first where its class is a proper subclass of a's, in a class with subclasses
    // and an __eq__ of its own (the compiler marks it: Decls.reflects_marker). The
    // containers pass the stored element as a, as CPython compares.
    if constexpr (requires { T::snk_eq_declines_; })
        return asked<false>(a, b, eq);
    else if constexpr (requires { T::snk_reflects_eq_; })
        if (reflected_first(a, b))
            return eq(b, a);
    return eq(a, b);
}

template <class T>
bool objects_eq(const member<T>& a, const member<T>& b)
{
    return objects_eq(static_cast<T*>(a), static_cast<T*>(b));
}
// (held differently, or of a class and one it derives from: as py_eq below)
template <class A, class B>
    requires (!std::is_same_v<A, B>)
bool objects_eq(const A& a, const B& b)
{
    using X = decltype(detail::raw_object(a));
    using Y = decltype(detail::raw_object(b));
    if constexpr (std::is_convertible_v<X, Y>)
        return objects_eq(static_cast<Y>(detail::raw_object(a)), detail::raw_object(b));
    else
        return objects_eq(detail::raw_object(a), static_cast<X>(detail::raw_object(b)));
}
template <class T>
bool py_eq(T* a, T* b)
{
    return a == b || objects_eq(a, b);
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
bool py_eq(const list<T>& given_a, const list<T>& given_b)
{
    const list<T> a = given_a.template walked<!detail::plain_key<T>>(), b = given_b.template walked<!detail::plain_key<T>>();
    const shadow::Kept<list<T>> kept_a(a), kept_b(b);
    if (a.size() != b.size())
        return false;
    for (std::int64_t i = 0;; i++) {   // (an element's __eq__ may shorten or lengthen either, as CPython)
        const std::optional<T> x = a.at_now(i), y = b.at_now(i);
        if (!x || !y)
            return !x && !y;
        const detail::KeptItem<T> kept_x(*x), kept_y(*y);
        if constexpr (std::is_floating_point_v<T>)
            if (*x == *y) [[likely]]   // (what most pairs are, asked first)
                continue;
        if (!item_eq(*x, *y))
            return false;
    }
}

// a tuple[T, ...] as the list it is (the generic overload would take it as itself, exactly)
template <class T>
bool py_eq(const tuple_of<T>& a, const tuple_of<T>& b)
{
    return py_eq(static_cast<const list<T>&>(a), static_cast<const list<T>&>(b));
}

// < <= > >= of two lists (two tuple[T, ...]s: a tuple_of is a list) as CPython's list_richcompare
// orders them: the first position whose items are not equal decides, by the operator on those
// items; when one list is a prefix of the other, the lengths do.
namespace detail {
enum class ListOrder { Lt, Le, Gt, Ge };
template <class T>
bool list_order(const list<T>& given_a, const list<T>& given_b, ListOrder op)
{
    const list<T> a = given_a.template walked<!detail::plain_key<T>>(), b = given_b.template walked<!detail::plain_key<T>>();
    const shadow::Kept<list<T>> kept_a(a), kept_b(b);
    std::optional<T> at_a, at_b;
    for (std::int64_t i = 0;; ++i) {
        at_a = a.at_now(i);
        at_b = b.at_now(i);
        if (!at_a || !at_b)
            break;
        const KeptItem<T> kept_x(*at_a), kept_y(*at_b);
        if (!item_eq(*at_a, *at_b)) {
            if (!hashes_on<T>()) [[unlikely]]
                return false;
            break;
        }
    }
    if (!at_a || !at_b) {
        const std::int64_t n = a.size().value(), m = b.size().value();
        switch (op) {
        case ListOrder::Lt: return n < m;
        case ListOrder::Le: return n <= m;
        case ListOrder::Gt: return n > m;
        case ListOrder::Ge: return n >= m;
        }
    }
    const T &x = *at_a, &y = *at_b;
    const KeptItem<T> kept_x(x), kept_y(y);
    switch (op) {
    case ListOrder::Lt: return py_lt(x, y);
    case ListOrder::Le: return py_le(x, y);
    case ListOrder::Gt: return py_gt(x, y);
    case ListOrder::Ge: return py_ge(x, y);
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
    // (one step for the other threads, unless a key's or a value's own __eq__ runs, which may change either)
    constexpr bool runs = !detail::plain_key<K> || !detail::plain_key<V>;
    const dict<K, V> a = runs ? given_a : given_a.stable(), b = runs ? given_b : given_b.stable();
    const shadow::Kept<dict<K, V>> kept_a(a), kept_b(b);
    if (a.size() != b.size())
        return false;
    if constexpr (atomic_operations) {   // (an __eq__ may give either to another thread too)
        std::size_t i = 0;
        for (; const auto e = a.entry_from(i); ++i) {
            const detail::KeptItem<K> kept_key(e->key);
            const detail::KeptItem<V> kept_value(e->value);
            const std::optional<V> other = b.value_hashed(e->key, dict<K, V>::kept_hash(*e));
            if (!other)
                return false;
            const detail::KeptItem<V> kept_other(*other);
            if (!item_eq(e->value, *other))
                return false;
        }
        return true;
    }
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
        if (at < 0 || !item_eq(value, V(b.object()->table.entries[static_cast<std::size_t>(at)].value)))
            return false;
    }
    return true;
}

template <class A, class B>
bool py_eq(const std::pair<A, B>& a, const std::pair<A, B>& b)
{
    return item_eq(a.first, b.first) && item_eq(a.second, b.second);
}

template <class... Ts>
bool py_eq(const std::tuple<Ts...>& a, const std::tuple<Ts...>& b)
{
    return [&]<std::size_t... I>(std::index_sequence<I...>) {
        return (item_eq(std::get<I>(a), std::get<I>(b)) && ...);
    }(std::index_sequence_for<Ts...>{});
}

// x in (a, b) of a tuple whose items are of one type, compared by == as CPython's tuple
// containment is. The item type is not deduced from x, so that an int literal or a C string
// converts to the tuple's item type, as a list's contains() takes it.
template <class A>
bool py_contains(const std::pair<A, A>& t, std::type_identity_t<A> x)
{
    return item_eq(t.first, x) || (detail::hashes_on<A>() && item_eq(t.second, x));
}

template <class A, class... Ts>
bool py_contains(const std::tuple<A, Ts...>& t, std::type_identity_t<A> x)
{
    return std::apply([&](const auto&... e) { return (false || ... || (detail::hashes_on<A>() && item_eq(e, x))); }, t);
}

// sets: the same size, and each element of one in the other (by its hash and equality)
template <class T>
bool py_eq(const set<T>& a, const set<T>& b)
{
    if (a.size() != b.size())
        return false;
    return a.within(b);
}

// a union (a dataclass's field, a list's item): the same member, holding equal values; two objects of
// one family's classes; an int or a bool and a float, or bytes and a bytearray, that are equal (the
// checker takes only other unions no value of one member of which equals a value of another)
namespace detail {
template <class X, class Y, class... Ts>
bool equal_across(const std::variant<Ts...>& a, const std::variant<Ts...>& b)
{
    if constexpr ((std::is_same_v<Ts, X> || ...) && (std::is_same_v<Ts, Y> || ...)) {
        if (const X* x = std::get_if<X>(&a))
            if (const Y* y = std::get_if<Y>(&b)) {
                if constexpr (std::is_same_v<X, bool>)
                    return *y == (*x ? 1.0 : 0.0);
                else
                    return *x == *y;
            }
    }
    return false;
}
}  // namespace detail
template <class... Ts>
bool py_eq(const std::variant<Ts...>& a, const std::variant<Ts...>& b)
{
    if (a.index() != b.index())
        return detail::of_family(a, b, [](auto* x, auto* y) { return py_eq(x, y); })
               || detail::equal_across<Int, double>(a, b) || detail::equal_across<Int, double>(b, a)
               || detail::equal_across<bool, double>(a, b) || detail::equal_across<bool, double>(b, a)
               || detail::equal_across<bytes, bytearray>(a, b) || detail::equal_across<bytes, bytearray>(b, a);
    return std::visit([&](const auto& x) -> bool {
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

template <class T>
bool param_same(const T& a, const T& b)
{
    return py_eq(a, b);
}

template <class T>
bool item_eq(const T& a, const T& b)
{
    if constexpr (std::is_floating_point_v<T>)
        return detail::same_float(a, b);
    else if constexpr (std::is_same_v<T, std::optional<double>>)
        return a && b ? detail::same_float(*a, *b) : a.has_value() == b.has_value();
    else if constexpr (detail::union_with_float<T>) {
        const double *x = std::get_if<double>(&a), *y = std::get_if<double>(&b);
        return x != nullptr && y != nullptr ? detail::same_float(*x, *y) : py_eq(a, b);
    } else
        return py_eq(a, b);
}

namespace detail {
// The first position from i on whose element equals x, or -1. The element is kept while its __eq__ runs,
// which may give the list to another thread.
template <class T>
std::int64_t first_equal(const list<T>& xs, std::int64_t i, const T& x)
{
    for (;; ++i) {
        const std::optional<T> at = xs.at_now(i);
        if (!at)
            return -1;
        const KeptItem<T> kept(*at);
        const bool same = item_eq(*at, x);
        if (!hashes_on<T>()) [[unlikely]]   // (its __eq__ raised)
            return -1;
        if (same)
            return i;
    }
}
}  // namespace detail

// `x in xs`, xs.index(x), xs.count(x) and xs.remove(x) where the elements compare by their
// __eq__ (dataclasses); x as the elements' type (a literal None: nullptr)
// x in {1, 3}, {"a": 1, "b": 2}[x] and get(x), whose constants the compiler gives in turn (opt/literals.ml): x is compared
// with each key, and no container is made. K: an Int, a str or a double; the constants as the generated code writes them.
namespace detail {
template <class C>
struct LiteralValue {
    using type = std::conditional_t<std::is_same_v<C, bool> || std::is_same_v<C, double> || std::is_same_v<C, Int>, C, Int>;
};
template <std::size_t N>
struct LiteralValue<char[N]> {
    using type = str;
};
template <>
struct LiteralValue<str> {
    using type = str;
};
// What is looked for: a literal as the str it is (two arrays of chars would be compared by their addresses)
template <class K>
SNAKEHEAD_INLINE const K& literal_sought(const K& x) { return x; }
template <std::size_t N>
SNAKEHEAD_INLINE str literal_sought(const char (&x)[N]) { return str(x); }
// (of the constants K, V, K, V...: what the values are)
template <class... C>
using literal_value = typename LiteralValue<std::remove_cvref_t<std::tuple_element_t<1, std::tuple<const C&...>>>>::type;
// out: the value beside the key x; false where there is none
template <class T, class K, class C, class V, class... More>
SNAKEHEAD_INLINE bool literal_found(const K& x, T& out, const C& key, const V& value, const More&... more)
{
    if (x == key) {
        out = T(value);
        return true;
    }
    if constexpr (sizeof...(More) != 0)
        return literal_found(x, out, more...);
    else
        return false;
}
}  // namespace detail
template <class K, class... C>
bool in_literals(const K& given, const C&... keys)
{
    const auto& x = detail::literal_sought(given);
    return (... || (x == keys));
}
template <class K, class... C>
SNAKEHEAD_RAISES auto literal_item(const K& given, const C&... entries) -> detail::literal_value<C...>
{
    const auto& x = detail::literal_sought(given);
    detail::literal_value<C...> out{};
    if (!detail::literal_found(x, out, entries...)) [[unlikely]]
        detail::raise_key_of(typename detail::LiteralValue<std::remove_cvref_t<decltype(x)>>::type(x));
    return out;
}
template <class K, class T, class... C>
auto literal_get(const K& given, const T& otherwise, const C&... entries) -> detail::literal_value<C...>
{
    const auto& x = detail::literal_sought(given);
    detail::literal_value<C...> out{};
    return detail::literal_found(x, out, entries...) ? out : detail::literal_value<C...>(otherwise);
}
template <class K, class... C>
auto literal_get_or_none(const K& given, const C&... entries) -> Optional<detail::literal_value<C...>>
{
    using V = detail::literal_value<C...>;
    const auto& x = detail::literal_sought(given);
    V out{};
    return detail::literal_found(x, out, entries...) ? some_of<V>(out) : none_of<V>();
}

template <class T>
bool py_contains(const list<T>& given, const std::type_identity_t<T>& x)
{
    const list<T> xs = given.template walked<!detail::plain_key<T>>();
    const shadow::Kept<list<T>> kept(xs);
    return detail::first_equal(xs, 0, x) >= 0;
}

template <class T>
SNAKEHEAD_INLINE Int py_index(const list<T>& given, const std::type_identity_t<T>& x)
{
    const list<T> xs = given.template walked<!detail::plain_key<T>>();
    const shadow::Kept<list<T>> kept(xs);
    const std::int64_t i = detail::first_equal(xs, 0, x);
    if (i < 0 && !raised()) [[unlikely]]   // (an __eq__ may have raised)
        raise_kind(FaultKind::ValueError, "list.index(x): x not in list");
    return Int::fit(i);
}

template <class T>
Int py_count(const list<T>& given, const std::type_identity_t<T>& x)
{
    const list<T> xs = given.template walked<!detail::plain_key<T>>();
    const shadow::Kept<list<T>> kept(xs);
    std::int64_t n = 0;
    for (std::int64_t i = 0; (i = detail::first_equal(xs, i, x)) >= 0; i++)
        ++n;
    return Int::fit(n);
}

template <class T>
SNAKEHEAD_INLINE void py_remove(const list<T>& xs, const std::type_identity_t<T>& x)
{
    if constexpr (atomic_operations) {
        const shadow::Kept<list<T>> kept_list(xs);
        for (bool again = true; again;) {
            const list<T> now = xs.stable();
            const shadow::Kept<list<T>> kept(now);
            again = false;
            if (now.object() == xs.object()) {
                // (one thread's list: its __eq__ may have changed it, and what is at the place goes then, as CPython's list.remove does)
                if (const std::int64_t i = detail::first_equal(now, 0, x); i >= 0)
                    return xs.erase_at(i);
                break;
            }
            for (std::int64_t i = 0; !again && detail::hashes_on<T>(); i++) {
                const std::optional<T> at = now.at_now(i);
                if (!at)
                    break;
                // (an element that is gone meanwhile, by another thread or by an __eq__ of this walk, is not asked: CPython's walk does not see it)
                if constexpr (!detail::plain_key<T>)
                    if (!xs.has_same(i, now.slots()[i]))
                        continue;
                const detail::KeptItem<T> kept_item(*at);
                if (!item_eq(*at, x) || !detail::hashes_on<T>())
                    continue;
                if (xs.erase_same(i, now.slots()[i]))
                    return;
                again = true;   // (another thread took it out: looked for again)
            }
        }
    } else {
        for (std::int64_t i = 0; i < xs.size().value() && detail::hashes_on<T>(); i++)
            if (item_eq(xs.unchecked(i), x) && detail::hashes_on<T>())
                return xs.erase_at(i);
    }
    if (!raised())
        raise_kind(FaultKind::ValueError, "list.remove(x): x not in list");
}

// A u64 where a container of ints compares it (`m in xs`, d[m], d.get(m, v), xs.count(m),
// s.discard(m)): looked up as the int that it is. Where an int is a word (int in [build]), one that no int holds equals none, so the
// result is that of a missing key or element, as CPython gives; with an int of 32 bits an i64 and a u32 too.
namespace detail {
template <class M>
SNAKEHEAD_INLINE constexpr bool int_holds(M m)
{
#if SNAKEHEAD_BIGINT
    (void)m;
    return true;
#else
    if constexpr (std::is_unsigned_v<M>)
        return m <= static_cast<std::uint64_t>(word_max);
    else
        return word_holds(static_cast<std::int64_t>(m));
#endif
}
template <class M>
SNAKEHEAD_INLINE Int int_of(M m)   // (one that an int holds)
{
    if constexpr (std::is_unsigned_v<M>)
        return Int::from_u64(m);
    else
        return Int(static_cast<std::int64_t>(m));
}
template <class M>
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_key_u64(M m)   // (one no int holds)
{
    const std::string text = std::to_string(m);
    raise_key_with_text(text.data(), text.size(), key_args(str(std::string_view(text))));
}
}  // namespace detail

template <class C, class M>
SNAKEHEAD_INLINE bool contains_u64(const C& c, M m)
{
    if constexpr (requires { c.contains(Int(0)); })
        return detail::int_holds(m) && c.contains(detail::int_of(m));
    else   // (a tuple)
        return detail::int_holds(m) && py_contains(c, detail::int_of(m));
}
template <class T, class M>
SNAKEHEAD_INLINE Int count_u64(const list<T>& xs, M m)
{
    return detail::int_holds(m) ? xs.count(detail::int_of(m)) : Int(0);
}
template <class T, class M>
SNAKEHEAD_INLINE Int index_u64(const list<T>& xs, M m)
{
    if (!detail::int_holds(m)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "list.index(x): x not in list"), Int(0);
    return xs.index(detail::int_of(m));
}
template <class T, class M>
SNAKEHEAD_INLINE void remove_u64(const list<T>& xs, M m)
{
    if (!detail::int_holds(m)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "list.remove(x): x not in list");
    xs.remove(detail::int_of(m));
}
template <class T, class M>
SNAKEHEAD_INLINE void remove_u64(const set<T>& s, M m)
{
    if (!detail::int_holds(m)) [[unlikely]]
        return detail::raise_key_u64(m);
    s.remove(detail::int_of(m));
}
template <class T, class M>
SNAKEHEAD_INLINE void discard_u64(const set<T>& s, M m)
{
    if (detail::int_holds(m))
        s.discard(detail::int_of(m));
}
template <class K, class V, class M>
SNAKEHEAD_INLINE bool item_u64(const dict<K, V>& d, M m, V& out)   // (dict::item)
{
    if (!detail::int_holds(m)) [[unlikely]] {
        detail::raise_key_u64(m);
        return false;
    }
    return d.item(detail::int_of(m), out);
}
// d[m] = v of a key read as a u64 that d[m] found (an augmented assignment's store)
template <class K, class V, class M>
SNAKEHEAD_INLINE void setitem_u64(const dict<K, V>& d, M m, std::type_identity_t<V> value)
{
    if (!detail::int_holds(m)) [[unlikely]]
        return detail::raise_key_u64(m);
    d.set(detail::int_of(m), std::move(value));
}
template <class K, class V, class M>
SNAKEHEAD_INLINE void delitem_u64(const dict<K, V>& d, M m)
{
    if (!detail::int_holds(m)) [[unlikely]]
        return detail::raise_key_u64(m);
    d.erase(detail::int_of(m));
}
template <class K, class V, class M>
SNAKEHEAD_INLINE V get_u64(const dict<K, V>& d, M m, std::type_identity_t<V> otherwise)
{
    return detail::int_holds(m) ? d.get(detail::int_of(m), std::move(otherwise)) : otherwise;
}
template <class K, class V, class M>
SNAKEHEAD_INLINE V pop_u64(const dict<K, V>& d, M m)
{
    if (!detail::int_holds(m)) [[unlikely]]
        return detail::raise_key_u64(m), unfilled<V>();
    return d.pop(detail::int_of(m));
}
template <class K, class V, class M>
SNAKEHEAD_INLINE V pop_u64(const dict<K, V>& d, M m, std::type_identity_t<V> otherwise)
{
    return detail::int_holds(m) ? d.pop(detail::int_of(m), std::move(otherwise)) : otherwise;
}

}  // namespace snakehead

#include "any.hpp"   // (key_args)
