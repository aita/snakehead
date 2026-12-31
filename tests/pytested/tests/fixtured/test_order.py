import pytest
from helpers import _made_of_another_name, helped, pop, seen


def setup_module():
    seen.clear()  # (what the files before this one did)
    seen.append("setup_module")


def teardown_module():
    seen.append("teardown_module")


def setup_function(function):
    seen.append("setup_function:" + function.__name__)


def teardown_function():
    seen.append("teardown_function")


@pytest.fixture(autouse=True)
def b_mod():
    seen.append("+b_mod")
    yield
    seen.append("-b_mod")


@pytest.fixture(scope="module", autouse=True)
def mod_auto():
    seen.append("+mod_auto")
    yield
    seen.append("-mod_auto")


@pytest.fixture(autouse=True)
def a_mod():
    seen.append("+a_mod")
    yield
    seen.append("-a_mod")


@pytest.fixture(scope="session")
def of_the_run():
    seen.append("+run")
    return []


@pytest.fixture
def f2():
    seen.append("+f2")
    yield 2
    seen.append("-f2")


@pytest.fixture
def f1(numbers, f2):
    seen.append("+f1")
    yield numbers[0] + f2
    seen.append("-f1")


def test_first(f1, base, renamed, helped):
    assert (f1, base, renamed, helped) == (3, "conf", 5, "helped")
    assert pop() == "setup_module +mod_auto +numbers +a +z setup_function:test_first +a_mod +b_mod +f2 +f1"


def test_second(numbers, of_the_run):
    of_the_run.append(1)
    assert pop() == "-f1 -f2 -b_mod -a_mod teardown_function -z -a +run +a +z setup_function:test_second +a_mod +b_mod"


class TestInside:
    @classmethod
    def setup_class(cls):
        seen.append("setup_class")

    @classmethod
    def teardown_class(cls):
        seen.append("teardown_class")

    def setup_method(self):
        seen.append("setup_method")

    def teardown_method(self):
        seen.append("teardown_method")

    @pytest.fixture(autouse=True)
    def mine(self):
        self.x = 1
        seen.append("+mine")
        yield
        seen.append("-mine")

    @pytest.fixture(scope="class", autouse=True)
    def of_the_class(self):
        seen.append("+class")
        yield
        seen.append("-class")

    @pytest.fixture
    def twice(self):
        return self.x * 2

    def test_third(self, twice, of_the_run):
        pop()
        assert (twice, of_the_run) == (2, [1])


def test_last():
    assert pop() == "-mine teardown_method -b_mod -a_mod -z -a -class teardown_class +a +z setup_function:test_last +a_mod +b_mod"
