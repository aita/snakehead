// The host's main (run.py is its CPython twin): app.run(plugin.exports), the plugin an image that the VM runs.
#include <cstdio>
#include <vector>

#include "../../runtime/vm/border.hpp"
#include "snakehead/program.hpp"

using namespace snakehead;

namespace {
const char* image = nullptr;

void run()
{
    static std::vector<std::uint32_t> words(1 << 18);   // (the image stays where it is while its functions live)
    std::FILE* const f = std::fopen(image, "rb");
    const std::size_t n = f != nullptr ? std::fread(words.data(), 1, words.size() * 4, f) : 0;
    if (f != nullptr)
        std::fclose(f);
    if (const char* const wrong = vm::border::load(reinterpret_cast<const std::uint8_t*>(words.data()), n)) {
        std::fprintf(stderr, "%s: %s\n", image, wrong);
        return;
    }
    if (const auto start = program().find_module("app")->start; start != nullptr)
        start();
    // (called as the program calls it, not by registry::call: under a host's entry nothing is collected)
    const Any exports = vm::border::function("plugin.exports");
    program().find_function("app.run")->call(&exports);
}
}  // namespace

int main(int argc, char** argv)
{
    image = argc > 1 ? argv[1] : "plugin.img";
    return run_main(run, argc, argv);   // (as a program without a host: its frames are the roots)
}
