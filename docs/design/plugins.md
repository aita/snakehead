# Plugins of the compiler: checks and rewrites of a project's own

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (checked 2026-12-26). Wanted by the owner; the shape below is not decided, and nothing is built. Not in 0.4.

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

A check's report is one of the compiler's: a warning, or an error if the plugin says so, silenced by `# snakehead: ignore[game.float-equal]`.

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
  for tools that want all of it (`snakehead emit hir`, `-X from-hir`: passes written in other languages work through it today).

## 4. Steps

| | Content | Rough size |
|---|---|---|
| 1 | Checks: the tree with types, reports and tags, the project file's lines | 1,000 lines |
| 2 | Rewrites: `expand`, the table of lines, kept results | 700 lines |
| 3 | Plugins that come with a library (a wheel says which it has; the project still names them) | 300 lines |

Checks first: they cannot break a program, and they show whether the tree is a good one. They could come in 0.5; rewrites after self-hosting.

## 5. Open

- The order between this and `comptime`: which of the two is wanted first.
- Whether a check may suggest a mend that `snakehead` applies when asked.
