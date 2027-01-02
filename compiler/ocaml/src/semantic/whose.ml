(* SPDX-License-Identifier: MIT *)
(* Whose an attribute is, by its name alone (docs/design/dynamic-speed.md, "An attribute that one class has"). *)

(* The attributes of CPython's built-in types, exceptions and the library's types that the runtime makes itself (dir() of each): an
   object of the program's that is any of them may answer to such a name. One of two underscores is never the program's alone *)
let built_in : (string, unit) Hashtbl.t =
  let t = Hashtbl.create 1024 in
  List.iter (fun line -> List.iter (fun n -> Hashtbl.replace t n ()) (String.split_on_char ' ' line)) [
    "DataError DatabaseError Error IntegrityError InterfaceError InternalError NotSupportedError OperationalError";
    "ProgrammingError VERSION Warning abort acquire acquire_lock add add_done_callback add_note append appendleft args";
    "arraysize as_integer_ratio astimezone autocommit backup betavariate binomialvariate bit_count bit_length blobopen";
    "block_size broken buffer buffer_info byteswap c_contiguous cancel cancelled capitalize casefold cast center";
    "characters_written choice choices clear close closed closefd co_argcount co_branches co_cellvars co_code co_consts";
    "co_exceptiontable co_filename co_firstlineno co_flags co_freevars co_kwonlyargcount co_lines co_linetable co_lnotab";
    "co_name co_names co_nlocals co_positions co_posonlyargcount co_qualname co_stacksize co_varnames code combine commit";
    "compress conjugate connection contiguous copy count cr_await cr_code cr_frame cr_origin cr_running cr_suspended";
    "create_aggregate create_collation create_function create_window_function ctime cursor daemon date day days decode";
    "decompress default_factory deleter denominator derive description deserialize detach dialect difference";
    "difference_update digest digest_size discard done dst elements empty enable_load_extension encode encoding end";
    "end_lineno end_offset endpos endswith eof errno errors exception exceptions execute executemany executescript expand";
    "expandtabs expovariate extend extendleft f_back f_builtins f_code f_contiguous f_generator f_globals f_lasti f_lineno";
    "f_locals f_trace f_trace_lines f_trace_opcodes fdel fetchall fetchmany fetchone fget filename filename2 fileno find";
    "findall finditer flags flush fold format format_map from_bytes from_number frombytes fromfile fromhex fromisocalendar";
    "fromisoformat fromkeys fromlist fromordinal fromtimestamp fromunicode fromutc fset full fullmatch func gammavariate";
    "gauss get getName get_nowait getbuffer getconfig getlimit getrandbits getstate getter getvalue gi_code gi_frame";
    "gi_running gi_suspended gi_yieldfrom group groupdict groupindex groups hex hexdigest hour ident imag in_transaction";
    "index indices insert interrupt intersection intersection_update isDaemon isSet is_alive is_integer is_set isalnum";
    "isalpha isascii isatty isdecimal isdigit isdisjoint isidentifier islower isnumeric isocalendar isoformat";
    "isolation_level isoweekday isprintable isspace issubset issuperset istitle isupper items itemsize iter_unpack iterdump";
    "join keys keywords lastgroup lastindex lastrowid line_buffering line_num lineno ljust load_extension locked";
    "locked_lock lognormvariate lower lstrip maketrans map mapping match max maxlen message microsecond microseconds min";
    "minute mode month most_common move_to_end mro msg n_fields n_sequence_fields n_unnamed_fields n_waiting name name_from";
    "native_id nbytes ndim newlines normalvariate notify notifyAll notify_all now numerator obj object offset pack";
    "pack_into paretovariate parties partition path pattern peek pop popitem popleft pos print_file_and_line put put_nowait";
    "qsize randbytes randint random randrange raw re read read1 readable readall readinto readinto1 readline readlines";
    "readonly real reason reconfigure regs release release_lock remove removeprefix removesuffix replace reset resize";
    "resolution result reverse rfind rindex rjust rollback rotate row_factory rowcount rpartition rsplit rstrip run running";
    "sample scanner search second seconds seed seek seekable send serialize set setDaemon setName set_authorizer";
    "set_exception set_progress_handler set_result set_running_or_notify_cancel set_trace_callback setconfig setdefault";
    "setinputsizes setlimit setoutputsize setstate setter shape shuffle shutdown size sort span split splitlines st_atime";
    "st_atime_ns st_blksize st_blocks st_ctime st_ctime_ns st_dev st_gid st_ino st_mode st_mtime st_mtime_ns st_nlink";
    "st_rdev st_size st_uid start startswith step stop strerror strftime strides string strip strptime sub subgroup submit";
    "subn suboffsets subtract swapcase symmetric_difference symmetric_difference_update task_done tb_frame tb_lasti";
    "tb_lineno tb_next tell text text_factory throw time timestamp timetuple timetz title tm_gmtoff tm_hour tm_isdst";
    "tm_mday tm_min tm_mon tm_sec tm_wday tm_yday tm_year tm_zone to_bytes tobytes today tofile tolist toordinal toreadonly";
    "total total_changes total_seconds tounicode translate triangular truncate typecode tzinfo tzname unconsumed_tail";
    "uniform union unpack unpack_from unused_data update upper utc utcfromtimestamp utcnow utcoffset utctimetuple value";
    "values vonmisesvariate wait wait_for weekday weibullvariate with_traceback writable write write_through writelines";
    "writerow writerows year zfill";
  ];
  t
let is_built_in n = String.starts_with ~prefix:"__" n || Hashtbl.mem built_in n

(* The classes of the program that define a name, in their bodies or by a store to self: one entry a definition of a class *)
let definers : (string, string) Hashtbl.t = Hashtbl.create 256
(* ... and those of the standard modules, with the module's C++ name *)
let definers_std : (string, string * string) Hashtbl.t = Hashtbl.create 256

(* Whether the program may reach an object's attributes by no name written there: vars(o), o.__dict__ *)
let by_dict = ref false
let by_dict_std : string list ref = ref []   (* (the standard modules whose code does, by their C++ names) *)

(* The names that a store may put on an object of a class that does not define them (Types.note_reach), and those whose read was
   taken for a proof of the object's class (Check_attributes.prove), in this load; and those that were both in one, in all the loads
   of the program: no proof *)
let given : (string, unit) Hashtbl.t = Hashtbl.create 64
let proofs : (string, unit) Hashtbl.t = Hashtbl.create 64
let no_proof : (string, unit) Hashtbl.t = Hashtbl.create 64

(* Whether the program that was just checked rests on a proof that is none: it is loaded again without *)
let disproved () =
  Hashtbl.fold (fun n () any -> if Hashtbl.mem given n && not (Hashtbl.mem no_proof n) then (Hashtbl.replace no_proof n (); true) else any) proofs false

(* The files and places of the reads and calls by name whose value the compiler checks itself (Unchecked does not report the check) *)
let checked : (string * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 64

let reset () = List.iter Hashtbl.reset [ given; proofs ]; Hashtbl.reset checked; Hashtbl.reset definers; Hashtbl.reset definers_std; by_dict := false; by_dict_std := []

module A = Syntax.Ast
module W = Syntax.Ast_walk

(* Of a module of the program, or of the standard module [std] *)
let note ?std (body : A.stmt list) =
  let rec expr (e : A.expr) =
    (match e.desc with A.Attribute (_, "__dict__") | A.Name "vars" -> (match std with None -> by_dict := true | Some m -> if not (List.mem m !by_dict_std) then by_dict_std := m :: !by_dict_std) | _ -> ());
    List.iter expr (W.children e) in
  let rec stores add (s : A.stmt) =
    let rec target (t : A.expr) = match t.desc with
      | A.Attribute ({ desc = A.Name "self"; _ }, n) -> add n
      | A.Tuple ts | A.List ts -> List.iter target ts
      | A.Starred t -> target t
      | _ -> () in
    (match s.s with
     | A.Assign (ts, _) -> List.iter target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
     | _ -> ());
    List.iter (List.iter (stores add)) (match s.s with A.FunctionDef f -> [ f.body ] | _ -> W.blocks s) in
  let rec stmt (s : A.stmt) =
    List.iter expr (W.own_exprs s);
    (match s.s with
     | A.ClassDef c ->
       let own = Hashtbl.create 16 in
       let add n = Hashtbl.replace own n () in
       Hashtbl.iter (fun n () -> add n) (W.assigned_names c.cbody);
       List.iter (fun (b : A.stmt) -> stores add b; match b.s with A.ClassDef k -> add (Syntax.Nested.own_name k.cname) | _ -> ()) c.cbody;
       Hashtbl.iter (fun n () -> match std with None -> Hashtbl.add definers n c.cname | Some m -> Hashtbl.add definers_std n (c.cname, m)) own;
       Option.iter (fun o -> let n = Syntax.Nested.own_name c.cname in match std with None -> Hashtbl.add definers n o | Some m -> Hashtbl.add definers_std n (o, m)) (Syntax.Nested.outer c.cname)
     | _ -> ());
    List.iter (List.iter stmt) (match s.s with A.FunctionDef f -> [ f.body ] | A.ClassDef c -> [ c.cbody ] | _ -> W.blocks s) in
  List.iter stmt body
