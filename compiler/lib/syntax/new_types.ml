(* SPDX-License-Identifier: MIT *)
(* `UserId = NewType("UserId", int)` (typing.NewType) at the top of a module, written as the alias
   `UserId: TypeAlias = $NewType.UserId[int]`: the annotation of a type of its own, held as its base
   (Semantic.Types: a Literal type of the base whose one value is the type's name). *)
module A = Ast

let form = "$NewType."

let imported (body : A.stmt list) =
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "typing", als, 0) -> List.exists (fun (a : A.alias) -> a.aname = "NewType" && (a.asname = None || a.asname = Some "NewType")) als
      | _ -> false) body

let error = Diag.error

let module_ (m : A.module_) : A.module_ =
  if not (imported m.body) then m
  else
    { A.body = List.map (fun (s : A.stmt) ->
          match s.s with
          | A.Assign ([ ({ desc = A.Name n; _ } as t) ], ({ desc = A.Call ({ desc = A.Name "NewType"; _ }, args, kws); _ } as call)) ->
            (match args, kws with
             | [ ({ desc = A.Constant (A.Str given); _ } as name); base ], [] ->
               if given <> n then error name.loc "NewType(\"%s\", ...) is assigned to %s: a type checker wants the same name" given n;
               let v = { call with desc = A.Subscript (A.mk (A.Name (form ^ n)) A.no_loc, base) } in
               { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some v, true) }
             | _ -> error call.loc "NewType() takes a name and a type: UserId = NewType(\"UserId\", int)")
          | _ -> s) m.body }
