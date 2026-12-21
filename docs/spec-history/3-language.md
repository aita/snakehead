# History of SPEC.md 3. The language

What the sentences of this section used to carry, quoted as it stood: what a rule replaced, the
review row or the option a decision came from, the task that built a thing. `SPEC.md` has the
rules as they stand; the codes are explained in [README.md](README.md).

- **3.1**, the rule: "(replaces "or stops with a documented fault")"; replaced wording.
- **3.1**, exception results: "(rows 1, 7, 13 and 19)"; review rows.
- **3.1**, the reference: "(row 19)"; review row.
- **3.1**, the reference: "This replaces N8 (every CPython version in use is the oracle):"; the following clause kept as its own sentence ("A construct whose answer ...").
- **3.1**, `int ** int`: "(replaces "a negative exponent known only when the program runs is a fault")"; replaced wording.
- **3.2**, `Any`: "(replaces "No `Any` in v1")"; replaced wording.
- **3.3**, `int` in Snakehead 0.1: "(Replaces the same day's "an operation whose result does not fit raises `OverflowError`", merged.)"; replaced wording.
- **3.3**, arbitrary precision: "(row 3, replaces "64 bits, an overflow is a fault" and settles the question left open here)"; review row and replaced wording.
- **3.3**, fixed-width integers: "(proposed by me)"; who proposed the decided point.
- **3.3**, superseded by "The fixed-width integers wrap", the whole bullet: "(kept for the record) **[Decided]** Fixed-width types (`i8`…`i64`, `u8`…`u64`, `f32`, `f64`) are **storage types**: fields, arrays and host data have the width, arithmetic gives a plain `int` or `float`, and storing checks the range (integers) or rounds (`f32`). Wrap-around only through explicit functions (`wrap_u32(x)`) defined identically in the Python support package. **[Decided]** On the Python side `i32` ... `u64` derive from `int` and `f32`, `f64` from `float`: arithmetic gives a plain `int` or `float`, so mypy accepts ordinary arithmetic, and storing back is explicit, `i32(a + b)`, which checks the range and raises `OverflowError`, compiled as under CPython. Storing into a fixed-width field checks the width also where the value's range was proven up to 128 bits, and reading a `u64` above `2**63 - 1` gives that integer."
- **3.4**, `__str__`/`__repr__`/`__format__`: "(option (a))"; which option was chosen.
- **3.4**, `typing.cast`: "(row 17)"; review row.
- **3.4**, `snakehead.narrow`: "(row 18)"; review row.
- **3.4**, Modules, import cycles: "This replaces the refusal in 7.3."
- **3.4**, Modules, implemented so far: "(PR 4a)"; task code.
- **3.4**, Modules, implemented so far: "4b, " out of "(4b, 7.3)"; task code, "(7.3)" kept.
- **3.4**, Modules, implemented so far: " (4c)" after "raises CPython's error at run time"; task code.
- **3.4** Modules, **D6**: "(the latter decided on the 4c review)"; where the function case was decided.
- **3.4** Modules, **D9**: " (4c)" after "still initialising"; task code.
- **3.5**, opening: "and its revision 2, " out of "(and its revision 2, recommendations R1–R2)"; version narrative, "(recommendations R1–R2)" kept.
- **3.6**, opening: "revision 2 and " out of "(revision 2 and the decisions N1–N10)"; version narrative, "(the decisions N1–N10)" kept.
- **3.6**, opening: "(the same day)" before "at run time an ordinary catchable exception"; when the outcome was added.
- **3.6**, opening: "P2, P3, P4, P6 and N6 below are reworded for that (they said "a fault"); what they decided otherwise stands."; edit history of the rules below.
- **3.6** **P5**: ", which replaced realtime" out of "(the claims of 4.5, which replaced realtime)".
- **3.6** **N8**, superseded rule: "(row 19: CPython 3.14 alone is the reference, 3.1.) Every CPython version in use is the oracle (3.12 and 3.14 today). A construct whose answer differs between them is rejected or faults."; the row keeps its label, marker and "(CPython 3.14 alone is the reference, 3.1.)"; the current rule is 3.1's.
- **3.1**, `int ** int`, the open point: "(review: for now an int with a run-time `ValueError`, 8.1 item 18, until the range rules can prove the sign.)" at its end; review note, now the sentence added to the decided point above it.
- **3.4**, Out row: "`global` in functions (3.4 below)"; and Modules, `global`: "It is taken out of the Out row of 3.4."; the row no longer lists it.
- **3.6**, opening: "The design, its examples and its size estimates are; "; a sentence whose reference was gone.
- **3.2**, Style: "(the corpus oracle is 3.12)"; stale, the reference is CPython 3.14 alone (3.1).
- **3.2**, Unions: "The first slice has `T | None`; written unions with narrowing by `isinstance` come later (as `std::variant` or a checked class test). Generics come later, as templates."; both are built.
- **3.2**, dynamic code: "**[Proposed]**" became "**[Decided; Snakehead 0.2]**", and "Dynamic code runs on the register VM only; the C++ build refuses it. Built so in the VM" became the VM and the C++ path; the C++ path runs it through the shared runtime.
- **3.3**, `int` in Snakehead 0.1 and arbitrary precision: "comes **after Snakehead 0.1**" and "**[Decided; after Snakehead 0.1]**" became Snakehead 0.2, which takes it (10).
- **12**, Not in scope now: "a bytecode VM (planned later, for dynamically typed code); dynamic typing beyond explicit, narrowed `Any` (3.2);" removed; both are in Snakehead 0.2 (3.2, 10).
- **3.6**, opening: "Properties, methods, construction and build options are still rejected until their step." had nothing before it on step 2; a sentence on the part of step 2 that is built (`get_list`, `get_dict`) now precedes it.
- **3.6**, opening: "as the object's own container. Properties, methods, construction and build options are still rejected until their step."; the step 2 sentence now also names a script class's read-only `@property`, and the last sentence became "Setter-less properties, methods, construction and build options are otherwise still rejected until their step."
- **3.6**, 4.3's "Built" paragraph: "rows 17 and 18 are the fatal error for the raw `getattr`, `hasattr`, `setattr` and `vars()` only"; row 17 now runs a read-only property's getter where reflection boxes its result, and "otherwise" was added before "the fatal error".
- **3.6**, opening: "an `AttributeError` from it being `hasattr`'s `False` and `getattr`'s default. Setter-less properties, methods, construction and build options are otherwise still rejected until their step."; the step 2 sentence now also names type values, `FieldInfo.cls` and `typing.get_type_hints`, and "**Step 2 is in part:**" became "**Step 2 is implemented** (with `id()`, N9):".
- **3.6**, opening: "Setter-less properties, methods, construction and build options are otherwise still rejected until their step."; a sentence on steps 3 and 4 (`reflect.method`, `reflect.as_method`, `reflect.MethodN`, `reflect.find_type`) now precedes it, and it became "Setter-less properties and build options are otherwise still rejected until their step."
