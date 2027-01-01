// SPDX-License-Identifier: MIT
// What the VM in a compiled program (border.inc) needs of the runtime's own dynamic objects, whose types
// runtime/src/dynamic.cpp keeps to itself: defined there (border_runtime.inc), in a program built with
// SNAKEHEAD_VM_BORDER alone.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string_view>

#include "snakehead/dynamic.hpp"

namespace snakehead::dyn::border {

// The bytes a dict[Any, Any] and a set take: an object of the VM's that becomes one has at least as many
std::size_t dict_size();
std::size_t set_size();

// A dict's table as both sides have it (dict.hpp, HashedTable): the index and the counts are the same
struct DictParts {
    detail::HeapVec<std::uint32_t>* index;   // taken
    std::int64_t used, spent;
    std::size_t front;
    std::uint32_t changes;
};
// o becomes an empty dict (or a set, with a table of n slots), where it is
void dict_begin(Object* o);
void dict_entry(Object* o, const Any& key, const Any& value, bool live, std::int64_t hash);   // the next one
void dict_end(Object* o, const DictParts& parts);
void set_begin(Object* o, std::uint64_t slots);
void set_slot(Object* o, std::uint64_t i, const Any& key, std::int64_t hash, bool dummy);
void set_end(Object* o, std::int64_t fill, std::int64_t used, std::uint64_t finger);
Any set_value(Object* o, bool frozen);
bool is_frozenset(const Any& a);

// The attributes that an object of the VM's has beside its class's table (given after __init__, a class's own): false for
// another object, or where it has none of the name
struct Hooks {
    bool (*get)(const Any& v, std::string_view name, Any& out) = nullptr;
    bool (*set)(const Any& v, std::string_view name, const Any& x) = nullptr;
    const Object* (*behind)(const Object* of) = nullptr;   // the list that a FieldList's `of` stands for, where that is the VM's (typed_over)
    bool (*of_class)(const Descriptor* d, std::string_view name, Any& out) = nullptr;   // C.name, C a class of the VM's
    bool (*set_of_class)(const Descriptor* d, std::string_view name, const Any& x) = nullptr;
    // What m.name(...) calls, m a module that was loaded (its type), or null: found by get, as any attribute. `name` stays where it is
    const Any* (*callee)(const Object* m, const char* name, std::size_t size) = nullptr;
    const Descriptor* module_type = nullptr;
};
extern Hooks hooks;

// For the classes of loaded modules that derive from the program's (derived.inc)
bool has_extra(const Any& v, std::string_view name);   // whether v was given the attribute after its __init__
Any* (*extras_from(const Descriptor* d))(Object* self);   // where the objects of the class d keep those
Any clone_of(const Descriptor* d, const Object* o);   // o copied as an object of the class d (copy.copy)
Any blank_of(const Descriptor* d);   // an object of the class (register_blank) that no __init__ ran on; None: none can be made
// What the class d, or one above it, has for v.name: false, nothing
bool member_from(const Descriptor* d, const Any& v, std::string_view name, Any& out);
// x[0].name(x[1]..., the last nkw by the names kw), by its method there: false, it has none
bool call_from(const Descriptor* d, std::string_view name, const Any* x, std::size_t n, const std::string_view* kw, std::size_t nkw, Any& out);

// An iteration of the VM's over such an object goes on: the entry or the slot at i, and how many there are
struct Shape {
    std::int64_t used;
    std::size_t front, size;
};
Shape dict_shape(const Object* o);
bool dict_at(const Object* o, std::size_t i, Any* key, Any* value);   // false: a dead one
Shape set_shape(const Object* o);
bool set_at(const Object* o, std::size_t i, Any* key);

}  // namespace snakehead::dyn::border
