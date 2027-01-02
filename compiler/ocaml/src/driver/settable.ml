(* SPDX-License-Identifier: MIT *)
(* The variables of a program that the modules it loads while it runs may set (`api.LIMIT = 5`): those of the modules that
   modules in [exports] names (docs/design/loading.md, 3).

   Each gets a function in its module, which no one but the loader calls:

       LIMIT = 10              -->    LIMIT: int = 10
                                      def _snk_give_LIMIT(value: int) -> None:
                                          global LIMIT
                                          LIMIT = value

   So all that the compiler works out of the module knows that the variable changes: a name that the program itself binds
   once is a variable there, and no constant. What is given is converted at the call, by the type of the hint, or is a
   TypeError. A Final keeps its value, and a name whose type cannot be written in its module cannot be set.

   The types are those that the program had when it was loaded without this, so it is loaded twice. *)
module A = Syntax.Ast
module Front_units = Semantic.Front_units
open Hir

let prefix = Semantic.Context.loaded_setter

(* The names of a type's hint as Python writes them: those that its module has, or that all have *)
let everywhere = [ "int"; "float"; "bool"; "str"; "bytes"; "bytearray"; "list"; "dict"; "set"; "frozenset"; "tuple"; "None" ]

let hint_of (tree : A.module_) ty =
  let rec plain t = match t with TLiteral (b, _) -> plain b | TMaybe t -> plain t | t -> t in
  let bound = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c -> [ c.cname ]
      | A.ImportFrom (_, names, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) names
      | _ -> []) tree.body in
  let known n = List.mem n everywhere || List.mem n bound in
  match (Syntax.Parse.module_ ("_: " ^ ty_name (plain ty) ^ "\n")).body with
  | [ { s = A.AnnAssign (_, hint, _, _); _ } ]
    when not (Syntax.Ast_walk.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> not (known n) | A.Attribute _ -> true | _ -> false) hint) -> Some hint
  | _ | exception Syntax.Diag.Error _ -> None

let is_final (hint : A.expr) =
  let named (e : A.expr) = match e.desc with A.Name n | A.Attribute (_, n) -> List.mem n [ "Final"; "TypeAlias" ] | _ -> false in
  named hint || (match hint.desc with A.Subscript (e, _) -> named e | _ -> false)

(* What of module [e] may be set, each with the hint of its value (none in dynamic code, which has no type to say).
   [constants]: also the names that the program binds once *)
let names (e : Front_units.export) (tree : A.module_) ~constants =
  let dynamic = Hashtbl.mem Semantic.Types.dynamic_mods e.in_cpp in
  List.filter_map (fun (n, (t : Front_units.export_target), _) ->
      match t with
      | Defined (m, x) when m = e.in_cpp && x = n -> (
        let ty = match Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x) with
          | Some (GVar v) -> Some v.vty
          | Some (GConst c) when constants -> Some c.kty
          | _ -> None in
        let written = List.filter_map (fun (s : A.stmt) -> match s.s with
            | A.AnnAssign ({ desc = A.Name y; _ }, h, _, _) when y = n -> Some (Some h)
            | A.Assign ([ { desc = A.Name y; _ } ], _) when y = n -> Some None
            | _ -> None) tree.body in
        match ty, List.find_map Fun.id written with
        | None, _ -> None
        | Some _, Some h -> if is_final h then None else Some (n, Some h)
        | Some _, None when dynamic -> Some (n, None)
        | Some ty, None -> Option.map (fun h -> (n, Some h)) (hint_of tree ty))
      | _ -> None) e.binds

let with_setters (tree : A.module_) given : A.module_ =
  let hint_for n = Option.join (List.assoc_opt n given) in
  let body = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) when hint_for n <> None ->
        { s with s = A.AnnAssign (t, Option.get (hint_for n), Some v, true) }
      | _ -> s) tree.body in
  (* (a name bound twice at the top has its hint at the first alone) *)
  let seen = Hashtbl.create 8 in
  let body = List.map2 (fun (old : A.stmt) (s : A.stmt) ->
      match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> if Hashtbl.mem seen n then old else (Hashtbl.replace seen n (); s)
      | _ -> s) tree.body body in
  let setter (n, hint) =
    let line = List.fold_left (fun l (s : A.stmt) -> match s.s with
        | (A.Assign ([ { desc = A.Name y; _ } ], _) | A.AnnAssign ({ desc = A.Name y; _ }, _, _, _)) when y = n -> s.sloc
        | _ -> l) A.no_loc tree.body in
    (* (on one line, that of the variable: what is said of it is said there) *)
    let text = Printf.sprintf "%sdef %s%s(value: None) -> None: global %s; %s = value\n" (String.make (max 0 (line.line - 1)) '\n') prefix n n n in
    match (Syntax.Parse.module_ text).body with
    | [ ({ s = A.FunctionDef f; _ } as def) ] ->
      { def with s = A.FunctionDef { f with fargs = { f.fargs with args = List.map (fun (a : A.arg) -> { a with A.annotation = hint }) f.fargs.args } } }
    | _ -> assert false in
  { body = body @ List.map setter given }

type chosen = { file : string; source : string; tree : A.module_; python : string; settable : (string * A.expr option) list }

(* The registered modules of the program just loaded, each with its tree and what of it may be set *)
let modules ~constants =
  List.filter_map (fun (e : Front_units.export) ->
      match if e.shown && e.of_module <> "__main__" && not (Semantic.Enum_twins.is_twin e.of_module) then Hashtbl.find_opt mod_files e.in_cpp else None with
      | None -> None
      | Some file ->
        let source, tree = match !Front_units.given file with Some made -> made | None -> let source = Syntax.Parse.read_file file in (source, Syntax.Parse.module_ source) in
        let settable = names e tree ~constants in
        if settable = [] then None else Some { file; source; tree; python = e.of_module; settable }) !Front_units.exports

(* The program just loaded, loaded anew with the trees that have the setters: without the constants' where it does not compile with
   those, a `case` that names one, and as it was where it does not with any. [prepared chosen] reads what it needs of the program as it
   is now, and gives what loads it *)
type 'a load = { load : unit -> 'a }
let loading prepared =
  let before = !Front_units.given in
  let ready chosen =
    let again = prepared chosen in
    fun () ->
      Fun.protect ~finally:(fun () -> Front_units.given := before) @@ fun () ->
      let trees = List.map (fun c -> (c.file, (c.source, with_setters c.tree c.settable))) chosen in
      Front_units.given := (fun f -> match List.assoc_opt f trees with Some made -> Some made | None -> before f);
      again.load () in
  let all = modules ~constants:true and variables = modules ~constants:false in
  let first = ready all and second = ready variables and last = ready [] in
  match first () with
  | p -> p
  | exception Syntax.Diag.Error _ when all <> [] -> (
    match second () with
    | p -> p
    | exception Syntax.Diag.Error _ when variables <> [] -> last ())
