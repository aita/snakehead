# SPDX-License-Identifier: MIT
"""The register VM's natives for the C functions of the system that stdlib/ calls (snakehead_system;
docs/design/files.md, section 9), for a desktop's shvm: runtime/vm/build.py compiles them in.

`write(DIR)` reads the cffi build file stdlib/snakehead_system_build.py, as the compiler does, without
running it, and writes two files into DIR:

- system_unit.c: set_source's C code, and a function with external linkage over each one of the
  cdef, which takes and gives 64-bit words;
- system_natives.cpp: `snakehead_vm_system_natives`, a native per function ("sys:NAME") and the few
  operations of cdata that stdlib/ uses with them ("sys:$NAME").

The cdef of that file has only the types this reads: int64_t and pointers.
"""
from __future__ import annotations

import ast
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent.parent

NATIVES = """// written by runtime/vm/system.py from stdlib/snakehead_system_build.py: do not edit
#if defined(SNAKEHEAD_VM_MODULES)
#include <cstdint>
#include <string_view>
import snakehead;
#else
#include "snakehead/snakehead.hpp"
#endif
#include "VMDIR/vm_host.hpp"

using namespace snakehead;
using vm::host::int_of_word;
using vm::host::pointer_from_word;
using vm::host::to_word;

extern "C" {
%s
}

namespace {
constinit const ffi::CType file_type{"sys_file", ffi::CKind::record, 0, nullptr, -1, nullptr};
constinit const ffi::CType file_pointer{"sys_file *", ffi::CKind::pointer, sizeof(void*), &file_type, -1, nullptr};

std::uint64_t int_arg(std::uint64_t w)
{
    const Int v = int_of_word(w);
    if (!ffi::in_range<std::int64_t>(v))
        raise_kind(FaultKind::OverflowError, "int too big to convert");
    return static_cast<std::uint64_t>(v.low_bits());
}
std::uint64_t pointer_arg(std::uint64_t w)
{
    return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(pointer_from_word<ffi::CData*>(w)->data));
}
void* pointer_of(std::uint64_t v) { return reinterpret_cast<void*>(static_cast<std::uintptr_t>(v)); }
}  // namespace

extern const vm::host::Entry snakehead_vm_system_natives[] = {
%s
    {"sys:$of_bytes", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {
        *r = to_word(ffi::of_bytes(bytes::of_object(pointer_from_word<BytesObject*>(a[0])))); }},
    {"sys:$buffer", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {
        *r = to_word(ffi::buffer(pointer_from_word<ffi::CData*>(a[0]), int_of_word(a[1]))); }},
    {"sys:$buffer_bytes", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {
        *r = to_word(static_cast<const Object*>(ffi::buffer_bytes(pointer_from_word<ffi::Buffer*>(a[0])).object_or_empty())); }},
    {"sys:$fill", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {   // (into a bytearray, from C's memory)
        ffi::memmove(bytearray::of_object(pointer_from_word<ByteArrayObject*>(a[0])), pointer_from_word<ffi::CData*>(a[1]), int_of_word(a[2])); *r = 0; }},
    {"sys:$check_signals", [](std::uint64_t*, std::uint32_t, std::uint64_t* r) { check_signals(); *r = 0; }},
    {"sys:$platform", [](std::uint64_t*, std::uint32_t, std::uint64_t* r) { *r = to_word(sys_platform()); }},
    {"sys:$program_file", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {
        *r = to_word(program_file(str::of_object(pointer_from_word<StrObject*>(a[0])))); }},
    {"sys:$write_output", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {
        *r = to_word(write_output(int_of_word(a[0]), bytes::of_object(pointer_from_word<BytesObject*>(a[1])))); }},
    {"sys:$flush_output", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) { *r = to_word(flush_output(int_of_word(a[0]))); }},
    {"sys:$output_lines", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) { output_lines(int_of_word(a[0]), a[1] != 0); *r = 0; }},
    {"sys:$open_kept_output", [](std::uint64_t*, std::uint32_t, std::uint64_t* r) { *r = to_word(open_kept_output()); }},
    {"sys:$close_kept_output", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) { close_kept_output(int_of_word(a[0])); *r = 0; }},
    {"sys:$take_kept_output", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) { *r = to_word(take_kept_output(int_of_word(a[0]))); }},
    {"sys:$push_output", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) { push_output(int_of_word(a[0]), int_of_word(a[1])); *r = 0; }},
    {"sys:$pop_output", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) { pop_output(int_of_word(a[0]), int_of_word(a[1])); *r = 0; }},
    {nullptr, nullptr},
};
"""

# The functions that never wait for anything: where the program has threads, no other one gets a turn during them
SHORT = {"sys_strerror", "sys_is_windows", "sys_no_children", "sys_utf8_whole", "sys_open_flag", "sys_errno", "sys_stat_field", "sys_pid", "sys_environ",
         "sys_cpus", "sys_exit_now", "sys_signal_name"}

# ffi.gc(x, lib.NAME_free)
GC = """    {"sys:$gc_%s", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {
        *r = to_word(ffi::Destructor{+[](const ffi::CData* c) noexcept {
            snk_vm_%s(static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(c->data))); }}(
            pointer_from_word<ffi::CData*>(a[0]))); }},"""


def read(build_file: pathlib.Path) -> tuple[str, str]:
    """The cdef and the C source of a cffi build file."""
    cdef = source = ""
    for node in ast.walk(ast.parse(build_file.read_text(encoding="utf-8"))):
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
            texts = [a.value for a in node.args if isinstance(a, ast.Constant) and isinstance(a.value, str)]
            if node.func.attr == "cdef":
                cdef += texts[0]
            elif node.func.attr == "set_source":
                source = texts[1]
    return cdef, source


def functions(cdef: str) -> list[tuple[str, str, list[str]]]:
    """The functions of the cdef: the result's C type, the name, the parameters as declared."""
    return [(ret.strip(), name, [] if params.strip() == "void" else [p.strip() for p in params.split(",")])
            for ret, name, params in re.findall(r"^\s*(?!typedef)([\w ]+[ *]+)(\w+)\((.*?)\);", cdef, re.M | re.S)]


def write(where: pathlib.Path) -> tuple[pathlib.Path, pathlib.Path]:
    cdef, source = read(ROOT / "stdlib" / "snakehead_system_build.py")
    wrappers, prototypes, entries = [], [], []
    for ret, name, args in functions(cdef):
        types = [re.sub(r"\w+$", "", a).strip() for a in args]
        words = ", ".join(f"uint64_t a{i}" for i in range(len(args))) or "void"
        call = f"{name}({', '.join(f'({t})(uintptr_t)a{i}' if '*' in t else f'({t})a{i}' for i, t in enumerate(types))})"
        value = "" if ret == "void" else "(uint64_t)(uintptr_t)" if "*" in ret else "(uint64_t)"
        body = f"return {value}{call};" if value else f"{call}; return 0;"
        wrappers.append(f"uint64_t snk_vm_{name}({words}) {{ {body} }}")
        prototypes.append(f"std::uint64_t snk_vm_{name}({words.replace('uint64_t', 'std::uint64_t')});")
        given = ", ".join(f"{'pointer_arg' if '*' in t else 'int_arg'}(a[{i}])" for i, t in enumerate(types))
        checked = f"std::uint64_t v[] = {{{given}}}; if (raised()) return; " if args else ""
        done = f"snk_vm_{name}({', '.join(f'v[{i}]' for i in range(len(args)))})"
        if name not in SHORT and not name.endswith("_free"):
            done = f"[&] {{ const threading::Blocked waiting; return {done}; }}()"
        if ret == "void":
            result = f"static_cast<void>({done}); *r = 0;"
        elif "*" in ret:
            of = "ffi::char_pointer_type" if "char" in ret else "file_pointer"
            result = f"*r = to_word(ffi::make_cdata({of}, pointer_of({done}), -1, nullptr));"
        else:
            result = f"*r = to_word(Int(static_cast<std::int64_t>({done})));"
        entries.append(f'    {{"sys:{name}", []([[maybe_unused]] std::uint64_t* a, std::uint32_t, std::uint64_t* r) {{ {checked}{result} }}}},')
        if name.endswith("_free"):
            entries.append(GC % (name, name))
    unit, natives = where / "system_unit.c", where / "system_natives.cpp"
    for path, text in ((unit, "/* written by runtime/vm/system.py from stdlib/snakehead_system_build.py: do not edit */\n"
                              "#define _GNU_SOURCE 1\n#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n"
                              + source + "\n" + "\n".join(wrappers) + "\n"),
                       (natives, NATIVES.replace("VMDIR", (ROOT / "runtime" / "vm").as_posix()) % ("\n".join(prototypes), "\n".join(entries)))):
        if not path.exists() or path.read_text(encoding="utf-8") != text:
            path.write_text(text, encoding="utf-8")
    return unit, natives
