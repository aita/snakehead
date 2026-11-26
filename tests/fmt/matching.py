"""Match statements: every kind of pattern, guards, and spacing."""


def describe(value: object) -> str:
    match value:
        case None:
            return "none"
        case True|False:
            return "bool"
        case 0|1|2 as small:
            return f"small {small}"
        case -1:
            return "minus one"
        case 1.5:
            return "one and a half"
        case "a"|'b':
            return "letter"
        case [ ]:
            return "empty list"
        case [x]:
            return "one"
        case [x,y,*rest]:
            return "many"
        case (a,b):
            return "pair"
        case {"key":v,**others}:
            return "mapping"
        case {}:
            return "empty mapping"
        case Point(x=0,y=0):
            return "origin"
        case Point(x,y=0):
            return "on the axis"
        case Color.RED:
            return "red"
        case str() as text if len(text)>10:
            return "long text"
        case (1|2) as z:
            return "parenthesized"
        case _:
            return "other"


def subject_tuple(a: int, b: int) -> str:
    match a,b:
        case 0,0:
            return "both"
        case _:
            return "not both"
