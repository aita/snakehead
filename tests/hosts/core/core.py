"""The core test: a program whose driver links the engine's C++ core (engine_core, built with
ENGINE_CORE_GC) through snakehead.build's include_dirs=, defines= and libraries=. The script part is
only here because every build needs a program; the check is core_run.cpp's."""


def answer() -> int:
    return 42
