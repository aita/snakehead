// SPDX-License-Identifier: MIT
// Made by tools/absent_names.py: the names of CPython's dir() without two underscores at each end, by what has them
constexpr std::string_view absent_object = "  ";
constexpr std::string_view absent_type = " mro ";
constexpr std::string_view absent_function = "  ";
constexpr std::string_view absent_module = "  ";
constexpr std::string_view absent_exception = " add_note args with_traceback ";
constexpr std::string_view absent_exception_type = " add_note args mro with_traceback ";
constexpr std::string_view absent_enum = " name value ";
constexpr std::string_view absent_enum_type = " _add_member_ _check_for_existing_members_ _convert_ _create_ _find_data_repr_ _find_data_type_ _find_new_ _get_mixins_ mro ";
