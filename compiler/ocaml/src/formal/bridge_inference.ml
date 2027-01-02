(* SPDX-License-Identifier: MIT *)
(* The HIR for the proofs (Bridge): the verified type inference, against the compiler's. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Bridge_base
open Bridge_expr
open Bridge_program
module F = Formal_hir

(* -- type inference ------------------------------------------------------------------ *)

(* Inference proved sound (Inference.v, infer_check_func) against the compiler's: each function
   of the slice with the locals its source leaves unannotated as holes (an annotation the
   compiler's inference wrote in is a hole too) and its list literals' element types erased,
   inferred, then compared with the types the compiler gave them. *)
type culprit = Local_hole | Unseen_param

type inferred =
  | Infer_same of int * int
      (* the same types; how many holes, and how many parts whose types are the compiler's *)
  | Infer_failed of (string * culprit * string) list
      (* the verified inference finds no typing the checker accepts: what it fails on (a local
         that fails as the only hole, a parameter no call it sees constrains), with the type the
         compiler's inference gave it *)
  | Infer_different of string  (* which local or list literal, and both types *)
  | Infer_outside of string

let is_tag i = tag_name i <> ""

let rec ty_text (cs : cls list) (t : F.ty) =
  let cname c = match List.nth_opt cs c with
    | Some (k : cls) -> class_text k
    | None -> (match List.nth_opt !fv_list (c - List.length cs) with Some ((FClo f | FRef f), _) -> "function value " ^ f.name | None -> "?") in
  match t with
  | F.TInt -> "int" | F.TBool -> "bool" | F.TNone -> "None" | F.TStr -> "str" | F.TFloat -> "float"
  | F.TUnion ts -> String.concat " | " (List.map (ty_text cs) ts)
  | F.TAny -> "Any"
  | F.TDict (k, v) -> "dict[" ^ ty_text cs k ^ ", " ^ ty_text cs v ^ "]"
  | F.TParam i -> (match tvar_ty i with Some t -> ty_name t | None -> "?")
  | F.TList (F.TTuple (F.TParam i :: ts)) when is_tag i -> tag_name i ^ "[" ^ String.concat ", " (List.map (ty_text cs) ts) ^ "]"
  | F.TTuple ts -> "tuple[" ^ String.concat ", " (List.map (ty_text cs) ts) ^ "]"
  | F.TClass c -> cname c | F.TOptional c -> cname c ^ " | None" | F.TList a -> "list[" ^ ty_text cs a ^ "]"

(* The names a function's source annotates (x: T = ..., x: T), not in its nested functions or
   classes, without those the compiler's inference wrote in (Infer.last) *)
let annotated (fd : H1.Tree.funcdef) =
  let filled = match !Semantic.Infer.last with
    | Some r ->
      List.concat_map (fun (ff : Semantic.Infer.fn_fill) -> match ff.forms with fm :: _ -> List.map fst fm.locals | [] -> []) r.fns
      @ List.map (fun (v : Semantic.Infer.var_fill) -> v.vloc) r.vars
    | None -> [] in
  let names = ref [] in
  let rec go (l : H1.Tree.stmt list) =
    List.iter (fun (st : H1.Tree.stmt) -> match[@warning "-4"] st.s with
        | AnnAssign ({ desc = Name (n, _); _ }, _, _, _) when not (List.mem st.sloc filled) -> names := n :: !names
        | For (_, _, a, b) | While (_, a, b) | If (_, a, b) -> go a; go b
        | With (_, a) -> go a
        | Try (a, hs, b, c) -> go a; List.iter (fun (h : H1.Tree.handler) -> go h.hbody) hs; go b; go c
        | Match (_, cases) -> List.iter (fun (c : H1.Tree.match_case) -> go c.mbody) cases
        | _ -> ()) l in
  go fd.body;
  !names

let unit_ast = function UFunc f | UVal (FClo f | FRef f) -> f.fast | UMeth m | UInit (m, _) -> m.mast

(* The source as inference found it (Infer.last): the function's own definition, before the
   hints it wrote in *)
let source_fill u : Semantic.Infer.fn_fill option =
  match !Semantic.Infer.last with
  | None -> None
  | Some r ->
    (* a function by its definition's place (a nested one's qual has its outer's name) *)
    let at (f : func) (ff : Semantic.Infer.fn_fill) = ff.fu.cname = f.fmod && ff.fstmt.sloc.line = f.floc_.line && ff.fdef.fname = f.name in
    let by_qual (ff : Semantic.Infer.fn_fill) = ff.qual = unit_qual u in
    match u with
    | UFunc f | UVal (FClo f | FRef f) ->
      let f = base_func f in
      (match List.find_opt (at f) r.fns with
       | Some ff -> Some ff
       | None -> (match u with UFunc _ -> List.find_opt by_qual r.fns | UMeth _ | UInit _ | UVal _ -> None))
    | UMeth _ | UInit _ -> List.find_opt by_qual r.fns

(* A lambda's parameters and result are never annotated *)
let source_def u : H1.Tree.funcdef option =
  match[@warning "-4"] source_fill u, u with
  | Some ff, _ -> Some ff.fdef
  | None, (UFunc f | UVal (FClo f)) when f.name = "lambda" -> Some f.fast
  | None, _ -> None

(* The source's parameters, as the slice's function takes them: an __init__'s without self (the
   slice's makes the object itself) *)
let source_params u (fd : H1.Tree.funcdef) =
  let ps = fd.fargs.posonlyargs @ fd.fargs.args in
  match u with UInit _ -> (match ps with _ :: r -> r | [] -> []) | UFunc _ | UMeth _ | UVal _ -> ps

(* A union of dynamic code that the flow of types found (`int | float`, two classes that nothing joins): it is a hint given to the
   compiler's inference, and the verified one, which makes no union of its own but of a class and those below, takes it as given too *)
let given_union md (t : F.ty) =
  Hashtbl.mem Semantic.Types.dynamic_mods md
  && (match[@warning "-4"] t with F.TUnion ts -> List.length (List.filter (fun t -> t <> F.TNone) ts) > 1 | _ -> false)

(* The parameters and return type the source leaves unannotated: holes, as the locals' (a
   method's self never: it is its class) *)
let sig_holes u (fn : F.func) : bool list * bool =
  let none = (List.map (fun _ -> false) fn.fparams, false) in
  (* a hint left out where the method overridden has one is that one (Infer.forced_hints) *)
  let above = match[@warning "-4"] u with
    | UMeth m ->
      let rec up (c : cls) = Option.bind c.base (fun b -> match own_method b m.mname with Some bm -> Some (Option.value (source_def (UMeth bm)) ~default:bm.mast) | None -> up b) in
      up (generic_of m.mcls)
    | _ -> None in
  let given k = match above with
    | Some fd -> (match List.nth_opt (fd.fargs.posonlyargs @ fd.fargs.args) k with Some x -> x.annotation <> None | None -> false)
    | None -> false in
  match source_def u with
  | None -> none
  | Some fd ->
    let ps = source_params u fd in
    (* a function value's object first: never a hole *)
    let env = match u with UVal _ -> [ false ] | UFunc _ | UMeth _ | UInit _ -> [] in
    if fd.fargs.vararg <> None || fd.fargs.kwonlyargs <> [] || fd.fargs.kwarg <> None || List.length env + List.length ps <> List.length fn.fparams then none
    else
      let self = match u with UMeth _ -> true | UFunc _ | UInit _ | UVal _ -> false in
      (env @ List.mapi (fun k (x : Syntax.Ast.arg) -> x.annotation = None && not (self && k = 0) && not (given k)) ps,
       fd.returns = None && (match above with Some b -> b.returns = None | None -> true) && (match u with UInit _ -> false | UFunc _ | UMeth _ | UVal _ -> true)
       (* `lambda: []` (defaultdict(list) makes one): only where it is used says of what *)
       && not (fd.fname = "lambda" && List.exists (fun s -> count_s (fun e -> match[@warning "-4"] e with
           | F.ListLit (_, []) | F.X (F.XDictNew _, []) -> true | _ -> false) s > 0) fn.fbody))

(* Types equal, any two type parameters taken as one (inference numbers its own by position) *)
let rec same_ty (a : F.ty) (b : F.ty) =
  match[@warning "-4"] (a, b) with
  | F.TParam i, F.TParam j -> (i < abstract_from && j < abstract_from) || i = j
  | F.TList a, F.TList b -> same_ty a b
  | F.TDict (a1, a2), F.TDict (b1, b2) -> same_ty a1 b1 && same_ty a2 b2
  | F.TTuple xs, F.TTuple ys -> List.length xs = List.length ys && List.for_all2 same_ty xs ys
  | F.TUnion xs, F.TUnion ys ->
    List.length xs = List.length ys && List.for_all (fun x -> List.exists (same_ty x) ys) xs && List.for_all (fun y -> List.exists (same_ty y) xs) ys
  | _ -> a = b

let rec has_param (t : F.ty) =
  match[@warning "-4"] t with
  | F.TParam i -> i < abstract_from
  | F.TList a -> has_param a
  | F.TDict (a, b) -> has_param a || has_param b
  | F.TTuple xs | F.TUnion xs -> List.exists has_param xs
  | _ -> false

(* The calls the functions outside the slice make of those inside, each argument typed by the
   compiler (None where the slice has no such type): what inference cannot see, given *)
let unit_binding = function
  | UFunc f | UVal (FRef f) -> Option.value (List.assq_opt f !mono_binding) ~default:[]
  | UMeth m | UInit (m, _) -> Option.value (List.assq_opt m !meth_binding) ~default:[]
  | UVal (FClo _) -> []

let given_calls env all inside : F.event list =
  let arg_ty (t : Hir.ty) = try Some (F.of_ty (ty env t)) with Outside _ -> None in
  List.concat_map (fun u ->
      let outside_unit = index_of ( == ) u inside = None in
      tsubst := unit_binding u;
      (* `a == b` of objects: the __eq__ or __ne__ of any class either may be of, given the other *)
      let compared (e : expr) = match[@warning "-4"] e.e with
        | Compare ((Eq | NotEq), a, b) ->
          let rec classes (t : Hir.ty) = match[@warning "-4"] t with TClass c -> [ c ] | TOptional t -> classes t | TUnion ts -> List.concat_map classes ts | _ -> [] in
          let rec up (c : cls) = c :: (match c.base with Some b -> up b | None -> []) in
          let of_ x other = List.concat_map (fun c ->
              List.concat_map (fun (d : cls) ->
                  List.filter_map (fun n -> Option.bind (own_method d n) (fun m ->
                      Option.map (fun i -> F.ECall (i, [ None; (if n = "__ne__" then arg_ty TAny else arg_ty other) ])) (unit_index env (UMeth m)))) [ "__eq__"; "__ne__" ])
                (up (norm_cls c) @ List.tl (subtree c))) (classes x) in
          of_ a.ty b.ty @ of_ b.ty a.ty
        | _ -> [] in
      List.concat_map (fun x ->
          fold_expr (fun acc (e : expr) ->
              let acc = compared e @ acc in
              (* each callee, with what each argument is typed *)
              let callee = match[@warning "-4"] e.e with
                (* calls the slice translates: seen by inference itself where the caller is inside *)
                | Call (Func f, args, _) when outside_unit -> Some (UFunc f, List.map (fun (a : expr) -> a.ty) args)
                | Call (Generic (f, tys), args, _) when outside_unit && mono_copy f (List.map sub_ty tys) <> None ->
                  Some (UFunc (Option.get (mono_copy f (List.map sub_ty tys))), List.map (fun (a : expr) -> a.ty) args)
                | Call (Method m, args, _) when outside_unit -> Some (UMeth (norm_meth m [] args), List.map (fun (a : expr) -> a.ty) args)
                | Call (GenericMethod (m, tys), args, _) when outside_unit -> Some (UMeth (norm_meth m tys args), List.map (fun (a : expr) -> a.ty) args)
                | Call (Ctor (c, _), args, _) when outside_unit ->
                  let c = made_cls e c in
                  (match init_of c with
                   | Some m when unit_index env (UInit (m, heap_site)) <> None -> Some (UInit (m, heap_site), List.map (fun (a : expr) -> a.ty) args)
                   | _ -> Option.map (fun i -> (List.nth env.funcs i, e.ty :: List.map (fun (a : expr) -> a.ty) args)) (init_unit env c))
                (* calls no caller shows as one: an operator's method, `==` of a class with __eq__,
                   a function passed as a value (called as its Callable type says) *)
                | Operator (_, _, m, a, b) -> Some (UMeth m, [ a.ty; b.ty ])
                (* (where the slice has the value's kind, inference sees its calls) *)
                | FuncRef f when unit_index env (UVal (FRef f)) = None -> (match[@warning "-4"] e.ty with TFunc (ps, _) -> Some (UFunc f, ps) | _ -> None)
                | _ -> None in
              match callee with
              | Some (cu, tys) -> (
                match unit_index env cu with
                | Some i -> F.ECall (i, List.map arg_ty tys) :: acc
                | None -> acc)
              | None -> acc) [] x)
        (block_exprs (unit_body u))
      (* super().__init__(args): a call of the base's __init__ (inlined in the subclass's) *)
      @ (let acc = ref [] in
         List.iter (iter_stmt (fun (s : stmt) -> match[@warning "-4"] s.s with
             | BaseInit (bm, args, _) -> (
               match unit_index env (UInit (bm, heap_site)) with
               | Some i -> acc := F.ECall (i, List.map (fun (a : expr) -> arg_ty a.ty) args) :: !acc
               | None -> ())
             (* a field set outside the slice: a store inference sees as the compiler types it *)
             | SetField (o, c, f, x) when index_of ( == ) u inside = None -> (
               let c = recv_cls o c in
               match cls_index env c, field_index env c f with
               | ci, fi -> acc := F.EField (ci, fi, arg_ty x.ty) :: !acc
               | exception Outside _ -> ())
             | _ -> ())) (unit_body u);
         List.rev !acc)) all

let unit_module = function
  | UFunc f | UVal (FClo f | FRef f) -> f.fmod
  | UMeth m | UInit (m, _) -> m.mcls.cmod

let inference (p : program) : (unit_ * inferred) list =
  let { all; env; inside; fp } = slice ~opq:3 p in
  let sg = F.sigs fp in
  let given = given_calls env all inside in
  (* every function of the slice, its parameters, return type and locals left to inference
     where the source leaves them *)
  (* a cell made outside the slice, or set there: what the compiler types its local *)
  let given = given @ List.concat_map (fun (v : var) ->
      let owner = List.assoc_opt v.vid !cell_owner in
      if List.exists (fun u -> Some (unit_name u) = owner) inside then []
      else match ty env v.vty with
        | t -> [ F.EField (cell_index env v, 0, Some (F.of_ty t)) ]
        | exception Outside _ -> []) !cell_list in
  let infos = List.map2 (fun u (fn : F.func) ->
      ignore (unit_fn env u);
      let parts = List.fold_left (fun n s -> n + given_types_s s) 0 fn.fbody in
      let names = !last_names and written = annotated (unit_ast u) in
      let np = List.length fn.fparams in
      let pholes, rhole = sig_holes u fn in
      let given = given_union (unit_module u) in
      let pholes = List.map2 (fun h t -> h && not (given t)) pholes fn.fparams and rhole = rhole && not (given fn.fret) in
      let hole k = match List.assoc_opt (np + k) names with
        (* a module of dynamic code: a name without a hint there is an Any, never inferred *)
        | _ when Hashtbl.mem Semantic.Types.dynamic_mods (unit_module u) -> false
        | Some n -> if n = yields_name then rhole else n <> base_param && not (List.mem n written)
        | None -> true (* one the translation made *) in
      let pf = { F.pparams = List.map2 (fun h t -> if h then None else Some t) pholes fn.fparams;
                 pextra = List.mapi (fun k t -> if hole k then None else Some t) fn.fextra;
                 pret = (if rhole then None else Some fn.fret); pbody = fn.fbody } in
      (names, np, pholes, rhole, pf, parts)) inside fp.funcs in
  let pfs = List.map (fun (_, _, _, _, pf, _) -> pf) infos in
  (* the classes' fields left to inference: a field the compiler's inference writes a hint for
     (in a method of the class declaring it), and every cell's *)
  let hint_of (c : cls) (f : field) =
    let unit q = class_text c ^ String.sub q (String.length c.cname) (String.length q - String.length c.cname) in
    Option.map unit (match !Semantic.Infer.last with
    | Some r -> (
      match List.find_opt (fun (v : Semantic.Infer.var_fill) -> v.vtarget = "self." ^ f.fname && String.starts_with ~prefix:(c.cname ^ ".") v.vqual) r.vars with
      | Some v -> Some v.vqual
      (* in a function whose signature inference fills too: a hint of its form, at the
         statement that first sets the field *)
      | None ->
        List.find_map (fun (ff : Semantic.Infer.fn_fill) ->
            match ff.forms with
            | fm :: _ when String.starts_with ~prefix:(c.cname ^ ".") ff.qual
                           && List.exists (fun ((l : Syntax.Ast.loc), _) -> l.line = f.floc.line) fm.locals -> Some ff.qual
            | _ -> None) r.fns)
    | None -> None) in
  let rec owned (c : cls) = (match c.base with Some b -> owned b | None -> []) @ List.map (fun f -> (c, f)) c.fields in
  let nh = List.length env.classes and nf = List.length !fv_list in
  (* each hole: its class and field number, the unit a difference is told of, its name *)
  let holes = ref [] in
  let pcl = List.mapi (fun ci ftys ->
      if ci < nh then
        List.mapi (fun fi ((c, f), t) -> match hint_of c f with
            | Some q when not (given_union c.cmod t) -> holes := (ci, fi, q, "self." ^ f.fname) :: !holes; None
            | Some _ | None -> Some t) (List.combine (owned (List.nth env.classes ci)) ftys)
      else if ci < nh + nf then List.map Option.some ftys
      else begin
        let v = List.nth !cell_list (ci - nh - nf) in
        holes := (ci, 0, Option.value (List.assoc_opt v.vid !cell_owner) ~default:"", v.vname) :: !holes;
        [ None ]
      end) fp.classes in
  let holes_of = List.rev !holes in
  (* the unions of classes a type may be (Inference.v, hierarchy), smallest first: each class's
     with subclasses, and each kind of function value's (the kinds of its Callable type) *)
  let hier =
    List.filter_map (fun (c : cls) ->
        if c.subclasses = [] then None
        else try Some (Some (cls_index env c), List.map (fun d -> cls_index env d) (subtree c)) with Outside _ -> None) env.classes
    @ List.filter_map Fun.id (List.mapi (fun i (_, t) -> match fv_kinds env t with
        | [] | [ _ ] -> None
        | ks -> Some (Some (nh + i), ks)
        | exception Outside _ -> None) !fv_list)
    |> List.stable_sort (fun (_, a) (_, b) -> compare (List.length a) (List.length b)) in
  (* the class declaring each field of an object *)
  let decl = List.mapi (fun ci (c : cls) ->
      List.map (fun (d, _) -> Option.value (index_of ( == ) d env.classes) ~default:ci) (owned c)) env.classes in
  let solve given =
    let cl = F.infer_classes hier decl pcl given pfs in
    (cl, F.infer_program hier cl given pfs, F.call_sigs hier cl given pfs) in
  let (_, _, seen) as first = solve given in
  (* a function value no call inference sees is of (a key given to sorted()): called as its
     Callable type says *)
  let unseen = List.concat (List.mapi (fun i u -> match u with
      | UVal kind when List.exists has_param (fst (List.nth seen i)) -> (
        match[@warning "-4"] List.find_opt (fun (k, _) -> same_fv k kind) !fv_list with
        | Some (_, TFunc (ps, _)) -> (
          match List.map (fun t -> Some (F.of_ty (ty env t))) ps with
          | ps -> [ F.ECall (i, None :: ps) ]
          | exception Outside _ -> [])
        | _ -> [])
      (* an override no call inference sees: called as the method it overrides says *)
      | UMeth m when List.exists has_param (fst (List.nth seen i)) ->
        let rec above (c : cls) = Option.bind c.base (fun b -> match own_method b m.mname with Some bm -> Some bm | None -> above b) in
        (match above m.mcls with
         | Some bm when List.length bm.msig.params = List.length m.msig.params ->
           (match List.map (fun (p : param) -> Some (F.of_ty (ty env p.pty))) bm.msig.params with
            | ps -> [ F.ECall (i, None :: ps) ]
            | exception Outside _ -> [])
         | _ -> [])
      | UFunc _ | UMeth _ | UInit _ | UVal _ -> []) inside) in
  let cl', results, found = if unseen = [] then first else solve (given @ unseen) in
  let field_diff q = List.find_map (fun (ci, fi, q', n) ->
      if q' <> q then None
      else
        let a = List.nth (List.nth cl' ci) fi and b = List.nth (List.nth fp.classes ci) fi in
        if same_ty a b then None else Some (Printf.sprintf "%s: %s, the compiler's %s" n (ty_text env.classes a) (ty_text env.classes b))) holes_of in
  let field_holes q = List.length (List.filter (fun (_, _, q', _) -> q' = q) holes_of) in
  List.map (fun u ->
      match index_of ( == ) u inside with
      | None -> (u, Infer_outside (match unit_fn env u with _ -> "?" | exception Outside why -> why))
      | Some i when not (F.check_func fp.classes sg (List.nth fp.funcs i)) ->
        (* the compiler's own types rejected (what `check` says): nothing to compare *)
        (u, Infer_outside "rejected by the verified checker with its opaque parts")
      | Some i ->
        let fn = List.nth fp.funcs i and names, np, pholes, rhole, pf, parts = List.nth infos i in
        let pnames = match source_def u with Some fd -> List.map (fun (x : Syntax.Ast.arg) -> x.name) (source_params u fd) | None -> [] in
        let named k = match List.assoc_opt (np + k) names with Some n -> not (made_up n) | None -> false in
        let holes = List.length (List.filter Fun.id (List.mapi (fun k t -> t = None && named k) pf.pextra)) + List.length (List.filter Fun.id pholes) + (if rhole then 1 else 0) in
        let fps, fr = List.nth found i in
        (* a parameter no call constrains (one the slice leaves out as an opaque part), where the
           compiler's did *)
        let unconstrained = List.filter_map (fun ((h, n), (a, b)) -> if h && has_param a && not (has_param b) then Some (n, ty_text env.classes b) else None)
            (List.combine (List.combine pholes (List.filteri (fun k _ -> k < List.length pholes) (pnames @ List.map (fun _ -> "?") pholes)))
               (List.combine fps fn.fparams)) in
        if unconstrained <> [] then (u, Infer_failed (List.map (fun (n, t) -> (n, Unseen_param, t)) unconstrained))
        else
          match List.nth results i with
          (* nothing left to inference: the compiler's types, which the checker accepted *)
          | None when not (rhole || List.mem true pholes || List.mem None pf.pextra) && field_holes (unit_name u) = 0 -> (u, Infer_same (0, parts))
          | None ->
            let alone k = { F.eparams = fn.fparams; eret = fn.fret; ebody = fn.fbody;
                            eextra = List.mapi (fun j t -> if j = k then None else Some t) fn.fextra } in
            let culprits = List.filter_map (fun (k, o) ->
                if o = None && F.infer_check_func hier fp.classes sg (alone k) = None then Option.map (fun n -> (n, Local_hole, ty_text env.classes (List.nth fn.fextra k))) (List.assoc_opt (np + k) names) else None)
                (List.mapi (fun k o -> (k, o)) pf.pextra) in
            (u, Infer_failed culprits)
          | Some g ->
            let slot name a b = if same_ty a b then None
              else Some (Printf.sprintf "%s: %s, the compiler's %s" name (ty_text env.classes a) (ty_text env.classes b)) in
            let diff = List.find_map Fun.id
                (List.mapi (fun k (a, b) -> slot (match List.nth_opt pnames k with Some n -> n | None -> "a parameter") a b) (List.combine g.fparams fn.fparams)
                 @ [ slot "the return type" g.fret fn.fret ]
                 @ List.mapi (fun k (a, b) -> match List.assoc_opt (np + k) names with
                     | Some n when not (made_up n) -> slot n a b
                     | _ -> None) (List.combine g.fextra fn.fextra)) in
            let diff = match diff with Some d -> Some d | None -> field_diff (unit_name u) in
            match diff with
            | Some d -> (u, Infer_different d)
            | None when g.fbody <> fn.fbody && not (List.exists has_param (g.fparams @ [ g.fret ])) -> (u, Infer_different "a list literal's element type")
            | None -> (u, Infer_same (holes + field_holes (unit_name u), parts))) all

(* What the compiler's inference filled, by the definition it filled it in (its module, its
   name; "" the module's own variables): how many types, whatever became of them here *)
let fills () : ((string * string) * int) list =
  match !Semantic.Infer.last with
  | None -> []
  | Some r ->
    let each =
      List.map (fun (ff : Semantic.Infer.fn_fill) ->
          ((ff.fu.cname, ff.qual), match ff.forms with
            | fm :: _ -> List.length fm.params + (if fm.ret = None then 0 else 1) + List.length fm.locals
            | [] -> 0)) r.fns
      @ List.map (fun (v : Semantic.Infer.var_fill) -> ((v.vu.cname, v.vqual), 1)) r.vars in
    List.fold_left (fun acc (q, n) ->
        if n = 0 then acc
        else match List.assoc_opt q acc with
          | Some m -> (q, m + n) :: List.remove_assoc q acc
          | None -> (q, n) :: acc) [] each |> List.rev

(* The definition of a unit, as [fills] names it *)
let unit_fill_key u = match source_fill u with
  | Some ff -> (ff.fu.cname, ff.qual)
  | None -> (unit_module u, unit_qual u)

(* The definitions the compiler's inference filled that the verified inference does not type:
   those with a unit it does not type the same, and those with none (a class outside the
   slice, a module's variables). *)
let unverified_fills (vs : (unit_ * inferred) list) : ((string * string) * int) list =
  let keyed = List.map (fun (u, v) -> (unit_fill_key u, v)) vs in
  List.filter (fun (q, _) ->
      match List.filter (fun (q', _) -> q' = q) keyed with
      | [] -> true
      | l -> List.exists (fun (_, v) -> match v with Infer_same _ -> false | Infer_failed _ | Infer_different _ | Infer_outside _ -> true) l) (fills ())

let inference_report (p : program) : string list * bool =
  let vs = inference p in
  let line (u, v) = unit_name u ^ ": " ^ match v with
    | Infer_same (0, _) -> "nothing to infer"
    | Infer_same (n, k) ->
      Printf.sprintf "inferred the same (%d hole%s%s)" n (if n = 1 then "" else "s")
        (if k = 0 then "" else Printf.sprintf ", beside %d part%s typed by the compiler" k (if k = 1 then "" else "s"))
    | Infer_failed [] -> "not inferred (outside the verified inference)"
    | Infer_failed xs ->
      "not inferred (outside the verified inference: "
      ^ String.concat ", " (List.map (fun (n, c, _) -> match c with Local_hole -> n | Unseen_param -> n ^ " (no call seen)") xs) ^ ")"
    | Infer_different d -> "DIFFERENT: " ^ d
    | Infer_outside why -> "outside the slice (" ^ why ^ ")"  in
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  let summary = Printf.sprintf "formal inference: %d the same (%d with holes inferred, %d of them with no part typed by the compiler), %d not inferred, %d different, %d outside the slice"
      (n (function Infer_same _ -> true | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_same (k, _) -> k > 0 | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_same (k, o) -> k > 0 && o = 0 | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_failed _ -> true | (Infer_same _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_different _ -> true | (Infer_same _ | Infer_failed _ | Infer_outside _) -> false))
      (n (function Infer_outside _ -> true | (Infer_same _ | Infer_failed _ | Infer_different _) -> false)) in
  let bad = n (function Infer_different _ -> true | (Infer_same _ | Infer_failed _ | Infer_outside _) -> false) in
  let left = unverified_fills vs in
  let left_line ((m, q), k) = Printf.sprintf "left to the compiler's inference: %s (%d type%s)" (if q = "" then "the variables of module " ^ m else q) k (if k = 1 then "" else "s") in
  (List.map line vs @ List.map left_line left @ [ summary ], bad = 0)

(* The definition statement of a unit, as inference found it (where its errors point) *)
let def_loc u =
  match !Semantic.Infer.last with
  | Some r -> (
    match List.find_opt (fun (ff : Semantic.Infer.fn_fill) -> ff.qual = unit_qual u) r.fns with
    | Some ff -> ff.fstmt.sloc
    | None -> Syntax.Ast.no_loc)
  | None -> Syntax.Ast.no_loc

(* Where a name of [fd] is first given a value: its parameter, else its first assignment *)
let name_loc (fd : Syntax.Ast.funcdef) n =
  let params = fd.fargs.posonlyargs @ fd.fargs.args in
  match List.find_opt (fun (x : Syntax.Ast.arg) -> x.name = n) params with
  | Some x -> Some x.aloc
  | None ->
    let rec find (l : Syntax.Ast.stmt list) =
      List.find_map (fun (st : Syntax.Ast.stmt) -> match[@warning "-4"] st.s with
          | Assign (ts, _) when List.exists (fun (t : Syntax.Ast.expr) -> t.desc = Name n) ts -> Some st.sloc
          | AnnAssign ({ desc = Name m; _ }, _, _, _) | AugAssign ({ desc = Name m; _ }, _, _) when m = n -> Some st.sloc
          | For ({ desc = Name m; _ }, _, _, _) when m = n -> Some st.sloc
          | For (_, _, a, b) | While (_, a, b) | If (_, a, b) -> (match find a with Some l -> Some l | None -> find b)
          | With (_, a) -> find a
          | Try (a, hs, b, c) -> List.find_map find (a :: List.map (fun (h : Syntax.Ast.handler) -> h.hbody) hs @ [ b; c ])
          | _ -> None) l in
    find fd.body

(* snakehead-formal types: the types of what the source leaves unannotated, in each function of the
   slice, are the verified inference's (Inference.v, infer_program_sound), which must give them;
   the functions outside the slice keep the compiler's inference. An error where it gives none,
   in the compiler's words: which name, and the hint that settles it. Returns how many functions
   it typed and how many it left to the compiler's inference. *)
let verified_inference (p : program) : int * int =
  let vs = inference p in
  List.iter (fun (u, v) ->
      let at = def_loc u in
      match v with
      | Infer_same _ | Infer_outside _ -> ()
      | Infer_different d ->
        Syntax.Diag.error at "%s: the verified inference types it otherwise than the compiler's inference (%s): a bug of the compiler; write the hints" (unit_name u) d
      | Infer_failed [] ->
        (* the signature the compiler's inference wrote, as --report=types prints it *)
        let written = match !Semantic.Infer.last with
          | Some r ->
            let q = "def " ^ unit_qual u in
            let find l =
              let n = String.length l and m = String.length q in
              let rec go k = if k + m >= n then None else if String.sub l k m = q && (l.[k + m] = '(' || l.[k + m] = '[') then Some k else go (k + 1) in
              go 0 in
            List.find_map (fun l -> Option.map (fun k -> String.sub l k (String.length l - k)) (find l)) (Semantic.Infer.report r)
          | None -> None in
        Syntax.Diag.error at "%s: the verified inference finds no types for its unannotated names that the checker accepts; write their hints%s" (unit_name u)
          (match written with Some d -> " (the compiler's inference's: " ^ d ^ ")" | None -> "")
      | Infer_failed ((n, c, t) :: _) ->
        let loc = match source_def u with Some fd -> Option.value (name_loc (H1.Lower.back_def fd) n) ~default:at | None -> at in
        match c with
        | Unseen_param ->
          Syntax.Diag.error loc "parameter %s of %s: no call the verified inference sees gives it a type (its calls are through a function value, an operator or a generic function); write its hint (%s: %s, the compiler's inference's)" n (unit_name u) n t
        | Local_hole ->
          Syntax.Diag.error loc "%s in %s: the verified inference finds no type for it that the checker accepts; write its hint (%s: %s = ..., the compiler's inference's)" n (unit_name u) n t)
    vs;
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  (n (function Infer_same (k, _) -> k > 0 | Infer_failed _ | Infer_different _ | Infer_outside _ -> false),
   n (function Infer_outside _ -> true | Infer_same _ | Infer_failed _ | Infer_different _ -> false))
