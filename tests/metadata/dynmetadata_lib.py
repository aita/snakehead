# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""What made_up installs: it asks for its own version when it is read."""


def version():
    from importlib.metadata import version

    return version("made-up")
