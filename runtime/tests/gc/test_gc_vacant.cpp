// SPDX-License-Identifier: MIT
/*
 * A page whose objects all died serves objects of another size (gc.cpp, vacant_of_another()). Taken while a
 * sweep is under way that has still to come to it, it must not lose what was just made in it.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"

#include <cstdint>
#include <cstring>
#include <new>
#include <vector>

using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

template <std::size_t Words>
struct Sized : Object {
    static const Type info;
    std::uint64_t words[Words] = {};
};
template <std::size_t Words>
const Type Sized<Words>::info{sizeof(Sized<Words>), nullptr};

template <class T>
T *make(std::uint64_t value) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(T), &p) != Status::ok)
        return nullptr;
    const Type *type = &T::info;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    T *o = ::new (p) T();
    snakehead::gc::set_constructing(outer);
    for (std::uint64_t &w : o->words)
        w = value;
    return o;
}

void trace_kept(Tracer &t, void *data) noexcept
{
    for (Object *o : *static_cast<std::vector<Object *> *>(data))
        t.mark(o);
}

using Small = Sized<3>;
using Other = Sized<9>;

}  // namespace

TEST(gc_vacant_page_of_another_size_during_a_sweep)
{
    Heap heap;
    Heap::Scope scope(heap);
    std::vector<Object *> kept;
    CHECK(snakehead::gc::add_root_tracer(&trace_kept, &kept) == Status::ok);
    /* forty pages of small objects, all dead: vacant */
    for (int i = 0; i < 80'000; ++i)
        CHECK(make<Small>(1) != nullptr);
    CHECK(snakehead::gc::collect() == Status::ok);
    const std::uint64_t pages = snakehead::gc::stats().pages;
    /* a mark and a sweep a page at a time, objects of another size made and kept during the sweep */
    snakehead::gc::set_test_mode(true);
    snakehead::gc::request_mark();
    for (int i = 0; i < 100 && !snakehead::gc::sweeping(); ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(snakehead::gc::sweeping());
    std::uint64_t made = 0;
    while (snakehead::gc::sweeping()) {
        for (int i = 0; i < 300; ++i) {
            kept.push_back(make<Other>(++made));
            CHECK(kept.back() != nullptr);
        }
        CHECK(snakehead::gc::collect_step() == Status::ok);
    }
    CHECK(made > 1000);
    snakehead::gc::set_test_mode(false);
    /* what the sweep took by mistake would be made again now, over what is kept */
    for (int i = 0; i < 20'000; ++i)
        CHECK(make<Other>(0) != nullptr);
    std::uint64_t whole = 0;
    for (std::size_t i = 0; i < kept.size(); ++i) {
        const auto *o = static_cast<const Other *>(kept[i]);
        bool same = true;
        for (const std::uint64_t w : o->words)
            same = same && w == i + 1;
        whole += same ? 1 : 0;
    }
    CHECK_EQ(whole, made);
    CHECK(pages > 0);
    snakehead::gc::remove_root_tracer(&trace_kept, &kept);
}
