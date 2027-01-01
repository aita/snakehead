// The controls test's host API as a header (hand-written host code): host functions that take several
// values, each a std::span<const T>: an *args (controls.stubgen.py: args=), or `T | list[T]`, one value or
// a list of them; and keyword-only parameters. `snakehead stubgen` writes controls.pyi and
// controls_trace.cpp, and controls.py is the CPython twin.
#pragma once

#include <cstdint>
#include <span>
#include <string>
#include <string_view>

#include "snakehead/host.h"
#include "snakehead/snakehead.hpp"

namespace controls {

using Texts = std::span<const std::string_view>;

inline std::string joined(Texts xs)
{
    std::string s;
    for (std::string_view x : xs)
        s += (s.empty() ? "" : "+") + std::string(x);
    return s;
}

struct Button : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    // (a constructor's parameters are the stub file's init)
    Button(std::string_view name = "", Texts keys = {}, double hold = 0.0) noexcept { init(name, keys, hold); }
    void init(std::string_view name, Texts keys, double hold) noexcept
    {
        text_ = std::string(name) + "[" + joined(keys) + "]";
        hold_ = hold;
    }
    std::string_view text() const noexcept { return text_; }
    double hold() const noexcept { return hold_; }

private:
    std::string text_;
    double hold_ = 0.0;
};

struct Controls : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    // button("space", "w", pad="a")
    Button* button(Texts keys, Texts pad = {}, Texts mouse = {}) noexcept
    {
        ++made_;
        std::string all = "keys=" + joined(keys) + " pad=" + joined(pad) + " mouse=" + joined(mouse);
        return snakehead::make<Button>(std::string_view(all));
    }
    std::int64_t made() const noexcept { return made_; }
    // the longest of a group of buttons
    Button* longest(std::span<Button* const> of) const noexcept
    {
        Button* best = nullptr;
        for (Button* b : of)
            if (best == nullptr || b->text().size() > best->text().size())
                best = b;
        return best;
    }

private:
    std::int64_t made_ = 0;
};

// Numbers: a list of floats is seen in place, ints are converted (one past 64 bits is an
// OverflowError), bools and fixed-width numbers.
inline double total(std::span<const double> xs, double scale = 1.0) noexcept
{
    double t = 0.0;
    for (double x : xs)
        t += x;
    return t * scale;
}
inline std::int64_t sum(std::int64_t start, std::span<const std::int64_t> xs) noexcept
{
    for (std::int64_t x : xs)
        start += x;
    return start;
}
inline std::int64_t count(std::span<const bool> flags) noexcept
{
    std::int64_t n = 0;
    for (bool f : flags)
        n += f;
    return n;
}
inline std::int64_t weigh(std::span<const std::int32_t> xs) noexcept
{
    std::int64_t n = 0;
    for (std::int32_t x : xs)
        n = n * 10 + x;
    return n;
}
// Keyword-only parameters without an *args.
inline std::int64_t clamp(std::int64_t n, std::int64_t low = 0, std::int64_t high = 100) noexcept
{
    return n < low ? low : n > high ? high : n;
}
inline bool held(Texts keys, Texts pad = {}) noexcept { return keys.size() + pad.size() > 2; }
// A name the host refuses.
inline std::int64_t find(Texts names) noexcept
{
    std::int64_t at = 0;
    for (std::string_view n : names) {
        if (n.empty()) {
            static constexpr char text[] = "an empty name";
            snakehead_host_fault("ValueError", text, sizeof text - 1);
            return -1;
        }
        at += static_cast<std::int64_t>(n.size());
    }
    return at;
}

// Not in the stub: a span the host may write, one of a type that does not cross, one returned, and
// one of a fixed-width number that is no *args.
inline float loudest(std::span<const float> xs) noexcept { return xs.empty() ? 0.0f : xs[0]; }
inline void fill(std::span<double> xs) noexcept { for (double& x : xs) x = 0.0; }
inline void raw(std::span<const char* const> xs) noexcept { static_cast<void>(xs); }
inline Texts names() noexcept { return {}; }

}  // namespace controls
