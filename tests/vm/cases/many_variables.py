# A function of more variables than the VM has registers: those of arms apart share them, and one that a loop carries, a
# closure shares or a handler reads keeps its own.
from collections.abc import Callable


def arms(k: int, seen: list[int]) -> str:
    carried = 0
    shared = k
    after = ""

    def more(n: int) -> int:
        nonlocal shared
        shared += n
        return shared

    match k:
        case 0:
            a0 = k + 0
            b0 = f"{a0}!"
            c0 = [a0, k]
            for d0 in c0:
                e0 = d0 * 2
                seen.append(e0)
            seen.append(len(b0))
        case 1:
            a1 = k + 1
            b1 = f"{a1}!"
            c1 = [a1, k]
            for d1 in c1:
                e1 = d1 * 2
                seen.append(e1)
            seen.append(len(b1))
        case 2:
            a2 = k + 2
            b2 = f"{a2}!"
            c2 = [a2, k]
            for d2 in c2:
                e2 = d2 * 2
                seen.append(e2)
            seen.append(len(b2))
        case 3:
            a3 = k + 3
            b3 = f"{a3}!"
            c3 = [a3, k]
            for d3 in c3:
                e3 = d3 * 2
                seen.append(e3)
            seen.append(len(b3))
        case 4:
            a4 = k + 4
            b4 = f"{a4}!"
            c4 = [a4, k]
            for d4 in c4:
                e4 = d4 * 2
                seen.append(e4)
            seen.append(len(b4))
        case 5:
            a5 = k + 5
            b5 = f"{a5}!"
            c5 = [a5, k]
            for d5 in c5:
                e5 = d5 * 2
                seen.append(e5)
            seen.append(len(b5))
        case 6:
            a6 = k + 6
            b6 = f"{a6}!"
            c6 = [a6, k]
            for d6 in c6:
                e6 = d6 * 2
                seen.append(e6)
            seen.append(len(b6))
        case 7:
            a7 = k + 7
            b7 = f"{a7}!"
            c7 = [a7, k]
            for d7 in c7:
                e7 = d7 * 2
                seen.append(e7)
            seen.append(len(b7))
        case 8:
            a8 = k + 8
            b8 = f"{a8}!"
            c8 = [a8, k]
            for d8 in c8:
                e8 = d8 * 2
                seen.append(e8)
            seen.append(len(b8))
        case 9:
            a9 = k + 9
            b9 = f"{a9}!"
            c9 = [a9, k]
            for d9 in c9:
                e9 = d9 * 2
                seen.append(e9)
            seen.append(len(b9))
        case 10:
            a10 = k + 10
            b10 = f"{a10}!"
            c10 = [a10, k]
            for d10 in c10:
                e10 = d10 * 2
                seen.append(e10)
            seen.append(len(b10))
        case 11:
            a11 = k + 11
            b11 = f"{a11}!"
            c11 = [a11, k]
            for d11 in c11:
                e11 = d11 * 2
                seen.append(e11)
            seen.append(len(b11))
        case 12:
            a12 = k + 12
            b12 = f"{a12}!"
            c12 = [a12, k]
            for d12 in c12:
                e12 = d12 * 2
                seen.append(e12)
            seen.append(len(b12))
        case 13:
            a13 = k + 13
            b13 = f"{a13}!"
            c13 = [a13, k]
            for d13 in c13:
                e13 = d13 * 2
                seen.append(e13)
            seen.append(len(b13))
        case 14:
            a14 = k + 14
            b14 = f"{a14}!"
            c14 = [a14, k]
            for d14 in c14:
                e14 = d14 * 2
                seen.append(e14)
            seen.append(len(b14))
        case 15:
            a15 = k + 15
            b15 = f"{a15}!"
            c15 = [a15, k]
            for d15 in c15:
                e15 = d15 * 2
                seen.append(e15)
            seen.append(len(b15))
        case 16:
            a16 = k + 16
            b16 = f"{a16}!"
            c16 = [a16, k]
            for d16 in c16:
                e16 = d16 * 2
                seen.append(e16)
            seen.append(len(b16))
        case 17:
            a17 = k + 17
            b17 = f"{a17}!"
            c17 = [a17, k]
            for d17 in c17:
                e17 = d17 * 2
                seen.append(e17)
            seen.append(len(b17))
        case 18:
            a18 = k + 18
            b18 = f"{a18}!"
            c18 = [a18, k]
            for d18 in c18:
                e18 = d18 * 2
                seen.append(e18)
            seen.append(len(b18))
        case 19:
            a19 = k + 19
            b19 = f"{a19}!"
            c19 = [a19, k]
            for d19 in c19:
                e19 = d19 * 2
                seen.append(e19)
            seen.append(len(b19))
        case 20:
            a20 = k + 20
            b20 = f"{a20}!"
            c20 = [a20, k]
            for d20 in c20:
                e20 = d20 * 2
                seen.append(e20)
            seen.append(len(b20))
        case 21:
            a21 = k + 21
            b21 = f"{a21}!"
            c21 = [a21, k]
            for d21 in c21:
                e21 = d21 * 2
                seen.append(e21)
            seen.append(len(b21))
        case 22:
            a22 = k + 22
            b22 = f"{a22}!"
            c22 = [a22, k]
            for d22 in c22:
                e22 = d22 * 2
                seen.append(e22)
            seen.append(len(b22))
        case 23:
            a23 = k + 23
            b23 = f"{a23}!"
            c23 = [a23, k]
            for d23 in c23:
                e23 = d23 * 2
                seen.append(e23)
            seen.append(len(b23))
        case 24:
            a24 = k + 24
            b24 = f"{a24}!"
            c24 = [a24, k]
            for d24 in c24:
                e24 = d24 * 2
                seen.append(e24)
            seen.append(len(b24))
        case 25:
            a25 = k + 25
            b25 = f"{a25}!"
            c25 = [a25, k]
            for d25 in c25:
                e25 = d25 * 2
                seen.append(e25)
            seen.append(len(b25))
        case 26:
            a26 = k + 26
            b26 = f"{a26}!"
            c26 = [a26, k]
            for d26 in c26:
                e26 = d26 * 2
                seen.append(e26)
            seen.append(len(b26))
        case 27:
            a27 = k + 27
            b27 = f"{a27}!"
            c27 = [a27, k]
            for d27 in c27:
                e27 = d27 * 2
                seen.append(e27)
            seen.append(len(b27))
        case 28:
            a28 = k + 28
            b28 = f"{a28}!"
            c28 = [a28, k]
            for d28 in c28:
                e28 = d28 * 2
                seen.append(e28)
            seen.append(len(b28))
        case 29:
            a29 = k + 29
            b29 = f"{a29}!"
            c29 = [a29, k]
            for d29 in c29:
                e29 = d29 * 2
                seen.append(e29)
            seen.append(len(b29))
        case 30:
            a30 = k + 30
            b30 = f"{a30}!"
            c30 = [a30, k]
            for d30 in c30:
                e30 = d30 * 2
                seen.append(e30)
            seen.append(len(b30))
        case 31:
            a31 = k + 31
            b31 = f"{a31}!"
            c31 = [a31, k]
            for d31 in c31:
                e31 = d31 * 2
                seen.append(e31)
            seen.append(len(b31))
        case 32:
            a32 = k + 32
            b32 = f"{a32}!"
            c32 = [a32, k]
            for d32 in c32:
                e32 = d32 * 2
                seen.append(e32)
            seen.append(len(b32))
        case 33:
            a33 = k + 33
            b33 = f"{a33}!"
            c33 = [a33, k]
            for d33 in c33:
                e33 = d33 * 2
                seen.append(e33)
            seen.append(len(b33))
        case 34:
            a34 = k + 34
            b34 = f"{a34}!"
            c34 = [a34, k]
            for d34 in c34:
                e34 = d34 * 2
                seen.append(e34)
            seen.append(len(b34))
        case 35:
            a35 = k + 35
            b35 = f"{a35}!"
            c35 = [a35, k]
            for d35 in c35:
                e35 = d35 * 2
                seen.append(e35)
            seen.append(len(b35))
        case 36:
            a36 = k + 36
            b36 = f"{a36}!"
            c36 = [a36, k]
            for d36 in c36:
                e36 = d36 * 2
                seen.append(e36)
            seen.append(len(b36))
        case 37:
            a37 = k + 37
            b37 = f"{a37}!"
            c37 = [a37, k]
            for d37 in c37:
                e37 = d37 * 2
                seen.append(e37)
            seen.append(len(b37))
        case 38:
            a38 = k + 38
            b38 = f"{a38}!"
            c38 = [a38, k]
            for d38 in c38:
                e38 = d38 * 2
                seen.append(e38)
            seen.append(len(b38))
        case 39:
            a39 = k + 39
            b39 = f"{a39}!"
            c39 = [a39, k]
            for d39 in c39:
                e39 = d39 * 2
                seen.append(e39)
            seen.append(len(b39))
        case 40:
            a40 = k + 40
            b40 = f"{a40}!"
            c40 = [a40, k]
            for d40 in c40:
                e40 = d40 * 2
                seen.append(e40)
            seen.append(len(b40))
        case 41:
            a41 = k + 41
            b41 = f"{a41}!"
            c41 = [a41, k]
            for d41 in c41:
                e41 = d41 * 2
                seen.append(e41)
            seen.append(len(b41))
        case 42:
            a42 = k + 42
            b42 = f"{a42}!"
            c42 = [a42, k]
            for d42 in c42:
                e42 = d42 * 2
                seen.append(e42)
            seen.append(len(b42))
        case 43:
            a43 = k + 43
            b43 = f"{a43}!"
            c43 = [a43, k]
            for d43 in c43:
                e43 = d43 * 2
                seen.append(e43)
            seen.append(len(b43))
        case 44:
            a44 = k + 44
            b44 = f"{a44}!"
            c44 = [a44, k]
            for d44 in c44:
                e44 = d44 * 2
                seen.append(e44)
            seen.append(len(b44))
        case 45:
            a45 = k + 45
            b45 = f"{a45}!"
            c45 = [a45, k]
            for d45 in c45:
                e45 = d45 * 2
                seen.append(e45)
            seen.append(len(b45))
        case 46:
            a46 = k + 46
            b46 = f"{a46}!"
            c46 = [a46, k]
            for d46 in c46:
                e46 = d46 * 2
                seen.append(e46)
            seen.append(len(b46))
        case 47:
            a47 = k + 47
            b47 = f"{a47}!"
            c47 = [a47, k]
            for d47 in c47:
                e47 = d47 * 2
                seen.append(e47)
            seen.append(len(b47))
        case 48:
            a48 = k + 48
            b48 = f"{a48}!"
            c48 = [a48, k]
            for d48 in c48:
                e48 = d48 * 2
                seen.append(e48)
            seen.append(len(b48))
        case 49:
            a49 = k + 49
            b49 = f"{a49}!"
            c49 = [a49, k]
            for d49 in c49:
                e49 = d49 * 2
                seen.append(e49)
            seen.append(len(b49))
        case 50:
            a50 = k + 50
            b50 = f"{a50}!"
            c50 = [a50, k]
            for d50 in c50:
                e50 = d50 * 2
                seen.append(e50)
            seen.append(len(b50))
        case 51:
            a51 = k + 51
            b51 = f"{a51}!"
            c51 = [a51, k]
            for d51 in c51:
                e51 = d51 * 2
                seen.append(e51)
            seen.append(len(b51))
        case 52:
            a52 = k + 52
            b52 = f"{a52}!"
            c52 = [a52, k]
            for d52 in c52:
                e52 = d52 * 2
                seen.append(e52)
            seen.append(len(b52))
        case 53:
            a53 = k + 53
            b53 = f"{a53}!"
            c53 = [a53, k]
            for d53 in c53:
                e53 = d53 * 2
                seen.append(e53)
            seen.append(len(b53))
        case 54:
            a54 = k + 54
            b54 = f"{a54}!"
            c54 = [a54, k]
            for d54 in c54:
                e54 = d54 * 2
                seen.append(e54)
            seen.append(len(b54))
        case 55:
            a55 = k + 55
            b55 = f"{a55}!"
            c55 = [a55, k]
            for d55 in c55:
                e55 = d55 * 2
                seen.append(e55)
            seen.append(len(b55))
        case 56:
            a56 = k + 56
            b56 = f"{a56}!"
            c56 = [a56, k]
            for d56 in c56:
                e56 = d56 * 2
                seen.append(e56)
            seen.append(len(b56))
        case 57:
            a57 = k + 57
            b57 = f"{a57}!"
            c57 = [a57, k]
            for d57 in c57:
                e57 = d57 * 2
                seen.append(e57)
            seen.append(len(b57))
        case 58:
            a58 = k + 58
            b58 = f"{a58}!"
            c58 = [a58, k]
            for d58 in c58:
                e58 = d58 * 2
                seen.append(e58)
            seen.append(len(b58))
        case 59:
            a59 = k + 59
            b59 = f"{a59}!"
            c59 = [a59, k]
            for d59 in c59:
                e59 = d59 * 2
                seen.append(e59)
            seen.append(len(b59))
        case _:
            kept = k
            for i in range(3):
                if i == 0:
                    kept += k
                else:
                    seen.append(kept)
                    kept = i
                try:
                    inside = 10 // (i - 1)
                    after = str(inside)
                except ZeroDivisionError as e:
                    after = str(e)
                carried += len(after)
    read: Callable[[int], int] = lambda n: more(n) + carried
    return f"{after} {carried} {read(1)} {shared}"


def main() -> None:
    for k in range(0, 66, 5):
        seen: list[int] = []
        print(k, arms(k, seen), seen)


main()
