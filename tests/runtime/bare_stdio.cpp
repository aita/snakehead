// SPDX-License-Identifier: MIT
// runtime/mcu/bare/stdio.c, the boards' output half of <stdio.h>, on this host: its formats against
// the C library's, its buffers' ends, and what goes to the board's output.
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#if defined(__GLIBC__)
// (its functions under names of their own, beside the C library's)
#define fflush own_fflush
#define ferror own_ferror
#define clearerr own_clearerr
#define fwrite own_fwrite
#define fputs own_fputs
#define fputc own_fputc
#define putc own_putc
#define putchar own_putchar
#define puts own_puts
#define vsnprintf own_vsnprintf
#define vfprintf own_vfprintf
#define vsprintf own_vsprintf
#define vprintf own_vprintf
#define snprintf own_snprintf
#define sprintf own_sprintf
#define fprintf own_fprintf
#define printf own_printf
namespace own {
#include "../../runtime/mcu/bare/stdio.c"
}
#undef fflush
#undef ferror
#undef clearerr
#undef fwrite
#undef fputs
#undef fputc
#undef putc
#undef putchar
#undef puts
#undef vsnprintf
#undef vfprintf
#undef vsprintf
#undef vprintf
#undef snprintf
#undef sprintf
#undef fprintf
#undef printf

namespace {

std::string written;
int wrong = 0;

void same(const char* format, const std::string& got, const std::string& want)
{
    if (got == want)
        return;
    std::printf("wrong: %s: [%s], the C library [%s]\n", format, got.c_str(), want.c_str());
    wrong++;
}

template <class... A>
void check(const char* format, A... a)
{
    char got[200], want[200];
    const int n = own::own_snprintf(got, sizeof got, format, a...);
    const int m = std::snprintf(want, sizeof want, format, a...);
    same(format, std::string(got) + "/" + std::to_string(n), std::string(want) + "/" + std::to_string(m));
}

}  // namespace

extern "C" void snakehead_board_write(const char* text, size_t n) { written.append(text, n); }

int main()
{
    for (const char* format : {"%d", "%5d", "%-7d|", "%07d", "%+d", "% d", "%.3d", "%8.3d", "%.0d", "%u", "%x", "%08X", "%o", "%hhd",
                               "%hd", "%hhu", "%hx", "%i", "%+05d", "%012d", "%#x", "%#X", "%#o", "%#10x", "%#010x", "%-#10x|", "%#.4x",
                               "%#08o", "%#.3o", "%#.0o", "%#.0x", "%#d"})
        for (int v : {0, 1, -1, 42, -12345, INT32_MAX, INT32_MIN})
            check(format, v);
    for (const char* format : {"%lld", "%llu", "%20lld", "%-20lld|", "%llx", "%llo", "%jd", "%025lld"})
        for (long long v : {0LL, -1LL, (long long)INT64_MAX, (long long)INT64_MIN, 123456789012345LL})
            check(format, v);
    check("%s|%10s|%-10s|%.2s|%10.2s|%c|%5c|%%|%s", "ab", "cd", "ef", "ghi", "jkl", 'x', 'y', "");
    check("%*d|%-*d|%.*s|%*d", 5, 3, 5, 3, 2, "abcd", -6, 7);
    check("%zu %p", sizeof(int), reinterpret_cast<void*>(std::uintptr_t{0x1234}));

    char small[5];
    const int n = own::own_snprintf(small, sizeof small, "%s", "abcdefg");
    same("a buffer too small", std::string(small) + std::to_string(n), "abcd7");
    same("no buffer", std::to_string(own::own_snprintf(nullptr, 0, "%d", 123)), "3");
    char text[40];
    own::own_snprintf(text, sizeof text, "%d %5.2f %d", 1, 2.5, 3);
    same("a float's format, as it stands", text, "1 %5.2f 3");
    own::own_snprintf(text, sizeof text, "%#x %Lf %s", 31, 2.5L, "end");
    same("a long double's", text, "0x1f %Lf end");

    own::own_printf("%d-%s\n", 7, "x");
    own::own_puts("line");
    own::own_fputs("err", stderr);
    own::own_fputc('!', stderr);
    same("fwrite", std::to_string(own::own_fwrite("abcdef", 2, 3, stdout)), "3");
    same("the output", written, "7-x\nline\nerr!abcdef");
    std::printf(wrong == 0 ? "ok\n" : "%d wrong\n", wrong);
    return wrong != 0;
}
#else
int main()
{
    std::printf("ok (no glibc here)\n");
    return 0;
}
#endif
