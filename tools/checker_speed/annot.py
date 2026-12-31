#!/usr/bin/env python3
"""annot.py CALLGRIND_INSTR_FILE DISASSEMBLY SUBSTRING [MINPCT]: a function's instructions with how often each ran."""
import re, sys, collections
cg, dis, want = sys.argv[1], sys.argv[2], sys.argv[3]
cost = collections.Counter(); addr = 0; skip = False
for line in open(cg):
    c = line[0]
    if c == 'c' and line.startswith("calls="): skip = True; continue
    if c in "0+-*" or c.isdigit():
        p = line.split(); a = p[0]
        if a.startswith("0x"): addr = int(a, 16)
        elif a[0] == '+': addr += int(a[1:])
        elif a[0] == '-': addr -= int(a[1:])
        if skip: skip = False; continue
        cost[addr] += int(p[-1])
on = False; lines = []
for line in open(dis):
    if line.endswith(">:\n"):
        if on: break
        on = want in line
        if on: print(line.strip()[:160])
        continue
    if on:
        m = re.match(r"^\s*([0-9a-f]+):\t(.*)$", line)
        if m: lines.append((cost.get(int(m.group(1), 16), 0), m.group(2)))
tot = sum(c for c, _ in lines); print("own instructions:", tot)
mx = max(c for c, _ in lines)
for c, t in lines:
    if c * 50 >= mx: print(f"{c:12d}  {re.sub(r'<.*>', '', t)[:110]}")
