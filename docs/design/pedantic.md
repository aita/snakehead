# `--pedantic`: compile errors for code that is likely broken

Status: **decided**, 2026-12-09, and the tags `untyped` and `unchecked-any` (sections 2.7 and 2.8) on 2026-12-25; a part of 0.4.
Steps 1 to 4 are built; section 7 is the order of the steps.

Snakehead's baseline is mypy `--strict` (SPEC.md 3.1). Today the compiler warns with three
tags (`cpython-diff`, `cpython-may-diff`, `always-raises`; SPEC.md 8.1, COMPILER.md
"Warnings", `compiler/ocaml/src/syntax/diag.ml`), each set by `--<tag>-warnings=error|warn|off` and silenced
on a line by `# snakehead: ignore[tag]`, plus one plain warning outside that machinery: an
unannotated function never called is not compiled (`infer.ml`).

What "Today" says in the tables below was tried on the compiler of early December 2026, before 0.2: each row
is to be tried again before it is built.

## 1. The principle

**[Decided]** (2026-12-09) `--pedantic` turns into compile errors what the compiler can
see, at compile time, of two kinds:

1. **Code that would likely make the program not work properly if left alone**: a statement
   that never runs, a coroutine that is never awaited, a comparison whose answer is fixed, a
   `match` that silently does nothing for some values, a variable or import left unused.
2. **Type or run-time problems detectable at compile time**: code that raises whenever it runs
   (`always-raises`), a handler no exception can reach.

What it does **not** contain:

- **Differences from CPython** (`cpython-diff`, `cpython-may-diff`). They describe the
  runtime, not a bug of the program. They stay as they are, under their own options.
- **Style**: naming, line length, import order, `pass` where it is not needed, an f-string
  without placeholders, shadowed builtins: a linter's job (ruff, pylint) and the formatter's
  (`snakehead fmt`).
- **Checks with a high false-positive rate.** A pedantic error stops the build; such checks are
  warnings by default (or not built), never pedantic.

**[Decided]** (2026-12-09) Separately from `--pedantic`: **everything CPython 3.14
reports as a `SyntaxWarning` is always a compile error**, with no flag and no tag (section 2.0).

Three rules decide the rows of section 2:

- **R1. Every pedantic check has an escape.** A rewrite that says "I mean it" (`case _: pass`,
  `_ = f()`, a `_` name, a tag in `# snakehead: ignore[...]`), so that no correct program is
  rejected for good. (The SyntaxWarning errors need none: each has a plain rewrite CPython's
  message names.)
- **R2. Every pedantic check is also a warning without `--pedantic`**, under a tag with the
  usual three modes. `--pedantic` is a preset of those modes, not a separate checker (as
  gcc's `-Werror=` and OCaml's `-w @n` are presets of warnings that exist anyway).
- **R3. Pedantic never changes the generated code.** A program that builds with and without
  `--pedantic` compiles to the same C++.

## 2. Checks

Reference tools, abbreviated:

- **gcc/clang**: `-Wall -Wextra -pedantic` and the named `-W` flags.
- **OCaml**: compiler warnings by number; **dune dev** is dune's default profile, whose
  `:standard` flags make most warnings errors (`-w @1..3@5..28@30..39@43@46..47@49..57@61..62@67@69@40-41-42-44-45-48-58-59-60-66-70`)
  and add `-strict-sequence` (a non-unit left side of `;` is an error); the release profile
  keeps them warnings.
- **mypy+**: mypy options *outside* `--strict` (`--warn-unreachable`, and the optional error
  codes of `enable_error_code`: `possibly-undefined`, `truthy-bool`, `truthy-iterable`,
  `redundant-expr`, `ignore-without-code`, `unused-awaitable`, `exhaustive-match`,
  `redundant-self`, `explicit-override`). `--strict` already has `strict_equality`,
  `extra_checks`, `warn_unused_ignores` and `warn_redundant_casts`, so those are baseline.
- **Pyright**: its `report*` rules; **ruff** rule codes (F = pyflakes, B = bugbear, PL =
  pylint's, RUF = ruff's own); **pylint** message codes; **CPython** for what CPython itself
  warns of at compile time (`SyntaxWarning`, section 2.0).

"Today": **error** (already rejected), **warn** (already a warning), **accepted** (compiled
silently). "Analysis" names the module that has the facts (`compiler/ocaml/src/semantic/` unless said
otherwise). "FP" is the false-positive risk.

Decision: **P** = in `--pedantic` (and a warning by default, R2); **W** = a warning by default
only; **N** = not now; **SW** = always an error (section 2.0).

### 2.0 CPython 3.14's SyntaxWarnings: always compile errors

**[Decided]** (2026-12-09) Each `SyntaxWarning` CPython 3.14 emits is a compile error in
Snakehead, always. The list is complete for the 3.14 branch: every call that emits one
(`_PyCompile_Warn` in `Python/codegen.c`, `_PyErr_EmitSyntaxWarning` in
`Python/ast_preprocess.c`, `warn_invalid_escape_sequence` in `Parser/string_parser.c`,
`_PyTokenizer_warn_invalid_escape_sequence` and `_PyTokenizer_parser_warn` in
`Parser/tokenizer/helpers.c` and `Parser/lexer/lexer.c`).

**Built.** The lexer rejects SW1 to SW3, and `cpython_warnings.ml`, a pass over each module's tree before the
checker, the rest: in a function that nothing calls too. The column "Before" says what the compiler of early
December did. A t-string is rejected as a whole, so its rows say so instead.

| # | CPython 3.14 message | Example | Where CPython emits it | Before |
|---|---|---|---|---|
| SW1 | `"\d" is an invalid escape sequence. Such sequences will not work in the future. Did you mean "\\d"? A raw string is also an option.` (str, bytes, f-string; also `\{` / `\}` in an f-string's literal part) | `"\d+"` | `Parser/string_parser.c`, tokenizer for f-strings | **accepted**: `compiler/ocaml/src/syntax/lexer.ml` keeps the backslash; only the ast comparison's CPython prints the warning |
| SW2 | `"\777" is an invalid octal escape sequence. ...` (an octal escape above `\377`) | `"\777"` | `Parser/string_parser.c` | **accepted** likewise (the lexer takes up to three octal digits; bytes keep the low 8 bits) |
| SW3 | `invalid decimal literal` (also hexadecimal, octal, binary): a number immediately followed by a keyword (`and`, `else`, `for`, `if`, `in`, `is`, `not`, `or`) | `1if x else 2`; `0x1for` | `verify_end_of_number`, `Parser/lexer/lexer.c` | **accepted** likewise |
| SW4 | `"is" with 'int' literal. Did you mean "=="?` and `"is not" with ... Did you mean "!="?` (any constant but `None`, `True`, `False`, `...`, and a tuple of constants) | `x is 1`; `t is (1, 2)` | `codegen_check_compare`, `Python/codegen.c` | **error** already: "`is` is only supported as `is None` / `is not None`" for ints, strs and tuples (objects compare by identity; `is True` is rejected too, which CPython does not warn of) |
| SW5 | `assertion is always true, perhaps remove parentheses?` (a non-empty tuple) | `assert (x > 0, "msg")` | `codegen_assert` | **error** already, by accident: "a tuple[bool, str] as a condition is not supported yet". The error should say what CPython says |
| SW6 | `'return' in a 'finally' block` (PEP 765) | `finally: return 2` | `Python/ast_preprocess.c` | **error** already: "return inside finally is not allowed (...; PEP 765)" |
| SW7 | `'break' in a 'finally' block`, `'continue' in a 'finally' block` (not when the loop is inside the `finally`) | `for ...: try: ... finally: break` | `Python/ast_preprocess.c` | **error** already: "break/continue that leaves a finally clause is not allowed"; a loop inside the `finally` is accepted, as CPython |
| SW8 | `'tuple' object is not callable; perhaps you missed a comma?` (a call of a literal: constant, tuple, list, dict, set, comprehension, generator expression, f-string or t-string) | `[(1, 2) (3, 4)]` | `check_caller` | **error** already: "this call is not supported". The error should say what CPython says |
| SW9 | `'set' object is not subscriptable; perhaps you missed a comma?` (`None`, `...`, an int, float, complex, set or frozenset constant, a set display or comprehension, a generator expression, a t-string, a lambda) | `{1, 2}[0]` | `check_subscripter` | **error** already: "indexing a set[int] is not supported yet". Message as above |
| SW10 | `list indices must be integers or slices, not tuple; perhaps you missed a comma?` (a str, bytes, tuple or list literal, comprehension or f-string indexed by a literal of another type) | `[[1, 2] [3, 4]]` | `check_index` | **error** already: "a list index must be an int". Message as above |

Each error has CPython's text and "(a SyntaxWarning in CPython)". SW1 and SW2 leave out "Such sequences will
not work in the future", as here they do not work now. One error more than CPython warns of: a `return` in a loop
inside a `finally` (SPEC.md 7.1).

### 2.1 Certain run-time failure

| # | Check | Example | Reference | Today / analysis | FP | Dec. |
|---|---|---|---|---|---|---|
| A1 | **always-raises** as it is: a constant zero divisor, a constant negative shift, `int(s, b)` of a bad constant base, a read an import cycle shows always fails | `x // 0`; `1 << -1`; `int(s, 99)` | clang `-Wdivision-by-zero` | **warn**, `always-raises` (`Builtins.warn_always_raises`, `Check` int(), `Front`) | very low | **P** |
| A2 | Extend always-raises: a constant index out of range of a literal or of a value whose length the range facts know; `{}[k]` of a literal dict without `k`; `[].pop()`; `min(())`; `int("abc")`, `float("x")` of constants; `chr(-1)`; `range(0, 5, 0)`; `"{} {}".format(x)` with too few arguments | `xs = [1, 2]; xs[2]` | clang `-Warray-bounds` | **accepted** (a tuple's is already an error). Needs: `const_value` (Builtins) at each operation of SPEC.md 4.3's table, and the range facts of SPEC.md 3.3 for lengths | low | **P**, row by row |
| A3 | A `narrow()` / `cast()` / `isinstance` that can never succeed | `narrow(Circle, sq)` | mypy `--strict`, Pyright `reportUnnecessaryIsInstance` | **error** already | — | — |
| A4 | **Infinite recursion**: every path from a function's entry reaches a call of itself before any `return`, `raise` or `yield` | `def f(n): return f(n)` | clang/gcc `-Winfinite-recursion` | **accepted** (`RecursionError` at depth 1000). Needs: a path pass like `Defassign` over each body, with the call edges `Effects` uses; direct self-calls first | low | **P** |
| A5 | **A dict or set changed in the loop that iterates it**, on a path that goes on to the next iteration | `for k in d: d[k + 1] = 0` | pylint W4701, E4702, E4703 | **accepted** (`RuntimeError` at run time, 4.3). Needs: a pass over loop bodies (the mutated value is the iterated name or field), direct cases only | low (direct form, not followed by `break`/`return`) | **P** |
| A6 | A narrowed field read after a call that may set it to `None` again (4.3 row 11) | `if self.p is not None: self.reset(); self.p.x` | none | **accepted**, a run-time `TypeError` | high | **N** |
| A7 | **Dead exception handler**: an `except C` none of whose classes the `try` body can raise (section 2.5) | `try: n = len(s) except KeyError: ...` | Java: "exception is never thrown in body of corresponding try statement" is a compile error | **accepted**. `Effects` (raise sets) | low (section 2.5) | **P** |
| A8 | **Handler order**: an `except` after one that catches a base class of all its classes | `except Exception: ... except KeyError: ...` | pylint E0701 `bad-except-order`; Pyright `reportUnusedExcept` | **accepted** (tried: `ok`). The class hierarchy is the checker's | none | **P** |

### 2.2 Likely logic bug

| # | Check | Example | Reference | Today / analysis | FP | Dec. |
|---|---|---|---|---|---|---|
| B1 | **A coroutine or a host awaitable never awaited**: an async call as a statement, or stored in a local nobody reads | `work()` in an async def | CPython `RuntimeWarning: coroutine ... was never awaited`; Pyright `reportUnusedCoroutine`; mypy+ `unused-awaitable` | **accepted** (tried: `ok`; `A.Expr e` in `Check` drops the `TCoro`) | none | **P** |
| B2 | **A generator made and dropped**: a generator call as a statement (its body never runs) | `log()` of a generator function | pylint W0106 in part | **accepted**. Same place as B1 | none | **P** |
| B3 | **A value computed and dropped**: an operator, comparison, attribute read, literal or name as a statement, and a call `Levels` proves `Pure` (`s.strip()`, `sorted(xs)`) | `x == 1` meant as `x = 1` | gcc/clang `-Wunused-value`, `-Wunused-result`; OCaml 10 and `-strict-sequence`; ruff B015, B018; pylint W0104, W0106 | **accepted**. `Levels` gives each expression's side-effect level; a docstring or bare string is already skipped | low; the escape is `_ = int(s)` | **P** |
| B4 | **Self-assignment** | `self.x = self.x` | clang `-Wself-assign`; ruff PLW0127 | **accepted**. Syntactic | very low | **P** |
| B5 | **Comparison of a value with itself** (not of floats: `x != x` is the nan test) | `if a == a:` | clang `-Wtautological-compare`; ruff PLR0124 | **accepted**. Side-effect-free operands (`Levels` Pure), by type | very low | **P** |
| B6 | **A constant truth value in a condition's `and`/`or`**, and `if`/`elif`/a ternary on a constant other than `True`/`False`/`1`/`0` (`while True:` stays) | `if x == 1 or 2:` | mypy+ `redundant-expr`; clang `-Wconstant-logical-operand`; pylint W0125 | **accepted**. `const_value` and literals in `check_cond` | low | **P** |
| B7 | **A comparison fixed by a fixed-width type's range**, or a constant outside it | `b: u8`, `if b < 0:` | gcc/clang `-Wtype-limits`, `-Wtautological-constant-out-of-range-compare` | **accepted** (mixed widths are already an error). The range facts know the type's range | very low | **P** |
| B8 | `is` with a literal | | | SW4: always an error, **error** already | — | **SW** |
| B9 | **Duplicate key in a dict literal, duplicate item in a set literal** (constant keys) | `{"a": 1, "a": 2}` | ruff F601, B033 | **accepted**. In the checker | none | **P** |
| B10 | **A non-exhaustive `match` over a closed type** (an Enum, `bool`, a `Literal`, a union of classes, an optional) as a statement, with no `case _` | `match state: case State.A: ...` | OCaml 8; Pyright `reportMatchNotExhaustive`; mypy+ `exhaustive-match` | **partly**: an unreachable case is an error and the missing-return check follows the match; a partial statement match is accepted. The closed set is the checker's, as `assert_never` uses it | medium; the escape is `case _: pass` | **P** |
| B11 | **A late-binding closure made in a loop** that outlives the iteration | `fs.append(lambda: i)` | ruff B023; pylint W0640 | **accepted** (shared cell, as CPython). `Escape` knows which closures outlive it | medium | **W** |
| B12 | Invalid escape sequence | | | SW1/SW2: always an error | — | **SW** |
| B13 | **A str literal that looks like an f-string** (`{name}` of a local in scope) | `print("total: {total}")` | ruff RUF027 | **accepted** | medium | **W** |
| B14 | Return value of a non-`Pure` call dropped | `parse(line)` | gcc `warn_unused_result` | **accepted** | high | **N** |
| B15 | **Loop `else` with no `break` in the loop** (it always runs) | `for x in xs: ... else: done()` | pylint W0120 | **accepted** | none | **P** |
| B16 | **A method defined twice in one class** | two `def m(self)` | ruff F811; pylint E0102 | **error** (built: "m is defined twice in class A", with the first one's line) | none | error (a fix), not a tag |

### 2.3 Dead or unused code

| # | Check | Example | Reference | Today / analysis | FP | Dec. |
|---|---|---|---|---|---|---|
| C1 | **Unreachable statements**: after `return`, `raise`, `break`, `continue`, `sys.exit()`, `assert_never()`, or a call `Effects` knows never returns | `return x` then `cleanup()` | mypy+ `--warn-unreachable`; clang `-Wunreachable-code`; pylint W0101 | **accepted**. `Defassign` already computes the unreachable state | low | **P** |
| C2 | **Unused local variable** (assigned, never read); names starting with `_` exempt, unpacking targets that are `_` exempt | `n = len(xs)` then never `n` | gcc/clang `-Wunused-variable`, `-Wunused-but-set-variable`; OCaml 26/27; ruff F841 | **accepted**. Needs: a read/write pass per body | low | **P** |
| C3 | **Dead store**: a local assigned again before any read of the earlier value | `x = load(); x = default()` | clang-analyzer `deadcode.DeadStores` | **accepted**; same pass as C2 | low | **P** (C2's tag) |
| C4 | **Unused import** (names starting with `_`, `__all__` entries and `import x as x` / `from m import y as y` re-exports exempt) | `import math` never used | ruff F401; OCaml 33 | **accepted** | low | **P** |
| C5 | Unused parameter | `def f(a, b): return a` | gcc `-Wunused-parameter`; OCaml 27 | **accepted** | high (overrides, callbacks) | **N** |
| C6 | **Unused private function, method or class** (`_name` never referenced in its module) | `def _helper(): ...` | gcc `-Wunused-function`; OCaml 32 | **accepted** | low | **W**, under `never-called` |
| C7 | **Unannotated function never called** (D7) | section 3 | — | **warn**, plain | — | **W**, own tag |
| C8 | **A `# snakehead: ignore[tag]` that silences nothing** | `x = 1  # snakehead: ignore[unused]` | mypy `warn_unused_ignores`; Pyright `reportUnnecessaryTypeIgnoreComment` | built: `unused-ignore` | none | **P** |
| C9 | **An unknown tag in `# snakehead: ignore[...]`** | `ignore[cpython-dif]` | mypy `ignore-without-code` (in spirit) | **error** (built: `Ignores.note`) | none | **error always** |
| C10 | A module-level function or class defined twice (the later wins, as in CPython) | two `def g()` | ruff F811; Pyright `reportRedeclaration` | **error** already ("g is defined twice in this module") | none outside `@overload` | **P**, tag `unused` (the first is dead) |

### 2.4 Type looseness

| # | Check | Example | Reference | Today | Dec. |
|---|---|---|---|---|---|
| D1 | Possibly undefined local; field read before set | `if c: y = 1` then `y` | mypy+ `possibly-undefined`; gcc `-Wuninitialized` | **error** (`Defassign`, `Unset`) | — |
| D2 | Missing return on some path | | gcc/clang `-Wreturn-type` | **error** | — |
| D3 | An object, function, iterator, fixed tuple or union as a condition | `if it:` of an iterator | mypy+ `truthy-bool`, `truthy-function`, `truthy-iterable` | **error** (tried: "a Iterator[int] as a condition is not supported yet") | — |
| D4 | `None` dereference | `n.v` of an `N \| None` | clang `-Wnull-dereference` | **error** | — |
| D5 | `==` between types that cannot be equal | `s == 1` | mypy `strict_equality` | **error** | — |
| D6 | `%`-format and constant `str.format` arity and codes | `"%d %d" % (x,)` | gcc `-Wformat` | **error** (a missing positional of `.format` is A2) | — |
| D7 | Mutable default argument | `def f(acc: list[int] = [])` | ruff B006 | **error** | — |
| D8 | Explicit `Any` | `def f(x: Any)` | mypy `--disallow-any-explicit` | **accepted** | **N** |
| D9 | `@override` missing | | mypy+ `explicit-override` | **accepted** | **N** (style) |
| D10 | Shadowing a builtin or an outer name | `list = [...]` | gcc `-Wshadow`; ruff A001 | partly **error** (`local_hides_range`), else accepted | **N** |
| D11 | An inferred union that cannot be compiled | | — | **error** (`infer_result_mixed`) | — |

### 2.5 Dead exception handlers (A7): what Effects counts (Q6)

The question (Q6) was whether the raise sets are complete enough for A7 to be an error. Reading
`compiler/ocaml/src/semantic/effects.ml`:

- **A host function or a host class's method** (`extern`, `mhost`) raises `host_raised ()`:
  `Exception` itself plus every `BaseException` class the hosts declare in their stubs
  (`host_own_raises`); only a stub's `@noraise` claim (SPEC.md 5.2 B5) makes it raise nothing.
  So "anything" is counted, as `Exception`.
- **A host awaitable** raises what any generator of the program may raise plus the hosts'
  exception classes.
- **A call of a function value** raises the union of what every function of that type that the
  program makes may raise, a fixed point over the whole program (`value_raises`); function
  values passed to the host are collected too.
- **A method call** includes every override's raises; the program's own functions, the
  modules of `stdlib/` among them, have their fixed-point raise sets.
- **Not in any raise set, by design:** `RecursionError` and `KeyboardInterrupt`, which every
  call of the program's code may raise. A `try` subtracts only the classes a handler catches
  whole (`handles`).

**Answer: the sets over-approximate, so A7 is sound, and it is pedantic (P).** A handler for
class `C` is reachable when the body's raise set holds `C`, a subclass of `C`, **or a base of
`C`** (a set holding `Exception`, as every host call's does, may deliver a `KeyError`), and
always when `C` is `RecursionError`, `KeyboardInterrupt` or one of their bases
(`RuntimeError`, `Exception`, `BaseException`). Only a body with no host call, no unknown
function value and no matching program raise is reported, and there the handler truly cannot
run. Stated so in the error's hint ("the body raises only ...").

### 2.6 The decided set

**`--pedantic`** = `always-raises` (A1, A2, A4, A5) + A7, A8 + B1–B7, B9, B10, B15 + C1–C4,
C8, C10 + `untyped` (2.7).

**Always errors, with no flag**: SW1–SW10 (2.0), C9 (an unknown ignore tag), B16 (a method
defined twice, a bug fix).

**Warnings by default only**: B11, B13, C6, C7.

**Not now**: A6, B14, C5, D8–D10.

### 2.7 Names whose type stays open: `untyped`

**[Decided]** (2026-12-25) In dynamic code (`# snakehead: dynamic`, `--dynamic`) a name without a hint whose type
inference does not find is an `Any`, and what is done with it is looked up while the program runs. That is what
such code asks for, so nothing is said by default. For a program that means to have none left there is the tag
**`untyped`**: off by default, an error under `--pedantic`, and `--untyped-warnings=error|warn|off` sets it alone.

- **What is reported:** each parameter, result, local, field and module variable **without a hint** that stays an
  `Any`, or holds items that are (`list[Any]`), at the place it is bound, with the cause: the operation or the call
  that left it open (what `check --dynamic --show-inferred` knows). One report for a cause, with the number
  of names that follow from it, not one for each name.
- **What is not:** an `Any` that the program wrote itself (its declaration is fine, D8 stays "not now"; its use is 2.8's), the modules of `stdlib/` and installed
  packages.
- **A function without hints that no call is seen of** has one report, at its `def`: else `--pedantic` would pass code whose
  types nobody knows. It says "nothing calls f" and "or remove it" only where the name is nowhere else in the program
  and no name is computed; in any other case (a callback, a decorator's inner function, `getattr(b, "do_" + name)`) it says
  that the compiler does not see what calls f, and asks for hints. What is done with its names, and what other functions get
  from it alone, is not reported again. `never-called` is for typed code.
- `__exit__(self, a, b, c)` needs no hints: the language gives its parameters their types.
- **The escape** (R1): a hint, `x: Any` too, or `# snakehead: ignore[untyped]` on the line. The comment says "I know that
  this is an Any", as the hint does: what is done with the name is then `unchecked-any`'s (2.8).
- In typed code nothing changes: a name whose type is not found is an error there without any option.
- R3 holds: the option changes no generated code and no inference.

### 2.8 A written `Any` is read back before it is used: `unchecked-any`

**[Decided]** (2026-12-25) Under `--pedantic` a program may declare an `Any`, and may do nothing with its value
before it has said which type it is. Typed code has that rule always ([docs/types.md](../types.md), "Any"); this is
the same rule for dynamic code, with the same checks and the same texts. The tag is **`unchecked-any`**: off by
default, as dynamic code asks for the looking up, and `--unchecked-any-warnings=error|warn|off` sets it alone.

```python
def port(config: Any) -> int:          # the declaration: fine
    return config["port"] + 1          # an error: indexing, then arithmetic
    n: int = config                    # an error: an Any where an int is expected

def port(config: Any) -> int:
    if not isinstance(config, dict):
        raise TypeError("a table is expected")
    return narrow(int, config["port"]) + 1     # snakehead.types.narrow: TypeError where it is not one
```

- **Refused** on a value whose type is `Any`: an attribute, a call, an index, an operator and a comparison, a loop, a
  condition, printing or formatting it, and passing, returning or storing it where another type is expected.
- **Allowed:** binding it to a name, passing it on as an `Any`, putting it in a container of them, `is None`, and what
  tells its type: `isinstance()`, a `match`'s pattern, `narrow(T, x)`.
- **A hint with no arguments** (`items: list`, dynamic code alone) is an `Any` that the program wrote, like
  `list[Any]`: declaring it is fine and `untyped` says nothing of it; an item of it is an `Any` to test before use.
  Where inference gives it a type (`list[int]`), there is no `Any` left to report.
- **A pattern is a test**, one of a literal too: `case {"type": "a", "v": int(v)}`, `case "a"`, `case 1 | 2`. A comparison with a
  literal cannot go wrong for want of a type, and JSON with a tag is read so. After it the value has the literal's type.
- **A test of several types counts, and all of them must fit what is done.** Typed code leaves `x` an `Any` after
  `isinstance(x, (int, str))`; here `print(x)` and `x == 1` are fine after it, and `x + 1`, `x.upper()` and `n: int = x` are not. An
  attribute must be one of each of the types, an operator defined for each. Arithmetic on an `int` or a `float` gives one of
  the two again. `object` in the test makes it none. The items of a tested `dict`, `list`, `tuple` or `set` are `Any`s still.
- **How long a test holds:** until the name may be bound again on some way to the place: by an assignment, a `:=`, a loop.
  A `def` starts without it, and so does a `lambda` whose name is bound more than once in the function. As in typed code, a test
  of `self.x` or of a module variable holds over a call, though the call may set it: then the program raises where it reads one.
- **The library** gets no more than the program's own functions: passing an `Any` is free where the parameter is an `Any`, an
  `object` or a plain `T` that is only passed on (`json.dumps(x)`, `copy.copy(x)`, `operator.is_(x, y)`), and needs a test where the function works
  with it (`functools.reduce(x, xs)`, `itertools.chain(x, x)`, `Counter(x)`).
- **What a `defaultdict`, a `Counter` or an `OrderedDict` gives is an `Any` in dynamic code**, whatever hint the name has: `narrow(int, c["a"])`.
  **A limit:** `d: defaultdict[str, list[int]] = defaultdict(list)` says the type, and should count; dynamic code does not read it yet.
- **`typing.cast` is no way out**: it checks nothing under CPython, so a wrong one could not be found (SPEC.md 3.1). The
  message names `isinstance()` and `narrow()`.
- **Every `Any` counts that reaches an operation**: a parameter's, a library function's (`json.loads`), an item of a
  `dict[str, Any]`. For one that inference left open, `untyped` has reported the cause already, so its uses are not
  reported again. With both tags a program holds no operation that is looked up while it runs, apart from what an ignore
  comment lets through.
- **One report for an expression**, of the first operation: `x["a"]["b"] + 1` is an indexing of `x`; what follows from it is not
  reported.
- **Not reported:** `stdlib/` and installed packages, and the methods that the compiler writes for a dataclass or a `NamedTuple`.
- **The escape:** `# snakehead: ignore[unchecked-any]` on the line that the report names. In an expression over several lines that
  is the line where the operand starts, not the last one.

## 3. The never-called unannotated function

**[Decided]** (2026-12-09) **Its own tag, `never-called`, warn by default, not in
`--pedantic`.** A user who wants every line checked adds `--never-called-warnings=error`.

The reasoning kept for the record. For pedantic: its body is not checked at all, so a type error
inside is found only when something calls it; a function never called is often a caller-side
bug. Against: it does not change what the program does; in a library shared by several
programs it is normal, and the fix (hints on every parameter) is the burden inference exists to
remove; the C and OCaml analogues apply to private functions only. The tag gets
`--never-called-warnings=error|warn|off`, `# snakehead: ignore[never-called]` on the `def`
line. Each function has a warning of its own: one for a build would name the first alone, and the others would be left out
of the program without a word. C6 (an unused `_private` annotated function) joins the
same tag, as "functions nothing calls".

## 4. Options, tags and ignore comments

### 4.1 How the mode combines with the per-tag options

**[Decided]**

- `--pedantic` sets each **pedantic tag** (4.2) to `error`.
- An explicit per-tag option **wins over** `--pedantic`, whatever their order:
  `--pedantic --unreachable-warnings=warn` is pedantic except that unreachable code warns
  (gcc's `-Werror -Wno-error=foo`).
- `cpython-diff` and `cpython-may-diff` are not pedantic tags.
- `# snakehead: ignore[tag]` silences a site under `--pedantic` as without it (R1). Under
  `--pedantic`, an ignore that silences nothing is an error (C8, tag `unused-ignore`).
- An unknown tag in an ignore comment is an error always (C9).
- The SyntaxWarning errors (2.0) have no tag and cannot be ignored.
- `--no-pedantic` undoes a project file's `pedantic=True` for one run.
- `check`, `cpp`, `build` and `run` take it, as they take the per-tag options. The modules of
  `stdlib/` are not checked.
- Without `--pedantic` the new tags warn (R2); `unused-ignore` and `untyped` are off.

### 4.2 Tags

**[Decided]** (tags by kind; a pedantic tag is pedantic whole, with no
"this tag minus these rows")

| Tag | Rows | Default | In `--pedantic` |
|---|---|---|---|
| `always-raises` (exists) | A1, A2, A4, A5 | warn | yes |
| `unused-value` | B1, B2, B3 | warn | yes |
| `suspicious` | B4, B5, B6, B7, B9, B15 | warn | yes |
| `non-exhaustive` | B10 | warn | yes |
| `unreachable` | C1, A7, A8 (code and handlers that never run) | warn | yes |
| `unused` | C2, C3, C4, C10 | warn | yes |
| `unused-ignore` | C8 | off | yes |
| `untyped` | 2.7 | off | yes |
| `unchecked-any` | 2.8 | off | yes |
| `never-called` | C7, C6 | warn | no |
| `late-binding` | B11, B13 | warn | no |

`Diag.tag` grows from `Diff | May_diff | Raises` to these; each prints as now,
`WHERE: warning: WHAT [tag]` with a `hint:` line, with a heading word per tag (`unreachable`,
`unused value`, ...).

### 4.3 Spelling

**[Decided]**

- **CLI**: `--pedantic`, `--no-pedantic`; per tag `--<tag>-warnings=error|warn|off` and
  `--no-<tag>-warnings`, as now.
- **snakehead.build**: `build(pedantic=True)`, read like `build(release=True)`.
- **Per-tag project setting**: a new known call, `warnings(unreachable="warn",
  cpython_diff="off")` (tag names with `_` for `-`; values `"error"`, `"warn"`, `"off"`). The
  command line wins over it.
- **Python package**: nothing (the support package does not run the compiler).

### 4.4 As built

- The compiler knows a tag from the step on that builds its first check; until then its name is an unknown tag, as an
  option or an ignore of it would do nothing without a word.
- A tag's own mode in `warnings(...)` wins over `--pedantic` on the command line too: the option asks for the preset, and
  the project file says what the preset is less there.
- What follows from an `Any` that the program wrote is not reported by `untyped`: else the escape of 2.7 would only move
  the report to the next name.
- `unchecked-any` reads the operations off the checked program: each operation on an `Any` is a node of its own there, and what
  typed code allows is none. So it is no side effect of the checker and needs no list of what is refused, only the words for
  each operation, which `tests/pedantic_test.py` holds against typed code's errors. Where a program is refused typed code names the first
  operation of `config["port"] + 1`; so does this.
- `narrow(T, x)` takes a class by its name; `narrow(list[int], x)` is refused.
- The options raise a tag in the program's own modules only. In installed packages and `stdlib/` it keeps its default, whatever
  `--pedantic` or its own option says, but that an option may turn it off there too.
- An ignore is judged (C8) only where its tag is not off and its code was checked, in the program's own modules.

## 5. Decisions

| Q | Question | Decision |
|---|---|---|
| Q1 | Where the project setting lives | (a) `build(pedantic=True)` + `warnings(...)` |
| Q2 | How many tags | tags by kind, 4.2 |
| Q3 | Never-called unannotated function | own tag `never-called`, not pedantic |
| Q4 | Unused locals and imports | pedantic errors, `_` names exempt; dead stores join them |
| Q5 | Non-exhaustive `match` | pedantic |
| Q6 | Dead exception handlers | pedantic: the raise sets over-approximate (2.5) |
| Q7 | `is` with a literal, and more | every CPython 3.14 SyntaxWarning is always an error, 2.0 |
| Q8 | Unknown tag in an ignore comment | an error always |
| Q9 | Pedantic in the test corpus | a separate `tests/pedantic/` first |

## 6. Testing

- `tests/pedantic/*.py` with `*.expected`, run by a `tests/pedantic_test.py` like
  `tests/warnings_test.py`: each file once without `--pedantic` (the warnings), once with it
  (the errors), and once with a per-tag override.
- The SyntaxWarning errors are rejects (`tests/rejects/`, the first line naming the error),
  each checked against CPython 3.14 emitting the warning (`python -W error::SyntaxWarning -c
  "compile(...)"`), so the list stays complete when CPython adds one.
- The existing corpus is not built with `--pedantic` yet (Q9); a later step may turn it on with
  `ignore[...]` where a case tests the construct.

## 7. Implementation plan

0.4 takes steps 1 to 4, 3a and 3b among them; the rest follows as there is room, each by itself.

Sizes: **S** under a day, **M** one to three days, **L** more. Each step updates COMPILER.md
"Warnings" and the SPEC.md lines it touches, and the tests of section 6.

| Step | Content | Size | Depends on |
|---|---|---|---|
| 1 | (built) **SyntaxWarnings as errors**: SW1–SW3 in `compiler/ocaml/src/syntax/lexer.ml` (invalid escape, invalid octal escape, number followed by a keyword) with CPython's text; SW5, SW8–SW10 given CPython's message and "perhaps" hint in the checker; rejects for SW1–SW10 and the CPython cross-check | M | — |
| 2 | (built) **B16**: a method defined twice in a class is a compile error | S | — |
| 3 | (built) **Tag machinery**: `Diag.tag` generalised to a list of tags with name, heading and default; `--pedantic` / `--no-pedantic`; per-tag options winning over pedantic; `build(pedantic=True)` and `warnings(...)` in snakehead.build; unknown ignore tag an error (C9); `unused-ignore` (C8); `tests/pedantic_test.py` | M | — |
| 3a | (built) **`untyped`** (2.7) | M | 3 |
| 3b | (built) **`unchecked-any`** (2.8) | S to M | 3, 3a |
| 4 | (built, but for C6) **`never-called`**: the D7 warning moved into the machinery (tag, ignore, options) | S | 3 |
| 5 | **`unused-value`** (B1, B2, B3): the statement's type and `Levels` in `Check` | S | 3 |
| 6 | **`unreachable`** (C1 from `Defassign`; A8 handler order) | M | 3 |
| 7 | **`suspicious`** (B4, B5, B6, B7, B9, B15): syntactic checks in the checker | M | 3 |
| 8 | **`unused`** (C2, C3, C4, C10): a read/write pass per body and per module, `_` and re-export exemptions | M | 3 |
| 9 | **`non-exhaustive`** (B10): the closed set of a match subject, the `case _` escape | M | 3 |
| 10 | **A7 dead handlers** under `unreachable`, by `Effects`' raise sets (2.5) | M | 3, 6 |
| 11 | **`always-raises` extensions**: A4 infinite recursion (path pass), A5 dict/set changed while iterated, A2 row by row (constant indexes, constant conversions, `.format` arity) | L (can split per row: S each) | 3 |
| 12 | **`late-binding`** (B11, B13), warnings only | M | 3 |

Steps 1 and 2 are independent of the rest and fix behaviour today; 3 is the base of 4–12, which
are independent of each other except 10 after 6.
