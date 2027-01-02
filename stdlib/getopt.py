# SPDX-License-Identifier: MIT AND PSF-2.0
"""Parser for command line options.

This module helps scripts to parse the command line arguments in
sys.argv.  It supports the same conventions as the Unix getopt()
function (including the special meanings of arguments of the form '-'
and '--').  Long options similar to those supported by GNU software
may be used as well via an optional third argument.

Snakehead: a program has no environment, so gnu_getopt() does not read POSIXLY_CORRECT (begin
the option string with '+' for it); an option string that begins with '-' (return in order)
raises ValueError; longopts is a list or a tuple (not one str); catch GetoptError by that name (error, its
alias, is not there); the messages are not translated.

Lib/getopt.py of CPython 3.14.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; no gettext, no environment, no return in order.
"""

from collections.abc import Iterable

__all__ = ["GetoptError", "_snk_getopt", "_snk_gnu_getopt", "getopt", "gnu_getopt"]


class GetoptError(Exception):

    def __init__(self, msg: str, opt: str = "") -> None:
        super().__init__(msg)
        self.msg = msg
        self.opt = opt


def getopt(args: Iterable[str], shortopts: str, longopts: Iterable[str] | None = None) -> tuple[list[tuple[str, str]], list[str]]:
    """getopt(args, options[, long_options]) -> opts, args

    Parses command line options and parameter list.  args is the
    argument list to be parsed, without the leading reference to the
    running program.  Typically, this means "sys.argv[1:]".  shortopts
    is the string of option letters that the script wants to
    recognize, with options that require an argument followed by a
    colon and options that accept an optional argument followed by
    two colons (i.e., the same format that Unix getopt() uses).  If
    specified, longopts is a list of strings with the names of the
    long options which should be supported.  The leading '--'
    characters should not be included in the option name.  Options
    which require an argument should be followed by an equal sign
    ('=').  Options which accept an optional argument should be
    followed by an equal sign and question mark ('=?').

    The return value consists of two elements: the first is a list of
    (option, value) pairs; the second is the list of program arguments
    left after the option list was stripped.
    """
    return _snk_getopt(list(args), shortopts, [] if longopts is None else list(longopts))


# (this and _snk_gnu_getopt: dynamic code's call too, stdlib/_dyn_getopt.py)
def _snk_getopt(given: list[str], shortopts: str, names: list[str]) -> tuple[list[tuple[str, str]], list[str]]:
    opts: list[tuple[str, str]] = []
    at = 0
    while at < len(given) and given[at].startswith("-") and given[at] != "-":
        if given[at] == "--":
            at += 1
            break
        if given[at].startswith("--"):
            at = _do_longs(opts, given[at][2:], names, given, at + 1)
        else:
            at = _do_shorts(opts, given[at][1:], shortopts, given, at + 1)
    return opts, given[at:]


def gnu_getopt(args: Iterable[str], shortopts: str, longopts: Iterable[str] | None = None) -> tuple[list[tuple[str, str]], list[str]]:
    """getopt(args, options[, long_options]) -> opts, args

    This function works like getopt(), except that GNU style scanning
    mode is used by default. This means that option and non-option
    arguments may be intermixed.

    If the first character of the option string is '+', option
    processing stops as soon as a non-option argument is encountered.
    """
    return _snk_gnu_getopt(list(args), shortopts, [] if longopts is None else list(longopts))


def _snk_gnu_getopt(given: list[str], shortopts: str, names: list[str]) -> tuple[list[tuple[str, str]], list[str]]:
    opts: list[tuple[str, str]] = []
    prog_args: list[str] = []
    all_options_first = False
    if shortopts.startswith("-"):
        raise ValueError("an option string that begins with '-' is not supported")
    if shortopts.startswith("+"):
        shortopts = shortopts[1:]
        all_options_first = True
    at = 0
    while at < len(given):
        arg = given[at]
        if arg == "--":
            prog_args.extend(given[at + 1:])
            break
        if arg[:2] == "--":
            at = _do_longs(opts, arg[2:], names, given, at + 1)
        elif arg[:1] == "-" and arg != "-":
            at = _do_shorts(opts, arg[1:], shortopts, given, at + 1)
        elif all_options_first:
            prog_args.extend(given[at:])
            break
        else:
            prog_args.append(arg)
            at += 1
    return opts, prog_args


# what an option takes: no argument, one, or one only where it is written with it
_NONE, _ONE, _MAYBE = 0, 1, 2


def _do_longs(opts: list[tuple[str, str]], opt: str, longopts: list[str], args: list[str], at: int) -> int:
    """one long option; where the reading of args goes on"""
    i = opt.find("=")
    given = i >= 0
    optarg = ""
    if given:
        opt, optarg = opt[:i], opt[i + 1:]
    has_arg, opt = _long_has_args(opt, longopts)
    if has_arg != _NONE:
        if not given and has_arg != _MAYBE:
            if at >= len(args):
                raise GetoptError(f"option --{opt} requires argument", opt)
            optarg = args[at]
            at += 1
    elif given:
        raise GetoptError(f"option --{opt} must not have an argument", opt)
    opts.append(("--" + opt, optarg))
    return at


def _long_has_args(opt: str, longopts: list[str]) -> tuple[int, str]:
    """what the option takes, and its full name"""
    possibilities = [o for o in longopts if o.startswith(opt)]
    if not possibilities:
        raise GetoptError(f"option --{opt} not recognized", opt)
    # Is there an exact match?
    if opt in possibilities:
        return _NONE, opt
    elif opt + "=" in possibilities:
        return _ONE, opt
    elif opt + "=?" in possibilities:
        return _MAYBE, opt
    # Possibilities must be unique to be accepted
    if len(possibilities) > 1:
        raise GetoptError(f"option --{opt} not a unique prefix; possible options: {', '.join(possibilities)}", opt)
    unique_match = possibilities[0]
    if unique_match.endswith("=?"):
        return _MAYBE, unique_match[:-2]
    if unique_match.endswith("="):
        return _ONE, unique_match[:-1]
    return _NONE, unique_match


def _do_shorts(opts: list[tuple[str, str]], optstring: str, shortopts: str, args: list[str], at: int) -> int:
    """the short options written together; where the reading of args goes on"""
    while optstring != "":
        opt, optstring = optstring[0], optstring[1:]
        has_arg = _short_has_arg(opt, shortopts)
        optarg = ""
        if has_arg != _NONE:
            if optstring == "" and has_arg != _MAYBE:
                if at >= len(args):
                    raise GetoptError(f"option -{opt} requires argument", opt)
                optstring = args[at]
                at += 1
            optarg, optstring = optstring, ""
        opts.append(("-" + opt, optarg))
    return at


def _short_has_arg(opt: str, shortopts: str) -> int:
    for i in range(len(shortopts)):
        if opt == shortopts[i] and opt != ":":
            if not shortopts.startswith(":", i + 1):
                return _NONE
            if shortopts.startswith("::", i + 1):
                return _MAYBE
            return _ONE
    raise GetoptError(f"option -{opt} not recognized", opt)
