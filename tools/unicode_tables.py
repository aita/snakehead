# SPDX-License-Identifier: MIT
"""Write the runtime core's Unicode tables, those of str's case and class methods
(runtime/src/core_unicode.cpp and runtime/include/snakehead/core/unicode.hpp), and
compiler/ocaml/src/term/width_data.ml, the columns of characters in a terminal.

    python tools/unicode_tables.py           # rewrite the files
    python tools/unicode_tables.py --check   # exit 1 when they are not what this writes

Run with CPython 3.14: the tables are CPython's own answers, so the compiled methods give
CPython 3.14's results (Unicode 16.0.0). Every property comes from what CPython's str does
with one character, or with a few around it, never from Unicode data files:

- the full case mappings (special casings included: 'ß'.upper() == 'SS') from upper(),
  lower(), title() and casefold() of the character alone; lower() of a lone 'Σ' is 'σ', and the
  runtime applies the final sigma rule as CPython does;
- isalpha, isdecimal, isdigit, isnumeric, isprintable, and the Uppercase, Lowercase and
  titlecase properties from isupper(), islower() and istitle();
- XID_Start and XID_Continue from isidentifier() of the character and of 'a' + it;
- Case_Ignorable (for the final sigma) from where lower() puts a final sigma around it.

The code points share a few hundred distinct records, found through a three-level table
with the shifts that make it smallest; past the last code point with properties (U+E01EF),
every code point has the record of an unassigned one.
"""
from __future__ import annotations

import argparse
import sys
import unicodedata
from collections.abc import Callable
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "runtime" / "src" / "core_unicode.cpp"
HEADER = ROOT / "runtime" / "include" / "snakehead" / "core" / "unicode.hpp"

ALPHA = 1 << 0
DECIMAL = 1 << 1
DIGIT = 1 << 2
NUMERIC = 1 << 3
LOWER = 1 << 4
UPPER = 1 << 5
TITLE = 1 << 6
CASE_IGNORABLE = 1 << 7
PRINTABLE = 1 << 8
XID_START = 1 << 9
XID_CONTINUE = 1 << 10
# the mapping is in snk_unicode_special (length << 24 | offset) rather than a delta
EXT_UPPER = 1 << 11
EXT_LOWER = 1 << 12
EXT_TITLE = 1 << 13
EXT_FOLD = 1 << 14

FLAG_NAMES = [
    ("alpha", ALPHA), ("decimal", DECIMAL), ("digit", DIGIT), ("numeric", NUMERIC),
    ("lower", LOWER), ("upper", UPPER), ("title", TITLE), ("case_ignorable", CASE_IGNORABLE),
    ("printable", PRINTABLE), ("xid_start", XID_START), ("xid_continue", XID_CONTINUE),
    ("ext_upper", EXT_UPPER), ("ext_lower", EXT_LOWER), ("ext_title", EXT_TITLE), ("ext_fold", EXT_FOLD),
]

SIGMA = "Σ"
FINAL = "ς"


def case_ignorable(x: str, cased: bool) -> bool:
    """Whether lower()'s final sigma rule skips x (Case_Ignorable), from CPython's behaviour.

    A sigma is final when the nearest character before it that is not case-ignorable is cased,
    and the nearest after it that is not case-ignorable is not cased (or there is none).
    """
    if cased:
        # nothing before x: an ignorable x is skipped and the sigma is not final
        return not (x + SIGMA).lower().endswith(FINAL)
    # a cased 'A' before x: an ignorable x is skipped and the sigma is final
    return ("A" + x + SIGMA).lower().endswith(FINAL)


def code_point_data(c: int, special: list[int], special_at: dict[tuple[int, ...], int]) -> tuple[int, ...]:
    ch = chr(c)
    flags = 0
    if ch.isalpha():
        flags |= ALPHA
    if ch.isdecimal():
        flags |= DECIMAL
    if ch.isdigit():
        flags |= DIGIT
    if ch.isnumeric():
        flags |= NUMERIC
    # one character: isupper() is the Uppercase property (no character is also titlecase or
    # Lowercase), istitle() is Uppercase or titlecase
    if ch.isupper():
        flags |= UPPER
    if ch.islower():
        flags |= LOWER
    if ch.istitle() and not ch.isupper():
        flags |= TITLE
    if ch.isprintable():
        flags |= PRINTABLE
    if ch.isidentifier():
        flags |= XID_START
    if ("a" + ch).isidentifier():
        flags |= XID_CONTINUE
    if case_ignorable(ch, (flags & (UPPER | LOWER | TITLE)) != 0):
        flags |= CASE_IGNORABLE
    fields = []
    for mapped, ext in ((ch.upper(), EXT_UPPER), (ch.lower(), EXT_LOWER), (ch.title(), EXT_TITLE),
                        (ch.casefold(), EXT_FOLD)):
        if len(mapped) == 1:
            fields.append(ord(mapped) - c)
        else:
            key = tuple(ord(m) for m in mapped)
            if key not in special_at:
                special_at[key] = len(special)
                special.extend(key)
            fields.append(len(key) << 24 | special_at[key])
            flags |= ext
    return (*fields, flags)


def split(values: list[int], shift: int) -> tuple[list[int], list[int]]:
    """values[i] == blocks[(index[i >> shift] << shift) + (i & mask)], equal blocks shared."""
    size = 1 << shift
    seen: dict[tuple[int, ...], int] = {}
    index: list[int] = []
    blocks: list[int] = []
    for start in range(0, len(values), size):
        block = tuple(values[start:start + size])
        block += (block[-1],) * (size - len(block))
        if block not in seen:
            seen[block] = len(blocks) >> shift
            blocks.extend(block)
        index.append(seen[block])
    return index, blocks


def table_bytes(*arrays: list[int]) -> int:
    return sum(len(a) * element_bytes(max(a)) for a in arrays)


def three_levels(values: list[int]) -> tuple[int, int, list[int], list[int], list[int]]:
    """The shifts and the three arrays that take the fewest bytes."""
    best: tuple[int, int, int, list[int], list[int], list[int]] | None = None
    for low in range(2, 10):
        middle_index, level3 = split(values, low)
        for mid in range(2, 10):
            level1, level2 = split(middle_index, mid)
            total = table_bytes(level1, level2, level3)
            if best is None or total < best[0]:
                best = (total, low, mid, level1, level2, level3)
    assert best is not None
    return best[1], best[2], best[3], best[4], best[5]


def element_bytes(largest: int) -> int:
    return 1 if largest < 1 << 8 else 2 if largest < 1 << 16 else 4


def c_type(largest: int) -> str:
    return {1: "uint8_t", 2: "uint16_t", 4: "uint32_t"}[element_bytes(largest)]


def numbers(values: list[int], width: int = 100) -> str:
    lines: list[str] = []
    line = "   "
    for v in values:
        item = f" {v},"
        if len(line) + len(item) > width:
            lines.append(line)
            line = "   "
        line += item
    lines.append(line)
    return "\n".join(lines)


RUNS_A_STEP = 64


def printable_runs() -> tuple[list[int], list[int]]:
    """isprintable() as the lengths of its runs, not printable first, seven bits a byte (the high
    bit: more follow); and for every RUNS_A_STEP-th run its first code point << 12 | its byte."""
    lengths: list[int] = []
    at, state = 0, False
    for c in range(sys.maxunicode + 1):
        if chr(c).isprintable() != state:
            lengths.append(c - at)
            at, state = c, not state
    assert not state   # (what is left is not printable)
    data: list[int] = []
    steps: list[int] = []
    at = 0
    for i, n in enumerate(lengths):
        if i % RUNS_A_STEP == 0:
            assert at < 1 << 20 and len(data) < 1 << 12
            steps.append(at << 12 | len(data))
        at += n
        while n >= 0x80:
            data.append(n & 0x7F | 0x80)
            n >>= 7
        data.append(n)
    return data, steps


def digit_zeros() -> list[int]:
    """The first of each ten decimal digits, 0 to 9 in a row (a Unicode stability policy)."""
    zeros = [c for c in range(0x80, sys.maxunicode + 1) if chr(c).isdecimal() and unicodedata.decimal(chr(c)) == 0]
    assert sum(chr(c).isdecimal() for c in range(0x80, sys.maxunicode + 1)) == 10 * len(zeros)
    assert all(unicodedata.decimal(chr(z + i)) == i for z in zeros for i in range(10))
    return zeros


def generate() -> tuple[str, str]:
    """The source and the header."""
    special: list[int] = []
    special_at: dict[tuple[int, ...], int] = {}
    records: dict[tuple[int, ...], int] = {}
    per_code_point: list[int] = []
    for c in range(sys.maxunicode + 1):
        data = code_point_data(c, special, special_at)
        if data not in records:
            records[data] = len(records)
        per_code_point.append(records[data])
    unassigned = per_code_point[sys.maxunicode]
    last = max(c for c, r in enumerate(per_code_point) if r != unassigned)
    low, mid, level1, level2, level3 = three_levels(per_code_point[:last + 1])
    rows = sorted(records, key=lambda r: records[r])
    record_lines = "\n".join(f"    {{{u}, {lo}, {t}, {f}, {fl}}}," for u, lo, t, f, fl in rows)
    t1, t2, t3 = c_type(max(level1)), c_type(max(level2)), c_type(max(level3))
    runs, steps = printable_runs()
    zeros = digit_zeros()
    small_size = len(runs) + 4 * len(steps) + 4 * len(zeros)
    index_size = table_bytes(level1, level2, level3)
    size = index_size + len(rows) * 20 + len(special) * 4
    version = f"{sys.version_info.major}.{sys.version_info.minor}"
    source = f"""\
// SPDX-License-Identifier: MIT AND Unicode-3.0
// Generated by tools/unicode_tables.py from CPython {version}'s str methods: Unicode
// {unicodedata.unidata_version}, the version CPython {version} uses. Do not edit; run the script again.
//
// The tables of str's case and class methods (snakehead/core/unicode.hpp): for each code point a
// record of its full case mappings and its properties: {len(rows)} records of 20 bytes, {len(special)} code
// points of special casings, and a three-level index up to U+{last:04X} (shifts {mid} and {low}; {len(level1)},
// {len(level2)} and {len(level3)} entries, {index_size} bytes). {size} bytes in all. The packing of the case
// mappings follows CPython's Objects/unicodectype.c (see runtime/src/core_text.cpp's notice).
//
// Beside them, {small_size} bytes that answer the two questions of repr() and int() alone, for a
// microcontroller's build: a program that calls no other method leaves the rest out.
//
// The tables are derived from the Unicode Character Database through CPython's str methods,
// and so are used under the Unicode License v3 (snakehead/runtime/LICENSE-UNICODE):
/*
{unicode_notice()}*/
#include "snakehead/core/unicode.hpp"

extern "C" {{

const {t1} snk_unicode_level1[{len(level1)}] = {{
{numbers(level1)}
}};

const {t2} snk_unicode_level2[{len(level2)}] = {{
{numbers(level2)}
}};

const {t3} snk_unicode_level3[{len(level3)}] = {{
{numbers(level3)}
}};

const snk_unicode_record snk_unicode_records[{len(rows)}] = {{
{record_lines}
}};

const uint32_t snk_unicode_special[{len(special)}] = {{
{numbers(special)}
}};

const uint8_t snk_unicode_printable_runs[{len(runs)}] = {{
{numbers(runs)}
}};

const uint32_t snk_unicode_printable_steps[{len(steps)}] = {{
{numbers(steps)}
}};

const uint32_t snk_unicode_digit_zeros[{len(zeros)}] = {{
{numbers(zeros)}
}};

bool snk_unicode_is_printable(uint32_t c)
{{
    int step = {len(steps) - 1};
    while (c < snk_unicode_printable_steps[step] >> 12)
        --step;
    uint32_t at = snk_unicode_printable_steps[step] >> 12;
    size_t next = snk_unicode_printable_steps[step] & 0xFFF;
    bool printable = false;
    while (next < {len(runs)}) {{
        uint32_t n = 0;
        uint8_t part = 0x80;
        for (int shift = 0; part >= 0x80; shift += 7) {{
            part = snk_unicode_printable_runs[next];
            n |= (part & 0x7Fu) << shift;
            ++next;
        }}
        at += n;
        if (c < at)
            return printable;
        printable = !printable;
    }}
    return false;
}}

int snk_unicode_decimal_value(uint32_t c)
{{
    for (int i = 0; i < {len(zeros)}; ++i)
        if (c - snk_unicode_digit_zeros[i] < 10)
            return static_cast<int>(c - snk_unicode_digit_zeros[i]);
    return -1;
}}

}}  // extern "C"
"""
    flag_lines = "\n".join(f"    SNK_UNICODE_{name.upper()} = {value}," for name, value in FLAG_NAMES).rstrip(",")
    header = f"""\
// SPDX-License-Identifier: MIT AND Unicode-3.0
// Generated by tools/unicode_tables.py (with runtime/src/core_unicode.cpp). Do not edit; run the
// script again.
//
// The runtime's core: the Unicode properties and full case mappings of one code point, as
// CPython's str methods see them.
#pragma once

#include "base.hpp"

extern "C" {{

enum : uint16_t {{
{flag_lines}
}};

// A mapping is `mapped - c`, or with its SNK_UNICODE_EXT_... flag `length << 24 | offset` into
// snk_unicode_special.
struct snk_unicode_record {{
    int32_t upper;
    int32_t lower;
    int32_t title;
    int32_t fold;
    uint16_t flags;
}};

extern const uint32_t snk_unicode_special[{len(special)}];

// the index of snk_unicode_find
extern const {t1} snk_unicode_level1[{len(level1)}];
extern const {t2} snk_unicode_level2[{len(level2)}];
extern const {t3} snk_unicode_level3[{len(level3)}];
extern const snk_unicode_record snk_unicode_records[{len(rows)}];

// The place of any 32-bit value's record in snk_unicode_records.
inline size_t snk_unicode_find(uint32_t c)
{{
    if (c > 0x{last:X})   // unassigned or private use: no case, no properties
        return {unassigned};
    const uint32_t middle = snk_unicode_level2[(static_cast<uint32_t>(snk_unicode_level1[c >> {low + mid}]) << {mid}) + ((c >> {low}) & {(1 << mid) - 1})];
    return snk_unicode_level3[(middle << {low}) + (c & {(1 << low) - 1})];
}}
inline uint16_t snk_unicode_flags(uint32_t c) {{ return snk_unicode_records[snk_unicode_find(c)].flags; }}

// Whether c is printable, as its record says, and the value of a decimal digit past ASCII (-1: none), from
// small tables of their own.
extern const uint8_t snk_unicode_printable_runs[{len(runs)}];
extern const uint32_t snk_unicode_printable_steps[{len(steps)}];
extern const uint32_t snk_unicode_digit_zeros[{len(zeros)}];
bool snk_unicode_is_printable(uint32_t c);
int snk_unicode_decimal_value(uint32_t c);

}}  // extern "C"
"""
    return source, header


def unicode_notice() -> str:
    """The Unicode License v3 text (runtime/LICENSE-UNICODE), which the tables carry."""
    return (ROOT / "runtime" / "LICENSE-UNICODE").read_text(encoding="utf-8").replace("\r\n", "\n")


def ranges(want: Callable[[str], bool]) -> str:
    """The code points `want` is true of, as OCaml's array of ranges, first and last."""
    found: list[list[int]] = []
    for c in range(sys.maxunicode + 1):
        if want(chr(c)):
            if found and found[-1][1] == c - 1:
                found[-1][1] = c
            else:
                found.append([c, c])
    items = [f"(0x{a:X}, 0x{b:X})" for a, b in found]
    return "\n".join("     " + "; ".join(items[i:i + 6]) + ";" for i in range(0, len(items), 6))


def widths() -> str:
    """compiler/ocaml/src/term/width_data.ml: the columns a character takes in a terminal."""
    return f"""(* SPDX-License-Identifier: MIT AND Unicode-3.0 *)
(* Generated by tools/unicode_tables.py from CPython's unicodedata (Unicode {unicodedata.unidata_version}). Do not
   edit; run the script again.

   [wide]: two columns (East_Asian_Width W and F); [zero]: none (combining marks, format
   characters, the vowels and finals of a Hangul syllable written apart). The others take one. *)

let wide =
  [|
{ranges(lambda x: unicodedata.east_asian_width(x) in "WF" and unicodedata.combining(x) == 0)}
  |]

let zero =
  [|
{ranges(lambda x: unicodedata.category(x) in ("Mn", "Me", "Cf") and x != chr(0xAD) or 0x1160 <= ord(x) <= 0x11FF)}
  |]
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true", help="compare with the checked-in files instead of writing")
    args = ap.parse_args()
    if sys.version_info[:2] != (3, 14):
        print(f"run with CPython 3.14 (the tables are its answers), not {sys.version.split()[0]}", file=sys.stderr)
        return 2
    source, header = generate()
    files = {SOURCE: source, HEADER: header, ROOT / "compiler" / "ocaml" / "src" / "term" / "width_data.ml": widths()}
    stale = False
    for path, text in files.items():
        if args.check:
            old = path.read_text(encoding="utf-8").replace("\r\n", "\n") if path.exists() else None
            if old != text:
                print(f"stale: {path.relative_to(ROOT)}")
                stale = True
        else:
            path.write_text(text, encoding="utf-8", newline="\n")
            print(f"wrote {path.relative_to(ROOT)}")
    return 1 if stale else 0


if __name__ == "__main__":
    sys.exit(main())
