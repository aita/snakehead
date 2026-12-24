# SPDX-License-Identifier: MIT
"""Which names of the runtime's C++ a change reaches (tests/affected.py).

A reader of C++ that is no parser: it cuts the runtime's headers and sources into declarations (a
function, a member function, a class without its member functions, a variable, a macro), each with
the names it defines and the names it mentions. A declaration whose text changed changes the names
it defines; so does one that mentions a changed name, and so on. A program whose generated C++ (or
whose host's C++) mentions none of the changed names does not reach the change.

Names are compared without the types of what they are called on: `x.add` is every class's `add`. What
the language calls without a name (constructors, operators, conversions, virtual functions, begin()
and end()) stands for its class. So most changes of a central header reach most programs, and the
distance of a name from the change says which are the closest. What the reader may miss: a change of
the overload a call chooses, an inherited function called without `this`, a static object's
initialiser with an effect elsewhere. It orders the programs of a runtime change; it is no proof that
the others are not concerned (tests/affected.py says how many it leaves).

A free function, a type, a variable and a macro are written NAME; a member function .NAME, and
CLASS.NAME where a member of the class (or of one that derives from it) names it alone.
"""
from __future__ import annotations

import re
from collections import defaultdict
from collections.abc import Iterable
from dataclasses import dataclass

TOKEN = re.compile(r"""
    (?P<comment>//[^\n]*|/\*.*?\*/)
  | (?P<pp>^[ \t]*\#(?:\\\r?\n|/\*.*?\*/|[^\n])*)
  | (?P<raw>(?:u8|u|U|L)?R"(?P<delim>[^()\s\\]*)\(.*?\)(?P=delim)")
  | (?P<text>(?:u8|u|U|L)?(?:"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'))
  | (?P<number>\.?[0-9](?:'?[\w.])*)
  | (?P<word>[A-Za-z_]\w*)
  | (?P<mark>::|->|\S)
""", re.S | re.M | re.X)
WORD = re.compile(r"[A-Za-z_]\w*")
CLASS_WORDS = {"class", "struct", "union", "enum"}
KEYWORDS = set("""alignas alignof auto bool break case catch char char8_t char16_t char32_t class concept const consteval
    constexpr constinit const_cast continue decltype default delete do double dynamic_cast else enum explicit export
    extern false final float for friend goto if inline int long mutable namespace new noexcept nullptr operator
    override private protected public register reinterpret_cast requires return short signed sizeof static
    static_assert static_cast struct switch template this thread_local throw true try typedef typeid typename union
    unsigned using virtual void volatile wchar_t while std size_t int8_t int16_t int32_t int64_t uint8_t uint16_t
    uint32_t uint64_t uintptr_t intptr_t ptrdiff_t snakehead""".split())
# words with parentheses that are not the declared function
NOT_CALLED = {"alignas", "decltype", "noexcept", "requires", "explicit", "sizeof", "__attribute__", "__declspec", "throw", "if"}
# member functions the language or the standard library calls without their name in the program
IMPLICIT = {"begin", "end", "get", "swap", "size", "data", "get_return_object", "initial_suspend", "final_suspend", "yield_value",
            "return_void", "return_value", "unhandled_exception", "await_ready", "await_suspend", "await_resume"}


@dataclass(frozen=True)
class Declaration:
    defines: frozenset[str]
    mentions: frozenset[str]
    within: str    # (the class it is a member of, or "")
    text: str      # (its tokens, without comments, and the #if conditions around it)


def mentioned(tokens: list[tuple[str, str]], classes: Iterable[str] = ()) -> set[str]:
    """The names the tokens mention, inside the member functions of [classes]; without the names of
    parameters and local variables (a word after a type, before what ends a declarator)."""
    out: set[str] = set()
    local: set[str] = set()
    plain: set[str] = set()
    for i, (kind, text) in enumerate(tokens):
        if kind != "word" or text in KEYWORDS:
            continue
        before = tokens[i - 1] if i else ("", "")
        after = tokens[i + 1][1] if i + 1 < len(tokens) else ""
        if before[1] in (".", "->"):
            out.add("." + text)
        elif before[1] == "::":
            out |= {text, "." + text}
        else:
            plain.add(text)
            typed = before[0] == "word" and before[1] not in ("return", "else", "case", "goto", "new", "throw", "co_return", "co_yield")
            if (typed or before[1] in ("&", "*", ">")) and after in (",", ")", "=", ";", ":", "{", "[") and i > 1 and tokens[i - 2][1] not in ("(", ",", "="):
                local.add(text)
    for name in plain - local:
        out |= {name, *(f"{c}.{name}" for c in classes)}
    return out


def words(text: str) -> set[str]:
    """The names a program's C++ mentions, outside comments and literals."""
    return mentioned([(m.lastgroup or "", m.group()) for m in TOKEN.finditer(text) if m.lastgroup != "comment"])


class Reader:
    def __init__(self, source: str) -> None:
        self.tokens = [(m.lastgroup or "", m.group()) for m in TOKEN.finditer(source) if m.lastgroup != "comment"]
        # (a raw string's delimiter is the last group that matched)
        self.tokens = [("text" if kind == "delim" else kind, text) for kind, text in self.tokens]
        self.at = 0
        self.conditions: list[str] = []
        self.found: list[Declaration] = []
        self.bases: dict[str, set[str]] = {}

    def add(self, names: Iterable[str], tokens: list[tuple[str, str]], cls: str = "", macro: bool = False) -> None:
        mentions = mentioned(tokens, [cls] if cls else [])
        for c in self.conditions:
            mentions |= set(WORD.findall(c)) - {"if", "ifdef", "ifndef", "elif", "else", "defined", "not"}
        text = " ".join([*self.conditions, "|", *(t for _, t in tokens)])
        # (template parameters, and the runtime's macros before a declaration, are no names of its own)
        names = {n for n in names if n not in KEYWORDS and not re.fullmatch(r"\.?[A-Z]s?|SNAKEHEAD_[A-Z_]+" if not macro else r"$", n)}
        self.found.append(Declaration(frozenset(names), frozenset(mentions), cls, text))

    def directive(self, text: str) -> None:
        line = re.sub(r"\\\r?\n|/\*.*?\*/", " ", text, flags=re.S).strip()
        line = "#" + line[1:].split("//")[0].strip()
        word = m.group() if (m := WORD.search(line)) else ""
        if word in ("if", "ifdef", "ifndef"):
            self.conditions.append(line)
        elif word in ("elif", "else") and self.conditions:
            self.conditions[-1] = f"{self.conditions[-1]} {line}"
        elif word == "endif" and self.conditions:
            self.conditions.pop()
        elif word in ("define", "undef"):
            found = WORD.findall(line)
            self.add(found[1:2], [("word", w) for w in found[2:]] + [("text", line)], macro=True)

    def block(self) -> list[tuple[str, str]]:
        """The tokens of a bracket and all it holds, from its opening."""
        out: list[tuple[str, str]] = []
        depth = 0
        while self.at < len(self.tokens):
            kind, text = self.tokens[self.at]
            self.at += 1
            out.append(("text" if kind == "pp" else kind, text))
            if kind == "pp":   # (inside a function: its words are mentions of the function's)
                out += [("word", w) for w in WORD.findall(text)[1:]]
            elif kind == "mark" and text in "([{":
                depth += 1
            elif kind == "mark" and text in ")]}":
                depth -= 1
                if depth == 0:
                    break
        return out

    def scope(self, cls: str | None) -> None:
        """The declarations up to the scope's closing brace, or the file's end."""
        while self.at < len(self.tokens):
            kind, text = self.tokens[self.at]
            if kind == "pp":
                self.at += 1
                self.directive(text)
            elif text == "}":
                self.at += 1
                return
            elif text == ";":
                self.at += 1
            elif cls is not None and text in ("public", "private", "protected") and self.tokens[self.at + 1][1] == ":":
                self.at += 2
            else:
                self.declaration(cls)

    def declaration(self, cls: str | None) -> None:
        head: list[tuple[str, str]] = []    # (its tokens; what a bracket holds is left out of `flat`)
        flat: list[str] = []
        while self.at < len(self.tokens):
            kind, text = self.tokens[self.at]
            if kind == "pp":   # (a declaration in pieces: all of them are its own)
                self.directive(text)
                self.at += 1
                continue
            if kind == "mark" and text in "([":
                inside = self.block()
                head += inside
                flat.append("()" if text == "(" else "[]")
                continue
            if text == "}":   # (the scope's own)
                break
            if text == "{":
                bare = without_template(flat)
                if "namespace" in bare[:3] or (bare[:1] == ["extern"] and len(bare) == 2 and bare[1].startswith('"')):
                    self.at += 1
                    self.scope(None)
                    return
                kinds = [w for w in bare if w in CLASS_WORDS]
                if kinds and "()" not in class_head(bare) and "=" not in bare:
                    self.type_body(head, bare, kinds[0], cls)
                    return
                inside = self.block()
                head += inside
                before = flat[-1] if flat else ""
                in_requires = before == "requires" or (before == "()" and len(flat) > 1 and flat[-2] == "requires")
                flat.append("{}")
                after = self.tokens[self.at][1] if self.at < len(self.tokens) else ""
                if in_requires or after in (",", "{", ";", ")", "&"):
                    continue
                break
            self.at += 1
            head.append((kind, text))
            if text == ";":
                break
            flat.append(text)
        if head:
            names = defined(flat, cls)
            scoped = [flat[i - 1] for i in range(1, len(flat)) if flat[i] == "::" and i + 2 < len(flat) and flat[i + 2] == "()"]
            self.add(names, head, cls or (scoped[0] if scoped else ""))

    def type_body(self, head: list[tuple[str, str]], bare: list[str], kind: str, cls: str | None) -> None:
        name = type_name(bare)
        if kind == "enum":
            body = self.block()
            values = [t for i, (k, t) in enumerate(body) if k == "word" and body[i - 1][1] in ("{", ",")]
            self.add([name, *values, *([cls] if cls else [])], head + body)
        else:
            self.add([name], head)
            if ":" in bare:
                self.bases.setdefault(name, set()).update(t for t in bare[bare.index(":"):] if WORD.fullmatch(t) and t not in KEYWORDS)
            self.at += 1
            self.scope(name)
        # (a variable declared with it, or nothing, up to the semicolon)
        rest: list[tuple[str, str]] = []
        while self.at < len(self.tokens) and self.tokens[self.at][1] not in (";", "}"):
            rest.append(self.tokens[self.at])
            self.at += 1
        if rest:
            self.add([name, *(t for k, t in rest if k == "word")], rest)


def without_template(flat: list[str]) -> list[str]:
    """A declaration's tokens after its template<...> parts, its attributes and its export."""
    i = 0
    while i < len(flat):
        if flat[i] == "template" and flat[i + 1:i + 2] == ["<"]:
            depth, i = 0, i + 1
            while i < len(flat):
                depth += (flat[i] == "<") - (flat[i] == ">")
                i += 1
                if depth == 0:
                    break
        elif flat[i] == "requires":   # (requires A<T> && (...): up to what starts a declaration)
            i += 1
            while i < len(flat) and not (flat[i] in CLASS_WORDS or flat[i] in KEYWORDS or flat[i].startswith("SNAKEHEAD_")):
                i += 1
        elif flat[i] in ("[]", "export"):
            i += 1
        else:
            break
    return flat[i:]


def class_head(bare: list[str]) -> list[str]:
    """What stands before a class's body, without alignas(...) and attributes with parentheses."""
    return [t for i, t in enumerate(bare) if not (t == "()" and i > 0 and bare[i - 1] in NOT_CALLED)]


def type_name(bare: list[str]) -> str:
    """The name of `class ... NAME<...> final : bases`."""
    i = next(k for k, t in enumerate(bare) if t in CLASS_WORDS)
    name = ""
    for t in bare[i + 1:]:
        if t in (":", "<", "final"):
            break
        if WORD.fullmatch(t) and t not in KEYWORDS and t not in NOT_CALLED:
            name = t
    return name or "(unnamed)"


def defined(flat: list[str], cls: str | None) -> set[str]:
    """The names a declaration that is no class defines, or whose class it changes."""
    bare = without_template(flat)
    own = {cls} if cls else set()

    def member(name: str, classes: set[str]) -> set[str]:
        return {"." + name, *(f"{c}.{name}" for c in classes)} if classes else {name}

    if not bare or bare[0] == "static_assert":
        return set()
    if bare[0] in ("using", "typedef") or "concept" in bare[:2]:
        if bare[0] == "using" and "=" in bare:
            return {bare[bare.index("=") - 1] if bare[bare.index("=") - 1] != "[]" else bare[1]}
        if "concept" in bare[:2]:
            return {bare[bare.index("concept") + 1]}
        return {t for t in bare if WORD.fullmatch(t)}
    if "operator" in bare:   # (called without a name: by its class's users, or its operands')
        return own | {t for t in bare if WORD.fullmatch(t) and t not in KEYWORDS}
    for i, t in enumerate(bare):
        if t in ("=", "{}") or t == "()" and i == 0:
            break
        if t != "()" or bare[i - 1] in NOT_CALLED:
            continue
        name = bare[i - 1]
        if name == ">":   # (f<int>(...), a specialisation)
            depth, k = 1, i - 2
            while k > 0 and depth:
                depth += (bare[k] == ">") - (bare[k] == "<")
                k -= 1
            name = bare[k]
        if not WORD.fullmatch(name):
            break
        scopes = {bare[k - 1] for k in range(1, i) if bare[k] == "::"}
        special = name == cls or name in scopes or (i > 1 and bare[i - 2] == "~")
        if name in IMPLICIT or special or {"virtual", "override", "final", "explicit"} & set(bare):
            return own | scopes | member(name, own | scopes)
        return member(name, own | scopes)
    stop = min((bare.index(t) for t in ("=", "{}", "[]") if t in bare[1:]), default=len(bare))
    names = [t for t in bare[:stop] if WORD.fullmatch(t) and t not in KEYWORDS]
    return own | {n for name in names[-1:] for n in member(name, own)}


def declarations(source: str, bases: dict[str, set[str]] | None = None) -> list[Declaration]:
    reader = Reader(source)
    while reader.at < len(reader.tokens):   # (a brace too many ends a scope early: go on)
        reader.scope(None)
    if bases is not None:
        for name, found in reader.bases.items():
            bases.setdefault(name, set()).update(found)
    return reader.found


def above(cls: str, bases: dict[str, set[str]]) -> set[str]:
    """The classes [cls] derives from."""
    out: set[str] = set()
    todo = [cls]
    while todo:
        for base in bases.get(todo.pop(), set()) - out - {cls}:
            out.add(base)
            todo.append(base)
    return out


def reached(before: dict[str, str], after: dict[str, str]) -> dict[str, int]:
    """The names a change from the files [before] to the files [after] (path -> text) reaches, each
    with its distance: 0 what a changed declaration defines, 1 what mentions one of those, ..."""
    bases: dict[str, set[str]] = {}
    old = [d for text in before.values() for d in declarations(text, bases)]
    new = [d for text in after.values() for d in declarations(text, bases)]
    old_texts, new_texts = {(d.text, d.defines) for d in old}, {(d.text, d.defines) for d in new}
    changed = [d for d in old if (d.text, d.defines) not in new_texts] + [d for d in new if (d.text, d.defines) not in old_texts]
    users: dict[str, list[Declaration]] = defaultdict(list)
    for d in {*old, *new}:
        for name in d.mentions:
            users[name].append(d)
            if d.within and name.startswith(d.within + "."):   # (or its bases')
                for base in above(d.within, bases):
                    users[f"{base}.{name.partition('.')[2]}"].append(d)
    out: dict[str, int] = {}
    todo = sorted({name for d in changed for name in d.defines})
    distance = 0
    while todo:
        for name in todo:
            out[name] = distance
        distance += 1
        todo = sorted({n for name in todo for d in users[name] for n in d.defines if n not in out})
    return out
