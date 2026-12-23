# History of SPEC.md 7. The compiler

What the sentences of this section used to carry, quoted as it stood: what a rule replaced, the
review row or the option a decision came from, the task that built a thing. `SPEC.md` has the
rules as they stand; the codes are explained in [README.md](README.md).

- **7.2**, Interface summaries: "Since B4 " (before "the summaries are not part of the build cache key"); B4 is the build-speed task of COMPILER.md that made the change.
- **7.2**, Effects: ", replacing `@realtime`" (in "(4.5, replacing `@realtime`)"); the claims `@noalloc` and `@noraise` replaced the earlier `@realtime`.
- **7.3**, one C++20 module per Python module: " by B4" (in "implemented by B4"); build-speed task.
- **7.3**, an import cycle: ": PR 4b took D4 of the plan's recommendation" (in "(provisional: PR 4b took D4 of the plan's recommendation)"); why the decision is provisional; "(provisional)" kept.
- **7.3**, the header form: "; B4b" (in "(out of line, as in the module form's implementation unit; B4b)"); build-speed task.
- **7.3**, the header form: ", as before B4b" (in "keeps the member functions inside their classes, in the header, as before B4b: there no link ..."); build-speed task, version narrative.
- **7.4**, generators: " (C3)" (in "Built (C3): the three errors of `send()` ..."); task code of the exceptions plan.
- **7.4**, generators: " (follow-up)" (in "Built (follow-up): a yield's value is an `S` ...").
- **7.4**, generators: " (G1)" (in "Built (G1): a dropped generator is closed after the collection ..."); task code of the dropped-generators work.
- **7.4**, `close()`: "(replaces "a `finally` a fault runs goes on past its yields")"; the earlier rule, from before faults became exceptions.
- **7.5**, source map: "(E3) " (before "Frame records follow them"); task code of the traceback work.
- **7.5**, the generated C++ line: "E3: " (in "(E3: gone from the report; the option is not built.)"); task code; the statement is kept, capitalised.
- **7.6**, build profiles: " by B1" (in "(implemented by B1)"); build-speed task.
- **7.6**, build profiles: "since B4 put member functions outside their classes" (now "since member functions were put outside their classes"); build-speed task.
- **7.6**, build profiles: "its key changed by B4: " (in "(its key changed by B4: an object is compiled again when ...)"); build-speed task, version narrative.
- **7.6**, build profiles: " by B4b" (in "implemented by B4b"); build-speed task.
- **7.6**, parallel build: " by B3" (in "(implemented by B3)"); build-speed task.
- **7.2**, Interface summaries: "may raise, may fault, realtime;: " inside the list of effects; the earlier effects, and a reference that was gone.
- **7.3**: "One C++20 module per Python module, by default (module form, --modules)" and "The header form, an option: `snakehead build --no-modules` (also `cpp` and `run`), or `build(modules=False)` in snakehead.build, makes each Python module an ordinary header and source instead."; the default before the header form became it. The bullet "The header form is the default" moved here from 7.4.
