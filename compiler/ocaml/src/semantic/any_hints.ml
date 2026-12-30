(* SPDX-License-Identifier: MIT *)
(* `Any` as a hint in an ordinary module (docs/design/flow-types.md, 19).

   A name whose hint is Any is held in a box. Where the flow of types (Flow) sees that it is only ever given values of one type, that
   type is written in the hint's place, `list[Any]` as a `list[int]`: once the program has passed as it is written, which says what
   compiles and what is warned of (Front.load_program). One that does not pass so is the program as it is written.

   The sets are exact (an int and a float are no float), so no value is converted that was none before. Left as they are: the fields
   of a dataclass and the like, whose hints are their declaration, and a module that asks for its hints when it runs.
   SNAKEHEAD_TYPED_ANY=0 is without this. *)
open Syntax
module A = Ast

let kept = Sys.getenv_opt "SNAKEHEAD_TYPED_ANY" <> Some "0"

(* Whether the load is the one that writes them (Front.load_program) *)
let filling = ref false
(* Whether an ordinary module of the program has such hints *)
let seen = ref false

(* typing's Any in a module, by its names there *)
let names (m : A.module_) =
  List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "typing", names, _) -> List.filter_map (fun (a : A.alias) -> if a.aname = "Any" then Some (Option.value a.asname ~default:"Any") else None) names
      | _ -> []) m.body

let asks_hints (m : A.module_) =
  let asks (e : A.expr) = match e.desc with
    | A.Name n | A.Attribute (_, n) -> List.mem n [ "__annotations__"; "get_type_hints"; "get_annotations"; "signature"; "__annotate__"; "deepcopy" ]
    | _ -> false in
  let rec block b = List.exists (fun (s : A.stmt) -> List.exists (Ast_walk.exists_expr asks) (Ast_walk.own_exprs s) || List.exists block (Ast_walk.blocks s)) b in
  block m.body

let has_any any (hint : A.expr) = Ast_walk.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> List.mem n any | _ -> false) hint

(* Whether the module has such hints at all *)
let has (m : A.module_) = kept && (match names m with
    | [] -> false
    | any ->
      let rec stmt (s : A.stmt) = match s.s with
        | A.FunctionDef f ->
          let a = f.fargs in
          List.exists (has_any any) (Option.to_list f.returns @ List.filter_map (fun (x : A.arg) -> x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs)) || List.exists stmt f.body
        | A.AnnAssign (_, h, _, _) -> has_any any h
        | _ -> List.exists (List.exists stmt) (Ast_walk.blocks s) in
      List.exists stmt m.body && not (asks_hints m))

(* A type of the solver that takes the place of the hint: one type, or it and None *)
let one_type any (hint : A.expr) text =
  let bare = if String.ends_with ~suffix:" | None" text then String.sub text 0 (String.length text - 7) else text in
  let optional = bare <> text in
  let may_be_none = match hint.desc with A.Name _ -> true | A.BinOp (_, A.BitOr, _) -> true | A.Subscript ({ desc = A.Name "Optional"; _ }, _) -> true | _ -> false in
  let shape = match hint.desc with
    | A.Subscript ({ desc = A.Name n; _ }, _) when n <> "Optional" -> Some n
    | A.BinOp ({ desc = A.Subscript ({ desc = A.Name n; _ }, _); _ }, A.BitOr, _) -> Some n
    | _ -> None in
  has_any any hint && not (String.contains bare '|') && bare <> "None" && not (String.contains bare '(')
  && not (Infer.mentions bare "Any" || Infer.mentions bare "Callable" || Infer.mentions bare "object")
  && (not optional || may_be_none)
  && (match shape with Some n -> String.starts_with ~prefix:(n ^ "[") bare | None -> true)

(* [solving]: the tree that is solved, where a hint with an Any in it says as much as one that is Any *)
let module_ ?(solving = false) ~path (m : A.module_) : A.module_ =
  let any = names m in
  let hint key (old : A.expr) = match key with
    | Some _ when solving && has_any any old -> A.mk (A.Name (List.hd any)) old.loc
    | Some k when has_any any old -> (match Flow.found_hint k with
        | Some t when one_type any old t -> Infer.ann_expr old.loc t
        | _ -> old)
    | _ -> old in
  let global_names = ref [] in
  let rec stmt ~fn ~cls (s : A.stmt) : A.stmt = match s.s with
    | A.FunctionDef f when f.type_params <> [] || List.exists (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "classmethod" | "property") -> false | _ -> true) f.decorators -> s
    | A.FunctionDef f ->
      let at = Anys.at s.sloc in
      let arg (x : A.arg) = { x with annotation = Option.map (hint (Some (`Name (Anys.Local (path, at, x.name))))) x.annotation } in
      let a = f.fargs in
      let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs } in
      let returns = if f.is_async || Anys.yields f.body then f.returns else Option.map (hint (Some (`Name (Anys.Result (path, at))))) f.returns in
      let saved = !global_names in
      global_names := List.map fst (Ast_walk.global_decls f.body) @ Ast_walk.nonlocal_names f.body;
      let body = List.map (stmt ~fn:(Some at) ~cls) f.body in
      global_names := saved;
      { s with s = A.FunctionDef { f with fargs; returns; body } }
    | A.ClassDef c when c.cdecorators <> [] || c.ctype_params <> [] || c.bases <> [] && List.exists (fun (b : A.expr) -> match b.desc with A.Name n -> List.mem n [ "Protocol"; "NamedTuple"; "TypedDict"; "Enum" ] | _ -> true) c.bases -> s
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (stmt ~fn:None ~cls:(Some (Anys.at s.sloc))) c.cbody } }
    | A.AnnAssign (t, h, v, simple) ->
      let key = match t.desc, fn, cls with
        | A.Name n, Some at, _ when not (List.mem n !global_names) -> Some (`Name (Anys.Local (path, at, n)))
        | A.Name n, None, None -> Some (`Name (Anys.Global (path, n)))
        | A.Name n, None, Some at -> Some (`Field (path, at, n))
        | A.Attribute ({ desc = A.Name "self"; _ }, x), Some _, Some at -> Some (`Field (path, at, x))
        | _ -> None in
      { s with s = A.AnnAssign (t, hint key h, v, simple) }
    | _ -> Ast_walk.map_blocks (List.map (stmt ~fn ~cls)) s in
  { A.body = List.map (stmt ~fn:None ~cls:None) m.body }
