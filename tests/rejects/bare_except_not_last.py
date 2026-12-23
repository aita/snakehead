# error: 4:1: default 'except:' must be last
try:
    print(1)
except:
    print(2)
except ValueError:
    print(3)
