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
   an object is a B asks for the copies too, and a hint that names B is left out. For B as a value, whose questions the runtime answers, it is told
   of each copy (the statement after it, [noted]). A copy's class attributes are always B's: what sets one of B sets the copies' too. *)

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
(* ... and the names of unions with one of them (`T = A | int`) *)
let unions : (string * string, unit) Hashtbl.t = Hashtbl.create 4
let found = ref false
exception Load_again
let export key names = if Hashtbl.find_opt exported key <> Some names then (Hashtbl.replace exported key names; found := true)
let export_union key = if not (Hashtbl.mem unions key) then (Hashtbl.replace unions key (); found := true)

(* What has copies, and the copies' names; [of_module]: the module that a dotted name stands for. Lifetime: one module *)
type found = { classes : (string, known) Hashtbl.t; copies : (string, string list) Hashtbl.t; of_module : string -> string option;
               own_unions : (string, A.expr) Hashtbl.t;   (* the module's own of [unions] *)
               hints : bool;   (* whether the hints that name a copied class stay: typed code's, where another class's object is an error *)
               of_class : string -> string -> bool }   (* whether a class's method of the name is a classmethod or a staticmethod *)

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
  | A.Name n when Hashtbl.mem f.own_unions n -> asked f { (Hashtbl.find f.own_unions n) with loc = e.loc }
  | A.Name _ | A.Attribute _ when Hashtbl.length unions > 0
                                  && (match Option.bind (match e.desc with A.Attribute (m, n) -> Option.map (fun m -> (m, n)) (W.dotted_name m) | _ -> None)
                                              (fun (m, n) -> Option.map (fun m -> (m, n)) (f.of_module m)) with
                                      | Some key -> Hashtbl.mem unions key
                                      | None -> (match e.desc with
                                          | A.Name n -> (match f.of_module n with
                                              | Some whole -> (match String.rindex_opt whole '.' with
                                                  | Some i -> Hashtbl.mem unions (String.sub whole 0 i, String.sub whole (i + 1) (String.length whole - i - 1))
                                                  | None -> false)
                                              | None -> false)
                                          | _ -> false)) ->
    error e.loc "this question of a union of another module is not supported yet: it names one of several bases of a class (write the classes out)"
  | A.BinOp (a, A.BitOr, b) ->   (* (`A | int`) *)
    let a' = asked f a and b' = asked f b in
    if a' == a && b' == b then e else { e with desc = A.Tuple [ a'; b' ] }
  | A.Tuple xs ->
    { e with desc = A.Tuple (List.concat_map (fun x -> match (asked f x).desc with A.Tuple ys when x.A.desc <> A.Tuple ys -> ys | _ -> [ x ]) xs) }
  | _ -> e

(* What the statement after a copy calls (Semantic.Names.copied) *)
let noted = "copy of a class of dynamic code"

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
    let own = match List.assoc_opt n inside with Some k when args <> [] && not (f.of_class n m) -> { b with desc = A.Name k } | _ -> b in
    { e with desc = A.Call ({ g with desc = A.Attribute (own, m) }, List.map go args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) kws) }
  | A.Attribute ({ desc = A.Name n; _ }, _) when has n -> e
  | A.Call (g, args, kws) when of_module g ->
    { e with desc = A.Call (g, List.map go args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) kws) }
  | A.Attribute (g, _) when of_module g -> e
  | A.Compare (x, ([ (A.Is | A.IsNot | A.Eq | A.NotEq) ] as os), [ y ]) when copies f y <> [] -> { e with desc = A.Compare (go x, os, [ y ]) }
  | A.Name _ | A.Attribute _ when copies f e <> [] -> e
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

(* `B.x = v`: the same attribute of each copy *)
let stored f (t : A.expr) = match t.desc with
  | A.Attribute (c, x) -> List.map (fun k -> { t with desc = A.Attribute (k, x) }) (copies f c)
  | _ -> []
let hidden_store ?(deleted = false) f (t : A.expr) =
  let rec below (t : A.expr) = match t.desc with
    | A.Tuple xs | A.List xs -> List.iter below xs
    | A.Starred x -> below x
    | A.Attribute (c, x) when copies f c <> [] ->
      let n = Made.written_name (Option.value (W.dotted_name c) ~default:"a class") in
      if deleted then error t.loc "deleting %s.%s is not supported yet: %s is one of several bases of a class" n x n;
      error t.loc "setting %s.%s so is not supported yet: %s is one of several bases of a class (write %s.%s = ...)" n x n n x
    | _ -> () in
  below t

let rec stmt f ~inside (s : A.stmt) : A.stmt list =
  match s.s with
  | A.AugAssign (({ desc = A.Attribute _; _ } as t), _, _) when stored f t <> [] ->
    let far (e : A.expr) = { e with loc = A.copied 100 e.loc } in
    [ stmt1 f ~inside s; { A.sloc = A.copied 100 s.sloc; s = A.Assign (List.map far (stored f t), far t) } ]
  | _ -> [ stmt1 f ~inside s ]

(* ([s] itself, one statement) *)
and stmt1 f ~inside (s : A.stmt) : A.stmt =
  let x = expr f ~inside in
  let o = Option.map x and b = List.concat_map (stmt f ~inside) in
  let hint = Option.map (fun (h : A.expr) -> if not f.hints && names_copied f h then any h.loc else h) in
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
    | A.Delete ts -> List.iter (hidden_store ~deleted:true f) ts; A.Delete (List.map x ts)
    | A.Assign (ts, v) ->
      List.iter (fun (t : A.expr) -> match t.desc with A.Tuple _ | A.List _ -> hidden_store f t | _ -> ()) ts;
      A.Assign (List.concat_map (fun t -> x t :: stored f t) ts, x v)
    | A.AugAssign (t, op, v) -> A.AugAssign (x t, op, x v)
    | A.AnnAssign (t, a, v, simple) -> hidden_store f t; A.AnnAssign (t, Option.get (hint (Some a)), o v, simple)
    | A.For (t, it, body, orelse) -> hidden_store f t; A.For (x t, x it, b body, b orelse)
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

(* A class's body with the calls of super() that [there] finds nothing for replaced, and what a method reads of its object that [has] does not
   know, a class below having it: asked by its name when it runs *)
let alone ~there ~has ~used (body : A.stmt list) =
  let me = ref "" in
  let rec x (e : A.expr) : A.expr = match e.desc with
    | A.Attribute (({ desc = A.Name n; _ } as o), a) when n = !me && not (has a) ->
      { e with desc = A.Call ({ e with desc = A.Name "getattr" }, [ o; { e with desc = A.Constant (A.Str a) } ], []) }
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
    | A.Raise (e, c) -> { s with s = A.Raise (Option.map x e, Option.map x c) }
    | A.Match (v, cases) -> { s with s = A.Match (x v, List.map (fun (c : A.match_case) -> { c with guard = Option.map x c.guard }) cases) }
    | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map st f.body } }
    | _ -> s in
  List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f ->
        let level = List.exists (fun (d : A.expr) -> match d.desc with A.Name ("classmethod" | "staticmethod") -> true | _ -> false) f.decorators in
        me := (match f.fargs.posonlyargs @ f.fargs.args with a :: _ when not level -> a.name | _ -> "");
        { s with s = A.FunctionDef { f with body = List.map st f.body } }
      | _ -> s) body

(* A statement of a class's body that does more than give a name its value (Semantic.Before_dynamic) *)
let runs (s : A.stmt) = match s.s with
  | A.FunctionDef _ | A.ClassDef _ | A.Import _ | A.ImportFrom _ | A.Pass | A.AnnAssign _ | A.Expr { desc = A.Constant _; _ } | A.Assign ([ { desc = A.Name _; _ } ], _) -> false
  | _ -> true

(* The names that a statement gives a value or takes away *)
let assigned (s : A.stmt) =
  let names = W.assigned_names [ s ] in
  let rec gone (s : A.stmt) =
    (match s.s with
     | A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> Hashtbl.replace names n () | _ -> ()) ts
     | _ -> ());
    List.iter (List.iter gone) (W.blocks s) in
  gone s;
  names

(* Whether the name [x] has a value after [body], whatever it does *)
let always x (body : A.stmt list) =
  let rec target (t : A.expr) = match t.desc with
    | A.Name n -> n = x
    | A.Tuple xs | A.List xs -> List.exists target xs
    | A.Starred t -> target t
    | _ -> false in
  let rec after known (s : A.stmt) = match s.s with
    | A.Assign (ts, _) -> known || List.exists target ts
    | A.AnnAssign (t, _, Some _, _) -> known || target t
    | A.Delete ts -> known && not (List.exists target ts)
    | A.If (_, a, b) -> all known a && all known b
    | A.With (items, b) -> all (known || List.exists (fun (i : A.withitem) -> Option.fold ~none:false ~some:target i.optional_vars) items) b
    | A.Try (b, hs, o, fin) ->
      (* (a handler runs from anywhere in the block) *)
      let there = all known (b @ o) && List.for_all (fun (h : A.handler) -> h.hname <> Some x && all (known && all known b) h.hbody) hs in
      all there fin
    | A.For (t, { desc = A.Call ({ desc = A.Name "range"; _ }, [ { desc = A.Constant (A.Int n); _ } ], []); _ }, b, _) when n <> "0" -> all (known || target t) b
    | A.For (t, ({ desc = A.Constant (A.Str _) | A.List _ | A.Tuple _; _ } as over), b, _)
      when (match over.desc with A.Constant (A.Str s) -> s <> "" | A.List xs | A.Tuple xs -> List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> false | _ -> true) xs | _ -> false) ->
      all (known || target t) b
    | A.For (_, _, b, o) | A.While (_, b, o) -> known && all true b && all true o
    | A.Match (_, cases) -> known && List.for_all (fun (c : A.match_case) -> all true c.mbody) cases
    | _ -> known
  and all known b = List.fold_left after known b in
  all false body

let enums = [ "Enum"; "IntEnum"; "StrEnum"; "ReprEnum"; "Flag"; "IntFlag" ]

let is_protocol (c : A.classdef) = List.exists (fun (b : A.expr) -> match b.desc with
    | A.Name "Protocol" | A.Subscript ({ desc = A.Name "Protocol"; _ }, _) -> true
    | _ -> false) c.bases

(* The attributes that a target sets *)
let rec field_of sets (t : A.expr) = match t.desc with
  | A.Attribute (_, x) -> Hashtbl.replace sets x ()
  | A.Tuple xs | A.List xs -> List.iter (field_of sets) xs
  | A.Starred x -> field_of sets x
  | _ -> ()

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
    | A.FunctionDef g -> { s with s = A.FunctionDef { g with body = List.map stmt g.body } }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
    | _ -> W.map_blocks (List.map stmt) s in
  List.map stmt body

let module_ ~dynamic ~md ~absolute (m : A.module_) : A.module_ =
  let several = dynamic && List.exists (fun (s : A.stmt) -> match s.s with A.ClassDef c -> List.length c.bases > 1 | _ -> false) m.body in
  if not several && Hashtbl.length exported = 0 then m
  else begin
    let of_modules = Hashtbl.create 16 in
    let classes = Hashtbl.create 32 in
    let rec of_class n m = match Hashtbl.find_opt classes n with
      | None -> false
      | Some k ->
        (match List.find_map (fun (t : A.stmt) -> match t.s with A.FunctionDef g when g.fname = m -> Some g | _ -> None) k.c.cbody with
         | Some g -> List.exists (fun (d : A.expr) -> match d.desc with A.Name ("classmethod" | "staticmethod") -> true | _ -> false) g.decorators
         | None -> List.exists (fun b -> of_class b m) k.bases) in
    let f = { classes; copies = Hashtbl.create 8; of_module = Hashtbl.find_opt of_modules; own_unions = Hashtbl.create 4; hints = not dynamic; of_class } in
    (* the attributes that the module sets of anything: a class's may have another value by the time that the copy is made *)
    let set = Hashtbl.create 16 and by_name = ref false in
    let is_setattr (e : A.expr) = match e.desc with A.Name "setattr" | A.Attribute (_, "__setattr__") -> true | _ -> false in
    let targets = field_of set in
    let own_getattr = (List.exists (fun (s : A.stmt) -> W.def_name s = Some "getattr") m.body) in
    let rec stores (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter targets ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> targets t
       | _ -> ());
      if List.exists (W.exists_expr is_setattr) (W.own_exprs s) then by_name := true;
      match s.s with
      | A.FunctionDef g -> List.iter stores g.body
      | A.ClassDef c -> List.iter stores c.cbody
      | _ -> List.iter (List.iter stores) (W.blocks s) in
    List.iter stores m.body;
    let m = { A.body = imports ~absolute ~md f of_modules m.body } in
    let find n = Hashtbl.find_opt f.classes n in
    (* the bases that count: no object, nor a Protocol, whose methods have no bodies *)
    let counted (c : A.classdef) = List.filter (fun b -> match (match b.A.desc with A.Subscript (g, _) when base_name g <> None && (match base_name g with
          Some ("Protocol" | "Generic") -> true | Some n -> (match find n with Some k -> is_protocol k.c | None -> false) | None -> false) -> base_name g | _ -> base_name b) with
        | Some ("object" | "Protocol" | "Generic") -> false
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
      if List.length bases < 2 || not dynamic then [ s ]
      else if List.exists (fun (k : A.keyword) -> k.arg = Some "metaclass" || k.arg = None) c.keywords then [ s ]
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
                "%s is no class that this module defines, and not the last of several bases: not supported yet (docs/design/multiple-inheritance.md)" (Made.written_name n)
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
            (* a value made when the class is, a list or a call, is the one that the class has; so is one that reads a name, which may have
               another value by now. (A lambda is a method: each class's own.) *)
            let is_held (v : A.expr) x = !by_name || Hashtbl.mem set x || (match v.desc with
                | A.Lambda _ -> false
                | _ -> W.exists_expr (fun (e : A.expr) -> match e.desc with
                    | A.List _ | A.Dict _ | A.Set _ | A.Call _ | A.ListComp _ | A.DictComp _ | A.SetComp _ | A.GeneratorExp _ | A.Name _ | A.Attribute _ -> true
                    | _ -> false) v) in
            let is_dataclass = List.exists (fun (d : A.expr) -> match d.desc with A.Name "dataclass" | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true | _ -> false) was.c.cdecorators in
            let held (t : A.stmt) (l : A.loc) x = { t with s = A.Assign ([ A.mk (A.Name x) l ], A.mk (A.Attribute (A.mk (A.Name n) l, x)) l) } in
            (* the statements of the body run once, for the class: a copy has what they gave its names *)
            let given = Hashtbl.create 4 in
            let run = List.filter runs was.c.cbody in
            let sure (t : A.stmt) x =
              if run <> [] && not (always x was.c.cbody) then
                error t.sloc "%s, which a statement of the body of %s may leave without a value or takes away, is not supported yet in one of several bases" x (Made.written_name n) in
            (* (object's text, which Semantic.Class_consts.plain_texts wrote into a class without a base: the last class's alone) *)
            let plain_text (t : A.stmt) = W.def_name t = Some "__repr__" && t.sloc = was.at in
            let cbody = List.concat_map (fun (t : A.stmt) ->
                if plain_text t then []
                else if runs t then
                  List.filter_map (fun x ->
                      if Hashtbl.mem given x then None
                      else begin
                        Hashtbl.replace given x ();
                        sure t x;
                        Some (held t { t.sloc with end_col = t.sloc.end_col + Hashtbl.length given } x)
                      end)
                    (List.sort compare (Hashtbl.fold (fun x () l -> x :: l) (assigned t) []))
                else match t.s with
                  | A.Assign ([ { desc = A.Name x; _ } ], v) when not is_dataclass && (run <> [] || is_held v x) ->
                    if Hashtbl.mem given x then [] else (sure t x; Hashtbl.replace given x (); [ held t v.loc x ])
                  | _ -> [ t ]) was.c.cbody in
            let cbody = if cbody = [] then [ { (List.hd was.c.cbody) with s = A.Pass } ] else cbody in
            let cbody = Decorate.copy_body k cbody in
            let place = 101 + (2 * List.length rest) in
            if place + 1 >= A.first_constant_copy then error s.sloc "a class with so many base classes is not supported yet";
            let at = A.copied place s.sloc and after = A.copied (place + 1) s.sloc in
            let e d = A.mk d after in
            let note = { A.sloc = after; s = A.Expr (e (A.Call (e (A.Name noted), [ e (A.Name n); e (A.Name full) ], []))) } in
            copy rest @ [ { A.sloc = at; s = A.ClassDef { was.c with cname = full; bases = below; cbody } }; note ] in
        let first = match made with (_, full, _) :: _ -> full | [] -> Option.get last in
        copy made @ [ { s with s = A.ClassDef { c with bases = base first :: left } } ]
      end in
    let body = List.concat_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> chain s c | _ -> [ s ]) m.body in
    if Hashtbl.length f.copies = 0 && Hashtbl.length exported = 0 then { A.body = body }
    else
      let () = Hashtbl.iter (fun n ks -> if Hashtbl.mem f.classes n then export (md, n) ks) f.copies in
      let rec names_one (e : A.expr) = match e.desc with
        | A.BinOp (a, A.BitOr, b) -> names_one a || names_one b
        | A.Name n when Hashtbl.mem f.own_unions n -> true
        | _ -> copies f e <> [] in
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.Assign ([ { desc = A.Name t; _ } ], ({ desc = A.BinOp (_, A.BitOr, _); _ } as v)) | A.AnnAssign ({ desc = A.Name t; _ }, _, Some ({ desc = A.BinOp (_, A.BitOr, _); _ } as v), _)
            when names_one v -> Hashtbl.replace f.own_unions t v; export_union (md, t)
          | _ -> ()) body;
      let used = ref false in
      let body = List.map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c when copies_of f c.cname <> [] ->
            let above = List.tl (order c.cname) in
            let binds m (k : known) = List.exists (fun (t : A.stmt) -> W.def_name t = Some m || Hashtbl.mem (W.assigned_names [ t ]) m) k.c.cbody in
            let there m = List.mem m objects_own || List.exists (fun n -> match find n with None -> true | Some k -> binds m k) above in
            (* (what any of its methods sets is there) *)
            let line = List.filter_map find (c.cname :: above) in
            let known_whole = List.length line = List.length above + 1 in
            let sets = Hashtbl.create 16 in
            let rec fields (t : A.stmt) =
              (match t.s with
               | A.Assign (ts, _) -> List.iter (field_of sets) ts
               | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> field_of sets t
               | A.With (items, _) -> List.iter (fun (w : A.withitem) -> Option.iter (field_of sets) w.optional_vars) items
               | A.FunctionDef g -> List.iter fields g.body
               | _ -> ());
              List.iter (List.iter fields) (W.blocks t) in
            List.iter (fun (k : known) -> List.iter fields k.c.cbody) line;
            let asks = List.exists (fun k -> binds "__getattr__" k || binds "__getattribute__" k) line in
            let has a = not known_whole || asks || own_getattr || String.starts_with ~prefix:"__" a || Hashtbl.mem sets a
                        || List.exists (binds a) line in
            { s with s = A.ClassDef { c with cbody = alone ~there ~has ~used c.cbody } }
          | _ -> s) body in
      let first = match body with s :: _ -> s.sloc | [] -> A.no_loc in
      let body = if !used then no_super_def (A.copied 100 first) :: body else body in
      { A.body = List.concat_map (fun (s : A.stmt) ->
            let inside = match s.s with A.ClassDef c -> Option.value (Hashtbl.find_opt insides c.cname) ~default:[] | _ -> [] in
            stmt f ~inside s) body }
  end
