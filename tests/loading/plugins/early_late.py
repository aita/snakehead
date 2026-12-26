print("m")
import early_api as api
def go():
    import early_lazy as lazy
    try:
        import early_bad as bad
    except ValueError as e:
        print("caught", e)
    from early_api import COUNT
    return lazy.L, api.bump(), COUNT
