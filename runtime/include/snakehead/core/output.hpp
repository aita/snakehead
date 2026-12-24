// SPDX-License-Identifier: MIT
// The runtime's core: the standard output and the errors' output, each with a buffer (docs/design/output.md).
//
// It keeps what is written and decides when it goes out. Writing it to the system is the host's
// (snk_rt_output), and so is the lock: but for snk_output_rescue, one thread at a time calls these. Nothing is
// allocated.
#pragma once

#include "snakehead/core/base.hpp"

extern "C" {

// Which of the two (the descriptors' numbers)
inline constexpr int32_t snk_output_out = 1, snk_output_err = 2;

// When what is kept goes out, beside where it does not fit
enum snk_output_mode : int32_t {
    SNK_OUTPUT_FULL,      // not before
    SNK_OUTPUT_LINES,     // at the end of a text with a "\n" or a "\r" in it, as CPython's line buffering
    SNK_OUTPUT_AT_ONCE    // at the end of each text
};

// What became of some bytes: how many went out, and the error (errno's, or snk_output_interrupted) that left the
// others behind, 0 for none. `kept`: those may go out later, as where the descriptor would have had to wait.
struct snk_written {
    size_t size;
    int32_t error;
    bool kept;
};
inline constexpr int32_t snk_output_interrupted = -1;   // a Ctrl+C ended a wait: no error of the output's

void snk_output_set_mode(int32_t which, snk_output_mode mode);
// A piece of a text, and the end of the text. Their results are errors, as snk_written's.
int32_t snk_output_put(int32_t which, const char* t, size_t n);
int32_t snk_output_end(int32_t which);
// A whole text that is a line, its newline added
int32_t snk_output_line(int32_t which, const char* t, size_t n);
int32_t snk_output_flush(int32_t which);
// What is kept goes out without the lock, as the process ends while another thread may hold it. Only bytes that
// are written are read. What the other is writing out at this moment is left to it; at worst a piece comes twice.
void snk_output_rescue(int32_t which);

// The host's: writes t[0 .. n) to the system, all of it unless an error comes.
snk_written snk_rt_output(int32_t which, const char* t, size_t n);

}  // extern "C"
