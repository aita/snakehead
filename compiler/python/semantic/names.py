# SPDX-License-Identifier: MIT
"""C++ spellings of Python names, one to one (compiler/ocaml/src/semantic/names.ml, where the rules are explained): keywords get a
trailing underscore, reserved names move their leading underscore to the end, and the names those forms could meet are
escaped; the compiler's own names (hidden) begin with "$" and have a prefix of their own in C++."""

from __future__ import annotations

from hir.hidden import is_hidden
from semantic.c_macros import NAMES

CPP_KEYWORDS = [
    "alignas", "alignof", "and", "and_eq", "asm", "auto", "bitand", "bitor", "bool", "break", "case", "catch", "char",
    "char8_t", "char16_t", "char32_t", "class", "compl", "concept", "const", "consteval", "constexpr", "constinit",
    "const_cast", "continue", "co_await", "co_return", "co_yield", "decltype", "default", "delete", "do", "double",
    "dynamic_cast", "else", "enum", "explicit", "export", "extern", "false", "float", "for", "friend", "goto", "if",
    "import", "inline", "int", "long", "module", "mutable", "namespace", "new", "noexcept", "not", "not_eq", "nullptr",
    "operator", "or", "or_eq", "private", "protected", "public", "register", "reinterpret_cast", "requires", "return",
    "short", "signed", "sizeof", "static", "static_assert", "static_cast", "struct", "switch", "template", "this",
    "thread_local", "throw", "true", "try", "typedef", "typeid", "typename", "union", "unsigned", "using", "virtual",
    "void", "volatile", "wchar_t", "while", "xor", "xor_eq",
    # names the generated code itself uses
    "snakehead", "std", "state", "out", "descriptor", "type",
    # functions it calls unqualified, which a member would hide
    "repr_text", "to_text",
    # members every class struct has
    "gc_type", "trace_fields",
    # the runtime's base of every class: within a class its name is that base, not a class of the module
    "Object",
    # a function of the C library that no macro covers
    "longjmp",
    # MSVC's own keywords, which it reads with one underscore too (`_leave` is its `__leave`)
    "_alignof", "_asm", "_assume", "_based", "_builtin_alignof", "_cdecl", "_clrcall", "_declspec", "_event", "_except",
    "_fastcall", "_finally", "_forceinline", "_hook", "_identifier", "_if_exists", "_if_not_exists", "_inline", "_int8",
    "_int16", "_int32", "_int64", "_interface", "_leave", "_multiple_inheritance", "_noop", "_pragma", "_ptr32", "_ptr64",
    "_raise", "_single_inheritance", "_sptr", "_stdcall", "_super", "_thiscall", "_try", "_unaligned", "_unhook", "_uptr",
    "_uuidof", "_vectorcall", "_virtual_inheritance", "_w64",
]  # fmt: skip
ESCAPED = {n: True for n in CPP_KEYWORDS + [n for line in NAMES for n in line.split(" ")]}

# The C++ keywords no Python name spells: their underscored forms (and_, class_) meet nothing
PYTHON_KEYWORDS = [
    "and", "assert", "break", "class", "continue", "else", "for", "if", "import", "not", "or", "return", "try", "while",
]  # fmt: skip

# The stems of the members (repr_) that a struct the compiler writes gets
MEMBER_STEMS = [
    "init", "repr", "str", "format", "eq", "ne", "hash", "lt", "le", "gt", "ge", "enter", "exit", "post_init", "keys",
    "self",
    # the locals a frame of the test macros declares
    "fn", "snk_ret", "snk_fn", "depth",
    # a generator's members of the runtime's base (generators.hpp)
    "exc", "caller_exc",
    # the locals a generated dunder declares
    "recursion_depth", "repr_running",
    # the functions beside an Enum, a union or a NamedTuple, called unqualified
    "enum_name", "enum_value", "enum_index", "enum_members", "enum_missing", "enum_name_index", "enum_name_or_none",
    "enum_value_members", "enum_flag_name", "enum_invert", "enum_contains", "enum_bit_count", "union_text",
    "union_repr", "as_tuple",
]  # fmt: skip

HIDDEN_PREFIX = "snk_h_"
ESCAPE_PREFIX = "snk_u_"


def is_cpp_keyword(name: str) -> bool:
    # (SNK_...: the macros of generated code, snakehead/check.hpp)
    return name in ESCAPED or name.startswith("SNK_")


def keyword_name(stem: str) -> bool:
    """Whether it is a C++ keyword that a Python name can spell."""
    return is_cpp_keyword(stem) and stem not in PYTHON_KEYWORDS


def is_upper(c: str) -> bool:
    return "A" <= c <= "Z"


def reserved(name: str) -> bool:
    """Whether C++ reserves it for how it begins."""
    return len(name) >= 2 and name[0] == "_" and (name[1] == "_" or is_upper(name[1]))


# (what an instance of a generic Protocol has in its name, `Source[int]`, after the first three)
SPELLED = {"<": "Zf", ">": "Zg", "Z": "ZZ", "$": "Zd", ".": "Zp", "[": "Zl", "]": "Zr", ",": "Zc", "|": "Zo", "(": "Zi", ")": "Zj", "*": "Zm", "'": "Zq", '"': "Zq", " ": ""}


def spell(s: str) -> str:
    """The name without "__" and without a leading underscore, one to one: `__init__` -> `ZuZuinit_Zu`; a $ is
    "Zd", a . (of a class defined inside another, `A.B`) "Zp", and the < and > of `f.<locals>.C` "Zf" and "Zg"."""
    out: list[str] = []
    last = "_"
    for c in s:
        out.append("Zu" if c == "_" and last == "_" else SPELLED.get(c, c))
        last = c
    return "".join(out)


def instance(name: str) -> str:
    """The C++ name of an instance of a generic Protocol: Source_int_ of `Source[int]`, where its parts have no underscore."""
    if not is_upper(name[0]) or any(not (c.isascii() and c.isalnum()) and c not in "[], |" for c in name):
        return escape(name)
    out: list[str] = []
    for c in name:
        if c not in "[], |":
            out.append(c)
        elif out[-1] != "_":
            out.append("_")
    return "".join(out)


def escape(name: str) -> str:
    return ESCAPE_PREFIX + spell(name)


def join(a: str, b: str) -> str:
    """A C++ name made of two: of a run of underscores at the joint, only the first stays one (int_Zuset_)."""
    out: list[str] = []
    last = ""
    for c in f"{a}_{b}":
        out.append("Zu" if c == "_" and last == "_" else c)
        last = c
    return "".join(out)


def cpp(name: str) -> str:
    """The C++ name of a Python name, one to one."""
    if "[" in name:
        return instance(name)
    if is_hidden(name):
        return HIDDEN_PREFIX + spell(name[1:])
    stem = name.strip("_")
    if stem == "":
        return name if len(name) == 1 else escape(name)
    before = len(name) - len(name.lstrip("_"))
    after = len(name) - len(name.rstrip("_"))
    if before >= 2 or after >= 2 or "__" in stem or "$" in name or "." in name or name.startswith("snk_"):
        return escape(name)
    if reserved(name):
        return escape(name) if after > 0 or keyword_name(stem) else stem + "_"
    if before > 0:
        return escape(name) if after == 0 and is_cpp_keyword(name) else name
    if after == 0:
        return name + "_" if is_cpp_keyword(name) else name
    return escape(name) if is_upper(stem[0]) or keyword_name(stem) or stem in MEMBER_STEMS else name


def type_cpp(name: str, hidden_types: dict[str, bool]) -> str:
    """The C++ name of a class or an Enum. `hidden_types`: the C++ names (those of its module) that something inside a struct or a function of
    the program has too."""
    n = cpp(name)
    return f"{HIDDEN_PREFIX}type_{spell(name)}" if n in hidden_types else n


SET_FLAG = "$is_set_"


def set_flag(name: str) -> str:
    """The flag of a local that may be read before it is set (semantic/unset_locals.ml)."""
    return SET_FLAG + name


def is_set_flag(name: str) -> bool:
    return name.startswith(SET_FLAG)
