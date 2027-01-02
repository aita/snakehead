(* SPDX-License-Identifier: MIT *)
(* Checking calls of local functions, of methods by a name, and of typing's functions; functools.cache. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_inferred
open Check_functions
open Check_arguments
module A = H1.Tree

(* typing.cast(T, x) (SPEC.md 3.4): accepted only where the compiler proves it, that is where x's
   type (after narrowing) is a subtype of T by the class and union rules alone, so that the
   value's representation does not change. It then compiles to what assigning x to a T does.
   CPython's cast checks nothing: an unchecked one would read the value as another type, a
   checked one would raise where CPython does not. *)
let typing_cast fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "cast() takes no keyword arguments";
  let t, a = match args with [ t; a ] -> (t, a) | _ -> error loc "cast() takes a type and a value" in
  let target = written_type fs.menv t in
  let x = check_expr fs a in
  let src = x.ty in
  let narrow = "narrow it instead: isinstance(), or snakehead.types.narrow(T, x), which raises TypeError where it is not one" in
  if (match src with TAny -> true | _ -> false) then error a.loc "cast() of an Any is not supported (it would not be checked): %s" narrow;
  if (match target with TAny -> true | _ -> false) then error t.A.loc "cast() to Any is not supported: annotate the variable as Any instead";
  if equal_ty src target then
    error loc "redundant cast to %s: the value is one already (mypy --strict rejects it too: warn_redundant_casts)" (ty_name target);
  let member u ts = List.exists (equal_ty u) ts in
  let rec proven src dst =
    equal_ty src dst
    || match (src, dst) with
    | TLiteral (b, _), _ -> proven b dst
    | TClass c, TClass d | (TClass c | TOptional (TClass c)), TOptional (TClass d) -> (not (is_protocol d)) && subclass c d
    | TNone, TOptional _ -> true
    | TUnion us, TUnion ts -> List.for_all (fun u -> member u ts) us
    | TOptional u, TUnion ts -> member u ts && member TNone ts
    | _, TUnion ts -> member src ts
    | _ -> false in
  (match (src, target) with
   | TInt, TFloat -> error loc "cast(float, x) of an int: CPython keeps the int, which prints as one; write float(x)"
   | TBool, TInt -> error loc "cast(int, x) of a bool: CPython keeps the bool, which prints as True or False; write int(x)"
   | _ when proven src target -> ()
   | _ ->
     error loc "cast(%s, x) of a %s: a cast is accepted only where the value is one already (CPython's cast checks nothing); %s"
       (ty_name target) (ty_name src) narrow);
  let x = expect_ty loc ~target x in
  { x with ty = target }

(* snakehead.narrow(T, x) (SPEC.md 3.4): x as a T, or TypeError("expected T, got U"), the same
   under CPython (the support package) and compiled. T is one class isinstance takes; the result
   is what isinstance(x, T) narrows x to. *)
let snakehead_narrow fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "narrow() takes no keyword arguments";
  let t, a = match args with [ t; a ] -> (t, a) | _ -> error loc "narrow() takes a class and a value" in
  let n = match t.A.desc with
    | A.Name (n, _) -> n
    | _ -> error t.A.loc "narrow() takes one class by its name (not a union, a tuple of classes or a subscripted type)" in
  let x = check_expr fs a in
  (* an Any narrowed already: its box *)
  let x = match x.e with Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y | _ -> x in
  let cls = match global_of fs n with
    | Some (GClass c) ->
      if is_protocol c then error t.A.loc "narrow() with a Protocol is not supported: isinstance() could not test it";
      if is_typeddict c then error t.A.loc "narrow() with a TypedDict is not supported: it is a dict at run time";
      if c.tparams <> [] then error t.A.loc "narrow() with the generic class %s is not supported" c.cname;
      Some c
    | Some (GEnum _) -> error t.A.loc "narrow() with an Enum is not supported yet"
    | Some _ -> error t.A.loc "narrow() takes a class: %s is not one" n
    | None -> None in
  let builtin = match cls with None when builtin_name fs n -> Some n | _ -> None in
  let always ty = error loc "narrow(%s, x) of a %s always raises TypeError (it is never one)" n (ty_name ty) in
  let narrowed nt = call_builtin (Narrow nt) nt loc [ x ] in
  (* a class related to the target either way: x may hold a T *)
  let related c d = let c = unself c in subclass c d || subclass d c in
  let unsupported m = error a.loc "narrow() of a %s with %s is not supported yet (its %s member)" (ty_name x.ty) n (ty_name m) in
  match x.ty with
  | TAny ->
    let nt = match (builtin, cls) with
      | Some "int", _ -> TInt | Some "float", _ -> TFloat | Some "bool", _ -> TBool | Some "str", _ -> TStr
      | Some "list", _ -> TList TAny | Some "dict", _ -> TDict (TStr, TAny)
      | Some "bytes", _ -> TBytes | Some "bytearray", _ -> TByteArray | Some "tuple", _ -> TTupleOf TAny
      | _, Some c -> (
        match unboxable (TClass c) with
        | Some why -> error t.A.loc "narrow() of an Any with %s: %s" n why
        | None -> TClass c)
      | _ -> error t.A.loc "narrow() of an Any takes int, float, bool, str, bytes, bytearray, list, dict, tuple or a class here" in
    narrowed nt
  | (TClass c | TOptional (TClass c)) when not c.value && not (is_protocol c) && not (is_typeddict c) -> (
    let optional = match x.ty with TOptional _ -> true | _ -> false in
    match cls with
    | Some d when subclass c d && not optional -> expect_ty loc ~target:(TClass d) x   (* always one *)
    | Some d when related c d -> narrowed (TClass d)   (* a subclass, or None tested *)
    | Some _ -> always x.ty
    | None -> error t.A.loc "narrow() of a %s takes a class" (ty_name x.ty))
  | TUnion ts -> (
    (* the members x may hold a T as: the same built-in type, or a class related to T's *)
    let matches (m : ty) =
      match (builtin, cls, m) with
      | Some "int", _, TInt | Some "float", _, TFloat | Some "bool", _, TBool | Some "str", _, TStr
      | Some "bytes", _, TBytes | Some "bytearray", _, TByteArray -> true
      | Some "list", _, TList _ | Some "dict", _, TDict _ | Some "set", _, TSet _ | Some "tuple", _, TTuple _ -> true
      | _, Some d, TClass c -> related c d
      | _ -> false in
    match List.filter matches ts with
    | [ m ] ->
      List.iter (fun m' ->
          match m' with
          | TInt | TFloat | TBool | TStr | TNone | TClass _ -> ()
          | _ -> unsupported m') ts;
      (match (m, cls) with
       | TClass c, Some d ->
         may_be_hidden ~what:"narrow()" t.A.loc ts c;
         narrowed (TClass d)
       | _ -> narrowed m)
    | [] -> always x.ty
    | m :: _ -> error a.loc "narrow() of a %s with %s, which several of its members may hold (%s ...), is not supported yet" (ty_name x.ty) n (ty_name m))
  | TOptional m -> (
    (* list[int] | None and the like: the member's type is not one isinstance names *)
    match (builtin, m) with
    | (Some "list", TList _ | Some "dict", TDict _ | Some "set", TSet _ | Some "str", TStr | Some "bytes", TBytes | Some "bytearray", TByteArray) -> unsupported m
    | _ -> always x.ty)
  | TBool when builtin = Some "int" ->
    (* a bool is an int (mypy types the result int): the int it is, 1 or 0, which prints as one *)
    Syntax.Diag.warn Syntax.Diag.Diff loc ~hint:"narrow to bool, or write `1 if x else 0`"
      "narrow(int, x) of a bool gives an int, which prints as 1 or 0 where CPython keeps the bool (True or False)";
    mk (IfExp (x, mk (Int 1L) TInt loc, mk (Int 0L) TInt loc)) TInt loc
  | ty ->
    let same = match (builtin, ty) with
      | Some "int", TInt | Some "float", TFloat | Some "bool", TBool | Some "str", TStr
      | Some "bytes", TBytes | Some "bytearray", TByteArray | Some "list", TList _
      | Some "dict", TDict _ | Some "set", TSet _ | Some "tuple", (TTuple _ | TTupleOf _) -> true
      | _ -> false in
    if same then x else always ty

(* assert_never(x) where x has no value left (every value of its Literal or Enum, or every type it may be of, was tested
   before): a statement that cannot run, an AssertionError if it did. *)
let assert_never fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "assert_never() takes no keyword arguments";
  let x = match args with [ a ] -> check_expr fs a | _ -> error loc "assert_never() takes one argument" in
  (match (unwiden x).ty with
   | TLiteral (_, []) -> ()
   | _ when is_exhausted fs x -> ()
   | _ when dynamic_now () -> ()   (* (what runs there is told by the error, as in CPython) *)
   | t -> error x.loc "assert_never() of a value that may still be %s (it must have no value left: test each one before)" (ty_name t));
  if dynamic_now () then begin
    let e desc = A.mk desc loc in
    let arg = List.hd args in
    let shown = e (A.JoinedStr [ e (A.Constant (A.Str "Expected code to be unreachable, but got: ")); e (A.FormattedValue (arg, 114, Some (e (A.JoinedStr [ e (A.Constant (A.Str ".100")) ]))));
                                 e (A.FormattedValue (e (A.IfExp (e (A.Compare (e (A.Call (a_name (Hidden.builtin "len") loc, [ e (A.Call (a_name (Hidden.builtin "repr") loc, [ arg ], [])) ], [])), [ A.Gt ],
                                                                                [ e (A.Constant (A.Int "100")) ])), e (A.Constant (A.Str "...")), e (A.Constant (A.Str "")))), -1, None)) ]) in
    call_builtin AssertFail TNone loc [ check_expr fs shown ]
  end else
  call_builtin AssertFail TNone loc [ mk (Str "Expected code to be unreachable") TStr loc ]

(* A call of nested function [v] with default values, by its name: its parameters are known. *)
let call_local_func fs loc (f : A.expr) (v : var) (args : A.expr list) (kws : A.keyword list) =
  (* a default computed when the def ran is read from the local holding it (captured by a
     closure making the call, as any outer local) *)
  let params = List.map (fun p ->
      match p.pdefault with
      | Some { e = Local hv; _ } when Hashtbl.mem default_locals hv.vid ->
        ignore (lookup_local fs hv.vname);
        { p with pdefault = Some (mk (Local hv) hv.vty loc) }
      | _ -> p) (Option.get (local_func fs v)) in
  let xs, order = bind_args fs loc params args kws in
  (* the arguments given, in the order they are written (the defaults are filled in after) *)
  let given = List.filter (fun i -> match (List.nth params i).pdefault with Some d -> List.nth xs i != d | None -> true) order in
  mk (CallValue (local_expr fs v f.loc, xs, given)) (match v.vty with TFunc (_, r) -> r | _ -> assert false) loc

(* A function the compiler made beside a cached one [fn] (Syntax.Memo), if that is one *)
let memo_part fs (fn : func) part =
  match Hashtbl.find_opt (module_menv fs fn.fmod).globals (part fn.name) with
  | Some (GFunc g) when g.fmod = fn.fmod -> Some g
  | _ -> None

(* A call of [fn], its arguments bound: of a function under functools.cache, one of its lookup,
   told how the call gives them. *)
let memo_method fs (m : meth) part =
  let c = generic_of m.mcls in
  match Hashtbl.find_opt (module_menv fs c.cmod).globals (part (Syntax.Memo.method_key c.cname m.mname)) with
  | Some (GFunc g) when g.fmod = c.cmod -> Some g
  | _ -> None

(* The method under functools.cache that `n.name` is, of the class [n] or of the object [o] it holds *)
let cached_method fs n (o : A.expr) name =
  let c = match (lookup_local fs n, global_of fs n) with
    | None, Some (GClass c) -> Some c
    | None, (None | Some (GModule _ | GFunc _)) when n <> "self" -> None
    | _ -> (match (check_expr fs o).ty with TClass c -> Some c | _ -> None) in
  match Option.bind c (fun c -> find_method c name) with
  | Some m when memo_method fs m Syntax.Memo.cached <> None -> Some m
  | _ -> None

let memo_call fs loc (fn : func) (args : A.expr list) (kws : A.keyword list) xs order =
  match memo_part fs fn Syntax.Memo.cached with
  | None -> mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  | Some g ->
    let np = List.length (spread_literals args) in
    let place (k : A.keyword) = Option.get (List.find_index (fun p -> Some p.pname = k.arg) fn.fsig.params) in
    (* (one int given for a float: CPython's key is that int; a bool is no int here) *)
    let apart = match (kws, xs) with [], { e = ToFloat _; _ } :: _ -> np = 1 | _ -> false in
    if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) (spread_literals args) then
      error loc "* in a call of a cached function (%s) is not supported yet" fn.name;
    let how = Syntax.Memo.how_given ~n:(List.length xs) ~np ~apart (List.map place kws) in
    mk (Call (Func g, mk (Int how) TInt loc :: xs, 0 :: List.map (fun i -> i + 1) order)) fn.fsig.ret loc

(* b.attr(...) of an Any in dynamic code: the method found by its name as it runs *)
let method_by_name ?(noted = true) fs loc (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
    (* g.throw(ValueError): an exception of the class, made here *)
    let args = match attr, args with
      | "throw", [ ({ desc = A.Name (n, _); _ } as a : A.expr) ] when lookup_local fs n = None
                                               && (match global_of fs n with Some (GClass c) -> subclass c Exceptions.base_exc | _ -> false) ->
        [ A.mk (A.Call (a, [], [])) a.loc ]
      | _ -> args in
    if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** arguments in a call of an Any's method are not supported yet";
    let kw_names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    let spec = attr ^ (if kws = [] then "" else "/" ^ String.concat "," kw_names) in
    let made = if noted then dyn else fun op ty loc args -> Anys.unreached (fun () -> dyn op ty loc args) in
    let given = List.map (fun a -> as_bound (check_any fs a)) args in
    (match (attr, given) with
     | "append", [ x ] -> note_late_items b (`Of (`List, bound_ty x))
     | "add", [ x ] -> note_late_items b (`Of (`Set, bound_ty x))
     | _ -> ());
    made ("callmethod:" ^ spec) TAny loc
      ((having_method loc b attr args kws :: given) @ List.map (fun (k : A.keyword) -> as_bound (check_any fs k.value)) kws)

(* The dict keys and set elements in type [t], which a type parameter gave: hashable ones *)
let rec check_keys loc (t : ty) =
  (match t with
   | TDict (k, _) | TSet k -> require_hashable `Either loc k
   | _ -> ());
  ignore (map_ty (fun u -> (match u with TClass _ -> () | _ -> check_keys loc u); u) t)
