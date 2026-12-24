// SPDX-License-Identifier: MIT
// snakehead::array (array.hpp): every typecode's width and ends, the operations on the elements,
// the bytes (as struct and a C API read them), the range messages and the lent count. Built and run by tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <cstring>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok && ++failures <= 20)
        std::printf("FAIL %s\n", what);
}

void ints(char code, std::int64_t low, std::int64_t high, int width)
{
    const auto a = array<Int>::of_code(code);
    a.append(low);
    a.append(high);
    a.append(0);
    expect(a.size() == Int(3), "size");
    expect(a.itemsize() == Int(width), "itemsize");
    expect(a[0] == Int(low) && a[1] == Int(high) && a[-1] == Int(0), "the ends");
    expect(a.tobytes().size() == Int(3 * width), "tobytes");
    expect(detail::array_range_error(code, Int(low)) == nullptr && detail::array_range_error(code, Int(high)) == nullptr, "in range");
    if (width < 8) {
        expect(detail::array_range_error(code, Int(low) - Int(1)) != nullptr, "below");
        expect(detail::array_range_error(code, Int(high) + Int(1)) != nullptr, "above");
    }
}

}  // namespace

int main()
{
    ints('b', -128, 127, 1);
    ints('B', 0, 255, 1);
    ints('h', -32768, 32767, 2);
    ints('H', 0, 65535, 2);
    ints('i', INT32_MIN, INT32_MAX, 4);
    ints('I', 0, UINT32_MAX, 4);
    ints('q', INT64_MIN, INT64_MAX, 8);

    const auto a = array<Int>::of_code('I');
    for (std::int64_t i = 0; i < 10000; ++i)
        a.append(i * 7);
    a.insert(0, 5);
    a.insert(-1, 6);
    expect(a[0] == Int(5) && a[a.size() - Int(2)] == Int(6), "insert");
    expect(a.pop(0) == Int(5) && a.pop() == Int(9999 * 7) && a.pop() == Int(6), "pop");
    a.remove(7);
    expect(a.index(14) == Int(1) && a.count(14) == Int(1) && !a.contains(7), "remove, index, count");
    a.reverse();
    expect(a[-1] == Int(0) && a[0] == Int(9998 * 7), "reverse");
    const auto copy = a.copy();
    expect(a.equals(copy), "equals");
    copy.extend(copy);
    expect(copy.size() == a.size() * Int(2), "extend with itself");
    std::int64_t total = 0, listed = 0;
    for (const Int v : a)
        total += v.value();
    for (const Int v : a.tolist())
        listed += v.value();
    expect(total == listed, "iteration");

    // the bytes are the elements, side by side, as a C API reads them
    const auto h = array<Int>::of_bytes('H', bytes(std::string_view("\x01\x02\x03\x04", 4)));
    std::uint16_t raw[2];
    std::memcpy(raw, h.data(), 4);
    expect(h.size() == Int(2) && h[0] == Int(raw[0]) && h[1] == Int(raw[1]), "frombytes");
    expect(ByteView(h).size == 4, "ByteView");

    const auto f = array<double>::of_code('f');
    f.append(1.5);
    f.append(1e39);
    expect(f[0] == 1.5 && std::isinf(f[1]) && f.itemsize() == Int(4), "floats");
    const auto d = array<double>::of_code('d');
    d.append(1.5);
    expect(!d.equals(f) && d.tobytes().size() == Int(8), "doubles");

    // a lent buffer: elements change, the length does not (a change would be a BufferError)
    a.lend();
    std::uint8_t* at = a.data();
    a.set(0, 1);
    a.extend(array<Int>::of_code('I'));
    expect(a.data() == at && a[0] == Int(1), "lent");
    a.unlend();
    a.append(2);
    // a list's items in one go, more than a chunk of them
    list<Int> many;
    for (std::int64_t i = 0; i < 3000; ++i)
        many.append(i);
    const auto w = array<Int>::of_list('i', many);
    expect(w.size() == Int(3000) && w[2999] == Int(2999) && w[1024] == Int(1024), "of_list");

    if (failures != 0)
        return 1;
    std::printf("array: all checks passed\n");
    return 0;
}
