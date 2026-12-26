# SPDX-License-Identifier: MIT
# In typed code there is nothing to report: a name whose type is not found is an error without any option
import json


def double(x):
    return x * 2


data = json.loads("[1]")
print(double(2), isinstance(data, list))
