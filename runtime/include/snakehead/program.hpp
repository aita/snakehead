// SPDX-License-Identifier: MIT
// The program as a host finds it by name (modules = true in [exports] of snakehead.toml; docs/hosts.md, "A
// host that finds its script classes by name"): its modules, their functions and their classes, one constant
// record that the compiler writes, reached through snakehead::program().
//
//     const auto* c = snakehead::program().find_class("game.Player");
//     auto r = snakehead::registry::make(*c, {snakehead::box(snakehead::str("Ada"))});
//     if (!r)
//         ...   // r.outcome, as snakehead::enter gives it
//
// Every call goes through snakehead::enter: an exception the script lets out, or a TypeError of the call
// itself (CPython's text), comes back in the outcome, never as a jump over the host's frames.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#endif

#include "any.hpp"
#include "core.hpp"
#include "dynamic.hpp"
#include "errors.hpp"

SNAKEHEAD_EXPORT namespace snakehead::registry {

// Raised when a record below changes: a host refuses a program of another version or of other sizes
// (Program::misfit), which one loaded as a library may be.
inline constexpr std::uint32_t version = 1;

// A module's function. `call` converts the arguments bound to `params` (an omitted one dyn::missing()),
// calls it and boxes its result; null where a parameter or the result has a type an Any does not carry
// yet, and `refused` then says which.
struct Function {
    const char* name;
    const dyn::Param* params;
    std::uint16_t nparams;
    Any (*call)(const Any* args);
    const char* refused;
};

// A class: its descriptor (parent, module, collector type and so the object's size), and `table`: its own
// public fields, methods and properties, and what makes an object (dynamic.hpp). Null in the table where
// a member cannot be reached by name yet, and the reason is at its index in the arrays below.
struct Class {
    const char* name;
    const Descriptor* type;   // null: a generic class, which is only a type with its arguments
    const dyn::ClassTable* table;   // null: `refused` says why no object of it is reached by name
    const char* refused;   // why table is null, or its make is
    const char* const* method_refused;   // table->nmethods of them; null: callable
    const char* const* field_refused;    // table->nfields
    const char* const* property_refused;   // table->nattrs: the properties
    // the virtual methods of the host's classes above it that an object of it overrides, in this class or
    // in one of the script's between: a host may leave a call of any other out
    const char* const* overrides;
    std::uint16_t noverrides;

    SNAKEHEAD_INLINE bool overrides_method(std::string_view method) const
    {
        for (std::uint16_t i = 0; i < noverrides; i++)
            if (method == overrides[i])
                return true;
        return false;
    }
};

struct Module {
    const char* name;   // as Python names it ("game.actors"); the program's first is its file's name
    const Function* functions;
    std::uint16_t nfunctions;
    const Class* classes;
    std::uint16_t nclasses;
    void (*start)();   // its top level, once, with those of the modules it imports; null: it has none
};

struct Program {
    std::uint32_t version;
    // the sizes of the records it was compiled with, in this order: Program, Module, Class, Function,
    // dyn::ClassTable, dyn::Method, dyn::Field, dyn::Param, Any
    std::uint32_t sizes[9];
    const Module* const* modules;   // each after those it imports
    std::uint16_t nmodules;

    // Why this host cannot use the program: another version, or a record of another size. Empty: it can.
    std::string misfit() const;

    const Module* find_module(std::string_view name) const;
    const Class* find_class(std::string_view name) const;         // "module.Class"
    const Function* find_function(std::string_view name) const;   // "module.function"
    const Class* class_of(const Object* o) const;   // null: of a class that is not registered
    const Class* class_of(const Descriptor* d) const;
};

inline constexpr std::uint32_t record_sizes[9] = {sizeof(Program), sizeof(Module), sizeof(Class), sizeof(Function),
                                                  sizeof(dyn::ClassTable), sizeof(dyn::Method), sizeof(dyn::Field),
                                                  sizeof(dyn::Param), sizeof(Any)};

// What a call gave: the value, and the outcome of the entry it ran under (false: an exception left it, or
// the program was stopped). The value is held by nothing: keep it in a Handle across a collection.
struct Result {
    Any value;
    Outcome outcome;
    SNAKEHEAD_INLINE explicit operator bool() const { return static_cast<bool>(outcome); }
};

// An argument given by its name
struct Named {
    std::string_view name;
    Any value;
};
// The object of a call by name: a value that make() or a call gave (a value class's too, which is no
// object to the host), or an object's pointer
struct Self {
    Any value;
    SNAKEHEAD_INLINE Self(const Any& v) : value(v) {}
    SNAKEHEAD_INLINE Self(const Object* o) : value(box(o)) {}
};
using Args = std::initializer_list<Any>;
using NamedArgs = std::initializer_list<Named>;

// The tops of the registered modules, each once, as an import runs them; a main guard's call is not run.
// Before it, a call by name is a RuntimeError.
Outcome start(const Program& p);
Result call(const Function& f, Args args = {}, NamedArgs named = {});
Result make(const Class& c, Args args = {}, NamedArgs named = {});
// o.name(args...), o.name and o.name = v by the object's own class: a member of it or of a registered class above it.
Result call_method(const Program& p, const Self& o, std::string_view name, Args args = {}, NamedArgs named = {});
Result get(const Program& p, const Self& o, std::string_view name);
Outcome set(const Program& p, const Self& o, std::string_view name, const Any& value);

}  // namespace snakehead::registry

// Written by the compiler in <program>_register.cpp; a C name, by which a library's is looked up.
extern "C" const snakehead::registry::Program* snakehead_program();

SNAKEHEAD_EXPORT namespace snakehead {
// (a link error naming snakehead_program: the program was built without modules in [exports] of its snakehead.toml)
inline const registry::Program& program() { return *snakehead_program(); }
}
