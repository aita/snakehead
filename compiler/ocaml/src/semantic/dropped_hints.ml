(* SPDX-License-Identifier: MIT *)
(* The hints of dynamic code that count as none (docs/no-hints.md, "Hints that say nothing").

   CPython reads no hint as a program runs. In a module that did not pass as an ordinary one, a hint is dropped, and its name is
   as one without:
   - where its type cannot be made (`n: range`, a class that is not imported): the whole hint of that one name;
   - where the checker proves it wrong, and nothing else helps: a function with `-> T` that can reach its end, a value of
     another type returned, or assigned to the name. (With --pedantic that stays the error it is.)
   A hint whose type can be made keeps its meaning otherwise. In a class body the field stays, of any value, and so do ClassVar,
   InitVar and Final around the type. Each one dropped is told of by `--show-inferred` (Anys_report).

   The program is loaded again without them, as with the names that become Anys (Front.load_program). *)
open Syntax
module A = Ast
module W = Ast_walk

(* By the module's path and the hint's place: whose it is, and why. Lifetime: one program. *)
let dropped : (string * (int * int), string * string) Hashtbl.t = Hashtbl.create 4
(* The trees of the program's dynamic modules, by path, with the name errors give each (Anys.trees has not those whose every
   name is an Any) *)
let trees : (string, string * A.module_) Hashtbl.t = Hashtbl.create 4
let reset () = Hashtbl.reset dropped; Hashtbl.reset trees

(* what a wrapper holds: `ClassVar[T]` *)
let inner (h : A.expr) = match h.desc with
  | A.Subscript ({ desc = A.Name ("ClassVar" | "InitVar" | "Final") | A.Attribute (_, ("ClassVar" | "InitVar" | "Final")); _ }, t) -> Some t
  | _ -> None

(* (a function's copy for a constant has its hints at places of their own: as they are written) *)
let key path (h : A.expr) = (path, Anys.at (A.written h.loc))
let gone path h = Hashtbl.mem dropped (key path h)

(* The module without them *)
let without path (m : A.module_) : A.module_ =
  if not (Hashtbl.fold (fun (p, _) _ any -> any || p = path) dropped false) then m
  else begin
    let hint = function Some h when gone path h -> None | h -> h in
    let any (h : A.expr) = { h with desc = A.Name "Any" } in
    let arg (a : A.arg) = { a with annotation = hint a.annotation } in
    let rec stmt ~in_class (s : A.stmt) : A.stmt =
      match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
        { s with s = A.FunctionDef { f with fargs; returns = hint f.returns; body = List.map (stmt ~in_class:false) f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (stmt ~in_class:true) c.cbody } }
      | A.AnnAssign (t, h, v, simple) -> (
        match inner h with
        | Some i when gone path i ->
          let class_var = match h.desc with A.Subscript ({ desc = A.Name n | A.Attribute (_, n); _ }, _) -> n = "ClassVar" | _ -> false in
          if class_var && v <> None then { s with s = A.Assign ([ t ], Option.get v) } else
          { s with s = A.AnnAssign (t, (match h.desc with A.Subscript (w, _) -> { h with desc = A.Subscript (w, any i) } | _ -> h), v, simple) }
        | _ when not (gone path h) -> s
        | _ when in_class -> { s with s = A.AnnAssign (t, any h, v, simple) }
        | _ -> { s with s = (match v with Some v -> A.Assign ([ t ], v) | None -> A.Pass) })
      | _ -> W.map_blocks (List.map (stmt ~in_class)) s in
    { A.body = List.map (stmt ~in_class:false) m.body }
  end

(* The hints of a module, each with whose it is *)
let hints (m : A.module_) =
  let out = ref [] in
  let add what (h : A.expr) = out := (Option.value (inner h) ~default:h, what) :: !out in
  let rec stmt (s : A.stmt) =
    match s.s with
    | A.FunctionDef f ->
      let a = f.fargs in
      List.iter (fun (x : A.arg) -> Option.iter (add (Printf.sprintf "%s of %s()" x.name f.fname)) x.annotation)
        (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg);
      Option.iter (add (Printf.sprintf "the result of %s()" f.fname)) f.returns;
      List.iter stmt f.body
    | A.ClassDef c -> List.iter stmt c.cbody
    | A.AnnAssign (t, h, _, _) ->
      add (match t.desc with A.Name n | A.Attribute (_, n) -> n | _ -> "a name") h
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  !out

let holds (l : A.loc) (h : A.expr) =
  let o = A.written h.loc and l = A.written l in
  (o.line, o.col) <= (l.line, l.col) && (l.line, l.col) < (o.end_line, o.end_col)

let drop path (h : A.expr) what why =
  let h = Option.value (inner h) ~default:h in
  if gone path h || h.desc = A.Name "Any" then false
  else (Hashtbl.replace dropped (key path h) (what, why); true)

let tree file = Hashtbl.fold (fun path (d, m) acc -> if d = file then Some (path, m) else acc) trees None

(* An error of a hint itself: its type cannot be made. (One of a class's ClassVar[T] is dropped with the ClassVar where the
   value says all: `kinds = range(3)`) *)
let unmade (file, (l : A.loc), msg, _) =
  match tree file with
  | None -> false
  | Some (path, m) ->
    (match List.find_opt (fun (h, _) -> holds l h) (hints m) with
     | Some (h, what) -> drop path h what msg
     | None -> false)

(* An error that proves a hint wrong; [end_without]: whether whatever the types of the names are *)
let end_without (_, _, msg, _) =
  let sub = "can reach its end without returning a " in
  let n = String.length sub in
  let rec go i = i + n <= String.length msg && (String.sub msg i n = sub || go (i + 1)) in go 0
let proved_wrong ((file, (l : A.loc), msg, _) as failure) =
  match tree file with
  | None -> false
  | Some _ when Diag.is_pedantic file -> false
  | Some (path, m) ->
    let l = A.written_there l in
    let result (f : A.funcdef) = match f.returns with
      | Some h -> drop path h (Printf.sprintf "the result of %s()" f.fname) msg
      | None -> false in
    let there (v : A.expr) = Anys.at v.loc = Anys.at l in
    if end_without failure then begin
      let rec def (s : A.stmt) = match s.s with
        | A.FunctionDef f -> (Anys.at s.sloc = Anys.at l && result f) || List.exists def f.body
        | A.ClassDef c -> List.exists def c.cbody
        | _ -> List.exists (List.exists def) (W.blocks s) in
      List.exists def m.body
    end
    else if not (String.starts_with ~prefix:"expected " msg) then false
    else match Anys.find path None [] m.body l with
      | Some ({ s = A.Return (Some v); _ }, fn :: _) when there v -> result fn.f
      | Some ({ s = A.AnnAssign ({ desc = A.Name n; _ }, h, Some v, _); _ }, _) when there v -> drop path h n msg
      | Some ({ s = A.Assign ([ { desc = A.Name n; _ } ], v); _ }, fns) when there v ->
        let body, args = match fns with
          | fn :: _ -> let a = fn.f.fargs in (fn.f.body, a.posonlyargs @ a.args @ a.kwonlyargs)
          | [] -> (m.body, []) in
        let rec declared (s : A.stmt) = match s.s with
          | A.AnnAssign ({ desc = A.Name x; _ }, h, _, _) when x = n -> [ h ]
          | _ -> List.concat_map (List.concat_map declared) (W.blocks s) in
        List.exists (fun h -> drop path h n msg)
          (List.filter_map (fun (x : A.arg) -> if x.name = n then x.annotation else None) args @ List.concat_map declared body)
      | _ -> false

(* The lines of `--show-inferred` *)
let lines ~file path =
  Hashtbl.fold (fun (p, (line, col)) (what, why) acc -> if p = path then ((line, col), what, why) :: acc else acc) dropped []
  |> List.sort compare
  |> List.map (fun ((line, col), what, why) -> Printf.sprintf "%s:%d:%d: hint dropped: of %s, because %s" file line (col + 1) what why)
