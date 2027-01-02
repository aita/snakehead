# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The same of dynamic code, whose formats are read when it runs.
import struct




def t0() -> None:
    try:
        b = struct.pack('b', 0)
        print(b)
        print(struct.unpack('b', b))
        s = struct.Struct('b')
        print(s.unpack(b), s.size, struct.calcsize('b'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('b', buf, 0, 0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('b', buf, 0)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('b', bytes(range(1, 3))):
            print(x)
    except struct.error as e:
        print(e)


def t1() -> None:
    try:
        b = struct.pack('<l3s 1cs', 2147483647, b'', b"a", b'XE')
        print(b)
        print(struct.unpack('<l3s 1cs', b))
        s = struct.Struct('<l3s 1cs')
        print(s.unpack(b), s.size, struct.calcsize('<l3s 1cs'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<l3s 1cs', buf, -1, 2147483647, b'', b"a", b'XE')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<l3s 1cs', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<l3s 1cs', bytes(range(1, 19))):
            print(x)
    except struct.error as e:
        print(e)


def t2() -> None:
    try:
        b = struct.pack('<1lqs0Q', -42889869, 0, b'U\x89\xf5\x9e\x9b\xd0')
        print(b)
        print(struct.unpack('<1lqs0Q', b))
        s = struct.Struct('<1lqs0Q')
        print(s.unpack(b), s.size, struct.calcsize('<1lqs0Q'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<1lqs0Q', buf, -14, -42889869, 0, b'U\x89\xf5\x9e\x9b\xd0')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<1lqs0Q', buf, -14)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<1lqs0Q', bytes(range(1, 27))):
            print(x)
    except struct.error as e:
        print(e)


def t3() -> None:
    try:
        b = struct.pack('<0q1b 1xBc', 127, 1, b"a")
        print(b)
        print(struct.unpack('<0q1b 1xBc', b))
        s = struct.Struct('<0q1b 1xBc')
        print(s.unpack(b), s.size, struct.calcsize('<0q1b 1xBc'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<0q1b 1xBc', buf, 0, 127, 1, b"a")
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<0q1b 1xBc', buf, 0)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<0q1b 1xBc', bytes(range(1, 9))):
            print(x)
    except struct.error as e:
        print(e)


def t4() -> None:
    try:
        b = struct.pack('= 0e B', 255)
        print(b)
        print(struct.unpack('= 0e B', b))
        s = struct.Struct('= 0e B')
        print(s.unpack(b), s.size, struct.calcsize('= 0e B'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('= 0e B', buf, 3, 255)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('= 0e B', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('= 0e B', bytes(range(1, 3))):
            print(x)
    except struct.error as e:
        print(e)


def t5() -> None:
    try:
        b = struct.pack('> 3Q', 669044901161695951, 0, 16639335038755257970)
        print(b)
        print(struct.unpack('> 3Q', b))
        s = struct.Struct('> 3Q')
        print(s.unpack(b), s.size, struct.calcsize('> 3Q'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('> 3Q', buf, 3, 669044901161695951, 0, 16639335038755257970)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('> 3Q', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('> 3Q', bytes(range(1, 50))):
            print(x)
    except struct.error as e:
        print(e)


def t6() -> None:
    try:
        b = struct.pack('@ 1f', 65504.0)
        print(b)
        print(struct.unpack('@ 1f', b))
        s = struct.Struct('@ 1f')
        print(s.unpack(b), s.size, struct.calcsize('@ 1f'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@ 1f', buf, 40, 65504.0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@ 1f', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@ 1f', bytes(range(1, 10))):
            print(x)
    except struct.error as e:
        print(e)


def t7() -> None:
    try:
        b = struct.pack('>1?i 0d', True, 2147483647)
        print(b)
        print(struct.unpack('>1?i 0d', b))
        s = struct.Struct('>1?i 0d')
        print(s.unpack(b), s.size, struct.calcsize('>1?i 0d'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>1?i 0d', buf, 3, True, 2147483647)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>1?i 0d', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>1?i 0d', bytes(range(1, 11))):
            print(x)
    except struct.error as e:
        print(e)


def t8() -> None:
    try:
        b = struct.pack('<0le', 70000.0)
        print(b)
        print(struct.unpack('<0le', b))
        s = struct.Struct('<0le')
        print(s.unpack(b), s.size, struct.calcsize('<0le'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<0le', buf, -2, 70000.0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<0le', buf, -2)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<0le', bytes(range(1, 5))):
            print(x)
    except struct.error as e:
        print(e)


def t9() -> None:
    try:
        b = struct.pack('=3i?h b', -1695548676, -1180591620717411303424, 8, False, -3, 94)
        print(b)
        print(struct.unpack('=3i?h b', b))
        s = struct.Struct('=3i?h b')
        print(s.unpack(b), s.size, struct.calcsize('=3i?h b'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=3i?h b', buf, 0, -1695548676, -1180591620717411303424, 8, False, -3, 94)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=3i?h b', buf, 0)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=3i?h b', bytes(range(1, 33))):
            print(x)
    except struct.error as e:
        print(e)


def t10() -> None:
    try:
        b = struct.pack('<h p3B q d', -32768, b'\xf8\xedj', 0, 0, 1, -9223372036854775808, 1e-7)
        print(b)
        print(struct.unpack('<h p3B q d', b))
        s = struct.Struct('<h p3B q d')
        print(s.unpack(b), s.size, struct.calcsize('<h p3B q d'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<h p3B q d', buf, 40, -32768, b'\xf8\xedj', 0, 0, 1, -9223372036854775808, 1e-7)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<h p3B q d', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<h p3B q d', bytes(range(1, 45))):
            print(x)
    except struct.error as e:
        print(e)


def t11() -> None:
    try:
        b = struct.pack('!3xB', 1)
        print(b)
        print(struct.unpack('!3xB', b))
        s = struct.Struct('!3xB')
        print(s.unpack(b), s.size, struct.calcsize('!3xB'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('!3xB', buf, 3, 1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('!3xB', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('!3xB', bytes(range(1, 9))):
            print(x)
    except struct.error as e:
        print(e)


def t12() -> None:
    try:
        b = struct.pack('=1l2d2I3p', 0, -2.25, 65504.0, 0, 1, b'\x92')
        print(b)
        print(struct.unpack('=1l2d2I3p', b))
        s = struct.Struct('=1l2d2I3p')
        print(s.unpack(b), s.size, struct.calcsize('=1l2d2I3p'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=1l2d2I3p', buf, 1, 0, -2.25, 65504.0, 0, 1, b'\x92')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=1l2d2I3p', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=1l2d2I3p', bytes(range(1, 63))):
            print(x)
    except struct.error as e:
        print(e)


def t13() -> None:
    try:
        b = struct.pack('>B l2h2e', 1, 3, -9120, 0, -0.0, 0.1)
        print(b)
        print(struct.unpack('>B l2h2e', b))
        s = struct.Struct('>B l2h2e')
        print(s.unpack(b), s.size, struct.calcsize('>B l2h2e'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>B l2h2e', buf, 40, 1, 3, -9120, 0, -0.0, 0.1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>B l2h2e', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>B l2h2e', bytes(range(1, 28))):
            print(x)
    except struct.error as e:
        print(e)


def t14() -> None:
    try:
        b = struct.pack('=0f1b3e1Qx', -128, -0.0, 3, -0.0, 18446744073709551615)
        print(b)
        print(struct.unpack('=0f1b3e1Qx', b))
        s = struct.Struct('=0f1b3e1Qx')
        print(s.unpack(b), s.size, struct.calcsize('=0f1b3e1Qx'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=0f1b3e1Qx', buf, -17, -128, -0.0, 3, -0.0, 18446744073709551615)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=0f1b3e1Qx', buf, -17)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=0f1b3e1Qx', bytes(range(1, 33))):
            print(x)
    except struct.error as e:
        print(e)


def t15() -> None:
    try:
        b = struct.pack('<?2d2h b3p', False, 1e-7, float("inf"), 1, -29160, 1, b'E\x1b')
        print(b)
        print(struct.unpack('<?2d2h b3p', b))
        s = struct.Struct('<?2d2h b3p')
        print(s.unpack(b), s.size, struct.calcsize('<?2d2h b3p'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<?2d2h b3p', buf, 3, False, 1e-7, float("inf"), 1, -29160, 1, b'E\x1b')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<?2d2h b3p', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<?2d2h b3p', bytes(range(1, 52))):
            print(x)
    except struct.error as e:
        print(e)


def t16() -> None:
    try:
        b = struct.pack('< I2Lq3Q', 8, 0, 0, 9223372036854775807, 1, 18446744073709551615, 1)
        print(b)
        print(struct.unpack('< I2Lq3Q', b))
        s = struct.Struct('< I2Lq3Q')
        print(s.unpack(b), s.size, struct.calcsize('< I2Lq3Q'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('< I2Lq3Q', buf, -1, 8, 0, 0, 9223372036854775807, 1, 18446744073709551615, 1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('< I2Lq3Q', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('< I2Lq3Q', bytes(range(1, 89))):
            print(x)
    except struct.error as e:
        print(e)


def t17() -> None:
    try:
        b = struct.pack('<2I0s i 2e', 4294967295, 8, b'\xcc\xaf\x8f', 3, 0.1, 65504.0)
        print(b)
        print(struct.unpack('<2I0s i 2e', b))
        s = struct.Struct('<2I0s i 2e')
        print(s.unpack(b), s.size, struct.calcsize('<2I0s i 2e'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<2I0s i 2e', buf, 1, 4294967295, 8, b'\xcc\xaf\x8f', 3, 0.1, 65504.0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<2I0s i 2e', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<2I0s i 2e', bytes(range(1, 33))):
            print(x)
    except struct.error as e:
        print(e)


def t18() -> None:
    try:
        b = struct.pack('=p2qh ?', b'\xdf\x04\xa4y\xc7', 0, 0, 0, False)
        print(b)
        print(struct.unpack('=p2qh ?', b))
        s = struct.Struct('=p2qh ?')
        print(s.unpack(b), s.size, struct.calcsize('=p2qh ?'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=p2qh ?', buf, 1, b'\xdf\x04\xa4y\xc7', 0, 0, 0, False)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=p2qh ?', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=p2qh ?', bytes(range(1, 41))):
            print(x)
    except struct.error as e:
        print(e)


def t19() -> None:
    try:
        b = struct.pack('@0ef', -2.25)
        print(b)
        print(struct.unpack('@0ef', b))
        s = struct.Struct('@0ef')
        print(s.unpack(b), s.size, struct.calcsize('@0ef'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@0ef', buf, 1, -2.25)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@0ef', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@0ef', bytes(range(1, 10))):
            print(x)
    except struct.error as e:
        print(e)


def t20() -> None:
    try:
        b = struct.pack('<?BQ', False, 162, 3124932874111753020)
        print(b)
        print(struct.unpack('<?BQ', b))
        s = struct.Struct('<?BQ')
        print(s.unpack(b), s.size, struct.calcsize('<?BQ'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<?BQ', buf, 100, False, 162, 3124932874111753020)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<?BQ', buf, 100)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<?BQ', bytes(range(1, 21))):
            print(x)
    except struct.error as e:
        print(e)


def t21() -> None:
    try:
        b = struct.pack('?h1si', True, 0, b'\xee\x19\xf3{!\xf6', -2017032393)
        print(b)
        print(struct.unpack('?h1si', b))
        s = struct.Struct('?h1si')
        print(s.unpack(b), s.size, struct.calcsize('?h1si'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('?h1si', buf, 0, True, 0, b'\xee\x19\xf3{!\xf6', -2017032393)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('?h1si', buf, 0)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('?h1si', bytes(range(1, 25))):
            print(x)
    except struct.error as e:
        print(e)


def t22() -> None:
    try:
        b = struct.pack('@1x0fexe', -0.0, 1e-7)
        print(b)
        print(struct.unpack('@1x0fexe', b))
        s = struct.Struct('@1x0fexe')
        print(s.unpack(b), s.size, struct.calcsize('@1x0fexe'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@1x0fexe', buf, 40, -0.0, 1e-7)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@1x0fexe', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@1x0fexe', bytes(range(1, 21))):
            print(x)
    except struct.error as e:
        print(e)


def t23() -> None:
    try:
        b = struct.pack('>0?B', 1180591620717411303424)
        print(b)
        print(struct.unpack('>0?B', b))
        s = struct.Struct('>0?B')
        print(s.unpack(b), s.size, struct.calcsize('>0?B'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>0?B', buf, -1, 1180591620717411303424)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>0?B', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>0?B', bytes(range(1, 4))):
            print(x)
    except struct.error as e:
        print(e)


t0()
t1()
t2()
t3()
t4()
t5()
t6()
t7()
t8()
t9()
t10()
t11()
t12()
t13()
t14()
t15()
t16()
t17()
t18()
t19()
t20()
t21()
t22()
t23()
