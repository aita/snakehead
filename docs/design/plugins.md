# Plugins of the compiler: checks and rewrites of a project's own

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (2026-12-31): checks, step 1 of section 4, for 0.5, by the owner's word ("checks go into 0.5"). [plugins.md](../plugins.md)
says how they are used. Rewrites are proposed, with no version, and nothing of them is built. The owner had not decided the shape of
the checks: what was chosen in building them is listed in section 6, **[Proposed]** still but for C12.

**Goal.** A project, or a library, adds its own steps to the compiler: **checks** (a rule of the project's, a use of a library that is
wrong) and **rewrites** (a file in another notation, code made from a schema). A plugin is written in Python.

## 1. Two kinds, kept apart

| | Reads | Gives | May change the program |
|---|---|---|---|
| **Check** | the modules' trees with the types that were found | reports: a place, a text, a tag | never |
| **Rewrite** | the source of the modules it is named for, before they are parsed | Python source | yes |

They are apart so that a project that uses checks alone knows that its program is untouched.

```python
from snakehead import plugin

@plugin.check(tag="game.float-equal")
def float_equal(module: plugin.Module, report: plugin.Report) -> None:
    for e in module.walk(plugin.Compare):
        if e.op == "==" and e.left.type == "float":
            report(e, "compare floats with math.isclose()")
```

(Built as written here.) A check's report is one of the compiler's: a warning, or an error if the plugin says so, silenced by `# snakehead: ignore[game.float-equal]`.

## 2. Rules for rewrites

[comptime.md](comptime.md), section 6, refuses macros over syntax trees, for three reasons: the program is no longer the Python its file
shows, CPython does not run it, and type checkers do not see it. They stay true, so a rewrite is held to these:

- **P1. Its result is Python source, in a file.** `snakehead expand app.py` writes it. The compiler, mypy, an editor and a debugger are
  given the same file, and CPython runs it. The type check comes after, on what was made: a rewrite cannot get past it.
- **P2. Only what is named is rewritten**: a suffix of its own (`.pysql`), or a module that says so in a comment. No other module is given to it.
- **P3. Errors lead back** to the line that was written: a rewrite keeps the lines, or gives a table of them.
- **P4. Order is written.** Several rewrites of one module run in the order the project names them.

Code that only adds methods to a class needs none of this: that is `comptime`, typed, and the same under CPython with no file made.

## 3. How a plugin runs

- **Named by the project file or the command line only** (`checks=["tools/rules.py"]` in `snakehead.build`). A comment in a source may say which of them
  applies to it; it cannot bring one in. A plugin is a program that runs when compiling, with the rights of the user; it is not in a sandbox,
  as a build script is not. Compiling a file someone sent must not run anything.
- **A process beside the compiler**, which is asked in JSON: today's compiler is written in OCaml, the plugin in Python. It runs on Snakehead's VM
  (no CPython is needed), or under CPython. Once the compiler is Python itself, the same functions can be called directly.
- **Kept results.** A module's reports and its rewritten source are used again while the module, the plugin's own files and the
  files that it said it read are the same.
- The interface is a small tree of its own with a version, not the HIR: the [HIR as JSON](hir-json.md) changes with the compiler, and remains
  for tools that want all of it (`snakehead hir`, `--from-hir`: passes written in other languages work through it today).

## 4. Steps

| | Content | Rough size |
|---|---|---|
| 1 | (built) Checks: the tree with types, reports and tags, the project file's lines | 1,000 lines |
| 2 | Rewrites: `expand`, the table of lines, kept results | 700 lines |
| 3 | Plugins that come with a library (a wheel says which it has; the project still names them) | 300 lines |

Checks first: they cannot break a program, and they show whether the tree is a good one. Rewrites after self-hosting.

## 5. Open

- The order between rewrites and `comptime`: which of the two is wanted first.
- Whether a check may suggest a mend that `snakehead` applies when asked.

## 6. What was chosen for the checks

Each but C12 is **[Proposed]**: built so, and the owner's to change.

- **C1. Names.** `build(checks=[...])` as in section 3; on the command line `--plugin FILE`, once for each, since `--checks` is already the
  report on index checks. `--no-plugins` leaves them out, `--no-plugins=TAG,...` some.
- **C2. The comment that says which apply** (section 3) says which do not: `# snakehead: no-plugins`, or `no-plugins=TAG, TAG`. Every check applies to
  every module otherwise.
- **C3. A tag has a dot** (`game.float-equal`), so it is never one of the compiler's, today's or a later one. An `ignore[...]` of such a tag is
  accepted in a project without checks; in one with checks, one that none of them has is an error, as for the compiler's.
- **C4. The level is the report's**: `report(place, text, error=True, hint="...")`. Neither `--pedantic` nor `warnings(...)` changes it.
- **C5. The tree** has the names of CPython's `ast` and is the module as written, not what the compiler makes of it. It differs where a
  check would have to do work that is the same in each: a comparison of two is one node (a longer one is a `Chain`), operators are texts,
  parameters are one list. Its version is 1 (`plugin.VERSION`, `Plugin_tree.version`).
- **C6. Types are texts**, as in messages; a function compiled for several types has all of them with ` | ` between. `Call.callee` is the full name of
  what is called: a rule about a library needs it more than any type.
- **C7. Which modules**: the program's own, as for the warnings that `--pedantic` raises: not `stdlib/`, nor installed packages.
- **C8. When**: after a program passed, in every command that compiles one (`check`, `build`, `run`, `cpp`, `hir`, `vm`, `test`), not in `annotate` nor at the REPL.
- **C9. Where**: under CPython where there is one, else on the register VM (`SNAKEHEAD_PLUGINS_ON`). Section 3 names the VM first. CPython starts in
  50 ms and has every library; on the VM the plugin is compiled each time a module has changed, about 4 s, and shvm is built once.
  `plugin.py` is one file for both.
- **C10. Kept results** are by module, in the user's cache: the key is the module's tree with its types, so that a change elsewhere counts where it
  changes a type here. A check may not carry anything from one module to the next. Files that it reads are named by `plugin.read()`.
- **C11. A check that fails** (an exception, a file with an error) stops the build.
- **C12. Whether they may run is asked once for each project** (the owner, 2026-12-31: as recommended). A project file may be someone else's, and
  `snakehead check` ran nothing before there were checks. Yes is kept in the user's state directory, by the project file's real path. Where nobody
  can answer, it is an error, and `--trust-plugins` lets them run in that command alone. `--plugin` is not asked about: who gives it asks for it.
  **[Proposed]** in it: a check that changes later is not asked about again; no stops the command, so that checks are never left out in silence.

**Not built**: a check of the whole program at once (each sees one module); comments in the tree (`module.source` has the text); a mend that is applied (section 5);
the type of a name that is assigned (its value has one).

**Tests**: `tests/plugins_test.py`. The trees of the 1,535 programs of `tests/corpus` and `tests/cases` that compile are CPython's, node by node.
