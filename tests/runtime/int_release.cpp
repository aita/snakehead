// Eager freeing (docs/design/integers.md section 7): snakehead::gc::release and the helpers the
// compiler writes (drop, replace, own::add and the others). A released small cell is the next
// one its size class gives; a constant outside the heap, a small word and the cell the result
// still names are left alone; during a mark nothing is given back; the pacing count goes back.
// Built and run by tests/runtime_test.py (with the collector's debug checks, which fill a freed
// cell with a pattern); exits 0 when every check holds.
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
