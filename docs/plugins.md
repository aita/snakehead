# Checks of your own

A project can add checks to the compiler: a rule of the project's, a use of a library that is wrong. A check is a Python
function. It is given each module of the program with the types that the compiler found, and says what it finds. It never
changes the program.

## A first check

`tools/rules.py`:

```python
from snakehead import plugin


@plugin.check(tag="game.float-equal")
def float_equal(module: plugin.Module, report: plugin.Report) -> None:
    for e in module.walk(plugin.Compare):
        if e.op == "==" and e.left.type == "float":
            report(e, "compare floats with math.isclose()")
```

`snakehead.build`, the [project file](options.md#in-the-project-file):

```python
build(checks=["tools/rules.py"])
```

Every `snakehead check`, `build` and `run` then says:

```
game.py:24:8: warning: compare floats with math.isclose() [game.float-equal]
```

`snakehead check --plugin tools/rules.py game.py` does it without a project file.

**A plugin is a program that runs when you compile**, with your rights, as a build script does. Only the project file
and the command line name one, never a comment in a source. The first time that a project's file names some, the compiler
asks:

```
snakehead.build names checks written in Python, which run with your rights when it is compiled: ./tools/rules.py
Run them, now and from now on in this project? [y/N]
```

- **Yes** is kept for that project file, by its path, in `~/.local/state/snakehead/trusted_projects`
  (`XDG_STATE_HOME`; `%LOCALAPPDATA%` on Windows). You are not asked again when the checks change.
- **No** stops the command. `--no-plugins` compiles without the checks.
- **Where nobody can answer**, as in a CI or an editor, it is an error: give `--trust-plugins`, which lets them run in
  that command and keeps nothing.

What `--plugin` names runs without a question, as you asked for it.

## What a check reports

`report(place, text)` gives a warning. `place` is a node, `plugin.Place(line)`, or the module for its file as a whole.

- `error=True` makes it an error, which stops the build.
- `hint="..."` adds a line that says what to write instead.

The tag is two or more names of `a-z`, `0-9` and `-`, with dots between.

## Leaving one out

| | |
|---|---|
| `# snakehead: ignore[game.float-equal]` | on that line |
| `# snakehead: no-plugins=game.float-equal, game.title` at the file's top | in that module |
| `# snakehead: no-plugins` at the file's top | no check of the project's in that module |
| `--no-plugins=TAG,...`, `--no-plugins` | on the command line, for the whole program |

A tag that no check of the project's has is an error in these. With `--pedantic`, so is an `ignore` that silences nothing.

The checks are made of the program's own modules: not of the standard library, nor of installed packages. They need a
program that compiles, as the types are known only then.

## The tree

The classes and their attributes have the names of CPython's [`ast`](https://docs.python.org/3/library/ast.html), and the tree is the
module as you wrote it. What is not as there:

| | |
|---|---|
| `Expression.type` | the type, as messages write it: `"int"`, `"list[str]"`, `"Player \| None"`. A narrowed name has the type that it has there. `None`: none was found, as in code that nothing reaches, or in a name that is only assigned or called |
| `Call.callee` | what is called, by its full name whatever the import calls it: `"time.sleep"`, `"shop.Cart.add"`, `"shop.Cart"` (an object made), `"str.upper"`, `"len"`. `None` where it is not known. A name of the first module begins with `__main__.` |
| `FunctionDef.parameters` | the parameters in one list, each with `name`, `kind`, `annotation`, `default` and `type` |
| `FunctionDef.returns_type`, `is_async` | the type of the result; whether it is an `async def` |
| `op` | a text: `"+"`, `"and"`, `"not in"` |
| `Compare` | one comparison: `left`, `op`, `right`. `a < b < c` is a `Chain`, with `operands` and `ops` |
| `Constant` | has a `kind` too: `"int"`, `"str"`... |
| `ExprStatement` | `ast.Expr`; `Expression` and `Statement` are the classes above all the others |

A node has `line` and `end_line` from 1, `column` and `end_column` from 0, its `parent`, `children()` and `walk(kind)`. A module
has `name`, `path`, `source`, `body` and `walk(kind)`. All of it is in
[`snakehead/plugin.py`](https://github.com/aita/snakehead/blob/main/cpython-compat/snakehead/plugin.py), which a type checker and an editor can read
with `cpython-compat` on their path.

This one finds a call that stops every task:

```python
@plugin.check(tag="game.blocking")
def blocking(module: plugin.Module, report: plugin.Report) -> None:
    for f in module.walk(plugin.FunctionDef):
        for call in f.walk(plugin.Call):
            if f.is_async and call.callee == "time.sleep":
                report(call, "time.sleep() stops every task", error=True, hint="await the engine's sleep()")
```

## How they run

- Under the `python3` on the path (3.11 or later; `PYTHON` names another), or, where there is none, on Snakehead's register VM.
  `SNAKEHEAD_PLUGINS_ON=vm` or `=python` says which. On the VM a plugin can use what Snakehead supports, and its start
  takes a few seconds.
- What is printed goes to the standard error.
- **Reports are kept** in the cache, and a check is called again when the module or a type in it, the plugin or a file it imports has
  changed. So a check must not depend on the modules it was called for before, nor on the time. A file that it reads,
  it reads by `plugin.read("words.txt")` (from the project file's directory), so that the compiler knows of it.
- A check that raises an exception stops the build.
