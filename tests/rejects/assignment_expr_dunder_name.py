# error: 2:1: binding __name__ at a module's top (an assignment, import, def or class) is not supported (a compile-time difference from CPython: snakehead takes each module's __name__ as a constant, for m.__name__ and the main guard); use another name
if (__name__ := "a") != "b":
    print(1)
