# error: 5:7: threading.local is not supported by Snakehead yet (SPEC.md 5.3): keep what is a thread's own in an object made by its function
"""A name of threading that is not there yet, with what does its work."""
import threading

own = threading.local()
