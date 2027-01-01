// The exception objects E1 (COMPILER.md "Exceptions"): CPython's classes,
// the object an operation raises (args, the class of its kind, a KeyError's key), the guards catching by
// class and setting `handling`, __context__, __exit__'s three arguments, the depth count, the
// traceback entries and the test macros, the host entry's outcome, and fatal errors under a host
// entry. Built and run by tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"
#include "snakehead/host.h"

#include <cstdio>
#include <string>
#include <utility>
#if !defined(_WIN32)
#include <sys/wait.h>
#include <unistd.h>
#endif

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::fprintf(stderr, "FAIL: %s\n", what);
        ++failures;
    }
}

// e.args as a list (empty for ())
list<Any> args_of(const BaseException* e)
{
    if (e->args() == nullptr)
        return list<Any>();
    return list<Any>::of_object(static_cast<ListObject<Any>*>(e->args()));
}

std::string arg_text(const BaseException* e, std::int64_t i)
{
    return std::string(unbox_str(args_of(e).unchecked(i)).view());
}

// A class as the compiler writes one: its trace_fields traces its own field only, not its built-in
// base's (trace_object traces those).
struct Oops : Exception {
    static const GcType gc_type;
    static const Descriptor descriptor;
    str tag{};
    void trace_fields(Tracer& t) const { snakehead::trace(t, this->tag); }
};
const GcType Oops::gc_type = heap_type<Oops>();
const Descriptor Oops::descriptor = describe<Oops, BaseException, Exception>("Oops", "__main__", 0);

void hierarchy()
{
    auto ok = [](const Object* o, const Descriptor* d) { return is_instance(o, d); };
    expect(ok(make<KeyError>(), &LookupError::descriptor), "KeyError is a LookupError");
    expect(ok(make<KeyError>(), &Exception::descriptor), "KeyError is an Exception");
    expect(!ok(make<KeyError>(), &IndexError::descriptor), "KeyError is no IndexError");
    expect(ok(make<RecursionError>(), &RuntimeError::descriptor), "RecursionError is a RuntimeError");
    expect(ok(make<ZeroDivisionError>(), &ArithmeticError::descriptor), "ZeroDivisionError is an ArithmeticError");
    expect(ok(make<FileNotFoundError>(), &OSError::descriptor), "FileNotFoundError is an OSError");
    expect(ok(make<TabError>(), &SyntaxError::descriptor), "TabError is a SyntaxError");
    expect(!ok(make<GeneratorExit>(), &Exception::descriptor), "GeneratorExit is no Exception");
    expect(!ok(make<SystemExit>(), &Exception::descriptor), "SystemExit is no Exception");
    expect(!ok(make<KeyboardInterrupt>(), &Exception::descriptor), "KeyboardInterrupt is no Exception");
    expect(std::string(KeyError::descriptor.name) == "KeyError", "KeyError's name");
    expect(std::string(KeyError::descriptor.module) == "builtins", "KeyError's module");
    expect(fault_class(FaultKind::IndexError) == &IndexError::descriptor, "fault_class(IndexError)");
}

void raised_objects()
{
    // a list index out of range: an IndexError object with args = (message,)
    Outcome o = enter([] {
        list<Int> xs{Int(1)};
        (void)xs[Int(5)];
    });
    expect(!o && o.raised != nullptr && o.stopped == Fatal::none, "an operation's exception is the outcome's object");
    expect(o.raised != nullptr && descriptor_of(o.raised) == &IndexError::descriptor, "its class");
    expect(o.raised != nullptr && args_of(o.raised).size().value() == 1 && arg_text(o.raised, 0) == "list index out of range",
           "its args");
    expect(fault_exception() == o.raised, "fault_exception() is the outcome's object");
    expect(std::string(fault_name()) == "IndexError", "fault_name() is its class");

    // a dict lookup: KeyError's args are (key,), the key itself
    o = enter([] {
        dict<str, Int> d;
        d.set(str("a"), Int(1));
        (void)d[str("missing")];
    });
    expect(o.raised != nullptr && descriptor_of(o.raised) == &KeyError::descriptor, "KeyError's class");
    expect(o.raised != nullptr && args_of(o.raised).size().value() == 1 && arg_text(o.raised, 0) == "missing",
           "KeyError's args hold the key, not its repr");
    o = enter([] {
        dict<Int, Int> d;
        (void)d[Int(42)];
    });
    expect(o.raised != nullptr && unbox_int(args_of(o.raised).unchecked(0)).value() == 42, "an int key in KeyError's args");

    // one raised in a cleanup on the way out of another replaces it; the first is its __context__
    o = enter([] {
        try_finally([] { raise_kind(FaultKind::ValueError, "first"); }, [] { raise_kind(FaultKind::TypeError, "second"); });
    });
    expect(o.raised != nullptr && descriptor_of(o.raised) == &TypeError::descriptor, "the second is the outcome");
    expect(o.raised != nullptr && o.raised->context != nullptr && descriptor_of(o.raised->context) == &ValueError::descriptor,
           "the first is its __context__");

    // a script's own uncaught exception is the outcome's object too
    Oops* mine = nullptr;
    o = enter([&] {
        mine = make<Oops>();
        raise(mine);
    });
    expect(o.raised == mine && !raised(), "an uncaught exception is handed over, no longer pending");

    // an entry that ends normally
    o = enter([] {});
    expect(static_cast<bool>(o) && o.raised == nullptr, "a normal outcome");
}

void guards()
{
    Outcome o = enter([] {
        // except by class: the first matching clause, a base class's included
        int caught = 0;
        try_([] { raise_text<KeyError>("k"); },
             except<IndexError>([&](IndexError*) { caught = 1; }),
             except<LookupError>([&](LookupError* e) {
                 caught = 2;
                 expect(handling() == e, "handling is the exception an except clause took");
             }));
        expect(caught == 2, "except LookupError catches a KeyError");
        expect(handling() == nullptr, "handling is put back after the clause");
        expect(!raised(), "nothing pending after a clause took it");

        // except (A, B)
        caught = 0;
        try_([] { raise_text<ZeroDivisionError>("z"); },
             except<KeyError, ZeroDivisionError>([&](BaseException* e) {
                 caught = descriptor_of(e) == &ZeroDivisionError::descriptor ? 1 : -1;
             }));
        expect(caught == 1, "except (KeyError, ZeroDivisionError) catches the second");

        // a bare except (BaseException) and an exception no clause matches
        caught = 0;
        try_([] { raise_text<ValueError>("v"); }, except<TypeError>([&](TypeError*) { caught = 1; }));
        expect(caught == 0 && raised_is<ValueError>(), "an unmatched exception stays pending");
        BaseException* first = take_raised();
        try_([] {}, except<BaseException>([&](BaseException*) { caught = 1; }));
        expect(caught == 0, "a body that raises nothing runs no clause");

        // __context__: an exception raised inside a handler takes the handled one
        try_([&] { raise(first); },
             except<ValueError>([&](ValueError*) { raise_text<RuntimeError>("in the handler"); }));
        BaseException* second = take_raised();
        expect(second != nullptr && second->context == first, "a raise in a handler sets __context__");
        // a bare raise of the handled exception does not make it its own context
        try_([&] { raise(first); }, except<ValueError>([&](ValueError* e) { raise(e); }));
        BaseException* again = take_raised();
        expect(again == first && first->context == nullptr, "a re-raise is not its own __context__");
        // a cycle the link would close is cut (CPython's _PyErr_SetObject)
        try_([&] { raise(second); }, except<RuntimeError>([&](RuntimeError*) { raise(first); }));
        expect(take_raised() == first && first->context == second && second->context == nullptr,
               "the cycle is cut");

        // finally runs with the exception in flight as handling; it stays pending after
        BaseException* seen = nullptr;
        try_finally([] { raise_text<KeyError>("x"); }, [&] { seen = handling(); });
        expect(seen != nullptr && seen == ctx().raised, "a finally runs with the exception as handling");
        (void)take_raised();
    });
    expect(static_cast<bool>(o), "the guards' entry ended normally");
}

// The safety net after a guard the compiler found lets nothing out (expect_none_left): an exception
// that no clause caught is a fatal error; a GeneratorExit in a generator's body is not.
void none_left()
{
    bool after = false;
    Outcome o = enter([&] {
        expect_none_left();   // nothing pending
        raise(make<GeneratorExit>());
        expect_only_exit_left();
        expect(raised_is<GeneratorExit>(), "a GeneratorExit stays pending");
        (void)take_raised();
        try_([] { raise_kind(FaultKind::ValueError, "missed"); }, except<KeyError>([](KeyError*) {}));
        expect_none_left();
        after = true;
    });
    expect(o.stopped == Fatal::host_contract && !after, "an exception left where none may be is a fatal error");
    snakehead_restart();
}

struct ThreeArgs : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    const Descriptor* type = nullptr;
    BaseException* value = nullptr;
    Traceback* tb = nullptr;
    int exits = 0;
    bool suppress = false;
    void trace_fields(Tracer& t) const { t.mark(value); t.mark(tb); }
    void enter_() {}
    bool exit_(const Descriptor* type_, BaseException* value_, Traceback* tb_)
    {
        type = type_;
        value = value_;
        tb = tb_;
        ++exits;
        return suppress;
    }
};
const GcType ThreeArgs::gc_type = heap_type<ThreeArgs>();
const Descriptor ThreeArgs::descriptor = describe<ThreeArgs>("ThreeArgs", "__main__", 0);

struct OneArg : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    BaseException* value = nullptr;
    void trace_fields(Tracer& t) const { t.mark(value); }
    int enter_() { return 7; }
    bool exit_(BaseException* e)
    {
        value = e;
        return false;
    }
};
const GcType OneArg::gc_type = heap_type<OneArg>();
const Descriptor OneArg::descriptor = describe<OneArg>("OneArg", "__main__", 0);

constexpr Function with_fn{"uses_with", "with_test.py", 3};

struct RaisingExit : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    void enter_() {}
    bool exit_(BaseException*)
    {
        raise_text<RuntimeError>("from __exit__");
        return false;
    }
};
const GcType RaisingExit::gc_type = heap_type<RaisingExit>();
const Descriptor RaisingExit::descriptor = describe<RaisingExit>("RaisingExit", "__main__", 0);

void with_statements()
{
    Outcome o = enter([] {
        ThreeArgs* m = make<ThreeArgs>();
        bool suppressed = with_(m, [] { raise_text<KeyError>("k"); });
        expect(m->exits == 1 && m->type == &KeyError::descriptor && m->value != nullptr && raised(),
               "__exit__ gets (type, value, traceback)");
        expect(!suppressed, "a false __exit__ suppresses nothing");
        (void)take_raised();
        m->suppress = true;
        suppressed = with_(m, [] { raise_text<KeyError>("k"); });
        expect(suppressed && !raised(), "a true __exit__ suppresses the exception");
        with_(m, [] {});
        expect(m->type == nullptr && m->value == nullptr && m->tb == nullptr, "__exit__(None, None, None)");

        OneArg* one = make<OneArg>();
        int seen = 0;
        with_(one, [&](int v) {
            seen = v;
            raise_text<ValueError>("v");
        });
        expect(seen == 7 && one->value != nullptr && raised_is<ValueError>(), "a one-argument __exit__ still works");
        (void)take_raised();

        // the with line's traceback entry for what __exit__ raises, with the block's exception as
        // its __context__
        with_(&with_fn, 4, make<RaisingExit>(), [] { raise_text<KeyError>("in the block"); });
        BaseException* e = take_raised();
        expect(e != nullptr && descriptor_of(e) == &RuntimeError::descriptor && e->trace() != nullptr &&
                   e->trace()->line == 4 && e->trace()->function == &with_fn,
               "an exception __exit__ raises gets the with line's entry");
        expect(e != nullptr && e->context != nullptr && descriptor_of(e->context) == &KeyError::descriptor,
               "and the block's exception as its __context__");
    });
    expect(static_cast<bool>(o), "the with entry ended normally");
}

// recursion through enter() / activation: RecursionError where there is no more room
int deepest = 0;
Int down(Int n)
{
    static constexpr Function fn_{"down", "rec.py", 1};
    SNK_FRAME(Int);
    SNK_ENTER();
    deepest = std::max<int>(deepest, static_cast<int>(n.value()) + 1);
    Int r = down(n + Int(1));
    SNK_CHECK(3);
    return r;
}

// a library frame adds no entries
Int lib_twice(Int n)
{
    SNK_LIB_FRAME(Int);
    if (n.value() < 0) {
        raise_text<ValueError>("negative");
        SNK_PASS();
    }
    return n + n;
}

Int uses_lib(Int n)
{
    static constexpr Function fn_{"uses_lib", "lib.py", 10};
    SNK_FRAME(Int);
    Int r = lib_twice(n);
    SNK_CHECK(12);
    return r;
}

void raises_here()
{
    static constexpr Function fn_{"raises_here", "r.py", 20};
    SNK_FRAME(void);
    SNK_RAISE(exception_of<TypeError>("t", 1), 21);
}

void depth_and_traceback()
{
    Outcome o = enter([] {
        const std::uint32_t before = depth_of(ctx());
        (void)down(Int(0));
        expect(raised_is<RecursionError>(), "RecursionError past the limit");
        expect(deepest >= static_cast<int>(depth_limit.load()), "as many activations as the limit says");
        expect(depth_of(ctx()) == before, "the depth is back after the exception left every frame");
        BaseException* e = take_raised();
        int entries = 0;
        bool lines_ok = true;
        for (Traceback* t = e->trace(); t != nullptr; t = t->next) {
            ++entries;
            lines_ok = lines_ok && t->line == 3 && t->function != nullptr && std::string(t->function->name) == "down";
        }
        expect(entries == deepest, "one entry per frame the RecursionError passed");
        expect(lines_ok, "each entry names its function and line");
        const int once = std::exchange(deepest, 0);
        (void)down(Int(0));
        (void)take_raised();
        expect(deepest == once, "as much room as before after the exception left every frame");

        (void)uses_lib(Int(-1));
        e = take_raised();
        expect(e != nullptr && e->trace() != nullptr && e->trace()->line == 12 && e->trace()->next == nullptr,
               "a library frame adds no entry, its caller one");

        raises_here();
        e = take_raised();
        expect(e != nullptr && descriptor_of(e) == &TypeError::descriptor && e->trace() != nullptr &&
                   e->trace()->line == 21 && std::string(e->trace()->function->file) == "r.py",
               "SNK_RAISE adds the raise's entry");

        add_note(e, "a note", 6);
        expect(e->notes_ != nullptr &&
                   list<str>::of_object(static_cast<ListObject<str>*>(e->notes_)).size().value() == 1,
               "add_note");
    });
    expect(static_cast<bool>(o), "the depth entry ended normally");
}

// survives a collection: the exception's own fields are traced through a script class whose
// trace_fields does not trace them
void collected()
{
    Oops* kept = nullptr;
    Outcome o = enter([&] {
        kept = exception_of<Oops>("kept text", 9);
        kept->tag = shaded(str("tag"));
        raise(kept);
        tb_here(&with_fn, 5);
    });
    expect(o.raised == kept, "Oops is the outcome");
    // at script depth 0: the outcome's object is a root until the next entry
    (void)snakehead::gc::collect();
    (void)snakehead::gc::collect();
    expect(arg_text(kept, 0) == "kept text", "args survive collections (traced by trace_object)");
    expect(kept->trace() != nullptr && kept->trace()->line == 5, "the traceback survives");
    expect(std::string(kept->tag.view()) == "tag", "the class's own field survives");
}

void fatal_under_a_host()
{
    // a fatal error in script code under a host entry: no cleanup runs, the entry returns stopped
    bool cleaned = false;
    Outcome o = enter([&] {
        try_finally([] { fatal(Fatal::value, "a value the subset cannot represent (test)"); }, [&] { cleaned = true; });
    });
    expect(!o && o.stopped == Fatal::value && o.raised == nullptr, "the entry returns stopped");
    expect(!cleaned, "no finally runs after a fatal error");
    expect(depth_of(ctx()) == 0 && script_depth() == 0, "the depths are put back");
    expect(stopped() == Fatal::value && snakehead_stopped() == 4, "stopped() and the C entry");
    bool ran = false;
    o = enter([&] { ran = true; });
    expect(!ran && o.stopped == Fatal::value, "later entries run no script code");
    expect(enter_each(3, [&](std::int64_t) { ran = true; }, [](std::int64_t, BaseException*) {}) == Fatal::value && !ran,
           "enter_each too");
    snakehead_restart();
    expect(stopped() == Fatal::none, "restart clears the stop");
    o = enter([&] { ran = true; });
    expect(ran && static_cast<bool>(o), "script code runs again after restart");

    // enter_each: on_raised gets each element's exception, the loop goes on
    int raised_at = 0;
    std::int64_t done = 0;
    Fatal f = enter_each(
        4,
        [&](std::int64_t i) {
            if (i == 1)
                return raise_kind(FaultKind::ValueError, "one");
            if (i == 2) {
                raise_text<KeyError>("two");
                return;
            }
            ++done;
        },
        [&](std::int64_t i, BaseException* e) {
            raised_at += static_cast<int>(i);
            expect(e != nullptr && (i == 1 ? descriptor_of(e) == &ValueError::descriptor : descriptor_of(e) == &KeyError::descriptor),
                   "on_raised gets the element's exception");
        });
    expect(f == Fatal::none && raised_at == 3 && done == 2, "enter_each goes on after an exception");
}

// Stand-alone, a fatal error ends the program with status 1 for every kind, as an uncaught
// exception does: under run_main, and with no entry at all. (POSIX: a child
// process each.)
void fatal_status()
{
#if !defined(_WIN32)
    const auto status_of = [](void (*child)()) {
        std::fflush(stdout);
        const pid_t pid = fork();
        if (pid == 0) {
            child();
            std::_Exit(99);   // (not reached)
        }
        int st = 0;
        waitpid(pid, &st, 0);
        return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
    };
    expect(status_of([] {
               char name[] = "t";
               char* argv[] = {name, nullptr};
               std::_Exit(run_main([] { fatal(Fatal::value, "a value (test)"); }, 1, argv));
           }) == 1,
           "a fatal error under run_main exits with status 1");
    expect(status_of([] { fatal(Fatal::memory, "memory (test)"); }) == 1,
           "a fatal error with no entry exits with status 1");
    // a field that only counts: to 2**61 - 1, and not past it
    expect(status_of([] { (void)counted(counted_most, 1, "C.n"); }) == 1 && status_of([] { (void)counted(counted_most - 255, 256, "C.n"); }) == 1
               && status_of([] { (void)counted(counted_least, -1, "C.n"); }) == 1 && status_of([] { (void)counted(counted_least + 255, -256, "C.n"); }) == 1,
           "a counter past 61 bits is a fatal error");
    expect(status_of([] { (void)counted_to(counted_most + 1, "f(n)"); }) == 1 && status_of([] { (void)counted_to(counted_least - 1, "f(n)"); }) == 1,
           "a stepped argument past 61 bits is a fatal error");
#endif
    constexpr std::int64_t most = counted_most, least = counted_least;
    expect(counted(most - 256, 256, "C.n") == most && counted(least + 256, -256, "C.n") == least && counted(most, 0, "C.n") == most && counted(least, 1, "C.n") == least + 1
               && counted(most, -1, "C.n") == most - 1, "a counter up to the edge");
    expect(counted_to(most, "f(n)") == most && counted_to(least, "f(n)") == least, "a stepped argument up to the edge");
}

}  // namespace

// The shadow stack's head (snakehead/gc/shadow.hpp, Context::shadow_frames): each frame's
// destructor puts the one before back, and after a fatal error, which runs none, the host entry
// does. An except clause's body and a cleanup run under a frame of their guard's
// (shadow::HeldException, the handled exception it set aside).
void frames_then_raise(int n)
{
    SNK_ROOT_SLOTS(snakehead::ctx(), Object*);
    if (n == 0)
        return raise_kind(FaultKind::IndexError, "deep");
    frames_then_raise(n - 1);
}
void frames_then_fatal(int n)
{
    SNK_ROOT_SLOTS(snakehead::ctx(), Object*);
    if (n == 0)
        fatal(Fatal::value, "a value the subset cannot represent (test)");
    frames_then_fatal(n - 1);
}

void shadow_frames()
{
    Outcome o = enter([] {
        SNK_ROOT_SLOTS(snakehead::ctx(), Object*);
        void* const outer = ctx().shadow_frames;
        expect(outer == static_cast<snakehead::shadow::Frame*>(&snk_roots_), "a frame is the head while it is pushed");
        int caught = 0;
        try_([] { frames_then_raise(4); }, except<IndexError>([&](IndexError*) {
                 caught = 1;
                 // (the guard's own frame, which holds the handled exception it set aside, is
                 // the head; the try's is under it)
                 expect(static_cast<snakehead::shadow::Frame*>(ctx().shadow_frames)->prev == outer,
                        "in the clause, the head is the guard's frame on the try's");
             }));
        expect(caught == 1 && ctx().shadow_frames == outer, "after an exception caught by a try, the head is the try's");
        bool cleaned = false;
        try_([&] {
            try_finally([] { frames_then_raise(2); }, [&] {
                cleaned = true;
                expect(static_cast<snakehead::shadow::Frame*>(ctx().shadow_frames)->prev == outer,
                       "in a finally, the head is the guard's frame on the statement's");
            });
        }, except<IndexError>([](IndexError*) {}));
        expect(cleaned && ctx().shadow_frames == outer, "after a finally and a try, the head is the try's");
    });
    expect(static_cast<bool>(o) && ctx().shadow_frames == nullptr, "after the entry, no frame");
    o = enter([] { frames_then_raise(3); });
    expect(!o && ctx().shadow_frames == nullptr, "an exception that reaches the entry leaves no frame");
    o = enter([] {
        SNK_ROOT_SLOTS(snakehead::ctx(), Object*);
        try_finally([] { frames_then_fatal(3); }, [] {});
    });
    expect(o.stopped == Fatal::value && ctx().shadow_frames == nullptr, "a fatal error leaves no frame");
    snakehead_restart();
    expect(ctx().shadow_frames == nullptr, "restart leaves no frame");
}

int main()
{
    snakehead::gc::set_test_mode(true);
    hierarchy();
    raised_objects();
    guards();
    none_left();
    with_statements();
    depth_and_traceback();
    collected();
    fatal_under_a_host();
    fatal_status();
    shadow_frames();
    if (failures != 0) {
        std::fprintf(stderr, "%d failures\n", failures);
        return 1;
    }
    return 0;
}
