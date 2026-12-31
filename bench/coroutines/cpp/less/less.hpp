// SPDX-License-Identifier: MIT
// EXPERIMENT (docs/design/coroutines.md): stackless coroutines that may stop beneath any number of ordinary calls.
//
// A stop is "raised": Context::raised holds a marker, so the test that stands after every call anyway finds it,
// and only its cold side tells the two apart. There a function puts what it needs later into an object of the
// heap (Saved) and returns. A resumption calls the innermost function's second form (`go`) with the value sent;
// when that returns, the next one out gets its result, and so on: only frames that are used again are entered again.
#pragma once

#include "snakehead/snakehead.hpp"

namespace less {

using snakehead::Int;

struct Saved : snakehead::Object {
    Saved* outer = nullptr;
    Int (*go)(Saved*, Int) = nullptr;
    int at = 0;
    void trace_fields(snakehead::Tracer& t) const { t.edge(outer); }
};

inline snakehead::BaseException* marker = nullptr;
inline Saved* newest = nullptr;      // of the stop under way: innermost first
inline Saved* last = nullptr;
inline Int passed = 0;

inline bool stopping() { return snakehead::ctx().raised == marker; }

template <class S>
SNAKEHEAD_COLD S* saved(Saved* was, Int (*go)(Saved*, Int), int at)
{
    S* const s = was != nullptr ? static_cast<S*>(was) : snakehead::make<S>();
    s->go = go;
    s->at = at;
    s->outer = nullptr;
    if (last != nullptr)
        last->outer = s;
    else
        newest = s;
    last = s;
    return s;
}

SNAKEHEAD_NOINLINE inline Int suspend(Int v)
{
    if (snakehead::gc::unrooted_frames() != snakehead::ctx().rooted_depth) {
        snakehead::raise_text<snakehead::RuntimeError>("attempt to yield across a C++ call");
        return 0;
    }
    passed = v;
    snakehead::ctx().raised = marker;
    return 0;
}

struct Co : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    Saved* top = nullptr;
    void trace_fields(snakehead::Tracer& t) const { t.edge(top); }
};
inline const snakehead::GcType Co::gc_type = snakehead::heap_type<Co>(true);
inline const snakehead::Descriptor Co::descriptor = snakehead::describe<Co>("Co", "less");

// After a call that may have stopped: what it gave to its resumer
inline Int stopped(Co* co, Saved* rest)
{
    last->outer = rest;
    co->top = newest;
    newest = last = nullptr;
    snakehead::ctx().raised = nullptr;
    return passed;
}

template <class F>
Int begin(Co* co, F&& f)
{
    const Int r = f();
    return stopping() ? stopped(co, nullptr) : r;
}

// `co->top` null afterwards: it has ended (with an exception pending, maybe)
SNAKEHEAD_NOINLINE inline Int resume(Co* co, Int v)
{
    while (co->top != nullptr) {
        Saved* const s = co->top;   // (it stays the root of what runs)
        Saved* const rest = s->outer;
        v = s->go(s, v);
        if (stopping())   // (s put itself behind those it had called)
            return stopped(co, rest);
        co->top = rest;
    }
    return v;
}

}  // namespace less
