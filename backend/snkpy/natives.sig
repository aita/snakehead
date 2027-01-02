# The signatures of the register VM's natives (compiler/ocaml/src/vm/natives.def has their names):
#
#     NAME  PARAMETERS>RESULT  EFFECTS
#
# A letter is a type, as in runtime/vm/verify.cpp's native_rules, whose lines are here too (tests/natives_test.py compares them):
#   i an int   b a bool   f a float   s a str   e an exception   E one or None   a an Any   B a bytes or a bytearray
#   o an object or None   T a type object   n None   ? what follows may be left out   * more of the last
#   S, J, F a list of strs, ints, floats   .. parameters that are not written down
# Results alone: M a bytes, A a bytearray, B and = the type of the first argument, 1 of its items, k and v of a dict's keys and
# values, w the one or the other as the third argument says, L a list of Anys, r an object, of what is not said, ? not said
#
# Effects: what a call may do, beside its result (docs/design/mir-step1.md). None written: anything. `pure`: nothing.
# A clock is read where the time is. That memory is exhausted is no exception, and not said.
#
# sys:NAME are the functions of stdlib/snakehead_system_build.py, which has their types.

arr.add                    ..>=
arr.append                 ..>n
arr.byteswap               ..>n
arr.clear                  ..>n
arr.contains               ..>b
arr.count                  ..>i
arr.eq                     ..>b
arr.erase                  ..>n
arr.erase_slice            ..>n
arr.extend                 ..>n
arr.extend_array           ..>n
arr.extend_ints            ..>n
arr.frombytes              ..>n
arr.ge                     ..>b
arr.get                    ..>?
arr.gt                     ..>b
arr.iadd                   ..>=
arr.imul                   ..>=
arr.index                  ..>i
arr.insert                 ..>n
arr.itemsize               ..>i
arr.le                     ..>b
arr.len                    ..>i
arr.lt                     ..>b
arr.mul                    ..>=
arr.ne                     ..>b
arr.new                    ..>r
arr.of_array               ..>r
arr.of_bytes               ..>r
arr.of_list                ..>r
arr.pop                    ..>?
arr.remove                 ..>n
arr.reverse                ..>n
arr.set                    ..>n
arr.set_slice              ..>n
arr.slice                  ..>=
arr.tobytes                ..>M
arr.tolist                 ..>r
arr.typecode               ..>s
at_exit                    ..>n
attr.get                   ..>?
b.add                      BBi>B
b.append                   ..>n
b.clear                    ..>n
b.cmp                      BB>i
b.contains                 BBi>b      reads(bytes)
b.contains_i               Bii>b      reads(bytes) raises
b.copy                     ..>A
b.count                    ..>i
b.count_i                  ..>i
b.decode_ascii             Bi>s
b.decode_latin1            Bi>s
b.decode_named             Bssi>s
b.decode_utf8              Bi>s
b.delete_bytes             ..>M
b.endswith                 ..>b
b.eq                       BBi>b      reads(bytes)
b.erase                    ..>n
b.erase_slice              ..>n
b.extend                   ..>n
b.extend_ints              ..>n
b.find                     ..>i
b.find_i                   ..>i
b.get                      Bi?i>i     reads(bytes) raises
b.hex                      Bi>s
b.iadd                     ..>=
b.imul                     ..>=
b.index                    ..>i
b.index_i                  ..>i
b.insert                   ..>n
b.join                     ..>B
b.len                      B?i>i      reads(bytes)
b.lower                    Bi>B
b.lstrip                   ..>B
b.mul                      Bii>B
b.pop                      ..>i
b.remove                   ..>n
b.replace                  ..>B
b.reverse                  ..>n
b.rstrip                   ..>B
b.set                      ..>n
b.set_slice                ..>n
b.slice                    ..>B
b.split                    ..>r
b.split_whitespace         ..>r
b.startswith               ..>b
b.strip                    ..>B
b.to_list                  Bi>J
b.translate                ..>B
b.upper                    Bi>B
binascii.base64_data       ..>M
binascii.base64_text       ..>M
binascii.hex_data          ..>M
binascii.hex_text          ..>M
binascii.qp_data           ..>M
binascii.qp_text           ..>M
bit_count                  ..>i
bytearray.fromhex          s>A
bytearray.new              >A
bytearray.of_count         i>A
bytearray.of_ints          J>A
bytearray.of_view          B>A
bytes.fromhex              s>M
bytes.give_back            ..>n
bytes.maketrans            ..>M
bytes.new                  >M
bytes.of_ascii             ..>?
bytes.of_count             i>M
bytes.of_ints              J>M
bytes.of_view              B>M
bytes.put                  ..>n
bytes.unset                ..>M
chr                        i>s        allocates raises
decimal.product            ..>s
decimal.thread_number      ..>i
decline                    >b
dict.clear                 ..>n
dict.copy                  ..>=       reads(dict) allocates
dict.end_pos               ..>i       reads(dict)
dict.get                   ..>v       reads(dict)
dict.get_t                 ..>a
dict.item_at               ..>w
dict.iter_check            ..>=
dict.merge                 ..>=
dict.pop                   ..>v
dict.pop_none              ..>?
dict.pop_t                 ..>a
dict.popitem               ..>r
dict.prev_pos              ..>i       reads(dict) raises
dict.setdefault            ..>v
dict.tuple_del             ..>i
dict.tuple_get             ..>a
dict.tuple_in              ..>b
dict.tuple_item            ..>a
dict.tuple_set             ..>i
dict.update                ..>n
dict.walk                  ..>b
divmod_f                   ff>f
dyn.bump                   aaa>n
dyn.chain                  a>a
dyn.hand                   ai>a
dyn.handed                 a>a
dyn.has_vars               a>b
dyn.heap_down              aiib>b
dyn.heap_up                aib>b
dyn.holds_list             ai>b
dyn.known_vars             a>a
dyn.module_is              as>b
dyn.note_ordered           a>n
dyn.note_vars              a>n
dyn.own_names              a>b
dyn.set_vars               aa>b
dyn.starmap                aa>a
dyn.typed_list_of          ai>a
dyn.zip_longest            aa>a
encode_ascii               s>M        allocates raises
encode_latin1              s>M        allocates raises
encode_named               sss>M      allocates raises
encode_utf8                s>M        allocates raises
enum.all_t                 ..>J
enum.name_t                ..>s
enum.named_t               ..>i
enum.of_t                  ..>i
enum.value_t               ..>?
exc.add_note               ..>n
exc.args                   ..>L
exc.cause                  e>E
exc.code                   ..>a
exc.context                e>E
exc.copy_metadata          ee>n
exc.enter                  E>E
exc.group_add              ee>n
exc.group_begin            es>n
exc.group_item             ei>e
exc.group_size             e>i
exc.handle_now             e>n
exc.handling               >E
exc.leave                  E>n
exc.notes                  ..>S
exc.own_repr               E>s
exc.own_str                E>s
exc.report_str             ..>s
exc.repr                   e>s
exc.repr_or_none           E>s
exc.reraise                >e
exc.same_metadata          ee>b
exc.set_cause              eE>n
exc.set_context            eE>n
exc.set_suppress           eb>n
exc.set_value              eia>n
exc.setargs                ..>=
exc.str_or_none            E>s
exc.suppress_context       e>b
exc.system_exit            a>e
exc.traceback              e>a
exc.type_name              ..>s
exc.value                  e>a
exc.with_cause             ..>=
exc.with_tb                ..>=
exec.new                   ..>r
exec.shutdown              ..>n
fixed.f32                  ..>f
fixed.op                   iii>i
flag.contains              ..>b
flag.invert                ..>i
flag.members               ..>J
flag.name_t                ..>s
flag.of                    ..>i
flush                      b>n
fn.typed                   ..>n
format_bool                bs>s       allocates raises
format_float               fs>s       allocates raises
format_int                 is>s       allocates raises
format_str                 ss>s       allocates raises
free_var                   bsb>n   raises
gen.check_sent             ..>n
gen.copy                   ..>r
hash                       ..>i
hash_result                i>i
heap.collect               ..>n
heap.collect_for           ..>i
heap.collections           >i
heap.freeze                ..>n
heap.frozen                ..>i
heap.held                  ..>b
heap.hold                  ..>n
heap.last_pause            >f
heap.live_bytes            >i
heap.longest_pause         >f
heap.shared_bytes          >i
heap.shared_collections    >i
heap.unfreeze              ..>n
heap.used_bytes            >i
id                         ..>i
import.above               aas>a
import.above_call          aasaa>a
import.derivable           ..>n
import.derive              aass>a
import.first               s>a
import.from                ss>a
import.keep                ..>n
import.module              s>a
import.over                ..>a
import.over_value          ..>a
import.path                >S
import.plain_repr          ..>s
import.provide             ..>n
import.refused             >s
import.same                a>a
import.star                ss>n
import.star_has            ss>b
int.bit_count              i>i
int.bit_length             i>i
int.from_bytes             Bsb>i
int.to_bytes               iisb>M
int_base                   si>i       raises
job.done                   ..>b
job.fail                   ..>n
job.new                    ..>r
job.result                 ..>?
job.set                    ..>n
len_result                 i>i
list.as_floats             J>F
list.boxed_t               ..>L
list.clear                 ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.copy                  ..>=       reads(items) reads(size) allocates
list.erase                 ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.erase_slice           ..>n
list.extend                ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.fill                  ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.insert                ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.irepeat               ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.own                   ..>n      raises
list.pop                   ..>1       reads(items) reads(size) writes(items) writes(size) allocates raises
list.repeat                ..>=       reads(items) reads(size) allocates raises
list.reverse               ..>n       reads(items) reads(size) writes(items) writes(size) allocates raises
list.set_slice             ..>n
list.sort_by_f             ..>n
list.sort_by_i             ..>n
list.sort_by_s             ..>n
list.sort_by_t             ..>n
list.sort_f                F?b>n      reads(items) reads(size) writes(items) writes(size) allocates raises
list.sort_i                J?b>n      reads(items) reads(size) writes(items) writes(size) allocates raises
list.sort_less             ..>n
list.sort_s                S?b>n      reads(items) reads(size) writes(items) writes(size) allocates raises
list.sort_t                ..>n
log.complain               ..>n
log.enter_sink             ..>b
log.error_text             ..>s
log.file_plan              ..>i
log.leave_sink             ..>n
log.now                    ..>i
log.on                     ..>b
log.plan                   ..>i
log.pop_route              ..>n
log.push_route             ..>n
log.same_function          ..>b
log.set_deliver            ..>n
log.set_level              ..>n
log.set_levels             ..>n
log.set_redact             ..>n
log.set_route              ..>n
log.tee_plan               ..>i
log.thread                 ..>i
log.wanted                 ..>i
math.acos                  f>f        raises
math.acosh                 f>f        raises
math.asin                  f>f        raises
math.asinh                 f>f        raises
math.atan                  f>f        raises
math.atan2                 ff>f       pure
math.atanh                 f>f        raises
math.c_hypot               ff>f       raises
math.cbrt                  f>f        raises
math.ceil                  f>i        raises
math.copysign              ff>f       pure
math.cos                   f>f        raises
math.cosh                  f>f        raises
math.erf                   f>f        pure
math.erfc                  f>f        pure
math.exp                   f>f        raises
math.exp2                  f>f        raises
math.expm1                 f>f        raises
math.fabs                  f>f        pure
math.floor                 f>i        raises
math.fma                   fff>f      raises
math.fmod                  ff>f       raises
math.frexp_exponent        f>i        raises
math.frexp_mantissa        f>f        raises
math.gamma                 f>f        raises
math.gcd2                  ii>i       raises
math.hypot2                ff>f       raises
math.hypot3                fff>f      raises
math.isfinite              f>b        pure
math.isinf                 f>b        pure
math.isnan                 f>b        pure
math.ldexp                 fi>f       raises
math.lgamma                f>f        raises
math.log                   f>f        raises
math.log10                 f>f        raises
math.log1p                 f>f        raises
math.log2                  f>f        raises
math.modf_fraction         f>f        raises
math.modf_integer          f>f        raises
math.nextafter             ff>f       raises
math.nextafter_steps       ffi>f      raises
math.pow                   ff>f       raises
math.remainder             ff>f       raises
math.sin                   f>f        raises
math.sinh                  f>f        raises
math.sqrt                  f>f        raises
math.tan                   f>f        raises
math.tanh                  f>f        raises
math.trunc                 f>i        raises
math.ulp                   f>f        raises
math.vector_norm           ..>f
max2_f                     ff>f       pure
max2_i                     ii>i       pure
max2_s                     ss>s       pure
max2_t                     ..>=
max_by_f                   ..>1
max_by_i                   ..>1
max_by_s                   ..>1
max_by_t                   ..>1
max_f                      F>f        reads(items) reads(size) raises
max_i                      J>i        reads(items) reads(size) raises
max_less                   ..>1
max_or_f                   ..>f
max_or_i                   ..>i
max_or_s                   ..>s
max_or_t                   ..>1
max_s                      S>s        reads(items) reads(size) raises
max_t                      ..>1
min2_f                     ff>f       pure
min2_i                     ii>i       pure
min2_s                     ss>s       pure
min2_t                     ..>=
min_by_f                   ..>1
min_by_i                   ..>1
min_by_s                   ..>1
min_by_t                   ..>1
min_f                      F>f        reads(items) reads(size) raises
min_i                      J>i        reads(items) reads(size) raises
min_less                   ..>1
min_or_f                   ..>f
min_or_i                   ..>i
min_or_s                   ..>s
min_or_t                   ..>1
min_s                      S>s        reads(items) reads(size) raises
min_t                      ..>1
module_var                 bss>n
narrowed                   ..>=
object.field_set           ..>b
object.format              ..>s
ord                        s>i        raises
ose.errno                  ..>?
ose.filename               ..>?
ose.filename2              ..>?
ose.strerror               ..>?
ose.winerror               ..>i
percent_chr                i>s        allocates raises
percent_spec               ..>s
pickle.blank               a>a
pow_mod                    iii>i      allocates raises
put_aside                  >b
put_back                   b>b
random.entropy             ..>i
random.random              ..>f
random.seed                ..>n
random.word                ..>i
range_count                iii>i
range_last                 iii>i
re.after                   ..>i
re.before                  ..>i
re.byte_or_none            ..>i
re.bytes_start             ..>i
re.code_at                 ..>i
re.find_byte               ..>i
re.find_heads              ..>i
re.find_part               ..>i
re.flag                    ..>b
re.has_at                  ..>b
re.in_category             ..>b
re.index_of_offset         ..>i
re.iscased                 ..>b
re.json_is_name            ..>b
re.json_name               ..>s
re.json_place              ..>i
re.json_plain_end          ..>b
re.json_put                ..>n
re.json_quote              ..>n
re.json_room               ..>n
re.json_text               ..>s
re.load                    ..>i
re.lower                   ..>i
re.lower_char              ..>i
re.offset_of_index         ..>i
re.part_of                 ..>s
re.poll                    ..>n
re.rfind_byte              ..>i
re.same_bytes              ..>b
re.skip                    ..>i
re.span                    ..>i
re.str_size                ..>i
re.str_start               ..>i
re.text_of_bytes           ..>=
re.text_of_str             ..>s
re.upper_char              ..>i
re.xml_plain               ..>b
reflected_first            ..>b
round                      f>i        raises
round_f_digits             fi>f       allocates raises
round_i_digits             ii>i       allocates raises
set.inplace                ..>r
slice3                     ..>=
sorted_by_f                ..>=
sorted_by_i                ..>=
sorted_by_s                ..>=
sorted_by_t                ..>=
sorted_f                   F?b>F      reads(items) reads(size) allocates
sorted_i                   J?b>J      reads(items) reads(size) allocates
sorted_less                ..>=
sorted_s                   S?b>S      reads(items) reads(size) allocates
sorted_t                   ..>=
str.capitalize             s>s        allocates
str.casefold               s>s        allocates
str.center                 si?s>s     allocates raises
str.chars                  s>S        allocates
str.count                  ss>i       pure
str.count_at               ssiii>i    pure
str.digits_at              sii>i
str.endswith               ss>b       pure
str.endswith_any           ..>b
str.endswith_at            ssiii>b    pure
str.expandtabs             s?i>s      allocates raises
str.find                   ss>i       pure
str.find_at                ssiii>i    pure
str.index                  ss>i       raises
str.index_at               ssiii>i    raises
str.isalnum                s>b        pure
str.isalpha                s>b        pure
str.isascii                s>b        pure
str.isdecimal              s>b        pure
str.isdigit                s>b        pure
str.isidentifier           s>b        pure
str.islower                s>b        pure
str.isnumeric              s>b        pure
str.isprintable            s>b        pure
str.isspace                s>b        pure
str.istitle                s>b        pure
str.isupper                s>b        pure
str.join                   sS>s       reads(items) reads(size) allocates
str.ljust                  si?s>s     allocates raises
str.lower                  s>s        allocates
str.lstrip                 s?s>s      allocates
str.maketrans              ..>r
str.maketrans_d            ..>r
str.partition              ..>r
str.posix_normpath         s>s
str.removeprefix           ss>s       allocates
str.removesuffix           ss>s       allocates
str.replace                sss?i>s    allocates raises
str.rfind                  ss>i       pure
str.rfind_at               ssiii>i    pure
str.rindex                 ss>i       raises
str.rindex_at              ssiii>i    raises
str.rjust                  si?s>s     allocates raises
str.rpartition             ..>r
str.rsplit                 s?si>S     allocates raises
str.rstrip                 s?s>s      allocates
str.split                  s?si>S     allocates raises
str.split_whitespace       si?b>S     allocates raises
str.splitlines             s?b>S      allocates
str.startswith             ss>b       pure
str.startswith_any         ..>b
str.startswith_at          ssiii>b    pure
str.strip                  s?s>s      allocates
str.swapcase               s>s        allocates
str.title                  s>s        allocates
str.translate              ..>s
str.upper                  s>s        allocates
str.zfill                  si>s       allocates
struct.byte_length         ..>i
struct.native_long         ..>i
struct.native_pointer      ..>i
struct.number              ..>a
struct.read_bool           ..>b
struct.read_bytes          ..>M
struct.read_float          ..>f
struct.read_int            ..>i
struct.read_pascal         ..>M
struct.read_uint           ..>i
struct.snapshot            ..>r
struct.write_bytes         ..>n
struct.write_float         ..>n
struct.write_int           ..>n
struct.write_pascal        ..>n
sum_f                      F?f>f      reads(items) reads(size)
sum_i                      J?i>i      reads(items) reads(size) allocates
sys.argv                   >S
sys.getrecursionlimit      >i
sys.setrecursionlimit      i>n
sys:$buffer                ..>r
sys:$buffer_bytes          ..>M
sys:$check_signals         ..>n
sys:$close_kept_output     ..>n
sys:$fill                  ..>n
sys:$flush_output          ..>i
sys:$of_bytes              ..>r
sys:$open_kept_output      ..>i
sys:$output_lines          ..>n
sys:$platform              ..>s
sys:$pop_output            ..>s
sys:$program_file          ..>s
sys:$push_output           ..>n
sys:$take_kept_output      ..>s
sys:$write_output          ..>i
sys:child_poll             ..>i
sys:child_ready            ..>i
sys:child_signal           ..>i
sys:child_sleep            ..>i
sys:child_start            ..>i
sys:child_step             ..>i
sys:export_count           ..>i
sys:export_free            ..>n
sys:export_new             ..>r
sys:file_buffer            ..>i
sys:file_close             ..>i
sys:file_crowded           ..>i
sys:file_doom              ..>i
sys:file_flush             ..>i
sys:file_free              ..>n
sys:file_new               ..>r
sys:file_pending           ..>i
sys:file_put               ..>i
sys:file_put_now           ..>i
sys:file_write             ..>i
sys:map_address            ..>i
sys:map_advise             ..>i
sys:map_close              ..>i
sys:map_constant           ..>i
sys:map_exports            ..>i
sys:map_failed             ..>i
sys:map_find               ..>i
sys:map_flush              ..>i
sys:map_free               ..>n
sys:map_length             ..>i
sys:map_move               ..>i
sys:map_new                ..>r
sys:map_pin                ..>i
sys:map_size               ..>i
sys:map_unmap              ..>n
sys:map_unpin              ..>n
sys:random_ahead           ..>i
sys:random_buffer          ..>i
sys:random_fill            ..>i
sys:random_line            ..>i
sys:random_near            ..>i
sys:random_put             ..>i
sys:random_put_now         ..>i
sys:random_seek            ..>i
sys:random_settle          ..>i
sys:random_take            ..>r
sys:random_tell            ..>i
sys:sys_access             ..>i
sys:sys_chdir              ..>i
sys:sys_check              ..>i
sys:sys_chmod              ..>i
sys:sys_close              ..>i
sys:sys_copy               ..>i
sys:sys_cpus               ..>i
sys:sys_data               ..>r
sys:sys_disk               ..>i
sys:sys_dup                ..>i
sys:sys_environ            ..>i
sys:sys_errno              ..>i
sys:sys_exit_now           ..>i
sys:sys_final_path         ..>i
sys:sys_fstat              ..>i
sys:sys_fsync              ..>i
sys:sys_getcwd             ..>i
sys:sys_is_junction        ..>i
sys:sys_is_windows         ..>i
sys:sys_isatty             ..>i
sys:sys_link               ..>i
sys:sys_listdir            ..>i
sys:sys_look               ..>i
sys:sys_mkdir              ..>i
sys:sys_no_children        ..>i
sys:sys_open               ..>i
sys:sys_open_as            ..>i
sys:sys_open_flag          ..>i
sys:sys_pid                ..>i
sys:sys_pipe               ..>i
sys:sys_pread              ..>i
sys:sys_pwrite             ..>i
sys:sys_random             ..>i
sys:sys_read               ..>i
sys:sys_read_on            ..>i
sys:sys_read_to            ..>i
sys:sys_readlink           ..>i
sys:sys_rename             ..>i
sys:sys_rmdir              ..>i
sys:sys_rmtree             ..>i
sys:sys_seek               ..>i
sys:sys_setenv             ..>i
sys:sys_signal_name        ..>i
sys:sys_size_left          ..>i
sys:sys_stat               ..>i
sys:sys_stat_field         ..>i
sys:sys_strerror           ..>i
sys:sys_symlink            ..>i
sys:sys_terminal           ..>i
sys:sys_truncate           ..>i
sys:sys_umask              ..>i
sys:sys_unlink             ..>i
sys:sys_utf8_whole         ..>i
sys:sys_utime              ..>i
sys:sys_write_fd           ..>i
tb.filename                ..>s
tb.lineno                  ..>i
tb.name                    ..>s
tb.next                    ..>r
tb.of                      ab>r
tb.source                  ..>s
td.add                     ..>=
td.check                   ..>=
td.count                   ..>i
td.del                     ..>n
td.has                     ..>b
td.init                    ..>n
tdesc.module               T>s
tdesc.name                 T>s
tdesc.qualname             T>s
tdesc.repr                 T>s
tdesc.sub                  TT>b
third_party_notices        ..>s
threading.at_end           ..>n
threading.claim            ..>b
threading.claim_now        ..>b
threading.get_ident        ..>i
threading.import_begin     ..>b
threading.import_end       ..>n
threading.lock_acquire     ..>b
threading.lock_locked      ..>b
threading.lock_release     ..>n
threading.lock_restore     ..>n
threading.thread_done      ..>b
threading.thread_join      ..>b
threading.thread_start     ..>n
threading.unclaim          ..>n
threading.unclaim_now      ..>n
threading.usable_cores     ..>i
time.local_name            ..>s
time.local_offset          ..>i
time.perf_counter          >f         reads(clock)
time.perf_counter_ns       >i         reads(clock) allocates
time.sleep                 f>n
time.sleep_any             a>n
time.time                  >f         reads(clock)
time.time_ns               >i         reads(clock) allocates
tuple.at                   ..>?
tupleof.get                ..>1
type.enum                  ..>T
type.form                  ..>T
type.generic               ..>b
type.name                  o>s
type.of                    o>T
type.ref                   ..>T      pure
type.repr                  ..>s
types.about                a>a
types.attributes           a>a
ue.decode_object           ..>M
ue.encode_object           ..>s
ue.encoding                ..>s
ue.end                     ..>i
ue.reason                  ..>s
ue.start                   ..>i
undeclined                 b>b
view.copied                ..>M
view.dict                  ..>r
view.fill_from             ..>b
view.item                  ..>i
view.last_use              ..>b
view.new                   ..>r
view.put                   ..>n
view.put_into              ..>b
view.readers               ..>b
view.store                 ..>b
view.store_word            ..>b
view.word                  ..>i
view.word_there            ..>i
vm.collect                 ..>n
vm.live_bytes              ..>i
