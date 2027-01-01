// SPDX-License-Identifier: MIT
// What the compiler translated to Python asks of the system beside what `os` has (host_unix.py): processes, signals,
// locks, the terminal. snk_os.py is the same under CPython.
//
// A text that may hold any byte is given and taken as Latin-1: a character for each byte. Several texts are one, each
// ended by a NUL. A result below 0 is an errno, less its sign.
#pragma once

#include <cstdint>
#include <string_view>

namespace snk_os {

// A process of `program` (looked for in PATH), its arguments with its name first, and its environment; the descriptors it has
// as 0, 1 and 2. The process, or an error.
std::int64_t spawn(std::string_view program, std::string_view arguments, std::string_view environment, std::int64_t input,
                   std::int64_t output, std::int64_t errors) noexcept;
// The end of a process, waited for (or only asked for): 0 where it still runs, else 1 + 256 * its status, 2 + 256 * the signal
// that ended it, or an error.
std::int64_t wait(std::int64_t process, bool block) noexcept;
// The first of the processes to end, waited for: 65536 * its number + what wait() gives, or an error.
std::int64_t wait_any() noexcept;
// The end of a process written to `to` when it comes, 32 bytes at once: its number, its status (255: ended by a signal)
// and the time in microseconds, with spaces after them.
void tell_end(std::int64_t process, std::int64_t to) noexcept;
std::int64_t kill(std::int64_t process, std::int64_t signal) noexcept;

// The number that this system gives the signal of that name (SIGINT, ..), 0: it has none.
std::int64_t signal_number(std::string_view name) noexcept;
// What a signal does from now on: 0 its default, 1 nothing, 2 it is kept until next_signal() asks. What it did before, or an error.
std::int64_t set_signal(std::int64_t signal, std::int64_t action) noexcept;
// The next of the signals that came and were kept, 0: none.
std::int64_t next_signal() noexcept;

// The descriptor `onto` made another of the same file as `file` is.
std::int64_t dup2(std::int64_t file, std::int64_t onto) noexcept;
// The whole file locked; an error where another has it and `wait` is false.
std::int64_t lock(std::int64_t file, bool wait) noexcept;
std::int64_t set_nonblock(std::int64_t file) noexcept;
// Whether there is something to read within so many seconds: 1, 0, or an error.
std::int64_t readable(std::int64_t file, double seconds) noexcept;

// The path of the program's own file, "" where the system does not say; under CPython, the script's.
std::string_view executable() noexcept;
// Whether the register VM is linked in (SNK_OS_WITH_VM: tools/self_host.py)
bool vm_inside() noexcept;

// 1000 * rows + columns of the terminal of the output, 0: not known.
std::int64_t terminal_size() noexcept;
// The input's terminal kept as it is, false: it is none; made one that gives a key at a time, not echoed; as it was.
bool keep_terminal() noexcept;
void raw_terminal(bool signals) noexcept;
void restore_terminal() noexcept;

// A console of Windows, as compiler/ocaml/src/host/tty_stubs.c has them.
bool console_raw() noexcept;
void console_restore() noexcept;
bool console_wait(std::int64_t milliseconds) noexcept;
std::string_view console_read() noexcept;
void console_signals(bool on) noexcept;
void console_utf8(bool on) noexcept;

// What runner in [host] of snakehead.toml names: the program's main, on a stack as large as the OCaml's (a gigabyte, of which
// only what is used is real memory), for the compiler's functions call themselves as deep as what they read is nested.
int run(void (*entry)(), int argc, char** argv, const char* program) noexcept;

}  // namespace snk_os
