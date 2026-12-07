# error: 5:28: suppress's __enter__ gives None: binding it to s is not supported
from contextlib import suppress


with suppress(KeyError) as s:
    print("body")
