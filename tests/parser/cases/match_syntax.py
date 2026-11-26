# Every form of the match statement's grammar (PEP 634), for the differential parser test.
# Not a program snakehead compiles: `match` and `case` as ordinary names are here too.

match = 1
case = 2
match: int = 3
match.x = lambda: 0
print(match, case)
match[0] = 1
match(x)

match command.split():
    case [action]:
        pass
    case [action, obj]:
        pass
    case ["go", direction] | ["move", direction]:
        pass
    case ["drop", *objects]:
        pass
    case [*_]:
        pass

match x:
    case 0 | 1 | -2:
        pass
    case 1.5 | -2.5 | 1 + 2j | -1 - 2j:
        pass
    case "a" "b":
        pass
    case None | True | False:
        pass
    case Color.RED | mod.Color.GREEN:
        pass
    case Point(x=0, y=0):
        pass
    case Point(1, 2, z=3,):
        pass
    case Point():
        pass
    case mod.Point(a, b):
        pass
    case (1, 2) | (3, *rest) | ():
        pass
    case (x):
        pass
    case [1, 2,]:
        pass
    case {}:
        pass
    case {"k": v, 1: w, Color.RED: z}:
        pass
    case {"k": v, **rest}:
        pass
    case {**rest}:
        pass
    case {"a": 1,}:
        pass
    case [a, b] as pair if a > b:
        pass
    case str() | bytes() as s:
        pass
    case _ if x:
        pass
    case _:
        pass

match a, b:
    case 1, 2:
        pass
    case *xs, last:
        pass
    case x,:
        pass

match (a, *b):
    case [x, y, *z] if (z := y):
        pass

match -x:
    case _: pass

match (value := f()):
    case int(n): print(n)
    case str(): print("s")
