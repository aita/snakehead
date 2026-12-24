# error: 7:16: list[str] where Any is expected: only a list[Any] can be stored as Any (isinstance(x, list) narrows to list[Any]): build the list as a list[Any]
import logging

# A typed list as a message argument is refused: it is not printed otherwise than CPython does.
log = logging.getLogger("x")
items: list[str] = ["a"]
log.info("%s", items)
