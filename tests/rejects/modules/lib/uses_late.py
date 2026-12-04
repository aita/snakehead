"""A module importing late_obj, which tests/rejects/modules/use_through_import.py imports first."""
from lib import late_obj

V = late_obj.P.v
