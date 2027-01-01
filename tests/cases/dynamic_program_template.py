# snakehead: mode=python
# A template language: re.split, match over tuples, str methods as values.
import re, sys, collections, itertools, textwrap, string, json
class Template:
    TAG = re.compile(r"(\{\{.*?\}\}|\{%.*?%\})", re.S)
    def __init__(self, src): self.tokens = self.TAG.split(src); self.pos = 0; self.root = self.parse()
    def parse(self, *ends):
        out = []
        while self.pos < len(self.tokens):
            t = self.tokens[self.pos]; self.pos += 1
            if t.startswith("{{"): out.append(("expr", t[2:-2].strip()))
            elif t.startswith("{%"):
                w = t[2:-2].split()
                if w[0] in ends: return out, w[0]
                if w[0] == "for":
                    body, _ = self.parse("endfor"); out.append(("for", w[1], w[3], body))
                elif w[0] == "if":
                    body, e = self.parse("else", "endif"); other = []
                    if e == "else": other, _ = self.parse("endif")
                    out.append(("if", w[1], body, other))
            elif t: out.append(("text", t))
        return out
    def value(self, e, ctx):
        e, *filters = [p.strip() for p in e.split("|")]
        v = ctx
        for part in e.split("."):
            v = v[part] if isinstance(v, dict) else getattr(v, part)
        for f in filters: v = {"upper": str.upper, "len": len, "title": str.title}[f](v)
        return v
    def render(self, ctx, nodes=None):
        res = []
        for n in self.root if nodes is None else nodes:
            match n:
                case ("text", s): res.append(s)
                case ("expr", e): res.append(str(self.value(e, ctx)))
                case ("for", v, seq, body):
                    for i, x in enumerate(self.value(seq, ctx)): res.append(self.render({**ctx, v: x, "loop": {"index": i + 1}}, body))
                case ("if", c, a, b): res.append(self.render(ctx, a if self.value(c, ctx) else b))
        return "".join(res)
t = Template("Hi {{ name|title }}! {% for u in users %}{{ loop.index }}:{{ u.n|upper }}{% if u.ok %}+{% else %}-{% endif %} {% endfor %}({{ users|len }})")
print(t.render({"name": "bob", "users": [{"n": "x", "ok": 1}, {"n": "y", "ok": 0}]}))
