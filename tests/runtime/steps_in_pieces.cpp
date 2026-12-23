// The collector's steps of a given time (snakehead::collect_within): a large dict, set and list traced
// over many steps while they change (entries moved down as a table is made anew, a list cut short), nothing
// reached is freed; and a large list of ints takes more than one step.
// (runtime_test: not gc-mini: its collections are whole.)
#include <cstdio>
#include <cstdlib>
#include <map>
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

// A slice or a few (a nanosecond would be over before the first).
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

}  // namespace

int main()
{
    a_dict();
    a_set();
    a_list();
    ints();
    CHECK(freed > 100000);
    // under a frame that holds references in no root: nothing is done
    const Unrooted held;
    CHECK(!collect_within(1000000));
    std::printf("steps_in_pieces: %d freed\n", freed);
    return 0;
}
