// SPDX-License-Identifier: MIT
// Part of jit.inc, in place of mir.inc where MIR's JIT has no code for the processor: no loop is ever asked for, so none of this is reached
// but the options, which change nothing, and gen_run, which says that the generator has no unit.

struct Mir {
    std::uint32_t after = 0;
    bool stats = false, blank = true;
} mir;
std::uint64_t mir_epoch = 1;
const void* optimise(Word*, Frame*, MirLoop*) { return nullptr; }
void print_mir_stats() {}
void mir_options(const char*) {}
}  // namespace
int gen_run(void*, Word*, const Word*, Word*) { return 0; }
Units change_units(Units) { return {}; }
namespace {
