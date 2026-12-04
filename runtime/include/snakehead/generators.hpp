// Snakehead runtime, generators: the generator and coroutine objects, and the operations on
// them (close, next, send, throw, yield from, await). Included by core.hpp after the user
// exceptions, not on its own. The code is core.hpp's, moved here.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// -- generators and coroutines (SPEC.md 7.4, 9.4 C6) --------------------------------------

// A generator: a heap object whose next(out) runs it to its next yield (true, the value in
// out) or to its end (false: finished, or an exception pending). `state` says where it
// resumes: 0 before it started, -1 when it has finished (also while it runs, so that a
// fault leaves it finished). Generated generators derive from Generator<Y, S, R> and are
// final, so a loop over one calls its next() directly.
template <class Y>
struct Iterator : Object {
    int state = 0;
    virtual bool next(Y& out) = 0;
};

// What a yield resumed by next() (nothing sent) takes: None where the send type has it (a
// union with None, `int | None`, whose default would be its first member), otherwise the
// type's zero value (the annotation excludes the None CPython would give).
template <class S>
struct NothingSent {
    static S get() { return S{}; }
};

template <class... Ts>
struct NothingSent<std::variant<Ts...>> {
    static std::variant<Ts...> get()
    {
        if constexpr ((std::is_same_v<Ts, std::monostate> || ...))
            return std::variant<Ts...>{std::in_place_type<std::monostate>};
        else
            return std::variant<Ts...>{};
    }
};

template <class S>
S nothing_sent() { return NothingSent<S>::get(); }

// A generator's send type S (what g.send(v) passes to the yield it resumes, in `sent`) and
// return type R (the value of its return, in `returned`, for `yield from` and `await`).
template <class Y, class S = NoneType, class R = NoneType>
struct Generator : Iterator<Y> {
    S sent = nothing_sent<S>();
    R returned{};

    void trace_fields(Tracer& t) const
    {
        trace(t, sent);
        trace(t, returned);
    }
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

// close() left an exception (e), or the generator yielded instead of finishing (e null):
// reported as CPython reports an exception in a dropped generator's close(), then dropped.
SNAKEHEAD_COLD void close_ignored(const char* generator, BaseException* e);

}  // namespace detail

// What CPython does when a for loop lets go of a generator before it finished (break,
// return, an exception or a fault leaving the loop): the generator is dropped, and its
// close() raises GeneratorExit where it is suspended, so its finally clauses and __exit__
// calls run. An exception they leave, or a yield instead of finishing, is reported as
// "Exception ignored" and dropped, as CPython does; an exception pending when the loop was
// left stays pending. A generator that has not started, or has finished, is only marked
// finished.
template <class Y>
void close_generator(Iterator<Y>* g)
{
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

// -- generators as values (g.close(), next(g), g.send(v), g.throw(e)) ---------------------

// g.close() called by the script: GeneratorExit where the generator is suspended, as above,
// but an exception its cleanups leave is pending afterwards (close() raises it), and a yield
// instead of finishing is CPython's RuntimeError, a fault here (no user exception names it).
template <class Y>
void close_by_hand(Iterator<Y>* g)
{
    if (g->state <= 0) {
        g->state = -1;
        return;
    }
    raise(make<GeneratorExit>());
    Y out{};
    const bool yielded = g->next(out);
    g->state = -1;
    if (yielded) {
        ctx().raised = nullptr;
        fault(FaultKind::RuntimeError, "generator ignored GeneratorExit");
    }
    if (raised_is<GeneratorExit>())
        ctx().raised = nullptr;
}

// next(g): the next value, or StopIteration (pending) when the generator has finished.
template <class Y>
Y next_or_stop(Iterator<Y>* g)
{
    Y out{};
    if (g->next(out))
        return out;
    if (!raised())
        raise(make<StopIteration>());
    return out;
}

namespace detail {
template <class T>
inline constexpr bool is_variant_v = false;
template <class... Ts>
inline constexpr bool is_variant_v<std::variant<Ts...>> = true;
}  // namespace detail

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
    else if constexpr (requires { std::holds_alternative<std::monostate>(v); })
        return std::holds_alternative<std::monostate>(v);
    else
        return false;
}

}  // namespace detail

// g.send(v): v becomes the value of the yield the generator is suspended at, and it runs to
// its next yield. A generator that has not started takes only None (CPython's TypeError, a
// fault here).
template <class Y, class S, class R>
Y send(Generator<Y, S, R>* g, const std::type_identity_t<S>& v)
{
    if (g->state == 0 && !detail::is_none_value(v))
        fault(FaultKind::TypeError, "can't send non-None value to a just-started generator");
    g->sent = v;
    return next_or_stop<Y>(g);
}

// g.throw(e): e is raised where the generator is suspended, and it runs on from there: the
// value it yields next, or StopIteration if it finishes, or e (or what its handlers raise)
// pending. A generator that has not started finishes at once, and e is pending; so for one
// that has finished.
template <class Y>
Y throw_into(Iterator<Y>* g, BaseException* e)
{
    Y out{};
    if (g->state <= 0) {
        g->state = -1;
        raise(e);
        return out;
    }
    raise(e);
    if (g->next(out))
        return out;
    if (!raised())
        raise(make<StopIteration>());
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
        return union_cast<Target>(v);
    else
        return v;
}

template <class G, class Y>
bool delegate(G* sub, Y& out)
{
    if (raised_is<GeneratorExit>()) {
        BaseException* e = take_raised();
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
// pending, when the wait failed (the waited task failed, faulted, or was cancelled).
inline bool await_failed(Awaitable* w)
{
    if (w->error == nullptr)
        return false;
    raise(w->error);
    return true;
}

}  // namespace snakehead
