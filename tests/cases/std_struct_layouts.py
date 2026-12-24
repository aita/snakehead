# SPDX-License-Identifier: MIT
# Formats of every code, order and alignment, written out: values, bytes, errors, offsets.
import struct


S0 = struct.Struct('@ b2sH2Q0x')
S1 = struct.Struct('@s1d')
S2 = struct.Struct('>I1p')
S3 = struct.Struct('>2qp 0Ql')
S4 = struct.Struct('< d3L2f')
S5 = struct.Struct('h0h')
S6 = struct.Struct('=2fil1d')
S7 = struct.Struct('!0f0cHb 0I')
S8 = struct.Struct('<q 3d')
S9 = struct.Struct('=? 0i3Q2L L')
S10 = struct.Struct('@fQ')
S11 = struct.Struct('=1c')
S12 = struct.Struct('1e d')
S13 = struct.Struct('<3I p f0I2s')
S14 = struct.Struct('<f')
S15 = struct.Struct('@3Bb 2e')
S16 = struct.Struct('@ fI')
S17 = struct.Struct('= Le1s3i')
S18 = struct.Struct('>ep3f0i')
S19 = struct.Struct('! 1b3l?2c')
S20 = struct.Struct('=3?H2LI')
S21 = struct.Struct('>2p3HH')
S22 = struct.Struct('0s')
S23 = struct.Struct('@x2H0d 0IH')


def t0() -> None:
    try:
        b = struct.pack('@ b2sH2Q0x', -128, b'', 0, 1, 14087796811221747965)
        print(b)
        print(struct.unpack('@ b2sH2Q0x', b))
        print(S0.unpack(b), S0.size, struct.calcsize('@ b2sH2Q0x'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@ b2sH2Q0x', buf, -24, -128, b'', 0, 1, 14087796811221747965)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@ b2sH2Q0x', buf, -24)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@ b2sH2Q0x', bytes(range(1, 49))):
            print(x)
    except struct.error as e:
        print(e)


def t1() -> None:
    try:
        b = struct.pack('@s1d', b'\x97', 1.5)
        print(b)
        print(struct.unpack('@s1d', b))
        print(S1.unpack(b), S1.size, struct.calcsize('@s1d'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@s1d', buf, -1, b'\x97', 1.5)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@s1d', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@s1d', bytes(range(1, 34))):
            print(x)
    except struct.error as e:
        print(e)


def t2() -> None:
    try:
        b = struct.pack('>I1p', 1, b'X\xbb\xbf,\xe0')
        print(b)
        print(struct.unpack('>I1p', b))
        print(S2.unpack(b), S2.size, struct.calcsize('>I1p'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>I1p', buf, 1, 1, b'X\xbb\xbf,\xe0')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>I1p', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>I1p', bytes(range(1, 11))):
            print(x)
    except struct.error as e:
        print(e)


def t3() -> None:
    try:
        b = struct.pack('>2qp 0Ql', 0, 7558645880288028715, b'\x02\xc4Bi\xda', 0)
        print(b)
        print(struct.unpack('>2qp 0Ql', b))
        print(S3.unpack(b), S3.size, struct.calcsize('>2qp 0Ql'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>2qp 0Ql', buf, -21, 0, 7558645880288028715, b'\x02\xc4Bi\xda', 0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>2qp 0Ql', buf, -21)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>2qp 0Ql', bytes(range(1, 44))):
            print(x)
    except struct.error as e:
        print(e)


def t4() -> None:
    try:
        b = struct.pack('< d3L2f', -2.25, 0, 1, 0, 1.5, -2.25)
        print(b)
        print(struct.unpack('< d3L2f', b))
        print(S4.unpack(b), S4.size, struct.calcsize('< d3L2f'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('< d3L2f', buf, -1, -2.25, 0, 1, 0, 1.5, -2.25)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('< d3L2f', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('< d3L2f', bytes(range(1, 57))):
            print(x)
    except struct.error as e:
        print(e)


def t5() -> None:
    try:
        b = struct.pack('h0h', 1)
        print(b)
        print(struct.unpack('h0h', b))
        print(S5.unpack(b), S5.size, struct.calcsize('h0h'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('h0h', buf, 1, 1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('h0h', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('h0h', bytes(range(1, 5))):
            print(x)
    except struct.error as e:
        print(e)


def t6() -> None:
    try:
        b = struct.pack('=2fil1d', -2.25, 0.0, 7, 1, 3)
        print(b)
        print(struct.unpack('=2fil1d', b))
        print(S6.unpack(b), S6.size, struct.calcsize('=2fil1d'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=2fil1d', buf, 0, -2.25, 0.0, 7, 1, 3)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=2fil1d', buf, 0)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=2fil1d', bytes(range(1, 50))):
            print(x)
    except struct.error as e:
        print(e)


def t7() -> None:
    try:
        b = struct.pack('!0f0cHb 0I', 0, 1)
        print(b)
        print(struct.unpack('!0f0cHb 0I', b))
        print(S7.unpack(b), S7.size, struct.calcsize('!0f0cHb 0I'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('!0f0cHb 0I', buf, 3, 0, 1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('!0f0cHb 0I', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('!0f0cHb 0I', bytes(range(1, 7))):
            print(x)
    except struct.error as e:
        print(e)


def t8() -> None:
    try:
        b = struct.pack('<q 3d', 0, -0.0, 0.1, 0.0)
        print(b)
        print(struct.unpack('<q 3d', b))
        print(S8.unpack(b), S8.size, struct.calcsize('<q 3d'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<q 3d', buf, 3, 0, -0.0, 0.1, 0.0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<q 3d', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<q 3d', bytes(range(1, 65))):
            print(x)
    except struct.error as e:
        print(e)


def t9() -> None:
    try:
        b = struct.pack('=? 0i3Q2L L', True, 18446744073709551616, 0, 0, 9, 3810774612, 1)
        print(b)
        print(struct.unpack('=? 0i3Q2L L', b))
        print(S9.unpack(b), S9.size, struct.calcsize('=? 0i3Q2L L'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=? 0i3Q2L L', buf, 1, True, 18446744073709551616, 0, 0, 9, 3810774612, 1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=? 0i3Q2L L', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=? 0i3Q2L L', bytes(range(1, 76))):
            print(x)
    except struct.error as e:
        print(e)


def t10() -> None:
    try:
        b = struct.pack('@fQ', 0.1, 16431771713230441611)
        print(b)
        print(struct.unpack('@fQ', b))
        print(S10.unpack(b), S10.size, struct.calcsize('@fQ'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@fQ', buf, 1, 0.1, 16431771713230441611)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@fQ', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@fQ', bytes(range(1, 34))):
            print(x)
    except struct.error as e:
        print(e)


def t11() -> None:
    try:
        b = struct.pack('=1c', b"a")
        print(b)
        print(struct.unpack('=1c', b))
        print(S11.unpack(b), S11.size, struct.calcsize('=1c'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=1c', buf, 40, b"a")
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=1c', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=1c', bytes(range(1, 3))):
            print(x)
    except struct.error as e:
        print(e)


def t12() -> None:
    try:
        b = struct.pack('1e d', 70000.0, -2.25)
        print(b)
        print(struct.unpack('1e d', b))
        print(S12.unpack(b), S12.size, struct.calcsize('1e d'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('1e d', buf, 1, 70000.0, -2.25)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('1e d', buf, 1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('1e d', bytes(range(1, 34))):
            print(x)
    except struct.error as e:
        print(e)


def t13() -> None:
    try:
        b = struct.pack('<3I p f0I2s', 0, 0, 4294967296, b'j\x9de~', 1e-7, b'')
        print(b)
        print(struct.unpack('<3I p f0I2s', b))
        print(S13.unpack(b), S13.size, struct.calcsize('<3I p f0I2s'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<3I p f0I2s', buf, -20, 0, 0, 4294967296, b'j\x9de~', 1e-7, b'')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<3I p f0I2s', buf, -20)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<3I p f0I2s', bytes(range(1, 39))):
            print(x)
    except struct.error as e:
        print(e)


def t14() -> None:
    try:
        b = struct.pack('<f', -2.25)
        print(b)
        print(struct.unpack('<f', b))
        print(S14.unpack(b), S14.size, struct.calcsize('<f'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('<f', buf, -1, -2.25)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('<f', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('<f', bytes(range(1, 9))):
            print(x)
    except struct.error as e:
        print(e)


def t15() -> None:
    try:
        b = struct.pack('@3Bb 2e', 0, 0, 255, 0, 1.5, 65504.0)
        print(b)
        print(struct.unpack('@3Bb 2e', b))
        print(S15.unpack(b), S15.size, struct.calcsize('@3Bb 2e'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@3Bb 2e', buf, 3, 0, 0, 255, 0, 1.5, 65504.0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@3Bb 2e', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@3Bb 2e', bytes(range(1, 17))):
            print(x)
    except struct.error as e:
        print(e)


def t16() -> None:
    try:
        b = struct.pack('@ fI', 1e39, 9)
        print(b)
        print(struct.unpack('@ fI', b))
        print(S16.unpack(b), S16.size, struct.calcsize('@ fI'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@ fI', buf, -8, 1e39, 9)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@ fI', buf, -8)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@ fI', bytes(range(1, 17))):
            print(x)
    except struct.error as e:
        print(e)


def t17() -> None:
    try:
        b = struct.pack('= Le1s3i', 1, 0.0, b'\xd5\t\x1f\xb5F@', 1, 275186883, -2147483648)
        print(b)
        print(struct.unpack('= Le1s3i', b))
        print(S17.unpack(b), S17.size, struct.calcsize('= Le1s3i'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('= Le1s3i', buf, 3, 1, 0.0, b'\xd5\t\x1f\xb5F@', 1, 275186883, -2147483648)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('= Le1s3i', buf, 3)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('= Le1s3i', bytes(range(1, 39))):
            print(x)
    except struct.error as e:
        print(e)


def t18() -> None:
    try:
        b = struct.pack('>ep3f0i', 1e-7, b'h', 0.1, 0.1, 0.1)
        print(b)
        print(struct.unpack('>ep3f0i', b))
        print(S18.unpack(b), S18.size, struct.calcsize('>ep3f0i'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>ep3f0i', buf, -1, 1e-7, b'h', 0.1, 0.1, 0.1)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>ep3f0i', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>ep3f0i', bytes(range(1, 31))):
            print(x)
    except struct.error as e:
        print(e)


def t19() -> None:
    try:
        b = struct.pack('! 1b3l?2c', 127, -2147483648, 0, 1, True, b"\x00", b"\x00")
        print(b)
        print(struct.unpack('! 1b3l?2c', b))
        print(S19.unpack(b), S19.size, struct.calcsize('! 1b3l?2c'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('! 1b3l?2c', buf, 40, 127, -2147483648, 0, 1, True, b"\x00", b"\x00")
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('! 1b3l?2c', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('! 1b3l?2c', bytes(range(1, 33))):
            print(x)
    except struct.error as e:
        print(e)


def t20() -> None:
    try:
        b = struct.pack('=3?H2LI', True, False, True, 65535, 4294967295, 4294967295, 0)
        print(b)
        print(struct.unpack('=3?H2LI', b))
        print(S20.unpack(b), S20.size, struct.calcsize('=3?H2LI'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('=3?H2LI', buf, 100, True, False, True, 65535, 4294967295, 4294967295, 0)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('=3?H2LI', buf, 100)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('=3?H2LI', bytes(range(1, 35))):
            print(x)
    except struct.error as e:
        print(e)


def t21() -> None:
    try:
        b = struct.pack('>2p3HH', b'', 0, 17903, 0, 8)
        print(b)
        print(struct.unpack('>2p3HH', b))
        print(S21.unpack(b), S21.size, struct.calcsize('>2p3HH'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('>2p3HH', buf, -1, b'', 0, 17903, 0, 8)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('>2p3HH', buf, -1)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('>2p3HH', bytes(range(1, 21))):
            print(x)
    except struct.error as e:
        print(e)


def t22() -> None:
    try:
        b = struct.pack('0s', b'\xfc9')
        print(b)
        print(struct.unpack('0s', b))
        print(S22.unpack(b), S22.size, struct.calcsize('0s'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('0s', buf, 40, b'\xfc9')
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('0s', buf, 40)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('0s', bytes(range(1, 2))):
            print(x)
    except struct.error as e:
        print(e)


def t23() -> None:
    try:
        b = struct.pack('@x2H0d 0IH', 0, 7, 4)
        print(b)
        print(struct.unpack('@x2H0d 0IH', b))
        print(S23.unpack(b), S23.size, struct.calcsize('@x2H0d 0IH'))
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    buf = bytearray(range(60))
    try:
        struct.pack_into('@x2H0d 0IH', buf, 0, 0, 7, 4)
    except (struct.error, OverflowError) as e:
        print(type(e).__name__, e)
    print(buf)
    try:
        print(repr(struct.unpack_from('@x2H0d 0IH', buf, 0)))
    except struct.error as e:
        print(e)
    try:
        for x in struct.iter_unpack('@x2H0d 0IH', bytes(range(1, 22))):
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
