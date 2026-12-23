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
#include <signal.h>
#include <sys/ioctl.h>
#include <unistd.h>
#endif

// The number of the signal that says the window has a new size (Sys has a name for it from OCaml 5.4
// on); 0: there is none
value snk_sigwinch(value unit)
{
    (void)unit;
#if defined(SIGWINCH)
    return Val_int(SIGWINCH);
#else
    return Val_int(0);
#endif
}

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

// The console's output in UTF-8 from here on (true), or as it was: for a whole session, since what
// a chunk prints comes between two texts typed
value snk_console_utf8(value on)
{
#if defined(_WIN32)
    if (Bool_val(on)) {
        saved_cp = GetConsoleOutputCP();
        SetConsoleOutputCP(CP_UTF8);
    } else if (saved_cp != 0)
        SetConsoleOutputCP(saved_cp);
#else
    (void)on;
#endif
    return Val_unit;
}

// The console made one that takes and gives escape sequences, a key at a time, not echoed; false:
// it is none that can (a pipe, a console from before Windows 10)
value snk_console_raw(value unit)
{
    (void)unit;
#if defined(_WIN32)
    HANDLE in = GetStdHandle(STD_INPUT_HANDLE), out = GetStdHandle(STD_OUTPUT_HANDLE);
    if (!GetConsoleMode(in, &saved_in) || !GetConsoleMode(out, &saved_out))
        return Val_false;
    if (!SetConsoleMode(out, saved_out | ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING))
        return Val_false;
    if (!SetConsoleMode(in, ENABLE_VIRTUAL_TERMINAL_INPUT)) {
        SetConsoleMode(out, saved_out);
        return Val_false;
    }
    return Val_true;
#else
    return Val_false;
#endif
}

// Under snk_console_raw: Ctrl-C a signal again (true), or a key
value snk_console_signals(value on)
{
#if defined(_WIN32)
    SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), ENABLE_VIRTUAL_TERMINAL_INPUT | (Bool_val(on) ? ENABLE_PROCESSED_INPUT : 0));
#else
    (void)on;
#endif
    return Val_unit;
}

value snk_console_restore(value unit)
{
    (void)unit;
#if defined(_WIN32)
    SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), saved_in);
    SetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), saved_out);
#endif
    return Val_unit;
}

#if defined(_WIN32)
// Whether the console's next events have a character ReadConsoleW gives; those before it that have
// none (a key let go, the mouse, the focus, a new size) are taken out, since they too end a wait for
// the console, and ReadConsoleW would then wait for a key.
static int character_waits(HANDLE in)
{
    INPUT_RECORD r;
    DWORD n;
    while (PeekConsoleInputW(in, &r, 1, &n) && n == 1) {
        if (r.EventType == KEY_EVENT && r.Event.KeyEvent.uChar.UnicodeChar != 0
            && (r.Event.KeyEvent.bKeyDown || r.Event.KeyEvent.wVirtualKeyCode == VK_MENU))   // (Alt and digits: given as Alt goes up)
            return 1;
        if (!ReadConsoleInputW(in, &r, 1, &n))
            return 0;
    }
    return 0;
}
#endif

// Whether a key waits, for at most `ms` milliseconds (Windows, where select() takes no console)
value snk_console_wait(value ms)
{
#if defined(_WIN32)
    HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
    const ULONGLONG until = GetTickCount64() + (ULONGLONG)Long_val(ms);
    int waits;
    caml_enter_blocking_section();
    while (!(waits = character_waits(in))) {
        const ULONGLONG now = GetTickCount64();
        if (now >= until || WaitForSingleObject(in, (DWORD)(until - now)) != WAIT_OBJECT_0)
            break;
    }
    caml_leave_blocking_section();
    return Val_bool(waits);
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
    int n, size;
    BOOL ok;
    do {   // (again where all that came is such a half: "" would say that the input has ended)
        n = 0;
        if (half != 0)
            text[n++] = half;
        half = 0;
        caml_enter_blocking_section();
        ok = ReadConsoleW(GetStdHandle(STD_INPUT_HANDLE), text + n, 256, &got, NULL);
        caml_leave_blocking_section();
        if (!ok || got == 0)
            CAMLreturn(caml_copy_string(""));
        n += (int)got;
        if (text[n - 1] >= 0xD800 && text[n - 1] < 0xDC00)
            half = text[--n];
    } while (n == 0);
    size = WideCharToMultiByte(CP_UTF8, 0, text, n, bytes, (int)sizeof bytes, NULL, NULL);
    CAMLreturn(caml_alloc_initialized_string((mlsize_t)size, bytes));
#else
    CAMLreturn(caml_copy_string(""));
#endif
}
