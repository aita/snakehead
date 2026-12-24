(* SPDX-License-Identifier: MIT *)
(* A module as the REPL checks it once the device has its code: its functions without their bodies.
   Each chunk is checked with the modules it uses, and what they are to it is their signatures and
   classes. The bodies are most of the work, and give no code any more. A body stays where it says
   something of its own beyond them. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* Whether nothing outside [f] depends on its body: not that of a generator (whether it yields makes
   it one), of a generic function (compiled for each new type), of one that binds a module's or an
   object's names, or of one that a decorator rewrites. *)
let closed ~is_method (f : A.funcdef) =
  let plain (d : A.expr) = match d.desc with A.Name ("staticmethod" | "classmethod" | "property" | "override" | "final") -> true | _ -> false in
  let rec yields (e : A.expr) =
    match e.desc with A.Yield _ | A.YieldFrom _ | A.Await _ -> true | A.Lambda _ -> false | _ -> List.exists yields (W.children e) in
  let rec binds (e : A.expr) = match e.desc with
    | A.Attribute _ -> true
    | A.Tuple xs | A.List xs -> List.exists binds xs
    | A.Starred x -> binds x
    | _ -> false in
  let rec open_ (s : A.stmt) =
    List.exists yields (W.stmt_exprs s)
    || (match s.s with
        | A.Global _ | A.Import _ | A.ImportFrom _ -> true
        | A.Assign (ts, _) -> is_method && List.exists binds ts
        | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> is_method && binds t
        | A.FunctionDef d -> List.exists open_ d.body
        | A.ClassDef _ -> true
        | _ -> false)
    || List.exists (List.exists open_) (W.blocks s) in
  f.type_params = [] && (not f.is_async) && List.for_all plain f.decorators && not (List.exists open_ f.body)

let without_body (s : A.stmt) (f : A.funcdef) =
  let l = s.sloc in
  let gives = match f.returns with Some r -> not (A.is_none_type r) | None -> Semantic.Dynamic.returns_value f.body in
  let body =
    if gives then { A.s = A.Return (Some (A.mk (A.Name Semantic.Dynamic.stub_name) l)); sloc = l }
    else { A.s = A.Pass; sloc = l } in
  { s with s = A.FunctionDef { f with body = [ body ] } }

(* [on_device n]: whether the device has the module's function or class n *)
let of_module ~on_device (body : A.stmt list) =
  let special n = n = "__init__" || n = "__post_init__" || n = "__new__" in
  List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f when on_device f.fname && closed ~is_method:false f -> without_body s f
      | A.ClassDef c when c.ctype_params = [] && c.cdecorators = [] && on_device c.cname ->
        { s with s = A.ClassDef { c with cbody = List.map (fun (m : A.stmt) ->
              match m.s with
              | A.FunctionDef f when (not (special f.fname)) && closed ~is_method:true f && not (List.exists (fun (d : A.expr) -> d.desc = A.Name "abstractmethod") f.decorators) ->
                without_body m f
              | _ -> m) c.cbody } }
      | _ -> s) body
