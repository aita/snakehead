# error: 8:7: D is a type alias: it can only be used in annotations (call C itself)
class C:
    pass


type D = C

print(D())
