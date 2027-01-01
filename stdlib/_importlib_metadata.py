# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""importlib.metadata: what the packages installed beside the program say of themselves.

Adapted from CPython 3.14's Lib/importlib/metadata. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).

A package's directory NAME-VERSION.dist-info (or .egg-info) is looked for while the program runs, as in CPython, but not on sys.path: in the
directories where the modules that import importlib.metadata were found, the program's own and a library's. Not in zip files, and no finder but
this one is asked."""

import os
import pathlib
import textwrap

import _dyn_re as re
from _dyn_functools import reduce

__all__ = ["Distribution", "PackageNotFoundError", "distribution", "distributions", "entry_points", "files", "metadata", "packages_distributions",
           "requires", "version", "EntryPoint", "EntryPoints", "PackageMetadata", "PackagePath", "PathDistribution", "FileHash", "_load_by", "_found_at"]


class PackageNotFoundError(ModuleNotFoundError):
    """The package was not found."""

    def __str__(self):
        return f"No package metadata was found for {self.name}"

    @property
    def name(self):
        return self.args[0]


_import_module = None


def _load_by(import_module):
    """What EntryPoint.load() finds a module by: a module that calls a load() gives it (compiler/ocaml/src/syntax/std_names.ml)."""
    global _import_module
    _import_module = import_module


_entry = re.compile(r"(?P<module>[\w.]+)\s*(:\s*(?P<attr>[\w.]+)\s*)?((?P<extras>\[.*\])\s*)?$")


class EntryPoint:
    """An entry point as defined by Python packaging conventions.

    See `the packaging docs on entry points
    <https://packaging.python.org/specifications/entry-points/>`_
    for more information."""

    def __init__(self, name, value, group):
        self.name = name
        self.value = value
        self.group = group
        self.dist = None

    def load(self):
        """Load the entry point from its definition. If only a module
        is indicated by the value, return that module. Otherwise,
        return the named object.
        """
        match = _entry.match(self.value)
        attrs = [a for a in (match.group("attr") or "").split(".") if a]
        if _import_module is None:
            raise TypeError("EntryPoint.load() is not supported by Snakehead where no module that imports importlib.metadata says load()")
        return reduce(getattr, attrs, _import_module(match.group("module")))

    def _snk_part(self, name):
        match = _entry.match(self.value)
        assert match is not None
        return match.group(name)

    @property
    def module(self):
        return self._snk_part("module")

    @property
    def attr(self):
        return self._snk_part("attr")

    @property
    def extras(self):
        return re.findall(r"\w+", self._snk_part("extras") or "")

    def _snk_for(self, dist):
        self.dist = dist
        return self

    def matches(self, **params):
        """EntryPoint matches the given parameters."""
        return all(getattr(self, param) == value for param, value in params.items())

    def _snk_key(self):
        return self.name, self.value, self.group

    def __lt__(self, other):
        return self._snk_key() < other._snk_key()

    def __eq__(self, other):
        return self._snk_key() == other._snk_key()

    def __repr__(self):
        return f"EntryPoint(name={self.name!r}, value={self.value!r}, group={self.group!r})"

    def __hash__(self):
        return hash(self._snk_key())


class EntryPoints:
    """An immutable collection of selectable EntryPoint objects."""

    def __init__(self, entries=()):
        self._snk_entries = tuple(entries)

    def __iter__(self):
        return iter(self._snk_entries)

    def __len__(self):
        return len(self._snk_entries)

    def __contains__(self, entry):
        return entry in self._snk_entries

    def __eq__(self, other):
        return isinstance(other, EntryPoints) and self._snk_entries == other._snk_entries or self._snk_entries == other

    def __hash__(self):
        return hash(self._snk_entries)

    def __getitem__(self, name):
        """Get the EntryPoint in self matching name."""
        for ep in self.select(name=name):
            return ep
        raise KeyError(name)

    def __repr__(self):
        return "%s(%r)" % (type(self).__name__, self._snk_entries)

    def select(self, **params):
        """Select entry points from self that match the
        given parameters (typically group and/or name)."""
        return EntryPoints([ep for ep in self if ep.matches(**params)])

    @property
    def names(self):
        """Return the set of all names of all entry points."""
        return {ep.name for ep in self}

    @property
    def groups(self):
        """Return the set of all groups of all entry points."""
        return {ep.group for ep in self}


def _sections(text):
    """The lines of a file in sections: each with its section's name."""
    name = None
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            name = line.strip("[]")
            continue
        yield name, line


def _entry_points_of(text, dist):
    made = []
    for group, line in _sections(text or ""):
        if group is not None:
            name, value = line.split("=", 1)
            made.append(EntryPoint(name.strip(), value.strip(), group)._snk_for(dist))
    return EntryPoints(made)


_MANY = ("classifier", "obsoletes-dist", "platform", "project-url", "provides-dist", "provides-extra", "requires-dist", "requires-external",
         "supported-platform", "dynamic")


class PackageMetadata:
    """The fields of a METADATA file, by names whose case does not count."""

    def __init__(self, text):
        self._snk_headers = []
        lines = text.splitlines(keepends=True)
        at = 0
        while at < len(lines):
            line = lines[at]
            if not line.strip("\r\n"):
                at += 1
                break
            at += 1
            if line[0] in " \t" and self._snk_headers:
                name, value = self._snk_headers[-1]
                self._snk_headers[-1] = (name, value + line)
            elif ":" in line:
                name, _, value = line.partition(":")
                self._snk_headers.append((name, value.lstrip(" \t")))
            else:
                at -= 1
                break
        self._snk_headers = [(name, _redent(value.rstrip("\r\n"))) for name, value in self._snk_headers]
        body = "".join(lines[at:])
        if body:
            self._snk_headers.append(("Description", body))

    def __len__(self):
        return len(self._snk_headers)

    def __contains__(self, name):
        return name.lower() in [k.lower() for k, _ in self._snk_headers]

    def __iter__(self):
        for name, _ in self._snk_headers:
            yield name

    def __getitem__(self, name):
        return self.get(name)

    def get(self, name, failobj=None):
        """Get a header value, or failobj."""
        for k, v in self._snk_headers:
            if k.lower() == name.lower():
                return v
        return failobj

    def get_all(self, name, failobj=None):
        """Return a list of all the values for the named field, or failobj."""
        return [v for k, v in self._snk_headers if k.lower() == name.lower()] or failobj

    def keys(self):
        """Return a list of all the message's header field names."""
        return [k for k, _ in self._snk_headers]

    def values(self):
        """Return a list of all the message's header values."""
        return [v for _, v in self._snk_headers]

    def items(self):
        """Get all the message's header fields and values."""
        return list(self._snk_headers)

    @property
    def json(self):
        """Convert PackageMetadata to a JSON-compatible format
        per PEP 0566."""
        made = {}
        for name in self:
            value = self.get_all(name) if name.lower() in _MANY else self[name]
            if name.lower() == "keywords":
                value = re.split(r"\s+", value)
            made[name.lower().replace("-", "_")] = value
        return made


def _redent(value):
    """Correct for RFC822 indentation"""
    return value if "\n" not in value else textwrap.dedent(" " * 8 + value)


class FileHash:
    def __init__(self, spec):
        self.mode, _, self.value = spec.partition("=")

    def __repr__(self):
        return f"<FileHash mode: {self.mode} value: {self.value}>"


class PackagePath:
    """A reference to a path in a package"""

    def __init__(self, name, hash, size, dist):
        self._snk_path = pathlib.PurePosixPath(name)
        self.hash = FileHash(hash) if hash else None
        self.size = int(size) if size else None
        self.dist = dist

    def __getattr__(self, name):
        return getattr(self._snk_path, name)

    def __str__(self):
        return str(self._snk_path)

    def __fspath__(self):
        return str(self._snk_path)

    def __repr__(self):
        return f"PackagePath({str(self._snk_path)!r})"

    def __eq__(self, other):
        return isinstance(other, PackagePath) and self._snk_path == other._snk_path

    def __hash__(self):
        return hash(self._snk_path)

    def read_text(self, encoding="utf-8"):
        return self.locate().read_text(encoding=encoding)

    def read_binary(self):
        return self.locate().read_bytes()

    def locate(self):
        """Return a path-like object for this path"""
        return self.dist.locate_file(self)


def _normalize(name):
    """PEP 503 normalization plus dashes as underscores."""
    return re.sub(r"[-_.]+", "-", name).lower().replace("-", "_")


def _record(line):
    """The fields of a line of RECORD, which is CSV."""
    fields = []
    at = 0
    while at <= len(line):
        if line[at:at + 1] == '"':
            value = ""
            at += 1
            while at < len(line):
                if line[at] != '"':
                    value += line[at]
                elif line[at + 1:at + 2] == '"':
                    value += '"'
                    at += 1
                else:
                    break
                at += 1
            at += 1
            end = at
        else:
            end = line.find(",", at)
            if end < 0:
                end = len(line)
            value = line[at:end]
        fields.append(value)
        at = end + 1
    return fields


class Distribution:
    """A Python distribution package, by its metadata's directory."""

    def __init__(self, path):
        self._snk_path = pathlib.Path(path)

    def read_text(self, filename):
        """Attempt to load metadata file given by the name.

        :param filename: The name of the file in the distribution info.
        :return: The text if found, otherwise None.
        """
        try:
            return (self._snk_path / filename).read_text(encoding="utf-8")
        except (FileNotFoundError, IsADirectoryError, NotADirectoryError, PermissionError):
            return None

    def locate_file(self, path):
        """Given a path to a file in this distribution, return a path to it."""
        return self._snk_path.parent / str(path)

    @classmethod
    def from_name(cls, name):
        """Return the Distribution for the given package name.

        :raises PackageNotFoundError: When the named package's distribution
            metadata cannot be found.
        :raises ValueError: When an invalid value is supplied for name.
        """
        if not name:
            raise ValueError("A distribution name is required.")
        for dist in cls.discover(name=name):
            return dist
        raise PackageNotFoundError(name)

    @classmethod
    def discover(cls, *, name=None, path=None):
        """Return an iterable of Distribution objects for all packages."""
        wanted = None if name is None else _normalize(name)
        for root in _roots if path is None else path:
            try:
                children = os.listdir(root or ".")
            except OSError:
                continue
            for child in children:
                low = child.lower()
                if low.endswith((".dist-info", ".egg-info")) and (wanted is None or _normalize(low.rpartition(".")[0].partition("-")[0]) == wanted):
                    yield cls(pathlib.Path(root, child))

    @staticmethod
    def at(path):
        """Return a Distribution for the indicated metadata path."""
        return Distribution(path)

    @property
    def metadata(self):
        """Return the parsed metadata for this Distribution."""
        text = self.read_text("METADATA") or self.read_text("PKG-INFO")
        if text is None:
            try:
                text = self._snk_path.read_text(encoding="utf-8")  # (an old .egg-info that is a file)
            except OSError:
                text = ""
        return PackageMetadata(text)

    @property
    def name(self):
        """Return the 'Name' metadata for the distribution package."""
        return self.metadata["Name"]

    @property
    def _snk_normalized_name(self):
        return _normalize(self._snk_path.name.rpartition(".")[0].partition("-")[0])

    @property
    def version(self):
        """Return the 'Version' metadata for the distribution package."""
        return self.metadata["Version"]

    @property
    def entry_points(self):
        """Return EntryPoints for this distribution."""
        return _entry_points_of(self.read_text("entry_points.txt"), self)

    @property
    def files(self):
        """Files in this distribution.

        :return: List of PackagePath for this distribution or None

        Result is `None` if the metadata file that enumerates files
        (i.e. RECORD for dist-info, or SOURCES.txt for egg-info) is missing."""
        text = self.read_text("RECORD")
        if text:
            rows = [_record(line) for line in text.splitlines()]
        else:
            text = self.read_text("SOURCES.txt")
            if not text:
                return None
            rows = [[line, "", ""] for line in text.splitlines()]
        found = [PackagePath(row[0], *(row[1:] + ["", ""])[:2], self) for row in rows if row[0]]
        return [p for p in found if p.locate().exists()]

    @property
    def requires(self):
        """Generated requirements specified for this Distribution"""
        found = self.metadata.get_all("Requires-Dist")
        if found:
            return found
        text = self.read_text("requires.txt")
        if text is None:
            return found
        made = []
        for section, line in _sections(text):
            extra, _, markers = (section or "").partition(":")
            if extra and markers:
                markers = f"({markers})"
            conditions = [c for c in (markers, extra and f'extra == "{extra}"') if c]
            made.append(line + " " * ("@" in line) + ("; " + " and ".join(conditions) if conditions else ""))
        return made


PathDistribution = Distribution


_roots = []


def _found_at(file, up):
    """The directory of a module that imports importlib.metadata, `up` packages above its file: where the program's modules are found
    (compiler/ocaml/src/syntax/std_names.ml)."""
    root = os.path.dirname(os.path.abspath(file))
    for _ in range(up):
        root = os.path.dirname(root)
    if root not in _roots:
        _roots.append(root)


def distribution(distribution_name):
    """Get the ``Distribution`` instance for the named package."""
    return Distribution.from_name(distribution_name)


def distributions(**kwargs):
    """Get all ``Distribution`` instances in the current environment."""
    return Distribution.discover(**kwargs)


def metadata(distribution_name):
    """Get the metadata for the named package."""
    return Distribution.from_name(distribution_name).metadata


def version(distribution_name: str) -> str:
    """Get the version string for the named package.

    :param distribution_name: The name of the distribution package to query.
    :return: The version string for the package as defined in the package's
        "Version" metadata key.
    """
    return distribution(distribution_name).version


def entry_points(**params):
    """Return EntryPoint objects for all installed packages.

    Pass selection parameters (group or name) to filter the
    result to entry points matching those properties (see
    EntryPoints.select()).
    """
    seen = set()
    found = []
    for dist in distributions():
        if dist._snk_normalized_name not in seen:
            seen.add(dist._snk_normalized_name)
            found.extend(dist.entry_points)
    return EntryPoints(found).select(**params)


def files(distribution_name):
    """Return a list of files for the named package."""
    return distribution(distribution_name).files


def requires(distribution_name):
    """Return a list of requirements for the named package."""
    return distribution(distribution_name).requires


def packages_distributions():
    """Return a mapping of top-level packages to their
    distributions."""
    found = {}
    for dist in distributions():
        names = (dist.read_text("top_level.txt") or "").split()
        if not names:
            names = []
            for path in dist.files or []:
                top = path.parts[0] if len(path.parts) > 1 else path.name.removesuffix(".py")
                if "." not in top and top not in names:
                    names.append(top)
        for name in names:
            found.setdefault(name, []).append(dist.metadata["Name"])
    return found
