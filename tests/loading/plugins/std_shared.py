import datetime
import json
from decimal import Decimal

import std_api

day = std_api.born()
print(isinstance(day, datetime.date), type(day) is datetime.date, day + datetime.timedelta(days=1))
print(std_api.age(datetime.date(2024, 2, 29)))
print(isinstance(std_api.price(), Decimal), std_api.price() + Decimal("0.01"), std_api.price() == Decimal("9.99"))
try:
    std_api.refuses("no")
except ValueError as e:
    print(e, str(e), repr(e), f"{e}")
try:
    json.loads("{")
except json.JSONDecodeError as e:
    print(e, e.lineno, e.colno, isinstance(e, ValueError))
print(std_api.Refused("made here"))
