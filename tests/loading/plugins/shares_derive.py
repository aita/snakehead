# SPDX-License-Identifier: MIT
"""A class below the program's, whose methods take and give the program's lists (../shares_app.py)."""
import shares_api
from shares import held


class Mine(shares_api.Hook):
    def on(self, xs):
        self.log.append("mine")
        held.append(xs)
        return xs


def mine(log):
    return Mine(log)
