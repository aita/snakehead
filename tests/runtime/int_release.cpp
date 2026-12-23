// Eager freeing (docs/design/integers.md section 7): snakehead::gc::release and the helpers the
// compiler writes (drop, replace, own::add and the others). A released cell is the next one
// its size class gives (a large object's, the next of its class); a constant outside the heap, a
// small word and the cell the result still names are left alone; during a mark nothing is given
// back; the pacing count goes back.
// Building in place, and a job's send() of a big int. A dict key's hash allocates nothing.
// Built and run by tests/runtime_test.py (with the collector's debug checks, which fill a freed
// cell with a pattern); exits 0 when every check holds.
// runtime_test: not gc-mini (the mini collector gives nothing back at release(), and has no pacing count)
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <string>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL %s\n", what);
        ++failures;
    }
}

std::string text(Int v) { return to_text(v); }

const void* cell(Int v) { return bigint::big_of(v.word()); }

// 3 << shift: a big int made at run time (in the heap)
Int big(int shift) { return lshift(Int(3), Int(shift)); }

}  // namespace

int main()
{
#if SNAKEHEAD_BIGINT
    {
        // a dict key's hash makes no int (a host's lookup may not allocate), and a 64-bit value's
        // is its int's, big ones too
        const str red("a str longer than any kept in the word, so that it is made first");
        const std::uint64_t before = ctx().allocations;
        const std::int64_t wide = std::int64_t{1} << 62;
        const std::uint64_t hw = hash_key(wide), hd = hash_key(2.5), hs = hash_key(red);
        const std::uint64_t ht = hash_key(std::make_pair(wide, 2.5)), hn = hash_key(-wide - 5);
        expect(ctx().allocations == before, "hash_key of an int64, a float, a str and a pair allocates nothing");
        expect(hw == hash_key(Int(wide)) && hn == hash_key(Int(-wide - 5)), "an int64's key hash is its int's");
        (void)hd;
        (void)hs;
        (void)ht;
        // a u64 at or above 2**63 is the int it is, not the negative int64 of its bits
        for (const std::uint64_t u : {std::uint64_t{1} << 63, ~std::uint64_t{0}, (std::uint64_t{1} << 62) + 7, std::uint64_t{5}})
            expect(hash_key(u) == hash_key(Int::from_u64(u)), "a u64's key hash is its int's");
    }
    {
        // range() past 64 bits, its start 2**51 steps from the edge: counted from a base, every
        // value exact (no longer cut at the edge); a counter that is the variable runs to the
        // edge and its loop faults there (range_cut), not at the start
        const Int from = Int((std::int64_t{1} << 62)) * Int(2) - Int(std::int64_t{1} << 51);
        const Int to = Int((std::int64_t{1} << 62)) * Int(4);
        std::int64_t a = -1, b = -1;
        Int base = 0;
        range_bounds(from, to, 1, a, b, &base);
        expect(base == from && a == 0 && b == INT64_MAX, "a range past 64 bits counts from its start");
        bool cut = false;
        range_bounds(from, to, 1, a, b, nullptr, &cut);
        expect(cut && a == from.value() && b == INT64_MAX, "a raw counter's range past 64 bits is cut, flagged");
        cut = false;
        range_bounds(Int(3), Int(10), 1, a, b, nullptr, &cut);
        expect(!cut && a == 3 && b == 10 && !range_cut(cut), "a 64-bit range is not cut");
    }
    {
        // a released cell is the next its class gives, and the count goes back
        const Int a = big(100);
        const void* at = cell(a);
        const std::uint64_t before = gc::allocated_bytes();
        drop(a, Int(0));
        expect(gc::allocated_bytes() < before, "the pacing count goes back");
        const Int b = big(101);
        expect(cell(b) == at, "the released cell is taken next");
        expect(text(b) == "7605903601369376408980219232256", "the new value in it is whole");
    }
    {
        // the result's own cell is not given back
        const Int a = big(100);
        const void* at = cell(a);
        drop(a, a);
        const Int b = big(100);
        expect(cell(b) != at && text(a) == text(b), "a value the result still names is kept");
    }
    {
        // a constant outside the heap and a small word: left alone
        static constexpr bigint::Constant<3> k{&bigint::Big::gc_type, 3, 3, {0, 0, 1}};
        const Int c = bigint::constant_int(k);
        drop(c, Int(0));
        drop(Int(7), Int(0));
        expect(text(c) == "1152921504606846976", "a constant is not released");
    }
    {
        // replace(): the old value given back after the new one is stored
        Int v = big(200);
        const void* at = cell(v);
        replace(v, v + Int(1));
        expect(text(v) == text(big(200) + Int(1)), "replace stores the new value");
        const Int w = big(100);
        expect(cell(w) == at || cell(v) != at, "the old value's cell is free again");
    }
    {
        // own::: owned operands given back once the result is made, the others kept
        const Int p = big(90);
        const Int sum = own::add<2>(p, own::mul<0>(p, p));
        expect(text(sum) == text(p + p * p), "own::add of a product");
        expect(text(p) == text(big(90)), "an operand not owned is kept");
        const Int t = big(95);
        const Int same = own::mul<3>(t, Int(1));
        expect(text(same) == text(big(95)), "x * 1 makes a new cell before x is given back");
        const Int n = own::neg(big(97));
        expect(text(-n) == text(big(97)), "own::neg");
        // // and %: the owned operands given back
        Int q;
        expect(own::floordiv<1>(big(100) + Int(5), big(50), q) && text(q) == text(floordiv(big(100) + Int(5), big(50))), "own::floordiv");
        expect(text(own::mod<3>(big(100) + Int(5), big(50) * Int(1))) == text((big(100) + Int(5)) % big(50)), "own::mod");
    }
    {
        // building in place: an owned big first operand's cell holds the result when it fits
        Int s = big(200) + big(100);
        const void* at = cell(s);
        s = own::add<1>(s, big(150));
        expect(cell(s) == at && text(s) == text(big(200) + big(100) + big(150)), "add in place");
        s = own::sub<1>(s, big(100));
        expect(cell(s) == at && text(s) == text(big(200) + big(150)), "sub in place");
        s = own::mul<1>(s, Int(3));
        expect(cell(s) == at && text(s) == text((big(200) + big(150)) * Int(3)), "mul in place");
        s = own::add<1>(s, s);
        expect(cell(s) == at && text(s) == text((big(200) + big(150)) * Int(6)), "s + s in place");
        s = own::mul<1>(s, s);
        expect(cell(s) != at && text(s) == text(((big(200) + big(150)) * Int(6)) * ((big(200) + big(150)) * Int(6))), "past the capacity: a new cell");
        Int t = big(200);
        t = own::sub<1>(t, t);
        expect(t == Int(0) && t.is_small(), "to a small word");
        // a constant is never written into
        static constexpr bigint::Constant<4> k{&bigint::Big::gc_type, 4, 4, {0, 0, 0, 1}};
        const Int c = bigint::constant_int(k);
        const Int d = own::add<1>(c, Int(1));
        expect(cell(d) != cell(c) && text(c) == "1237940039285380274899124224", "a constant is not built in");
        // a job's send(): a big int copied into the current heap
        const Int e = send(big(120));
        expect(text(e) == text(big(120)) && cell(e) != cell(big(120)), "send copies a big int");
    }
    {
        // a large object (over 256 bytes): a medium cell goes back to its class, taken next by
        // the next large object of that class; a run's pages go back to the range
        const Int a = big(3000);
        const void* at = cell(a);
        const std::uint64_t before = gc::allocated_bytes();
        drop(a, Int(0));
        expect(gc::allocated_bytes() < before, "a large object: the pacing count goes back");
        const Int b = big(3001);
        expect(cell(b) == at, "a large object: the released medium cell is taken next");
        expect(text(b) == text(lshift(Int(3), Int(3001))), "a large object: the new value in it is whole");
        const Int r = big(200000);
        const std::uint64_t with_run = gc::allocated_bytes();
        drop(r, Int(0));
        expect(gc::allocated_bytes() < with_run, "a run: the pacing count goes back");
        const Int r2 = big(200000);
        expect(text(r2 % Int(1000003)) == text(lshift(Int(3), Int(200000)) % Int(1000003)), "a run: a new one after it is whole");
        expect(text(b) == text(lshift(Int(3), Int(3001))), "a large object kept is untouched");
    }
    {
        // during a mark nothing is given back
        gc::set_test_mode(true);
        const Int a = big(100);
        const void* at = cell(a);
        (void)gc::collect_step();
        if (gc::marking()) {
            drop(a, Int(0));
            const Int b = big(100);
            expect(cell(b) != at, "nothing released during a mark");
        }
        while (gc::marking() || gc::sweeping())
            (void)gc::collect_step();
        gc::set_test_mode(false);
    }
#endif
    if (failures == 0)
        std::printf("int_release: all checks hold\n");
    return failures == 0 ? 0 : 1;
}
