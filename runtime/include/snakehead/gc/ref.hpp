// SPDX-License-Identifier: MIT
/*
 * Ref<T>: a reference field of a heap object, through which the write barrier
 * goes (gc.hpp). Snakehead's `snakehead::member<T>` is this type. A host's
 * own typed reference may be a type of its own, so that it
 * also runs on other hooks, but under the collector it compiles to what this
 * one does: script and host objects refer to each other in one heap with one
 * write barrier.
 *
 * Built from a pointer it needs no barrier: its holder is new, and so grey while
 * a mark is under way (adopt()). Every later store shades what it stores. The
 * holder's trace function traces it (trace()).
 */
#ifndef SNAKEHEAD_GC_REF_HPP
#define SNAKEHEAD_GC_REF_HPP

#include "gc.hpp"
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
#include "shared.hpp"
#endif

namespace snakehead::gc {

template <class T>
class Ref {
public:
    Ref() noexcept = default;
    Ref(T *p) noexcept : p_(p) {}
    Ref(const Ref &) noexcept = default;
    ~Ref() = default;

    Ref &operator=(T *p) noexcept
    {
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
        publish_at(this, p);  /* T7's store entry (shared.hpp) */
#endif
        changed(this);
        p_ = p;
        shade_ref(p);
        return *this;
    }
    Ref &operator=(const Ref &other) noexcept { return *this = other.p_; }

    T *get() const noexcept { return p_; }
    T *operator->() const noexcept { return p_; }
    T &operator*() const noexcept { return *p_; }
    operator T *() const noexcept { return p_; }

    /* Refer to p instead (null: nothing), through the barrier. */
    void reset(T *p) noexcept { *this = p; }

    /* The first reference of a holder that was just made: no step of the collector's ran since it was allocated,
     * so either no mark is under way, or the holder is in the barrier's log and is traced after this. */
    void fresh(T *p) noexcept
    {
#if defined(SNAKEHEAD_GC_STORE_ENTRY) || defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_GC_MINI) || defined(SNAKEHEAD_GC_FREEZE)
        *this = p;
#else
        p_ = p;
#endif
    }

    /* Mark what it refers to (from its holder's trace function). */
    void trace(Tracer &t) const noexcept { t.edge(p_); }

private:
    T *p_ = nullptr;
};

}  // namespace snakehead::gc

#endif
