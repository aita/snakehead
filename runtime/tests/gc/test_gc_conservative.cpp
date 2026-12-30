// SPDX-License-Identifier: MIT
/*
 * Words of no known kind (conservative.hpp): an object found by its address and by a tagged one, and by no other where
 * the exact one is asked for; from a range of memory by any address in it, its last byte and one past its end, for a
 * small cell, a medium one, a run of pages and an object with a vtable; what a container's block holds; and words that
 * are no address at all, or one in a freed run of pages.
 */
#include "check.hpp"

#include "snakehead/gc/conservative.hpp"
#include "snakehead/gc/gc.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>

using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;
namespace conservative = snakehead::gc::conservative;

namespace {

int finalized = 0;
void count(Object *) noexcept { ++finalized; }
/* (nothing in it is traced, as in a container's block) */
const Type plain{8, nullptr, &count, false, 1};
const Type block{8, nullptr, &count, false, 1};

Object *make(std::size_t bytes, const Type &type = plain, std::size_t offset = 0) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(bytes, &p) != Status::ok)
        return nullptr;
    const Type *t = &type;
    char *at = static_cast<char *>(p) + offset;
    std::memcpy(at, &t, sizeof t);
    auto *o = reinterpret_cast<Object *>(at);
    return snakehead::gc::adopt(p, o) == Status::ok ? o : nullptr;
}

/* The words a root tracer finds, as on a stack. */
struct Words {
    std::uintptr_t w[4] = {};
};
void trace_words(Tracer &t, void *data) noexcept
{
    const auto *s = static_cast<const Words *>(data);
    conservative::mark_range(t, s->w, s->w + 4, &block);
}

std::uintptr_t address(const Object *o) noexcept { return reinterpret_cast<std::uintptr_t>(o); }

/* Whether an object of `bytes` bytes outlives a collection when a word names the byte `at` of its cell. */
bool kept_by(Heap &heap, std::size_t bytes, std::size_t at, std::size_t offset = 0) noexcept
{
    static Words words;
    words = Words{};
    static Heap *added = nullptr;
    if (added != &heap) {
        added = &heap;
        if (snakehead::gc::add_root_tracer(&trace_words, &words) != Status::ok)
            return false;
    }
    Object *const o = make(bytes, plain, offset);
    words.w[2] = address(o) - offset + at;
    finalized = 0;
    if (snakehead::gc::collect() != Status::ok)
        return false;
    const bool kept = finalized == 0;
    words.w[2] = 0;
    return snakehead::gc::collect() == Status::ok && finalized == 1 && kept;
}

}  // namespace

TEST(gc_conservative_finds_an_object_by_its_address)
{
    Heap heap;
    Heap::Scope scope(heap);
    for (const std::size_t bytes : {std::size_t{16}, std::size_t{200}, std::size_t{4000}, std::size_t{300000}}) {
        Object *const o = make(bytes);
        CHECK(conservative::is_object(o));
        CHECK(conservative::object_of(address(o)) == o);
        CHECK(conservative::object_of(address(o) + 1) == o);   /* a big int's word */
        CHECK(conservative::object_of(address(o) + 8) == nullptr);
        CHECK(conservative::object_of(address(o) + 2) == nullptr);
        CHECK(!conservative::is_object(reinterpret_cast<const char *>(o) + 8));
    }
    Object *const shifted = make(64, plain, snakehead::gc::header_after_vtable);
    CHECK(conservative::is_object(shifted));
    CHECK(conservative::object_of(address(shifted) - snakehead::gc::header_after_vtable) == shifted);
    for (const std::uintptr_t w : {std::uintptr_t{0}, std::uintptr_t{1}, std::uintptr_t{8}, ~std::uintptr_t{0}, ~std::uintptr_t{0} << 48, address(shifted) & ~std::uintptr_t{0xffff},
                                   address(shifted) | 0xfff8})
        CHECK(conservative::object_of(w) == nullptr);
    int here = 0;
    CHECK(conservative::object_of(reinterpret_cast<std::uintptr_t>(&here) & ~std::uintptr_t{7}) == nullptr);
}

TEST(gc_conservative_range_takes_any_address_in_an_object)
{
    Heap heap;
    Heap::Scope scope(heap);
    /* (cells filled to the last byte, so that one past the object is one past its cell) */
    for (const std::size_t bytes : {std::size_t{64}, std::size_t{256}, std::size_t{4096}, std::size_t{70000}, std::size_t{300000}})
        for (const std::size_t at : {std::size_t{0}, std::size_t{1}, std::size_t{8}, bytes / 2 + 3, bytes - 1, bytes})
            CHECK(kept_by(heap, bytes, at));
    CHECK(kept_by(heap, 64, 0, snakehead::gc::header_after_vtable));
    CHECK(kept_by(heap, 64, 33, snakehead::gc::header_after_vtable));
    CHECK(!kept_by(heap, 300000, 300000 + 4096));
}

TEST(gc_conservative_range_marks_what_a_block_holds)
{
    Heap heap;
    Heap::Scope scope(heap);
    Words words;
    CHECK(snakehead::gc::add_root_tracer(&trace_words, &words) == Status::ok);
    for (const std::size_t bytes : {std::size_t{128}, std::size_t{2000}, std::size_t{200000}}) {
        Object *const b = make(bytes, block), *const element = make(32), *const big = make(32), *const inside = make(64);
        auto *const slots = reinterpret_cast<std::uintptr_t *>(b);
        slots[3] = address(element);
        slots[bytes / 8 - 1] = address(big) + 1;
        slots[5] = address(inside) + 24;   /* (an element is an object's address: no other keeps one) */
        words.w[0] = address(b) + 40;
        finalized = 0;
        CHECK(snakehead::gc::collect() == Status::ok);
        CHECK_EQ(finalized, 1);
        words.w[0] = 0;
        CHECK(snakehead::gc::collect() == Status::ok);
        CHECK_EQ(finalized, 4);
    }
}

/* A freed run of pages waits as a spare, its pages this heap's still: a word into one after the first, which has no
 * header, names no object (AddressSanitizer reports a read of the spare: test_gc.cpp). */
TEST(gc_conservative_range_reads_nothing_of_a_freed_run)
{
    Heap heap;
    Heap::Scope scope(heap);
    Words words;
    CHECK(snakehead::gc::add_root_tracer(&trace_words, &words) == Status::ok);
    const std::uintptr_t a = address(make(300000));
    finalized = 0;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 1);
    for (std::size_t at = 0; at < 300000; at += 30000) {
        CHECK(snakehead::gc::contains(heap, reinterpret_cast<const void *>(a + at)));
        CHECK(conservative::object_of(a + at) == nullptr);
        words.w[at / 30000 % 4] = a + at + 1;
    }
    CHECK(snakehead::gc::collect() == Status::ok);
}
