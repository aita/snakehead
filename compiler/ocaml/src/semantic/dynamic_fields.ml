(* SPDX-License-Identifier: MIT *)
(* Dynamic code (Dynamic): the fields that a class of it gives its objects, and the functions and classes with the
   hints that they lack. *)

open Syntax
module A = Ast
open Dynamic_locals

(* The fields of self a target assigns (self.x, (self.x, y)). *)
let rec self_targets (t : A.expr) =
  match t.desc with
  | A.Attribute ({ desc = A.Name "self"; _ }, x) -> [ x ]
  | A.Tuple xs | A.List xs -> List.concat_map self_targets xs
  | A.Starred x -> self_targets x
  | _ -> []

(* The fields of self a block assigns, in order; with [~surely], only those every path through it
   assigns. *)
let rec assigned_fields ~surely (body : A.stmt list) =
  let block = assigned_fields ~surely in
  let both a b = if surely then List.filter (fun x -> List.mem x b) a else a @ b in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign (ts, _) -> List.concat_map self_targets ts
      | A.If (_, a, b) -> both (block a) (block b)
      | A.With (items, a) -> List.concat_map (fun (w : A.withitem) -> List.concat_map self_targets (Option.to_list w.optional_vars)) items @ block a
      | A.For (t, _, a, b) -> if surely then block b else self_targets t @ block a @ block b
      | A.While (_, a, b) -> if surely then block b else block a @ block b
      | A.Try (a, hs, b, c) ->
        List.fold_left (fun acc (h : A.handler) -> both acc (block h.hbody)) (block a @ block b) hs @ block c
      | A.Match (_, cases) -> if surely then [] else List.concat_map (fun (c : A.match_case) -> block c.mbody) cases
      | _ -> []) body

(* The orders in which the paths through a block may first assign the fields of self. [above]: and where they call the __init__ of a class above, which
   assigns that one's, by this name among them *)
let above_init = "<__init__>"
let rec field_orders ?(above = false) (body : A.stmt list) =
  let field_orders = field_orders ~above in
  let add seen x = if List.mem x seen then seen else seen @ [ x ] in
  let distinct xs = List.sort_uniq compare xs in
  let after a b = distinct (List.concat_map (fun x -> List.map (List.fold_left add x) b) a) in
  List.fold_left (fun acc (s : A.stmt) ->
      if List.length acc > 16 then acc else
      after acc (match s.s with
        | A.Assign (ts, _) -> [ List.concat_map self_targets ts ]
        | A.If (_, a, b) -> field_orders a @ field_orders b
        | A.With (items, a) -> after [ List.concat_map (fun (w : A.withitem) -> List.concat_map self_targets (Option.to_list w.optional_vars)) items ] (field_orders a)
        | A.For (t, _, a, b) -> after ([] :: after [ self_targets t ] (field_orders a)) (field_orders b)
        | A.While (_, a, b) -> after ([] :: field_orders a) (field_orders b)
        | A.Try (a, hs, b, c) ->
          let body = field_orders a in
          (* (a handler runs after any part of the body) *)
          let raised = [] :: List.concat_map (fun (h : A.handler) -> let h = field_orders h.hbody in h @ after body h) hs in
          after (after body (field_orders b) @ raised) (field_orders c)
        | A.Match (_, cases) -> [] :: List.concat_map (fun (c : A.match_case) -> field_orders c.mbody) cases
        | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "__init__"); _ }, _, _); _ } when above -> [ [ above_init ] ]
        | _ -> [ [] ])) [ [] ] body

(* The classes vars() refuses an object of, as the order in which its attributes were first set is not known: by
   name those whose __init__ has paths that set them in different orders; as "+C" those that give some objects an
   attribute, which comes before those of a class below. With each, the attributes it is for: those that an exception holds
   itself are none of vars()'s (Check_reflection.dyn_vars). Lifetime: one program (Front.load_program). *)
let unordered : (string, string list) Hashtbl.t = Hashtbl.create 4
let asks_vars = ref false   (* (whether the module at hand asks for the dict of an object's attributes) *)
let not_in_order_now : (string * string list) list ref = ref []   (* those of the module being loaded, the last first (Library_store) *)
let not_in_order n xs =
  not_in_order_now := (n, xs) :: !not_in_order_now;
  Hashtbl.replace unordered n (xs @ Option.value (Hashtbl.find_opt unordered n) ~default:[])

(* The fields __init__ sets, declared Any (those of [annotated] excepted): the first `self.x = v` of
   its own statements is `self.x: Any = v`; one that a statement's every path sets (an if's two
   branches), or that is set again later, is declared None before it; one set on some paths only is
   an attribute the object may not have, as in CPython (setattr(self, "x", v)), but an exception's
   ([may_lack] false), which is None there. One with the name of a method of the class ([methods]) is such an attribute too: a
   class has no field and method of one name. *)
let fields ~cname ~may_lack ~methods annotated (body : A.stmt list) =
  let seen = ref (methods @ annotated) in
  let self_attr loc x = A.mk (A.Attribute (A.mk (A.Name "self") loc, x)) loc in
  let declare loc x = seen := x :: !seen; { A.s = A.AnnAssign (self_attr loc x, any_ann loc, Some (none loc), false); sloc = loc } in
  let rec set_attrs lacked (s : A.stmt) =
    let block = List.concat_map (set_attrs lacked) in
    let lacks (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name "self"; _ }, x) -> List.mem x lacked | _ -> false in
    let one (s : A.stmt) = [ s ] in
    match s.s with
    (* self.x, y = v: a name for the value of self.x, which is set after it *)
    | A.Assign (ts, v) when (match ts with [ t ] -> not (lacks t) | _ -> true) && List.exists (fun x -> List.mem x lacked) (List.concat_map self_targets ts) ->
      let held = ref [] in
      let rec target (t : A.expr) = match t.desc with
        | _ when lacks t ->
          let n = Names.hidden (Printf.sprintf "attribute%d" (List.length !held)) in
          held := (t, n) :: !held;
          { t with desc = A.Name n }
        | A.Tuple xs -> { t with desc = A.Tuple (List.map target xs) }
        | A.List xs -> { t with desc = A.List (List.map target xs) }
        | A.Starred x -> { t with desc = A.Starred (target x) }
        | _ -> t in
      let ts = List.map target ts in
      { s with s = A.Assign (ts, v) }
      :: List.concat_map (fun ((t : A.expr), n) -> set_attrs lacked { s with s = A.Assign ([ t ], A.mk (A.Name n) t.loc) }) (List.rev !held)
    | _ -> one @@
    match s.s with
    | A.Assign ([ { desc = A.Attribute ({ desc = A.Name "self"; _ } as o, x); loc } ], v) when List.mem x lacked ->
      { s with s = A.Expr (A.mk (A.Call (A.mk (A.Name "setattr") loc, [ o; A.mk (A.Constant (A.Str x)) loc; v ], [])) loc) }
    | A.If (c, a, b) -> { s with s = A.If (c, block a, block b) }
    | A.For (t, it, a, b) -> { s with s = A.For (t, it, block a, block b) }
    | A.While (c, a, b) -> { s with s = A.While (c, block a, block b) }
    | A.With (items, a) -> { s with s = A.With (items, block a) }
    | A.Try (a, hs, b, c) -> { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) }
    | A.Match (e, cases) -> { s with s = A.Match (e, List.map (fun (c : A.match_case) -> { c with mbody = block c.mbody }) cases) }
    | _ -> s in
  let unseen xs = List.sort_uniq compare (List.filter (fun x -> not (List.mem x !seen)) xs) in
  let rec go = function
    | [] -> []
    | ({ A.s = A.Assign ([ ({ desc = A.Attribute ({ desc = A.Name "self"; _ }, x); _ } as t) ], v); _ } as s) :: rest when not (List.mem x !seen) ->
      seen := x :: !seen;
      let s = { s with A.s = A.AnnAssign (t, any_ann t.loc, Some v, false) } in
      s :: go rest
    | s :: rest ->
      let sure = unseen (assigned_fields ~surely:true [ s ]) in
      let later = assigned_fields ~surely:true rest in
      let some = List.filter (fun x -> not (List.mem x sure)) (unseen (assigned_fields ~surely:false [ s ])) in
      let again, lacked = List.partition (fun x -> not may_lack || List.mem x later) some in
      (* (those that one path assigns before the __init__ above runs and another after it: where the module asks for vars(), attributes too, which the
         object has in the order that it gets them; else a program that asks elsewhere is refused them) *)
      let moved =
        let rec before = function x :: rest when x <> above_init -> x :: before rest | _ -> [] in
        let firsts = List.map before (List.filter (List.mem above_init) (field_orders ~above:true [ s ])) in
        List.filter (fun x -> List.exists (List.mem x) firsts && not (List.for_all (List.mem x) firsts)) sure in
      if moved <> [] && not (may_lack && !asks_vars) then not_in_order cname moved;
      let sure, lacked = if may_lack && !asks_vars then (List.filter (fun x -> not (List.mem x moved)) sure, lacked @ moved) else (sure, lacked) in
      let sure = match List.sort_uniq compare (List.filter_map (fun order ->
          let mine = List.filter (fun x -> List.mem x sure || List.mem x lacked) order in
          if List.for_all (fun x -> List.mem x mine) sure then Some mine else None) (field_orders [ s ])) with
        | [ order ] -> List.filter (fun x -> List.mem x sure) order
        | orders ->
          let own = List.sort_uniq compare (List.map (List.filter (fun x -> List.mem x sure)) orders) in
          let rec late = function x :: rest -> if List.mem x lacked then List.exists (fun y -> List.mem y sure) rest || late rest else late rest | [] -> false in
          if List.length own <> 1 || List.exists late orders then not_in_order cname (sure @ lacked);
          (match own with [ order ] -> order | _ -> sure) in
      if again <> [] then not_in_order cname again;
      if lacked <> [] then not_in_order ("+" ^ cname) lacked;
      let decls = List.map (declare s.sloc) (sure @ again) in
      let s = if lacked = [] then [ s ] else set_attrs lacked s in
      decls @ s @ go rest in
  (if not may_lack then
     match List.find_opt (fun x -> List.mem x methods) (assigned_fields ~surely:false body) with
     | Some x -> Syntax.Diag.error (List.hd body).A.sloc "self.%s of an exception whose class has a method %s is not supported yet" x x
     | None -> ());
  go (if methods = [] then body else List.concat_map (set_attrs methods) body)

(* Whether a body returns a value or yields (not looking into nested functions and classes);
   with [~only_yield], whether it yields *)
let rec returns_value ?(only_yield = false) (body : A.stmt list) = List.exists (stmt_returns ~only_yield) body

and stmt_returns ~only_yield (s : A.stmt) =
  let returns_value = returns_value ~only_yield in
  let rec yields (e : A.expr) =
    match e.desc with
    | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> false
    | A.BinOp (a, _, b) -> yields a || yields b
    | A.Call (f, args, kws) -> List.exists yields (f :: args @ List.map (fun (k : A.keyword) -> k.value) kws)
    | A.NamedExpr (_, v) | A.UnaryOp (_, v) | A.Attribute (v, _) | A.Starred v -> yields v
    | A.Tuple xs | A.List xs | A.BoolOp (_, xs) -> List.exists yields xs
    | A.Compare (a, _, bs) -> List.exists yields (a :: bs)
    | A.IfExp (a, b, c) -> List.exists yields [ a; b; c ]
    | A.Subscript (a, b) -> yields a || yields b
    | _ -> false in
  match s.s with
  | A.Return (Some _) -> not only_yield
  | A.Expr e | A.Assign (_, e) | A.AugAssign (_, _, e) -> yields e
  | A.AnnAssign (_, _, Some e, _) -> yields e
  | A.For (_, it, a, b) -> yields it || returns_value a || returns_value b
  | A.While (c, a, b) -> yields c || returns_value a || returns_value b
  | A.If (c, a, b) -> yields c || returns_value a || returns_value b
  | A.With (_, a) -> returns_value a
  | A.Try (a, hs, b, c) -> returns_value a || List.exists (fun (h : A.handler) -> returns_value h.hbody) hs || returns_value b || returns_value c
  | A.Match (_, cases) -> List.exists (fun (c : A.match_case) -> returns_value c.mbody) cases
  | _ -> false

(* The methods that give None alone and that another class's overrides with one that gives a value (Decl.overrides
   finds them): by the module's path and the def's place. Their result is an Any, for what calls one may get the
   other's. [found]: whether this load found more, for which the program is loaded again. Lifetime: one program
   (Front.load_program). *)
let gives_more : (string * (int * int), unit) Hashtbl.t = Hashtbl.create 4
let found_more = ref false
let may_give_more path (at : A.loc) =
  let key = (path, Anys.at at) in
  if Hashtbl.mem gives_more key then false else (Hashtbl.replace gives_more key (); found_more := true; true)

(* The hidden parameter of a `*args` or `**kwargs` *)
let packed_name n = "_dyn_" ^ n

(* What the module binds at any depth, an enclosing function's names too, and whether it speaks of bytes at all (Typed_loops) *)
let module_binds : (string, unit) Hashtbl.t Lazy.t ref = ref (lazy (Hashtbl.create 1))
let speaks_of_bytes = ref false
let note_module (m : A.module_) =
  module_binds := lazy (
    let t = Hashtbl.create 64 in
    List.iter (Typed_loops.bound_names t) m.body;
    t);
  let found = ref false and nodes = ref 0 in
  let look (e : A.expr) = incr nodes; (match e.desc with
      | A.Name ("bytes" | "bytearray") | A.Constant (A.Bytes _) -> found := true
      | _ -> ()); e in
  if !Typed_loops.enabled then List.iter (fun s -> ignore (Ctxmgr.map_stmt look s)) m.body;
  Typed_loops.start_module !nodes;
  speaks_of_bytes := !found

let returns_none (last : A.stmt) = { A.s = A.Return (Some (none last.sloc)); sloc = last.sloc }

(* the fields whose types are inferred *)
let typed_fields body = List.filter (fun x -> not (is_any (Anys.Field x))) (assigned_fields ~surely:false body)

let rec func ~at ~is_method ?(cname = "") ?(looked_up = true) ?(may_lack = true) ?(methods = []) ~class_fields (f : A.funcdef) : A.funcdef =
  (* (a special method is called with whatever a dynamic operation meets; an operator's own, and an index's, keeps the type that the solver has for
     what it meets, which such a call converts to) *)
  let any n = local at n || (is_method && is_dunder f.fname && not (!Anys.flow_operand (Anys.Local (!path, Anys.at at, n)) f.fname)) in
  let ann (x : A.arg) = match x.annotation with
    | Some _ -> x
    | None when not (any x.name) && not (String.starts_with ~prefix:(packed_name "") x.name) -> x
    | None when is_method && f.fname = "__format__" -> { x with annotation = Some (A.mk (A.Name "str") x.aloc) }
    | None -> { x with annotation = Some (any_ann x.aloc) } in
  let a = f.fargs in
  let posonly, args =
    match (is_method, a.posonlyargs, a.args) with
    | true, self :: rest, args -> (self :: List.map ann rest, List.map ann args)
    | true, [], [ self; spec ] when f.fname = "__format__" && spec.annotation = None ->
      ([], [ self; { spec with annotation = Some (A.mk (A.Name "str") spec.aloc) } ])
    | true, [], self :: rest -> ([], self :: List.map ann rest)
    | _ -> (List.map ann a.posonlyargs, List.map ann a.args) in
  (* *args and **kwargs without annotations: Anys in the body, set from hidden parameters (a
     tuple[Any, ...] and a dict[str, Any]) *)
  let packed = List.filter (fun (x : A.arg) -> x.annotation = None && any x.name) (Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let hide (x : A.arg) = if List.memq x packed then { x with name = packed_name x.name } else x in
  let fargs = { a with posonlyargs = posonly; args; vararg = Option.map (fun x -> ann (hide x)) a.vararg;
                       kwonlyargs = List.map ann a.kwonlyargs; kwarg = Option.map (fun x -> ann (hide x)) a.kwarg } in
  let falls = ref [] in
  (* (at the REPL's prompt a later chunk's class may override any: a call looks a plain method up by its
     name, and the others give an Any for it) *)
  let more = (Hashtbl.mem gives_more (!path, Anys.at at) || (!Class_consts.open_ended && not looked_up && not (returns_value f.body)))
             && (match f.returns with None | Some { desc = A.Constant A.None_; _ } -> true | _ -> false) in
  let setter = is_method && List.exists (fun (d : A.expr) -> match d.desc with A.Attribute (_, "setter") -> true | _ -> false) f.decorators in
  let returns = match f.returns with
    | Some r when not more -> Some r
    | None when setter && not (returns_value f.body) -> Some (none { A.no_loc with line = 0 })   (* (Decl.declare_setter) *)
    | None when not more && not (is_any (Anys.Result (!path, Anys.at at)) || (is_method && dunder_ret f.fname <> None)) -> None
    | _ ->
      let loc = { A.no_loc with line = 0 } in
      (* (a generic function's hints are gone, those of its overloads too, whose bodies say nothing of the result) *)
      let of_overload = List.exists (fun (d : A.expr) -> match d.desc with A.Name "overload" | A.Attribute (_, "overload") -> true | _ -> false) f.decorators in
      let t = match (if is_method then dunder_ret f.fname else None) with
        | Some t -> t
        | None -> if more then "Any" else if returns_value ~only_yield:true f.body then "Generator" (* (any may be sent to, and delegated to) *) else if returns_value f.body || of_overload then "Any" else "None" in
      (* a path past the end of a function that returns values elsewhere returns None *)
      (match List.rev f.body with
       | [] | { A.s = A.Return _ | A.Raise _; _ } :: _ -> ()
       | last :: _ -> if t = "Any" then falls := [ returns_none last ]);
      Some (match t with
          | "None" -> none loc
          | "Iterator" -> A.mk (A.Subscript (A.mk (A.Name "Iterator") loc, any_ann loc)) loc   (* a generator *)
          | "Generator" -> A.mk (A.Subscript (A.mk (A.Name "Generator") loc, A.mk (A.Tuple [ any_ann loc; any_ann loc; any_ann loc ]) loc)) loc
          | t -> A.mk (A.Name t) loc) in
  (match List.rev f.body with
   (* (not one whose result has a type of its own, __str__'s: that it may reach its end is the error) *)
   | last :: _ when !falls = [] && f.returns = None && not (is_method && dunder_ret f.fname <> None) && Hashtbl.mem Anys.names (Anys.Ends (!path, Anys.at at)) -> falls := [ returns_none last ]
   | _ -> ());
  let params = List.map (fun (x : A.arg) -> x.name) (fargs.posonlyargs @ fargs.args @ fargs.kwonlyargs)
               @ List.map (fun (x : A.arg) -> x.name) (Option.to_list fargs.vararg @ Option.to_list fargs.kwarg) in
  let params = List.map (fun (x : A.arg) -> x.name) packed @ params in
  let f = { f with body = Typed_loops.body ~path:!path ~any:(fun n -> local at n || !Anys.flow_untyped (Anys.Local (!path, Anys.at at, n))) ~module_binds:!module_binds ~bytes:!speaks_of_bytes ~params f.body } in
  let early = List.filter (local at) (Syntax.Early_names.S.elements (Syntax.Early_names.of_function f)) in
  let declared = List.filter (local at) (to_declare ~params f.body) in
  let declared = declared @ List.filter (fun n -> not (List.mem n declared)) early in
  let body = loops (List.map (fun (x : A.arg) -> x.name) packed @ declared) (nested f.body) in
  let body = if is_method && f.fname = "__init__" then fields ~cname ~may_lack ~methods (class_fields @ typed_fields body) body else body in
  let decls = List.map (fun n ->
      let loc = match f.body with s :: _ -> s.sloc | [] -> A.no_loc in
      local_declaration loc n) declared in
  let unpacked = List.map (fun (x : A.arg) ->
      { A.s = A.AnnAssign (A.mk (A.Name x.name) x.aloc, any_ann x.aloc, Some (A.mk (A.Name (packed_name x.name)) x.aloc), true); sloc = x.aloc }) packed in
  (* (a body of `...` gives None, as one of pass) *)
  let body = if not more then body else
      List.map (fun (s : A.stmt) -> match s.s with A.Expr { desc = A.Constant A.Ellipsis; _ } -> { s with s = A.Pass } | _ -> s) body in
  { f with fargs; returns; body = unpacked @ decls @ body @ !falls }

(* the functions and classes inside a block *)
and nested (body : A.stmt list) = List.map nested_stmt body

and nested_stmt (s : A.stmt) =
  match s.s with
  | A.FunctionDef f -> { s with s = A.FunctionDef (func ~at:s.sloc ~is_method:false ~class_fields:[] f) }
  | A.ClassDef c -> { s with s = A.ClassDef (cls c) }
  | A.If (c, a, b) -> { s with s = A.If (c, nested a, nested b) }
  | A.For (t, it, a, b) -> { s with s = A.For (t, it, nested a, nested b) }
  | A.While (c, a, b) -> { s with s = A.While (c, nested a, nested b) }
  | A.With (items, a) -> { s with s = A.With (items, nested a) }
  | A.Try (a, hs, b, c) -> { s with s = A.Try (nested a, List.map (fun (h : A.handler) -> { h with hbody = nested h.hbody }) hs, nested b, nested c) }
  | _ -> s

and cls (c : A.classdef) : A.classdef =
  (* class C(object): object is every class's base *)
  let c = { c with bases = List.filter (fun (b : A.expr) -> b.desc <> A.Name "object") c.bases } in
  let annotated = List.concat_map (fun (s : A.stmt) ->
      match s.s with A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> [ n ] | _ -> []) c.cbody in
  let may_lack = not (List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name n | A.Attribute (_, n) ->
        List.exists (fun suffix -> String.ends_with ~suffix n) [ "Error"; "Exception"; "Warning"; "Exit"; "Interrupt"; "Iteration" ]
      | _ -> false) c.bases) in
  let methods = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef { fname; decorators; _ }
        when not (List.exists (fun (d : A.expr) -> match d.desc with A.Name ("property" | "cached_property") | A.Attribute _ -> true | _ -> false) decorators) ->
        Some fname
      | _ -> None) c.cbody in
  let cbody = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let static = List.exists (fun (d : A.expr) -> match d.desc with A.Name "staticmethod" -> true | _ -> false) f.decorators in
        let looked_up = is_dunder f.fname || not (List.exists (fun (d : A.expr) -> match d.desc with
            | A.Name ("property" | "staticmethod" | "classmethod") -> true | _ -> false) f.decorators) in
        { s with s = A.FunctionDef (func ~at:s.sloc ~methods ~is_method:(not static) ~cname:c.cname ~looked_up ~may_lack ~class_fields:annotated f) }
      | A.ClassDef k -> { s with s = A.ClassDef (cls k) }
      | _ -> s) c.cbody in
  { c with cbody }

(* Whether the module imports [name] from [modname] already. *)
let imports ~modname name (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some m, aliases, 0) when m = modname -> List.exists (fun (a : A.alias) -> a.aname = name && a.asname = None) aliases
      | _ -> false) body

(* Whether a function of the module (a method, a nested one) is a generator the rewrite
   annotates -> Iterator[Any] *)
let rec has_generator (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> (f.returns = None && returns_value ~only_yield:true f.body) || has_generator f.body
      | A.ClassDef c -> has_generator c.cbody
      | A.If (_, a, b) | A.While (_, a, b) | A.For (_, _, a, b) -> has_generator a || has_generator b
      | A.Try (a, hs, b, c) -> has_generator a || List.exists (fun (h : A.handler) -> has_generator h.hbody) hs || has_generator b || has_generator c
      | A.With (_, a) -> has_generator a
      | _ -> false) body

(* Whether a generator expression is anywhere in the module (Check_comprehensions.dyn_genexp annotates its generator
   -> Iterator[Any] too) *)
let has_genexp (m : A.module_) =
  let rec e (x : A.expr) = (match x.desc with A.GeneratorExp _ -> true | _ -> false) || List.exists e (Ast_walk.children x) in
  let rec s (x : A.stmt) =
    List.exists e (Ast_walk.stmt_exprs x)
    || (match x.s with
        | A.FunctionDef f -> List.exists s f.body
        | A.ClassDef c -> List.exists s c.cbody
        | _ -> List.exists (List.exists s) (Ast_walk.blocks x)) in
  List.exists s m.body

(* Where a class of dynamic code gives an attribute its value, which is a variable of the module by then: by the file, the class and
   the name (Decl.private_clashes) *)
let attr_places : (string * string * string, A.loc) Hashtbl.t = Hashtbl.create 16
(* ... and the value the body gives it, the attributes before it by the names of their variables *)
let attr_values : (string * string * string, A.expr) Hashtbl.t = Hashtbl.create 16
