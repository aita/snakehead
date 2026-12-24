// The host of noraise_init.py: a class whose constructor is claimed @noraise and reports an error all
// the same, for a mark below 0.
#pragma once

#include <cstdint>

#include "snakehead/host.h"
#include "snakehead/snakehead.hpp"

namespace marks {

struct Mark : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::Int n = 0;

    [[clang::annotate("snakehead::noraise")]] Mark(std::int64_t n = 0) noexcept { init(n); }
    void init(std::int64_t n_) noexcept
    {
        if (n_ < 0) {
            static constexpr char text[] = "a mark below 0";
            snakehead_host_fault("ValueError", text, sizeof text - 1);
            return;
        }
        n = n_;
    }
};

}  // namespace marks
