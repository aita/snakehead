"""Imports late_b before it binds LIMIT."""
import late_b

LIMIT: int = late_b.START + 1
