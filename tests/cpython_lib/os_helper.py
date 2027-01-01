# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What the tests of the ported modules use of CPython's test.support.os_helper."""

import os
import shutil
import tempfile

TESTFN = "@test_file"
TESTFN_NONASCII = TESTFN + "\xe6"
FS_NONASCII = "\xe6"
TESTFN_UNDECODABLE = None


class FakePath:
    def __init__(self, path: str) -> None:
        self.path = path

    def __repr__(self) -> str:
        return "<FakePath " + repr(self.path) + ">"

    def __fspath__(self) -> str:
        return self.path


def can_symlink():
    return True


def unlink(filename):
    try:
        os.unlink(filename)
    except FileNotFoundError:
        pass
    except NotADirectoryError:
        pass


def rmdir(dirname):
    try:
        os.rmdir(dirname)
    except FileNotFoundError:
        pass


def rmtree(path):
    shutil.rmtree(path, True)


def create_empty_file(filename):
    with open(filename, "wb"):
        pass


class change_cwd:
    def __init__(self, path):
        self.path = path
        self.saved = ""

    def __enter__(self):
        self.saved = os.getcwd()
        os.chdir(os.path.realpath(self.path))
        return os.getcwd()

    def __exit__(self, kind, e, tb):
        os.chdir(self.saved)
        return False


class temp_dir:
    def __init__(self, path=None):
        self.path = path

    def __enter__(self):
        if self.path is None:
            self.path = os.path.realpath(tempfile.mkdtemp())
        else:
            os.mkdir(self.path)
        return self.path

    def __exit__(self, kind, e, tb):
        shutil.rmtree(self.path, True)
        return False


class temp_cwd:
    def __init__(self, name="tempcwd"):
        self.dir = temp_dir(name)
        self.cwd = None

    def __enter__(self):
        self.cwd = change_cwd(self.dir.__enter__())
        return self.cwd.__enter__()

    def __exit__(self, kind, e, tb):
        self.cwd.__exit__(kind, e, tb)
        return self.dir.__exit__(kind, e, tb)


class EnvironmentVarGuard:
    def __init__(self):
        self.changed = {}

    def _keep(self, name):
        if name not in self.changed:
            self.changed[name] = os.environ.get(name)

    def __getitem__(self, name):
        return os.environ[name]

    def __setitem__(self, name, value):
        self._keep(name)
        os.environ[name] = value

    def __delitem__(self, name):
        self.unset(name)

    def clear(self):
        for name in list(os.environ):
            self.unset(name)

    def set(self, name, value):
        self[name] = value

    def unset(self, *names):
        for name in names:
            self._keep(name)
            if name in os.environ:
                del os.environ[name]

    def __enter__(self):
        return self

    def __exit__(self, kind, e, tb):
        for name in self.changed:
            value = self.changed[name]
            if value is None:
                if name in os.environ:
                    del os.environ[name]
            else:
                os.environ[name] = value
        return False
