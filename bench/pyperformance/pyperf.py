# SPDX-License-Identifier: MIT
"""What pyperformance's programs ask of pyperf, for every engine: this module stands beside a program that is not changed.

pyperf's Runner starts processes and finds out how many calls make a sample; measure.py does the first and needs no second, so
this one calls the program --values times and prints the seconds and the result of each call."""
import argparse
from time import perf_counter


class Runner:
    def __init__(self, add_cmdline_args=None):
        self.metadata = {}
        self.argparser = argparse.ArgumentParser()
        self.argparser.add_argument("--values", type=int, default=3)
        self.args = None

    def parse_args(self):
        if self.args is None:
            self.args = self.argparser.parse_args()
        return self.args

    def bench_func(self, name, func, *args):
        for _ in range(self.parse_args().values):
            began = perf_counter()
            result = func(*args)
            print("%.9f %r" % (perf_counter() - began, result))

    def bench_time_func(self, name, func, *args):
        for _ in range(self.parse_args().values):
            print("%.9f %r" % (func(1, *args), None))
