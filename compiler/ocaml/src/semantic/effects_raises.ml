(* SPDX-License-Identifier: MIT *)
(* Effects (Effects): which exceptions an operation, an expression or a statement may raise, with those of the
   functions it calls. *)

open Hir
open Effects_stack

(* The classes the claims and the effects report leave out (4.5): those of the depth count and
   the safe points, RecursionError (4.3) and KeyboardInterrupt (4.6), and the texts'. *)
let counted_raises = [ Exceptions.recursion_error; Exceptions.keyboard_interrupt; unwritten; too_long; unordered ]

(* The functions and methods on a cycle of script-to-script calls the compiler sees: the cycles
   above without those through the host. A host function that re-enters script code does call
   back into it (emit -> on_bounce -> update is a real cycle), but that edge is left out here:
   a cycle through it is not reported, an accepted false negative (SPEC.md 8.1 item 3), which
   is what the cpython-may-diff warning of a recursive function reads; the depth counting reads
   [recursive], which counts the host's re-entry. *)
let script_recursive : (string, unit) Hashtbl.t = Hashtbl.create 8
let is_script_recursive_func (f : func) = Hashtbl.mem script_recursive (func_key f)
let is_script_recursive_meth (m : meth) = Hashtbl.mem script_recursive (meth_key m)

(* [a], and what [b] has beside it, in the order of each. The analysis joins sets of a hundred classes some ten million times in a large
   program: a class that is in [a] has the number of this call as its mark. Most calls go on from what the last one gave, whose classes have
   theirs already. *)
let joining = ref (-1)
let joined : cls list ref = ref []   (* (the classes whose mark is [joining]) *)
let union a b =
  if a == b then a
  else match b with
    | [] -> a
    | [ c ] when !joined != a && List.memq c a -> a
    | _ ->
      if a == [] || !joined != a || !joining <> !last_mark then begin
        joining := new_mark ();
        List.iter (fun c -> c.mark <- !joining) a
      end;
      let now = !joining in
      let rec more found = function
        | [] -> found
        | c :: rest -> if c.mark = now then more found rest else (c.mark <- now; more (c :: found) rest) in
      match more [] b with
      | [] -> joined := a; a
      | found -> let all = a @ List.rev found in joined := all; all

(* Answers about a class that do not change within a computation ([keeping], raises_and_fails), which asks them of every
   expression at each round: by the class and a name. *)
let kept_answers : (string * string, cls * bool) Hashtbl.t list ref = ref []
let keep_answer table (c : cls) name f =
  match !kept_answers with
  | [] -> f ()
  | tables ->
    let t = List.nth tables table in
    let k = (c.cname, name) in
    match List.find_opt (fun (d, _) -> d == c) (Hashtbl.find_all t k) with
    | Some (_, r) -> r
    | None -> let r = f () in Hashtbl.add t k (c, r); r
let forget_kept = ref (fun () -> ())   (* (kept_dunders, below) *)
let keeping_answers f =
  let before = !kept_answers in
  kept_answers := [ Hashtbl.create 256; Hashtbl.create 256 ];
  !forget_kept ();
  Fun.protect ~finally:(fun () -> kept_answers := before; !forget_kept ()) f

(* What the runtime runs of the program's code: classes_in, runtime_dunder, default_runs *)
include Runtime_calls

(* The methods a dataclass generates (Hir.cls.deq, dhash, drepr: eq_, hash and repr_ in the C++),
   which have no HIR body: each a node of the recursion test (Callgraph.S, numbered below 0) whose
   callees are what it runs on the fields (item 1), and which counts its depth when it is on
   a cycle (a dataclass nested through its own fields: CPython raises RecursionError). [name]:
   "__eq__", "__hash__" or "__repr__" (which the default __str__ and __format__ run). *)
let generated_dunder_name name =
  match name with "__str__" | "__format__" -> "__repr__" | n -> n

let generator_of (c : cls) name =
  Types.generated_by (fun g -> match name with "__eq__" -> g.deq | "__hash__" -> g.dhash | "__repr__" -> g.drepr | _ -> false) name c

let generates (c : cls) name = generator_of c name <> None

let generated_key (c : cls) name = let g = Option.value (generator_of c name) ~default:(generic_of c) in String.concat "" [ "g:"; g.cmod; ":"; g.cname; "."; name ]

let generated_nodes : (string, int) Hashtbl.t = Hashtbl.create 8
let generated_of : (int, cls * string) Hashtbl.t = Hashtbl.create 8

let generated_node (c : cls) name =
  let name = generated_dunder_name name in
  if not (generates c name) then []
  else begin
    let k = generated_key c name in
    match Hashtbl.find_opt generated_nodes k with
    | Some n -> [ Callgraph.S n ]
    | None ->
      let n = -1 - Hashtbl.length generated_nodes in
      Hashtbl.replace generated_nodes k n;
      Hashtbl.replace generated_of n (Option.get (generator_of c name), name);
      [ Callgraph.S n ]
  end

(* Whether the generated [name] of [c] is on a cycle (it counts its depth: Lower.Decls). *)
let is_recursive_generated (c : cls) name =
  keep_answer 0 c name @@ fun () ->
  let k = generated_key c name in
  let r = Hashtbl.mem recursive k in
  Facts.note "generated-recursive" k (fun () -> fact_bool r); r

(* What the runtime runs for [name] on an object of [c], for the recursion test: the method
   (runtime_dunder), or the one the dataclass generates, its own or a subclass's (the object may
   be of a dataclass derived from [c], whose generated method overrides). *)
let runtime_runs (c : cls) name =
  let rec generated (c : cls) = generated_node c name @ List.concat_map generated (generic_of c).subclasses in
  runtime_dunder c name @ generated c

(* The classes of the keys and elements a value of type [t] hashes when it is compared: a dict's
   keys, a set's elements (== of two dicts looks each key up in the other). *)
let rec hashed_in (t : ty) =
  match t with
  | TDict (k, v) | TDictView (_, k, v) -> classes_in k @ hashed_in v
  | TSet x | TFrozenSet x -> classes_in x
  | TList x | TTupleOf x | TOptional x | TMaybe x -> hashed_in x
  | TTuple xs | TUnion xs -> List.concat_map hashed_in xs
  | _ -> []

(* What super().__init__(...) runs of [m]: the __init__ a dataclass generates (Hir.is_dinit)
   has no body, and runs its __post_init__. *)
let base_init_runs (m : meth) = if is_dinit m then find_method m.mcls "__post_init__" else Some m

(* What resuming a generator or coroutine known only by its type may raise: what any
   generator of the program raises (their union, kept by the fixed point of [run]). *)
let any_generator_raises : cls list ref = ref []

(* The exception classes the program's hosts declare in their stubs (a host class deriving from
   BaseException): what a host may give a waiter besides what the waited task raised. *)
let host_exceptions () =
  List.filter (fun (c : cls) -> c.chost <> None && subclass c Exceptions.base_exc) (List.rev !all_classes)

(* What a host function or a host class's method may raise (SPEC.md 5.2 B4, H1): any
   class, which the effects count as Exception and the classes under BaseException the hosts
   declare (a scheduler's cancellation); a method its stub claims @noraise (B5) raises nothing
   of its own. *)
let host_raised () = Exceptions.exc :: List.filter (fun c -> not (subclass c Exceptions.exc)) (host_exceptions ())

(* Whether a host's parameter of type [t] takes an int as a std::int64_t: one past 64 bits is an
   OverflowError of the call (snakehead::host_int). *)
let rec converts_int (t : ty) =
  match t with
  | TInt -> true
  | TOptional t | TList t | TTupleOf t -> converts_int t
  | TUnion ts -> List.exists converts_int ts
  | _ -> false

(* A call of a claimed method may raise that OverflowError, which is the call's and not the method's.
   (A virtual one's arguments pass as they are; an item's index is tested against the length.) *)
let claimed_raises_overflow (m : meth) =
  !Syntax.Int_mode.bigint && m.mnoraise <> None && not m.mvirtual
  && (match m.mhost with Some h -> not (Hashtbl.mem host_unchecked h.cpp) | None -> false)
  && List.exists (fun (p : param) -> converts_int p.pty) m.msig.params

(* While the raise sets are found that error is a class of its own below OverflowError, by which the
   check of a @noraise claim knows it: the sets count it wherever the argument's form does not show
   that it fits, and the check asks the function's ranges too (converted_site). claims_and_rules ends that. *)
let converted = { Exceptions.overflow with base = Some Exceptions.overflow }
let converting = ref false
let settled rs =
  if List.memq Exceptions.overflow rs then List.filter (fun c -> c != converted) rs
  else List.map (fun c -> if c == converted then Exceptions.overflow else c) rs

let host_own_raises (m : meth) =
  if m.mnoraise = None then union m.mraises (host_raised ())
  else if claimed_raises_overflow m then union m.mraises [ (if !converting then converted else Exceptions.overflow) ]
  else m.mraises
let own_raises (m : meth) = if m.mhost <> None then host_own_raises m else m.mraises

(* What a job's result() may raise: what any function the program submits as a job raises
   (their union, kept by the fixed point of [run] with the generators' set). *)
let job_raises : cls list ref = ref []

(* PEP 479: a StopIteration leaving a generator's or coroutine's body is a RuntimeError where it
   leaves (snakehead::suspending), so its resumption raises that instead. *)
let pep479 (r : cls list) =
  if List.exists (fun c -> subclass c Exceptions.stop_iteration) r then
    union (List.filter (fun c -> not (subclass c Exceptions.stop_iteration)) r) [ Exceptions.runtime_error ]
  else r

(* What the runtime raises for a resumption of any generator: ValueError for one that is running,
   and in a program with threads RuntimeError for one another thread made (SPEC.md 5.3). *)
let resumption_errors () =
  if !Syntax.Threads.on then [ Exceptions.value_error; Exceptions.runtime_error ] else [ Exceptions.value_error ]

(* What resuming the generator (or coroutine) an expression gives may raise: one known only by
   its type may be running already (ValueError, "generator already executing"). *)
let resumed_raises (g : expr) =
  match g.e with
  | Call ((Func ({ generator = Some _; _ } as f) | Generic (({ generator = Some _; _ } as f), _)), _, _) ->
    Facts.note "resumed-raises" (fact_func_key f) (fun () -> fact_names f.raises);
    f.raises
  | _ ->
    Facts.note "generator-raises" "-" (fun () -> fact_digest (fact_names !any_generator_raises));
    union !any_generator_raises (resumption_errors ())

(* What a call of a function value may raise flows through its type: each function type the
   program makes values of (closures, functions, bound methods) with the user exceptions those
   values may raise, a fixed point with the rest. A call of a value of type t may raise what
   any value of t may: the type is all the call knows of the value. Type parameters match any
   type (a generic function calls whatever it is passed). *)
let fn_raises : (ty * cls list) list ref = ref []

(* Whether the program loads modules while it runs (importlib.import_module): a function value may then be a module's,
   and an operation on an Any may run a module's code, which raises whatever it likes (docs/design/vm-in-programs.md, 3).
   Set by Front. Lifetime: one program. *)
let loads = ref false
(* Whether objects of classes that this compilation does not see come here: of the modules it loads, or, in one of those, of the program *)
let is_loaded : (unit -> bool) ref = ref (fun () -> false)   (* (Front_units.loaded) *)
let meets_others () = !loads || !is_loaded ()

(* The whole-program raise tables a lowering reads through a value's type or a generator's
   resumption: recorded as one digest each, since a record re-derived later reads the same
   tables (B6). *)
let note_raise_tables () =
  Facts.note "fn-raises" "-" (fun () ->
      fact_digest (String.concat "\n"
                     (List.sort compare (List.map (fun (t, cs) -> ty_name t ^ "=" ^ fact_names cs) !fn_raises))));
  Facts.note "generator-raises" "-" (fun () -> fact_digest (fact_names !any_generator_raises));
  Facts.note "job-raises" "-" (fun () -> fact_digest (fact_names !job_raises))

(* (asked of every call of a function value, again at each round, and a large program makes values of a thousand function types:
   what it found is kept by the type while [fn_raises] is the same list) *)
let kept_value_raises : (cls list Types.by_function * (int, ty * cls list) Hashtbl.t) ref = ref (Types.by_function !fn_raises, Hashtbl.create 1)
let value_raises (t : ty) =
  note_raise_tables ();
  if (fst !kept_value_raises).all != !fn_raises then kept_value_raises := (Types.by_function !fn_raises, Hashtbl.create 64);
  let kept = snd !kept_value_raises and key = Types.shape 3 t in
  let found = match List.find_opt (fun (u, _) -> u == t || equal_ty u t) (Hashtbl.find_all kept key) with
    | Some (_, r) -> r
    | None ->
      let r = List.fold_left union [] (Types.matching (fst !kept_value_raises) t) in
      Hashtbl.add kept key (t, r); r in
  (* (one that dynamic code gave may be any callable, and what it gives back has to be of the type) *)
  let given = Hashtbl.length Types.dynamic_mods > 0 in
  let r = if !loads || !Stdmods.library_alone || given then union [ Exceptions.base_exc ] found else found in
  if !Facts.enabled then Facts.note "value-raises" (ty_name t) (fun () -> fact_names r);
  r

let runtime_raises_ (call : bcpp) =
  let open Exceptions in
  let name = match call with CFunc n -> n | CMethod n -> n | CForm -> "" in
  let prefix p = String.length name >= String.length p && String.sub name 0 (String.length p) = p in
  let suffix x = String.length name >= String.length x && String.sub name (String.length name - String.length x) (String.length x) = x in
  let unicode_decode = find "UnicodeDecodeError" and unicode_encode = find "UnicodeEncodeError" in
  match name with
  | "snakehead::parse_int" | "snakehead::parse_float" | "snakehead::chr" | "snakehead::pow_mod"
  | "snakehead::str_maketrans" | "snakehead::str_translate" | "snakehead::bytes_maketrans" | "translate" | "index" | "py_index" | "snakehead::py_index"
  | "snakehead::py_remove" | "split" | "slice" | "set_slice" | "erase_slice" | "append" | "insert"
  | "snakehead::list_min" | "snakehead::list_max" | "snakehead::list_min_by" | "snakehead::list_max_by"
  | "snakehead::list_min_less" | "snakehead::list_max_less"
  | "snakehead::min_by" | "snakehead::max_by" | "rsplit" | "partition" | "rpartition" | "rindex" -> [ value_error ]
  | "snakehead::threading::lock_acquire" | "snakehead::threading::thread_join" | "snakehead::collect_for" | "snakehead::heap::collect" | "snakehead::heap::freeze" -> [ keyboard_interrupt ]
  | "snakehead::threading::lock_release" | "snakehead::threading::thread_start" -> [ runtime_error ]
  | "snakehead::sys::setrecursionlimit" -> [ value_error; overflow; recursion_error ]
  | "snakehead::int_to_bytes" -> [ value_error; overflow; find "MemoryError" ]
  | "snakehead::int_from_bytes" -> [ value_error ]
  | "snakehead::time::sleep" -> [ value_error; overflow ]   (* a negative time; one past the clock's range *)
  | "ljust" | "rjust" | "center" -> [ type_error ]
  | "find" | "count" -> [ value_error; type_error ]
  | "snakehead::truediv_u64_int" | "snakehead::truediv_wide" -> [ zero_division ]
  | "snakehead::to_int" | "snakehead::round_float" | "snakehead::floor_bits" | "snakehead::ceil_bits" | "snakehead::trunc_bits" | "snakehead::round_bits" ->
    [ value_error; overflow ]
  | "snakehead::round_float_digits" -> [ overflow ]
  | "expandtabs" -> [ overflow ]   (* a tabsize past a C int *)
  | "snakehead::percent_chr" -> [ overflow ]
  | "snakehead::ord" | "snakehead::overload_not_none" | "snakehead::dyn::own_list" -> [ type_error ]
  | "snakehead::divmod_float" | "snakehead::divmod_int" -> [ zero_division ]
  | "snakehead::tuple_index" -> [ index_error ]
  | "snakehead::len_result" -> [ value_error; overflow ]   (* a negative __len__, one past 64 bits *)
  | "snakehead::exception_notes" -> [ attribute_error ]   (* no add_note() yet *)
  | "snakehead::exception_code" -> [ type_error ]   (* a code int | str | None cannot hold *)
  | "snakehead::delitem_u64" -> [ key_error ]
  | "snakehead::key_check" | "snakehead::del_key" | "snakehead::literal_item" -> [ key_error ]
  | "snakehead::int_text" -> []   (* (past 4300 digits it leaves at once: int_text_site) *)
  | "snakehead::free_var" -> [ name_error ]   (* a closure's read of a local not assigned yet *)
  | "pop" | "pop_or_none" | "erase" -> [ index_error; key_error ]
  | "remove" -> [ value_error; key_error ]
  | "clear" -> []
  | "popitem" -> [ key_error ]
  | "contains" | "extend" -> [ value_error; type_error ]
  | "snakehead::list_fsum" -> []
  | "snakehead::sorted" | "sort" -> []
  | "snakehead::sorted_by" | "sort_by" | "snakehead::sorted_less" | "sort_less" -> [ value_error ]   (* list modified during sort *)
  | "snakehead::py_contains" | "snakehead::py_count" -> []
  | _ when prefix "snakehead::overload_member" -> [ type_error ]
  | _ when prefix "snakehead::format_" -> [ value_error ]   (* a format spec it cannot apply *)
  | _ when prefix "snakehead::math::" -> [ value_error; overflow ]
  (* an array's (Array_check): an index, a value its typecode cannot hold or that is not there, bytes
     or an array of another item; a change of length while ffi.from_buffer lends it *)
  | _ when prefix "snakehead::array_" ->
    [ index_error; overflow; value_error; type_error; find "MemoryError" ] @ if Ffi.in_use () then [ find "BufferError" ] else []
  (* a library opened while the program runs (ffi.dlopen): ffi.error is an Exception of cffi's own *)
  | _ when prefix "snakehead::ffi::dlopen" -> [ find "OSError"; type_error; unicode_encode; find "MemoryError" ]
  | "snakehead::ffi::dlclose" -> [ exc ]
  | _ when prefix "snakehead::ffi::library_function" -> [ exc; find "MemoryError" ]
  (* cdata (Cdata_check): an index, a null pointer, an initializer *)
  | _ when prefix "snakehead::ffi::" -> [ index_error; runtime_error; overflow; type_error; value_error; find "MemoryError" ]
  (* a codec named when the program runs: the codec's error, an unknown name or error
     handler (LookupError), a NUL in either (ValueError) *)
  | "decode_named" -> [ unicode_decode; unicode_encode; find "LookupError"; value_error ]
  | "snakehead::encode_named" -> [ unicode_encode; find "LookupError"; value_error ]
  | _ when prefix "decode_" -> [ unicode_decode ]
  | _ when prefix "snakehead::encode_" -> [ unicode_encode ]
  (* bytes(n): a negative count; SPEC.md 4.3's memory rule (CPython's OverflowError for a bytes, a
     MemoryError above 2**60 bytes) *)
  | "snakehead::bytes::of_count" -> [ value_error; find "MemoryError"; overflow ]
  | _ when suffix "::of_count" -> [ value_error; find "MemoryError" ]
  | _ when suffix "::of_ints" || suffix "::fromhex" -> [ value_error ]
  | _ when suffix "_u64" -> [ value_error; key_error ]
  | _ -> [ exc ]

(* The classes the runtime's own functions raise, by their C++ name (Hir.builtin_info.bcall), as
   CPython's do (C1 part 2). Int arithmetic raises none: it wraps (SPEC.md 3.3).
   What runs the program's code (a key function, __eq__) raises what that code does
   (runtime_calls_raises). *)
let rec runtime_raises (call : bcpp) =
  match call with
  | CMethod ("append" | "extend" | "insert" | "pop" | "remove" | "clear" | "erase" | "erase_slice" | "set_slice" as n) when Ffi.in_use () ->
    (* (a bytearray's while ffi.from_buffer lends it) *)
    Exceptions.find "BufferError" :: runtime_raises (CFunc n)
  | _ -> runtime_raises_ call

(* Whether the text of a value of type [t] may hold one of a type that [found] says. *)
let in_text found (t : ty) =
  let seen = ref [] in
  let rec go ?(printed = false) = function   (* (printed: itself, where its __str__ goes first) *)
    | t when found t -> true
    | TList x | TTupleOf x | TOptional x | TSet x | TFrozenSet x -> go x
    | TDict (k, v) | TDictView (_, k, v) -> go k || go v
    | TTuple xs | TUnion xs -> List.exists go xs
    | TClass c when not (List.memq (generic_of c) !seen) -> (
      seen := generic_of c :: !seen;
      (match generator_of c "__repr__" with
       | Some g when not (printed && match find_method c "__str__" with Some m -> not (is_default_text m) | None -> false) ->
         List.exists (fun (f : field) -> f.fopts.frepr && go (Types.member_ty c f.fty)) g.dfields
       | _ -> false)
      || List.exists (fun k -> go ~printed (TClass k)) (generic_of c).subclasses)
    | _ -> false in
  go ~printed:true t

(* Whether it may hold an int past 4300 digits, whose text is CPython's ValueError. *)
let int_in_text = in_text (function TInt | TVar _ -> true | _ -> false)

(* The text of an exception shows its args, which may hold such an int, or one another too deep (RecursionError);
   check_noraise_texts does not look at it. *)
let args_text = [ too_long; Exceptions.recursion_error ]
let exception_in_text = in_text (function TClass c -> subclass c Exceptions.base_exc | _ -> false)
let is_exception_text = function
  | CFunc ("snakehead::exception_str" | "snakehead::exception_repr" | "snakehead::exception_str_or_none" | "snakehead::exception_repr_or_none") -> true
  | _ -> false

(* Whether the method [name] a dataclass generates, [c]'s or a subclass's, reads a field that may be unset
   (Lower.Decls_classes.require_set: AttributeError) *)
let rec generated_reads_unset (c : cls) name =
  keep_answer 1 c name @@ fun () ->
  (match generator_of c name with
   | Some g -> List.exists (fun (f : field) -> (if name = "__repr__" then f.fopts.frepr else f.fopts.fcompare) && checked_field c f.fname <> None) g.dfields
   | None -> false)
  || List.exists (fun s -> generated_reads_unset s name) (generic_of c).subclasses

(* What the __repr__ a dataclass generates raises, [c]'s or a subclass's, behind the default __str__ or
   __format__ of [c]: a field not set, the text of a long int, the depth of a recursive one *)
let generated_text_raises (c : cls) =
  (if generated_reads_unset c "__repr__" then [ Exceptions.attribute_error ] else [])
  @ (if List.exists (fun k -> generates k "__repr__" && is_recursive_generated k "__repr__") (classes_in (TClass c)) then [ Exceptions.recursion_error ] else [])
  @ (if !Syntax.Int_mode.bigint && int_in_text (TClass c) then [ too_long ] else [])
  @ (if exception_in_text (TClass c) then args_text else [])

(* The __repr__ methods it runs of the objects that the fields it shows may hold *)
let generated_text_runs (c : cls) : meth list =
  let seen = ref [] and found = ref [] in
  let rec shown (k : cls) =
    let k = generic_of k in
    if not (List.memq k !seen) then begin
      seen := k :: !seen;
      Option.iter (fun (g : cls) ->
          List.iter (fun (f : field) -> if f.fopts.frepr then List.iter held (classes_in (Types.member_ty k f.fty))) g.dfields) (generator_of k "__repr__");
      List.iter shown k.subclasses
    end
  and held k =
    List.iter (function Callgraph.V m -> if not (List.memq m !found) then found := !found @ [ m ] | _ -> ()) (runtime_dunder k "__repr__");
    shown k in
  shown c;
  !found

(* What a built-in's own error raises (its facts' bfails): CPython's class (runtime_raises for
   the runtime's functions); Exception, which only `except Exception` (or BaseException, or a
   bare except) is taken to catch, for one not listed. A generator's operations, jobs and the
   calls of function values raise what the code they run raises (callee_raises, value_raises). *)
let builtin_raises (b : builtin) =
  if not b.info.bfails then []
  else
    let open Exceptions in
    match b.bk with
    | AssertFail -> [ assertion_error ]
    | EnumOf _ -> [ value_error ]
    | EnumNamed _ -> [ key_error ]
    | StoreFixed _ -> [ overflow ]
    | GenOp _ | JobOp _ -> []
    | JobSubmit -> [ runtime_error ]   (* a submit after shutdown() *)
    | ExecutorNew -> [ value_error ]   (* max_workers <= 0 *)
    | ParseInt | ParseIntBase | ParseFloat | Chr | PowMod -> [ value_error ]
    | FloatToInt | Round -> [ value_error; overflow ]
    | RoundDigits TFloat -> [ overflow ]
    | Ord -> [ type_error ]
    | DivMod _ -> [ zero_division ]
    | DelItem -> [ index_error; key_error ]
    | Hash _ | FrozenSetOf -> []
    | AnyGet _ -> [ type_error; attribute_error ]
    (* dynamic code (docs/design/microcontroller.md, 9.8): an operation may run any method of
       the program and raise what CPython's operations raise; a conversion, a TypeError *)
    | Dyn "builtin:unbound" -> []
    | Dyn _ ->
      let own = List.filter (fun (c : cls) -> c.chost = None && not c.cbuiltin && subclass c base_exc) (List.rev !all_classes) in
      union [ type_error; attribute_error; value_error; index_error; key_error; zero_division; overflow; stop_iteration;
              runtime_error; recursion_error; assertion_error; name_error; not_implemented ] (if !loads || !Stdmods.library_alone then base_exc :: own else own)
    | DynTo _ -> [ type_error ]
    | Narrow _ -> [ type_error ]
    (* SPEC.md 4.3 rows 14 to 23 *)
    | Reflect (("setattr" | "set"), _) -> [ attribute_error; type_error; overflow ]   (* FrozenInstanceError is an AttributeError *)
    | Reflect (("getattr" | "getattr_or" | "get" | "get_optional"), _) -> [ attribute_error; type_error; overflow ]
    | Reflect ("vars", _) -> [ type_error; overflow ]   (* row 22; a u64 field above 2**63 - 1 *)
    | Reflect _ -> [ attribute_error; type_error ]
    | _ -> runtime_raises b.info.bcall

let rec callee_raises_raw = function
  | Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _) -> []   (* making it runs nothing *)
  | Func { extern = Some _; _ } | Generic ({ extern = Some _; _ }, _) -> host_raised ()   (* what the host raised *)
  | Func f | Generic (f, _) -> f.raises
  | Method m ->
    let own = own_raises m in
    let own = List.fold_left (fun acc o -> union acc (callee_raises_raw (Method o))) own m.moverrides in
    let own = if is_default_text m then
        List.fold_left (fun acc h -> if h == m then acc else union acc (callee_raises_raw (Method h))) 
          (List.fold_left (fun acc f -> union acc (callee_raises_raw (Func f))) (union own (generated_text_raises m.mcls)) (enum_texts ~repr:true (TClass m.mcls))) (generated_text_runs m.mcls)
      else own in
    (* a default __format__ or __str__: what it runs, with that method's overrides *)
    List.fold_left (fun acc n -> match n with Callgraph.V r when r != m -> union acc (callee_raises_raw (Method r)) | _ -> acc) own (default_runs m)
  | GenericMethod (m, _) | Super m -> own_raises m   (* never virtual *)
  | Ctor (c, _) -> ( match ctor_meth c with Some m -> own_raises m | None -> [])   (* (a host class's too) *)
  (* each may find the generator running (ValueError) *)
  | Builtin { bk = GenOp "send"; _ } ->   (* a value sent to a just-started generator *)
    union !any_generator_raises (union [ Exceptions.stop_iteration; Exceptions.type_error ] (resumption_errors ()))
  | Builtin { bk = GenOp ("next" | "throw"); _ } -> union !any_generator_raises (union [ Exceptions.stop_iteration ] (resumption_errors ()))
  | Builtin { bk = GenOp "close"; _ } -> union !any_generator_raises [ Exceptions.runtime_error; Exceptions.value_error ]   (* GeneratorExit ignored *)
  | Builtin { bk = GenOp _; _ } -> union !any_generator_raises (resumption_errors ())
  | Builtin { bk = JobOp "result"; _ } -> union !job_raises [ Exceptions.runtime_error ]   (* a job a fatal error stopped *)
  | Builtin b -> builtin_raises b

(* The objects whose text the runtime makes (snakehead::str_text, behind a union or a `T | None`
   printed, passed to str() or formatted): it calls their str_() itself, where no check follows
   for a user exception, and it knows no __format__. The class, whether it was formatted, and
   where, in which module. *)
let runtime_text : (cls * bool * Syntax.Ast.loc * string) list ref = ref []

let note_runtime_text (c : cls) ~formatted loc =
  let c = generic_of c in
  if not (List.exists (fun (k, f, l, _) -> k == c && f = formatted && l = loc) !runtime_text) then
    runtime_text := (c, formatted, loc, !cur_mod) :: !runtime_text

(* What a callee may raise or fail, recorded for the lowering that read it (B6): the key
   is the callee's entity, the value its fact. The raw forms above are the computation; these
   wrappers are what the rest of the compiler calls. *)
let callee_key (c : callee) =
  match c with
  | Func f | Generic (f, _) -> fact_func_key f
  | Method m | GenericMethod (m, _) | Super m -> meth_key m
  | Ctor (k, _) -> "c:" ^ k.cmod ^ "." ^ k.cname
  | Builtin _ -> "-"

let callee_raises c =
  let r = callee_raises_raw c in
  (match c with Builtin _ -> note_raise_tables () | _ -> Facts.note "raises" (callee_key c) (fun () -> fact_names r));
  r

let callee_fails_raw = function
  | Builtin b -> b.info.bfails
  | Func f | Generic (f, _) -> f.fails || f.extern <> None
  | Method m -> m.mfails || List.exists (fun o -> o.mfails) m.moverrides
  | GenericMethod (m, _) | Super m -> m.mfails
  | Ctor (c, _) -> ( match ctor_meth c with Some m -> m.mfails | None -> false)

let callee_fails c = let r = callee_fails_raw c in Facts.note "fails" (callee_key c) (fun () -> fact_bool r); r

(* Whether the ints of a host call's argument fit 64 bits, by its form, or by [known] of an int in it *)
let rec fits_host ?(known = fun (_ : expr) -> false) (x : expr) =
  let fits = fits_host ~known in
  (not (converts_int x.ty))
  || (match x.e with
      | Int _ | Call (Builtin { bk = Len | Ord; _ }, _, _) -> true
      | Local v when v.raw -> true
      | Const { kvalue; _ } when fits kvalue -> true
      | Neg { e = Int n; _ } when n <> Int64.min_int -> true
      | Widen { ty = TFixed k; _ } when k <> U64 -> true
      | ToUnion (_, x) -> fits x
      | Pack items -> List.for_all (fun (x, spread) -> (not spread) && fits x) items
      | ListLit xs -> List.for_all fits xs
      | _ -> x.ty = TInt && known x)

(* The host's method claimed @noraise that a call is of, where it converts an int, and the arguments of
   its parameters *)
let claimed_host (c : callee) (xs : expr list) =
  let of_ (m : meth) xs = if claimed_raises_overflow m then Some (m, xs) else None in
  match (c, xs) with
  | (Method m | Super m), _ :: xs when m.mhost <> None -> of_ m xs
  | Ctor (k, _), xs -> (match ctor_meth k with Some ({ mhost = Some _; _ } as m) -> of_ m xs | _ -> None)
  | _ -> None

(* A call of a built-in that cannot raise with these arguments: str.expandtabs(n) of a constant n
   within a C int. *)
let call_cannot_raise (c : callee) (xs : expr list) =
  match (c, xs) with
  | _ when (match claimed_host c xs with Some (m, xs) -> m.mraises = [] && List.for_all (fun x -> fits_host x) xs | None -> false) -> true
  | Builtin { info = { bcall = CMethod "expandtabs"; _ }; _ }, [ _; n ] -> (
    match Types.const_value n with
    | Some v -> Int64.compare v 2147483647L <= 0 && Int64.compare v (-2147483648L) >= 0
    | None -> false)
  (* xs.pop() of a list proven not to be empty *)
  | Builtin { info = { bcall = CMethod "pop"; _ }; _ }, [ l ] -> Relations.nonempty l
  (* the library compiled apart (Library_apart) uses cffi's buffers whatever its user does, which keep a bytearray's size and no list's: a
     list's append would have a test in every program (runtime_raises) *)
  | Builtin { info = { bcall = CMethod ("append" | "insert" | "clear" as n); _ }; _ }, { ty = TList _; _ } :: _ when !Stdmods.library_alone ->
    Hashtbl.length Types.dynamic_mods = 0 && runtime_raises_ (CMethod n) = []
  | _ -> false

(* A divisor known not to be zero (a constant). *)
let rec nonzero_constant (e : expr) =
  match e.e with
  | Float (f, _) -> f <> 0.0
  | Int n -> n <> 0L
  | Const { kvalue; _ } -> nonzero_constant kvalue
  | BigInt n -> Syntax.Bigint.sign n <> 0
  (* 2**64, which is 0 where an int has 64 bits *)
  | (Neg _ | Arith _) when Types.int_folded e ->
    if !Syntax.Int_mode.bigint then (match Types.const_big e with Some n -> Syntax.Bigint.sign n <> 0 | None -> false)
    else (match Types.const_value e with Some n -> n <> 0L | None -> false)
  | Neg x | ToFloat x | Widen x -> nonzero_constant x
  | _ -> false

(* A constant 2, as an exponent: what the square is for *)
let rec two (e : expr) =
  match e.e with
  | Float (f, _) -> f = 2.0
  | Int n -> n = 2L
  | Const { kvalue; _ } -> two kvalue
  | ToFloat x | Widen x -> two x
  | _ -> false

(* A divisor that is not zero: a constant, or a value relations prove (docs/design/relations.md) *)
let nonzero (e : expr) = nonzero_constant e || Relations.nonzero e

(* A shift's count that is not negative, likewise *)
let count_ok (n : expr) =
  (match Types.const_value n with Some c -> Int64.compare c 0L >= 0 | None -> false) || Relations.nonnegative n

(* xs[i], by its container operand: an index proven to be inside raises nothing *)
let index_ok (l : expr) = match Relations.index l with Relations.Inside | Safe -> true | Kept _ -> false
(* The ranges of the function being looked at (I2), computed once for its body: what its int
   expressions may be, for the raises and the allocations below. *)
let cur_ranges : Ranges.result Lazy.t option ref = ref None

let ranges_cache : Ranges.result Lazy.t By_body.Table.t = By_body.Table.create 64

(* each module's source, by its C++ module name, for the reasons' quotes *)
let mod_texts : (string, loc -> string) Hashtbl.t = Hashtbl.create 8

(* What Field_ranges knows over the whole program, once it does: the ranges of fields, of parameters, of results *)
type whole = { field : cls -> field -> Ranges.range option; given : var -> Ranges.range option; result : callee -> Ranges.range option }
let whole : whole option ref = ref None

let with_ranges (params : param list) (body : stmt list) k =
  if not !Syntax.Int_mode.bigint then k ()
  else begin
    let r =
      match By_body.Table.find_opt ranges_cache body with
      | Some r -> r
      | None ->
        let text = Option.value (Hashtbl.find_opt mod_texts !cur_mod) ~default:(fun _ -> "the expression") in
        let params = List.map (fun (p : param) -> p.pvar) params in
        let r = lazy (match !whole with
            | None -> Ranges.analyse ~text ~params body
            | Some w -> Ranges.analyse ~text ~fields:w.field ~given:w.given ~result:w.result ~params body) in
        By_body.Table.replace ranges_cache body r;
        r
    in
    let saved = !cur_ranges in
    cur_ranges := Some r;
    Fun.protect ~finally:(fun () -> cur_ranges := saved) k
  end

(* Whether x <= y wherever the body [with_ranges] was given evaluates them, by their ranges *)
let always_le (x : expr) (y : expr) =
  match !cur_ranges with
  | None -> false
  | Some r ->
    let of_ (e : expr) = Ranges.of_expr (Lazy.force r) e in
    Ranges.bcmp (of_ x).hi (of_ y).lo <= 0

let is_int_result (t : ty) = match t with TInt | TLiteral (TInt, _) -> true | _ -> false

(* At most how many bits an int expression's value has, where its form alone says so (a constant,
   a length, a range counter, a fixed width, a remainder by a constant, sums and products of
   those); None for any other, which may be of any size. *)
let rec int_bits (e : expr) =
  let both a b f = match (int_bits a, int_bits b) with Some x, Some y -> Some (f x y) | _ -> None in
  match e.e with
  | Int _ | Bool _ -> Some 64
  | Const { kvalue; _ } -> int_bits kvalue
  | Local v when v.raw -> Some 64
  | Widen _ -> Some 64
  | Call (Builtin { bk = Len | Ord; _ }, _, _) -> Some 64
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::Int"; _ } }, [ { ty = TBool; _ } ], _) -> Some 1
  | Neg x -> int_bits x
  | Arith ((Syntax.Ast.Add | Sub), a, b) -> both a b (fun x y -> max x y + 1)
  | Arith (Syntax.Ast.Mult, a, b) -> both a b ( + )
  | Arith (Syntax.Ast.FloorDiv, a, _) -> Option.map (fun x -> x + 1) (int_bits a)
  | Arith (Syntax.Ast.Mod, _, b) -> int_bits b
  | Arith (Syntax.Ast.BitAnd, a, b) ->
    let mask x = match Types.const_value x with Some c when Int64.compare c 0L >= 0 -> true | _ -> false in
    if mask a || mask b then Some 64 else both a b (fun x y -> max x y + 1)
  | _ -> None

(* float(n) and n / m of an int that may be past a float's range: CPython's OverflowError. The
   function's ranges answer where they are known (the raise sets); the lowering, which asks
   without them, may test an operation the raise sets leave out, never the other way round. *)
let float_overflows (e : expr) =
  !Syntax.Int_mode.bigint
  && (match e.ty with TInt | TVar _ -> true | _ -> false)
  && (match int_bits e with Some n -> n > 1000 | None -> true)
  && (match !cur_ranges with
      | Some r when e.ty = TInt -> Ranges.width (Ranges.of_expr (Lazy.force r) e) = Ranges.Tagged
      | _ -> true)

(* Iterating a dict fails (RuntimeError) when the dict gains or loses a key meanwhile. The
   loop body may do that when it writes a dict or calls user code, which may write one. *)
let iterates_dict (x : expr) =
  match (x.ty, x.e) with
  | (TDict _ | TDictView _), _ -> true   (* a view value iterates its dict *)
  | _, Call (Builtin { bk = DictView _; _ }, [ { ty = TDict _; _ } ], _) -> true
  | _ -> false

(* Whether what the runtime does with a value of type [t] may run code of the program: a generator resumed, a function
   called, a method of an object's (its text, a comparison, a hash, its length) *)
let runs_code (t : ty) =
  let rec holds = function
    | TGen _ | TIter _ | TFunc _ | TAny | TVar _ -> true
    | TList x | TTupleOf x | TOptional x | TMaybe x | TSet x | TFrozenSet x -> holds x
    | TDict (k, v) | TDictView (_, k, v) -> holds k || holds v
    | TTuple xs | TUnion xs -> List.exists holds xs
    | _ -> false in
  let written (m : meth) = String.starts_with ~prefix:"__" m.mname && m.mname <> "__init__" && not (is_default_text m) in
  let rec below (c : cls) = List.exists written c.methods || List.exists below c.subclasses in
  let rec above (c : cls) = List.exists written c.methods || (match c.base with Some b -> above (generic_of b) | None -> false) in
  holds t || enum_texts t <> [] || List.exists (fun c -> not c.cbuiltin && (below c || above c)) (classes_in t)

let rec writes_dict_expr (x : expr) =
  (match x.e with
   | Call (Builtin { bk = DictSet | DelItem; _ }, _, _) -> true
   | Call (Builtin { info = { writes_receiver = true; _ }; _ }, { ty = TDict _; _ } :: _, _) -> true
   | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | Operator _ | CallValue _ -> true
   | Call (Builtin { info = { bcall = CFunc ("snakehead::heap::collect" | "snakehead::heap::freeze"); _ }; _ }, _, _) -> true   (* (dropped generators' cleanups) *)
   | Call (Builtin { bk = Len; _ }, [ { ty = TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TFrozenSet _; _ } ], _) -> false
   | Call (Builtin _, _, _) | Format _ | Compare _ | Chain _ | Index _ | Truth _ | Arith _ -> List.exists (fun (y : expr) -> runs_code y.ty) (children x)
   | _ -> false)
  || List.exists writes_dict_expr (children x)

let rec may_write_dict body =
  List.exists (fun (s : stmt) ->
      List.exists writes_dict_expr (stmt_exprs s)
      (* (a yield lets the consumer run, and a loop over a generator its body) *)
      || (match s.s with
          | With _ | Yield _ | YieldFrom _ | Await _ | ForIter _ -> true
          | Unpack _ | AugLocal _ | AugField _ | AugIndex _ | SetIndex _ -> List.exists (fun (x : expr) -> runs_code x.ty) (stmt_exprs s)
          | _ -> false)
      || List.exists may_write_dict (sub_blocks s)) body

(* Whether the loop `for v in x: body` may find its dict changed: by its body, or by another thread *)
let loop_may_change (x : expr) body = iterates_dict x && (!Syntax.Threads.on || may_write_dict body)

(* A field read through a check: it may be read before it is set (Unset). *)
let checked (o : expr) (f : field) = checked_read o f.fname

(* What the arithmetic [op] on operands of type [t] raises of itself (x op y, x op= y): a zero
   divisor, a negative shift count, a float power out of range, the quotient of two ints past a
   float's range ([a], the left operand, tells where it cannot be). Int arithmetic never raises
   OverflowError: it wraps modulo 2**64 (SPEC.md 3.3, 8.1 item 20). [b]: the right operand,
   where a constant tells. *)
let arith_raises ?a (op : Syntax.Ast.binop) (t : ty) (b : expr option) =
  let open Exceptions in
  let divisor = match b with Some b when nonzero b -> [] | _ -> [ zero_division ] in
  let count = match b with Some b when count_ok b -> [] | _ -> [ value_error ] in
  match (op, t) with
  (* a repetition, by SPEC.md 4.3's memory rule: CPython's size check (an OverflowError for str
     and bytes past 2**63 - 1, a MemoryError for the others), a MemoryError above 2**60 bytes *)
  | Syntax.Ast.Mult, (TStr | TBytes) -> [ find "MemoryError"; overflow ]
  | Syntax.Ast.Mult, (TByteArray | TArray _) when Ffi.in_use () -> [ find "MemoryError"; find "BufferError" ]
  | Syntax.Ast.Add, TArray _ -> type_error :: if Ffi.in_use () then [ find "BufferError" ] else []   (* of another typecode *)
  | Syntax.Ast.Add, TByteArray when Ffi.in_use () -> [ find "BufferError" ]   (* (+= while ffi.from_buffer lends it) *)
  | Syntax.Ast.Mult, (TByteArray | TArray _ | TList _) -> [ find "MemoryError" ]
  | (Syntax.Ast.Add | Sub | Mult), (TInt | TVar _) -> []
  | (Syntax.Ast.LShift | RShift), TInt -> count
  | Syntax.Ast.Pow, TInt when (match Option.bind b Types.const_value with Some c -> Int64.compare c 0L >= 0 | None -> false) -> []
  | Syntax.Ast.Pow, (TInt | TVar _) -> [ zero_division; value_error ]
  | Syntax.Ast.Pow, TFloat -> [ overflow; zero_division ]   (* a negative base to a fractional power: a nan (4.3 row 5) *)
  | Syntax.Ast.Div, (TInt | TVar _) when (match a with Some a -> float_overflows a | None -> !Syntax.Int_mode.bigint) -> overflow :: divisor
  | (Syntax.Ast.Div | FloorDiv | Mod), _ -> divisor
  | (Syntax.Ast.LShift | RShift), TFixed _ -> count
  | _ -> []

(* xs * n where one operand is a literal (a list display, a str or bytes constant) and the other a
   constant count small enough that neither CPython's size check nor 2**60 bytes is near: nothing
   raised, as for a constant shift count ([0.1] * 10 under @noraise). *)
let small_repeat (a : expr) (b : expr) =
  let lit (x : expr) = match x.e with ListLit xs -> Some (List.length xs) | Str s -> Some (String.length s) | Bytes s -> Some (String.length s) | _ -> None in
  let small (x : expr) = match Types.const_value x with Some c -> Int64.compare c 0x100000L <= 0 | None -> false in
  (match lit a with Some k -> k <= 0x10000 && small b | None -> false) || match lit b with Some k -> k <= 0x10000 && small a | None -> false

let repeated_ty (t : ty) = match t with TStr | TBytes | TByteArray | TArray _ | TList _ -> true | _ -> false

(* An arithmetic operation the lowering writes as a function whose own result says whether it
   failed, tested where it is (SNK_REQUIRE, in a temporary): / // % ** << >> that may raise
   (arith_raises), and (x << n) & mask with a count that may be negative; not one folded at
   compile time. A divisor that is a constant other than zero keeps the operator, which has no
   test to make (COMPILER.md "Exceptions", question 1, "The forms"). Lexpr and Cpp_shape.needs_pre
   both read it. *)
let arith_tested (e : expr) =
  match e.e with
  | Arith _ when Types.int_folded e -> false   (* folded *)
  | Arith (Syntax.Ast.BitAnd, a, b) when Types.masked_shift e a b <> None ->
    let _, n, _ = Option.get (Types.masked_shift e a b) in
    not (count_ok n)
  | Arith ((Syntax.Ast.Div | FloorDiv | Mod | Pow | LShift | RShift) as op, a, b) -> arith_raises ~a op a.ty (Some b) <> []
  | _ -> false

(* An optional module variable read where a test found it not None, in a program with threads:
   another thread may have stored None since (Lexpr: snakehead::still_object, a TypeError). *)
let optional_global (e : expr) =
  match e.e with
  | Local { vglobal = Some _; vty = TOptional _; _ } -> Syntax.Threads.atomic () && (match e.ty with TOptional _ | TNone -> false | _ -> true)
  | _ -> false

(* Whether an int fits 64 bits for certain, and whether its text has fewer than 4300 digits: by its form, or by
   the ranges of the function being looked at (the lowering, which asks without them, tests more, never less). *)
let int_known bits held (x : expr) =
  not !Syntax.Int_mode.bigint
  || Types.const_value x <> None
  || (match int_bits x with Some n -> n <= bits | None -> false)
  || (match !cur_ranges with
      | Some r when is_int_result x.ty -> held (Ranges.width (Ranges.of_expr (Lazy.force r) x))
      | _ -> false)
let fits_word (x : expr) =
  (match x.e with Widen { ty = TFixed k; _ } -> not (past_int k) | _ -> true) && int_known 64 (fun h -> h = Ranges.H64) x
let short_text (x : expr) = int_known 14000 (fun h -> h <> Ranges.Tagged) x

(* The arguments of a built-in that it takes as a machine integer (a place, a width, a count): an int past 64
   bits is CPython's OverflowError. (A dict's pop() and a set's add() take a key, an int of any size.) *)
let word_arguments (call : bcpp) (xs : expr list) =
  let keyed = match xs with { ty = TDict _ | TSet _; _ } :: _ -> true | _ -> false in
  let at = List.filteri (fun i _ -> match (call, i) with
      | CMethod ("insert" | "pop"), 1 when keyed -> false
      | CMethod ("insert" | "pop" | "zfill" | "center" | "ljust" | "rjust" | "split_whitespace"), 1
      | CMethod ("split" | "rsplit"), 2 | CMethod "replace", 3 -> true
      | CFunc n, 0 -> String.ends_with ~suffix:"::of_count" n
      | CFunc "snakehead::percent_spec", (3 | 5) -> true
      | _ -> false) xs in
  List.filter (fun (x : expr) -> is_int_result x.ty) at

(* Whether what print() writes of [x] holds no lone surrogate for certain, which stdout does not take
   (UnicodeEncodeError) *)
let rec encodes (x : expr) =
  let surrogate s =
    let r = ref false in
    String.iteri (fun i c -> if c = '\xED' && i + 1 < String.length s && Char.code s.[i + 1] >= 0xA0 then r := true) s;
    !r in
  match (x.e, x.ty) with
  | Str s, _ -> not (surrogate s)
  | Format ps, _ -> List.for_all (function FLit s -> not (surrogate s) | FFixed _ -> true | FValue y -> encodes y) ps
  | Call (Builtin { bk = StrOf | ReprOf; _ }, [ y ], _), _ -> encodes y
  | _, (TInt | TFloat | TBool | TNone | TFixed _ | TBytes | TByteArray | TEnum _) -> true
  | _, (TList (TInt | TFloat | TBool | TFixed _) | TTupleOf (TInt | TFloat | TBool | TFixed _) | TSet TInt | TDict (TInt, (TInt | TFloat | TBool))) -> true
  | _, TTuple ts -> List.for_all (function TInt | TFloat | TBool | TNone | TFixed _ -> true | _ -> false) ts
  | _ -> false

let rec holds_any = function
  | TAny -> true
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t -> holds_any t
  | TDict (k, v) | TDictView (_, k, v) -> holds_any k || holds_any v
  | TTuple ts | TUnion ts -> List.exists holds_any ts
  | _ -> false

(* What a built-in raises for its arguments' values, its own table apart (runtime_raises): the text of an int
   past 4300 digits, an int past the machine's. *)
let argument_raises (e : expr) (b : builtin) (xs : expr list) =
  let open Exceptions in
  let long (x : expr) = !Syntax.Int_mode.bigint && int_in_text x.ty && not (is_int_result x.ty && short_text x) in
  let text = match (b.bk, b.info.bcall) with
    | (Print _ | StrOf | ReprOf), _ | _, CFunc "snakehead::int_text" -> List.exists long xs
    | _ -> false in
  let unprinted = match b.bk with Print (false, _) -> not (List.for_all encodes xs) | _ -> false in
  let formatted = match (b.info.bcall, xs) with
    | CFunc "snakehead::format_int", x :: spec when not (fits_word x) -> (
      match spec with   (* (its type's letter: base 2, 8 or 16 has no limit, a float's is to_float's) *)
      | { e = Str s; _ } :: _ when s <> "" -> (
        match s.[String.length s - 1] with
        | 'b' | 'B' | 'o' | 'O' | 'x' | 'X' -> []
        | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%' | 'c' -> [ overflow ]
        | _ -> [ too_long ])
      | _ -> [ value_error; overflow ])
    | _ -> [] in
  let logged = Builtin_facts.logs b && List.exists (fun (x : expr) -> holds_any x.ty)
                                         (match b.info.bcall with CFunc "snakehead::log::emit_bound" -> List.tl xs | _ -> xs) in   (* (a Logger's own values are converted ones) *)
  let shown = is_exception_text b.info.bcall
              || (match (b.bk, b.info.bcall) with
                  | (Print _ | StrOf | ReprOf), _ -> List.exists (fun (x : expr) -> exception_in_text x.ty) xs
                  | _ -> false) in
  union (if shown then args_text else []) @@
  union (if text then [ too_long ] else if unprinted then [ unwritten ] else if logged then [ unordered ] else [])
    (union formatted
       (if List.exists (fun x -> not (fits_word x)) (word_arguments b.info.bcall xs) then [ overflow ] else []))

(* A module variable its module's top may leave unassigned (Hir.var.vmaybe), whose flag each read tests: CPython's
   NameError, or AttributeError for another module's *)
let unassigned (v : var) =
  match v with
  | { vmaybe = true; vglobal = Some md; _ } -> [ (if md = !cur_mod then Exceptions.name_error else Exceptions.attribute_error) ]
  | _ -> []

(* Whether the function being looked at is a generator's (raises_and_fails): a range() loop in one, whose counter is a
   machine integer, ends with an OverflowError where its values pass 64 bits (Lstmt: snakehead::range_cut) *)
let in_generator = ref false
let range_may_cut (v : var) (a : expr) (b : expr) =
  !Syntax.Int_mode.bigint && !in_generator && v.raw && not (int_known 64 (fun h -> h = Ranges.H64) a && int_known 64 (fun h -> h = Ranges.H64) b)

(* An element of the container [l] read or stored where the index or the key may not be there: the
   runtime's forms that say so (list::item, put and the others). *)
let element_tested (l : expr) =
  match l.ty with
  | TList _ | TStr | TTupleOf _ | TBytes | TByteArray | TArray _ | TDict _ -> not (index_ok l)
  | _ -> false

(* An operation whose failure the lowering tests where it is, before its value is read
   (SNK_REQUIRE): arith_tested's, a u64 read as an int, a field read again after a narrowing (a
   union's member, a union narrowed, not None, a subclass), an overload's result, a field read
   that may find it unset, an element read by an index or a key that is not proven to be there.
   Lexpr.tested_read and Cpp_shape.needs_pre both read it. *)
let op_tested (e : expr) =
  arith_tested e
  ||
  match e.e with
  | Widen { ty = TFixed k; _ } when past_int k -> not !Syntax.Int_mode.bigint   (* an int of any size holds it *)
  | UnionGet (x, _) when may_change x -> true
  | UnionCast { e = (Call ((Func _ | Method _ | Super _), _, _) | Operator _); _ } -> true
  | UnionCast x when may_change x -> true
  | NotNone _ | NarrowedAs _ -> true
  | Field (o, _, f) -> checked o f
  | Index (l, _) -> element_tested l
  | Local v -> optional_global e || unassigned v <> []
  | _ -> false

(* What an expression's own operation raises (not its operands'): the classes of the runtime's
   errors (SPEC.md 4.3), left pending where the operation is converted (COMPILER.md "Exceptions",
   question 1, step 3), else jumping to the innermost guard, and caught there by class. *)
let op_raises (e : expr) =
  let open Exceptions in
  match e.e with
  | (Neg _ | Arith _) when Types.int_folded e -> []   (* -1, 2 * 3: folded *)
  | Arith (Syntax.Ast.BitAnd, a, b) when Types.masked_shift e a b <> None ->
    (* (x << n) & mask, unchecked (Types.masked_shift): only a negative count raises *)
    let _, n, _ = Option.get (Types.masked_shift e a b) in
    if count_ok n then [] else [ value_error ]
  | Arith (Syntax.Ast.Mult, a, b) when repeated_ty e.ty && small_repeat a b -> []
  | Arith (Syntax.Ast.Mult, _, b) when repeated_ty e.ty ->
    arith_raises Syntax.Ast.Mult e.ty (Some b)   (* s * n or n * s, xs * n or n * xs *)
  | Arith (op, a, b) -> arith_raises ~a op a.ty (Some b)
  | Index (a, _) when index_ok a -> []
  | Index (a, _) -> (
    match a.ty with
    | TDict _ -> [ key_error ]
    | TList _ | TStr | TTuple _ | TTupleOf _ | TBytes | TByteArray | TArray _ -> [ index_error ]
    | _ -> [ index_error; key_error ])
  | Local v when Hashtbl.mem Defassign.maybe_unbound (v.vid, e.loc) ->   (* dynamic code's, or a closure's: not assigned yet *)
    [ (if Hashtbl.find Defassign.maybe_unbound (v.vid, e.loc) then name_error else find "UnboundLocalError") ]
  | UnionCast { e = (Call ((Func _ | Method _ | Super _), _, _) | Operator _); _ } -> [ type_error ]   (* another member again; an overload's result *)
  | (UnionGet (x, _) | UnionCast x) when may_change x -> [ type_error ]
  | Local v -> (if optional_global e then [ type_error ] else []) @ unassigned v
  | Widen { ty = TFixed k; _ } when past_int k && not !Syntax.Int_mode.bigint -> [ overflow ]   (* past the int's bits *)
  | ToFloat x when float_overflows x -> [ overflow ]   (* the runtime's jump, as an index's (snakehead::to_float) *)
  | NotNone (_, (Attr _ | AttrStore _)) -> [ attribute_error ]   (* None again, an attribute read or stored: CPython's *)
  | NotNone (_, KeyOf) -> [ key_error ]
  | NotNone (_, (Passed | Raises _)) -> [ type_error ]   (* None again, passed on or stored (4.3 row 11) *)
  | Field (o, _, f) when checked o f -> [ attribute_error ]   (* not set yet *)
  | NarrowedAs _ -> [ type_error; attribute_error ]   (* another object again; no such attribute *)
  | Call (Builtin b, xs, _) -> argument_raises e b xs
  | Format ps ->
    let shows found = List.exists (function FValue y -> found y | FLit _ | FFixed _ -> false) ps in
    union (if shows (fun y -> exception_in_text y.ty) then args_text else [])
      (if !Syntax.Int_mode.bigint && shows (fun y -> int_in_text y.ty && not (is_int_result y.ty && short_text y)) then [ too_long ] else [])
  | _ -> []

(* What it is made of: a class raised, or what a function or a method raises, each where it is met first *)
type raised_by = Raised of cls | By_func of func | By_meth of meth
let same_raised a b = match a, b with
  | Raised c, Raised d -> c == d
  | By_func f, By_func g -> f == g
  | By_meth m, By_meth n -> m == n
  | (Raised _ | By_func _ | By_meth _), _ -> false
(* (within [keeping_answers], and while the lowering runs, by the type: a union of a hundred classes asks each of them for each method, to find a few) *)
let kept_dunders : (int * bool option * string list, ty * raised_by list) Hashtbl.t = Hashtbl.create 64
let () = forget_kept := fun () -> Hashtbl.reset kept_dunders
let dunders_raised ?repr names (t : ty) =
  let found = ref [] in
  let add r = if not (List.exists (same_raised r) !found) then found := r :: !found in
  if List.mem "__repr__" names then List.iter (fun f -> add (By_func f)) (enum_texts ?repr t);
  List.iter (fun c ->
      List.iter (fun n ->
          let name = generated_dunder_name n in
          if generated_reads_unset c name then add (Raised Exceptions.attribute_error);
          if generates c name && is_recursive_generated c name then add (Raised Exceptions.recursion_error);
          List.iter (function Callgraph.V m -> add (By_meth m) | _ -> ()) (runtime_dunder c n)) names) (classes_for names t);
  List.rev !found
(* What the methods the runtime calls on the objects [x] may hold raise: __str__, __repr__ and
   __format__ where it makes their text, __eq__ and __hash__ where it compares or hashes them
   (the same methods Callgraph's edges name, calls_of). *)
let dunders_raises ?repr names (x : expr) =
  let by =
    if !kept_answers = [] && (not !Settled.lowering || !Facts.enabled) then dunders_raised ?repr names x.ty
    else
      let key = (Types.shape 3 x.ty, repr, names) in
      match List.find_opt (fun (u, _) -> u == x.ty || equal_ty u x.ty) (Hashtbl.find_all kept_dunders key) with
      | Some (_, l) -> l
      | None -> let l = dunders_raised ?repr names x.ty in Hashtbl.add kept_dunders key (x.ty, l); l in
  List.fold_left (fun acc r -> match r with
      | Raised c -> union acc [ c ]
      | By_func f -> union acc (callee_raises (Func f))
      | By_meth m -> union acc (callee_raises (Method m))) [] by

let text_dunders = [ "__str__"; "__repr__"; "__format__" ]
let key_dunders = [ "__eq__"; "__hash__" ]

(* What == or != runs on its left operand's objects: __eq__, and for != __ne__ (a default
   __ne__ runs __eq__; a class's own, or a subclass's over the default, its own:). *)
let cmp_dunders (op : Syntax.Ast.cmpop) = if op = Syntax.Ast.NotEq then [ "__eq__"; "__ne__" ] else [ "__eq__" ]
(* An order of two values of a type parameter runs the methods of the classes given for it, the left
   one's or the right one's mirrored *)
let compare_dunders (op : Syntax.Ast.cmpop) (a : expr) =
  match (op, a.ty) with
  | (Lt | Gt), TVar _ -> [ "__lt__"; "__gt__" ]
  | (LtE | GtE), TVar _ -> [ "__lt__"; "__le__"; "__ge__" ]   (* (__lt__ tells the classes: Runtime_calls.classes_for) *)
  | _ -> cmp_dunders op
(* What x op= y combines in place that runs the methods of its keys: the element of a set, the key of a dict,
   as a value of that type *)
let combined_keys (s : stmt) : expr list =
  let of_ty (t : ty) = match t with TSet k | TFrozenSet k | TDict (k, _) -> [ mk None_ k s.sloc ] | _ -> [] in
  match s.s with
  | AugLocal (v, _, _) -> of_ty v.vty
  | AugField (_, _, f, _, _) -> of_ty f.fty
  | AugIndex ({ ty = TList t | TDict (_, t); _ }, _, _, _) -> of_ty t
  | _ -> []
(* Whether it stores a value under a key whose methods may raise, after an operation tested by itself *)
let stores_key (s : stmt) = match s.s with
  | AugIndex ({ ty = TDict _; _ }, k, _, _) -> dunders_raises key_dunders k <> []
  | _ -> false
let combined_raises (s : stmt) = List.fold_left (fun acc k -> union acc (dunders_raises key_dunders k)) [] (combined_keys s)
let chain_dunders ops = if List.mem Syntax.Ast.NotEq ops then [ "__eq__"; "__ne__" ] else [ "__eq__" ]

(* The classes whose objects the args of an exception the program makes may hold (`raise B(e)`,
   ValueError(node)), and the __str__ and __repr__ methods of theirs, which the text of that exception
   calls: str(e) shows its args. Lifetime: one program (raises_and_fails). *)
let held_classes : cls list ref = ref []
let held_texts : meth list ref = ref []

(* What a log call runs for the objects its Anys may hold *)
let logged_texts (b : builtin) (xs : expr list) =
  if Builtin_facts.logs b && List.exists (fun (x : expr) -> holds_any x.ty) xs then !held_texts else []

(* The program's methods that the runtime itself calls to evaluate [x], its parts apart: the
   __eq__ and __hash__ of the objects it compares, looks up or holds as keys, the text methods of
   those it formats. *)
let runtime_methods (x : expr) : meth list =
  let of_classes names cs =
    List.concat_map (fun c -> List.concat_map (fun n ->
        List.filter_map (function Callgraph.V m | Callgraph.M m -> Some m | _ -> None) (runtime_dunder c n)) names) cs in
  let of_value names (y : expr) = of_classes names (classes_for names y.ty) in
  let compared names (y : expr) = of_value names y @ of_classes [ "__hash__" ] (hashed_in y.ty) in
  match x.e with
  | Compare ((Syntax.Ast.In | NotIn), a, b) -> of_value key_dunders a @ compared [ "__eq__" ] b
  | Compare ((Syntax.Ast.Is | IsNot), _, _) -> []
  | Compare (op, a, b) -> compared (compare_dunders op a) a @ compared (compare_dunders op b) b
  | Chain (xs, ops) -> List.concat_map (compared (chain_dunders ops)) xs
  | Index (({ ty = TDict _; _ }), k) -> of_value key_dunders k
  | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> of_classes key_dunders (hashed_in a.ty)
  | Call (Builtin b, xs, _) when Builtin_facts.shows b -> List.concat_map (of_value text_dunders) xs @ logged_texts b xs
  | Call (Builtin _, xs, _) -> List.concat_map (of_value key_dunders) (x :: xs)   (* (its result too: a set it makes) *)
  | Format ps -> List.concat_map (function FValue y | FFixed (y, _) -> of_value text_dunders y | FLit _ -> []) ps
  | _ -> []

(* What a == b or a != b of objects that calls their methods (Lexpr's branch: a dataclass's
   generated __eq__, a class's own __eq__ or __ne__) raises of them; it is tested after the call
   (Lexpr, Cpp_shape.needs_pre). *)
let compare_raises (op : Syntax.Ast.cmpop) (a : expr) =
  match a.ty with
  | TClass c when Types.has_gen_eq c || find_method c "__eq__" <> None || (op = Syntax.Ast.NotEq && find_method c "__ne__" <> None) ->
    dunders_raises (cmp_dunders op) a
  | TVar _ when Types.param_methods ~order:(op <> Eq && op <> NotEq) () -> dunders_raises (compare_dunders op a) a
  | _ -> []

let note_held_texts (bodies : stmt list list) =
  let is_exc (c : cls) = subclass c Exceptions.base_exc in
  let held = ref [] and any = ref false and boxed = ref [] and logs = ref false in
  let arg (x : expr) =
    let x = match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y | _ -> x in
    if holds_any x.ty then any := true else List.iter (fun c -> if not (List.memq c !held) then held := c :: !held) (classes_in x.ty) in
  let made (x : expr) = match (x.e, x.ty) with
    | Call (Ctor (c, _), xs, _), _ when is_exc (generic_of c) -> List.iter arg xs
    (* a built-in exception, or BaseException.__init__ (its first argument: self) *)
    | Call (Builtin { info = { args_escape = ArgsStored _; _ }; _ }, xs, _), TClass c when is_exc c -> List.iter arg xs
    | Call (Builtin { info = { bcall = CFunc ("snakehead::set_exception_args" | "snakehead::exception_set_value"); _ }; _ }, _ :: xs, _), _ ->
      List.iter arg xs
    (* a program that logs: a record's values show an object an Any holds by its class's text (snakehead::log::value) *)
    | Call (Builtin { bk = AnyBox; _ }, [ y ], _), _ -> boxed := y :: !boxed
    | Call (Builtin { info = { bcall = CFunc n; _ }; _ }, _, _), _ when String.starts_with ~prefix:"snakehead::log::" n -> logs := true
    | _ -> () in
  (* (iter_stmt visits the comprehensions' statements too) *)
  let block b = List.iter (iter_stmt (fun s ->
      (match s.s with BaseInit (m, xs, _) when is_exc m.mcls -> List.iter arg xs | _ -> ());
      List.iter (iter_expr made) (stmt_exprs s))) b in
  List.iter block bodies;
  if !logs then List.iter arg !boxed;
  (* (a held class's bases too: it may have its text from one of them) *)
  held_classes := List.filter (fun (k : cls) -> not k.cbuiltin && (!any || List.exists (fun h -> subclass k h || subclass h k) !held)) !all_classes;
  held_texts := List.concat_map (fun (k : cls) -> List.filter (fun (m : meth) -> m.mname = "__str__" || m.mname = "__repr__") k.methods) !held_classes

(* Whether the text of an exception shows objects of [c] by the __repr__ @dataclass generates: not
   where that may raise RecursionError, which the use of the text does not test for. *)
let held_by_generated (c : cls) =
  List.memq (generic_of c) !held_classes
  && not (List.exists (fun k -> is_recursive_generated k "__repr__") (classes_in (TClass c)))

(* str(e) or repr(e) of an exception by its args (Builtins.exc_text), where a class of the program
   below the static one, in whichever module, has its own __str__ or __repr__: the methods the
   runtime then finds by the object's class (snakehead::exception_own_str); and those of the
   objects its args may hold (held_texts). *)
let exception_texts (e : expr) : meth list =
  match e.e with
  | Call (Builtin { info = { bcall = CFunc ("snakehead::exception_str" | "snakehead::exception_repr" | "snakehead::exception_str_or_none"
                                           | "snakehead::exception_repr_or_none" as n); _ }; _ }, [ { ty = TClass c | TOptional (TClass c); _ } ], _) ->
    let name = if String.starts_with ~prefix:"snakehead::exception_str" n then "__str__" else "__repr__" in
    let below = List.concat_map (fun (k : cls) ->
        if k.cbuiltin || k == c || not (subclass k c) then [] else List.filter (fun (m : meth) -> m.mname = name) k.methods) !all_classes in
    below @ List.filter (fun m -> not (List.memq m below)) !held_texts
  | _ -> []

(* A dict's views and clear() run no method of its keys. *)
let runs_no_key = function
  | CMethod ("keys" | "values" | "items" | "keys_view" | "values_view" | "items_view" | "clear") | CFunc ("snakehead::same_object" | "snakehead::dyn::own_list") -> true
  | _ -> false

(* What asks a list for its length or its end, or changes it there, and so meets none of its items' methods. Said of the library where it is
   compiled apart alone (Library_apart): any class may be an item there, and what a program compiles by itself stays as it was. *)
let meets_no_item (b : builtin) (xs : expr list) =
  !Stdmods.library_alone && match b.info.bcall, xs with
  | CFunc "snakehead::len", [ { ty = TList _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _; _ } ] -> true
  | CMethod ("append" | "insert" | "pop" | "erase" | "erase_slice"), { ty = TList _; _ } :: _ -> true
  | _ -> false

(* What the runtime runs of the program's code inside the operation [e] itself raises: those
   methods, and the function values a built-in is given (a key=, map()'s function). *)
let runtime_calls_raises (e : expr) =
  match e.e with
  | Call (Builtin { bk = (Print _ | StrOf | ReprOf) as bk; _ }, xs, _) ->
    List.fold_left (fun acc x -> union acc (dunders_raises ~repr:(bk = ReprOf) text_dunders x)) [] xs
  | Call (Builtin _, _, _) when exception_texts e <> [] ->
    List.fold_left (fun acc m -> union acc (callee_raises (Method m))) [] (exception_texts e)
  | Call (Builtin b, xs, _) when runs_no_key b.info.bcall || meets_no_item b xs -> []
  (* what a log call's texts raise stays in the record, but for what is no Exception (sys.exit()'s): snakehead::report_text *)
  | Call (Builtin b, xs, _) when Builtin_facts.logs b ->
    let of_texts = List.fold_left (fun acc x -> union acc (dunders_raises text_dunders x)) [] xs in
    let all = List.fold_left (fun acc m -> union acc (callee_raises (Method m))) of_texts (logged_texts b xs) in
    List.filter (fun c -> not (subclass c Exceptions.exc)) all
  | Call (Builtin _, xs, _) ->
    List.fold_left (fun acc (x : expr) ->
        union acc (union (dunders_raises key_dunders x) (match x.ty with TFunc _ -> value_raises x.ty | _ -> []))) [] xs
  | Format ps ->
    List.fold_left (fun acc p -> match p with FValue y | FFixed (y, _) -> union acc (dunders_raises text_dunders y) | FLit _ -> acc) [] ps
  | Compare (op, a, _) -> dunders_raises (compare_dunders op a) a
  | Chain (xs, ops) -> List.fold_left (fun acc x -> union acc (dunders_raises (chain_dunders ops) x)) [] xs
  | Index (({ ty = TDict _; _ }), k) -> dunders_raises key_dunders k
  | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> dunders_raises key_dunders a
  | _ -> []

(* An operation tested after it (SNK_CHECK), its value in a temporary: one that may leave an exception
   pending and has no form that says so in its result. float(n) has one (Lexpr); a comparison of objects
   that calls their methods is tested by compare_raises' rule. *)
let result_tested (e : expr) =
  match e.e with
  | ToFloat x -> float_overflows x
  | Arith _ -> not (Types.int_folded e) && not (arith_tested e) && (op_raises e <> [] || runtime_calls_raises e <> [])
  | Compare (op, a, _) -> compare_raises op a = [] && runtime_calls_raises e <> []
  | Chain _ | Format _ -> op_raises e <> [] || runtime_calls_raises e <> []
  | _ -> false

(* A change of a list of Anys: a TypeError where typed code holds a copy of it (Hir.lent) *)
let change_raises (t : ty) = match t with
  | TList (TAny | TVar _) when Hashtbl.length Types.dynamic_mods > 0 -> [ Exceptions.type_error ]   (* (a generic function's T may be Any) *)
  | _ -> []

(* What a call leaves pending: what its callee raises, what its arguments' values do (argument_raises), and what
   the runtime runs of the program's code in it. Tested after it. *)
let call_raises (e : expr) =
  match e.e with
  | Call (Builtin { info = { writes_receiver = true; _ }; _ } as c, r :: _, _) when change_raises r.ty <> [] ->
    union (change_raises r.ty) (union (callee_raises c) (union (op_raises e) (runtime_calls_raises e)))
  | Call (c, xs, _) when call_cannot_raise c xs -> []
  | Call (c, _, _) -> union (callee_raises c) (union (op_raises e) (runtime_calls_raises e))
  | _ -> []

(* What a statement's own operation raises (not its expressions'): x op= y, a store into a list,
   an unpacking of a list, a loop over a dict its body may change. *)
let changed_raises (s : stmt) = match s.s with
  | AugLocal ({ vty = t; _ }, _, _) | AugField (_, _, { fty = t; _ }, _, _) | AugIndex ({ ty = t; _ }, _, _, _) | SetIndex ({ ty = t; _ }, _, _) -> change_raises t
  | _ -> []
let stmt_op_raises (s : stmt) =
  let open Exceptions in
  union (union (changed_raises s) (combined_raises s)) @@
  match s.s with
  | AugLocal (v, op, x) -> union (unassigned v) (arith_raises op v.vty (Some x))
  | ForRange (v, a, b, _, _) when range_may_cut v a b -> [ overflow ]
  | AugField (o, _, f, op, x) -> union (if checked o f then [ attribute_error ] else []) (arith_raises op f.fty (Some x))
  | AugIndex (l, k, op, x) ->
    let elt, read = match l.ty with TDict (_, v) -> (v, [ key_error ]) | TList t -> (t, if index_ok l then [] else [ index_error ]) | TByteArray -> (TInt, [ index_error; value_error ]) | TArray t -> (t, [ index_error; overflow ]) | _ -> (TAny, [ index_error; key_error ]) in
    union (union read (arith_raises op elt (Some x))) (match l.ty with TDict _ -> dunders_raises key_dunders k | _ -> [])
  | SetIndex (l, k, _) -> (
    match l.ty with
    | TDict _ -> dunders_raises key_dunders k
    | TList _ when index_ok l -> []
    | TList _ -> [ index_error ]
    | TByteArray -> [ index_error; value_error ]
    | TArray _ -> [ index_error; overflow ]
    | _ -> [ index_error; key_error ])
  | Unpack (_, { ty = TList _; _ }) -> [ value_error ]   (* not as many items as names *)
  | ForList (_, x, b) when loop_may_change x b -> [ runtime_error ]   (* it changed size meanwhile *)
  | _ -> []

(* The truth of what an __exit__ of dynamic code returned, which its with asks when an exception
   leaves the body: the operation, on a value of no effect. None: a bool, or nothing. *)
let exit_truth (exit_ : meth) =
  if exit_.msig.ret <> TAny then None
  else Some (Builtin_facts.call (Dyn "truth") TBool exit_.mloc [ mk None_ TAny exit_.mloc ])

(* Whether a handler never runs: the compiler's own around a generator expression (Check_tools.genexp_body),
   over a body raising ([raised]) no StopIteration. Not a program's own `except StopIteration`: what a
   yield in its body may raise (throw(), a with around a @contextmanager) is in no such set. *)
let idle_handler raised (h : handler) =
  (match h.hvar with Some v -> Context.Hidden.is_genexp_stop v.vname | None -> false)
  && not (List.exists (fun c -> subclass c Exceptions.stop_iteration || subclass Exceptions.stop_iteration c) raised)

let rec expr_raises (e : expr) =
  let sub = List.fold_left (fun acc x -> union acc (expr_raises x)) [] in
  union (union (op_raises e) (runtime_calls_raises e)) @@
  match e.e with
  | Call ((Builtin { bk = GenOp "throw"; _ } as t), ([ _; { ty = TClass c; _ } ] as xs), _) ->   (* the exception thrown may come back *)
    union (sub xs) (union (callee_raises t) [ c ])
  | Call (Builtin { info = { writes_receiver = true; _ }; _ } as c, (x :: _ as xs), _) when change_raises x.ty <> [] ->
    union (sub xs) (union (change_raises x.ty) (callee_raises c))
  | Call (c, xs, _) -> union (sub xs) (if call_cannot_raise c xs then [] else callee_raises c)
  | Operator (_, _, m, a, b) -> union (sub [ a; b ]) (callee_raises (Method m))
  | CallValue (c, xs, _) -> union (sub (c :: xs)) (value_raises c.ty)
  | Comp (b, _) -> block_raises b
  | _ -> sub (children e)

(* a with's __exit__, and the truth of what it returned *)
and exit_raises (exit_ : meth) =
  union (callee_raises (Method exit_)) (Option.fold ~none:[] ~some:expr_raises (exit_truth exit_))

and block_raises body = List.fold_left (fun acc s -> union acc (stmt_raises s)) [] body

and stmt_raises (s : stmt) =
  let r = stmt_raises_ s in
  if polls s then union r [ Exceptions.keyboard_interrupt ] else r

and stmt_raises_ (s : stmt) =
  let own = List.fold_left (fun acc x -> union acc (expr_raises x)) (stmt_op_raises s) (stmt_exprs s) in
  match s.s with
  | Raise (Some { ty = TClass c; _ }, _) -> union own [ c ]
  | Raise (None, Some { vty = TClass c; _ }) -> [ c ]
  | Raise (None, None) -> [ Exceptions.base_exc ]   (* the exception being handled, or RuntimeError *)
  | ForIter (_, g, b) -> union own (union (resumed_raises g) (block_raises b))
  | YieldFrom (g, _) -> union own (resumed_raises g)
  | Yield (_, Some v) when not (holds_none v.vty) -> union own [ Exceptions.type_error ]   (* resumed with None *)
  | Await (w, _) -> (
    match w.ty with
    | TCoro _ -> union own (resumed_raises w)
    (* a host awaitable: the error of the wait, which is what the task waited on raised, or an
       exception class of the host's own (host_exceptions), such as a scheduler's cancellation *)
    | _ -> union own (union !any_generator_raises (host_exceptions ())))
  | Try (b, hs, o, f) ->
    let raised = block_raises b in
    let escaping = List.filter (fun c -> not (List.exists (fun h -> handles h c) hs)) raised in
    List.fold_left union escaping (List.map (fun h -> if idle_handler raised h then [] else block_raises h.hbody) hs @ [ block_raises o; block_raises f ])
  | With (_, _, enter, exit, body) ->
    union own (union (callee_raises (Method enter)) (union (exit_raises exit) (block_raises body)))
  | BaseInit (m, _, _) -> union own (match base_init_runs m with Some r -> r.mraises | None -> [])
  | _ -> List.fold_left (fun acc b -> union acc (block_raises b)) own (stmt_blocks s)

(* Whether [e] reads a field through a check (a comprehension's too): two such reads in one
   expression are evaluated in Python's order (item 6), so the
   AttributeError names the field CPython names. *)
let checked_answers : bool Settled.answers = Settled.answers ()
let rec has_checked_read (e : expr) = Settled.ask checked_answers e @@ fun () ->
  match e.e with
  | Field (o, _, f) when checked o f -> true
  | Comp (b, _) -> List.exists has_checked_read (own_exprs b)
  | _ -> List.exists has_checked_read (children e)

let fails_answers : bool Settled.answers = Settled.answers ()
let rec expr_fails (e : expr) = Settled.ask fails_answers e @@ fun () ->
  let any = List.exists expr_fails in
  match e.e with
  | (Neg _ | Arith _) when Types.int_folded e -> false   (* -1, 2 * 3: folded *)
  | Arith (Syntax.Ast.Mult, a, b) when repeated_ty e.ty && small_repeat a b -> expr_fails a || expr_fails b
  | Arith (Syntax.Ast.Mult, _, _) when repeated_ty e.ty -> true   (* MemoryError, OverflowError (4.3); before n * s's int case *)
  | Arith (Syntax.Ast.BitAnd, a, b) when Types.masked_shift e a b <> None ->
    (* (x << n) & mask, unchecked (Types.masked_shift): only a negative count fails *)
    let x, n, _ = Option.get (Types.masked_shift e a b) in
    expr_fails x || expr_fails n || not (count_ok n)
  | Call (c, xs, _) -> (callee_fails c && not (call_cannot_raise c xs)) || any xs
  (* a == b, a != b calling a method that may raise *)
  | Compare (((Syntax.Ast.Eq | NotEq) as op), ({ ty = TClass _; _ } as a), b) -> compare_raises op a <> [] || any [ a; b ]
  | Index (l, _) when index_ok l -> any (children e)
  | Compare (op, ({ ty = TVar _; _ } as a), b) when compare_raises op a <> [] -> ignore b; true
  | Compare ((Syntax.Ast.Eq | NotEq), ({ ty = TUnion _ | TOptional _; _ } as a), b) -> runtime_calls_raises e <> [] || any [ a; b ]
  | Index _ -> true
  (* int arithmetic wraps (SPEC.md 3.3), as a fixed width does: + - * never fail, a shift only
     on a negative count (a ValueError), ** with a constant exponent that is not negative never *)
  | Arith ((Syntax.Ast.Add | Sub | Mult), a, b) when a.ty = TInt || (match a.ty with TVar _ -> true | _ -> false) ->
    expr_fails a || expr_fails b
  | Arith ((Syntax.Ast.LShift | RShift), ({ ty = TInt | TFixed _; _ } as a), n) ->
    expr_fails a || expr_fails n || not (count_ok n)
  | Arith (Syntax.Ast.Pow, ({ ty = TInt; _ } as a), n) when (match Types.const_value n with Some c -> Int64.compare c 0L >= 0 | None -> false) ->
    expr_fails a || expr_fails n
  | Arith (((Syntax.Ast.Div | Mod | FloorDiv) as op), a, b) ->
    expr_fails a || not (nonzero b) || arith_raises ~a op a.ty (Some b) <> []   (* by zero, past a float's range: an error *)
  | ToFloat x when float_overflows x -> true
  | Arith (Syntax.Ast.Pow, _, _) -> true   (* overflow, zero to a negative power *)
  | Neg x -> expr_fails x
  | UnionCast { e = (Call ((Func _ | Method _ | Super _), _, _) | Operator _); _ } -> true   (* another member again, an overload's result: TypeError *)
  | (UnionGet (x, _) | UnionCast x) when may_change x -> true
  | Local v when optional_global e || unassigned v <> [] -> true
  | Widen { ty = TFixed k; _ } when past_int k && not !Syntax.Int_mode.bigint -> true   (* past the int's bits: OverflowError *)
  | Operator (_, _, m, a, b) -> m.mfails || any [ a; b ]
  | CallValue _ -> true   (* whatever function it holds may fail *)
  | NotNone _ -> true   (* None again: AttributeError or TypeError *)
  | Field (o, _, f) when checked o f -> true   (* not set yet: AttributeError *)
  | HasField _ -> false   (* a test of a set bit; its object is a name, or narrowed where an isinstance() test before it holds *)
  | NarrowedAs _ -> true   (* another object again: TypeError; no such attribute: AttributeError *)
  | Comp (b, _) -> block_fails b
  | _ -> any (children e)

and block_fails body = List.exists stmt_fails body

and stmt_fails (s : stmt) =
  polls s
  || List.exists expr_fails (stmt_exprs s)
  ||
  match s.s with
  | ForList (_, x, b) when loop_may_change x b -> true
  | ForList (_, _, b) -> block_fails b
  | ForIter (_, g, b) -> block_fails b || (match g.e with Call (Func f, _, _) -> f.fails | _ -> true)
  | YieldFrom (g, _) | Await (g, _) -> (match g.e with Call (Func f, _, _) -> f.fails | _ -> true)
  | Yield (_, Some v) -> not (holds_none v.vty)
  | With (_, _, enter, exit, body) -> enter.mfails || exit.mfails || Option.fold ~none:false ~some:expr_fails (exit_truth exit) || block_fails body
  | BaseInit (m, _, _) -> (match base_init_runs m with Some r -> r.mfails | None -> false)
  | AugField (o, _, f, _, _) when checked o f -> true
  | _ -> List.exists block_fails (stmt_blocks s)
