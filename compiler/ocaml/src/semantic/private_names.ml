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
  (("_snakehead_diff", "Places"),
   ("",
    "_a _count _first _junk _next _now _numbers _was"));
  (("_snakehead_log", "Capture"),
   ("_keep",
    ""));
  (("_snakehead_log", "Logger"),
   ("_bind",
    "_name _values"));
  (("_snakehead_log", "Record"),
   ("_holding _with_values",
    ""));
  (("_snakehead_xml", "XMLScanner"),
   ("_add _attlist _bind _cdata_text _char_of _check_references _close _close_declaration _comment _content _declaration \
     _declared _decoded _document_type _end _end_tag _entity _entity_text _error _expanded _external_id _find_codec _gap \
     _group _grow _instruction _keyword _leave _letter _literal _moved _name_at _other _outside _place _put_value _reference \
     _reference_end _space _start _start_plain _stray _take _unbind _valid _value _value_end",
    "_at _attributes _begun _bound _cdata _codec _codec_error _column _data _declaring _doctype _encoding _entities _external \
     _failed _fed _final _held _line _literal_at _made _names _open _outer _pos _queue _queued _raw _root _sources \
     _start_attrs _subset"));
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
   ("_check_closed _enter _own_repr _piece",
    "_closed _finisher _held _holder _owned _written _wrote"));
  (("bz2", "_Bz2Decoder"),
   ("",
    "_stream"));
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
   ("_check_closed _enter _own_repr _piece",
    "_closed _finisher _held _holder _owned _written _wrote"));
  (("compression._streams", "DecompressReader"),
   ("_fill _next",
    "_at _data _decoder _end _finished"));
  (("compression.zstd", "ZstdFile"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _finisher _held _holder _owned _written _wrote"));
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
   ("_chosen _default_interpolation _maps _merged _missing _raw _value",
    ""));
  (("configparser", "RawConfigParser"),
   ("_chosen _default_interpolation _maps _merged _missing _raw _value",
    ""));
  (("contextlib", "_GeneratorContextManager"),
   ("_finish",
    ""));
  (("contextlib", "_GeneratorContextManagerNone"),
   ("_finish",
    ""));
  (("contextlib", "suppress"),
   ("_takes",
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
   ("_check _signal _takes_small",
    "_Emax _Emin _capitals _clamp _first _prec _rounding _trapped"));
  (("decimal", "Decimal"),
   ("_abs _add _by_zero _cmp _cmp_rational _copy _divide _divmod _exact_product _expe _extreme _extreme_mag _finished _fit \
     _fix _fix_nan _floordiv _half_even _int _is_one _iseven _isinfinity _isinteger _islogical _isnan _ln _ln_exp_bound \
     _log10 _log10_exp_bound _logical _mod _mul _nans _neg _next _normalize _ordered _ordered_float _overflow _pos _pow \
     _power_int _power_modulo _power_real _quantize _quantize_small _quotient _remainder_near _rescale _root _round_by \
     _round_down _round_figures _round_half_up _shift_count _signed _small _sqrt _sub _text _total _truediv _underflow_bound \
     _work",
    "_digits _exp _n _sign _special"));
  (("decimal", "_ContextManager"),
   ("",
    "_new _saved"));
  (("decimal", "_Signals"),
   ("",
    "_invalid _on"));
  (("fractions", "Fraction"),
   ("_compared _raised _snakehead_ratio",
    ""));
  (("gzip", "GzipFile"),
   ("_check_closed _enter _own_repr _pack_waiting _piece _write_header",
    "_ENOUGH _closed _crc _deflate _finisher _fp _gzip _held _holder _name _owned _waiting _waits _writes _written _wrote"));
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
  (("http.client", "HTTPResponse"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
  (("io", "BufferedFile"),
   ("_check_closed _drop _end_buffer _enter _enter_open _own_repr _piece _settle _shown _shut",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BufferedIOBase"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
  (("io", "BufferedRandom"),
   ("_check_closed _drop _end_buffer _enter _enter_open _fill _next _own_repr _piece _rest _settle _shown _shut _some",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BufferedReader"),
   ("_check_closed _drop _end_buffer _enter _enter_open _fill _long_line _next _own_repr _piece _settle _shown _shut _some \
     _took",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BufferedWriter"),
   ("_check_closed _drop _end_buffer _enter _enter_open _own_repr _piece _settle _shown _shut",
    "_at _closed _data _held _holder _pos _size"));
  (("io", "BytesIO"),
   ("_check _check_closed _enter _own_repr _piece",
    "_bytes _closed _held _holder _pos"));
  (("io", "FileIO"),
   ("_all_that_comes _check_closed _end _enter _flush_pending _gave _once _own_repr _pending _put _size_left _start_buffer \
     _take _take_into _whole",
    "_closed _fd _file _flags _held _holder _left _name _seekable _waits"));
  (("io", "IOBase"),
   ("_check_closed _enter _own_repr",
    "_closed _held _holder"));
  (("io", "RawIOBase"),
   ("_check_closed _enter _own_repr",
    "_closed _held _holder"));
  (("io", "StringIO"),
   ("_check_closed _enter _join _own_repr _take_kept",
    "_at _closed _end _held _holder _kept _parts _redirects _seen _size _text _translate _universal"));
  (("io", "TextIOBase"),
   ("_check_closed _enter _own_repr",
    "_closed _held _holder"));
  (("io", "TextIOWrapper"),
   ("_bytes_read _characters _check_closed _decode _enter _forget _go _line _line_end _more _own_repr _some _start_reading \
     _take_kept",
    "_at _closed _codec _direct _encoding _end _errors _held _holder _kept _kind _mark_due _plain _raw _redirects _seen \
     _starting _tail _telling _text _translate _universal _written_end"));
  (("io", "_BinaryBase"),
   ("_check_closed _enter _own_repr",
    "_closed _held _holder"));
  (("io", "_Standard"),
   ("_check_closed _enter _own_repr _piece",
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
  (("lzma", "LZMAFile"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _finisher _held _holder _owned _written _wrote"));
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
   ("_child _compared _copy _different _distinct _folds _into _is_windows _joined _kind _made _mode _normcase _of_parts \
     _pattern_parts _refuse _selected _starts_with",
    "_windows"));
  (("pathlib", "PosixPath"),
   ("_child _compared _copy _different _distinct _folds _into _is_windows _joined _kind _made _mode _normcase _of_parts \
     _pattern_parts _refuse _selected _starts_with",
    "_windows"));
  (("pathlib", "PurePath"),
   ("_compared _folds _is_windows _joined _kind _made _normcase _of_parts _starts_with",
    "_windows"));
  (("pathlib", "PurePosixPath"),
   ("_compared _folds _is_windows _joined _kind _made _normcase _of_parts _starts_with",
    "_windows"));
  (("pathlib", "PureWindowsPath"),
   ("_compared _folds _is_windows _joined _kind _made _normcase _of_parts _starts_with",
    "_windows"));
  (("pathlib", "WindowsPath"),
   ("_child _compared _copy _different _distinct _folds _into _is_windows _joined _kind _made _mode _normcase _of_parts \
     _pattern_parts _refuse _selected _starts_with",
    "_windows"));
  (("queue", "SimpleQueue"),
   ("",
    "_queue _ready"));
  (("random", "Random"),
   ("_bytes_of_bits _choice_of_range _choices_of_range _index_below _init_by_array _next _sample_indices _start _step_below \
     _weighted",
    "_index _state"));
  (("random", "_Shared"),
   ("_bytes_of_bits _choice_of_range _choices_of_range _index_below _init_by_array _next _randbelow _sample_indices _start \
     _step_below _weighted",
    "_index _state"));
  (("re", "Match"),
   ("_expand _from _index _mark _part _several _to _whole",
    "_begin _count _end _mark0 _mark1 _mark2 _mark3 _marks _start"));
  (("re", "Pattern"),
   ("_counted _findall_groups _findall_texts _found _left _program _split_texts _state _template",
    "_code _istext _linked _names _nothing _states _templates"));
  (("re._engine", "Program"),
   ("_look_ahead",
    ""));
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
    "_after _before _ends _fold _pieces _sep _star"));
  (("snakehead_rational", "Rational"),
   ("_snakehead_ratio",
    ""));
  (("snakehead_slice", "slice"),
   ("",
    "_start _step _stop"));
  (("snakehead_sockets", "SocketIO"),
   ("_all_that_comes _check_closed _end _enter _flush_pending _gave _once _own_repr _pending _put _size_left _start_buffer \
     _take _take_into _whole",
    "_closed _fd _file _flags _held _holder _left _name _parts _seekable _size _waiting _waits"));
  (("snakehead_turns", "Turns"),
   ("",
    "_depth _held _holder"));
  (("socket", "_Pair"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
  (("socketserver", "_SocketWriter"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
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
    "_given_timeout"));
  (("subprocess", "_snk_class_Popen_bytes"),
   ("_all_at_once _close_in _exchange _execute _expired _failed _leave _simple _wait_politely",
    "_err _errs _in _input_offset _out _outs _record"));
  (("subprocess", "_snk_class_Popen_str"),
   ("_all_at_once _close_in _exchange _execute _expired _failed _leave _reader _simple _text _wait_politely",
    "_err _errs _in _input_offset _out _outs _record"));
  (("tempfile", "NamedBinaryFile"),
   ("_check_closed _drop _end_buffer _enter _enter_open _fill _next _own_repr _piece _rest _settle _shown _shut _some",
    "_at _closed _data _delete _delete_on_close _doomed _held _holder _path _pos _reads _size"));
  (("tempfile", "NamedTextFile"),
   ("_bytes_read _characters _check_closed _decode _enter _forget _go _line _line_end _more _own_repr _some _start_reading \
     _take_kept",
    "_at _closed _codec _delete _delete_on_close _direct _doomed _encoding _end _errors _held _holder _kept _kind _mark_due \
     _path _plain _raw _redirects _seen _starting _tail _telling _text _translate _universal _written_end"));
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
  (("urllib.response", "addbase"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
  (("urllib.response", "addclosehook"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
  (("urllib.response", "addinfo"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
  (("urllib.response", "addinfourl"),
   ("_check_closed _enter _own_repr _piece",
    "_closed _held _holder"));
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
