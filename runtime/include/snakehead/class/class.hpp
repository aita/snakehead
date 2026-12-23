// SPDX-License-Identifier: MIT
/*
 * snakehead::Class: the identity and the ancestry of a class, and nothing else.
 *
 * Python and an engine want different things of a class, and share only who it
 * is and what it derives from: a script class derived from an engine class must
 * get the same answer from `isinstance(x, Sprite)` as from the host's own "is
 * this a Sprite". So that much is one type, here, which both build on:
 *
 * - Snakehead's runtime: a `snakehead::Descriptor` (names, the MRO, reflection,
 *   protocol tables) refers to its Class;
 * - an engine: its own class type derives from Class and adds what it knows
 *   (sizes, hook bits, the factory, ...).
 *
 * The ancestry is HotSpot's scheme: a display of the primary chain (the base
 * of layout, all there is under single inheritance), so that a subtype test is
 * one load and one compare, and a secondary list of the other ancestors, which
 * multiple inheritance would fill. What a language allows is its own decision;
 * Class only keeps the door open. The MRO and super() are Python's, so they are
 * not here.
 *
 * Header only, on the C++20 standard library alone: no exceptions, no RTTI, and
 * it includes nothing else of the runtime, so a program can use it without the
 * rest of the runtime (a test keeps it so). Every function is noexcept. A
 * Class holds no heap object, and the collector (snakehead::gc) never reads
 * one: its gc::Type names a Class by a forward declaration only.
 *
 * What a Class holds:
 *
 *   name                     as the class's owner names it
 *   id                       class_id(module, name): FNV-1a (64 bits) of
 *                            `module.name`, the function Snakehead's type ids
 *                            use; 0 for none. Stable across processes as long
 *                            as the name given is: a maker whose class names
 *                            carry something per process gives the stable part
 *   base                     the primary (layout) base; null for a root
 *   depth, display           the primary chain: display[i] is the ancestor of
 *                            depth i, and display[depth] is the class itself
 *   secondary, secondary_count
 *                            the ancestors not on the primary chain,
 *                            transitively; empty under single inheritance
 *   flags                    ClassFlags::FINAL
 *
 * Names of modules, the MRO, members and anything else a language or an
 * engine knows of a class are not here.
 *
 * The contract:
 *
 * 1. A class's ancestry never changes while anything refers to it. is_a()
 *    reads it with no lock. A class made at run time gets its display before
 *    it is published, and its owner keeps the display while instances or other
 *    classes point to the class.
 * 2. The ancestry is well formed (well_formed()): the display is the base's
 *    display followed by the class, the depth is the base's plus one, no
 *    ancestor is FINAL, and a secondary count comes with its list. is_a()
 *    trusts it; whoever makes classes at run time checks it before publishing
 *    one.
 * 3. One class, one object. A subtype test compares addresses, so every user
 *    of a class (an engine and every script binding) must name the same Class
 *    object. That is why a script class derived from a host class has the
 *    host's own Class object as its Class.
 * 4. Single inheritance costs one load and one compare: is_a(c, b) reads
 *    b.depth and c.display[b.depth]. The secondary list is read only when that
 *    fails, and is empty for every class of single inheritance. Speed-ups for
 *    long lists wait for a need.
 * 5. A class holds no heap object (see above).
 *
 * Its tests are in snakehead/runtime/tests/class/ (`python
 * runtime/tests/class/build.py` from snakehead/; --sanitize for ASan and
 * UBSan).
 */
#ifndef SNAKEHEAD_CLASS_CLASS_HPP
#define SNAKEHEAD_CLASS_CLASS_HPP

#include <cstddef>
#include <cstdint>

namespace snakehead {

/* Class::flags. */
struct ClassFlags {
    /* no class may derive from it */
    static constexpr std::uint32_t FINAL = 1u << 0;
};

/* A class: constant for the classes a compiler emits and for an engine's
 * built-in ones; made at run time by whoever registers classes then (a
 * host's registry), which owns its display and keeps it while instances
 * point to the class.
 *
 * An aggregate (fields in this order), so that a constant class is a constant
 * initializer and needs no code at start-up. */
struct Class {
    const char *name = nullptr;     /* as the class's owner names it ("Sprite", "__main__.Shape") */
    std::uint64_t id = 0;           /* class_id(module, name); 0: none */
    const Class *base = nullptr;    /* the primary (layout) base; null: a root */
    std::uint32_t depth = 0;        /* the length of its primary chain above it (0: a root) */
    /* depth + 1 entries, root first: display[i] is its primary ancestor of
     * depth i, and display[depth] is itself */
    const Class *const *display = nullptr;
    /* the ancestors not on the primary chain, transitively; usually none */
    const Class *const *secondary = nullptr;
    std::uint32_t secondary_count = 0;
    std::uint32_t flags = 0;        /* ClassFlags */
};

/* Whether c is b or derives from it. */
inline bool is_a(const Class &c, const Class &b) noexcept
{
    /* single inheritance: one load, one compare */
    if (b.depth <= c.depth && c.display[b.depth] == &b)
        return true;
    /* only with multiple inheritance */
    for (std::uint32_t i = 0; i < c.secondary_count; ++i)
        if (c.secondary[i] == &b)
            return true;
    return false;
}

/* A class id: FNV-1a (64 bits) of the fully qualified name `module.name`
 * ("__main__.Shape", "host.Sprite"). Stable across builds and processes
 * when the names are (a maker whose class names carry something per process
 * passes their stable part here); the same function as Snakehead's type ids
 * (its runtime's type_id). */
constexpr std::uint64_t class_id_step(std::uint64_t h, const char *s) noexcept
{
    for (; *s != '\0'; ++s)
        h = (h ^ static_cast<unsigned char>(*s)) * 0x100000001b3ull;
    return h;
}
constexpr std::uint64_t class_id(const char *module, const char *name) noexcept
{
    return class_id_step((class_id_step(0xcbf29ce484222325ull, module) ^ static_cast<unsigned char>('.')) *
                             0x100000001b3ull,
                         name);
}

/* The number of entries of the display of a class whose primary base is base
 * (null: a root). */
constexpr std::size_t display_length(const Class *base) noexcept
{
    return base ? std::size_t(base->depth) + 2 : 1;
}

/* Write the display of self, whose primary base is base (null: a root), into
 * out (display_length(base) entries): base's display, then self. For a class
 * made at run time; a constant class writes its display as a constant array. */
inline void fill_display(const Class *base, const Class *self, const Class **out) noexcept
{
    std::size_t n = 0;
    if (base)
        for (; n <= base->depth; ++n)
            out[n] = base->display[n];
    out[n] = self;
}

/* Whether c's ancestry is consistent: its display ends with itself and is its
 * base's display followed by itself, no ancestor of it is FINAL, and its
 * secondary list is there when it says so. (For tests and for classes made at
 * run time; the subtype test trusts it.) */
inline bool well_formed(const Class &c) noexcept
{
    if (!c.display || c.display[c.depth] != &c)
        return false;
    if (!c.base)
        return c.depth == 0 && (c.secondary_count == 0 || c.secondary != nullptr);
    if (c.base->depth + 1 != c.depth || (c.base->flags & ClassFlags::FINAL) != 0)
        return false;
    for (std::uint32_t i = 0; i < c.depth; ++i)
        if (c.display[i] != c.base->display[i])
            return false;
    if (c.secondary_count != 0 && c.secondary == nullptr)
        return false;
    for (std::uint32_t i = 0; i < c.secondary_count; ++i)
        if (!c.secondary[i] || (c.secondary[i]->flags & ClassFlags::FINAL) != 0)
            return false;
    return true;
}

}  // namespace snakehead

#endif
