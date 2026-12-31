# Compatibility, measured again (2026-12-31)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

Of `claude/05-language-compat` at 09fb895f. Nothing of the compiler was changed. CPython 3.14.6.

## Against the run before

| measure | before | now |
|---|---|---|
| CPython's tests, the 5518 methods of 12-23: same (VM / C++) | 842 / 829 | 2191 / 2173 |
| the same: rejected | 2679 / 2697 | 1420 / 1410 |
| all 8918 programs, VM, same / part / differs / rejected ([language-gaps.md](language-gaps.md), last count) | 4026 / 765 / 216 / 2076 | 4161 / 679 / 289 / 1954 |
| typing conformance: caught of 1130; valid lines refused (type error / not supported) | 354; 344 / 1167 | 355; 347 / 1161 |
| 30 packages of PyPI that `check` takes: typed / `--dynamic` / without `# type: ignore` too | 0 / 1 / 1 | 0 / 0 / 0 |

The tables are in [cpython-survey.md](../cpython-survey.md) and [typing-conformance.md](../typing-conformance.md).

## What to do, in order

Counts are programs of the CPython survey (VM) that stop at the cause; "only" is those with no other reason.

| order | cause | counts | work (estimate) |
|--:|---|---|---|
| 1 | `float` and `int` refused where `complex` is expected. A regression: CPython and mypy take it | 3 valid lines of the typing suite; `def f(z: complex)` called with `1.5` | small |
| 2 | `# type: ignore` refused in dynamic code | first stop of 12 of 30 packages | small; only moves them to their next stop |
| 3 | names and modules of the standard library: `enum.property` (340), `types` (154), `functools` (`partial`, `cached_property`), `unicodedata` (4 packages), `importlib.metadata` (2) | 665 programs for names (220 only), 183 for modules (55 only); first stop of 12 packages without the comments | small each, `unicodedata` medium |
| 4 | the rest of `enum`: `auto()` (182), another base class (119), `ReprEnum` (68), `Enum(...)` in a function (86) | 521 (71 only), all of `test_enum` | medium |
| 5 | a class in a function that reads its variables, computes in its body, and the like | 557 (68 only; 120 outside `test_enum`) | large |
| 6 | wrong results and texts: a `Fraction` or `Decimal` to a `float` parameter (25), `isclose()`'s and other error texts (159 programs), pickle of iterators (58), attributes of functions | 214 of the old methods differ, up from 57 | small each |
| 7 | narrowing of an attribute after `self.x = self.x or ""` | `mdurl` | in `claude/05-next`, which this branch does not have: merge |

Decided as out, and large: `exec` and `eval` (244 programs, 161 only), frames and `__dict__` (104).

A count is of what stops a program, not of what would then pass: a later reason shows only once the earlier
one is gone.

## The 30 packages

The method of libraries.md 10.4 (`claude/05-libraries-design`), whose list and programs are not in the
document: they were taken from the record of the session that measured. All 30 programs run in CPython.
`check --no-ast-compare` with the packages on `SNAKEHEADPATH`; "dynamic" adds `--dynamic`, and the last
column also has every `# type: ignore` comment removed. Only the first error is seen.

The count before was of 812dbb70, a commit of `claude/05-next` that this branch does not contain, so the two
are not the same compiler at two times. The one package that passed, `mdurl`, fails at this branch's merge
base with it too.

| package | `--dynamic` | without the comments |
|---|---|---|
| attr 26.2.0 | attr/_compat.py:43:16 import annotationlib: there is no such module | attr/_compat.py:43:16 import annotationlib: there is no such module |
| blinker 1.9.0 | blinker/base.py:62:43 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | blinker/_utilities.py:4:8 import inspect: there is no such module |
| certifi 2026.11.20 | certifi/__init__.py:11:45 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | certifi/core.py:8:8 import atexit: there is no such module |
| click 8.5.1 | click/__init__.py:1223:52 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | click/core.py:1554:17 collections.abc.Callable: the module has another Callable here, and what is read of the module colle |
| colorama 0.4.6 | colorama/winterm.py:3:5 import msvcrt in a try: CPython has this module and Snakehead does not, so the except clause would r | colorama/winterm.py:3:5 import msvcrt in a try: CPython has this module and Snakehead does not, so the except clause would r |
| docopt 0.6.2 | u/use_docopt.py:165:27 "\S" is an invalid escape sequence (a SyntaxWarning in CPython): did you mean "\\S"? A raw string is | u/use_docopt.py:165:27 "\S" is an invalid escape sequence (a SyntaxWarning in CPython): did you mean "\\S"? A raw string is |
| humanize 4.17.0 | humanize/i18n.py:6:23 threading.local is not supported by Snakehead yet (SPEC.md 5.3): keep what is a thread's own in an o | humanize/i18n.py:6:23 threading.local is not supported by Snakehead yet (SPEC.md 5.3): keep what is a thread's own in an o |
| idna 3.22 | idna/core.py:5:8 import unicodedata: there is no such module | idna/core.py:5:8 import unicodedata: there is no such module |
| inflection 0.6.1 | inflection/__init__.py:14:8 import unicodedata: there is no such module | inflection/__init__.py:14:8 import unicodedata: there is no such module |
| iniconfig 2.3.1 | u/use_iniconfig.py:65:15 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | iniconfig/__init__.py:8:19 \N{...} escapes are not supported |
| itsdangerous 2.2.0 | itsdangerous/__init__.py:263:71 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | itsdangerous/url_safe.py:72:49 a base with type arguments beside another base is not supported yet (docs/design/multiple-inheritanc |
| jinja2 3.1.6 | jinja2/__init__.py:24:40 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | jinja2/__init__.py:1315:20 invalid syntax (or syntax outside the subset) |
| markdown_it 4.4.0 | markdown_it/__init__.py:129:54 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | markdown_it/common/utils.py:8:8 import unicodedata: there is no such module |
| mdurl 0.1.2 | mdurl/_parse.py:219:29 str \| None has no method startswith | mdurl/_parse.py:219:29 str \| None has no method startswith |
| more_itertools 11.2.1 | more_itertools/recipes.py:296:22 module math has no name sumprod | more_itertools/recipes.py:296:22 module math has no name sumprod |
| packaging 26.4 | u/use_packaging.py:83:88 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | packaging/version.py:14:8 import builtins: there is no such module |
| parse 1.22.4 | parse/__init__.py:955:12 unknown name __next__ | parse/__init__.py:955:12 unknown name __next__ |
| pluggy 1.7.0 | pluggy/_hooks.py:302:32 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | pluggy/_manager.py:508:16 import importlib.metadata: there is no such module |
| pygments 2.21.1 | pygments/token.py:24:5 _TokenType.__init__ takes more than the value of the tuple, which CPython's tuple.__new__ refuses un | pygments/token.py:24:5 _TokenType.__init__ takes more than the value of the tuple, which CPython's tuple.__new__ refuses un |
| pyparsing 3.3.4 | u/use_pyparsing.py:166:34 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | pyparsing/__init__.py:272:9 non-ASCII identifiers are not supported |
| semver 3.2.2 | semver/__init__.py:70:39 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | semver/_types.py:7:15 Union is a typing name |
| six 1.17.0 | six.py:836:34 module functools has no name WRAPPER_ASSIGNMENTS | six.py:836:34 module functools has no name WRAPPER_ASSIGNMENTS |
| slugify 10.0.1 | slugify/slugify.py:4:8 import unicodedata: there is no such module | slugify/slugify.py:4:8 import unicodedata: there is no such module |
| sortedcontainers 2.4.0 | sortedcontainers/sortedlist.py:1592:5 _SortedList__make_cmp, a method of the class, given another value in its body is not supported yet | sortedcontainers/sortedlist.py:1592:5 _SortedList__make_cmp, a method of the class, given another value in its body is not supported yet |
| tabulate 0.10.0 | tabulate/__init__.py:1605:13 the module dataclasses is read as a value: write dataclasses.name | tabulate/__init__.py:1605:13 the module dataclasses is read as a value: write dataclasses.name |
| termcolor 3.4.0 | termcolor/attrs.py:5:45 _Code is private to module termcolor.termcolor (it starts with _ or is not in __all__): it is not ex | termcolor/attrs.py:5:45 _Code is private to module termcolor.termcolor (it starts with _ or is not in __all__): it is not ex |
| tomli_w 1.2.0 | tomli_w/_writer.py:39:34 unsupported type annotation | tomli_w/_writer.py:39:34 unsupported type annotation |
| toolz 1.2.0 | toolz/__init__.py:27:9 no module importlib.metadata beside the program (importlib/metadata.py) | toolz/__init__.py:27:9 no module importlib.metadata beside the program (importlib/metadata.py) |
| wcwidth 0.9.7 | wcwidth/_wcwidth.py:77:26 _clamp_ambiguous_width is private to module wcwidth._constants (it starts with _ or is not in __all_ | wcwidth/_wcwidth.py:77:26 _clamp_ambiguous_width is private to module wcwidth._constants (it starts with _ or is not in __all_ |
| zipp 4.1.2 | zipp/__init__.py:10:23 # type: ignore is not supported: Snakehead checks every line, and mypy --strict reports an ignore  | zipp/__init__.py:101:38 a class of another module by its module's name, as one of several bases, is not supported yet (docs/ |

The programs (`gen.py use-dir` writes them):

```python
import sys
U={
"idna":"import idna\nprint(idna.encode('ドメイン.テスト'))",
"certifi":"import certifi\nprint(len(certifi.where()) > 0)",
"packaging":"from packaging.version import Version\nprint(Version('1.2') < Version('1.10'))",
"click":"import click\nprint(click.style('a', fg='red'))",
"attr":"import attr\n@attr.s\nclass P:\n    x = attr.ib()\nprint(P(1))",
"pluggy":"import pluggy\npm = pluggy.PluginManager('a')\nprint(pm.project_name)",
"iniconfig":"import iniconfig\nprint(iniconfig.IniConfig('a.ini', data='[a]\\nb=1')['a']['b'])",
"tomli_w":"import tomli_w\nprint(tomli_w.dumps({'a': 1}))",
"six":"import six\nprint(six.ensure_str(b'a'))",
"colorama":"import colorama\nprint(repr(colorama.Fore.RED))",
"tabulate":"import tabulate\nprint(tabulate.tabulate([[1, 2]], headers=['a', 'b']))",
"toolz":"import toolz\nprint(toolz.groupby(len, ['a', 'bb', 'c']))",
"more_itertools":"import more_itertools\nprint(list(more_itertools.chunked([1, 2, 3], 2)))",
"sortedcontainers":"import sortedcontainers\nprint(list(sortedcontainers.SortedList([3, 1, 2])))",
"humanize":"import humanize\nprint(humanize.naturalsize(1000000))",
"inflection":"import inflection\nprint(inflection.pluralize('post'))",
"slugify":"import slugify\nprint(slugify.slugify('Hello World'))",
"semver":"import semver\nprint(semver.Version.parse('1.2.3').bump_minor())",
"markdown_it":"from markdown_it import MarkdownIt\nprint(MarkdownIt().render('# a'))",
"pygments":"import pygments.token\nprint(pygments.token.Keyword)",
"jinja2":"import jinja2\nprint(jinja2.Template('{{ a }}').render(a=1))",
"itsdangerous":"import itsdangerous\nprint(itsdangerous.Signer('k').sign('a'))",
"docopt":"import docopt\nprint(docopt.docopt('Usage: a.py', argv=[]))",
"parse":"import parse\nprint(parse.parse('{:d}', '12')[0])",
"pyparsing":"import pyparsing\nprint(pyparsing.Word('ab').parse_string('ab'))",
"termcolor":"import termcolor\nprint(termcolor.colored('a', 'red', force_color=True))",
"blinker":"import blinker\nprint(blinker.signal('a').name)",
"wcwidth":"import wcwidth\nprint(wcwidth.wcswidth('あ'))",
"zipp":"import zipp\nprint(zipp.Path is not None)",
"mdurl":"import mdurl\nprint(mdurl.encode('a b'))",
}
for k,v in U.items(): open(f"{sys.argv[1]}/use_{k}.py","w").write(v+"\n")
```
