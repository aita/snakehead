(* SPDX-License-Identifier: MIT *)
(* A class's own __eq__, and whether it is sure to be True of one object and itself.

   CPython's containers ask whether two items are the same object before they ask ==, and a value has no identity: a class
   whose __eq__ may answer False of an object and itself (always, by a tolerance and an infinity, of a nan) would print another
   line held by value. Such a class is held by reference (Decl.may_be_value). What is sure is read from the tree: isinstance() of
   the class, and == of the same fields of both, none of them a float, or of the same sum of int fields. *)

open Hir
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

(* [fields]: the class's, with their types *)
let sure_of_itself (c : A.classdef) (fields : (string * ty) list) =
  let sure (f : A.funcdef) =
    let a = f.fargs in
    match a.posonlyargs @ a.args with
    | [ self; other ] when f.decorators = [] && (not f.is_async) && a.vararg = None && a.kwarg = None && a.kwonlyargs = [] ->
      let name n (e : A.expr) = match e.desc with A.Name (m, _) -> m = n | _ -> false in
      let isinstance (e : A.expr) = match e.desc with
        | A.Call (g, [ x; k ], []) -> name "isinstance" g && name other.name x && name c.cname k
        | _ -> false in
      let field (x : A.expr) (y : A.expr) = match (x.desc, y.desc) with
        | A.Attribute (o, m), A.Attribute (p, n) ->
          m = n && ((name self.name o && name other.name p) || (name other.name o && name self.name p))
          && (match List.assoc_opt m fields with Some (TFloat | TFixed F32) | None -> false | Some _ -> true)
        | _ -> false in
      (* (a sum of ints that cannot raise, the same of both) *)
      let rec sum (x : A.expr) (y : A.expr) = match (x.desc, y.desc) with
        | A.Constant (A.Int a), A.Constant (A.Int b) -> a = b
        | A.Attribute (_, m), _ -> List.assoc_opt m fields = Some TInt && field x y
        | A.BinOp (a, ((A.Add | A.Sub | A.Mult) as p), b), A.BinOp (c, q, d) -> p = q && sum a c && sum b d
        | A.BinOp (a, ((A.Mod | A.FloorDiv) as p), ({ desc = A.Constant (A.Int n); _ } as b)), A.BinOp (c, q, d) -> p = q && (String.exists (fun ch -> ch >= '1' && ch <= '9') n) && sum a c && sum b d
        | _ -> false in
      let same x y = field x y || sum x y in
      let rec holds (e : A.expr) = match e.desc with
        | A.Constant (A.Bool true) -> true
        | A.BoolOp (A.And, es) -> List.for_all holds es
        | A.Compare ({ desc = A.Tuple xs; _ }, [ A.Eq ], [ { desc = A.Tuple ys; _ } ]) -> List.length xs = List.length ys && List.for_all2 same xs ys
        | A.Compare (x, [ A.Eq ], [ y ]) -> same x y
        | _ -> isinstance e in
      let rec body = function
        | { A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } :: rest -> body rest
        | { A.s = A.If ({ desc = A.UnaryOp (A.Not, t); _ }, [ { A.s = A.Return _; _ } ], []); _ } :: rest -> isinstance t && body rest
        | [ { A.s = A.Return (Some e); _ } ] -> holds e
        | _ -> false in
      body f.body
    | _ -> false in
  let rec all b = List.for_all (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f when f.fname = "__eq__" -> sure f
      | A.Assign (ts, _) -> not (List.exists (fun (t : A.expr) -> match t.desc with A.Name ("__eq__", _) -> true | _ -> false) ts)
      | A.If (_, a, b) -> all a && all b
      | _ -> true) b in
  all c.cbody
