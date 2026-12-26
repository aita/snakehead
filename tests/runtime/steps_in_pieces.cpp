// The collector's steps of a given time (snakehead::collect_within): a large dict, set and list traced
// over many steps while they change (entries moved down as a table is made anew, a list cut short), nothing
// reached is freed; and a large list of ints takes more than one step. The bound on what a
// program allocates before a collection ends (collect_paced).
// (runtime_test: not gc-mini: its collections are whole.)
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <map>
#include <string>
#include <vector>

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

int freed = 0;
struct Node : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::int64_t value = 0;
    void trace_fields(Tracer&) const {}
};
void count_freed(Object* o) noexcept
{
    static_cast<Node*>(o)->value = -1;
    ++freed;
}
const GcType Node::gc_type = heap_type<Node, &count_freed>();
const Descriptor Node::descriptor = detail::runtime_descriptor<Node>("Node");
// (a key by its value, as a class with an __eq__ and a __hash__ is)
std::uint64_t hash_key(Node* n) { return snakehead::hash_key(Int(n->value)); }
bool key_equal(Node* a, Node* b) { return a->value == b->value; }

Node* node(std::int64_t v)
{
    Node* n = make<Node>();
    n->value = v;
    return n;
}

std::uint32_t seed = 1;
std::int64_t random_below(std::int64_t n)
{
    seed = seed * 1103515245u + 12345u;
    return static_cast<std::int64_t>((seed >> 8) % static_cast<std::uint32_t>(n));
}

// Two slices, whatever the machine's clock: this one moves on by a microsecond each time it is read.
std::int64_t ticks = 0, tick = 1000;
std::int64_t read_ticks(void* at) noexcept { return *static_cast<std::int64_t*>(at) += tick; }
void step() { CHECK(collect_within(2000)); }

void a_dict()
{
    Handle<dict<Int, Node*>> d{dict<Int, Node*>()};
    std::map<std::int64_t, std::int64_t> model;
    std::int64_t next = 0;
    for (; next < 6000; ++next) {
        d.get().set(next, node(next));
        model[next] = next;
    }
    for (int round = 0; round < 40; ++round) {
        for (int i = 0; i < 2500; ++i) {
            if (!snakehead::gc::marking())
                snakehead::gc::request_mark();
            // the oldest go and new ones come: the table is made anew, every entry moved down
            const auto oldest = model.begin();
            d.get().erase(oldest->first);
            model.erase(oldest);
            d.get().set(next, node(next));
            model[next] = next;
            ++next;
            if (i % 8 == 0)
                step();
        }
    }
    CHECK(snakehead::collect());
    CHECK(d.get().size() == static_cast<std::int64_t>(model.size()));
    for (const auto& [k, v] : model)
        CHECK(d.get()[k]->value == v);
}

// A table made anew partway through its trace, the first 60% of its entries dead: those not traced yet move
// down to where the trace has been. Each key is reached by the table alone.
template <class Table, class Enter, class Drop, class Each>
void made_anew(Enter enter, Drop drop, Each each)
{
    for (int round = 0; round < 60; ++round) {
        Handle<Table> t{Table()};
        std::int64_t next = 0;
        const auto enter_one = [&] {
            const Handle<Node*> key{node(next++)};
            enter(t.get(), key.get());
        };
        for (std::int64_t n = 5000 + random_below(6000); n > 0; --n)
            enter_one();
        const std::int64_t first = next * 6 / 10;
        for (std::int64_t i = 0; i < first; ++i) {
            const Handle<Node*> key{node(i)};
            drop(t.get(), key.get());
        }
        CHECK(snakehead::collect());
        snakehead::gc::request_mark();
        for (std::int64_t i = random_below(40); i > 0; --i)
            step();
        for (int i = 0; i < 12000; ++i)
            enter_one();
        CHECK(snakehead::collect());
        std::int64_t seen = 0, sum = 0;
        each(t.get(), [&](Node* n) {
            CHECK(n->value >= first && n->value < next);
            ++seen;
            sum += n->value;
        });
        CHECK(seen == next - first && sum == (first + next - 1) * seen / 2);
    }
}

void made_anew_each()
{
    made_anew<dict<Int, Node*>>([](auto d, Node* n) { d.set(n->value, n); }, [](auto d, Node* n) { d.erase(n->value); },
                                [](auto d, auto f) { for (Node* n : d.values()) f(n); });
    made_anew<dict<Node*, Node*>>([](auto d, Node* n) { d.set(n, n); }, [](auto d, Node* n) { d.erase(n); },
                                  [](auto d, auto f) { for (Node* n : d) f(n); });
    made_anew<set<Node*>>([](auto s, Node* n) { s.add(n); }, [](auto s, Node* n) { s.remove(n); },
                          [](auto s, auto f) { s.each_(f); });
}

void a_set()
{
    Handle<set<str>> s{set<str>()};
    std::vector<std::int64_t> held;
    const auto name = [](std::int64_t n) { return str(("the name of " + std::to_string(n)).c_str()); };
    std::int64_t next = 0;
    std::size_t first = 0;
    for (; next < 4000; ++next) {
        s.get().add(name(next));
        held.push_back(next);
    }
    for (int round = 0; round < 25; ++round) {
        for (int i = 0; i < 2000; ++i) {
            if (!snakehead::gc::marking())
                snakehead::gc::request_mark();
            s.get().remove(name(held[first++]));
            s.get().add(name(next));
            held.push_back(next++);
            if (i % 8 == 0)
                step();
        }
    }
    CHECK(snakehead::collect());
    CHECK(s.get().size() == static_cast<std::int64_t>(held.size() - first));
    for (std::size_t i = first; i < held.size(); ++i)
        CHECK(s.get().contains(name(held[i])));
}

void a_list()
{
    Handle<list<Node*>> xs{list<Node*>()};
    for (int round = 0; round < 100; ++round) {
        while (xs.get().size() < 20000)
            xs.get().append(node(xs.get().size().value()));
        snakehead::gc::request_mark();
        const std::int64_t steps = random_below(60);
        for (std::int64_t i = 0; i < steps; ++i)
            step();
        // cut short, perhaps before where its trace is, and grown again
        const std::int64_t keep = random_below(20000);
        if (round % 2 == 0)
            xs.get().clear();
        while (xs.get().size() > keep)
            (void)xs.get().pop();
        for (int i = 0; i < 40; ++i) {
            xs.get().append(node(xs.get().size().value()));
            step();
        }
        for (std::int64_t i = 0; i < xs.get().size().value(); ++i)
            CHECK(xs.get()[i]->value == i);
    }
}

// Its elements moved while its trace is partway through it, against a vector with the same changes: one taken out,
// a slice taken out, put in or replaced by a shorter or a longer one, the order turned, sorted.
void a_list_moved()
{
    Handle<list<Node*>> xs{list<Node*>()};
    std::vector<std::int64_t> model;
    std::int64_t next = 0;
    const auto more = [&](std::int64_t n) {
        list<Node*> out;
        for (std::int64_t i = 0; i < n; ++i)
            out.append(node(next++));
        return out;
    };
    int partway = 0;
    for (int round = 0; round < 60; ++round) {
        while (model.size() < 20000) {
            model.push_back(next);
            xs.get().append(node(next++));
        }
        snakehead::gc::request_mark();
        for (std::int64_t i = random_below(60); i > 0; --i)
            step();
        for (int k = 0; k < 30; ++k) {
            const auto n = static_cast<std::int64_t>(model.size());
            const std::int64_t at = random_below(n - 300), out = random_below(200), in = random_below(200);
            const std::size_t place = snakehead::gc::mark_goes_on_from(xs.get().object());
            partway += place != snakehead::gc::trace_done && place > static_cast<std::size_t>(at);
            switch (random_below(round % 8 == 7 ? 6 : 4)) {
            case 0:
                CHECK(xs.get().pop(Int(at))->value == model[static_cast<std::size_t>(at)]);
                model.erase(model.begin() + at);
                break;
            case 1:
                xs.get().erase_slice(Int(at), Int(at + out));
                model.erase(model.begin() + at, model.begin() + at + out);
                break;
            case 2: {
                const std::int64_t first = next;
                xs.get().set_slice(Int(at), Int(at + out), more(in));
                model.erase(model.begin() + at, model.begin() + at + out);
                for (std::int64_t i = 0; i < in; ++i)
                    model.insert(model.begin() + at + i, first + i);
                break;
            }
            case 3:
                xs.get().erase_slice(Int(at + 250), Int(at), Int(-3));
                for (std::int64_t i = at + 250; i > at; i -= 3)
                    model.erase(model.begin() + i);
                break;
            case 4:
                xs.get().reverse();
                std::reverse(model.begin(), model.end());
                break;
            case 5:
                xs.get().sort();   // (by the objects' addresses: the order is taken from the list)
                std::sort(model.begin(), model.end());
                {
                    std::vector<std::int64_t> now;
                    for (Node* x : xs.get())
                        now.push_back(x->value);
                    std::vector<std::int64_t> same = now;
                    std::sort(same.begin(), same.end());
                    CHECK(same == model);
                    model = now;
                }
                break;
            }
            step();
        }
        while (snakehead::gc::marking())
            step();
        CHECK(snakehead::collect());
        CHECK(xs.get().size() == static_cast<std::int64_t>(model.size()));
        for (std::size_t i = 0; i < model.size(); ++i)
            CHECK(xs.get()[Int(static_cast<std::int64_t>(i))]->value == model[i]);
    }
    CHECK(partway > 100);
}

void ints()
{
    Handle<list<Int>> xs{list<Int>()};
    for (int i = 0; i < 1000000; ++i)
        xs.get().append(i);
    CHECK(snakehead::collect());
    snakehead::gc::request_mark();
    int steps = 0;
    do {
        step();
        ++steps;
    } while (snakehead::gc::marking());
    CHECK(steps > 100);   // (not one step of a million elements)
    CHECK(xs.get().size() == 1000000 && xs.get()[999999] == 999999);
}

// A step after each round of a program that allocates `round()`, with a clock that lets a step do
// next to nothing: the cycles end all the same. What the program allocates while a mark and its sweep are
// under way is bounded by what is live and a few rounds, however far a round outruns a step; and from one cycle to the
// next it allocates twice what the cycle found (what is live, and what was made meanwhile) before a mark is due, and that much again.
template <class F>
void bounded(const char* what, F round)
{
    CHECK(snakehead::collect());
    const std::uint64_t live = snakehead::gc::stats().live_bytes;
    const std::uint64_t first = snakehead::gc::stats().collections;
    std::uint64_t seen = first, at = snakehead::gc::allocated_bytes(), most = 0, each = 0;
    std::uint64_t began = 0, meanwhile = 0;   // of the cycle under way (0: none), and the most of any
    for (int i = 0; i < 400; ++i) {
        const std::uint64_t before = snakehead::gc::allocated_bytes();
        round();
        each = std::max(each, snakehead::gc::allocated_bytes() - before);
        CHECK(snakehead::gc::collect_paced(1000) == snakehead::gc::Status::ok);
        const std::uint64_t now = snakehead::gc::allocated_bytes();
        if (!snakehead::gc::marking() && !snakehead::gc::sweeping())
            began = 0;
        else if (began == 0)
            began = now;
        if (began != 0)
            meanwhile = std::max(meanwhile, now - began);
        most = std::max(most, now - at);
        if (snakehead::gc::stats().collections != seen) {
            seen = snakehead::gc::stats().collections;
            at = now;
        }
    }
    if (seen < first + 10 || meanwhile > live + 2 * each || most > 2 * (live + meanwhile + each) + meanwhile + each) {
        std::fprintf(stderr, "%s: %llu collections, %llu bytes allocated in one of them, %llu while it was under way, %llu live, %llu a round\n",
                     what, static_cast<unsigned long long>(seen - first), static_cast<unsigned long long>(most),
                     static_cast<unsigned long long>(meanwhile), static_cast<unsigned long long>(live), static_cast<unsigned long long>(each));
        std::exit(1);
    }
}

void large_rounds()
{
    constexpr int n = 50000;
    Handle<list<Node*>> xs{list<Node*>()};
    Handle<dict<Int, Node*>> d{dict<Int, Node*>()};
    std::string text;
    for (int i = 0; i < n; ++i) {
        xs.get().append(node(i));
        d.get().set(i, xs.get()[i]);
        text += "word" + std::to_string(i) + " ";
    }
    const Handle<str> words{str(text.c_str())};
    bounded("a list copied", [&] { CHECK(xs.get().copy().size() == n); });
    bounded("a dict copied", [&] { CHECK(d.get().copy().size() == n); });
    bounded("a text split", [&] { CHECK(words.get().split().size() == n); });
}

// A long list whose only reference is moved into a frame during the mark: what the mark's last scan of
// the roots reaches is traced in slices too.
struct Link : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    member<Link> next;
    void trace_fields(Tracer& t) const { trace(t, next); }
};
const GcType Link::gc_type = heap_type<Link>();
const Descriptor Link::descriptor = detail::runtime_descriptor<Link>("Link");

void moved_to_a_root()
{
    Handle<Link*> head{make<Link>()};
    for (int i = 0; i < 100000; ++i) {
        Link* l = make<Link>();
        l->next = head.get();
        head = l;
    }
    Handle<Link*> holder{make<Link>()};
    holder.get()->next = head.get();
    head = nullptr;
    CHECK(snakehead::collect());
    snakehead::gc::request_mark();
    step();
    head = static_cast<Link*>(holder.get()->next);
    holder.get()->next = nullptr;
    std::uint32_t most = 0;
    int steps = 0;
    while (snakehead::gc::marking()) {
        const std::int64_t before = ticks;
        step();
        most = std::max(most, static_cast<std::uint32_t>((ticks - before) / 1000));
        ++steps;
    }
    CHECK(steps > 200);   // (about 100,000 objects, 64 a slice)
    CHECK(most < 32);
    CHECK(snakehead::collect());
    int n = 0;
    for (Link* l = head.get(); l != nullptr; l = l->next)
        ++n;
    CHECK(n == 100001);
}

}  // namespace

int main()
{
    snakehead::gc::set_clock(&read_ticks, &ticks);
    tick = 1'000'000'000;
    large_rounds();
    tick = 1000;
    moved_to_a_root();
    a_dict();
    a_set();
    made_anew_each();
    a_list();
    a_list_moved();
    ints();
    CHECK(freed > 100000);
    // under a frame that holds references in no root: nothing is done
    const Unrooted held;
    CHECK(!collect_within(1000000));
    std::printf("steps_in_pieces: %d freed\n", freed);
    return 0;
}
