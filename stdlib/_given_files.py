# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Files' functions for the modules that a program loads while it runs, as values of dynamic code: those that are overloaded in
typed code (compiler/ocaml/src/semantic/given_std.ml). NamedTemporaryFile and TemporaryFile are tempfile's (CPython 3.14, Lib/tempfile.py;
copyfileobj, copytree and rmtree are Lib/shutil.py's). Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement (stdlib/LICENSE-CPYTHON in this repository).
"""

import fnmatch
import io
import os
import shutil
import tempfile


def io_open(file, mode="r", buffering=-1, encoding=None, errors=None, newline=None, closefd=True, opener=None):
    """Open file and return a stream.  Raise OSError upon failure."""
    if opener is not None:
        raise TypeError("open(opener=...) is not supported by Snakehead yet")
    return io.open_as(file, mode, buffering, encoding, errors, newline, closefd)


def os_fdopen(fd, mode="r", buffering=-1, encoding=None, errors=None, newline=None, closefd=True):
    """Return an open file object connected to the file descriptor fd."""
    if not isinstance(fd, int):
        raise TypeError("invalid fd type (%s, expected integer)" % type(fd))
    return io.open_as(fd, mode, buffering, encoding, errors, newline, closefd)


def shutil_copyfileobj(fsrc, fdst, length=0):
    """copy data from file-like object fsrc to file-like object fdst"""
    if not length:
        length = 256 * 1024
    while buf := fsrc.read(length):
        fdst.write(buf)


def shutil_rmtree(path, ignore_errors=False, onerror=None, *, onexc=None):
    """Recursively delete a directory tree."""
    if onerror is None and onexc is None:
        shutil.rmtree(path, ignore_errors)
        return
    path = os.fspath(path)

    def failed(function, where, e):
        if ignore_errors:
            return
        if onexc is not None:
            onexc(function, where, e)
        else:
            onerror(function, where, (type(e), e, e.__traceback__))

    def removed(path):
        try:
            entries = list(os.scandir(path))
        except OSError as e:
            failed(os.scandir, path, e)
            entries = []
        for entry in entries:
            where = os.path.join(path, entry.name)
            if entry.is_dir(follow_symlinks=False):
                removed(where)
                continue
            try:
                os.unlink(where)
            except OSError as e:
                failed(os.unlink, where, e)
        try:
            os.rmdir(path)
        except OSError as e:
            failed(os.rmdir, path, e)

    if os.path.islink(path):
        try:
            raise OSError("Cannot call rmtree on a symbolic link")
        except OSError as e:
            failed(os.path.islink, path, e)
        return
    removed(path)


def shutil_ignore_patterns(*patterns):
    """Function that can be used as copytree() ignore parameter."""

    def _ignore_patterns(path, names):
        ignored_names = []
        for pattern in patterns:
            ignored_names.extend(fnmatch.filter(names, pattern))
        return set(ignored_names)

    return _ignore_patterns


def shutil_copytree(src, dst, symlinks=False, ignore=None, copy_function=None, ignore_dangling_symlinks=False, dirs_exist_ok=False):
    """Recursively copy a directory tree and return the destination directory."""
    if ignore is None and copy_function is None:
        shutil.copytree(src, dst, symlinks, None, None, ignore_dangling_symlinks, dirs_exist_ok)
        return dst
    entries = list(os.scandir(src))
    ignored_names = ignore(os.fspath(src), [x.name for x in entries]) if ignore is not None else ()
    os.makedirs(dst, exist_ok=dirs_exist_ok)
    errors = []
    for entry in entries:
        if entry.name in ignored_names:
            continue
        srcname = os.path.join(src, entry.name)
        dstname = os.path.join(dst, entry.name)
        try:
            if entry.is_symlink():
                linkto = os.readlink(srcname)
                if symlinks:
                    os.symlink(linkto, dstname)
                    shutil.copystat(srcname, dstname, follow_symlinks=False)
                    continue
                if not os.path.exists(linkto) and ignore_dangling_symlinks:
                    continue
            if entry.is_dir():
                shutil_copytree(srcname, dstname, symlinks, ignore, copy_function, ignore_dangling_symlinks, dirs_exist_ok)
            elif copy_function is None:
                shutil.copy2(srcname, dstname)
            else:
                copy_function(srcname, dstname)
        except shutil.Error as err:
            errors.append(str(err))
        except OSError as why:
            errors.append((srcname, dstname, str(why)))
    try:
        shutil.copystat(src, dst)
    except OSError as why:
        if os.name != "nt":   # (copying file access times may fail on Windows)
            errors.append((os.fspath(src), os.fspath(dst), str(why)))
    if errors:
        raise shutil.Error(str(errors))
    return dst


def _removed(path):
    try:
        os.unlink(path)
    except OSError:
        pass


def tempfile_NamedTemporaryFile(mode="w+b", buffering=-1, encoding=None, newline=None, suffix=None, prefix=None, dir=None,
                                delete=True, *, errors=None, delete_on_close=True):
    """Create and return a temporary file."""
    fd, path = tempfile.mkstemp(suffix, prefix, dir)
    raw = io.FileIO(fd, "rb+")
    try:
        if "b" in mode:
            return tempfile.NamedBinaryFile(raw, path, buffering, "+" in mode or "r" in mode, delete, delete_on_close)
        return tempfile.NamedTextFile(raw, path, mode, buffering, encoding, errors, newline, delete, delete_on_close)
    except (LookupError, ValueError):
        raw.close()
        _removed(path)
        raise


def tempfile_TemporaryFile(mode="w+b", buffering=-1, encoding=None, newline=None, suffix=None, prefix=None, dir=None, *, errors=None):
    """Create and return a temporary file."""
    if os.name == "nt":   # (an open file cannot be removed there: it is when it is closed)
        return tempfile_NamedTemporaryFile(mode, buffering, encoding, newline, suffix, prefix, dir, errors=errors)
    fd, path = tempfile.mkstemp(suffix, prefix, dir)
    os.unlink(path)
    file = io.BufferedRandom(io.FileIO(fd, "rb+"), buffering if buffering > 1 else 131072)
    if "b" in mode:
        return file
    try:
        return io.TextIOWrapper(file, encoding, errors, newline, buffering == 1)
    except (LookupError, ValueError):
        file.close()
        raise
