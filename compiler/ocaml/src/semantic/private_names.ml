(* SPDX-License-Identifier: MIT *)
(* The private methods of the standard library's classes that CPython 3.14's classes have too; a class below has them as well:
   written by tools/private_names.py; do not edit. *)

let names = [
  (("_dyn_collections", "Counter"),
   "_keep_positive");
  (("argparse", "ArgumentParser"),
   "_check_value _get_formatter _get_nargs_pattern _get_option_tuples _get_optional_actions \
    _get_positional_actions _get_validation_formatter _get_value _get_values _match_argument \
    _match_arguments_partial _parse_known_args _parse_known_args2 _parse_optional _print_message \
    _read_args_from_files _warning");
  (("argparse", "HelpFormatter"),
   "_add_item _dedent _expand_help _fill_text _format_action _format_action_invocation _format_args _format_text \
    _format_usage _get_actions_usage_parts _get_default_metavar_for_optional _get_default_metavar_for_positional \
    _get_help_string _indent _is_long_option _iter_indented_subactions _join_parts _metavar_formatter _set_color \
    _split_lines");
  (("argparse", "_ActionsContainer"),
   "_add_action _add_container_actions _check_conflict _check_help _get_handler _get_optional_kwargs \
    _get_positional_kwargs _handle_conflict_error _handle_conflict_resolve _pop_action_class _registry_get \
    _remove_action");
  (("argparse", "_AttributeHolder"),
   "_get_args _get_kwargs");
  (("argparse", "_SubParsersAction"),
   "_get_subactions");
  (("bz2", "BZ2File"),
   "_check_not_closed");
  (("collections", "Counter"),
   "_keep_positive");
  (("compression.zstd", "ZstdFile"),
   "_check_not_closed");
  (("concurrent.futures._base", "Future"),
   "_invoke_callbacks");
  (("configparser", "BasicInterpolation"),
   "_interpolate_some");
  (("configparser", "ExtendedInterpolation"),
   "_interpolate_some");
  (("configparser", "RawConfigParser"),
   "_convert_to_boolean _join_multiline_values _read _read_defaults _read_inner _validate_key_contents \
    _write_section");
  (("configparser", "SectionProxy"),
   "_options");
  (("csv", "Sniffer"),
   "_guess_delimiter _guess_quote_and_delimiter");
  (("difflib", "Differ"),
   "_dump _fancy_helper _fancy_replace _plain_replace _qformat");
  (("difflib", "HtmlDiff"),
   "_collect_lines _convert_flags _format_line _line_wrapper _make_prefix _split_line _tab_newline_replace");
  (("fractions", "Fraction"),
   "_format_float_style _format_general");
  (("graphlib", "TopologicalSorter"),
   "_find_cycle _get_nodeinfo");
  (("gzip", "GzipFile"),
   "_check_not_closed _check_read");
  (("gzip", "_GzipReader"),
   "_read_eof");
  (("html.parser", "HTMLParser"),
   "_set_support_cdata");
  (("ipaddress", "_BaseAddress"),
   "_check_int_address _check_packed_address");
  (("logging", "Logger"),
   "_log");
  (("lzma", "LZMAFile"),
   "_check_not_closed");
  (("mimetypes", "MimeTypes"),
   "_guess_file_type");
  (("pprint", "PrettyPrinter"),
   "_format _format_dict_items _format_items _pprint_dict _pprint_list _pprint_set _pprint_str _pprint_tuple _repr \
    _safe_repr");
  (("queue", "LifoQueue"),
   "_get _put _qsize");
  (("queue", "Queue"),
   "_get _put _qsize");
  (("random", "Random"),
   "_randbelow");
  (("string", "Template"),
   "_invalid");
  (("subprocess", "Popen"),
   "_wait");
  (("textwrap", "TextWrapper"),
   "_fix_sentence_endings _handle_long_word _split _wrap_chunks");
  (("threading", "Barrier"),
   "_break _enter _exit _release _wait");
  (("threading", "Condition"),
   "_is_owned");
]
