# SPDX-License-Identifier: MIT
# `a or b` and `a and b` read a field, a global or a captured variable once: what __bool__ assigns
# meanwhile is not seen.
class T:
    def __init__(self, name: str, truth: bool) -> None:
        self.name = name
        self.truth = truth

    def __bool__(self) -> bool:
        global current
        old = self.truth
        holder.t = T("field again", not old)
        current = T("global again", not old)
        return old


class Holder:
    def __init__(self, t: T) -> None:
        self.t = t


holder = Holder(T("field", True))
current = T("global", True)


def main() -> None:
    global current
    other = T("other", True)
    print((holder.t or other).name)
    holder.t = T("field", False)
    print((holder.t and other).name)
    current = T("global", True)
    print((current or other).name)
    current = T("global", False)
    print((current and other).name)
    local = T("local", True)

    def change() -> bool:
        nonlocal local
        local = T("local again", True)
        return True

    print((local and other).name, change(), (local or other).name)


main()
top = T("top", True)
print((current or top).name, (top or current).name)
