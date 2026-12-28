(* SPDX-License-Identifier: MIT *)
(* The hints of dynamic code that count as none (docs/no-hints.md, "Hints that say nothing").

   CPython reads no hint as a program runs. In a module that did not pass as an ordinary one, a hint whose type cannot be made
   (`n: range`, an Iterable as a field) is dropped, the whole hint of that one name, which is as one without; and so is one of a type as which no
   Any can be read, where an Any is given (`words: list[list[bytes]] = found`).
   So is the result's hint of a function that never gives a value (`-> Parser` of one without a `return p`).
   Any other hint whose type can be made keeps its meaning, and one that the program contradicts is an error. In a class body the field stays, of any value, and so do ClassVar,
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

(* Whether the statements of a function give [n] a hint and never a value *)
let only_declared (f : A.funcdef) n =
  let rec bare (s : A.stmt) = match s.s with
    | A.AnnAssign ({ desc = A.Name x; _ }, _, None, _) when x = n -> 1
    | A.FunctionDef _ | A.ClassDef _ -> 0
    | _ -> List.fold_left (List.fold_left (fun k s -> k + bare s)) 0 (W.blocks s) in
  let a = f.fargs in
  not (List.exists (fun (x : A.arg) -> x.name = n) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg))
  && W.binding_sites f.body n = List.fold_left (fun k s -> k + bare s) 0 f.body

(* The module without them *)
let without path (m : A.module_) : A.module_ =
  if not (Hashtbl.fold (fun (p, _) _ any -> any || p = path) dropped false) then m
  else begin
    let hint = function Some h when gone path h -> None | h -> h in
    let any (h : A.expr) = { h with desc = A.Name "Any" } in
    let arg (a : A.arg) = { a with annotation = hint a.annotation } in
    (* (within: the function around, none in a class or at the top) *)
    let rec stmts ?within ~in_class ss = List.concat_map (fun (s : A.stmt) -> match s.s with
        (* (`y: range` alone makes y the function's own, which a read before a value finds unbound) *)
        | A.AnnAssign (({ desc = A.Name n; _ } as t), h, None, _) when gone path h && Option.fold ~none:false ~some:(fun f -> only_declared f n) within ->
          [ { s with s = A.Assign ([ t ], { h with desc = A.Constant A.None_ }) }; { s with s = A.Delete [ t ] } ]
        | _ -> [ stmt ?within ~in_class s ]) ss
    and stmt ?within ~in_class (s : A.stmt) : A.stmt =
      match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
        { s with s = A.FunctionDef { f with fargs; returns = hint f.returns; body = stmts ~within:f ~in_class:false f.body } }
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
      | _ -> W.map_blocks (stmts ?within ~in_class) s in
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

(* An Any where a value of the hint's type is expected, of a type that no Any is read as (a list of lists: a copy of it would be another
   list): the hint of the name it is assigned to, or of the function that returns it. *)
let unreadable (file, (l : A.loc), msg, _) =
  match tree file with
  | Some (path, m) when String.starts_with ~prefix:Types.any_unread msg ->
    let l = A.written_there l in
    (* (at the value, or at the statement) *)
    let there (s : A.loc) (v : A.expr) = Anys.at v.loc = Anys.at l || Anys.at s = Anys.at l in
    (match Anys.find path None [] m.body l with
     | Some ({ s = A.Return (Some v); sloc }, fn :: _) when there sloc v ->
       (match fn.f.returns with Some h -> drop path h (Printf.sprintf "the result of %s()" fn.f.fname) msg | None -> false)
     | Some ({ s = A.AnnAssign ({ desc = A.Name n; _ }, h, Some v, _); sloc }, _) when there sloc v -> drop path h n msg
     | Some ({ s = A.Assign ([ { desc = A.Name n; _ } ], v); sloc }, fns) when there sloc v ->
       let body, args = match fns with
         | fn :: _ -> let a = fn.f.fargs in (fn.f.body, a.posonlyargs @ a.args @ a.kwonlyargs)
         | [] -> (m.body, []) in
       let rec declared (s : A.stmt) = match s.s with
         | A.AnnAssign ({ desc = A.Name x; _ }, h, _, _) when x = n -> [ h ]
         | _ -> List.concat_map (List.concat_map declared) (W.blocks s) in
       List.exists (fun h -> drop path h n msg)
         (List.filter_map (fun (x : A.arg) -> if x.name = n then x.annotation else None) args @ List.concat_map declared body)
     | _ -> false)
  | _ -> false

(* `-> T` of a function that never gives a value, neither by a return nor by a yield, and runs to its end: CPython's gives None.
   (One that gives a value on some path and none on another stays an error: the hint says something of it.) *)
let no_result (file, (l : A.loc), msg, _) =
  match tree file with
  | Some (path, m) when Defassign.is_no_result msg ->
    let gives (f : A.funcdef) =
      let rec stmt (s : A.stmt) = match s.s with
        | A.Return (Some { desc = A.Constant A.None_; _ }) -> false
        | A.Return (Some _) -> true
        | A.FunctionDef _ | A.ClassDef _ -> false
        | _ -> List.exists (List.exists stmt) (W.blocks s) in
      Anys.yields f.body || List.exists stmt f.body in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef ({ returns = Some h; _ } as f) when Anys.at (A.written s.sloc) = Anys.at (A.written l) && not (gives f) ->
        drop path h (Printf.sprintf "the result of %s()" f.fname) msg
      | A.FunctionDef f -> List.exists stmt f.body
      | A.ClassDef c -> List.exists stmt c.cbody
      | _ -> List.exists (List.exists stmt) (W.blocks s) in
    List.exists stmt m.body
  | _ -> false

(* The lines of `--show-inferred` *)
let lines ~file path =
  Hashtbl.fold (fun (p, (line, col)) (what, why) acc -> if p = path then ((line, col), what, why) :: acc else acc) dropped []
  |> List.sort compare
  |> List.map (fun ((line, col), what, why) -> Printf.sprintf "%s:%d:%d: hint dropped: of %s, because %s" file line (col + 1) what why)
