// SPDX-License-Identifier: MIT
// The register VM (docs/design/microcontroller.md sections 3 to 8): it runs the images
// `snakehead run` compiles, with the runtime's own values (snakehead::Int, str, the
// exceptions), on the mini collector (SNAKEHEAD_GC_MINI: registers and containers are
// untagged words, scanned conservatively).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace snakehead::vm {

struct Image;

// The version of the images this VM runs, and no other (compiler/ocaml/src/vm/vmgen.ml writes it).
constexpr std::uint16_t image_version = 39;
// Whether a module of an image may be written in this (Syntax.Dialect.table): an image that says another is refused.
constexpr bool known_mode(std::string_view name) noexcept { return name == "snakehead" || name == "python"; }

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
// done ("\x1e" "4", a space and the exit status for one an uncaught SystemExit left). Returns at
// the end of the stream. An image of length 0 asks what the device does beside that
// (docs/design/repl.md, 2): it answers "features:", "exit", "shown" (a chunk's last value shown
// is kept in the module's $last) and `features`, each after a space, and status 0.
void repl(bool (*read)(void* data, std::uint8_t* buf, std::size_t n), void* data, const char* features = "");

// For a host that drives the program itself (main in [host]): the program's image, which
// `snakehead run` links into the executable, is loaded and its modules' top level run at the
// first call; then the function `name` ("mod.f") is called with its arguments' words, and its
// result's word returned. An exception leaving it stays pending (for the host's
// guarded_call), as one leaving a C++ path's function is.
std::uint64_t call(const char* name, const std::uint64_t* args, std::uint32_t n);
// A host's resumption of a coroutine (a generator) of the program, as its word: 1 when it
// yielded (*out: what it waits on), 0 when it ended (*out: its return value), -1 when an
// exception left it (pending). An exception pending at the call (a cancel) is thrown in where it
// waits.
int resume(std::uint64_t gen, std::uint64_t* out);
// Why the bytes may not be loaded as the module (or the package) `name`, or an empty text: the check of an image
// from outside the program (docs/design/loading.md, 3), where the VM is built to load modules (else: that it is not).
std::string verify(const std::uint8_t* bytes, std::size_t size, const std::string& name);
// The register file's size in slots (a frame's registers are a window into it).
std::size_t register_slots();

}  // namespace snakehead::vm
