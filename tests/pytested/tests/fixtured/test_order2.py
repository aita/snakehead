from helpers import pop


def test_after_the_module(numbers):
    assert pop() == "-b_mod -a_mod teardown_function -z -a -numbers -mod_auto teardown_module +numbers +a +z"


def test_not_so():
    assert pop() == ""
