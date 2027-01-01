// The attrs test's host API (hand-written host code): what an engine API whose names are the
// Python package's needs (G2). `snakehead stubgen` (shapes.stubgen.py, attributes=True) writes:
//
// - the public fields of values as attributes a script reads and writes as the members
//   themselves (Point.x, Point.hits, Point.cell);
// - each class's constructor as its __init__, with the C++ default values (nullptr as None);
//   a script subclass's super().__init__(...) calls init(...);
//   (Tag's constructor and init() refuse an id below 0);
// - a variable of the API holding one of its objects as a module variable (counter);
// - a method named with property=True as a read-only attribute (Point.area, Labeled.label), one
//   with optional=True returning `T | None` (Labeled.label), and a std::string_view
//   parameter's default value as a str (Point.width_of);
// - a property with setter="set_name" as an attribute a script reads and writes through the two
//   methods (Point.zoom, which checks its value, Point.level, Point.title).
// - a std::optional of a value type as `X | None` (a parameter, its std::nullopt default as None,
//   and a result): scaled, half, greet.
//
// The program's main is generated and hands the script's main to run_program (runner in [host]),
// as an engine that owns main does. shapes.py is the CPython twin.
module;

#include <cstdint>
#include <cstdio>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "snakehead/host.h"

export module shapes;

import snakehead;

export namespace shapes {

struct Tag : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::Int id = 0;

    // The constructor and init() report a ValueError for an id below 0.
    Tag(snakehead::Int id = 0) noexcept : id(id) { check(); }
    void init(snakehead::Int id_) noexcept
    {
        id = id_;
        check();
    }

private:
    void check() const noexcept
    {
        if (id < 0)
            snakehead_host_fault("ValueError", "a tag's id is not negative", 26);
    }
};

struct Point : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    double x = 0.0;
    double y = 0.0;
    snakehead::Int hits = 0;
    std::pair<snakehead::Int, snakehead::Int> cell{0, 0};

    Point(double x = 0.0, double y = 0.0) noexcept : x(x), y(y) {}
    void init(double x_, double y_) noexcept
    {
        x = x_;
        y = y_;
    }

    double norm2() const noexcept { return x * x + y * y; }
    double area() const noexcept { return x * y; }   // a property (shapes.stubgen.py)
    snakehead::Int width_of(std::string_view text = "pt") const noexcept
    {
        return snakehead::Int(static_cast<std::int64_t>(text.size()));
    }
    virtual void step() {}

    // Properties a script also writes (shapes.stubgen.py: property=True, setter="set_..."): the
    // setters are not methods of the stub. set_zoom reports a ValueError for a zoom <= 0.
    double zoom() const noexcept { return zoom_; }
    void set_zoom(double v) noexcept
    {
        if (!(v > 0.0)) {
            const std::string text = "zoom must be positive, got " + std::to_string(v);
            snakehead_host_fault("ValueError", text.data(), text.size());
            return;
        }
        zoom_ = v;
        sets_ = sets_ + 1;
    }
    snakehead::Int level() const noexcept { return level_; }
    void set_level(std::int64_t v) noexcept
    {
        level_ = snakehead::Int(v);
        sets_ = sets_ + 1;
    }
    std::string_view title() const noexcept { return title_; }
    void set_title(std::string_view v) noexcept
    {
        title_ = std::string(v);
        sets_ = sets_ + 1;
    }
    // Properties that may be None, both ways: a std::optional of a value. set_limit refuses a limit < 0.
    std::optional<double> limit() const noexcept { return limit_; }
    void set_limit(std::optional<double> v) noexcept
    {
        if (v && *v < 0.0) {
            static constexpr char text[] = "a limit below 0";
            snakehead_host_fault("ValueError", text, sizeof text - 1);
            return;
        }
        limit_ = v;
    }
    std::optional<std::int64_t> rank() const noexcept { return rank_; }
    void set_rank(std::optional<std::int64_t> v) noexcept { rank_ = v; }
    std::optional<std::string_view> note() const noexcept
    {
        return noted_ ? std::optional<std::string_view>(note_) : std::nullopt;
    }
    void set_note(std::optional<std::string_view> v) noexcept
    {
        noted_ = v.has_value();
        note_ = std::string(v.value_or(""));
    }
    // How many times a setter ran (a read-only property).
    snakehead::Int sets() const noexcept { return sets_; }

private:
    double zoom_ = 1.0;
    snakehead::Int level_ = 0;
    snakehead::Int sets_ = 0;
    std::string title_;
    std::optional<double> limit_;
    std::optional<std::int64_t> rank_;
    bool noted_ = false;
    std::string note_;
};

struct Labeled : Point {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::member<Tag> tag;   // a reference: traced, and no attribute (a method reads it)

    Labeled(Tag* tag = nullptr, double x = 0.0, double y = 0.0) noexcept : Point(x, y) { this->tag = tag; }
    void init(Tag* tag_, double x_, double y_) noexcept
    {
        Point::init(x_, y_);
        tag = tag_;
    }
    bool tagged() const noexcept { return tag.get() != nullptr; }
    Tag* label() const noexcept { return tag.get(); }   // a property, None without a tag (shapes.stubgen.py)
    void set_label(Tag* t) noexcept { tag = t; }              // None: a null pointer
    snakehead::Int tag_id() const noexcept { return tag.get() ? tag.get()->id : snakehead::Int(std::int64_t{-1}); }

    void trace_fields(snakehead::Tracer& t) const;   // generated by snakehead stubgen (shapes_trace.cpp)
};

struct Counter : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::Int n = 0;

    void bump() noexcept { n = n + 1; }
    // Claimed @noraise (shapes.stubgen.py): it reports nothing, but an int past 64 bits does not reach it.
    std::int64_t plus(std::int64_t k) const noexcept { return n.value() + k; }
};

// The counter (made by run_program before the script's main runs).
Counter* counter = nullptr;

// `X | None` of value types: std::optional in the host's signature.
std::optional<std::int64_t> scaled(std::optional<std::int64_t> n = std::nullopt, std::int64_t by = 2) noexcept
{
    if (!n)
        return std::nullopt;
    return *n * by;
}
std::optional<double> half(std::optional<double> x) noexcept
{
    return x ? std::optional<double>(*x / 2.0) : std::nullopt;
}
std::optional<std::string_view> greet(std::optional<std::string_view> name, std::optional<bool> loud = std::nullopt) noexcept
{
    if (!name)
        return std::nullopt;
    return (loud && *loud) ? std::string_view("HELLO") : *name;
}

// -- for the generated main (runner in [host]), not for script code ----------------------

// Makes the counter, then runs the script's main; prints whether it was given the program's
// source file (source_path=True), on stderr, which the corpus does not compare.
int run_program(void (*entry)(), int argc, char** argv, const char* program) noexcept;

}  // namespace shapes

namespace shapes {

int run_program(void (*entry)(), int argc, char** argv, const char* program) noexcept
{
    static snakehead::Handle<Counter*> held(snakehead::make<Counter>());
    counter = held.get();
    std::fprintf(stderr, "program: %s\n", program ? program : "(none)");
    return snakehead::run_main(entry, argc, argv);
}

}  // namespace shapes
