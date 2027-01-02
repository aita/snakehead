(* SPDX-License-Identifier: MIT *)
(* `v == 1` of an object whose class's __eq__(self, other: object) may answer for a value of another type.

   __eq__ itself is compiled for an `other` of its own class, which is what == of two such objects gives it
   (Decl.declare_method). For any other value the class has a second method, $eq_object, of the same body with an
   `other` that is an object of any type (an Any), which gives None for NotImplemented. It is made where the text of
   __eq__ does not show that it declines whatever is not of its class; one that does not check, or that no
   comparison asks, is left out again. *)

open Hir
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

let name = Dunders.eq_object

(* The classes of whose family one is asked (Check_comparisons.eq_asked), and the copies left out for an error in their body *)
let asked : cls list ref = ref []
let failed : (cls * (A.loc * string)) list ref = ref []
let reset () = asked := []; failed := []; Dunders.eq_left_out := []

let related (a : cls) (b : cls) = let a = generic_of a and b = generic_of b in subclass a b || subclass b a

(* Whether the text of [f], a __eq__ of a class with the names [own] (its bases' too), declines, or answers False for, every
   other of no such class *)
let own_only (own : string list) (f : A.funcdef) =
  match f.fargs.posonlyargs @ f.fargs.args with
  | [ _; other ] ->
    let mine (e : A.expr) = match e.desc with
      | A.Call ({ desc = A.Name ("isinstance", _); _ }, [ { desc = A.Name (x, _); _ }; t ], []) when x = other.name ->
        List.for_all (fun (t : A.expr) -> match t.desc with A.Name (n, _) -> List.mem n own | _ -> false) (match t.desc with A.Tuple ts -> ts | _ -> [ t ])
      | _ -> false in
    let no (b : A.stmt list) = match b with
      | { A.s = A.Return (Some { desc = A.Name ("NotImplemented", _) | A.Constant (A.Bool false); _ }); _ } :: _ -> true
      | _ -> false in
    let body = match f.body with { A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } :: b -> b | b -> b in
    (match body with
     | { A.s = A.If ({ desc = A.UnaryOp (A.Not, t); _ }, b, []); _ } :: _ when mine t -> no b
     | { A.s = A.If (t, _, []); _ } :: rest when mine t -> no rest
     | { A.s = A.If (t, _, o); _ } :: _ when mine t && o <> [] -> no o
     | { A.s = A.Return (Some { desc = A.BoolOp (A.And, t :: _); _ }); _ } :: _ -> mine t
     | { A.s = A.Return (Some { desc = A.Compare (_, [ A.Is ], [ _ ]); _ }); _ } :: _ -> true
     | { A.s = A.Return (Some t); _ } :: _ -> mine t
     | _ -> no body)
  | _ -> true

(* Whether the body of a copy cannot tell True from 1: it gives `other` to nothing but isinstance() (of no bool), int(), float() and
   operators. A bool is given to it as its int, which an isinstance(other, int) narrows to (Types.any_get refuses a bool there) *)
let bool_as_int (m : meth) =
  match m.mast.fargs.posonlyargs @ m.mast.fargs.args with
  | [ _; other ] ->
    let rec ok (e : A.expr) = match e.desc with
      | A.Name (n, _) -> n <> other.name
      | A.Call ({ desc = A.Name ("isinstance", _); _ }, [ { desc = A.Name (n, _); _ }; t ], []) when n = other.name -> no_bool t
      | A.Call ({ desc = A.Name (("int" | "float"), _); _ }, [ x ], []) -> operand x
      | A.Compare (x, _, xs) -> List.for_all operand (x :: xs)
      | A.BinOp (x, _, y) -> operand x && operand y
      | A.Attribute (x, _) -> operand x
      | _ -> List.for_all ok (W.children e)
    and operand (e : A.expr) = (match e.desc with A.Name _ -> true | _ -> ok e)
    and no_bool (t : A.expr) = match t.desc with
      | A.Name (n, _) -> n <> "bool"
      | A.Tuple ts -> List.for_all no_bool ts
      | _ -> false in
    let rec stmt (s : A.stmt) = List.for_all ok (W.stmt_exprs s) && List.for_all (List.for_all stmt) (W.blocks s)
                                && (match s.s with A.FunctionDef _ | A.ClassDef _ -> false | _ -> true) in
    List.for_all stmt m.mast.body
  | _ -> false

let copies = ref 0
let next () = incr copies; 60 + (!copies mod 200)

(* `if isinstance(other, (int, float)): ...` as an if for each of them, and one for a bool before an int's (a bool in an Any
   narrows to no int): an Any narrows to one type at a time *)
let one_type_each other (body : A.stmt list) =
  let rec block b = List.map (fun s -> stmt (W.map_blocks block s)) b
  and stmt (s : A.stmt) = match s.s with
    | A.If (({ desc = A.Call (({ desc = A.Name ("isinstance", _); _ } as f), [ ({ desc = A.Name (x, _); _ } as o); t ], []); _ } as c), yes, no) when x = other ->
      let ts = match t.desc with A.Tuple ts -> ts | _ -> [ t ] in
      let has n = List.exists (fun (t : A.expr) -> A.is_name n t) ts in
      let ts = List.concat_map (fun (t : A.expr) -> if A.is_name "int" t && not (has "bool") then [ { t with desc = A.Name ("bool", A.Made) }; t ] else [ t ]) ts in
      let ts = List.stable_sort (fun (a : A.expr) (b : A.expr) -> compare (A.is_name "bool" b) (A.is_name "bool" a)) ts in
      let test (t : A.expr) = { c with desc = A.Call (f, [ o; t ], []) } in
      let rec chain first = function
        | [] -> no
        | t :: rest ->
          let body = if first then yes else W.copy_body (next ()) yes in
          [ { s with s = A.If (test t, body, chain false rest) } ] in
      (match chain true ts with [ s ] -> s | _ -> s)
    | _ -> s in
  if Hashtbl.mem (W.assigned_names body) other then body else block body

let copy (s : A.stmt) (f : A.funcdef) =
  let k = next () in
  let other = (List.nth (f.fargs.posonlyargs @ f.fargs.args) 1).name in
  let body = one_type_each other (W.copy_body k f.body) in
  let none (e : A.expr) = match e.desc with
    | A.Name ("NotImplemented", _) -> { e with desc = A.Constant A.None_ }
    | A.Attribute (({ desc = A.Call ({ desc = A.Name ("super", _); _ }, [], []); _ } as b), "__eq__") -> { e with desc = A.Attribute (b, name) }
    | _ -> e in
  let loc = A.copied k s.sloc in
  Syntax.Ctxmgr.name_source name loc.line f.fname;
  Hashtbl.replace Syntax.Diag.shown_names name f.fname;
  let bool_ = S.mk (S.Name "bool") loc and none_ = S.mk (S.Constant A.None_) loc in
  { A.s = A.FunctionDef { f with fname = name; decorators = []; body = List.map (W.map_stmt none) body;
                                 returns = Some (S.mk (S.BinOp (bool_, A.BitOr, none_)) loc) }; sloc = loc }

(* The classes of a module, before their members are declared, with the copies in their bodies *)
let expand (menv : Context.menv) classes =
  let made = ref [] in
  let own_eq (c : A.classdef) = List.find_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ fname = "__eq__"; _ } as f) -> Some (s, f) | _ -> None) c.cbody in
  let rec has (c : cls) = List.memq c !made || List.exists (fun (m : meth) -> m.mname = name) c.methods
                          || (match c.base with Some b -> has (generic_of b) | None -> false) in
  let rec names (c : cls) = c.cname :: (match c.base with Some b -> names (generic_of b) | None -> []) in
  let asks_above (f : A.funcdef) =
    List.exists (fun (s : A.stmt) -> List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with
        | A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, [], []); _ }, "__eq__") -> true
        | _ -> false)) (List.concat_map (fun s -> W.stmt_exprs s @ List.concat_map (List.concat_map W.stmt_exprs) (W.blocks s)) [ s ])) f.body in
  (* In a module of dynamic code `other: object` is an Any already, and __eq__ itself is asked of every value, but where it
     overrides one that took its class so (Decl.declare_method) *)
  let takes_any (c : cls) =
    Hashtbl.mem Types.dynamic_mods c.cmod
    && (match Option.bind c.base (fun b -> find_method b "__eq__") with
        | Some { mcls; msig = { params = [ { pty = TClass _; _ } ]; _ }; _ } -> mcls.chost <> None || mcls.cbuiltin
        | _ -> true) in
  let wants (c : cls) (f : A.funcdef) =
    (match f.fargs.posonlyargs @ f.fargs.args with
     | [ _; { annotation = Some { desc = S.Name "object"; _ }; _ } ] -> true
     | _ -> false)
    && not (takes_any c)
    && f.fargs.vararg = None && f.fargs.kwonlyargs = [] && f.fargs.kwarg = None
    && ((match c.base with Some b -> has (generic_of b) | None -> false)
        (* (super().__eq__(other) of a base without one has nothing to call) *)
        || (not (own_only (names c) f) && not (asks_above f))) in
  (* (a base before what derives from it, wherever each is in the module) *)
  let rec visit seen ((cls : cls), (c : A.classdef), _) =
    if not (List.memq cls !seen) then begin
      seen := cls :: !seen;
      Option.iter (fun b -> List.iter (fun ((k, _, _) as x) -> if k == generic_of b then visit seen x) classes) cls.base;
      match own_eq c with
      | Some (_, f) when cls.ckind = CKPlain && cls.chost = None && wants cls f -> made := cls :: !made
      | _ -> ()
    end in
  let seen = ref [] in
  List.iter (visit seen) classes;
  List.map (fun ((cls : cls), (c : A.classdef), s) ->
      match own_eq c with
      | Some (d, f) when List.memq cls !made ->
        (* (in __eq__ itself `other` is an object of the class: isinstance() of an int is False there) *)
        let other = (List.nth (f.fargs.posonlyargs @ f.fargs.args) 1).name in
        (* (`other = convert(other)`: a local of its own from there on) *)
        let f = { f with body = Lower.of_body (fst (Syntax.Read_params.rebound other (Lower.back_block f.body))) } in
        let assigned = W.assigned_names f.body in
        (* (nor of a class of another family: a class has one base) *)
        let apart = Hashtbl.fold (fun n (g : Context.global) acc -> match g with
            | GClass k when k.ckind = CKPlain && not (related k cls) -> n :: acc
            | _ -> acc) menv.globals [] in
        (* ("$other", the name of no class: it may be typed as a base's) *)
        let body = Syntax.Overloads.for_overload ~classes:[ "$other" ] ~apart (Lower.back_block f.body)
            ~heads:(fun p -> if p = other && not (Hashtbl.mem assigned p) then Some [ "$other" ] else None) |> Lower.of_body in
        let eq (t : A.stmt) = if t == d then { t with s = A.FunctionDef { f with body } } else t in
        (cls, { c with cbody = List.map eq c.cbody @ [ copy d f ] }, s)
      | _ -> (cls, c, s)) classes

(* The body of a copy checked by [check]; None where it has an error that no comparison met; where dynamic code may ask it, a
   TypeError that says so ([check] of other statements) *)
let checked (c : cls) (m : meth) (check : A.stmt list -> stmt list) =
  let closures = Context.mctx.method_closures in
  try Some (check m.mast.body) with
  | Syntax.Diag.Error (l, why) ->
    if List.exists (related c) !asked then
      Syntax.Diag.error l "%s.__eq__ is asked for a value of another type, and with it: %s" c.cname why;
    Context.mctx.method_closures <- closures;
    failed := (c, (l, why)) :: !failed;
    Dunders.eq_left_out := (c, m) :: !Dunders.eq_left_out;
    if Hashtbl.length Types.dynamic_mods = 0 then None
    else
      let at = m.mloc in
      let mk d = A.mk d at in
      let text = Printf.sprintf "== of a %s and a value of another type is not supported yet: line %d of its __eq__: %s" c.cname l.line why in
      Some (check [ { A.s = A.Raise (Some (mk (A.Call (mk (A.Name (Context.Hidden.builtin "TypeError", A.Made)), [ mk (A.Constant (A.Str text)) ], []))), None); sloc = at } ])

let program (p : program) =
  let gone = ref [] in
  let rec closures b = List.iter (iter_expr (fun (x : expr) -> match x.e with Closure f -> gone := f :: !gone; closures f.body | _ -> ())) (block_exprs b) in
  let is_copy (m : meth) = m.mname = name in
  let called = ref [] in
  let rec body b = List.iter (iter_expr (fun (x : expr) -> match x.e with
      | Call ((Method m | Super m), _, _) when is_copy m -> called := m.mcls :: !called
      | Closure f -> body f.body
      | _ -> ())) (block_exprs b) in
  let classes = List.concat_map (fun (m : module_) -> List.filter_map (function IClass c -> Some c | _ -> None) m.items) p.modules in
  if List.exists (fun (c : cls) -> List.exists is_copy c.methods) classes then begin
    List.iter (fun (f : func) -> body f.body) (program_funcs p);
    List.iter (fun (m : meth) -> if not (is_copy m) then body m.mbody) (program_meths p);
    List.iter (fun (c : cls) ->
        (* (dynamic code may ask any) *)
        if List.exists is_copy c.methods && Hashtbl.length Types.dynamic_mods = 0 && not (List.exists (related c) !called) then begin
          List.iter (fun m -> if is_copy m then closures m.mbody) c.methods;
          c.methods <- List.filter (fun m -> not (is_copy m)) c.methods
        end) classes;
    if !gone <> [] then
      List.iter (fun (m : module_) -> m.method_closures <- List.filter (fun (f, _) -> not (List.memq f !gone)) m.method_closures) p.modules
  end
