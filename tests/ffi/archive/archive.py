"""snakehead.ffi (tier 1 step 1): a looked-up function that no library of
set_source has and a static archive of the project defines is linked from the archive, as cffi
links it (tests/ffi_test.py): on ELF the link pulls it (-u), which a weak reference alone would
not."""
from _q import lib


def main() -> None:
    print(lib.tiny_load())
    print(lib.q_twice(21))


if __name__ == "__main__":
    main()
