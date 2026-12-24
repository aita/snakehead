// SPDX-License-Identifier: MIT
// The runtime's core, the two outputs (snakehead/core/output.hpp).
#include "snakehead/core/output.hpp"

#include "snakehead/low.hpp"

namespace snakehead::core::output {

namespace low = snakehead::low;

// (docs/design/output.md has the measurement. Where each text goes out at once, on a microcontroller and on
// WebAssembly, they put the pieces of one together.)
#if defined(SNAKEHEAD_MCU)
inline constexpr size_t out_room = 128;
inline constexpr size_t err_room = 128;
#elif defined(__EMSCRIPTEN__)
inline constexpr size_t out_room = 1024;
inline constexpr size_t err_room = 1024;
#else
inline constexpr size_t out_room = 131072;
inline constexpr size_t err_room = 1024;
#endif

static char out_bytes[out_room];
static char err_bytes[err_room];

// bytes[gone .. ready) are to be written. `gone` is above 0 only while a write is under way: it takes them before
// it begins, so that a rescue does not write them again.
struct Output {
    char* bytes;
    size_t room;
    size_t ready;
    size_t gone;
    snk_output_mode mode;
    bool line;   // the text under way has the end of a line
};
static Output outputs[2] = {{out_bytes, out_room, 0, 0, SNK_OUTPUT_FULL, false}, {err_bytes, err_room, 0, 0, SNK_OUTPUT_AT_ONCE, false}};

static Output* output(int32_t which) { return which == snk_output_err ? &outputs[1] : &outputs[0]; }

// All that is kept goes out. An error drops the rest, unless it is one after which it may go out later.
static int32_t drain(int32_t which, Output* o)
{
    const size_t end = o->ready;
    if (end == 0)
        return 0;
    const size_t from = low::exchange(&o->gone, end, low::Order::acq_rel);
    snk_written w;
    w.size = 0;
    w.error = 0;
    w.kept = false;
    if (from < end)
        w = snk_rt_output(which, low::at(o->bytes, from), end - from);
    // (`ready` first: between the two a rescue finds nothing)
    low::atomic_store(&o->ready, static_cast<size_t>(0), low::Order::release);
    low::atomic_store(&o->gone, static_cast<size_t>(0), low::Order::release);
    if (w.error != 0 && w.kept) {
        const size_t left = end - from - w.size;
        low::move(o->bytes, low::at(o->bytes, from + w.size), left);
        low::atomic_store(&o->ready, left, low::Order::release);
    }
    return w.error;
}

static void keep(Output* o, const char* t, size_t n)
{
    low::copy(low::at(o->bytes, o->ready), t, n);
    low::atomic_store(&o->ready, o->ready + n, low::Order::release);
}

extern "C" {

void snk_output_set_mode(int32_t which, snk_output_mode mode) { output(which)->mode = mode; }

int32_t snk_output_put(int32_t which, const char* t, size_t n)
{
    Output* const o = output(which);
    if (o->mode == SNK_OUTPUT_LINES && !o->line)
        o->line = low::find_byte(t, 10, n) != low::none || low::find_byte(t, 13, n) != low::none;
    if (n <= o->room - o->ready) {
        keep(o, t, n);
        return 0;
    }
    int32_t error = drain(which, o);
    if (error == snk_output_interrupted)   // (the text was waiting too)
        return error;
    size_t written = 0;
    bool kept = true;
    if (error == 0 && n >= o->room) {
        const snk_written w = snk_rt_output(which, t, n);
        written = w.size;
        error = w.error;
        kept = w.kept;
        if (error == 0)
            return 0;
    }
    // (what does not fit after an error is lost, and the error says so)
    if (kept) {
        const size_t left = n - written, fits = o->room - o->ready;
        keep(o, low::at(t, written), left < fits ? left : fits);
    }
    return error;
}

int32_t snk_output_end(int32_t which)
{
    Output* const o = output(which);
    const bool now = o->mode == SNK_OUTPUT_AT_ONCE || o->line;
    o->line = false;
    return now ? drain(which, o) : 0;
}

int32_t snk_output_line(int32_t which, const char* t, size_t n)
{
    Output* const o = output(which);
    const size_t ready = o->ready;
    if (n < o->room - ready) {
        low::copy(low::at(o->bytes, ready), t, n);
        low::store<char>(o->bytes, ready + n, 10);
        low::atomic_store(&o->ready, ready + n + 1, low::Order::release);
        o->line = false;
        return o->mode == SNK_OUTPUT_FULL ? 0 : drain(which, o);
    }
    const int32_t first = snk_output_put(which, t, n), second = snk_output_put(which, "\n", 1), third = snk_output_end(which);
    return first != 0 ? first : second != 0 ? second : third;
}

int32_t snk_output_flush(int32_t which) { return drain(which, output(which)); }

void snk_output_rescue(int32_t which)
{
    Output* const o = output(which);
    const size_t end = low::atomic_load(&o->ready, low::Order::acquire);
    const size_t from = low::exchange(&o->gone, end, low::Order::acq_rel);
    if (from < end)
        static_cast<void>(snk_rt_output(which, low::at(o->bytes, from), end - from));
}

}  // extern "C"

}  // namespace snakehead::core::output
