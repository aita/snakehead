// SPDX-License-Identifier: MIT
// Part of runtime/src/dynamic.cpp in a program that holds the VM (border_objects.hpp)
namespace snakehead::dyn {
bool is_callable(const Any& a) { return callable(a); }
}  // namespace snakehead::dyn

namespace snakehead::dyn::border {
Hooks hooks;
namespace {
using Dict = DictObject<AnyKey, Any>;
// o's cell with what an object just made holds; that one is dropped. (What o held is taken out before.)
template <class T>
T* become(Object* o)
{
    T* const fresh = make<T>();
    char *const to = reinterpret_cast<char*>(o), *const from = reinterpret_cast<char*>(static_cast<Object*>(fresh));
    std::memcpy(to, from, sizeof(T));
    return static_cast<T*>(o);
}
}  // namespace

std::size_t dict_size() { return sizeof(Dict); }
std::size_t set_size() { return sizeof(SetObj); }

void dict_begin(Object* o) { (void)become<Dict>(o); }
void dict_entry(Object* o, const Any& key, const Any& value, bool live, std::int64_t hash)
{
    auto& t = static_cast<Dict*>(o)->table;
    t.entries.push_back({AnyKey{stored(o, key)}, stored(o, value), live, hash});
}
void dict_end(Object* o, const DictParts& p)
{
    auto& t = static_cast<Dict*>(o)->table;
    t.index.swap(*p.index);
    Tracer barrier;   // (a block that another object had: a mark may have passed this one)
    t.index.trace_buffer(barrier);
    t.used = p.used;
    t.spent = p.spent;
    t.front = p.front;
    t.changes = p.changes + 1;
}

void set_begin(Object* o, std::uint64_t slots)
{
    SetObj* const s = become<SetObj>(o);
    table_reset(s, slots);
}
void set_slot(Object* o, std::uint64_t i, const Any& key, std::int64_t hash, bool dummy)
{
    static_cast<SetObj*>(o)->table.in_place(static_cast<std::size_t>(i)) = SetSlot{stored(o, key), hash, static_cast<std::uint8_t>(dummy ? 2 : 1)};
}
void set_end(Object* o, std::int64_t fill, std::int64_t used, std::uint64_t finger)
{
    auto* const s = static_cast<SetObj*>(o);
    s->fill = fill;
    s->used = used;
    s->finger = finger;
}
Any set_value(Object* o, bool frozen) { return Any::of_object(frozen ? &frozenset_desc : &SetObj::descriptor, o); }
bool is_frozenset(const Any& a) { return dyn::is_frozenset(a); }

Shape dict_shape(const Object* o)
{
    const auto& t = static_cast<const Dict*>(o)->table;
    return {t.used, t.front, t.entries.size()};
}
bool dict_at(const Object* o, std::size_t i, Any* key, Any* value)
{
    const auto& e = static_cast<const Dict*>(o)->table.entries[i];
    if (e.live) {
        *key = e.key.a;
        *value = e.value;
    }
    return e.live;
}
Shape set_shape(const Object* o)
{
    const auto* const s = static_cast<const SetObj*>(o);
    return {s->used, 0, static_cast<std::size_t>(s->mask + 1)};
}
bool set_at(const Object* o, std::size_t i, Any* key)
{
    const SetSlot& s = static_cast<const SetObj*>(o)->table[i];
    if (s.state == 1)
        *key = s.key;
    return s.state == 1;
}

}  // namespace snakehead::dyn::border
