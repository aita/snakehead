# SPDX-License-Identifier: MIT
# snakehead: mode=python
class TestPEP380Operation:

    def test_custom_iterator_return(self):

        class MyIter:

            def __iter__(self):
                return self

            def __next__(self):
                raise StopIteration(42)

        def gen():
            nonlocal ret
            ret = (yield from MyIter())
        ret = None
        list(gen())
        if not ret == 42:
            print('CHECK', 997, 'assertEqual')
_case = TestPEP380Operation()
_case.test_custom_iterator_return()
print('done')

