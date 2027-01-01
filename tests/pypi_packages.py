# SPDX-License-Identifier: MIT
"""Packages of pure Python from PyPI, as they are, each used by a small program: run as dynamic code, held against CPython.

    python tests/pypi_packages.py [--site DIR] [--native] [NAME...]

The packages are fetched with pip into DIR (build/pypi), of the versions below; nothing of them is in the repository. For each program: ok, or where
it stops first. The run fails where one of PASS does, or where another is ok now, which then belongs in PASS. Not run in CI, as it needs the network
(docs/design/language-gaps.md, "Packages from PyPI").
"""
import argparse
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
VERSIONS = """attrs==26.2.0 blinker==1.9.0 certifi==2026.11.20 click==8.5.1 colorama==0.4.6 docopt==0.6.2 humanize==4.17.0 idna==3.22 inflection==0.6.1 iniconfig==2.3.1 itsdangerous==2.2.0 jinja2==3.1.6 markdown_it_py==4.4.0 markupsafe==3.0.4 mdurl==0.1.2 more_itertools==11.2.1 packaging==26.4 parse==1.22.4 pluggy==1.7.0 pygments==2.21.1 pyparsing==3.3.4 python_slugify==10.0.1 semver==3.2.2 six==1.17.0 sortedcontainers==2.4.0 tabulate==0.10.0 termcolor==3.4.0 text_unidecode==1.3 tomli_w==1.2.0 toolz==1.2.0 wcwidth==0.9.7 zipp==4.1.2""".split()
PASS = {"inflection", "mdurl", "slugify", "termcolor", "tomli_w"}
PROGRAMS = {
    'attr': 'import attr\n@attr.s\nclass P:\n    x = attr.ib()\nprint(P(1))\n',
    'blinker': "import blinker\nprint(blinker.signal('a').name)\n",
    'certifi': 'import certifi\nprint(len(certifi.where()) > 0)\n',
    'click': "import click\nprint(click.style('a', fg='red'))\n",
    'colorama': 'import colorama\nprint(repr(colorama.Fore.RED))\n',
    'docopt': "import docopt\nprint(docopt.docopt('Usage: a.py', argv=[]))\n",
    'humanize': 'import humanize\nprint(humanize.naturalsize(1000000))\n',
    'idna': "import idna\nprint(idna.encode('ドメイン.テスト'))\n",
    'inflection': "import inflection\nprint(inflection.pluralize('post'))\n",
    'iniconfig': "import iniconfig\nprint(iniconfig.IniConfig('a.ini', data='[a]\\nb=1')['a']['b'])\n",
    'itsdangerous': "import itsdangerous\nprint(itsdangerous.Signer('k').sign('a'))\n",
    'jinja2': "import jinja2\nprint(jinja2.Template('{{ a }}').render(a=1))\n",
    'markdown_it': "from markdown_it import MarkdownIt\nprint(MarkdownIt().render('# a'))\n",
    'mdurl': "import mdurl\nprint(mdurl.encode('a b'))\n",
    'more_itertools': 'import more_itertools\nprint(list(more_itertools.chunked([1, 2, 3], 2)))\n',
    'packaging': "from packaging.version import Version\nprint(Version('1.2') < Version('1.10'))\n",
    'parse': "import parse\nprint(parse.parse('{:d}', '12')[0])\n",
    'pluggy': "import pluggy\npm = pluggy.PluginManager('a')\nprint(pm.project_name)\n",
    'pygments': 'import pygments.token\nprint(pygments.token.Keyword)\n',
    'pyparsing': "import pyparsing\nprint(pyparsing.Word('ab').parse_string('ab'))\n",
    'semver': "import semver\nprint(semver.Version.parse('1.2.3').bump_minor())\n",
    'six': "import six\nprint(six.ensure_str(b'a'))\n",
    'slugify': "import slugify\nprint(slugify.slugify('Hello World'))\n",
    'sortedcontainers': 'import sortedcontainers\nprint(list(sortedcontainers.SortedList([3, 1, 2])))\n',
    'tabulate': "import tabulate\nprint(tabulate.tabulate([[1, 2]], headers=['a', 'b']))\n",
    'termcolor': "import termcolor\nprint(termcolor.colored('a', 'red', force_color=True))\n",
    'tomli_w': "import tomli_w\nprint(tomli_w.dumps({'a': 1}))\n",
    'toolz': "import toolz\nprint(toolz.groupby(len, ['a', 'bb', 'c']))\n",
    'wcwidth': "import wcwidth\nprint(wcwidth.wcswidth('あ'))\n",
    'zipp': 'import zipp\nprint(zipp.Path is not None)\n',
}


def first_error(text: str) -> str:
    return next((line for line in text.splitlines() if "error" in line.lower()), "another output")[:240]


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--site", type=Path, default=ROOT / "build" / "pypi")
    ap.add_argument("--native", action="store_true", help="compiled to C++ instead of the register VM")
    ap.add_argument("names", nargs="*")
    args = ap.parse_args()
    site = args.site.resolve()
    if not site.exists():
        subprocess.run([sys.executable, "-m", "pip", "install", "-q", "--no-deps", "--target", str(site), *VERSIONS], check=True)
    programs = site.parent / "pypi_programs"
    programs.mkdir(parents=True, exist_ok=True)

    def one(name: str) -> tuple[str, str]:
        src = programs / f"use_{name}.py"
        src.write_text(PROGRAMS[name], encoding="utf-8")
        want = subprocess.run([sys.executable, "-W", "ignore", str(src)], capture_output=True, text=True, stdin=subprocess.DEVNULL, env={**os.environ, "PYTHONPATH": str(site)})
        argv = [str(SNAKEHEAD), "run", "--mode=python", *(["--native"] if args.native else []), str(src)]
        try:
            got = subprocess.run(argv, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=2400, env={**os.environ, "SNAKEHEADPATH": str(site)})
        except subprocess.TimeoutExpired:
            return name, "longer than 2400 s"
        return name, "ok" if got.returncode == 0 and got.stdout == want.stdout else first_error(got.stderr)

    failed = 0
    with ThreadPoolExecutor(max_workers=3) as pool:
        for name, said in pool.map(one, args.names or sorted(PROGRAMS)):
            wrong = (said == "ok") != (name in PASS)
            failed += wrong
            print(("FAIL " if wrong else "") + f"{name}: {said}".replace(str(site) + os.sep, ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
