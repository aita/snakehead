# SPDX-License-Identifier: MIT
# snakehead: mode=python
# string.Formatter, and a class below it
import string
f = string.Formatter()
class A:
    x = [1, {"k": "v"}]
def t(*a, **k):
    try: print(f.format(*a, **k))
    except Exception as e: print(type(e).__name__, e)
t("foo"); t("foo{0}", 6); t("foo{1}{0}-{1}", "bar", 6); t("{{x}}{}", 1); t("{}{}", 1, 2); t("{0.x[1][k]} {a!r:>5} {a:{w}}", A(), a="s", w=4)
t("{0}{}", 1, 2); t("{}{0}", 1, 2); t("{"); t("}"); t("{!x}", 1); t("{0!z}", 1); t("{0"); t("{a.}", a=1); t("{a[}", a=1); t("{a[1]x}", a=[1, 2]); t("{b}"); t("{3}", 1); t("{:.2f}|{:>{}}", 3.14159, "x", 4)
print(list(f.parse("ab{c!r:d}e{f}{{g}}")), list(f.parse("")))
class N(string.Formatter):
    def get_value(self, key, args, kwargs):
        if isinstance(key, str): return kwargs.get(key, "<" + key + ">")
        return super().get_value(key, args, kwargs)
    def check_unused_args(self, used, args, kwargs): print("used", sorted(used, key=str), len(args))
    def convert_field(self, v, c): return v.upper() if c == "u" else super().convert_field(v, c)
print(N().format("{0} {zz} {a!u}", 1, 2, a="q"), N().vformat("{x}", (), {"x": 1}))
