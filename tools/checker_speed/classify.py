#!/usr/bin/env python3
"""classify.py CALLGRIND_INSTR_FILE DISASSEMBLY: executed instructions by kind, found by the text of each instruction."""
import re, sys, collections
cg, dis = sys.argv[1], sys.argv[2]
cost = collections.Counter()
addr = 0; skip = False
with open(cg) as f:
    for line in f:
        c = line[0]
        if c == 'c' and line.startswith("calls="):
            skip = True; continue
        if c in "0+-*" or c.isdigit():
            p = line.split()
            a = p[0]
            if a.startswith("0x"): addr = int(a, 16)
            elif a[0] == '+': addr += int(a[1:])
            elif a[0] == '-': addr -= int(a[1:])
            if skip: skip = False; continue
            cost[addr] += int(p[-1])
total = sum(cost.values())
kinds = collections.Counter(); fnk = collections.defaultdict(collections.Counter)
rx = re.compile(r"^\s*([0-9a-f]+):\t(.*)$")
fn = "?"
prev = ("", 0, "")   # text, cost, kind of the instruction before
sym = re.compile(r"^[0-9a-f]+ <(.*)>:$")
def kind_of(t, prevt):
    if "interrupt_state" in t: return "poll"
    if re.match(r"(test|cmp)", prevt) is None: pass
    if re.match(r"decl\s+0x20\(%r", t) or re.match(r"incl\s+0x20\(%r", t) or re.match(r"(addl|subl)\s+\$0x[0-9a-f]+,0x20\(%r", t): return "depth"
    if re.match(r"cmp\s+%rsp,0x28\(%r", t): return "stack"
    if re.match(r"cmpq\s+\$0x0,0x8\(%r(bx|bp|12|13|14|15|ax|cx|dx|si|di)\)", t): return "raised?"
    if re.match(r"cmpq\s+\$0x0,%fs:", t): return "raised?"
    if re.match(r"cmpb\s+\$0x0,(0x0)?\(%r", t) or re.match(r"cmpb\s+\$0x0,%fs:", t): return "gcstep?"
    if "%fs:" in t: return "tls"
    if re.match(r"mov\s+%r\w+,0x70\(%r", t) or re.match(r"mov\s+0x70\(%r\w+\),%r", t): return "frame-link"
    if re.match(r"(push|pop)\s", t): return "pushpop"
    if re.match(r"call\s+\*", t): return "call-indirect"
    if re.match(r"call\s", t): return "call"
    if re.match(r"ret", t): return "ret"
    if re.match(r"mov\s+%\w+,(0x[0-9a-f]+)?\(%rsp", t): return "store-stack"
    if re.match(r"mov\s+(0x[0-9a-f]+)?\(%rsp[^,]*\),", t): return "load-stack"
    if re.match(r"j[a-z]+\s", t): return "jcc/jmp"
    return "other"
with open(dis) as f:
    for line in f:
        m = rx.match(line)
        if not m:
            s = sym.match(line.strip())
            if s: fn = s.group(1)
            continue
        a = int(m.group(1), 16)
        c = cost.get(a)
        t = m.group(2)
        if c:
            k = kind_of(t, prev[0])
            # the branch after a test of a known kind belongs to it
            if k == "jcc/jmp" and prev[2] in ("poll", "depth", "stack", "raised?", "gcstep?") and prev[1] == c: k = prev[2]
            if k == "other" and prev[2] == "poll" and re.match(r"test", t): k = "poll"
            kinds[k] += c
            top = "gc" if fn.startswith("snakehead::gc::") else "rt" if fn.startswith("snakehead::") or fn.startswith("void* snakehead::detail::new_cell") or "snakehead::detail::make_in_place" in fn else "libc?" if not ("snk::" in fn) else "prog"
            fnk[top][k] += c
            prev = (t, c, k)
        else:
            prev = (t, 0, "")
seen = sum(kinds.values())
print(f"total {total/1e6:.0f}M, in the program's text {seen/1e6:.0f}M")
for top in ("prog", "rt", "gc", "libc?"):
    s = sum(fnk[top].values())
    print(f"== {top}: {s/1e6:.0f}M ({100*s/total:.1f}%)")
    for k, c in fnk[top].most_common(18):
        print(f"   {k:14s} {c/1e6:8.0f}M {100*c/total:5.1f}%")
