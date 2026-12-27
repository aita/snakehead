# PyPy's app-level tests

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

`tests/pypy_apptests.py` runs the test functions of PyPy's `apptest_*.py` files (MIT,
[pypy/pypy](https://github.com/pypy/pypy/tree/3ce8ee955977343ff96902fdedbc5dad535d0f95), branch
`py3.11`): the interpreter's, the object space's and those of `_collections`, `itertools`, `struct`
and `__builtin__`. Each function is a program of its own, run as dynamic code and compared with
CPython 3.14.6.

```
python tests/pypy_apptests.py                      # the register VM, held against tests/pypy_apptests_vm.status
python tests/pypy_apptests.py --engine cpp         # the C++ path, held against tests/pypy_apptests_cpp.status
python tests/pypy_apptests.py --update             # enter what the run gives
python tests/pypy_apptests.py --show apptest_list.py::test_eq   # the program made of a test
python tests/pypy_apptests.py --markdown           # the table below
```

The files are fetched into `build/`, never committed. A test is **not counted** where CPython does
not pass its program (it is of PyPy's own behaviour, or needs pytest), or where it uses
`__pypy__`, takes a fixture, is decorated or skips itself. The rest are `same`, `part` (something is
refused, the rest runs as under CPython), `rejected` or `differs`, as in
[cpython-survey.md](cpython-survey.md), whose machinery the tool shares.

## Last run (2026-12-26)

| | same | part | differs | rejected | not counted |
|---|--:|--:|--:|--:|--:|
| register VM | 243 | 286 | 28 | 541 | 147 |
| C++ path (clang 18) | 242 | 269 | 21 | 566 | 147 |

A test whose program the engine dies on, with no message, counts as `differs`. The C++ run takes
about 8 minutes on 4 cores, the VM's a little over one.

## Where the C++ path differs from the VM

Each program begins with `# snakehead: dynamic` unless it is typed.

**A `dict` whose values are `None`** does not compile, typed or dynamic, once `len()` is taken:

```python
d = {1: None}
print(len(d))  # C++: dict.hpp: error: cannot form a reference to 'void'
```

**`x *= n`** of a list by an object with `__rmul__` and `__index__`: C++ repeats the list, the VM
dies with a segmentation fault.

```python
class N:
    def __rmul__(self, other):
        return 42

    def __index__(self):
        return 3


x = [2]
x *= N()
print(x)  # CPython: 42; C++: [2, 2, 2]; VM: segmentation fault
```

**A generator of lambdas over its own loop variable** does not compile; the VM dies:

```python
g = (lambda: x for x in range(3))
print(next(g)())  # CPython: 0; VM: segmentation fault; C++: does not compile
```

**`(a): int` in a function** does not compile ("no viable conversion from 'Int' to 'Any'"), where the
VM prints 0 (below).

**`throw()` with an instance and a value** raises the instance on the C++ path:

```python
def gen():
    yield 1


g = gen()
next(g)
try:
    g.throw(NameError("Error"), "error")  # CPython and the VM: TypeError; C++: NameError
except TypeError:
    print("TypeError")
except NameError:
    print("NameError")
```

**Attributes of functions, methods, generators and built-ins** (`f.__defaults__`, `g.gi_frame`,
`m.__doc__`, `hasattr(f, ...)`) do not run on the C++ path, and say so. This is most of the tests
that are `part` or `rejected` there and not on the VM. So the VM's wrong `hasattr` below is a refusal
on C++, and its `__qualname__` likewise.

## Wrong results that nothing announces

Each program below begins with `# snakehead: dynamic` unless it says otherwise. Found through the
tests that differ on the register VM, and reduced by hand.

**`tee` of a `tee` iterator** (typed code too, both paths):

```python
from itertools import tee

a = tee("xyz", 1)[0]
b, c = tee(a)
print(next(a), next(b), next(c))  # CPython: x x x; Snakehead: x y y
```

**A local declared without a value** is 0, and `(a): int`, which in CPython declares nothing, makes
the name a local:

```python
def f():
    a: int
    print(a)  # CPython: UnboundLocalError; Snakehead: 0


a = 5


def g():
    (a): int
    return a  # CPython: 5; Snakehead: 0
```

**`hasattr` of a function's attributes**:

```python
def f(): pass


print(hasattr(f, "__code__"), hasattr(f, "__class__"))  # CPython: True True; Snakehead: False False
```

**`self` passed by keyword to a bound method with `**kw`** is taken:

```python
class A:
    def func(self, **kw):
        return kw


func = A().func
print(func(self=23))  # CPython: TypeError; Snakehead: {'self': 23}
```

**`is` of an immutable value that an operation gives back**:

```python
t = (1, 2, 3)
s = "abc"
print((t * 1) is t, s * 1 is s, s.replace("z", "y") is s)  # CPython: True True True; Snakehead: all False
```

**Names and reprs**:

```python
print(list.append.__qualname__)  # CPython: list.append; Snakehead: append
print(repr([].append))  # <built-in method append of list object at ...>; Snakehead: <builtins.builtin_function_or_method object at ...>


def outer():
    def gen():
        yield 1
    return repr(gen())  # <generator object outer.<locals>.gen ...>; Snakehead: <generator object gen_gen ...>


class B:
    def f(self): pass


print(type(B.f))  # <class 'function'>; Snakehead: <class 'builtin_function_or_method'>
```

**A codec name that holds surrogates** is taken for `utf-8`:

```python
print("abc".encode("utf-8\udce2\udc80\udc9d"))  # CPython: UnicodeEncodeError; Snakehead: b'abc'
```

**`Struct.size` before `__init__`**, in a subclass of `struct.Struct`, is 0 where CPython has -1.

## Differences that are not counted as findings

- A bytearray with a live `memoryview` is resized, where CPython raises `BufferError` (typed code
  too): a decided difference ([differences.md](differences.md)). 3 tests.
- An error with another text than CPython's (the function's name missing before "got multiple
  values" and "argument after **", `'type' object is not subscriptable` for `int[int]`), or a
  refusal at run time that says it is one (`C.m(1)` of an int, `throw()` of a class as a value).

## By file, on the register VM

| file | tests | same | part | differs | rejected | not counted |
|---|--:|--:|--:|--:|--:|--:|
| interpreter/test/apptest_annotations.py | 26 | 0 | 1 | 2 | 9 | 14 |
| interpreter/test/apptest_annotations_string.py | 6 | 0 | 0 | 0 | 1 | 5 |
| interpreter/test/apptest_buffer.py | 6 | 0 | 3 | 2 | 1 | 0 |
| interpreter/test/apptest_class.py | 16 | 0 | 8 | 0 | 7 | 1 |
| interpreter/test/apptest_coroutine.py | 53 | 0 | 11 | 0 | 40 | 2 |
| interpreter/test/apptest_descrtypecheck.py | 2 | 0 | 0 | 0 | 2 | 0 |
| interpreter/test/apptest_exceptions.py | 26 | 6 | 5 | 0 | 12 | 3 |
| interpreter/test/apptest_exctable_dis.py | 9 | 0 | 3 | 0 | 0 | 6 |
| interpreter/test/apptest_exec.py | 25 | 0 | 6 | 0 | 18 | 1 |
| interpreter/test/apptest_extcall.py | 5 | 1 | 1 | 3 | 0 | 0 |
| interpreter/test/apptest_function.py | 93 | 12 | 17 | 8 | 45 | 11 |
| interpreter/test/apptest_generator.py | 67 | 30 | 4 | 2 | 31 | 0 |
| interpreter/test/apptest_nestedscope.py | 18 | 5 | 5 | 1 | 7 | 0 |
| interpreter/test/apptest_pycode.py | 5 | 0 | 1 | 0 | 3 | 1 |
| interpreter/test/apptest_pyframe.py | 64 | 0 | 14 | 0 | 29 | 21 |
| interpreter/test/apptest_raise.py | 54 | 11 | 15 | 0 | 25 | 3 |
| interpreter/test/apptest_settrace_jump.py | 1 | 0 | 0 | 0 | 0 | 1 |
| interpreter/test/apptest_sys_settrace.py | 142 | 0 | 57 | 0 | 60 | 25 |
| interpreter/test/apptest_traceback.py | 8 | 0 | 2 | 0 | 0 | 6 |
| interpreter/test/apptest_unraisable.py | 4 | 0 | 0 | 0 | 0 | 4 |
| interpreter/test/apptest_with_leak.py | 9 | 0 | 3 | 0 | 4 | 2 |
| module/__builtin__/test/apptest_compile.py | 22 | 0 | 4 | 0 | 15 | 3 |
| module/__builtin__/test/apptest_descriptor.py | 5 | 0 | 1 | 0 | 4 | 0 |
| module/__builtin__/test/apptest_operator.py | 3 | 1 | 0 | 0 | 2 | 0 |
| module/__builtin__/test/apptest_print.py | 3 | 2 | 1 | 0 | 0 | 0 |
| module/_collections/test/apptest_defaultdict.py | 14 | 0 | 0 | 0 | 14 | 0 |
| module/_collections/test/apptest_deque.py | 42 | 0 | 3 | 0 | 38 | 1 |
| module/_collections/test/apptest_ordereddict.py | 10 | 0 | 1 | 0 | 7 | 2 |
| module/itertools/test/apptest_itertools.py | 9 | 1 | 3 | 1 | 3 | 1 |
| module/struct/test/apptest_struct.py | 42 | 24 | 10 | 1 | 4 | 3 |
| module/struct/test/apptest_structbuffer.py | 2 | 0 | 0 | 0 | 0 | 2 |
| objspace/std/test/apptest_boolobject.py | 9 | 1 | 4 | 0 | 4 | 0 |
| objspace/std/test/apptest_bytearrayobject.py | 5 | 1 | 1 | 0 | 3 | 0 |
| objspace/std/test/apptest_callmethod.py | 10 | 0 | 10 | 0 | 0 | 0 |
| objspace/std/test/apptest_complexobject.py | 36 | 0 | 2 | 0 | 31 | 3 |
| objspace/std/test/apptest_contains.py | 2 | 2 | 0 | 0 | 0 | 0 |
| objspace/std/test/apptest_fstring.py | 21 | 1 | 3 | 0 | 10 | 7 |
| objspace/std/test/apptest_instmethobject.py | 5 | 2 | 0 | 1 | 2 | 0 |
| objspace/std/test/apptest_iterobject.py | 21 | 7 | 7 | 0 | 4 | 3 |
| objspace/std/test/apptest_list.py | 15 | 14 | 0 | 0 | 1 | 0 |
| objspace/std/test/apptest_memoryobject.py | 18 | 2 | 6 | 1 | 8 | 1 |
| objspace/std/test/apptest_operation.py | 1 | 0 | 1 | 0 | 0 | 0 |
| objspace/std/test/apptest_stringformat.py | 68 | 36 | 13 | 0 | 13 | 6 |
| objspace/std/test/apptest_tuple.py | 24 | 11 | 4 | 1 | 8 | 0 |
| objspace/std/test/apptest_typeobjject.py | 8 | 0 | 2 | 0 | 6 | 0 |
| objspace/std/test/apptest_unicode.py | 122 | 69 | 19 | 3 | 28 | 3 |
| objspace/std/test/apptest_userobject.py | 24 | 0 | 10 | 0 | 14 | 0 |
| objspace/test/apptest_binop_overriding.py | 1 | 0 | 1 | 0 | 0 | 0 |
| objspace/test/apptest_descriptor.py | 9 | 0 | 2 | 0 | 6 | 1 |
| objspace/test/apptest_descroperation.py | 55 | 4 | 22 | 2 | 22 | 5 |
| **total** | 1245 | 243 | 286 | 28 | 541 | 147 |
