try:
    from .native import fill as fill

    SPEED = "native"
except ImportError:
    from .slow import fill as fill

    SPEED = "slow"
