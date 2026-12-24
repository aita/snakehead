// The two answers a microcontroller's build takes from tables of their own (is_printable() for
// repr(), decimal_value() for int()) against record()'s, for every code point. Built and run by
// tests/runtime_test.py; exits 0 when all agree.
#include "../../runtime/src/unicode_data.hpp"

#include <cstdio>

using namespace snakehead::unicode;

int main()
{
    int failures = 0;
    int run = 0;   // the decimal digits just before c
    for (char32_t c = 0; c < 0x110000; c++) {
        const bool decimal_c = (record(c).flags & decimal) != 0;
        const int value = c >= 0x80 && decimal_c ? run % 10 : -1;
        run = decimal_c ? run + 1 : 0;
        if (is_printable(c) != ((record(c).flags & printable) != 0) || (c >= 0x80 && decimal_value(c) != value)) {
            if (failures++ < 10)
                std::printf("FAIL U+%04X\n", static_cast<unsigned>(c));
        }
    }
    std::printf("unicode_small: %d differ\n", failures);
    return failures == 0 ? 0 : 1;
}
