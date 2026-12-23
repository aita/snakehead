// SPDX-License-Identifier: MIT
// What OCaml's Unix library lacks for a line editor (tty.ml): the window's size, and on Windows a
// console that reads and writes the escape sequences of other terminals, in UTF-8.
#define CAML_NAME_SPACE
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

#if defined(_WIN32)
#include <windows.h>
#ifndef ENABLE_VIRTUAL_TERMINAL_PROCESSING
#define ENABLE_VIRTUAL_TERMINAL_PROCESSING 0x0004
#endif
#ifndef ENABLE_VIRTUAL_TERMINAL_INPUT
#define ENABLE_VIRTUAL_TERMINAL_INPUT 0x0200
#endif
#else
#include <sys/ioctl.h>
#include <unistd.h>
#endif

// (rows, columns) of the terminal of stdout; (0, 0): not known
value snk_tty_size(value unit)
{
    CAMLparam1(unit);
    CAMLlocal1(size);
    int rows = 0, cols = 0;
#if defined(_WIN32)
    CONSOLE_SCREEN_BUFFER_INFO info;
    if (GetConsoleScreenBufferInfo(GetStdHandle(STD_OUTPUT_HANDLE), &info)) {
        rows = info.srWindow.Bottom - info.srWindow.Top + 1;
        cols = info.srWindow.Right - info.srWindow.Left + 1;
    }
#else
    struct winsize w;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0) {
        rows = w.ws_row;
        cols = w.ws_col;
    }
#endif
    size = caml_alloc_tuple(2);
    Store_field(size, 0, Val_int(rows));
    Store_field(size, 1, Val_int(cols));
    CAMLreturn(size);
}

#if defined(_WIN32)
static DWORD saved_in, saved_out;
static UINT saved_cp;
#endif

// The console made one that takes and gives escape sequences, a key at a time, not echoed; false:
// it is none that can (a pipe, a console from before Windows 10)
value snk_console_raw(value unit)
{
    (void)unit;
#if defined(_WIN32)
    HANDLE in = GetStdHandle(STD_INPUT_HANDLE), out = GetStdHandle(STD_OUTPUT_HANDLE);
    if (!GetConsoleMode(in, &saved_in) || !GetConsoleMode(out, &saved_out))
        return Val_false;
    saved_cp = GetConsoleOutputCP();
    if (!SetConsoleMode(out, saved_out | ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING))
        return Val_false;
    if (!SetConsoleMode(in, ENABLE_VIRTUAL_TERMINAL_INPUT)) {
        SetConsoleMode(out, saved_out);
        return Val_false;
    }
    SetConsoleOutputCP(CP_UTF8);
    return Val_true;
#else
    return Val_false;
#endif
}

value snk_console_restore(value unit)
{
    (void)unit;
#if defined(_WIN32)
    SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), saved_in);
    SetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), saved_out);
    SetConsoleOutputCP(saved_cp);
#endif
    return Val_unit;
}

// Whether a key waits, for at most `ms` milliseconds (Windows, where select() takes no console)
value snk_console_wait(value ms)
{
#if defined(_WIN32)
    const DWORD n = (DWORD)Long_val(ms);
    DWORD r;
    caml_enter_blocking_section();
    r = WaitForSingleObject(GetStdHandle(STD_INPUT_HANDLE), n);
    caml_leave_blocking_section();
    return Val_bool(r == WAIT_OBJECT_0);
#else
    (void)ms;
    return Val_false;
#endif
}

// What was typed, as UTF-8 ("": the end). ReadConsoleW, since a console read as bytes loses
// what its code page lacks.
value snk_console_read(value unit)
{
    CAMLparam1(unit);
#if defined(_WIN32)
    static WCHAR half;   // the first half of a character whose second has not come yet
    WCHAR text[257];
    char bytes[1024];
    DWORD got = 0;
    int n = 0, size;
    BOOL ok;
    if (half != 0)
        text[n++] = half;
    half = 0;
    caml_enter_blocking_section();
    ok = ReadConsoleW(GetStdHandle(STD_INPUT_HANDLE), text + n, 256, &got, NULL);
    caml_leave_blocking_section();
    if (!ok)
        CAMLreturn(caml_copy_string(""));
    n += (int)got;
    if (n > 0 && text[n - 1] >= 0xD800 && text[n - 1] < 0xDC00)
        half = text[--n];
    size = WideCharToMultiByte(CP_UTF8, 0, text, n, bytes, (int)sizeof bytes, NULL, NULL);
    CAMLreturn(caml_alloc_initialized_string((mlsize_t)size, bytes));
#else
    CAMLreturn(caml_copy_string(""));
#endif
}
