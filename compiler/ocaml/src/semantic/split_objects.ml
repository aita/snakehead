(* SPDX-License-Identifier: MIT *)
(* Objects that are only read where they are made or given back: no object at all (docs/design/value-classes.md, "Objects taken apart").

       def _insert(self, k) -> _Result:                def _insert(self, k) -> tuple[bool, _Node | None]:
           return _Result(True, node)                      return (True, node)
       r = self._insert(k)                             r$new, r$node = self._insert(k)
       if r.new: ...                                   if r$new: ...

   Two places are looked for. A function whose every `return` makes an object of one class, where each call of it is `x = f(...)` with an x that is
   only read by its fields (or a call whose result is dropped), gives a tuple of the fields. And `x = C(...)` of such an x is a local for each field.

   The class has an __init__ that only copies its parameters into fields (Value_classes.copied), or is a plain @dataclass; its fields may be
   anything, as no object of it is held by value. As Value_classes does, this reads the checked program for what is called where and
   writes the tree; the second check says whether the types are right, and the program is taken without this if they are not. *)

open Hir
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module C = Syntax.Ctxmgr
module V = Value_classes

type made = {
  cname : string;
  tparams : string list;
  fields : (string * A.hint * A.expr option) list;  (** name, type, default, as the constructor takes them *)
}

type part = Result | Made   (** `x = f(...)`, `x = C(...)` *)

type t = {
  funcs : (string * A.loc, made) Hashtbl.t;  (** the functions that give the fields back: the module and the def's place *)
  locals : (string * A.loc, string * made * part) Hashtbl.t;  (** the statements that bind a local taken apart *)
}
let nothing = { funcs = Hashtbl.create 1; locals = Hashtbl.create 1 }
let is_empty t = Hashtbl.length t.funcs = 0 && Hashtbl.length t.locals = 0

(* A type with the quoted ones in it unquoted *)
let rec unquoted (e : A.hint) =
  C.map_expr (fun (e : A.hint) -> match e.desc with
      | S.Constant (S.Str t) -> (match SW.parse_string_annotation e.loc t with
          | { desc = S.Constant (S.Str _); _ } -> e
          | p -> { (unquoted p) with loc = e.loc }
          | exception Syntax.Diag.Error _ -> e)
      | _ -> e) e

let special (e : A.hint) = SW.exists_expr (fun e -> List.exists (fun n -> V.names_type n e) [ "Literal"; "Final"; "ClassVar"; "InitVar"; "Annotated"; "Self" ]) e

(* The fields of a class whose constructor does nothing but store them *)
let fields_of (c : A.classdef) =
  let plain_method (s : A.stmt) = match s.s with
    | A.FunctionDef f -> not (List.mem f.fname V.refused_methods)
    | A.Pass -> true
    | _ -> V.is_docstring s in
  let ok fs = if fs <> [] && List.for_all (fun (n, t, _) -> not (special t) && not (String.starts_with ~prefix:"__" n)) fs
                 && not (List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> List.exists (fun (n, _, _) -> n = f.fname) fs | _ -> false) c.cbody)
    then Some fs else None in
  if c.bases <> [] || c.keywords <> [] then None
  else match c.cdecorators with
    | [] when List.for_all (fun (s : A.stmt) -> plain_method s || match s.s with A.AnnAssign (_, _, None, _) -> true | _ -> false) c.cbody -> (
      match Option.map V.copied (V.init_of c) with
      | Some (Ok fs) -> ok (List.map (fun (n, t, d, _) -> (n, unquoted t, d)) fs)
      | _ -> None)
    | [ { desc = A.Name ("dataclass", _) | A.Call ({ desc = A.Name ("dataclass", _); _ }, [], _); _ } ] when V.init_of c = None ->
      let field (s : A.stmt) = match s.s with
        | A.AnnAssign ({ desc = A.Name (n, _); _ }, t, d, _) -> Some (n, unquoted t, d)
        | _ -> None in
      let rest = List.filter (fun s -> field s = None) c.cbody in
      let number (d : A.expr) = match d.desc with A.Constant (A.Int _ | A.Float _ | A.Bool _ | A.None_ | A.Str _) -> true | _ -> false in
      let fs = List.filter_map field c.cbody in
      if List.for_all plain_method rest && List.for_all (fun (_, _, d) -> Option.fold ~none:true ~some:number d) fs then ok fs else None
    | _ -> None

(* The arguments of a call as the fields' values, in order *)
let values (m : made) args kws =
  if kws <> [] || List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args || List.length args > List.length m.fields then None
  else
    let rest = List.filteri (fun i _ -> i >= List.length args) m.fields in
    if List.exists (fun (_, _, d) -> d = None) rest then None else Some (args @ List.filter_map (fun (_, _, d) -> d) rest)

let makes (m : made) (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name (n, _); _ }, args, kws) when n = m.cname -> values m args kws
  | _ -> None

let rec returns (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Return v -> [ v ]
      | A.FunctionDef _ | A.ClassDef _ -> []
      | _ -> List.concat_map returns (W.blocks s)) body

(* How often [p] holds of an expression in [body], those of nested functions too *)
let count p (body : A.stmt list) =
  let n = ref 0 in
  List.iter (fun s -> ignore (W.map_stmt (fun e -> if p e then incr n; e) s)) body; !n

let rec targets (s : A.stmt) : A.expr list =
  (match s.s with
   | A.Assign (ts, _) | A.Delete ts -> ts
   | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> [ t ]
   | A.With (items, _) -> List.filter_map (fun (i : A.withitem) -> i.optional_vars) items
   | _ -> [])
  @ List.concat_map (List.concat_map targets) (W.blocks s)

(* Whether the local [x] of the function [f], bound by [s] alone, is only read, by [fields], in what follows [s] in its block *)
let only_read (f : A.funcdef) (s : A.stmt) x fields =
  let is_x (e : A.expr) = A.is_name x e in
  let read (e : A.expr) = match e.desc with A.Attribute (o, n) -> is_x o && List.mem n fields | _ -> false in
  let rec after = function
    | [] -> None
    | t :: rest when t == s -> Some rest
    | t :: rest -> (match List.find_map after (W.blocks t) with Some r -> Some r | None -> after rest) in
  let rec without (body : A.stmt list) = List.filter_map (fun t -> if t == s then None else Some (W.map_blocks without t)) body in
  let inner (e : A.expr) = match e.desc with A.Lambda (_, b) -> W.exists_expr is_x b | _ -> false in
  let rec nested (t : A.stmt) = match t.s with
    | A.FunctionDef g -> count is_x [ t ] > 0 || List.exists (fun (d : A.expr) -> W.exists_expr is_x d) g.decorators
    | A.ClassDef _ -> true
    | A.Global ns | A.Nonlocal ns -> List.mem x ns
    | _ -> List.exists (List.exists nested) (W.blocks t) in
  match after f.body with
  | None -> false
  | Some rest ->
    let others = without f.body in
    let n = count is_x rest in
    n > 0 && n = count is_x others && n = count read rest
    && not (List.exists (fun (a : A.arg) -> a.name = x) (V.all_params f @ Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg))
    && not (V.bound_inside others x)
    && not (List.exists nested others) && count inner others = 0
    && not (List.exists (fun t -> W.exists_expr is_x t) (List.concat_map targets others))

(* Every function of a module's tree, methods and nested ones too *)
let rec functions (s : A.stmt) = match s.s with
  | A.FunctionDef f -> (s, f) :: List.concat_map functions f.body
  | A.ClassDef c -> List.concat_map functions c.cbody
  | _ -> List.concat_map (List.concat_map functions) (W.blocks s)

let choose (p : program) (units : V.unit_ list) (by_value : (string * string) list) : t =
  let units = List.filter (fun (u : V.unit_) -> not (Stdmods.is_std_module u.cname)) units in
  let classes : (string * string, made) Hashtbl.t = Hashtbl.create 8 in
  let known = program_classes p in
  List.iter (fun (u : V.unit_) ->
      let bound = lazy (V.bound_inside u.ast.body) in
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c when not (List.mem (u.cname, c.cname) by_value) -> (
            match fields_of c, List.filter (fun (k : cls) -> k.cmod = u.cname && k.cname = c.cname) known with
            | Some fields, [ k ] when k.subclasses = [] && k.base = None && not k.value && k.chost = None && k.ckind = CKPlain
                                      && not ((Lazy.force bound) "tuple") ->
              Hashtbl.replace classes (u.cname, c.cname) { cname = c.cname; tparams = List.map (fun (q : A.type_param) -> q.tname) c.ctype_params; fields }
            | _ -> ())
          | _ -> ()) u.ast.body) units;
  if Hashtbl.length classes = 0 then nothing
  else begin
    let at (l : A.loc) = (!cur_mod, A.written l) in
    let class_of (c : cls) = let c = generic_of c in Hashtbl.find_opt classes (c.cmod, c.cname) in
    (* the functions that may give one, by the checked program: their result's class *)
    let giving : (string * A.loc, made) Hashtbl.t = Hashtbl.create 8 in
    let own_module m (c : cls) = (generic_of c).cmod = m in
    List.iter (fun (m : module_) ->
        List.iter (function
            | IFunc f when f.extern = None && f.generator = None && f.mono = [] -> (match f.fsig.ret with
                | TClass c when own_module f.fmod c -> Option.iter (Hashtbl.replace giving (f.fmod, f.floc_)) (class_of c)
                | _ -> ())
            | IClass k when k.chost = None ->
              List.iter (fun (me : meth) -> match me.msig.ret with
                  | TClass c when me.mhost = None && me.mmono = [] && (not me.mvirtual) && me.moverrides = [] && not (String.starts_with ~prefix:"__" me.mname) && own_module k.cmod c
                                  && (match k.base with Some b -> find_method b me.mname = None | None -> true) ->
                    Option.iter (Hashtbl.replace giving (k.cmod, me.mloc)) (class_of c)
                  | _ -> ()) k.methods
            | _ -> ()) m.items) p.modules;
    (* ... and by their trees *)
    let defs = Hashtbl.create 8 in
    List.iter (fun (u : V.unit_) -> List.iter (fun (s : A.stmt) ->
        List.iter (fun ((s : A.stmt), (f : A.funcdef)) ->
            match Hashtbl.find_opt giving (u.cname, s.sloc) with
            | Some m when f.decorators = [] && (not f.is_async) && not (W.contains_yield f.body) && not (Const_params.bound_in (H1.Lower.back_def f) m.cname) ->
              let named = match Option.map unquoted f.returns with
                | Some { desc = S.Name n; _ } -> n = m.cname && m.tparams = []
                | Some { desc = S.Subscript ({ desc = S.Name n; _ }, _); _ } -> n = m.cname && m.tparams <> []
                | _ -> false in
              let rs = returns f.body in
              if named && rs <> [] && List.for_all (function Some e -> makes m e <> None | None -> false) rs then Hashtbl.replace defs (u.cname, s.sloc) m
            | _ -> ()) (functions s)) u.ast.body) units;
    (* what the checked program calls where *)
    let calls = Hashtbl.create 16 and spoiled = Hashtbl.create 4 and ctors = Hashtbl.create 16 in
    let of_func (f : func) = (f.fmod, f.floc_) and of_meth (m : meth) = ((generic_of m.mcls).cmod, m.mloc) in
    let used k = Hashtbl.replace spoiled k () in
    let rec expr (x : expr) =
      (match x.e with
       | Call ((Func f | Generic (f, _)), _, _) -> if Hashtbl.mem defs (of_func f) then Hashtbl.replace calls (at x.loc) (of_func f)
       | Call ((Method m | GenericMethod (m, _) | Super m), _, _) -> if Hashtbl.mem defs (of_meth m) then Hashtbl.replace calls (at x.loc) (of_meth m)
       | Call (Ctor (c, _), _, _) -> Option.iter (fun m -> if own_module !cur_mod c then Hashtbl.replace ctors (at x.loc) m) (class_of c)
       | FuncRef f | GenericRef (f, _) -> used (of_func f)
       | BoundMethod (_, m) | Operator (_, _, m, _, _) -> used (of_meth m)
       | _ -> ());
      List.iter expr (children x);
      (match x.e with Comp (b, _) -> block b | _ -> ())
    and block b = List.iter expr (own_exprs b) in
    let params (g : signature) = List.iter (fun q -> Option.iter expr q.pdefault) g.params in
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        List.iter (function
            | IFunc f -> params f.fsig; block f.body
            | IConst k -> expr k.kvalue
            | IEnum _ -> ()
            | IClass c ->
              List.iter (fun (f : field) -> Option.iter expr f.fdefault; Option.iter expr f.fopts.ffactory_x) c.fields;
              List.iter (fun (me : meth) -> params me.msig; block me.mbody) c.methods) m.items;
        List.iter (fun ((f : func), _) -> params f.fsig; block f.body) m.closures;
        List.iter (fun ((f : func), _) -> params f.fsig; block f.body) m.method_closures) p.modules;
    (* each call in the trees: whether it is one of those that the result may be taken apart at *)
    let locals = Hashtbl.create 8 in
    List.iter (fun (u : V.unit_) ->
        let key (l : A.loc) = (u.cname, A.written l) in
        let fit = Hashtbl.create 8 in
        List.iter (fun (_, (f : A.funcdef)) ->
            let rec look (s : A.stmt) =
              (match s.s with
               | A.Expr ({ desc = A.Call _; _ } as e) when Hashtbl.mem calls (key e.loc) -> Hashtbl.replace fit e.loc ()
               | A.Assign ([ { desc = A.Name (x, _); _ } ], ({ desc = A.Call _; _ } as e)) -> (
                 let names (m : made) = List.map (fun (n, _, _) -> n) m.fields in
                 match Option.bind (Hashtbl.find_opt calls (key e.loc)) (Hashtbl.find_opt defs), Hashtbl.find_opt ctors (key e.loc) with
                 | Some m, _ -> if only_read f s x (names m) then (Hashtbl.replace fit e.loc (); Hashtbl.replace locals (u.cname, s.sloc) (x, m, Result, Some e.loc))
                 | None, Some m when m.tparams = [] && makes m e <> None && not (Const_params.bound_in (H1.Lower.back_def f) m.cname) && only_read f s x (names m) ->
                   Hashtbl.replace locals (u.cname, s.sloc) (x, m, Made, None)
                 | _ -> ())
               | _ -> ());
              match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter look) (W.blocks s) in
            List.iter look f.body) (List.concat_map functions u.ast.body);
        let seen = Hashtbl.create 8 in
        List.iter (fun s -> ignore (W.map_stmt (fun (e : A.expr) ->
            (match e.desc with
             | A.Call _ when Hashtbl.mem calls (key e.loc) ->
               Hashtbl.replace seen (key e.loc) ();
               if not (Hashtbl.mem fit e.loc) then used (Hashtbl.find calls (key e.loc))
             | _ -> ()); e) s)) u.ast.body;
        Hashtbl.iter (fun ((m, _) as k) f -> if m = u.cname && not (Hashtbl.mem seen k) then used f) calls) units;
    (* (a call in a module that is not looked at) *)
    Hashtbl.iter (fun (m, _) f -> if not (List.exists (fun (u : V.unit_) -> u.cname = m) units) then used f) calls;
    let left = { funcs = Hashtbl.create 8; locals = Hashtbl.create 8 } in
    Hashtbl.iter (fun k m -> if not (Hashtbl.mem spoiled k) then Hashtbl.replace left.funcs k m) defs;
    Hashtbl.iter (fun ((u, _) as k) (x, m, part, at) ->
        let kept = match at with
          | Some l -> Hashtbl.mem left.funcs (Hashtbl.find calls (u, A.written l))
          | None -> true in
        if kept then Hashtbl.replace left.locals k (x, m, part)) locals;
    left
  end

(* What is taken apart, a line each (SNAKEHEAD_SPLIT_OBJECTS=show; off: nothing is) *)
let lines t =
  let line k what m = Printf.sprintf "%s:%d: %s %s apart" (fst k) (A.written (snd k)).line what m.cname in
  List.sort compare (Hashtbl.fold (fun k m acc -> line k "gives" m :: acc) t.funcs (Hashtbl.fold (fun k (x, m, _) acc -> line k (x ^ " is") m :: acc) t.locals []))

let local x n = x ^ "$" ^ n

let rewrite (t : t) (u : V.unit_) : V.unit_ =
  if is_empty t then u
  else begin
    let func (s : A.stmt) (f : A.funcdef) =
      (* its locals that are taken apart *)
      let rec bound (s : A.stmt) = match s.s with
        | A.FunctionDef _ | A.ClassDef _ -> []
        | _ -> (match Hashtbl.find_opt t.locals (u.cname, s.sloc) with Some (x, _, _) -> [ x ] | None -> []) @ List.concat_map (List.concat_map bound) (W.blocks s) in
      let xs = List.concat_map bound f.body in
      let read (e : A.expr) = match e.desc with
        | A.Attribute ({ desc = A.Name (x, _); _ }, n) when List.mem x xs -> { e with desc = A.Name (local x n, A.Made) }
        | _ -> e in
      let gives = Hashtbl.find_opt t.funcs (u.cname, s.sloc) in
      let rec stmt (s : A.stmt) : A.stmt list = match s.s with
        | A.FunctionDef _ | A.ClassDef _ -> [ s ]
        | A.Return (Some e) -> (
          match Option.bind gives (fun m -> makes m e) with
          | Some vs -> [ { s with s = A.Return (Some { e with desc = A.Tuple vs }) } ]
          | None -> [ s ])
        | A.Assign ([ t0 ], e) -> (
          match Hashtbl.find_opt t.locals (u.cname, s.sloc) with
          | Some (x, m, Result) ->
            [ { s with s = A.Assign ([ { t0 with desc = A.Tuple (List.map (fun (n, _, _) -> { t0 with desc = A.Name (local x n, A.Made) }) m.fields) } ], e) } ]
          | Some (x, m, Made) ->
            List.map2 (fun (n, ty, _) v -> { s with s = A.AnnAssign ({ t0 with desc = A.Name (local x n, A.Made) }, ty, Some v, true) }) m.fields (Option.get (makes m e))
          | None -> [ s ])
        | _ -> [ W.map_blocks (List.concat_map stmt) s ] in
      let body = List.map (W.map_stmt read) (List.concat_map stmt f.body) in
      let result = match gives, Option.map unquoted f.returns with
        | Some m, Some r ->
          let given = match r.desc with S.Subscript (_, { desc = S.Tuple xs; _ }) -> xs | S.Subscript (_, x) -> [ x ] | _ -> [] in
          let its = if List.length given = List.length m.tparams then List.combine m.tparams given else [] in
          let ty (_, t, _) = SW.replace_names (fun n _ -> List.assoc_opt n its) t in
          Some { r with desc = S.Subscript ({ r with desc = S.Name "tuple" }, { r with desc = S.Tuple (List.map ty m.fields) }) }
        | _ -> f.returns in
      { f with body; returns = result } in
    let rec go (s : A.stmt) = match s.s with
      | A.FunctionDef f -> let f = func s f in { s with s = A.FunctionDef { f with body = List.map go f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map go c.cbody } }
      | _ -> W.map_blocks (List.map go) s in
    { u with ast = { A.body = List.map go u.ast.body } }
  end
