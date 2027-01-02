# The language: generators, coroutines and jobs

## In short

| You write | Support |
|---|---|
| generators, `yield`, `yield from`, generator methods | yes; some forms are [not yet](differences.md#not-yet) |
| `threading`, `concurrent.futures.ThreadPoolExecutor` | compiled programs; threads share the program's objects, with no global lock |
| `InterpreterPoolExecutor` | jobs: each has its own heap, and gets copies |
| `async def`, `await` | only with a C++ host that runs the coroutines; there is no `asyncio` |

On the register VM (`snakehead run`, `build --vm`) threads take turns, as with CPython's global lock: one computes
at a time, and the others go on while it waits for a lock, a file, a process or a sleep. That is how it is for now: from 0.6 on
the VM's threads will run at the same time too. Until then a program that is to use several cores is compiled to C++. WebAssembly, the boards, a VM built with `gc = "mini"` and the prompt have no threads.

<!-- from: examples/pool.py -->
```python
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor


def chunks(limit: int, size: int) -> Iterator[tuple[int, int]]:
    for start in range(0, limit, size):
        yield start, min(start + size, limit)


def total(part: tuple[int, int]) -> int:
    start, end = part
    return sum(range(start, end))


def main() -> None:
    with ThreadPoolExecutor(max_workers=4) as pool:
        print(sum(pool.map(total, chunks(1_000_000, 100_000))))


if __name__ == "__main__":
    main()
```

<!-- from: examples/pool.out -->
```
499999500000
```

**The rest of this page is the detail**, including how each is built, for those who need it.

## Generators

A generator is a heap object whose `next(out)` is a switch over its states (SPEC.md 7.4),
`final`, deriving from the runtime's `snakehead::Generator<Y, S, R>` (its element, send and return
types: `-> Iterator[int]` is `Generator<snakehead::Int, snakehead::NoneType, snakehead::NoneType>`). The
base holds `state` (0 before it starts, -1 when finished, `snakehead::running_state` while it
runs), `sent` (an `S | None`), `returned` and `exc_`, the exception it handles across its
suspensions; `Iterator[Y]` values are `snakehead::Iterator<Y>*`, its base, and `Generator[Y, S,
R]` values `snakehead::Generator<Y, S, R>*`. `snk_h_next(out)` tests the stack, then
`snakehead::resuming` (its `exc_` becomes the one being handled), runs the machine
`snk_h_step(out)` (whose first case raises ValueError, "generator already executing", for a
generator resumed while it runs), and `snakehead::suspending(this, ...)` puts the caller's
handled exception back. `next()`, the virtual one, also makes it the thread's running generator
(`Context::running`, by a link in its frame) around `snk_h_next`; a loop over a generator call
calls `snk_h_next` itself (nothing else holds that generator, so nothing resumes it while it
runs or after an error left it), and it is always inlined (`SNK_ALWAYS_INLINE`, clang). The
machine leaving with an exception (`state = -1; return snakehead::raised_out(this);`) turns a
StopIteration into `RuntimeError("generator raised StopIteration")` (PEP 479; "coroutine
raised" for a coroutine), with it as cause and context. A fatal error's jump to a host entry finishes
every generator it leaves: each running one is linked to the one running when it was resumed, and
those above the entry's are marked finished (`finish_running` in `errors.cpp`).

- **Values.** Calling a generator makes it (`g = count(3)`; making one runs nothing and raises
  nothing). `next(g)` (StopIteration, a user exception, when it has finished), `next(g,
  default)`, `g.send(v)`, `g.throw(e)` and `g.close()` (the last three need a `Generator[Y, S,
  R]` annotation, as mypy does) are the runtime's `next_or_stop`, `next_or`, `send`,
  `throw_into` and `close_by_hand`. Each yield checks for a pending exception when it resumes:
  that is how throw() and close() reach it. `for x in g` over a value leaves it open; a loop
  over a call closes the generator when it ends, as CPython drops it. Their errors are
  CPython's exceptions (C3): `send()` of a value that is not None to a generator that has
  not started raises TypeError; each of the four, on a running generator, ValueError; a
  `close()` answered by a yield RuntimeError("generator ignored GeneratorExit"), the generator
  left suspended at that yield (a later `next()` resumes it), as in CPython. A generator that
  closes and is dropped while suspended is closed after the collection that finds it, or at a
  stand-alone program's end (its `close_dropped()` override, "The collector").
- **`x = yield v`** takes what `send()` passed (`sent`, then set to None, so a later `next()`
  sends None): `x` is an `S` (SPEC.md 7.4, as mypy and ty), taken by
  `snakehead::take_sent<holds_none>(x, sent, "S")`: where `x`'s type cannot hold None
  (`Hir.holds_none`) and the slot (`sent_slot_t<S>`, an `S | None`) is None, it raises
  TypeError and the machine leaves with it (Effects puts TypeError in the raise set). In an
  `Iterator[Y]` the value is None, and a local that holds only None is rejected. A bare `yield`
  in a generator of None.
- **A suspension inside a larger expression** (`total += yield n`, `f(self.a, await g())`,
  `if (yield 1) > 5:`) is rewritten right after parsing (`compiler/ocaml/src/syntax/suspend.ml`) into a
  statement before it, `sent_1 = yield n` (`returned_k` for yield from, `awaited_k` for
  await), which the expression then reads. What Python evaluates before the suspension goes
  into a local first (`operand_k`), unless reading it later gives the same (a constant, a
  name, a lambda, a literal of those): a field may change while the generator is suspended.
  An augmented assignment to a field or an item reads it first (`current_k = self.n`),
  updates the local (in place, as `+=` on a list does) and stores it back; a while condition
  becomes `while True:` with its statements and a `break`; `with a, b:` with a suspension in
  `b` is `with a: with b:`. A suspension evaluated only sometimes is rejected.
- **`return v`** in a `Generator[Y, S, R]` keeps `v` in `returned`. **`yield from g`** (and `x =
  yield from g`) keeps `g` in a field and resumes it through `snakehead::delegate` at one state:
  its values are handed on, what the outer generator is sent goes on to it, a thrown exception
  is raised where it is suspended, and closing the outer one closes it first and then raises
  GeneratorExit in the outer one, as CPython does. Its return value is the statement's. A
  generator of a subclass, or of members of the outer one's union, has its values converted
  as they are handed on (`snakehead::as_element`), and so does what the outer one is sent, for an
  inner one sent a base class or a union holding it (not one that may be sent None: a
  `next()` of the outer one sends it the outer type's nothing, where CPython sends None).
- **`next(g, d)` with a default of another type** gives the union of the two, as mypy does:
  `next(g, None)` of a generator of ints is an `int | None` (the runtime's `next_or` returns
  the default's type, the union).
- **What a resumed generator may raise.** A generator call's own raises are known; one known
  only by its type may raise what any generator of the program raises (their union, a fixed
  point of the effects pass) and ValueError (it may be running), plus StopIteration for
  next(), send() and throw(), and what throw() is given. A StopIteration a generator's body may
  let out is a RuntimeError in its raise set (PEP 479, at run time, above); where the body shows
  the escape, a `next()` or `send()` of its own outside every `try` whose clauses catch
  StopIteration (and every `with` whose `__exit__` may suppress), it is a compile error at that
  call (`tests/rejects/stop_iteration_leaks.py`).
- **Generator methods** (and async methods): the method `items(self, ...)` becomes a method
  that makes the generator function `Class_items(self, ...)`, emitted with the generators; the
  method itself is ordinary (virtual when overridden), defined out of line after the
  generators. A loop over a method no subclass overrides makes the generator directly.
- **Recursion through a generator**: every resumption tests the stack in `next()`
  (`snakehead::resume()` and an `activation`, C1 part 4; an inner generator's next() is
  called from the outer one's). Generators are emitted
  so that one making another comes after it. Of generators that make each other, the one
  placed first declares its member functions in its struct and defines them after the last
  generator; the ones it makes are declared (`struct pong;`) before the generators.
- **Generic generators** (and coroutines) are class templates of their type parameters:
  `template <class T> struct each final : snakehead::Generator<T, ...>`, the dependent base's
  `state`, `sent` and `returned` named with `using`, the descriptor a templated static
  member; a call makes `snakehead::make<each<snakehead::Int>>(xs)`. A generator or async method of a
  generic class is a generic generator of the class's type parameters (`Bag_each<T>`).
- **A generator nested in a function** (or an async def) becomes a module generator,
  `each_gen`, taking what it captures as its first parameters, and the nested name a closure
  whose call makes it: what it captures is read when it is made, as a closure reads it (a
  variable assigned again, or nonlocal in it, is rejected). In a method it captures `self` too. Not in a
  generic function yet, and only with plain parameters (no defaults, `/`, `*`).
- **A closure sharing a generator's variable** (assigning it with nonlocal, or reading it
  after the generator changes it): the variable is a field holding its cell, made when the
  generator starts.
- `except GeneratorExit` and `except StopIteration` by name.
- **The exception a generator handles** (SPEC.md 4.2, C3): an except clause of its machine
  (a try with a yield) takes the exception and makes it the generator's `exc_` and the one
  being handled (`snakehead::generator_handle`, the earlier one kept in `hprev_k`), until the
  clause ends (`generator_unhandle`, also before a `break` or `continue` that leaves it for a
  loop of the same machine); a finally with a yield does the same with the exception it holds
  (`fprev_k`). Each resumption makes `exc_` the one being handled, or leaves the caller's where
  the generator handles none, as CPython's exception stack does, so `sys.exception()`, a bare
  `raise` and a new raise's `__context__` after a yield are CPython's. A region's body that ends
  (by an exception too) ends the clauses inside it: `region_step` puts back what the generator
  handled when the region began (`hexc_k`).

A
`try`, a `with`, or a `for` loop over a generator that closes, with a `yield` inside, is a
region: its body is the member function `body_k`, a machine with its own state `tstate_k`,
which returns true at a yield and false when the body ends (normally, by `return`, `break` or
`continue`, which set a flag, or with an exception pending). The enclosing machine (next(),
or another region's body) resumes it at its own `case` by `snakehead::region_step`, and acts after
it on how it ended:

- try/except/else: the except clauses test the pending exception (`snakehead::raised_is<T>()`), the
  first that matches takes it, and a pending one no clause matches leaves the machine; else runs
  when nothing is pending and no flag is set. The clauses are code of the enclosing machine, so
  they may yield.
- try/finally: after the body the pending exception is held (`held_k`) while the finally runs
  as code of the machine, which suspends at a yield in it with the exception held, as CPython does
  (SPEC.md 7.4), and `snakehead::after_finally` makes it pending again. A try with both except clauses and a finally is a try/finally around
  a try/except.
- with: the manager is a field (`with_k`); `snakehead::exit_with` gives `__exit__` the exception
  the body left, which it may suppress. A
  return, break or continue that a finally in the block cancelled by raising stays cancelled
  when `__exit__` suppresses that exception (`exit_with(m, suppressed)`; outside generators
  `snakehead::with_` returns whether it suppressed one).
- for over a generator that closes: the end of the loop, by an exception too, closes the inner
  generator (nothing happens when it finished).

A generator with such a region over a yield (a finally, an `except BaseException` or `except
GeneratorExit`, a with, a loop over another such generator, or a `yield from` of one) is closed
by a loop over it when the loop ends, with `snakehead::close_generator`: it raises
`GeneratorExit` where the generator is suspended (each yield checks for a pending exception
when it resumes) and resumes it, so its cleanups run; an exception they leave, or a yield
instead of finishing, is reported as CPython reports it and dropped. A loop over such a
generator calls `close()` when it ends, in a guard whose finally also runs after an exception. Pointer fields of a generator start null: the collector traces
it from when it is made, and rescans it at a mark's end (its fields change without the
barrier), so the regions' fields (`held_k`, `with_k`, the inner generators) are traced too.
`tests/hosts/regions` checks it: its driver holds generators in Handles and resumes them one
step per round while the collector runs in its test mode, with whole collections between
rounds; an exception held in `held_k` while a finally with a yield runs, a manager held only
in `with_k` and an inner generator held only by a loop field survive, and their cleanups print
what they held, as under CPython.

## Coroutines and tasks

`async def` and `await` (SPEC.md 9.4 C6, 9.5 S4), prototyped against a mock host's
scheduler (`tests/hosts/tasks`).

- **An `async def` is a generator** (`snakehead::Coroutine<T>`, a `Generator<snakehead::Awaitable*,
  snakehead::NoneType, T>`) that yields what it waits on to the task running it; its result is
  `returned`. Calling one gives a `Coroutine[None, None, T]`, which a host function takes as a
  `snakehead::Coroutine<T>*` (stubgen writes `Coroutine[None, None, T]`) to run it as a task, or
  which is awaited. An async method is made as a generator method is.
- **`await coro()`** (and `x = await coro()`, `return await coro()`) is `yield from`: the
  coroutine runs inside the same task, and what the task is thrown reaches the innermost one.
  An await inside a larger expression (`await nap(1) + await nap(1)`) is rewritten as a yield
  is (Generators). Coroutines
  may be generic and nested in functions, as generators.
- **`await w` of a host awaitable** (a host class deriving from `snakehead::Awaitable`, whose stub
  has `__await__(self) -> Generator[None, None, T]`, which stubgen writes from its `result()`):
  if `w->ready()` is false the coroutine yields `w` and suspends; when resumed, a pending
  exception (cancel, throw) leaves it, `snakehead::await_failed(w)` raises `w->error` (set by the
  host: the waited task's own exception object, the same object for every waiter, or an
  exception of the host's own, such as the mock's FetchError and TaskCancelled), and otherwise
  the result is `w->result()` (a str result, the host's `std::string_view`, is copied). The
  core carries no script values: the result stays in the awaitable.
- **What the host does** (tests/hosts/tasks/mockcore.cppm): it keeps each task's coroutine in
  a table its root tracer traces, resumes it with `next(w)` under `snakehead::guarded_call`
  (waiting on `w`, done, failed with the exception it took, or stopped by a fatal error, after
  which the mock ends the run as a host rebuilds its state), and stores what a waiter gets in
  the Task, which is itself awaitable: the task's own exception, whatever its class (SPEC.md
  9.4 C6, C4: there is no `TaskFailed`), one object that each waiter raises in turn, in
  the scheduler's order, as the CPython twin does. Cancel is deferred to the end of the tasks
  stage, where TaskCancelled is raised where the task waits (a task that has not started ends
  at once); the object that leaves the task is the one its waiters get. `FetchError` and
  `TaskCancelled` (under `BaseException`, as `asyncio.CancelledError`) are the mock host's own
  exception classes (`from mockcore import TaskCancelled`): Snakehead knows neither by name.
- **A host's exception classes**: a host declares its own as host classes whose base is a
  built-in exception. In C++ a class derives from the runtime's class (`struct FetchError :
  snakehead::Exception`) with its `gc_type` and its `descriptor` (`describe<C,
  snakehead::BaseException, snakehead::Exception>("FetchError", "mockcore")`, its `__module__`
  the stub's module); stubgen writes it as `class FetchError(Exception)` (and with
  `descriptors=True` defines both, the built-in ancestors included) when the C++ base is spelled
  `snakehead::Exception` (qualified: stubgen reads the base as written, so a base named through a
  using-directive is not recognised); a stub may also name the built-in base by hand. Scripts
  make and raise it (`raise FetchError()`, as in CPython), subclass it, catch it, test it
  with `isinstance` and let it propagate as any exception; the host raises it too (`raise()`,
  `Awaitable::error`). An `await` of a host awaitable raises what a generator may raise plus the
  exception classes the program's stubs declare (every loaded stub's, not only the awaitable's
  host's).
- **The collector**: coroutine frames are generators, traced from when they are made and
  rescanned at a mark's end, with the awaitable and the inner coroutine they hold in fields.
  `tests/hosts/tasks` runs the tasks one frame at a time with the collector in its test mode,
  against its CPython twin (`mockcore.py`, which drives the coroutines with `send()` and
  `throw()`, no asyncio): nested awaits, the three kinds of task ending seen by waiters, two
  waiters of one failed or cancelled task getting one object, a cancel caught by the task and
  one an `except Exception` does not catch, a fetch that fails, a task spawned by a task, and with and
  try/finally around awaits.

## Coroutines without a host, in dynamic code

A module of dynamic code that calls something's `send()` drives its `async def`s itself (`compiler/ocaml/src/syntax/coroutines.ml`,
`stdlib/_dyn_coroutines.py`; `tests/cases/dynamic_coroutines_driven.py`): `coro.send(None)` until its `StopIteration`, `throw()` and `close()`, `await` of a coroutine
and of an object with `__await__`, in functions, methods and nested functions, with CPython's errors. Each `async def` becomes a generator function and one that
puts an object `coroutine` around what a call of it gives. Async generators (`asend()`, `athrow()`, `aclose()`), `async for`, `async with`, comprehensions over either, `aiter()`, `anext()`, `contextlib.asynccontextmanager` and `aclosing` are there too: an async generator is a generator whose own values are marked (`Item`). Not there: `cr_frame` and the like,
and CPython's `RuntimeWarning` of a coroutine that was never awaited.

## Thread pools

`from concurrent.futures import ThreadPoolExecutor` or `import concurrent.futures` (`stdlib/concurrent/futures/`, CPython's
package with types): calls run by a pool of `threading`'s threads on the program's own heap, so a call may read and
change what the program has, as any thread does. Not on WebAssembly, with `gc = "mini"` or in the register VM,
as `threading`.

- **What there is**: `ThreadPoolExecutor(max_workers=None, thread_name_prefix="")` with `submit`, `map`, `shutdown(wait=,
  cancel_futures=)` and `with`; `Future[T]` with `result`, `exception`, `done`, `running`, `cancel`, `cancelled`,
  `add_done_callback`, `set_result`, `set_exception` and `set_running_or_notify_cancel`; `wait`, `as_completed` and their
  constants; `CancelledError`, `InvalidStateError`, `BrokenExecutor`, and `TimeoutError`, the built-in one. Not yet:
  `initializer=`, `map`'s `buffersize=`, `Executor` as a name, `ProcessPoolExecutor`.
- **One kind of executor in a program** (`compiler/ocaml/src/semantic/pools.ml`). CPython has one class `Future` for all
  executors. Here an `InterpreterPoolExecutor`'s is the compiler's (a job's result comes from a heap of its own, below)
  and a thread pool's is a class of the package: another class, so **what differs from CPython is the identity of
  `Future` across the two, and an `isinstance` with it**. A program that names both executors is therefore a compile error. Which
  one `from concurrent.futures import Future` means is the program's to say, not the module's: any module that
  imports another name of the package than `InterpreterPoolExecutor` and `Future`, or the package itself, makes it the
  thread pool's in all of them.
- **`submit(f, a, b)`** is checked against `f`'s parameters: the compiler calls `_submit2`, generic in the arguments' types
  (`Check_library.pool_call`); so is `map(f, xs, ys)`. Arguments are passed by position, six at most, each written at the call, and `map` takes up to three iterables. A parameter
  left to its default needs a lambda: `submit(lambda: f(a))`.
- **A function that returns nothing** gives a `Future[None]`, which is a `Future[Any]` inside: its `result()` is None and, as any
  `Any`, is narrowed before it is printed.
- **A set of Futures** (what `wait()` gives) is iterated, where another set is only through `sorted()`: its order in CPython is that of
  addresses, which no program relies on. A loop walks the items the set had when it began; CPython raises
  `RuntimeError` where the set changes meanwhile. `wait()`'s result has `done` and `not_done`, is unpacked and indexed,
  and is no tuple (a generic NamedTuple is not supported yet).
- **The end of the program.** As in CPython, a pool that nobody shut down finishes the calls it has, then its idle threads
  end (`snakehead::threading::at_end`, run before the program waits for its threads). Under a host nothing waits for
  them: the program shuts its pools down and joins its threads before the host ends. A pool that the program lets go of
  keeps its idle threads until then; CPython lets them end when it collects the executor.
- Smaller differences: the `repr` of a finished Future has no result type (`state=finished`), and an exception
  in a callback is written to stderr directly, where CPython logs it to `concurrent.futures`' logger.
- **Dynamic code** has no thread pools yet: an `Any` holds no object of a generic class.
- A submit and its result take about 20 microseconds in a release build (50000 calls on 4 threads: 1.1 s; CPython 3.14: 0.45 s).
- **Tests**: `tests/cases/thread_pool.py`, `thread_pool_calls.py`, `tests/modules/threadpool/` (a module that imports `Future`
  alone), `tests/rejects/thread_pool_*.py`, `executor_two_kinds.py`.

## Jobs

`from concurrent.futures import InterpreterPoolExecutor, Future` (SPEC.md 5.3 J1 and J2): a job on
a thread and a heap of its own, under CPython's own names, a subset of `concurrent.futures`.

- **`InterpreterPoolExecutor(max_workers=None)`** (`TExecutor`, builtin `ExecutorNew`; a
  `snakehead::Executor*`): `max_workers` an int (CPython's `ValueError` for one <= 0, at most 256
  threads started) or None, the runtime's `default_max_workers()`: what the host set
  (`snakehead::set_default_max_workers`), else `SNAKEHEAD_MAX_WORKERS` (a number >= 0), else the
  machine's cores less one (at least 1); always 0 on WebAssembly. With 0 workers, which only the
  host and the environment can ask for, each job runs at its submit, on the caller's thread, still
  on its own heap: jobs run one after another in the order they were submitted, so a run's output
  is the same each time (`tests/cases/jobs_ordered.py`). CPython's other parameters
  (`thread_name_prefix`, `initializer`, `initargs`) are rejected, and so are `map()`,
  `shutdown(cancel_futures=...)` and `concurrent.interpreters`; `ThreadPoolExecutor` is another matter (above).
  **`from snakehead.futures import InterpreterPoolExecutor, Future`** is the same two names: under
  CPython it is the support package's executor whether or not its startup hook ran (below).
  With `import concurrent.futures` the package is the thread pool's: this executor is imported by its name (`as` another
  too). A module or package of the program named `snakehead` (or `concurrent`) is an error that
  asks to rename it: it would hide the support package.
- **`executor.shutdown(wait=True)`** (`JobOp "shutdown"`): later submits raise CPython's
  `RuntimeError("cannot schedule new futures after shutdown")`; with `wait`, the executor's jobs,
  queued ones too, are waited for and its workers joined. **`with InterpreterPoolExecutor(...) as
  ex:`** is checked as `try: ex = <it>; body finally: <it>.shutdown()`, `<it>` in a hidden local
  (`Check_control.check_with`), as CPython's `Executor.__exit__` shuts it down. An executor collected
  before its shutdown lets its workers end once its queue is empty.
- **`executor.submit(f, *args)`** gives a `Future[R]` (`TJob`, builtin `JobSubmit` with the
  executor first; a `snakehead::Future<R>*`), `R` being what `f` returns. `f` is a
  module-level function of the program, named directly: not a lambda, nested function, method,
  function value, generic, generator or `async def`. It takes positional parameters only, and
  every argument is given, each on its own (`submit(f, *xs)` is rejected). `Future[T]` is matched
  against type parameters as any generic type is: `Holder(ex.submit(f, x))` of a
  `class Holder[T]` whose constructor takes a `Future[T]` infers `T` (`tests/cases/jobs_generic.py`). Each parameter is **sendable**: int, float, bool, str, None, a
  fixed-width number, an Enum, a Literal, or a tuple (`tuple[T, ...]` too) or union of those. Anything else is rejected,
  and the error says why (a list can be changed, a class instance is shared, and so on). Since `f`
  must be named at the submit, no wrapper can forward a function to it.
- **What a job reaches** (`compiler/ocaml/src/semantic/jobs_check.ml`): the function, and everything it may call
  (constructors, methods with their overrides, closures and function values it makes), reads and
  assigns no module variable, reads no constant of a mutable type and none of the runtime's or
  the host's values (`sys.argv`, a host module variable; Finals and ClassVars of a number, a str,
  an Enum, or a tuple or frozenset of them are fine), touches no host API (a host function called
  or named as a value, a host class made, its methods, operators or context manager, any value of
  a host class), uses no `random` and no `gc`, and makes no executor and submits no job. The runtime calls some methods itself,
  with no call in the HIR (`__eq__` and `__hash__` for `in`, dicts and sets; `__repr__`,
  `__str__` and `__format__` for printing, through containers too), so every dunder method of
  every class whose values the job may hold (the types of its parameters, locals, results and
  expressions, their elements, a class's fields, bases and subclasses) is walked as well. The
  error names the job's function and the chain of calls down to the site, an implicit call
  marked "(implicitly)".
- **Output**: print from a job goes where the main thread's would: to the stream, or to the line
  sink the host set (`set_line_sink`, process-wide), one whole line per call, so two threads'
  lines never mix within a line. The sink is called outside the runtime's lock, so it must be
  thread-safe. A line a job began with `print(..., end="")` and never ended is given to the sink
  when the job ends.
- **Lowering**: `snakehead::submit_job(ex, +[](P0 a0, ...) -> R { return f(a0, ...); }, args...)`.
  The arguments are copied into the job's heap (`send()`: a str is copied, and tuples and
  variants are copied element by element). A worker of the executor's pool (`runtime/src/jobs.cpp`:
  started on demand up to `max_workers`, oldest job first) runs the call in a guarded call with the
  job's heap current, then seals that heap (`gc::seal_heap`: one full collection, and the free
  lists made ready to splice). `result()` of a job no worker has taken yet runs it on the caller's
  thread instead of waiting. Workers are started with `pthread_create` or `CreateThread`, not
  `std::thread`, whose `std::system_error` the runtime (built without exceptions) could not catch:
  a thread the system refuses (a process's or a container's limit) leaves the job to the pool's
  running workers, or, with none, runs it at once on the caller's thread, as the 0-worker mode
  does (CPython raises `RuntimeError("can't start new thread")` from the submit; the result is the
  same). A submit that finds more than 4096 jobs queued runs the oldest of its pool's itself
  before it returns, so a fan-out of many more jobs than workers holds at most about 4096 queued
  jobs' heaps (and heap ids: SPEC.md 5.3 J2).
- **`future.result()`** waits for the job. The first time, the caller's heap adopts the job's heap
  (`gc::adopt_heap`: O(pages), allowed while marking or sweeping), so what the job built is
  handed over as it is, without a copy; a sendable result (`detail::is_sendable`) with no
  exception, from a heap with at most 1 MiB live, is copied with `send()` instead, so that the
  job's heap is freed whole. It then gives the value (the same object every time),
  raises the exception that left the job (the same object every time, as `concurrent.futures`
  does), or RuntimeError for a job a fatal error stopped. Its effects: it may
  raise whatever any job function may raise. **`future.done()`** says whether the job has ended,
  without waiting. `cancel()`, `exception()`, `add_done_callback()` and a `timeout` are not supported yet.
- **Lifetime** : the job's state, with its heap, is deleted by whichever lets go of it last:
  the job's thread when the job ends, or the Future, which lets go at its first `result()` (after
  taking the value and the exception into fields of its own), when it
  is collected untaken, or at once when the submit is an expression statement (lowered as
  `snakehead::drop_job(snakehead::submit_job(...))`). So no collection is needed to free a job's
  heap. (A stand-alone program and a job collect at their safe points since Snakehead 0.2,
  SPEC.md 10.)
  `seal_heap` gives back the heap's empty pages and spares first, so an adopted heap brings only
  pages that hold objects (SPEC.md 5.3 J2: what those cost is open). A program waits for its jobs,
  queued ones too, before it exits, as CPython waits for its threads and `concurrent.futures` for
  its pending work.
- **Under CPython** (`cpython-compat/snakehead/_futures.py`, re-exported as `snakehead.futures`):
  CPython 3.14's own class runs a job in a sub-interpreter, which returns only what it can share
  or pickle, and CPython before 3.14 has none. So `cpython-compat/snakehead/_startup.py`
  (run at startup by `cpython-compat/sitecustomize.py` when that directory is on `PYTHONPATH`) puts a `ThreadPoolExecutor` subclass in
  `concurrent.futures` in its place, on every version: the same constructor, `max_workers=None`
  and `SNAKEHEAD_MAX_WORKERS` as compiled (0: each job at its submit), and `result()` of a queued
  job run on the caller's thread (SPEC.md 8.1 item 29). Programs keep CPython's spelling
  (`from concurrent.futures import ...`), so the hook must hold wherever CPython loads the module:
  it imports nothing at startup (a module beside the program still shadows a standard one); a
  finder stays first on `sys.meta_path` and gives the standard `concurrent.futures` a loader that
  installs the class each time the module is loaded (so `importlib.util.find_spec` first, or an
  import again after the module left `sys.modules`, still get it); a `concurrent.futures` already
  loaded when it runs (a `.pth` file imported it) gets the class at its first attribute read (a
  module `__getattr__`); the implementation is loaded by its path as `snakehead._futures`, so a
  program's own `snakehead.py` or `concurrent/` neither stands in for it nor is patched.
  `python -S` and `-I` run no sitecustomize: there the class is CPython's own, or missing before
  3.14, as without the support package.
- **The model** (SPEC.md 5.3): a job behaves like a sub-interpreter (J1);
  sendable values are copied in and the result adopted (J2), as built. **Not built:** J3, module
  globals of sendable types copied when the job starts (writes never reaching the caller, module
  top levels not run again). Until then the check above stands: a job reads no module variable
  but a constant, and assigns none. Whether a job may assign a global once J3 is built is open
  (J4).
- **Tests**: `tests/cases/jobs_basic.py`, `jobs_many.py`, `jobs_ordered.py` and `jobs_generic.py` (corpus and golden), `tests/rejects/job_*.py`,
  `executor_*.py` and `future_cancel.py`, `tests/corpus/mandel_jobs.py`, `tests/runtime/jobs_executor.cpp` (an executor's
  limit, shutdown, its errors and the 0-worker mode), `jobs_threads.cpp` (48 jobs while the main thread
  collects), `jobs_output.cpp` (print and faults on many threads; also run with
  `runtime_test.py --tsan`), `jobs_heaps.cpp` (100k jobs with no collection, states and memory
  bounded), `jobs_backlog.cpp` (20000 queued jobs with str arguments behind one busy worker: the
  queued jobs bounded), `jobs_pool.cpp`, `jobs_deterministic.cpp`, `jobs_shutdown.cpp` and
  `runtime/tests/gc/test_gc_adopt.cpp`, and `tests/cpython-compat` (the support package's executor).
