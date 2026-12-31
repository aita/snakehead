import re, subprocess, sys, collections
out = subprocess.run(["callgrind_annotate", "--threshold=100", sys.argv[1]], capture_output=True, text=True).stdout
g = collections.Counter(); total = 0
for line in out.splitlines():
    m = re.match(r"\s*([\d,]+) \([\s\d.]+%\)\s+(\S+?):(.*)$", line)
    if not m or "PROGRAM TOTALS" in line: continue
    c = int(m.group(1).replace(",", "")); fl = m.group(2); fn = m.group(3); total += c
    if re.search(r"runtime/(major_gc|minor_gc|shared_heap|memory|alloc|gc_ctrl|finalise|weak|domain|fiber|signals|array|globroots|roots|addrmap|platform|misc)\.c", fl) or "caml_call_gc" in fn or "caml_alloc" in fn: k = "gc and allocation (runtime)"
    elif "compare.c" in fl or "caml_compare" in fn or "caml_equal" in fn or "caml_string_compare" in fn or "caml_string_equal" in fn or "caml_string_notequal" in fn: k = "compare (polymorphic and strings)"
    elif "hash.c" in fl or "caml_hash" in fn: k = "hash"
    elif "stdlib/list.ml" in fl: k = "List"
    elif "stdlib/hashtbl.ml" in fl: k = "Hashtbl"
    elif re.search(r"stdlib/(map|set)\.ml", fl): k = "Map, Set"
    elif re.search(r"stdlib/(bytes|string|buffer|printf|camlinternalFormat|format|char)\.ml", fl) or "runtime/str.c" in fl or re.search(r"mem(cpy|cmp|move|set)|printf", fn): k = "strings and formats"
    elif "stdlib/" in fl: k = "other stdlib"
    elif re.search(r"(syntax|semantic|hir)/", fl) or "camlSyntax" in fn or "camlSemantic" in fn or "camlHir" in fn: k = "the checker"
    elif "caml_apply" in fn or "caml_curry" in fn or "caml_c_call" in fn or "caml_tuplify" in fn: k = "caml_apply, caml_curry, caml_c_call"
    else: k = "rest"
    g[k] += c
print(f"total {total/1e6:.0f}M")
for k, c in g.most_common(): print(f"{c/1e6:8.0f}M {100*c/total:5.1f}%  {k}")
