# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""subprocess for dynamic code (compiler/ocaml/src/syntax/twins.ml), which has no type to choose an overload by, and gives a command as
a tuple too: Popen and CompletedProcess are generic in typed code. run() and CompletedProcess are CPython 3.14's Lib/subprocess.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement (stdlib/LICENSE-CPYTHON in
this repository).
"""

import os
import subprocess
from subprocess import PIPE, SubprocessError, TimeoutExpired, _snk_given_bytes, _snk_given_expired, _snk_given_failed, _snk_given_text


def _path(x):
    return x if x is None else os.fsdecode(os.fspath(x))


def _command(args, shell=False):
    if isinstance(args, (str, bytes)):
        return os.fsdecode(args)
    if hasattr(args, "__fspath__"):
        if shell:
            raise TypeError("path-like args is not allowed when shell is true")
        return os.fspath(args)
    return [os.fsdecode(os.fspath(a)) for a in args]


class Popen:
    """Execute a child program in a new process."""

    def __init__(self, args, bufsize=-1, executable=None, stdin=None, stdout=None, stderr=None, preexec_fn=None, close_fds=True,
                 shell=False, cwd=None, env=None, universal_newlines=None, startupinfo=None, creationflags=0, restore_signals=True,
                 start_new_session=False, pass_fds=(), *, user=None, group=None, extra_groups=None, encoding=None, errors=None,
                 text=None, umask=-1, pipesize=-1, process_group=None):
        for name, value in [("preexec_fn", preexec_fn), ("startupinfo", startupinfo), ("user", user), ("group", group), ("extra_groups", extra_groups)]:
            if value is not None:
                raise TypeError(f"Popen({name}=...) is not supported by Snakehead yet")
        if stdout is not None and stdout == subprocess.STDOUT:
            raise ValueError("STDOUT can only be used for stderr")
        if creationflags != 0 and os.name != "nt":
            raise ValueError("creationflags is only supported on Windows platforms")
        if text is not None and universal_newlines is not None and bool(universal_newlines) != bool(text):
            raise SubprocessError("Cannot disambiguate when both text and universal_newlines are supplied but different. Pass one or the other.")
        self.args = args
        self.text_mode = bool(encoding or errors or text or universal_newlines)
        given = None if env is None else {os.fsdecode(k): os.fsdecode(v) for k, v in dict(env).items()}
        if self.text_mode:
            self._snk_process = _snk_given_text(_command(args, shell), bufsize, _path(executable), stdin, stdout, stderr, close_fds, shell, _path(cwd), given, restore_signals,
                                         start_new_session, list(pass_fds), umask, process_group, encoding, errors)
        else:
            self._snk_process = _snk_given_bytes(_command(args, shell), bufsize, _path(executable), stdin, stdout, stderr, close_fds, shell, _path(cwd), given, restore_signals,
                                          start_new_session, list(pass_fds), umask, process_group)
        self.stdin = self._snk_process.stdin
        self.stdout = self._snk_process.stdout
        self.stderr = self._snk_process.stderr
        self.pid = self._snk_process.pid

    @property
    def returncode(self):
        return self._snk_process.returncode

    def __repr__(self):
        shown = f"<Popen: returncode: {self.returncode} args: {self.args!r}>"
        return shown if len(shown) <= 80 else shown[:76] + "...>"

    def __enter__(self):
        return self

    def __exit__(self, exc_type, value, traceback):
        if self.stdout:
            self.stdout.close()
        if self.stderr:
            self.stderr.close()
        try:
            if self.stdin:
                self.stdin.close()
        finally:
            self.wait()

    def poll(self):
        """Check if child process has terminated. Set and return returncode attribute."""
        return self._snk_process.poll()

    def wait(self, timeout=None):
        """Wait for child process to terminate; returns self.returncode."""
        try:
            return self._snk_process.wait(timeout)
        except TimeoutExpired as e:
            _snk_given_expired(e, self.args, str(self.args))
            raise

    def communicate(self, input=None, timeout=None):
        """Interact with process: Send data to stdin and close it. Read data from stdout and stderr, until end-of-file is reached.
        Wait for process to terminate."""
        try:
            out, err = self._snk_process.communicate(input, timeout)
        except TimeoutExpired as e:
            _snk_given_expired(e, self.args, str(self.args))
            raise
        return (None if self.stdout is None else out, None if self.stderr is None else err)

    def send_signal(self, sig):
        """Send a signal to the process."""
        self._snk_process.send_signal(sig)

    def terminate(self):
        """Terminate the process with SIGTERM"""
        self._snk_process.terminate()

    def kill(self):
        """Kill the process with SIGKILL"""
        self._snk_process.kill()


class CompletedProcess:
    """A process that has finished running."""

    def __init__(self, args, returncode, stdout=None, stderr=None):
        self.args = args
        self.returncode = returncode
        self.stdout = stdout
        self.stderr = stderr

    def __repr__(self):
        args = ["args={!r}".format(self.args), "returncode={!r}".format(self.returncode)]
        if self.stdout is not None:
            args.append("stdout={!r}".format(self.stdout))
        if self.stderr is not None:
            args.append("stderr={!r}".format(self.stderr))
        return "CompletedProcess({})".format(", ".join(args))

    def check_returncode(self):
        """Raise CalledProcessError if the exit code is non-zero."""
        if self.returncode:
            raise _snk_given_failed(self.returncode, _command(self.args), self.stdout, self.stderr, self.args, str(self.args))


def run(args, bufsize=-1, executable=None, stdin=None, stdout=None, stderr=None, preexec_fn=None, close_fds=True,
                   shell=False, cwd=None, env=None, universal_newlines=None, startupinfo=None, creationflags=0, restore_signals=True,
                   start_new_session=False, pass_fds=(), *, input=None, capture_output=False, timeout=None, check=False, user=None,
                   group=None, extra_groups=None, encoding=None, errors=None, text=None, umask=-1, pipesize=-1, process_group=None):
    """Run command with arguments and return a CompletedProcess instance."""
    if input is not None:
        if stdin is not None:
            raise ValueError("stdin and input arguments may not both be used.")
        stdin = PIPE
    if capture_output:
        if stdout is not None or stderr is not None:
            raise ValueError("stdout and stderr arguments may not be used with capture_output.")
        stdout = PIPE
        stderr = PIPE
    with Popen(args, bufsize, executable, stdin, stdout, stderr, preexec_fn, close_fds, shell, cwd, env, universal_newlines,
                          startupinfo, creationflags, restore_signals, start_new_session, pass_fds, user=user, group=group,
                          extra_groups=extra_groups, encoding=encoding, errors=errors, text=text, umask=umask, pipesize=pipesize,
                          process_group=process_group) as process:
        try:
            out, err = process.communicate(input, timeout)
        except TimeoutExpired:
            process.kill()
            process.wait()
            raise
        except BaseException:   # Including KeyboardInterrupt, communicate handled that.
            process.kill()
            raise
        retcode = process.poll()
        if check and retcode:
            raise _snk_given_failed(retcode, _command(args), out, err, args, str(args))
    return CompletedProcess(args, retcode, out, err)


def call(args, bufsize=-1, executable=None, stdin=None, stdout=None, stderr=None, *, timeout=None, **kwargs):
    """Run command with arguments.  Wait for command to complete or for timeout seconds, then return the returncode attribute."""
    with Popen(args, bufsize, executable, stdin, stdout, stderr, **kwargs) as p:
        try:
            return p.wait(timeout=timeout)
        except BaseException:   # Including KeyboardInterrupt, wait handled that.
            p.kill()
            raise


def check_call(args, *more, **kwargs):
    """Run command with arguments.  Wait for command to complete.  If the exit code was zero then return, otherwise raise
    CalledProcessError."""
    retcode = call(args, *more, **kwargs)
    if retcode:
        raise _snk_given_failed(retcode, _command(args), None, None, args, str(args))
    return 0


def check_output(args, *, timeout=None, **kwargs):
    """Run command with arguments and return its output."""
    for name in ("stdout", "check"):
        if name in kwargs:
            raise ValueError(f"{name} argument not allowed, it will be overridden.")
    if "input" in kwargs and kwargs["input"] is None:
        # Explicitly passing input=None was previously equivalent to passing an empty string.
        kwargs["input"] = "" if kwargs.get("universal_newlines") or kwargs.get("text") or kwargs.get("encoding") or kwargs.get("errors") else b""
    return run(args, stdout=PIPE, timeout=timeout, check=True, **kwargs).stdout
