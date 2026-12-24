"""A module that some systems do not have yet: an import that no except clause takes is warned of there.
warnings_test: cc wasm"""

import subprocess
from subprocess import PIPE

try:
    import subprocess as other

    HAVE = True
except ImportError:
    HAVE = False

try:
    from subprocess import run
except ValueError:
    pass


def lazy() -> int:
    from subprocess import call

    return call(["true"])


def careful() -> int:
    try:
        import subprocess as sp
    except (OSError, ImportError):
        return 0
    return sp.PIPE


print(HAVE, PIPE, subprocess.PIPE, other.PIPE, lazy(), careful(), run(["true"]).returncode)
