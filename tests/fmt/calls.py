"""Long calls, nested brackets, magic trailing commas, call chains, comprehensions."""


def main() -> None:
    result = some_function_with_a_long_name(first_argument_value, second_argument_value, third)
    result = some_function_with_a_long_name(first_argument_value, second_argument_value, third_argument_value, fourth)
    print(outer_function(inner_function(argument_number_one, argument_number_two), another_inner(argument_three)))
    nested = {"key": [1, 2, {"inner": (3, 4)}], "other": {"a": [5, 6, 7], "b": {"c": [8, 9, 10, 11, 12, 13]}}}
    magic = [
        1, 2, 3,
    ]
    magic_call = foo(a, b,)
    magic_dict = {"a": 1,}
    not_magic = (1,)
    chained = builder.with_name("thing").with_size(10).with_color("red").with_shape("round").build()
    short_chain = builder.with_name("thing").build()
    subscripted = some_mapping_with_a_long_name[some_key_expression_value][another_key_value_x]
    squares = [value * value for value in range(100) if value % 2 == 0 if value % 3 == 0 and value > 10]
    pairs = {key: value for key, value in zip(list_of_keys_with_long_name, list_of_values_with_long_name)}
    unique = {item.name for item in collection_of_items_with_a_long_name if item.enabled and item.visible}
    total = sum(item.price * item.quantity for item in shopping_cart_items if item.available_in_stock)
    callback = lambda first_parameter, second_parameter: first_parameter + second_parameter * 2 + 1
    value = first_operand_value + second_operand_value * third_operand_value - fourth(value_x)
    value = function_name(argument)[index] + another_function_name(argument_two)[index_two] + 1
    condition = isinstance(value, int) and value > 0 and value < 100 and not value_is_excluded(value)
    if some_condition_that_is_long(argument_value) and another_condition_that_is_long(argument):
        print("both")
    keyword_call(alpha=1, beta="two", gamma=[3, 4, 5], delta={"six": 6}, epsilon=None, zeta=True)
    star_call(*positional_arguments, **keyword_arguments)
    print(*[1, 2, 3], sep=", ", end="\n")
    matrix = [[1, 2, 3], [4, 5, 6], [7, 8, 9], [10, 11, 12], [13, 14, 15], [16, 17, 18], [19]]
    response = client.session.get(url_with_a_fairly_long_name, timeout=timeout_in_seconds).json()
    very_long_variable_name_for_the_assignment = another_very_long_function_name_here()
    very_long_variable_name_for_the_assignment_target = "a string value that does not fit"
    x = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    return_value = (yes_value_for_the_condition if some_condition_value_here else no_value_x)
