# SPDX-License-Identifier: MIT AND PSF-2.0
"""configparser: INI files.

CPython 3.14's parser, interpolation, writer and messages.

Snakehead: typed. A value is a str: get() of an option without a value (allow_no_value) is a
TypeError, where CPython gives None (has_option() and `in` answer for it). defaults=, read_dict()
and config[name] = {...} take strs only. read_file() takes a text file or a list of lines. No
converters= (and no get* methods of one's own made by it), no dict_type=, no UNNAMED_SECTION.
options(), sections() and items(section) give lists; keys(), values() and items() without a
section give iterators, not views. optionxform() is overridden in a subclass (mypy --strict takes
no `parser.optionxform = str` either). An
exception's args are its message. The dialect of the constructor's strs is CPython's.

Adapted from CPython 3.14's Lib/configparser.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written with types; a SectionProxy and the parser are no MutableMapping but have its
methods; lookups through the three dicts without a ChainMap.
"""

import re
from collections.abc import Iterator
from typing import Any, TextIO, overload

__all__ = ["BasicInterpolation", "ConfigParser", "DEFAULTSECT", "DuplicateOptionError", "DuplicateSectionError",
           "Error", "ExtendedInterpolation", "Interpolation", "InterpolationDepthError", "InterpolationError",
           "InterpolationMissingOptionError", "InterpolationSyntaxError", "InvalidWriteError",
           "MAX_INTERPOLATION_DEPTH", "MissingSectionHeaderError", "MultilineContinuationError", "NoOptionError",
           "NoSectionError", "ParsingError", "RawConfigParser", "SectionProxy", "_snk_not_given", "_snk_texts"]

DEFAULTSECT: str = "DEFAULT"
MAX_INTERPOLATION_DEPTH: int = 10

class _NotGiven:
    """An argument not given."""


_UNSET = _NotGiven()
_MAXSIZE = 9223372036854775807


class Error(Exception):
    """Base class for ConfigParser exceptions."""

    def __init__(self, msg: str = "") -> None:
        super().__init__(msg)
        self.message = msg

    def __str__(self) -> str:
        return self.message

    def __repr__(self) -> str:
        return self.message


class NoSectionError(Error):
    """Raised when no section matches a requested option."""

    def __init__(self, section: str) -> None:
        super().__init__(f"No section: {section!r}")
        self.section = section


class DuplicateSectionError(Error):
    """Raised when a section is repeated in an input source."""

    def __init__(self, section: str, source: str | None = None, lineno: int | None = None) -> None:
        if source is None:
            msg = f"Section {section!r} already exists"
        else:
            where = "" if lineno is None else f" [line {lineno:2d}]"
            msg = f"While reading from {source!r}{where}: section {section!r} already exists"
        super().__init__(msg)
        self.section = section
        self.source = source
        self.lineno = lineno


class DuplicateOptionError(Error):
    """Raised by strict parsers when an option is repeated in an input source."""

    def __init__(self, section: str, option: str, source: str | None = None, lineno: int | None = None) -> None:
        if source is None:
            msg = f"Option {option!r} in section {section!r} already exists"
        else:
            where = "" if lineno is None else f" [line {lineno:2d}]"
            msg = f"While reading from {source!r}{where}: option {option!r} in section {section!r} already exists"
        super().__init__(msg)
        self.section = section
        self.option = option
        self.source = source
        self.lineno = lineno


class NoOptionError(Error):
    """A requested option was not found."""

    def __init__(self, option: str, section: str) -> None:
        super().__init__(f"No option {option!r} in section: {section!r}")
        self.option = option
        self.section = section


class InterpolationError(Error):
    """Base class for interpolation-related exceptions."""

    def __init__(self, option: str, section: str, msg: str) -> None:
        super().__init__(msg)
        self.option = option
        self.section = section


class InterpolationMissingOptionError(InterpolationError):
    """A string substitution required a setting which was not available."""

    def __init__(self, option: str, section: str, rawval: str, reference: str) -> None:
        super().__init__(option, section,
                         f"Bad value substitution: option {option!r} in section {section!r} contains an "
                         f"interpolation key {reference!r} which is not a valid option name. Raw value: {rawval!r}")
        self.reference = reference


class InterpolationSyntaxError(InterpolationError):
    """Raised when the source text contains invalid syntax."""


class InterpolationDepthError(InterpolationError):
    """Raised when substitutions are nested too deeply."""

    def __init__(self, option: str, section: str, rawval: str) -> None:
        super().__init__(option, section,
                         f"Recursion limit exceeded in value substitution: option {option!r} in section {section!r} "
                         f"contains an interpolation key which cannot be substituted in {MAX_INTERPOLATION_DEPTH} "
                         f"steps. Raw value: {rawval!r}")


class ParsingError(Error):
    """Raised when a configuration file does not follow legal syntax."""

    def __init__(self, source: str, lineno: int | None = None, line: str = "") -> None:
        super().__init__(f"Source contains parsing errors: {source!r}")
        self.source = source
        self.errors: list[tuple[int, str]] = []
        if lineno is not None:
            self.append(lineno, line)

    def append(self, lineno: int, line: str) -> None:
        self.errors.append((lineno, line))
        self.message += f"\n\t[line {lineno:2d}]: {line!r}"

    def combine(self, others: "list[ParsingError]") -> "ParsingError":
        for other in others:
            for lineno, line in other.errors:
                self.append(lineno, line)
        return self


class MissingSectionHeaderError(ParsingError):
    """Raised when a key-value pair is found before any section header."""

    def __init__(self, filename: str, lineno: int, line: str) -> None:
        super().__init__(filename)
        self.message = f"File contains no section headers.\nfile: {filename!r}, line: {lineno}\n{line!r}"
        self.lineno = lineno
        self.line = line


class MultilineContinuationError(ParsingError):
    """Raised when a key without value is followed by continuation line"""

    def __init__(self, filename: str, lineno: int, line: str) -> None:
        super().__init__(filename)
        self.message = f"Key without value continued with an indented line.\nfile: {filename!r}, line: {lineno}\n{line!r}"
        self.lineno = lineno
        self.line = line


class InvalidWriteError(Error):
    """Raised when attempting to write data that the parser would read back differently."""


# -- interpolation -----------------------------------------------------------------------------------

class Interpolation:
    """Dummy interpolation that passes the value through with no changes."""

    def before_get(self, parser: "RawConfigParser", section: str, option: str, value: str,
                   defaults: "list[dict[str, str | None]]") -> str:
        return value

    def before_set(self, parser: "RawConfigParser", section: str, option: str, value: str) -> str:
        return value

    def before_read(self, parser: "RawConfigParser", section: str, option: str, value: str) -> str:
        return value

    def before_write(self, parser: "RawConfigParser", section: str, option: str, value: str) -> str:
        return value


_PERCENT_KEY = re.compile(r"%\(([^)]+)\)s")
_DOLLAR_KEY = re.compile(r"\$\{([^}]+)\}")


class BasicInterpolation(Interpolation):
    """Interpolation as implemented in the classic ConfigParser: "%(name)s"."""

    def before_get(self, parser: "RawConfigParser", section: str, option: str, value: str,
                   defaults: "list[dict[str, str | None]]") -> str:
        parts: list[str] = []
        self._interpolate_some(parser, option, parts, value, section, defaults, 1)
        return "".join(parts)

    def before_set(self, parser: "RawConfigParser", section: str, option: str, value: str) -> str:
        rest = _PERCENT_KEY.sub("", value.replace("%%", ""))
        if "%" in rest:
            raise ValueError(f"invalid interpolation syntax in {value!r} at position {rest.find('%')}")
        return value

    def _interpolate_some(self, parser: "RawConfigParser", option: str, accum: list[str], rest: str, section: str,
                          maps: "list[dict[str, str | None]]", depth: int) -> None:
        rawval = parser._raw(section, option, rest)
        if depth > MAX_INTERPOLATION_DEPTH:
            raise InterpolationDepthError(option, section, rawval)
        while rest:
            p = rest.find("%")
            if p < 0:
                accum.append(rest)
                return
            if p > 0:
                accum.append(rest[:p])
                rest = rest[p:]
            c = rest[1:2]
            if c == "%":
                accum.append("%")
                rest = rest[2:]
            elif c == "(":
                m = _PERCENT_KEY.match(rest)
                if m is None:
                    raise InterpolationSyntaxError(option, section, f"bad interpolation variable reference {rest!r}")
                var = parser.optionxform(m.group(1))
                rest = rest[m.end():]
                found = False
                v: str | None = None
                for mapping in maps:
                    if var in mapping:
                        v = mapping[var]
                        found = True
                        break
                if not found:
                    raise InterpolationMissingOptionError(option, section, rawval, var)
                if v is None:
                    raise TypeError(f"option {var!r} in section {section!r} has no value")
                if "%" in v:
                    self._interpolate_some(parser, option, accum, v, section, maps, depth + 1)
                else:
                    accum.append(v)
            else:
                raise InterpolationSyntaxError(option, section,
                                               f"'%' must be followed by '%' or '(', found: {rest!r}")


class ExtendedInterpolation(Interpolation):
    """Advanced variant of interpolation, "${section:name}", as `zc.buildout` has it."""

    def before_get(self, parser: "RawConfigParser", section: str, option: str, value: str,
                   defaults: "list[dict[str, str | None]]") -> str:
        parts: list[str] = []
        self._interpolate_some(parser, option, parts, value, section, defaults, 1)
        return "".join(parts)

    def before_set(self, parser: "RawConfigParser", section: str, option: str, value: str) -> str:
        rest = _DOLLAR_KEY.sub("", value.replace("$$", ""))
        if "$" in rest:
            raise ValueError(f"invalid interpolation syntax in {value!r} at position {rest.find('$')}")
        return value

    def _interpolate_some(self, parser: "RawConfigParser", option: str, accum: list[str], rest: str, section: str,
                          maps: "list[dict[str, str | None]]", depth: int) -> None:
        rawval = parser._raw(section, option, rest)
        if depth > MAX_INTERPOLATION_DEPTH:
            raise InterpolationDepthError(option, section, rawval)
        while rest:
            p = rest.find("$")
            if p < 0:
                accum.append(rest)
                return
            if p > 0:
                accum.append(rest[:p])
                rest = rest[p:]
            c = rest[1:2]
            if c == "$":
                accum.append("$")
                rest = rest[2:]
            elif c == "{":
                m = _DOLLAR_KEY.match(rest)
                if m is None:
                    raise InterpolationSyntaxError(option, section, f"bad interpolation variable reference {rest!r}")
                path = m.group(1).split(":")
                rest = rest[m.end():]
                sect = section
                opt = option
                v: str | None = None
                found = False
                if len(path) == 1:
                    opt = parser.optionxform(path[0])
                    for mapping in maps:
                        if opt in mapping:
                            v = mapping[opt]
                            found = True
                            break
                elif len(path) == 2:
                    sect = path[0]
                    opt = parser.optionxform(path[1])
                    if parser.has_section(sect) or sect == parser.default_section:
                        for mapping in parser._maps(sect, None):
                            if parser.optionxform(opt) in mapping:
                                v = mapping[parser.optionxform(opt)]
                                found = True
                                break
                else:
                    raise InterpolationSyntaxError(option, section, f"More than one ':' found: {rest!r}")
                if not found:
                    raise InterpolationMissingOptionError(option, section, rawval, ":".join(path))
                if v is None:
                    continue
                if "$" in v:
                    self._interpolate_some(parser, opt, accum, v, sect, [parser._merged(sect)], depth + 1)
                else:
                    accum.append(v)
            else:
                raise InterpolationSyntaxError(option, section,
                                               f"'$' must be followed by '$' or '{{', found: {rest!r}")


class _Unset(Interpolation):
    """the interpolation= of a parser that was not given one"""


_GIVEN_NONE = _Unset()


# -- the parsers ---------------------------------------------------------------------------------------

_SECT = r"""
    \[                                 # [
    (?P<header>.+)                     # very permissive!
    \]                                 # ]
    """


def _option_pattern(delim: str, no_value: bool) -> str:
    head = (r"(?P<option>(?:(?!" + delim + r")\S)*(?:\s+(?:(?!" + delim + r")\S)+)*)")
    if no_value:
        return head + r"\s*(?:(?P<vi>" + delim + r")\s*(?P<value>.*))?$"
    return head + r"\s*(?P<vi>" + delim + r")\s*(?P<value>.*)$"


_NONSPACE = re.compile(r"\S")


class SectionProxy:
    """A proxy for a single section from a parser."""

    def __init__(self, parser: "RawConfigParser", name: str) -> None:
        self._parser = parser
        self._name = name

    def __repr__(self) -> str:
        return f"<Section: {self._name}>"

    def __getitem__(self, key: str) -> str:
        if not self._parser.has_option(self._name, key):
            raise KeyError(key)
        return self._parser.get(self._name, key)

    def __setitem__(self, key: str, value: str) -> None:
        self._parser.set(self._name, key, value)

    def __delitem__(self, key: str) -> None:
        if not (self._parser.has_option(self._name, key) and self._parser.remove_option(self._name, key)):
            raise KeyError(key)

    def __contains__(self, key: str) -> bool:
        return self._parser.has_option(self._name, key)

    def _options(self) -> list[str]:
        if self._name != self._parser.default_section:
            return self._parser.options(self._name)
        return list(self._parser.defaults())

    def __len__(self) -> int:
        return len(self._options())

    def __iter__(self) -> Iterator[str]:
        for option in self._options():
            yield option

    def keys(self) -> Iterator[str]:
        for option in self._options():
            yield option

    def values(self) -> Iterator[str]:
        for option in self._options():
            yield self[option]

    def items(self) -> Iterator[tuple[str, str]]:
        for option in self._options():
            yield (option, self[option])

    @property
    def parser(self) -> "RawConfigParser":
        return self._parser

    @property
    def name(self) -> str:
        return self._name

    @overload
    def get(self, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> str | None: ...
    @overload
    def get(self, option: str, fallback: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> str: ...
    @overload
    def get(self, option: str, fallback: str | None, *, raw: bool = False, vars: dict[str, str] | None = None) -> str | None: ...
    @overload
    def get(self, option: str, fallback: Any, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any: ...
    def get(self, option: str, fallback: Any = None, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any:
        """An option's value, fallback (None) where there is none."""
        value = self._parser.get(self._name, option, raw=raw, vars=vars, fallback=None)
        if value is None:
            return fallback
        return value

    @overload
    def getint(self, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> int | None: ...
    @overload
    def getint(self, option: str, fallback: int, *, raw: bool = False, vars: dict[str, str] | None = None) -> int: ...
    @overload
    def getint(self, option: str, fallback: int | None, *, raw: bool = False, vars: dict[str, str] | None = None) -> int | None: ...
    @overload
    def getint(self, option: str, fallback: Any, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any: ...
    def getint(self, option: str, fallback: Any = None, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any:
        value = self._parser.get(self._name, option, raw=raw, vars=vars, fallback=None)
        if value is None:
            return fallback
        return int(value)

    @overload
    def getfloat(self, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> float | None: ...
    @overload
    def getfloat(self, option: str, fallback: float, *, raw: bool = False, vars: dict[str, str] | None = None) -> float: ...
    @overload
    def getfloat(self, option: str, fallback: float | None, *, raw: bool = False, vars: dict[str, str] | None = None) -> float | None: ...
    @overload
    def getfloat(self, option: str, fallback: Any, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any: ...
    def getfloat(self, option: str, fallback: Any = None, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any:
        value = self._parser.get(self._name, option, raw=raw, vars=vars, fallback=None)
        if value is None:
            return fallback
        return float(value)

    @overload
    def getboolean(self, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> bool | None: ...
    @overload
    def getboolean(self, option: str, fallback: bool, *, raw: bool = False, vars: dict[str, str] | None = None) -> bool: ...
    @overload
    def getboolean(self, option: str, fallback: bool | None, *, raw: bool = False, vars: dict[str, str] | None = None) -> bool | None: ...
    @overload
    def getboolean(self, option: str, fallback: Any, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any: ...
    def getboolean(self, option: str, fallback: Any = None, *, raw: bool = False, vars: dict[str, str] | None = None) -> Any:
        value = self._parser.get(self._name, option, raw=raw, vars=vars, fallback=None)
        if value is None:
            return fallback
        return self._parser._convert_to_boolean(value)


# (the interpolation= of a parser of dynamic code that was given none: stdlib/_dyn_configparser.py)
def _snk_not_given() -> Interpolation:
    return _GIVEN_NONE


def _snk_texts(texts: list[str]) -> tuple[str, ...]:
    return tuple(texts)


class RawConfigParser:
    """ConfigParser that does not do interpolation."""

    def __init__(self, defaults: dict[str, str] | None = None, allow_no_value: bool = False, *,
                 delimiters: tuple[str, ...] = ("=", ":"), comment_prefixes: tuple[str, ...] = ("#", ";"),
                 inline_comment_prefixes: tuple[str, ...] = (), strict: bool = True,
                 empty_lines_in_values: bool = True, default_section: str = DEFAULTSECT,
                 interpolation: Interpolation | None = _GIVEN_NONE) -> None:
        self.BOOLEAN_STATES: dict[str, bool] = {"1": True, "yes": True, "true": True, "on": True,
                                                "0": False, "no": False, "false": False, "off": False}
        self._sections: dict[str, dict[str, str | None]] = {}
        self._defaults: dict[str, str | None] = {}
        self._delimiters = [d for d in delimiters]
        delim = "=|:"
        if self._delimiters != ["=", ":"]:
            delim = "|".join([re.escape(d) for d in self._delimiters])
        self._optcre = re.compile(_option_pattern(delim, allow_no_value))
        self.SECTCRE = re.compile(_SECT, re.VERBOSE)
        patterns: list[str] = []
        for prefix in comment_prefixes:
            patterns.append(r"^(" + re.escape(prefix) + r").*")
        for prefix in inline_comment_prefixes:
            patterns.append(r"(^|\s)(" + re.escape(prefix) + r".*)")
        self._comments = re.compile("|".join(patterns))
        self._strict = strict
        self._allow_no_value = allow_no_value
        self._empty_lines_in_values = empty_lines_in_values
        self.default_section = default_section
        self._proxies: dict[str, SectionProxy] = {}
        self._interpolation = Interpolation()
        self._interpolation = self._chosen(interpolation)
        self._proxies[default_section] = SectionProxy(self, default_section)
        if defaults is not None:
            self._read_defaults(defaults)

    def optionxform(self, optionstr: str) -> str:
        """What an option's name is kept as: override it (str to keep the case) in a subclass."""
        return optionstr.lower()

    def _default_interpolation(self) -> Interpolation:
        return Interpolation()

    def _chosen(self, given: Interpolation | None) -> Interpolation:
        if given is None:
            return Interpolation()
        if isinstance(given, _Unset):
            return self._default_interpolation()
        return given

    def _read_defaults(self, defaults: dict[str, str]) -> None:
        for key, value in defaults.items():
            self._defaults[self.optionxform(key)] = value

    def defaults(self) -> dict[str, str | None]:
        return self._defaults

    def sections(self) -> list[str]:
        """Return a list of section names, excluding [DEFAULT]"""
        return list(self._sections)

    def add_section(self, section: str) -> None:
        """Create a new section in the configuration."""
        if section == self.default_section:
            raise ValueError(f"Invalid section name: {section!r}")
        if section in self._sections:
            raise DuplicateSectionError(section)
        self._sections[section] = {}
        self._proxies[section] = SectionProxy(self, section)

    def has_section(self, section: str) -> bool:
        return section in self._sections

    def options(self, section: str) -> list[str]:
        """Return a list of option names for the given section name."""
        if section not in self._sections:
            raise NoSectionError(section)
        opts = dict(self._sections[section])
        opts.update(self._defaults)
        return list(opts)

    def read(self, filenames: str | list[str], encoding: str | None = None) -> list[str]:
        """Read and parse a filename or a list of them. Files that cannot be opened are ignored."""
        names = [filenames] if isinstance(filenames, str) else filenames
        read_ok: list[str] = []
        for filename in names:
            try:
                with open(filename, encoding=encoding) as fp:
                    self._read(list(fp), filename)
            except OSError:
                continue
            read_ok.append(filename)
        return read_ok

    def read_file(self, f: TextIO | list[str], source: str | None = None) -> None:
        """Like read() but of an open text file, or of its lines."""
        lines: list[str] = []
        if isinstance(f, list):
            lines = f
        else:
            lines = list(f)
        self._read(lines, "<???>" if source is None else source)

    def read_string(self, string: str, source: str = "<string>") -> None:
        """Read configuration from a given string."""
        lines = [line + "\n" for line in string.split("\n")]
        last = lines.pop()[:-1]
        if last:
            lines.append(last)
        self._read(lines, source)

    def read_dict(self, dictionary: dict[str, dict[str, str]], source: str = "<dict>") -> None:
        """Read configuration from a dictionary."""
        given: dict[str, dict[str, str | None]] = {}
        for section, keys in dictionary.items():
            texts: dict[str, str | None] = {}
            for name, value in keys.items():
                texts[name] = value
            given[section] = texts
        self._snk_read_texts(given, source)

    # (a value of dynamic code may be None: stdlib/_dyn_configparser.py)
    def _snk_read_texts(self, dictionary: dict[str, dict[str, str | None]], source: str) -> None:
        sections_added: set[str] = set()
        added: set[tuple[str, str]] = set()
        for section, keys in dictionary.items():
            try:
                self.add_section(section)
            except DuplicateSectionError:
                if self._strict and section in sections_added:
                    raise
            except ValueError:
                if self._strict and section in sections_added:
                    raise
            sections_added.add(section)
            for name, value in keys.items():
                key = self.optionxform(name)
                if self._strict and (section, key) in added:
                    raise DuplicateOptionError(section, key, source)
                added.add((section, key))
                self.set(section, key, value)

    def _maps(self, section: str, vars: dict[str, str] | None) -> "list[dict[str, str | None]]":
        """the dicts an option of the section is looked up in: vars, the section, the defaults"""
        found: dict[str, str | None] = {}
        if section in self._sections:
            found = self._sections[section]
        elif section != self.default_section:
            raise NoSectionError(section)
        maps: list[dict[str, str | None]] = []
        if vars is not None:
            given: dict[str, str | None] = {}
            for key, value in vars.items():
                given[self.optionxform(key)] = value
            maps.append(given)
        maps.append(found)
        maps.append(self._defaults)
        return maps

    def _merged(self, section: str) -> "dict[str, str | None]":
        merged = dict(self._defaults)
        if section in self._sections:
            merged.update(self._sections[section])
        return merged

    def _raw(self, section: str, option: str, fallback: str) -> str:
        """get(section, option, raw=True, fallback=fallback)"""
        if section != self.default_section and section not in self._sections:
            return fallback
        name = self.optionxform(option)
        for mapping in self._maps(section, None):
            if name in mapping:
                value = mapping[name]
                return fallback if value is None else value
        return fallback

    @overload
    def get(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> str: ...
    @overload
    def get(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
            fallback: str) -> str: ...
    @overload
    def get(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
            fallback: str | None) -> str | None: ...
    @overload
    def get(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
            fallback: Any) -> Any: ...
    def get(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
            fallback: Any = _UNSET) -> Any:
        """Get an option value for a given section."""
        if not isinstance(fallback, _NotGiven) and self._missing(section, option, vars):
            return fallback
        return self._value(section, option, raw, vars)

    def _value(self, section: str, option: str, raw: bool, vars: dict[str, str] | None) -> str:
        """get() without a fallback"""
        if section != self.default_section and section not in self._sections:
            raise NoSectionError(section)
        maps = self._maps(section, vars)
        name = self.optionxform(option)
        for mapping in maps:
            if name in mapping:
                value = mapping[name]
                if value is None:
                    raise TypeError(f"option {name!r} in section {section!r} has no value")
                if raw:
                    return value
                return self._interpolation.before_get(self, section, name, value, maps)
        raise NoOptionError(name, section)

    @overload
    def getint(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> int: ...
    @overload
    def getint(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
               fallback: int) -> int: ...
    @overload
    def getint(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
               fallback: int | None) -> int | None: ...
    @overload
    def getint(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
               fallback: Any) -> Any: ...
    def getint(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
               fallback: Any = _UNSET) -> Any:
        if not isinstance(fallback, _NotGiven) and self._missing(section, option, vars):
            return fallback
        return int(self._value(section, option, raw, vars))

    def _missing(self, section: str, option: str, vars: dict[str, str] | None) -> bool:
        if section != self.default_section and section not in self._sections:
            return True
        name = self.optionxform(option)
        for mapping in self._maps(section, vars):
            if name in mapping:
                return False
        return True

    @overload
    def getfloat(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> float: ...
    @overload
    def getfloat(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                 fallback: float) -> float: ...
    @overload
    def getfloat(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                 fallback: float | None) -> float | None: ...
    @overload
    def getfloat(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                 fallback: Any) -> Any: ...
    def getfloat(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                 fallback: Any = _UNSET) -> Any:
        if not isinstance(fallback, _NotGiven) and self._missing(section, option, vars):
            return fallback
        return float(self._value(section, option, raw, vars))

    @overload
    def getboolean(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None) -> bool: ...
    @overload
    def getboolean(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                   fallback: bool) -> bool: ...
    @overload
    def getboolean(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                   fallback: bool | None) -> bool | None: ...
    @overload
    def getboolean(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                   fallback: Any) -> Any: ...
    def getboolean(self, section: str, option: str, *, raw: bool = False, vars: dict[str, str] | None = None,
                   fallback: Any = _UNSET) -> Any:
        if not isinstance(fallback, _NotGiven) and self._missing(section, option, vars):
            return fallback
        return self._convert_to_boolean(self._value(section, option, raw, vars))

    def items(self, section: str, raw: bool = False, vars: dict[str, str] | None = None) -> list[tuple[str, str]]:
        """Return a list of (name, value) tuples for each option in a section."""
        if section != self.default_section and section not in self._sections:
            raise NoSectionError(section)
        d = self._merged(section)
        orig_keys = list(d)
        if vars is not None:
            for key, value in vars.items():
                d[self.optionxform(key)] = value
        pairs: list[tuple[str, str]] = []
        for option in orig_keys:
            found = d[option]
            if found is None:
                raise TypeError(f"option {option!r} in section {section!r} has no value")
            if not raw:
                found = self._interpolation.before_get(self, section, option, found, [d])
            pairs.append((option, found))
        return pairs

    def popitem(self) -> tuple[str, SectionProxy]:
        """Remove a section from the parser and return it as a (section_name, section_proxy) tuple."""
        for key in self.sections():
            value = self[key]
            del self[key]
            return (key, value)
        raise KeyError()

    def has_option(self, section: str | None, option: str) -> bool:
        """Check for the existence of a given option in a given section."""
        if section is None or not section or section == self.default_section:
            return self.optionxform(option) in self._defaults
        if section not in self._sections:
            return False
        name = self.optionxform(option)
        return name in self._sections[section] or name in self._defaults

    def set(self, section: str | None, option: str, value: str | None = None) -> None:
        """Set an option."""
        if value is not None and value:
            value = self._interpolation.before_set(self, "" if section is None else section, option, value)
        if section is None or not section or section == self.default_section:
            self._defaults[self.optionxform(option)] = value
            return
        if section not in self._sections:
            raise NoSectionError(section)
        self._sections[section][self.optionxform(option)] = value

    def write(self, fp: TextIO, space_around_delimiters: bool = True) -> None:
        """Write an .ini-format representation of the configuration state."""
        d = self._delimiters[0]
        if space_around_delimiters:
            d = f" {d} "
        if self._defaults:
            self._write_section(fp, self.default_section, self._defaults, d)
        for section, options in self._sections.items():
            self._write_section(fp, section, options, d)

    def _write_section(self, fp: TextIO, section_name: str, options: "dict[str, str | None]", delimiter: str) -> None:
        fp.write(f"[{section_name}]\n")
        for key, value in options.items():
            self._validate_key_contents(key)
            text = ""
            if value is not None:
                text = delimiter + self._interpolation.before_write(self, section_name, key, value).replace("\n", "\n\t")
            elif not self._allow_no_value:
                text = delimiter + "None"
            fp.write(f"{key}{text}\n")
        fp.write("\n")

    def remove_option(self, section: str, option: str) -> bool:
        """Remove an option."""
        sectdict = self._defaults
        if section and section != self.default_section:
            if section not in self._sections:
                raise NoSectionError(section)
            sectdict = self._sections[section]
        name = self.optionxform(option)
        existed = name in sectdict
        if existed:
            del sectdict[name]
        return existed

    def remove_section(self, section: str) -> bool:
        """Remove a file section."""
        existed = section in self._sections
        if existed:
            del self._sections[section]
            del self._proxies[section]
        return existed

    def __getitem__(self, key: str) -> SectionProxy:
        if key != self.default_section and not self.has_section(key):
            raise KeyError(key)
        return self._proxies[key]

    def __setitem__(self, key: str, value: dict[str, str]) -> None:
        if key == self.default_section:
            self._defaults.clear()
        elif key in self._sections:
            self._sections[key].clear()
        self.read_dict({key: value})

    def __delitem__(self, key: str) -> None:
        if key == self.default_section:
            raise ValueError("Cannot remove the default section.")
        if not self.has_section(key):
            raise KeyError(key)
        self.remove_section(key)

    def __contains__(self, key: str) -> bool:
        return key == self.default_section or self.has_section(key)

    def __len__(self) -> int:
        return len(self._sections) + 1  # the default section

    def __iter__(self) -> Iterator[str]:
        yield self.default_section
        for name in self._sections:
            yield name

    def keys(self) -> Iterator[str]:
        for name in self:
            yield name

    def values(self) -> Iterator[SectionProxy]:
        for name in self:
            yield self[name]

    def _read(self, lines: list[str], fpname: str) -> None:
        """Parse a sectioned configuration file."""
        parsed: dict[str, dict[str, list[str]]] = {}  # the lines of each value read, to be joined
        try:
            errors = self._read_inner(lines, fpname, parsed)
            if errors:
                first = errors[0]
                raise first.combine(errors[1:])
        finally:
            self._join_multiline_values(parsed)

    def _read_inner(self, lines: list[str], fpname: str,
                    parsed: dict[str, dict[str, list[str]]]) -> list[ParsingError]:
        elements_added: set[tuple[str, str]] = set()
        sections_added: set[str] = set()
        errors: list[ParsingError] = []
        sectname: str | None = None
        optname = ""
        indent_level = 0
        lineno = 0
        for line in lines:
            lineno += 1
            trimmed = line.strip()
            clean = self._comments.sub("", trimmed).rstrip()
            if not clean:
                if self._empty_lines_in_values:
                    if trimmed == clean and sectname is not None and optname:
                        values = parsed.get(sectname)
                        if values is not None and optname in values:
                            values[optname].append("")  # newlines added at join
                else:
                    indent_level = _MAXSIZE
                continue
            first = _NONSPACE.search(line)
            cur_indent = first.start() if first is not None else 0
            if sectname is not None and optname and cur_indent > indent_level:
                values = parsed.get(sectname)
                if values is None or optname not in values:
                    raise MultilineContinuationError(fpname, lineno, line)
                values[optname].append(clean)
                continue
            indent_level = cur_indent
            header = self.SECTCRE.match(clean)
            if header is None and sectname is None:
                raise MissingSectionHeaderError(fpname, lineno, line)
            if header is not None:
                found = header.group("header")
                sectname = "" if found is None else found
                if sectname in self._sections:
                    if self._strict and sectname in sections_added:
                        raise DuplicateSectionError(sectname, fpname, lineno)
                    sections_added.add(sectname)
                elif sectname != self.default_section:
                    self._sections[sectname] = {}
                    self._proxies[sectname] = SectionProxy(self, sectname)
                    sections_added.add(sectname)
                optname = ""
                continue
            section = "" if sectname is None else sectname
            mo = self._optcre.match(clean)
            if mo is None:
                errors.append(ParsingError(fpname, lineno, line))
                continue
            name = mo.group("option")
            optval = mo.group("value")
            if not name:
                errors.append(ParsingError(fpname, lineno, line))
            optname = self.optionxform("" if name is None else name.rstrip())
            if self._strict and (section, optname) in elements_added:
                raise DuplicateOptionError(section, optname, fpname, lineno)
            elements_added.add((section, optname))
            store = self._defaults if section == self.default_section else self._sections[section]
            if optval is not None:
                store[optname] = ""
                if section not in parsed:
                    parsed[section] = {}
                parsed[section][optname] = [optval.strip()]
            else:
                store[optname] = None
                if section in parsed and optname in parsed[section]:
                    del parsed[section][optname]
        return errors

    def _join_multiline_values(self, parsed: dict[str, dict[str, list[str]]]) -> None:
        for section, options in parsed.items():
            store = self._defaults if section == self.default_section else self._sections[section]
            for name, lines in options.items():
                value = "\n".join(lines).rstrip()
                store[name] = self._interpolation.before_read(self, section, name, value)

    def _convert_to_boolean(self, value: str) -> bool:
        """Return a boolean value translating from other types if necessary."""
        if value.lower() not in self.BOOLEAN_STATES:
            raise ValueError("Not a boolean: " + value)
        return self.BOOLEAN_STATES[value.lower()]

    def _validate_key_contents(self, key: str) -> None:
        if self.SECTCRE.match(key) is not None:
            raise InvalidWriteError(f"Cannot write key {key}; begins with section pattern")
        for delim in self._delimiters:
            if delim in key:
                raise InvalidWriteError(f"Cannot write key {key}; contains delimiter {delim}")


class ConfigParser(RawConfigParser):
    """ConfigParser implementing interpolation."""

    def _default_interpolation(self) -> Interpolation:
        return BasicInterpolation()

    def _read_defaults(self, defaults: dict[str, str]) -> None:
        held = self._interpolation
        self._interpolation = Interpolation()
        try:
            self.read_dict({self.default_section: defaults})
        finally:
            self._interpolation = held
