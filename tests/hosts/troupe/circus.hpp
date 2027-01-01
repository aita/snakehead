// The troupe test's host API (hand-written host code): a class whose virtual methods the script's
// classes override. The host (troupe_run.cpp) knows no class or function of the script's: it finds
// them by name (modules = true in [exports], snakehead/program.hpp). circus.py is the CPython twin.
#pragma once

#include <cstdint>

#include "snakehead/host.h"
#include "snakehead/snakehead.hpp"

namespace circus {

struct Act : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    double at = 0.0;

    Act(double at = 0.0) noexcept : at(at) {}
    void init(double at_) noexcept { at = at_; }
    virtual void update(double dt) { static_cast<void>(dt); }
    virtual void on_end() {}
};

// Calls the script's troupe.echo(n) by name, from inside the script's call (troupe_run.cpp); true:
// an exception left it, which goes on in the script
bool encore(std::int64_t n) noexcept;

}  // namespace circus
