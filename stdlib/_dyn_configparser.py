# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""configparser's parsers for dynamic code (compiler/ocaml/src/syntax/twins.ml): the values that they are given, ints and what else,
are kept as their texts, and files are named by any iterable or a path. From CPython 3.14's Lib/configparser.py. Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement (stdlib/LICENSE-CPYTHON in this repository).
"""

import configparser
import os


_NOT_GIVEN = configparser._snk_not_given()


def _texts(keys):
    """str() of the names and the values, but for None, which stands for no value"""
    return {str(name): None if value is None else str(value) for name, value in keys.items()}


class RawConfigParser(configparser.RawConfigParser):
    """ConfigParser that does not do interpolation."""

    def __init__(self, defaults=None, allow_no_value=False, *, delimiters=("=", ":"), comment_prefixes=("#", ";"),
                 inline_comment_prefixes=None, strict=True, empty_lines_in_values=True, default_section="DEFAULT",
                 interpolation=_NOT_GIVEN):
        super().__init__(None, bool(allow_no_value), delimiters=configparser._snk_texts(list(delimiters)), comment_prefixes=configparser._snk_texts(list(comment_prefixes or ())),
                         inline_comment_prefixes=configparser._snk_texts(list(inline_comment_prefixes or ())), strict=bool(strict),
                         empty_lines_in_values=bool(empty_lines_in_values), default_section=default_section, interpolation=interpolation)
        if defaults:
            self._snk_read_texts({self.default_section: _texts(defaults)}, "<dict>")

    def read(self, filenames, encoding=None):
        """Read and parse a filename or an iterable of filenames."""
        if isinstance(filenames, (str, bytes)) or hasattr(filenames, "__fspath__"):
            filenames = [filenames]
        return super().read([os.fsdecode(os.fspath(name)) for name in filenames], encoding)

    def read_file(self, f, source=None):
        """Like read() but the argument is an iterable of lines: a file, a list of them."""
        if source is None:
            source = str(getattr(f, "name", "<???>"))
        self._read(list(f), source)

    def read_dict(self, dictionary, source="<dict>"):
        """Read configuration from a dictionary."""
        if isinstance(dictionary, configparser.RawConfigParser):
            dictionary = {section: dictionary[section] for section in dictionary}
        self._snk_read_texts({str(section): _texts(keys) for section, keys in dictionary.items()}, source)

    def __setitem__(self, key, value):
        if key in self and self[key] is value:
            return
        super().__setitem__(key, {})
        self.read_dict({key: value})


class ConfigParser(RawConfigParser):
    """ConfigParser implementing interpolation."""

    def _default_interpolation(self):
        return configparser.BasicInterpolation()

    def set(self, section, option, value=None):
        """Set an option.  Extends RawConfigParser.set by validating type and interpolation syntax on the value."""
        if value is not None and not isinstance(value, str):
            raise TypeError("option values must be strings")
        super().set(section, option, value)
