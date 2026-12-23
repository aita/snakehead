# History of SPEC.md 4. Errors

What the sentences of this section used to carry, quoted as it stood: what a rule replaced, the
review row or the option a decision came from, the task that built a thing. `SPEC.md` has the
rules as they stand; the codes are explained in [README.md](README.md).

- **4** (intro): "(revision 2, replaces the fault model of this section) "; after the first status marker.
- **4** (intro): "Four rows (6, 19, 20, 21) were settled later and are written here as decided; the points left to this text are" became "The points left to this text are"; review rows.
- **4.1**, third bullet: "(row 20) "; review row.
- **4.1**, third bullet: "An earlier version therefore allowed none; it was then decided that strict consistency with CPython is not what is asked for in these cases and that they do not stop the program:" became "Strict consistency with CPython is not what is asked for in these cases, and they do not stop the program:".
- **4.2**, Classes, sub-bullet: "**Row 6 replaces an earlier decision**, which allowed `raise` of eight built-in exceptions as a fault that cannot be caught, with one `str` argument or none, and rejected the creation of one outside a `raise` and the other built-in classes. None of those limits stays: "; the superseded rule. The current rule (`raise ValueError(...)` catchable; `e = ValueError("bad")` and `raise LookupError(...)` accepted) stays in the sub-bullet.
- **4.2**, Objects: "(a): " before "the type of `args`" (now "The type of `args`"); the option chosen.
- **4.2**, Objects: " (option (b) was `tuple[object, ...]`)"; the option not chosen.
- **4.2**, Still rejected: "Built so (C6)." became "Built so."; task code (COMPILER.md "What is built (C6: small language items)").
- **4.2**, `SystemExit`: "Built (C6) for a stand-alone program" became "Built for a stand-alone program"; task code.
- **4.2**, `SystemExit`: "(review) " before "`SystemExit.code` is typed"; review provenance.
- **4.2**, A user method the runtime calls may raise: " (replaces "may not raise user exceptions in v1")"; the replaced rule.
- **4.2**, same bullet, dict/set sub-bullet: "(option (b)) " after "**[Decided]**"; the option chosen.
- **4.2**, "May raise" is not part of a method's contract: " (replaces the rule that an override may not add it)"; the replaced rule.
- **4.2**, Construction: " (row 1: an exception like any other, where it was a fault)"; review row and earlier model.
- **4.2**, `super().__init__(...)`: ", where it used to fault" after "from their set bits"; earlier model.
- **4.2**, `super().__init__(...)`: "(point 2) " before "`vars()` lists them"; decision point number.
- **4.2**, `super().__init__(...)`: " (the follow-up to implements it)"; work note.
- **4.3**, Recursion: "Built (C1 part 4):" became "Built:"; task code.
- **4.3**, Memory, the size: "Built (M1):" became "Built:"; task code.
- **4.3**, Memory, the low-memory warning: "Built (M1):" became "Built:"; task code.
- **4.3**, Errors CPython does not have: " (row 20)" after the bold title; review row.
- **4.3**, Errors CPython does not have, outcome (c): "(changing row 20's "they cannot be catchable" for these rows) "; the superseded wording of review row 20.
- **4.3**, Errors CPython does not have: ": rows 1 to 4 first, the others later" after "Every row is **[Decided]**"; order of decision.
- **4.3**, table row 8a: "(review, checked against CPython 3.14) " before "A dataclass's generated `__eq__`"; review provenance.
- **4.3**, table row 10: " (no longer a fatal error)" after "raises `TypeError`"; earlier model.
- **4.3**, table row 11: " (no longer a fatal error)" after "raises `TypeError`"; earlier model.
- **4.3**, table row 14: "review, " inside "(review, they raise `AttributeError` only where CPython does)"; review provenance.
- **4.3**, messages table, row "14, 15 (`getattr`, `hasattr`)": "review: " inside "(review: `hasattr` and a three-argument `getattr` never raise ...)"; review provenance.
- **4.3**, after the messages table: "Built (V1) for rows" became "Built for rows"; task code.
- **4.3**, after the messages table: "Built (V2):" became "Built:"; task code.
- **4.3**, reflective faults: ", which had not taken into account" after "(P2, P3, P4)"; review narrative.
- **4.4**, third bullet: "(it replaces the proposed 120 plus the kind) "; the replaced proposal (exit status 120 plus the kind).
- **4.5**, intro: "(rows 12 and 12a, replaces `@realtime` and the rule that "may raise" is part of a method's contract) "; review rows and replaced rules.
- **4.5**, intro, [Proposed] override rule: "; `@realtime` had the same rule" in the parenthesis; history of the old claim.
- **4.5**, [Open] `RecursionError` under `@noraise`: "Since row 5a every call" became "Every call"; review row.
- **4.5**, [Open] `RecursionError` under `@noraise`: "Built (C5):" became "Built:"; task code.
- **4.5**, `snakehead check --effects`: "Built (C5):" became "Built:"; task code.
- **4.5**, `snakehead check --effects`: " (C9)" after "the integers' integration"; task code of the work that will build it.
- **4.6**, intro: "(row 14) "; review row.
- **4.6**, Built bullet: "Built (C8):" became "Built:"; task code.
- **4.7**, first bullet: "(row 2) "; review row.
- **4.8**, first bullet: "(row 13) "; review row.
- **4.8**, first bullet: "built, E3" became "built"; task code.
- **4.8**, fatal error's report: "(Built E3:" became "(Built:"; task code.
- **4.8**, Line numbers: "(Today, since E3:" became "(Today:"; task code.
- **4** (intro): "The compiler and runtime implemented the earlier model, in which lookup, arithmetic and conversion errors were *faults* that compiled code could not catch, until C1 (part 1), which makes them catchable exceptions of CPython's classes; the rest of this section is being built task by task. COMPILER.md describes what is built;" became "Not all of this section is built yet: COMPILER.md describes what is;"; the earlier model and the task that replaced it.
- **4.2**, `super().__init__(...)`: "the decision on the open points match CPython too:" became "The other points match CPython too:"; its reference was gone.
- **4.2**, `super().__init__(...)`, the whole sub-bullet: "**[Decided]** **Row 21 is withdrawn.** It made it a compile error for a derived `__init__` to have a statement that can raise between `super().__init__()` and the assignment of its last field, where the base's `__init__` lets `self` escape, because a caller that caught the exception could read the unassigned field as 0. That read is checked by the field's set bit and is specified to raise `AttributeError`, as CPython does (the output and exit status equal CPython's). The two bullets above are the specification, and no compile error is added."; a withdrawn review row, whose rule the bullets before it state.
- **4.3 row 2**: "matched (3.3), after Snakehead 0.1" became "in Snakehead 0.2".
