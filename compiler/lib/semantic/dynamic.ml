(* SPDX-License-Identifier: MIT *)
(* Dynamic code (docs/design/microcontroller.md, 9.8). A module that says `# snakehead: dynamic`
   on a line of its own near its top, or the REPL's program, is rewritten before it is checked so
   that every name it leaves unannotated is an Any; the checker then lets an Any of such a module
   be used without narrowing, each use a dynamic operation (Hir.Dyn) that only the register VM
   runs. Annotated names keep their types and stay as checked as in any module.

   The rewrite:
   - a parameter without an annotation: `: Any` (a method's self excepted); a function without a
     return annotation: `-> Any`, or `-> None` for __init__ and the protocol's type for the
     dunders whose result Snakehead types (__str__, __repr__: str; __len__, __hash__: int;
     __bool__ and the comparisons: bool);
   - each local a function assigns (not a parameter, a global, a nonlocal, a name it annotates,
     a function, a class or an import): `x: Any = None` first thing in its body;
   - each global the module's top level assigns without an annotation: `x: Any = None` before the
     module's first statement that is not a docstring or an import;
   - a for loop's targets: a hidden name each, the variables assigned from them first thing in
     the body, so that a typed iterable (a range) still runs typed;
   - in a class's __init__, `self.x = v`, the first for each x the class does not annotate:
     `self.x: Any = v` (fields).
   A local read before it is assigned raises UnboundLocalError, as in CPython (local_declaration);
   a module variable read before it is assigned holds None, where CPython raises NameError. *)
open Syntax
module A = Ast

let marker = "# snakehead: dynamic"

(* Files that are dynamic code without the marker: the REPL's program (compiler/bin/repl.ml) *)
let forced : string list ref = ref []

(* SNAKEHEAD_DYNAMIC_WHY=1: why a marked module is taken with its names as Anys, on standard error *)
let why = ref (Sys.getenv_opt "SNAKEHEAD_DYNAMIC_WHY" <> None)

(* The variables such a file has beside those it assigns: the ones the REPL's earlier chunks
   assigned, whose statements are not in the program any more *)
let known : string list ref = ref []

(* The marker on a line of its own among the first ten. *)
let is_dynamic_source (src : string) =
  let rec scan n = function
    | [] -> false
    | _ when n >= 10 -> false
    | l :: rest -> String.trim l = marker || scan (n + 1) rest in
  scan 0 (String.split_on_char '\n' src)

let any_ann loc = A.mk (A.Name "Any") loc
let none loc = A.mk (A.Constant A.None_) loc

(* Which of the names without a hint are Anys: all of them, or the module's exceptions (Anys) *)
let path = ref ""
let is_any k = Anys.is !path k
let local (at : A.loc) n = is_any (Anys.Local (!path, Anys.at at, n))
let global n = is_any (Anys.Global (!path, n)) || String.starts_with ~prefix:"_dyncls_" n
(* a dunder method's parameters: an operation on Anys calls it, with anything *)
let is_dunder n = n <> "__init__" && String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

(* The names a target binds (x, a.b no, (x, y), [x, *y]). *)
let rec target_names (e : A.expr) =
  match e.desc with
  | A.Name n -> [ n ]
  | A.Tuple xs | A.List xs -> List.concat_map target_names xs
  | A.Starred x -> target_names x
  | _ -> []

(* The names an expression binds with `:=` outside comprehensions' own scopes (a walrus inside a
   comprehension binds in the function, as in Python). *)
let rec walrus_names (e : A.expr) =
  let sub = List.concat_map walrus_names in
  match e.desc with
  | A.NamedExpr (t, v) -> target_names t @ walrus_names v
  | A.Lambda _ -> []
  | A.BoolOp (_, xs) | A.List xs | A.Tuple xs | A.Set xs | A.JoinedStr xs -> sub xs
  | A.BinOp (a, _, b) -> sub [ a; b ]
  | A.UnaryOp (_, a) | A.Starred a | A.Await a | A.YieldFrom a | A.Attribute (a, _) -> walrus_names a
  | A.Yield a -> (match a with Some a -> walrus_names a | None -> [])
  | A.IfExp (a, b, c) -> sub [ a; b; c ]
  | A.Dict (ks, vs) -> sub (List.filter_map Fun.id ks @ vs)
  | A.ListComp (x, cs) | A.SetComp (x, cs) | A.GeneratorExp (x, cs) ->
    walrus_names x @ List.concat_map (fun (c : A.comprehension) -> sub (c.iter :: c.ifs)) cs
  | A.DictComp (k, v, cs) -> sub [ k; v ] @ List.concat_map (fun (c : A.comprehension) -> sub (c.iter :: c.ifs)) cs
  | A.Compare (a, _, bs) -> sub (a :: bs)
  | A.Call (f, args, kws) -> sub (f :: args @ List.map (fun (k : A.keyword) -> k.value) kws)
  | A.FormattedValue (a, _, s) -> walrus_names a @ (match s with Some s -> walrus_names s | None -> [])
  | A.Subscript (a, b) -> sub [ a; b ]
  | A.Slice (a, b, c) -> sub (List.filter_map Fun.id [ a; b; c ])
  | A.Constant _ | A.Name _ -> []

(* What a block assigns, what it annotates, and what it declares global or nonlocal or binds
   otherwise (def, class, import): not entering nested functions or classes. *)
type scan = { mutable assigned : string list; mutable kept : string list }

let rec scan_block (sc : scan) (body : A.stmt list) = List.iter (scan_stmt sc) body

and scan_stmt sc (s : A.stmt) =
  let assign ns = sc.assigned <- sc.assigned @ List.filter (fun n -> not (List.mem n sc.assigned)) ns in
  let keep ns = sc.kept <- ns @ sc.kept in
  let exprs es = List.iter (fun e -> assign (walrus_names e)) es in
  match s.s with
  | A.FunctionDef f -> keep [ f.fname ]
  | A.ClassDef c -> keep [ c.cname ]
  | A.Assign (ts, v) -> List.iter (fun t -> assign (target_names t)) ts; exprs [ v ]
  | A.AugAssign (t, _, v) -> assign (target_names t); exprs [ v ]
  | A.AnnAssign (t, _, v, _) -> keep (target_names t); exprs (Option.to_list v)
  | A.For (t, it, body, orelse) -> assign (target_names t); exprs [ it ]; scan_block sc body; scan_block sc orelse
  | A.While (c, body, orelse) -> exprs [ c ]; scan_block sc body; scan_block sc orelse
  | A.If (c, a, b) -> exprs [ c ]; scan_block sc a; scan_block sc b
  | A.With (items, body) ->
    List.iter (fun (w : A.withitem) ->
        exprs [ w.context_expr ];
        Option.iter (fun t -> assign (target_names t)) w.optional_vars) items;
    scan_block sc body
  | A.Try (body, handlers, orelse, final) ->
    scan_block sc body;
    (* an except clause's `as` name is the clause's own; one the function also assigns elsewhere is
       declared as any other, and unbound where the clause ends (Check.check_try); so is one that a
       clause inside this one binds again *)
    List.iter (fun (h : A.handler) ->
        Option.iter (fun n -> if Hashtbl.mem (Syntax.Ast_walk.handler_names h.hbody) n then assign [ n ]) h.hname;
        scan_block sc h.hbody) handlers;
    scan_block sc orelse;
    scan_block sc final
  | A.Import aliases ->
    keep (List.map (fun (a : A.alias) ->
        match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) aliases)
  | A.ImportFrom (_, aliases, _) -> keep (List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) aliases)
  | A.Global ns | A.Nonlocal ns -> keep ns
  | A.Match (subject, cases) ->
    exprs [ subject ];
    List.iter (fun (c : A.match_case) -> scan_block sc c.mbody) cases
  | A.Return e -> exprs (Option.to_list e)
  | A.Expr e -> exprs [ e ]
  | A.Raise (a, b) -> exprs (Option.to_list a @ Option.to_list b)
  | A.Assert (a, b) -> exprs (a :: Option.to_list b)
  | A.Delete _ | A.Pass | A.Break | A.Continue -> ()

(* The variables to declare as Any: assigned, and not kept otherwise. *)
let to_declare ~params body =
  let sc = { assigned = []; kept = params } in
  scan_block sc body;
  List.filter (fun n -> not (List.mem n sc.kept)) sc.assigned

let declaration loc n = { A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, Some (none loc), true); sloc = loc }

(* A local's: its value "unbound" (a word no Any is), so that a read before an assignment raises
   UnboundLocalError as in CPython: Defassign finds the reads that may come first, and the VM
   checks those *)
let unbound_name = "<unbound>"
let local_declaration loc n =
  { A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, Some (A.mk (A.Name unbound_name) loc), true); sloc = loc }

(* A for loop's targets through hidden names: `for x in it` is `for _dyn_x_L_C in it: x =
   _dyn_x_L_C; ...`, when x is one of [declared]. *)
let rec loops declared (body : A.stmt list) : A.stmt list = List.map (loop_stmt declared) body

and loop_stmt declared (s : A.stmt) : A.stmt =
  let sub = loops declared in
  match s.s with
  | A.For (t, it, body, orelse) ->
    let names = target_names t in
    let body = sub body and orelse = sub orelse in
    if not (List.exists (fun n -> List.mem n declared) names) then { s with s = A.For (t, it, body, orelse) }
    else begin
      let hidden n = Printf.sprintf "_dyn_%s_%d_%d" n s.sloc.line s.sloc.col in
      let rec rename (e : A.expr) =
        match e.desc with
        | A.Name n when List.mem n declared -> { e with desc = A.Name (hidden n) }
        | A.Tuple xs -> { e with desc = A.Tuple (List.map rename xs) }
        | A.List xs -> { e with desc = A.List (List.map rename xs) }
        | A.Starred x -> { e with desc = A.Starred (rename x) }
        | _ -> e in
      let sets = List.filter_map (fun n ->
          if List.mem n declared then
            Some { A.s = A.Assign ([ A.mk (A.Name n) t.loc ], A.mk (A.Name (hidden n)) t.loc); sloc = t.loc }
          else None) names in
      { s with s = A.For (rename t, it, sets @ body, orelse) }
    end
  | A.While (c, body, orelse) -> { s with s = A.While (c, sub body, sub orelse) }
  | A.If (c, a, b) -> { s with s = A.If (c, sub a, sub b) }
  | A.With (items, body) -> { s with s = A.With (items, sub body) }
  | A.Try (body, handlers, orelse, final) ->
    { s with s = A.Try (sub body, List.map (fun (h : A.handler) -> { h with hbody = sub h.hbody }) handlers, sub orelse, sub final) }
  | A.Match (subject, cases) -> { s with s = A.Match (subject, List.map (fun (c : A.match_case) -> { c with mbody = sub c.mbody }) cases) }
  | _ -> s

let dunder_ret = function
  | "__init__" | "__post_init__" | "__setattr__" | "__delattr__" | "__setitem__" | "__delitem__" -> Some "None"
  | "__str__" | "__repr__" | "__format__" -> Some "str"
  | "__len__" | "__hash__" | "__index__" | "__int__" -> Some "int"
  | "__bool__" | "__eq__" | "__ne__" | "__lt__" | "__le__" | "__gt__" | "__ge__" | "__contains__" -> Some "bool"
  | "__float__" -> Some "float"
  | _ -> None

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

(* The fields __init__ sets, declared Any (those of [annotated] excepted): the first `self.x = v` of
   its own statements is `self.x: Any = v`; one that a statement's every path sets (an if's two
   branches), or that is set again later, is declared None before it; one set on some paths only is
   an attribute the object may not have, as in CPython (setattr(self, "x", v)), but an exception's
   ([may_lack] false), which is None there. *)
let fields ~may_lack annotated (body : A.stmt list) =
  let seen = ref annotated in
  let self_attr loc x = A.mk (A.Attribute (A.mk (A.Name "self") loc, x)) loc in
  let declare loc x = seen := x :: !seen; { A.s = A.AnnAssign (self_attr loc x, any_ann loc, Some (none loc), false); sloc = loc } in
  let rec set_attrs lacked (s : A.stmt) =
    let block = List.map (set_attrs lacked) in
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
      let decls = List.map (declare s.sloc) (sure @ again) in
      let s = if lacked = [] then s else set_attrs lacked s in
      decls @ s :: go rest in
  go body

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

(* Whether a generator's body has a `return x`, or reads what is sent to it *)
let rec gives_value (body : A.stmt list) =
  let rec yields (e : A.expr) = match e.desc with
    | A.Yield _ | A.YieldFrom _ -> true
    | A.Lambda _ -> false
    | _ -> List.exists yields (Ast_walk.children e) in
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.Return (Some { desc = A.Constant A.None_; _ }) -> false
      | A.Return (Some _) -> true
      | A.Expr { desc = A.Yield _ | A.YieldFrom _; _ } -> false
      | A.FunctionDef _ | A.ClassDef _ -> false
      | _ when List.exists yields (Ast_walk.own_exprs s) -> true
      | _ -> List.exists gives_value (Ast_walk.blocks s)) body

(* The hidden parameter of a `*args` or `**kwargs` *)
let packed_name n = "_dyn_" ^ n

let rec func ~at ~is_method ?(may_lack = true) ~class_fields (f : A.funcdef) : A.funcdef =
  let any n = local at n || (is_method && is_dunder f.fname) in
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
  let returns = match f.returns with
    | Some r -> Some r
    | None when not (is_any (Anys.Result (!path, Anys.at at)) || (is_method && dunder_ret f.fname <> None)) -> None
    | None ->
      let loc = { A.no_loc with line = 0 } in
      let t = match (if is_method then dunder_ret f.fname else None) with
        | Some t -> t
        | None -> if returns_value ~only_yield:true f.body then (if gives_value f.body then "Generator" else "Iterator") else if returns_value f.body then "Any" else "None" in
      (* a path past the end of a function that returns values elsewhere returns None *)
      (match List.rev f.body with
       | [] | { A.s = A.Return _ | A.Raise _; _ } :: _ -> ()
       | last :: _ -> if t = "Any" then falls := [ { A.s = A.Return (Some (none last.sloc)); sloc = last.sloc } ]);
      Some (match t with
          | "None" -> none loc
          | "Iterator" -> A.mk (A.Subscript (A.mk (A.Name "Iterator") loc, any_ann loc)) loc   (* a generator *)
          | "Generator" -> A.mk (A.Subscript (A.mk (A.Name "Generator") loc, A.mk (A.Tuple [ any_ann loc; any_ann loc; any_ann loc ]) loc)) loc
          | t -> A.mk (A.Name t) loc) in
  let params = List.map (fun (x : A.arg) -> x.name) (fargs.posonlyargs @ fargs.args @ fargs.kwonlyargs)
               @ List.map (fun (x : A.arg) -> x.name) (Option.to_list fargs.vararg @ Option.to_list fargs.kwarg) in
  let params = List.map (fun (x : A.arg) -> x.name) packed @ params in
  let declared = List.filter (local at) (to_declare ~params f.body) in
  let body = loops (List.map (fun (x : A.arg) -> x.name) packed @ declared) (nested f.body) in
  let body = if is_method && f.fname = "__init__" then fields ~may_lack (class_fields @ typed_fields body) body else body in
  let decls = List.map (fun n ->
      let loc = match f.body with s :: _ -> s.sloc | [] -> A.no_loc in
      local_declaration loc n) declared in
  let unpacked = List.map (fun (x : A.arg) ->
      { A.s = A.AnnAssign (A.mk (A.Name x.name) x.aloc, any_ann x.aloc, Some (A.mk (A.Name (packed_name x.name)) x.aloc), true); sloc = x.aloc }) packed in
  { f with fargs; returns; body = unpacked @ decls @ body @ !falls }

(* the fields whose types are inferred *)
and typed_fields body = List.filter (fun x -> not (is_any (Anys.Field x))) (assigned_fields ~surely:false body)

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
  (* Base.__init__(self, ...) as super().__init__(...), where Base is the one base *)
  let base = match c.bases with [ { desc = A.Name b; _ } ] -> Some b | _ -> None in
  let rec base_init (s : A.stmt) =
    let block = List.map base_init in
    match s.s with
    | A.Expr ({ desc = A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ } as n, "__init__"); _ } as at, { desc = A.Name "self"; _ } :: args, kws); _ } as e)
      when Some b = base ->
      let super = { n with desc = A.Call ({ n with desc = A.Name "super" }, [], []) } in
      { s with s = A.Expr { e with desc = A.Call ({ at with desc = A.Attribute (super, "__init__") }, args, kws) } }
    | A.If (t, a, b) -> { s with s = A.If (t, block a, block b) }
    | _ -> s in
  let cbody = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let f = if f.fname = "__init__" then { f with body = List.map base_init f.body } else f in
        let static = List.exists (fun (d : A.expr) -> match d.desc with A.Name "staticmethod" -> true | _ -> false) f.decorators in
        { s with s = A.FunctionDef (func ~at:s.sloc ~is_method:(not static) ~may_lack ~class_fields:annotated f) }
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

(* Whether a generator expression is anywhere in the module (Check.dyn_genexp annotates its generator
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

(* The class attributes of a module's classes (class C: x = 1): module variables
   _dyncls_C__x, assigned after the class, which the VM finds by the object's class and its bases
   (dynamic.inc, class_attr), so that a subclass's own value is read. *)
let class_attr_global cls n = Printf.sprintf "_dyncls_%s__%s" cls n

(* An Enum's assignments are its members *)
let is_enum (c : A.classdef) =
  List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name n | A.Attribute (_, n) -> List.mem n [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ]
      | _ -> false) c.bases

let class_attrs (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when not (is_enum c) ->
        let attrs, rest = List.partition_map (fun (b : A.stmt) ->
            match b.s with
            (* (looked up as a method it would not be found, and the operation go on without it) *)
            | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Constant A.None_; _ })
              when String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n && n <> "__doc__" ->
              Syntax.Diag.error b.sloc "%s = None in a class (the operation taken away) is not supported yet" n
            | A.Assign ([ { desc = A.Name n; _ } ], v) -> Left (n, v, b.sloc)
            | _ -> Right b) c.cbody in
        if attrs = [] then [ s ]
        else
          let cbody = if rest = [] then [ { A.s = A.Pass; sloc = s.sloc } ] else rest in
          (* a value may read the attributes before it (b = a) *)
          let seen = ref [] in
          let attrs = List.map (fun (n, v, sloc) ->
              let v = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
                  | A.Name x when List.mem x !seen -> { e with desc = A.Name (class_attr_global c.cname x) }
                  | _ -> e) v in
              seen := n :: !seen;
              (n, v, sloc)) attrs in
          { s with s = A.ClassDef { c with cbody } }
          :: List.map (fun (n, v, sloc) -> { A.s = A.Assign ([ A.mk (A.Name (class_attr_global c.cname n)) sloc ], v); sloc }) attrs
      | _ -> [ s ]) body

let module_ ~path:p ?(known = []) (m : A.module_) : A.module_ =
  path := p;
  let m = { A.body = class_attrs m.body } in
  let declared = List.filter global (to_declare ~params:[] m.body) in
  let declared = known @ List.filter (fun n -> not (List.mem n known)) declared in
  let body = loops declared (nested m.body) in
  (* the declarations after the docstring and the imports at the top *)
  let rec split acc = function
    | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as s) :: rest when acc = [] -> split [ s ] rest
    | ({ A.s = A.Import _ | A.ImportFrom _; _ } as s) :: rest -> split (acc @ [ s ]) rest
    | rest -> (acc, rest) in
  let head, rest = split [] body in
  (* at line 0: the REPL compiles a chunk's lines only, and must not set a global again *)
  let loc = { (match rest with s :: _ -> s.sloc | [] -> A.no_loc) with line = 0; end_line = 0 } in
  let import modname name =
    if imports ~modname name m.body then [] else [ { A.s = A.ImportFrom (Some modname, [ { A.aname = name; asname = None; alias_loc = loc } ], 0); sloc = loc } ] in
  let import = import "typing" "Any" @ (if has_generator m.body || has_genexp m then import "collections.abc" "Iterator" @ import "collections.abc" "Generator" else [])
               @ (if has_genexp m then import "collections.abc" "Callable" else []) in
  { A.body = head @ import @ List.map (declaration loc) declared @ rest }

(* The dynamic operations (Hir.Dyn), numbered as snakehead::dyn::Op
   (runtime/include/snakehead/dynamic.hpp): keep the two in the same order. *)
let ops =
  List.mapi (fun i n -> (n, i))
    [ "add"; "sub"; "mul"; "matmul"; "truediv"; "floordiv"; "mod"; "pow"; "lshift"; "rshift"; "and"; "or"; "xor";
      "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "contains"; "notcontains"; "is"; "isnot";
      "neg"; "pos"; "invert"; "abs"; "truth"; "len"; "str"; "repr"; "int"; "float";
      "format"; "getattr"; "setattr"; "callmethod"; "call"; "getitem"; "setitem"; "aslist"; "boxlist"; "next"; "iter"; "getslice"; "setslice"; "delitem"; "delslice"; "unpack"; "builtin";
      "iadd"; "isub"; "imul"; "imatmul"; "itruediv"; "ifloordiv"; "imod"; "ipow"; "ilshift"; "irshift"; "iand"; "ior"; "ixor" ]

(* An augmented assignment's operation as a call in the syntax tree, <isub>(x, v), which the
   checker makes of `x[k] -= v` *)
(* an Any where an int or a float is expected (Check.overload_by_kind) *)
let to_int_name = "<int>"
let to_float_name = "<float>"

let inplace_name op = "<i" ^ op ^ ">"
let inplace_op n =
  if String.length n > 3 && String.starts_with ~prefix:"<i" n then Some (String.sub n 1 (String.length n - 2)) else None
