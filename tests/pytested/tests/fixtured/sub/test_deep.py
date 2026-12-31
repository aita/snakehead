def test_both_conftests(base, made):
    assert base == "conf+sub"
    assert made == [1] or made == []


def test_not_so(base):
    assert base == "conf"
