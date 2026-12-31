#!/usr/bin/env python3
"""byfn.py CALLGRIND_FILE: the instructions of each group of functions (their own, not their callees')."""
import re, subprocess, sys, collections
out = subprocess.run(["callgrind_annotate", "--threshold=100", sys.argv[1]], capture_output=True, text=True).stdout
g = collections.Counter(); ex = collections.defaultdict(list); total = 0
for line in out.splitlines():
    m = re.match(r"\s*([\d,]+) \([\s\d.]+%\)\s+\S+?:(.*)$", line)
    if not m or "PROGRAM TOTALS" in line: continue
    c = int(m.group(1).replace(",", "")); fn = m.group(2); total += c
    if re.search(r"snakehead::gc::|sweep|drain_slice|mark_entries|Tracer|trace_range_object|trace_fields|::trace\(", fn): k = "gc: mark, sweep, slow allocation"
    elif re.search(r"new_cell|make_in_place|new_buffer|new_blank_bytes|allocate|new_block|make_block|grow", fn): k = "allocation, the fast paths"
    elif re.search(r"ocaml_rt::(_hash|hash_|int_key|_int_mul_wide|hash_final|int_wrap)|snk_u_hash_|::hash__|::same__", fn): k = "OCaml's hash, written in Python"
    elif re.search(r"ocaml_rt::(_hashtbl|hashtbl_|Hashtbl|_ht|ht_|_map_|map_|_set_|set_)", fn): k = "tables, maps and sets of ocaml_rt"
    elif re.search(r"ocaml_rt::(_sorted|list_sort|list_stable)", fn): k = "sort of ocaml_rt"
    elif re.search(r"ocaml_rt::(list_|append|array_|option_|of_array)", fn): k = "list functions of ocaml_rt"
    elif re.search(r"ocaml_rt::(string_|compare_|printf|_fmt|format|buffer_|bytes_|_of_string)", fn) or re.search(r"concat_bytes|bytes|memcpy|memmove|memcmp|memset|str", fn) and "snk::" not in fn: k = "bytes and text"
    elif re.search(r"ocaml_rt::", fn): k = "other ocaml_rt"
    elif re.search(r"FnImpl<", fn): k = "closure call thunks"
    elif re.search(r"_closure_\d+::operator|\$_\d+::operator", fn): k = "the checker: local functions (closures)"
    elif re.search(r"snk::(semantic|hir|syntax|check_q)", fn): k = "the checker: functions"
    elif re.search(r"snk::", fn): k = "standard modules (io, os, re)"
    elif re.search(r"snakehead::", fn): k = "other runtime"
    else: k = "libc and the rest"
    g[k] += c; ex[k].append((c, fn))
print(f"total {total/1e6:.0f}M")
for k, c in g.most_common():
    print(f"{c/1e6:8.0f}M {100*c/total:5.1f}%  {k}")
    if len(sys.argv) > 2:
        for c2, fn in sorted(ex[k], reverse=True)[:int(sys.argv[2])]: print(f"        {c2/1e6:7.1f}M  {fn[:150]}")
