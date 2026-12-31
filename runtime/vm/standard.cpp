// SPDX-License-Identifier: MIT
// The image of the standard modules that a program compiled to C++ gives those that it loads (compiler/ocaml/src/driver/standard.ml):
// a file, which the assembler puts here. loading.inc loads it.
#include "border.hpp"

#if !defined(SNAKEHEAD_STANDARD_IMAGE)
#error "SNAKEHEAD_STANDARD_IMAGE names the image of the standard modules"
#endif

#if defined(__APPLE__)
#define SYMBOL(name) "_" #name
__asm__(".section __TEXT,__const\n"
#elif defined(_WIN32)
#define SYMBOL(name) #name
__asm__(".section .rdata,\"dr\"\n"
#else
#define SYMBOL(name) #name
__asm__(".section .rodata.snakehead_standard,\"a\"\n"
#endif
        ".balign 16\n"
        ".globl " SYMBOL(snakehead_standard_image) "\n" SYMBOL(snakehead_standard_image) ":\n"
        ".incbin \"" SNAKEHEAD_STANDARD_IMAGE "\"\n"
        ".globl " SYMBOL(snakehead_standard_end) "\n" SYMBOL(snakehead_standard_end) ":\n"
        ".byte 0\n"
#if !defined(__APPLE__) && !defined(_WIN32)
        ".previous\n"
#else
        ".text\n"
#endif
);

extern "C" const std::uint8_t snakehead_standard_image[], snakehead_standard_end[];

namespace snakehead::vm::border {
const std::uint8_t* standard_image(std::size_t* size)
{
    *size = static_cast<std::size_t>(snakehead_standard_end - snakehead_standard_image);
    return snakehead_standard_image;
}
}  // namespace snakehead::vm::border
