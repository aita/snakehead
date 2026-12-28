# SPDX-License-Identifier: MIT
# Build everything: the compiler, and the register VM that `snakehead repl` runs (tools/build.py).

ifeq ($(OS),Windows_NT)
PYTHON ?= python
else
PYTHON ?= python3
endif

.PHONY: build

build:
	$(PYTHON) tools/build.py
