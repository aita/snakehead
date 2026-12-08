# error: 2:1: a module-level __getattr__ (PEP 562) is not supported yet: name the attributes it would answer, or read them where they are defined
def __getattr__(name: str) -> int:
    return 7
