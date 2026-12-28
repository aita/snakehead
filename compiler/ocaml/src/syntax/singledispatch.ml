(* SPDX-License-Identifier: MIT *)
(* functools.singledispatch in dynamic code (stdlib/_dyn_functools.py): the classes that its implementations' hints name. *)

module A = Ast

(* @show.register on a def whose first parameter has a hint, show under functools.singledispatch: @show.register(hint) *)
let registered_by_hint (body : A.stmt list) =
  (* (by the names that the module's imports give it) *)
  let names = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some ("functools" | "_dyn_functools"), als, 0) -> List.filter_map (fun (a : A.alias) -> if a.aname = "singledispatch" then Some (Option.value a.asname ~default:a.aname) else None) als
      | _ -> []) body in
  let is_single (d : A.expr) = match d.desc with A.Name n -> List.mem n names | A.Attribute ({ desc = A.Name _; _ }, "singledispatch") -> true | _ -> false in
  let generic = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when List.exists is_single f.decorators -> Some f.fname | _ -> None) body in
  if generic = [] then body
  else List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ fargs; _ } as f) ->
        let hint = match fargs.posonlyargs @ fargs.args with { A.annotation = Some a; _ } :: _ -> Some a | _ -> None in
        let decorator (d : A.expr) = match d.desc, hint with
          | A.Attribute ({ desc = A.Name n; _ }, "register"), Some a when List.mem n generic -> { d with desc = A.Call (d, [ a ], []) }
          | _ -> d in
        { s with s = A.FunctionDef { f with decorators = List.map decorator f.decorators } }
      | _ -> s) body

let module_ (m : A.module_) : A.module_ = { A.body = registered_by_hint m.body }   (* (before a loaded module's hints are left out) *)
