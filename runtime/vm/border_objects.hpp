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
    detail::HeapVec<std::int64_t>* index;   // taken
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
};
extern Hooks hooks;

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
