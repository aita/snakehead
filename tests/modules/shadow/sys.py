"""Beside shadow.py: CPython's sys is built in (in sys.modules from startup), so a file named
sys.py never stands for `import sys`; Snakehead ignores it too, without an error."""

stderr: int = 0
