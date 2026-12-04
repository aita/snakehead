"""Unit tests of the support package (python/snakehead).

    python -m unittest discover -s tests/python
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import snakehead  # noqa: E402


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
        self.assertIs(snakehead.realtime(f), f)

        @snakehead.cpp("host::C")
        class C:
            pass

        self.assertEqual(C.__name__, "C")


class LanguagePart(unittest.TestCase):
    """The language part and its reflection module import."""

    def test_language_part(self) -> None:
        import snakehead
        import snakehead.reflect
        self.assertIs(snakehead.i32, snakehead.i32)
        self.assertIs(snakehead.wrap_u8, snakehead.wrap_u8)
        self.assertIs(snakehead.Ordered, snakehead.Ordered)
        self.assertIs(snakehead.reflect.get, snakehead.reflect.get)
        self.assertTrue(issubclass(snakehead.TaskFailed, Exception))
        self.assertFalse(hasattr(snakehead, "TaskFailed"))


if __name__ == "__main__":
    unittest.main()
