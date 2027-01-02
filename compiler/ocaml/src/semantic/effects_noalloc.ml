(* SPDX-License-Identifier: MIT *)
(* Effects (Effects): what may allocate, for the claim @noalloc and for the collector's safe points. *)

open Hir
open Effects_stack
open Effects_raises

(* -- @noalloc (SPEC.md 4.5, 5) --------------------------------------------------------- *)

(* @noalloc code does not allocate on the script heap (so it adds no work for the collector)
   and calls no host function that can re-enter script code (which may run code that does). It
   is judged on the paths that do not raise: an operation that can raise, or a raise statement,
   does not break it (the exception is allocated only when it is raised). Each function's first
   site that breaks this, in source order, with what it does. *)

let first a b = match a with Some _ -> a | None -> Lazy.force b

let rec first_of f = function [] -> None | x :: xs -> first (f x) (lazy (first_of f xs))

let meth_name (m : meth) = m.mcls.cname ^ "." ^ m.mname

(* what an unsafe site does, as a phrase after "this" *)
let describe (u : unsafe) =
  match u.path with
  | [] -> u.root
  | names -> Printf.sprintf "calls %s, which %s (line %d)" (String.concat ", which calls " names) u.root u.root_at.line

(* a call at [at] to [name], which is unsafe for [u] *)
let via at name (u : unsafe) = { u with at; path = name :: u.path }

let site at root = { at; path = []; root_at = at; root }

(* What a field's default_factory allocates, as @noalloc reports it. *)
let dc_factory_allocates (f : field) =
  let what = match f.fty with TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TTuple _ -> "tuple" | _ -> "value" in
  Printf.sprintf "allocates a %s (the default_factory of field %s)" what f.fname

(* The functions and methods a thread may stop in (find_stops, below), by key. *)
let stopping : (string, unit) Hashtbl.t = Hashtbl.create 64

let may_stop_func (f : func) =
  let r = !Syntax.Threads.on && Hashtbl.mem stopping (func_key f) in
  if !Syntax.Threads.on then Facts.note "may-stop" (fact_func_key f) (fun () -> fact_bool r);
  r

let may_stop_meth (m : meth) =
  let r = !Syntax.Threads.on && Hashtbl.mem stopping (meth_key m) in
  if !Syntax.Threads.on then Facts.note "may-stop" (meth_key m) (fun () -> fact_bool r);
  r

(* The functions and methods a collection may run in (reaches_step below), by key; and, while that
   is worked out, that only a callee that is one of them counts, and an int operation does not. In a
   program with threads the shared heap's collector runs wherever a thread may stop: those too. *)
let step_keys : (string, unit) Hashtbl.t = Hashtbl.create 64
let for_steps = ref false
let func_steps (f : func) =
  let r = Hashtbl.mem step_keys (func_key f) || may_stop_func f in
  Facts.note "steps" (fact_func_key f) (fun () -> fact_bool r); r
(* (a default __str__ or __format__ has no body that says what it runs: the __repr__ or __str__ of the program's, its
   overrides, and those of what a generated one shows) *)
let rec meth_steps (m : meth) =
  let all (r : meth) = List.exists meth_steps (r :: all_overrides r) in
  let r = Hashtbl.mem step_keys (meth_key m) || may_stop_meth m
          || is_default_text m
             && (List.exists (function Callgraph.V r -> r != m && all r | Callgraph.F f -> func_steps f | _ -> false) (Runtime_calls.default_runs m)
                 || List.exists (fun r -> r != m && all r) (generated_text_runs m.mcls)
                 || List.exists func_steps (enum_texts ~repr:true (TClass m.mcls))) in
  Facts.note "steps" (meth_key m) (fun () -> fact_bool r); r
let func_site (f : func) = if !for_steps && f.extern = None && not (func_steps f) then None else f.unsafe
(* What a method the compiler writes, which has no body here, makes: a __str__, __repr__ or __format__ its text. *)
let made_without_body (m : meth) =
  if m.mhost <> None || m.mbody <> [] then None
  else match m.msig.ret with
    | TStr when List.mem m.mname [ "__str__"; "__repr__"; "__format__" ] -> Some "allocates a str"
    | _ -> None
let meth_site (m : meth) =
  if !for_steps && m.mhost = None && not (meth_steps m) then None
  else if m.munsafe <> None then m.munsafe else Option.map (site m.mloc) (made_without_body m)

let meth_unsafe at (m : meth) =
  first (Option.map (via at (meth_name m)) (meth_site m))
    (lazy (first_of (fun (o : meth) -> Option.map (via at (meth_name o)) (meth_site o)) (all_overrides m)))

(* What an operator that gives a value of the type [ty] makes: a new container, text or tuple[T, ...]; a number's
   and an Enum's none (an int's is big_int_site's to say, a type parameter's constrained_site's), nor a tuple of
   fixed length, a value. No `_`: a new type must be judged here; one no operator gives today counts. *)
let rec operator_makes (ty : ty) =
  match ty with
  | TStr -> Some "allocates a str"
  | TBytes -> Some "allocates a bytes"
  | TByteArray -> Some "allocates a bytearray"
  | TArray _ -> Some "allocates an array"
  | TList _ -> Some "allocates a list"
  | TTupleOf _ -> Some "allocates a tuple"
  | TDict _ -> Some "allocates a dict"
  | TSet _ -> Some "allocates a set"
  | TFrozenSet _ -> Some "allocates a frozenset"
  | TInt | TFloat | TBool | TNone | TFixed _ | TEnum _ | TTuple _ | TVar _ -> None
  | TLiteral (t, _) -> operator_makes t
  | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback | TFunc _ | TUnion _ | TMaybe _ | TAny
  | TType _ -> Some "may allocate"

(* x op= y: a list, a bytearray, a set or a dict grows in place, the others are made anew *)
let aug_unsafe loc ty =
  Option.map (site loc) (match ty with
      | TList _ -> Some "grows a list, which can allocate"
      | TByteArray -> Some "grows a bytearray, which can allocate"
      | TArray _ -> Some "grows an array, which can allocate"
      | TDict _ -> Some "grows a dict, which can allocate"
      | _ -> operator_makes ty)

(* What the constructor of a dataclass allocates itself: the value of a field outside __init__
   (init=False) made by a default_factory. *)
let dc_ctor_unsafe at (c : cls) =
  match init_source c with
  | `Gen d -> (
    match List.find_opt (fun f -> (not f.fopts.finit) && f.fopts.ffactory <> None) (generic_of d).dfields with
    | Some f -> Some (site at (dc_factory_allocates f))
    | None -> None)
  | _ -> None

(* -- an int that may be big (docs/design/integers.md 2.7) --------------------------------------

   With big integers on, an operation that makes a new int makes a big one, which allocates, when
   its result leaves the small range; I2's ranges say when it cannot. The ranges of the function
   being looked at, computed once for its body. *)

(* A built-in or a runtime function whose int result is no new big int: one a container, a tuple, a
   generator or a box holds already, or a value that is always a small one (a length, a position, a hash, a count,
   a number, a clock). Every other makes one, so that a new function is not forgotten (makes_int). *)
let int_held_or_small bk (c : bcpp) =
  match bk, c with
  (* (RangeLast: where a loop over reversed(range(n)) begins; the ints a loop over a range gives are not counted either way) *)
  (* (hash() of a str, a tuple or an object is of 64 bits: a big int above 62) *)
  | (Len | Ord | Hash (TInt | TFloat | TBool | TFixed _) | EnumValue | RangeLast | GenOp _ | JobOp _ | AnyGet _ | Narrow _ | DynTo _ | Dyn _ | Reflect _), _ -> true
  | Runtime, CMethod n ->
    List.mem n [ "find"; "rfind"; "index"; "rindex"; "count"; "pop"; "get"; "setdefault" ]
  | Runtime, CFunc n ->
    let under = "snakehead::" in
    let n = if String.starts_with ~prefix:under n then String.sub n 11 (String.length n - 11) else n in
    let n = match String.index_opt n '<' with Some i -> String.sub n 0 i | None -> n in
    List.mem n [ "std::get"; "tuple_index"; "free_var"; "overload_member"; "min_of"; "max_of"; "list_min"; "list_max"; "list_min_or"; "list_max_or";
                 "list_min_by"; "list_max_by"; "min_by"; "max_by"; "pop_u64"; "get_u64"; "setdefault_u64";
                 "Int"; "len_result"; "id_of"; "hash_u64"; "hash_i64"; "int_bit_length"; "int_bit_count"; "int_text"; "sys::getrecursionlimit"; "heap::live_bytes"; "heap::used_bytes"; "heap::collections"; "heap::shared_bytes"; "heap::shared_collections"; "enum_bit_count_"; "py_index"; "py_count"; "index_u64"; "count_u64";
                 "unicode_error_start"; "unicode_error_end"; "traceback_lineno"; "math::frexp_exponent"; "ffi::size_of"; "ffi::size_of_type"; "ffi::offset";
                 "ffi::length"; "ffi::buffer_length"; "ffi::distance";
                 "time::perf_counter_ns"; "time::time_ns" ]
  | _ -> false

(* the operations that make a new int: 2.3's table, int(), round(), sum(), divmod(), abs(),
   pow(), an int of a fixed-width value, a host function's int; not min, max, a conditional
   expression, a copy, a read or a comparison, nor a constant expression, whose value is in the
   program's data (Lexpr_values.big_literal, int_constant) *)
let makes_int (e : expr) =
  match e.e with
  | Arith _ | Neg _ -> is_int_result e.ty && not (Types.int_folded e)
  | Widen y -> is_int_result e.ty && not (is_int_result y.ty)
  | Call (Builtin { bk = DivMod TInt; _ }, _, _) -> true
  | Call (Builtin { bk; info = { bcall; _ } }, _, _) -> is_int_result e.ty && not (int_held_or_small bk bcall)
  | Call (Func { extern = Some _; _ }, _, _) -> is_int_result e.ty
  | _ -> false

let big_why (r : Ranges.range) =
  if Ranges.is_full r then
    Printf.sprintf "may make an int outside the small range ([%s, %s]), a big int, which allocates" (Ranges.show_bound r.lo) (Ranges.show_bound r.hi)
  else
    Printf.sprintf "makes an int that has no range (%s), which may be a big int, which allocates"
      (match r.why with Some w when w <> "" -> w | _ -> "no rule gives it one")

let big_range r = if Ranges.in_small r then None else Some (big_why r)

let big_int_site (e : expr) =
  if !for_steps || not (!Syntax.Int_mode.bigint && makes_int e) then None
  else
    let r = match !cur_ranges with
      | Some r when is_int_result e.ty -> Ranges.of_expr (Lazy.force r) e
      | _ -> Ranges.none "" in
    (* an int of a float: there is a form that makes none (Builtins.float_bits) *)
    let of_float = match e.e with
      | Call (Builtin { bk = FloatToInt | Round; _ }, _, _)
      | Call (Builtin { info = { bcall = CFunc ("snakehead::math::floor" | "snakehead::math::ceil" | "snakehead::math::trunc"); _ }; _ }, _, _) -> true
      | _ -> false in
    Option.map (fun why -> site e.loc (if of_float then "makes an int of a float, which may be a big int, which allocates (a fixed-width conversion right around it, i32(...), makes none)" else why)) (big_range r)

(* A local held as a machine integer whose range goes past the small ints: an int of any size made
   of its value is a big one where the value is (C9b), so it is not the read of the local that makes one but the
   store, the call or the return that takes it as an int *)
let boxed_local (x : expr) =
  match x.e, !cur_ranges with
  | Local v, Some r when !Syntax.Int_mode.bigint && v.vty = TInt -> (
    match Ranges.local (Lazy.force r) v with
    | Some { Ranges.held = Ranges.H64; range; _ } when not (Ranges.in_small range) ->
      Some (site x.loc (Printf.sprintf "makes a big int, which allocates, of `%s`, held as a machine integer whose range ([%s, %s]) goes past the small ints"
                          v.vname (Ranges.show_bound range.lo) (Ranges.show_bound range.hi)))
    | _ -> None)
  | _ -> None

(* ... what an expression or a statement takes as an int (the operands of an operator and of a comparison are
   the machine integer) *)
let boxed_in (e : expr) =
  match e.e with
  | IfExp (_, a, b) -> first_of boxed_local [ a; b ]
  | Call ((Func { extern = None; _ } | Generic ({ extern = None; _ }, _) | Method { mhost = None; _ } | GenericMethod ({ mhost = None; _ }, _)
          | Super { mhost = None; _ } | Ctor ({ chost = None; _ }, _) | Builtin { info = { bcall = CMethod _; _ }; _ }), xs, _) -> first_of boxed_local xs
  | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, xs, _) when List.exists (fun p -> String.starts_with ~prefix:("snakehead::" ^ p) f) [ "min"; "max" ] ->
    first_of boxed_local xs
  | _ -> None

let boxed_by (s : stmt) =
  match s.s with
  | SetField _ | SetIndex _ | Return _ -> first_of boxed_local (stmt_exprs s)
  | Assign (v, x) when (match !cur_ranges with
      | Some r -> (match Ranges.local (Lazy.force r) v with Some { Ranges.held = Ranges.H64; _ } -> false | _ -> true)
      | None -> true) -> boxed_local x
  | _ -> None

(* Whether a loop over a range may give ints past the small ones, which its own step makes: from a small start and
   by a step of 32 bits it would have to run 2**30 times first. (@noalloc does not count them: SPEC.md 4.5.) *)
let range_makes (s : stmt) =
  match s.s, !cur_ranges with
  | ForRange (_, a, b, step, _), Some r when !Syntax.Int_mode.bigint ->
    let small x = Ranges.in_small (Ranges.of_expr (Lazy.force r) x) in
    (* (a loop does not count from there to the end of the small ints: not where the program's calls say that it begins beside it) *)
    let far x = !whole = None || Ranges.within (Syntax.Bigint.neg (Syntax.Bigint.pow2 61)) (Syntax.Bigint.pow2 61) (Ranges.of_expr (Lazy.force r) x) in
    not (small a && (small b || (Int64.abs step < 0x1_0000_0000L && far a)))
  | _ -> false

(* The type parameters in scope where a body is looked at. *)
let cur_tparams : Syntax.Ast.type_param list ref = ref []

(* An operation on values of a constrained type parameter gives a value of it (T: (int, str):
   a + b): it does what it does for each of the constraints. The checker allows one only where
   those are int, float, str and bool (Check_operators.check_binop), and an int of it has no range. Read
   from the parameter as it is written, which the HIR keeps: a constraint under another name (an
   alias) is taken for a str, which always allocates. *)
let constrained_site at (t : ty) =
  match t with
  | TVar n ->
    let cs =
      match List.find_opt (fun (p : Syntax.Ast.type_param) -> p.tname = n) !cur_tparams with
      | Some { tbound = Some { desc = Syntax.Ast.Tuple cs; _ }; _ } ->
        List.map (fun (c : Syntax.Ast.expr) -> match c.desc with
            | Name ("int" | "float" | "bool" as t) -> t
            | Name n when n = Syntax.Read_params.numeric_mark -> "float"
            | _ -> "str") cs
      | _ -> [] in
    if List.mem "str" cs then Some (site at (Printf.sprintf "allocates a str where %s is str" n))
    else if !Syntax.Int_mode.bigint && (not !for_steps) && List.mem "int" cs then
      Some (site at (Printf.sprintf "makes an int that has no range where %s is int, which may be a big int, which allocates" n))
    else None
  | _ -> None

let aug_int_site (s : stmt) ty =
  if !for_steps || not (!Syntax.Int_mode.bigint && is_int_result ty) then None
  else
    let r = match !cur_ranges with
      | Some r -> Option.value (Ranges.aug (Lazy.force r) s) ~default:(Ranges.none "")
      | None -> Ranges.none "" in
    Option.map (site s.sloc) (big_range r)

let aug_site (s : stmt) ty = first (aug_unsafe s.sloc ty) (lazy (first (aug_int_site s ty) (lazy (constrained_site s.sloc ty))))

(* The methods the runtime calls on objects of the program's classes (as runtime_calls_raises):
   __eq__ of a comparison, of a list's search, and with __hash__ of a dict's or a set's keys. The
   operations that make a str or a set call __str__ or allocate themselves. *)
let dunders_unsafe at names (classes : cls list) =
  first_of (fun c -> first_of (fun n ->
      first_of (function Callgraph.V m | Callgraph.M m -> meth_unsafe at m | Callgraph.F _ | Callgraph.S _ -> None) (runtime_dunder c n)) names)
    classes

let runtime_calls_unsafe (e : expr) : unsafe option =
  let runs names (x : expr) = dunders_unsafe e.loc names (classes_for names x.ty) in
  let hashed (t : ty) = match t with TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> true | _ -> false in
  match e.e with
  | Compare (op, a, _) -> first (runs (compare_dunders op a) a) (lazy (dunders_unsafe e.loc [ "__hash__" ] (hashed_in a.ty)))
  | Chain (xs, ops) -> first_of (fun (x : expr) -> first (runs (chain_dunders ops) x) (lazy (dunders_unsafe e.loc [ "__hash__" ] (hashed_in x.ty)))) xs
  | Index (({ ty = TDict _; _ }), k) -> runs key_dunders k
  | Call (Builtin { bk = Contains _ | Hash _; _ }, xs, _) -> first_of (runs key_dunders) xs
  | Call (Builtin { info = { bcall = CMethod n; _ }; _ }, r :: k :: _, _) when hashed r.ty || List.mem n [ "index"; "count"; "remove"; "contains" ] ->
    runs key_dunders k
  | Call (Builtin { info = { bcall = CFunc ("snakehead::py_contains" | "snakehead::py_remove" | "snakehead::py_index" | "snakehead::py_count"); _ }; _ }, r :: _, _) ->
    runs [ "__eq__" ] r
  | _ -> None

(* `E & m` of a constant m from 0 to 2**64 - 1, and `E % 2**k`: only E's low 64 bits are read (Lexpr_values.low_mask), so what + - * & | ^
   and a shift by a constant make on the way is no int. The operands that are computed as they are. Asked by the lowering's
   own round alone (allocations_again), as the claims go by the ranges *)
let low_operands (e : expr) =
  let constant (m : expr) = if Types.int_folded m then Types.const_big m else None in
  let rec leaves (x : expr) = match x.e with
    | _ when Types.int_folded x -> []
    | Arith (Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor), a, b) when x.ty = TInt && a.ty = TInt && b.ty = TInt -> leaves a @ leaves b
    | Arith (Syntax.Ast.LShift, a, n) when x.ty = TInt && a.ty = TInt && (match Types.const_value n with Some k -> Types.const_exact n && Int64.compare k 0L >= 0 | None -> false) -> leaves a
    | Neg a when x.ty = TInt && a.ty = TInt -> leaves a
    | _ -> [ x ] in
  let module B = Syntax.Bigint in
  let masks m = B.sign m >= 0 && B.compare m (B.pow2 64) < 0 in
  if !whole = None || e.ty <> TInt || Types.int_folded e || arith_tested e then None
  else match e.e with
    | Arith (Syntax.Ast.BitAnd, a, b) when a.ty = TInt && b.ty = TInt -> (
      match (constant a, constant b) with
      | None, Some m when masks m -> Some (leaves a)
      | Some m, None when masks m -> Some (leaves b)
      | _ -> None)
    | Arith (Syntax.Ast.Mod, a, b) when a.ty = TInt && b.ty = TInt -> (
      match constant b with
      | Some m when B.sign m > 0 && B.is_zero (B.logand m (B.pred m)) && masks (B.pred m) -> Some (leaves a)
      | _ -> None)
    | _ -> None

let rec printed_plainly (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TNone | TFixed _ | TEnum _ -> true
  | TLiteral (t, _) -> printed_plainly t
  | _ -> false

let rec boxed_anew (t : ty) =
  match t with
  | TTuple _ | TList (TTuple _) | TFunc _ | TGen _ | TIter _ -> true
  | TUnion ts -> List.exists boxed_anew ts
  | _ -> false

let rec expr_unsafe (e : expr) : unsafe option =
  first (expr_unsafe_ e) (lazy (first (runtime_calls_unsafe e) (lazy (match e.e with
      | Arith _ | Neg _ -> first (big_int_site e) (lazy (constrained_site e.loc e.ty))
      | _ -> first (boxed_in e) (lazy (big_int_site e))))))

and expr_unsafe_ (e : expr) : unsafe option =
  let here why = Option.map (site e.loc) why in
  let subs xs = first_of expr_unsafe xs in
  match e.e with
  (* executor.submit(f, ...): f is named, not made into a function value; the job is the allocation *)
  | Call ((Builtin { bk = JobSubmit; _ } as c), ex :: { e = FuncRef _; _ } :: xs, order) ->
    expr_unsafe_ { e with e = Call (c, ex :: xs, order) }
  | Call (c, xs, _) ->
    first (subs (Host_spans.evaluated c xs)) (lazy (
      match c with
      (* numbers, strs and Enum members are written as they are; the text of anything else may be made first *)
      | Builtin { bk = Print _; _ } when List.exists (fun (x : expr) -> not (printed_plainly x.ty)) xs -> here (Some "makes the text it prints, which allocates")
      (* (what dynamic code makes an object of, to store as Any: Lexpr_calls.box_value) *)
      | Builtin { bk = AnyBox; _ } when List.exists (fun (x : expr) -> boxed_anew x.ty) xs ->
        here (Some "makes an object of what it stores as Any, which allocates")
      | Builtin b -> here b.info.balloc
      | Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _) -> here (Some "creates a generator, which allocates its frame")
      | Func { extern = Some { reenters = true; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, which can re-enter script code" name))
      | Func { extern = Some { allocates = true; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, which allocates (@allocates)" name))
      | Func { extern = Some _; fsig = { ret = TStr; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, whose str result is copied into a new str" name))
      | Func f | Generic (f, _) -> Option.map (via e.loc f.name) (func_site f)
      (* a host class's method (SPEC.md 5.2 B17, B18): what its stub says, then the overrides
         of a virtual one *)
      | Method ({ mhost = Some { allocates = true; _ }; _ } as m) ->
        here (Some (Printf.sprintf "calls the host method %s, which allocates (@allocates)" (meth_name m)))
      | Method ({ mhost = Some _; mvirtual = false; msig = { ret = TStr; _ }; _ } as m) ->
        here (Some (Printf.sprintf "calls the host method %s, whose str result is copied into a new str" (meth_name m)))
      | Method m | GenericMethod (m, _) | Super m -> meth_unsafe e.loc m
      | Ctor (c, site) when not c.value && not (Escape.is_frame site) ->
        here (Some (match Escape.heap_reason site with
            | Some why -> Printf.sprintf "allocates a %s object (%s)" c.cname why
            | None -> Printf.sprintf "allocates a %s object" c.cname))
      | Ctor (c, _) -> first (dc_ctor_unsafe e.loc c) (lazy (Option.bind (ctor_meth c) (meth_unsafe e.loc)))))
  | ListLit xs -> first (subs xs) (lazy (here (Some "allocates a list")))
  | Pack items -> first (subs (List.map fst items)) (lazy (here (Some "allocates the tuple of *args")))
  | Format parts ->
    first (subs (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts))
      (lazy (here (Some "allocates a str")))
  | Arith (_, a, b) ->
    first (subs (Option.value (low_operands e) ~default:[ a; b ])) (lazy (here (operator_makes e.ty)))
  | Index (a, b) -> first (subs [ a; b ]) (lazy (here (if a.ty = TStr then Some "allocates a str" else None)))
  | Operator (_, _, m, a, b) -> first (subs [ a; b ]) (lazy (meth_unsafe e.loc m))
  | Closure _ | FuncRef _ | GenericRef _ -> here (Some "makes a function value, which allocates")
  | BoundMethod (x, _) -> first (expr_unsafe x) (lazy (here (Some "makes a function value, which allocates")))
  | CallValue (c, xs, order) -> first (subs (c :: List.map (List.nth xs) order)) (lazy (here (Some "calls a function value, which may do anything")))
  | Comp (b, _) -> block_unsafe b
  (* (no `_`: a new form must be judged here) *)
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | EnumMember _ | TypeRef _ | TypeOf _ | Local _ | Const _ | Self | Field _
  | HasField _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Truth _ | IsNone _ | TupleLit _ | ToFloat _ | Widen _
  | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | NotNone _ -> subs (children e)

and block_unsafe body = first_of stmt_unsafe body

and stmt_unsafe (s : stmt) =
  match s.s with
  | Raise (x, _) ->
    (* the path that raises: what it allocates (the exception, its arguments) does not count, as
       for an operation that raises (SPEC.md 4.5, @noalloc); what is not an allocation still does:
       a host function that can re-enter script code, a function value's call *)
    let not_allocation (u : unsafe) =
      let has part =
        let n = String.length part and m = String.length u.root in
        let rec at i = i + n <= m && (String.sub u.root i n = part || at (i + 1)) in
        at 0
      in
      has "re-enter" || has "may do anything"
    in
    Option.bind x (fun x -> first_of (fun y -> Option.bind (expr_unsafe y) (fun u -> if not_allocation u then Some u else None)) (children x))
  | _ ->
    first (first (first_of expr_unsafe (stmt_exprs s)) (lazy (boxed_by s))) (lazy (
      match s.s with
      | AugLocal (v, _, _) -> aug_site s v.vty
      | AugField (_, _, f, _, _) -> aug_site s f.fty
      | AugIndex (l, k, _, _) -> (
        match l.ty with
        | TList t -> aug_site s t
        | TDict (_, t) -> first (dunders_unsafe s.sloc key_dunders (classes_in k.ty)) (lazy (aug_site s t))
        | _ -> None)
      | SetIndex ({ ty = TDict _; _ }, k, _) -> dunders_unsafe s.sloc key_dunders (classes_in k.ty)
      (* an iterator's own code runs at each item (a built-in's: what makes it says) *)
      | ForIter (_, g, _) when (match g.e with Call (Builtin _, _, _) -> false | _ -> true) ->
        Some (site s.sloc "resumes a generator, which may do anything")
      | With (_, _, enter, exit, body) ->
        first (first (meth_unsafe s.sloc enter) (lazy (first (meth_unsafe s.sloc exit) (lazy (Option.bind (exit_truth exit) expr_unsafe))))) (lazy (block_unsafe body))
      | BaseInit (m, _, _) ->
        (* a dataclass's generated __init__: what its fields' factories allocate, then its __post_init__ *)
        first (meth_unsafe s.sloc m) (lazy (if is_dinit m then Option.bind (base_init_runs m) (meth_unsafe s.sloc) else None))
      | _ -> first_of block_unsafe (stmt_blocks s)))

(* The @noalloc claims: each claimed function (and every override of a claimed method, which a
   call may dispatch to, SPEC.md 4.5) must have no site that allocates. *)
let check_noalloc funcs meths =
  let fail name (claim : loc) (u : unsafe) =
    Syntax.Diag.error u.at "%s is claimed @noalloc (line %d), but this %s" name claim.line (describe u)
  in
  List.iter (fun (f : func) -> enter_mod f.fmod;
      match f.noalloc with
      | Some claim when f.generator <> None ->
        Syntax.Diag.error claim "a generator cannot be @noalloc: calling it allocates its frame"
      | Some claim -> Option.iter (fail f.name claim) f.unsafe
      | None -> ()) funcs;
  List.iter (fun (m : meth) -> enter_mod m.mcls.cmod;
      match m.mnoalloc with
      | Some claim ->
        Option.iter (fail (meth_name m) claim) m.munsafe;
        List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
            Option.iter (fun (u : unsafe) ->
                Syntax.Diag.error u.at "%s overrides %s, which is claimed @noalloc (line %d), but this %s"
                  (meth_name o) (meth_name m) claim.line (describe u)) o.munsafe) (all_overrides m)
      | None -> ()) meths
