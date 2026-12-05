# a unary operator applied to a power that does not fit on a line: ruff writes -(a ** b)
# with the parentheses it adds, and no pair around the whole of it; one pass must give that
result = -some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)
result = +some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)
result = ~some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)
result += -some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)
short = -a ** b
nested = - -some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)
written = -(some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four))


def f(a, b):
    return -some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)


def g(a, b):
    x: float = -some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)
    y = [-some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four)]
    print(-some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four))
    if -some_long_function_name(argument_number_one, argument_number_two) ** another_function_name(argument_three, argument_four) > 1:
        pass
