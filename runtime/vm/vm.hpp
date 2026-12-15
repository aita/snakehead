// SPDX-License-Identifier: MIT
// The register VM (docs/design/microcontroller.md sections 3 to 8): it runs the images
// `snakehead vm` compiles, with the runtime's own values (snakehead::Int, str, the
// exceptions), on the mini collector (SNAKEHEAD_GC_MINI: registers and containers are
// untagged words, scanned conservatively).
#pragma once

#include <cstddef>
#include <cstdint>

namespace snakehead::vm {

struct Image;

// Loads an image (its bytes must stay where they are while it is loaded: in flash, or a
// buffer the caller keeps) and links it to what earlier images defined (the REPL's
// chunks): functions, classes and globals by name. Null on success, else what is wrong.
const char* load(const std::uint8_t* bytes, std::size_t size, Image** out);

// Runs the image's entry function. 0: it ended (or an uncaught SystemExit of status 0 left it);
// 1: an exception left it (reported on stderr, as CPython's traceback); 2: a fatal error
// stopped it. Then closes the generators left suspended where a cleanup waits (SPEC.md 5.2 A8):
// all of them when `program` (a program's end), else (a REPL chunk) those nothing reaches.
int run(Image* image, bool program = true);

// The REPL's device side: reads framed images ("SHRP", a u32 length, the image) with
// read(data, buf, n) (all n bytes, or false at the end), runs each, and after each writes
// "\x1e" and its status digit and a newline on stdout, so the host knows the chunk is
// done. Returns at the end of the stream.
void repl(bool (*read)(void* data, std::uint8_t* buf, std::size_t n), void* data);

// The register file's size in slots (a frame's registers are a window into it).
std::size_t register_slots();

}  // namespace snakehead::vm
