(* SPDX-License-Identifier: MIT *)
(* `super(C, self)` in a method of the class C whose first parameter is self: super(), which means the same. (Any
   other form stays as it is written, and is refused.) *)
open Syntax
module A = Ast

let module_ (m : A.module_) : A.module_ =
  let method_ cls (f : A.funcdef) =
    let a = f.fargs in
    match a.posonlyargs @ a.args with
    | { name = self; _ } :: _ when not (Hashtbl.mem (Ast_walk.assigned_names f.body) self || Hashtbl.mem (Ast_walk.assigned_names f.body) cls
                                        || List.exists (fun (x : A.arg) -> x.name = cls) (a.posonlyargs @ a.args @ a.kwonlyargs)) ->
      let plain (e : A.expr) = match e.desc with
        | A.Call (({ desc = A.Name "super"; _ } as s), [ { desc = A.Name c; _ }; { desc = A.Name x; _ } ], []) when c = cls && x = self ->
          { e with desc = A.Call (s, [], []) }
        | _ -> e in
      { f with body = List.map (Ctxmgr.map_stmt plain) f.body }
    | _ -> f in
  let named n (s : A.stmt) = match s.s with A.ClassDef c -> c.cname = n | _ -> false in
  { A.body = List.map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c when List.length (List.filter (named c.cname) m.body) = 1 && not (Hashtbl.mem (Ast_walk.assigned_names m.body) "super") ->
          { s with s = A.ClassDef { c with cbody = List.map (fun (b : A.stmt) -> match b.s with
                | A.FunctionDef f -> { b with s = A.FunctionDef (method_ c.cname f) }
                | _ -> b) c.cbody } }
        | _ -> s) m.body }
