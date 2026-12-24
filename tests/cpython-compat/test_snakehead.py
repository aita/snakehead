"""Unit tests of the support package (cpython-compat/snakehead).

    python -m unittest discover -s tests/cpython-compat
"""
import concurrent.futures
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

COMPAT = Path(__file__).resolve().parents[2] / "cpython-compat"
sys.path.insert(0, str(COMPAT))

import snakehead  # noqa: E402
from snakehead import futures, pragma, runtime, types  # noqa: E402


class Modules(unittest.TestCase):
    def test_old_names_are_the_same_objects(self) -> None:
        for module in (pragma, runtime, types):
            for name in module.__all__:
                if name in ("Closable", "Numeric", "Seekable"):  # (0.3's own: never at the top)
                    self.assertFalse(hasattr(snakehead, name))
                    continue
                self.assertIs(getattr(snakehead, name), getattr(module, name), name)
        self.assertEqual(snakehead.__all__, [])


class FixedWidth(unittest.TestCase):
    def test_ranges(self) -> None:
        self.assertEqual(snakehead.i8(-128), -128)
        self.assertEqual(snakehead.u8(255), 255)
        self.assertEqual(snakehead.i32(2**31 - 1), 2**31 - 1)
        self.assertEqual(snakehead.u64(2**64 - 1), 2**64 - 1)

    def test_out_of_range_wraps(self) -> None:
        for cls, given, kept in ((snakehead.i8, 128, -128), (snakehead.u8, -1, 255), (snakehead.i32, 2**31, -(2**31)),
                                 (snakehead.u32, 2**32, 0), (snakehead.i64, 2**63, -(2**63)), (snakehead.u64, -1, 2**64 - 1)):
            self.assertEqual(cls(given), kept)

    def test_arithmetic_keeps_the_type(self) -> None:
        a = snakehead.i32(2**31 - 1)
        b = a + 1
        self.assertIs(type(b), snakehead.i32)
        self.assertEqual(b, -(2**31))
        self.assertEqual(repr(a), repr(2**31 - 1))
        bb = snakehead.u64(1) << 63
        self.assertEqual(bb << 1, 0)
        self.assertEqual(~snakehead.u64(0), 2**64 - 1)
        self.assertIs(type(bb & 0xFF), snakehead.u64)
        self.assertIs(type(1 + snakehead.u8(255)), snakehead.u8)
        self.assertEqual(1 + snakehead.u8(255), 0)
        self.assertEqual(snakehead.i8(-7) // 2, -4)
        self.assertEqual(snakehead.i8(-128) // -1, -128)
        self.assertEqual(-snakehead.u8(1), 255)

    def test_int_operand_on_the_left_of_a_shift(self) -> None:
        r = 1 << snakehead.u8(10)
        self.assertIs(type(r), int)
        self.assertEqual(r, 1024)
        with self.assertRaises(ValueError):
            snakehead.u64(1) << -1

    def test_true_division_and_power_give_ints_floats(self) -> None:
        self.assertIs(type(snakehead.u32(7) / 2), float)
        self.assertIs(type(snakehead.u8(3) ** 2), int)
        self.assertIs(type(snakehead.u8(3) + 0.5), float)

    def test_bitwise_with_a_non_int_defers(self) -> None:
        class Mask:
            def __rand__(self, other: object) -> str:
                return "mask"
        self.assertEqual(snakehead.u8(3) & Mask(), "mask")   # type: ignore[operator]
        with self.assertRaises(TypeError):
            snakehead.u8(3) | 1.5   # type: ignore[operator]

    def test_f32_rounds(self) -> None:
        self.assertEqual(snakehead.f32(0.1), 0.10000000149011612)
        self.assertEqual(snakehead.f32(1.5), 1.5)
        with self.assertRaises(OverflowError):
            snakehead.f32(1e40)
        self.assertEqual(snakehead.f64(0.1), 0.1)

    def test_wrap(self) -> None:
        self.assertEqual(snakehead.wrap_u8(256 + 3), 3)
        self.assertEqual(snakehead.wrap_i8(128), -128)
        self.assertEqual(snakehead.wrap_u32(-1), 2**32 - 1)
        self.assertEqual(snakehead.wrap_i32(2**31), -(2**31))
        self.assertEqual(snakehead.wrap_i64(2**63), -(2**63))
        self.assertIsInstance(snakehead.wrap_u16(70000), snakehead.u16)


class Decorators(unittest.TestCase):
    def test_identity(self) -> None:
        def f(x: int) -> int:
            return x

        self.assertIs(snakehead.cpp("host::f")(f), f)
        self.assertIs(snakehead.reenters(f), f)
        self.assertIs(snakehead.virtual(f), f)
        self.assertIs(snakehead.noalloc(f), f)
        self.assertIs(snakehead.noraise(f), f)

        @snakehead.cpp("host::C")
        class C:
            pass

        self.assertEqual(C.__name__, "C")


class Local:
    """A class of the test's module: an instance is a job's result as Snakehead hands it over."""

    def __init__(self, n: int) -> None:
        self.n = n


def make_local(n: int) -> Local:
    return Local(n)


def where(n: int) -> tuple[int, int]:
    return (n, threading.get_ident())


def raises(n: int) -> int:
    raise KeyError(n)


class Futures(unittest.TestCase):
    def test_install_puts_the_class_in_concurrent_futures(self) -> None:
        futures.install()
        self.assertIs(concurrent.futures.InterpreterPoolExecutor, futures.InterpreterPoolExecutor)

    def test_sitecustomize_installs_it_at_the_first_import_and_loads_nothing_before(self) -> None:
        # nothing of the support package's is loaded at startup (a module beside the program may
        # shadow a standard one, tests/modules/shadow); importing concurrent.futures installs it
        code = ("import sys; before = 'typing' in sys.modules or 'snakehead' in sys.modules; "
                "from concurrent.futures import InterpreterPoolExecutor as I; "
                "import snakehead.futures as s; print(before, I is s.InterpreterPoolExecutor)")
        env = dict(os.environ, PYTHONPATH=str(COMPAT))
        out = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, env=env, check=True)
        self.assertEqual(out.stdout.split(), ["False", "True"])

    def run_python(self, code: str, *flags: str, cwd: Path | None = None) -> list[str]:
        env = dict(os.environ, PYTHONPATH=str(COMPAT))
        out = subprocess.run([sys.executable, *flags, "-c", code], capture_output=True, text=True, env=env,
                             cwd=cwd, check=True)
        return out.stdout.split()

    def test_the_hook_survives_find_spec_and_a_second_import(self) -> None:
        # importlib.util.find_spec throws its spec away; a module
        # imported again after it left sys.modules is found again
        code = ("import importlib.util, sys; importlib.util.find_spec('concurrent.futures'); "
                "import concurrent.futures as c; print(c.InterpreterPoolExecutor.__module__); "
                "[sys.modules.pop(k) for k in list(sys.modules) if k.startswith('concurrent')]; "
                "import concurrent.futures as d; print(d is not c, d.InterpreterPoolExecutor.__module__)")
        self.assertEqual(self.run_python(code), ["snakehead._futures", "True", "snakehead._futures"])

    def test_concurrent_futures_loaded_before_sitecustomize(self) -> None:
        # a .pth file imports it before sitecustomize runs (here: -S, then sitecustomize by hand):
        # the class is put in place at its first read, and nothing more is loaded until then
        code = ("import sys, concurrent.futures as c; import sitecustomize; "
                "print('snakehead._futures' in sys.modules, c.InterpreterPoolExecutor.__module__, "
                "c.ThreadPoolExecutor.__name__)")
        self.assertEqual(self.run_python(code, "-S"), ["False", "snakehead._futures", "ThreadPoolExecutor"])

    def test_a_program_named_like_the_support_package_or_concurrent(self) -> None:
        # a program's own snakehead.py, snakehead/ or concurrent/ does not break the import
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            (d / "snakehead.py").write_text("VALUE = 42\n", encoding="utf-8")
            code = ("from concurrent.futures import ThreadPoolExecutor, InterpreterPoolExecutor as I; "
                    "print(I.__module__)")
            self.assertEqual(self.run_python(code, cwd=d), ["snakehead._futures"])
            (d / "snakehead.py").unlink()
            (d / "concurrent").mkdir()
            (d / "concurrent" / "__init__.py").write_text("", encoding="utf-8")
            (d / "concurrent" / "futures.py").write_text("MINE = 1\n", encoding="utf-8")
            code = "import concurrent.futures as c; print(c.MINE, hasattr(c, 'InterpreterPoolExecutor'))"
            self.assertEqual(self.run_python(code, cwd=d), ["1", "False"])

    def test_results_of_any_type_and_exceptions(self) -> None:
        with futures.InterpreterPoolExecutor(max_workers=2) as ex:
            local = ex.submit(make_local, 5)
            failing = ex.submit(raises, 3)
            self.assertEqual(local.result().n, 5)
            self.assertIs(local.result(), local.result())
            with self.assertRaises(KeyError):
                failing.result()
            self.assertTrue(local.done())

    def test_max_workers_and_shutdown_errors(self) -> None:
        with self.assertRaisesRegex(ValueError, "max_workers must be greater than 0"):
            futures.InterpreterPoolExecutor(max_workers=0)
        ex = futures.InterpreterPoolExecutor(1)
        ex.shutdown()
        with self.assertRaisesRegex(RuntimeError, "cannot schedule new futures after shutdown"):
            ex.submit(make_local, 1)

    def test_zero_workers_from_the_environment_runs_at_submit(self) -> None:
        with mock.patch.dict(os.environ, {"SNAKEHEAD_MAX_WORKERS": "0"}):
            self.assertEqual(futures.default_max_workers(), 0)
            with futures.InterpreterPoolExecutor() as ex:
                f = ex.submit(where, 4)
                self.assertTrue(f.done())
                self.assertEqual(f.result(), (4, threading.get_ident()))
        with mock.patch.dict(os.environ, {"SNAKEHEAD_MAX_WORKERS": "3"}):
            self.assertEqual(futures.default_max_workers(), 3)
        with mock.patch.dict(os.environ, {"SNAKEHEAD_MAX_WORKERS": "lots"}):
            self.assertGreaterEqual(futures.default_max_workers(), 1)

    def test_result_of_a_queued_job_runs_it_here(self) -> None:
        gate = threading.Event()
        with futures.InterpreterPoolExecutor(max_workers=1) as ex:
            blocker = ex.submit(gate.wait)
            queued = ex.submit(where, 9)
            self.assertEqual(queued.result(), (9, threading.get_ident()))
            gate.set()
            self.assertTrue(blocker.result())


if __name__ == "__main__":
    unittest.main()
