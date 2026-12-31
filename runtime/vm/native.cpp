// SPDX-License-Identifier: MIT
// Compiled modules in a program built with load_native=True (docs/design/loading.md, 4): libNAME.so, a shared library that `snakehead build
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

// What differs first in the two texts; "": nothing
std::string differs(std::string_view theirs, std::string_view ours)
{
    while (!theirs.empty() || !ours.empty()) {
        const std::string_view a = line_of(theirs), b = line_of(ours);
        if (a == b)
            continue;
        const std::string_view what = b.substr(0, b.find(' '));
        if (what.empty() || a.substr(0, a.find(' ')) != what)
            return "it was made by another version of Snakehead";
        const std::string values = ": " + std::string(a.substr(what.size() + 1)) + ", where the program has " + std::string(b.substr(what.size() + 1));
        return "it was made with another " + std::string(what) + " than the program" + values;
    }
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

std::string open_library(const std::string& file, const std::string& name)
{
    const int f = detail::open_file(file.c_str(), false);
    if (f < 0)
        return "it cannot be read";
    const std::string bytes = detail::read_rest(f);
    detail::close_file(f);
    const std::string before = mark();
    const std::size_t at = bytes.find(before);
    if (at == std::string::npos)
        return "it is no compiled module of Snakehead's";
    const char* const text = bytes.data() + at + before.size();
    std::string_view key(text, strnlen(text, bytes.size() - at - before.size()));
    if (const std::string_view module = line_of(key); module != "module " + name)
        return "it is the " + std::string(module);
    if (std::string why = differs(key, snakehead_native_key); !why.empty())
        return why + ": build it again with `snakehead build --lib` and the program's options";
    if (is_cut(bytes))
        return "the file is cut";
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

[[maybe_unused]] const bool there = (open_native = open_library, true);

}  // namespace
}  // namespace snakehead::vm::border
