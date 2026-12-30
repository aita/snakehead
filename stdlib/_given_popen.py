# SPDX-License-Identifier: MIT
"""The processes of _given_subprocess: a call's arguments, Anys there, as subprocess's classes take them."""
from __future__ import annotations

import io
from subprocess import CalledProcessError, _snk_class_Popen_bytes, _snk_class_Popen_str
from typing import Any

__all__ = ["bytes_process", "failed", "text_process"]


def _command(args: Any) -> str | list[str]:
    if isinstance(args, str):
        return args
    names: list[str] = []
    if isinstance(args, list):
        for a in args:
            if isinstance(a, str):
                names.append(a)
    return names


def _env(x: Any) -> dict[str, str] | None:
    if x is None:
        return None
    given: dict[str, str] = {}
    if isinstance(x, dict):
        for k, v in x.items():
            if isinstance(k, str) and isinstance(v, str):
                given[k] = v
    return given


def _file(x: Any) -> int | io.IOBase | None:
    if x is None:
        return None
    if isinstance(x, int):
        return x
    if isinstance(x, io.IOBase):
        return x
    raise TypeError("stdin, stdout and stderr are each PIPE, DEVNULL, STDOUT, a file descriptor, a file or None")


def bytes_process(args: Any, bufsize: int, executable: str | None, stdin: Any, stdout: Any, stderr: Any, close_fds: bool, shell: bool, cwd: str | None,
                  env: Any, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                  process_group: int | None) -> _snk_class_Popen_bytes:
    return _snk_class_Popen_bytes(_command(args), bufsize, executable, _file(stdin), _file(stdout), _file(stderr), close_fds, shell,
                                             cwd, _env(env), restore_signals, start_new_session, pass_fds, umask, process_group)


def text_process(args: Any, bufsize: int, executable: str | None, stdin: Any, stdout: Any, stderr: Any, close_fds: bool, shell: bool, cwd: str | None,
                 env: Any, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                 process_group: int | None, encoding: str | None, errors: str | None) -> _snk_class_Popen_str:
    return _snk_class_Popen_str(_command(args), bufsize, executable, _file(stdin), _file(stdout), _file(stderr), close_fds, shell,
                                           cwd, _env(env), restore_signals, start_new_session, pass_fds, umask, process_group, encoding, errors)


def _output(x: Any) -> str | bytes | None:
    if isinstance(x, str):
        return x
    if isinstance(x, bytes):
        return x
    return None


def failed(returncode: int, args: Any, stdout: Any, stderr: Any) -> CalledProcessError:
    return CalledProcessError(returncode, _command(args), _output(stdout), _output(stderr))
