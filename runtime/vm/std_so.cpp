// SPDX-License-Identifier: MIT
// The register VM's library of standard modules compiled to C++, libsnakehead_std.so (docs/design/stdlib-so.md; compiler/ocaml/src/driver/std_library.ml
// makes it). It is opened when an image that calls one of its natives ("std:MODULE.NAME") is loaded: `shvm --std FILE` names it, or it lies beside
// this executable. It has nothing of the runtime's: it calls this executable's, and shares its layouts. So both have a text of what they were
// made with, compared here before anything of the library is used.
#include "snakehead/snakehead.hpp"
#include "std_so.hpp"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unordered_map>

#include <dlfcn.h>
#include <unistd.h>

// (the build's: runtime/vm/build.py --std-key)
extern const char snakehead_vm_std_key[];

namespace snakehead::vm::host {
namespace {

std::string beside()
{
    std::string name(4096, '\0');
    const ssize_t n = readlink("/proc/self/exe", name.data(), name.size());
    if (n <= 0 || static_cast<std::size_t>(n) == name.size())
        return "";
    name.resize(static_cast<std::size_t>(n));
    return name.substr(0, name.rfind('/') + 1) + "libsnakehead_std.so";
}

// The first line of `theirs` that is not one of `ours`, "" where they are the same
std::string differs(std::string_view theirs, std::string_view ours)
{
    while (!theirs.empty() || !ours.empty()) {
        const std::size_t a = std::min(theirs.find('\n'), theirs.size()), b = std::min(ours.find('\n'), ours.size());
        if (theirs.substr(0, a) != ours.substr(0, b))
            return "it has " + std::string(theirs.substr(0, a)) + ", and the VM " + std::string(ours.substr(0, b));
        theirs.remove_prefix(std::min(a + 1, theirs.size()));
        ours.remove_prefix(std::min(b + 1, ours.size()));
    }
    return "";
}

struct Library {
    std::unordered_map<std::string_view, Native> natives;
    std::string error;
    std::string_view sources;   // a line "MODULE DIGEST" for each of its modules

    Library()
    {
        const std::string file = std_file != nullptr ? std_file : beside();
        void* const library = dlopen(file.c_str(), RTLD_NOW | RTLD_GLOBAL);
        if (library == nullptr) {
            const char* const why = dlerror();
            error = why == nullptr ? file : why;
            return;
        }
        const auto* const key = static_cast<const char*>(dlsym(library, "snakehead_std_key"));
        const auto* const entries = static_cast<const Entry*>(dlsym(library, "snakehead_std_entries"));
        void* const found = dlsym(library, "snakehead_std_start");
        if (key == nullptr || entries == nullptr || found == nullptr) {
            error = file + " is not the library of standard modules";
            return;
        }
        if (const std::string why = differs(key, snakehead_vm_std_key); !why.empty()) {
            error = file + " does not go with this VM: " + why;
            return;
        }
        void (*start)() = nullptr;
        std::memcpy(&start, &found, sizeof start);
        start();   // (the tops of its modules)
        if (const auto* const made = static_cast<const char*>(dlsym(library, "snakehead_std_sources")); made != nullptr)
            sources = made;
        for (const Entry* e = entries; e->name != nullptr; e++)
            natives.emplace(e->name, e->fn);
        if (const char* const log = std::getenv("SNAKEHEAD_LOAD_LOG"); log != nullptr && *log != '\0' && std::string_view(log) != "0")
            snakehead::write_line(snakehead::Stream::err, "snakehead: the standard modules' library is used: " + file);
    }
};

}  // namespace

const char* std_file = nullptr;

Native std_native(const std::string& name, std::string* error)
{
    static const Library library;
    if (const auto it = library.natives.find(name); it != library.natives.end())
        return it->second;
    // (no call of the image's: the digest of the sources that it takes the module to have, "std:MODULE#DIGEST")
    if (const std::size_t at = name.find('#'); at != std::string::npos && library.error.empty()) {
        const std::string line = "\n" + name.substr(4, at - 4) + " " + name.substr(at + 1);
        if (const std::size_t found = library.sources.find(line);
            found != std::string_view::npos && (found + line.size() == library.sources.size() || library.sources[found + line.size()] == '\n'))
            return [](std::uint64_t*, std::uint32_t, std::uint64_t* r) { *r = 0; };
        *error = "the library of standard modules was made of another source of " + name.substr(4, at - 4) + " than this image";
        return nullptr;
    }
    *error = library.error.empty() ? "the library of standard modules has no " + name.substr(4) : library.error;
    return nullptr;
}

}  // namespace snakehead::vm::host
