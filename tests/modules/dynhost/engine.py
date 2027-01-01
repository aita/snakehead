# SPDX-License-Identifier: MIT
# snakehead: mode=python
import host


class Engine(host.App):
    def __init__(self, name):
        self.name = name

    def build(self, size):
        self.size = size
        self.has_ticks = hasattr(host, "ticks")
        self.has_keys = hasattr(host, "keys_down")
