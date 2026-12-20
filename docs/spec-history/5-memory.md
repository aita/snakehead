# History of SPEC.md 5. Memory

What the sentences of this section used to carry, quoted as it stood: what a rule replaced, the
review row or the option a decision came from, the task that built a thing. `SPEC.md` has the
rules as they stand; the codes are explained in [README.md](README.md).

- **5**, the extension-pointer bullet: "(the correction)"; a review correction marker.
- **5.2**, the opening paragraph: ", from proposal v2" (was "for calling host C++, from proposal v2."); version narrative.
- **5.2 I4**: "(section 5.3, it read "the script runtime runs on one thread".)"; the earlier wording of I4.
- **5.2 A8**: "(row 10, replaces "collected without running its `finally`")"; review row and the replaced rule.
- **5.2 B3**: "(then widened by D2 the same day.)"; history of the superseded rule.
- **5.2 B5**: "(replaces "may not raise a user exception")"; the replaced rule.
- **5.2**, heading "Dicts and sets at the boundary": "items 13 and 14 of the decisions, " (was "(items 13 and 14 of the decisions, implemented against the mock host `tests/hosts/tables`)"); which decisions the rules came from.
- **5.2**, heading "Host classes' methods": "(same decision)"; which decision the rules came from.
- **5.3 J2**, the sub-bullet "A job's heap is freed directly": "((a))"; the option chosen when it was decided.
- **5.1**, opening: "Design and measurements:; implemented." became "Implemented."; its references were gone.
- **5.3**, C2 and C3: "where already does" and "as proposes for the bare-metal one" reworded; their references were gone.
- **5.2** A8, What a close may call: "The host decides where in its loop the closes run (it calls `snakehead::run_pending_closes()` where a task step may run, not from the idle-point hook itself), so that no host function needs a rule of its own for them."; a second proposal for where the closes run, with an entry the runtime does not have (`close_dropped_generators()` is the one built).
- **5.3**, The limits of a stand-alone program: "two kinds of job still run out ... (2) was more than about 16k queued jobs whose arguments allocate a heap ... now runs the oldest one itself ... no longer reaches the limit"; the second kind was removed by the submit rule, and the text now says one kind.
- **5.2 B3**: "**[Superseded]**: ... so the boundary below goes. Until a host uses the collector directly the rule stands as implemented." became "**[Decided]** The rule below holds until a host uses the collector directly, and goes then: ..."; the rule is in force, so its marker says so.
- **5.3 C1**: "Today there is one collector, `snakehead::gc` (5), with one `Heap` per job; split is designed and not built." replaced: the mini collector for microcontrollers is built.
- **5.2 B19**: "Static methods are left out (they are functions), as are methods that are not `noexcept` (B6) and a method taken as a value."; a host function or method as a value was refused ("not supported yet") until it became a lambda calling it.
