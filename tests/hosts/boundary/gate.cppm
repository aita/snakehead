// The boundary test's host (hand-written host code): the host side of SPEC.md 5.2 B4 and B5. A
// host function raises exceptions of several classes, built-in ones by name
// (snakehead_host_fault) and objects of any class, the host's own among them
// (snakehead_host_raise); a script class overrides the host's virtual methods and its override
// raises back into the host, which hands the exception on, the same object, to the script frame
// that called it; a virtual the stub claims @noraise (gate.stubgen.py) is one whose overrides the
// compiler checks (tests/rejects/host/override_host_raises.py). gate.py is its CPython twin.
module;

#include <cstdint>
#include <cstring>

#include "snakehead/host.h"

export module gate;

import snakehead;

export namespace gate {

// The host's own exception classes, declared in its stub as any host class is: one under
// Exception, one under BaseException alone (as a scheduler's cancellation would be).
struct Refused : snakehead::Exception {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
};
struct Halt : snakehead::BaseException {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
};

// code * 10, or by code: 1 ValueError, 2 PermissionError (by name), 3 KeyError, 4 Refused,
// 5 Halt (objects), 6 a class name the runtime does not have (a RuntimeError). It makes the
// exception object without @allocates: the path that raises is not checked for allocations.
std::int64_t check(std::int64_t code) noexcept;

// A hook a script class may derive from: the host calls fire() and score() through it.
struct Hook : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    // The host's own: prints the call, and raises Refused for a negative n. An override may
    // raise (B5): the exception comes back to the host, pending, as after any call.
    virtual void fire(snakehead::Int n);
    // Claimed @noraise (gate.stubgen.py): the host calls it where it cannot take an exception, so
    // no override may let one out. The host's own breaks the claim for a negative n, on purpose:
    // the fatal error "a host broke its contract" (tests/expect/noraise_host).
    virtual snakehead::Int score(snakehead::Int n);
};

// A host class overriding a claimed method in C++: stubgen carries @noraise to it.
struct Steady : Hook {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    virtual snakehead::Int score(snakehead::Int n) override { return snakehead::Int(n.value() + 1); }
};

// A Steady of the host's own: @allocates.
Steady* steady() noexcept;

// A Hook of the host's own: @allocates.
Hook* hook() noexcept;

// Runs h.fire(n) under a host entry of its own, as an engine runs a script callback, and hands
// what the script code left uncaught on to the script frame that called it (snakehead::host_raise
// of the entry's object): true when it failed. @reenters (gate.stubgen.py).
bool run_hook(Hook* h, snakehead::Int n) noexcept;

}  // namespace gate

const snakehead::GcType gate::Refused::gc_type = snakehead::heap_type<gate::Refused>();
const snakehead::Descriptor gate::Refused::descriptor =
    snakehead::describe<gate::Refused, snakehead::BaseException, snakehead::Exception>("Refused", "gate");
const snakehead::GcType gate::Halt::gc_type = snakehead::heap_type<gate::Halt>();
const snakehead::Descriptor gate::Halt::descriptor = snakehead::describe<gate::Halt, snakehead::BaseException>("Halt", "gate");
const snakehead::GcType gate::Hook::gc_type = snakehead::heap_type<gate::Hook>();
const snakehead::Descriptor gate::Hook::descriptor = snakehead::describe<gate::Hook>("Hook", "gate");
const snakehead::GcType gate::Steady::gc_type = snakehead::heap_type<gate::Steady>();
const snakehead::Descriptor gate::Steady::descriptor = snakehead::describe<gate::Steady, gate::Hook>("Steady", "gate");

namespace gate {

namespace {

void fault(const char* kind, const char* text)
{
    snakehead_host_fault(kind, text, std::strlen(text));
}

template <class E>
void raise_object(const char* text)
{
    // (a pointer to the BaseException part: snakehead_host_raise takes it as a void*)
    snakehead::BaseException* e = snakehead::exception_of<E>(text, std::strlen(text));
    snakehead_host_raise(e);
}

}  // namespace

std::int64_t check(std::int64_t code) noexcept
{
    switch (code) {
    case 1: fault("ValueError", "bad value"); return 0;
    case 2: fault("PermissionError", "no entry"); return 0;
    case 3: raise_object<snakehead::KeyError>("door"); return 0;
    case 4: raise_object<Refused>("refused at the gate"); return 0;
    case 5: snakehead::host_raise(snakehead::make<Halt>()); return 0;
    case 6: fault("NoSuchError", "an unknown class"); return 0;
    default: return code * 10;
    }
}

void Hook::fire(snakehead::Int n)
{
    if (n.value() < 0) {
        raise_object<Refused>("a negative fire");
        return;
    }
    snakehead::print("hook fired", n);
}

snakehead::Int Hook::score(snakehead::Int n)
{
    if (n.value() < 0)
        raise_object<Refused>("a negative score");
    return n;
}

Hook* hook() noexcept { return snakehead::make<Hook>(); }

Steady* steady() noexcept { return snakehead::make<Steady>(); }

bool run_hook(Hook* h, snakehead::Int n) noexcept
{
    const snakehead::Outcome o = snakehead::enter([&] { h->fire(n); });
    if (o)
        return false;
    if (o.raised != nullptr)
        snakehead::host_raise(o.raised);
    return true;
}

}  // namespace gate
