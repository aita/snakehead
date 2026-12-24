// The two answers a microcontroller's build takes from tables of their own (snk_unicode_is_printable()
// for repr(), snk_unicode_decimal_value() for int()) against the records', for every code point. Built and run by
// tests/runtime_test.py; exits 0 when all agree.
#include "snakehead/core/unicode.hpp"

#include <cstdio>

int main()
{
    int failures = 0;
    int run = 0;   // the decimal digits just before c
    for (char32_t c = 0; c < 0x110000; c++) {
        const bool decimal_c = (snk_unicode_flags(c) & SNK_UNICODE_DECIMAL) != 0;
        const int value = c >= 0x80 && decimal_c ? run % 10 : -1;
        run = decimal_c ? run + 1 : 0;
        if (snk_unicode_is_printable(c) != ((snk_unicode_flags(c) & SNK_UNICODE_PRINTABLE) != 0) || (c >= 0x80 && snk_unicode_decimal_value(c) != value)) {
            if (failures++ < 10)
                std::printf("FAIL U+%04X\n", static_cast<unsigned>(c));
        }
    }
    std::printf("unicode_small: %d differ\n", failures);
    return failures == 0 ? 0 : 1;
}
