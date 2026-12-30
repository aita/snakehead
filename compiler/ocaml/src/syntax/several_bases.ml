(* SPDX-License-Identifier: MIT *)
(* Classes of dynamic code with several bases (docs/design/multiple-inheritance.md), as a chain of classes with one base each.

   The order of a class's ancestors is CPython's (C3). Its longest end that is the whole order of one of them is a chain that
   there is already: that class is the base. What stands before it is copied, each copy below the next:

       class A: ...                      class A: ...
       class B(A): ...                   class B(A): ...
       class C(A): ...                   class C(A): ...
       class D(B, C): ...                class B$101(C): ...     (B's body)
                                         class D(B$101): ...

   So super(), the fields and __init__ go by the order of the object's class with nothing more. A D is a B$101 and no B, so a question whether
   an object is a B asks for the copies too, and a hint that names B is left out. B as a value, where no such question can be seen, is
   refused. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

type known = { c : A.classdef; at : A.loc; bases : string list }

(* C3: the first head that stands in no tail, again and again. With none, the heads that are left *)
exception No_order of string list
let rec merge (ls : string list list) =
  match List.filter (( <> ) []) ls with
  | [] -> []
  | ls ->
    let free h = List.for_all (function _ :: t -> not (List.mem h t) | [] -> true) ls in
    let heads = List.map List.hd ls in
    (match List.find_opt free heads with
     | Some h -> h :: merge (List.map (function x :: t when x = h -> t | l -> l) ls)
     | None -> raise (No_order (List.fold_left (fun seen h -> if List.mem h seen then seen else seen @ [ h ]) [] heads)))

(* The classes with copies that other modules may read: by the module and the name, the copies' names there. A module is made ready before
   what it imports is loaded, so the program is loaded again when one more is met ([found], as Own_member's). Lifetime: one program *)
let exported : (string * string, string list) Hashtbl.t = Hashtbl.create 4
let found = ref false
exception Load_again
let export key names = if Hashtbl.find_opt exported key <> Some names then (Hashtbl.replace exported key names; found := true)

(* What has copies, and the copies' names; [of_module]: the module that a dotted name stands for. Lifetime: one module *)
type found = { classes : (string, known) Hashtbl.t; copies : (string, string list) Hashtbl.t; of_module : string -> string option }

let copies_of f n = Option.value (Hashtbl.find_opt f.copies n) ~default:[]

(* ... of a class that is a name or a module's attribute *)
let copies f (e : A.expr) : A.expr list = match e.desc with
  | A.Name n -> List.map (fun k -> { e with desc = A.Name k }) (copies_of f n)
  | A.Attribute (m, n) when Hashtbl.length exported > 0 ->
    (match Option.bind (W.dotted_name m) f.of_module with
     | Some md -> List.map (fun k -> { e with desc = A.Attribute (m, k) }) (Option.value (Hashtbl.find_opt exported (md, n)) ~default:[])
     | None -> [])
  | _ -> []

(* The questions about classes, [e] naming one or a tuple of them, with the copies *)
let rec asked f (e : A.expr) : A.expr =
  match e.desc with
  | A.Name _ | A.Attribute _ when copies f e <> [] -> { e with desc = A.Tuple (e :: copies f e) }
  | A.Tuple xs ->
    { e with desc = A.Tuple (List.concat_map (fun x -> match (asked f x).desc with A.Tuple ys when x.A.desc <> A.Tuple ys -> ys | _ -> [ x ]) xs) }
  | _ -> e

let any loc = A.mk (A.Name Decorate.any_name) loc

(* [inside]: the copy that a class's name stands for in what a class with copies above it holds (`B.__init__(self)`) *)
let rec expr f ~inside (e : A.expr) : A.expr =
  let go = expr f ~inside in
  let has n = copies_of f n <> [] in
  let of_module (e : A.expr) = match e.desc with A.Attribute _ -> copies f e <> [] | _ -> false in
  match e.desc with
  | A.Call (({ desc = A.Name (("isinstance" | "issubclass") as q); _ } as g), [ x; t ], []) ->
    let t' = asked f t in
    let x = match x.desc with A.Name _ | A.Attribute _ when q = "issubclass" && copies f x <> [] -> x | _ -> go x in
    { e with desc = A.Call (g, [ x; (if t' == t || t' = t then go t else t') ], []) }
  | A.Call ({ desc = A.Name n; _ } as g, args, kws) when has n ->
    { e with desc = A.Call (g, List.map go args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) kws) }
  | A.Call (({ desc = A.Attribute (({ desc = A.Name n; _ } as b), m); _ } as g), args, kws) when has n ->
    let own = match List.assoc_opt n inside with Some k when args <> [] -> { b with desc = A.Name k } | _ -> b in
    { e with desc = A.Call ({ g with desc = A.Attribute (own, m) }, List.map go args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) kws) }
  | A.Attribute ({ desc = A.Name n; _ }, _) when has n -> e
  | A.Call (g, args, kws) when of_module g ->
    { e with desc = A.Call (g, List.map go args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) kws) }
  | A.Attribute (g, _) when of_module g -> e
  | A.Compare (x, ([ (A.Is | A.IsNot | A.Eq | A.NotEq) ] as os), [ y ]) when copies f y <> [] -> { e with desc = A.Compare (go x, os, [ y ]) }
  | A.Name _ | A.Attribute _ when copies f e <> [] ->
    error e.loc "%s as a value is not supported yet: it is one of several bases of a class (docs/design/multiple-inheritance.md)"
      (Made.written_name (Option.value (W.dotted_name e) ~default:"a class"))
  | _ -> children go e

(* [e] with [go] of each expression right below it *)
and children go (e : A.expr) : A.expr =
  let l = List.map go and o = Option.map go in
  let comps = List.map (fun (c : A.comprehension) -> { A.target = go c.target; iter = go c.iter; ifs = List.map go c.ifs }) in
  let desc = match e.desc with
    | A.BoolOp (op, xs) -> A.BoolOp (op, l xs)
    | A.NamedExpr (t, v) -> A.NamedExpr (t, go v)
    | A.BinOp (a, op, b) -> A.BinOp (go a, op, go b)
    | A.UnaryOp (op, a) -> A.UnaryOp (op, go a)
    | A.Lambda (a, b) -> A.Lambda ({ a with defaults = l a.defaults; kw_defaults = List.map o a.kw_defaults }, go b)
    | A.IfExp (a, b, c) -> A.IfExp (go a, go b, go c)
    | A.Dict (ks, vs) -> A.Dict (List.map o ks, l vs)
    | A.Set xs -> A.Set (l xs)
    | A.ListComp (x, cs) -> A.ListComp (go x, comps cs)
    | A.SetComp (x, cs) -> A.SetComp (go x, comps cs)
    | A.DictComp (k, v, cs) -> A.DictComp (go k, go v, comps cs)
    | A.GeneratorExp (x, cs) -> A.GeneratorExp (go x, comps cs)
    | A.Yield v -> A.Yield (o v)
    | A.YieldFrom v -> A.YieldFrom (go v)
    | A.Await v -> A.Await (go v)
    | A.Compare (a, os, bs) -> A.Compare (go a, os, l bs)
    | A.Call (g, args, kws) -> A.Call (go g, l args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) kws)
    | A.FormattedValue (v, c, s) -> A.FormattedValue (go v, c, o s)
    | A.JoinedStr xs -> A.JoinedStr (l xs)
    | A.Constant _ | A.Name _ -> e.desc
    | A.Attribute (a, n) -> A.Attribute (go a, n)
    | A.Subscript (a, b) -> A.Subscript (go a, go b)
    | A.Starred a -> A.Starred (go a)
    | A.List xs -> A.List (l xs)
    | A.Tuple xs -> A.Tuple (l xs)
    | A.Slice (a, b, c) -> A.Slice (o a, o b, o c) in
  { e with desc }

let names_copied f (h : A.expr) =
  W.exists_expr (fun e -> match e.desc with
      | A.Name _ | A.Attribute _ -> copies f e <> []
      | A.Constant (A.Str s) -> Hashtbl.fold (fun n _ found -> found || W.mentions_word n s) f.copies false
      | _ -> false) h

let rec pattern f (p : A.pattern) : A.pattern =
  let q = pattern f in
  match p.p with
  | A.MatchClass (c, ps, ks, kps) ->
    let one c = { p with p = A.MatchClass (c, List.map q ps, ks, List.map q kps) } in
    (match copies f c with [] -> one c | more -> { p with p = A.MatchOr (List.map one (c :: more)) })
  | A.MatchSequence ps -> { p with p = A.MatchSequence (List.map q ps) }
  | A.MatchMapping (ks, ps, r) -> { p with p = A.MatchMapping (ks, List.map q ps, r) }
  | A.MatchAs (x, n) -> { p with p = A.MatchAs (Option.map q x, n) }
  | A.MatchOr ps -> { p with p = A.MatchOr (List.map q ps) }
  | _ -> p

let stored f (t : A.expr) = match t.desc with
  | A.Attribute (c, x) when copies f c <> [] ->
    let n = Made.written_name (Option.value (W.dotted_name c) ~default:"a class") in
    error t.loc "setting %s.%s is not supported yet: %s is one of several bases of a class (docs/design/multiple-inheritance.md)" n x n
  | _ -> ()

let rec stmt f ~inside (s : A.stmt) : A.stmt =
  let x = expr f ~inside in
  let o = Option.map x and b = List.map (stmt f ~inside) in
  let hint = Option.map (fun (h : A.expr) -> if names_copied f h then any h.loc else h) in
  let d = match s.s with
    | A.FunctionDef g ->
      let arg (a : A.arg) = { a with annotation = hint a.annotation } in
      let a = g.fargs in
      A.FunctionDef { g with body = b g.body; decorators = List.map x g.decorators; returns = hint g.returns;
                             fargs = { posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                       kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg;
                                       defaults = List.map x a.defaults; kw_defaults = List.map o a.kw_defaults } }
    | A.ClassDef c -> A.ClassDef { c with cbody = b c.cbody }
    | A.Return v -> A.Return (o v)
    | A.Delete ts -> List.iter (stored f) ts; A.Delete (List.map x ts)
    | A.Assign (ts, v) -> List.iter (stored f) ts; A.Assign (List.map x ts, x v)
    | A.AugAssign (t, op, v) -> stored f t; A.AugAssign (x t, op, x v)
    | A.AnnAssign (t, a, v, simple) -> stored f t; A.AnnAssign (t, Option.get (hint (Some a)), o v, simple)
    | A.For (t, it, body, orelse) -> A.For (x t, x it, b body, b orelse)
    | A.While (c, body, orelse) -> A.While (x c, b body, b orelse)
    | A.If (c, body, orelse) -> A.If (x c, b body, b orelse)
    | A.With (items, body) -> A.With (List.map (fun (w : A.withitem) -> { w with context_expr = x w.context_expr }) items, b body)
    | A.Raise (e, c) -> 
      let raised = function Some { A.desc = A.Name _; _ } as e -> e | e -> o e in   (* (`raise B`: a new B) *)
      A.Raise (raised e, raised c)
    | A.Try (body, hs, orelse, final) ->
      A.Try (b body, List.map (fun (h : A.handler) -> { h with htype = Option.map (asked f) h.htype; hbody = b h.hbody }) hs, b orelse, b final)
    | A.Assert (c, m) -> A.Assert (x c, o m)
    | A.Expr e -> A.Expr (x e)
    | A.Match (v, cases) ->
      A.Match (x v, List.map (fun (c : A.match_case) -> { A.pattern = pattern f c.pattern; guard = o c.guard; mbody = b c.mbody }) cases)
    | (A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue) as d -> d in
  { s with s = d }

(* What `super().m` finds in no class above, in a class that is only complete below another: CPython's AttributeError when it runs *)
let no_super = "$no_super"
let no_super_def loc =
  let e d = A.mk d loc in
  let arg = { A.name = "name"; annotation = Some (e (A.Name "str")); aloc = loc } in
  let str t = e (A.Constant (A.Str t)) in
  let text = e (A.BinOp (e (A.BinOp (str "'super' object has no attribute '", A.Add, e (A.Name "name"))), A.Add, str "'")) in
  { A.sloc = loc; s = A.FunctionDef { fname = no_super; decorators = []; returns = None; type_params = []; is_async = false;
      fargs = { posonlyargs = []; args = [ arg ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
      body = [ { A.sloc = loc; s = A.Raise (Some (e (A.Call (e (A.Name "AttributeError"), [ text ], []))), None) } ] } }

let objects_own = [ "__init__"; "__new__"; "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__"; "__hash__"; "__repr__"; "__str__"; "__format__";
                    "__getattribute__"; "__setattr__"; "__delattr__"; "__dir__"; "__reduce__"; "__reduce_ex__"; "__sizeof__"; "__init_subclass__"; "__class__" ]

(* A class's body with the calls of super() that [there] finds nothing for replaced *)
let without_super ~there ~used (body : A.stmt list) =
  let rec x (e : A.expr) : A.expr = match e.desc with
    | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, m); _ }, _, _) when not (there m) ->
      used := true;
      { e with desc = A.Call ({ e with desc = A.Name no_super }, [ { e with desc = A.Constant (A.Str m) } ], []) }
    | _ -> children x e in
  let rec st (s : A.stmt) = W.map_blocks (List.map st) (own x s)
  and own x (s : A.stmt) : A.stmt = match s.s with
    | A.Return v -> { s with s = A.Return (Option.map x v) }
    | A.Assign (ts, v) -> { s with s = A.Assign (ts, x v) }
    | A.AugAssign (t, op, v) -> { s with s = A.AugAssign (t, op, x v) }
    | A.AnnAssign (t, a, v, simple) -> { s with s = A.AnnAssign (t, a, Option.map x v, simple) }
    | A.Expr e -> { s with s = A.Expr (x e) }
    | A.For (t, it, a, b) -> { s with s = A.For (t, x it, a, b) }
    | A.While (c, a, b) -> { s with s = A.While (x c, a, b) }
    | A.If (c, a, b) -> { s with s = A.If (x c, a, b) }
    | A.With (items, b) -> { s with s = A.With (List.map (fun (w : A.withitem) -> { w with context_expr = x w.context_expr }) items, b) }
    | A.Assert (c, m) -> { s with s = A.Assert (x c, Option.map x m) }
    | _ -> s in
  List.map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map st f.body } } | _ -> s) body

let enums = [ "Enum"; "IntEnum"; "StrEnum"; "ReprEnum"; "Flag"; "IntFlag" ]

let is_protocol (c : A.classdef) = List.exists (fun (b : A.expr) -> match b.desc with
    | A.Name "Protocol" | A.Subscript ({ desc = A.Name "Protocol"; _ }, _) -> true
    | _ -> false) c.bases

let base_name (b : A.expr) = match b.desc with A.Name n -> Some n | _ -> None

(* `class S(str, Enum)`: the enum's own passes make one class of the two, whatever names the imports give them *)
let is_enum of_module (b : A.expr) = match b.desc with
  | A.Name n -> List.mem (of_module n) (List.map (fun e -> Some ("enum." ^ e)) enums)
  | A.Attribute ({ desc = A.Name m; _ }, e) -> of_module m = Some "enum" && List.mem e enums
  | _ -> false

(* The imports of classes with copies, each with the copies too, and what the module's names for modules stand for *)
let imports ~absolute ~md f of_modules (body : A.stmt list) =
  let rec stmt (s : A.stmt) : A.stmt = match s.s with
    | A.Import als ->
      List.iter (fun (a : A.alias) -> Hashtbl.replace of_modules (Option.value a.asname ~default:a.aname) a.aname) als; s
    | A.ImportFrom (m, als, level) ->
      (match absolute m level with
       | None -> s
       | Some from ->
         let more = List.concat_map (fun (a : A.alias) ->
             let own = Option.value a.asname ~default:a.aname in
             Hashtbl.replace of_modules own (from ^ "." ^ a.aname);
             if a.aname = "*" then
               Hashtbl.iter (fun (m, n) _ ->
                   if m = from then error s.sloc "import * of %s is not supported yet: its %s is one of several bases of a class" from (Made.written_name n)) exported;
             match Hashtbl.find_opt exported (from, a.aname) with
             | None -> []
             | Some ks ->
               let names = List.mapi (fun i _ -> Printf.sprintf "%s$%d" own (101 + i)) ks in
               List.iter (fun n -> Hashtbl.replace Diag.shown_names n own) names;
               Hashtbl.replace f.copies own names;
               export (md, own) names;
               List.map2 (fun k n -> { a with A.aname = k; asname = (if k = n then None else Some n) }) ks names) als in
         if more = [] then s else { s with s = A.ImportFrom (m, als @ more, level) })
    | _ -> W.map_blocks (List.map stmt) s in
  List.map stmt body

let module_ ~md ~absolute (m : A.module_) : A.module_ =
  let several = List.exists (fun (s : A.stmt) -> match s.s with A.ClassDef c -> List.length c.bases > 1 | _ -> false) m.body in
  if not several && Hashtbl.length exported = 0 then m
  else begin
    let of_modules = Hashtbl.create 16 in
    let f = { classes = Hashtbl.create 32; copies = Hashtbl.create 8; of_module = Hashtbl.find_opt of_modules } in
    let m = { A.body = imports ~absolute ~md f of_modules m.body } in
    let find n = Hashtbl.find_opt f.classes n in
    (* the bases that count: no object, nor a Protocol, whose methods have no bodies *)
    let counted (c : A.classdef) = List.filter (fun b -> match base_name b with
        | Some "object" -> false
        | Some n -> (match find n with Some k -> not (is_protocol k.c) | None -> true)
        | None -> true) c.bases in
    let rec order n = match find n with
      | None -> [ n ]
      | Some k -> n :: merge (List.map order k.bases @ [ k.bases ]) in
    let insides : (string, (string * string) list) Hashtbl.t = Hashtbl.create 8 in
    let chain (s : A.stmt) (c : A.classdef) =
      let bases = counted c in
      let left = List.filter (fun b -> not (List.memq b bases)) c.bases in
      let left = List.filter (fun b -> base_name b <> Some "object") left in
      let name (b : A.expr) = match base_name b with
        | Some n -> n
        | None when (match b.desc with A.Attribute _ -> true | _ -> false) ->
          error b.loc "a class of another module by its module's name, as one of several bases, is not supported yet (docs/design/multiple-inheritance.md)"
        | None -> error b.loc "a base with type arguments beside another base is not supported yet (docs/design/multiple-inheritance.md)" in
      Hashtbl.replace f.classes c.cname { c; at = s.sloc; bases = List.filter_map base_name bases };
      if List.length bases < 2 then [ s ]
      else if c.keywords <> [] then [ s ]
      else if List.for_all (fun b -> base_name b = None || Option.bind (base_name b) find = None) bases && List.exists (is_enum f.of_module) bases then [ s ]
      else begin
        List.iter (fun b -> ignore (name b)) bases;
        let line = match order c.cname with
          | line -> List.tl line
          | exception No_order names ->
            error s.sloc "Cannot create a consistent method resolution order (MRO) for bases %s (CPython: TypeError)" (String.concat ", " (List.map Made.written_name names)) in
        (* the class whose own order is the longest end of it, and what is before that *)
        let rec split before = function
          | [] -> (List.rev before, None)
          | (n :: rest) as l -> if order n = l then (List.rev before, Some n) else split (n :: before) rest in
        let before, last = split [] line in
        List.iter (fun n -> match find n with
            | None ->
              let b = List.find_opt (fun b -> base_name b = Some n) bases in
              error (match b with Some b -> b.loc | None -> s.sloc)
                "%s is of another module, and not the last of several bases: not supported yet (docs/design/multiple-inheritance.md)" (Made.written_name n)
            | Some k ->
              let is_plain (d : A.expr) = match d.desc with
                | A.Name ("dataclass" | "final" | "total_ordering") | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true
                | _ -> false in
              (match List.find_opt (fun d -> not (is_plain d)) k.c.cdecorators with
               | Some d -> error d.loc "a decorator on %s, one of several bases of a class, is not supported yet" (Made.written_name n)
               | None -> ());
              if k.c.ctype_params <> [] then error k.at "the generic class %s as one of several bases is not supported yet" (Made.written_name n);
              if List.exists (fun (t : A.stmt) -> W.def_name t = Some "__init_subclass__") k.c.cbody then
                error k.at "__init_subclass__ in one of several bases is not supported yet") before;
        let made = List.map (fun n ->
            let ks = copies_of f n in
            let k = 101 + List.length ks in
            let full = Printf.sprintf "%s$%d" n k in
            if k >= A.first_constant_copy then error s.sloc "%s is one of several bases of too many classes" (Made.written_name n);
            Hashtbl.replace f.copies n (ks @ [ full ]);
            Hashtbl.replace Diag.shown_names full n;
            (n, full, k)) before in
        let own = List.map (fun (n, full, _) -> (n, full)) made in
        Hashtbl.replace insides c.cname own;
        let base n = A.mk (A.Name n) s.sloc in
        let rec copy = function
          | [] -> []
          | (n, full, k) :: rest ->
            let below = match rest with (_, x, _) :: _ -> [ base x ] | [] -> List.map base (Option.to_list last) in
            let was = Option.get (find n) in
            Hashtbl.replace insides full own;
            (* a value made when the class is, a list or a call, is the one that the class has *)
            let cbody = List.map (fun (t : A.stmt) -> match t.s with
                | A.Assign ([ { desc = A.Name x; _ } ], ({ desc = A.List _ | A.Dict _ | A.Set _ | A.Call _ | A.ListComp _ | A.DictComp _ | A.SetComp _ | A.Name _ | A.Attribute _; _ } as v))
                  when not (List.exists (fun (d : A.expr) -> match d.desc with A.Name "dataclass" | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true | _ -> false) was.c.cdecorators) ->
                  { t with s = A.Assign ([ A.mk (A.Name x) v.loc ], { v with desc = A.Attribute ({ v with desc = A.Name n }, x) }) }
                | _ -> t) was.c.cbody in
            let cbody = Decorate.copy_body k cbody in
            copy rest @ [ { A.sloc = A.copied (101 + List.length rest) s.sloc; s = A.ClassDef { was.c with cname = full; bases = below; cbody } } ] in
        let first = match made with (_, full, _) :: _ -> full | [] -> Option.get last in
        copy made @ [ { s with s = A.ClassDef { c with bases = base first :: left } } ]
      end in
    let body = List.concat_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> chain s c | _ -> [ s ]) m.body in
    if Hashtbl.length f.copies = 0 && Hashtbl.length exported = 0 then { A.body = body }
    else
      let () = Hashtbl.iter (fun n ks -> if Hashtbl.mem f.classes n then export (md, n) ks) f.copies in
      let used = ref false in
      let body = List.map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c when copies_of f c.cname <> [] ->
            let above = List.tl (order c.cname) in
            let binds m (k : known) = List.exists (fun (t : A.stmt) -> W.def_name t = Some m || Hashtbl.mem (W.assigned_names [ t ]) m) k.c.cbody in
            let there m = List.mem m objects_own || List.exists (fun n -> match find n with None -> true | Some k -> binds m k) above in
            { s with s = A.ClassDef { c with cbody = without_super ~there ~used c.cbody } }
          | _ -> s) body in
      let first = match body with s :: _ -> s.sloc | [] -> A.no_loc in
      let body = if !used then no_super_def (A.copied 100 first) :: body else body in
      { A.body = List.map (fun (s : A.stmt) ->
            let inside = match s.s with A.ClassDef c -> Option.value (Hashtbl.find_opt insides c.cname) ~default:[] | _ -> [] in
            stmt f ~inside s) body }
  end
