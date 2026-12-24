# Exceptions (planned)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**What is built (E1, step 1 of question 1).** The runtime part: `exceptions.hpp` has
`Function`, `Traceback`, `BaseException` with question 2's fields and CPython 3.14's built-in
classes (no groups); `fault()` and its family make the object of their kind's class
(`args = (message,)`, a `KeyError`'s `(key,)`) and still jump; cleanup records go on outward as
before, a host entry returns the object (`Outcome`, `enter`, `enter_each`; `guarded_call` and
`guarded_loop` stay, on top of them); the guards match by class (`except<A, B>`), set and put
back `handling`, and pass `__exit__` `(type, value, traceback)` where its `exit_` takes three;
`raise()` sets `__context__`; the returning raise family, `tb_here`, `enter()` / `activation`
and `snakehead/check.hpp`'s macros exist for C1; `fatal()` replaces the runtime's `abort` and
`exit` calls (status 1 for every kind, as an uncaught exception: the decision of
under a host the entry returns "stopped"; `restart()`). The
compiler is unchanged, so nothing a program does differs but the exit status of a fatal error.
Where E1 differs from the text below: a class's own attributes (`StopIteration.value`,
`SystemExit.code`, `OSError`'s) wait for C2, since `Any` is defined after the classes; `args`
and `notes` are kept as their heap objects (`args_`, `notes_`); a `MemoryError` fault has no
object (making one would allocate; M1 makes exhaustion fatal); the exception's own fields are
traced by `trace_object` for every subclass, since a class the compiler writes does not call its
built-in base's `trace_fields`; a fatal error on a pool worker ends the process (what a waiter
gets is not decided), and one in a job run on the caller's thread stops the caller's host
entry; script code run inside the caller's state (a job on the caller's thread, a host entry
entered from a cleanup while a fault unwinds) has the caller's fault, its object, the handled
exception and, for a job, the depth kept aside and put back (`save_outer`); `Job::result()`
raises the job's fault with its own object (a `KeyError` keeps its key); `host.h` gains `snakehead_stopped()` and `snakehead_restart()`, and
`snakehead_host_raise` is left for H1.

**What is built (C1, part 1: errors of operations are catchable; step 2 of question 1).**
`try_` holds a recovery record of its own (`detail::catching_faults`) and `try_finally` and
`with_entered` hold theirs as before: a fault that lands on one makes its object the pending
exception there (`detail::fault_to_pending`), so the except clauses, the finally and `__exit__`
see it as any other. The object keeps the fault's kind and message (`fault_kind_`,
`fault_text_`): an uncaught one is reported as the fault (its kind, message and place), and a
fault while it is handled has it as the report's context ("During handling"). The compiler knows CPython 3.14's whole built-in hierarchy (no groups): an except
names any class, a tuple of classes or nothing (bare: `BaseException`); `except ()` and a
clause that names no class are rejected at compile time; a built-in class is raised and
constructed with any positional arguments, boxed as `Any` (`snakehead::exception_with`;
keyword arguments are rejected at compile time, as CPython raises `TypeError`). The fault
model's rules are gone (no broad-except rule, no override contract: a call already tests what
an override raises). `effects.ml`'s raise sets hold the faults by class: the operation's own
(`ZeroDivisionError`, a float power's `OverflowError`, `IndexError`, `KeyError`, `AssertionError`,
`ValueError` of an enum, `RecursionError` for every call of the program's code since part 4), the methods the
runtime calls on objects (text dunders, `__eq__`/`__hash__`), function values given to
built-ins, and `Exception` for host functions and methods (what the host reports);
`--effects` and `.snki` say "may raise" with the classes and no longer "may fault".
**Part 2:** each built-in's classes, CPython's (`Effects.builtin_raises`, and `runtime_raises` by
the runtime function's C++ name; a conversion to int past 64 bits is none of them); the methods a dataclass
generates (`__eq__`, `__repr__`, `__hash__`, which have no HIR body) are nodes of the recursion
test, whose callees are what they run on the fields, and count their depth on a cycle (item
1: a dataclass nested through its fields raises RecursionError instead of overflowing the stack);
`x in s` hashes `x` on an empty set or dict as CPython does (item 5). The tables are a
claim the compiler trusts: after a `try`, a `with` or a generator loop, the test of the pending
exception is emitted only when Effects finds one may escape. So a class missing from a table
would leave a fault's exception pending where nothing tests it; the safety net is
`snakehead::onward_if_raised()`, emitted in place of that test, which sends such an exception on
outward as the fault it was (`raise_onward`: one cold branch). A missing class then changes only
the `--effects` report and what `@noraise` accepts. In a generator's body the net is
`onward_unless_closing()`, which leaves pending the `GeneratorExit` that `close()` delivers at a
yield (Effects does not count it); the net also follows a loop over a generator. Snakehead's own errors, not CPython's: a nan
hashed (`hash()`, a dict key, a set or frozenset element, alone or in a tuple) raises ValueError
(CPython tells a nan by its object, which compiled code cannot); a tuple holding a nan compared by
`sorted`, `list.sort`, `min` or `max` compares by value, with no error (since V1). `sum()` of floats without a float start is a
compile error that says `sum(xs, 0.0)` (SPEC.md 4.3 row 6), so its empty case raises nothing. **Part 3:** "fault" is
out of the compiler: the flag that an operation can fail (one of its raise set's classes, or a
conversion to int past 64 bits) is `fails` (`mfails`, `bfails`, `expr_fails`, ...), a standard module's
`@cpp(faults=...)` is `@cpp(raises=...)`, and the compiler's comments and the C++ comments it
writes say "error" (a "jump" in a generator's regions, where the runtime still longjmps); the
runtime's own names (`snakehead::fault`, `FaultKind`, `cleanup_on_fault`, `refault`) wait for the
conversion and C3. Every test is a macro of question 7 on a line of its own: `SNK_CHECK(line)`
after a call or an operation the flag reports, `SNK_RAISE(object, line)` for `raise X`, `SNK_PASS`
after a guard and after a bare `raise`; a user function, method, closure and module top with a
test has `static constexpr snakehead::Function fn_{name, file, def line}` (`"<module>"`,
`"<lambda>"`) and `SNK_FRAME(T)`, each guard's lambda with a test `SNK_FRAME(void)`, and a
standard module's code `SNK_LIB_FRAME` without `fn_`; a module with a test includes
`snakehead/check.hpp` in its global module fragment (the header form: its header). A
`with` gives `with_` the frame and its line (`snk_fn_`, for `__enter__` or `__exit__` raising); a
loop that closes its generator tests next() inside its guard, at the `for`'s line; a call that
may raise on a continuation line takes that line; `$start`, which the compiler makes, has
`SNK_LIB_FRAME`. So an
exception passing a frame's test gets the frame's traceback entry (question 3; nothing prints
them before E3). `SNK_FRAME` and `SNK_LIB_FRAME` take `...` (a type's template arguments hold
commas), and the lowering puts an object with a comma outside brackets in parentheses for
`SNK_RAISE`. The names the macros declare are escaped in a program (`fn_`, `snk_ret_`,
`snk_fn_`, `depth_`, `snk_onward_`, the macros' own). A generator's machines (`next()`, `body_k`, `finally_k`)
keep `if (snakehead::raised())`, whose exit also marks the generator finished, until C3 rewrites
them. **Part 4** (C1): every function, method, closure and lambda of the program and the
module's top count their depth, `SNK_ENTER()` under the frame (so such a function has
`fn_` and `SNK_FRAME` with no other test), and every generator's `next()` with
`snakehead::resume()`, which tests only the depth (close() and throw() resume a generator with
an exception pending); `Effects.counts_func` and `counts_meth` say which (not `stdlib/`, the
host's methods, `$start`; a function of `stdlib/` on a call cycle still counts). Each of them
has `RecursionError` in its raise set, so every call of one is followed by its test;
`--effects` leaves RecursionError out of its lines, the `.snki` summary keeps it.
`recursion_guard` is left only in the methods a dataclass generates, on a cycle (they are
runtime code and still fault). Until Q1, the runtime calls some of the program's code without a
test after it: a method of the list `Decls.runtime_called` (`__eq__`, `__hash__`, `__lt__`,
the text dunders, a value struct's operators) declares `snakehead::runtime_called snk_onward_;`
under its frame, before `SNK_ENTER()`, whose destructor sends an exception pending at its
return on as a fault (`onward_if_raised`): the exception then reaches the innermost guard as an
error of a runtime operation does, instead of the runtime going on with it pending (and calling
the program's code again, whose `enter()` would find it pending: a fatal error in a debug
build). The exception may be of the program's own classes too
(`tests/cases/runtime_called_raises.py`). Transitional, until Q1: that jump skips the destructors of the runtime frames it passes
(the `std::string` a container's repr builds in `str.hpp`, a dict probe's state), against 5.2
I1, as the runtime's own faults there already do; Q1 makes those loops test and return. A key
function given to `list.sort`, `sorted`, `min` or `max` needs no such form: those test after
each call and return with the exception pending, the list as it was (`sort_keyed_`), as
`map()` and `filter()` do after their function. (d) of question 4 is not built: every function counts. Transitional: a conversion to int past 64 bits (`int(1e300)`, until C9; int arithmetic wraps,
SPEC.md 3.3) stays a fault that no except clause catches: `fault_to_pending` leaves it one, the cleanups
run on its way out (a raise or a fault in a finally or `__exit__` there replaces it, as CPython's
would, with it as the `__context__`), a job's keeps it for `result()`, and it is not in the raise
sets; a generator's region drops a raise in its cleanup on such a fault's way out; `raise
KeyboardInterrupt` (or a subclass) was rejected at compile time until 4.6 was built (C8), as
`raise SystemExit` was until C6; the `__str__` and host-virtual rules check
user classes only (a built-in raise inside those methods is not rejected until Q1 and H1); a
`MemoryError` fault has no object and goes on
outward everywhere; the uncaught report gives `Type: arg` for one
`str`, `int`, `float`, `bool` or `None` argument only (E3); a tuple clause's `as` variable has
the classes' nearest common base as its type.

**The text of an int past 4300 digits** (`str(n)`, `print(n)`, an f-string's piece, the same inside a
container's or a dataclass's repr) raises CPython's ValueError as those text dunders do: `to_text(Int)`
sends it to the innermost guard at once (`onward_if_raised`), so the code that makes texts has no test
and it is in no raise set. An f-string makes each piece's text before the next piece is evaluated:
where a later piece may have effects or raise, an int not proven to fit in 64 bits is tested in its
place (`snakehead::int_text`). `@noraise` refuses it (`Effects.check_noraise_texts`) unless the int is
of a fixed width, a constant, or in a range the rules of 3.3 prove. The text of an exception whose args
hold such an int is not looked at by that check.

**What is built (C2: exception objects and statements).** `e.args` is a
`tuple[Any, ...]` (`snakehead::exception_args`, `()` made at its first read). A class of the
program's with no `__init__` takes any positional arguments, boxed, as its args
(`exception_with<C>`); one with an `__init__` keeps its positional arguments as args before
`init_` runs (`exception_new`, BaseException.__new__'s rule: `Hir.exception_sites` records, by
allocation site, how many; each is read twice, so the lowering holds one that is not a name or a
literal in a temporary); `super().__init__(...)` that reaches a built-in exception sets them again
(`set_exception_args`, `()` for none). Where the class's `__init__` always does so (a top-level
`super().__init__(...)` before any return, reaching BaseException's or a base `__init__` that does
so in turn: `Check.init_sets_args`), the constructor boxes nothing. Otherwise its arguments are
boxed; where one is of a type an `Any` cannot hold, args stay `()` for that construction and a
cpython-may-diff warning says so. The escape analysis lets every argument of such a constructor
escape. `str(e)`, `repr(e)`, `print(e)`, f-strings and `%` of an exception (or of an
exception or None) follow BaseException's `__str__` and `__repr__` (KeyError's `__str__`) from
args (`exception_str`, `exception_repr` in `errors.cpp`), or call the program's `__str__` /
`__repr__` where the class or one above it defines one; where only a class below the static one
defines it, a test of each such class chooses (a local or `self` only; a `T | None` with one is
rejected). A value in args is shown as CPython shows None, bool, int, float, str, a `list[Any]`, a
`dict[str, Any]` and an exception; an object of another class as `object.__repr__` does (its own
`__repr__` is not reached through the box). `__cause__`, `__context__`, `__suppress_context__`
(read only) and `__notes__` (AttributeError before `add_note()`) are runtime reads; `add_note(s)`
and `with_traceback(tb)` (a traceback or None) runtime calls. `raise X from Y` evaluates X, then
Y (an exception, a class, which is called, or None), and raises `snakehead::with_cause(X, Y)`. A
bare `raise` in a clause with a name raises that object as before; anywhere else (a clause
without a name, a finally, also one inside a named clause, a function a handler calls) it is
`snakehead::reraise()`, which raises
`handling` again (SNK_PASS: no traceback entry, as CPython) or RuntimeError("No active exception
to reraise") at its line (SNK_REQUIRE). `sys.exception()` reads `handling` (a generator's own
since C3). The `as` name used after its clause is a compile error that says so (CPython:
NameError at run time). An `__exit__` that uses `exc_type` or `tb` has the three-argument `exit_`
(`const Descriptor*`, the exception, `Traceback*`), which `detail::call_exit` already passes; one
that does not keeps the one-argument form; `exc_type` reads as a type object (`__name__`, printed
as `<class 'KeyError'>`). Not in C2: writing `__cause__`, `__context__` or `__suppress_context__`,
`__traceback__` (built in E3, part 2), `StopIteration.value` and `SystemExit.code` (built in C6), an exception
`__init__` taking `*args` (rejected), printing `e.args` (an `Any`, rejected by 3.2's rule until it
is narrowed), and OSError's `[Errno n]` text.

**What is built (C3: generators).** The plan, as built:

- *An exception through a finally that yields suspends there.* The region machines already held
  a raised exception in `held_k` across a finally that is code of the machine; what could not
  be held was an operation's error, which the runtime still raises by a jump, caught by
  `cleanup_on_fault`, which ran the finally as a callback. `snakehead::region_step` replaces it:
  its record turns the jump into the pending exception (`fault_to_pending`, as `try_`'s record
  does), resets the region's `tstate_k` (the body's machine was left mid-way) and returns "the
  body ended", so the except clauses, the finally (which suspends with the error held),
  `__exit__` (given the error) and an inner generator's close act on it as on a raise. A try
  with only except clauses gets the record too (an operation's error raised where it was
  suspended in the try was not caught by its clauses before). Only an error that stays a fault
  (a conversion to int past 64 bits until C9; a `MemoryError` with no object) runs the old cleanup inside
  `region_step` and goes on outward.
- *A resumed generator gets back the exception it handles.* Each generator keeps `exc_`
  (CPython's `gi_exc_state`); an except clause or a finally with an exception that is code of its
  machine sets it and `handling`, and puts back the earlier value (`hprev_k`, `fprev_k`) when it
  ends, before a `break` or `continue` leaving it, and when a region's body ends (`hexc_k`);
  `resuming()` makes `exc_` the one being handled (or leaves the caller's, where it is null, as
  CPython's `_PyErr_GetTopmostException` walks past an empty frame) and `suspending()` puts the
  caller's back. A fault that lands on a region's record also puts back `hexc_k`, and the record
  itself `handling`. C2's compile error for a bare `raise` after such a yield is gone.
  `throw_into` raises the thrown exception with `exc_` as the one being handled (none before
  the generator starts, after it finished, or where it handles nothing: never the caller's, as
  CPython's `_PyErr_ChainStackItem`), so its `__context__` is what the generator handles where it
  is suspended (a yield from: the outer generator's). A finished generator lets go of `exc_`
  and its regions' and clauses' exceptions (`hexc_k`, `hprev_k`, `held_k`, `fprev_k`):
  `suspending()` calls its generated `snk_h_release()` (`holds_exc`). Past the depth limit a
  running generator is left running, so a re-entry there still raises ValueError.
- *Running, finished and the jumps.* While `snk_h_step` runs the state is `running_state`, so a
  resumption raises ValueError: the machine's first case (`case snakehead::running_state:`), not
  a test before it, which kept a loop over an inlined generator from keeping its shape (0.4 ns a
  resumption against 2.9). A jump past a generator's `next()` (an error caught further out) would
  leave it "running" for ever: each `next()` under way links itself, by a `RunningLink` in its
  frame, to the one running when it was resumed (`Context::running`), every recovery record
  notes the innermost, and a jump to a record marks those above it finished (`finish_running`)
  before `longjmp`, as an exception leaving them does. The link is two stores to the thread's
  context, which also kept an inlined loop from keeping its shape: a loop over a generator call
  calls `snk_h_next`, without it.
- *StopIteration and PEP 479*: `raised_out()`, where the machine leaves with an exception (a
  cold call on a path already taken only then; a test in `suspending()` cost every resumption
  of an inlined loop 2.5 ns), tests the pending exception's class and raises the
  RuntimeError with it as cause and context; the effects pass puts RuntimeError for it in the
  generator's raise set. The compile error is kept only where the body shows the escape (a
  `next()` or `send()` of its own outside every try that catches it). The `StopIteration` object
  is still made only where code can observe it (rule 2 of "Tasks, jobs and asyncio").
- *Values.* The field `sent` is an `S | None` (`sent_slot_t<S>`), None until `send()` sets it
  and after the yield takes it; `NothingSent<S>` is gone. (`x = yield v` was an `S | None`
  here; since the decision it is an `S`, `take_sent` raising TypeError for a
  None the target cannot hold.) `send()`'s
  TypeError, the ValueError of a running generator and `close()`'s RuntimeError are raised in
  the returning form, not faults.
- Not done: a user class's `__next__` (and `__iter__`) is not called by `next()` or `for` yet
  (calling `__next__` by name is rejected too), so "a user `__next__` may raise StopIteration"
  waits for the iterator protocol of classes. The machines still test `if
  (snakehead::raised())` and are not framed (C1 part 3), so their traceback entries wait for E3.
  Dropped generators are G1's.
- Cost (clang 21 on Linux, release, ns a resumption, a micro-benchmark of 10^7 resumptions,
  the code before against this): a loop over a generator call 0.42 against 0.42; through an
  `Iterator[int]` value 2.1 against 2.75 (the running link and the handled-exception test);
  a generator suspended in a try/finally 5.9 against 7.9 (also `region_step`'s handled
  exception); `send()` 3.0 against 3.9 (the None slot and the unstarted test).

**What is built (C6: small language items).**

- *`sys.exit(status)`* is a statement the checker makes a `raise` of `snakehead::system_exit(box)`
  (`exception_with<SystemExit>()` for no argument): SystemExit(status), with no args for None, as
  CPython's `sys.exit` makes it. The status is what typeshed's `sys._ExitCode` allows (an int, a
  bool, a str, None or a union of them; anything else, keyword arguments and more than one
  argument are compile errors). Used inside an expression it is a compile error (it raises,
  and Snakehead has no `NoReturn` yet). The narrowings and the count of 4.7 take a `sys.exit()`
  statement for the end of its block (`Check.is_sys_exit`, which resolves the name: `import sys
  as s; s.exit()` too). `raise SystemExit(...)` is no longer
  rejected (nor, since C8, is `KeyboardInterrupt`: "Interrupt checks" below). Uncaught, `run_main` ends the program with
  `system_exit_status` (CPython's `_Py_HandleSystemExit`): no report; 0 for no code or None,
  the int (a bool's 0 or 1), otherwise `str(code)` on stderr and status 1. A host entry is not
  changed (9.4 C2 is open).
- *`SystemExit.code`* is `int | str | None` as typeshed types it (`exception_code`, from args as
  CPython's `__init__` sets it); a code the union cannot hold (a bool, a float, the tuple of
  several arguments) raises TypeError where it is read, a run-time difference (the PR's decision
  item). *`StopIteration.value`* is `Any` as typeshed has it (`exception_value`: the first
  argument, or None). A generator's end gives `next()`, `send()` and `throw()`
  StopIteration(value) for a return value that is not None (`Iterator::stop_args`, a virtual
  with a null default; `Generator<Y, S, R>` boxes `returned`), and a later `next()` one with no
  value; a return value an `Any` cannot hold (a `list[int]`, a value dataclass) gives no value.
- *`return` / `break` / `continue` leaving a `finally`* stay compile errors; `in_finally` is the
  number of loops around the clause, so a `break` or `continue` of a loop inside the clause is
  accepted, and a function defined in the clause has its own scope (a `return` there was already
  accepted).
- *`typing.cast(T, x)`* (`from typing import cast`): accepted only where x's type after narrowing
  is a subtype of T by the class and union rules (a subclass to a base, not a Protocol; a value
  to a union or an Optional holding its type; a union to a wider union; a Literal to its type),
  and then compiled as the assignment to a T. Rejected: from or to Any, int to float and bool to
  int (CPython keeps the value, which prints otherwise), and a cast to the type x has already
  (mypy --strict's `warn_redundant_casts` rejects it too).
- *`snakehead.narrow(T, x)`* (`from snakehead import narrow`; the support package's function
  under CPython): `Builtin Narrow T`, lowered by x's type to `narrow_any_int` ... `narrow_any_object<T>`
  (an Any: int, float, bool, str, list, dict or a class), `narrow_object<T, U>` (an object or
  None, T a subclass or a base of its class: `D | None` to `Base` tests None only),
  `narrow_member<K>` (a union of int, float, bool, str, None and classes, T a member) or
  `narrow_member_object<K, T>` (T a subclass or base of the one class member related to it;
  several related members are not supported yet). An upcast of a non-optional object is the
  assignment. Each returns x as the T or raises TypeError("expected T, got
  U"), the support package's text. A value whose static type is T already is given back; one
  that can never be a T (a Square for Circle, an int for float) is a compile error, since the
  call always raises. Not built: an Enum T, a union with other members. An Any holding a bool
  narrowed to int raises TypeError (an int cannot hold the bool CPython gives back), as reading a
  bool narrowed to int out of an Any does; `narrow(int, b)` of a `bool` value is typed int, as
  mypy types it, and gives 1 or 0 (a cpython-diff warning: it prints as an int). Types are
  compared with `equal_ty` and classes by `==` (a class record is cyclic). `send(None)` to a
  generator whose send type is None now compiles (a `nullptr_t` overload of `snakehead::send`).
- *`int ** int`*: a constant negative exponent gives a float (before C6). The type for an
  exponent whose sign is not known when compiling waits on decision 5; until then it is
  an int, and a negative exponent raises ValueError at run time (`ipow`). *`sum()` of floats*
  without a float start was done in C1 part 2.

**What is built (R1, the conversion outside the containers; step 3 of question 1).**

- *The calls* (`builtins.hpp`, `modules.hpp`): `round()` of a float (`round_float`,
  `round_float_digits`), `pow(a, b, m)` (`pow_mod`), `hash()` of a float, `divmod()`, `int()`
  of a str or a float (`parse_int`, `parse_int_base`, `to_int`), every `math` function that
  can raise (`math_1`, `log_of`, `whole` and the rest) and `time.sleep` leave their error
  pending and return the type's zero (`raise_kind`, and `raise_built` for a text built on the
  cold path, fault_built's returning form); each is marked `SNAKEHEAD_RAISES` and checks
  `expect_clear()` first. The lowering already tested after each of them (C1). A result past
  64 bits (`round(1e300)`, `int(1e300)`, `math.floor` of one) still jumps
  (`fault_overflow`, uncatchable until C9).
- *The operators* (`int.hpp`): `//`, `%`, `**`, `<<`, `>>` of ints and of the fixed widths,
  `/`, `//`, `%`, `**` of floats and int `/` have the fused form, `f(a, b, out)`, false with
  the error pending and `out` untouched; the two-operand form gives 0 with the error pending,
  and is what the compiler writes for an operation that cannot fail (a constant divisor other
  than zero, a shift by a constant count that is not negative), Int's `operator%` included.
  `Effects.arith_tested` says which operations are tested (those `arith_raises` gives classes
  of, not folded), and both `Cpp_shape.needs_pre` and the lowering read it: the operation goes
  into a temporary tested at once (`Lexpr.tested_arith`: `snakehead::Int q{};
  SNK_REQUIRE(snakehead::floordiv(a, b, q), 13);`), and `x op= y` the same before its store.
- *A store of a failed call*: a local that outlives the failure (assigned in a guard's body,
  or a generator's field) took the call's zero before the test (`n = int(s); SNK_CHECK`, so
  `n` was 0 after `except ValueError`, where CPython leaves it as it was; C1 had the same with a
  user function). Such an assignment now takes the call's result in a temporary, tested
  before the store.

- *The tested reads* (`core.hpp`): a read that the checker narrowed and that may hold another
  thing by now, a field's union member (`holds_member`, `union_holds`), an object narrowed to a
  subclass (`narrowed_ok`, `attr_ok` for `getattr`), an optional that must not be None
  (`not_none_ok`, `not_none_attr_ok`, `not_none_store_ok`), a field that may be unset
  (`field_set_ok`, `field_readable_ok`, `proto_ready`) and a u64 read as an int (`fits_int`),
  became a test that raises and says so, then the plain read the test made safe
  (`*std::get_if<K>`, `union_cast`, `narrowed_cast`, `not_none`, the field itself,
  `static_cast<std::int64_t>`): `SNK_REQUIRE(snakehead::not_none_attr_ok(t->leaf, "v"), 57);
  return snakehead::not_none(t->leaf)->v;`. `Effects.op_tested` says which reads are tested,
  read by `Cpp_shape.needs_pre` and the lowering (`Lexpr.tested_read`); the operand is read
  twice, in a temporary unless its C++ may be. In a conditional expression or the right of an
  `and`, the test goes into the branch that reads.
- *The rest of the generated faults*: a failed `assert` (`raise_assertion`, and `raise_kind`
  without a message), `Color(v)` and `Color[name]` of no member, `f32(x)` beyond float's range
  raise, and the statement's test follows.
- *The runtime's calls the lowering already tested*: `any.hpp`'s unboxing (`unbox_int` and the
  rest, a TypeError), a TypedDict's missing key (`key_check`, `del_key`) and a closure's read
  of a local not assigned yet (`free_var`, NameError, which `Effects` now names) raise and
  return.

- *The elements* (R2's steps 1 and 2): an element of a list, a `tuple[T, ...]`, a str, a bytes, a
  bytearray, an array or a dict, read by an index or a key that is not proven to be there, is read into
  a temporary by `item(i, out)`, tested at once (`snakehead::Int item{}; SNK_REQUIRE(xs.item(i, item),
  13);`), and stored by `put(i, value)`, tested too; `d[k] += x` in one lookup by `update()`. An index
  past 64 bits, a byte out of range and a nan as a key leave their errors the same way. `s[i]` compared
  with a character reads its code point (`code(i, out)`), and an index proven in range keeps
  `unchecked`, with no test. The temporary of a container is declared by `snakehead::unfilled<T>()`, no
  object, as `T{}` would make one. `Effects.element_tested` says which elements, and both the lowering and
  `Cpp_shape.needs_pre` read it. A loop over a dict that its body or another thread may change walks
  `snakehead::raising(d)`, which ends the loop with the RuntimeError ("changed size") pending, tested
  after the loop (`Effects.loop_may_change`).
  Measured (instructions, x86-64, clang, release; before and after): `bench/host_frames`' tiles 810,970
  and 835,709 a frame (+3.1%: the same checks, but a slow path that returns leaves fewer values in
  registers), lcg -2.0%, entities -1.0%, churn +0.2%, pool 0.0%; `bench/relations/index.py` +0.5%,
  `bench/shadow_stack/interp.py` +1.6%, words -0.9%.

Not yet: `check_step` (a slice's zero step) waits for R2 with the containers. Three stay
faults, uncatchable, as none of them is seen by `Effects` as raising yet: a module variable
the top may leave unassigned (`module_var`), the fields a dataclass's generated methods read
(`require_set`, reported at their caller), and a result past 64 bits (C9).

**What still jumps (R2's list, counted at 0.3's merge of the threads).** The sites that call `fault()` or
one of its family (a `[[noreturn]]` helper such as `type_error` counts as a site where it is called).
The counts are a script's, by name, and so approximate.

| Kind | Where | Sites | What a pending exception needs there |
|---|---|---|---|
| Containers | `list.hpp` | 22 | The elements are tested (above); `xs[i]` and `set` still jump for the VM and the runtime's own code. `pop`, `erase`, `remove`, `index`, `insert`, the slices, `min` and `max` are tested already (`SNK_CHECK`): only the runtime changes. |
| | `dict.hpp` | 33 | The same: the elements and the loops are tested; the methods have a test, and the runtime's own walks of a dict (a view's iterator) keep the jump. |
| Text | `str.hpp`, `str.cpp` | 30 | A slice's zero step needs the tested form; the methods are tested. `repeat_overflows`, `request_bytes` and `check_request` are asked before an allocation: they return whether to go on. |
| Bytes | `bytes.hpp`, `bytes.cpp` | 17 | As the list; and `byte_of`, which is called for an argument, before the operation. |
| Integers | `int.hpp`, `bigint.cpp` | 14 | `value()`, `index()` and `repeat_count()` of an int past 64 bits jump out of whatever converts one, inside any operation above: the operation converts first, with a form that says whether it fits, and returns. This is the kind that is easy to miss, as no name at the call says that it can fail. |
| Dynamic code | `dynamic.cpp`, `dynamic_str.cpp`, `dynamic.hpp` | 276 | 117 are `type_error`. Each helper returns `Any{}` or false with the error pending, and **each caller inside the file tests**, several calls deep; the generated code tests its call of `dyn::` already. |
| VM | `dynamic.inc`, `vm.cpp` | 77 | A native reports by its status as now (`NE`); 29 are `raise_onward`, which turns a pending exception into a jump because the caller is not converted: they go as their callers do. |
| Glue | `errors.hpp`, `errors.cpp`, `reflect.hpp`, `core.hpp`, `jobs.hpp`, `modules.hpp`, `builtins.hpp`, `builtins.cpp`, `threads.cpp` | about 60 | `reflect.hpp`'s 15 as dynamic code. The rest is the mechanism itself (`refault`, the staged texts) and is deleted last. |

*What catches a jump* and goes with the last one: the records of `try_`, `try_finally` and `with_`
(`errors.hpp`), `region_step` (`generators.hpp`), `cleanup_on_fault`, and in a program with threads the
list of the locks a jump lets go (`HeldLocks`). The host entries keep theirs, for `fatal()` alone.

*Order.* (1) A list's, tuple's, str's and bytes' element, read and stored, and (2) a dict's element, and the
loops over a dict: done (above). (3) The conversions of an int, operation by operation, and the
slices. (4) The rest of the containers' and the text's methods, where only the runtime changes. (5) Dynamic code.
(6) The VM's natives. (7) The records, `HeldLocks`, `fault()`.

*Two at once.* (1) to (4) are one line of work (`list`, `dict`, `str`, `bytes`, `int`, and
`lexpr.ml`, `lstmt.ml`, `effects.ml`, `cpp_shape.ml`), (5) is the other (`dynamic*`, `any.hpp`), with no file
in common if the first **adds** the returning forms and leaves the jumping ones until the second has
no caller of them left. (6) follows both, (7) is one change at the end. Until (7) a missed site
still works as today, so each step can be merged by itself; what must not be merged is a returning form
whose caller does not test, which `expect_clear()` finds in a debug build only if the next operation
asks.

The rest is a design note, not a description of what is built. It is task P1,
for the decisions as SPEC.md sections 3.1, 4, 5.2, 7.4, 7.5 and 8.1 have them in
(read at 68cfb0b9: no row of 4.3's table stops the program any more except rows 17 and 18
and the nan sort until Q1, since resolved: CPython's sort, `listsort.hpp`; generators alive at a normal program end are closed; `dict`, `set`,
`list` and `str` are Snakehead's, SPEC 5). The tasks E1, E3 and C1 to C3 follow it; "What
each task takes" at the end says how. Section numbers are SPEC.md's. The file names
`errors.hpp`, `errors.cpp`, `report.cpp` and `generators.hpp` are those task A0 gives
the parts of `core.hpp` and `core.cpp`.

This is the third version, after two rounds of independent review (the pull request has both).
No choice changed; the reasons for questions 1 and 4 did after the first round, with the
measurements, and the second round made (d) of question 4 exact about host calls, counted how
much code it covers, and placed the conversion against the containers' plan.

The choices, one line each:

| | Question | Choice |
|---|---|---|
| 1 | How an error becomes a catchable exception | The pending exception everywhere: a failing operation makes the object, leaves it pending and returns; generated code tests after it. No `longjmp` for an exception |
| 2 | The exception object | A heap object with `args`, cause, context, notes and traceback as fields; made by ordinary code at the failure, since nothing jumps there |
| 3 | The frames of a traceback | An entry added as the exception passes each frame's test, from constants the compiler writes (function, file, line). No shadow stack, no return address |
| 4 | The depth count | A counter in the runtime context, counted at every user function's entry and exit, and left out by the compiler where it proves the nesting ((d) below); it shares no record, there being none |
| 5 | Fatal errors | One `[[noreturn]] snakehead::fatal(kind, text)`; a `longjmp` only here, to the host entry; status 1 |
| 6 | The order of checks | Every operation that can raise is a C++ statement of its own, followed by its test, in Python's order; nothing is left for the C++ compiler to order |
| 7 | The spelling of a test (after the reviews) | One macro line a test (`SNK_CHECK(line)`, `SNK_REQUIRE(ok, line)`), and one `SNK_FRAME(T)` line a function that says what a failed test returns (`SNK_ENTER()` under it where the frame counts its depth); no `goto` |

## What was measured

Prototypes, kept outside the tree (their sources, the patch scripts and the run scripts are
attached to the pull request that added this section): hand-patched copies of the C++ that
`snakehead cpp --no-modules` writes for `tests/corpus/aobench.py` and for `ops.py`
(a program written for this, below), a one-file form of `tests/hosts/reentry` (its script, its
mock host and its driver), and `micro.cpp`, hand-written against the
runtime. The copies were rewritten into the shape the pending model needs (a statement per user
call and per operation that can raise) and carry macros that select a mechanism at compile
time. In the pending variants the operations really return at a failure (`p1.hpp` has returning
forms of the float and int divisions, `sqrt`, `int()`, the list index and the dict lookup); in
the others they are the runtime's own, which jump. Built against the runtime as it was then,
with the driver's flags without debug information: `-std=c++20 -O2 -ffp-contract=off
-fno-exceptions -fno-rtti -DSNAKEHEAD_NO_MODULES`; MSVC `/std:c++20 /O2 /GL /fp:precise /EHs-c-
/GR-` with `/LTCG`; Emscripten adds `-sSUPPORT_LONGJMP=wasm`.

Toolchains: on Windows 11, clang 18.1.7, clang 23.1.6 and MSVC 19.43; under WSL2 on the same
machine, clang 18.1.3, g++ 13.3.0 and Emscripten 4.0.9 run by node 24.4. Each number is the
best of 9 runs (nodes: 11 or 15), the variants run in turn. Between two runs of the same
executable the best differs by about 3% on Windows and 5% to 6% under WSL and node; between
two sessions under WSL the same executable differed by up to 15% (nodes, clang: 43.3 and 36.6
microseconds), so a WSL row is compared only inside one session.

The variants:

- **today**: the generated code as it is. Errors of operations jump (`longjmp`), functions on a
  call-graph cycle count depth, a `try` without `finally` has no recovery record.
- **count**: a depth count in every function (the shape of `snakehead::recursion_guard`), errors
  still jump. Question 4 alone.
- **frames**: the jump model with a traceback: a frame record pushed and popped in every
  function (an array of `{function, line}`, whose height is the depth), the line stored into it
  before each statement that calls or can raise, and a recovery record in every `try`.
- **pending**: the pending model as 4.3 words the count: the depth count in every function, a
  test of the pending exception (`if (pending) { add the traceback entry; return; }`) after
  every user call and every operation that can raise, operations that return at a failure, no
  record in any `try`, `with` or generator region.
- **pending, leaf rule**: the same, but a function that can start no other activation counts
  nothing, and a call of such a function that raises nothing has no test (open
  point 2).
- **tests only**: the pending model's tests without any count.
- **(d)**: the copy of each function that option (d) of question 4 runs when the nesting is
  proven: no count, and no test after a call that can raise nothing but `RecursionError`. In
  aobench and ops every function has such a copy, and the one compare `main` would make is left
  out; in nodes `update()` makes the compare on every call.

**aobench** (float arithmetic in small functions), 128 x 128 pixels, 2 x 2 subsamples: 41.4
million activations, 29.4 million of them of `Vec`'s five operator methods, which call nothing;
54.9 million tests in "pending". Time of `render`, each variant against today's code:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| today | 105 ms | 98 ms | 104 ms | 133 ms | 120 ms | 136 ms |
| count | +12% | +11% | +3% | +10% | +9% | 0% |
| frames | +16% | +27% | +21% | +16% | +13% | +7% |
| pending | +21% | +22% | +15% | +21% | +16% | +19% |
| pending, leaf rule | +13% | +16% | +13% | +12% | +10% | +3% |
| tests only | +6% | +7% | +9% | +5% | +2% | -8% |
| (d) | +5% | +4% | +3% | +4% | +3% | -9% |

The rewriting into one statement per call alone is -1% to +1%. The -8% and -9% on WebAssembly
came out the same in two sessions, so they are an effect of the code's shape in V8,
not run-to-run noise.

**"count" and "tests only" do not add up to "pending".** Pending costs 3 to 6 points more than
their sum natively and 28 points more on WebAssembly. One cause was found: with the tests in
it, `Vec.normalized()` is no longer inlined into its callers (clang 23's assembly of
`ray_sphere_intersect` has the call in "pending" and not in "count"). Forcing it inline brings
the excess to about nothing with clang 18 on Windows (+17% for pending, against 12 + 4) and
with g++, but not with clang 23, clang on Linux or WebAssembly (+20%, +18%, +14% for pending,
against 10 + 4, 8 + 2 and -1 - 9). What else is at work there was not found; one candidate is
that every test's exit path also has to decrement the count. So the per-event figures (about
0.3 ns for the count, 0.1 ns for a test) hold for each alone and not for both together, and
"tests only" is not used below as a bound for anything: (d) was built and measured instead.

**ops** (operations that can raise, `try` and generators; written for this, since the corpus
has no such program that runs long enough to time: `tests/corpus/paths.py` and `app.py` run
once, in microseconds). Four parts: list indexing with `//` and `%`; a dict counted up with `in`
and `d[k] += 1`; a `try`/`except` around a call that raises a user exception once in 1024
times and a `try`/`finally`, per iteration; two generators consumed by `for`, one suspended
inside a `try`/`finally`. 15.2 million activations (10.2 million of them resumptions), run
with `n = 10000`:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| today | 206 ms | 206 ms | 242 ms | 214 ms | 196 ms | 509 ms |
| count | +8% | +3% | +1% | +4% | -2% | +4% |
| frames | +28% | +31% | +20% | +26% | +22% | +14% |
| pending | -22% | -24% | -26% | -18% | -24% | -6% |
| (d) | -27% | -30% | -27% | -23% | -25% | -9% |

The total hides what gains and what loses. "pending" against today's code, by part:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| list indexing with `//` and `%` | +9% | -1% | -5% | +7% | 0% | +2% |
| dict lookups and stores | +5% | +1% | +6% | -1% | -1% | +3% |
| the two `try` statements | -59% | -60% | -56% | -54% | -54% | -19% |
| the two generators | -31% | -30% | -32% | -28% | -29% | +4% |

So the operations themselves cost nothing to a little in the returning form (-5% to +9%; the
rewriting into one statement per operation alone gives +10% for indexing with clang 18 on
Windows, and +4% to -7% with the others), and the whole gain is the recovery records that the
`try`/`finally` and the generator's region lose. In milliseconds with clang 18 on Windows,
today / pending / frames: 72.7 / 79.1 / 74.4, 16.1 / 16.8 / 16.4, 51.5 / 21.0 / 98.7, 63.7 /
43.8 / 71.8; the jump model is slower because the `try`/`except` gains a record.

**nodes** (one activation of 4 to 5 ns per node, entered from the host), 10,000 nodes, 600
frames, microseconds per frame, one recovery point per frame:

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| today | 35.1 (*) | 37.8 (*) | 36.6 | 41.2 | 281 |
| count | +4% | +6% | +16% | +4% | +4% |
| frames | +10% | +19% | +18% | +9% | +5% |
| pending | +4% | +11% | +15% | +2% | +3% |
| (d): one compare in `update()` | +1% | +8% | +10% | -1% | +2% |

(*) both Windows columns with the recovery records' frame field cleared (below); with the
runtime as it is, 46.9 to 49.5 (clang) and 48.1 (MSVC), of which 10 to 14 microseconds are the
7.6 faults a frame that this program raises, each two `longjmp`s (and the variants are then +4%,
+10%, +6% and +3% with MSVC, diluted by that). In an earlier session under WSL the three
variants were +11% to +19% (clang) and +10% to +12% (g++). So a program that is one small
activation per call pays 2% to 19% on Linux for the count and its test, as its per-event cost
predicts (0.3 ns on 4 ns), and 4% to 11% on Windows.

The host entry of each `update()`, three ways (today's code, microseconds per frame): one
recovery point per frame 49.1 (clang 18, Windows), 49.4 (MSVC), 43.3 (clang, Linux), 40.5
(g++), 287 (wasm); a recovery point per call (`guarded_call`) 95.8, 101.8, 95.0, 85.1, 321; an
entry per call that pushes no record, inside one record for the frame, 65.6, 60.5, 60.8, 52.3,
307.


**The pieces** (`micro.cpp`), nanoseconds:

| | clang 18 (Windows) | clang 23 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|---|
| a `try` with no record, per entry | 0.0 | 0.0 | 0.0 | 1.4 (*) | 0.1 | 0.4 (*) |
| a `try` with a recovery record (`setjmp`, push, pop), per entry | 4.6 | 4.8 | 5.5 | 6.0 (*) | 4.8 | 4.5 (*) |
| raise and catch, pending, through 0 / 1 / 10 frames | 25 / 38 / 169 | 25 / 39 / 170 | 34 / 47 / 209 | 30 / 49 / 234 | 34 / 60 / 275 | 239 / 271 / 441 (**) |
| raise and catch, `longjmp` and the same objects | 54 / 71 / 207 (***) | | | 50 / 71 / 247 | 54 / 81 / 283 | 396 / 409 / 577 (**) |
| the `longjmp` alone | 29 / 30 / 41 (***) | | | 19 / 21 / 20 | 19 / 18 / 19 | 242 / 252 / 251 (**) |
| `xs[i]`: no return at the failure / a flag read after / the result says so | 0.46 / 0.69 / 0.46 | 0.47 / 0.70 / 0.46 | 0.50 / 0.68 / 0.49 | 0.54 / 0.81 / 0.51 | 0.55 / 0.75 / 0.55 | 0.62 / 1.08 / 0.62 |
| `a / b` (float): the same three | 1.06 / 1.07 / 1.05 | 1.05 / 1.05 / 1.05 | 1.04 / 1.04 / 1.03 | 1.18 / 1.17 / 1.18 | 1.15 / 1.16 / 1.13 | 1.15 / 1.48 / 1.12 |
| `x in xs`, a user `__eq__` per element: today / counted and tested | 1.17 / 1.45 | | 1.16 / 1.41 | 1.22 / 1.50 | 1.52 / 1.56 | 0.52 / 0.98 |

"The same objects": the exception and one traceback entry (an object of three words) per
frame, allocated on the collector's heap. (*) the whole iteration, the compiler having folded
the loop's body; the other columns subtract a loop without the `try`. (**) with the runtime's
capture of the JavaScript stack taken out of `raise()` and of the fault path; with it, as the runtime
was, every raise or fault on WebAssembly costs about 25,000 ns, whatever the mechanism. (***)
with the frame field of the recovery record's `jmp_buf` cleared after `setjmp`, which makes
`longjmp` a restore of registers. As the runtime was, a `longjmp` on Windows runs the system's
unwinder and costs 800 ns or more (measured 800 to 1430 with the three Windows compilers);
5.2 I1 already forbids what that unwinding would be for, so the cost is avoidable, and it is
not held against the jump model here. (In the runtime as it was, the one line in `push_recovery` takes
nodes from 49.5 to 35.4 microseconds a frame; it writes a field of the C runtime's
`_JUMP_BUFFER`, which is declared in `<setjmp.h>` but is no documented interface: open
point 11.)

**The driver's default build** (`-g -DSNAKEHEAD_DEBUG`, tail merging off; clang 18, Windows), where
the pending model's debug check runs at every function entry and before every operation that
can raise (question 1): aobench 104 ms today, pending +20% without the check and +21% with it,
(d) +6% and +9%; ops 205 ms today, pending -21% and -20%, (d) -26% and -27%.

**Code size** (the `.text` of the program's own object file, bytes; today / pending / (d)):
aobench 13541 / 15638 / 14187 (clang 18, Windows), 13788 / 15862 / 14412 (clang, Linux), 12745
/ 15748 / 13944 (g++): 2.1 to 3.0 KB more for 59 tests and 14 entries, 30 to 40 bytes each. ops
16494 / 16109 / 15832, 16424 / 15880 / 15735, 18136 / 17569 / 16815: smaller, the guards'
instantiations with records being gone. Compile time of the program's source did not change
(0.83 s both ways for aobench, 0.87 and 0.85 s for ops; the runtime's headers are most of it).

**The order of two operands** (question 6): `both(first(x), second(x))`, where both fail, at
`-O2`. The right one fails first with MSVC, with clang on Windows and with g++; the left one
with clang on Linux and with em++.

**What an order of two failing operands would cost** (SPEC.md 4.1 says that checks may not be
reordered; open). `Lexpr.seq_k` orders an operand that can fail against operands with effects, not
against another that can only fail, so C++ decides between those two. `both(xs[9], d[5])` and
`xs[9] + d[5]`, both missing: CPython and clang 18 on Linux raise `IndexError`, g++ 13 `KeyError`
(dev and release); between braces (a tuple's or a list's items) C++ orders them itself. The pairs
are two reads that keep their check (an index, a dict's key, a division, an `int()` of a str) among
the operands of one operator or call. The fix is a temporary for each such operand but the last: no
new test or branch, only a value named, so held in a register or a stack slot across the next
check, and for a reference or a tagged int its shadow-stack slot as well. A trial put at most 350
temporaries into the C++ of the 500 programs of `tests/corpus`, `tests/cases` and `bench` (340,000
lines), in some 40 generated files. Two loops of indexed reads written with the temporaries by hand
(`s += a[i] * a[j] + a[k] * 0.5` of floats, `a[i] * a[j]` of ints; release, best of 5, one machine
with noise near 10%): clang +20% and +3%, g++ 0% and +4%; `.text` +0.1%. MSVC was not measured. The trial
is not the change: `Cpp_shape.needs_pre` must know of the new statements too.

**CPython 3.14.4**, for the rules of question 3: a bare `raise` adds no entry for its own
frame, also in a function a handler calls (whose caller then adds one at the call's line);
`raise e` adds a second entry for the frame that caught `e`; an exception that passes a
`finally` or a `with` has one entry for that frame; one raised by `__exit__` has the frame's
entry at the `with` line; a `RecursionError`'s innermost entry is the caller's line of the call
that went too deep; an entry names the function by its plain name (`boom`, not `K.boom`).

**The size of the conversion** question 1's choice asks of the runtime, by two rough scripts
(this note's and the reviewer's; names are matched as text, so these are orders of magnitude):
110 to 137 calls of the `fault` family in 82 to 94 functions; by the runtime's own call graph
about 230 functions can then raise, and about 440 calls of them inside the runtime need a test
(an overestimate: `Int`'s overflow checks, which P2 turns into promotions, are in it). The
operators among them, which have no place for a test in today's spelling: `list::operator[]`,
the tuple's, `dict::operator[]`, `Int`'s `operator%`, and the dict and set iterators'
`operator!=`.

**How much code (d) covers.** aobench and ops are its best case: every function qualifies.
Counted over the sources with a script (`dcover.py`: Python's `ast`, calls resolved by name and
by the annotations, so an approximation of what the compiler would find; static call sites,
not calls made):

| | functions | qualify | call sites of user functions: no count and no test / an entry compare / counted and tested |
|---|---|---|---|
| `tests/corpus/` (5 programs) | 37 | 100% | 100% / 0% / 0% |
| `tests/cases` (109 files) | 1095 | 88% | 53% / 29% / 17% |
| `tests/hosts` (26 files) | 201 | 96% | 83% / 3% / 12% |
| `tests/modules` (18 files) | 72 | 97% | 94% / 0% / 5% |

What does not qualify there: functions on a cycle of the call graph (20 in `tests/cases`),
calls through a value (a parameter that is a function, a stored closure) and calls of a method
a subclass overrides (60 functions have one), and whatever calls those. The script is
optimistic in two ways (an operand whose class it cannot tell is taken for a built-in type; a
name imported from another module is taken for runtime code) and knows nothing of the rule for
host calls that re-enter (question 4). None of these files is a game script, where methods the
host calls, overridden methods and callbacks held as values are the rule: there every method
the host enters makes the entry compare (the nodes row), and code that calls through values
pays the full count and test (the "pending" rows: about 0.3 to 0.5 ns per activation, +15% to
+22% on a program of nothing but small calls). So the "(d)" rows are what the best case gives,
not an expectation for a game.

**Not measured:** the share of (d) in a real game script, and by calls made instead of call
sites; Linux and WebAssembly outside WSL2 and node; arm64 and Android; MSVC without
`/GL`; the counting copy of (d) and its entry compare in a program with recursion (only the
copy that does not count, and the compare in nodes); the real exception object (`args`, the
chain), only a stand-in of the same allocations; guard pages for native stack exhaustion; the
cost of the test after a user method in a real container operation (only the loop of
`micro.cpp`); a module of the size of a real game script, for code size.

**Memory (M1, SPEC.md 4.3).** `core.hpp` has the rule's two pieces. `check_request(cpython_bytes,
own_bytes)`, inline at the operation's line: above `max_request` (`2**60`) bytes as 64-bit CPython
asks for them, `MemoryError()` with no message (`detail::request_refused`, reported at the caller's
line as `fault_overflow` is); beyond `snakehead::gc::space_bytes` (the collector's reserved range,
the largest object it could ever make) the fatal error `out of memory` at once. Sizes are
`request_bytes(count, unit)`, which saturates at `UINT64_MAX`, so no product wraps under a limit.
The repetitions call it before they allocate and then reserve the whole result in one step (a
list no longer doubles its way up): `list` (8 bytes an element for CPython, the slot's size for
the heap), `str` (an inline test on the UTF-8 bytes against the heap's range, then the out-of-line
`detail::repeat_overflows` for CPython's `OverflowError` past 2\*\*63 - 1 code points and the
PEP 393 width), `bytes` and `bytearray` (`bytes_fit` in `bytes.cpp`, its fault deferred as the
other construction errors are). The collector's `out_of_memory` status (`gc_failed`) is the fatal
error, so a fault never lacks its object for memory any more. The low-memory warning is
`set_low_memory` / `memory_figures` / `check_low_memory` (`core.cpp`; C entries in `host.h`):
`collect_step()` and `collect()` check after their work, once for each finished mark, at depth 0.
Effects (`effects.ml`, `arith_raises`): `s * n` and `b * n` raise `MemoryError` and `OverflowError`,
`ba * n` and `xs * n` `MemoryError`, `bytes(n)` `ValueError`, `MemoryError`, `OverflowError`,
`bytearray(n)` `ValueError`, `MemoryError`.

## 1. How an error becomes a catchable exception

**Options.**

- **(a) Jump.** A failing operation makes the exception and `longjmp`s to the innermost
  recovery record, which turns it into the pending exception (4.7 allows it). Operations stay
  as they are, `[[noreturn]]` at the failure, and the runtime's 110 to 137 raise sites keep
  their shape. But every `try` then needs a record, where today a `try` without `finally`
  pushes none, and the jump skips the frames between, so their traceback entries must come
  from somewhere else: a shadow stack, pushed and popped by every function.
- **(b) Pending.** A failing operation makes the exception, leaves it pending and returns a
  value nobody uses; generated code tests for a pending exception after each operation that
  can raise, as it already does after each call that can raise a user exception, and leaves
  the frame through the same path.
- **(c) Both**, by operation: 4.7 allows it, and it is how the tree gets from today's code to
  (b) (below), but as an end state it pays for both: the records of (a) and the tests of (b).

**Choice: (b).** Nothing jumps for an exception. The `longjmp` stays for fatal errors alone
(question 5), which only host entries catch.

**Why, on what evidence.**

- **A `try`, a `with` and a generator's region cost nothing to enter under (b), and a record
  each under (a)** (4.5 to 6 ns). That decides ops, the one program here that has them in its
  loops: pending is 18% to 26% faster than today's code natively (6% on WebAssembly), the jump
  model with its frames 20% to 31% slower (14%). `try: d[k]` / `except KeyError` in a loop is
  ordinary code since .
- **The traceback is free under (b) and costs every call under (a).** An exception that leaves
  every frame through a test can record that frame there, on the cold path (question 3). The
  jump model's frame records cost 13% to 27% on aobench natively (7% on WebAssembly) and 5% to
  19% on nodes, and nothing takes them out: a record is needed in every frame an exception
  might cross.
- **What (b) costs on the hot path is mostly the count, which can be left out.** Pending as
  4.3 words the count is +15% to +22% on aobench, as much as "frames" (and more on
  WebAssembly: +19% against +7%), and +2% to +15% on nodes. With (d) of question 4, which the
  specification allows without a change, it is +3% to +5% on aobench (-9% on WebAssembly) and
  -1% to +10% on nodes. The shadow stack has no such way out. Without (d), the two models cost
  about the same on call-heavy code, and (a) is the cheaper one on WebAssembly.
- **Generators:** an exception that passes a `finally` with a `yield` must suspend there
  (7.4). Under (a) that `finally` runs as a callback inside the guard that caught the jump
  (`cleanup_on_fault`), which cannot suspend; names it as C3's risk. Under (b) the
  `finally` is code of the enclosing machine, as it already is for user exceptions
  (`genregions.ml` holds one across a `finally` in `held_k` today), and `cleanup_on_fault`,
  `finally_on_unwind` and the fault path of every region go away.
- **5.2 I1 stops binding the raise** (question 2), and **an exception never crosses a host
  frame by a jump** (5.2 I3, B4), because it never jumps at all.
- **Not a reason:** the cost of one raise. With the same objects made and the cheap `longjmp`,
  the pending model takes 25 to 41 ns where the exception is caught in the raising frame and
  the jump model 46 to 62 ns; through ten frames 169 to 294 ns against 207 to 449 ns. The
  pending model is no slower, and neither figure matters beside the others here.

**What (b) costs, which (a) does not.**

- **The conversion.** Every place that raises changes from "does not return" to "returns a
  value nobody uses", and every caller of such a place, in the runtime too, must test: 110 to
  137 sites in 82 to 94 functions, and a few hundred calls inside the runtime (above). It
  reaches into the lowering, since some raising operations return a reference or are operators
  ("The forms" below). Under (a) none of that work exists. It is several tasks' worth, spread
  over files that tracks Q and C own, and with the containers' design open (SPEC 5) the part of it in `list.hpp`, `dict.hpp` and `str.hpp` is no longer a
  mechanical edit of Snakehead's headers but part of how the containers report a failure.
- **A test left out is silent in a release build** (the code runs on with the unused value),
  where a jump cannot be missed. Three rules bound it, and what a release build does beyond
  them is open point 8:
  1. **The test follows the operation before any use of its result** (question 6, rule 2),
     and where the operation yields a value, the unused value is the type's zero, never read
     before the test; where it yields a place (an element, a slot), the failure is a null
     pointer that the test itself reads.
  2. **Debug builds check it:** with `SNAKEHEAD_DEBUG` (the driver's default build), every
     operation that can raise and every function entry first check that nothing is pending and
     stop with the place if something is (`snakehead::detail::expect_clear()`), so a missing test
     fails at the next operation, in the test suites. Measured at 1 to 3 points on aobench and
     ops.
  3. **A runtime function that can raise says so** in its declaration (a `SNAKEHEAD_RAISES` marker
     that expands to nothing, and `[[nodiscard]]` where its result is the status), so that a
     review and a script can find callers that do not test.
- **Code size:** 30 to 40 bytes for each test that has an entry to add, +2 to +3 KB on aobench;
  a module with records to lose gets smaller (ops).

**The forms.** `snakehead::raised()` reads `context.raised`, as today. Where the operation's own
result can say it failed ("fused"), the test costs nothing measurable (0.46 against 0.46 ns);
where a flag is read after it, 0.2 to 0.5 ns.

```cpp
// x = xs[i] // d                              (line 13 of shapes.py, in area())
const snakehead::Int* t1 = xs.at(i);               // null: IndexError is pending
if (t1 == nullptr) [[unlikely]] {
    snakehead::tb_here(&fn_, 13);                  // this frame's traceback entry (question 3)
    return {};                                 // in a guard's body: return;
}
snakehead::Int x;
if (!snakehead::floordiv(*t1, d, x)) [[unlikely]] {   // ZeroDivisionError is pending
    snakehead::tb_here(&fn_, 13);
    return {};
}
```

The operations that return a reference or are operators today need a new spelling, which the
lowering (`lexpr.ml`, `lstmt.ml`) writes; this is part of the conversion, not of the runtime
alone:

- **A read of an element** (`list::operator[]`, the tuple's, `dict::operator[]`): a pointer to
  the element, null at a failure, read once into a value before anything else runs. No shared
  dummy element: a failed read must not hand out a place that can be written.
- **A store** (`xs[i] = v`, today `xs.store(i) = v`): an operation that takes the value,
  `xs.assign(i, v)`, with the check, the write barrier and the result in one; no reference
  leaves it.
- **`xs[i] += f()`** is a read, then `f()`, then a store, each with its own check, as CPython's
  `BINARY_SUBSCR` and `STORE_SUBSCR` are: the index is checked again at the store, and no
  pointer into the list is held across `f()` (which may grow or empty it). The same for
  `d[k] += f()`: a lookup, then a store.
- **`//`, `%`, `/`, `**`, the shifts** with an operand that is not a constant: functions whose
  result says whether they failed (`snakehead::mod(a, b, out)`), not `Int`'s operators; a constant
  divisor that is not zero keeps the operator, which then has no check to make.
- **A loop over a dict or a set that changed size:** the range-`for` stays; the iterator's
  `operator!=` leaves `RuntimeError` pending and ends the loop, and the lowering tests after
  the loop statement, with the `for`'s line.
- **Everything else, and every call:** the flag form.

**From today's code to (b)**, in three steps, with what each kind of recovery record does in
each:

1. **E1, the compiler unchanged.** The runtime gets the objects and the returning `raise`
   family. `fault()` and its family keep jumping, and now make the exception object (its class
   from the kind, its `args` from the text; `fault_key` passes the key itself, so that
   `e.args[0]` is the key and not its repr). **A cleanup record** (`try_finally`, `with_`, a
   region's) runs its cleanup and goes on outward with `refault()`, exactly as today: the
   unchanged compiler writes a test after a guard only where `Effects.stmt_raises` is not
   empty, so nothing may be left pending at one. **A host entry's record** ends the jump and
   returns the object. Nothing a program can do differs from today (the compiler still rejects
   `except KeyError`), which is what "the suites still pass with the compiler unchanged" needs.
2. **C1.** The lowering writes the test after every operation that can raise and after every
   guard, so a pending exception can now sit anywhere. From here on a cleanup record makes the
   jump the pending exception, runs its cleanup and returns, and `try_` holds a record too,
   where a jump becomes pending and the `except` clauses see it. The record in every `try` is
   the transition's cost (4.5 to 6 ns each), not the end state's.
3. **The conversion.** The jumping sites become returning ones, operation by operation, with
   the lowering's spelling where the form changes. When the last is gone the records leave
   `try_`, `try_finally`, `with_` and the regions, and `fault()` is deleted.

What waits for step 3: a traceback has the frames a jump skipped only once the sites that can
jump are converted, so E3's comparison of whole reports waits; a generator can hold an exception
at a `yield` in a `finally` only without `cleanup_on_fault`, so C3 waits. What does not: C1's
`except` clauses and C2's objects work in step 2, given step 1's `fault_key` and the other
sites whose `args` are not one `str` (there are few: `KeyError`'s key at four sites of
`dict.hpp`; the rest carry a text). has no task for step 3: see "What each task takes".

## 2. The exception object

**Options.** (a) Today's shape, widened: the kind and a text kept in the runtime context, and
the object made only where a handler binds it. (b) A heap object made at the raise, with
CPython's attributes as fields.

**Choice: (b).** `except E as e`, `raise ... from`, `__context__`, a traceback that grows as
the exception travels, and one object reaching several waiters (9.4 C6) all need an identity
from the first moment.

```cpp
struct Function {                 // a constant the compiler writes, one per user function
    const char* name;             // "area", "<module>", "<lambda>", "<genexpr>"
    const char* file;             // the Python file, as the program was built
    std::int32_t line;            // of the def
};

struct Traceback : Object {       // tb_next, tb_lineno; no tb_frame (4.2)
    Traceback* next;
    const Function* function;
    std::int32_t line;
};

struct BaseException : Object {
    tuple_of<Any> args;           // the constructor's arguments (BaseException.__new__)
    BaseException* cause;         // __cause__
    BaseException* context;       // __context__
    Traceback* traceback;         // __traceback__: the outermost entry, or null
    list<str> notes;              // __notes__: no object until add_note()
    bool suppress_context;        // set by `raise ... from`
};
```

- A class's own attributes are fields of its class (`StopIteration::value` and
  `SystemExit::code`, each an `Any`; `OSError`'s), and every built-in class is a C++ class with
  a descriptor, in CPython's hierarchy, so that `except LookupError` is today's `is_instance`.
  The exceptions that are Snakehead's own since (4.3's rows 7, 10 to 12, 14, 15, 20 to 23) are
  objects of CPython's classes with the texts 4.3 proposes: nothing sets them apart here.
- `str(e)` and `repr(e)` are computed from `args` by CPython's rules when asked for; no text
  is kept. A raise of the runtime therefore only makes `args`: `KeyError(key)` boxes the key
  (the key escapes, 5.1), `IndexError("list index out of range")` holds a `str`.
- **5.2 I1.** The raise does not jump, so it is ordinary code: `raise_key_error(key)` allocates
  the object, boxes the key, stores `args`, sets `__context__` and leaves it pending, and
  returns. The collector does not run inside a call (5.2 I2), so nothing made there can be
  reclaimed half-built. What I1 still constrains is a fatal error's jump, which can come out of
  any allocation: the raise path holds nothing with a destructor while it allocates (a message
  is a `snakehead::str` or a buffer on the stack, never a `std::string` live across `make`), as the
  runtime's own types already guarantee (5.2 A2). `fault_built`, which stages a `std::string`
  before the jump, goes away at step 3.
- **What a raise costs:** the object (six words of fields), its `args` cell, and one
  `Traceback` per frame passed: 25 to 35 ns natively, and 13 to 25 ns per frame (240 ns and 20
  ns per frame on WebAssembly without the JavaScript stack), measured with a stand-in (today's
  one-field exception and an entry of three words; the `args` cell is not in that number). A
  raise of the runtime whose `args` are constant may share one `args` cell made at first use.
  `@noalloc` is judged on paths that do not raise (4.5), so none of this breaks a claim.
- **The pending exception and the one being handled** are two fields of the runtime context:
  `raised` (pending, as today) and `handling` (what `sys.exception()` reads, what a bare
  `raise` raises again, and what a new raise takes as its `__context__`). A guard sets
  `handling` when a clause takes the exception or a `finally` or `__exit__` runs with one in
  flight, and puts the earlier value back when the clause ends; a generator or coroutine keeps
  its own across suspensions (4.2), as a field, swapped in and out at each resumption.
- **What the collector must see:** `raised`, `handling` and every shared `args` cell are roots
  of the runtime; a generator's `held` exceptions and its own `handling` are traced fields; an
  exception's `args`, `cause`, `context`, `traceback` and `notes`, and a `Traceback`'s `next`,
  are traced fields. An exception handed to a host (question 5) is a raw pointer, which the
  collector does not see on the host's stack (5.2 I2): a host that keeps it past its next
  collector step holds it in a `Handle`.
- **`raise()` sets the context as CPython does:** the new exception's `__context__` is
  `handling`, unless that is the exception itself, and a cycle the link would close is cut
  (`_PyErr_SetObject`'s rule).

## 3. How a traceback gets its frames

**Options.**

- **(a) A shadow stack:** every function pushes a record, and a raise reads the stack. It is
  the one way that works when a jump skips frames, and it would give a fatal error its frames
  too. It costs on every call whether anything is raised or not ("frames" against "count" on
  aobench: 4 to 18 points more natively), and the line store is a write no compiler can remove
  (any call might read it).
- **(b) Return addresses captured at the raise**, symbolised when the traceback is formatted:
  today's way for the one frame a fault reports. It costs nothing before a raise, but there is
  no return address on WebAssembly (today's stand-in, the JavaScript stack, costs 25,000 ns a
  raise and leaves the report to be rewritten outside the program, which
  `traceback.format_exc()` inside the program cannot do); the C++ compiler inlines user
  functions into each other, so frames are missing unless the debug information's inline
  records are walked; and without debug information there are no lines at all, where 4.2 makes
  the traceback a value a shipped game may read and log.
- **(c) An entry added as the exception passes each frame's test**, from constants in the
  generated code. It needs every frame left through a test, which is question 1's choice.

**Choice: (c).** The test after an operation or a call is where a frame learns an exception is
passing; there, on the cold path, `snakehead::tb_here(&fn_, line)` puts a new `Traceback` in front
of the exception's chain, exactly as CPython's `PyTraceBack_Here` does. The function's name,
its file and the line are constants the compiler writes, so the traceback is the same on every
toolchain and target, WebAssembly included, with or without debug information, and costs
nothing until something is raised.

**Where an entry is added** (CPython 3.14's behaviour, measured above):

- at the test after an operation or a call that left an exception pending: the line of that
  operation, in the frame that performed it;
- at a `raise X` and a `raise X from Y`: the line of the statement (so `raise e` in the frame
  that caught `e` gives that frame a second entry);
- **not** at a bare `raise`, in whatever function it stands;
- **not** at the test after a guard (`try_`, `with_`) for an exception that was already
  pending inside it: its frame's entry was added where it first appeared in the frame;
- by `with_` itself, with the line of the `with`, for an exception `__enter__` or `__exit__`
  raises; by the generator operations for what a resumed generator raises into its consumer;
  at the test after a loop over a dict or set that changed, with the `for`'s line;
- never in runtime code and never in a module of `stdlib/` (4.8: library frames do not
  appear): those are compiled without `Function` constants, and their tests only return.

A `RecursionError` is raised by the callee's entry before it has a frame, so its innermost
entry is the caller's, at the line of the call, as in CPython. The same object raised again at
another place (a task's exception at each of its waiters, 9.4 C6) gets the new frames in front
of the ones it has, as CPython's does.

**Lines and text.** The line is the Python line, known when the statement is lowered; no
source map is read to find it. The report (4.8) and the `traceback` module need the *text* of
the line: from the source map as today, or from the `.py` file beside the program as CPython's
`linecache` reads it; without either, the frames are printed without their source lines, which
is what 4.8 proposes for a build shipped without its map. What the source map and the
symbolisers remain for is the report of a fatal error (question 5).

**Consequences.** The checks need no longer be inlined to be located (`SNAKEHEAD_INLINE` on the
runtime's checks was for the return address), and merging the failure paths of two lines can
no longer mislabel them, since each passes its own constants: `-mllvm
-enable-tail-merge=false` and GCC's two flags are needed only for a fatal error's native
frames. A shipped binary contains its scripts' function names, file names and line numbers.

**Built (E3).** Two kinds of entries make an exception's traceback. The constant ones
are (c) above: `SNK_CHECK`, `SNK_RAISE` and `SNK_REQUIRE` add them with `tb_here(&fn_, line)`, in
framed functions and, since E3, in the generator machines too (`body_k`, `finally_k` and
`snk_h_step` have a `fn_` of the generator's name, and their unframed tests add the entry). A
fault, an operation's error that still jumps to its recovery record (4.7), leaves frames with
no test, so the jump records them as native entries: `unwind()` walks the stack from the
faulting frame up to the frame holding the record (`_Unwind_Backtrace` on Linux,
`RtlVirtualUnwind` on Windows: on the raise path only) and
keeps each return address in a `Traceback` entry (`pc`, the innermost marked `leg`). Nothing is
symbolised until a report is written: then each address becomes C++ frames (with their inline
frames: DbgHelp, or `llvm-symbolizer` once per object file), and the source map's frame records
(7.5: `f` for a function's braces, `c` for a generator machine's, `l` for a guard's lambda,
which belongs to the function around it) turn those into the program's frames, a function's
Python name, line and source text. The main guard's call is the `<module>` frame: `main()`
passes its line to `run_main`. The report (`format_exception_text`) is CPython's: the chain
from the first cause or context with its two sentences, `[Previous line repeated N more
times]` after three repeats, the last line and the notes; an unraisable exception's report is
CPython's too, without the chain or the notes. On WebAssembly the native leg is not walked: a jumped fault's
frames come from `snakehead run`'s rewrite, as before.

**Built (E3, part 2).** `e.__traceback__` (a `TracebackType | None`) is
`snakehead::exception_traceback_read`, `tb.tb_next` and `tb.tb_lineno` are `traceback_next` and
`traceback_lineno`; `tb_frame` and `tb_lasti` are rejected, `tb_next` cannot be assigned, and
`e.__traceback__ = tb` (of a name) is `with_traceback(tb)`. A script sees one entry per frame, as
CPython's: reading `__traceback__`, and handing it to an `__exit__` (`detail::call_exit`),
resolves the chain's native entries in place (`materialize` in `report.cpp`, the report's own
`resolve` telling which entry each frame came from), each becoming the constant entries of its
frames, the first in the entry itself and the others linked after it, so that an entry a script
or an `__exit__` already holds keeps its place. The other readers (`tb_next`, the traceback
module's helpers) do not resolve: they skip an entry with no frame of the program, so walking a
chain stays linear. A native entry whose addresses the symboliser could not answer is left as it
is (the report still resolves it, and a later read tries again). Resolving looks each address up
in a per-process cache of its located frames (the source-map section, function and lambda
records found by binary search over sorted records, `map_index`); an address the symboliser
failed on is not cached. A resolved frame's `Function` constant is made once per function (name,
file, def line) and kept for the process. Neither cache knows of a module unloaded or loaded
again at the same addresses (a later host-module reload would have to clear both), and the
`__str__` registry below is not unregistered at unload either. `materialize` changes the chain
when it is read, which is safe while one thread runs a script; shared heap two
threads reading one exception's traceback would race on it, and it will need a compare-and-swap
of each entry or a lock then. The raise and the quiet clause pay nothing for this: the walk at a
jump is part 1's, and nothing is resolved until a script reads the traceback (measured: below).
A class that defines `__str__` registers a call of it with the runtime beside its descriptor (a
`static const bool <class>_str_registered_ = snakehead::register_exception_str(...)` of internal
linkage, decls.ml, which `split.ml` keeps in the implementation unit; the registry is guarded by
a mutex; the C++ call is virtual for overrides below); a generic exception class's own `__str__`
or `__repr__` is rejected, as it has no one descriptor to register with. The text of an exception
held in another's args (`raise B(e)`) goes through the same registry. The report's last line, the
unraisable report and the `traceback` module use it (`exception_text`), run under an entry of its
own with the pending exception and the fault's state kept aside, and write CPython's
`<exception str() failed>` when it raises or is stopped (in a finalizer, BaseException's own
text). A fatal error inside it still stops the script: the traceback module's call stops again
at the innermost host entry after the state is restored (`exception_report_str`), and the report
of an uncaught exception writes the fatal error's message, then the report with `<exception str()
failed>`, and exits with status 1 (`tests/expect/memory/str_fatal_*`). The `traceback` module is
`stdlib/traceback.py` (Standard modules). On WebAssembly under node the jump walks V8's
JavaScript stack instead: its wasm offsets are the native entry's addresses, and
`llvm-symbolizer`, run by node, resolves them when the report or a script reads them. An
address counts from the start of the `.wasm` in the symboliser of Emscripten 7.0.5 and from its
code section in 4.0.9's (`--adjust-vma` gives that section's offset), and one read the wrong way
names another function's line: each run also asks for the address of the runtime's own call,
whose line it knows, and the way that finds it is kept. The release link stops at `-O1`, since
from `-O2` Binaryen rewrites the DWARF and loses the ranges of inlined functions (a function
named twice, a line of its region's start): aobench is about 5% slower for it, and a build with
`--no-debug` keeps `-O2`. That stack has no addresses to
compare with the record's, so the walk ends at the frame of a function holding a record (each
`SNAKEHEAD_NOINLINE`, a wasm function of its own) found by count: `Context::holders` counts the
holders' frames alive (`HolderFrame`; a finally or `__exit__` runs in its holder's frame after
the pop), a record keeps the count when it is pushed, and the frame holding it is the holder
past those entered since. Where the symboliser cannot run (a browser), `__traceback__` and the
module hold only the constant entries, and the report keeps its `in <function> (wasm offset
...)` line for `snakehead run` and `snakehead symbolize` to rewrite; a table from code offsets
to frames built with the web export could fill them in there (review, question B). Measured
(WSL, clang 21,
`--release`, 5 runs interleaved, against the code before): a `KeyError` taken by a quiet clause 188
to 237 ns before, 184 to 222 ns with this; by a clause with `as e`, 886 to 1293 ns and 862 to
989 ns; a raise whose clause reads `e.__traceback__.tb_lineno`, 2.9 to 3.5 us once the addresses
are cached. The first read in a process pays for the symboliser: 27 to 32 ms on Linux, where
`llvm-symbolizer` is started as a process for each batch of new addresses (on Windows, DbgHelp's
first `SymInitialize` and the loading of the program's PDB); each later read of new addresses
starts it again.

## 4. The depth count

4.3 counts one for each activation of a user function and each resumption of a generator or
coroutine, and raises `RecursionError` in the activation that would be the 1001st (the 201st on
WebAssembly, where V8's default stack sets the limit: `snakehead::default_depth_limit`).
Since 0.3 `sys.setrecursionlimit` sets the limit and the same test compares the stack pointer with the
thread's stack (`count_in()`, [recursion-limit.md](recursion-limit.md)).

**Options.** (a) A counter in the runtime context, incremented and tested at entry and
decremented at every exit, in every function (today's `recursion_guard`, which only functions
on a cycle have). (b) The height of the shadow stack of question 3 (a). (c) Counting only where
it can matter, by a rule of the specification (functions on a cycle, or all but leaves).
(d) Counting in every function as 4.3 says, but in a second copy of each function, entered
only when the first cannot prove the limit is out of reach.

**Choice: (a) as the meaning, with (d) as how the compiler pays for it.** (d) as ruled below
changes no behaviour, so it needs no word of the specification; after the measurements it is
no longer an optional extra but what makes question 1's choice cheap, so it belongs in the
plan (as its own step after C1, which can start with the plain count). It is a compiler pass
of its own, which emits two copies of each function that qualifies: open point 10.

```cpp
if (!snakehead::enter()) [[unlikely]]     // count_in(): nothing is counted, and
    return {};                        // RecursionError is pending; the caller's test adds
snakehead::activation depth_;             // its line. The destructor is --depth.
```

- **Its cost** is the "count" row: +3% to +12% on aobench natively, nothing on WebAssembly;
  +4% on nodes, +16% with clang on Linux; -2% to +8% on ops. And since any call may be the
  1001st activation, every user call needs a test after it, also a call of a function that
  raises nothing else; together they are the row "pending". Why the two together cost more
  than their sum is only partly explained (above).
- **(d):** a function *qualifies* when no cycle of the call graph and no call the compiler
  cannot resolve is reachable from it; it then has a nesting the compiler knows (`D`, the
  longest chain of activations below it). Entered from code that counts (or from the host),
  it tests `depth + D <= depth_limit` once, and then runs a copy that counts nothing and in
  which a call of another qualifying function has no test for `RecursionError`; otherwise it
  runs the counting copy. Only the first function of such a chain makes the compare.
- **A host call that may re-enter script code** (a `@reenters` function, a virtual host method)
  needs the true depth around it, and a copy that does not count does not know its own
  nesting: the same function is reached at different depths along different chains. The rule
  that keeps 4.3 exact: **a function with such a call qualifies only as the first function of
  a chain.** There its nesting is known (it is the activation the compare was made for), so it
  adds one to `depth` around the host call and takes it off after. For its callers it counts
  as a call the compiler cannot resolve, so they do not qualify and reach it from counting
  code. `update()` in nodes is that case: entered from the host, first of its chain, one
  compare, one store each way around `emit()`, which is what its row measures. The
  alternative, adding the upper bound `D` around the host call in any copy, would raise
  `RecursionError` in the re-entered code earlier than the 1001st activation, and would need
  4.3 reworded; it is not taken.
- **Measured:** the copy that does not count is +3% to +5% on aobench (pending: +15% to +22%)
  and -23% to -30% on ops natively; in nodes, where every `update()` makes the compare, -1%
  to +8%, and +10% with clang on Linux (pending: +2% to +11%, and +15%). **How much code
  qualifies** is counted above: all of the corpus, 88% of the functions of `tests/cases` with
  53% of the call sites free of count and test, and an unknown share of a game script, where
  it is expected to be lower. Where a function does not qualify it pays the row "pending".
  **Not measured:** the counting copy and the compare in a program that recurses; the code
  size of two copies (the copy that does not count is smaller than "pending": +0.6 to +1.2 KB
  on aobench against +2.1 to +3.0).
- **It shares no frame record**, because question 3 needs none. Had (a) of question 3 been
  taken, the count would be the stack's height and free; the records cost more than the count
  saves.
- **`activation` has a destructor** (5.2 I1 names it already). No exception skips it, since
  none jumps; a fatal error's jump does, and the host entry that catches it puts the depth
  back from its record, as a recovery record does today.
- **The interrupt check at a function's entry (4.6)** can ride on the compare where there is
  one: in a counting copy and at the first function of a chain, a request sets `depth_limit`
  to 0, and the slow path tells the two apart and puts the limit back. A copy that does not
  count has no compare at its entry and so no check there; it is a chain without a cycle, so
  it ends or reaches a loop's back edge, which needs a test of its own in every copy. Where
  the interrupt arrives is a listed difference (8.1 item 7), so C8 may use this. Built (C8): every function counts (no copies yet), so its entry tests the shared flag
  beside the depth in the same unlikely branch (`enter_and_poll`) instead: the limit is per
  thread and a request comes from another thread or a signal handler, which cannot reach it.

## 5. Fatal errors

**One entry:** `[[noreturn]] SNAKEHEAD_COLD void snakehead::fatal(Fatal kind, const char* text)`, with
`enum class Fatal { none, memory = 1, native_stack = 2, host_contract = 3, value = 4 }`. It
replaces `std::abort()` in `unwind()` ("a fault crossed a host function"), `gc_failed`,
`host_allocated`, `finalizer_misuse`, `object_layout_fatal` and the rest. Since the later
decisions, `value` is left with the reflective rows 17 and 18 of 4.3's table (the nan
sort was the other, until CPython's sort was ported: `listsort.hpp`); every other row is an exception.

What it does, in order:

1. Records the kind in the runtime context (`stopped`). While it is set, every host entry
   returns "stopped" at once without running script code (4.4: the host does not go on with
   the same script state), and no generator is closed (5.2 A8).
2. Flushes stdout and writes the report (4.8): `Fatal error: <the kind's sentence>`, the text,
   and the Python lines of the native stack as far as the build can name them (below).
3. **Stand-alone** (under `run_main`, no host function under way): `std::_Exit(1)` for every
   kind, the status of an uncaught exception (the decision, in
   place of 120 + kind: the report tells the two apart). No `finally`, no `__exit__`,
   no close of a generator, no static destructor, no `atexit` function runs; stderr is flushed
   first.
4. **Under a host:** `longjmp` to the innermost host entry's record, which puts back the depth
   and the count of entries under way and returns "stopped". This is the one `longjmp` left, and
   it happens once per fatal error, so its cost on Windows (800 ns or more with the C runtime's
   default `setjmp`, above) does not matter in the end state; only the transition, where
   exceptions still jump, pays it. A host function that called that
   entry returns to script code, where `host_returned()` sees `stopped` and jumps on to the next
   entry out; no host frame is ever jumped over (5.2 I3).
5. **With a host function's frames between the stop and the nearest entry** (a host function
   that does not re-enter and called a runtime operation that ran out of memory, 5.2 B15):
   there is no jump that I3 allows, so the process ends with the kind's status, as today's
   `abort()` ends it.

**What the host entry returns:**

```cpp
struct Outcome {
    BaseException* raised = nullptr;   // an exception left the script code; no longer pending
    Fatal stopped = Fatal::none;       // a fatal error: rebuild the state or exit
    explicit operator bool() const { return raised == nullptr && stopped == Fatal::none; }
};
template <class F> Outcome enter(F&& f);                       // guarded_call's successor
template <class B, class E> Fatal enter_each(std::int64_t n, B&& body, E&& on_raised);
```

- **`enter()` pushes a record**, as `guarded_call` does today, because a fatal error must have
  somewhere to land without crossing the host's frames: 4.5 to 5 ns a call. It is what a host
  function that re-enters script code uses, and a host that calls `update()` object by object.
- **`enter_each`** is `guarded_loop`'s successor: one record for the batch, and
  `on_raised(i, e)` for each element that left an exception, after which the loop goes on.
  Inside it an element costs the count of entries and a test, 1 to 2 ns: this, and not
  `enter()` alone, is the measured "entry that pushes no record".
- The exception object replaces `fault_name()` and `entry_uncaught()`; the host formats it
  with the report's formatter (4.8) or raises it in the script frame that called it (5.2 B4,
  B5), and keeps it in a `Handle` if it outlives the host's next collector step (question 2).
- `snakehead/host.h` gives the same in C: the outcome, and (as built by H1) `snakehead_host_fault(class_name,
  text, size)`, widened to every built-in class, and `snakehead_host_raise(exception)` for an
  object (the names planned here were `snakehead_host_raise` and `snakehead_host_raise_object`;
  the existing entry kept its name, so hosts did not change). They leave the exception pending;
  the test after the host call in generated code adds the caller's entry and goes on as after
  any call.
- **`snakehead::restart()`**, which the host calls at script depth 0 after it dropped what it
  throws away: it clears `stopped`, `raised`, `handling`, the depth and the count of entries.
  It touches neither the heap nor any module's globals. Whether a host may go on with the
  modules' state as the fatal error left it, or must make them anew, 4.4 does not say (open point 9).

**A raise where nothing can test.** Under the pending model a raise is only as good as the
test after it, and host C++ has none. The rule: `raise()` is `fatal(host_contract)` when no
host entry is under way (script depth 0: the host itself called a raising operation), and
when a host function called through `host_call` is the innermost thing running (the count of
host calls differs from the innermost entry's, where `unwind()` checks it today). One case
escapes it: a virtual method of a host class is called through `host_method_virtual`, which
is not counted, because a script override may be what runs (5.2 B18). If the host's own
implementation calls a raising operation there, the exception stays pending, the host code
runs on with the unused value, and the generated test after the call raises it at the call's
line: it is not lost, but the host ran on. Debug builds catch it (`expect_clear()` in the next
operation). The sound cure is not a count but the containers' own interface: with `dict`,
`set`, `list` and `str` usable by a host (SPEC 5), the operations they offer a host's own C++ should
be the ones that report a failure in their result and never raise (the fused forms above are
exactly that), with Snakehead's layer turning a miss into the exception; then host code has no
raising operation to call. That is for the containers' design (Q0), not decided here.

**The frames of a fatal report.** A fatal error passes no frame, so question 3 gives it
nothing. Its report takes its lines from the native stack, with today's code: the return
addresses (the system's stack walk on Windows and Linux, the JavaScript stack on WebAssembly),
the symboliser, then the source map. That names every user frame only in a build with debug
information, and on WebAssembly only after `snakehead run` or `snakehead symbolize` rewrote it. (Open
point 1.)

**Native stack exhaustion is not designed here**: it was not
prototyped, and 4.3's sentence "the runtime has native stack for that depth on every target"
may not be keepable, since a frame's size is the C++ compiler's choice, grows with the objects
the escape analysis puts in it (5.1), and under a host the stack is the host's thread. What
was measured: comparing the stack address at every entry costs 4 points on aobench on top of
"pending" (clang 18, Windows). What is done today: a stand-alone Windows executable reserves 8 MiB of
stack, as Linux gives its main thread, since the linkers' 1 MiB did not hold 1000 activations of
an MSVC dev build ("Build profiles").

## 6. The order of checks against the C++ compiler

**What can go wrong.** C++ fixes the order of statements and leaves much inside one open: the
operands of most operators and the arguments of a call. It is not hypothetical: of two failing
arguments, MSVC, clang on Windows and g++ fail the right one first, clang on Linux and em++
the left one. Second, a C++ compiler may assume undefined behaviour does not happen, so code
that uses a failed operation's unused value before its test (a null dereferenced) could have
the failure reasoned away. Across statements the compiler must keep observable order: a
raise is a call that writes the runtime context, and it cannot be moved over another call or
merged with one that passes other arguments.

**The rules for generated code.**

1. **One operation that can raise per C++ statement.** Every operation whose raise set is not
   empty is evaluated into a temporary by a statement of its own, in Python's order, followed
   by its test. The lowering already does this for calls that raise and for operands with
   effects (`Lexpr`, `Temps`, `seq`); "can raise" becomes one more reason, with the same
   machinery. No two such operations ever share a full expression, so there is nothing left
   for the C++ compiler to order.
2. **The test dominates every use** of the operation's result: nothing reads the unused value
   of a failed operation, and a null place is read by nothing but its test.
3. **Operands are evaluated before the operation's own check, in Python's order, and a store
   checks again:** `xs[i] = f()` evaluates `f()`, then `xs`, then `i`, then checks the index;
   `xs[i] += f()` reads `xs[i]` (and checks), then runs `f()`, then stores with a second check
   of the index, holding no pointer into the list in between; `a.m(g())` evaluates `a`, then
   `g()`, then enters `m`, whose depth check comes last. `aug_reorder` and the `order` lists of
   calls hold the first halves of these today.
4. **The compiler may leave a check out, never move one** (4.1). Leaving out is what
   `Analysis.verdicts` (an index under a proven bound), the `raw` counters of `range()` and a
   second read of a field whose set bit was just tested do. Hoisting a check out of a loop,
   testing two indexes with one compare, or doing a later statement's check first are not
   allowed, however cheap.
5. **Inside the runtime,** an operation with several checks makes them as statements in
   CPython's order (the step of a slice before its length, the base of `int(s, base)` before
   the digits), and calls a user method (`__eq__`, `__hash__`, `__lt__`, `key=`) as a
   statement followed by its test (4.2): any of them can raise, if only `RecursionError`.
   Measured in a loop: 0.05 to 0.5 ns more per element.
6. **Flags stay as they are:** `-ffp-contract=off` and `/fp:precise`, no `-ffast-math`.

**The checks this covers** (each is a place where a program that catches the exception sees
which came first): indexing and slicing with their stores; dict and set lookups, `pop`,
`popitem`, `remove`; `/`, `//`, `%`, `divmod`, `**`, shifts; the conversions `int()`,
`float()`, `chr()`, `ord()` and a store into a fixed-width type; a field read through a set
bit; a read of a narrowed field, `Any` or union member, and an overload's result (4.3, rows 10
to 12: `TypeError`, `AttributeError`); a nan as a key or hashed (row 7); the count of an
unpacking; the step of a loop over a dict or set that changed (after the loop statement,
question 1); `next()`, `send()`, `throw()`, `close()`; `assert`; the entry of every user
function (the depth); the size checks of 4.3 (`OverflowError`, `MemoryError`). The interrupt
check of 4.6 is ordered only against itself: where it is delivered is a listed difference.

**How it is kept true:** `tests/cases/fault_order.py` grows into a set of cases that catch the
exception and print which one it was (two failing operands, a failing operand and a failing
operation, an augmented assignment whose value empties the list, arguments against the
callee), compared with CPython on every toolchain, since the toolchains differ exactly here.

**Not verified:** that today's lowering never hoists or merges a check. The cases above
(`Analysis.verdicts`, `raw`, set bits) leave checks out; `cpp_shape.ml` and `lexpr.ml` were not
audited line by line for a moved one. C1 does that audit.

## 7. The spelling of a test

**[Decided]** (the macros, in the return form, with the prefix `SNK_` and a
test on a line of its own; points 12 to 14 below). The section was added after the reviews
above, which did not see it. It changes no choice of questions 1 to 6: the same operations, the
same tests, in the same order. It changes how a test is written in the generated C++.

**What it answers.** "The forms" (question 1) writes each test as four lines, so
`x = xs[i] // d` becomes ten lines of C++, eight of them the two tests. Every statement that can
raise grows the same way, and the generated code is meant to be read (SPEC.md 1). Here a test
is **one line, a macro**, and the function says once what a failed test returns:

```cpp
// L11: def area(xs: list[int], i: int, d: int) -> int:
snakehead::Int area(const snakehead::list<snakehead::Int>& xs, snakehead::Int i, snakehead::Int d)
{
    static constexpr snakehead::Function fn_{"area", "shapes.py", 11};
    SNK_FRAME(snakehead::Int);
    SNK_ENTER();                                        // the depth (question 4)
    // x = xs[i] // d
    const snakehead::Int* t1 = xs.at(i);
    SNK_REQUIRE(t1 != nullptr, 13);                     // IndexError is pending
    snakehead::Int x;
    SNK_REQUIRE(snakehead::floordiv(*t1, d, x), 13);    // ZeroDivisionError is pending
    snakehead::Int y = scale(x);
    SNK_CHECK(14);
    return y;
}
```

**The macros.** Seven, with fixed meanings; the lowering writes nothing else for a test, the
test at a function's entry included.

| Macro | Where the lowering writes it | Expands to |
|---|---|---|
| `SNK_FRAME(T)` | once, at the top of a user function's body, or of a guard's lambda in one, that has a test, after its `fn_`; `T` is its return type (`void` for a lambda) | `using snk_ret_ = T; [[maybe_unused]] static constexpr const snakehead::Function* snk_fn_ = &fn_;` |
| `SNK_LIB_FRAME(T)` | the same, in a module of `stdlib/` and in runtime code, which have no `fn_` | the same with `snk_fn_ = nullptr` (also `[[maybe_unused]]`) |
| `SNK_ENTER()` | right under `SNK_FRAME`, in a function that counts its depth (question 4); not in a lambda, not in the copy of (d) that does not count | `if (!snakehead::enter()) [[unlikely]] return snk_ret_(); snakehead::activation depth_` |
| `SNK_CHECK(line)` | after a call, and after an operation whose failure only the flag shows (the flag form) | `if (snakehead::raised()) [[unlikely]] { SNK_HERE_(line); return snk_ret_(); }` |
| `SNK_REQUIRE(ok, line)` | after an operation whose own result says it failed (the fused form): a null place, a false status | the same with `!(ok)` as the condition |
| `SNK_PASS` | where question 3 adds no entry: after a guard for an exception already pending inside it, after a bare `raise` | `if (snakehead::raised()) [[unlikely]] return snk_ret_();` |
| `SNK_RAISE(object, line)` | a `raise X` and a `raise X from Y`, after the object is made | `snakehead::raise(object); SNK_HERE_(line); return snk_ret_();` |

The exit of a failed test is `return snk_ret_();`, with `snk_ret_` the alias of the frame
(`return void();` is valid C++, so one spelling serves a function and a lambda). The depth
stays as question 4 has it: `activation` is a local whose destructor takes the count back, so
no exit has more to do than return. The line is the Python line, the constant of question 3.

- **The entry test is a macro of its own**, not part of `SNK_FRAME`: a guard's lambda and the
  copy of (d) that does not count have a frame and no entry test, so one macro would need two
  variants anyway, and a line of its own keeps the count visible in the text, where (d)'s
  audit reads it. It adds no traceback entry: a `RecursionError` gets its innermost entry at
  the caller's test (question 3).
- **The traceback entry is decided per function, not per translation unit.** `SNK_HERE_(line)`
  (internal to the header) is
  `if constexpr (snk_named_) snakehead::tb_here(snk_fn_, line);`. A library frame
  then compiles to a plain return (question 3: library frames do not appear), and the text of
  library code has the same shape as user code. A define set per translation unit would not
  work in the header form (SPEC.md 7.3): the inline bodies of `stdlib/` headers are included
  into user translation units, so the define would either leak into them or be missing for
  them. This is valid C++20: the address of an object of static storage duration (a
  function-local `static constexpr` such as `fn_`, or one at namespace scope) is a constant
  expression and is never null, so `&fn_ != nullptr` is a constant `true`; `snk_fn_` is itself
  `static`, so a guard's lambda reads it without a capture, as it reads the enclosing
  function's `fn_`. The branch that `if constexpr` discards outside a template is still
  checked, which it passes, since `tb_here` takes a pointer. Not built in the prototype
  below.
- **Where they are defined:** a header of macros only, `snakehead/check.hpp` (runtime C++
  headers are `.hpp`; `.h` is the C API of `host.h`). A macro does not cross a module boundary,
  so a generated module includes it in its global module fragment, beside the standard headers
  it already includes there; the header form includes it directly.
- **The prefix is `SNK_`**, not the runtime's `SNAKEHEAD_`: these names stand on every second
  line of a function that can raise, and `snk` is already Snakehead's short form in file names
  (`.snkmap`, `.snkstub`, `.snki`). Open point 13.
- **A test is a line of its own, directly under its operation** (rule 2 of question 6: it
  dominates every use). Open point 14 has the other layout.
- **What the macros do not hide:** the operation, its temporary, the guards and the order
  (question 6, rule 1) stay as written C++. A macro hides only the failure path, which is the
  same few statements everywhere.
- **Rule 3 of "a test left out"** (question 1) gets easier to check by script: in generated
  text, a call of a `SNAKEHEAD_RAISES` function is followed by a line that starts with `SNK_`.

**Two forms were built: with a `return`, and with a `goto`.** A `goto` is allowed in
generated code where a macro wraps it (SPEC.md 4.7 has "no `goto`" as decided),
so both were tried. The `goto` form has the same four test macros, which jump to one exit, and
instead of `SNK_FRAME` it brackets the body: `SNK_BEGIN` opens a block and `SNK_END(T)` closes
it and writes the exit (`} return T(); snk_fail_: return T();`). The block is needed because
C++ rejects a jump past the initialisation of a local that is still in scope at the label.

| | return form (`SNK_FRAME`) | goto form (`SNK_BEGIN` / `SNK_END`) |
|---|---|---|
| lines added to a function that has a test | 1 | 2, and the whole body one level deeper |
| SPEC.md 4.7 | unchanged | "no `goto`" becomes "no `goto` but the test macros'" |
| warnings (clang and g++ `-Wall -Wextra -Wpedantic`, MSVC `/W4`) | none | none with clang and g++; MSVC `/W4` gives C4702 (unreachable code) for the first `return T()` of a function whose every path returns; none at the driver's `/W3` |
| code size, clang 18 (Windows) | 1130 | 1181 |
| code size, clang 21 (Linux) | 1352 | 1375 |
| code size, g++ 15 | 1449 | 1445 |
| code size, MSVC 19.43 | 1197 | 1070 |

Code size is the bytes of code in the object file of a toy (three functions, 24 tests) at
`-O2` or `/O2`. The toy counted each frame with an explicit `++depth` at entry and a `leave()`
before each exit, not with question 4's `activation`, so the numbers are for that shape. In the
same shape, the tests written out as question 1 has them gave the return form's numbers, so the
macros themselves add nothing there. The toy was not rebuilt with `activation`.
A mock of the runtime's pending model with four functions written in each form (a fused test,
a flag test in a loop, a `try_` whose body is a lambda, a `switch` as a generator's resume has,
a `raise`) prints the same traceback entries and leaves the same depth with clang 18 on
Windows, MSVC 19.43, and clang 21 and g++ 15 under WSL. The sources are attached to the pull
request that added this section.

**Choice: the return form**. The `goto` form buys one thing,
a single exit per function, and nothing measured needs one: the compilers merge the exits of
the return form themselves (g++ to the same size, clang to a smaller one), and the form costs a
level of indentation in every function that can raise and a change to a decided line of the
specification. MSVC is the exception (127 bytes less with the `goto`, about 5 bytes a test).
The `goto` form stays the fallback if a frame's exit ever has more to do than return, which
question 4's `activation` keeps from happening for the depth; changing form then is a change of
the header and of two lines per function, not of the tests.

**What this does not settle, and was not measured.**

- The toy and the mock are not the corpus: the prototypes of "What was measured" (aobench, ops,
  nodes) were not rebuilt with the macros, so "no cost" is shown for code size on the toy only,
  and whether either form changes what the C++ compilers inline (the `Vec.normalized()` case of
  "What was measured") is not known.
- Stepping through a test in a debugger, and how `clang-format` lays the macros out, were not
  tried.
- The debug check of question 1 (`expect_clear()` before every operation that can raise) is a
  statement before the operation, not part of its test; it is not in these macros.

## 8. Interrupt checks (4.6; built: C8)

- **Where:** the entry of every function or method that counts its depth and is on a cycle of
  calls (`Effects.polls_at_entry_*`: `SNK_ENTER_POLL`, whose test is
  `snakehead::enter_and_poll()`), and the back edge of every loop of a function that counts,
  comprehensions' included. Code that runs without end loops or recurses, so these bound the
  time between two safe points: a chain of calls without a cycle ends or reaches a loop (the
  note on counting copies above makes the same argument). Polling every entry cost +28% on
  aobench (an inlined vector method's entry in its hot loop). Library code that counts nothing
  (stdlib/, but for a function on a cycle) polls nowhere. A generator's resumption is not a
  safe point (its loops are).
- **How a loop polls:**
  - A loop over a range with no `break` leaving it, outside a generator's machine, is
    **strip-mined** (`lfor_range`): an outer loop with `SNK_SAFEPOINT(line)` takes the next
    block of at most `snakehead::poll_block_steps` (4096) steps, and an inner loop without a
    test runs it, which the C++ compiler unrolls, vectorises or folds as it would the loop
    without one. The block's end comes from `snakehead::range_block_end(i, stop, step)`
    (compared on 64 unsigned bits, no overflow), or, for a loop counted down on its trip count
    (`reversed(range(...))`), from `range_block_steps(left)`. A `return`, a `continue` and a
    test's return need nothing; a `break` would have to leave both loops, and a generator would
    keep the block's end across a yield, so those keep the per-iteration test. 4096: the test is
    under 0.03% of the cheapest body, every unroll and vector width fits a block, and the time
    between two safe points stays 4096 bodies.
  - Every other loop (`while`, a loop over a list, a dict, a generator, a range with a `break`)
    tests at the top of its body (`SNK_SAFEPOINT(line)`; in a generator's machine, which has no
    frame, `if (!SNK_POLL())` and the generator's exit), so that `continue` needs nothing.
  - A **leaf range** does not poll: constant bounds of at most 4096 steps, and a body that runs
    no loop and calls none of the program's functions or methods nor a function value
    (`Effects.leaf_body`). Its whole run is at most 4096 bodies of bounded time. A built-in that
    calls back into the program (a `key=`, a `__repr__`) is not counted: the code it runs polls
    in its own loops and recursions. Any other constant range polls once per block, so a short
    one polls once, at its first step.
- **The analyses:** `Effects.polling_loops` (the polling loop statements, by id) is filled
  before the raise sets; such a loop may raise `KeyboardInterrupt`, and so does a function
  whose entry polls (beside `RecursionError`), whatever the kind of build (4.5, 4.6).
  `@noraise` and `--effects` leave it out as they leave `RecursionError` out (4.5: "judged on
  the shipping build's shape"). The lowering reads `Effects.polls`, so a loop has a safe point
  exactly when its raise set says so.
- **The runtime** (`snakehead/interrupt.hpp`, `src/interrupt.cpp`; not errors.hpp): one
  `std::atomic<std::uint32_t>` shared by every thread (always lock-free: a `static_assert`), 0
  when there is nothing to do. A safe point is a relaxed load and a branch predicted not
  taken; the rest is `safepoint_slow()`, out of line: the first safe point of a thread that
  takes requests to clear the request bit raises `KeyboardInterrupt()` (no args, as CPython's
  handler), first raised at the safe point's place (its caller's return address), so the report
  of an uncaught one names a line of the program. `request_interrupt()` is one `fetch_or`,
  async-signal-safe. `interrupt_pending()` reads the bit.
- **Which thread takes it:** as CPython delivers a signal to its main thread only, every thread
  but a job's worker (jobs.cpp calls `set_takes_interrupts(false)` on its workers): the thread
  of `run_main`, or a host's threads that enter script code. A worker passes its safe points
  (through the slow path while a request waits) and leaves the request to the main thread. So a
  job that loops while the main thread waits in its `result()` is not interrupted by the first
  Ctrl+C; the second ends the process (below). A job run on the caller's thread (no workers, or
  `result()` of one no worker took) is the caller's code and takes it.
- **The poll callback:** `set_interrupt_poll(fn, data, every)` sets it and a second bit. Only
  the thread that set it polls, once in `every` of its safe points (default 1024). While it is
  set, every safe point of every thread takes the slow path (a call, a thread-local count, a
  compare: a few nanoseconds, per block of a strip-mined loop or per iteration of another), so
  a host that can watch from a thread of its own and call `request_interrupt()` keeps the fast
  path; a host that sets none pays nothing.
- **Stand-alone** (`run_main`): a SIGINT handler (`sigaction`, `SA_RESTART`: a system call it
  interrupts is restarted, so `time.sleep` and `input()` finish first) or, on Windows, a
  console control handler for Ctrl+C (`SetConsoleCtrlHandler`; Ctrl+Break and closing keep
  their default), each doing one `fetch_or`; none on WebAssembly. **A second Ctrl+C** while the
  first still waits for a safe point (the program is blocked in `input()`, a sleep, a C
  function, `result()`, a deadlock) ends the process: SIGINT's default action (`signal(SIGINT,
  SIG_DFL); raise(SIGINT)`, async-signal-safe), on Windows the handler's FALSE (the default
  handler ends it). After an uncaught `KeyboardInterrupt` (the report, then the closes of 5.2
  A8) the program ends as CPython's does: killed by SIGINT with its default action;
  `STATUS_CONTROL_C_EXIT` on Windows; 130 on WebAssembly. `snakehead run` ignores SIGINT while
  the program runs (on Windows the C runtime's SIGINT, which takes the console's Ctrl+C), so a
  Ctrl+C at the terminal reaches the program alone, which reports and ends; it gives 130 for a
  program SIGINT ended.
- **Methods the runtime calls** (`__eq__`, `__hash__`, `__repr__`, `__str__`, `__lt__`, ...,
  `runtime_called` in decls.ml): one on a cycle of calls polls at its entry, and a
  `KeyboardInterrupt` pending where it returns into the runtime takes the transitional path
  of those methods until Q1 (`onward_if_raised`: it goes on as a fault to the innermost guard,
  skipping the runtime frames' destructors), as any exception they raise does today.
- **The kinds of build:** the generated C++ is the same; `snakehead build --shipping` (and
  `run`; only under a host: `build(main=...)` or `build(runner=...)`; refused on `check` and
  `cpp`) compiles every unit it compiles for the program (its modules, the host's sources and
  main) with `SNAKEHEAD_NO_INTERRUPT_CHECKS`, which turns `SNK_ENTER_POLL` into `SNK_ENTER`
  (the depth alone) and `SNK_POLL()` into `true`, in a build directory of its own
  (`<toolchain>-<profile>-shipping`). The runtime is the same in every kind (nothing of it
  reads the macro).
- **Not built:** `terminate_script()` (4.6, proposed: it needs a fatal stop "by the host",
  which is 4.4 and 4.8's report, track R); a `time.sleep` cut short by Ctrl+C (CPython's sleep
  returns early and raises; here the sleep finishes, then the next safe point raises).
- **Cost** (release, clang 21, Linux, median of 5 against the base, the machine shared): aobench
  +1%; a tight range loop of arithmetic with a dependency +0.3%; a range loop of calls to an
  inlined function +8%; a nest of range loops clang folds to a closed form stays folded (2 ms);
  recursive fib +6% (the entry's poll); a nest of `while` loops clang folded loses the fold
  (2 ms to 330 ms: `while` keeps the per-iteration test).

## Tasks, jobs and asyncio: what they need of this

**[Proposed]** (added after the reviews, which did not see it; nothing was built or
measured for it.) Two questions: does a pending exception kept in the thread's
context get in the way of a host's task system, and can the design be one that does not hold back an
asyncio implementation later. Read for it: SPEC.md 4.2, 5.3 and 9.4. No choice
of questions 1 to 7 changes; three rules are made explicit, and three points are left open.
Point 15 was decided. Points 16 and 17 are deferred: asyncio comes later.

**The pending exception is the thread's, and it never survives a suspension.** `raised` is one
field of the per-thread context (question 2), and any number of tasks, generators and
coroutines of a thread share it. That is sound because of an invariant the questions above
imply and nowhere state:

- **At every suspension, and when a resumption starts (before any `throw_into`), `raised` is
  null.** A resumption that delivers an exception (a cancellation, or `raise(e)` at a waiter's
  suspension, SPEC.md 9.4 C6) makes it pending only after that point. A raise leaves the frames
  of the running task through their tests until something takes it: a clause, or whatever
  resumed the task, which stores the object as the task's result. An exception in flight
  across a suspension (a `yield` or an `await` inside a `finally`, an `__aexit__` that awaits)
  is not pending: it is in the generator's `held` field (C3), and becomes pending again when
  the `finally` ends. `handling` is the other half: each generator and coroutine keeps its own
  and swaps it at each resumption (question 2).
- **Debug builds check it** where they check the rest: `expect_clear()` at a suspension, and
  at a resumption before the exception it delivers is thrown in, so a path that suspends with
  something pending stops in the test suites.
- Since the collector runs at script depth 0 on the main heap and at a worker task's own
  `await`s, `raised` is null whenever a collector looks; it stays a root (question 2)
  because a close (G1) runs script code in an entry of its own.

**Jobs and worker tasks.** The context is per thread, and a job enters the runtime with its own
heap as the current one. So a worker's `raised`, `handling` and depth are its own, and a job
runs on one thread from its entry to its end: nothing here needs a lock or an atomic, and the
test stays a load of a thread-local.

- **A job is entered through `enter()`** (question 5) like any script code the host runs, and
  what it leaves is the `Outcome`'s exception.
- **What crosses to the waiter is decided only in part.** The job model (SPEC.md 5.3) has: "same type,
  `args` copied when sendable, else their `repr()`". The object itself does not cross (a job
  has a heap of its own), so identity is lost at that boundary, and that rule says nothing of the
  traceback, the notes, the cause and the context. Decided
  (point 15): the traceback entries and the notes are copied too, and the cause and the
  context are converted by the same rule.
- **A kernel over `SoA[T]`** has its rule already: the first block in block order
  with a violation is replayed row by row and raises, the same exception at the same row for
  any number of threads. Where the replay runs is the job runtime's to say; if on a worker,
  the exception crosses as any job's.
- **The depth count** of a job starts at the worker's own count, which is 0 at a job's entry.
  A job's 1001st activation is then counted from the job, not from the frame that submitted
  it; under CPython a thread has its own recursion depth too.
- **A worker task need not stay on one worker.** Whether a worker task resumes on the worker
  it started on is not fixed. Nothing here needs that: by rule 1
  below nothing is pending at a suspension, `handling` is the coroutine's own and swapped in at
  each resumption, and a suspension ends the activations of the step, so a resumption counts
  from the depth of the thread that runs it. A worker task may move between workers at its
  `await`s; its heap moving with it is the job runtime's matter, not this note's.
- Worker tasks are not built, so none of this can be tested today.

**asyncio.** SPEC.md does not have it (3.4's allowlist stops at `contextlib` and `traceback`),
and nothing here plans it; asyncio comes later. What
follows is what an asyncio written in Snakehead, or a host's task system taking its shape,
needs of exceptions, and where each stands:

| What asyncio needs | What gives it | State |
|---|---|---|
| A future keeps an exception and raises **the same object** at each awaiter, the traceback growing at each | the heap object of question 2; `raise(e)` at the waiter's suspension adds the waiter's frames in front (C4, SPEC.md 4.2 for tasks) | in the plan |
| Cancellation: an exception thrown **into** a suspended coroutine at its `await`, which may catch it, clean up, raise it again or swallow it | `throw_into(g, e)`, which C7 needs for `@contextmanager`; the class under `BaseException` (4.2) | in the plan for generators; the same entry serves a coroutine |
| `await` inside `finally` and inside `__aexit__` with an exception in flight (`asyncio.timeout()`, `asyncio.TaskGroup`) | the `held` field (C3). The jump model could not suspend there at all (question 1) | in the plan |
| `sys.exception()` and a bare `raise` per task | each coroutine's own `handling` (C4) | in the plan |
| The loop catches everything a callback raises and lets `SystemExit` and `KeyboardInterrupt` through | CPython's hierarchy (E1), `except BaseException` | in the plan |
| "Task exception was never retrieved": a report of an exception that is **not pending**, from a finalizer | the report's formatter takes an object (E3; G1 uses it for "Exception ignored") | rule 3 below |
| A coroutine's return value | `StopIteration.value` (4.2) | rule 2 below |
| `ExceptionGroup` and `except*` (`asyncio.TaskGroup`, since 3.11) | decided "later; rejected until then" (4.2). Nothing of the pending model stands in the way: a group is an object with a tuple of exceptions, and `except*` is one more kind of clause of `try_` that splits the pending object and leaves the rest pending | deferred: point 17 |
| An exception from `run_in_executor` / `to_thread` is the same object in the awaiting task | that is a job (SPEC.md 5.3), and the object does not cross; its type, `args`, traceback and notes do (point 15, decided) | a difference from CPython |

The rules this makes explicit, for E1, C3 and C4 to keep:

1. **Nothing is pending across a suspension** (the invariant above), checked in debug builds
   at the suspension and at the start of the resumption, before any `throw_into`.
2. **A resumption reports how it ended in its result, not by an object.** A generator's or
   coroutine's step ends in one of three ways: it yielded, it returned, it raised. Today's
   `next(out)` says the first two by its `bool`. That shape stays: the `StopIteration` object
   is made only where code can observe it (a `next(g)` without a default, a user `__next__`,
   an explicit `raise`), never for a `for`, a `yield from` or an `await` that consume it. An
   event loop resumes a coroutine once per wakeup, and an allocation per completed `await`
   would be a cost every asyncio program pays.
3. **The report's formatter and the `traceback` module take any exception object,** pending or
   not, on any thread whose heap holds it.

What was not looked at: `contextvars` (not a matter of exceptions), how deep a chain of
`await`s counts against the depth of question 4, and asyncio's own API surface.

## What each task takes

Files as gives them.

- **E1** (`errors.hpp`, `errors.cpp`, `host.h`, `check.hpp`): `Function`, `Traceback` and
  `BaseException` as in question 2, and the built-in hierarchy as classes; in the context, `raised`,
  `handling`, `depth_left`, `limit`, `stopped`, with `raised` and `handling` as roots; the
  returning raise family (`raise(e)`, `raise_index_error()`, `raise_key_error(Any)`,
  `raise_text<E>(str)`, ...), `SNAKEHEAD_RAISES` and `expect_clear()`; `tb_here(const Function*,
  int)`; `enter()` and `activation`; the guards matching by class (`except<A, B>`, a bare
  `except` as `except<BaseException>`), setting and restoring `handling`, `with_` passing
  `(type, exception, traceback)` and taking the `with` line; `fatal`, `Outcome`, `enter`,
  `enter_each`, `restart`, the C entries of `host.h`; the rule of "a raise where nothing can
  test"; `snakehead/check.hpp` with the seven macros of question 7. For step 1 of question 1,
  `fault()` and its family keep their names and still jump, make the object, and cleanup
  records go on outward as today; `detail::fault_key` in `dict.hpp` passes the key (one
  function of a file E1 does not own: before K5 starts, or K5 makes it). Measure
  aobench, ops and nodes before and after.
- **The conversion** (step 3 of question 1) is in no task. Proposed as two tasks
  each with its part of the lowering's new forms:
  **R1, outside the containers**, right after C1: the about 60 sites in what A0 leaves of
  `core.hpp` (`Int`'s operators, the narrowing checks), `int.hpp`, `any.hpp`, `builtins.hpp`
  and `modules.hpp`, which it owns for its duration (V1 comes after it on `any.hpp` and the
  narrowing checks; the three sites of `reflect.*` are V2's; the generator operations are
  C3's). **R2, the containers**, after K5 and C1, as proposed: the about 45 sites
  in Snakehead's containers (`list.hpp`, `dict.hpp`, `str.hpp`), each "the container's
  operation, which reports in its result, then the raise". E3's
  comparison of whole reports and C3 need both done; C1 and C2 need only step 1's
  `fault_key`.
- **C1** (the lowering, `effects.ml`, the HIR): one raise set per operation and call, with
  `RecursionError` in every user call's; a statement and a test per operation that can raise
  (question 6, rules 1 to 4) and a test after every guard, each test one macro line of
  question 7 (`SNK_CHECK`, `SNK_REQUIRE`, `SNK_PASS`, `SNK_RAISE` for `raise X`) on its own
  line under its operation; a `static constexpr snakehead::Function fn_` and `SNK_FRAME` per
  user function and for the module's code, `SNK_LIB_FRAME` and no `fn_` in `stdlib/` modules;
  `SNK_ENTER()` (`enter()` and `activation`) in every user function and every generator's
  `next()`, in place of `recursion_guard` on cycles; no `raise_fault<>`; the audit of
  question 6. With C1, README.md's "How the generated C++ looks" and SPEC.md 4.7's example are
  rewritten in the macros (point 12); 4.7's "no `goto`" stands. With C1, `try_`
  and the cleanup records turn a jump into the pending exception (step 2). **After C1,** as a
  step of its own: (d) of question 4, and the new forms of question 1 as the conversion
  reaches each operation.
- **C2** (the same files): `handling` is what a bare `raise` and `sys.exception()` read; `raise
  X from Y` sets `cause` and `suppress_context`; the `as` name is cleared when its clause ends;
  `add_note`, `with_traceback` and the attributes are fields of question 2's object. The
  traceback rules of question 3 are the ones to test against CPython (`raise e` against a bare
  `raise`).
- **C3** (`genregions.ml`, `generators.hpp`): a region's cleanup runs on the pending path only,
  so `cleanup_on_fault` and `finally_on_unwind` go, and a `finally` with a `yield` holds the
  exception in the generator's `held` field across the suspension (`after_finally` exists for
  it); a generator has its own `handling`, swapped at each resumption, both traced; a
  resumption is an activation (`enter()`); "already executing" is a state of the generator
  tested in `next()`; PEP 479's conversion is a test of the pending exception's class where
  the body's machine ends. The rules of "Tasks, jobs and asyncio": nothing pending across a
  suspension, with `expect_clear()` in debug builds at each suspension and at the start of
  each resumption, before `throw_into` (rule 1); a step reports how it ended in its result,
  and `StopIteration` is made only where code can observe it (rule 2). It needs the
  conversion done for the operations a generator's body can use.
- **C4** (tasks): a coroutine keeps its own `handling`, as a generator does. A waiter gets the
  failed task's own object by `raise(e)` at its suspension: `e` keeps the traceback it has and
  gains the waiter's frames in front, at each waiter in turn, as CPython's does when several
  tasks await one failed task; its `__context__` is not set to itself. `TaskCancelled` is a
  class under `BaseException` in E1's hierarchy, with no fields of its own (point 16). Rules 1
  and 2 of "Tasks, jobs and asyncio" hold for a coroutine as for a generator: `expect_clear()`
  at each suspension and at the start of each resumption, before the waiter's `raise(e)` or a
  cancellation is thrown in; no `StopIteration` object for an `await` that consumes it.
- **C7** (`contextlib`, built: Standard modules): its module is library code, so it has no
  `Function` constants and adds no traceback entries (4.8). `@contextmanager`'s `__exit__`
  throws the same object into the generator (`gen.throw(e)`) and compares what comes back by
  identity, which the object of question 2 gives; `with_`'s three arguments and its own entry
  for a raising `__exit__` are E1's.
- **C8**: the entry check may share the depth compare (question 4).
- **E3** (`report.cpp`, the test runners, `traceback`): the report and the `traceback` module
  walk `__traceback__` (function, file, line) and read no address; the source text comes from
  the source map or the `.py` file; the symbolisers, `snakehead symbolize` and the tail-merging
  flags remain for fatal reports only. The source map needs no function names. The formatter
  and `traceback` take any exception object, pending or not (rule 3 of "Tasks, jobs and
  asyncio"). The capture of the JavaScript stack leaves `raise()` (25,000 ns a raise on
  WebAssembly today).
- **H1**: the outcome and the two `snakehead_host_raise` entries; an exception a host function
  left pending gets the caller's entry at the test after `host_call` and after
  `host_method_virtual`, like any call; the `Handle` rule for an exception the host keeps.
- **M1** (`list.hpp`, `str.hpp`; after K2 and K3, in Snakehead's wrappers): the size
  checks of 4.3 are returning raises (`OverflowError`,
  `MemoryError`: the operation yields an empty value and leaves the exception pending);
  exhaustion is `fatal(memory)`, which may come out of any allocation (question 2's I1).
- **Q1** (user methods that raise inside containers and sorts; after K5, K6, E1 and C1, as 
  has it): rule 5 of question 6. A user `__eq__`, `__hash__`, `__lt__` or `key=` is called
  through a form whose result says whether it raised (`KeyOps` and `less`); the container's
  operation stops at the first that did, leaves the container as CPython leaves it and reports
  *failed* in its own result, and Snakehead's wrapper finds the exception pending. Every such call
  can raise at least `RecursionError`, so none is exempt. Measured in a loop at 0.05 to 0.5 ns
  per call; not measured in a real `sort` or dict probe.
- **V1** (`any.hpp`, `str.hpp`, the narrowing checks): since these rows raise ordinary
  exceptions, so `union_cast`, `narrowed_member`, `not_none` and the overload checks become
  operations that can raise, in the returning form, with a test after them in generated code
  (they are in question 6's list); only rows 17 and 18 (and no longer the nan sort, now CPython's) call
  `fatal(value)`.
- **G1** (dropped generators): a close is `GeneratorExit` raised into the generator as the
  pending exception, run in a host entry of its own (`enter`), with `handling` put aside
  around it; what a close leaves pending is taken there and reported with E3's formatter as
  CPython's "Exception ignored" (7.4). At the normal end of a stand-alone program (5.2 A8)
  `run_main` closes the generators still suspended in a region after `main` returned,
  after a `SystemExit`, and after the report of an uncaught exception; after a fatal error
  `stopped` is set and `_Exit` runs, so none is closed.
- **Worker tasks** (the job runtime and sendable types; not a task): a job
  is entered through `enter()`, and what crosses to its waiter is point 15's: the type, `args`
  by the job rule, the traceback entries and the notes copied, the cause and the context
  converted by the same rule.
