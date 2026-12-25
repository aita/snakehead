(* SPDX-License-Identifier: MIT *)
(* A module's __file__ (docs/design/build-kinds.md, section 7). In a program that runs from its source
   tree (snakehead run, a dev build), the source's own path, absolute, as CPython gives it. In one
   built to be moved, where the source would be beside the files laid with the program
   (application(data=...)): stdlib/snakehead_place.py's _program_file(NAME), found when it runs; the
   path on this machine is then nowhere in the program. *)

module A = Ast

(* Whether the program is built to be moved. Set by the driver before the program is loaded. *)
let moved = ref false

(* The project file's directory, absolute: a module inside it is named from there, as its data is *)
let project_dir : string option ref = ref None

(* The names given to _program_file, whose directories are laid with the data. Reset for each program. *)
let named : string list ref = ref []

(* [path] absolute, with no . or .. in it *)
let absolute path =
  let path = if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path else path in
  let path = if Sys.win32 then String.map (fun c -> if c = '\\' then '/' else c) path else path in
  let parts = List.fold_left (fun acc p -> match p, acc with
      | ".", _ -> acc
      | "", _ :: _ -> acc
      | "..", _ :: (_ :: _ as up) -> up
      | "..", _ -> acc
      | _ -> p :: acc) [] (String.split_on_char '/' path) in
  match List.rev parts with
  | [ "" ] -> "/"
  | parts -> String.concat "/" parts

(* The name of the module [pyname] at [path] in the program: from the project's directory, or from
   the directory it was found in *)
let name ~pyname path =
  let path = absolute path in
  let under d = let d = if String.ends_with ~suffix:"/" d then d else d ^ "/" in
    if String.starts_with ~prefix:d path then Some (String.sub path (String.length d) (String.length path - String.length d)) else None in
  match Option.bind !project_dir (fun d -> under (absolute d)) with
  | Some n -> n
  | None ->
    let parts = List.rev (String.split_on_char '/' path) in
    let is_package = match parts with "__init__.py" :: _ -> not (String.ends_with ~suffix:"__init__" pyname) | _ -> false in
    let n = List.length (String.split_on_char '.' pyname) + (if is_package then 1 else 0) in
    String.concat "/" (List.rev (List.filteri (fun i _ -> i < n) parts))

let expand ~pyname ~path (m : A.module_) : A.module_ =
  if not (Implicit_import.reads "__file__" m.body) || Implicit_import.binds "__file__" m.body then m
  else begin
    let native p = if Sys.win32 then String.map (fun c -> if c = '/' then '\\' else c) p else p in
    let text s loc = A.mk (A.Constant (A.Str s)) loc in
    let value = if !moved then name ~pyname path else native (absolute path) in
    if !moved && not (List.mem value !named) then named := value :: !named;
    let expr (e : A.expr) = match e.desc with
      | A.Name "__file__" when !moved -> { e with desc = A.Call (A.mk (A.Name "_program_file") e.loc, [ text value e.loc ], []) }
      | A.Name "__file__" -> { e with desc = A.Constant (A.Str value) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt expr) m.body in
    { A.body = if !moved then Implicit_import.add ~m:"snakehead_place" "_program_file" body else body }
  end
