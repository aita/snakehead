// Snakehead's list operations against a list the collector is partway through tracing (
// ListObject::trace_from and list<T>::moving()). Built and run by tests/runtime_test.py.
// Each scenario: a long list<list<Int>> L is partly traced by collect_until slices,
// a mutator runs, the mark is finished; test mode compares with a stop-the-world mark
// (mark_missed if the incremental mark lost an element). Then the sweep runs and every
// element is read back (ASan + poisoned spares catch a freed one).
// runtime_test: not gc-mini (the incremental mark of the precise collector: the mini collector marks at once)
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <cstdlib>
#include <functional>
#include <vector>

using namespace snakehead;
using snakehead::gc::BoxReport;
using snakehead::gc::Status;

namespace {

std::int64_t ticks = 0;
std::int64_t tick_clock(void*) noexcept { return ticks++; }

using Elem = list<Int>;
using L = list<Elem>;

std::vector<L*> roots;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (L* l : roots)
        t.mark(l->object());
}

Elem elem(std::int64_t v)
{
    Elem e;
    e.append(Int(v));
    return e;
}

L make_list(std::int64_t n, std::int64_t base = 0)
{
    L l;
    for (std::int64_t i = 0; i < n; ++i)
        l.append(elem(base + i));
    return l;
}

const char* st(Status s) { return snakehead::gc::status_text(s); }

// finish any cycle under way
void settle()
{
    (void)snakehead::gc::collect();
}

// start a mark and run slices until `target` is partly traced (after `pieces` pieces of it)
bool partly_trace(const L& target, int pieces)
{
    BoxReport rep;
    // start the mark
    for (int k = 0; k < 10 && !snakehead::gc::marking(); ++k)
        (void)snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep);
    if (!snakehead::gc::marking())
        return false;
    int seen = 0;
    for (int k = 0; k < 1000000; ++k) {
        (void)snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep);
        if (snakehead::gc::current_heap().state.partial == target.object()) {
            if (++seen >= pieces)
                return true;
        }
        if (!snakehead::gc::marking())
            return false;
    }
    return false;
}

Status finish_mark()
{
    BoxReport rep;
    Status last = Status::ok;
    for (int k = 0; k < 10000000 && snakehead::gc::marking(); ++k) {
        const Status s = snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep);
        if (s != Status::ok)
            last = s;
    }
    return last;
}

long checksum(const L& l)
{
    long s = 0;
    for (std::int64_t i = 0; i < l.size().value(); ++i) {
        const Elem e = l.unchecked(i);
        s += static_cast<long>(e.unchecked(0).value());
    }
    return s;
}

int failures = 0;

void scenario(const char* name, std::int64_t n, int pieces, const std::function<void(L&, L&)>& mutate,
              bool expect_miss = false)
{
    settle();
    L l = make_list(n);
    L other = make_list(64, 1000000);
    roots = {&l, &other};
    settle();   // everything made before the mark is white at its start
    if (!partly_trace(l, pieces)) {
        // a failure: a list no longer traced in pieces would otherwise pass unseen
        std::printf("FAIL %-40s (never partly traced)\n", name);
        ++failures;
        roots.clear();
        return;
    }
    mutate(l, other);
    const Status s = finish_mark();
    // sweep it all, then read every element back
    settle();
    settle();
    const long c = checksum(l) + checksum(other);
    const bool missed = s == Status::mark_missed;
    const bool ok = (missed == expect_miss) && (s == Status::ok || missed);
    std::printf("%s %-40s status=%s len=%lld checksum=%ld\n", ok ? "ok  " : "FAIL", name, st(s),
                static_cast<long long>(l.size().value()), c);
    if (!ok)
        ++failures;
    roots.clear();
}

}  // namespace

int main()
{
    snakehead::gc::set_test_mode(true);
    snakehead::gc::set_clock(&tick_clock, nullptr);
    snakehead::gc::Settings cfg = snakehead::gc::settings();
    cfg.slice_marks = 64;
    cfg.slice_objects = 1000000;
    snakehead::gc::set_settings(cfg);
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;

    const std::int64_t N = 5000;
    // control: an unbarriered move of a suffix element into the prefix, the suffix slot cleared
    scenario("control: raw move (expect miss)", N, 3, [](L& l, L&) {
        auto& items = l.object()->items;               // the slots themselves: the barrier skipped
        items[0] = items[N - 1];
        items[N - 1] = items[1];
    }, true);
    scenario("erase(0)", N, 3, [](L& l, L&) { l.erase(Int(0)); });
    scenario("pop(0)", N, 3, [](L& l, L&) { (void)l.pop(Int(0)); });
    scenario("del l[0:10]", N, 3, [](L& l, L&) { l.erase_slice(Bound(0), Bound(10)); });
    scenario("del l[::2]", N, 3, [](L& l, L&) { l.erase_slice(nullptr, nullptr, Int(2)); });
    scenario("reverse()", N, 3, [](L& l, L&) { l.reverse(); });
    scenario("sort_by(-x)", N, 3, [](L& l, L&) { l.sort_by([](Elem& e) { return -e.unchecked(0).value(); }); });
    scenario("l[0:5] = []", N, 3, [](L& l, L&) { L empty; l.set_slice(Bound(0), Bound(5), empty); });
    scenario("l[::2] = l[1::2]", N, 3, [](L& l, L&) {
        L odd = l.slice(Bound(1), nullptr, Int(2));
        l.set_slice(nullptr, nullptr, Int(2), odd);
    });
    scenario("l *= 2", N, 3, [](L& l, L&) { l *= Int(2); });
    scenario("insert(0, new) x50", N, 3, [](L& l, L&) {
        for (int k = 0; k < 50; ++k)
            l.insert(Int(0), elem(-k));
    });
    scenario("pop() x100, append back reversed", N, 3, [](L& l, L&) {
        std::vector<Elem> held;
        for (int k = 0; k < 100; ++k)
            held.push_back(l.pop());
        for (auto& e : held)
            l.append(e);
    });
    scenario("clear(), append 10 of other", N, 3, [](L& l, L& o) {
        l.clear();
        for (int k = 0; k < 10; ++k)
            l.append(o.unchecked(k));
    });
    scenario("append x20000 (grow)", N, 3, [](L& l, L&) {
        for (int k = 0; k < 20000; ++k)
            l.append(elem(k));
    });
    // the extend fix: the partly traced list gives its untraced elements to an already
    // traced list, then loses them
    scenario("other.extend(l); l.clear()", N, 3, [](L& l, L& o) { o.extend(l); l.clear(); });
    scenario("other += l; del l[:]", N, 3, [](L& l, L& o) { o += l; l.erase_slice(nullptr, nullptr); });
    scenario("other[0:0] = l; l.clear()", N, 3, [](L& l, L& o) { o.set_slice(Bound(0), Bound(0), l); l.clear(); });
    scenario("l.extend(l); del l[:N]", N, 3, [](L& l, L&) { l.extend(l); l.erase_slice(nullptr, Bound(N)); });
    std::printf("%s\n", failures == 0 ? "ALL OK" : "FAILURES");
    return failures == 0 ? 0 : 1;
}
