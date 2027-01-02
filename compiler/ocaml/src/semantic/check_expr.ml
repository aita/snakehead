(* SPDX-License-Identifier: MIT *)
(* Checking an expression: which part checks it, and what becomes of the value where it is expected to be of a type.
   Attributes called (`o.m()`), names read and `x[k]` are here too, for they check one another. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Decl
open Check_base
open Check_tools
open Check_bodies
open Check_names
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_functions
open Check_arguments
open Check_calls
open Check_generics
open Check_classes
open Check_attributes
open Check_reflection
open Check_text
open Check_operators
open Check_iterators
open Check_containers
open Check_library
open Check_comparisons
open Check_builtins
module A = H1.Tree
module W = H1.Walk

(* A call of the module's function [fn]: no file argument, and not the (type, value, tb) form *)
let traceback_call loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  if fn.fmod = "traceback" then begin
    List.iter (fun (k : A.keyword) ->
        if k.arg = Some "file" then traceback_not_yet ~hint:"it writes to sys.stderr" k.kloc (Printf.sprintf "traceback.%s's file argument" fn.name)) kws;
    if List.mem fn.name [ "format_exception"; "print_exception" ] && List.length args > 1 then
      traceback_not_yet ~hint:"pass the exception alone" loc (Printf.sprintf "traceback.%s(type, value, tb)" fn.name)
  end

(* A read of this module's variable where the def or class statement runs: a parameter's or a
   field's default, a decorator. CPython would read it when the statement runs; Snakehead does
   not support that yet. (A cycle declares its variables earlier, so the read is found to be the
   module's own by its name rather than by the name's absence from the scope.) *)
let def_time_var_read loc n =
  Def_defaults.turn_out_computed ();
  let field = !Decl.in_field_default in
  let where = if field then "a field's default" else "a default value" in
  let read_later =
    if field then Printf.sprintf "make the field with field(default_factory=lambda: %s), or default it to None and set it in __post_init__" n
    else Printf.sprintf "read it in the body (a default of None, then `x = %s if x is None else x`)" n in
  match W.final_value n with
  | Some { desc = A.Tuple _; _ } ->
    (* only a Final of a scalar is a constant (Ast_walk.final_scalar) *)
    error loc "module variable %s read where the def or class statement runs (%s): not supported yet; %s is Final, but only a Final of an int, float, bool or str is a constant yet, so a tuple is a variable here: write the tuple itself in the default, or %s" n where n read_later
  | Some _ ->
    (* `NOREG: Final = Reg(-1)` is Final, but a call is computed when the module is
       initialised, so it is a variable here *)
    error loc "module variable %s read where the def or class statement runs (%s): not supported yet; %s is Final, but its value is not a constant of literals, names and operators (a call is computed when the module is initialised), so it is a variable here: %s" n where n read_later
  | None ->
    error loc "module variable %s read where the def or class statement runs (%s): not supported yet: make %s a Final constant, or %s" n where n read_later

(* CPython's text where a built-in function [n] is given None as its argument [k] of [count];
   None where it takes None *)
let none_argument n k count =
  let iterable = Some "'NoneType' object is not iterable" and index = Some "'NoneType' object cannot be interpreted as an integer" in
  match n with
  | "len" -> Some "object of type 'NoneType' has no len()"
  | "int" when count = 1 -> Some "int() argument must be a string, a bytes-like object or a real number, not 'NoneType'"
  | "int" when k = 0 -> Some "int() can't convert non-string with explicit base"
  | "int" -> index
  | "float" -> Some "float() argument must be a string or a real number, not 'NoneType'"
  | "ord" -> Some "ord() expected string of length 1, but NoneType found"
  | "abs" -> Some "bad operand type for abs(): 'NoneType'"
  | "round" when k = 0 -> Some "type NoneType doesn't define __round__ method"
  | "chr" | "hex" | "oct" | "bin" | "range" -> index
  | "sum" | "sorted" | "any" | "all" | "iter" | "enumerate" | "list" | "tuple" | "set" | "frozenset" | "dict" when k = 0 -> iterable
  | "min" | "max" when count = 1 -> iterable
  (* (%T: the type it is of otherwise, as the arguments it is compared with are) *)
  | "min" | "max" ->
    let sign = if n = "min" then "<" else ">" in
    Some (Printf.sprintf (if k = 0 then "'%s' not supported between instances of '%%T' and 'NoneType'"
                          else "'%s' not supported between instances of 'NoneType' and '%%T'") sign)
  | "map" | "filter" when k > 0 -> iterable
  | "zip" -> iterable
  | "reversed" -> Some "'NoneType' object is not reversible"
  | "next" when k = 0 -> Some "'NoneType' object is not an iterator"
  | _ -> None

(* A text of [none_argument], split where the type's name goes (%T) *)
let split_on_type s =
  let rec go i =
    if i + 1 >= String.length s then [ s ]
    else if s.[i] = '%' && s.[i + 1] = 'T' then [ String.sub s 0 i; String.sub s (i + 2) (String.length s - i - 2) ]
    else go (i + 1) in
  go 0

(* gc's, of stdlib/gc.py *)
let gc_function name (f : func) = f.fmod = "gc" && f.name = name && Stdmods.is_std_module "gc" && !cur_mod <> "gc"
let collected_count loc =
  error loc "gc.collect() can only be a statement of its own: the number CPython returns is of the objects its reference counts left over, which Snakehead does not have"

let collections_held loc =
  Syntax.Diag.warn Syntax.Diag.May_diff loc ~hint:"call gc.enable() again soon, or gc.collect() now and then"
    "after gc.disable() nothing the program lets go of is freed, where CPython still frees what no reference is left to"

(* Whether an error may be answered with Anys: not while a type that inference has yet to settle may be why *)
let settled_types () = not (!Implicit.active && !Implicit.unresolved > 0)

(* Of dynamic code: a built-in whose result has a type where its arguments do is typed code's, which gives the same
   value; where typed code refuses them, or an Any is among them, it is decided when it runs. (Not one that makes
   an object an Any could not hold, a set or a tuple.) *)
let call_builtin_values fs loc n (args : A.expr list) (kws : A.keyword list) =
  let typed_first = mixed_now () && not !any_display
                    && List.mem n [ "min"; "max"; "sum"; "sorted"; "list"; "any"; "all"; "round"; "divmod"; "pow"; "hex"; "oct"; "bin"; "chr"; "ord"; "bytes"; "bytearray"; "str" ]
                    && List.for_all (fun (a : A.expr) -> match a.desc with
                        | A.Starred _ -> false
                        | A.Name _ | A.Attribute _ -> (check_expr fs a).ty <> TAny
                        | _ -> true) args
                    && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
  if not typed_first then builtin_fn fs loc ~typed:false n args kws
  else match builtin_fn fs loc ~typed:true n args kws with
    | x when not (mentions_any x.ty) -> x
    | _ -> builtin_fn fs loc ~typed:false n args kws
    | exception Syntax.Diag.Error _ when settled_types () -> Anys.suspect := None; builtin_fn fs loc ~typed:false n args kws

(* the None that a call gives, as a value of dynamic code: the call, then the value *)
let none_of_a_call fs loc (x : expr) =
  let v = new_var (Hidden.shorter_value loc) TAny in
  Hashtbl.replace fs.vars v.vname v;
  let first = mk_stmt (ExprStmt x) loc in
  let second = mk_stmt (Assign (v, to_any loc (mk None_ TNone loc))) loc in
  mk (Comp ([ first; second ], v)) TAny loc

let rec check_expr_ fs ?expected (e : A.expr) : expr =
  if Hashtbl.length Syntax.Plain_hints.shown = 0 || dialect_of !cur_mod = Syntax.Dialect.Python || Stdmods.in_std_module () then check_expr_as_held fs ?expected e
  else
    match e.desc with
    (* a function of a dynamic module as a value: one of the types of its hints, which calls it and tests what it gives *)
    | A.Name (n, _) when lookup_local fs n = None && (match global_of fs n with Some (GFunc f) -> Border.signature f <> None | _ -> false) ->
      let ts, t = match global_of fs n with Some (GFunc f) -> Option.get (Border.signature f) | _ -> assert false in
      let plain = match check_expr_as_held fs e with x -> Some x | exception Syntax.Diag.Error _ -> Anys.suspect := None; None in
      (match plain with
       | Some x when equal_ty x.ty (TFunc (ts, t)) -> x
       | _ ->
         let at d = { e with desc = d } in
         let names = List.mapi (fun i _ -> Printf.sprintf "a%d" i) ts in
         let args = List.map (fun n : A.arg -> { A.name = n; annotation = None; aloc = e.loc }) names in
         check_expr_as_held fs ~expected:(TFunc (ts, t))
           (at (A.Lambda ({ A.posonlyargs = []; args; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] },
                          at (A.Call (e, List.map (fun n -> at (A.Name (n, A.Made))) names, []))))))
    | _ ->
    let x = check_expr_as_held fs ?expected e in
    if (match !stmt_call with Some s -> s == e | None -> false) then x
    else
    (* (a method called by its name, as the program stores others by computed ones: by the class of its object) *)
    let named = match x.ty, e.desc with
      | TAny, (A.Call ({ desc = A.Attribute (b, n); _ }, _, _) | A.Attribute (b, n)) when Border.hint_of x = None ->
        (match (check_expr_as_held fs b).ty with
         | TClass c -> Some (c, n)
         | _ -> None
         | exception Syntax.Diag.Error _ -> None)
      | _ -> None in
    Border.value ?named ~alone:(none_of_a_call fs e.loc) e.loc x

(* ... what comes of a module of dynamic code as it is held there (Border): the place of a store *)
and check_expr_as_held fs ?expected (e : A.expr) : expr =
  let x = match e.desc with
    | A.Name _ | A.Constant _ | A.Lambda _ -> check_expr_into fs ?expected e
    | _ -> boxed_unions fs e (fun () -> check_expr_into fs ?expected e) in
  let x = if !boxed_operands <> [] && List.memq e !boxed_operands && (operand_union x || may_be_none x || operand_held x) then to_any e.loc x else x in
  match (x.e, x.ty) with
  | Call ((Func _ | Method _), _, _), TNone when mixed_now () && expected <> Some TNone && (match !stmt_call with Some s -> s != e | None -> true) ->
    none_of_a_call fs e.loc x
  | _ -> x

and check_expr_into fs ?expected (e : A.expr) : expr =
  (match e.desc with
   | A.Attribute (_, x) when Anys.lost ("field:" ^ x) -> error e.loc "%s" Anys.cascade
   | _ -> ());
  (* what a hint gives the whole value is its parts' too, not the operands' or arguments' *)
  match e.desc with
  | _ when !into_hinted = Unknown -> check_expr_at fs ?expected e
  | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.Comp _ when expected = None -> unsaid (fun () -> check_expr_at fs ?expected e)
  | A.Call ({ desc = A.Name ("next", _); _ }, [ _; _ ], []) -> check_expr_at fs ?expected e   (* (its default) *)
  | A.Constant _ | A.Name _ | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.IfExp _ | A.BoolOp _ | A.Lambda _ | A.Starred _
  | A.Comp _ -> check_expr_at fs ?expected e
  | _ -> into_ Unknown (fun () -> check_expr_at fs ?expected e)

and check_expr_at fs ?expected (e : A.expr) : expr =
  match if mixed_now () then typed_first fs ?expected e else None with
  | Some x -> x
  | None ->
  match e.desc with
  | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.Comp ((`List | `Set | `Dict), _, _)
    when expected = None && mixed_now () && Anys.is_display !Syntax.Diag.file (A.written_there e.loc) -> check_display fs ~expected:TAny e
  (* (another expression, with what it makes of no one type) *)
  | _ when expected = None && not !any_display && mixed_now () && Anys.is_display !Syntax.Diag.file (A.written_there e.loc) ->
    any_display := true;
    Fun.protect ~finally:(fun () -> any_display := false) (fun () -> check_display fs e)
  | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.Comp ((`List | `Set | `Dict), _, _) | A.Call _
    when expected = None && mixed_now () && not !any_display && (match e.desc with A.Call (f, args, kws) -> comprehension_call fs f args kws | _ -> true) -> (
    (* a display whose parts have no one type holds Anys *)
    let rec functions = function
      | TFunc _ -> true
      | TList t | TDict (_, t) | TSet t -> functions t
      | TTuple ts -> List.exists functions ts
      | _ -> false in
    (* (or functions: one taken out of it could not become an Any, Types.to_any) *)
    try let x = into_ (Inferred None) (fun () -> check_display fs e) in
      if functions x.ty then error e.loc "a display of functions" else x
    with Syntax.Diag.Error _ when settled_types () ->
      Anys.suspect := None;
      any_display := true;
      Fun.protect ~finally:(fun () -> any_display := false) (fun () -> check_display fs e))
  | _ -> check_display fs ?expected e

(* An expression of a module with types inferred but for some names, as an ordinary module has it, where everything in it
   has a type: dynamic code's way, which would make Anys of typed values, is for the others. None where it does not pass so *)
and typed_first fs ?expected (e : A.expr) : expr option =
  (* (a lambda is typed code's where a name of its own or a parameter of the program's holds it: an error that it is made
     into an Any is about that name. Elsewhere it is an object of dynamic code from the start) *)
  let place (e : A.expr) = (!Syntax.Diag.file, (A.written e.loc).line, e.loc.col) in
  let kept = captures_kept fs in
  (match e.desc with
   | A.Call (f, args, kws) when List.exists (fun (a : A.expr) -> match a.desc with A.Lambda _ -> true | _ -> false) (args @ List.map (fun (k : A.keyword) -> k.value) kws)
                                && (match f.desc with
                                    | A.Name (n, _) -> (match lookup_local fs n with
                                        | Some v -> (match v.vty with TFunc _ -> true | t -> Implicit.is_placeholder t)
                                        | None -> (match global_of fs n with Some (GFunc f) -> not (Stdmods.is_std_module f.fmod) | Some (GClass c) -> not (Stdmods.is_std_module c.cmod) | _ -> false))
                                    | A.Attribute (_, m) -> List.exists (fun (c : cls) -> not (Stdmods.is_std_module c.cmod) && List.exists (fun (x : meth) -> x.mname = m) c.methods) !all_classes
                                    | _ -> false) ->
     List.iter (fun (a : A.expr) -> match a.desc with A.Lambda _ -> Hashtbl.replace typed_lambdas (place a) () | _ -> ()) (args @ List.map (fun (k : A.keyword) -> k.value) kws)
   | _ -> ());
  kept ();
  let compound = match e.desc with
    | A.Call _ | A.BinOp _ | A.UnaryOp _ | A.BoolOp _ | A.Compare _ | A.IfExp _ | A.Subscript _ | A.JoinedStr _ | A.Lambda _
    | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.Comp ((`List | `Set | `Dict), _, _) -> true
    | _ -> false in
  let compound = compound && (match e.desc with A.Lambda _ -> Hashtbl.mem typed_lambdas (place e) | _ -> true) in
  if not compound || !any_display || (match expected with Some t -> mentions_any t | None -> false) || W.walrus_in e <> [] || reads_any fs e then None
  else begin
    match as_ordinary fs (fun () -> check_display fs ?expected (with_typed_functions fs e)) with
    | Some x when not (mentions_any x.ty) -> note_ordinary e.loc; Some x
    | _ -> None
  end

and check_display fs ?expected (e : A.expr) : expr =
  let loc = e.loc in
  let expected = match expected with Some (TMaybe t) -> Some (or_none t) | e -> e in
  (* a lambda or a function's name where `str | Callable[...]` is expected: as the Callable *)
  let expected = match expected, e.desc with
    | Some (TUnion ts), (A.Lambda _ | A.Name _) -> (match List.find_opt (function TFunc _ -> true | _ -> false) ts with Some f -> Some f | None -> expected)
    | _ -> expected in
  match e.desc with
  | A.Constant c -> literal loc c
  | A.Name (n, _) when (match (expected, Hashtbl.find_opt fs.menv.globals n) with
      | Some (TFunc _ | TOptional (TFunc _)), Some (GFunc f) -> f.fast.type_params <> [] && global_of fs n <> None
      | _ -> false) -> (
    (* a generic function as a value: its type arguments from the function type expected *)
    match (expected, global_of fs n) with
    | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), Some (GFunc fn) -> generic_ref fs loc fn pts r
    | _ -> assert false)
  | A.Name (n, _) when (match expected with Some (TFunc (pts, _) | TOptional (TFunc (pts, _))) -> with_defaults fs n pts | _ -> false) ->
    (* a function with default values where a Callable of fewer parameters is expected, as mypy
       accepts it: the lambda that calls it with the parameters given, its defaults the others *)
    let pts = match expected with Some (TFunc (pts, _) | TOptional (TFunc (pts, _))) -> pts | _ -> [] in
    (* the function read now, into a local of its own that the lambda captures by value: the
       variable may be assigned another def later (a loop's), which CPython's function object
       passed here does not follow *)
    let params = Option.get (with_defaults_params fs n) in
    let f = check_name fs loc n in
    let fv = new_var (Hidden.shorter_fn loc) f.ty in
    Hashtbl.replace fs.vars fv.vname fv;
    fs.local_funcs <- (fv.vid, params) :: fs.local_funcs;
    let xs = List.mapi (fun k _ -> { A.name = Hidden.shorter_arg k; annotation = None; aloc = loc }) pts in
    let args = { A.posonlyargs = []; args = xs; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let call = A.mk (A.Call (A.mk (A.Name (fv.vname, A.Made)) loc, List.map (fun (x : A.arg) -> A.mk (A.Name (x.name, A.Made)) loc) xs, [])) loc in
    let c = check_lambda fs ?expected loc args call in
    let cv = new_var (Hidden.shorter_value loc) c.ty in
    Hashtbl.replace fs.vars cv.vname cv;
    (* ids in order (Cpp_shape.place declares a local at the first statement by id) *)
    let first = mk_stmt (Assign (fv, f)) loc in
    let second = mk_stmt (Assign (cv, c)) loc in
    mk (Comp ([ first; second ], cv)) c.ty loc
  | A.Name (n, _) when (match expected with Some (TFunc _ | TOptional (TFunc _)) -> true | _ -> false) && class_as_callable fs n ->
    (* a class where a Callable is expected (defaultdict(list), key=str): the lambda calling it *)
    let pts, r = match expected with Some (TFunc (pts, r) | TOptional (TFunc (pts, r))) -> (pts, r) | _ -> assert false in
    let xs = List.mapi (fun k _ -> { A.name = Hidden.shorter_arg k; annotation = None; aloc = loc }) pts in
    let args = { A.posonlyargs = []; args = xs; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let body = match (n, r) with
      | ("list" | "dict" | "set" | "int" | "float" | "str" | "bool"), _ when pts = [] && builtin_name fs n -> A.mk (default_value loc n) loc
      | _ -> A.mk (A.Call (e, List.map (fun (x : A.arg) -> A.mk (A.Name (x.name, A.Made)) loc) xs, [])) loc in
    check_lambda fs ?expected loc args body
  | A.Name (n, _) when n = Dynamic.stub_name -> dyn "builtin:unbound" (Option.value expected ~default:TAny) loc []
  | A.Call ({ desc = A.Name (n, _); _ }, { desc = A.Name (c, _); _ } :: args, []) when n = Dynamic.member_call -> (   (* a member made (Dynamic.enums) *)
    match global_of fs c with
    | Some (GClass c) -> construct fs loc c args []
    | _ -> error loc "%s is not a class" c)
  | A.Name (n, _) when n = Dynamic.unbound_name -> dyn "builtin:unbound" TAny loc []
  (* a built-in type as a value of dynamic code: its type object, which a call makes a value of *)
  | A.Name ((("int" | "float" | "str" | "bool" | "list" | "dict" | "tuple" | "set" | "frozenset" | "object" | "range" | "type" | "bytes" | "bytearray") as n), _)
    when dynamic_now () && builtin_name fs n && (match expected with Some (TFunc _) -> false | _ -> true) ->
    dyn "builtin:typeobj" TAny loc [ mk (Str n) TStr loc ]
  (* (`r is NotImplemented` in a method that gives a bool: the value; only what it returns is the mark) *)
  | A.Name ("NotImplemented", _) when dynamic_now () && expected <> Some TBool && builtin_name fs "NotImplemented" ->
    dyn "builtin:notimplemented" TAny loc []
  | A.Name (n, _) -> check_name fs loc n
  | A.Call ({ desc = A.Name (n, _); _ }, [ a; b ], []) when Dynamic.inplace_op n <> None ->
    let x = as_bound (check_any fs a) in
    dyn (Option.get (Dynamic.inplace_op n)) TAny loc [ x; as_bound (check_any fs b) ]
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n = Dynamic.members_name || (n = "dir" && late_name () && builtin_name fs "dir") ->
    dyn (if n = "dir" then "builtin:dir" else "builtin:members") TAny loc [ to_any a.loc (check_expr fs a) ]
  | A.Call ({ desc = A.Name (n, _); _ }, [ x ], []) when n = Cdata_check.release_name -> Cdata_check.released loc (check_expr fs x)
  | A.Call ({ desc = A.Name (n, _); _ }, args, []) when n = Enum_twins.twin_call ->
    dyn "builtin:enum_twin" TNone loc (List.map (fun (a : A.expr) -> to_any a.loc (check_expr fs a)) args)
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n = Dynamic.iterator_name ->
    dyn "builtin:iter" TAny loc [ to_any a.loc (check_expr fs a) ]
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n = Dynamic.delegates_name ->
    dyn "builtin:delegates" TBool loc [ check_expr fs a ]
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n = Dynamic.as_generator_name ->
    dyn_to loc ~target:(TGen (TAny, TAny, TAny)) (check_expr fs a)
  | A.Call ({ desc = A.Name (n, _); _ }, args, []) when n = Dynamic.answer_name || n = Dynamic.peek_name ->
    dyn (if n = Dynamic.peek_name then "builtin:peek" else "builtin:answer") TAny loc (List.map (fun (a : A.expr) -> to_any a.loc (check_expr fs a)) args)
  (* what random.choice() is given in typed code (W.of_sequence): a list, or a list of the items of a str or a tuple *)
  | A.Call ({ desc = A.Name ("_vars_in_any_order", _); _ }, [ a ], []) when dynamic_now () && Stdmods.in_std_module () ->   (* (stdlib/_dyn_vars.py) *)
    program_reflects := true;
    dyn_vars ~any_order:true loc (to_any a.loc (check_expr fs a))
  | A.Call ({ desc = A.Name ("<sequence>", _); _ }, [ a ], []) ->
    let x = check_expr fs a in
    (match x.ty with
     | TStr | TTuple _ | TTupleOf _ | TBytes -> check_expr fs (a_call (own_builtin fs "list") [ a ] loc)
     | _ -> x)
  (* len(x) and x[i] of an Any in a method that the compiler makes for dynamic code (Decl.dynamic_instances) *)
  (* functools.wraps (stdlib/_dyn_functools.py) *)
  | A.Call ({ desc = A.Name ("_function_wraps", _); _ }, [ f; of_ ], []) when dynamic_now () && Stdmods.in_std_module () ->
    dyn "builtin:wraps" TAny loc [ as_bound (check_any fs f); as_bound (check_any fs of_) ]
  | A.Call ({ desc = A.Name ("<len>", _); _ }, [ a ], []) -> dyn "len" TInt loc [ check_expr fs a ]
  | A.Call ({ desc = A.Name ("<at>", _); _ }, [ a; i ], []) -> dyn "getitem" TAny loc [ check_expr fs a; to_any loc (check_expr fs i) ]
  | A.Call ({ desc = A.Name ("_complex_zero", _); _ }, [ a ], []) when dynamic_now () && Stdmods.in_std_module () ->   (* (stdlib/_dyn_snakehead_complex.py) *)
    dyn "builtin:complex_zero" TAny loc [ to_any a.loc (check_expr fs a) ]
  | A.Call ({ desc = A.Name ("_dataclass_fields", _); _ }, [ a ], []) when dynamic_now () && Stdmods.in_std_module () ->   (* (stdlib/_dyn_dataclasses.py) *)
    dyn "builtin:dataclass_fields" TAny loc [ to_any a.loc (check_expr fs a) ]
  (* object.__setattr__(o, "x", v) where every class is an ordinary one: a value of another type than the field's, or a name that is computed,
     makes the field dynamic code's *)
  | A.Call ({ desc = A.Name (("_snk_of_attributes_put" | "_snk_of_attributes_store"), _); _ }, [ o; name; v ], [])
    when Hashtbl.mem marked_mods !cur_mod && not (dynamic_now ()) && not (Hashtbl.mem Types.hinted_mods !cur_mod) && not (
        let ty a = try Syntax.Diag.quietly (fun () -> Anys.unreached (fun () -> (as_bound (check_expr fs a)).ty)) with Syntax.Diag.Error _ -> TNone in
        match name.desc, ty o with
        | A.Constant (A.Str n), TClass c ->
          (match List.find_map (fun (c : cls) -> List.find_opt (fun (f : field) -> f.fname = n) (generic_of c).fields) (c :: strict_ancestors c) with
           | Some f -> equal_ty f.fty (ty v)
           | None -> false)
        | _ -> false) ->
    error loc "__setattr__() may give an attribute a value of any type here"
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n = Dynamic.bound_name || (n = "vars" && (late_name () || (dynamic_now () && Stdmods.in_std_module ())) && builtin_name fs "vars") ->
    let x = to_any a.loc (check_expr fs a) in
    if n = "vars" then begin
      if not (late_name ()) then program_reflects := true;
      dyn_vars loc x
    end else dyn "builtin:bound?" TAny loc [ x ]
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when List.exists (fun (_, i) -> i = n) Dynamic.items_names ->
    let t = fst (List.find (fun (_, i) -> i = n) Dynamic.items_names) in
    dyn_to loc ~target:(TList t) (dyn "builtin:list" TAny loc [ check_expr fs a ])
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n <> "" && n.[0] = '<' && List.mem_assoc n Typed_loops.tests ->
    let t = List.assoc n Typed_loops.tests and x = check_expr fs a in
    let is t = call_builtin (AnyIs t) TBool loc [ x ] in
    if x.ty <> TAny then mk (Bool (equal_ty x.ty t || (n = Typed_loops.is_bytes && x.ty = TByteArray))) TBool loc
    else if t = TInt then is Typed_loops.just_int
    else if n = Typed_loops.is_bytes then mk (Or [ is TBytes; is TByteArray ]) TBool loc
    else is t
  | A.Call ({ desc = A.Name (n, _); _ }, [ a; { desc = A.Constant (A.Int k); _ } ], []) when n = Typed_loops.holds_list ->
    let x = check_expr fs a in
    (match x.ty with
     | TAny -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::dyn::holds_list")) TBool loc [ x; mk (Int (Int64.of_string k)) TInt loc ]
     | TList t -> mk (Bool (match List.nth_opt [ TInt; TFloat; TBool; TStr ] (int_of_string k - 1) with Some u -> equal_ty t u | None -> false)) TBool loc
     | _ -> mk (Bool false) TBool loc)
  | A.Call ({ desc = A.Name (n, _); _ }, [ a; { desc = A.Constant (A.Int k); _ } ], []) when n = Typed_loops.typed_list ->
    call_rt (runtime ~fails:true ~allocates:(Some "allocates a list") (CFunc "snakehead::dyn::typed_list_of")) TAny loc [ to_any loc (check_expr fs a); mk (Int (Int64.of_string k)) TInt loc ]
  | A.Call ({ desc = A.Name (n, _); _ }, [ a; i ], []) when n = Typed_loops.byte_at ->
    (* (the head of the loop asked for a bytes or a bytearray) *)
    let x = check_expr fs a in
    let i = expect_ty i.loc ~target:TInt (check_expr fs i) in
    let at x i = mk (Index (x, i)) TInt loc in
    let of_any i = mk (IfExp (call_builtin (AnyIs TBytes) TBool loc [ x ], at (any_get x TBytes) i, at (any_get x TByteArray) i)) TInt loc in
    let rec small (e : expr) = match e.e with
      | Local _ | Int _ -> true
      | Arith (_, a, b) -> small a && small b
      | _ -> false in
    if x.ty <> TAny then at x i
    else if small i then of_any i
    else
      let place = new_var (Hidden.part "place" loc) TInt and byte = new_var (Hidden.part "byte" loc) TInt in
      let put t = [ mk_stmt (Assign (byte, at (any_get x t) (mk (Local place) TInt loc))) loc ] in
      let first = mk_stmt (Assign (place, i)) loc in
      let test = call_builtin (AnyIs TBytes) TBool loc [ x ] in
      let one = put TBytes in
      let other = put TByteArray in
      let second = mk_stmt (If (test, one, other)) loc in
      mk (Comp ([ first; second ], byte)) TInt loc
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when n = Dynamic.to_float_name || n = Dynamic.to_int_name || n = Dynamic.to_real_name ->
    let x = check_expr fs a in
    dyn_to loc ~target:(if n = Dynamic.to_int_name then TInt else TFloat) (if n = Dynamic.to_real_name then dyn "builtin:real" TAny loc [ x ] else x)
  | A.Attribute ({ desc = A.Call ({ desc = A.Name ("type", _); _ }, [ a ], []); _ }, "__qualname__")
    when dynamic_now () && builtin_name fs "type" && inner_classes () && (check_expr fs a).ty = TAny ->
    dyn_to loc ~target:TStr (dyn "getattr:__qualname__" TAny loc [ dyn "builtin:type" TAny loc [ as_bound (check_any fs a) ] ])
  | A.Attribute ({ desc = A.Call ({ desc = A.Name ("type", _); _ }, [ a ], []); _ }, ("__name__" | "__qualname__"))
    when dynamic_now () && builtin_name fs "type" && (check_expr fs a).ty = TAny ->
    dyn "builtin:typename" TStr loc [ as_bound (check_any fs a) ]
  | A.Attribute ({ desc = A.Call ({ desc = A.Name ("type", _); _ }, [ a ], []); _ }, ("__name__" | "__qualname__" as attr))
    when (not (dynamic_now ())) && builtin_name fs "type" && W.walrus_in a = [] && not (attr = "__qualname__" && inner_classes ())
         && (match (check_expr fs a).ty with TUnion _ -> true | TOptional t -> (match t with TClass _ -> false | _ -> true) | _ -> false) ->
    union_type_name fs loc (as_bound (check_any fs a))
  | A.Attribute (base, attr) -> check_attribute fs loc base (seen_name fs base attr)
  (* (where a set or None is expected, that set, as list_lit has it of a list) *)
  | A.Call ({ desc = A.Name (("set" | "dict" as n), _); _ }, [], [])
    when builtin_name fs n && (match empty_one_of n expected with Some _ -> true | None -> false) ->
    check_expr fs ?expected:(empty_one_of n expected) e
  | A.Call ({ desc = A.Name ("set", _); _ }, [], []) when (match expected with Some (TSet _) -> builtin_name fs "set" | _ -> false) ->
    call_builtin_ SetLit (Option.get expected) loc [] []
  | A.Call ({ desc = A.Name ("dict", _); _ }, [], []) when (match expected with Some (TDict _) -> builtin_name fs "dict" | _ -> false) ->
    call_builtin_ DictLit (Option.get expected) loc [] []
  | A.Call ({ desc = A.Name ("frozenset", _); _ }, args, kws) when builtin_name fs "frozenset" && not (dynamic_now ()) ->
    builtin_frozenset fs ?expected loc args kws
  | A.Call ({ desc = A.Name (("set" | "dict" as n), _); _ }, [], [])
    when not (dynamic_now () && (expected <> None || displays_any None)) && builtin_name fs n ->
    (match empty_part fs ?expected loc (if n = "set" then `Set else `Dict) with
     | Some x -> x
     | None -> error loc "an empty set or dict needs a type: annotate the variable (s: set[int] = set())")
  | A.Call ({ desc = A.Name ("next", _); _ }, [ g; d ], []) when (match expected with Some (TFloat | TOptional TFloat) -> true | Some (TUnion ts) -> List.mem TFloat ts && not (List.mem TInt ts) | _ -> false)
         && builtin_name fs "next" && not (dynamic_now ()) ->
    builtin_next fs ~float:true loc [ g; d ] []
  (* a type called with nothing: its empty value *)
  | A.Call ({ desc = A.Name (("str" | "int" | "float" | "bool" | "list" as n), _); _ }, [], []) when builtin_name fs n && not (n = "list" && dynamic_now ()) ->
    check_expr fs ?expected (A.mk (match n with
        | "str" -> A.Constant (A.Str "")
        | "int" -> A.Constant (A.Int "0")
        | "float" -> A.Constant (A.Float (0.0, "0.0"))
        | "bool" -> A.Constant (A.Bool false)
        | _ -> A.List []) loc)
  | A.Call ({ desc = A.Subscript (({ desc = A.Name (("list" | "dict" | "set" | "frozenset" | "tuple" as n), _); _ } as t), _); _ } as f, [], [])
    when builtin_name fs n && not (dynamic_now ()) ->
    let ty = written_type fs.menv f in
    expect_ty loc ~target:ty (check_expr fs ~expected:ty (A.mk (A.Call (t, [], [])) loc))
  | A.Call (f, args, kws) -> check_call fs ?expected loc f args kws
  (* dynamic code's "%s: %r" % (a, b), an f-string for CPython (of typed values: percent_format; %a is the
     runtime's, which reads every value first) *)
  | A.BinOp ({ desc = A.Constant (A.Str s); _ } as f, A.Mod, { desc = A.Tuple xs; _ })
    when dynamic_now () && Format_parse.as_fstring ~ascii:false s = Some (List.length xs)
         && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
    let rest = ref xs and text t = A.mk (A.Constant (A.Str t)) f.loc in
    let conversion (cv : Format_parse.conversion) =
      let x = List.hd !rest in
      rest := List.tl !rest;
      A.mk (A.FormattedValue (x, Char.code cv.conv, if cv.spec = "" then None else Some (A.mk (A.JoinedStr [ text cv.spec ]) f.loc))) x.loc in
    fstring fs loc (Format_parse.percent loc s ~lit:text ~conversion)
  | A.BinOp (a, op, b) -> check_binop_expr fs ?expected loc a op b
  | A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }) when least_literal s -> mk (Int (Syntax.Int_mode.min_value ())) TInt loc
  | A.UnaryOp (op, a) -> check_unary fs loc op a
  | A.BoolOp (op, vs) ->
    let dyn_vs = if dynamic_now () then Some (List.map (fun v -> as_bound (check_any fs v)) vs) else None in
    (match dyn_vs with
    | Some cs when not (List.for_all (fun (c : expr) -> c.ty = TBool) cs) ->
      (* a and b of dynamic code: the first operand that decides, as CPython gives it (each
         later operand evaluated only while the earlier ones have not decided) *)
      let res = new_var Hidden.boolop TAny in
      let inner = match vs with { A.desc = A.BoolOp _; loc = first; _ } :: _ -> first.line = loc.line && first.col = loc.col | _ -> false in
      res.cname_ <- Hidden.boolop_cpp ~inner loc;
      let cur = mk (Local res) TAny loc in
      let rec chain = function
        | [] -> []
        | (c : expr) :: rest ->
          let set = mk_stmt (Assign (res, to_any c.loc c)) c.loc in
          if rest = [] then [ set ]
          else
            let t = dyn "truth" TBool loc [ cur ] in
            let go_on = if op = A.And then t else mk (Not t) TBool loc in
            [ set; mk_stmt (If (go_on, chain rest, [])) loc ] in
      mk (Comp (chain cs, res)) TAny loc
    | Some cs -> mk (if op = A.And then And cs else Or cs) TBool loc
    | None ->
    let first, rest = List.hd vs, List.tl vs in
    let entry = fs.narrowed in
    drop_rebound fs [ first ];
    let x = told fs first (check_expr fs ?expected first) in
    (* (`x or []` of a name that was only None so far: that list, or None) *)
    (match x.ty with
     | TVar n when op = A.Or && !Implicit.active && not (runs_on ())
                   && (match Hashtbl.find_opt Implicit.placeholders n with Some (Implicit.PPartial (_, "none")) -> true | _ -> false) ->
       let other = List.hd rest in
       settle_part loc x.ty (unwiden (if empty_container other then check_expr fs ~expected:x.ty other else check_expr fs other)).ty
     | _ -> ());
    if x.ty <> TBool then begin
      restore fs entry;
      operand_value fs ?expected loc op first x (match rest with [ b ] -> b | _ -> { e with desc = A.BoolOp (op, rest) })
    end else
    (* a later operand sees what the earlier ones narrow, as in a condition (check_cond):
       `x is not None and x.v > 0` as a value too *)
    let saved = entry in
    let vs = List.map (fun (v : A.expr) ->
        if v != first then drop_rebound fs [ v ];
        let c = if v == first then x else told fs v (check_expr fs v) in
        if c.ty = TBool then fs.narrowed <- (if op = A.And then fst else snd) (narrowings fs c) @ fs.narrowed;
        c) vs in
    restore fs saved;
    List.iter (fun (v : expr) -> if v.ty <> TBool then error v.loc "`and`/`or` on a %s is not supported outside a condition" (ty_name v.ty)) vs;
    mk (if op = A.And then And vs else Or vs) TBool loc)
  (* type(x) is T of an Any of dynamic code, T a built-in type (one of the program's, or a
     variable, is compared as any two type objects: another class may have its name) *)
  | A.Compare ({ desc = A.Call ({ desc = A.Name ("type", _); _ }, [ a ], []); _ }, [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ { desc = A.Name (t, _); _ } ])
    when dynamic_now () && builtin_name fs "type" && builtin_name fs t && (check_expr fs a).ty = TAny ->
    let r = dyn "builtin:typeis" TBool loc [ as_bound (check_any fs a); mk (Str t) TStr loc ] in
    if op = A.IsNot || op = A.NotEq then mk (Not r) TBool loc else r
  | A.Compare (a, ops, cs) -> check_compare fs loc a ops cs
  | A.IfExp (t, b, o) -> check_ifexp fs ?expected loc t b o
  | A.Subscript (v, i) when enum_named fs v <> None -> enum_subscript fs loc (Option.get (enum_named fs v)) i
  | A.Subscript (v, i) -> check_subscript fs loc v i
  (* a display of dynamic code with nothing expected: of Anys, as dynamic code holds it *)
  | (A.List elts | A.Tuple elts | A.Set elts)
    when dynamic_now () && (expected = None || expected = Some TAny || expected = Some (TList TAny))
         && List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts ->
    let name = match e.desc with A.List _ -> "list" | A.Tuple _ -> "tuple" | _ -> "set" in
    let r = dyn_items fs name loc elts in
    if expected = Some (TList TAny) then expect_ty loc ~target:(TList TAny) r else r
  | A.List elts when List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts ->
    starred_list fs ?expected:(if displays_any expected && expected = None then Some (TList TAny) else expected) loc elts
  | A.List elts when expected = None && displays_any expected -> list_lit fs ~expected:(TList TAny) loc elts
  | A.List elts -> list_lit fs ?expected loc elts
  | A.Tuple elts ->
    (* where a tuple is expected: its Any items boxed, an item of a union or a `T | None` (None
       itself), or of a base class, as that type *)
    let expected = match expected with
      | Some (TUnion us) -> List.find_opt (function TTuple ts -> List.length ts = List.length elts | _ -> false) us
      | e -> e in
    let rec takes = function
      | TAny | TUnion _ | TOptional _ | TTupleOf _ -> true
      | TClass c -> generic_of c == c && c.subclasses <> []
      | TTuple ts -> List.exists takes ts
      | TList t | TSet t | TFrozenSet t | TDict (_, t) -> takes t
      | _ -> false in
    let slots = match expected with
      | Some (TTuple ts) when List.length ts = List.length elts ->
        (* (a lambda's parameters have the types expected of it) *)
        let lambda t (x : A.expr) = match t, x.desc with TFunc _, A.Lambda _ -> true | _ -> false in
        List.map2 (fun t x -> if takes t || lambda t x || holds_empty x || dynamic_now () then Some t else None) ts elts
      | Some (TTupleOf t) when takes t -> List.map (fun _ -> Some t) elts   (* (None among them too) *)
      (* a display of dynamic code with nothing expected: a tuple of Anys *)
      | (None | Some TAny) when displays_any expected -> List.map (fun _ -> Some TAny) elts
      | _ -> List.map (fun _ -> None) elts in
    let es = List.map2 (fun x slot ->
        match slot with
        | Some t ->
          let y = expect_ty x.A.loc ~target:t (check_expr fs ~expected:t x) in
          (* (an object of a subclass, or None, is that pointer) *)
          (match t with TClass _ | TOptional _ when not (equal_ty y.ty t) -> { y with ty = t } | _ -> y)
        | None -> unwiden (check_expr fs x)) elts slots in   (* (u8(1), u8(2)): a tuple[u8, u8], as mypy infers *)
    (* a `T | Any` (Hir.TMaybe) where a T is expected *)
    let es = match expected with
      | Some (TTuple ts) when List.length ts = List.length es ->
        List.map2 (fun t (x : expr) -> match x.ty with
            | TMaybe u when equal_ty t u -> expect_ty x.loc ~target:t (widen x)
            | _ -> x) ts es
      | _ -> es in
    List.iter (fun (x : expr) -> if x.ty = TNone then error x.loc "None in this tuple needs a type: annotate the variable, with T | None in its place (x: tuple[str, int | None] = ...)") es;
    mk (TupleLit es) (TTuple (List.map (fun (x : expr) -> x.ty) es)) loc
  | A.JoinedStr parts -> fstring fs loc parts
  (* a dict or set comprehension of dynamic code: an Any that each value is put in as it comes (comp_append) *)
  | A.Comp ((`Dict | `Set), _, _) when (expected = None || expected = Some TAny) && displays_any expected -> comp_expr fs ~expected:TAny e
  (* a set display of dynamic code: the VM's set of Anys, CPython's table *)
  | A.Set elts when (expected = None || expected = Some TAny) && displays_any expected
                    && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts) ->
    (* of constants only, CPython merges a frozenset constant into set(): its own order *)
    let elts, constant = set_display elts in
    let spec = if constant then "builtin:set_ofc" else "builtin:set_of" in
    dyn spec TAny loc (List.map (fun x -> as_bound (check_expr fs ~expected:TAny x)) elts)
  | A.Comp (`List, _, _) when displays_any expected && (expected = None || expected = Some TAny) -> comp_expr fs ~expected:(TList TAny) e
  | A.Comp ((`List | `Set | `Dict), _, _) -> comp_expr fs ?expected e
  (* a dict display of dynamic code with nothing expected: the VM's dict of any keys, each key
     and then its value evaluated in order *)
  | A.Dict (ks, vs) when (expected = None || expected = Some TAny) && displays_any expected && List.for_all Option.is_some ks ->
    let kvs = List.concat (List.map2 (fun k v -> [ as_bound (check_any fs (Option.get k)); as_bound (check_any fs v) ]) ks vs) in
    dyn "builtin:dict_of" TAny loc kvs
  | A.Dict (ks, vs) when (expected = None || expected = Some TAny) && displays_any expected -> dyn_dict_items fs "dict" loc (List.combine ks vs)
  | A.Dict (ks, vs) -> dict_expr fs ?expected loc ks vs
  | A.Set elts -> set_lit fs ?expected loc elts
  | A.Lambda (args, body) -> check_lambda fs ?expected loc args body
  | A.Comp (`Gen, [ x ], gens) when dynamic_now () -> dyn_genexp fs loc x gens
  | A.Comp (`Gen, _, _) ->
    error loc "a generator expression is supported only as the argument of sum, min, max, any, all, sorted, list, set or str.join yet"
  | A.Yield _ | A.YieldFrom _ ->
    error loc "yield is supported only as a statement or as the whole value of an assignment to a name"
  | A.Await _ ->
    error loc "await is supported only as a statement, or as the whole value of an assignment to a name or of a return"
  | A.NamedExpr ({ desc = A.Name (n, _); _ }, value) -> check_walrus fs loc n value
  | A.NamedExpr _ -> error loc "cannot use assignment expressions with this target"
  | A.Starred _ -> error loc "* is not supported here (only in a list display, [a, *xs], and in a call's arguments)"
  | A.Slice (lo, hi, st) when dynamic_now () -> dynamic_slice fs loc lo hi st   (* (m[1:, 2]) *)
  | A.Slice _ -> error loc "slices are not supported yet"
  | A.FormattedValue _ -> error loc "unexpected f-string part"

(* v[i] and slices *)
and check_subscript fs loc (v : A.expr) (i : A.expr) = check_subscript_of fs loc (check_expr fs v) i

and check_subscript_of fs loc (v : expr) (i : A.expr) =
  if may_be_none v && not (is_quiet fs i) then begin
    (* (the index is evaluated before None raises) *)
    let o, first = hold_none fs loc "of" loc v in
    let more, i = held_index fs loc i in
    let r = check_subscript_of fs loc (mk (Local o) v.ty v.loc) i in
    let res, last = hold_none fs loc "item" loc r in
    mk (Comp ((first :: more) @ [ last ], res)) r.ty loc
  end else
  let v = enum_class_value fs (settle (Raises "'NoneType' object is not subscriptable") v) in
  let index what = [ (i, Raises (what ^ " indices must be integers or slices, not NoneType")) ] in
  let uses = match v.ty with
    | TStr -> [ (i, Raises "string indices must be integers, not 'NoneType'") ]
    | TBytes -> [ (i, Raises "byte indices must be integers or slices, not NoneType") ]
    | TByteArray -> index "bytearray"
    | TList _ -> index "list"
    | TTuple _ | TTupleOf _ -> index "tuple"
    | TDict (k, _) when not (takes_none k) -> [ (i, KeyOf) ]
    | _ -> [] in
  settling uses (fun () -> check_subscript_ fs loc v i)

and check_subscript_ fs loc (v : expr) (i : A.expr) =
  if dyn_any [ v ] then begin
    match i.desc with
    | A.Slice (lo, hi, st) ->
      let args = v :: dyn_slice_bounds fs loc lo hi st in
      (match slice_maker fs loc [ "__getitem__" ] with Some k -> dyn "builtin:getslice" TAny loc (args @ [ k ]) | None -> dyn "getslice" TAny loc args)
    | _ -> dyn "getitem" TAny loc [ v; as_bound (check_any fs i) ]
  end else
  let by_ints = match i.desc, v.ty with
    | A.Slice (lo, hi, st), (TStr | TBytes | TByteArray | TList _ | TTupleOf _) ->
      sliced_by_ints fs v lo hi st (fun v lo hi -> match v.ty with
          | TBytes | TByteArray -> Bytes_check.slice loc v lo hi
          | TStr -> call_builtin_ StrSlice TStr loc [ v; lo; hi ] [ 0; 1; 2 ]
          | _ -> call_rt_ (runtime ~allocates:(Some "allocates a list") (CMethod "slice")) v.ty loc [ v; lo; hi ] [ 0; 1; 2 ])
    | _ -> None in
  if by_ints <> None then Option.get by_ints else
  (* dynamic code's typed str, list or tuple, sliced by Anys, or a tuple indexed by one *)
  let by_any = dynamic_now () && dyn_boxable [ v ] && (match (v.ty, i.desc) with
      | (TStr | TBytes | TByteArray | TList _ | TTupleOf _ | TTuple _), A.Slice (lo, hi, st) ->
        List.exists (function Some b -> (check_expr fs b).ty = TAny | None -> false) [ lo; hi; st ]
      | TTuple _, _ when (check_expr fs i).ty = TAny -> true
      (* (an index that may be a slice object) *)
      | (TStr | TBytes | TByteArray | TList _ | TTupleOf _ | TTuple _), _ ->
        slices_in_use () && (match i.desc with A.Slice _ -> false | _ -> true)
        && (match (check_expr fs i).ty with TAny -> true | TClass c -> c.cmod = "_dyn_slice" | _ -> false)
      | _ -> false) in
  if by_any then
    let ty = v.ty in
    let raises = match v.e with NotNone (_, Raises _) -> true | _ -> false in
    bind_first ~always:raises fs "sliced" loc (to_any loc v) @@ fun v ->
    match i.desc with
    | A.Slice (lo, hi, st) ->
      let part = dyn "getslice" TAny loc (v :: dyn_slice_bounds fs loc lo hi st) in
      (match ty with TStr | TBytes | TByteArray -> dyn_to loc ~target:ty part | _ -> part)
    | _ -> dyn "getitem" TAny loc [ v; as_bound (check_any fs i) ]
  else
  let () = no_any v "indexing it" in
  match (v.ty, i.desc) with
  | TClass _, _ when Cdata_check.is_cdata v.ty -> Cdata_check.index (fun ?expected a -> check_expr fs ?expected a) loc v i
  | (TBytes | TByteArray), A.Slice (lo, hi, None) ->
    let bound d = function
      | None -> mk (Int d) TInt loc
      | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
    Bytes_check.slice loc v (bound 0L lo) (bound (Syntax.Int_mode.max_value ()) hi)
  | (TBytes | TByteArray), A.Slice (lo, hi, Some st) ->
    let st' = check_expr fs st in
    if st'.ty <> TInt then error st.loc "a slice step must be an int";
    Bytes_check.slice_step loc v (slice_bound fs lo) (slice_bound fs hi) st'
  | (TBytes | TByteArray), _ when not (is_slice_object fs i) ->
    let i = check_index fs i in
    let i = if dyn_any [ i ] then dyn_index fs v.ty i else i in
    no_any i "indexing with it";
    Bytes_check.index loc v i
  | TArray _, A.Slice (lo, hi, st) -> Array_check.slice loc v (array_bounds fs lo hi st)
  | TArray t, _ ->
    let i = check_expr fs i in
    no_any i "indexing with it";
    if i.ty <> TInt then error i.loc "array indices must be integers";
    mk (Index (v, i)) t loc
  | TStr, A.Slice (lo, hi, None) ->
    let bound d = function
      | None -> mk (Int d) TInt loc
      | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
    let lo = bound 0L lo in
    let hi = match (hi, v.e) with
      | None, (Local _ | Str _ | Const _) -> call_builtin_ Len TInt loc [ v ] [ 0 ]
      | _ -> bound (Syntax.Int_mode.max_value ()) hi in
    call_builtin_ StrSlice TStr loc [ v; lo; hi ] [ 0; 1; 2 ]
  | (TList _ | TTupleOf _), A.Slice (lo, hi, None) ->
    let bound d = function
      | None -> mk (Int d) TInt loc
      | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
    call_rt_ (runtime ~allocates:(Some "allocates a list") (CMethod "slice")) v.ty loc [ v; bound 0L lo; bound (Syntax.Int_mode.max_value ()) hi ] [ 0; 1; 2 ]
  | (TStr | TList _ | TTupleOf _), A.Slice (lo, hi, Some st) ->
    (* xs[a:b:c]: omitted bounds are None (their meaning depends on the step's sign) *)
    let st' = check_expr fs st in
    if st'.ty <> TInt then error st.loc "a slice step must be an int";
    let what = if v.ty = TStr then "allocates a str" else "allocates a list" in
    call_rt_ (runtime ~fails:true ~allocates:(Some what) (CMethod "slice")) v.ty loc [ v; slice_bound fs lo; slice_bound fs hi; st' ] [ 0; 1; 2; 3 ]
  | TClass c, _ when is_typeddict c -> td_read loc v c (td_key c i)
  | TClass c, _ when is_namedtuple c -> (
    (* p[0]: the field at a constant index *)
    let fields = (generic_of c).fields in
    let n = List.length fields in
    match i.desc with
    | A.Slice _ -> error loc "slices of a NamedTuple are not supported yet"
    | _ -> (
      match const_int (check_expr fs i) with
      | Some k when Int64.to_int k >= -n && Int64.to_int k < n ->
        let k = Int64.to_int k in
        let f = List.nth fields (if k < 0 then k + n else k) in
        mk (Field (v, c, f)) (member_ty c f.fty) loc
      | Some _ -> error i.loc "tuple index out of range (%s has %d fields)" c.cname n
      | None -> error i.loc "a NamedTuple is indexed by a constant int (each field has its own type)"))
  | TClass c, A.Slice (lo, hi, st) when Bytes_check.is_view v.ty -> dunder fs loc v c "_part" (view_bounds lo hi st i.loc) ~order:[ 0; 1; 2 ]
  | TClass c, _ when Bytes_check.is_view v.ty && not (is_slice_object fs i) -> dunder fs loc v c "_item" [ i ] ~order:[ 0; 1 ]
  | TClass c, A.Slice _ when Dunders.find v.ty "__getitem__" <> None -> dunder fs loc v c "__getitem__" [ i ] ~order:[ 0; 1 ]
  | (TStr | TList _ | TTupleOf _ | TBytes | TByteArray), _ when is_slice_object fs i ->
    let pre, part = sliced_by fs loc v i in
    let x = check_expr fs part in
    let res = new_var (Hidden.part "sliced_result" i.loc) x.ty in
    let last = mk_stmt (Assign (res, x)) loc in
    mk (Comp (pre @ [ last ], res)) x.ty loc
  | _, A.Slice _ -> error loc "slices of a %s are not supported yet (str, list and tuple[T, ...] slices are)" (ty_name v.ty)
  | TDict ((TStr | TInt) as k, t), _
    when mixed_now () && !into_hinted <> Hinted && not (Stdmods.in_std_module ())
         && (match v.e with Call (Builtin { bk = DictLit; _ }, _, _) -> false | _ -> true)   (* (a display: dynamic code's own) *)
         && (let x = check_expr fs ~expected:k i in x.ty = TAny && not (!proved !cur_mod x.loc k)) ->
    let (d, first), (key, second) = held_part fs loc "looked_in" i.loc v, held_part fs loc "looked_up" i.loc (check_expr fs ~expected:k i) in
    let found = mk (Index (check_expr fs d, equal_key fs i.loc d key k)) t loc in
    let res, last = hold_none fs loc "found" i.loc found in
    mk (Comp ([ first; second; last ], res)) t loc
  | TDict (k, t), _ ->
    let i' = expect_read i.loc ~target:k (check_expr fs ~expected:k i) in
    (* d[m] with a u64 read as an int: looked up by its value where it is lowered (Lexpr_values.u64_key) *)
    mk (Index (v, i')) t loc
  | TStr, _ ->
    let i = check_index fs i in
    let i = if dyn_any [ i ] then dyn_index fs v.ty i
      else if (match i.ty with TClass c -> Dynamic.is_value_enum c | _ -> false) then expect_ty i.loc ~target:TInt i else i in
    no_any i "indexing with it";
    if i.ty <> TInt then error i.loc "a str index must be an int";
    mk (Index (v, i)) TStr loc
  | (TList t | TTupleOf t), _ ->
    let i = check_index fs i in
    let i = if dyn_any [ i ] then dyn_index fs v.ty i
      else if (match i.ty with TClass c -> Dynamic.is_value_enum c | _ -> false) then expect_ty i.loc ~target:TInt i else i in
    no_any i "indexing with it";
    if i.ty <> TInt then error i.loc "a list index must be an int";
    mk (Index (v, i)) t loc
  | TTuple ts, _ -> (
    let i' = check_index fs i in
    if i'.ty <> TInt then error i.loc "a tuple index must be an int";
    let n = List.length ts in
    match const_int i' with
    | Some k ->
      (* a constant index (negative from the end): the item, of its own type *)
      let k = Int64.to_int k in
      let k = if k < 0 then k + n else k in
      if k < 0 || k >= n then error i.loc "tuple index out of range";
      let hold what x = let v, s = hold_hidden fs loc ("struct_" ^ what) loc x in (mk (Local v) v.vty loc, s) in
      (match Struct_expand.item hold loc v k with Some x -> x | None -> tuple_item loc v k)
    | None -> (
      (* an index known only when it runs: the items must be of one type *)
      match ts with
      | t :: rest when List.for_all (equal_ty t) rest ->
        call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc "snakehead::tuple_index")) t loc [ v; i' ]
      | _ -> error i.loc "a tuple of items of different types is indexed only by a constant here"))
  | TClass c, _ when is_frame_summary c -> traceback_not_yet ~hint:"read its attributes" loc "indexing a FrameSummary"
  | _, A.Constant (A.Int "0") when match_group v "group" [ i ] [] <> None -> method_call fs loc i v "_whole" [] []   (* m[0] *)
  | TClass _, _ when (check_expr fs i).ty = TInt && held_list fs loc v "__getitem__" <> None ->
    check_subscript_ fs loc (Option.get (held_list fs loc v "__getitem__")) i
  | TClass c, _ when Dunders.find v.ty "__getitem__" <> None -> dunder fs loc v c "__getitem__" [ i ] ~order:[ 0; 1 ]
  | TClass _, _ when dynamic_now () && dyn_boxable [ v ] -> dyn "getitem" TAny loc [ to_any loc v; as_bound (check_any fs i) ]
  | TDictView _, _ ->   (* mypy's error (CPython: TypeError, not subscriptable) *)
    error loc "Value of type \"%s\" is not indexable: a dict view is not a list (list(view) is one)" (ty_name v.ty)
  | TType t, _ when dynamic_now () ->   (* (cls[name] in an Enum) *)
    let x = dyn "getitem" TAny loc [ to_any loc v; as_bound (check_any fs i) ] in
    (match t with TClass c when Dynamic.is_enum_class c && not (Dynamic.is_value_enum c) -> dyn_to loc ~target:t x | _ -> x)
  | _ -> error loc "indexing a %s is not supported yet" (ty_name v.ty)

and check_name fs loc n =
  match lookup_local fs n with
  | Some v when Hashtbl.length Anys.lost_vars > 0 && Hashtbl.mem Anys.lost_vars v.vid -> error loc "%s" Anys.cascade
  | None when Anys.lost ("global:" ^ n) -> error loc "%s" Anys.cascade
  | None when bound_in_unit fs loc n -> check_name fs loc n
  | Some v ->
    Option.iter (plain_params loc n) (local_func fs v);
    let x = local_expr fs v loc in
    let in_closure = (match Hashtbl.find_opt fs.vars v.vname with Some w -> w != v | None -> true)
                     && not (List.exists (fun (_, w) -> w == v) fs.scoped) in
    if in_closure && v.vforward = None then clause_name_read fs loc v;
    (* a local assigned only after the closure was made (forward_ref), or an except clause's `as`
       name after the clause (clause_name_read): a closure's read of it is CPython's NameError
       where the assignment has not run yet, or the clause has ended *)
    (match v.vforward with
     | Some flag_name when flag_name <> "" && in_closure -> (
       match lookup_local fs flag_name with
       | Some flag ->
         let global = flag_name = Names.hidden ("clause_global_" ^ v.vname) in
         call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::free_var")) x.ty loc
           ([ x; mk (Local flag) TBool loc; mk (Str v.vname) TStr loc ] @ if global then [ mk (Bool true) TBool loc ] else [])
       | None -> x)
     | _ -> x)
  | None ->
    if Hashtbl.mem fs.local_names n && Hashtbl.mem pending_vars n && List.mem n (W.rebound_globals !W.module_body) then
      (* a function may have assigned it through `global` before this line: CPython reads that *)
      error loc "module variable %s is read here before the top's own assignment of it; a function that assigns it through `global` may have run first, which this check does not follow: not supported (a compile-time difference; assign %s at the top before this line)" n n
    else if Hashtbl.mem fs.local_names n && Hashtbl.mem pending_vars n then
      error loc "module variable %s is used before it is assigned: CPython raises NameError here" n
    else if Hashtbl.mem fs.local_names n && not (List.mem n fs.unbound) then error loc "local variable %s is used before it is assigned" n
    else if Hashtbl.mem fs.local_names n && fs.function_scope then clause_ended loc n
    else if class_name fs n then
      let o = class_receiver fs loc in
      (* (what a class that derives from a program's is compiled as, Syntax.Loaded.derived: its methods take an object of any class) *)
      let own = match o.ty with TClass c -> Syntax.Diag.is_own_class c.cname | _ -> false in
      if own then dyn "builtin:type" TAny loc [ to_any loc o ] else type_of_object loc o
    else if n = Hidden.class_object && fctx.binding = Class None then class_receiver fs loc
    else if n = "self" && fs.self_cls <> None && fctx.binding = Instance then begin
      (* (what an inner function reads is the variable, which the method may bind again before the call) *)
      (match fctx.meth with
       | Some m when fs.outer <> None && Hashtbl.mem (W.assigned_names m.mast.body) "self" ->
         error loc "self read in a function inside a method that assigns self is not supported yet: give the variable another name"
       | _ -> ());
      (* in a closure: captured, by it and by the closures it is in *)
      let rec mark s = match s.outer with Some o -> s.uses_self <- true; mark o | None -> () in
      mark fs;
      mk Self (TClass (self_type_of (Option.get fs.self_cls))) loc
    end
    else begin
      match if hidden_global fs n then None else Hashtbl.find_opt fs.menv.globals n with
      | Some (GConst { kty = TStr; kvalue = { e = Str _; _ } as v; _ }) -> { v with loc }   (* a str constant: its literal *)
      | Some (GConst k) -> mk (Const k) k.kty loc
      | Some (GVar v) when !Decl.in_def_time && v.vglobal = Some !cur_mod && Hashtbl.mem (W.module_var_names ()) n ->
        def_time_var_read loc n
      | Some (GVar v) when !Decl.in_def_time && v.vglobal <> Some !cur_mod && !Def_defaults.checking <> None ->
        (* (another module's, which its functions may set: read once, when the def runs) *)
        Def_defaults.turn_out_computed ();
        mk (Local v) v.vty loc
      | Some (GVar v) when !Decl.in_def_time && !Decl.in_field_default && v.vglobal <> Some !cur_mod ->
        field_defaults := (!Syntax.Diag.file, loc, v) :: !field_defaults;
        local_expr fs v loc
      | Some (GVar v) when dynamic_now () -> mk (Local v) v.vty loc
      | Some (GVar v) -> local_expr fs v loc   (* a module variable, which a test narrows as it does a local that functions share *)
      | Some (GFunc f) when implicit_func f -> mk (FuncRef f) (inferred_func_value fs f) loc
      | Some (GFunc f) when gc_function "collect" f -> collected_count loc
      | Some (GFunc f) when dynamic_now () && Stdmods.is_std_module f.fmod && f.fmod <> !cur_mod && called_as_value fs loc n f <> None ->
        let w = Option.get (called_as_value fs loc n f) in
        mk (FuncRef w) (TFunc (List.map (fun p -> p.pty) w.fsig.params, w.fsig.ret)) loc
      | Some (GFunc f) when f.fast.type_params <> [] ->
        error loc "the generic function %s needs a function type here: assign it where one is annotated (f: Callable[[int], int] = %s)" n n
      | Some (GFunc f) when Hashtbl.mem overloads (func_key f) && f.fmod = "math" && List.mem f.name [ "log2"; "log10" ] ->
        (* a lambda calling its float form, as for the others of math *)
        host_value_lambda fs loc [ TFloat ] TFloat (fun args -> A.mk (A.Call (A.mk (A.Name (n, A.Made)) loc, args, [])) loc)
      | Some (GFunc f) when Hashtbl.mem overloads (func_key f) ->
        error loc "the overloaded function %s as a value is not supported yet: call it" n
      | Some (GFunc f) when f.generator = None && f.extern <> None ->
        (* a host function as a value: a lambda calling it, so that the call checks what any
           call of it checks (its exceptions, its allocations) *)
        plain_params ~host:true loc n f.fsig.params;
        host_value_lambda fs loc (List.map (fun p -> p.pty) f.fsig.params) f.fsig.ret
          (fun args -> A.mk (A.Call (A.mk (A.Name (n, A.Made)) loc, args, [])) loc)
      | Some (GFunc f) when Log_calls.is_function f -> Log_calls.no_value loc ("log." ^ f.name)
      | Some (GFunc f) when (f.generator = None || dynamic_now ()) && f.extern = None ->
        if gc_function "disable" f then collections_held loc;
        plain_params loc n f.fsig.params;
        let f = Option.value (memo_part fs f Syntax.Memo.value) ~default:f in
        result_by_values fs loc f [];
        mk (FuncRef f) (TFunc (List.map (fun p -> p.pty) f.fsig.params, f.fsig.ret)) loc   (* a function value *)
      | Some (GClass c) when c.tparams = [] && subclass c Exceptions.base_exc ->
        (* an exception class as a value, a type[BaseException] (suppress(KeyError)): its type
           object, as type(e) gives it *)
        mk (TypeRef (TClass c)) (TType (TClass c)) loc
      | Some (GClass c) when c.tparams = [] && not (is_protocol c) && not (is_typeddict c) ->
        (* a class as a value: its type object (reflection's step 2, SPEC.md 3.6) *)
        mk (TypeRef (TClass c)) (TType (TClass c)) loc
      | Some (GClass _) | Some (GFunc _) -> error loc "%s can only be called here" n
      | Some (GModule _) -> error loc "module %s can only be used as module.name" n
      | Some (GTyping "TYPE_CHECKING") -> mk (Bool false) TBool loc   (* typing.TYPE_CHECKING is False at run time *)
      | Some (GTyping ("InterpreterPoolExecutor" | "Future")) -> error loc "concurrent.futures.%s is not supported as a value (call InterpreterPoolExecutor; Future is a type)" n
      | Some (GTyping "array") -> error loc "array.array is not supported as a value (call it: array(\"I\", xs))"
      | Some (GTyping _) -> error loc "%s is a typing name" n
      | Some (GAlias _) -> error loc "%s is a type alias: it can only be used in annotations" n
      | Some (GEnum en) -> mk (TypeRef (TEnum en)) (TType (TEnum en)) loc   (* its type object (step 2) *)
      | None -> (
        match n with
        | _ when hidden_global fs n && not (Hashtbl.mem fs.local_names n) ->
          if forward_ref fs loc n then check_name fs loc n
          else error loc "%s is read here by a closure before the enclosing function assigns it, as CPython allows (it reads %s when the closure runs); in a comprehension: not supported (assign %s before the closure is made)" n n n
        | n when n = Syntax.Local_classes.omitted -> dyn "builtin:omitted" TAny loc []
        | "NotImplemented" when dynamic_now () ->
          (* the operators' dispatch goes on to the other operand's method *)
          if fs.ret = TBool then (Dunders.any_decline := true; dyn "builtin:declined" TBool loc []) else dyn "builtin:notimplemented" TAny loc []
        | "NotImplemented" when fs.ret = TBool ->
          (* __eq__'s answer for another type: never reached, `other` is of this class; or for one of its
             family (an override's `isinstance(other, Dog)` where the base's takes any Animal): the == that
             called it then asks the other operand, and compares by identity where that declines too *)
          (match Context.fctx.meth with
           | Some m when Dunders.may_decline_eq m ->
             Dunders.any_decline := true;
             call_rt (runtime ~allocates:nothing ~level:Pure (CFunc Dunders.decline)) TBool loc []
           | _ -> mk (Bool false) TBool loc)
        | "NotImplemented" ->
          error loc "NotImplemented is supported only as `return NotImplemented` in the methods of the binary operators (__add__, __radd__...), of < <= > >= and in __eq__"
        (* a built-in as a value in dynamic code (key=len): a lambda calling it *)
        | "len" | "int" | "float" | "str" | "repr" | "abs" | "bool" | "sorted" | "list" | "tuple" | "sum"
          | "min" | "max" | "ord" | "chr" | "reversed" | "iter" | "next" | "any" | "all" | "hash" | "id" when dynamic_now () ->
          let p = { A.name = "_value"; annotation = None; aloc = loc } in
          let body = A.mk (A.Call (A.mk (A.Name (n, A.Made)) loc, [ A.mk (A.Name ("_value", A.Made)) loc ], [])) loc in
          check_lambda fs loc { A.posonlyargs = []; args = [ p ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } body
        | ("int" | "float" | "str" | "bool") when builtin_name fs n ->
          (* a built-in scalar type as a value: its type object (step 2) *)
          let t = match n with "int" -> TInt | "float" -> TFloat | "str" -> TStr | _ -> TBool in
          mk (TypeRef t) (TType t) loc
        | "print" | "len" | "int" | "float" | "range" | "abs" | "super" ->
          error loc "%s can only be called here" n
        | "str" | "bool" | "list" | "dict" | "set" | "tuple" ->
          error loc "the built-in %s as a value (or its methods, %s.name) is not supported here: write a lambda" n n
        | _ when Hashtbl.mem (W.module_var_names ()) n && not (Hashtbl.mem pending_vars n) ->
          (* read where CPython runs it when the def or class statement runs: a parameter's default,
             a field's default, a decorator *)
          def_time_var_read loc n
        | _ when typed_by_top fs n <> None -> mk (Local (Option.get (typed_by_top fs n))) (Option.get (typed_by_top fs n)).vty loc
        | _ when Hashtbl.mem pending_vars n ->
          error loc "module variable %s is read here before its type is known (it is inferred from the module's initialisation): annotate it (%s: T = ...)" n n
        | _ when List.mem n fs.unbound ->
          (* SPEC.md 4.2: the `as` name is unbound at the end of its clause, as in CPython, where a
             use after it is a NameError (UnboundLocalError in a function) when it runs *)
          clause_ended loc n
        | _ when forward_ref fs loc n -> check_name fs loc n
        | _ when late_name () -> undefined_name loc n
        | _ -> cycle_not_ready loc n; error loc "unknown name %s" n)
    end

(* cls(...) in a class method: C(...) where nothing derives from the class, else the maker of the
   receiver's class (Decl.add_makers), a class method called on the same object *)
and cls_call ?recv fs loc (args : A.expr list) (kws : A.keyword list) =
  let recv = match recv with Some r -> r | None -> class_receiver fs loc in
  let c = match recv.ty with TClass c -> c | _ -> assert false in
  if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args
  || List.exists (fun (k : A.keyword) -> k.arg = None) kws then
    if dynamic_now () then
      let c = to_any loc (type_of_object loc recv) in
      let p = dyn_items fs (match args with [ { desc = A.Starred _; _ } ] -> "args" | _ -> "list") loc args in
      dyn "call:/*" TAny loc [ c; p; dyn_dict_items fs "kwargs" loc (List.map (fun (k : A.keyword) ->
          (Option.map (fun n -> A.mk (A.Constant (A.Str n)) k.kloc) k.arg, k.value)) kws) ]
    else error loc "cls(...) with * or ** arguments is not supported yet"
  else
  let as_self (x : expr) = { x with ty = TClass c } in
  if Decl.makes_itself c then as_self (construct fs loc (generic_of c) args kws)
  else
    let shape = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    match find_method c (Decl.maker_name c (List.length args) shape) with
    | Some m ->
      Stdmods.(if not (checks_abstract c) then check_instantiable loc c);
      as_self @@ object_method_call fs loc (A.mk (A.Name ("cls", A.Made)) loc) recv c m.mname (args @ List.map (fun (k : A.keyword) -> k.value) kws) []
    | None ->
      (* arguments its __init__ does not take: the error of C(...) *)
      let x = as_self (construct fs loc c args kws) in
      (* an inference run: the types the call gives the __init__s, the subclasses' too; the check
         after it, with the hints, has the makers *)
      if !Implicit.active then begin
        List.iter (fun (d : cls) ->
            if d != c && subclass d c then
              match find_method d "__init__" with
              | Some m when implicit_meth m && m.mcls == d -> (try ignore (construct fs loc d args kws) with Syntax.Diag.Error _ -> ())
              | _ -> ()) !all_classes;
        x
      end
      else if c.tparams <> [] then error loc "cls(...) in a generic class is not supported yet: write %s(...)" c.cname
      else error x.loc "cls(...) of a class whose __init__ has no type hints is not supported yet: annotate the __init__ of %s" c.cname

(* x.m(...) of a union: the method of the member it holds, as mypy types it. The arguments are written once in each
   member's call, of which one runs. *)
and union_method fs loc (f : A.expr) given (b : expr) ts attr (args : A.expr list) (kws : A.keyword list) =
  let left = union_left given ts in
  of_each_member fs loc b ts left (fun x -> method_call fs loc f x attr args kws)

and check_call fs ?expected loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) : expr =
  Crossing.ask fs (Call (loc, f, args, kws, expected)) Crossing.an_expr (fun () ->
      if not (dynamic_now ()) || Stdmods.in_std_module () then check_any_call fs ?expected loc f args kws
      else if kws = [] && not (spreads_args args kws) && few_or_many fs f args <> None then
        wrong_arguments fs loc f args kws (loc, Option.get (few_or_many fs f args))
      else try check_any_call fs ?expected loc f args kws
        with Syntax.Diag.Error (l, m) when (own_arguments loc kws l m || (l = loc && kws = [] && few_or_many fs f args <> None)) && called_so fs f args kws -> wrong_arguments fs loc f args kws (l, m))

(* f( *xs, k=g()) of dynamic code, where g may change xs: CPython passes xs itself, and makes the tuple once the
   keywords' values are there. So xs and those are held, in that order. None: another call *)
and star_before_keywords fs ?expected loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  Option.map (fun (pre, args, kws) ->
      let r = check_any_call fs ?expected loc f args kws in
      if r.ty = TNone then begin
        let res = new_var (Hidden.part "spread_result" loc) TNone in
        mk (Comp (pre @ [ mk_stmt (ExprStmt r) loc; mk_stmt (Assign (res, mk None_ TNone loc)) loc ], res)) TNone loc
      end else
        let res, last = hold_hidden fs loc "spread_result" loc r in
        mk (Comp (pre @ [ last ], res)) r.ty loc) (star_held fs loc f args kws)

and check_any_call fs ?expected loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) : expr =
  match star_before_keywords fs ?expected loc f args kws with
  | Some r -> r
  | None ->
  if dynamic_now () then mark_used_up f args;
  match f.desc with
  | A.Name (n, _) when List.mem_assoc n fs.bound_methods -> check_any_call fs ?expected loc (method_of_bound fs f n) args kws
  (* a Thread's target and args= (Syntax.Threads) *)
  | A.Name (n, _) when String.starts_with ~prefix:"$thread_call" n ->
    (try check_call_ fs ?expected loc f args kws
     with Syntax.Diag.Error (l, m) when String.starts_with ~prefix:"expected Callable[" m ->
       error l "%s (the arguments in args= are those of target=, each with its type; for one that is left to its default, target=lambda: f(...))" m)
  | _ when expected = Some (TList TAny) -> check_call_ fs ?expected loc f args kws   (* xs: list[Any] = re.findall(...) *)
  | A.Name _ when (match re_function fs f with Some (("findall" | "split") as n) -> re_find fs n args kws <> None | _ -> false) ->
    let f, args, kws = Option.get (re_find fs (Option.get (re_function fs f)) args kws) in
    check_call_ fs ?expected loc f args kws
  | A.Attribute (p, (("findall" | "split") as n))
    when (match p.desc with A.Name _ | A.Call _ -> true | _ -> false)
         && Hashtbl.mem pctx.module_globals "re" && typed_find n (compiled_groups fs p) <> None ->
    check_call_ fs ?expected loc { f with desc = A.Attribute (p, Option.get (typed_find n (compiled_groups fs p))) } args kws
  | _ -> check_call_ fs ?expected loc f args kws

and check_call_ fs ?expected loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) : expr =
  match f.desc with
  | A.Name (n, _) when class_name fs n -> cls_call fs loc args kws
  (* a built-in the checker calls itself, whatever the program's names are *)
  | A.Name (n, _) when Hidden.builtin_named n <> None ->
    let n = Option.get (Hidden.builtin_named n) in
    (match List.assoc_opt n Exceptions.classes with
     | Some c -> builtin_exception fs loc c args kws
     | None -> call_builtin_fn fs loc n args kws)
  | _ when dynamic_now () && spreads_args (spread_literals args) kws && dyn_spreadable fs f && not (struct_packs fs f args kws)
           (* (not a bridge's call of the method behind it, Decl.bridge_to: no name that is looked up) *)
           && not (match f.desc with A.Attribute (_, attr) -> String.starts_with ~prefix:Hir.own_prefix attr | _ -> false) -> dyn_spread_call fs loc f (spread_literals args) kws
  | _ when dynamic_now () && spreads_args args [] && not (spreads_args (spread_literals args) []) -> check_call fs ?expected loc f (spread_literals args) kws
  | A.Name (n, _) when (match lookup_local fs n with Some v -> local_func fs v <> None | None -> false) ->
    call_local_func fs loc f (Option.get (lookup_local fs n)) args kws
  | A.Subscript ({ desc = A.Name (n, _); _ }, _)
    when (match global_of fs n with Some (GClass c) -> maker c <> None | _ -> false) ->
    let g = match global_of fs n with Some (GClass c) -> c | _ -> assert false in
    let t = written_type fs.menv f in
    let x = overload_call ~name:n fs loc (Option.get (maker g)) args kws in
    if not (equal_ty x.ty t) then error loc "a call with these arguments does not make the type written: another %s" n;
    x
  | A.Subscript ({ desc = A.Name (n, _); _ }, _)
    when (match global_of fs n with Some (GClass c) -> c.tparams <> [] | _ -> false) -> (
    (* Box[int](x): the instance named *)
    match written_type fs.menv f with
    | TClass i -> construct fs loc i args kws
    | _ -> assert false)
  | A.Name (n, _) when (match lookup_local fs n with Some { vty = TFunc _; _ } -> true | _ -> false) ->
    call_value fs loc (check_expr fs f) args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping n) && (fixed_of_name n <> None || wrap_of_name n <> None) -> (
    match (args, kws) with
    | [ { desc = A.Constant (A.Int s); _ } ], [] when (fixed_of_name n = Some U64 || wrap_of_name n = Some U64)
                                                    && Int64.of_string_opt s = None
                                                    && (Int64.of_string_opt ("0u" ^ s) <> None || not !Syntax.Int_mode.bigint) ->
      (* u64(0xFFFF_FFFF_FFFF_FFFF): a literal above 2**63 - 1, up to 2**64 - 1, held in its bits *)
      (match Int64.of_string_opt ("0u" ^ s) with
       | Some v -> mk (Int v) (TFixed U64) loc
       | None -> error loc "integer literal beyond 64 bits")
    | [ { desc = A.Constant (A.Int s); _ } ], [] when wide_literal s && fixed_name_is_int n -> fixed_literal loc n (Int64.of_string s)
    | [ { desc = A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }); _ } ], [] when wide_literal s && fixed_name_is_int n ->
      fixed_literal loc n (Int64.neg (Int64.of_string s))
    | _ ->
      let x = match simple_args fs loc n args kws 1 with [ x ] -> x | _ -> assert false in
      fixed_cast loc n x)
  | A.Name (n, _) when (match global_of fs n with
      | Some (GTyping ("replace" | "astuple" | "asdict" | "fields" | "field" | "InitVar" | "KW_ONLY" | "ClassVar")) -> true
      | _ -> false) -> dataclass_fn fs loc n args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping "assert_never") -> assert_never fs loc args kws
  (* assert_type(x, T): x, whose type is T and no other, as a type checker has it *)
  | A.Name (n, _) when global_of fs n = Some (GTyping "assert_type") ->
    (match args, kws with
     | [ x; t ], [] ->
       let x = check_expr fs x in
       if not (dynamic_now () || !Implicit.active || never_runs fs.narrowed) then begin
         let u = written_type fs.menv t in
         let found = Option.value (List.assq_opt x fctx.narrowed_reads) ~default:(unwiden x).ty in
         if not (is_exhausted fs x || same_to_a_checker found u) then
           error loc "Expression is of type \"%s\", not \"%s\"" (ty_name found) (ty_name u)
       end;
       x
     | _ -> error loc "assert_type() takes a value and a type")
  | A.Name (n, _) when global_of fs n = Some (GTyping "cast") -> typing_cast fs loc args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping "get_type_hints") -> get_type_hints fs loc args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping "InterpreterPoolExecutor") -> executor_new fs loc args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping "array") -> array_new fs loc args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping "Future") ->
    error loc "Future() is not supported: a Future comes from InterpreterPoolExecutor.submit()"
  | A.Name (n, _) when global_of fs n = Some (GTyping "narrow") -> snakehead_narrow fs loc args kws
  | A.Name (n, _) when global_of fs n = Some (GTyping "third_party_notices") ->
    (* the text of THIRD-PARTY-NOTICES.txt, with what the hosts added (runtime/src/notices.cpp) *)
    call_builtin ThirdPartyNotices TStr loc (simple_args fs loc n args kws 0)
  | A.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) && forward_ref fs loc n ->
    (* a local function of an enclosing function, defined after this closure (Check_names.forward_ref) *)
    check_call fs ?expected loc f args kws
  | A.Name (n, _) when builtin_name fs n -> call_builtin_fn fs loc n args kws
  | A.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                 && (match global_of fs n with Some (GVar { vty = TFunc _; _ }) -> true | _ -> false) ->
    (* a module variable holding a function *)
    call_value fs loc (check_expr fs f) args kws
  | A.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                 && (match global_of fs n with Some (GVar { vty = TAny | TClass _ | TOptional (TClass _) | TUnion _; _ }) -> false | _ -> true) -> call_global fs ?expected loc n args kws
  | A.Attribute (base, attr) -> call_attribute fs loc f base (seen_name fs base attr) args kws
  | _ -> (
    let c = check_expr fs f in
    let c = if may_be_none c then c else settle (Raises "'NoneType' object is not callable") c in
    match c.ty with
    | _ when may_be_none c && (match but_none c.ty with Some (TFunc _) -> true | _ -> false) && not (spreads_args args kws) -> none_call fs loc c args kws
    | TFunc _ -> call_value fs loc c args kws
    | TAny when dynamic_now () -> call_of_any fs loc c args kws
    | TClass k when dynamic_now () && find_method k "__call__" <> None -> call_of_any fs loc (to_any loc c) args kws   (* itemgetter(1)(xs) *)
    | TAny -> any_use loc "calling it"
    | TClass _ when Cdata_check.is_cdata c.ty -> cdata_call fs loc c args kws
    | TClass k when find_method k "__call__" <> None -> object_method_call fs loc f c k "__call__" args kws
    | TUnion ts when List.for_all (function TFunc _ -> true | TClass k -> find_method k "__call__" <> None | _ -> false) (union_left c ts) ->
      of_each_member fs loc c ts (union_left c ts) (fun x ->
          match x.ty with
          | TClass k -> object_method_call fs loc f x k "__call__" args kws
          | _ -> call_value fs loc x args kws)
    | TOptional (TClass _ | TFunc _) -> error loc "this value may be None: test `is not None` first"
    (* type(self)(...) in a method that names Self: as cls(...), so that a class of a module checked
       later is made too *)
    | TType (TClass k) when Decl.type_self f && fctx.self_type && fctx.binding = Instance && fs.outer = None
                            && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
                            && (Decl.makes_itself k || find_method k (Decl.maker_name k (List.length args) (List.filter_map (fun (k : A.keyword) -> k.arg) kws)) <> None) ->
      cls_call ~recv:(check_expr fs (A.mk (A.Name ("self", A.Made)) loc)) fs loc args kws
    | TType (TClass k) -> type_call fs loc c k args kws
    | TType t -> error loc "calling a type[%s] is not supported yet (a type[C] of a class C is)" (ty_name t)
    | t when !Implicit.active && Implicit.is_placeholder t -> placeholder_call fs loc c args kws
    | _ -> error loc "this call is not supported")

(* A call of a builtin function [n] (no local or global hides it): its handler. *)
and call_builtin_fn fs loc n (args : A.expr list) (kws : A.keyword list) =
  let args = match n with
    | "list" | "tuple" | "set" | "frozenset" | "sorted" | "reversed" | "enumerate" | "zip" | "min" | "max" | "sum" | "any" | "all"
    | "iter" | "map" | "filter" -> List.map (enum_as_list fs) args
    | _ -> args in
  let count = List.length args in
  let uses = List.concat (List.mapi (fun k (a : A.expr) ->
      match none_argument n k count with Some text -> [ (a, Raises text) ] | None -> []) args) in
  (* (two that may be None: which of them is, for the error's text, is known when it runs) *)
  let none = if (dynamic_now () || !typed_only) && count > 1 && (n = "min" || n = "max") then
      List.filter (fun (a : A.expr) -> match a.desc with A.Name _ | A.Attribute _ -> (match check_expr fs a with x -> may_be_none x && unboxable x.ty = None | exception _ -> false) | _ -> false) args
    else [] in
  match none with
  | _ :: _ :: _ ->
    if !typed_only then ignore (known_when_run loc "which argument is None");
    let before = !boxed_operands in
    boxed_operands := none @ before;
    Fun.protect ~finally:(fun () -> boxed_operands := before) (fun () -> call_builtin_fn_ fs loc n args kws)
  | _ -> settling uses (fun () -> call_builtin_fn_ fs loc n args kws)

(* sum((x for x in xs), start()) and the like in dynamic code, a generator expression among other arguments that may do
   something: CPython makes the generator, its first iterable's iterator with it, evaluates the others, then takes the
   items. So the iterable and the others are held in that order, and the call is one of those. None: another call *)
and gen_before_others fs loc n (args : A.expr list) (kws : A.keyword list) =
  let quiet (e : A.expr) = match e.desc with
    | A.Constant _ | A.Lambda _ | A.Name _ | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true
    | _ -> false in
  let gen (e : A.expr) = match e.desc with A.Comp (`Gen, _, _) -> true | _ -> false in
  let others = List.filter (fun a -> not (gen a)) args @ List.map (fun (k : A.keyword) -> k.value) kws in
  if not (dynamic_now () && List.mem n [ "sorted"; "sum"; "min"; "max"; "list"; "tuple"; "set"; "frozenset" ] && List.exists gen args)
     || List.for_all quiet others || List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args
     || List.exists (fun (k : A.keyword) -> k.arg = None) kws then None
  else begin
    let pre = ref [] and count = ref 0 in
    let hold (x : expr) (at : A.loc) =
      incr count;
      let v, s = hold_hidden fs loc (Printf.sprintf "before_%d" !count) loc x in
      pre := s :: !pre;
      a_name v.vname at in
    let held (e : A.expr) = match e.desc with
      | A.Comp (`Gen, [ x ], g :: gs) when not (quiet g.iter) || (check_expr fs g.iter).ty = TAny ->
        let it = as_bound (check_any fs g.iter) in
        let it = if it.ty = TAny then dyn "builtin:iter" TAny loc [ it ] else it in
        { e with desc = A.Comp (`Gen, [ x ], { g with iter = hold it g.iter.loc } :: gs) }
      | A.Comp (`Gen, _, _) -> e
      | _ when quiet e -> e
      | _ -> hold (as_bound (check_any fs e)) e.loc in
    let args = List.map held args in
    let kws = List.map (fun (k : A.keyword) -> { k with value = held k.value }) kws in
    let r = call_builtin_fn_ fs loc n args kws in
    let res, last = hold_hidden fs loc "before_result" loc r in
    Some (mk (Comp (List.rev !pre @ [ last ], res)) r.ty loc)
  end

and call_builtin_fn_ fs loc n (args : A.expr list) (kws : A.keyword list) =
  match gen_before_others fs loc n args kws with
  | Some r -> r
  | None ->
  match (n, args) with
  (* hasattr() of a module that is no file (Front answers the others') *)
  | "hasattr", [ { desc = A.Name (m, _); _ }; { desc = A.Constant (A.Str x); _ } ]
    when kws = [] && lookup_local fs m = None && (match global_of fs m with Some (GModule (MSys | MArray)) -> true | _ -> false) ->
    let m = match global_of fs m with Some (GModule MSys) -> "sys" | _ -> "array" in
    (match Stdmods.defines m x with
     | Ok b -> mk (Bool b) TBool loc
     | Error why -> error loc "hasattr() of module %s: %s" m why)
  (* hasattr(self, "f") of dynamic code, f a field of the class: whether it is set, with nothing else that could answer *)
  | "hasattr", [ ({ desc = A.Name ("self", _); _ } as o); { desc = A.Constant (A.Str f); _ } ]
    when kws = [] && dynamic_now () && not !Implicit.active && builtin_name fs n
         && (match check_expr_ fs o with
             | { ty = TClass c; e = Self; _ } ->
               find_field c f <> None && not (has_class_value c f) && class_attr_owner fs c f = None && not (own_class_attr c f)
               && find_method c f = None && find_method c "__getattr__" = None && find_method c "__getattribute__" = None
             | _ -> false) ->
    (match check_expr_ fs o with
     | { ty = TClass c; _ } as x -> mk (HasField (x, Option.get (find_field c f), false)) TBool loc
     | _ -> assert false)
  (* (Front's, no name that a program can write) *)
  | _, [ m; x ] when n = Names.module_attribute ->
    dyn "builtin:module_attribute" TAny loc [ check_expr fs m; check_expr fs x ]
  | _, [ x ] when n = Syntax.Held_ranges.bound -> int_arg fs x "range() takes ints"
  | _, [ x; t ] when n = Names.protocol_instance -> dyn "builtin:isinstance" TBool loc [ check_any fs x; check_any fs t ]
  | _, p :: what when n = Names.protocol ->
    dyn "builtin:protocol" TAny loc (check_any fs p :: List.map (fun x -> to_any loc (check_expr fs x)) what)
  | _, [ { desc = A.Name (c, _); _ }; { desc = A.Name (k, _); _ } ] when n = Names.copied ->
    (match global_of fs c, global_of fs k with
     | Some (GClass c), Some (GClass k) ->
       let value c = Anys.unreached (fun () -> to_any loc (mk (TypeRef (TClass c)) (TType (TClass c)) loc)) in
       dyn "builtin:copied" TAny loc [ value c; value k ]
     | _ -> mk None_ TNone loc)
  | _, [ { desc = A.Name (c, _); _ } ] when n = Names.abstract ->
    (match global_of fs c with
     | Some (GClass c) ->
       (match Stdmods.missing_abstract c with
        | Some text -> dyn "builtin:abstract" TAny loc [ Anys.unreached (fun () -> to_any loc (mk (TypeRef (TClass c)) (TType (TClass c)) loc)); to_any loc (mk (Str text) TStr loc) ]
        | None -> mk None_ TNone loc)
     | _ -> mk None_ TNone loc)
  | _ -> call_builtin_values fs loc n args kws

(* A call of global [n]: an Enum (by value), a function, a class's constructor. *)
and call_global fs ?expected loc n (args : A.expr list) (kws : A.keyword list) =
  match global_of fs n with
  | Some (GFunc fn) when Log_calls.is_log_module fn.fmod && List.mem fn.name [ "Text"; "Json" ] && log_std fs args <> None ->
    (* Text(sys.stdout): the stream as stdlib/_snakehead_log.py knows it *)
    call_global fs ?expected loc n (Option.get (log_std fs args)) kws
  | Some (GFunc fn) when Log_calls.is_function fn -> log_call fs loc (a_name n loc) fn.name None args kws
  | Some (GFunc { fmod = "itertools"; name = "_copied"; _ }) when !cur_mod = "itertools" -> (
    (* the runtime's: its body in stdlib/itertools.py only says what it takes and gives *)
    match List.map (check_expr fs) args with
    | [ { ty = TIter y; _ } as g; { ty = TIter _; _ } as like ] -> call_builtin (GenOp "copy") (TOptional (TIter y)) loc [ g; like ]
    | _ -> error loc "internal error: _copied() takes two iterators")
  | Some (GClass { cname; cmod; _ }) when (cmod = Dynamic.enum_module && cname = "Enum" || cmod = "_flags" && cname = "Flag") && !cur_mod <> cmod ->
    error loc "%s(...) is supported as NAME = %s(\"NAME\", names) at a module's top: write a class statement" cname cname
  | Some (GClass c) when Dynamic.is_enum_class c ->
    if List.length args <> 1 || kws <> [] then error loc "%s(...) of an Enum takes a member's value" n;
    let member () = dyn "call" TAny loc [ to_any loc (check_expr fs (A.mk (A.Name (n, A.Made)) loc)); to_any loc (as_bound (check_expr fs (List.hd args))) ] in
    if dynamic_now () then member () else for_dynamic (fun () -> dyn_to loc ~target:(TClass c) (member ()))   (* typed code: an object of the class *)
  | Some (GEnum en) -> (
    match simple_args fs loc n args kws 1 with
    | [ x ] -> call_builtin (EnumOf en) (TEnum en) loc [ expect_ty x.loc ~target:(enum_value_ty en) (enum_as_value x) ]
    | _ -> assert false)
  | Some (GFunc fn) when func_variants fs fn <> [] && Hashtbl.mem Syntax.Read_params.of_def (fn.fmod, fn.floc_) ->
    let defs = fn :: func_variants fs fn in
    read_call fs loc fn.name (List.map (fun (g : func) -> (g.fmod, g.floc_)) defs) defs
      ~names:(List.map (fun p -> p.pname) fn.fsig.params) args kws (fun g args kws ->
          if g.fast.type_params <> [] then generic_call fs loc g args kws
          else
            let xs, order = bind_args fs loc g.fsig.params args kws in
            mk (Call (Func g, xs, order)) g.fsig.ret loc)
  | Some (GFunc fn) when types_looked_for () && List.mem fn.name [ "unpack"; "unpack_from"; "iter_unpack" ] && struct_module fn.fmod && !cur_mod <> fn.fmod
                         && (match args with { desc = A.Starred _; _ } :: _ | [] -> false | _ -> true) ->
    let f = List.hd args in
    let texts = match constant_text (check_expr fs f) with Some f -> Some [ (f, true) ] | None -> struct_texts fs f in
    struct_unpack fs loc fn.fmod fn.name ~texts (List.tl args) kws (fun () ->
        let xs, order = bind_args fs loc fn.fsig.params args kws in
        mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc fn) when List.mem fn.name [ "pack"; "pack_into" ] && struct_typed fn.fmod && (!typed_only || Hashtbl.mem marked_mods !cur_mod)
                         && (match args with
                             | f :: rest -> List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) rest || constant_text (check_expr fs f) = None
                             | [] -> false) ->
    (* (dynamic code's *values, or its computed format: the module's own function, as when it runs) *)
    for_dynamic (fun () ->
        let xs, order = bind_args fs loc fn.fsig.params args kws in
        mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc { fmod; name; _ }) when List.mem name Struct_expand.functions && struct_typed fmod ->
    (match args with
     | f :: args -> struct_call fs loc fmod name (struct_layout f.loc (constant_text (check_expr fs f))) args kws
     | [] -> error loc "struct.%s() takes a format" name)
  | Some (GFunc ({ fsig = { ret = TTupleOf TAny; _ }; _ } as fn)) when struct_module fn.fmod && dynamic_now () ->
    (* what unpack() gives dynamic code: an Any, as its other tuples *)
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    to_any loc (mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc fn) when func_variants fs fn <> [] ->
    variant_call loc fn.name (fn :: func_variants fs fn) (fun (g : func) ->
        if g.fast.type_params <> [] then generic_call fs loc g args kws
        else
          let xs, order = bind_args ~floats:(Stdmods.is_std_module g.fmod) fs loc g.fsig.params args kws in
          mk (Call (Func g, xs, order)) g.fsig.ret loc)
  | Some (GFunc fn) when implicit_func fn -> implicit_call fs loc fn args kws
  | Some (GFunc { fmod = "math"; name = "hypot"; _ })
    when not (dynamic_now ()) && Stdmods.is_std_module "math" && kws = [] && (match args with [ _; _ ] | [ _; _; _ ] -> true | _ -> false)
         && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args) ->
    (* hypot of two or three coordinates: the runtime's, with no tuple of *coordinates made *)
    let xs = List.map (fun (a : A.expr) -> expect_ty a.loc ~target:TFloat (std_float fs TFloat (check_expr fs ~expected:TFloat a))) args in
    call_rt (runtime ~allocates:None ~fails:false (CFunc (Printf.sprintf "snakehead::math::hypot%d" (List.length xs)))) TFloat loc xs
  | Some (GFunc fn) when fn.fast.type_params <> [] -> generic_call fs loc fn args kws
  | Some (GFunc { fmod = "math"; name = ("floor" | "ceil" | "trunc") as name; _ })
    when dynamic_now () && Stdmods.is_std_module "math" && kws = []
         && (match args with [ { desc = A.Starred _; _ } ] -> false | [ a ] -> dyn_any [ check_expr fs a ] | _ -> false) ->
    (* of an Any: its __floor__, __ceil__ or __trunc__, or the number's *)
    dyn ("builtin:" ^ name) TAny loc [ check_expr fs (List.hd args) ]
  | Some (GFunc fn) when Hashtbl.mem overloads (func_key fn) -> (
    match overload_by_kind fs loc fn args kws with
    | Some r -> r
    | None -> overload_call fs loc fn args kws)
  | Some (GFunc fn) -> (
    if Syntax.Int_mode.narrow () && fn.fmod = "time" && String.ends_with ~suffix:"_ns" fn.name && Stdmods.is_std_module "time" then
      error loc "time.%s() passes 32 bits within seconds, and int has 32 bits (int = 32): use time.%s()" fn.name
        (String.sub fn.name 0 (String.length fn.name - 3));
    traceback_call loc fn args kws;
    if gc_function "disable" fn then collections_held loc;
    result_by_values fs loc fn args;
    let xs, order = bind_args ~floats:(Stdmods.is_std_module fn.fmod) fs loc fn.fsig.params args kws in
    match Stdmods.extern_of fn with
    | Some info -> call_rt_ info fn.fsig.ret loc xs order   (* the runtime's function itself *)
    | None ->
      let call = mk (Call (Func fn, xs, order)) fn.fsig.ret loc in
      let rec unboxed (x : expr) = match x.e with Call (Builtin _, [ y ], _) when x.ty = TAny -> unboxed y | _ -> x in
      match (fn.fmod, fn.name, xs) with
      (* copy.copy() of a list, or typed code's of a dict or a set: its own copy() *)
      | "copy", "copy", [ x ] when Stdmods.is_std_module "copy"
                                   && (match (unboxed x).ty with TList _ -> true | TDict _ | TSet _ -> not (dynamic_now ()) | _ -> false) ->
        let x = unboxed x in
        let copied = call_rt (container_method_info x.ty "copy" ~nargs:0 ~ret:x.ty ~writes:false ~fails:false) x.ty loc [ x ] in
        if dynamic_now () then to_any loc copied else copied
      | "copy", ("copy" | "deepcopy" | "replace"), x :: _ when Stdmods.is_std_module "copy" && not (dynamic_now ()) ->
        (* typeshed's `def copy(x: T) -> T`, which a dynamic module cannot say: a value of the argument's type *)
        let rec given (x : expr) = match x.e with Call (Builtin _, [ y ], _) when x.ty = TAny -> given y | _ -> x.ty in
        if fn.name = "deepcopy" then deep_fields fs loc (given x);
        (match given x with TAny -> call | t -> for_dynamic (fun () -> dyn_to loc ~target:t call))
      | _ -> memo_call fs loc fn args kws xs order)
  | Some (GClass c) when find_method c Syntax.New_method.make <> None ->   (* (a class with a __new__) *)
    let e d = A.mk d loc in
    check_expr fs (e (A.Call (e (A.Attribute (e (A.Name (n, A.Made)), Syntax.New_method.make)), args, kws)))
  | Some (GClass c) when maker c <> None -> overload_call ~name:n fs loc (Option.get (maker c)) args kws
  | Some (GClass c) when c.tparams <> [] -> (
    ensure_fields fs.menv c ~reader:fs;
    match expected with
    | Some (TClass i | TOptional (TClass i)) when generic_of i == c -> construct fs loc i args kws   (* b: Box[float] = Box(1.5) *)
    | _ ->
      (* the type arguments from the constructor's arguments, as a generic function's *)
      let std = Dunders.trusted c in
      let args0 = args in
      let args, kws = if std then mapping_args fs loc (ctor_params c) args kws else (args, kws) in
      check_positional loc c args;
      Stdmods.check_instantiable loc c;
      note_made loc c;
      let tys, xs, order, _ = infer_generic fs ~home:c.cmod ~ctor:true loc c.cname c.tparams (ctor_params c) TNone args kws in
      let i = instantiate c tys in
      let xs = fill_factories i (ctor_params i) xs in
      let xs = if std then shown_class fs (ctor_params i) args0 xs else xs in
      List.iter (fun (f : field) -> check_keys loc (member_ty i f.fty)) c.fields;
      mk (Call (Ctor (i, fresh_site ()), xs, order)) (TClass i) loc)
  | Some (GClass c) when is_typeddict c ->
    (* Movie(title="x", year=1) *)
    if args <> [] then error loc "a TypedDict is made from keyword arguments or a dict literal";
    td_make fs loc c (List.map (fun (k : A.keyword) ->
        match k.arg with Some n -> (n, k.kloc, k.value) | None -> error k.kloc "** arguments are not supported") kws)
  | Some (GClass c) when is_protocol c || Hashtbl.mem Syntax.Dyn_protocols.names (c.cmod, c.cname) -> error loc "%s is a Protocol: it cannot be made" c.cname
  | Some (GClass c) when c.cbuiltin && subclass c (base_exception fs.menv) ->
    builtin_exception fs loc c args kws
  | Some (GClass c) when subclass c (base_exception fs.menv) && init_source c = `None -> construct fs loc c args kws
  | Some (GClass c) ->
    if c.cbuiltin then error loc "creating a built-in exception is not supported yet: define a subclass";
    let x = construct fs loc c args kws in
    if is_value_object c then to_any loc x else x
  | Some (GAlias (TLiteral (base, [ l ]) as t)) when is_new_type l ->
    (* typing.NewType's: its argument, of the new type; a constant as it is, else a local's value *)
    let x = match args, kws with
      | [ a ], [] -> expect_ty a.A.loc ~target:base (check_expr fs ~expected:base a)
      | _ -> error loc "%s() takes one argument" n in
    (match x.e with
     | Int _ | Float _ | Local _ -> { x with ty = t }
     | _ ->
       let held = new_var (Hidden.taken loc) t in
       Hashtbl.replace fs.local_names held.vname (); Hashtbl.replace fs.vars held.vname held;
       mk (Comp ([ mk_stmt (Assign (held, x)) loc ], held)) t loc)
  | Some (GAlias t) -> error loc "%s is a type alias: it can only be used in annotations (call %s itself)" n (ty_name t)
  | None -> cycle_not_ready loc n; error loc "%s is not callable" n
  | _ -> error loc "%s is not callable" n

(* A call of base.attr: a module's function, an Enum's static method, str.format(), a
   method. *)
and call_attribute fs loc (f : A.expr) (base : A.expr) attr (args : A.expr list) (kws : A.keyword list) =
  (* of a generic class without its type arguments (`Box.of(1)`): from the call's arguments *)
  let generic = match base.desc with
    | A.Name (n, _) -> (match global_of fs n with
        | Some (GClass c) when c.tparams <> [] -> (match find_method c attr with Some m when is_class_level m && not (implicit_meth m) -> Some (c, m) | _ -> None)
        | _ -> None)
    | _ -> None in
  match generic with
  | Some (c, m) when List.for_all (fun (t : A.type_param) -> List.exists (fun (p : param) -> mentions_var t.tname p.pty) m.msig.params) c.tparams
                     && m.mast.type_params = [] && m.mcls == c ->
    let tys, xs, order, ret = infer_generic fs ~home:c.cmod ~method_:true loc attr c.tparams m.msig.params m.msig.ret args kws in
    let i = instantiate c tys in
    mk (Call (Method m, class_object base.loc i :: xs, 0 :: List.map (fun i -> i + 1) order)) ret loc
  | _ ->
  match class_level_receiver fs base attr with
  | Some { ty = TClass c; e = Call (Builtin { bk = ClassObject _; _ }, _, _); _ } when dynamic_now () && attr_over_method c attr <> None && class_attr_owner fs c attr <> None ->
    call_of_any fs loc (to_any f.loc (check_expr fs (A.mk (A.Name (Option.get (class_attr_owner fs c attr), A.Made)) f.loc))) args kws
  | Some ({ ty = TClass c; _ } as recv) when find_method c attr <> None ->
    (match recv.e with Call (Builtin { bk = ClassObject _; _ }, _, _) -> () | _ -> no_attr_below loc c attr);
    if not (is_class_level (Option.get (find_method c attr))) then
      error loc "%s.%s is a method of an object: calling it on the class is not supported (call it on an object)" c.cname attr;
    (* C.m() of a class method that always calls cls(...), of arguments C's __init__ never takes *)
    (match recv.e with
     | Call (Builtin { bk = ClassObject _; _ }, _, _) ->
       let m = Option.get (find_method c attr) in
       if is_class_method m then
         List.iter (fun (npos, kws) ->
             Option.iter (fun k ->
                 Option.iter (fun msg -> error loc "%s.%s() always raises TypeError: %s" c.cname attr msg) (Hashtbl.find_opt Decl.misfits (meth_key k)))
               (find_method c (Decl.maker_name m.mcls npos kws))) (Decl.sure_cls_calls m.mast)
     | _ -> ());
    method_call fs loc f recv attr args kws
  | Some { ty = TClass c; _ } when const_owner c attr <> None -> constant_call fs loc (check_attribute fs f.loc base attr) c attr args kws
  | _ ->
  match base.desc with
  | A.Name (m, _) when lookup_local fs m = None
               && (match global_of fs m with Some (GClass c) -> find_method c attr = None && const_owner c attr <> None | _ -> false) ->
    let c = match global_of fs m with Some (GClass c) -> c | _ -> assert false in
    constant_call fs loc (check_attribute fs f.loc base attr) c attr args kws
  | d when List.mem attr [ "drop_first"; "to_end" ] && (match d with A.Name (n, _) -> not (Names.is_hidden n) | _ -> true)
           && (match (check_expr fs base).ty with TDict _ -> true | _ -> false) ->
    error loc "dict has no method %s" attr
  | A.Attribute ({ desc = A.Name (n, _); _ } as o, name) when List.mem attr [ "cache_info"; "cache_clear" ] && cached_method fs n o name <> None ->
    (* C.m.cache_info(), or self.m.cache_info() *)
    let m = Option.get (cached_method fs n o name) in
    if args <> [] || kws <> [] then error loc "%s() takes no arguments" attr;
    let g = Option.get (memo_method fs m (if attr = "cache_info" then Syntax.Memo.info else Syntax.Memo.clear)) in
    mk (Call (Func g, [], [])) g.fsig.ret loc
  | A.Name (n, _) when (match global_of fs n with Some (GFunc fn) -> memo_part fs fn Syntax.Memo.cached <> None | _ -> false) ->
    let fn = match global_of fs n with Some (GFunc fn) -> fn | _ -> assert false in
    let part = match attr with
      | "cache_info" -> Syntax.Memo.info | "cache_clear" -> Syntax.Memo.clear
      | _ -> error loc "%s.%s of a cached function is not supported (cache_info() and cache_clear() are)" n attr in
    if args <> [] || kws <> [] then error loc "%s() takes no arguments" attr;
    let g = Option.get (memo_part fs fn part) in
    mk (Call (Func g, [], [])) g.fsig.ret loc
  | A.Name (m, _) when (match global_of fs m with Some (GModule _) -> true | _ -> false) -> call_module_fn fs loc m attr args kws
  | A.Call ({ desc = A.Name ("super", _); _ }, [], []) when attr <> "__init__" && builtin_name fs "super" -> super_call fs loc attr args kws
  | A.Call ({ desc = A.Name ("super", _); _ }, [], []) ->
    error loc "super().%s() is supported only as a statement super().__init__() in __init__" attr
  | A.Name (m, _) when (match global_of fs m with Some (GEnum en) -> List.mem attr en.estatics | _ -> false) ->
    (* an Enum's static or class method: a function of its own *)
    let en = match Hashtbl.find fs.menv.globals m with GEnum en -> en | _ -> assert false in
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  (* Base.m(self, ...) in a method of dynamic code: Base's own m, as super().m(...) calls it *)
  | A.Name (m, _) when dynamic_now () && lookup_local fs m = None
                  && (match (global_of fs m, args, fs.self_cls) with
                      | Some (GClass c), { desc = A.Name ("self", _); _ } :: _, Some k -> subclass k c && find_method c attr <> None
                      | _ -> false) ->
    let c = match global_of fs m with Some (GClass c) -> c | _ -> assert false in
    base_method_call fs loc c (Option.get (find_method c attr)) attr (List.tl args) kws
  | A.Constant (A.Str tmpl) when attr = "format" -> str_format fs loc tmpl args kws
  | A.Constant (A.Str tmpl) when attr = "format_map" -> str_format_map fs loc tmpl args kws
  | A.Name ("str", _) when attr = "maketrans" && builtin_name fs "str" && not (dynamic_now ()) -> str_maketrans fs loc args kws
  | A.Name ((("bytes" | "bytearray") as n), _) when attr = "fromhex" && builtin_name fs n ->
    Bytes_check.fromhex (fun ?expected a -> check_expr fs ?expected a) loc (if n = "bytes" then TBytes else TByteArray) args kws
  | A.Name ((("bytes" | "bytearray") as n), _) when attr = "maketrans" && builtin_name fs n && not (dynamic_now ()) ->
    Bytes_check.maketrans (fun ?expected a -> check_expr fs ?expected a) loc (if n = "bytes" then TBytes else TByteArray) args kws
  | A.Name ("int", _) when attr = "from_bytes" && builtin_name fs "int" && not (dynamic_now ()) ->
    Bytes_check.int_from_bytes (fun ?expected a -> check_expr fs ?expected a) ~own:(own_local fs)
      (fun what x -> let v, s = hold_hidden fs loc ("bytes_" ^ what) loc x in (mk (Local v) v.vty loc, s)) loc
      (List.mapi (fun i a -> if i = 0 then ints_source fs a else a) args)
      (List.map (fun (k : A.keyword) -> if k.arg = Some "bytes" then { k with value = ints_source fs k.value } else k) kws)
  | A.Name (m, _) when is_reflect_module fs.menv m && lookup_local fs m = None -> reflect_fn fs loc attr args kws
  | _ -> method_call fs loc f (check_expr fs base) attr args kws

(* A call of method [attr] of [b] (checked; [f] is the call's function, b.attr). *)
and method_call fs loc (f : A.expr) (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  let shown = Option.value (Const_params.written attr) ~default:attr in
  let none = may_be_none b in
  let b = none_attr b shown in
  (* (None has no such method, which is found before the arguments are evaluated) *)
  if none && not (may_be_none b) && not (List.for_all (is_quiet fs) args && List.for_all (fun (k : A.keyword) -> is_quiet fs k.value) kws) then
    bind_first ~always:true fs "called_on" loc b (fun b -> method_call_of fs loc f b shown attr args kws)
  else method_call_of fs loc f b shown attr args kws

and method_call_of fs (loc : A.loc) (f : A.expr) (b : expr) shown attr (args : A.expr list) (kws : A.keyword list) =
  let given = b in
  let b = attribute_read (as_bound (param_any b)) shown in
  (* (a copy of a method for a constant the call passes, Const_params: only its own class has it) *)
  let attr = match Const_params.written attr with
    | None -> attr
    | Some n -> (
      match b.ty with
      (* (an index's method has no name to be called by as it is written, and the solver's sets are of the program with the two apart) *)
      | t when Apart.is_copy attr && (match t with TClass c | TOptional (TClass c) -> find_method c attr = None | _ -> true) -> Apart.fails !Syntax.Diag.file loc
      | TAny -> Const_params.keep_general n; raise Class_consts.Load_again
      | TClass c | TOptional (TClass c) | TType (TClass c) when find_method c attr <> None -> attr
      | _ -> n) in
  match b.ty with
  | TClass ({ cmod; cname = "Struct"; _ } as c) when types_looked_for () && List.mem attr [ "unpack"; "unpack_from"; "iter_unpack" ] && struct_module cmod
                                                    && !cur_mod <> cmod && struct_format b = None
                                                    && (match b.e with Field (_, _, f) -> Hashtbl.mem Const_params.struct_fields f.fname | _ -> false) ->
    (* a field that one statement of the program stores: its object is read, then its format is known *)
    let format = match b.e with Field (_, _, f) -> Hashtbl.find Const_params.struct_fields f.fname | _ -> assert false in
    bind_first ~always:true fs "layout" loc b (fun b ->
        struct_unpack fs loc cmod attr ~texts:(Some [ (format, true) ]) args kws (fun () -> own_method_call fs loc f b c (find_method c attr) attr args kws))
  | TClass ({ cmod; cname = "Struct"; _ } as c) when types_looked_for () && List.mem attr [ "unpack"; "unpack_from"; "iter_unpack" ] && struct_module cmod
                                                    && !cur_mod <> cmod ->
    struct_unpack fs loc cmod attr ~texts:(Option.map (fun f -> [ (f, true) ]) (struct_format b)) args kws (fun () -> own_method_call fs loc f b c (find_method c attr) attr args kws)
  | TClass { cmod; cname = "Struct"; _ } when List.mem attr Struct_expand.functions && struct_typed cmod ->
    struct_call fs loc cmod attr (struct_layout b.loc (struct_format b)) args kws
  | TClass _ when Cdata_check.is_cdata b.ty -> cdata_call fs loc (Cdata_check.attribute loc b attr) args kws
  | _ ->
  let attr, args = Option.value (match_group b attr args kws) ~default:(attr, args) in
  (* (append and pop as they are mostly written, of a class below list) *)
  let b = match b.ty, attr, args with
    | TClass _, "append", [ { desc = A.Starred _; _ } ] -> b
    | TClass _, "append", [ _ ] | TClass _, "pop", [] when kws = [] -> Option.value (held_list fs loc b attr) ~default:b
    | TClass _, "pop", [ i ] when kws = [] && (match i.desc with A.Starred _ -> false | _ -> true) && (check_expr fs i).ty = TInt ->
      Option.value (held_list fs loc b attr) ~default:b
    | _ -> b in
  match ordered_pop b attr args kws with
  | Some k ->
    let zero = A.mk (A.Constant (A.Int "0")) loc in
    method_call fs loc f (method_call fs loc f b "_taken" [ k ] []) "get" [ zero ] []
  | None ->
  let kws = match b.ty with TList _ when attr = "sort" -> no_none_key kws | _ -> kws in
  (* an IntEnum or StrEnum member has its value's methods too *)
  let b = match b.ty with
    | TEnum en when not (List.mem_assoc attr en.emethods) -> enum_as_value b
    (* dynamic code's tables of str.translate are dicts of Anys *)
    | TStr when dynamic_now () && (attr = "translate" || attr = "maketrans") -> to_any loc b
    (* a number's methods beside those typed code has *)
    | (TInt | TFloat | TBool) when dynamic_now () && attr <> "bit_length" && attr <> "bit_count" -> to_any loc b
    (* and it compares and sorts the Anys of a list *)
    | TList TAny when dynamic_now () && List.mem attr [ "index"; "count"; "remove"; "sort" ] -> to_any loc b
    | TList _ when dynamic_now () && List.mem attr [ "index"; "count"; "remove" ] && dyn_boxable [ b ]
                   && List.exists (fun a -> (check_expr fs a).ty = TAny) args -> to_any loc b
    | _ -> b in
  match b.ty with
  | TEnum en when List.mem attr en.estatics ->
    (* a static method through a member: the member is not passed *)
    (match b.e with
     | Local _ | EnumMember _ -> ()
     | _ -> error loc "call %s.%s() on the Enum itself here" en.ename attr);
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  | TEnum en when List.mem attr en.eprops -> error loc "%s is a property: read it without calling it" attr
  | TEnum en when List.mem_assoc attr en.emethods ->
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc (List.tl fn.fsig.params) args kws in
    mk (Call (Func fn, b :: xs, 0 :: List.map (fun i -> i + 1) order)) fn.fsig.ret loc
  | TClass c when (attr = "split" || attr = "subgroup") && not (dynamic_now ()) && List.exists is_base_group (c :: strict_ancestors c) ->
    method_call_of fs loc f b shown ("_snk_typed_" ^ attr) args kws
  | TClass c when subclass c Exceptions.base_exc && List.mem attr [ "add_note"; "with_traceback" ] && find_method c attr = None
                  && not (dynamic_now () && own_value_over c attr && unboxable b.ty = None) ->
    exception_method fs loc b c attr args kws
  | TClass c when stored_over fs b c attr -> stored_call fs loc b attr args kws
  | TClass c when not (dynamic_now ()) && find_method c attr <> None && own_value_over c attr -> typed_stored_call fs loc f b c attr args kws
  | TClass c -> object_method_call fs loc f b c attr args kws
  | TList t when attr = "append" -> (
    match simple_args fs loc attr [] kws 0, args with
    | _, [ a ] ->
      let x = into_elements b (fun () -> expect_ty a.loc ~target:t (check_expr fs ~expected:t a)) in
      call_builtin Append TNone loc [ b; x ]
    | _ -> error loc "append() takes one argument")
  | TList t when attr = "sort" && List.exists (fun (k : A.keyword) -> k.arg = Some "key") (own_sort_key loc t kws) ->
    if args <> [] then error loc "sort() takes no positional arguments";
    let key, reverse, order = sort_kws fs loc t (own_sort_key loc t kws) in
    call_rt_ (method_fact ~allocates:(Some "sorts a list by a key, which allocates the keys") ~writes:true ~fails:true "sort_by") TNone loc
      [ b; Option.get key; reverse ] (0 :: order)
  | TList t when attr = "sort" ->
    if args <> [] then error loc "sort() takes no positional arguments";
    if sorted_by_method t then
      let less = order_fn fs loc t A.Lt in
      call_rt (method_fact ~allocates:(Some "calls the __lt__ of its elements") ~writes:true ~fails:true "sort_less") TNone loc
        [ b; less; sort_reverse fs loc kws ]
    else begin
    if not (sortable t) then error loc "sorting a list[%s] is not supported" (ty_name t);
    let reverse = sort_reverse fs loc kws in
    call_rt (method_fact ~allocates:(Some "sorts a list, which can allocate (the merge area)") ~writes:true ~fails:false "sort") TNone loc
      [ b; reverse ]
    end
  | TStr when (attr = "startswith" || attr = "endswith") && kws = []
              && (match args with [ { desc = A.Tuple _; _ } ] -> true | _ -> false) ->
    (* s.startswith((a, b)): any of them *)
    let tup = check_expr fs (List.hd args) in
    (match tup.ty with
     | TTuple ts when List.for_all (fun t -> t = TStr) ts -> ()
     | t -> error tup.loc "%s() of a %s is not supported (a tuple of strs is)" attr (ty_name t));
    call_rt (method_fact ~allocates:nothing ~writes:false ~fails:false (attr ^ "_any")) TBool loc [ b; tup ]
  | TStr when (attr = "split" || attr = "rsplit")
              && (match str_kw_args loc attr args kws with
                  | { A.desc = A.Constant A.None_; _ } :: _ | [] -> kws <> [] || args <> []
                  | _ -> false) -> (
    (* split(None, n), split(maxsplit=n): on whitespace, at most n times *)
    let args = str_kw_args loc attr args kws in
    let maxsplit = match args with
      | [ _; n ] -> expect_ty n.loc ~target:TInt (check_expr fs n)
      | [ _ ] | [] -> mk (Int (-1L)) TInt loc
      | _ -> error loc "%s() takes at most two arguments" attr in
    call_rt (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "split_whitespace") (TList TStr) loc
      [ b; maxsplit; mk (Bool (attr = "rsplit")) TBool loc ])
  | TStr when attr = "translate" -> (
    if kws <> [] then error loc "str.translate() takes no keyword arguments";
    match args with
    | [ a ] ->
      (* ({ord("a"): None}: nothing but characters to leave out) *)
      let expected = match a.desc with
        | A.Dict (_, (_ :: _ as vs)) when List.for_all (fun (v : A.expr) -> v.desc = A.Constant A.None_) vs -> Some (TDict (TInt, TUnion [ TInt; TNone ]))
        | _ -> None in
      let t = check_expr fs ?expected a in
      (match t.ty with
       | TDict (TInt, v) when translate_value v -> ()
       | ty -> error a.loc "str.translate() takes a dict[int, ...] of int, str or None values here, not a %s" (ty_name ty));
      call_rt (runtime ~fails:true ~allocates:(Some "allocates a str") ~escape:ArgsPrinted (CFunc "snakehead::str_translate")) TStr loc [ b; t ]
    | _ -> error loc "str.translate() takes exactly one argument")
  | (TInt | TBool) when attr = "bit_length" || attr = "bit_count" ->
    if args <> [] || kws <> [] then error loc "int.%s() takes no arguments" attr;
    call_rt (runtime ~allocates:nothing ~fails:false (CFunc ("snakehead::int_" ^ attr))) TInt loc [ (if b.ty = TBool then bool_int b else b) ]
  | (TInt | TBool) when attr = "to_bytes" ->
    let kw n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
    List.iter (fun (k : A.keyword) ->
        if not (List.mem k.arg [ Some "length"; Some "byteorder"; Some "signed" ]) then error k.kloc "int.to_bytes() takes length, byteorder and signed") kws;
    if List.length args > 2 then error loc "int.to_bytes() takes at most 2 positional arguments (length, byteorder)";
    let given i n = match List.nth_opt args i, kw n with
      | Some _, Some k -> error k.kloc "int.to_bytes() got %s twice" n
      | Some a, None -> Some a
      | None, k -> Option.map (fun (k : A.keyword) -> k.value) k in
    let slots = [ (1, given 0 "length", TInt, mk (Int 1L) TInt loc); (2, given 1 "byteorder", TStr, mk (Str "big") TStr loc);
                  (3, Option.map (fun (k : A.keyword) -> k.value) (kw "signed"), TBool, mk (Bool false) TBool loc) ] in
    (* evaluated as written *)
    let written = List.filter_map (fun (i, a, _, _) -> Option.map (fun (a : A.expr) -> ((a.loc.line, a.loc.col), i)) a) slots in
    let order = 0 :: List.map snd (List.sort compare written) in
    let xs = List.map (fun (_, a, ty, default) -> match a with
        | None -> default
        | Some (a : A.expr) -> expect_ty a.loc ~target:ty (check_expr fs ~expected:ty a)) slots in
    call_rt_ (runtime ~fails:true ~allocates:(Some "allocates a bytes") (CFunc "snakehead::int_to_bytes")) TBytes loc
      ((if b.ty = TBool then bool_int b else b) :: xs) (order @ List.filter (fun i -> not (List.mem i order)) [ 1; 2; 3 ])
  | TStr when attr = "encode" -> Bytes_check.str_encode (fun ?expected a -> check_expr fs ?expected a) loc b args kws
  | (TBytes | TByteArray) as t ->
    let args = if attr = "join" then List.map (as_list_arg fs) args else args in
    let typed () = Bytes_check.method_call (fun ?expected a -> check_expr fs ?expected a) loc b t attr args kws in
    let plain = List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ | A.Comp (`Gen, _, _) | A.Lambda _ -> false | _ -> true) args
                && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
    if not (dynamic_now () && plain) then typed ()
    else
      (* of dynamic code: a method typed code has not, or not with these arguments, is found when it runs *)
      (try typed () with Syntax.Diag.Error _ as typed_error when settled_types () ->
         let xs = List.map (fun a -> as_bound (check_expr fs a)) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in
         if not (dyn_boxable xs) then raise typed_error;
         let names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
         dyn ("callmethod:" ^ attr ^ (if names = [] then "" else "/" ^ String.concat "," names)) TAny loc (having_method loc b attr args kws :: xs))
  | TArray t -> Array_check.method_call (fun ?expected a -> check_expr fs ?expected a) loc b t attr (List.map (array_source fs) args) kws
  | (TDict _ | TSet _ | TStr | TList _) as t -> container_method_call fs loc b t attr args kws
  | TFrozenSet t -> frozenset_method fs loc b t attr args kws
  | TTupleOf t when attr = "index" || attr = "count" -> container_method_call fs loc (as_seq b) (TList t) attr args kws
  | TTupleOf _ -> error loc "a tuple has no method %s (it cannot be changed)" attr
  | (TIter y | TGen (y, _, _)) as t -> generator_method_call fs loc b y t attr args kws
  | TJob t -> (
    match (attr, args, kws) with
    | "result", [], [] -> call_builtin (JobOp "result") t loc [ b ]
    | "done", [], [] -> call_builtin (JobOp "done") TBool loc [ b ]
    | "result", _, _ -> error loc "Future.result() takes no arguments (a timeout is not supported yet)"
    | "done", _, _ -> error loc "Future.done() takes no arguments"
    | ("cancel" | "cancelled" | "running" | "exception" | "add_done_callback"), _, _ ->
      error loc "Future.%s() is not supported by Snakehead yet (a Future has result() and done())" attr
    | _ -> error loc "\"Future[%s]\" has no attribute \"%s\"" (ty_name t) attr)
  | TExecutor -> executor_method fs loc b attr args kws
  | TDictView ((VKeys | VItems), _, _) when attr = "isdisjoint" ->
    error loc "%s.isdisjoint() is not supported by Snakehead yet (write not (view & other))" (ty_name b.ty)
  | TDictView (w, _, _) when attr = "mapping" -> error loc "%s.mapping is not supported by Snakehead yet" (dview_name w)
  | TDictView _ ->   (* mypy's error (CPython: AttributeError) *)
    error loc "\"%s\" has no attribute \"%s\"" (ty_name b.ty) attr
  | TOptional (TClass _) when dynamic_now () && unboxable b.ty = None -> dyn_method_call fs loc (to_any loc b) attr args kws
  | TOptional _ -> error loc "this value may be None: test `is not None` first"
  | TAny | TType _ when dynamic_now () ->
    if b.ty = TAny && (Dynamic.is_stored attr || Hashtbl.mem Dynamic.getters attr) then stored_call fs loc b attr args kws
    else (match if b.ty = TAny then method_of_name fs loc f b attr args kws else None with
        | Some x -> x
        | None -> method_by_name fs loc b attr args kws)
  | TAny -> any_use loc ("calling its method " ^ attr)
  | TUnion ts when not (List.mem TNone (union_left given ts)) -> union_method fs loc f given b ts attr args kws
  | t -> error loc "%s has no method %s" (ty_name t) attr

(* Typed code's call of a method of a class of dynamic code, whose name that code stores: checked as the method's own call,
   looked up as it runs, and the result taken for the method's type (or CPython would go on with a value of another) *)
and typed_stored_call fs loc (f : A.expr) (b : expr) (c : cls) attr (args : A.expr list) (kws : A.keyword list) =
  let own = object_method_call fs loc f b c attr args kws in
  match own.e with
  | _ when is_class_object fs b || for_dynamic (fun () -> unboxable b.ty <> None) -> own
  | Call (Method _, o :: _, _)
    when List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
         && (own.ty = TNone || own.ty = TAny || for_dynamic (fun () -> unboxable own.ty = None))
         && (let given = List.map (check_expr fs) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in for_dynamic (fun () -> dyn_boxable given)) ->
    (* (the arguments as the call writes them: the value found has parameters and defaults of its own) *)
    let given = List.map (check_expr fs) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in
    let names = if kws = [] then "" else "/" ^ String.concat "," (List.map (fun (k : A.keyword) -> Option.get k.arg) kws) in
    for_dynamic (fun () ->
        let x = dyn ("callmethod:" ^ attr ^ names) TAny loc (to_any loc o :: List.map (fun (x : expr) -> to_any x.loc x) given) in
        if own.ty = TNone || own.ty = TAny then x else dyn_to loc ~target:own.ty x)
  | Call (Method _, _, _) when own_value_over ~known:true c attr && not !Dynamic.late_names ->
    error loc "%s.%s, which dynamic code of the program gives objects another value of, cannot be called with such arguments, or for such a result, from typed code yet" c.cname attr
  | _ -> own

(* b.attr(...) of an Any where one method of the program, with those that override it, has the name: its parameters take what
   the call gives, and the call gives what it returns. None where the call goes by what is found as it runs alone *)
and method_of_name fs loc (f : A.expr) (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  let rec top (c : cls) = match c.base with Some b when find_method b attr <> None -> top b | _ -> c in
  let plain = List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
  if not (mixed_now () && plain) || Dynamic.is_stored attr then None
  else match whose b attr with
    | [] -> None
    | c :: rest ->
      let c = top c in
      (match find_method c attr with
       | Some m when List.for_all (fun d -> top d == c) rest && not (is_property m) && not (is_class_level m) && m.mast.type_params = [] && not (method_overloads c m <> None) -> (
           let known = { b with ty = TClass c } in
           let call () = object_method_call fs loc f known c attr args kws in
           let ps = m.msig.params in
           let given (p : param) i = i < List.length args || List.exists (fun (k : A.keyword) -> k.arg = Some p.pname) kws in
           let fits = List.length args + List.length kws <= List.length ps && List.for_all Fun.id (List.mapi (fun i p -> given p i || p.pdefault <> None) ps)
                      && List.for_all (fun (k : A.keyword) -> List.exists (fun p -> Some p.pname = k.arg) ps) kws in
           match if not fits then None
             (* (an error in the body is the body's own, which says what names to add) *)
             else if !Implicit.active && implicit_meth m then
               (match Anys.unreached call with x -> Some x | exception Implicit.Unfilled _ when not (Implicit.may_wait ()) -> None)
             else (try Some (Anys.tried (fun () -> Anys.unreached call)) with Syntax.Diag.Error _ -> None) with
           | Some r when (r.ty = TNone || kept_in_any r.ty)
                      && (!Implicit.active || List.for_all (fun (p : param) -> p.pty = TAny || kept_in_any p.pty) m.msig.params) ->
             let x = method_by_name ~noted:false fs loc b attr args kws in
             if r.ty = TNone || r.ty = TAny then Some x else if !Implicit.active then Some { x with ty = r.ty } else Some (checked_by_name loc ~target:r.ty x)
           | _ -> None)
       | _ -> None)

(* A call of a method of an object of class [c] (or of a field holding a function) *)
and object_method_call fs loc (f : A.expr) (b : expr) (c : cls) attr (args : A.expr list) (kws : A.keyword list) =
  (* an overloaded method of a class of stdlib/ (pathlib's Path.open): the module's overloaded
     function _snk_method_NAME, whose first parameter is the object *)
  let attr = if unnamed_file b && find_method c (then_close attr) <> None then then_close attr else attr in
  let rec overloaded (k : cls) =
    match Hashtbl.find_opt pctx.module_globals k.cmod with
    | Some g when Stdmods.is_std_module k.cmod && (match Hashtbl.find_opt g ("_snk_method_" ^ attr) with Some (GFunc _) -> true | _ -> false) ->
      (match Hashtbl.find_opt g ("_snk_method_" ^ attr) with Some (GFunc fn) -> Some fn | _ -> None)
    | _ -> Option.bind k.base overloaded in
  match find_method c attr with
  | Some m when Dynamic.chooses m.mcls.cmod attr && range_parts fs args <> None ->
    object_method_call fs loc f b c ("_" ^ attr ^ "_of_range") (Option.get (range_parts fs args)) kws
  | Some m when attr = "open" && overloaded c <> None && Stdmods.is_std_module m.mcls.cmod -> overload_call ~self:b ~name:attr fs loc (Option.get (overloaded c)) args kws
  | Some _ when attr = "add_done_callback" && is_pool_future c && !cur_mod <> c.cmod && not (Stdmods.in_std_module ()) ->
    (* (_done1: a callback may return anything, which is dropped) *)
    let home = Hashtbl.fold (fun m py found -> if py = pool_module then m else found) mod_pynames "" in
    if List.length args <> 1 || kws <> [] then error loc "add_done_callback() takes the function to call";
    pool_function_call fs loc home "_done" b args kws
  | None when (attr = "submit" || attr = "map") && thread_pool c <> None -> pool_call fs loc (Option.get (thread_pool c)) b attr args kws
  | None when overloaded c <> None -> overload_call ~self:b ~name:attr fs loc (Option.get (overloaded c)) args kws
  | None when is_namedtuple c && attr = "_replace" && dynamic_now () && (match b.e with Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> false | _ -> true) ->
    (* (of a value that is no name: held as an Any, whose method the runtimes have) *)
    method_by_name fs loc (to_any loc b) attr args kws
  | None when is_namedtuple c && List.mem attr [ "_asdict"; "count"; "index" ] && dynamic_now () -> method_by_name fs loc (to_any loc b) attr args kws
  (* self.B(...) of a class defined inside the class (a class attribute of dynamic code) *)
  | None when dynamic_now () && inner_attr fs c attr -> method_by_name fs loc (to_any loc b) attr args kws
  | None when dynamic_now () && find_field c attr = None && class_attr_owner fs c attr <> None -> stored_call fs loc (to_any loc b) attr args kws
  | None when is_namedtuple c && attr = "_replace" -> nt_replace fs loc b c args kws
  | None when is_typeddict c && attr = "get" -> td_get fs loc b c args kws
  | None when is_typeddict c -> error loc "a TypedDict's %s() is not supported yet (d[k], d.get(k), `k in d`, len(d) and del d[k] are)" attr
  | None when is_namedtuple c && List.mem attr [ "_asdict"; "_make"; "_fields"; "count"; "index" ] ->
    error loc "a NamedTuple's %s is not supported yet" attr
  | Some m when is_property m && dynamic_now () -> method_by_name fs loc (to_any loc b) attr args kws   (* (what the getter gives, called) *)
  | Some m when is_property m -> error loc "%s is a property: read it without calling it" attr
  | Some m when Log_calls.is_method m -> log_call fs loc f attr (Some (b, c)) args kws
  | Some m when meth_variants c m <> [] && Hashtbl.mem Syntax.Read_params.of_def (m.mcls.cmod, m.mloc) ->
    let defs = m :: meth_variants c m in
    read_call fs loc attr (List.map (fun (o : meth) -> (o.mcls.cmod, o.mloc)) defs) defs
      ~names:(List.map (fun p -> p.pname) m.msig.params) args kws (fun (o : meth) args kws ->
          if o == m then own_method_call fs loc f b c (Some m) attr args kws else object_method_call fs loc f b c o.mname args kws)
  | Some m when meth_variants c m <> [] ->
    variant_call loc attr (m :: meth_variants c m) (fun (o : meth) ->
        if o == m then own_method_call fs loc f b c (Some m) attr args kws else object_method_call fs loc f b c o.mname args kws)
  | found -> own_method_call fs loc f b c found attr args kws

(* The call of the method itself, [found] by the name [attr], where no overload of it is a def of its own *)
and own_method_call fs loc (f : A.expr) (b : expr) (c : cls) (found : meth option) attr (args : A.expr list) (kws : A.keyword list) =
  match found with
  (* c.__exit__(None, None, None) *)
  | Some m when dynamic_now () && unboxable b.ty = None && String.length attr > 4 && String.sub attr 0 2 = "__" && String.ends_with ~suffix:"__" attr
                && not (List.mem attr [ "__init__"; "__next__"; "__fspath__"; "__call__"; "__new__" ]) && not (is_class_level m)
                && not (match fctx.meth with Some t -> trampoline_of_name t.mname || Total_ordering.makes t | None -> false) ->
    method_by_name fs loc (to_any loc b) attr args kws
  | Some m when implicit_meth m ->
    if String.length attr > 4 && String.sub attr 0 2 = "__" && not (List.mem attr [ "__next__"; "__fspath__"; "__call__" ])
       && not (match fctx.meth with Some t -> Total_ordering.makes t | None -> false) then
      error loc "calling %s directly is not supported" attr;
    implicit_method_call fs loc b m args kws
  | Some m when method_overloads c m <> None && not (String.starts_with ~prefix:"__" attr) ->
    let pos, named = overload_args fs args kws in
    method_overload_call fs loc c m (Option.get (method_overloads c m)) pos named (fun xs order ->
        mk (Call (Method m, b :: xs, 0 :: List.map (fun i -> i + 1) order)))
  | Some m when dynamic_now () && (Decl.by_name m || List.memq m !Decl.valued) -> method_by_name fs loc (to_any loc b) attr args kws
  (* (Check_expr.typed_first: it is that call, not the method's own with the type its hint says) *)
  | Some m when !typed_only && (Decl.by_name m || List.memq m !Decl.valued) -> error loc "which %s an object has is known only when it runs" attr
  (* typed code's call of one: so too, and the result is what the method's says *)
  | Some m when not (dynamic_now ()) && Decl.by_name m ->
    if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** arguments in a call of an Any's method are not supported yet";
    let names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    let given = List.map (given_to_dynamic fs) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in
    for_dynamic (fun () ->
        let x = dyn ("callmethod:" ^ attr ^ (if kws = [] then "" else "/" ^ String.concat "," names)) TAny loc (to_any loc b :: given) in
        match member_ty c m.msig.ret with TAny | TNone -> x | t -> dyn_to loc ~target:t x)
  | Some m ->
    if String.length attr > 4 && String.sub attr 0 2 = "__" && not (List.mem attr [ "__next__"; "__fspath__"; "__call__" ])
       && not (match fctx.meth with Some t -> trampoline_of_name t.mname || Total_ordering.makes t | None -> false) then   (* (the compiler's own call) *)
      error loc "calling %s directly is not supported" attr;
    (* a generic class's method on an instance: in its type arguments *)
    let params = List.map (fun p -> { p with pty = member_ty c p.pty }) m.msig.params in
    List.iter (fun p -> no_inner_self loc c m.mcls p.pty) m.msig.params;
    let mret = member_ty c m.msig.ret in
    (* (in dynamic code, an Any given to a generic method: its instance for Anys, Decl.dynamic_instances) *)
    let for_anys =
      if m.mast.type_params = [] || not (dynamic_now ()) then None
      else
        match List.find_opt (fun (o : meth) -> o != m && shown_own o.mname = m.mname) m.mcls.methods with
        | Some o when List.exists (fun (a : A.expr) -> match a.desc with
            | A.Starred _ | A.Comp (`Gen, _, _) | A.Lambda _ -> false
            | _ -> (try (check_expr_ fs a).ty = TAny with Syntax.Diag.Error _ -> false)) (args @ List.map (fun (k : A.keyword) -> k.value) kws) -> Some o
        | _ -> None in
    if for_anys <> None then object_method_call fs loc f b c (Option.get for_anys).mname args kws
    else
    if m.mast.type_params <> [] then begin
      if mentions_self m.msig.ret then no_inner_self loc c m.mcls (TList m.msig.ret);
      (* a generic method: its type arguments inferred as a generic function's *)
      let tys, xs, order, ret = infer_generic fs ~home:m.mcls.cmod ~method_:true loc attr m.mast.type_params params mret args kws in
      mk (Call (GenericMethod (m, tys), b :: xs, 0 :: List.map (fun i -> i + 1) order)) ret loc
    end else
    if kws = [] && List.mem attr [ "readinto"; "readinto1" ] && Stdmods.is_std_module m.mcls.cmod
       && (match args with [ { desc = A.Starred _; _ } ] -> false | [ a ] -> Bytes_check.is_view (check_expr fs a).ty | _ -> false) then
      (* f.readinto(v) of a memoryview: into a bytearray of its length, then through the view *)
      let v = check_expr fs (List.hd args) in
      dunder fs loc v (match v.ty with TClass c -> c | _ -> assert false) "_filled_by" [ f ] ~order:[ 1; 0 ]
    else
    let iters = if Dunders.trusted m.mcls then `Iter else `No in
    let args, kws = if iters = `Iter then mapping_args fs loc params args kws else (args, kws) in
    let xs, order = bind_args ~floats:(Stdmods.is_std_module m.mcls.cmod) ~held:(held_by b m) ~iters ~recv:b fs loc params args kws in
    (match memo_method fs m Syntax.Memo.cached with
    | Some g ->
      (* a method under functools.cache: the lookup, told how the call gives self and the others *)
      let place (k : A.keyword) = 1 + Option.get (List.find_index (fun p -> Some p.pname = k.arg) params) in
      let how = Syntax.Memo.how_given ~n:(1 + List.length xs) ~np:(1 + List.length (spread_literals args)) ~apart:false (List.map place kws) in
      if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) (spread_literals args) then
        error loc "* in a call of a cached method (%s) is not supported yet" attr;
      mk (Call (Func g, mk (Int how) TInt loc :: expect_ty b.loc ~target:(TClass m.mcls) b :: xs, 0 :: 1 :: List.map (fun i -> i + 2) order)) mret loc
    | None ->
    (* an argument left out whose default an override below gives otherwise: the receiver's
       class's default, through the trampoline (Decl.default_trampolines) *)
    let left_out = List.mapi (fun i (p : param) -> match p.pdefault with Some d -> List.nth xs i == d | None -> false) params in
    if is_protocol m.mcls || (kws <> [] && not (is_class_level m)) then begin   (* (what stands for another method's default: default_trampolines) *)
      let places f = List.filter_map Fun.id (List.mapi (fun i (p : param) -> if f i p then Some i else None) params) in
      let left = if is_protocol m.mcls then places (fun i _ -> List.nth left_out i) else [] and named = places (fun _ p -> List.exists (fun (k : A.keyword) -> k.arg = Some p.pname) kws) in
      if left <> [] || named <> [] then protocol_calls := (m, left, named, loc, !Syntax.Diag.file) :: !protocol_calls
    end;
    let varying = varying_defaults m in
    (match trampoline_of m with
    | Some t when List.exists2 (fun l v -> l && v) left_out varying ->
      let mask = List.fold_left (fun acc (i, l) -> if l then acc lor (1 lsl i) else acc) 0 (List.mapi (fun i l -> (i, l)) left_out) in
      self_result fs loc c m.mcls m.msig.ret (fun mret ->
          mk (Call (Method t, b :: mk (Int (Int64.of_int mask)) TInt loc :: xs, 0 :: 1 :: List.map (fun i -> i + 2) order)) mret loc)
    | _ -> self_result fs loc c m.mcls m.msig.ret (fun mret -> mk (Call (Method m, b :: xs, 0 :: List.map (fun i -> i + 1) order)) mret loc)))
  | None -> (
    match find_field c attr with
    | Some { fty = TFunc _; _ } -> call_value fs loc (field_access fs f.loc b attr) args kws   (* a field holding a function *)
    (* (one whose types are inferred, in a dynamic module) *)
    | Some { fty; _ } when !Implicit.active && (match but_none fty with Some t -> function_placeholder t | None -> function_placeholder fty) ->
      let v = field_access fs f.loc b attr in
      if not (runs_on ()) && but_none v.ty <> None then error loc "this value may be None: test `is not None` first";
      placeholder_call fs loc { v with ty = Option.value (but_none v.ty) ~default:v.ty } args kws
    | Some { fty; _ } when types_looked_for () && (match but_none fty with Some (TFunc _) -> true | _ -> false)
                           && not (spreads_args args kws) ->
      none_call fs loc (field_access fs f.loc b attr) args kws
    (* (a function or None, tested) *)
    | Some { fty; _ } when not (types_looked_for ()) && (match but_none fty with Some (TFunc _) -> true | _ -> false) ->
      let v = field_access fs f.loc b attr in
      (match v.ty with TFunc _ -> call_value fs loc v args kws | _ -> error loc "this value may be None: test `is not None` first")
    | Some { fty = TClass k; _ } when find_method k "__call__" <> None -> object_method_call fs loc f (field_access fs f.loc b attr) k "__call__" args kws
    | Some { fty = TType (TClass k); _ } -> type_call fs loc (field_access fs f.loc b attr) k args kws   (* a field holding a class *)
    | Some { fty = TAny; _ } when dynamic_now () -> call_of_any fs loc (to_any f.loc (field_access fs f.loc b attr)) args kws   (* (narrowed by a test: not the field's own path) *)
    | None when const_owner c attr <> None -> constant_call fs loc (field_access fs f.loc b attr) c attr args kws
    | None when Dunders.as_dict b.ty <> None && String.length attr > 0 && attr.[0] <> '_' ->
      (* a method of dict's that the class leaves to the dict it holds (get, keys, items...) *)
      method_call fs loc f (dunder_of fs loc b c "_dict" [] ~order:[ 0 ]) attr args kws
    (* (an attribute that a class of another module is given, above c: a decorated method's) *)
    | None when dynamic_now () && Dynamic.is_class_stored attr && unboxable b.ty = None -> stored_call fs loc b attr args kws
    (* a method the class lacks: a class below it may have it, or it is CPython's AttributeError *)
    | _ when mixed_now () && unboxable b.ty = None ->
      if Dynamic.is_stored attr then stored_call fs loc b attr args kws
      else (match method_of_name fs loc f b attr args kws with Some x -> x | None -> dyn_method_call fs loc b attr args kws)
    | _ -> of_inner_class loc c attr; error loc "%s has no method %s" c.cname attr)

(* A call of a method of a list, dict, set or str (container_method) *)
and container_method_call fs loc (b : expr) (t : ty) attr (args : A.expr list) (kws : A.keyword list) =
  (* (a generator expression, or one that needs its expected type, is none: checked below) *)
  let is_any (a : A.expr) = (match a.desc with
      | A.Starred _ | A.Comp (`Gen, _, _) | A.Lambda _ -> false
      | _ -> (try (check_expr_ fs a).ty = TAny with Syntax.Diag.Error _ -> false)) in
  if t = TStr && dynamic_now () && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
     && List.exists is_any (args @ List.map (fun (k : A.keyword) -> k.value) kws) then
    (* a str's method with an Any argument: which it is (find(x, None), join(a tuple)) is known when
       it runs *)
    let names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    let spec = "callmethod:" ^ attr ^ (if names = [] then "" else "/" ^ String.concat "," names) in
    let xs = List.map (fun a -> as_bound (check_any fs a)) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in
    dyn spec (if attr = "join" then TStr else TAny) loc ((if attr = "join" then b else having_method loc b attr args kws) :: xs)
  else
  let args = if t = TStr && kws <> [] then str_kw_args loc attr args kws else args in
  let kws = if t = TStr then [] else kws in
  (* d.get(k) of a dict whose values may be None: d.get(k, None). And d.get(k, None), d.pop(k, None)
     of one whose values may not: the value or None, as d.get(k) *)
  let attr, args = match t, attr, args with
    | TDict (_, v), "get", [ k; { desc = A.Constant A.None_; _ } ] when kws = [] && not (takes_none v) -> ("get", [ k ])
    (* d.get(k) of values that may be None themselves: d.get(k, None) *)
    | TDict (_, v), "pop", [ k; { desc = A.Constant A.None_; _ } ] when kws = [] && not (takes_none v) -> ("pop_or_none", [ k ])
    | TDict (_, v), "get", [ k ] when kws = [] && takes_none v && v <> TAny && not (Builtins.pointer_reference v) -> (attr, [ k; A.mk (A.Constant A.None_) loc ])
    | _ -> (attr, args) in
  (* (a tuple written out, ",".join((a, b)): the strs in order, as a list's) *)
  let joined (a : A.expr) = match a.desc with A.Tuple xs -> { a with desc = A.List xs } | _ -> as_list_arg fs a in
  let xs = if t = TStr && attr = "join" then List.map joined args else args in
  if kws <> [] then error loc "%s.%s() takes no keyword arguments here" (ty_name t) attr;
  match container_method ~loc t attr (List.length xs) with
  | None when (match t with TList (TClass c) -> is_frame_summary c | _ -> false) && List.mem attr [ "format"; "format_frame_summary" ] ->
    traceback_not_yet ~hint:"extract_tb gives a list[FrameSummary]; format_tb formats it" loc (Printf.sprintf "StackSummary.%s" attr)
  | None -> error loc "%s.%s() with %d argument(s) is not supported yet" (ty_name t) attr (List.length xs)
  | Some _ when t = TList TAny && List.mem attr [ "remove"; "index"; "count" ] ->
    error loc "%s.%s() is not supported: it compares the elements, and Any values must be narrowed before they are compared" (ty_name t) attr
  | Some (ptys, ret, writes, fails) when (match t with TList e -> compared_by_eq e | _ -> false) && List.mem attr [ "remove"; "index"; "count" ] ->
    (* elements compared by __eq__, as CPython does *)
    let e = match t with TList e -> e | _ -> assert false in
    comparing e (fun () -> error loc "%s.%s() is not supported yet: an element's field cannot be compared as CPython does" (ty_name t) attr);
    let xs' = into_elements b (fun () -> List.map2 (fun (a : A.expr) pt -> let x = check_expr fs ~expected:pt a in expect_ty a.loc ~target:pt x) xs ptys) in
    (* remove() writes the list: Heap, so that the evaluation order keeps reads of it around it *)
    (* a class's own __eq__ may have effects and error: ordered as a call *)
    let own = own_eq e in
    call_rt (runtime ~allocates:nothing ~fails:(fails || own) ~writes ~level:(if writes || own then Heap else Pure) (CFunc ("snakehead::py_" ^ attr))) ret loc (b :: xs')
  | Some (ptys, ret, writes, fails) ->
    (match t with
     | TList e when List.mem attr [ "remove"; "index"; "count" ] ->
       compared_by_identity e (fun () ->
           error loc "%s.%s() is not supported yet: a class below the elements' defines __eq__, which would compare them" (ty_name t) attr)
     | _ -> ());
    let xs' = into_elements b @@ fun () -> List.mapi (fun i ((a : A.expr), pt) ->
        let x = check_expr fs ~expected:pt a in
        let x = if t = TStr && attr = "join" then settle (Raises "can only join an iterable") x else x in
        (* str.join takes any iterable of str: a str, its characters (" ".join("abc")) *)
        let x = if t = TStr && attr = "join" then (match x.ty with
            | TDictView _ -> view_list x
            | TTupleOf TStr -> as_seq x
            | TStr -> call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ]
            | _ -> x) else x in
        if container_arg_read t attr (List.length xs) i then expect_read a.loc ~target:pt x else expect_ty a.loc ~target:pt x)
        (List.combine xs ptys) in
    let compared = match (t, attr) with
      | TList _, ("remove" | "index" | "count") | TDict _, ("get" | "pop") | TSet _, ("remove" | "discard") -> true
      | _ -> false in
    (match xs' with
     | x :: rest when compared && u64_as_int x && not (attr = "get" && rest = []) ->
       (* xs.count(m), d.get(m, v)...: a u64 compared by its value, as `in` does *)
       call_rt (runtime ~allocates:nothing ~fails ~writes ~level:(if writes then Heap else Pure) (CFunc ("snakehead::" ^ attr ^ "_u64"))) ret loc
         (b :: unwiden x :: rest)
     | _ -> call_rt (container_method_info t attr ~nargs:(List.length xs) ~ret ~writes ~fails) ret loc (b :: xs'))

(* A call of an overloaded function that takes an int or a float (math.floor), its argument an Any
   of dynamic code: which overload is known when it runs. f(x) if isinstance(x, int) else f(x as
   a float), x evaluated once; None where no argument is such an Any. *)
and overload_by_kind fs loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  let sigs = Hashtbl.find overloads (func_key fn) in
  let takes i t = List.exists (fun ((sg : signature), _) ->
      match List.nth_opt sg.params i with Some p -> equal_ty p.pty t | None -> false) sigs in
  (* (a generator expression, or one that needs its expected type, is none: checked below) *)
  let is_any (a : A.expr) = (match a.desc with
      | A.Starred _ | A.Comp (`Gen, _, _) | A.Lambda _ -> false
      | _ -> (try (check_expr_ fs a).ty = TAny with Syntax.Diag.Error _ -> false)) in
  let rec first i = function
    | [] -> None
    | a :: rest -> if takes i TInt && takes i TFloat && is_any a then Some (i, a) else first (i + 1) rest in
  match if dynamic_now () then first 0 args else None with
  | None -> None
  | Some (i, a) ->
    let x = new_var (Hidden.overload_arg a.loc i) TAny in
    Hashtbl.replace fs.vars x.vname x;
    let set = mk_stmt (Assign (x, check_expr fs a)) loc in
    let name = A.mk (A.Name (x.vname, A.Made)) a.loc in
    let test = A.mk (A.Call (a_name (own_builtin fs "isinstance") loc, [ name; A.mk (A.Name ("int", A.Made)) loc ], [])) loc in
    let call kind =
      let v = A.mk (A.Call (A.mk (A.Name (kind, A.Made)) a.loc, [ name ], [])) a.loc in
      let args = List.mapi (fun k b -> if k = i then v else b) args in
      match overload_by_kind fs loc fn args kws with Some r -> r | None -> overload_call fs loc fn args kws in
    let ints = call Dynamic.to_int_name in
    let floats = call (if Stdmods.is_std_module fn.fmod then Dynamic.to_real_name else Dynamic.to_float_name) in
    let e = mk (IfExp (check_expr fs test, ints, floats)) ints.ty loc in
    let r = new_var (Hidden.overload_result loc i) e.ty in
    Hashtbl.replace fs.vars r.vname r;
    Some (mk (Comp ([ set; mk_stmt (Assign (r, e)) loc ], r)) e.ty loc)

(* The name by which the program's code finds the member [attr] of [base]: a private one of a standard module's class that CPython's
   class has not is not there for it, and the name with the mark of the program's own (Syntax.Own_member) finds none. [made]: names
   that the compiler writes into the program's code itself *)
and seen_name fs (base : A.expr) attr =
  if not (may_be_ours attr) then attr
  else
    let c = match base.desc with
      | A.Name (n, _) when lookup_local fs n = None -> (match global_of fs n with Some (GClass c) -> Some c | _ -> None)
      | _ -> None in
    let above = match base.desc with A.Call ({ desc = A.Name ("super", _); _ }, _, _) -> builtin_name fs "super" | _ -> false in
    let c = match c with
      | Some _ -> c
      | None when above -> Option.bind fs.self_cls (fun c -> c.base)   (* (no value of its own) *)
      | None -> (match (check_expr_ fs base).ty with TClass c | TOptional (TClass c) -> ensure_fields fs.menv c ~reader:fs; Some c | _ -> None) in
    match c with
    | Some c -> seen_of c attr
    | _ -> attr

(* The standard module's function [f], named [n] here, as a value of dynamic code, where a call of the
   value could not convert what a call by name does (an iterable of any kind for an Iterable[T], the
   types of a generic or an overloaded one from the arguments): a function of this module, one for
   each [f], whose parameters are Anys and whose body is the call by name. None where a plain
   value does, or that call is refused. *)
and called_as_value fs loc n (f : func) =
  let params = f.fsig.params in
  let needed = f.fast.type_params <> [] || Hashtbl.mem overloads (func_key f) || List.exists (fun p -> Dunders.iterable_param p.pty <> None || List.mem p.pty [ TFloat; TInt; TTupleOf TFloat; TTupleOf TInt ]) params in
  let name = Names.value_of ~fmod:f.fmod f.name in
  match List.find_opt (fun (g : func) -> g.name = name) mctx.lifted with
  | Some g -> Some g
  | None when not needed || f.generator <> None || List.exists (fun p -> (p.pkind = VarArgs && p.pty <> TTupleOf TFloat && p.pty <> TTupleOf TInt) || p.pkind = KwArgs) params -> None
  | None ->
    let saved = (mctx.closures, pctx.instances, !Syntax.Diag.warnings) in
    let g = fs.menv.globals in
    let hidden = Hidden.part "value" loc in
    (try
       (* (an overload is chosen by the arguments given: a default is not one of them) *)
       let by_count = Hashtbl.mem overloads (func_key f) && not (opens_file f) in
       let default d = to_any loc (if by_count then mk (Str Hidden.not_given) TStr loc else d) in
       let params = List.map (fun p -> let ty = if p.pkind = VarArgs then TTupleOf TAny else TAny in { p with pty = ty; pvar = new_var p.pname ty; pdefault = Option.map default p.pdefault }) params in
       let inner = make_scope ~function_scope:true fs.menv ~self_cls:None ~ret:TAny ~in_init:false ~gen_elt:None params [] in
       Hashtbl.replace g hidden (Hashtbl.find g n);
       let read p = a_name p.pname loc in
       (* [given], the last first: by keyword from the first one a left out one is before *)
       let call given =
         let args, kws = List.partition (fun (p, named) -> p.pkind <> KwOnly && not named) (List.rev given) in
         call_global inner loc hidden (List.map (fun (p, _) -> if p.pkind = VarArgs then A.mk (A.Starred (read p)) loc else read p) args)
           (List.map (fun (p, _) -> { A.arg = Some p.pname; value = read p; kloc = loc }) kws) in
       (* a call for each set of the arguments given (f(a) if b was not given else f(a, b)): not for many *)
       if by_count && List.length (List.filter (fun p -> p.pdefault <> None) params) > 4 then
         error loc "%s has too many default values to be a value" n;
       let rec by_given ~left_out given = function
         | p :: rest when by_count && p.pdefault <> None ->
           let e desc = A.mk desc loc in
           let is_str = e (A.Call (e (A.Name ("isinstance", A.Made)), [ read p; e (A.Name ("str", A.Made)) ], [])) in
           let same = e (A.Compare (read p, [ A.Eq ], [ e (A.Constant (A.Str Hidden.not_given)) ])) in
           let absent = check_expr inner (e (A.BoolOp (A.And, [ is_str; same ]))) in
           (* (no call gives a positional-only one after one left out) *)
           let rec after = function q :: qs when q.pkind = PosOnly -> after qs | qs -> qs in
           let without = by_given ~left_out:true given (if p.pkind = PosOnly then after rest else rest) in
           let whole = by_given ~left_out ((p, left_out) :: given) rest in
           mk (IfExp (absent, to_any loc without, to_any loc whole)) TAny loc
         | p :: rest -> by_given ~left_out ((p, left_out) :: given) rest
         | [] -> call given in
       let body = with_body_context fs.menv [] (fun () ->
           let x = by_given ~left_out:false [] params in
           if x.ty = TNone then [ mk_stmt (ExprStmt x) loc; mk_stmt (Return (Some (to_any loc (mk None_ TNone loc)))) loc ]
           else [ mk_stmt (Return (Some (to_any loc x))) loc ]) in
       Hashtbl.remove g hidden;
       let w = make_func ~body ~fmod:!cur_mod ~name ~fsig:{ params; ret = TAny } ~floc:loc { f.fast with fname = name; type_params = []; body = [] } in
       mctx.lifted <- mctx.lifted @ [ w ];
       Some w
     with Syntax.Diag.Error _ ->
       Hashtbl.remove g hidden;
       let closures, instances, warnings = saved in
       mctx.closures <- closures; pctx.instances <- instances; Syntax.Diag.warnings := warnings;
       None)

(* Every value of a fixed-width type reads as an int or a float (it is one in CPython: i32
   derives from int); check_expr_ keeps it, for assignment targets. *)
let checked fs ?expected (e : A.expr) : expr =
  let outer = !Types.scope in
  Types.scope := Some fs;
  let x = widen (check_expr_ fs ?expected e) in
  let x = if (match expected with Some t -> takes_none t | None -> false) then as_none x else x in
  if outer <> None then Types.scope := outer;
  let x = callable_wanted fs ?expected x in
  if !typed_only && (mentions_any x.ty || of_dynamic_std x.ty) then error x.loc "a %s in an expression of known types" (ty_name x.ty);
  match !settles with
  | [] -> x
  | l ->
    match x.e, List.assq_opt e l with
    | Widen { ty = TMaybe t; _ }, Some (Raises text) -> settle (Raises (String.concat (type_word t) (split_on_type text))) x
    | _, Some (Raises text) when may_be_none x -> settle (Raises (String.concat (type_word (Option.get (but_none x.ty))) (split_on_type text))) x
    | _, Some use -> settle use x
    | _, None -> x

let any_expr fs expected (e : A.expr) : expr =
  Crossing.ask fs (Expr (e, expected)) Crossing.an_expr (fun () ->
      let x = checked fs ?expected e in
      (match x.e with Call (Func f, _, _) when gc_function "collect" f -> collected_count x.loc | _ -> ());
      none_of_call ?expected x)

(* an expression that is a statement: a call of it may return nothing *)
let check_statement fs ?expected (e : A.expr) : expr = Crossing.ask fs (Expr (e, expected)) Crossing.an_expr (fun () -> checked fs ?expected e)

(* Whether [b], an attribute's object in a target, is a union *)
let is_union_object fs (b : A.expr) =
  (match b.desc with
   | A.Name (n, _) -> (match lookup_local fs n with Some _ -> true | None -> (match global_of fs n with Some (GVar _) -> true | _ -> false))
   | A.Attribute _ | A.Subscript _ | A.Call ({ desc = A.Name _; _ }, _, _) -> true
   | _ -> false)
  && match (try (as_bound (check_expr_ fs b)).ty with Syntax.Diag.Error _ -> TNone) with TUnion _ -> true | _ -> false

(* Whether an assignment's target is an Any already *)
let takes_any fs (t : A.expr) = match t.desc with
  | A.Name (n, _) -> (match lookup_local fs n with Some v -> v.vty = TAny | None -> false)
  | A.Attribute (b, x) -> Anys.unreached (fun () ->
    try match (check_expr_ fs b).ty with
      (* (a field that this statement declares: nothing reads it yet) *)
      | TClass c when find_field c x = None && find_method c x = None -> false
      | TAny -> true
      | _ -> (check_expr_ fs t).ty = TAny
    with Syntax.Diag.Error _ | Implicit.Unfilled _ -> false)
  | A.Subscript (b, _) -> Anys.unreached (fun () ->
    try match (check_expr_ fs b).ty with TAny | TList TAny | TDict (_, TAny) -> true | _ -> false
    with Syntax.Diag.Error _ | Implicit.Unfilled _ -> false)
  | _ -> false

(* A statement whose whole value is a comprehension (x = [...], return [...]): the
   comprehension's loops first, then the statement with its result; None for another. *)
let comp_statement fs (st : A.stmt) =
  let comp_value ?(hinted = false) (v : A.expr) expected rebuild =
    match (if expected = None || expected = Some TAny then comp_form_stmt v else comp_form v) with
    | Some (kind, elts, gens) ->
      (* (of a dynamic module's inferred types: one for an Any is made as one, and one whose items have no
         one type too, not copied) *)
      let anys = kind = `List && mixed_now () in
      let made expected = into_ (if hinted then Hinted else !into_hinted) (fun () -> desugar_comp fs ~expected v.loc kind elts gens) in
      let pre, name =
        if anys && expected = Some TAny then made (Some (TList TAny))
        else if anys && expected = None then
          (try made None with Syntax.Diag.Error _ when settled_types () -> Anys.suspect := None; made (Some (TList TAny)))
        else made expected in
      Some (pre @ check_stmt fs { st with s = rebuild (A.mk (A.Name (name, A.Made)) v.loc) })
    | None -> None in
  match st.s with
  | A.Assign ([ _ ], ({ desc = A.Comp (`List, _, _); _ } as v)) when !Implicit.active && nones v -> None   (* (partial_value's) *)
  | A.Assign ([ ({ desc = A.Name (n, _); _ } as t) ], v) ->
    let known = lookup_local fs n and empties = !Implicit.empties in
    let made = comp_value v (Option.map (fun (x : var) -> x.vty) known) (fun v -> A.Assign ([ t ], v)) in
    if known = None && fs.comp_state = None && made <> None then
      Option.iter (fun (x : var) -> hint_empties empties st.sloc ~target:n x.vty) (lookup_local fs n);
    made
  | A.Assign ([ ({ desc = A.Attribute _; _ } as t) ], v) when comp_form v <> None && not (dynamic_now ()) ->
    (* a field declared already: its type is the comprehension's (self.rows = [[] for _ in range(n)]) *)
    let declared = match check_expr_ fs t with
      | { e = NotNone (x, _) | UnionGet (x, _) | NarrowedAs (x, _, None, _); _ } | x -> (match x.e with Field (_, c, f) -> Some (member_ty c f.fty) | _ -> None)
      (* (this statement may be the one that declares it) *)
      | exception (Syntax.Diag.Error _ | Implicit.Unfilled _) -> None in
    let empties = !Implicit.empties in
    let made = comp_value v declared (fun v -> A.Assign ([ t ], v)) in
    (match t.desc, fs.self_cls with
     | A.Attribute (b, f), Some c when made <> None && fs.in_init && is_self fs b ->
       Option.iter (fun (x : field) -> hint_empties empties st.sloc ~target:("self." ^ f) x.fty) (find_field c f)
     | _ -> ());
    made
  | A.Assign ([ t ], v) -> comp_value v (if mixed_now () && comp_form v <> None && takes_any fs t then Some TAny else None) (fun v -> A.Assign ([ t ], v))
  | A.AnnAssign (t, ann, Some v, simple) -> comp_value ~hinted:(written_ann ann) v (Some (ann_ty fs.menv ann)) (fun v -> A.AnnAssign (t, ann, Some v, simple))
  | A.Return (Some v) -> comp_value ~hinted:(hinted_ret fs) v (Some fs.ret) (fun v -> A.Return (Some v))
  | _ -> None
