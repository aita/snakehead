// SPDX-License-Identifier: MIT
// The sets of kinds that lists of dynamic code held (kinds.hpp): one of each
#include "snakehead/kinds.hpp"

#include <algorithm>
#include <functional>
#include <mutex>
#include <unordered_map>
#include <vector>

#include "snakehead/any.hpp"
#include "snakehead/core.hpp"
#include "snakehead/os.hpp"

namespace snakehead::dyn {
namespace {
struct Made {
    Kinds kinds;
    std::vector<const Descriptor*> types;
    std::vector<const Kinds*> places;
};
std::size_t hash_of(const Made& m)
{
    std::size_t h = m.kinds.basics * 31u + m.kinds.lengths;
    for (const Descriptor* const d : m.types)
        h = h * 1000003u ^ std::hash<const void*>{}(d);
    for (const Kinds* const k : m.places)
        h = h * 1000003u ^ std::hash<const void*>{}(k);
    return h;
}
const Kinds* the_one(Made&& m)
{
    static snakehead::os::mutex guard;
    static auto& all = *new std::unordered_multimap<std::size_t, Made*>;   // (never destroyed: lists have them after the program's end too)
    const std::size_t h = hash_of(m);
    const std::lock_guard<snakehead::os::mutex> hold(guard);
    for (auto [at, end] = all.equal_range(h); at != end; ++at) {
        const Made& o = *at->second;
        if (o.kinds.basics == m.kinds.basics && o.kinds.lengths == m.kinds.lengths && o.types == m.types && o.places == m.places)
            return &o.kinds;
    }
    auto* const made = new Made(std::move(m));
    made->kinds.n = static_cast<std::uint32_t>(made->types.size());
    made->kinds.types = made->types.data();
    made->kinds.places = made->places.data();
    all.emplace(h, made);
    return &made->kinds;
}
std::size_t places_in(std::uint32_t lengths)
{
    std::size_t n = 0;
    for (std::uint32_t k = 1; k <= Kinds::most_items; k++)
        n += (lengths >> k & 1) != 0 ? k : 0;
    return n;
}
Made copy_of(const Kinds* k)
{
    Made m;
    if (k != nullptr) {
        m.kinds.basics = k->basics;
        m.kinds.lengths = k->lengths;
        m.types.assign(k->types, k->types + k->n);
        m.places.assign(k->places, k->places + places_in(k->lengths));
    }
    return m;
}
}  // namespace
const Kinds* kinds_with(const Kinds* k, std::uint32_t basics, const Descriptor* type)
{
    if (k != nullptr && (basics & ~k->basics) == 0 && (type == nullptr || k->has_type(type)))
        return k;
    Made m = copy_of(k);
    m.kinds.basics |= basics;
    if (type != nullptr && (k == nullptr || !k->has_type(type)))
        m.types.insert(std::lower_bound(m.types.begin(), m.types.end(), type, std::less<const Descriptor*>{}), type);
    return the_one(std::move(m));
}
const Kinds* kinds_with_tuple(const Kinds* k, std::uint32_t items, const Kinds* const* places)
{
    const std::uint32_t bit = items <= Kinds::most_items ? 1u << items : Kinds::whole_tuples;
    const bool there = k != nullptr && (k->lengths & bit) != 0;
    if (there && (bit == Kinds::whole_tuples || std::equal(places, places + items, k->places_of(items))))
        return k;
    Made m = copy_of(k);
    if (bit != Kinds::whole_tuples) {
        const auto at = m.places.begin() + static_cast<std::ptrdiff_t>(places_in(m.kinds.lengths & (bit - 1)));
        if (there)
            std::copy(places, places + items, at);
        else
            m.places.insert(at, places, places + items);
    }
    m.kinds.lengths |= bit;
    return the_one(std::move(m));
}
const Kinds* kinds_with_all(const Kinds* k, const Kinds* others)
{
    if (k == nullptr || others == nullptr || k == others)
        return k == nullptr ? others : k;
    k = kinds_with(k, others->basics);
    for (std::uint32_t i = 0; i < others->n; i++)
        k = kinds_with(k, 0, others->types[i]);
    for (std::uint32_t n = 0; n <= Kinds::most_items; n++)
        if ((others->lengths >> n & 1) != 0) {
            const Kinds* places[Kinds::most_items];
            for (std::uint32_t i = 0; i < n; i++)
                places[i] = kinds_with_all(kinds_at(k, n, i), others->places_of(n)[i]);
            k = kinds_with_tuple(k, n, places);
        }
    return (others->lengths & Kinds::whole_tuples) != 0 ? kinds_with_whole_tuples(k) : k;
}
namespace {
const ListObject<Any>& items_of(const Any& tuple) { return *static_cast<const ListObject<Any>*>(tuple.object()); }
const Kinds* with_value(const Kinds* k, const Any& x, std::uint32_t deep)
{
    if (const std::uint32_t basic = basic_kind(x); basic != 0)
        return kinds_with(k, basic);
    if (x.type() != &tuple_type)
        return kinds_with(k, 0, x.type());
    const auto& items = items_of(x).items;
    if (items.size() > Kinds::most_items || deep == Kinds::most_deep)
        return kinds_with_whole_tuples(k);
    const auto n = static_cast<std::uint32_t>(items.size());
    const Kinds* places[Kinds::most_items];
    for (std::uint32_t i = 0; i < n; i++)
        places[i] = with_value(kinds_at(k, n, i), items[i], deep + 1);
    return kinds_with_tuple(k, n, places);
}
}  // namespace
const Kinds* kinds_with_value(const Kinds* k, const Any& x) { return with_value(k, x, 0); }
bool kinds_know_tuple(const Kinds* k, const Any& x, std::uint32_t deep)
{
    const auto& items = items_of(x).items;
    if (items.size() > Kinds::most_items || deep == Kinds::most_deep)
        return (k->lengths & Kinds::whole_tuples) != 0;
    const auto n = static_cast<std::uint32_t>(items.size());
    if ((k->lengths >> n & 1) == 0)
        return false;
    const Kinds* const* const places = k->places_of(n);
    for (std::uint32_t i = 0; i < n; i++) {
        const Any& item = items[i];
        const std::uint32_t basic = basic_kind(item);
        if (basic != 0 ? (places[i]->basics & basic) == 0
                       : item.type() == &tuple_type ? !kinds_know_tuple(places[i], item, deep + 1) : !places[i]->has_type(item.type()))
            return false;
    }
    return true;
}
}  // namespace snakehead::dyn
