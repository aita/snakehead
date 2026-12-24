# expect: logging: %(lineno) is not supported
# CPython fills in the caller's line; nothing here knows it, so the format is refused when it is set.
import logging

logging.basicConfig(format="%(lineno)d %(message)s")
