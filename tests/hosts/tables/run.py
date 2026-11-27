"""The program's driver under CPython (tables_run.cpp is the compiled one): the script's parts in
order, then the faults each part must end with; CPython's own collector runs as it likes."""
from collections.abc import Callable

from ledger import check_kept, churn, dicts, empty_audit, growing, keep, missing, nan_key, overfull, sets, shelves


def attempt(name: str, part: Callable[[], object]) -> None:
    try:
        part()
        print(f"{name}: returned")
    except (KeyError, RuntimeError, ValueError) as e:
        print(f"{name}: {type(e).__name__}")


def main() -> None:
    dicts()
    sets()
    keep()
    churn()
    check_kept()
    shelves()
    attempt("growing", growing)
    attempt("overfull", overfull)
    attempt("empty_audit", empty_audit)
    attempt("missing", missing)
    attempt("nan_key", nan_key)


if __name__ == "__main__":
    main()
