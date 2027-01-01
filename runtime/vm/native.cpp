// SPDX-License-Identifier: MIT
// Compiled modules in a program that loads modules (docs/design/loading.md, 4): libNAME.so, a shared library that `snakehead build
// --lib` made. It has nothing of the runtime's: it calls the program's, and shares its layouts, inline functions and templates. So both have to
// be made by the same Snakehead, runtime, C++ compiler and options, which a text in each of them says (the build writes both:
// compiler/ocaml/src/driver/loadable.ml), a line for each: "NAME VALUE". The library's is read in the file, before anything of it runs.
#include "border.hpp"

#include <cstdlib>
#include <cstring>
#include <memory>
#include <string_view>
#include <vector>

#include "../src/files.hpp"

#if !defined(__linux__)
#error "compiled modules are loaded on Linux alone yet"
#endif
#include <dlfcn.h>
#include <elf.h>
#include <link.h>
#if defined(__x86_64__) || defined(__i386__)
#include <cpuid.h>
#endif

// (the program's; written by the build)
extern const char snakehead_native_key[];

namespace {
// The sources that the libraries hold, for the lines that a traceback shows
struct Source {
    const char* file;   // as the code of its module names it; null at the end of a library's
    const char* text;
};
std::vector<const Source*>& all_sources()
{
    static std::vector<const Source*> all;
    return all;
}
bool find_line(std::string_view file, long line, std::string_view* out)
{
    for (const Source* s : all_sources())
        for (; s->file != nullptr; s++)
            if (file == s->file) {
                std::string_view rest = s->text;
                for (long i = 1; i < line && !rest.empty(); i++)
                    rest.remove_prefix(std::min(rest.find('\n'), rest.size() - 1) + 1);
                rest = rest.substr(0, rest.find('\n'));
                const std::size_t from = rest.find_first_not_of(" \t\f");
                if (from == std::string_view::npos)
                    return false;
                *out = rest.substr(from, rest.find_last_not_of(" \t\f\r") + 1 - from);
                return true;
            }
    return false;
}
}  // namespace

namespace snakehead::vm::border {
namespace {

// What stands before the text in a library: put together here, as this file has it otherwise too
std::string mark() { return std::string("\nsnakehead-") + "module-key\n"; }

std::string_view line_of(std::string_view& text)
{
    const std::size_t end = std::min(text.find('\n'), text.size());
    const std::string_view line = text.substr(0, end);
    text.remove_prefix(std::min(end + 1, text.size()));
    return line;
}

// Whether this processor has what a word of the module's line `cpu` names; one that is not known here counts as missing
bool processor_has(std::string_view feature)
{
#if defined(__x86_64__) || defined(__i386__)
#define HAS(name) if (feature == name) return __builtin_cpu_supports(name) != 0;
    HAS("sse3") HAS("ssse3") HAS("sse4.1") HAS("sse4.2") HAS("popcnt") HAS("avx") HAS("avx2") HAS("bmi") HAS("bmi2") HAS("fma") HAS("f16c")
    HAS("avx512f") HAS("avx512cd") HAS("avx512bw") HAS("avx512dq") HAS("avx512vl") HAS("avx512vnni") HAS("avx512ifma") HAS("avx512vbmi") HAS("avx512vbmi2")
    HAS("avx512bitalg") HAS("avx512vpopcntdq")
#undef HAS
    // (clang 18 has no name for these)
    unsigned a = 0, b = 0, c = 0, d = 0;
    if (feature == "movbe")
        return __get_cpuid(1, &a, &b, &c, &d) != 0 && (c >> 22 & 1) != 0;
    if (feature == "lzcnt")
        return __get_cpuid(0x80000001, &a, &b, &c, &d) != 0 && (c >> 5 & 1) != 0;
#endif
    (void)feature;
    return false;
}

// All in which the module does not go with the program, by their keys (loadable.ml, key); "": nothing
std::string differs(std::string_view theirs, std::string_view ours)
{
    std::string out;
    const auto say = [&](const std::string& what) { out += (out.empty() ? "" : "; ") + what; };
    while (!ours.empty()) {
        const std::string_view b = line_of(ours), a = line_of(theirs);
        const std::size_t space = b.find(' ');
        const std::string_view what = b.substr(0, space);
        if (a.substr(0, a.find(' ')) != what || a.size() <= space)
            return "it was made by a version of Snakehead whose modules are of another form";
        const std::string_view its = a.substr(space + 1), own = b.substr(space + 1);
        if (its == own || (what == "checks" && its == "off"))
            continue;
        say(std::string(what) + " " + std::string(its) + ", where the program has " + std::string(own));
    }
    std::string_view cpu = line_of(theirs);
    if (!cpu.starts_with("cpu"))
        return "it was made by a version of Snakehead whose modules are of another form";
    cpu.remove_prefix(3);
    std::string missing;
    while (!cpu.empty()) {
        cpu.remove_prefix(1);
        const std::string_view feature = cpu.substr(0, cpu.find(' '));
        if (!processor_has(feature))
            missing += " " + std::string(feature);
        cpu.remove_prefix(feature.size());
    }
    if (!missing.empty())
        say("its code is for a processor with" + missing + " (cpu in [profile.NAME]), which this one has not");
    return out;
}

// Why the system could not open the file at all: no library of this processor's
std::string wrong_file(const std::string& bytes)
{
    if (bytes.size() < sizeof(ElfW(Ehdr)) || std::memcmp(bytes.data(), ELFMAG, SELFMAG) != 0)
        return "it is no compiled module of Snakehead's";
    ElfW(Ehdr) head;
    std::memcpy(&head, bytes.data(), sizeof head);
#if defined(__x86_64__)
    constexpr int machine = EM_X86_64;
#elif defined(__aarch64__)
    constexpr int machine = EM_AARCH64;
#else
    const int machine = head.e_machine;
#endif
    if (head.e_ident[EI_CLASS] != (sizeof(void*) == 8 ? ELFCLASS64 : ELFCLASS32) || head.e_machine != machine)
        return "it is for another kind of processor";
    return "";
}

// Whether the file ends before its tables do, which are its last part: the system would map what is not there, and reading that ends the process
bool is_cut(const std::string& bytes)
{
    ElfW(Ehdr) head;
    if (bytes.size() < sizeof head)
        return true;
    std::memcpy(&head, bytes.data(), sizeof head);
    return head.e_shoff > bytes.size() || std::size_t{head.e_shnum} * head.e_shentsize > bytes.size() - head.e_shoff;
}

Native look_at(const std::string& file, const std::string& name)
{
    const int f = detail::open_file(file.c_str(), false);
    if (f < 0)
        return {"it cannot be read", ""};
    const std::string bytes = detail::read_rest(f);
    detail::close_file(f);
    if (std::string why = wrong_file(bytes); !why.empty())
        return {why, ""};
    const std::string before = mark();
    const std::size_t at = bytes.find(before);
    if (at == std::string::npos)
        return {"it is no compiled module of Snakehead's", ""};
    const char* const text = bytes.data() + at + before.size();
    std::string_view key(text, strnlen(text, bytes.size() - at - before.size()));
    const std::string_view last = "source ";
    const std::size_t digest = key.rfind(last);
    const std::string source(digest == std::string_view::npos ? std::string_view() : key.substr(digest + last.size(), key.find('\n', digest) - digest - last.size()));
    if (const std::string_view module = line_of(key); module != "module " + name)
        return {"it is the " + std::string(module), ""};
    if (const std::string why = differs(key, snakehead_native_key); !why.empty())
        return {"it does not go with this program: " + why + ". Build it again with this Snakehead (`snakehead build --lib`) and the program's options", source};
    if (is_cut(bytes))
        return {"the file is cut", source, true};
    return {"", source};
}

std::string open_library(const std::string& file)
{
    // (global: what two libraries have of one template of the runtime's is one, as its address says a type. Their own names are not in it)
    // By its whole path: a name alone is looked for among the system's libraries, which may have one of that name (libssl.so)
    const std::unique_ptr<char, decltype(&std::free)> path(realpath(file.c_str(), nullptr), &std::free);
    void* const library = path == nullptr ? nullptr : dlopen(path.get(), RTLD_NOW | RTLD_GLOBAL);
    if (library == nullptr) {
        const char* const why = path == nullptr ? "its path cannot be read" : dlerror();
        return why == nullptr ? "the system does not say why" : why;
    }
    if (void* const sources = dlsym(library, "snakehead_module_sources"); sources != nullptr) {
        all_sources().push_back(static_cast<const Source*>(sources));
        snakehead::add_source_lookup(find_line);
    }
    void (*start)() = nullptr;
    void* const found = dlsym(library, "snakehead_module_start");
    if (found == nullptr)
        return "it has no snakehead_module_start";
    std::memcpy(&start, &found, sizeof start);
    start();   // (its modules are handed over; their code runs when one is imported. It is never closed: objects of its classes may be anywhere)
    return "";
}

[[maybe_unused]] const bool there = (look_at_native = look_at, open_native = open_library, true);

}  // namespace
}  // namespace snakehead::vm::border
