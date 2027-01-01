# snakehead: mode=python
"""string.Template with keywords and values of any types."""
import string, collections
from string import Template
def e(f):
    try: return f()
    except (KeyError, ValueError, TypeError) as x: return type(x).__name__, str(x)
def s(t, m, **k): return e(lambda: Template(t).substitute(m, **k)), e(lambda: Template(t).safe_substitute(m, **k)), Template(t).is_valid(), Template(t).get_identifiers()
print(Template("$a ${b} $$ $a.").substitute(a=1, b="x"), string.Template("$x").substitute({"x": [1]}, y=2))
for t in ["$a-$b", "$$a ${a}b", "x $ y", "a\nb $1", "${a", "$", "é$aé", "", "$_x1", "$A ${ a}"]: print(repr(t), s(t, {"a": 1, "b": None}), s(t, {}, a="k"))
print(Template("$q").substitute(collections.defaultdict(int)), Template("$q").safe_substitute())
