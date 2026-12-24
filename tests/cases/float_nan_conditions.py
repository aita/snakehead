# SPDX-License-Identifier: MIT
# Floats with nan and the infinities among them compared in branches, conditions and comprehensions, as
# tests/fuzz/gen.py (s_nan) writes them: every comparison with a nan is False but !=
import math


def u0() -> None:
    f3, f4 = 1e300, 3.5
    l2 = [1e22, float('nan'), f3, f4, -float('nan'), float('inf')]
    for f1 in l2:
        if f1 < f4:
            print('a', f1, 1 if f1 > 0.0 else 2)
        elif f3 < f1 < f4:
            print('b0', f1, f3 < f1 < f4)
        elif not f1 >= 1e308 or f1 <= f4:
            print('b1', f1, f3 == f1)
        else:
            print('c', f1)
        while 1e308 < f1:
            print('d', f1)
            break
    print([f1 for f1 in l2 if f4 < f1])
    f7, f8 = -0.0, 1e15
    l6 = [123456789.125, float('nan'), f7, f8, -float('nan'), -1e308]
    for f5 in l6:
        if f8 <= f5:
            print('a', f5, 1 if f7 <= f5 <= f8 else 2)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if f5 == f5])
    f11, f12 = float('inf'), 1.0
    l10 = [1e300, float('nan'), f11, f12, -float('nan'), 0.0]
    for f9 in l10:
        if f9 != f9:
            print('a', f9, 1 if f9 != f9 else 2)
        elif not f9 <= f12:
            print('b0', f9, math.isnan(f9))
        else:
            print('c', f9)
        while f11 < f9 <= f12:
            print('d', f9)
            break
    print([f9 for f9 in l10 if not f9 <= f12])


def u1() -> None:
    f3, f4 = 0.0001, float('-inf')
    l2 = [0.0001, float('nan'), f3, f4, -float('nan'), 1e22]
    for f1 in l2:
        if not f1 != 1e308:
            print('a', f1, 1 if f1 < float('inf') or f3 < f1 <= f4 else 2)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if float('inf') == f1])
    f7, f8 = 5e-324, -0.0
    l6 = [-0.0, float('nan'), f7, f8, -float('nan'), 1e15]
    for f5 in l6:
        if f7 < f5:
            print('a', f5, 1 if not f5 < float('inf') else 2)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if 0.0 >= f5])
    f11, f12 = 2.675, 1e15
    l10 = [0.0, float('nan'), f11, f12, -float('nan'), 0.5]
    for f9 in l10:
        if not f9 != -1.5:
            print('a', f9, 1 if math.isfinite(f9) or f11 <= f9 < f12 else 2)
        elif f9 == 1e308 and f9 != f12:
            print('b0', f9, f12 <= f9)
        elif f11 < f9 < f12:
            print('b1', f9, f9 != f12)
        else:
            print('c', f9)
        while 0.0 > f9:
            print('d', f9)
            break
    print([f9 for f9 in l10 if f9 != f9])


def u2() -> None:
    f3, f4 = 0.0001, 0.0
    l2 = [9.223372036854775e18, float('nan'), f3, f4, -float('nan'), 0.0]
    for f1 in l2:
        if math.isfinite(f1) or f1 < f3:
            print('a', f1, 1 if f1 != f1 else 2)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if not f1 <= -1.5 and not f1 != f4])
    f7, f8 = 1e-5, -1e308
    l6 = [0.0001, float('nan'), f7, f8, -float('nan'), -1.5]
    for f5 in l6:
        if math.isfinite(f5):
            print('a', f5, 1 if f5 != f5 or -1.5 >= f5 else 2)
        elif f5 > f7 or f5 == f5:
            print('b0', f5, not f5 <= 1e308 and math.isnan(f5))
        else:
            print('c', f5)
    print([f5 for f5 in l6 if f5 != 0.0])
    f11, f12 = -1.5, float('nan')
    l10 = [3.5, float('nan'), f11, f12, -float('nan'), 0.0]
    for f9 in l10:
        if f9 != f9:
            print('a', f9, 1 if not f9 <= f11 else 2)
        elif f11 <= f9 < f12:
            print('b0', f9, f9 == f12)
        else:
            print('c', f9)
        while f9 <= 0.0 or f11 < f9 < f12:
            print('d', f9)
            break
    print([f9 for f9 in l10 if f9 >= 1e308 or f9 == -1.5])


def u3() -> None:
    f3, f4 = -1.5, 2.675
    l2 = [1.0, float('nan'), f3, f4, -float('nan'), 3.5]
    for f1 in l2:
        if math.isfinite(f1) or math.isinf(f1):
            print('a', f1, 1 if f1 * 0.0 != f1 - f1 else 2)
        elif math.isinf(f1) or not f1 != -1.5:
            print('b0', f1, f1 < float('inf'))
        else:
            print('c', f1)
    print([f1 for f1 in l2 if 0.0 <= f1 and f1 < 1e308])
    f7, f8 = 123456789.125, 0.5
    l6 = [1e15, float('nan'), f7, f8, -float('nan'), 5e-324]
    for f5 in l6:
        if f7 < f5 <= f8:
            print('a', f5, 1 if f5 * 0.0 >= f5 - f5 and 0.0 > f5 else 2)
        else:
            print('c', f5)
        while f5 > -1.5:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f8 < f5 and f8 <= f5])
    f11, f12 = 2.675, float('inf')
    l10 = [0.5, float('nan'), f11, f12, -float('nan'), 1e-5]
    for f9 in l10:
        if f9 <= f11:
            print('a', f9, 1 if f11 < f9 < f12 and f11 <= f9 <= f12 else 2)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f9 != float('inf') or f9 <= f12])


def u4() -> None:
    f3, f4 = 0.0001, float('nan')
    l2 = [3.5, float('nan'), f3, f4, -float('nan'), 2.675]
    for f1 in l2:
        if f1 == f1 or f1 * 0.0 != f1 - f1:
            print('a', f1, 1 if f1 < f3 and f1 != -1.5 else 2)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if f3 <= f1 <= f4])
    f7, f8 = 9007199254740993.0, 5e-324
    l6 = [0.0001, float('nan'), f7, f8, -float('nan'), float('nan')]
    for f5 in l6:
        if f5 == f7:
            print('a', f5, 1 if f5 >= 1e308 else 2)
        elif f7 != f5 and f5 != float('inf'):
            print('b0', f5, not f5 != 0.0)
        elif f7 <= f5 < f8:
            print('b1', f5, not f5 != 0.0)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if f5 * 0.0 <= f5 - f5])
    f11, f12 = 1e15, 0.5
    l10 = [0.1, float('nan'), f11, f12, -float('nan'), 123456789.125]
    for f9 in l10:
        if not f9 != 1e308:
            print('a', f9, 1 if f9 == f9 else 2)
        elif f9 < float('inf') or not f9 == -1.5:
            print('b0', f9, f11 < f9 < f12 or f12 >= f9)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f12 != f9 or math.isfinite(f9)])


def u5() -> None:
    f3, f4 = 0.5, 9007199254740993.0
    l2 = [float('nan'), float('nan'), f3, f4, -float('nan'), float('inf')]
    for f1 in l2:
        if f3 < f1 < f4:
            print('a', f1, 1 if f1 < f4 or f3 < f1 < f4 else 2)
        elif f1 == f1 and f1 != float('inf'):
            print('b0', f1, f1 == float('inf') and f1 != f1)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if f1 == f1])
    f7, f8 = 1e-5, 0.5
    l6 = [float('nan'), float('nan'), f7, f8, -float('nan'), 123456789.125]
    for f5 in l6:
        if -1.5 < f5 or f5 > 1e308:
            print('a', f5, 1 if math.isfinite(f5) else 2)
        else:
            print('c', f5)
        while not f5 == float('inf') and f7 <= f5 <= f8:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f5 == f5])
    f11, f12 = 1e15, float('inf')
    l10 = [3.5, float('nan'), f11, f12, -float('nan'), float('inf')]
    for f9 in l10:
        if f9 != f9:
            print('a', f9, 1 if f11 <= f9 <= f12 else 2)
        elif f9 != f9:
            print('b0', f9, f9 != f9)
        elif f9 == f9 or f9 != f9:
            print('b1', f9, f9 * 0.0 >= f9 - f9)
        else:
            print('c', f9)
        while math.isfinite(f9) and 0.0 >= f9:
            print('d', f9)
            break
    print([f9 for f9 in l10 if f9 * 0.0 > f9 - f9 or f11 <= f9 < f12])


def u6() -> None:
    f3, f4 = 5e-324, 0.5
    l2 = [2.675, float('nan'), f3, f4, -float('nan'), 3.5]
    for f1 in l2:
        if not f1 <= -1.5:
            print('a', f1, 1 if not f1 != f3 and f3 < f1 < f4 else 2)
        elif f1 <= 0.0:
            print('b0', f1, math.isfinite(f1))
        else:
            print('c', f1)
    print([f1 for f1 in l2 if f1 * 0.0 != f1 - f1 and not f1 <= -1.5])
    f7, f8 = 0.5, 1e22
    l6 = [0.5, float('nan'), f7, f8, -float('nan'), 1e300]
    for f5 in l6:
        if not f5 == -1.5:
            print('a', f5, 1 if f5 <= float('inf') and f5 <= f7 else 2)
        else:
            print('c', f5)
        while f5 <= 0.0:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f7 <= f5 < f8])
    f11, f12 = 123456789.125, 1.0
    l10 = [float('inf'), float('nan'), f11, f12, -float('nan'), 0.0]
    for f9 in l10:
        if f9 >= float('inf'):
            print('a', f9, 1 if not f9 != 0.0 and f11 < f9 < f12 else 2)
        elif 0.0 <= f9:
            print('b0', f9, not f9 != f12)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f9 != float('inf') or f9 * 0.0 > f9 - f9])


def u7() -> None:
    f3, f4 = 9007199254740993.0, 2.5
    l2 = [1e-5, float('nan'), f3, f4, -float('nan'), 1e15]
    for f1 in l2:
        if f1 >= 0.0 or not f1 != -1.5:
            print('a', f1, 1 if 0.0 < f1 or f1 > f4 else 2)
        elif f1 == 0.0 and f1 < -1.5:
            print('b0', f1, -1.5 == f1)
        elif f1 != float('inf'):
            print('b1', f1, f1 != f1)
        else:
            print('c', f1)
        while f1 <= f4 and -1.5 == f1:
            print('d', f1)
            break
    print([f1 for f1 in l2 if math.isfinite(f1) or f1 < -1.5])
    f7, f8 = 0.1, 0.0
    l6 = [1e300, float('nan'), f7, f8, -float('nan'), 1e15]
    for f5 in l6:
        if f5 == f5 and f5 == f5:
            print('a', f5, 1 if f5 == -1.5 else 2)
        elif not f5 > 0.0:
            print('b0', f5, f5 * 0.0 < f5 - f5)
        elif f5 > -1.5:
            print('b1', f5, f5 != f5)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if float('inf') == f5])
    f11, f12 = 1e15, -0.0
    l10 = [0.1, float('nan'), f11, f12, -float('nan'), 0.0]
    for f9 in l10:
        if not f9 == 1e308:
            print('a', f9, 1 if not f9 > float('inf') else 2)
        elif f9 * 0.0 > f9 - f9 or f9 == f9:
            print('b0', f9, f11 <= f9 <= f12 or f11 <= f9)
        elif not f9 <= -1.5:
            print('b1', f9, -1.5 != f9)
        else:
            print('c', f9)
        while float('inf') < f9:
            print('d', f9)
            break
    print([f9 for f9 in l10 if f11 <= f9 < f12 and f9 >= float('inf')])


def u8() -> None:
    f3, f4 = float('nan'), 9.223372036854775e18
    l2 = [float('-inf'), float('nan'), f3, f4, -float('nan'), 1e16]
    for f1 in l2:
        if f1 != f1 and f3 < f1 < f4:
            print('a', f1, 1 if f3 <= f1 <= f4 else 2)
        elif 0.0 >= f1 or f1 != f1:
            print('b0', f1, f3 < f1 < f4 or f1 != f1)
        elif f3 <= f1 <= f4:
            print('b1', f1, f3 < f1 <= f4 or not f1 >= 1e308)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if 1e308 != f1 and math.isfinite(f1)])
    f7, f8 = 2.675, -1e308
    l6 = [1e16, float('nan'), f7, f8, -float('nan'), 9007199254740993.0]
    for f5 in l6:
        if f5 == f5 and math.isinf(f5):
            print('a', f5, 1 if f5 != f5 and f5 <= f7 else 2)
        elif float('inf') != f5:
            print('b0', f5, not f5 == f8 and f7 <= f5 <= f8)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if f7 < f5 <= f8])
    f11, f12 = float('nan'), 1e16
    l10 = [0.0, float('nan'), f11, f12, -float('nan'), float('-inf')]
    for f9 in l10:
        if f11 < f9 <= f12:
            print('a', f9, 1 if math.isinf(f9) else 2)
        else:
            print('c', f9)
        while f11 < f9 <= f12 and f9 > float('inf'):
            print('d', f9)
            break
    print([f9 for f9 in l10 if f9 >= f11])


def u9() -> None:
    f3, f4 = 2.5, 2.5
    l2 = [-0.0, float('nan'), f3, f4, -float('nan'), 1e16]
    for f1 in l2:
        if f1 == f1 and math.isfinite(f1):
            print('a', f1, 1 if f1 < 0.0 and f3 <= f1 <= f4 else 2)
        else:
            print('c', f1)
        while f3 < f1 <= f4:
            print('d', f1)
            break
    print([f1 for f1 in l2 if f3 < f1 < f4 and f3 < f1 <= f4])
    f7, f8 = -1.5, 0.1
    l6 = [1e16, float('nan'), f7, f8, -float('nan'), 3.5]
    for f5 in l6:
        if f5 == f5 and f5 != f5:
            print('a', f5, 1 if f5 != f5 else 2)
        elif f5 != f5:
            print('b0', f5, not f5 != float('inf') or math.isfinite(f5))
        elif f5 != 1e308 and f7 <= f5 <= f8:
            print('b1', f5, f5 >= 0.0)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if math.isfinite(f5) or not f5 <= float('inf')])
    f11, f12 = 1e-5, 2.5
    l10 = [1e15, float('nan'), f11, f12, -float('nan'), 3.5]
    for f9 in l10:
        if f9 != f9 and not f9 <= float('inf'):
            print('a', f9, 1 if f11 < f9 < f12 else 2)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f9 == float('inf')])


def u10() -> None:
    f3, f4 = 5e-324, 1e-5
    l2 = [float('-inf'), float('nan'), f3, f4, -float('nan'), -1.5]
    for f1 in l2:
        if f3 <= f1 < f4:
            print('a', f1, 1 if f1 > f3 else 2)
        elif f1 * 0.0 <= f1 - f1 or f3 <= f1 <= f4:
            print('b0', f1, not f1 != -1.5 and f3 != f1)
        elif f1 != f1:
            print('b1', f1, f3 < f1 <= f4)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if f1 != f1])
    f7, f8 = 1e16, 1e16
    l6 = [-0.0, float('nan'), f7, f8, -float('nan'), 1e300]
    for f5 in l6:
        if f5 != f5 or f5 * 0.0 != f5 - f5:
            print('a', f5, 1 if f5 <= f7 else 2)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if f5 > 1e308 and f7 < f5 < f8])
    f11, f12 = 9.223372036854775e18, 1e300
    l10 = [-1e308, float('nan'), f11, f12, -float('nan'), float('-inf')]
    for f9 in l10:
        if float('inf') < f9 or f11 != f9:
            print('a', f9, 1 if f11 <= f9 < f12 else 2)
        elif f11 <= f9 <= f12 and f9 != f9:
            print('b0', f9, f9 <= f12)
        elif f11 <= f9 <= f12:
            print('b1', f9, f11 <= f9 <= f12 and f12 == f9)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if not f9 >= 0.0])


def u11() -> None:
    f3, f4 = 2.5, 1.0
    l2 = [9.223372036854775e18, float('nan'), f3, f4, -float('nan'), 2.5]
    for f1 in l2:
        if f1 != f1 or f3 > f1:
            print('a', f1, 1 if not f1 <= f3 or math.isnan(f1) else 2)
        elif f1 != 1e308 and f3 <= f1 < f4:
            print('b0', f1, f1 == f1)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if f1 >= f3])
    f7, f8 = float('-inf'), 9007199254740993.0
    l6 = [-1e308, float('nan'), f7, f8, -float('nan'), 9.223372036854775e18]
    for f5 in l6:
        if math.isnan(f5):
            print('a', f5, 1 if f7 < f5 < f8 else 2)
        elif f5 <= -1.5:
            print('b0', f5, not f5 <= 1e308)
        elif f7 < f5 <= f8:
            print('b1', f5, f5 > -1.5 or f7 != f5)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if 0.0 >= f5])
    f11, f12 = 0.5, -1e308
    l10 = [0.0001, float('nan'), f11, f12, -float('nan'), 0.0]
    for f9 in l10:
        if f9 != f9:
            print('a', f9, 1 if f9 * 0.0 >= f9 - f9 and not f9 <= 0.0 else 2)
        else:
            print('c', f9)
        while f9 <= float('inf'):
            print('d', f9)
            break
    print([f9 for f9 in l10 if f11 < f9 <= f12 or not f9 != -1.5])


def u12() -> None:
    f3, f4 = 1e16, 1e16
    l2 = [0.0, float('nan'), f3, f4, -float('nan'), 0.0001]
    for f1 in l2:
        if f3 <= f1 < f4:
            print('a', f1, 1 if f1 != -1.5 or math.isinf(f1) else 2)
        elif f4 < f1:
            print('b0', f1, 0.0 < f1 or f1 >= f4)
        else:
            print('c', f1)
        while math.isfinite(f1):
            print('d', f1)
            break
    print([f1 for f1 in l2 if math.isfinite(f1) or f1 != f1])
    f7, f8 = -1e308, 9007199254740993.0
    l6 = [9007199254740993.0, float('nan'), f7, f8, -float('nan'), 2.675]
    for f5 in l6:
        if f7 <= f5 < f8:
            print('a', f5, 1 if f5 != f5 else 2)
        elif not f5 > float('inf'):
            print('b0', f5, f5 >= -1.5)
        else:
            print('c', f5)
    print([f5 for f5 in l6 if f5 == -1.5 or f7 <= f5 <= f8])
    f11, f12 = 0.0001, 9007199254740993.0
    l10 = [1e15, float('nan'), f11, f12, -float('nan'), 3.5]
    for f9 in l10:
        if f12 <= f9:
            print('a', f9, 1 if f9 * 0.0 == f9 - f9 or f11 < f9 < f12 else 2)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f9 < 1e308])


def u13() -> None:
    f3, f4 = 123456789.125, 1e300
    l2 = [-0.0, float('nan'), f3, f4, -float('nan'), 123456789.125]
    for f1 in l2:
        if not f1 >= 0.0:
            print('a', f1, 1 if f1 == f1 else 2)
        elif f1 < f3:
            print('b0', f1, f1 * 0.0 < f1 - f1)
        elif not f1 == f4:
            print('b1', f1, math.isinf(f1) and f1 * 0.0 == f1 - f1)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if f1 * 0.0 > f1 - f1])
    f7, f8 = 1e16, -1e308
    l6 = [123456789.125, float('nan'), f7, f8, -float('nan'), 1e-5]
    for f5 in l6:
        if f5 * 0.0 <= f5 - f5 or math.isnan(f5):
            print('a', f5, 1 if f5 == f5 or f5 != f5 else 2)
        elif not f5 <= 0.0 and f5 == f5:
            print('b0', f5, f5 != f5)
        elif math.isfinite(f5) and f5 != f5:
            print('b1', f5, f7 <= f5 < f8)
        else:
            print('c', f5)
        while f5 == f5 and f5 == f5:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f7 > f5])
    f11, f12 = -1.5, 0.0
    l10 = [float('nan'), float('nan'), f11, f12, -float('nan'), float('inf')]
    for f9 in l10:
        if f9 == f9 and -1.5 <= f9:
            print('a', f9, 1 if not f9 > float('inf') or 0.0 < f9 else 2)
        else:
            print('c', f9)
        while f9 == f9 or f12 >= f9:
            print('d', f9)
            break
    print([f9 for f9 in l10 if f11 < f9 < f12])


def u14() -> None:
    f3, f4 = 1e15, 0.1
    l2 = [3.5, float('nan'), f3, f4, -float('nan'), 1e-5]
    for f1 in l2:
        if f4 != f1:
            print('a', f1, 1 if f1 == f3 and f1 != f3 else 2)
        elif f1 != f1:
            print('b0', f1, f1 < float('inf') or f1 <= 1e308)
        elif f1 * 0.0 > f1 - f1:
            print('b1', f1, f1 != f1)
        else:
            print('c', f1)
        while f1 <= 0.0:
            print('d', f1)
            break
    print([f1 for f1 in l2 if f3 < f1 <= f4 or f1 > float('inf')])
    f7, f8 = 0.0, 2.5
    l6 = [0.1, float('nan'), f7, f8, -float('nan'), -1e308]
    for f5 in l6:
        if f5 * 0.0 >= f5 - f5:
            print('a', f5, 1 if not f5 > f7 else 2)
        elif f7 > f5:
            print('b0', f5, f5 != f5)
        elif math.isinf(f5) or f7 < f5 < f8:
            print('b1', f5, f5 > 0.0 or f7 < f5 <= f8)
        else:
            print('c', f5)
        while f7 <= f5 <= f8:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f5 < 1e308 or f7 <= f5 < f8])
    f11, f12 = float('nan'), -0.0
    l10 = [1e16, float('nan'), f11, f12, -float('nan'), 0.1]
    for f9 in l10:
        if f9 == float('inf'):
            print('a', f9, 1 if f11 <= f9 and f9 != f9 else 2)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if math.isfinite(f9)])


def u15() -> None:
    f3, f4 = -1e308, 1e300
    l2 = [9007199254740993.0, float('nan'), f3, f4, -float('nan'), float('nan')]
    for f1 in l2:
        if f1 * 0.0 <= f1 - f1 or f1 <= f3:
            print('a', f1, 1 if 0.0 > f1 else 2)
        elif f3 <= f1 <= f4 and math.isfinite(f1):
            print('b0', f1, f1 == f1 and f1 >= 0.0)
        else:
            print('c', f1)
        while f1 != f1:
            print('d', f1)
            break
    print([f1 for f1 in l2 if f3 < f1 <= f4])
    f7, f8 = 2.5, 9007199254740993.0
    l6 = [2.5, float('nan'), f7, f8, -float('nan'), 2.5]
    for f5 in l6:
        if f5 != f8 or not f5 == -1.5:
            print('a', f5, 1 if float('inf') != f5 or f5 >= -1.5 else 2)
        elif math.isfinite(f5):
            print('b0', f5, f5 * 0.0 == f5 - f5)
        else:
            print('c', f5)
        while f5 != f5:
            print('d', f5)
            break
    print([f5 for f5 in l6 if not f5 != -1.5])
    f11, f12 = 5e-324, 2.5
    l10 = [9.223372036854775e18, float('nan'), f11, f12, -float('nan'), 0.5]
    for f9 in l10:
        if f9 == f9:
            print('a', f9, 1 if 0.0 == f9 else 2)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f9 < 1e308 or f9 >= 1e308])


def u16() -> None:
    f3, f4 = 1e15, -0.0
    l2 = [float('-inf'), float('nan'), f3, f4, -float('nan'), 5e-324]
    for f1 in l2:
        if f3 < f1 < f4:
            print('a', f1, 1 if f1 != f1 and f3 < f1 <= f4 else 2)
        else:
            print('c', f1)
        while f1 * 0.0 >= f1 - f1:
            print('d', f1)
            break
    print([f1 for f1 in l2 if float('inf') <= f1 or f1 >= f4])
    f7, f8 = 1.0, -0.0
    l6 = [1e-5, float('nan'), f7, f8, -float('nan'), float('nan')]
    for f5 in l6:
        if f7 < f5 <= f8 and -1.5 != f5:
            print('a', f5, 1 if f5 == 0.0 or f7 < f5 <= f8 else 2)
        elif f7 <= f5 <= f8:
            print('b0', f5, 1e308 != f5)
        else:
            print('c', f5)
        while not f5 < float('inf') or f7 <= f5 < f8:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f8 <= f5 or f8 == f5])
    f11, f12 = 9.223372036854775e18, float('nan')
    l10 = [2.5, float('nan'), f11, f12, -float('nan'), 1e-5]
    for f9 in l10:
        if f11 < f9:
            print('a', f9, 1 if f9 <= f11 else 2)
        elif f9 != -1.5 or f11 < f9 < f12:
            print('b0', f9, -1.5 > f9 or f11 < f9 <= f12)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if not f9 < 1e308 and not f9 < 0.0])


def u17() -> None:
    f3, f4 = float('inf'), 2.5
    l2 = [1e-5, float('nan'), f3, f4, -float('nan'), 1e22]
    for f1 in l2:
        if f3 <= f1 <= f4 or f1 <= 1e308:
            print('a', f1, 1 if f1 == f1 else 2)
        elif f1 != f1 and f1 != f1:
            print('b0', f1, -1.5 <= f1 or math.isfinite(f1))
        else:
            print('c', f1)
        while math.isnan(f1):
            print('d', f1)
            break
    print([f1 for f1 in l2 if f1 > 0.0 and f1 <= 1e308])
    f7, f8 = 0.5, 1e16
    l6 = [0.0, float('nan'), f7, f8, -float('nan'), -1e308]
    for f5 in l6:
        if f5 != f7 or f5 != f5:
            print('a', f5, 1 if f5 == f5 else 2)
        else:
            print('c', f5)
        while f5 <= f8:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f5 != f5])
    f11, f12 = 0.0, float('-inf')
    l10 = [1e22, float('nan'), f11, f12, -float('nan'), 9.223372036854775e18]
    for f9 in l10:
        if not f9 != -1.5:
            print('a', f9, 1 if f11 != f9 or float('inf') != f9 else 2)
        elif f9 > f12:
            print('b0', f9, f9 == f12 and float('inf') != f9)
        elif f9 * 0.0 <= f9 - f9:
            print('b1', f9, 1e308 <= f9)
        else:
            print('c', f9)
        while not f9 == f12 or f12 == f9:
            print('d', f9)
            break
    print([f9 for f9 in l10 if not f9 >= f12 or f9 != f9])


def u18() -> None:
    f3, f4 = 1e-5, float('inf')
    l2 = [1e15, float('nan'), f3, f4, -float('nan'), 3.5]
    for f1 in l2:
        if f3 <= f1 < f4 or f1 >= 0.0:
            print('a', f1, 1 if not f1 == f3 else 2)
        else:
            print('c', f1)
    print([f1 for f1 in l2 if not f1 != f3])
    f7, f8 = 0.1, float('inf')
    l6 = [1e22, float('nan'), f7, f8, -float('nan'), float('-inf')]
    for f5 in l6:
        if f5 != f5:
            print('a', f5, 1 if f5 == -1.5 else 2)
        elif f5 != f5:
            print('b0', f5, math.isinf(f5))
        else:
            print('c', f5)
        while f5 * 0.0 < f5 - f5:
            print('d', f5)
            break
    print([f5 for f5 in l6 if not f5 != f7])
    f11, f12 = 3.5, 0.0001
    l10 = [1.0, float('nan'), f11, f12, -float('nan'), 0.0]
    for f9 in l10:
        if f11 < f9 < f12 and f9 <= f12:
            print('a', f9, 1 if f9 == f9 else 2)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if f9 >= 1e308 or -1.5 <= f9])


def u19() -> None:
    f3, f4 = -0.0, 123456789.125
    l2 = [9.223372036854775e18, float('nan'), f3, f4, -float('nan'), 0.5]
    for f1 in l2:
        if f1 >= 0.0 and f3 > f1:
            print('a', f1, 1 if f1 * 0.0 != f1 - f1 else 2)
        elif f1 != f1:
            print('b0', f1, f3 < f1 <= f4)
        elif f1 > 1e308:
            print('b1', f1, f3 <= f1 <= f4 and f1 == f1)
        else:
            print('c', f1)
        while f3 < f1 < f4:
            print('d', f1)
            break
    print([f1 for f1 in l2 if not f1 == float('inf')])
    f7, f8 = 0.5, 0.5
    l6 = [2.675, float('nan'), f7, f8, -float('nan'), 123456789.125]
    for f5 in l6:
        if -1.5 != f5:
            print('a', f5, 1 if f5 != f5 or f5 == f5 else 2)
        elif f5 == f5 or not f5 != 1e308:
            print('b0', f5, f7 > f5 or math.isnan(f5))
        else:
            print('c', f5)
        while 0.0 <= f5 or not f5 != f7:
            print('d', f5)
            break
    print([f5 for f5 in l6 if f5 == 0.0])
    f11, f12 = 0.0001, 0.5
    l10 = [1e22, float('nan'), f11, f12, -float('nan'), 9007199254740993.0]
    for f9 in l10:
        if not f9 <= f11:
            print('a', f9, 1 if f9 != f9 and f11 < f9 < f12 else 2)
        elif f11 < f9 <= f12:
            print('b0', f9, not f9 != 0.0 or f11 < f9 <= f12)
        else:
            print('c', f9)
    print([f9 for f9 in l10 if 0.0 != f9 or not f9 > 0.0])


u0()
u1()
u2()
u3()
u4()
u5()
u6()
u7()
u8()
u9()
u10()
u11()
u12()
u13()
u14()
u15()
u16()
u17()
u18()
u19()
