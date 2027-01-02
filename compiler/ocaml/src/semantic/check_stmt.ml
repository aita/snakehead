(* SPDX-License-Identifier: MIT *)
(* Checking a statement: which part checks it, what its expressions leave unproved, and del and assert. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_functions
open Check_arguments
open Check_classes
open Check_attributes
open Check_reflection
open Check_operators
open Check_containers
open Check_library
open Check_expr
open Check_control
open Check_assign
open Check_match
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module Lower = H1.Lower

let no_item_deletion = "'NoneType' object does not support item deletion"

(* The statements check_stmt_ is in that call a function that never returns *)
let never_checked : A.stmt list ref = ref []

(* Each `:=` of the unit [es] is in what it became, [ss]: a form the checker decided when compiling
   may have left its operand out. *)
let all_bound (es : A.expr list) (ss : stmt list) =
  let rec find (e : A.expr) =
    match e.desc with
    | A.Lambda _ -> []
    | A.NamedExpr (_, v) -> e.loc :: find v
    | _ -> List.concat_map find (W.children e) in
  List.iter (fun (loc : A.loc) ->
      let there = exists_stmt (fun (s : stmt) -> s.sloc = loc && match s.s with Assign _ -> true | _ -> false) in
      if not (List.exists there ss) then
        error loc "an assignment expression (:=) is not supported here yet: what is around it is decided when compiling; assign the name in a statement before it")
    (List.concat_map find es)

(* assert: a failed one is an error (AssertionError); the message is made only then *)
let check_assert fs loc (test : A.expr) (msg : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  (* a failed assert is an error (AssertionError); the message is made only then *)
  let c = check_cond fs test in
  let fail = match msg with
    | Some { desc = A.Constant (A.Str _) | A.JoinedStr _; _ } | None ->
      [ mk_stmt (ExprStmt (call_builtin AssertFail TNone loc (List.map (check_expr fs) (Option.to_list msg)))) loc ]
    | Some m when dynamic_now () ->   (* the exception's argument, whatever it is *)
      check_block fs [ { A.s = A.Raise (Some (a_call (Hidden.builtin "AssertionError") [ m ] m.loc), None); sloc = loc } ]
    | Some m ->
      let x = check_expr fs m in
      if x.ty <> TStr then error m.loc "an assert message must be a str yet";
      [ mk_stmt (ExprStmt (call_builtin AssertFail TNone loc [ x ])) loc ] in
  (* a failed assert does not go on: the rest of the block sees what it narrows (SPEC.md 4.3) *)
  let then_n, _ = narrowings fs c in
  fs.narrowed <- then_n @ fs.narrowed;
  one (If (mk (Not c) TBool c.loc, fail, []))

(* A decorator of a class, [e] = d(C): called where the class statement is. What it gives must be
   the class, which keeps its type (mypy does not look; CPython binds C to what it gives): d's
   code must show it ([written]: d as the program writes it). *)
let decorated_class fs loc (e : A.expr) (written : A.expr) =
  let shown (d : A.expr) ~called = match d.desc with
    | A.Name (n, _) -> (match global_of fs n with Some (GFunc f) -> Syntax.Decorate.gives_back ~called (Lower.back_def f.fast) | _ -> false)
    | _ -> false in
  let ok = match written.desc with A.Call (d, _, _) -> shown d ~called:true | _ -> shown written ~called:false in
  if not ok then
    error loc "a class decorator must give back the class it is given, and its code must show it: a function whose every return is its parameter (def d[T](cls: type[T]) -> type[T]: ... return cls)";
  [ mk_stmt (ExprStmt (check_expr fs e)) loc ]

(* del d[k] and del xs[i] *)
let rec del_item fs loc (t : A.expr) =
  let one s = [ mk_stmt s loc ] in
  none_or_plain (fun () ->
      Option.map (fun (pre, place) -> pre @ del_item fs loc place) (none_place fs loc t no_item_deletion)) @@ fun () ->
  match t.desc with
  | A.Subscript (dv, kx) when dynamic_now () && (check_expr fs dv).ty = TAny ->
    one (ExprStmt (dyn "delitem" TNone loc [ check_expr fs dv; as_bound (check_any fs kx) ]))
  | A.Subscript (dv, kx) when Dunders.find (check_expr fs dv).ty "__delitem__" <> None ->
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    one (ExprStmt (dunder fs loc d c "__delitem__" [ kx ] ~order:[ 0; 1 ]))
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TClass c -> is_typeddict c | _ -> false) ->
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    let f, i = td_written c kx in
    if td_required c f.fname then error kx.loc "the key \"%s\" of %s is required: it cannot be deleted" f.fname c.cname;
    one (ExprStmt (call_rt (td_fact ~fails:true ~level:Heap ~writes:true "snakehead::del_key") TNone loc
                     [ d; mk (Int (Int64.of_int i)) TInt loc; mk (Str f.fname) TStr loc ]))
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TList _ | TByteArray -> is_slice_object fs kx | _ -> false) ->
    let pre, part = sliced_by fs loc (check_expr fs dv) kx in
    pre @ check_stmt fs { A.s = A.Delete [ part ]; sloc = loc }
  | _ ->
  match (stored_place no_item_deletion (check_expr_ fs t)).e with
  | Call (Builtin { bk = Dyn "getitem"; _ }, [ v; k ], _) -> one (ExprStmt (dyn "delitem" TNone loc [ v; k ]))   (* (a typed list, by what may be a slice) *)
  | Index (({ ty = TDict _; _ } as d'), k') when u64_as_int k' ->
    (* del d[m]: by its value, a KeyError above 2**63 - 1 *)
    one (ExprStmt (call_rt (runtime ~allocates:nothing ~fails:true ~writes:true ~level:Heap (CFunc "snakehead::delitem_u64")) TNone loc [ d'; unwiden k' ]))
  | Index (({ ty = TArray _; _ } as a), i) -> one (ExprStmt (Array_check.erase loc a i))
  | Index (d', k') when (match d'.ty with TDict _ | TList _ | TByteArray -> true | _ -> false) ->
    one (ExprStmt (call_builtin_ DelItem TNone loc [ d'; k' ] [ 0; 1 ]))
  | _ -> error loc "del is supported only as del d[k] or del xs[i] yet"

(* del xs[a:b] and del xs[a:b:c] *)
let del_slice fs loc (v : A.expr) (lo : A.expr option) (hi : A.expr option) (st : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  let l = sliced_by_any fs loc (check_expr fs v) [ lo; hi; st ] in
  match l.ty with
  | TAny when dynamic_now () ->
    let args = l :: dyn_slice_bounds fs loc lo hi st in
    one (ExprStmt (match slice_maker fs loc [ "__delitem__" ] with Some k -> dyn "builtin:delslice" TAny loc (args @ [ k ]) | None -> dyn "delslice" TNone loc args))
  | TList _ ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let args = [ l; lo; hi ] @ Option.to_list st in
    one (ExprStmt (call_rt_ (method_fact ~allocates:nothing ~writes:true ~fails:true "erase_slice") TNone loc args (List.init (List.length args) Fun.id)))
  | TByteArray ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let args = [ l; lo; hi ] @ Option.to_list st in
    one (ExprStmt (call_rt_ (method_fact ~allocates:nothing ~writes:true ~fails:true "erase_slice") TNone loc args (List.init (List.length args) Fun.id)))
  | TArray _ -> one (ExprStmt (Array_check.erase_slice loc l (array_bounds fs lo hi st)))
  | TClass c when Dunders.find l.ty "__delitem__" <> None ->
    one (ExprStmt (dunder fs loc l c "__delitem__" [ A.mk (A.Slice (lo, hi, st)) loc ] ~order:[ 0; 1 ]))
  | t -> error loc "del of a slice of a %s is not supported" (ty_name t)

(* return await w (or yield from g): the result into a hidden local first *)
let return_suspend fs (st : A.stmt) (v : A.expr) =
  let loc = st.sloc in
  (* return await w: the result into a hidden local first *)
  let name = Hidden.result v.loc in
  let pre = check_suspend fs loc v (Some (v.loc, name, None)) in
  pre @ check_stmt fs { st with s = A.Return (Some (A.mk (A.Name (name, A.Made)) v.loc)) }

(* An assignment to the name an earlier `except ... as` clause deleted, outside a clause that binds it
   again: CPython runs it, mypy rejects it (the variable is deleted after the clause), so does
   Snakehead (a name unbound by an except clause is found in fs.unbound). *)
let deleted_assign fs (st : A.stmt) =
  let rec target (t : A.expr) =
    match t.desc with
    | A.Name (n, _) when List.mem n fs.unbound ->
      error t.loc "Assignment to variable \"%s\" outside except: block (the except clause deleted it at its end, as CPython does; use another name in the clause)" n
    | A.Tuple xs | A.List xs -> List.iter target xs
    | A.Starred x -> target x
    | _ -> () in
  match st.s with
  | A.Assign (ts, _) -> List.iter target ts
  | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
  | _ -> ()

let seen_targets fs (st : A.stmt) : A.stmt =
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute (b, f) when W.is_private f -> let g = seen_name fs b f in if g == f then t else { t with desc = A.Attribute (b, g) }
    | A.Tuple ts -> { t with desc = A.Tuple (List.map target ts) }
    | A.List ts -> { t with desc = A.List (List.map target ts) }
    | _ -> t in
  let rec any (t : A.expr) = match t.desc with
    | A.Attribute (_, f) -> W.is_private f && Hashtbl.mem (Lazy.force Decl.ours_somewhere) f
    | A.Tuple ts | A.List ts -> List.exists any ts
    | _ -> false in
  match st.s with
  | A.Assign (ts, v) when List.exists any ts -> { st with s = A.Assign (List.map target ts, v) }
  | A.AugAssign (t, o, v) when any t -> { st with s = A.AugAssign (target t, o, v) }
  | A.AnnAssign (t, a, v, simple) when any t -> { st with s = A.AnnAssign (target t, a, v, simple) }
  | _ -> st

let rec check_stmt_ fs (st : A.stmt) : stmt list =
  let st = seen_targets fs st in
  Types.scope := Some fs;
  let loc = st.sloc in
  let one s = [ mk_stmt s loc ] in
  match W.marker_module st with
  | Some c -> (
    (* an import of one of the program's modules (the loader's marker): its initialisation runs
       here, once in the program, where the module has one (Check.module_init) *)
    match Hashtbl.find_opt mod_inits c with
    | Some f -> one (ExprStmt (mk (Call (Func f, [], [])) TNone loc))
    | None -> [])
  | None ->
  match (comp_statement fs st, fs.comp_state) with
  | Some stmts, _ -> stmts
  | None, Some ({ cs_kind = `Any | `All; cs_elts = [ elt ]; _ } as cs) when st == cs.cs_append -> comp_answer fs cs loc elt
  | None, Some cs when st == cs.cs_done -> comp_done cs loc
  | None, Some cs when st == cs.cs_append -> if cs.cs_hinted then into_ Hinted (fun () -> unsaid ~by:false (fun () -> comp_append fs cs loc)) else comp_append fs cs loc
  | None, _ ->
  deleted_assign fs st;
  match bound_method fs st with
  | Some held -> check_stmt fs held
  | None ->
  (* (what a loop goes over and what a with statement holds, not their bodies, whose statements are each looked at so) *)
  let head = if not (mixed_now ()) then None else match st.s with
    | A.AugAssign (t, _, v) -> Some [ t; v ]
    | A.For (t, it, _, _) -> Some [ t; it ]
    | A.With (items, _) -> Some (List.concat_map (fun (it : A.withitem) -> it.context_expr :: Option.to_list it.optional_vars) items)
    | A.Match (x, _) -> Some [ x ]
    (* (one of several types unpacked: the TypeError is dynamic code's) *)
    | A.Assign (ts, { desc = A.Name (n, _); _ }) when List.exists (fun (t : A.expr) -> match t.desc with A.Tuple _ | A.List _ -> true | _ -> false) ts
                                             && (let kept = captures_kept fs in let v = lookup_local fs n in kept (); match v with Some { vty = TUnion _; _ } -> true | _ -> false) -> None
    | A.Assign _ | A.Expr _ | A.Delete _ | A.Raise _ | A.Assert _ -> Some (W.stmt_exprs st)
    | _ -> None in
  (match st.s with
   | A.Assign ([ { desc = A.Name _; _ } ], ({ desc = A.Lambda _; _ } as v)) when head <> None -> Hashtbl.replace typed_lambdas (!Syntax.Diag.file, (A.written v.loc).line, v.loc.col) ()
   | _ -> ());
  match head with
  | Some es when not (List.exists (fun e -> W.walrus_in e <> [] || reads_any fs e) es) -> (
    let bound = List.filter (fun n -> not (Hashtbl.mem fs.vars n)) (match st.s with A.Assign (ts, _) -> List.concat_map W.target_names ts | _ -> []) in
    match as_ordinary fs (fun () -> check_stmt_as fs st) with
    | Some ss -> List.iter (fun (e : A.expr) -> note_ordinary e.loc) es; ss
    | None -> List.iter (Hashtbl.remove fs.vars) bound; check_stmt_as fs st)
  | _ -> check_stmt_as fs st

and check_stmt_as fs (st : A.stmt) : stmt list =
  let loc = st.sloc in
  let one s = [ mk_stmt s loc ] in
  match st.s with
  | A.Expr ({ desc = A.Call ({ desc = A.Name (n, _); _ } as f, args, kws); _ } as e) when List.mem_assoc n fs.bound_methods ->
    check_stmt_ fs { st with s = A.Expr { e with desc = A.Call (method_of_bound fs f n, args, kws) } }
  | A.Expr { desc = A.Constant (A.Str _); _ } -> []   (* a docstring or a string as a comment *)
  | A.Expr { desc = A.Constant A.Ellipsis; _ } -> one Pass   (* (`def f(self): ...` gives None, as one of pass) *)
  | A.Expr { desc = A.Call (_, args, kws); _ }
    when W.is_super_init st && dynamic_now () && not (Stdmods.in_std_module ()) && not (spreads_args args kws) && super_arguments fs "__init__" args kws <> None ->
    Syntax.Diag.warn Syntax.Diag.Raises loc ~hint:"give the arguments that it takes" "%s: TypeError when it runs, as in CPython"
      (Option.get (super_arguments fs "__init__" args kws));
    [ mk_stmt (ExprStmt (raises_type_error fs loc (Option.get (super_arguments fs "__init__" args kws)) args kws)) loc ]
  | A.Expr ({ desc = A.Call (f, args, kws); _ } as e) when W.is_super_init st -> (
    match star_held fs loc f args kws with
    | Some (pre, args, kws) -> pre @ super_init fs loc { st with s = A.Expr { e with desc = A.Call (f, args, kws) } }
    | None -> super_init fs loc st)
  | A.Expr { desc = A.Call ({ desc = A.Name (n, _); _ }, [ e ], []); _ } when n = Syntax.Decorate.checked_name ->
    ignore (check_expr fs e); []   (* a decorator written into its function: its application, for its types *)
  | A.Expr { desc = A.Call ({ desc = A.Name (n, _); _ }, [ e; c ], []); _ } when n = Syntax.Decorate.class_name ->
    decorated_class fs loc e c
  | A.Expr ({ desc = A.Call ({ desc = A.Name (("setattr" | "delattr" as n), _); _ }, _, _); _ } as e) when builtin_name fs n && dynamic_now () ->
    [ mk_stmt (ExprStmt (check_statement fs e)) loc ]   (* dynamic code: the VM's setattr *)
  | A.Expr { desc = A.Call ({ desc = A.Name ("setattr", _); _ }, args, kws); _ } when builtin_name fs "setattr" -> (
    match (args, kws) with
    | [ o; { desc = A.Constant (A.Str a); _ }; v ], [] -> setattr_stmt fs loc o a v
    | [ o; name; v ], [] -> reflect_setattr fs loc o name v
    | _ -> error loc "setattr() takes an object, an attribute name and a value")
  | A.Expr ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v) -> check_suspend fs loc v None
  | A.Assign ([ { desc = A.Name (n, _); loc = tloc } ], ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v)) ->
    check_suspend fs loc v (Some (tloc, n, None))
  | A.AnnAssign ({ desc = A.Name (n, _); loc = tloc }, ann, Some ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v), _) ->
    check_suspend fs loc v (Some (tloc, n, Some (ann_ty fs.menv ann)))
  | A.Return (Some ({ desc = A.Await _ | A.YieldFrom _; _ } as v)) -> return_suspend fs st v
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name (m, _); _ }, "exit"); _ }, args, kws); _ }
    when global_of fs m = Some (GModule MSys) ->
    one (Raise (Some (sys_exit fs loc args kws), None))
  | A.Expr { desc = A.Call (({ desc = A.Name ("print", _); _ } as f), args, kws); loc = ploc }
    when builtin_name fs "print" && List.exists (fun (k : A.keyword) -> k.arg = Some "flush") kws ->
    flushed_print fs loc f ploc args kws
  (* open(p, "w").write(f(x)) of a file without a name: an argument that raises closes it too *)
  | A.Expr ({ desc = A.Call (({ desc = A.Attribute (({ desc = A.Call ({ desc = A.Name (o, _); _ }, _, _); _ } as file), m); _ } as f), args, kws); _ } as e)
    when (match Hashtbl.find_opt fs.menv.globals o with
        | Some (GFunc g) -> g.name = "open" && Stdmods.is_std_module g.fmod | _ -> false)
      && not (dynamic_now ())
      && List.exists (W.exists_expr (fun (x : A.expr) -> match x.desc with A.Call _ | A.Subscript _ | A.BinOp _ | A.Await _ -> true | _ -> false))
        (args @ List.map (fun (k : A.keyword) -> k.value) kws) ->
    let name = A.mk (A.Name (Hidden.file file.loc, A.Made)) file.loc in
    let call = { e with desc = A.Call ({ f with desc = A.Attribute (name, m) }, args, kws) } in
    check_stmt fs { st with s = A.With ([ { A.context_expr = file; optional_vars = Some name } ], [ { st with s = A.Expr call } ]) }
  | A.Expr _ when calls_never fs st && not (List.memq st !never_checked) ->
    never_checked := st :: !never_checked;
    let call = Fun.protect ~finally:(fun () -> never_checked := List.filter (fun s -> s != st) !never_checked) (fun () -> check_stmt_ fs st) in
    call @ [ mk_stmt (ExprStmt (call_builtin AssertFail TNone loc [ mk (Str "a function that never returns came back") TStr loc ])) loc ]
  | A.Expr e ->
    let x = check_statement fs e in
    (match x.ty with
     | TClass c when unnamed_file x && find_method c "close" <> None ->
       let m = Option.get (find_method c "close") in
       one (ExprStmt (mk (Call (Method m, [ x ], [ 0 ])) TNone x.loc))   (* open(p, "w") alone *)
     | _ -> expr_stmt x loc)
  | A.Assign ([ ({ desc = A.Attribute _ | A.Subscript _; _ } as target) ], value) when mentions (bound_by [ target; value ]) target && not (match value.desc with A.Name (n, _) -> n = Hidden.stored value.loc | _ -> false) ->
    (* `o.x = v` where a := of the statement binds a name the target reads: v first, on its own *)
    let v = Hidden.stored value.loc in
    List.concat_map (check_stmt fs) [ a_assign v value loc; { st with s = A.Assign ([ target ], a_name v value.loc) } ]
  | A.Assign ([ ({ desc = A.Attribute (b, f); _ } as target) ], value) when is_union_object fs b ->
    (* the value first, of the type every member's f has if there is one *)
    let each = List.map (fun (t : ty) -> (match t with TClass c -> ensure_fields fs.menv c ~reader:fs; Option.map (fun (x : field) -> member_ty c x.fty) (find_field c f) | _ -> None))
        (match (check_expr fs b) with bx -> union_left bx (match (as_bound bx).ty with TUnion ts -> ts | _ -> [])) in
    let expected = match each with Some t :: rest when List.for_all (function Some u -> equal_ty t u | None -> false) rest -> Some t | _ -> None in
    let x = check_expr fs ?expected value in
    let x = match expected with Some t -> expect_ty value.loc ~target:t x | None -> unwiden x in
    let v = new_var (Hidden.stored value.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    first :: union_store fs loc b f (fun o -> { st with s = A.Assign ([ { target with desc = A.Attribute (o, f) } ], a_name v.vname value.loc) })
  | A.AugAssign (({ desc = A.Attribute (b, f); _ } as target), op, value) when is_union_object fs b ->
    union_store fs loc b f (fun o -> { st with s = A.AugAssign ({ target with desc = A.Attribute (o, f) }, op, value) })
  | A.Assign ([ target ], value) -> check_assign fs loc target value
  | A.Assign (targets, value) -> assign_chained fs loc targets value   (* a = b = v *)
  | A.AnnAssign (target, ann, value, _) -> check_ann_assign fs loc target ann value
  | A.AugAssign (target, op, value) -> check_aug_assign fs loc target op value
  | A.If (test, body, orelse) -> check_if fs loc test body orelse
  (* `while 1:` is `while True:`: only a break leaves it *)
  | A.While (({ desc = A.Constant (A.Int n); _ } as test), body, orelse) when int_of_string_opt n <> Some 0 ->
    check_stmt_as fs { st with s = A.While ({ test with desc = A.Constant (A.Bool true) }, body, orelse) }
  | A.While (test, body, orelse) when orelse <> [] ->
    loop_else fs loc body orelse (fun b -> A.While (test, b, []))
  | A.For (target, iter, body, orelse) when orelse <> [] ->
    loop_else fs loc body orelse (fun b -> A.For (target, iter, b, []))
  | A.While (test, body, orelse) -> check_while fs loc test body orelse
  | A.For (target, iter, body, orelse) -> check_for fs loc target iter body orelse
  | A.Return v -> check_return fs loc v
  | A.Pass -> one Pass
  | A.Break | A.Continue ->
    if fs.loops = 0 then error loc "break/continue outside a loop";
    (* one that leaves a finally clause; a loop inside the clause may be left (SPEC.md 4.2) *)
    if fs.in_finally = Some fs.loops then
      error loc "break/continue that leaves a finally clause is not allowed (it would swallow the exception in flight; PEP 765)";
    one (if st.s = A.Break then Break else Continue)
  | A.Raise (None, None) -> (
    (* a bare raise: the clause's exception where it is named; anywhere else (a clause without
       a name, a function a handler calls) the exception being handled, or RuntimeError when none
       is (snakehead::reraise) *)
    match fs.handler with
    | Some v :: _ -> one (Raise (None, Some v))
    | _ -> one (Raise (None, None)))
  | A.Raise (Some e, None) -> check_raise fs loc e None
  | A.Raise (None, Some _) -> error loc "raise ... from needs the exception to raise"
  | A.Raise (Some e, Some c) -> check_raise fs loc e (Some c)
  | A.Try (body, handlers, orelse, final) -> check_try fs loc body handlers orelse final
  | A.With (items, body) -> check_with fs loc items body
  | A.Assert (test, msg) -> check_assert fs loc test msg
  | A.Match (subject, cases) -> check_match fs loc subject cases
  | A.Global _ -> []   (* taken when the function's scope was made *)
  | A.Nonlocal names ->
    (* taken when the nested function's scope was made *)
    List.iter (fun n -> if not (List.mem n fs.nonlocals) then error loc "nonlocal %s outside a nested function" n) names;
    []
  | A.Delete [ { desc = A.Subscript (v, { desc = A.Slice (lo, hi, st); _ }); _ } as t ] ->
    none_or_plain (fun () ->
        Option.map (fun (pre, place) -> pre @ check_stmt fs { A.s = A.Delete [ place ]; sloc = loc })
          (none_place fs loc t no_item_deletion))
      (fun () -> del_slice fs loc v lo hi st)
  | A.Delete [ ({ desc = A.Subscript _; _ } as t) ] -> del_item fs loc t
  | A.Delete [ { desc = A.Attribute (o, n); _ } ] when dynamic_now () ->
    let e d = A.mk d loc in
    check_stmt fs { A.s = A.Expr (e (A.Call (e (A.Name (own_builtin fs "delattr", A.Made)), [ o; e (A.Constant (A.Str n)) ], []))); sloc = loc }
  | A.Delete [ ({ desc = A.Attribute (_, f); _ } as t) ]
    when (match (check_expr_ fs t).e with Call (Method m, [ _ ], _) -> is_property m | _ -> false) ->
    (match (check_expr_ fs t).e with
     | Call (Method m, _, _) when host_setter m <> None ->
       error loc "%s is a property of a host class: it cannot be deleted (Python: AttributeError)" f
     | Call (Method m, _, _) -> error loc "%s is a read-only property of %s: it cannot be deleted (Python: AttributeError)" f (property_owner m)
     | _ -> assert false)
  (* `del n` of a local of dynamic code: n is read, so an unbound one raises CPython's UnboundLocalError, and is unbound
     from there on, as an `as` name is where its clause ends (check_try) *)
  | A.Delete [ ({ desc = A.Name (n, _); _ } as t) ] when dynamic_now () && not (List.mem n fs.nonlocals) ->
    (match lookup_local fs n with
     | Some { vglobal = None; vty = TAny; vforward = None; _ } ->
       let read = mk_stmt (ExprStmt (check_expr fs t)) loc in
       read :: check_stmt fs { A.s = A.Assign ([ t ], a_name Dynamic.unbound_name t.loc); sloc = loc }
     | Some { vglobal = None; vforward = None; _ } -> error t.loc "del %s: only a name without a hint can be unbound" n
     | _ -> error t.loc "del %s: only a function's local can be unbound yet" n)
  | A.Delete _ -> error loc "del is supported only as del d[k] or del xs[i] yet (in dynamic code of a local too)"
  | A.Import _ | A.ImportFrom _ -> error loc "an import inside an if, loop, try or with is not supported: import at the top level of the module or the function (a standard module is always there; `try: import m except ImportError` has nothing to catch)"
  | A.FunctionDef f -> nested_def fs loc f
  | A.ClassDef _ -> error loc "nested classes are not supported"

(* What a statement puts into a container whose items' type an earlier one settled (`xs.append(Circle())`, then
   `xs.append(Square())`): where the two join (a common base class, T | None), the record is the join from the next run on *)
let widen_settled fs (st : A.stmt) =
  let rec key (e : A.expr) = match e.desc with
    | A.Name (n, _) ->
      let inst = Implicit.current () in
      (match Hashtbl.find_opt Implicit.partial_names ((match inst with Some i -> i.key | None -> ""), n) with
       | None when inst = None && lookup_local fs n = None -> Hashtbl.find_opt Implicit.top_names (!cur_mod, n)
       | found -> found)
    | A.Attribute ({ desc = A.Name _; _ } as b, f) -> (
      match (check_expr_ fs b).ty with
      | TClass c -> Option.map (fun (o : cls) -> "field@" ^ (generic_of o).cmod ^ "." ^ o.cname ^ "." ^ f) (field_owner c f)
      | _ -> None)
    | A.Subscript (b, _) -> item b
    | _ -> None
  and item (b : A.expr) = match key b with
    | None -> None
    | Some k ->
      let k = Option.value (Hashtbl.find_opt Implicit.partial_names (k, "")) ~default:k in
      List.find_opt (fun k -> Implicit.find_partial k <> None) [ k; k ^ "#elt"; k ^ "#value" ] in
  let put_at k (x : A.expr) = match k with
    | None -> ()
    | Some k -> (
      match Implicit.find_partial k with
      | Some text when text.[0] <> '@' ->
        let was = parse_ty ~at:x.loc fs.menv text in
        let t = (unwiden (check_expr fs x)).ty in
        let joins = function TClass c -> not c.cbuiltin | TOptional _ | TNone | TInt | TFloat | TStr | TBool -> true | TUnion ts -> List.mem TNone ts | _ -> false in
        if joins was && joins t && not (equal_ty was t) && not (assignable ~target:was t) && not (member_of_union ~target:was t) then
          Option.iter (fun j -> if not (equal_ty j was) then (Implicit.set_partial k (ty_name j); raise Implicit.Restart)) (Implicit.join was t)
      | _ -> ()) in
  let put into (x : A.expr) = put_at (item into) x in
  try match st.s with
    (* (an attribute that methods give its values: Late_attributes) *)
    | A.Assign ([ { desc = A.Attribute ({ desc = A.Name _; _ }, _); _ } as f ], x) ->
      Option.iter (fun k -> put_at (Some (k ^ "#late")) x) (key f)
    | A.Expr { desc = A.Call ({ desc = A.Attribute (into, ("append" | "add" | "appendleft" | "put" | "put_nowait")); _ }, [ x ], []); _ }
    | A.Expr { desc = A.Call ({ desc = A.Attribute (into, "insert"); _ }, [ _; x ], []); _ }
    | A.Assign ([ { desc = A.Subscript (into, _); _ } ], x) -> put into x
    | _ -> ()
  with Syntax.Diag.Error _ | Implicit.Unfilled _ | Implicit.Pending _ -> ()

let check_stmt_settled fs (st : A.stmt) : stmt list =
  if not !Implicit.active then check_stmt_ fs st
  else
    let file = !Syntax.Diag.file in
    if not (runs_on () || dynamic_now ()) then widen_settled fs st;
    Syntax.Diag.file := file;
    (* (an instance's body may be of another module than the statement that called it) *)
    let file = !Syntax.Diag.file in
    try check_stmt_ fs st with
    | Implicit.Pending k when (match Implicit.current () with Some i -> i.key = k | None -> false) ->
      let i = Option.get (Implicit.current ()) in
      i.skipped <- true;
      (match st.s with
       | A.Return (Some e) when (match i.binding with None -> true | Some t -> Implicit.mentions_placeholder t) && not (Hashtbl.mem Implicit.parts k) && Implicit.find_guess k = None ->
         Option.iter (Hashtbl.replace Implicit.parts k) (known_part fs e)
       (* (`memo[n] = 1 if n < 2 else f(n - 1, memo)`: what the dict holds, by the part that does not wait) *)
       | A.Assign ([ { desc = A.Subscript (into, at); _ } ], e) when not (runs_on ()) ->
         Option.iter (fun t -> match (check_expr fs into).ty with
             | TDict (k, v) when Implicit.waits_in v || Implicit.waits_in k -> settle_part st.sloc k (unwiden (check_expr fs at)).ty; settle_part st.sloc v t
             | TList v when Implicit.waits_in v -> settle_part st.sloc v t
             | _ -> ()
             | exception (Syntax.Diag.Error _ | Implicit.Unfilled _ | Implicit.Pending _) -> ()) (known_part fs e)
       | _ -> ());
      []
    | (Syntax.Diag.Error _ | Implicit.Unfilled _) as ex
      when !Implicit.unresolved > 0 && (match ex with Implicit.Unfilled _ -> not !Implicit.in_root | _ -> true) ->
      (* a partial type not settled yet may be why: left out until it is, and what it is in is checked again *)
      Implicit.touch (); incr Implicit.left_out;
      if !Implicit.swallowed = None then
        Implicit.swallowed := (match ex with
            | Syntax.Diag.Error (l, msg) -> Some (l, msg, !Syntax.Diag.file)
            | Implicit.Unfilled (l, msg, f) -> Some (l, msg, f)
            | _ -> None);
      Syntax.Diag.file := file;
      (match st.s with
       | A.Expr { desc = A.Call ({ desc = A.Attribute (into, ("append" | "add")); _ }, [ e ], []); _ } -> appended_part fs into e
       | _ -> ());
      (* its blocks still run: a use there may settle the partial type (`if x is None: x = v`) *)
      (match st.s with
       | A.If (_, b, o) | A.While (_, b, o) | A.For (_, _, b, o) ->
         (try ignore (check_block fs b); ignore (check_block fs o) with Syntax.Diag.Error _ -> ())
       | A.With (_, b) -> (try ignore (check_block fs b) with Syntax.Diag.Error _ -> ())
       | _ -> ());
      []

(* A name that became an Any in this run (Anys.in_run), for the statements after: the run's own types are
   thrown away with it *)
let take_any fs loc =
  let is_any t = match t with TAny -> true | _ -> false in
  function
  | Anys.Local (_, _, n) ->
    let rec at_home (f : fscope) =
      if Hashtbl.mem f.vars n || Hashtbl.mem f.local_names n then Some f else Option.bind f.outer at_home in
    Option.iter (fun f -> match Hashtbl.find_opt f.vars n with
        | Some v when is_any v.vty -> ()
        | before ->
          Hashtbl.remove f.vars n;
          let now = declare_var { f with comp_state = None } loc n TAny in
          let rec captured (g : fscope) =
            if g != f then begin
              g.captures <- List.map (fun v -> match before with Some b when b == v -> now | _ -> v) g.captures;
              Option.iter captured g.outer
            end in
          captured fs) (at_home fs)
  | Anys.Global (_, n) -> (
    (match !top_scope with
     | Some t when t.menv.globals == fs.menv.globals && Hashtbl.mem t.vars n -> Hashtbl.replace t.vars n (new_var n TAny)
     | _ -> ());
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GVar v) when not (is_any v.vty) -> Hashtbl.replace fs.menv.globals n (GVar { v with vty = TAny })
    | _ -> ())
  | Anys.Field x ->
    List.iter (fun (c : cls) ->
        if Hashtbl.mem mixed_mods c.cmod then
          c.fields <- List.map (fun (f : field) -> if f.fname = x && not (is_any f.fty) then { f with fty = TAny } else f) c.fields) !all_classes
  | Anys.Display _ | Anys.Ends _ -> ()   (* (asked for as it is checked again) *)
  | Anys.Result _ -> Option.iter (fun (i : Implicit.inst) -> i.binding <- Some TAny) (Implicit.current ())

let check_stmt_counted fs (st : A.stmt) : stmt list =
  if not (mixed_mod () && fs.comp_state = None) || !Anys.trying then check_stmt_settled fs st
  else
    (* a dynamic module with types inferred: the error makes one of the names Anys in the next run (Anys),
       and this one goes on without the statement, to find others *)
    let file = !Syntax.Diag.file in
    let waits_for_none = function
      | Implicit.Pending k -> not (List.exists (fun (i : Implicit.inst) -> i.key = k) !Implicit.stack)   (* (it failed) *)
      | _ -> false in
    let rec attempt ?before k =
    try check_stmt_settled fs st with (Syntax.Diag.Error _ | Implicit.Pending _ | Implicit.Settled | Implicit.Unfilled _) as ex
      when (match ex with Implicit.Pending _ -> waits_for_none ex | Implicit.Unfilled _ -> !Implicit.last_chance | _ -> true) ->
      (match ex with Implicit.Unfilled (_, _, f) -> Syntax.Diag.file := f | _ -> ());
      incr Implicit.impure;   (* (an instance used again would not tell what failed in it) *)
      let l, msg = match ex with Syntax.Diag.Error (l, m) | Implicit.Unfilled (l, m, _) -> (l, m) | _ -> (st.sloc, Anys.cascade) in
      let where, at = if !Anys.suspect <> None || Anys.ours !Syntax.Diag.file then (!Syntax.Diag.file, l) else (file, st.sloc) in
      if not !Implicit.active && !Anys.next_form ~file:where (A.written at) then Anys.forms_moved := true;
      (* (the same once more, of names that this run cannot know as Anys yet, another function's result: the next
         run tells whether they were enough) *)
      let same = before = Some (where, at, msg) in
      let msg' = if same then Anys.cascade else msg in
      match if k < 8 && not same then Anys.in_run ~again:(k > 0) where at msg else None with
      | Some keys -> Syntax.Diag.file := file; List.iter (take_any fs st.sloc) keys; attempt ~before:(where, at, msg) (k + 1)
      | None ->
      if !Anys.suspect <> None || Anys.ours !Syntax.Diag.file then Anys.fail !Syntax.Diag.file l msg'
      else Anys.fail file st.sloc msg';
      Syntax.Diag.file := file;
      let at_top = match !top_scope with Some t -> t == fs | None -> false in
      List.iter (fun n -> if lookup_local fs n = None then begin
          Hashtbl.replace Anys.lost_vars (declare_var fs st.sloc n TAny).vid ();
          if at_top then Hashtbl.replace Anys.lost_names ("global:" ^ n) ()
        end) (Dynamic.to_declare ~params:[] [ Lower.back_stmt st ] @ (match st.s with A.AnnAssign (t, _, _, _) -> W.target_names t | _ -> []));
      (match fs.self_cls with
       | Some c when fs.in_init ->
         List.iter (fun f -> if find_field c f = None then Hashtbl.replace Anys.lost_names ("field:" ^ f) ()) (W.assigned_fields [ st ])
       | _ -> ());
      let rec returns (s : A.stmt) = match s.s with A.Return _ -> true | _ -> List.exists (List.exists returns) (W.blocks s) in
      (match Implicit.current () with
       | Some i when !Implicit.active && returns st -> Hashtbl.replace Anys.lost_names ("result:" ^ i.key) ()
       | _ -> ());
      [] in
    attempt 0

let check_unit_ fs (st : A.stmt) : stmt list =
  (* a unit for Literal fields' narrowings (Narrow.code_ran): a simple statement, or a compound
     one's head (its blocks are units of their own, counted as they are checked) *)
  let head = match st.s with
    | A.Pass when (match fs.comp_state with Some cs -> st == cs.cs_append | None -> false) -> Some (Option.get fs.comp_state).cs_elts
    | A.If (c, _, _) | A.While (c, _, _) -> Some [ c ]
    | A.For (_, it, _, _) -> Some [ it ]
    | A.With (items, _) -> Some (List.map (fun (it : A.withitem) -> it.context_expr) items)
    | A.Match (x, _) -> Some [ x ]
    | A.Try _ | A.FunctionDef _ | A.ClassDef _ -> Some []
    | _ -> None in
  (match st.s with
   | A.For _ | A.While _ ->
     loop_is_quiet := quiet_loop fs st;
     if not !loop_is_quiet then incr loud
   | A.Assign _ | A.AnnAssign _ | A.AugAssign _ | A.Expr _ | A.Return _ | A.If _ | A.Pass | A.Break | A.Continue | A.Global _ -> ()
   | _ -> incr loud);
  (match st.s with A.Expr e -> stmt_call := Some e | _ -> ());
  let any_around = !any_display and typed_around = !typed_only in
  any_display := false;
  if fs.comp_state = None then typed_only := false;   (* (another function's body) *)
  let left_around = !left_now in
  left_now := Anys.stmt_left !Syntax.Diag.file st.sloc || fs.comp_state <> None && left_around;
  Fun.protect ~finally:(fun () -> any_display := any_around; typed_only := typed_around; left_now := left_around) @@ fun () ->
  let saved = !current_unit in
  current_unit := (match head with Some h -> h | None -> W.stmt_exprs st);
  ended := [];
  drop_rebound fs !current_unit;
  forget_met !current_unit;
  let overtaken_before = !overtaken in
  overtaken := W.overtaken !current_unit @ overtaken_before;
  let unit = !current_unit and bound_before = !rebound in
  rebound := [];
  let ss = Fun.protect ~finally:(fun () -> current_unit := saved; overtaken := overtaken_before; rebound := !rebound @ bound_before) (fun () ->
      try check_stmt_counted fs st with
      | Syntax.Diag.Error (l, msg) when !ended <> [] && String.starts_with ~prefix:"this value may be None" msg && not (String.ends_with ~suffix:")" msg) ->
        error l "%s (the assignment expression of %s in this statement ends what a test before it told of %s)" msg (List.hd !ended) (List.hd !ended)) in
  if saved = [] then rebound := [];
  if !W.any_walrus && not !Implicit.active then all_bound unit ss;
  if head = None then count_stmts ss;
  if not (List.for_all silent_stmt ss) then incr loud;
  (* an exit: the count goes to its targets (Narrow.frames) *)
  (match st.s with
   | A.Raise _ -> exit_raise ()
   | _ when is_sys_exit fs st -> exit_raise ()
   | A.Return _ -> exit_return ()
   | A.Break -> exit_loop true
   | A.Continue -> exit_loop false
   | _ -> ());
  ss

(* A statement, with what its reads prove: of what comes after it, and of the attribute that it stores itself, whose
   value is held first *)
let rec check_unit fs (st : A.stmt) : stmt list =
  let known fs d n = match lookup_local fs d with
    | Some v -> proof_of (mk (Local v) (Option.value (List.assoc_opt v.vid fs.narrowed) ~default:v.vty) st.sloc) n <> None
    | None -> false in
  match st.s with
  | _ when not (mixed_now ()) || fs.comp_state <> None -> check_unit_ fs st
  | A.Assign ([ ({ desc = A.Attribute ({ desc = A.Name (d, _); _ }, _); _ } as target) ], ({ desc = A.BinOp _ | A.UnaryOp _ | A.IfExp _ | A.Compare _ | A.Subscript _ | A.Attribute _ | A.Call _; _ } as value))
    when List.exists (fun (d', n) -> d' = d && known fs d n) (surely_read value) && W.walrus_in value = [] ->
    let held = Hidden.prop_value value.loc in
    let first = check_unit fs { st with s = A.Assign ([ a_name held value.loc ], value) } in
    first @ check_unit_ fs { st with s = A.Assign ([ target ], a_name held value.loc) }
  | A.AugAssign (({ desc = A.Attribute ({ desc = A.Name (d, _); _ }, n); _ } as target), _, value) when known fs d n && W.walrus_in value = [] ->
    let first = check_unit_ fs { st with s = A.Expr target } in
    prove fs [ (d, n) ] target;
    first @ check_unit_ fs st
  | _ ->
    let ss = check_unit_ fs st in
    (match st.s with
     | A.Expr e -> prove fs (surely_read e) e
     | A.Assign (ts, e) when not (List.exists (fun t -> W.walrus_in t <> []) ts) ->
       let bound = List.concat_map W.target_names ts in
       prove fs (List.filter (fun (d, _) -> not (List.mem d bound)) (surely_read e)) e
     | _ -> ());
    ss

let rec any_stmt fs (st : A.stmt) : stmt list =
  match W.choice st with
  | Some loop when Typed_loops.is_refused { S.s = S.Pass; sloc = loop.sloc } -> check_stmt fs loop
  | Some loop ->
    (try Crossing.ask fs (Stmt st) Crossing.stmts (fun () -> check_unit fs st)
     with Syntax.Diag.Error (l, m) when A.in_loop_copy l ->
       if Typed_loops.refuse l && !Dynamic.why then prerr_endline (Printf.sprintf "line %d: this loop is written once, for: %s" l.line m);
       Typed_loops.dropped := true;
       check_stmt fs loop)
  | None ->
    if Lazy.force Syntax.Check_counts.enabled then Syntax.Check_counts.statement ~std:(Stdmods.in_std_module ()) !cur_mod st.sloc.line st.sloc.col;
    Crossing.ask fs (Stmt st) Crossing.stmts (fun () -> check_unit fs st)
