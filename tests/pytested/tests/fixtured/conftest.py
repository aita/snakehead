import pytest
from helpers import seen


@pytest.fixture(scope="session", autouse=True)
def around_all():
    seen.append("+session")
    yield
    seen.append("-session")


@pytest.fixture(autouse=True)
def z_around():
    seen.append("+z")
    yield
    seen.append("-z")


@pytest.fixture(autouse=True)
def a_around():
    seen.append("+a")
    yield
    seen.append("-a")


@pytest.fixture
def base():
    return "conf"


@pytest.fixture(scope="module")
def numbers():
    seen.append("+numbers")
    yield [1, 2]
    seen.append("-numbers")


@pytest.fixture(scope="session")
def made():
    seen.append("+made")
    return []

