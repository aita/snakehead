(* SPDX-License-Identifier: MIT *)
(* The private methods and the private fields of the standard library's classes, their bases' among them, that CPython 3.14's
   classes have not: written by tools/private_names.py; do not edit. *)

let names = [
  (("_bz2", "BZ2Compressor"),
   ("",
    "_stream"));
  (("_bz2", "BZ2Decompressor"),
   ("",
    "_input _stream"));
  (("_dyn_bases", "DictObject"),
   ("_held _snk_start",
    "_d"));
  (("_dyn_bases", "ListObject"),
   ("_snk_start",
    "_l"));
  (("_dyn_collections", "ChainMap"),
   ("_merged",
    ""));
  (("_dyn_collections", "Counter"),
   ("_held",
    "_d"));
  (("_dyn_collections", "DictBase"),
   ("_held",
    "_d"));
  (("_dyn_collections", "OrderedDict"),
   ("_held",
    "_d _in_repr"));
  (("_dyn_collections", "defaultdict"),
   ("_held",
    "_d _in_repr"));
  (("_dyn_collections", "deque"),
   ("_fill_left _fill_right _items",
    "_in_repr _left _limit _right _state"));
  (("_dyn_contextlib", "RedirectStream"),
   ("",
    "_new_target _which"));
  (("_dyn_contextlib", "redirect_stderr"),
   ("",
    "_which"));
  (("_dyn_contextlib", "redirect_stdout"),
   ("",
    "_which"));
  (("_dyn_csv", "_writer"),
   ("",
    "_made"));
  (("_dyn_functools", "_Key"),
   ("",
    "_compare"));
  (("_dyn_functools", "_lru_cache_wrapper"),
   ("",
    "_hits _maxsize _misses _results _typed"));
  (("_dyn_functools", "singledispatch"),
   ("",
    "_found"));
  (("_dyn_itertools", "chain"),
   ("",
    "_items"));
  (("_dyn_operator", "attrgetter"),
   ("",
    "_attrs"));
  (("_dyn_operator", "itemgetter"),
   ("",
    "_items"));
  (("_dyn_operator", "methodcaller"),
   ("",
    "_args _kwargs _name"));
  (("_dyn_re", "Match"),
   ("_of_b _one",
    "_b _s"));
  (("_dyn_re", "Pattern"),
   ("_of_b _of_bytes _of_str",
    "_b _s"));
  (("_dyn_slice", "slice"),
   ("_snk_del _snk_get _snk_set",
    ""));
  (("_dyn_string", "Template"),
   ("_pieces",
    ""));
  (("_dyn_vars", "ObjectDict"),
   ("_held",
    "_d _of"));
  (("_lzma", "LZMACompressor"),
   ("",
    "_stream"));
  (("_lzma", "LZMADecompressor"),
   ("",
    "_input _stream"));
  (("_snakehead_log", "Capture"),
   ("_keep",
    ""));
  (("_snakehead_log", "Logger"),
   ("_bind",
    "_name _values"));
  (("_snakehead_log", "Record"),
   ("_holding _with_values",
    ""));
  (("_zstd", "FrameInfo"),
   ("",
    "_decompressed_size _dictionary_id"));
  (("_zstd", "ZstdCompressor"),
   ("_run",
    "_stream"));
  (("_zstd", "ZstdDecompressor"),
   ("",
    "_input _stream"));
  (("_zstd", "ZstdDict"),
   ("",
    "_dict"));
  (("argparse", "ArgumentParser"),
   ("",
    "_unrecognized"));
  (("argparse", "_ActionsContainer"),
   ("_get_args _get_kwargs",
    ""));
  (("argparse", "_ArgumentGroup"),
   ("_get_args _get_kwargs",
    ""));
  (("argparse", "_ChoicesPseudoAction"),
   ("_get_args _get_kwargs",
    ""));
  (("argparse", "_MutuallyExclusiveGroup"),
   ("_get_args _get_kwargs",
    ""));
  (("bz2", "BZ2File"),
   ("_abandon _check_closed _enter _finish_when_dropped _own_repr _packed _piece _reading _rest _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines",
    "_closed _finisher _held _holder _owned _reader _written _wrote"));
  (("bz2", "_Bz2Decoder"),
   ("",
    "_stream"));
  (("calendar", "Calendar"),
   ("_weeks_of_dates",
    ""));
  (("calendar", "HTMLCalendar"),
   ("_weeks_of_dates",
    ""));
  (("calendar", "TextCalendar"),
   ("_weeks_of_dates",
    ""));
  (("calendar", "_Names"),
   ("",
    "_names"));
  (("collections", "ChainMap"),
   ("_as_dict _dict _with",
    ""));
  (("collections", "Counter"),
   ("_as_dict _dict",
    "_d"));
  (("collections", "OrderedDict"),
   ("_append _as_dict _dict _taken _unlink",
    "_d _first _in_repr _last _map _state"));
  (("collections", "chainmap_items"),
   ("",
    "_cm"));
  (("collections", "chainmap_keys"),
   ("",
    "_cm"));
  (("collections", "chainmap_values"),
   ("",
    "_cm"));
  (("collections", "defaultdict"),
   ("_as_dict _dict",
    "_d _in_repr _shown"));
  (("collections", "deque"),
   ("_fill_left _fill_right _items _iter_of",
    "_in_repr _left _limit _right _state"));
  (("collections", "odict_items"),
   ("",
    "_od"));
  (("collections", "odict_keys"),
   ("",
    "_od"));
  (("collections", "odict_values"),
   ("",
    "_od"));
  (("compression._streams", "CompressedFile"),
   ("_abandon _check_closed _check_not_closed _enter _finish_when_dropped _own_repr _packed _piece _reading _rest \
     _snk_then_close_first _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines \
     _snk_then_close_write _snk_then_close_writelines",
    "_closed _finisher _fp _held _holder _owned _reader _written _wrote"));
  (("compression._streams", "DecompressReader"),
   ("_fill _next",
    "_at _data _decoder _end _finished _fp _size"));
  (("compression.zstd", "ZstdFile"),
   ("_abandon _check_closed _enter _finish_when_dropped _own_repr _packed _piece _reading _rest _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines",
    "_closed _finisher _held _holder _owned _reader _written _wrote"));
  (("compression.zstd", "_ZstdDecoder"),
   ("",
    "_options _stream _zstd_dict"));
  (("concurrent.futures._base", "DoneAndNotDoneFutures"),
   ("_pair",
    ""));
  (("concurrent.futures._base", "Future"),
   ("_call_back _end _wait",
    ""));
  (("concurrent.futures.thread", "ThreadPoolExecutor"),
   ("_next _put _wake _worker",
    "_changed _idle _work"));
  (("configparser", "ConfigParser"),
   ("_chosen _default_interpolation _maps _merged _missing _raw",
    ""));
  (("configparser", "RawConfigParser"),
   ("_chosen _default_interpolation _maps _merged _missing _raw",
    ""));
  (("contextlib", "_GeneratorContextManager"),
   ("_finish",
    ""));
  (("contextlib", "_GeneratorContextManagerNone"),
   ("_finish",
    ""));
  (("contextlib", "_Redirectable"),
   ("_redirect",
    ""));
  (("csv", "DictWriter"),
   ("",
    "_dialect _file"));
  (("csv", "Reader"),
   ("",
    "_lines _parser"));
  (("csv", "_Parser"),
   ("_add",
    "_chars"));
  (("csv._writer", "Writer"),
   ("",
    "_dialect _file"));
  (("datetime", "date"),
   ("_cmp _sub_by_date _sub_by_timedelta",
    "_day _month _year"));
  (("datetime", "datetime"),
   ("_cmp _local_timezone _mktime _naive_seconds _sub_by_datetime _sub_by_timedelta",
    "_day _fold _hour _microsecond _minute _month _second _tzinfo _year"));
  (("datetime", "time"),
   ("_cmp _day_microseconds _tzstr _zone",
    "_fold _hour _microsecond _minute _second _tzinfo"));
  (("datetime", "timedelta"),
   ("_floordiv_by_int _floordiv_by_timedelta _to_microseconds _truediv_by_float _truediv_by_int _truediv_by_timedelta",
    "_days _microseconds _seconds"));
  (("datetime", "timezone"),
   ("_tzname",
    "_name _offset"));
  (("decimal", "Context"),
   ("_check _signal",
    "_Emax _Emin _capitals _clamp _first _prec _rounding _trapped"));
  (("decimal", "Decimal"),
   ("_abs _add _by_zero _cmp _cmp_rational _copy _divide _divmod _exact_product _expe _extreme _extreme_mag _finished _fix \
     _fix_nan _floordiv _half_even _is_one _iseven _isinfinity _isinteger _islogical _isnan _ln _ln_exp_bound _log10 \
     _log10_exp_bound _logical _mod _mul _nans _neg _next _normalize _ordered _ordered_float _overflow _pos _pow _power_int \
     _power_modulo _power_real _quantize _remainder_near _rescale _round_by _round_down _round_figures _round_half_up \
     _shift_count _sqrt _sub _text _total _truediv _underflow_bound _work",
    "_exp _int _sign _special"));
  (("decimal", "_ContextManager"),
   ("",
    "_new _saved"));
  (("decimal", "_Signals"),
   ("",
    "_invalid _on"));
  (("difflib", "SequenceMatcher"),
   ("_longest _opcodes",
    ""));
  (("fractions", "Fraction"),
   ("_compared _raised _snakehead_ratio",
    ""));
  (("gzip", "GzipFile"),
   ("_abandon _check_closed _enter _finish_when_dropped _own_repr _pack_waiting _packed _piece _reading _rest \
     _snk_then_close_first _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines \
     _snk_then_close_write _snk_then_close_writelines _write_header",
    "_ENOUGH _closed _crc _deflate _finisher _fp _gzip _held _holder _name _owned _reader _waiting _waits _writes _written \
     _wrote"));
  (("gzip", "_DeflateDecoder"),
   ("",
    "_stream"));
  (("gzip", "_GzipReader"),
   ("_exactly _fill _next _read_header _skip_text _take",
    "_at _data _decoder _end _finished _from _held _length"));
  (("hashlib", "_Hash"),
   ("",
    "_algorithm _state"));
  (("html.parser", "HTMLParser"),
   ("",
    "_starttag_text"));
  (("io", "BufferedFile"),
   ("_check_closed _drop _enter _enter_open _own_repr _piece _settle _shown _shut _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BufferedIOBase"),
   ("_check_closed _enter _own_repr _piece _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines",
    "_closed _held _holder"));
  (("io", "BufferedRandom"),
   ("_check_closed _drop _enter _enter_open _fill _next _own_repr _piece _rest _settle _shown _shut _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines _some",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BufferedReader"),
   ("_check_closed _drop _enter _enter_open _fill _long_line _next _own_repr _piece _settle _shown _shut \
     _snk_then_close_first _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines \
     _snk_then_close_write _snk_then_close_writelines _some _took",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BufferedWriter"),
   ("_check_closed _drop _enter _enter_open _own_repr _piece _settle _shown _shut _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BytesIO"),
   ("_check _check_closed _enter _own_repr _piece _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines",
    "_bytes _closed _held _holder _pos"));
  (("io", "FileIO"),
   ("_all_that_comes _check_closed _end _enter _flush_pending _once _own_repr _pending _put _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines _start_buffer _take _take_into _whole",
    "_closed _fd _file _flags _held _holder _name _seekable _waits"));
  (("io", "IOBase"),
   ("_check_closed _enter _own_repr",
    "_closed _held _holder"));
  (("io", "RawIOBase"),
   ("_check_closed _enter _own_repr _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines",
    "_closed _held _holder"));
  (("io", "StringIO"),
   ("_check_closed _enter _join _own_repr _redirect _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines _take_kept",
    "_at _closed _end _held _holder _kept _parts _redirects _seen _size _text _translate _universal"));
  (("io", "TextIOBase"),
   ("_check_closed _enter _own_repr _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines",
    "_closed _held _holder"));
  (("io", "TextIOWrapper"),
   ("_bytes_read _characters _check_closed _decode _enter _forget _go _line _line_end _more _own_repr _redirect \
     _snk_then_close_first _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines \
     _snk_then_close_write _snk_then_close_writelines _some _start_reading _take_kept",
    "_at _closed _codec _encoding _end _errors _held _holder _kept _kind _mark_due _plain _raw _redirects _seen _starting \
     _tail _telling _text _translate _universal _written_end"));
  (("io", "_BinaryBase"),
   ("_check_closed _enter _own_repr _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines",
    "_closed _held _holder"));
  (("io", "_Standard"),
   ("_check_closed _enter _own_repr _piece _snk_then_close_first _snk_then_close_iterate _snk_then_close_read \
     _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write _snk_then_close_writelines",
    "_closed _held _holder _which"));
  (("ipaddress", "IPv4Address"),
   ("_make _order _zone",
    ""));
  (("ipaddress", "IPv6Address"),
   ("_full _make _order _zone",
    ""));
  (("ipaddress", "_BaseAddress"),
   ("_make _order _zone",
    "_ip"));
  (("json.decoder", "JSONDecoder"),
   ("",
    "_plain"));
  (("json.encoder", "JSONEncoder"),
   ("_chunks _indent_text _plain",
    "_default"));
  (("lzma", "LZMAFile"),
   ("_abandon _check_closed _enter _finish_when_dropped _own_repr _packed _piece _reading _rest _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines",
    "_closed _finisher _held _holder _owned _reader _written _wrote"));
  (("lzma", "_LzmaDecoder"),
   ("",
    "_filters _format _stream"));
  (("mmap", "_Views"),
   ("_count _hold _let_go",
    "_held _of"));
  (("mmap", "mmap"),
   ("_bounds _copy _exported _find _open _pin _place _store _writable",
    "_access _base _length _map _offset _pos"));
  (("os", "DirEntry"),
   ("",
    "_kind"));
  (("os", "ScandirIterator"),
   ("",
    "_entries _next"));
  (("pathlib", "Path"),
   ("_compared _copy _different _distinct _folds _into _is_windows _joined _kind _made _mode _normcase _of_parts \
     _pattern_parts _refuse _selected _snk_narrow_parents _snk_sort_key _starts_with",
    "_windows"));
  (("pathlib", "PosixPath"),
   ("_compared _copy _different _distinct _folds _into _is_windows _joined _kind _made _mode _normcase _of_parts \
     _pattern_parts _refuse _selected _snk_narrow_parents _snk_sort_key _starts_with",
    "_windows"));
  (("pathlib", "PurePath"),
   ("_compared _folds _is_windows _joined _kind _made _normcase _of_parts _snk_sort_key _starts_with",
    "_windows"));
  (("pathlib", "PurePosixPath"),
   ("_compared _folds _is_windows _joined _kind _made _normcase _of_parts _snk_sort_key _starts_with",
    "_windows"));
  (("pathlib", "PureWindowsPath"),
   ("_compared _folds _is_windows _joined _kind _made _normcase _of_parts _snk_sort_key _starts_with",
    "_windows"));
  (("pathlib", "WindowsPath"),
   ("_compared _copy _different _distinct _folds _into _is_windows _joined _kind _made _mode _normcase _of_parts \
     _pattern_parts _refuse _selected _snk_narrow_parents _snk_sort_key _starts_with",
    "_windows"));
  (("pprint", "_Text"),
   ("",
    "_parts"));
  (("queue", "SimpleQueue"),
   ("",
    "_queue _ready"));
  (("random", "Random"),
   ("_bytes_of_words _choice_of_range _choices_of_range _index_below _init_by_array _next _sample_indices _start _step_below \
     _weighted",
    "_gauss_next _index _state"));
  (("random", "_Shared"),
   ("_bytes_of_words _choice_of_range _choices_of_range _index_below _init_by_array _next _randbelow _sample_indices _start \
     _step_below _weighted",
    "_gauss_next _index _state"));
  (("re", "Match"),
   ("_expand _from _index _mark _part _several _to _whole",
    "_begin _count _end _mark0 _mark1 _mark2 _mark3 _marks _start"));
  (("re", "Pattern"),
   ("_counted _findall_groups _findall_texts _found _left _split_texts _state _template",
    "_code _istext _names _nothing _program _states _templates"));
  (("re._parser", "Tokenizer"),
   ("_advance",
    ""));
  (("snakehead_glob", "Globber"),
   ("_children _recursive",
    ""));
  (("snakehead_memoryview", "Export"),
   ("_count _hold _let_go",
    ""));
  (("snakehead_memoryview", "Memory"),
   ("_exported",
    ""));
  (("snakehead_memoryview", "memoryview"),
   ("_bounds _byte_count _bytes _check _code _fill _fill_from _filled_by _item _length _mapped _outside _packed _part _place \
     _put _put_part _same_as_left _same_bytes _shared _take _width _window _window_from _writable",
    "_data _export _fixed _format _hash _hashed _kind _live _readonly _released _start _stop _where"));
  (("snakehead_osbase", "Environ"),
   ("_key",
    "_data"));
  (("snakehead_osbase", "stat_result"),
   ("_key",
    ""));
  (("snakehead_pattern", "Pattern"),
   ("",
    "_fold _pieces _sep"));
  (("snakehead_rational", "Rational"),
   ("_snakehead_ratio",
    ""));
  (("snakehead_slice", "slice"),
   ("_snk_bounds",
    "_start _step _stop"));
  (("sqlite3", "Connection"),
   ("_check_open _check_thread _give_back _statement_of",
    "_cache _cache_size _handle _is_open _level _same_thread _thread"));
  (("sqlite3", "Cursor"),
   ("_bind_all _bind_one _check _drop _given _lock _raw _run _run_locked",
    "_closed _locked _statement"));
  (("sqlite3", "Row"),
   ("",
    "_data _names"));
  (("string", "Template"),
   ("_match _substitute",
    ""));
  (("subprocess", "CompletedProcess"),
   ("",
    "_errors _output _stderr _stdout"));
  (("subprocess", "Popen"),
   ("_all_at_once _close_in _exchange _execute _expired _failed _leave _simple _wait_politely",
    "_err _errs _in _input_offset _out _outs _record"));
  (("subprocess", "TimeoutExpired"),
   ("",
    "_seconds"));
  (("subprocess", "_snk_class_Popen_bytes"),
   ("_all_at_once _close_in _exchange _execute _expired _failed _leave _simple _wait_politely",
    "_err _errs _in _input_offset _out _outs _record"));
  (("subprocess", "_snk_class_Popen_str"),
   ("_all_at_once _close_in _exchange _execute _expired _failed _leave _reader _simple _text _wait_politely",
    "_err _errs _in _input_offset _out _outs _record"));
  (("tempfile", "NamedBinaryFile"),
   ("_check_closed _drop _enter _enter_open _fill _next _own_repr _piece _rest _settle _shown _shut _snk_then_close_first \
     _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines _snk_then_close_write \
     _snk_then_close_writelines _some",
    "_at _closed _data _delete _delete_on_close _doomed _held _holder _path _pos _reads _size"));
  (("tempfile", "NamedTextFile"),
   ("_bytes_read _characters _check_closed _decode _enter _forget _go _line _line_end _more _own_repr _redirect \
     _snk_then_close_first _snk_then_close_iterate _snk_then_close_read _snk_then_close_readline _snk_then_close_readlines \
     _snk_then_close_write _snk_then_close_writelines _some _start_reading _take_kept",
    "_at _closed _codec _delete _delete_on_close _doomed _encoding _end _errors _held _holder _kept _kind _mark_due _path \
     _plain _raw _redirects _seen _starting _tail _telling _text _translate _universal _written_end"));
  (("tempfile", "TemporaryDirectory"),
   ("",
    "_doomed"));
  (("tempfile", "_Doomed"),
   ("",
    "_record"));
  (("threading", "Condition"),
   ("",
    "_rlock"));
  (("threading", "Lock"),
   ("",
    "_state"));
  (("threading", "RLock"),
   ("_acquire_restore _is_owned _release_save",
    "_block _count _owner"));
  (("threading", "Thread"),
   ("",
    "_done"));
  (("zlib", "_Compress"),
   ("",
    "_stream"));
  (("zlib", "_Decompress"),
   ("_save",
    "_stream _zdict"));
  (("zlib", "_ZlibDecompressor"),
   ("",
    "_input _stream"));
]
