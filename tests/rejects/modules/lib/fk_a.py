"""K is a bare Final, read by lib.fk_b's top while this module is still initialising."""
from typing import Final

K: Final = len("0123456789")

import lib.fk_b  # noqa: E402
