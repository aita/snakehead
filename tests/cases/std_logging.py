# logging: levels, the hierarchy, handlers and formats, written to a stream of the program's, against CPython.
import logging


class Out:
    def write(self, s: str) -> int:
        print("out:", s, end="")
        return len(s)

    def flush(self) -> None:
        pass


class Point:
    def __init__(self, x: int) -> None:
        self.x = x

    def __str__(self) -> str:
        return f"Point({self.x})"


log = logging.getLogger("app.db.pool")
log.warning("before any handler %s", 1)
logging.basicConfig(stream=Out(), format="%(levelname)s|%(name)s|%(levelno)d|%(message)s 100%%", level="INFO")
logging.basicConfig(format="ignored")


def use(n: int, name: str) -> None:
    log.debug("not shown %s", n)
    log.info("n=%s name=%r pi=%.3f", n, name, 3.14159)
    log.warning("point %s and %d%%", Point(n), 50)
    log.error("%(a)s-%(b)s", {"a": n, "b": name})
    log.critical("no args 100%")
    log.log(25, "custom level %s", None)
    logging.info("from the module %s", True)


use(3, "x")
db = logging.getLogger("app.db")
app = logging.getLogger("app")
print(log.getEffectiveLevel(), log.isEnabledFor(logging.DEBUG), log.hasHandlers())
db.setLevel(logging.ERROR)
log.warning("hidden by the parent's level")
log.error("shown")
own = logging.StreamHandler(Out())
own.setFormatter(logging.Formatter("own %(message)s"))
own.setLevel("CRITICAL")
app.addHandler(own)
log.error("root alone")
log.critical("both")
app.propagate = False
log.critical("own alone")
app.removeHandler(own)
logging.addLevelName(35, "NOTICE")
db.setLevel(0)
app.propagate = True
log.log(35, "a level of its own")
for level in [35, 7]:
    named = logging.getLevelName(level)
    if isinstance(named, str):
        print(named)
try:
    raise KeyError("k")
except KeyError:
    log.error("caught", exc_info=False)
logging.disable(logging.ERROR)
log.error("disabled")
log.critical("still")


def through(one: logging.Logger) -> None:
    one.critical("through a parameter %d", 7)


through(log)


class OnlyShort:
    def filter(self, record: logging.LogRecord) -> bool:
        text = record.msg
        return isinstance(text, str) and len(text) < 20


logging.disable(logging.NOTSET)
child = logging.getLogger("app.db.pool.x")
own.setLevel(logging.NOTSET)
app.addHandler(own)
app.addFilter(logging.Filter("nothing"))  # a logger's filters are its own, not its children's
child.error("child past a parent's filter")
app.error("refused by app's own filter")
short = OnlyShort()
child.addFilter(short)
child.error("kept")
child.error("refused because it is long, much too long")
child.removeFilter(short)
own.addFilter(logging.Filter("app.db"))
child.error("through the handler's filter")
logging.getLogger("app.web").error("not through it")
tagged = logging.StreamHandler(Out())
tagged.setFormatter(logging.Formatter("%(user)s %(message)s"))
child.addHandler(tagged)
child.error("with extra %d", 1, extra={"user": "ann"})
adapter = logging.LoggerAdapter(child, {"user": "bob"})
adapter.warning("adapted %s", "yes")
adapter.debug("not enabled")
print(adapter.isEnabledFor(logging.ERROR), adapter.getEffectiveLevel(), adapter.hasHandlers())
try:
    child.error("clash", extra={"name": "x"})
except KeyError as e:
    print(e)
early = logging.getLogger("late.a.b")
middle = logging.getLogger("late.a")
middle.setLevel(logging.CRITICAL)
print(early.getEffectiveLevel(), logging.getLogger("late.a.b").isEnabledFor(logging.ERROR))
