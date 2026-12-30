// SPDX-License-Identifier: MIT
// runtime_test: threads
// T7 (SPEC.md 5.3): each operation of a container other threads use at the same time, with no
// lock of the program's, is atomic: nothing is lost, torn or freed, and the errors are CPython's.
// Under ThreadSanitizer, no operation races.
#include <cstdio>
#include <cstdlib>

#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"

using namespace snakehead;

namespace {

#define CHECK(x)                                                              \
    do {                                                                      \
        if (!(x)) {                                                           \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x);         \
            std::exit(1);                                                     \
        }                                                                     \
    } while (0)

struct Thread : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Int _started{}, _ident{}, _done{};
    void trace_fields(Tracer&) const {}
};
const GcType Thread::gc_type = heap_type<Thread>();
const Descriptor Thread::descriptor = detail::runtime_descriptor<Thread>("Thread");

// A key whose __hash__ and __eq__ are the program's: they pass safe points.
struct Key : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::int64_t n = 0;
    void trace_fields(Tracer&) const {}
    bool eq_(Key* other)
    {
        SNK_ROOT_SLOTS(ctx(), Key*, Key*);
        shadow::root<0>(snk_roots_, this);
        shadow::root<1>(snk_roots_, other);
        shadow::safe_point();
        return n == other->n;
    }
};
const GcType Key::gc_type = heap_type<Key>();
const Descriptor Key::descriptor = detail::runtime_descriptor<Key>("Key");
std::uint64_t hash_key(Key* k)
{
    shadow::safe_point();
    return static_cast<std::uint64_t>(k->n % 7);   // (many keys of one hash)
}
bool key_equal(Key* a, Key* b) { return a->eq_(b); }

list<Int> numbers = list<Int>::of_object(nullptr);
list<str> texts = list<str>::of_object(nullptr);
dict<str, Int> counts = dict<str, Int>::of_object(nullptr);
dict<Key*, str> keyed = dict<Key*, str>::of_object(nullptr);
set<Int> seen = set<Int>::of_object(nullptr);
bytearray raw = bytearray::of_object(nullptr);
void trace_globals(Tracer& t, void*) noexcept
{
    trace(t, numbers);
    trace(t, texts);
    trace(t, counts);
    trace(t, keyed);
    trace(t, seen);
    trace(t, raw);
}

str name_of(std::int64_t n)
{
    char text[32];
    std::snprintf(text, sizeof text, "a name of %lld", static_cast<long long>(n));
    return str(text);
}

Key* key_of(std::int64_t n)
{
    Key* k = make<Key>();
    k->n = n;
    return k;
}

void work(std::int64_t id, int rounds)
{
    SNK_ROOT_SLOTS(ctx(), Key*, str, dict<str, Int>);
    for (int i = 0; i < rounds; ++i) {
        numbers.append(id * 1000 + i);
        texts.append(name_of(i % 50));
        const str t = shadow::root<1>(snk_roots_, texts[i % 5]);
        CHECK(t.view().substr(0, 10) == "a name of ");
        numbers.set(0, id);
        // d[k] = v and its removal; the count of a key is changed by its own operation alone
        const str own = shadow::root<1>(snk_roots_, name_of(id * 100 + i % 20));
        counts.set(own, i);
        CHECK(counts[own] == i);
        if (i % 3 == 0)
            CHECK(counts.pop(own) == i);
        counts.update(str("total"), aug_add{}, 1);
        shadow::safe_point();
        // the program's own __eq__, with stops inside it
        Key* k = shadow::root<0>(snk_roots_, key_of(id * 100 + i % 30));
        // (the value is in this frame while __eq__ runs, as generated code has it)
        keyed.set(k, shadow::root<1>(snk_roots_, name_of(k->n)));
        // (read before the name to compare with is made: C++ leaves the order of =='s sides open, and a
        // stop inside __eq__ would free a str that only this expression holds)
        const str got = shadow::root<1>(snk_roots_, keyed[k]);
        CHECK(got.view() == name_of(k->n).view());
        if (i % 4 == 0)
            keyed.erase(k);
        CHECK(keyed.contains(k) == (i % 4 != 0));
        seen.add(i % 100);
        seen.discard(i % 77 + 100);
        raw.append(id);
        CHECK(raw[0].value() < 10);
        shadow::safe_point();
        if (i % 50 == 0) {
            // whole-container reads: a copy as it was at one moment
            const dict<str, Int> d = shadow::root<2>(snk_roots_, counts.copy());
            std::int64_t n = 0;
            for (auto [key, value] : d.items()) {
                CHECK(key.view().size() >= 5);
                ++n;
            }
            CHECK(d.size() == n);
            CHECK(len(seen.sorted()) <= 200);
            (void)py_eq(texts, texts);   // (two moments: equal or not)
            (void)to_text(counts);
            (void)raw.copy();
            shadow::safe_point();
        }
        if (i % 40 == 7) {
            // CPython's RuntimeError, or the whole of it
            const bool faulted = guarded_call([] {
                std::int64_t n = 0;
                for (auto key : counts)
                    n += static_cast<std::int64_t>(key.view().size());
                (void)n;
            });
            if (faulted)
                CHECK(descriptor_of(fault_exception()) == &RuntimeError::descriptor);
        }
    }
}

// A fatal error under an object's lock lets go of it, of both of a pair: this thread takes them again.
void fatal_under_a_lock()
{
    for (int i = 0; i < 3; ++i) {
        CHECK(guarded_call([] {
            const Locked hold(numbers.object());
            CHECK(hold.taken());
            fatal(Fatal::memory, "under the lock (test)");
        }));
        ctx().stopped = Fatal::none;   // (restart() is for script depth 0)
        CHECK(guarded_call([] {
            const LockedPair hold(texts.object(), numbers.object());
            fatal(Fatal::memory, "under two locks (test)");
        }));
        ctx().stopped = Fatal::none;
        CHECK(snakehead::detail::held_locks == nullptr);
        numbers.append(i);
        CHECK(numbers.pop() == i);
        CHECK(len(texts) == 5);
    }
}

struct Work {
    std::int64_t id;
    int rounds;
    void operator()() const { work(id, rounds); }
    void trace_fields(Tracer&) const {}
};

void body()
{
    snakehead::add_module_roots(&trace_globals, nullptr);
    snakehead::begin_sharing();   // (its threads are its own, not started by threading)
    numbers = stored_global<list<Int>>(list<Int>());
    texts = stored_global<list<str>>(list<str>());
    counts = stored_global<dict<str, Int>>(dict<str, Int>());
    keyed = stored_global<dict<Key*, str>>(dict<Key*, str>());
    seen = stored_global<set<Int>>(set<Int>());
    raw = stored_global<bytearray>(bytearray());
    snakehead::gc::SharedSettings s = snakehead::gc::shared_settings();
    s.floor_bytes = 128 * 1024;
    snakehead::gc::set_shared_settings(s);
    numbers.append(0);
    for (int i = 0; i < 5; ++i)
        texts.append(name_of(i));
    counts.set(str("total"), 0);
    raw.append(1);
    fatal_under_a_lock();
    constexpr int threads_ = 4, rounds = 1200;
    {
        SNK_ROOT_SLOTS(ctx(), list<Thread*>);
        list<Thread*> ts = shadow::root<0>(snk_roots_, list<Thread*>());
        for (int i = 0; i < threads_; ++i) {
            Thread* t = make<Thread>();
            threading::thread_start(t, str("work"), Work{i + 1, rounds});
            ts.append(t);
        }
        for (int i = 0; i < threads_; ++i)
            CHECK(threading::thread_join(ts[i], -1));
    }
    CHECK(len(numbers) == 1 + threads_ * rounds);
    CHECK(len(texts) == 5 + threads_ * rounds);
    CHECK(raw.size() == 1 + threads_ * rounds);
    CHECK(counts[str("total")] == threads_ * rounds);
    CHECK(len(seen) == 100);
    for (auto [key, value] : keyed.items())
        CHECK(value.view() == name_of(key->n).view());
    CHECK(snakehead::gc::shared_stats().violations == 0);
    CHECK(threading::pause_stats().stops > 0);
}

}  // namespace

int main(int argc, char** argv)
{
    const int status = run_main(&body, argc, argv);
    std::printf("threads_atomic: %llu stops\n", static_cast<unsigned long long>(threading::pause_stats().stops));
    return status;
}
