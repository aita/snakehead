// SPDX-License-Identifier: MIT
// The host API of function_value.py: a host function that re-enters script code.
#pragma once

#include "snakehead/snakehead.hpp"

namespace hop {

// Calls f(n) in a host entry of its own; what f raises is raised to the caller.
inline bool call(snakehead::fn<void(snakehead::Int)> f, snakehead::Int n) noexcept
{
    const snakehead::Outcome o = snakehead::enter([&] { f(n); });
    if (o)
        return false;
    if (o.raised != nullptr)
        snakehead::host_raise(o.raised);
    return true;
}

}  // namespace hop
