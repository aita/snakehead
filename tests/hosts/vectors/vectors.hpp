// The vectors test's host API as a header (hand-written host code): host classes with operators. In a
// class that declares snakehead_operators add(), sub(), mul(), their reflected forms, neg(), eq() and
// hash() are the operators; `snakehead stubgen` (vectors.stubgen.py) writes vectors.pyi and
// vectors_trace.cpp, and vectors.py is the CPython twin.
#pragma once

#include <cstdint>
#include <optional>
#include <string>

#include "snakehead/host.h"
#include "snakehead/snakehead.hpp"

namespace vectors {

// How many times an eq() ran (none for an object and itself).
inline std::int64_t compared = 0;
inline std::int64_t comparisons() noexcept { return compared; }

// Two floats: arithmetic, ==, and by len() and at() `x, y = v`. No hash(): not a key.
struct Vec : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static constexpr bool snakehead_operators = true;

    double x = 0.0;
    double y = 0.0;

    Vec(double x = 0.0, double y = 0.0) noexcept : x(x), y(y) {}
    void init(double x_, double y_) noexcept
    {
        x = x_;
        y = y_;
    }

    Vec* add(Vec* o) const noexcept { return snakehead::make<Vec>(x + o->x, y + o->y); }
    Vec* sub(Vec* o) const noexcept { return snakehead::make<Vec>(x - o->x, y - o->y); }
    Vec* mul(double k) const noexcept { return snakehead::make<Vec>(x * k, y * k); }
    Vec* rmul(double k) const noexcept { return mul(k); }
    Vec* rsub(double k) const noexcept { return snakehead::make<Vec>(k - x, k - y); }
    Vec* neg() const noexcept { return snakehead::make<Vec>(-x, -y); }
    bool eq(Vec* o) const noexcept
    {
        ++compared;
        return x == o->x && y == o->y;
    }
    std::int64_t len() const noexcept { return 2; }
    double at(std::int64_t i) const noexcept { return i == 0 ? x : y; }

    double dot(Vec* o) const noexcept { return x * o->x + y * o->y; }
};

// One derived from it: the base's operators, which give the base's class.
struct Marker : Vec {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::Int id = 0;

    Marker(std::int64_t id = 0, double x = 0.0, double y = 0.0) noexcept : Vec(x, y), id(id) {}
    void init(std::int64_t id_, double x_, double y_) noexcept
    {
        Vec::init(x_, y_);
        id = id_;
    }
};

// A cell of a grid: == and hash(), so a dict's key and a set's element; minus gives a number, and
// plus takes a number, which the host refuses when it is negative.
struct Cell : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static constexpr bool snakehead_operators = true;

    snakehead::Int col = 0;
    snakehead::Int row = 0;

    Cell(std::int64_t col = 0, std::int64_t row = 0) noexcept : col(col), row(row) {}
    void init(std::int64_t col_, std::int64_t row_) noexcept
    {
        col = col_;
        row = row_;
    }

    bool eq(Cell* o) const noexcept { return col == o->col && row == o->row; }
    std::int64_t hash() const noexcept { return col.value() * 1000 + row.value(); }
    std::int64_t sub(Cell* o) const noexcept
    {
        const std::int64_t a = col.value() - o->col.value(), b = row.value() - o->row.value();
        return (a < 0 ? -a : a) + (b < 0 ? -b : b);
    }
    Cell* add(std::int64_t n) const noexcept
    {
        if (n < 0) {
            const std::string text = "a cell plus " + std::to_string(n);
            snakehead_host_fault("ValueError", text.data(), text.size());
            return nullptr;
        }
        return snakehead::make<Cell>(col.value() + n, row.value());
    }
};

// Shapes of several classes compared through their base: its eq() and hash() are virtual, and what a
// class below writes is found wherever the base's is asked. (Each eq() answers alike from both sides.)
struct Shape : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static constexpr bool snakehead_operators = true;

    double size = 0.0;

    Shape(double size = 0.0) noexcept : size(size) {}
    void init(double s) noexcept { size = s; }
    virtual bool eq(Shape* o) const noexcept { return this == o; }
    virtual std::int64_t hash() const noexcept { return 0; }
};
struct Circle : Shape {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    Circle(double size = 0.0) noexcept : Shape(size) {}
    void init(double s) noexcept { Shape::init(s); }
    bool eq(Shape* o) const noexcept override
    {
        return snakehead::is_instance(o, &Circle::descriptor) && size == o->size;
    }
    std::int64_t hash() const noexcept override { return static_cast<std::int64_t>(size); }
};

// An object that moves: its position is a property, written through set_pos (the reference's barrier
// is in the host's field).
struct Body : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::member<Vec> at_;

    Body(Vec* pos = nullptr) noexcept { at_ = pos; }
    void init(Vec* pos) noexcept { at_ = pos; }

    Vec* pos() const noexcept { return at_.get(); }
    void set_pos(Vec* v) noexcept
    {
        at_ = v;
        ++sets_;
    }
    std::int64_t sets() const noexcept { return sets_; }
    // Where it heads, and its greatest speed: None for none.
    Vec* goal() const noexcept { return goal_.get(); }
    void set_goal(Vec* v) noexcept { goal_ = v; }
    std::optional<double> cap() const noexcept { return cap_; }
    void set_cap(std::optional<double> v) noexcept { cap_ = v; }
    void trace_fields(snakehead::Tracer& t) const;   // generated by snakehead stubgen

private:
    std::int64_t sets_ = 0;
    snakehead::member<Vec> goal_;
    std::optional<double> cap_;
};

// One whose init() makes an object of its own (vectors.stubgen.py: allocates=True), which a script
// class's super().__init__() calls.
struct Track : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    Track(double length = 1.0) noexcept { init(length); }
    void init(double length) noexcept { end_ = snakehead::make<Vec>(length, 0.0); }
    Vec* end() const noexcept { return end_.get(); }
    void trace_fields(snakehead::Tracer& t) const;   // generated by snakehead stubgen

private:
    snakehead::member<Vec> end_;
};

// Three items, or as many as asked, for unpacking.
struct Row : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static constexpr bool snakehead_operators = true;

    std::int64_t len() const noexcept { return n_; }
    Cell* at(std::int64_t i) const noexcept { return snakehead::make<Cell>(i, i * i); }
    void resize(std::int64_t to) noexcept { n_ = to; }

private:
    std::int64_t n_ = 3;
};

}  // namespace vectors
