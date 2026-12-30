// SPDX-License-Identifier: MIT
// What the VM calls (runtime/vm/jit/mir.inc): numbers in and out, no object of either heap across. This file, the compiler's C++ and
// a runtime of its own become one object that shows nothing but these functions (build.py). Every call has to be made on one thread.
#include "mir_lib.hpp"

#include "natives_sig.inc"   // (build.py: natives.sig's text)

#include <cstring>

namespace py = snakehead;
static constexpr const char* snk_file_ = "shim.cpp";
static bool started = false;

static void start()
{
    if (!started) {
        started = true;
        snk::mir_lib::snk_h_init();
    }
}

template <class T>
static void fill(py::list<py::Int>& to, const T* from, std::size_t n)
{
    for (std::size_t i = 0; i < n; i++)
        to.append(py::Int(static_cast<std::int64_t>(from[i])));
}

extern "C" [[gnu::visibility("default")]] long snkmir_open(const unsigned char* bytes, std::size_t size)
{
    long n = -1;
    const bool raised = snakehead::guarded_call([&] {
        SNK_DEF("open", 1, void);
        start();
        py::list<py::Int> data, signatures;
        SNK_ROOTS(data, signatures);
        fill(data, bytes, size);
        fill(signatures, natives_sig, sizeof natives_sig);
        const py::Int r = snk::mir_lib::open_image(data, signatures);
        if (!snakehead::raised())
            n = static_cast<long>(r.value());
    });
    return raised ? -1 : n;
}

extern "C" [[gnu::visibility("default")]] long snkmir_loop(long image, const char* name, std::size_t length, long head, const std::int64_t* held, std::size_t nregs,
                                                          long fail, long every, long regs, long lose, long layout, const std::int64_t* seen, std::size_t nseen, std::int64_t* out, std::size_t room, char* said,
                                                          std::size_t said_room)
{
    long n = 0;
    const bool raised = snakehead::guarded_call([&] {
        SNK_DEF("loop", 1, void);
        py::list<py::Int> a, b, c, r, why;
        SNK_ROOTS(a, b, c, r, why);
        fill(a, reinterpret_cast<const unsigned char*>(name), length);
        fill(b, held, nregs);
        fill(c, seen, nseen);
        r = snk::mir_lib::compile_loop(py::Int(image), a, py::Int(head), b, py::Int(fail), py::Int(every), py::Int(regs), py::Int(lose), py::Int(layout), c);
        if (snakehead::raised())
            return;
        n = static_cast<long>(r.size().value());
        if (static_cast<std::size_t>(n) > room)
            n = 0;
        for (long i = 0; i < n; i++)
            out[i] = r.unchecked(i).value();
        if (n == 0) {
            why = snk::mir_lib::said();
            if (snakehead::raised())
                return;
            std::size_t k = 0;
            for (; k + 1 < said_room && k < static_cast<std::size_t>(why.size().value()); k++)
                said[k] = static_cast<char>(why.unchecked(static_cast<long>(k)).value());
            said[k] = 0;
        }
    });
    snakehead::collect_step();   // (this heap's: nothing else would collect it)
    if (raised) {
        std::strncpy(said, snakehead::fault_name(), said_room - 1);
        return 0;
    }
    return n;
}
