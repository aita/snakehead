(* SPDX-License-Identifier: MIT *)
(* The @overload defs of the methods in class bodies: taken out of the tree before the checker, so
   that what follows sees one def of each method, its implementation, and kept by the place of that
   def, where declaring the method reads their signatures (Decl.declare_method). A module
   function's stay in the tree (Decl.declare_overloads). *)

module A = Ast

let is_overload (d : A.expr) = match d.desc with
  | A.Name "overload" | A.Attribute ({ desc = A.Name "typing"; _ }, "overload") -> true
  | _ -> false

(* by module and the place of the implementation: the overloads, in order *)
let of_methods : (string * A.loc, A.stmt list) Hashtbl.t = Hashtbl.create 8

let class_body ~md (body : A.stmt list) =
  let stub (s : A.stmt) = match s.s with A.FunctionDef f when List.exists is_overload f.decorators -> Some f.fname | _ -> None in
  if not (List.exists (fun s -> stub s <> None) body) then body
  else begin
    let waiting = ref [] in   (* the name and the overloads read, before their implementation *)
    let missing (n, stubs) =
      Diag.error (List.hd stubs : A.stmt).sloc "the overloads of %s need an implementation: a def of it without @overload after them" n in
    let kept = List.filter (fun (s : A.stmt) ->
        match (stub s, s.s, !waiting) with
        | Some n, _, [ (n', stubs) ] when n = n' -> waiting := [ (n, stubs @ [ s ]) ]; false
        | Some n, _, w -> List.iter missing w; waiting := [ (n, [ s ]) ]; false
        | None, A.FunctionDef f, [ (n, stubs) ] when f.fname = n -> Hashtbl.replace of_methods (md, s.sloc) stubs; waiting := []; true
        | None, _, w -> List.iter missing w; true) body in
    List.iter missing !waiting;
    kept
  end

let module_ ~md (m : A.module_) : A.module_ =
  { A.body = List.map (fun (s : A.stmt) ->
        match s.s with
        | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = class_body ~md c.cbody } }
        | _ -> s) m.body }
