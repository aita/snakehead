// The stackless form of work.py's functions by hand, as the compiler would write them from its own C++
// (snakehead cpp work.py), and what both cost.
#include <chrono>
#include <cstdio>
#include <vector>

#include <ucontext.h>

#include "co.hpp"
#include "less.hpp"
#include "work.hpp"

namespace py = snakehead;
using py::Int;
using work_node = snk::work::Node;

constexpr const char* snk_file_ = "work.py";

#define STOP_CHECK(line, ...)                                                                      \
    do {                                                                                           \
        if (py::raised()) [[unlikely]] {                                                           \
            if (less::stopping()) {                                                                \
                __VA_ARGS__;                                                                       \
            } else {                                                                               \
                SNK_HERE_(line);                                                                   \
            }                                                                                      \
            return snk_ret_();                                                                     \
        }                                                                                          \
    } while (0)

namespace by_hand {

bool stop_there = false;   // whether the leaf stops
SNAKEHEAD_NOINLINE Int leaf(Int v)
{
    SNK_DEF("leaf", 11, Int);
    if (stop_there)
        return less::suspend(v);
    return v + 1;
}

// -- walk: an object that lives across the call; it cannot be in the C++ frame, which goes away
struct WalkSaved final : less::Saved {
    static const py::GcType gc_type;
    static const py::Descriptor descriptor;
    work_node* m = nullptr;
    void trace_fields(py::Tracer& t) const { Saved::trace_fields(t); t.edge(m); }
};
const py::GcType WalkSaved::gc_type = py::heap_type<WalkSaved>(true);
const py::Descriptor WalkSaved::descriptor = py::describe<WalkSaved>("walk", "less");

Int walk_go(less::Saved* s, Int got)
{
    static constexpr snakehead::Function fn_{"walk", snk_file_, 17};
    SNK_FRAME(Int);
    auto* const f = static_cast<WalkSaved*>(s);
    if (f->at == 1) {
        SNK_CHECK(19);
        return got;
    }
    SNK_CHECK(21);
    Int item_1{};
    SNK_REQUIRE(f->m->tail.item(0, item_1), 22);
    return got + item_1;
}

SNAKEHEAD_NOINLINE Int walk(Int d, work_node* n)
{
    SNK_DEF_RECURSIVE("walk", 17, Int);
    SNK_ROOTS(d, n, (Int) leaf_1, (work_node*) m);
    if (d == 0) {
        Int leaf_1 = by_hand::leaf(n->v);  SNK_KEEP(leaf_1); STOP_CHECK(19, less::saved<WalkSaved>(nullptr, walk_go, 1)); SNK_GC();
        return leaf_1;
    }
    work_node* m = py::init_rooted(py::make<work_node>(), n->v + 1);
            SNK_KEEP(m); SNK_DROP(n); SNK_CHECK_GC(20);
    Int r = by_hand::walk(d - 1, m);  STOP_CHECK(21, less::saved<WalkSaved>(nullptr, walk_go, 2)->m = m);
    Int item_1{};
    SNK_REQUIRE(m->tail.item(0, item_1), 22);
    return r + item_1;
}
// The same without the stops: the object in the heap alone
SNAKEHEAD_NOINLINE Int walk_heap(Int d, work_node* n)
{
    SNK_DEF_RECURSIVE("walk", 17, Int);
    SNK_ROOTS(d, n, (Int) leaf_1, (work_node*) m);
    if (d == 0) {
        Int leaf_1 = by_hand::leaf(n->v);  SNK_KEEP(leaf_1); SNK_CHECK_GC(19);
        return leaf_1;
    }
    work_node* m = py::init_rooted(py::make<work_node>(), n->v + 1);
            SNK_KEEP(m); SNK_DROP(n); SNK_CHECK_GC(20);
    Int r = by_hand::walk_heap(d - 1, m);  SNK_CHECK(21);
    Int item_1{};
    SNK_REQUIRE(m->tail.item(0, item_1), 22);
    return r + item_1;
}

// -- fib: numbers alone
struct FibSaved final : less::Saved {
    static const py::GcType gc_type;
    static const py::Descriptor descriptor;
    Int n = 0, fib_1 = 0;
    void trace_fields(py::Tracer& t) const { Saved::trace_fields(t); py::trace(t, n); py::trace(t, fib_1); }
};
const py::GcType FibSaved::gc_type = py::heap_type<FibSaved>(true);
const py::Descriptor FibSaved::descriptor = py::describe<FibSaved>("fib", "less");
Int fib(Int n);
SNAKEHEAD_COLD void fib_stops(less::Saved* was, Int n, Int fib_1, int at);
Int fib_go(less::Saved* s, Int got)
{
    static constexpr snakehead::Function fn_{"fib", snk_file_, 25};
    SNK_FRAME(Int);
    auto* const f = static_cast<FibSaved*>(s);
    if (f->at == 1) {
        SNK_CHECK(27);
        return got;
    }
    Int fib_1 = f->fib_1;
    if (f->at == 2) {
        SNK_CHECK(28);
        fib_1 = got;
        got = by_hand::fib(f->n - 2);  STOP_CHECK(28, fib_stops(f, 0, fib_1, 3));
        return fib_1 + got;
    }
    SNK_CHECK(28);
    return fib_1 + got;
}
void fib_stops(less::Saved* was, Int n, Int fib_1, int at)
{
    auto* const f = less::saved<FibSaved>(was, fib_go, at);
    f->n = n;
    f->fib_1 = fib_1;
}
SNAKEHEAD_NOINLINE Int fib(Int n)
{
    SNK_DEF_RECURSIVE("fib", 25, Int);
    SNK_ROOTS(n, (Int) leaf_1, (Int) fib_1);
    if (n < 2) {
        Int leaf_1 = by_hand::leaf(n);  SNK_KEEP(leaf_1); STOP_CHECK(27, fib_stops(nullptr, 0, 0, 1)); SNK_GC();
        return leaf_1;
    }
    Int fib_1 = by_hand::fib(n - 1);  SNK_KEEP(fib_1); STOP_CHECK(28, fib_stops(nullptr, n, 0, 2)); SNK_GC();
    Int fib_2 = by_hand::fib(n - 2);  STOP_CHECK(28, fib_stops(nullptr, 0, fib_1, 3));
    return fib_1 + fib_2;
}
SNAKEHEAD_NOINLINE Int fib_plain(Int n)
{
    SNK_DEF_RECURSIVE("fib", 25, Int);
    SNK_ROOTS(n, (Int) leaf_1, (Int) fib_1);
    if (n < 2) {
        Int leaf_1 = by_hand::leaf(n);  SNK_KEEP(leaf_1); SNK_CHECK_GC(27);
        return leaf_1;
    }
    Int fib_1 = by_hand::fib_plain(n - 1);  SNK_KEEP(fib_1); SNK_CHECK_GC(28);
    Int fib_2 = by_hand::fib_plain(n - 2);  SNK_CHECK(28);
    return fib_1 + fib_2;
}

// -- looped: stops in a loop, beneath d calls
struct LoopedSaved final : less::Saved {
    static const py::GcType gc_type;
    static const py::Descriptor descriptor;
    Int s = 0;
    std::int64_t i = 0, end = 0;
    void trace_fields(py::Tracer& t) const { Saved::trace_fields(t); py::trace(t, s); }
};
const py::GcType LoopedSaved::gc_type = py::heap_type<LoopedSaved>(true);
const py::Descriptor LoopedSaved::descriptor = py::describe<LoopedSaved>("looped", "less");
Int looped_go(less::Saved* saved, Int got);
SNAKEHEAD_COLD void looped_stops(less::Saved* was, Int s, std::int64_t i, std::int64_t end, int at)
{
    auto* const f = less::saved<LoopedSaved>(was, looped_go, at);
    f->s = s;
    f->i = i;
    f->end = end;
}
Int looped_go(less::Saved* saved, Int got)
{
    static constexpr snakehead::Function fn_{"looped", snk_file_, 0};
    SNK_FRAME(Int);
    auto* const f = static_cast<LoopedSaved*>(saved);
    if (f->at == 2) {
        SNK_CHECK(0);
        return got + 1;
    }
    Int s = f->s;
    std::int64_t i = f->i;
    const std::int64_t end = f->end;
    goto behind;
    for (; i < end; i++) {
        got = less::suspend(i);
    behind:
        STOP_CHECK(0, looped_stops(f, s, i, end, 1));
        s = s + got;
    }
    return s;
}
SNAKEHEAD_NOINLINE Int looped(std::int64_t rounds, Int d)
{
    SNK_DEF_RECURSIVE("looped", 0, Int);
    SNK_ROOTS(d, (Int) s, (Int) looped_1);
    if (d == 0) {
        Int s = 0;  SNK_KEEP(s);
        for (std::int64_t i = 0; i < rounds; i++) {
            Int got = less::suspend(i);  STOP_CHECK(0, looped_stops(nullptr, s, i, rounds, 1));
            s = s + got;  SNK_KEEP(s);
        }
        return s;
    }
    Int looped_1 = by_hand::looped(rounds, d - 1);
            SNK_KEEP(looped_1); STOP_CHECK(0, looped_stops(nullptr, 0, 0, 0, 2)); SNK_GC();
    return looped_1 + 1;
}

// (and the same function on a stack of its own)
SNAKEHEAD_NOINLINE Int looped_full(std::int64_t rounds, Int d)
{
    SNK_DEF_RECURSIVE("looped", 0, Int);
    SNK_ROOTS(d, (Int) s, (Int) looped_1);
    if (d == 0) {
        Int s = 0;  SNK_KEEP(s);
        for (std::int64_t i = 0; i < rounds; i++) {
            Int got = co::suspend(i);  SNK_CHECK(0);
            s = s + got;  SNK_KEEP(s);
        }
        return s;
    }
    Int looped_1 = by_hand::looped_full(rounds, d - 1);
            SNK_KEEP(looped_1); SNK_CHECK_GC(0);
    return looped_1 + 1;
}

}  // namespace by_hand

namespace {

struct Body {   // a coroutine's: looped, d deep, or the value it is given
    std::int64_t rounds;
    int d;
    Int operator()(Int v) const { return rounds == 0 ? v : by_hand::looped_full(rounds, d); }
    void trace_fields(py::Tracer&) const {}
};
void trace(py::Tracer&, const Body&) {}

void* bare_here;
void* bare_there;
void bare_loop() { for (;;) co::co_switch(&bare_there, bare_here); }
ucontext_t u_here, u_there;
void u_loop() { for (;;) swapcontext(&u_there, &u_here); }

using clock_type = std::chrono::steady_clock;
template <class F>
double best(int rounds, double per, F f)
{
    double least = 1e30;
    for (int k = 0; k < rounds; k++) {
        const auto t = clock_type::now();
        f();
        const double ns = std::chrono::duration<double, std::nano>(clock_type::now() - t).count() / per;
        least = ns < least ? ns : least;
    }
    return least;
}

// A generator to its end, resumed with 1 where it stops
template <class G>
Int to_end(G* made)
{
    SNK_ROOTS_IN(py::ctx(), (G*) g);
    G* g = made;  SNK_KEEP(g);
    Int out = 0;
    while (g->next(out))
        g->sent = Int(1);
    return g->returned;
}
Int g_walks(int n, int d)
{
    Int s = 0;
    for (int i = 0; i < n; i++) {
        s = s + to_end(py::make<snk::work::g_walk>(Int(d), py::init_rooted(py::make<work_node>(), Int(i)), false));
        SNK_GC();
    }
    return s;
}

void report()
{
    if (!py::raised())
        return;
    py::BaseException* const e = py::take_raised();
    std::string text;
    for (py::Traceback* t = py::exception_traceback_read(e); t != nullptr; t = t->next)
        text += std::string(" ") + t->function->name + ":" + std::to_string(t->line);
    std::printf("exception, its traceback outermost first:%s\n", text.c_str());
}

Int walks(int n, int d, Int (*f)(Int, work_node*))
{
    Int s = 0;
    SNK_ROOTS_IN(py::ctx(), (work_node*) at);
    for (int i = 0; i < n; i++) {
        work_node* at = py::init_rooted(py::make<work_node>(), Int(i));  SNK_KEEP(at);
        s = s + f(d, at);
        SNK_GC();
    }
    return s;
}

SNAKEHEAD_NOINLINE void body()
{
    py::Context& c = py::ctx();
    c.rooted_depth = py::gc::unrooted_frames();   // (as the program's main: safe points below collect)
    less::marker = py::make<py::GeneratorExit>();
    std::vector<less::Co*> many;
    struct Held { std::vector<less::Co*>* v; } held{&many};
    (void)py::gc::add_root_tracer([](py::gc::Tracer& t, void* p) noexcept {
        t.edge(less::marker);
        for (less::Co* co : *static_cast<Held*>(p)->v)
            t.edge(co);
    }, &held);

    if (std::getenv("LESS_ONLY") == nullptr) {
    // right: 200 stopped at depth 20, garbage made and collected, then to their ends
    by_hand::stop_there = true;
    Int firsts = 0, total = 0;
    for (int k = 0; k < 200; k++) {
        auto* const co = py::make<less::Co>();
        many.push_back(co);
        work_node* const n = py::init_rooted(py::make<work_node>(), Int(k));
        firsts = firsts + less::begin(co, [&] { return by_hand::walk(20, n); });
    }
    snk::work::churn(200000);
    c.rooted_depth = ~0u;
    { const std::uint32_t was = py::gc::unrooted_frames(); py::gc::set_unrooted_frames(0); (void)py::gc::collect(); py::gc::set_unrooted_frames(was); }
    c.rooted_depth = py::gc::unrooted_frames();
    for (less::Co* co : many)
        total = total + less::resume(co, 7);
    std::printf("deep, collected between: %lld %lld\n", static_cast<long long>(firsts.value()), static_cast<long long>(total.value()));
    // an exception raised where it stopped passes the saved frames
    many.clear();
    many.push_back(py::make<less::Co>());
    less::begin(many[0], [&] { return by_hand::walk(3, py::init_rooted(py::make<work_node>(), Int(1))); });
    py::raise_text<py::ValueError>("deep inside");
    less::resume(many[0], 0);
    report();

    // the round trip
    constexpr int n = 200'000;
    for (const int d : {0, 5, 20, 100}) {
        many.clear();
        many.push_back(py::make<less::Co>());
        less::begin(many[0], [&] { return by_hand::looped(std::int64_t{1} << 40, d); });
        const double ns = best(5, n, [&] { for (int i = 0; i < n; i++) { less::resume(many[0], 1); SNK_GC(); } });
        many.clear();
        many.push_back(nullptr);
        auto* const g = py::make<snk::work::g_looped>(Int(std::int64_t{1} << 40), Int(d));
        Int out = 0;
        // (a generator is held by the frame below)
        SNK_ROOTS_IN(c, (snk::work::g_looped*) held_g);
        snk::work::g_looped* held_g = g;  SNK_KEEP(held_g);
        g->next(out);
        const double gs = best(d < 50 ? 5 : 2, n, [&] { for (int i = 0; i < n; i++) { g->sent = Int(1); g->next(out); SNK_GC(); } });
        std::printf("round trip, depth %3d: stackless %6.1f ns, generators %7.1f ns\n", d, ns, gs);
    }
    many.clear();

    }
    if (std::getenv("LESS_ONLY") == nullptr || std::string(std::getenv("LESS_ONLY")) == "stackful") {
        constexpr int n = 200'000;
        co::Fiber* f = nullptr;
        for (const int d : {0, 20, 100}) {
            f = co::start(py::fn<Int(Int)>(Body{std::int64_t{1} << 40, d}));
            co::resume(f, 0);
            const double ns = best(5, n, [&] { for (int i = 0; i < n; i++) co::resume(f, 1); });
            std::printf("round trip, depth %3d: stackful %.1f ns\n", d, ns);
        }
        const double made = best(5, n, [&] { for (int i = 0; i < n; i++) co::resume(co::start(py::fn<Int(Int)>(Body{0, 0})), 1); });
        const double once = best(5, n, [&] { for (int i = 0; i < n; i++) { auto* const g = co::start(py::fn<Int(Int)>(Body{1, 20})); co::resume(g, 1); co::resume(g, 1); } });
        std::printf("made, ended: stackful %.1f ns; stopped once at depth 20 between: %.1f ns\n", made, once);
        char* const s = co::take_stack();
        auto* top = reinterpret_cast<std::uint64_t*>(s + co::stack_bytes());
        *--top = 0;
        *--top = reinterpret_cast<std::uint64_t>(&bare_loop);
        for (int i = 0; i < 6; i++)
            *--top = 0;
        bare_there = top;
        const double bare = best(5, n, [&] { for (int i = 0; i < n; i++) co::co_switch(&bare_here, bare_there); });
        getcontext(&u_there);
        u_there.uc_stack.ss_sp = co::take_stack() + 4096;
        u_there.uc_stack.ss_size = co::stack_bytes() - 4096;
        makecontext(&u_there, &u_loop, 0);
        const double u = best(5, n, [&] { for (int i = 0; i < n; i++) swapcontext(&u_here, &u_there); });
        std::printf("two switches alone: %.1f ns; by swapcontext: %.1f ns\n", bare, u);
    }

    if (std::getenv("LESS_ONLY") == nullptr || std::string(std::getenv("LESS_ONLY")) == "once") {
    // stopped once and ended: made, run, stopped, resumed
    for (const int d : {0, 20}) {
        const double a = best(5, 20'000, [&] {
            for (int i = 0; i < 20'000; i++) {
                many.push_back(py::make<less::Co>());
                less::begin(many[0], [&] { return by_hand::looped(1, d); });
                less::resume(many[0], 1);
                many.clear();
                SNK_GC();
            }
        });
        const double b = best(5, 20'000, [&] {
            for (int i = 0; i < 20'000; i++) {
                to_end(py::make<snk::work::g_looped>(Int(1), Int(d)));
                SNK_GC();
            }
        });
        std::printf("made, stopped once, ended, depth %2d: stackless %6.1f ns, generators %6.1f ns\n", d, a, b);
    }

    // memory
    for (const int d : {0, 20}) {
        const auto bytes = [] { return py::gc::allocated_bytes(); };
        auto before = bytes();
        less::begin(py::make<less::Co>(), [&] { return by_hand::looped(3, d); });
        const auto a = bytes() - before;
        before = bytes();
        Int out = 0;
        auto* const g = py::make<snk::work::g_looped>(Int(3), Int(d));
        g->next(out);
        std::printf("stopped at depth %2d: stackless %llu bytes, generators %llu bytes\n", d, static_cast<unsigned long long>(a),
                    static_cast<unsigned long long>(bytes() - before));
    }

    }
    // calls that do not stop
    by_hand::stop_there = false;
    // (each by itself, in a process of its own: LESS_ONLY; they leave the heap in different states)
    constexpr int m = 100'000;
    const char* const only = std::getenv("LESS_ONLY");
    const double calls = 832'040.0 * 2;   // fib(28)'s, with the leaves
    const auto say = [&](const char* name, double per, auto f) {
        if (only != nullptr && std::string(only) == name)
            std::printf("%s %.2f\n", name, best(7, per, f));
    };
    say("walk", m * 21.0, [&] { snk::work::walks(m, 20); });
    say("walk-heap", m * 21.0, [&] { walks(m, 20, by_hand::walk_heap); });
    say("walk-stackless", m * 21.0, [&] { walks(m, 20, by_hand::walk); });
    say("walk-generators", m * 21.0, [&] { g_walks(m, 20); });
    say("fib", calls, [&] { by_hand::fib_plain(28); });
    say("fib-stackless", calls, [&] { by_hand::fib(28); });
    say("fib-generators", calls, [&] { to_end(py::make<snk::work::g_fib>(Int(28))); });
    report();
}

void run() { py::guarded_call([] { body(); }); }

}  // namespace

int main(int argc, char** argv) { return py::run_host(run, argc, argv); }
