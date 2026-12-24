# error: 4:5: this module is not there, and `except ... as e`

try:
    import not_there
except ImportError as e:
    print(e)
