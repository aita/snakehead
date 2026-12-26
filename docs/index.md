# Snakehead

Snakehead compiles Python to C++20 and builds it into a native or WebAssembly program. Type hints are
optional: it infers the types, and code that has none to infer can be compiled as dynamic code. It supports
much of Python, not all of it, and is experimental: the language, the command line and the host API may change between
releases.

New here? Start with [Getting started](getting-started.md).

```{toctree}
:caption: Using Snakehead
:maxdepth: 1

getting-started
tutorial
usage
build
modules
differences
```

```{toctree}
:caption: The language
:maxdepth: 1

types
builtins
classes
concurrency
memory
```

```{toctree}
:caption: Libraries
:maxdepth: 1

stdlib
stdlib-port
```

```{toctree}
:caption: Hosts and C
:maxdepth: 1

hosts
```

```{toctree}
:caption: Developing Snakehead
:maxdepth: 1

internals
releases
release-notes
cpython-survey
spec-history
Specification <https://github.com/aita/snakehead/blob/main/SPEC.md>
The compiler's index <https://github.com/aita/snakehead/blob/main/COMPILER.md>
```

```{toctree}
:caption: Design notes
:maxdepth: 1

design/index
```
