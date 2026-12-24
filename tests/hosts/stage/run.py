"""The program under CPython: the script's main, then the host's frames (stage.hpp's run_program)."""
import bounce
from stage import run_frames  # type: ignore[attr-defined]


if __name__ == "__main__":
    bounce.main()
    run_frames(300)
