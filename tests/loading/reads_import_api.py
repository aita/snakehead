"""A module of the program whose import leads to a loaded module, which calls it before its variable has a value."""
def val():
    return V


import reads_import_mid

V: int = 3
