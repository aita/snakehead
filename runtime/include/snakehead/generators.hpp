// SPDX-License-Identifier: MIT
// Snakehead runtime, generators: the generator and coroutine objects, and the operations on
// them (close, next, send, throw, yield from, await). Included by core.hpp after the user
// exceptions, not on its own. The code is core.hpp's, moved here.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// -- generators and coroutines (SPEC.md 7.4, 9.4 C6) --------------------------------------

// The part of every iterator that is not typed. `state` says where a generator resumes: 0
// before it started, -1 when it has finished, running_state while its next() runs (a resumption
// then raises ValueError, "generator already executing"). The built-in iterators use 0, 1 and
// -1 (builtins.hpp).
struct IteratorBase : Object {
    int state = 0;
    // Closes it as a dropped generator: handed over by the collector, or at the program's end
    // (SPEC.md 5.2 A8; close_dropped_generators, close_suspended_generators). A generator that
    // closes overrides it with close_generator (and its gc_type's keep is keep_suspended).
    virtual inline void close_dropped() {}
};

inline constexpr int running_state = -2;

// A generator's next() under way: a link in its frame, in the thread's list of running generators
// (Context::running, innermost first). A fatal error's jump to a host entry finishes the generators it
// leaves (errors.cpp, finish_running), as an exception leaving them does; their frames are still
// there when it walks the list, before the longjmp.
struct RunningLink {
    IteratorBase* generator;
    RunningLink* outer;
};

// A generator: a heap object whose next(out) runs it to its next yield (true, the value in
// out) or to its end (false: finished, or an exception pending). Generated generators derive
// from Generator<Y, S, R> and are final, so a loop over one calls its next() directly.
template <class Y>
struct Iterator : IteratorBase {
    virtual bool next(Y& out) = 0;
    // The args of the StopIteration its end gives next(): a generator's return value, (value,),
    // where it returned one that is not None; null (()) otherwise.
    virtual Object* stop_args() { return nullptr; }
    // The exception a suspended generator is handling, or null (throw_into)
    virtual BaseException* handled() const { return nullptr; }
    // Whether its yields give what send() passes (a send type other than None)
    virtual bool takes_sent() const { return false; }
};

namespace detail {
// (any.hpp) (r,) boxed, or null for None or a value an Any cannot hold
template <class R>
Object* return_args(const R& r);
}  // namespace detail

namespace detail {
template <class T>
inline constexpr bool is_variant_v = false;
template <class... Ts>
inline constexpr bool is_variant_v<std::variant<Ts...>> = true;

// S | None as the compiler spells it (Cnames.cty of the union): S itself where it holds None
// already (a pointer, a union with None, None), otherwise a std::variant with std::monostate last.
template <class S>
struct SentSlot {
    using type = std::variant<S, std::monostate>;
};
template <>
struct SentSlot<NoneType> {
    using type = NoneType;
};
template <class T>
struct SentSlot<T*> {
    using type = T*;
};
template <class... Ts>
struct SentSlot<std::variant<Ts...>> {
    using type = std::conditional_t<(std::is_same_v<Ts, std::monostate> || ...), std::variant<Ts...>,
                                    std::variant<Ts..., std::monostate>>;
};
}  // namespace detail

// What `x = yield v` takes for a generator of send type S: S | None (SPEC.md 7.4), None when
// next() resumed it.
template <class S>
using sent_slot_t = typename detail::SentSlot<S>::type;

// None as a value of T (a type that holds it: NoneType, a pointer, a union with None).
template <class T>
T none_value()
{
    if constexpr (std::is_same_v<T, NoneType>)
        return T{};
    else if constexpr (std::is_pointer_v<T>)
        return nullptr;
    else
        return T{std::in_place_type<std::monostate>};
}

namespace detail {
template <class T>
inline constexpr bool holds_none_v = false;
template <class... Ts>
inline constexpr bool holds_none_v<std::variant<Ts...>> = (std::is_same_v<Ts, std::monostate> || ...);
}  // namespace detail

// A value of one of those types as another: what send() passed (an S) into the slot, the slot
// into the yield's target (take_sent; the same type but for a generic generator's).
template <class To, class From>
To slot_as(const From& v)
{
    if constexpr (std::is_same_v<To, From>) {
        return v;
    } else if constexpr (detail::is_variant_v<From>) {
        return std::visit([](const auto& x) -> To {
            using X = std::decay_t<decltype(x)>;
            if constexpr (std::is_same_v<X, std::monostate>) {
                if constexpr (std::is_same_v<To, NoneType> || std::is_pointer_v<To> || detail::holds_none_v<To>)
                    return none_value<To>();
                else
                    return To{};   // (an S that cannot hold None: take_sent tested it first)
            } else {
                return slot_as<To>(x);
            }
        }, v);
    } else if constexpr (std::is_pointer_v<From> && detail::is_variant_v<To>) {
        if (v == nullptr)
            return none_value<To>();
        return To{v};
    } else {
        return To{v};
    }
}

// A generator's send type S (what g.send(v) passes to the yield it resumes, in `sent`, which
// holds S | None) and return type R (the value of its return, in `returned`, for `yield from`
// and `await`). exc_ is the exception it handles (CPython's gi_exc_state), kept across its
// suspensions: an except clause or a finally of its own that runs with an exception sets it,
// and each resumption makes it the one being handled (`handling`) while the generator runs;
// caller_exc_ is its caller's, which shows through where the generator handles none.
template <class Y, class S = NoneType, class R = NoneType>
struct Generator : Iterator<Y> {
    sent_slot_t<S> sent = none_value<sent_slot_t<S>>();
    R returned{};
    BaseException* exc_ = nullptr;
    BaseException* caller_exc_ = nullptr;   // (while it runs; traced: nothing else holds it then)

    void trace_fields(Tracer& t) const
    {
        trace(t, sent);
        trace(t, returned);
        t.edge(exc_);
        t.edge(caller_exc_);
    }

    Object* stop_args() override
    {
        if constexpr (std::is_same_v<R, NoneType>)
            return nullptr;
        else
            return detail::return_args(returned);
    }
    BaseException* handled() const override { return exc_; }
    bool takes_sent() const override { return !std::is_same_v<S, NoneType>; }
};

// What a coroutine waits on: a host object whose result the coroutine reads once it is
// ready (a Future, a Task). The host sets `error` (through snakehead::shaded: a store into the
// heap) when the wait failed: it is raised at the waiter's suspension.
struct Awaitable : Object {
    BaseException* error = nullptr;

    virtual bool ready() const noexcept = 0;

    inline void trace_fields(Tracer& t) const { trace(t, error); }
};

// An `async def`: a generator that yields what it waits on to the task running it, and
// returns its result (SPEC.md 9.4 C6). The host resumes it with next(); while it waits,
// the awaitable is the value next() gave.
template <class T>
using Coroutine = Generator<Awaitable*, NoneType, T>;

// The iterator a generator keeps in a field while it loops over a container.
template <class C>
using iterator_of = decltype(std::declval<C&>().begin());

namespace detail {
SNAKEHEAD_RAISES SNAKEHEAD_COLD void already_executing();   // ValueError: generator already executing
// The machine's `case running_state:` (a generator resumed while it runs): ValueError, false.
SNAKEHEAD_RAISES SNAKEHEAD_COLD inline bool already_running()
{
    already_executing();
    return false;
}
// PEP 479: the StopIteration pending where a generator's body ended becomes RuntimeError
// ("generator raised StopIteration", "coroutine ..."), with it as cause and context.
SNAKEHEAD_COLD void stop_iteration_left(bool coroutine);
#if defined(SNAKEHEAD_THREADS)
// RuntimeError: generator 'gen' was made on another thread
SNAKEHEAD_RAISES SNAKEHEAD_COLD void made_elsewhere(const Object* g, bool coroutine);
#endif
}  // namespace detail

// Whether another thread made the generator g (SPEC.md 5.3: only the one that made it resumes
// it). It stays in its thread's region (region-bound, shared.hpp), or in the shared space once that
// thread has ended. Always false in a program without threads.
SNAKEHEAD_INLINE bool elsewhere([[maybe_unused]] const Object* g)
{
#if defined(SNAKEHEAD_THREADS)
    const std::uint16_t id = snakehead::gc::detail::entry_of(g) & snakehead::gc::detail::id_mask;
    return id != snakehead::gc::heap_id() && id != snakehead::gc::detail::no_id;
#else
    return false;
#endif
}

// Its resumption there: RuntimeError, and false.
template <class G>
SNAKEHEAD_COLD bool resumed_elsewhere([[maybe_unused]] G* g)
{
#if defined(SNAKEHEAD_THREADS)
    detail::made_elsewhere(g, std::is_base_of_v<Iterator<Awaitable*>, G>);
#endif
    return false;
}

// A generator's resumption. next() (virtual: a generator held as a value, which code it runs may
// resume again, or which an error may leave and a later next() find) links itself as the running
// generator and calls snk_h_next(), which a loop over a generator call calls directly (nothing
// else holds that generator: nothing can resume it while it runs, or after an error left it), so
// that the loop keeps its shape when inlined (0.4 ns a resumption against 2.7 with the link):
//
//     bool next(T& out) override {
//         snakehead::RunningLink running_;
//         snakehead::link_running(this, running_);
//         const bool yielded = snk_h_next(out);
//         snakehead::unlink_running(running_);
//         return yielded;
//     }
//     bool snk_h_next(T& out) {
//         (the depth count)
//         snakehead::resuming(this);
//         return snakehead::suspending(this, snk_h_step(out));
//     }
//
// A generator already running is found by its machine (`case snakehead::running_state:`, which
// raises ValueError). A StopIteration leaving the body becomes RuntimeError where the machine
// leaves with an exception (raised_out), not here.
template <class G>
SNAKEHEAD_INLINE void link_running(G* g, RunningLink& link)
{
    Context& c = ctx();
    link.generator = g;
    link.outer = c.running;
    c.running = &link;
}
SNAKEHEAD_INLINE void unlink_running(const RunningLink& link) { ctx().running = link.outer; }

// The start of the resumption proper: the exception the generator handles is the one being
// handled. G::handles_exc (the compiler's): an except clause or a finally is code of its machine,
// the only code that sets exc_; without one, the generator handles nothing of its own and nothing
// is swapped.
template <class G>
SNAKEHEAD_INLINE void resuming([[maybe_unused]] G* g)
{
    if constexpr (G::handles_exc) {
        Context& c = ctx();
        if (g->state != running_state) {
            g->caller_exc_ = c.handling;
            if (g->exc_ != nullptr)
                c.handling = g->exc_;
        }
    }
}

// Its end: at a yield (true) or at the body's end (false). The caller's handled exception comes
// back; nothing may be pending at a suspension (debug builds check it). A generator that has
// finished lets go of the exceptions it kept (G::holds_exc, its snk_h_release()), as CPython
// clears a finished frame.
template <class G>
SNAKEHEAD_INLINE bool suspending([[maybe_unused]] G* g, bool yielded)
{
    if constexpr (G::handles_exc) {
        if (g->state != running_state)   // (running_state: it was running, this resumption did nothing)
            ctx().handling = g->caller_exc_;
    }
    if constexpr (G::holds_exc) {
        if (!yielded && g->state != running_state)
            g->snk_h_release();
    }
    if (yielded)
        expect_clear("at a suspension");
    return yielded;
}

// The machine leaving with an exception pending (`state = -1; return snakehead::raised_out(this);`):
// a StopIteration becomes RuntimeError (PEP 479), with it as cause and context. False.
template <class G>
SNAKEHEAD_COLD bool raised_out(G*)
{
    detail::stop_iteration_left(std::is_base_of_v<Iterator<Awaitable*>, G>);
    return false;
}

// An except clause of the generator's machine (a try with a yield) takes e: e is what it handles,
// until generator_unhandle(g, prev) when the clause ends (prev: what it handled before). A finally
// with a yield, run with an exception held, does the same (e null: none held, nothing changes).
template <class G>
SNAKEHEAD_INLINE void generator_handle(G* g, BaseException* e, BaseException*& prev)
{
    prev = g->exc_;
    if (e != nullptr) {
        g->exc_ = e;
        ctx().handling = e;
    }
}
template <class G>
SNAKEHEAD_INLINE void generator_unhandle(G* g, BaseException* prev)
{
    g->exc_ = prev;
    ctx().handling = prev != nullptr ? prev : g->caller_exc_;
}

// One step of a region of a generator (a try, a with, or a for loop over a generator that closes,
// with a yield in its body): body() runs the region's body to its next yield and returns true
// there, or false when the body ended (normally, by return, break or continue, or with an
// exception pending, which the generator acts on after this: its except clauses, its finally,
// which may suspend at a yield with the exception held, __exit__, the inner generator's close()).
//
// hexc is the region's field holding what the generator handled when the region began (tstate 0):
// when the body ends, by an exception too, the except clauses inside it have ended, and that is
// what it handles again.
template <class G, class Body>
SNAKEHEAD_INLINE bool region_step(G* g, const int& tstate, BaseException*& hexc, Body&& body)
{
    if constexpr (G::handles_exc) {
        if (tstate == 0)
            hexc = g->exc_;
    }
    const bool yielded = body();
    if constexpr (G::handles_exc) {
        if (!yielded)
            generator_unhandle(g, hexc);
    }
    return yielded;
}

namespace detail {

// close() left an exception (e), or the generator yielded instead of finishing (e null):
// reported as CPython reports an exception in a dropped generator's close(), then dropped.
SNAKEHEAD_COLD void close_ignored(const char* generator, BaseException* e);
// Set while a stand-alone program's end closes the generators module globals hold: their reports
// print no source lines, as CPython's at finalization, when linecache is gone.
extern bool finalizing_globals;

}  // namespace detail

// What CPython does when a for loop lets go of a generator before it finished (break,
// return, an exception leaving the loop): the generator is dropped, and its
// close() raises GeneratorExit where it is suspended, so its finally clauses and __exit__
// calls run. An exception they leave, or a yield instead of finishing, is reported as
// "Exception ignored" and dropped, as CPython does; an exception pending when the loop was
// left stays pending. A generator that has not started, or has finished, is only marked
// finished; one that is running (a loop over it inside itself) is left alone.
template <class Y>
void close_generator(Iterator<Y>* g)
{
    const Unrooted held;   // (the exception pending before the close is in no root meanwhile)
    if (elsewhere(g))   // (a loop over it raised: its own thread closes it)
        return;
    if (g->state == running_state)
        return;
    if (g->state <= 0) {
        g->state = -1;
        return;
    }
    BaseException* pending = take_raised();
    raise(make<GeneratorExit>());
    Y out{};
    const bool yielded = g->next(out);
    g->state = -1;
    if (yielded)
        detail::close_ignored(descriptor_of(g)->name, nullptr);
    else if (raised() && !raised_is<GeneratorExit>())
        detail::close_ignored(descriptor_of(g)->name, ctx().raised);
    ctx().raised = pending;
}

// The collector's keep test of a generator that closes (its gc_type's keep): one suspended (not
// before its start, finished or running) is handed over when unreached, and closed then
// (SPEC.md 5.2 A8), not freed.
template <class G>
bool keep_suspended(const snakehead::gc::Object* o) noexcept
{
    return static_cast<const G*>(o)->state > 0;
}

// -- generators as values (g.close(), next(g), g.send(v), g.throw(e)) ---------------------

// g.close() called by the script: GeneratorExit where the generator is suspended, as above,
// but an exception its cleanups leave is pending afterwards (close() raises it), and a yield
// instead of finishing is CPython's RuntimeError("generator ignored GeneratorExit"), the
// generator suspended at that yield, as in CPython. A running generator: ValueError.
template <class Y>
void close_by_hand(Iterator<Y>* g)
{
    if (elsewhere(g)) [[unlikely]] {
        resumed_elsewhere(g);
        return;
    }
    if (g->state == running_state) {
        detail::already_executing();
        return;
    }
    if (g->state <= 0) {
        g->state = -1;
        return;
    }
    raise(make<GeneratorExit>());
    Y out{};
    if (g->next(out)) {
        raise_text<RuntimeError>("generator ignored GeneratorExit");
        return;
    }
    g->state = -1;
    if (raised_is<GeneratorExit>())
        ctx().raised = nullptr;
}

// next(g): the next value, or StopIteration (pending) when the generator has finished.
namespace detail {
// The StopIteration of a generator's end: StopIteration(value) for a return value, as CPython's
inline StopIteration* stop_iteration(Object* args)
{
    StopIteration* s = make<StopIteration>();
    s->args_ = stored(s, args);
    return s;
}
}  // namespace detail

// A copy of the suspended generator g, which goes on where g is, if the function that made
// `like` made g too, otherwise null (itertools.tee of an iterator that tee gave). The frame is
// its fields, and what they refer to is the collector's: the bytes are the copy.
template <class Y>
Iterator<Y>* copy_generator(Iterator<Y>* g, Iterator<Y>* like)
{
    const GcType* const type = type_of(g)->type;
    if (type != type_of(like)->type)
        return nullptr;
    if (g->state == running_state) {
        detail::already_executing();
        return nullptr;
    }
#if defined(SNAKEHEAD_THREADS)
    if (elsewhere(g)) {
        detail::made_elsewhere(g, false);
        return nullptr;
    }
#endif
    void* p = allocate(type->size);
    std::memcpy(p, static_cast<const void*>(g), type->size);
    auto* copy = static_cast<Iterator<Y>*>(p);
    detail::adopt(p, copy);
    return copy;
}

template <class Y>
Y next_or_stop(Iterator<Y>* g)
{
    Y out{};
    const bool finished = g->state == -1;   // before: a later next() gives a StopIteration of no value
    if (g->next(out))
        return out;
    if (!raised())
        raise(detail::stop_iteration(finished ? nullptr : g->stop_args()));
    return out;
}

// next(g, default): the next value, or the default when the generator has finished. A
// default of another type comes as the union of the two (`int | None`), which is returned.
template <class Y, class D>
std::conditional_t<detail::is_variant_v<D> && !std::is_same_v<D, Y>, D, Y> next_or(Iterator<Y>* g, const D& otherwise)
{
    Y out{};
    if (g->next(out))
        return out;
    if (raised())
        return out;
    if constexpr (std::is_same_v<Y, NoneType>)   // (an Iterator[None]: its default is None too)
        return out;
    else
        return otherwise;
}

namespace detail {

template <class T>
bool is_none_value(const T& v)
{
    if constexpr (std::is_same_v<T, NoneType>)
        return true;
    else if constexpr (std::is_pointer_v<T>)
        return v == nullptr;
    else if constexpr (holds_none_v<T>)
        return std::holds_alternative<std::monostate>(v);
    else if constexpr (requires { v.is_none(); })   // (an Any)
        return v.is_none();
    else
        return false;
}

// The TypeError of a yield whose value must be an S that cannot hold None, resumed with None.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void sent_none(const char* type_name);

}  // namespace detail

// `x = yield v` where the generator resumes: x takes what send() passed, and the slot is None
// again. The yield's type is the send type S (as mypy and ty type it); where S cannot hold None
// (HoldsNone, the compiler's) and next(), a for loop or send(None) resumed it, this raises
// TypeError and is false: here, at the resumption, where CPython fails later, at the first
// operation the None does not support (SPEC.md 7.4).
template <bool HoldsNone, class To, class Slot>
SNAKEHEAD_INLINE bool take_sent(To& x, Slot& sent, [[maybe_unused]] const char* type_name)
{
    if constexpr (!HoldsNone) {
        if (detail::is_none_value(sent)) [[unlikely]] {
            detail::sent_none(type_name);
            return false;
        }
    }
    x = slot_as<To>(sent);
    sent = none_value<Slot>();
    return true;
}

// g.send(v): v becomes the value of the yield the generator is suspended at, and it runs to
// its next yield. A generator that has not started takes only None (CPython's TypeError); a
// running one raises ValueError.
template <class Y, class S, class R>
Y send(Generator<Y, S, R>* g, const std::type_identity_t<S>& v)
{
    if (elsewhere(g)) [[unlikely]] {
        resumed_elsewhere(g);
        return Y{};
    }
    if (g->state == running_state) [[unlikely]] {
        detail::already_executing();
        return Y{};
    }
    if (g->state == 0 && !detail::is_none_value(v)) [[unlikely]] {
        raise_text<TypeError>("can't send non-None value to a just-started generator");
        return Y{};
    }
    g->sent = slot_as<sent_slot_t<S>>(v);
    return next_or_stop<Y>(g);
}

// g.send(None) of a generator whose send type is None: None is written nullptr
template <class Y, class R>
Y send(Generator<Y, NoneType, R>* g, std::nullptr_t)
{
    return send(g, NoneType{});
}

// g.throw(e): e is raised where the generator is suspended, and it runs on from there: the
// value it yields next, or StopIteration if it finishes, or e (or what its handlers raise)
// pending. A generator that has not started finishes at once, and e is pending; so for one
// that has finished. A running one raises ValueError.
template <class Y>
Y throw_into(Iterator<Y>* g, BaseException* e)
{
    Y out{};
    if (elsewhere(g)) [[unlikely]] {
        resumed_elsewhere(g);
        return out;
    }
    if (g->state == running_state) {
        detail::already_executing();
        return out;
    }
    // e's context is what the generator handles where it is suspended, never the caller's
    // (CPython's _PyErr_ChainStackItem): none before it starts or after it finished, or where
    // it handles nothing (e keeps a context it has); raise's rules otherwise (none when e is it,
    // a link back to e cut)
    Context& c = ctx();
    BaseException* const caller = c.handling;
    c.handling = g->state > 0 ? g->handled() : nullptr;
    raise(e);
    c.handling = caller;
    if (g->state <= 0) {
        g->state = -1;
        return out;
    }
    if (g->next(out))
        return out;
    if (!raised())
        raise(detail::stop_iteration(g->stop_args()));
    return out;
}

// One step of `yield from sub` (and of `await` of a coroutine): true when sub yielded, its
// value in out; false when it finished (its return value in sub->returned) or left an
// exception pending. An exception pending here (throw()) is raised where sub is suspended,
// except GeneratorExit (close()): sub is closed first, as by g.close(), and then
// GeneratorExit is pending here, or what sub's close() raised, as CPython does.
namespace detail {
template <class Y>
Y element_of(Iterator<Y>*);
}  // namespace detail

// A value of an inner generator's element type as the outer one's (yield from a generator of
// a subclass, or of a member of the outer one's union).
template <class Target, class E>
Target as_element(const E& v)
{
    if constexpr (detail::is_variant_v<E> && !std::is_same_v<E, Target>)
        return widen_union<Target>(v);   // the inner members are among the outer ones
    else
        return v;
}

template <class G, class Y>
bool delegate(G* sub, Y& out)
{
    if (raised_is<GeneratorExit>()) {
        BaseException* e = take_raised();
        const Unrooted held;   // (e is in no root while the subgenerator closes)
        close_by_hand(sub);
        if (!raised())
            raise(e);
        return false;
    }
    using E = decltype(detail::element_of(sub));
    if constexpr (std::is_same_v<E, Y>) {
        return sub->next(out);
    } else {
        E v{};
        if (!sub->next(v))
            return false;
        out = as_element<Y>(v);
        return true;
    }
}

// After `await w` of a host awaitable suspended (or found it ready): true, with its error
// pending, when the wait failed (the waited task failed, or was cancelled).
inline bool await_failed(Awaitable* w)
{
    if (w->error == nullptr)
        return false;
    raise(w->error);
    return true;
}

}  // namespace snakehead
