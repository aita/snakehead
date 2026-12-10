# error: 9:9: Assignment to variable "w" outside except: block
def first(words: list[str]) -> str:
    w = "none"
    for x in words:
        try:
            return str(int(x))
        except ValueError as w:
            print("skip", x, str(w))
        w = "after " + x
    return w


print(first(["a"]))
