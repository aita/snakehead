# SPDX-License-Identifier: MIT
# snakehead: dynamic
class Parser:
    def parse(self, args):
        return args


def parsed(args) -> Parser:
    parser = Parser()
    parser.parse(args)


print(parsed(["--n", "3"]))
