# The quick way through a small function

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-30): functions, methods, expressions and loops of dynamic code. For 0.4. It is the companion of the
[quick copy of a loop](quick-loops.md), which is for arrays of numbers.

```python
class Vec:
    def __init__(self, x, y, z): self.x = x; self.y = y; self.z = z
    def dot(self, other): return self.x * other.x + self.y * other.y + self.z * other.z
    def scale(self, k): return Vec(k * self.x, k * self.y, k * self.z)
    def normalized(self): return self.scale(1.0 / math.sqrt(self.dot(self)))
```

Nobody says what `x` is, so each `*` asks what its operands are, each result is a boxed value, each call sets up a frame, and `other.x`
looks for the class of `other` again and again. `compiler/ocaml/src/lower/twin.ml` writes in front of the body the function as it is where
all goes as it nearly always does: with floats, or small ints, in registers.

```cpp
Vec* Vec::normalized()
{
    if (py::quick_room(2)) {
        while (true) {
            const Any x_1 = this->x;
            double real_1 = 0.0;
            if (!py::dyn::quick_real(x_1, real_1))
                break;                                    // to the body
            ...
            const double ratio_1 = 1.0 / std::sqrt(real_9);
            return py::quick_made<Vec, &Vec::x, &Vec::y, &Vec::z>(py::box(ratio_1 * real_1), ...);
        }
    }
    ...                                                   // the body, as without
}
```

## How it is made

An evaluator goes through the checked program (HIR) with values that say what is known of them: a machine int, a double, a bool, None, an object of a
class, one of a family of classes, an object **made here**, a tuple made here, an `Any` not looked at yet. An `int | float` is taken as an `Any` that holds one of the two, an
object of a union as one of a family of classes. It is written in
continuation-passing style: at each `if` both ways are followed to the end of the function, and at a call the evaluation goes on in the callee's body. So

- a call costs nothing, and the callee is compiled for what its arguments are at this place;
- a method of an object whose class is not known has one way for each class that has the method (at most 8);
- an object made here is the values of its fields, and becomes an object only where it is returned or stored. Most vectors of a ray
  tracer never do;
- what was read or tested once is known to the end: a field's value, an `Any`'s class, the answer of a comparison.

A store into a list waits as one into a field does (`Put`): its place is tested, and that the list is no copy of another (`quick_owned`). After it no item of any list is read, since it may be the
same one. In a module without an `Any` a quick way is made for one reason alone: a function that stores into a list and has a way that is seldom taken, as an `append` that seldom grows, whose frame
that way alone needs. An object of a class of which the module's C++ knows only the name is passed on as it is.

It stops with no quick way (`No`) at whatever it has no rule for, and at a size (`most_total`: 400 steps for a function, 200 for an
expression), so that the code does not grow without end. Arithmetic is written up to three times, and the first that ends in more places is kept beside
the last: numbers of which only the value matters (`Real`: an int is taken as the double of its value, while it is exact), floats, and any numbers.

The same evaluator makes a quick way

- before the **body** of a function or a method;
- before one **statement** of a body that has none itself: the value of an assignment, of an `if` or a `return`, a call in a loop. What follows goes on from
  its value, or, where it left, computes it as ever;
- for a **loop** in either. What a round changes is in locals of one kind each. What each round would find anew, though no round changes it, is
  computed once before the loop (`before_rounds`): a ray's direction is normalised once, not for each object of the scene.

## Why it is right

**Lemma (nothing is done before the last test).** Until its end a quick way reads, and computes in locals of its own. What it is to store
waits (`stores`), and is stored after the last test, right before it gives its value. So where it leaves, nothing has happened, and
the body gives its own value, exception and traceback, from its start.
So do the changes of a list of dynamic code, in the modules of a program that loads others (`changes`: `xs[i] = x`, `xs.append(x)` with room, `xs.pop()`), each tested to be one that cannot fail; no list is read after one, as it may be that list.

**What was read once holds.** No code of the program's runs in a quick way, no collection and no other thread: a program with threads has none, and
where a host or an interrupt waits (`quick_poll`) a loop leaves.

**Nothing is proven, all is tested.** Every fact comes from a test on the way to it, or from the type checker:

| What the program could do | What asks |
|---|---|
| an int past 62 bits, on the way or as a result | `quick_add` and the others say whether they could |
| an int and a float compared or added past 2\*\*53 | `quick_exact`, `quick_sum`, `quick_product` (and an int's 0, which has no sign) |
| a division by 0, the root of a negative number | a test before it |
| an attribute set on the object, over its class's method | `quick_plain` |
| a class below with another method | the class is compared, one way for each |
| a method replaced on the class, `__getattr__`, a property, a decorator, a `*args` | no quick way at all |
| too deep a recursion | `quick_room(n)`, for the calls that the body would count |
| an exception, a `print`, a call of what is unknown | the way ends there: it leaves |

## The runtime's part

`quick_*` in `runtime/include/snakehead/dynamic.hpp`: each says whether it could, and none runs code of the program's, raises or allocates. They are written so
that values stay in registers. A function that is called on the rare way with a value's *address* would keep the value in memory on
the common way too, so they take values, and a store shades its value from the place where it was stored (`quick_store`).

## What it is for, and what not

Off with `-X no-opt=quick` (`SNAKEHEAD_NO_OPT=quick`), in a build for size, in a program with threads, and with `int = "native"` (whose ints
wrap).

**Tests**: `tests/quick_random_test.py` makes small functions and classes at random, with operands that leave at every place (big ints, bools, strs, None,
objects of other classes), and compares with CPython; `tests/cases/dynamic_quick_puts.py` (stores into lists), and the programs of `tests/cases` run with their quick ways, as they are on by default.

## Measured

pyperformance, a Xeon at 2.6 GHz, clang 18, `--release`, the fastest call; "before" is without quick functions and what came with them:

| | before | with | PyPy 7.3.23 |
|---|---:|---:|---:|
| raytrace, ms | 44.8 | 9.73 | 12.3 |
| deltablue, ms | 1.08 | 0.267 | 0.278 |
| chaos, ms | 11.3 | 5.36 | 6.99 |
| hexiom, ms | 2.52 | 1.11 | 1.53 |
| mdp, s | 15.3 | 2.92 | 6.41 |
| bpe_tokeniser, s | 11.8 | 1.36 | 1.46 |
| spectral_norm, ms | 7.24 | 3.61 | 6.56 |
| scimark_monte_carlo, ms | 3.56 | 2 | 2.43 |
| telco, ms | 21.8 | 8.45 | 10.7 |
| richards, ms | 2.12 | 1.35 | 1.43 |

Where the solver finds `int | float` for a name, the quick way is made too (`tests/cases/dynamic_number_unions_quick.py`). Programs that build their
data from a mix of the two (2026-12-30, the fastest call, on another machine than the table's): raytrace 6.04 ms, PyPy 12.1; spectral_norm 2.87 ms, PyPy 6.14.

Not all of it is the quick ways: raytrace has its lists with room, bpe_tokeniser its loop over pairs ([hir-opt.md](hir-opt.md)), telco its `Decimal`s of ints.
