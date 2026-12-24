# SPDX-License-Identifier: MIT
# (spm comes first: its classes are laid out as those of a program with dynamic code all the same)
import spm
import spd


def main() -> None:
    p = spm.pt(3)
    q = p
    print(p, q == p, p.x + p[1], {p: 1}, [spm.Pt(2), p].index(p), p < spm.Pt(3, 1))
    x, y = p
    print(x, y, spm.split("ftp://H").host)
    spd.use()


main()
