import pytest


@pytest.fixture(scope="module")
def bad():
    raise ValueError("boom")


def test_bad(bad):
    pass


def test_bad_again(bad):
    pass


def test_fine():
    pass


def test_missing(nothing):
    pass


@pytest.fixture
def narrow():
    return 1


@pytest.fixture(scope="module")
def wide(narrow):
    return 1


def test_scope_mismatch(wide):
    pass


@pytest.fixture
def yields_twice():
    yield 1
    yield 2


def test_yields_twice(yields_twice):
    pass


@pytest.fixture
def cyc(cyc2):
    pass


@pytest.fixture
def cyc2(cyc):
    pass


def test_cycle(cyc):
    pass


@pytest.fixture
def val():
    return "fix"


@pytest.fixture
def uses(val):
    return val


@pytest.mark.parametrize("val", ["par"])
def test_parameter_in_front(uses):
    assert uses == "par"


def test_default_is_no_fixture(narrow=3):
    assert narrow == 3


def test_called_directly():
    narrow()


@pytest.fixture
def skips():
    pytest.skip("not here")


def test_skipped_by_fixture(skips):
    assert False


@pytest.fixture
def late():
    yield 1
    assert False


def test_teardown_raises(late):
    pass


@pytest.fixture
def mark_me():
    state.append("used")


state = []


@pytest.mark.usefixtures("mark_me")
def test_usefixtures():
    assert state == ["used"]


@pytest.mark.usefixtures("mark_me")
class TestUses:
    def test_in_class(self):
        assert state == ["used", "used"]


class Base:
    @pytest.fixture
    def who(self):
        return "base"

    def test_who(self, who):
        assert who == "base"


class TestDerived(Base):
    @pytest.fixture
    def who(self):
        return "derived"


@pytest.mark.xfail
def test_xfail_of_setup(bad):
    pass


@pytest.fixture
def test_looks_like_a_test():
    return 1
