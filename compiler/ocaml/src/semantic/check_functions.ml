(* SPDX-License-Identifier: MIT *)
(* Checking functions as values: lambdas, nested functions and their closures, generators and `yield`, and what is
   passed where a Callable is expected. *)

open Hir
open Context
open Types
open Narrow
open Decl
open Check_base
open Check_tools
open Check_bodies
open Check_comprehensions
open Check_inferred
open Check_dunders
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module Lower = H1.Lower

(* The scope of a closure's body, inside fs. *)
let closure_scope ?(gen_elt = None) fs ~ret params (body : A.stmt list) =
  { (make_scope ~function_scope:true fs.menv ~self_cls:fs.self_cls ~ret ~in_init:false ~gen_elt params body) with outer = Some fs }

(* A closure checked in [inner]: an outer local it reads that is not assigned again once it is made
   (H1.Walk.assigned_after) is captured by its value, as that is what CPython reads when it runs; any
   other through its cell. *)
let make_closure fs inner name loc params ret body =
  List.iter (fun (v : var) ->
      let rec owner s =
        if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false)
        || List.exists (function Some w -> w == v | None -> false) s.handler then Some s
        else match s.outer with Some o -> owner o | None -> None in
      match owner fs with
      | None ->
        (* not a local of an enclosing function: a comprehension's variable (each lambda of
           `[lambda: i for i in xs]` shares the one cell in CPython) *)
        error loc "%s is a comprehension's variable: a closure sharing it is not supported yet" v.vname
      | Some s ->
        let n = W.assignments s.body_ast v.vname + (if List.mem v.vname s.param_names then 1 else 0) in
        (* assigned again after the closure is made: it reads the variable's cell, as CPython
           reads the variable when it runs; nonlocal in the closure: the closure writes it *)
        if (n > 1 && W.assigned_after s.body_ast v.vname loc) || List.mem v.vname inner.nonlocals then box fs loc v)
    inner.captures;
  let fast = { A.fname = name; fargs = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = [];
                                          kwarg = None; defaults = [] };
                body = []; decorators = []; returns = None; type_params = fctx.type_params; is_async = false } in
  let fn = make_func ~body:(share_targets body) ~captures:inner.captures ?captures_self:(if inner.uses_self then inner.self_cls else None)
      ~fmod:!cur_mod ~name ~fsig:{ params; ret } ~floc:loc fast in
  (match fs.self_cls with
   | Some c ->
     (* in a combination of a constrained generic class's method (monomorphise_method), self is
        the instance (Box[int]): the closure belongs to the class the lowering writes *)
     let c = match c.origin with Some g -> g | None -> c in
     mctx.method_closures <- mctx.method_closures @ [ (fn, c) ]
   | None -> mctx.closures <- mctx.closures @ [ fn ]);
  fn

(* A lambda: a closure of the function type expected *)
let rec check_lambda fs ?expected (loc : A.loc) (args : A.arguments) (body : A.expr) =
  match expected with
  | Some (TOptional (TFunc _ as f)) -> check_lambda fs ~expected:f loc args body   (* a `Callable[...] | None` *)
  | Some (TFunc (pts, r) as ty) ->
    let a = args in
    if a.defaults <> [] && not (dynamic_now ()) then
      error loc "a lambda with default values where a %s is expected: mypy --strict rejects it too (Cannot infer type of lambda); write a def with the defaults (`def f(i: int = i) -> int: ...`) and pass its name" (ty_name ty);
    if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None then
      error loc "a lambda with only plain parameters is supported";
    if List.length a.args <> List.length pts then
      error loc "this lambda takes %d argument(s), where a %s is expected" (List.length a.args) (ty_name ty);
    (* dynamic code's `lambda x, y=1: ...`: the defaults of the last parameters, for a call that
       leaves them out (the image keeps a constant one) *)
    let nd = List.length a.defaults and np = List.length a.args in
    let default i = if i < np - nd then None else Some (to_any loc (as_bound (check_any fs (List.nth a.defaults (i - (np - nd)))))) in
    let params = List.mapi (fun i ((x : A.arg), t) -> { pname = x.name; pty = t; pdefault = default i; pvar = new_var x.name t; pkind = Positional })
        (List.combine a.args pts) in
    (* a generic call's type parameters not inferred yet (T'1); the enclosing generic
       function's own (T) are known *)
    let rec open_ = function TVar n -> String.contains n '\'' | t -> has_type_var t && List.exists open_ (match t with
        | TList t | TSet t | TOptional t | TMaybe t | TIter t -> [ t ] | TDict (a, b) -> [ a; b ]
        | TTuple ts | TUnion ts -> ts | TFunc (ps, r) -> r :: ps | _ -> []) in
    List.iter (fun t -> if open_ t then error loc "the parameter types of this lambda are not known yet: pass the arguments that fix them first") pts;
    (* the names its own `:=`s bind are its locals *)
    let own = W.walrus_in body <> [] in
    let inner = closure_scope fs ~ret:r params (if own then [ { A.s = A.Return (Some body); sloc = body.loc } ] else []) in
    let unit = !current_unit and before = !overtaken in
    if own then (current_unit := [ body ]; forget_met [ body ]; overtaken := W.overtaken [ body ] @ before);
    Fun.protect ~finally:(fun () -> current_unit := unit; overtaken := before) @@ fun () ->
    (* a result type a generic call has yet to infer: the body's type *)
    let x = if open_ r then (let x = check_expr inner body in if maybe_none x then unwiden x else x) else
        let x = check_expr inner ~expected:r body in
        if r = TNone && types_looked_for () then x else expect_ty body.loc ~target:r x in   (* (dynamic code's value that nobody wants: dropped_result) *)
    let r = if open_ r then x.ty else r in
    let b = if r = TNone then expr_stmt x body.loc else [ mk_stmt (Return (Some x)) body.loc ] in
    mk (Closure (make_closure fs inner "lambda" loc params r b)) (TFunc (pts, r)) loc
  (* ... with a default that is no constant (`lambda x, i=i: ...`), a value of its own for each lambda made: another
     lambda's parameter, called with it at once *)
  | _ when dynamic_now () && not (List.for_all (fun d -> Dynamic.constant_default (A.to_syntax d)) args.defaults) && args.posonlyargs = [] && args.kwonlyargs = [] ->
    let name n = a_name n loc and np = List.length args.args and nd = List.length args.defaults in
    let held i = Printf.sprintf "%s%d_%d_%d" lambda_default loc.line loc.col i in
    let of_ i = (List.nth args.args (np - nd + i)).A.name in
    let mine = List.filteri (fun i _ -> not (Dynamic.constant_default (A.to_syntax (List.nth args.defaults i)))) (List.init nd Fun.id) in
    let filled i = A.mk (A.IfExp (A.mk (A.Compare (name (of_ i), [ A.Is ], [ name Syntax.Local_classes.omitted ])) loc, name (held i), name (of_ i))) loc in
    let plain names = { args with args = List.map (fun n -> { A.name = n; annotation = None; aloc = loc }) names; defaults = []; vararg = None; kwarg = None } in
    (* (a function's place tells it from the others: the parameter's, and the one after it) *)
    let at = (List.nth args.args (np - nd + List.hd mine)).A.aloc in
    let defaults = List.mapi (fun i d -> if List.mem i mine then name Syntax.Local_classes.omitted else d) args.defaults in
    let filled = A.mk (A.Call (A.mk (A.Lambda (plain (List.map of_ mine), body)) { at with col = at.col + 1 }, List.map filled mine, [])) body.loc in
    let inner = A.mk (A.Lambda ({ args with defaults }, filled)) loc in
    check_expr fs (A.mk (A.Call (A.mk (A.Lambda (plain (List.map held mine), inner)) at, List.map (List.nth args.defaults) mine, [])) loc)
  (* a lambda of dynamic code: its parameters and result are Anys *)
  | _ when dynamic_now () ->
    check_lambda fs ~expected:(TFunc (List.map (fun _ -> TAny) args.args, TAny)) loc args body
  | _ when !Implicit.active ->
    let key = "lambda@" ^ place_key loc and home = !cur_mod in
    let names = List.map (fun (x : A.arg) -> x.name) args.args in
    let call loc' tys =
      closure_instance ~home loc' key tys names (fun _ ->
          match (check_lambda fs ~expected:(TFunc (tys, TVar "?lambda'")) loc args body).ty with
          | TFunc (_, r) -> r
          | _ -> TNone) in
    mk None_ (function_value key "lambda" call) loc
  | _ ->
    error loc "a lambda needs a known type: assign it to an annotated variable (f: Callable[[int], int] = lambda x: ...) or pass it as an argument"

(* `lambda a0, a1...: <call>`, the call given the parameters as its arguments *)
let host_lambda_ast loc n (call : A.expr list -> A.expr) =
  let names = List.init n (fun i -> Printf.sprintf "__snakehead_a%d" i) in
  A.mk (A.Lambda ({ A.posonlyargs = []; args = List.map (fun x -> { A.name = x; annotation = None; aloc = loc }) names;
                    vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] },
                  call (List.map (fun x -> A.mk (A.Name (x, A.Made)) loc) names))) loc

let as_callable fs (x : expr) (c : cls) pts r =
  let loc = x.loc in
  let m = Option.get (find_method c "__call__") in
  let own = List.map (fun p -> member_ty c p.pty) m.msig.params and ret = member_ty c m.msig.ret in
  (* (a type parameter that this argument is to give) *)
  let rec open_ = function
    | TVar n -> String.contains n '\''
    | t -> has_type_var t && List.exists open_ (match t with
        | TList t | TSet t | TOptional t | TMaybe t | TIter t -> [ t ]
        | TDict (a, b) -> [ a; b ]
        | TTuple ts | TUnion ts -> ts
        | TFunc (ps, r) -> r :: ps
        | _ -> []) in
  let same = List.length own = List.length pts && List.for_all2 (fun o t -> open_ t || equal_ty o t) own pts && (open_ r || equal_ty r ret) in
  let pts = if List.length own >= List.length pts then List.mapi (fun i t -> if open_ t then List.nth own i else t) pts else pts in
  let r = if open_ r then ret else r in
  if same && m.mast.type_params = [] && method_overloads c m = None && not (is_class_level m) && not (implicit_meth m)
     && List.for_all (fun p -> p.pkind = Positional && p.pdefault = None) m.msig.params then
    mk (BoundMethod (x, m)) (TFunc (own, ret)) loc
  else
    let recv = "__snakehead_self" in
    let outer = check_lambda fs ~expected:(TFunc ([ x.ty ], TFunc (pts, r))) loc
        { A.posonlyargs = []; args = [ { A.name = recv; annotation = None; aloc = loc } ]; vararg = None;
          kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }
        (* (the inner lambda one column on, as a host's method's: field_access) *)
        (host_lambda_ast { loc with col = loc.col + 1 } (List.length pts) (fun args -> A.mk (A.Call (A.mk (A.Name (recv, A.Made)) loc, args, [])) loc)) in
    mk (CallValue (outer, [ x ], [ 0 ])) (TFunc (pts, r)) loc

(* The function of these types that calls [x], read now *)
let passed_on fs (x : expr) pts ret =
  let loc = x.loc and held = passed_function in
  let outer = into true @@ fun () -> check_lambda fs ~expected:(TFunc ([ x.ty ], TFunc (pts, ret))) loc
      { A.posonlyargs = []; args = [ { A.name = held; annotation = None; aloc = loc } ]; vararg = None;
        kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }
      (host_lambda_ast { loc with col = loc.col + 1 } (List.length pts) (fun args -> A.mk (A.Call (A.mk (A.Name (held, A.Made)) loc, args, [])) loc)) in
  mk (CallValue (outer, [ x ], [ 0 ])) (TFunc (pts, ret)) loc

(* A function of dynamic code that returns something where a hint says `Callable[[T], None]` (`keys.for_each(table.remove)`): called for what
   it does. CPython gives the caller what it returns, which a hint that is right has nobody look at. *)
let dropped_result fs (x : expr) pts = passed_on fs x pts TNone

(* An object whose class has a __call__ where a Callable is expected (or a union of one and other types, none of
   them the object's): its bound __call__, or where that takes other parameters (more, with defaults) the lambda
   calling it. The object is read now. *)
let callable_wanted fs ?expected (x : expr) =
  match expected, x.ty with
  (* (one whose types are inferred: what it gives for the arguments it will be called with) *)
  | Some (TFunc (pts, _) | TOptional (TFunc (pts, _))), TVar n
    when function_placeholder x.ty && not (List.exists (fun t -> has_type_var t || Implicit.mentions_placeholder t) pts) -> (
    match Hashtbl.find_opt Implicit.placeholders n with
    | Some (Implicit.PFunc k) -> { x with ty = TFunc (pts, (Hashtbl.find Implicit.fvalues k).fv_call x.loc pts) }
    | _ -> x)
  | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), TClass c when not (dynamic_now ()) && find_method c "__call__" <> None -> as_callable fs x c pts r
  | Some (TUnion ts), TClass c when not (dynamic_now ()) && find_method c "__call__" <> None && not (List.exists (fun t -> assignable ~target:t x.ty) ts) -> (
    match List.find_opt (function TFunc _ -> true | _ -> false) ts with
    | Some (TFunc (pts, r)) -> as_callable fs x c pts r
    | _ -> x)
  | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), TFunc (own, r') when not (equal_ty x.ty (TFunc (pts, r))) && List.length own = List.length pts && wider_function x own r' pts r -> x
  | Some (TFunc (pts, TNone) | TOptional (TFunc (pts, TNone))), TFunc (own, r)
    when r <> TNone && types_looked_for () && List.length own = List.length pts && List.for_all2 equal_ty own pts && not (List.exists has_type_var pts && List.exists Implicit.is_placeholder pts) ->
    dropped_result fs x pts
  | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), TFunc (own, r') when not (equal_ty x.ty (TFunc (pts, r))) && narrower_function x own r' pts r ->
    passed_on fs x pts r
  | _ -> x

(* int(), str(), list()...: the value a built-in type called with nothing gives *)
let default_value loc n : A.expr_desc =
  match n with
  | "list" -> A.List [] | "dict" -> A.Dict ([], [])
  | "set" -> A.Call (a_name "set" loc, [], [])
  | "int" -> A.Constant (A.Int "0") | "float" -> A.Constant (A.Float (0.0, "0.0"))
  | "str" -> A.Constant (A.Str "") | _ -> A.Constant (A.Bool false)

(* a host function as a value: the lambda calling it, of its function type *)
let host_value_lambda fs loc pts r call =
  match (host_lambda_ast loc (List.length pts) call).desc with
  | A.Lambda (args, body) -> check_lambda fs ~expected:(TFunc (pts, r)) loc args body
  | _ -> assert false

(* A function as a value (a snakehead::fn, called with every parameter by position): only one
   whose parameters a Callable[[...], R] describes. *)
let plain_params ?(host = false) loc what (ps : param list) =
  (* dynamic code calls a function value by its parameters' names (the image keeps them); a host function's value is a lambda that
     gives it all of them by position, which one with others does not take: such a call, wrong itself, would be one of the value again *)
  if List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwOnly || p.pkind = KwArgs) ps && (host || not (dynamic_now ())) then
    error loc "%s has *args or keyword-only parameters: as a value it is not supported yet (call it, or wrap it in a lambda)" what

(* A method the runtime or a host has, as a value: a lambda calling it on the object, which is read
   now (the outer lambda's argument), as a host function's (check_name) *)
let method_lambda fs (loc : A.loc) (b : expr) attr pts r =
  let recv = "__snakehead_self" in
  let outer = check_lambda fs ~expected:(TFunc ([ b.ty ], TFunc (pts, r))) loc
      { A.posonlyargs = []; args = [ { A.name = recv; annotation = None; aloc = loc } ]; vararg = None;
        kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }
      (* (the inner lambda one column on: a closure is named by its place, and no
         lambda of the source starts inside the receiver's expression) *)
      (host_lambda_ast { loc with col = loc.col + 1 } (List.length pts) (fun args ->
           A.mk (A.Call (A.mk (A.Attribute (A.mk (A.Name (recv, A.Made)) loc, attr)) loc, args, [])) loc)) in
  mk (CallValue (outer, [ b ], [ 0 ])) (TFunc (pts, r)) loc

(* The parameters of a nested function with defaults, held by local [v] here or outside. *)
let rec local_func fs (v : var) =
  match List.assoc_opt v.vid fs.local_funcs with
  | Some ps -> Some ps
  | None -> ( match fs.outer with Some o -> local_func o v | None -> None)

(* The parameters of the function [n] names, where it may be passed through a lambda that
   fills in its defaults (with_defaults): a nested def with defaults, or a module function. *)
let with_defaults_params fs n =
  match lookup_local fs n with
  | Some v -> local_func fs v
  | None -> (
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GFunc f) when not (implicit_func f) && f.fast.type_params = [] && not (Hashtbl.mem overloads (func_key f))
                          && f.generator = None && f.extern = None -> Some f.fsig.params
    | _ -> None)

(* -- closures --------------------------------------------------------------------- *)

(* Whether the function [n] names has more parameters than [pts], the others with default
   values: it is a value of a Callable of [pts] through a lambda (check_expr). *)
let with_defaults fs n (pts : ty list) =
  match with_defaults_params fs n with
  | Some ps ->
    List.length ps > List.length pts
    && List.for_all (fun p -> p.pkind = Positional) ps
    && List.for_all (fun p -> p.pdefault <> None) (List.filteri (fun i _ -> i >= List.length pts) ps)
  | None -> false

(* A nested generator whose yields can be inferred: one of plain parameters that is sent nothing and returns no value
   ([nested_generator] has the rest of what it cannot be) *)
let plain_generator (f : A.funcdef) =
  let a = f.fargs in
  let rec other (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> false
    | A.Return (Some { desc = A.Constant A.None_; _ }) -> false
    | A.Return (Some _) | A.Assign (_, { desc = A.Yield _ | A.YieldFrom _; _ }) | A.AnnAssign (_, _, Some { desc = A.Yield _ | A.YieldFrom _; _ }, _) -> true
    | _ -> List.exists (List.exists other) (W.blocks s) in
  a.posonlyargs = [] && a.vararg = None && a.kwonlyargs = [] && a.kwarg = None && a.defaults = []
  && fctx.type_params = [] && W.nonlocal_names f.body = [] && not (List.exists other f.body)

(* A generator (or async function) nested in a function: a module generator taking what it
   captures as its first parameters (named after the function it is in and itself), and a
   closure of the nested function's name that makes it. What it captures is read when it is
   made, as a closure reads it: a variable assigned again, or nonlocal in it, is not
   supported. *)
let rec nested_generator ?yields fs (loc : A.loc) (f : A.funcdef) =
  let mentions_self = lazy (
    let used = Hashtbl.create 16 in
    W.names_in_stmt used { A.s = A.FunctionDef f; sloc = loc };
    Hashtbl.mem used "self" && not (List.exists (fun (x : A.arg) -> x.name = "self") f.fargs.args)) in
  if fs.self_cls <> None && Lazy.force mentions_self then begin
    (* in a method: the object through a local, captured as any other *)
    let held = "_gen_self" in
    let f' = match (Syntax.Mangle.stmt (fun n -> if n = "self" then held else n) { S.s = S.FunctionDef (Lower.back_def f); sloc = loc }).s with
      | S.FunctionDef f' -> Lower.of_def f' | _ -> assert false in
    let set = if lookup_local fs held <> None then []
      else check_stmt fs { A.s = A.Assign ([ A.mk (A.Name (held, A.Made)) loc ], A.mk (A.Name ("self", A.Made)) loc); sloc = loc } in
    set @ nested_generator ?yields fs loc f'
  end else
  let a = f.fargs in
  if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None || a.defaults <> [] then
    error loc "a nested generator with only plain parameters (no defaults, /, *, *args, **kwargs) is supported yet";
  if fctx.type_params <> [] then error loc "a generator or async function nested in a generic function is not supported yet";
  if W.nonlocal_names f.body <> [] then error loc "nonlocal in a nested generator is not supported yet";
  let params = List.map (fun (x : A.arg) ->
      let t = match x.annotation with Some t -> ann_ty fs.menv t | None -> error x.aloc "parameter %s needs a type annotation" x.name in
      { pname = x.name; pty = t; pdefault = None; pvar = (let v = new_var x.name t in note_param v x; v); pkind = Positional }) a.args in
  note_ret f;
  let ret = match (f.returns, yields) with
    | Some r, _ -> if type_is_of fs.menv r <> None then TBool else ann_ty fs.menv r
    | None, Some y -> TIter y
    | None, None -> error loc "function %s needs a return annotation" f.fname in
  let fsig, generator = generator_of loc f { params; ret } in
  let var = declare_var fs loc f.fname (TFunc (List.map (fun p -> p.pty) params, fsig.ret)) in
  note_var var;   (* (a def, not a value of unknown making: Types.to_any) *)
  let inner = closure_scope ~gen_elt:generator fs ~ret:fsig.ret params f.body in
  let body = check_block inner f.body in
  if List.memq var inner.captures then error loc "a nested generator making itself is not supported yet";
  (* what it captures: read when it is made *)
  List.iter (fun (v : var) ->
      let rec owner s =
        if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false) then Some s
        else match s.outer with Some o -> owner o | None -> None in
      match owner fs with
      | None -> error loc "%s is a comprehension's variable: a nested generator sharing it is not supported yet" v.vname
      | Some s ->
        (* (less dynamic code's own declaration, which gives no value: Dynamic.local_declaration) *)
        let given = List.filter (fun (d : A.stmt) -> match d.s with
            | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, Some { desc = A.Name (u, _); _ }, _) -> not (n = v.vname && u = Dynamic.unbound_name) | _ -> true) s.body_ast in
        let n = W.assignments given v.vname + (if List.mem v.vname s.param_names then 1 else 0) in
        if n > 1 || v.boxed then
          error loc "%s is assigned again: a nested generator sharing it is not supported yet (copy it into a local first)" v.vname)
    inner.captures;
  if yields <> None then [] else
  let rec fresh_name k =
    let n = if k = 1 then f.fname ^ "_gen" else Printf.sprintf "%s_gen%d" f.fname k in
    if Hashtbl.mem fs.menv.globals n || List.exists (fun (g : func) -> g.name = n) mctx.lifted then fresh_name (k + 1) else n in
  let name = fresh_name 1 in
  Syntax.Ctxmgr.name_source name loc.line (Option.value (Syntax.Ctxmgr.source_name f.fname loc.line) ~default:f.fname);   (* (what CPython calls it) *)
  let cap_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v; pkind = Positional }) inner.captures in
  let lifted = make_func ~body:(share_targets body) ?generator ~fmod:!cur_mod ~name ~fsig:{ fsig with params = cap_params @ params } ~floc:loc
      { f with fname = name } in
  mctx.lifted <- mctx.lifted @ [ lifted ];
  (* the closure: it makes the generator *)
  let args = List.map (fun (v : var) -> mk (Local v) v.vty loc) inner.captures
             @ List.map (fun p -> mk (Local p.pvar) p.pty loc) params in
  let call = mk (Call (Func lifted, args, List.init (List.length args) Fun.id)) fsig.ret loc in
  let fn = make_closure fs inner f.fname loc params fsig.ret [ mk_stmt (Return (Some call)) loc ] in
  (* (given one value, as was seen above: the closure and the generator, whose parameters are the same variables, take it) *)
  List.iter (fun (v : var) -> v.boxed <- false) inner.captures;
  [ mk_stmt (Assign (var, mk (Closure fn) var.vty loc)) loc ]

(* A nested def: a closure, assigned to its name *)
let rec nested_def fs loc (f : A.funcdef) =
  let implicit = !Implicit.active && (f.returns = None || List.exists (fun (x : A.arg) -> x.annotation = None) (f.fargs.args @ f.fargs.kwonlyargs))
                 && not (String.contains f.fname '\'') && not f.is_async && (not (W.contains_yield f.body) || plain_generator f) in
  if implicit then begin
    (* a nested function whose types are inferred: each call checks it for its argument types,
       under a name of its own *)
    let key = "def@" ^ place_key loc and home = !cur_mod in
    let names = List.map (fun (x : A.arg) -> x.name) f.fargs.args in
    let count = ref 0 in
    let call _ tys =
      closure_instance ~home loc key tys names (fun i ->
          incr count;
          let is_gen = W.contains_yield f.body in
          let retv = if is_gen then Implicit.fresh_var "y" (Implicit.PYield i) else Implicit.fresh_var "r" (Implicit.PRet i) in
          let args = List.mapi (fun k (x : A.arg) ->
              match (x.annotation, List.nth_opt tys k) with
              | None, Some t ->
                let text = ty_name t in
                { x with annotation = Some (try Syntax.Ast_walk.relocate x.aloc (Syntax.Ast_walk.expr_of_text ~made:true text) with _ -> S.mk (S.Name text) loc) }
              | _ -> x) f.fargs.args in
          let f' = { f with fname = f.fname ^ "'" ^ string_of_int !count; fargs = { f.fargs with args };
                            returns = (match f.returns with Some r -> Some r | None -> Some (S.mk (S.Name (match retv with TVar n -> n | _ -> "?")) loc)) } in
          (* (of a generator the body alone is checked, for what it yields: the def with its hints is made when they are known) *)
          (* (the types are written as hints are, whose Callable and Generator the module may not import) *)
          let g = fs.menv.globals in
          let lent = List.filter (fun n -> not (Hashtbl.mem g n)) [ "Callable"; "Iterator"; "Generator" ] in
          List.iter (fun n -> Hashtbl.replace g n (GTyping n)) lent;
          Fun.protect ~finally:(fun () -> List.iter (Hashtbl.remove g) lent) (fun () ->
              ignore (if is_gen then nested_generator ~yields:retv fs loc { f' with returns = f.returns } else nested_def fs loc f'));
          match f.returns with
          | Some r -> ann_ty fs.menv r
          | None when is_gen -> (match i.yields with
              | Some y -> TIter y
              | None -> error loc "cannot infer what %s yields: add a hint, e.g. `-> Iterator[int]`" f.fname)
          | None -> (match i.binding with Some t -> t | None -> TNone)) in
    ignore (declare_var fs loc f.fname (function_value key f.fname call));
    []
  end else
  let one s = [ mk_stmt s loc ] in
  let defaults_first = ref [] in
  if f.decorators <> [] then error loc "decorators on a nested function are not supported";
  if f.is_async || W.contains_yield f.body then nested_generator fs loc f else
  let a = f.fargs in
  (match a.kwarg with
   | Some _ when dynamic_now () -> ()
   | Some k -> error k.aloc "**%s is not supported: name the keyword parameters (after * they can only be passed by keyword)" k.name
   | None -> ());
  let ann (x : A.arg) = match x.annotation with Some t -> ann_ty fs.menv t | None -> error x.aloc "parameter %s needs a type annotation" x.name in
  (* a default: a constant, the same value at every call (CPython evaluates it once); another
     value is computed when the def runs, as CPython does: into a hidden local, read by each
     call that leaves it out *)
  let default (x : A.arg) t (d : A.expr) =
    let rec constant (e : A.expr) = match e.desc with
      | A.Constant _ -> true
      | A.UnaryOp (A.USub, x) -> constant x
      | A.Name (n, _) when n = Syntax.Local_classes.omitted -> true   (* (Dynamic.defaults) *)
      | A.Name (n, _) -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GConst _) -> true | _ -> false)
      | A.Attribute ({ desc = A.Name (n, _); _ }, _) -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GEnum _) -> true | _ -> false)
      | _ -> false in
    let dx = into ?hint:(with_type t (Option.bind x.annotation (Wider_hints.of_hint !cur_mod))) (match x.annotation with Some a -> written_ann a | None -> false) (fun () -> expect_ty d.loc ~target:t (check_expr fs ~expected:t d)) in
    if constant d then dx
    else begin
      let rec pick k =
        let n = f.fname ^ "_" ^ x.name ^ "_default" ^ (if k = 0 then "" else string_of_int k) in
        if Hashtbl.mem fs.local_names n || lookup_local fs n <> None then pick (k + 1) else n in
      let hv = new_var (pick 0) t in
      Hashtbl.replace fs.vars hv.vname hv;
      Hashtbl.replace default_locals hv.vid ();
      defaults_first := mk_stmt (Assign (hv, dx)) d.loc :: !defaults_first;
      mk (Local hv) t d.loc
    end in
  let hinted_param (x : A.arg) t = let v = new_var x.name t in note_param v x; v in
  note_ret f;
  let make (x : A.arg) t kind d = { pname = x.name; pty = t; pdefault = Option.map (default x t) d; pvar = hinted_param x t; pkind = kind } in
  let positional = List.map (fun x -> (x, PosOnly)) a.posonlyargs @ List.map (fun x -> (x, Positional)) a.args in
  let nargs = List.length positional and ndefaults = List.length a.defaults in
  let params = List.mapi (fun i ((x : A.arg), kind) ->
      make x (ann x) kind (if i < nargs - ndefaults then None else Some (List.nth a.defaults (i - (nargs - ndefaults))))) positional
    @ List.map (fun (x : A.arg) -> make x (TTupleOf (ann x)) VarArgs None) (Option.to_list a.vararg)
    @ List.map2 (fun (x : A.arg) d -> make x (ann x) KwOnly d) a.kwonlyargs a.kw_defaults
    @ List.map (fun (x : A.arg) -> make x (TDict (TStr, ann x)) KwArgs None) (Option.to_list a.kwarg) in
  let ret = match f.returns with Some r -> if type_is_of fs.menv r <> None then TBool else ann_ty fs.menv r | None -> error loc "function %s needs a return annotation" f.fname in
  (* declared before its body: it may call itself (through its cell, set after it is made) *)
  let var = declare_var fs loc f.fname (TFunc (List.map (fun p -> p.pty) params, ret)) in
  note_var var;   (* (a def, not a value of unknown making: Types.to_any) *)
  let inner = closure_scope fs ~ret params f.body in
  let nonlocals = W.nonlocal_names f.body in
  List.iter (fun n ->
      if List.mem n inner.param_names then error loc "%s is a parameter and nonlocal" n;
      Hashtbl.remove inner.local_names n;
      (match lookup_local fs n with
       | Some { vforward = Some _; _ } ->
         error loc "nonlocal %s: a closure reads %s before the enclosing function assigns it (CPython allows this), and writing it from a closure too is not supported (assign %s before the closures are made)" n n n
       | _ -> ());
      if lookup_local fs n = None then
        error loc "nonlocal %s: no variable %s assigned before this function in an enclosing function" n n) nonlocals;
  inner.nonlocals <- nonlocals;
  let body = check_block inner f.body in
  let fn = make_closure fs inner f.fname loc params ret body in
  if List.memq var fn.captures then box fs loc var;
  if !hinted_params params then Hashtbl.replace hinted_defs var.vid ();
  Hashtbl.replace def_params var.vid params;
  if List.exists (fun p -> p.pdefault <> None || p.pkind <> Positional) params then begin
    if W.binding_sites fs.body_ast f.fname > 1 then
      error loc "%s has default values, /, * or *args and is assigned more than once: not supported yet" f.fname;
    fs.local_funcs <- (var.vid, params) :: fs.local_funcs;
    if takes_anys params then Hashtbl.replace any_defs var.vid ()
  end;
  List.rev !defaults_first @ one (Assign (var, mk (Closure fn) var.vty loc))

(* `yield from g` of a value of dynamic code, any iterable: a generator of dynamic code runs inside this one, as a typed one
   does; another iterator through one that walks it, or does what PEP 380 writes out ([delegate], _dyn_builtins.delegate_).
   [target]: the name its result is for. The hidden name is one for all of the function's. *)
let delegate_any fs (loc : A.loc) (g : A.expr) (delegate : A.expr) target =
  let e d = A.mk d loc and st s = { A.s; sloc = loc } in
  let it = Hidden.h "from_it" in
  let given = e (A.Call (a_name Dynamic.iterator_name loc, [ g ], [])) in
  let set v = if lookup_local fs it <> None then a_assign it v loc else st (A.AnnAssign (a_name it loc, Dynamic.any_ann loc, Some v, true)) in
  let inner = e (A.YieldFrom (a_call Dynamic.as_generator_name [ a_name it loc ] loc)) in
  let first = check_stmt fs (set given) in
  let other = e (A.UnaryOp (A.Not, a_call Dynamic.delegates_name [ a_name it loc ] loc)) in
  first
  @ check_stmt fs (a_if other [ set (e (A.Call (delegate, [ a_name it loc ], []))) ] [] loc)
  @ check_stmt fs (match target with
      | Some (l, n, _) -> { A.s = A.Assign ([ A.mk (A.Name (n, A.Made)) l ], inner); sloc = loc }
      | None -> st (A.Expr inner))

(* A suspension: yield, yield from or await as a statement, or as the whole value of an
   assignment to a name ([target]: the name, with its annotation when it is declared here),
   which takes what the generator was sent, the return value of the generator delegated to,
   or the awaited result. *)
let check_suspend fs (loc : A.loc) (v : A.expr) (target : (A.loc * string * ty option) option) : stmt list =
  let one s = [ mk_stmt s loc ] in
  let coroutine = match fs.ret with TCoro _ -> true | _ -> false in
  let bind (got : ty) =
    match target with
    | None -> None
    | Some (tloc, n, ann) ->
      let want = match (ann, lookup_local fs n) with
        | Some t, _ -> t
        | None, Some x -> x.vty
        | None, None -> got in
      if not (equal_ty want got || (assignable ~target:want got && (match want with TUnion _ -> false | _ -> true))) then
        error tloc "this gives a %s, which %s cannot hold" (ty_name got) n;
      if want = TNone then error tloc "this gives None: assign it to nothing";
      Some (declare_var fs tloc n want)
  in
  match v.desc with
  | A.Yield y -> (
    if coroutine then error v.loc "yield in an async def (an async generator) is not supported";
    match fs.gen_elt with
    | None -> error v.loc "yield outside a generator"
    | Some t ->
      let x = match y with
        | None when t = TNone -> mk None_ TNone v.loc
        | None when t = TAny && dynamic_now () -> to_any v.loc (mk None_ TNone v.loc)
        | None when Implicit.is_placeholder t && runs_on () -> expect_ty v.loc ~target:t (mk None_ TNone v.loc)
        | None -> error v.loc "a bare yield in a generator of %s: yield a value" (ty_name t)
        | Some y -> (
          match into ?hint:(with_type t (Option.bind (ret_hint fs) Wider_hints.yielded)) (hinted_ret fs) (fun () -> expect_ty y.loc ~target:t (check_expr fs ~expected:t y)), t with
          | { ty = TNone; _ } as x, TOptional _ -> { x with ty = t }   (* the null object, not a generator of None's value *)
          | x, _ -> x) in
      (* the send type S, as mypy and ty type the yield: None for an
         Iterator[Y] or Iterable[Y], whose send() is not reachable; a resumption with None where
         S cannot hold it is a TypeError at run time (snakehead::take_sent, SPEC.md 7.4) *)
      let sent = match fs.ret with TGen (_, s, _) -> s | _ -> TNone in
      if target <> None && sent = TNone then
        error v.loc "this yield's value is None (the send type of %s, as mypy and ty type it), and a local that holds only None is not supported: annotate the generator Generator[Y, S, R] to be sent values, or yield as a statement"
          (match fs.ret with TGen _ -> "Generator[Y, None, R]" | _ -> "an Iterator[Y]");
      one (Yield (x, bind sent)))
  | A.YieldFrom g -> (
    if coroutine then error v.loc "yield from in an async def is not supported: await the coroutine";
    let g, delegate = match g.desc with
      | A.Call ({ desc = A.Name (n, _); _ }, [ g; d ], []) when n = Dynamic.from_name -> (g, Some d)
      | _ -> (g, None) in
    (* an object whose __iter__() gives an iterator of these values: that iterator, and no Any around each value *)
    let iterated = match fs.gen_elt with
      | Some t when dynamic_now () && target = None && (match fs.ret with TGen (_, s, _) -> s = TNone | _ -> true) -> (
        match check_expr fs g with
        | { ty = TClass c; _ } as b when Dunders.find b.ty "__iter__" <> None ->
          let it = dunder_iter fs g.loc b c in
          (match it.ty with TIter y | TGen (y, TNone, _) when equal_ty y t -> Some it | _ -> None)
        | _ -> None)
      | _ -> None in
    match fs.gen_elt with
    | None -> error v.loc "yield outside a generator"
    | Some TAny when dynamic_now () && (match fs.ret with TGen (_, TAny, _) -> true | _ -> false)
                     && delegate <> None
                     && (match (check_expr fs g).ty with TGen (TAny, TAny, _) -> false | _ -> true) ->
      delegate_any fs v.loc g (Option.get delegate) target
    (* (one whose result was inferred: an Any, for it to take what it is sent and hand on what its yields are thrown; Anys) *)
    | Some _ when dynamic_now () && delegate <> None && not (hinted_ret fs) && (check_expr fs g).ty = TAny ->
      error loc "the result of a generator that yields from an Any is not inferred: add a hint"
    | Some _ when target = None && iterated = None
                  && (match (check_expr fs g).ty with
                      | TIter _ | TGen _ -> false
                      (* (typed code's: what a loop goes through in order, where nothing is sent) *)
                      | TList _ | TTupleOf _ | TTuple _ | TStr | TBytes | TDict _ -> dynamic_now () || (match fs.ret with TGen (_, s, _) -> s = TNone | _ -> true)
                      | _ -> dynamic_now ()) ->
      (* any iterable of dynamic code: each value yielded in turn (nothing is sent or thrown into it) *)
      let x = A.mk (A.Name (Printf.sprintf "_dyn_from_%d_%d" v.loc.line v.loc.col, A.Made)) v.loc in
      check_stmt fs { A.s = A.For (x, g, [ { A.s = A.Expr (A.mk (A.Yield (Some x)) v.loc); sloc = v.loc } ], []); sloc = v.loc }
    | Some t ->
      let g' = match iterated with Some it -> it | None -> check_expr fs g in
      let y, r = match g'.ty with
        | TIter y -> (y, TNone)
        | TGen (y, _, r) -> (y, r)
        | ty -> error g.loc "yield from a %s is not supported (only from a generator)" (ty_name ty) in
      (* a generator of a subclass, or of a member (or some members) of this one's union: its
         values are converted as they are handed on (snakehead::as_element) *)
      let converts t y = match (t, y) with
        | TUnion ts, TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us
        | TUnion ts, _ -> List.exists (fun m -> assignable ~target:m y && (match m with TUnion _ -> false | _ -> true)) ts
        | (TClass _ | TOptional _), (TClass _ | TOptional _) -> assignable ~target:t y
        | _ -> false in
      if Implicit.is_placeholder t then ignore (expect_ty g.loc ~target:t (mk (Local (new_var Hidden.key y)) y g.loc))
      else if not (equal_ty y t || converts t y) then
        error g.loc "yield from a generator of %s in a generator of %s is not supported (its values are not %s)" (ty_name y) (ty_name t) (ty_name t);
      let of_type t = mk (Local (new_var Hidden.key t)) t g.loc in
      (match (fs.ret, g'.ty) with
       | TGen (_, s, _), TGen (_, s', _) when Implicit.is_placeholder s && s' <> TNone ->
         if not (Implicit.is_placeholder s') then ignore (expect_ty g.loc ~target:s (of_type s'))
       (* (what is sent to this one, whose type is being inferred, is the inner one's) *)
       | (TIter _ | TGen (_, TNone, _)), TGen (_, s', _)
         when s' <> TNone && not (Implicit.mentions_placeholder s') && Implicit.is_placeholder t && !Implicit.stack <> [] ->
         let k = "sent@" ^ (List.hd !Implicit.stack).key in
         if Implicit.find_partial k = None then begin
           Implicit.set_partial k (ty_name s');
           if runs_on () then begin Implicit.settled_some := true; raise Implicit.Settled end else raise Implicit.Restart
         end
       | TGen (_, s, _), TGen (_, s', _) when s <> TNone && Implicit.is_placeholder s' -> ignore (expect_ty g.loc ~target:s' (of_type s))
       | TGen (_, s, _), TGen (_, s', _) when s <> TNone && not (equal_ty s s') ->
         (* what this one is sent, converted for the inner one (snakehead::as_element); not when
            the inner one may be sent None, which a next() of this one sends it in CPython
            but which this one's type has no nothing for *)
         let has_none = match s' with TUnion ts -> List.mem TNone ts | TOptional _ -> true | _ -> false in
         if not (converts s' s) || has_none then
           error g.loc "yield from a generator sent %s in one sent %s is not supported yet" (ty_name s') (ty_name s)
       | TGen (_, s, _), TIter _ when s <> TNone ->
         error g.loc "yield from an Iterator in a generator sent %s: annotate the inner one Generator[Y, S, R]" (ty_name s)
       (* (what is sent to this one, as an Any, is the inner one's: one whose result was inferred takes it as an Any too; Anys) *)
       | (TIter _ | TGen (_, TNone, _)), TGen (_, s', _) when s' <> TNone && not (Implicit.is_placeholder s') && dynamic_now () && not (hinted_ret fs) ->
         error loc "the result of a generator that yields from one that is sent values is not inferred: add a hint"
       | _ -> ());
      one (YieldFrom (g', bind r)))
  | A.Await w ->
    if not coroutine then error v.loc "await outside an async def";
    let w' = check_expr fs w in
    let r = match w'.ty with
      | TCoro t -> t
      | TClass ({ chost = Some _; _ } as c) -> (
        match find_method c "__await__" with
        | Some { msig = { ret = TGen (_, _, t); _ }; _ } -> t
        | _ -> error w.loc "%s is not awaitable (its stub has no __await__)" c.cname)
      | t -> error w.loc "await of the type %s is not supported (only of a coroutine or a host awaitable)" (ty_name t) in
    one (Await (w', bind r))
  | _ -> assert false

(* A comprehension where an expression may appear: its loops and the hidden local they build. *)
let comp_expr fs ?expected (e : A.expr) =
  match comp_form e with
  | Some (kind, elts, gens) -> comp_of fs ?expected e.loc kind elts gens
  | None -> assert false
