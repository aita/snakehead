# History of SPEC.md 11. Open questions

Section 11 was a numbered list that also held decided points and a record of what later reviews
settled. It now lists only what is open or proposed; the rest is here, quoted as it stood. The
codes are explained in [README.md](README.md).

Decided or done, so no longer questions:

- item 1: **[Decided]** Automatic big integers: yes, with machine integers where a range is proven (3.3).
- item 2: **[Decided]** How the fixed-width types are defined in the Python support package: subclasses of `int` and `float`, storing explicit and checked (3.3). The integer ones wrap instead of checking, and their operators keep the type (3.3).
- item 3: **Done** Symbolising WebAssembly fault reports in the build driver: `snakehead run` and `snakehead symbolize` (4.8); inside a shipped web build, with the web export.
- item 6: **[Decided]** `Any`: allowed where written, narrowed before use, mypy `--strict` as the baseline (3.1, 3.2).
- item 7: **[Decided]** The four rows settled later: CPython 3.14 alone is the reference and N8 is replaced (3.1); row 6 replaces (4.2); row 21 is withdrawn, and the `AttributeError` item 6 is the specification (4.2); row 20's order applies to the reflective faults of 3.6 (4.3). And: `id()` of a value struct joins 8.1; `vars()` lists fields in assignment order (4.2); `dict` and `set` use CPython 3.14's table algorithm (4.2); two new entries in `gc/` (3.3, 5.2 A8); `dict`, `set`, `list` and `str` are Snakehead's and a host may use them (5); the whole of 4.3's table (the rows that are not matched raise an ordinary exception or compute by value; a fatal error is left only in rows 17 and 18, until their step of 3.6).

Item 8 listed the proposals and item 9 the open points, each with its place; the section's two
lists replace them. Their text as it stood:

- item 8: **[Proposed]** What is left to this text and is still a proposal, each marked where it stands: the size above which a request raises `MemoryError` and the low-memory warning (4.3); the host API that interrupts a script and a script that swallows the interrupt (4.6); where collector-time closes run and what they may call, what "ends normally" covers, and the closes at a host's shutdown (5.2 A8); what "proves" means for `typing.cast` and which types `snakehead.narrow` takes (3.4); the number, order and operands of `__eq__` / `__hash__` / `__lt__` calls in sequences and sorts (4.2; among keys of equal hash it is decided); `break` / `continue` inside a `finally` (4.2); which host virtuals propagate (5.2 B5); section 8's sentence on allowed differences. Also proposed here: `sys.exception()` and the supported part of `traceback` (4.2); the exit status and the report of a fatal error (4.4, 4.8); a big integer as an ordinary object of the one heap (3.3; freeing it at once is decided); the generated C++ line in a report (7.5); the messages of the exceptions 4.3's table adds, and the places beyond the decided rows where a nan is compared by value (4.3, rows 8a and 21); a narrowed read under `@noraise` (4.5); the rules of finding 16 of the first review (3.1, 3.3, 4.2, 4.4, 4.5, 4.8, 5.1). What has since been decided is in item 7: the table of 4.3, the order of `__eq__` calls among equal hashes, the two entries of `gc/`; how one exception object reaches several waiters (9.4 C6, (a): one object raised at each waiter in the scheduler's order).
- item 9: **[Open]** Threads and jobs (5.3): collecting the shared heap (T5), the collectors' common API (C2) and the code they share (C3), the part of `threading` the subset takes, assignment to a module global in a job (J4), and catching some races (4.4). `@inline` and `@pure` (4.5); what `SystemExit` asks of a host (9.4 C2); the messages of the exceptions 4.3's table adds (proposed there); `RecursionError` under `@noraise` (4.5); an `Any` nobody wrote, for `int ** int` and `args` (3.1, 4.2, against 3.2); how a container a host holds calls a user `__eq__` / `__hash__` (5).

Items 4 and 5 stay in the section, under "Open".
