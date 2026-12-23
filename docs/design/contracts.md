# Contracts on functions and classes, proven by the compiler

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A function says what it needs from its caller and what it promises back; a class says what is always true
of its objects. The compiler proves them, so an accepted program pays nothing at run time. Nothing of
this is built. The notation, what happens to a condition that is not proven, and the kind of prover are
decided; the rules C1 to C12 are proposed; when it is built is open (section 6).

## 1. The notation (decided)

In the docstring, lines that start with `pre:`, `post:` and `inv:`, the place and the words of PEP 316:

```python
def mid(xs: list[int], lo: int, hi: int) -> int:
    """The middle of xs[lo:hi].

    pre: 0 <= lo <= hi <= len(xs)
    post: lo <= result <= hi
    """
    return (lo + hi) // 2


class Ring:
    """A position in a ring buffer.

    inv: 0 <= self.head < self.cap
    """
```

`result` has the function's return type, a union included; `old(e)` is `e` at entry. Other forms were
tried under `mypy --strict`: a decorator turns the function's type into one of `Any`, so that wrong
calls are no longer reported; a lambda has no type for `result` or `self`. The docstring's cost: mypy and
editors do not see inside an expression, and a parameter renamed in an editor is not renamed there. The
compiler reports both.

## 2. A condition that is not proven is a compile error (decided)

The way out is a test at the caller: an `if`, or `if not cond: raise ValueError(...)`, whose condition is
a known fact afterwards.

## 3. The rules (proposed)

- **C1. `pre:`** is proven at each call, and known inside the function.
- **C2. `post:`** is proven at each `return`, and known to the caller. It says nothing when an exception
  leaves the function.
- **C3. `inv:`** is proven at the end of `__init__` and of each method that writes a field it reads (when
  an exception leaves it too), and before such a method calls anything that could see the object. It is
  known at a method's entry. A field it reads is written only by the class's own methods.
- **C4. A contract is an expression without effects**: comparisons, `and`, `or`, `not`, integer
  arithmetic, `len`, `is None`, `isinstance`, fields, and functions shown to be pure, not to raise and
  not to allocate.
- **C5. An override inherits the contract.** It may add a `post:`; no `pre:` at first.
- **C6. A call the compiler does not see** (from a host, from dynamic code, through a function value)
  checks `pre:` at run time and raises `ValueError`.
- **C7. The error** names the condition, what is known there, and the way out.
- **C8. Under CPython** a contract is text. The run-time check of C6 is therefore a listed difference.
- **C9. Places.** An error has the expression's own line and column inside the string. A line that looks
  like a misspelled marker (`per:`) is a warning.
- **C10. Counts.** `append` adds 1, `pop` takes 1, `extend(ys)` adds `len(ys)`, `clear` makes 0;
  `d[k] = v` adds 0 when `k in d` is known, 1 when `k not in d` is, else 0 or 1. A call that may change
  the container drops what was known, unless its `post:` says it; the same container under another name
  counts as changed.
- **C11. Membership.** `k in d` and `k not in d` are allowed where hashing and equality are pure, and
  known until the container or the key may have changed.
- **C12. Types.** An annotation stays the place of a type that always holds. A contract adds one that
  depends on a value, and narrows as an `if` does.

Refined types (SPEC.md 3.7) stay as they are: they speak of one value, contracts of relations between
values. `Range(0, 256)` acts as a `pre:` on its parameter.

**With threads** (SPEC.md 5.3) one more rule is needed: what is known about a field or a count of an object
that another thread can reach ends at every point where that thread may write it. Under the atomic mode
that is between any two operations, so `inv:` and C10 hold only for objects that are not promoted, or
while the lock that guards them is held. To be settled with the shared heap's rules, before C3 and C10.

## 4. The prover

A small one of our own (decided), with no SMT solver: linear inequalities over integers (sums of
variables with constant factors), with a fixed limit on its work, so that the same program has the same
answer on every machine. Python's ints do not overflow, so the arithmetic is the mathematical one. `x // k`
and `x % n` enter as new variables with their defining facts. Products of two variables stay out.

Today `ranges.ml` keeps one range per value and no relation between two:

```python
if 0 <= lo and lo < hi and hi <= len(xs):
    return xs[lo]      # still reported as may raise IndexError, and still checked
```

So the base is useful without contracts: such checks go, and `@noraise` accepts more. Relations of the
form `a - b <= c` alone would not do: `mid` above needs a sum of two variables.

## 5. Later candidates (none decided)

- **Near:** a two-dimensional index (`y * w + x < w * h`); `modifies:`; `raises:`; states (Enum fields);
  `decreases:` for termination.
- **Middle:** facts about all elements, sortedness, ranges of floats, strings, units.
- **Far:** closing a resource once, jobs that write disjoint parts, bounds on cost, full correctness.
- Tests generated from `pre:` and `post:`.

`modifies:`, `raises:` and `decreases:` at the start of a docstring's line give a warning from the first
version on, not an error: existing docstrings use them as prose.

## 6. Order, and what is open

1. Relations between values in the range analysis. 2. `pre:`. 3. `post:` and `old`. 4. `inv:`.

**Open: when.** (a) Step 1 in Snakehead 0.3 and the rest after it (proposed; step 1 moves back if it
would delay 0.3's threads), or (b) all of it after 0.3.
