// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, math: the functions of snakehead/stdlib/math.py's (@cpp) that cannot fault;
// those that can are inline in snakehead/modules.hpp, so that a fault is reported at the caller's
// line. The results are libm's (libm differences are accepted environment differences).
//
// Adapted from CPython 3.14's Modules/mathmodule.c: norm is vector_norm (with its DoubleLength,
// dl_mul and dl_fast_sum), detail::nextafter_steps is math_nextafter_impl's steps= branch and ulp
// is math_ulp, and gamma_of and lgamma_of are m_tgamma and m_lgamma with lanczos_sum and m_sinpi. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the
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

namespace {

constexpr double pi = 3.141592653589793238462643383279502884197;
constexpr double lanczos_g = 6.024680040776729583740234375;
constexpr double lanczos_g_minus_half = 5.524680040776729583740234375;
constexpr int lanczos_n = 13;
constexpr double lanczos_num[lanczos_n] = {
    23531376880.410759688572007674451636754734846804940, 42919803642.649098768957899047001988850926355848959,
    35711959237.355668049440185451547166705960488635843, 17921034426.037209699919755754458931112671403265390,
    6039542586.3520280050642916443072979210699388420708, 1439720407.3117216736632230727949123939715485786772,
    248874557.86205415651146038641322942321632125127801, 31426415.585400194380614231628318205362874684987640,
    2876370.6289353724412254090516208496135991145378768, 186056.26539522349504029498971604569928220784236328,
    8071.6720023658162106380029022722506138218516325024, 210.82427775157934587250973392071336271166969580291,
    2.5066282746310002701649081771338373386264310793408};
constexpr double lanczos_den[lanczos_n] = {0.0, 39916800.0, 120543840.0, 150917976.0, 105258076.0, 45995730.0, 13339535.0,
                                           2637558.0, 357423.0, 32670.0, 1925.0, 66.0, 1.0};

double lanczos_sum(double x)
{
    double num = 0.0, den = 0.0;
    if (x < 5.0)
        for (int i = lanczos_n; --i >= 0;) {
            num = num * x + lanczos_num[i];
            den = den * x + lanczos_den[i];
        }
    else
        for (int i = 0; i < lanczos_n; i++) {
            num = num / x + lanczos_num[i];
            den = den / x + lanczos_den[i];
        }
    return num / den;
}

// sin(pi * x), of a finite x
double sinpi(double x)
{
    const double y = std::fmod(std::fabs(x), 2.0);
    double r = 0.0;
    switch (static_cast<int>(std::round(2.0 * y))) {
    case 0: r = std::sin(pi * y); break;
    case 1: r = std::cos(pi * (y - 0.5)); break;
    case 2: r = std::sin(pi * (1.0 - y)); break;   // (not sin(pi * (y - 1)) with a minus: the sign of 0)
    case 3: r = -std::cos(pi * (y - 1.5)); break;
    default: r = std::sin(pi * (y - 2.0));
    }
    return std::copysign(1.0, x) * r;
}

}  // namespace

double detail::gamma_of(double x)
{
    static constexpr double of_ints[] = {
        1.0, 1.0, 2.0, 6.0, 24.0, 120.0, 720.0, 5040.0, 40320.0, 362880.0, 3628800.0, 39916800.0, 479001600.0, 6227020800.0,
        87178291200.0, 1307674368000.0, 20922789888000.0, 355687428096000.0, 6402373705728000.0, 121645100408832000.0,
        2432902008176640000.0, 51090942171709440000.0, 1124000727777607680000.0};
    if (x == std::floor(x) && x <= 23.0)
        return of_ints[static_cast<int>(x) - 1];
    const double absx = std::fabs(x);
    if (absx < 1e-20)   // about 1/x
        return 1.0 / x;
    if (absx > 200.0)
        return x < 0.0 ? 0.0 / sinpi(x) : HUGE_VAL;
    const double y = absx + lanczos_g_minus_half;
    double z = 0.0;   // the error of y
    if (absx > lanczos_g_minus_half) {
        const volatile double q = y - absx;   // (volatile, as CPython has it: no wider register, no other order)
        z = q - lanczos_g_minus_half;
    } else {
        const volatile double q = y - lanczos_g_minus_half;
        z = q - absx;
    }
    z = z * lanczos_g / y;
    double r = 0.0;
    if (x < 0.0) {
        r = -pi / sinpi(absx) / absx * std::exp(y) / lanczos_sum(absx);
        r -= z * r;
        if (absx < 140.0) {
            r /= std::pow(y, absx - 0.5);
        } else {
            const double root = std::pow(y, absx / 2.0 - 0.25);
            r /= root;
            r /= root;
        }
    } else {
        r = lanczos_sum(absx) / std::exp(y);
        r += z * r;
        if (absx < 140.0) {
            r *= std::pow(y, absx - 0.5);
        } else {
            const double root = std::pow(y, absx / 2.0 - 0.25);
            r *= root;
            r *= root;
        }
    }
    return r;
}

double detail::lgamma_of(double x)
{
    if (x == std::floor(x) && x <= 2.0)
        return 0.0;   // of 1 and 2
    const double absx = std::fabs(x);
    if (absx < 1e-20)
        return -std::log(absx);
    double r = std::log(lanczos_sum(absx)) - lanczos_g;
    r += (absx - 0.5) * (std::log(absx + lanczos_g - 0.5) - 1.0);
    if (x < 0.0)   // the reflection formula; log(pi)
        r = 1.144729885849400174143427351353058711647 - std::log(std::fabs(sinpi(absx))) - std::log(absx) - r;
    return r;
}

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
