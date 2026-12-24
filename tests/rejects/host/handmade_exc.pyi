"""A host API written by hand (no handmade_exc.cppm exists): exception classes of the host's own,
one deriving from a built-in exception other than Exception, one from the other."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_exc"


@cpp("handmade_exc::Missing")
class Missing(LookupError):
    ...


@cpp("handmade_exc::Gone")
class Gone(Missing):
    ...
