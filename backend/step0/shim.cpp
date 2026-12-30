// SPDX-License-Identifier: MIT
// What shvm calls (runtime/vm/jit/mir0.inc): numbers in and out, no object of either heap across. This file, the
// compiler's C++ and a runtime of its own become one object that shows nothing but this function (build.py).
#include "step0.unit.hpp"
#include "step0.bbv.hpp"
#include "mir0_lib.hpp"

#include <cstdio>
#include <ctime>

namespace py = snakehead;
static constexpr const char* snk_file_ = "shim.cpp";

static long now()
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000000l + t.tv_nsec;
}

extern "C" [[gnu::visibility("default")]] long snkmir_compile(const std::uint32_t* code, std::size_t ncode, const std::int64_t* consts, std::size_t nconsts,
                                                             int nregs, int entry, int loop, int regs, int fail, int every, int flags, std::int64_t* out,
                                                             std::size_t room, long* ns, int explain)
{
    static bool started = false;
    long n = 0;
    const long t0 = now();
    const bool raised = snakehead::guarded_call([&] {
        SNK_DEF("mir0", 1, void);
        if (!started) {
            started = true;
            snk::mir0_lib::snk_h_init();
        }
        py::list<py::Int> c, k, r;
        SNK_ROOTS(c, k, r);
        for (std::size_t i = 0; i < ncode; i++)
            c.append(py::Int(static_cast<std::int64_t>(code[i])));
        for (std::size_t i = 0; i < nconsts; i++)
            k.append(py::Int(consts[i]));
        if (explain != 0) {
            // (a unit as backend/mir0_main.py reads it, on stdout; what became of it, on stderr)
            if (std::FILE* f = std::fopen("mir0.units", "a")) {
                std::fprintf(f, "%d %d\n", nregs, entry);
                for (std::size_t i = 0; i < ncode; i++)
                    std::fprintf(f, "%u ", code[i]);
                std::fprintf(f, "\n");
                for (std::size_t i = 0; i < nconsts; i++)
                    std::fprintf(f, "%lld ", static_cast<long long>(consts[i]));
                std::fprintf(f, "\n");
                std::fclose(f);
            }
            py::str s = snk::step0::unit::explain(c, k, nregs, entry, loop != 0);
            if (snakehead::raised())
                return;
            const std::string_view text = s.view();
            std::fwrite(text.data(), 1, text.size(), stderr);
        }
        r = snk::step0::unit::compile_unit(c, k, nregs, entry, loop != 0, regs, fail, every, flags);
        if (snakehead::raised())
            return;
        n = static_cast<long>(r.size().value());
        if (static_cast<std::size_t>(n) > room)
            n = 0;
        for (long i = 0; i < n; i++)
            out[i] = r.unchecked(i).value();
    });
    snakehead::collect_step();   // (this heap's: nothing else would collect it)
    *ns = now() - t0;
    if (raised) {
        std::fprintf(stderr, "mir0: the compiler raised %s\n", snakehead::fault_name());
        return -1;
    }
    return n;
}

// Basic blocks (bbv.py). what 0: opens the unit of a function; 1: the way in at pc `n`; 2: edge `n` is reached;
// 3: the unit's figures, and its end. The numbers for each are in runtime/vm/jit/mir0.inc.
extern "C" [[gnu::visibility("default")]] long snkmir_blocks(int what, int unit, long n, const std::int64_t* const* in, const std::size_t* sizes, std::int64_t* out,
                                                            std::size_t room, long* ns)
{
    static bool started = false;
    long size = -1;
    const long t0 = now();
    const bool raised = snakehead::guarded_call([&] {
        SNK_DEF("blocks", 2, void);
        if (!started) {
            started = true;
            snk::mir0_lib::snk_h_init();
        }
        py::list<py::Int> a, b, c, d, e, g, r;
        SNK_ROOTS(a, b, c, d, e, g, r);
        const auto fill = [&](py::list<py::Int>& to, int k) {
            for (std::size_t i = 0; i < sizes[k]; i++)
                to.append(py::Int(in[k][i]));
        };
        if (what == 0) {
            fill(a, 0), fill(b, 1), fill(c, 2), fill(d, 3), fill(e, 4), fill(g, 6);
            const std::int64_t* const more = in[5];
            size = snk::step0::bbv::open_unit(unit, a, b, n, c, d, e, more[0], more[1], more[2] != 0, more[3] != 0, g) ? 0 : -1;
            return;
        }
        if (what == 3) {
            r = snk::step0::bbv::close_unit(unit);
        } else {
            fill(a, 0);
            r = what == 1 ? snk::step0::bbv::enter_unit(unit, n, a) : snk::step0::bbv::reach_edge(unit, n, a);
        }
        if (snakehead::raised())
            return;
        size = static_cast<long>(r.size().value());
        if (static_cast<std::size_t>(size) > room)
            size = -1;
        for (long i = 0; i < size; i++)
            out[i] = r.unchecked(i).value();
    });
    snakehead::collect_step();
    *ns = now() - t0;
    if (raised) {
        std::fprintf(stderr, "mir0: the compiler raised %s\n", snakehead::fault_name());
        return -1;
    }
    return size;
}
