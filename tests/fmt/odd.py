"""Odd places: comments inside brackets and between clauses, nested brackets, long headers."""
import os
# comment before a decorator
@decorator_one
# between decorators
@decorator_two(argument)  # after a decorator
def decorated() -> None:
    pass
def comments_in_calls() -> None:
    result = call(  # after the open parenthesis
        first,
        second,  # after second
    )
    mapping = {
        "a": 1,  # after a
        # before b
        "b": 2,
    }
    total = (first_value  # after the first operand
             + second_value)
    print("adjacent" "strings", "in a call")
    print("a long string literal that is joined with another one " "when the result still fits")
    nested = function_one(function_two(function_three(argument_one, argument_two), argument_three), x)
    if first_condition:
        pass
    # before elif
    elif second_condition:
        pass
    deep = [[[[1, 2], [3, 4]], [[5, 6], [7, 8]]], [[[9, 10], [11, 12]], [[13, 14], [15, 16]]], [[[17]]]]
    star, *rest = [1, 2, 3]
    if (count := len(rest)) > 1:
        print(count)
    long_comparison = first_value_with_long_name < second_value_with_long_name <= third_value_x
    del first_variable_with_long_name, second_variable_with_long_name, third_variable_with_long
    lookup = dictionary_with_a_long_name["first key with a long name"]["second key with long name"]
    assert isinstance(value_with_a_long_name, (int, float)), f"unexpected type {type(value_with_a_long_name)}"
    raise SomeErrorWithLongName("a message that is long enough to need wrapping when raised here")


def generator() -> Iterator[int]:
    yield 1
    yield from range(3)
    received = yield
    pair = yield 1, 2


def returns_yield() -> Generator[int, None, int]:
    return (yield from counter())


async def waiter() -> None:
    value = await some_coroutine_with_a_long_name(argument_with_a_long_name, another_argument_x)


def returns_call() -> int:
    return some_function_with_a_long_name(argument_with_a_long_name, another_argument_name_x)


def returns_binary() -> int:
    return first_value_with_a_long_name + second_value_with_a_long_name + third_value_xx


class WithComments:
    # first in the class body
    x = 1

    # last in the class body
