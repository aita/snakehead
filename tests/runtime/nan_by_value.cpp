// SPEC.md 4.3 rows 5, 7, 8 and 8a, which CPython answers otherwise (8.1 item 13): a negative float to a fractional
// power is a nan with no error (row 5), and a nan in a container is the same as one of its bits. Built and run by
// tests/runtime_test.py.
#include "snakehead/snakehead.hpp"

#include <cmath>
#include <cstdio>
#include <limits>
#include <tuple>
#include <variant>
#include <utility>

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

const double qnan = std::numeric_limits<double>::quiet_NaN();

}  // namespace

int main()
{
    // row 5
    expect(std::isnan(fpow(-8.0, 0.5)), "(-8.0) ** 0.5 is a nan");
    expect(std::isnan(fpow(-1.0, 1.0 / 3.0)), "(-1.0) ** (1/3) is a nan");
    expect(fpow(-2.0, 3.0) == -8.0, "(-2.0) ** 3.0 is -8.0");
    expect(!raised(), "no exception is pending");

    // row 8: the first items that are not the same decide, and a nan is the same as one of its bits
    using P = std::tuple<double, Int>;
    expect(py_lt(P{qnan, 1}, P{qnan, 2}), "(nan, 1) < (nan, 2)");
    expect(!py_lt(P{qnan, 2}, P{qnan, 1}), "(nan, 2) < (nan, 1) is False");
    expect(py_le(P{qnan, 1}, P{qnan, 1}) && py_ge(P{qnan, 1}, P{qnan, 1}), "(nan, 1) <= (nan, 1) <= (nan, 1)");
    expect(!py_lt(P{qnan, 1}, P{-qnan, 2}) && !py_gt(P{qnan, 1}, P{-qnan, 2}), "(nan, 1) and (-nan, 2) have no order");
    expect(!py_lt(P{qnan, 1}, P{1.0, 2}), "(nan, 1) < (1.0, 2) is False");
    expect(!py_lt(P{1.0, 2}, P{qnan, 1}), "(1.0, 2) < (nan, 1) is False");
    expect(py_lt(P{1.0, 1}, P{1.0, 2}), "(1.0, 1) < (1.0, 2)");
    expect(!py_lt(P{1.0, 2}, P{1.0, 2}), "(1.0, 2) < (1.0, 2) is False");
    expect(py_lt(std::pair<Int, double>{1, 5.0}, std::pair<Int, double>{2, qnan}), "(1, 5.0) < (2, nan)");
    expect(!py_lt(std::pair<Int, double>{1, qnan}, std::pair<Int, double>{1, 0.0}), "(1, nan) < (1, 0.0) is False");

    // rows 7 and 8a: in ==, in a list's searches and as a key a nan is itself, by its bits, and no other nan
    const double other = -qnan;
    expect(py_eq(P{qnan, 1}, P{qnan, 1}) && !py_eq(P{qnan, 1}, P{other, 1}), "(nan, 1) == (nan, 1), and not (-nan, 1)");
    expect(!py_eq(qnan, qnan), "nan == nan is False");
    using U = snakehead::Union<double, Int>;
    expect(!py_eq(U{qnan}, U{qnan}) && item_eq(U{qnan}, U{qnan}), "a union's nan: == is False, an item is itself");
    list<double> ds;
    ds.append(1.0);
    ds.append(other);
    ds.append(qnan);
    expect(ds.index(qnan) == 2 && ds.index(other) == 1 && ds.count(qnan) == 1 && ds.count(1.0) == 1, "a list finds each nan");
    set<double> keys;
    keys.add(qnan);
    keys.add(qnan);
    keys.add(other);
    expect(keys.size() == 2 && keys.contains(qnan) && !raised(), "two nans of other bits are two keys");

    // min, max and sort with a nan in a tuple: no error, the same order
    list<P> xs;
    xs.append(P{qnan, 2});
    xs.append(P{qnan, 1});
    xs.append(P{0.5, 3});
    const P lo = list_min(xs);
    expect(std::isnan(std::get<0>(lo)) && std::get<1>(lo) == 1, "min: (nan, 1) is less than (nan, 2)");
    const P hi = list_max(xs);
    expect(std::isnan(std::get<0>(hi)) && std::get<1>(hi) == 2, "max keeps (nan, 2)");
    xs.sort();
    expect(!raised(), "sorting tuples with a nan raises nothing");
    expect(std::get<1>(xs.unchecked(0)) == 1 && std::get<1>(xs.unchecked(1)) == 3 && std::get<1>(xs.unchecked(2)) == 2,
           "the order CPython's sort gives one nan object");

    list<Int> ys;
    ys.append(3);
    ys.append(1);
    ys.append(2);
    ys.sort_by([](Int y) { return P{qnan, y.value()}; });
    expect(!raised(), "sorting by tuple keys with a nan raises nothing");
    expect(ys.unchecked(0) == 1 && ys.unchecked(1) == 2 && ys.unchecked(2) == 3, "keys of one nan are in the order of what follows it");

    return failures == 0 ? 0 : 1;
}
