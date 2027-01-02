// SPDX-License-Identifier: MIT
#pragma once
// What kinds of values a list of dynamic code ever held (docs/design/list-item-types.md): a list[T] of typed code takes it only where
// every one of them is a T, also of those that are not in it any more. What is in it is looked at where it becomes a typed list, as its items
// get another form then; so a list notes only what goes out of it (list<Any>, leaves), and a value that is appended costs nothing.
#include <cstdint>

namespace snakehead {
struct Descriptor;
class Any;
}
namespace snakehead::dyn {
// A set of kinds. There is one of each set, made once and never freed, so that a list has a word for it
struct Kinds {
    enum Basic : std::uint32_t { None = 1, Bool = 2, Int = 4, Float = 8, Str = 16, List = 32, Dict = 64, Set = 128 };
    std::uint32_t basics = 0;
    // (of the tuples: bit n for one of n items, each place of which has the kinds of `places`, the lengths' one after the other; whole_tuples:
    // a longer one or one deep in another, of whose items nothing is known)
    std::uint32_t lengths = 0;
    static constexpr std::uint32_t most_items = 8, whole_tuples = 1u << 31, most_deep = 4;
    std::uint32_t n = 0;
    const Descriptor* const* types = nullptr;   // any other: an object by its class, a bytes, a function
    const Kinds* const* places = nullptr;
    const Kinds* const* places_of(std::uint32_t length) const
    {
        const Kinds* const* at = places;
        for (std::uint32_t k = 0; k < length; k++)
            if ((lengths >> k & 1) != 0)
                at += k;
        return at;
    }
    bool has_type(const Descriptor* d) const
    {
        for (std::uint32_t i = 0; i < n; i++)
            if (types[i] == d)
                return true;
        return false;
    }
};
// (of a list whose words are not Anys, where the register VM has one for itself: no value of it is asked)
inline constexpr Kinds unasked{};
// Whether a list of dynamic code that held an int is a list[float] for typed code that only reads it, which has a copy whose ints are floats (TODO: no, once
// the standard library's functions take ints themselves; list-item-types.md)
inline constexpr bool int_goes_as_float = true;
// `k` (null: none) and that too
const Kinds* kinds_with(const Kinds* k, std::uint32_t basics, const Descriptor* type = nullptr);
const Kinds* kinds_with_tuple(const Kinds* k, std::uint32_t items, const Kinds* const* places);   // (`places`: each place's whole set, those of `k` in it)
inline const Kinds* kinds_with_whole_tuples(const Kinds* k) { return kinds_with_tuple(k, Kinds::most_items + 1, nullptr); }
const Kinds* kinds_with_all(const Kinds* k, const Kinds* others);   // (both there)
const Kinds* kinds_with_value(const Kinds* k, const Any& x);
bool kinds_know_tuple(const Kinds* k, const Any& x, std::uint32_t deep = 0);   // (x a tuple)
// What a tuple's place had in k
inline const Kinds* kinds_at(const Kinds* k, std::uint32_t items, std::uint32_t i)
{
    return k != nullptr && items <= Kinds::most_items && (k->lengths >> items & 1) != 0 ? k->places_of(items)[i] : nullptr;
}
}  // namespace snakehead::dyn
