# error: 3:5: a __format__ of an exception class is not supported yet: an f-string and format() show an exception by its __str__
class Shown(Exception):
    def __format__(self, spec: str) -> str:
        return "shown" + spec


print(f"{Shown('a')}")
