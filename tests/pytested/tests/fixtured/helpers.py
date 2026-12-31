import pytest

seen = []


def pop():
    out = " ".join(seen)
    seen.clear()
    return out


@pytest.fixture
def helped():
    return "helped"


@pytest.fixture(name="renamed")
def _made_of_another_name():
    return 5
