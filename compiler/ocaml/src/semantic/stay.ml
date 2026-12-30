(* SPDX-License-Identifier: MIT *)
(* Names of dynamic code that become Anys, put into the trees of the load under way (docs/design/flow-types.md, 17).

   An error of a run of the inference makes names Anys (Anys), and the program was then loaded again, all of it, to have them in its
   trees. Where each of them is a parameter, a local or a result of a function that is found in the trees, they are written there as they
   are, and the inference runs again in the same load. When a run ends without a new one, Infer.run raises Settled, and
   the program is loaded from the start with all of them: what counts is that load, as before.

   SNAKEHEAD_STAY=0 is without. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

let enabled = lazy (Sys.getenv_opt "SNAKEHEAD_STAY" <> Some "0")

exception Settled

(* Whether the inference goes on in this load after the exception (Front.load_program): asked where a run ends with it *)
let ask : (exn -> bool) ref = ref (fun _ -> false)

(* The names to write, by the module's path and the function's place *)
let wanted : (string * (int * int), string option) Hashtbl.t = Hashtbl.create 16   (* (None: its result) *)

(* The functions of the trees as they are checked, by path and place: set before the inference (Front.load_program_once) *)
let functions : (string * (int * int), A.funcdef) Hashtbl.t = Hashtbl.create 64
let note path (m : A.module_) =
  let rec stmt (s : A.stmt) = match s.s with
    | A.FunctionDef f -> Hashtbl.replace functions (path, Anys.at s.sloc) f; List.iter stmt f.body
    | A.ClassDef c -> List.iter stmt c.cbody
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body

let own_params (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs

let may keys =
  Lazy.force enabled && keys <> [] && not (Hashtbl.fold (fun p _ any -> any || Hashtbl.mem Anys.whole p) Anys.trees false) && begin
    let place = function
      | Anys.Local (p, at, n) -> (
        match Hashtbl.find_opt functions (p, at) with
        | Some f when not (List.exists (fun (x : A.arg) -> x.name = n) (Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg)) -> Some ((p, at), Some n)
        | _ -> None)
      | Anys.Result (p, at) -> (
        match Hashtbl.find_opt functions (p, at) with
        | Some f when f.returns = None && not (Dynamic.is_dunder f.fname) -> Some ((p, at), None)
        | _ -> None)
      | _ -> None in
    (* (a display is looked up as it is checked: nothing is written for it) *)
    let keys = List.filter (function Anys.Display _ -> false | _ -> true) keys in
    let found = List.map place keys in
    List.for_all Option.is_some found && (List.iter (function Some (k, v) -> Hashtbl.add wanted k v | None -> ()) found; true)
  end

(* The tree with the names wanted written into it *)
let put path (m : A.module_) : A.module_ =
  let any = Dynamic.any_ann in
  let func at (f : A.funcdef) =
    match Hashtbl.find_all wanted (path, at) with
    | [] -> f
    | names ->
      let names = List.sort_uniq compare names in
      let is n = List.mem (Some n) names in
      let arg (x : A.arg) = if x.annotation = None && is x.name then { x with annotation = Some (any x.aloc) } else x in
      let a = f.fargs in
      let params = List.map (fun (x : A.arg) -> x.name) (own_params f) in
      let loc = match f.body with s :: _ -> s.A.sloc | [] -> A.no_loc in
      let locals = List.filter_map (function Some n when not (List.mem n params) -> Some (Dynamic.local_declaration loc n) | _ -> None) names in
      let returns, falls = if not (List.mem None names) then (f.returns, []) else Dynamic.any_result f in
      { f with fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs };
               returns; body = locals @ f.body @ falls } in
  let rec stmt (s : A.stmt) = match s.s with
    | A.FunctionDef f -> { s with s = A.FunctionDef (func (Anys.at s.sloc) { f with body = List.map stmt f.body }) }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
    | A.If (c, a, b) -> { s with s = A.If (c, List.map stmt a, List.map stmt b) }
    | A.For (t, it, a, b) -> { s with s = A.For (t, it, List.map stmt a, List.map stmt b) }
    | A.While (c, a, b) -> { s with s = A.While (c, List.map stmt a, List.map stmt b) }
    | A.With (items, a) -> { s with s = A.With (items, List.map stmt a) }
    | A.Try (a, hs, b, c) -> { s with s = A.Try (List.map stmt a, List.map (fun (h : A.handler) -> { h with hbody = List.map stmt h.hbody }) hs, List.map stmt b, List.map stmt c) }
    | _ -> s in
  if Hashtbl.fold (fun (p, _) _ any -> any || p = path) wanted false then { body = List.map stmt m.body } else m

let start () = Hashtbl.reset wanted; Hashtbl.reset functions
