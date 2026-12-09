# error: 2:1: a module-level __getattr__ (PEP 562) is not supported by Snakehead yet (SPEC.md 8.1): name the attributes it would answer, or read them where they are defined
def __getattr__(name: str) -> int:
    return 7
