(* SPDX-License-Identifier: MIT *)
(* The attributes of a class of ordinary code that a method other than __init__ gives a value first:

     def start(self, v: int) -> None:
         self.n = v              # or self.n: int = v

   mypy takes such an assignment as the attribute's declaration. Here a class's body declares it (`n: int`,
   Decl.class_members: a field that may be read before it is set, which is CPython's AttributeError), and this pass writes that
   declaration where a module is loaded: with the hint that the assignment has, or with [mark] in the place of one, whose type
   inference finds from what the attribute is given (Decl; the hint is written on the assignment, Infer.apply). A mark
   that no hint takes the place of declares nothing: what reads the attribute is an error then, as it is without this pass.

   Only of a class whose bases are all classes of the same module (or object): what another one sets is not seen here. Dynamic code
   has its own way (Late_fields). *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let mark = Names.hidden "late_attribute"
let is_mark (ann : A.expr) = ann.desc = A.Name mark

(* The record of the type of the attribute [f] of a class (Implicit) *)
let key ~md cname f = "field@" ^ md ^ "." ^ cname ^ "." ^ f

(* Where an attribute is given a value: a statement that a hint may go on, with the one it has, or a target among several, a loop's
   or a `with`'s, where Python has no place for one (and mypy needs none) *)
type site = On of A.stmt * A.expr option | Among of A.loc
(* The places of the second kind, whose types are not written into the source: by the module's file and place. Lifetime: the process *)
let unwritten : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The attributes of self that a method assigns outside its nested functions *)
let stores (f : A.funcdef) =
  let rec target st (t : A.expr) = match t.desc with
    | A.Attribute ({ desc = A.Name "self"; _ }, x) -> [ (x, Option.value st ~default:(Among t.loc)) ]
    | A.Tuple ts | A.List ts -> List.concat_map (target None) ts
    | A.Starred t -> target None t
    | _ -> [] in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Assign ([ t ], _) -> target (Some (On (s, None))) t
     | A.Assign (ts, _) -> List.concat_map (target None) ts
     | A.AnnAssign (t, ann, Some _, _) -> target (Some (On (s, Some ann))) t
     | A.For (t, _, _, _) -> target None t
     | A.With (items, _) -> List.concat_map (fun (i : A.withitem) -> Option.fold ~none:[] ~some:(target None) i.optional_vars) items
     | A.FunctionDef _ | A.ClassDef _ -> []
     | _ -> [])
    @ (match s.s with A.FunctionDef _ | A.ClassDef _ -> [] | _ -> List.concat_map (List.concat_map stmt) (W.blocks s)) in
  List.concat_map stmt f.body

let decorators (ds : A.expr list) = List.filter_map (fun (d : A.expr) -> W.dotted_name (match d.desc with A.Call (f, _, _) -> f | _ -> d)) ds
(* A method of the objects, whose self is one *)
let takes_self (f : A.funcdef) =
  let names = decorators f.decorators in
  (match f.fargs.posonlyargs @ f.fargs.args with { name = "self"; _ } :: _ -> true | _ -> false)
  && not (List.mem "staticmethod" names || List.mem "classmethod" names)

(* The names that a class's body binds, and those its methods assign to self *)
let body_names (c : A.classdef) = List.concat_map (fun (s : A.stmt) -> match s.s with
    | A.FunctionDef f -> [ f.fname ]
    | A.Assign (ts, _) -> List.concat_map W.target_names ts
    | A.AnnAssign (t, _, _, _) -> W.target_names t
    | _ -> []) c.cbody
let methods (c : A.classdef) = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when takes_self f -> Some f | _ -> None) c.cbody

let module_ (m : A.module_) : A.module_ =
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (c.cname, c) | _ -> None) m.body in
  let class_of n = match List.filter (fun (k, _) -> k = n) classes with [ (_, c) ] -> Some c | _ -> None in
  (* a class with those above it; None where one is not of the module *)
  let rec chain seen (c : A.classdef) =
    if List.memq c seen || List.length seen > 50 then None
    else List.fold_left (fun acc (b : A.expr) -> match acc, b.desc with
        | None, _ -> None
        | Some _, A.Name "object" -> acc
        | Some cs, A.Name n -> Option.bind (class_of n) (fun b -> Option.map (fun more -> cs @ more) (chain (c :: seen) b))
        | _ -> None) (Some [ c ]) c.bases in
  let plain (c : A.classdef) =
    c.ctype_params = [] && c.keywords = []
    && not (List.exists (fun n -> List.mem n [ "dataclass"; "dataclasses.dataclass" ]) (decorators c.cdecorators))
    && not (List.exists (fun n -> List.mem n [ "__slots__"; "__getattr__"; "__getattribute__"; "__setattr__" ]) (body_names c)) in
  let late (c : A.classdef) : A.stmt list =
    match chain [] c with
    | Some cs when List.for_all plain cs ->
      let init (c : A.classdef) = List.concat_map (fun (f : A.funcdef) -> if f.fname = "__init__" then List.map fst (stores f) else []) (methods c) in
      let above = List.filter (fun k -> k != c) cs in
      let taken = List.concat_map (fun k -> body_names k @ init k) cs @ List.concat_map (fun k -> List.concat_map (fun f -> List.map fst (stores f)) (methods k)) above in
      let given = List.concat_map (fun (f : A.funcdef) -> if f.fname = "__init__" then [] else stores f) (methods c) in
      let names = List.fold_left (fun acc (x, _) -> if List.mem x acc || List.mem x taken then acc else acc @ [ x ]) [] given in
      List.filter_map (fun x ->
          let sites = List.filter_map (fun (y, st) -> if y = x then Some st else None) given in
          let hinted = List.find_map (function On (s, Some a) -> Some (s, a) | _ -> None) sites in
          let bare = List.find_map (function On (s, None) -> Some s | _ -> None) sites in
          let declare (s : A.stmt) ann = { s with s = A.AnnAssign (A.mk (A.Name x) s.sloc, ann, None, true) } in
          match hinted, bare, sites with
          | Some (s, ann), _, _ -> Some (declare s ann)
          | None, Some s, _ -> Some (declare s (A.mk (A.Name mark) s.sloc))
          | None, None, Among l :: _ ->
            Hashtbl.replace unwritten (!Syntax.Diag.file, l) ();
            Some (declare { A.s = A.Pass; sloc = l } (A.mk (A.Name mark) l))
          | None, None, _ -> None) names
    | _ -> [] in
  (* (the assignment whose hint the class's body has now) *)
  let rec without at (s : A.stmt) = match s.s with
    | A.AnnAssign (t, _, Some v, _) when List.mem s.sloc at -> { s with s = A.Assign ([ t ], v) }
    | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map (without at) f.body } }
    | A.If (c, b, o) -> { s with s = A.If (c, List.map (without at) b, List.map (without at) o) }
    | A.While (c, b, o) -> { s with s = A.While (c, List.map (without at) b, List.map (without at) o) }
    | A.For (t, it, b, o) -> { s with s = A.For (t, it, List.map (without at) b, List.map (without at) o) }
    | A.With (it, b) -> { s with s = A.With (it, List.map (without at) b) }
    | A.Try (b, hs, o, f) ->
      { s with s = A.Try (List.map (without at) b, List.map (fun (h : A.handler) -> { h with hbody = List.map (without at) h.hbody }) hs,
                          List.map (without at) o, List.map (without at) f) }
    | A.Match (x, cases) -> { s with s = A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = List.map (without at) c.mbody }) cases) }
    | _ -> s in
  if classes = [] then m
  else { A.body = List.map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c -> (match late c with
          | [] -> s
          | ds ->
            let at = List.map (fun (d : A.stmt) -> d.sloc) ds in
            { s with s = A.ClassDef { c with cbody = ds @ List.map (without at) c.cbody } })
      | _ -> s) m.body }
