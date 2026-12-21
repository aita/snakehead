# Visual scripts (planned)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: design only. Nothing here is built.** This note proposes a node-graph language on top
of Snakehead: graphs of nodes and wires that a person edits in a graph editor, and that become a
Snakehead program. Each decision below is marked **[Proposed]** until it is taken; the questions
left are at the end ("Open questions").

## 1. The idea in one paragraph

**A graph is another spelling of a typed Python module.** The graph file (`.snkgraph`) is the
source a person edits; `snakehead graph gen` writes the Python module it stands for, and from
there everything Snakehead already has applies unchanged: the module runs under CPython in
development, is checked by `mypy --strict` and by `snakehead check`, and is compiled to C++ for
the product (SPEC.md 1, 9.1). The graph language adds no semantics of its own: every node means
the Python it generates, so rule 3.1 ("the same result as under CPython") covers graphs without
a new oracle. What the graph adds is the editing model (nodes, typed pins, wires), the node
library read from a host's API description, and maps that lead every diagnostic, every
traceback line and every breakpoint back to a node.

```mermaid
flowchart LR
    g["graph<br/>(.snkgraph)"] -- "snakehead graph gen" --> py["typed Python<br/>(.py, generated)"]
    py --> check["snakehead check<br/>mypy --strict"]
    py --> cpy["CPython<br/>(development)"]
    py --> cc["snakehead compiler"] --> cpp["C++ / WebAssembly"]
    stub["host API<br/>(.pyi / .snkstub)"] -- "snakehead graph library" --> lib["node library<br/>(JSON)"]
    snki["user modules<br/>(.snki)"] --> lib
    lib --> ed["graph editor<br/>(a host's tool)"]
    ed <--> g
    py -. ".snkgmap: Python line → node" .-> ed
```

## 2. Why through Python source, and not a front end of its own

**[Proposed]** The graph is lowered to Python text, not to the compiler's HIR.

- **Rule 3.1 for free.** A graph's meaning is its Python's meaning; the corpus harness that
  compares compiled programs with CPython tests graphs as it tests `.py` files.
- **One front end.** Type checking, inference, effects, escape analysis, the source map and the
  build cache stay one implementation. A second front end would have to keep pace with every
  section of SPEC.md 3 and 4.
- **Development without a C++ compiler.** In development a host runs the generated module under
  CPython (9.1): an edit is visible after `gen` and a reload, in milliseconds, not after a C++
  build.
- **Mixing with text.** A graph calls functions of ordinary `.py` modules, and `.py` modules
  import a graph's module, since it is one. A team writes the hot or tricky parts as text and
  the glue as graphs.
- **An exit.** A project that outgrows its graphs keeps the generated Python, which is
  readable (section 6), and edits it from then on.

The cost: the editor's feedback goes through a generated file and two maps (section 8), and
graph constructs are limited to what has a readable Python spelling (section 5).

## 3. Vocabulary

- **Graph module**: one `.snkgraph` file; it generates one Python module of the same name.
- **Graph**: one body inside a graph module: a function, a method, or an event handler (an
  override of a host class's virtual, 9.4 C2).
- **Node**: one operation: a call, an operator, a literal, a variable read or write, a control
  construct. A node has **pins**.
- **Exec pins** (white, in and out) order the nodes that have effects; **data pins** (coloured
  by type) carry values. A node with no exec pins is **pure**.
- **Wire**: from one output pin to one input pin. A data input takes at most one wire; without
  one it takes the literal stored on the pin (its default).
- **Entry node**: where a graph starts (the function's parameters as output pins). **Return
  node**: where it ends (its result as input pins).

## 4. The graph file

**[Proposed]** JSON, UTF-8, with a fixed key order and one node or wire per line, so that a
diff and a merge read well. Positions and comments are kept apart from the meaning (`layout`),
so moving nodes never conflicts with an edit of the logic in a way a tool cannot resolve.

```json
{
  "snakehead-graph": 1,
  "module": "player",
  "imports": ["game"],
  "classes": [
    {"name": "Player", "base": "game.Actor", "fields": [
      {"name": "speed", "type": "float", "default": 120.0},
      {"name": "jumps", "type": "int", "default": 0}
    ],
    "graphs": [
      {"id": "g1", "kind": "override", "name": "update", "nodes": [
        {"id": "n1", "op": "entry"},
        {"id": "n2", "op": "call", "ref": "game.Input.axis", "pins": {"name": "\"horizontal\""}},
        {"id": "n3", "op": "binop", "ref": "*"},
        {"id": "n4", "op": "get", "ref": "self.speed"},
        {"id": "n5", "op": "call", "ref": "game.Actor.move"},
        {"id": "n6", "op": "if"},
        {"id": "n7", "op": "call", "ref": "game.Input.pressed", "pins": {"name": "\"jump\""}},
        {"id": "n8", "op": "call", "ref": "player.Player.jump"}
      ], "wires": [
        ["n1.exec", "n5.exec"], ["n2.result", "n3.a"], ["n4.value", "n3.b"],
        ["n3.result", "n5.dx"], ["n5.then", "n6.exec"], ["n7.result", "n6.condition"],
        ["n6.true", "n8.exec"]
      ]}
    ]}
  ],
  "functions": [],
  "layout": {"n1": [0, 0], "n2": [-220, 80], "...": []}
}
```

- **Node ids are stable** (`n` and a number never reused in the file): they are the key of
  every map, breakpoint and diagnostic, and survive renames and moves.
- **`ref` names what a node calls** by its Python path (`module.Class.member`), the same name
  the node library gives it (section 7). A ref the library no longer has is kept and reported
  (section 8), never dropped.
- **Pin literals are Python expressions of a literal** (`"\"jump\""`, `120.0`, `Direction.LEFT`):
  the generator checks that each is a literal, an Enum member or a constant of a frozen value
  dataclass (the constants of N5, SPEC.md 3.6), and writes it as it is.
- **Types are Python annotations** (`float`, `list[game.Actor]`, `snakehead.i32`,
  `game.Actor | None`): nothing in the graph language names a type Python cannot.

## 5. What a graph can say

The constructs and the Python each one becomes. **[Proposed]** for all of them; the table is
the language, as SPEC.md 3.4 is Python's.

| node | Python |
|---|---|
| entry of a function / method / override | `def name(self, a: A) -> R:` |
| return | `return x` (a tuple for several result pins; a `NamedTuple` when they are named) |
| call of a function, method, constructor | `f(a, b=c)`; a call with no exec pins (a function the library knows is pure, section 7) is a pure node |
| property / field get, set | `o.x`, `o.x = v` |
| variable get, set (graph-local) | a local; set is a statement |
| operator (`+`, `<`, `and`, `not`, `in`, ...) | the operator; pure |
| literal, Enum member, `None` | the literal |
| if | `if c: ... else: ...` |
| sequence (then 0, then 1, ...) | statements in order |
| for each | `for x in xs:` (pins: element, index through `enumerate`; break) |
| range loop | `for i in range(a, b, step):` |
| while | `while c:` |
| match on an Enum / a union | `match v:` with a `case` per output pin |
| try | `try: ... except E as e: ... finally: ...` |
| wait (latent node) | `await w` or `yield w` (section 5.3) |
| bind (a method as a value) | `self.on_hit` passed where a `Callable` is taken (a handler the host keeps, 9.5 S5) |
| Python expression (escape hatch) | the expression text, checked by the generator to be one expression over the node's input pins |

Not in graphs, at first: closures over graph locals, comprehensions (a for-each with an append
says the same), generics of the graph's own, `global`, `del`, `with` (a host's resources are
reached through try nodes or through functions written in text). Each can be added later as a
node with one Python spelling.

### 5.1 Exec flow must be structured

Python has no goto, so exec wires must describe structured code. **[Proposed]** The rule: each
exec input takes one wire, except a node where every path of one control node's branches meets
(the point that post-dominates them inside the same body); there the generator places the node
after the `if`, `match` or `try`. Any other join is an error at the joining node, with the fix
"make it a function" (one click in the editor: the nodes after the join become a graph of
their own, called from each path). An exec wire that leaves a loop body to a node outside it is
a `break` only through the loop node's own `break` input; otherwise it is an error.

### 5.2 When a pure node is evaluated

**[Proposed]** A pure node is evaluated once per exec node that reads it, in the order of that
node's input pins, just before the exec node runs. The generator writes it inline into the
argument when it is read once and cheap, and into a local named after its output (section 6)
when it is read by several pins of one exec node. A pure node read by two exec nodes is
evaluated twice (the second sees what the first did). This is the rule a reader of the graph
can predict from the wires alone; the alternative (once per graph run, cached) needs the
reader to know which exec node ran first, and gives a stale value in loops.

The output of a node with exec pins is evaluated once, when the node runs, and is a local from
then on; reading it before the node has run on every path is an error ("may be read before
`move` runs"), the same rule mypy and the compiler apply to a possibly unbound local.

### 5.3 Waits: latent nodes

A host whose API has awaitables (9.4 C6) gives nodes that suspend: "wait 0.5 s", "load this
file", "wait for the signal". **[Proposed]**

- A graph with a latent node on any path generates an `async def` (or, when the host's waits
  carry no value and the host runs generators as tasks, a generator, 9.4 C6 "Typing in the
  subset"). The node library says which, per host.
- A latent node's outputs are the awaited value (`x = await load(path)`); its exec output
  continues after the wait.
- Starting such a graph from another is a call node with the host's spawn function (the
  host's tasks, 9.3 rule 3); calling it from a plain graph without spawning is an error with
  that fix.

### 5.4 Variables, fields and classes

- **Fields** are the class's fields (with defaults), generated as a dataclass when the base
  allows it and as assignments in `__init__` otherwise. The inspector of the editor edits their
  defaults.
- **Graph-local variables** are Python locals of the generated function.
- **A graph module holds classes and functions only**; a module-level statement other than
  imports, constants and definitions is not a graph construct (no setup code at import).

## 6. The generated module

**[Proposed]** The generator writes code a person can read, review and, if they choose, take
over:

- a header line: `"""Generated by snakehead graph gen from player.snkgraph; do not edit."""`;
- names from the graph: a local for a node's output is the pin's name, then the node's title
  (`axis`, `speed_x`), with a number only on a clash; never `n12_out0`;
- one statement per exec node, in exec order; pure nodes inline where section 5.2 allows;
- formatted by the formatter (`snakehead fmt`, `ruff format`'s output);
- hints everywhere (`mypy --strict` passes on every generated module, or the generator has a
  bug: section 9 tests it).

For the graph of section 4:

```python
"""Generated by snakehead graph gen from player.snkgraph; do not edit."""

from dataclasses import dataclass

import game


@dataclass
class Player(game.Actor):
    speed: float = 120.0
    jumps: int = 0

    def update(self) -> None:
        self.move(game.Input.axis("horizontal") * self.speed)
        if game.Input.pressed("jump"):
            self.jump()
```

**Where it lives.** **[Proposed]** beside the graph (`player.py` next to `player.snkgraph`), so
that CPython imports it with no import hook and a review shows both. `snakehead graph gen
--check` fails when a generated file is not what its graph generates (as `stubgen --check`
does), for CI. `snakehead build` and `run` accept a `.snkgraph` and generate first.

## 7. The node library

The editor's palette is not written by hand: **[Proposed]** `snakehead graph library` reads the
program's modules and writes one JSON description of every node it can offer.

- **From a host's API description** (the stub, 9.1, 9.2): functions, classes, constructors,
  methods, properties; overridable virtuals become the events a class graph can implement.
- **From the program's own `.py` modules**, through their interface summaries (`.snki`,
  build.md "The build cache"): their public functions and classes, so text and graphs mix.
- **From the language**: operators, the built-in functions and the standard modules Snakehead
  ships (`math`, `random`, ...), and the control nodes of section 5.

Each entry carries what the editor needs and the compiler already knows:

- the ref, display name, category (the module path by default) and docstring;
- the pins: names, types, defaults, keyword-only or not;
- **purity and effects**: a node is offered as pure only when the compiler's effects say it
  neither raises nor changes anything outside its result (the `noalloc` / `noraise` facts,
  4.5, and a list of known pure built-ins); `may raise` lists the classes (shown on the node,
  and offered as the clauses of a try node); `reenters`, `allocates` and `async` are shown as
  badges, and `async` makes it latent (5.3);
- generic pins (a type variable) as wildcards that take the type of their first wire
  (`list.append`, `len`, `max`).

How a host names a category or a display name other than the Python path is open (question 4).

## 8. Feedback: diagnostics, tracebacks and debugging, back to nodes

Every message a person sees points at a node, never at the generated Python unless they ask.

- **The graph map.** `gen` writes `<module>.snkgmap` beside the module: plain text, as the
  source map (SPEC.md 7.5): `snakehead-graphmap 1`, then `<Python line> <first col> <last col>
  <node id>` records. With the source map, a C++ line leads to a Python line and that to a node.
- **Errors before generation** are the generator's own, each on a node or a wire: a wire whose
  types do not match, a missing input, a join that is not structured (5.1), a ref the library
  no longer has, a literal that is not a literal.
- **Errors after generation** are `snakehead check`'s and mypy's on the generated module; `gen`
  runs the checker and rewrites each message's location through the graph map. **[Proposed]**
  `snakehead graph check --json` prints them as `{node, pin, severity, message}` for the editor.
- **Tracebacks.** An uncaught exception's report (4.8) is CPython's text with Python lines;
  `snakehead graph symbolize` adds the graph and node to each frame (`player.snkgraph, update,
  node n5 "move"`), after `snakehead symbolize` where WebAssembly needs it.
- **Breakpoints and watching wires** run under CPython in development (`sys.monitoring` line
  events on the lines of a node), where locals carry the names of section 6, so the value on a
  wire is the local of its output. In a compiled build, breakpoints are the C++ debugger's on
  the lines the two maps give; watching wires there is not planned.

## 9. Testing

As everything else in Snakehead, against CPython (SPEC.md 8). **[Proposed]**

- **`tests/graphs/`**: graph files and their expected Python (golden files, as `tests/golden`),
  so that a change of the generator shows as a diff of readable code.
- Every graph test's module also runs through the corpus harness: compiled and under CPython,
  same output.
- `mypy --strict` over every generated module.
- Generator unit tests for 5.1 (structured joins, the "make it a function" rewrite) and 5.2
  (when a pure node is inlined, when it is a local).
- A round trip of the library: every entry of the library of `tests/hosts/*` builds a one-node
  graph that generates and checks.

## 10. Where the pieces live

**[Proposed]**

- **In Snakehead**: the graph format and its JSON schema (`docs/graphs.md` once built), the
  generator, the library writer, `graph check`, the maps and `graph symbolize`, as a part of
  the compiler (OCaml, `compiler/lib/graph/`), since they reuse its parser, printer, checker and
  interface summaries. The CLI is `snakehead graph gen | check | library | symbolize`.
- **An editor protocol** (later step): `snakehead graph serve`, JSON-RPC over stdin and stdout,
  that keeps the library and the checked state in memory and answers per edit ("type of this
  pin", "what can connect here", "diagnostics"), so that an editor does not start a process
  per keystroke.
- **Not in Snakehead**: the graph editor itself. It is a host's tool, as a host's own editor
  is: it reads the library and writes `.snkgraph` files, and needs nothing else from
  Snakehead. A small reference editor (one web page that loads a library and edits a graph)
  may live under `tools/` to test the protocol; it is not a product.

## 11. Steps

| step | contents |
|---|---|
| G0 | this note; the decisions of section 12 |
| G1 | the file format, `graph gen` for functions: entry, return, calls, operators, literals, locals, if, sequence, loops; `tests/graphs/` |
| G2 | classes, fields, overrides of host virtuals; the library from stubs and `.snki` |
| G3 | the graph map, `graph check --json`, `graph symbolize` |
| G4 | match, try, latent nodes (async and generator tasks) |
| G5 | `graph serve`, and the reference editor in `tools/` |
| G6 | breakpoints and wire values under CPython |

## 12. Open questions

1. **Pure-node evaluation** (5.2): once per reading exec node (proposed), or once per graph run?
2. **Joins** (5.1): is the post-dominator rule enough, or are explicit "join" nodes clearer to
   a reader?
3. **Format**: JSON (proposed) or a text form closer to Python (one line per node), which
   diffs better but needs its own parser? Layout in the same file (proposed) or beside it?
4. **Names for people**: how a host gives a node a display name, a category, pin labels and
   hidden-by-default pins without breaking 3.1 (a typed decorator of the support package, a
   tag through `Annotated` (N5), or a side file of the host's API description, 9.2).
5. **Text to graph**: is importing a restricted `.py` function as a graph worth it (the
   generator's inverse, only on code in the shape of section 6), or is the exit one-way?
6. **Hot reload**: what a host keeps of a running object when its graph module is generated
   again under CPython (fields added, removed); a host's question, but the generator could
   help (a list of the fields that changed).
7. **Generated files in version control**: beside the graph (proposed), or only in the build
   directory, with an import hook for CPython?
