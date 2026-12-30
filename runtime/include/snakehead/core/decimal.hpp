// SPDX-License-Identifier: MIT
// The runtime's core, decimal: the product of two numbers given as decimal digits, for the module
// `decimal`, whose numbers are kept so (stdlib/decimal.py; runtime/src/core_decimal.cpp).
#pragma once

#include "snakehead/core/base.hpp"

extern "C" {

// The na digits at a times the nb at b, into the na + nb characters at out, zeros in front where the
// product has fewer. The operands are ASCII digits alone, the most significant first; out is neither.
SNK_OUT void snk_decimal_product(const char* a, size_t na, const char* b, size_t nb, char* out);

}  // extern "C"
