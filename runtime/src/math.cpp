// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, math: the functions of snakehead/stdlib/math.py's (@cpp) that cannot fault;
// those that can are inline in snakehead/modules.hpp, so that a fault is reported at the caller's
// line. The results are libm's (libm differences are accepted environment differences).
//
// Adapted from CPython 3.14's Modules/mathmodule.c: norm is vector_norm (with its DoubleLength,
// dl_mul and dl_fast_sum), detail::nextafter_steps is math_nextafter_impl's steps= branch and ulp
// is math_ulp. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the
// PSF License Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
// Changes: C++ over a std::vector<double> copied from a snakehead::list; the steps as a uint64_t
// already checked to be >= 0 (the caller faults on a negative count); std::fma for dl_mul and
// std::nextafter in ulp; the maximum and the nan flag given by the caller (math.py's hypot and dist).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/modules.hpp"
#endif

namespace snakehead::math {

// nextafter(x, y, steps=n) of an n >= 0: CPython's, on the floats' bits
double detail::nextafter_steps(double x, double y, std::uint64_t n)
{
    if (n == 0 || std::isnan(x))
        return x;
    if (std::isnan(y))
        return y;
    std::uint64_t ux = 0, uy = 0;
    std::memcpy(&ux, &x, sizeof x);
    std::memcpy(&uy, &y, sizeof y);
    if (ux == uy)
        return x;
    const auto as_double = [](std::uint64_t bits) {
        double d = 0.0;
        std::memcpy(&d, &bits, sizeof d);
        return d;
    };
    constexpr std::uint64_t sign_bit = std::uint64_t{1} << 63;
    const std::uint64_t ax = ux & ~sign_bit;
    const std::uint64_t ay = uy & ~sign_bit;
    if ((ux ^ uy) & sign_bit) {   // opposite signs
        if (ax + ay <= n)
            return y;
        if (ax < n)
            return as_double((uy & sign_bit) | (n - ax));
        return as_double(ux - n);
    }
    if (ax > ay)
        return ax - ay >= n ? as_double(ux - n) : y;
    return ay - ax >= n ? as_double(ux + n) : y;
}

double ulp(double x)
{
    if (std::isnan(x))
        return x;
    x = std::fabs(x);
    if (std::isinf(x))
        return x;
    const double up = std::nextafter(x, HUGE_VAL);
    if (std::isinf(up))   // x is the largest float
        return x - std::nextafter(x, -HUGE_VAL);
    return up - x;
}

namespace {

struct DoubleLength {
    double hi;
    double lo;
};

// Dekker's and Shewchuk's exact product and sum
inline DoubleLength dl_mul(double x, double y)
{
    const double z = x * y;
    return {z, std::fma(x, y, -z)};
}

inline DoubleLength dl_fast_sum(double a, double b)
{
    const double x = a + b;
    const double z = x - a;
    return {x, b - z};
}

double norm(double* vec, std::size_t n, double max, bool found_nan)
{
    if (std::isinf(max))
        return max;
    if (found_nan)
        return std::numeric_limits<double>::quiet_NaN();
    if (max == 0.0 || n <= 1)
        return max;
    int max_e = 0;
    std::frexp(max, &max_e);
    if (max_e < -1023) {   // ldexp(1.0, -max_e) would overflow: subnormals made normal
        for (std::size_t i = 0; i < n; ++i)
            vec[i] /= DBL_MIN;
        return DBL_MIN * norm(vec, n, max / DBL_MIN, found_nan);
    }
    const double scale = std::ldexp(1.0, -max_e);
    double csum = 1.0, frac1 = 0.0, frac2 = 0.0;
    for (std::size_t i = 0; i < n; ++i) {
        const double x = vec[i] * scale;   // lossless scaling
        const DoubleLength pr = dl_mul(x, x);
        const DoubleLength sm = dl_fast_sum(csum, pr.hi);
        csum = sm.hi;
        frac1 += pr.lo;
        frac2 += sm.lo;
    }
    double h = std::sqrt(csum - 1.0 + (frac1 + frac2));
    const DoubleLength pr = dl_mul(-h, h);
    const DoubleLength sm = dl_fast_sum(csum, pr.hi);
    csum = sm.hi;
    frac1 += pr.lo;
    frac2 += sm.lo;
    const double x = csum - 1.0 + (frac1 + frac2);
    h += x / (2.0 * h);   // differential correction
    return h / scale;
}

// the norm of N coordinates on the stack, as math.py's hypot takes them: absolute values, the
// largest of them and whether one is a nan
template <std::size_t N>
double norm_of(double (&v)[N])
{
    double max = 0.0;
    bool found_nan = false;
    for (double& x : v) {
        x = std::fabs(x);
        found_nan = found_nan || std::isnan(x);
        if (x > max)
            max = x;
    }
    return norm(v, N, max, found_nan);
}

}  // namespace

double vector_norm(const snakehead::list<double>& v, double max, bool found_nan)
{
    std::vector<double> vec;
    vec.reserve(static_cast<std::size_t>(v.size().value()));
    for (std::int64_t i = 0; i < v.size().value(); i++)
        vec.push_back(v[i]);
    return norm(vec.data(), vec.size(), max, found_nan);
}

double hypot2(double x, double y)
{
    double v[2] = {x, y};
    return norm_of(v);
}

double hypot3(double x, double y, double z)
{
    double v[3] = {x, y, z};
    return norm_of(v);
}

}  // namespace snakehead::math

namespace snakehead {

std::int64_t detail::whole_bits_past(double r)
{
    if (std::isnan(r))
        return raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer"), 0;
    if (std::isinf(r))
        return raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer"), 0;
    double rest = std::fmod(r, 18446744073709551616.0);   // (exact, with the sign of r)
    if (rest < 0)
        rest += 18446744073709551616.0;
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(rest));
}

}  // namespace snakehead
