# SPDX-License-Identifier: MIT
"""Assignment expressions inside one another: each level is looked at once (a check that looked twice
at each took seconds)."""


def f(c: bool) -> int:
    return (
        (
            x23 := (
                x22 := (
                    x21 := (
                        x20 := (
                            x19 := (
                                x18 := (
                                    x17 := (
                                        x16 := (
                                            x15 := (
                                                x14 := (
                                                    x13 := (
                                                        x12 := (
                                                            x11 := (
                                                                x10 := (
                                                                    x9 := (
                                                                        x8 := (
                                                                            x7 := (
                                                                                x6 := (
                                                                                    x5
                                                                                    := (
                                                                                        x4
                                                                                        := (
                                                                                            x3
                                                                                            := (
                                                                                                x2
                                                                                                := (
                                                                                                    x1
                                                                                                    := (
                                                                                                        x0
                                                                                                        := 1
                                                                                                    )
                                                                                                    if c
                                                                                                    else 2
                                                                                                )
                                                                                                if c
                                                                                                else 2
                                                                                            )
                                                                                            if c
                                                                                            else 2
                                                                                        )
                                                                                        if c
                                                                                        else 2
                                                                                    )
                                                                                    if c
                                                                                    else 2
                                                                                )
                                                                                if c
                                                                                else 2
                                                                            )
                                                                            if c
                                                                            else 2
                                                                        )
                                                                        if c
                                                                        else 2
                                                                    )
                                                                    if c
                                                                    else 2
                                                                )
                                                                if c
                                                                else 2
                                                            )
                                                            if c
                                                            else 2
                                                        )
                                                        if c
                                                        else 2
                                                    )
                                                    if c
                                                    else 2
                                                )
                                                if c
                                                else 2
                                            )
                                            if c
                                            else 2
                                        )
                                        if c
                                        else 2
                                    )
                                    if c
                                    else 2
                                )
                                if c
                                else 2
                            )
                            if c
                            else 2
                        )
                        if c
                        else 2
                    )
                    if c
                    else 2
                )
                if c
                else 2
            )
            if c
            else 2
        )
        if c
        else 2
    )


print(f(True), f(False))
