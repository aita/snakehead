# error: 6:7: these items' classes have no common base but object
class A:
    pass
class B:
    pass
xs = [A(), B()]
