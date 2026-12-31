# SPDX-License-Identifier: MIT
"""Modules of text: shlex, fnmatch, glob, difflib, html, urllib.parse, configparser, tomllib, argparse, string."""

import argparse
import configparser
import difflib
import fnmatch
import html
import ntpath
import posixpath
import pprint
import shlex
import string
import textwrap
import tomllib
import urllib.parse

from harness import run

WORDS = "the quick brown fox jumps over the lazy dog and runs away from it".split()
NAMES = [f"{WORDS[i % 14]}_{i}.{('py', 'txt', 'c')[i % 3]}" for i in range(100)]
INI = "".join([f"[part{i}]\nname = value {i}\nsize: {i * 3}\npath = /a/b/%(name)s\n\n" for i in range(20)])
TOML = "".join(
    [f'[part{i}]\nname = "value {i}"\nsize = {i * 3}\nlist = [1, 2, {i}]\nwhen = 1.5\n\n' for i in range(20)]
)
URL = "https://user@example.com:8080/a/b;p?x=1&y=two+words&z=%E3%81%82#frag"
PAGE = "<p class='a'>x &amp; y &lt; z</p> " * 40


def shlex_split(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(shlex.split("ls -l 'a b' \"c d\" e\\ f --name=value"))
    return t


def shlex_quote(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(shlex.quote(NAMES[i % 100])) + len(shlex.quote("a b"))
    return t


def fnmatch_filter_100(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(fnmatch.filter(NAMES, "*_?.py"))
    return t


def fnmatch_fnmatch(n: int) -> int:
    t = 0
    for i in range(n):
        t += fnmatch.fnmatch(NAMES[i % 100], "*[0-5].txt")
    return t


def difflib_ratio(n: int) -> int:
    t = 0
    for i in range(n):
        t += int(difflib.SequenceMatcher(None, WORDS[i % 7] * 5, WORDS[(i + 3) % 7] * 6).ratio() * 100)
    return t


def difflib_unified_diff_40(n: int) -> int:
    t = 0
    a = [f"line {k}" for k in range(40)]
    b = [f"line {k}" for k in range(40) if k % 9 != 0]
    for i in range(n):
        t += len(list(difflib.unified_diff(a, b)))
    return t


def difflib_get_close_matches(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(difflib.get_close_matches("lasy_3.py", NAMES))
    return t


def html_escape_1kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(html.escape(PAGE[i % 5:]))
    return t


def html_unescape_1kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(html.unescape(PAGE[i % 5:]))
    return t


def urlsplit(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(urllib.parse.urlsplit(URL + str(i)).path)
    return t


def urlparse_geturl(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(urllib.parse.urlparse(URL + str(i)).geturl())
    return t


def urljoin(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(urllib.parse.urljoin("http://a/b/c/d", "../g"))
    return t


def quote(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(urllib.parse.quote("a b/c?d=é" + WORDS[i % 14]))
    return t


def unquote(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(urllib.parse.unquote("a%20b/c%3Fd%3D%C3%A9" + WORDS[i % 14]))
    return t


def parse_qsl(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(urllib.parse.parse_qsl("x=1&y=two+words&z=%E3%81%82"))
    return t


def configparser_20_parts(n: int) -> int:
    t = 0
    for i in range(n):
        c = configparser.ConfigParser()
        c.read_string(INI)
        t += len(c["part3"]["path"])
    return t


def tomllib_loads_20_parts(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(tomllib.loads(TOML))
    return t


def run_argparse(n: int) -> int:
    t = 0
    for i in range(n):
        p = argparse.ArgumentParser(prog="p")
        p.add_argument("--n", type=int, default=1)
        p.add_argument("-v", action="store_true")
        p.add_argument("file")
        p.parse_args(["--n", "5", "x"])
        t += i
    return t


def textwrap_dedent(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(textwrap.dedent("    a\n      b\n\n    c\n" * 5))
    return t


def textwrap_indent(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(textwrap.indent("a\nb\n\nc\n" * 5, "  "))
    return t


def string_capwords(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(string.capwords("the quick brown fox"))
    return t


def ntpath_join_split(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(ntpath.split(ntpath.join("c:\\\\a", NAMES[i % 100]))[1])
    return t


def posixpath_commonpath(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(posixpath.commonpath(["/a/b/c", "/a/b/d", "/a/b/c/e"]))
    return t


def pprint_pformat(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(pprint.pformat(NAMES))
    return t


run("shlex.split", shlex_split)
run("shlex.quote", shlex_quote)
run("fnmatch.filter 100", fnmatch_filter_100)
run("fnmatch.fnmatch", fnmatch_fnmatch)
run("difflib.ratio", difflib_ratio)
run("difflib.unified_diff 40", difflib_unified_diff_40)
run("difflib.get_close_matches", difflib_get_close_matches)
run("html.escape 1KB", html_escape_1kb)
run("html.unescape 1KB", html_unescape_1kb)
run("urlsplit", urlsplit)
run("urlparse+geturl", urlparse_geturl)
run("urljoin", urljoin)
run("quote", quote)
run("unquote", unquote)
run("parse_qsl", parse_qsl)
run("configparser 20 parts", configparser_20_parts)
run("tomllib.loads 20 parts", tomllib_loads_20_parts)
run("argparse", run_argparse)
run("textwrap.dedent", textwrap_dedent)
run("textwrap.indent", textwrap_indent)
run("string.capwords", string_capwords)
run("ntpath.join+split", ntpath_join_split)
run("posixpath.commonpath", posixpath_commonpath)
run("pprint.pformat", pprint_pformat)
