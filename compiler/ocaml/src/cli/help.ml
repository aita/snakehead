(* SPDX-License-Identifier: MIT *)
(* help(x) at the REPL's prompt: a definition's signature and docstring, laid out as CPython's pydoc
   does. The text comes from where the definition was written: a chunk of the session, or a
   module's file. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* Where definitions are from: a text and the module it is *)
type source = { lines : string array; module_ : string }

let source ~module_ text = { lines = Array.of_list (String.split_on_char '\n' text); module_ }

(* The text at a place, its lines joined *)
let text src (l : A.loc) =
  let line i = if i >= 1 && i <= Array.length src.lines then src.lines.(i - 1) else "" in
  let part s a b = let b = min b (String.length s) in if a >= b then "" else String.sub s a (b - a) in
  if l.line = l.end_line then part (line l.line) l.col l.end_col
  else
    String.concat " "
      (List.init (l.end_line - l.line + 1) (fun k ->
           let s = line (l.line + k) in
           if k = 0 then part s l.col (String.length s)
           else String.trim (if l.line + k = l.end_line then part s 0 l.end_col else s)))

let signature src (f : A.funcdef) =
  let a = f.fargs in
  let hint (x : A.arg) = match x.annotation with Some e -> ": " ^ text src e.loc | None -> "" in
  let param (x : A.arg) default =
    x.name ^ hint x ^ (match default with
        | None -> ""
        | Some (d : A.expr) -> (if x.annotation = None then "=" else " = ") ^ text src d.loc) in
  let positional = a.posonlyargs @ a.args in
  let without = List.length positional - List.length a.defaults in
  let given = List.mapi (fun i x -> param x (if i < without then None else Some (List.nth a.defaults (i - without)))) positional in
  let only = List.length a.posonlyargs in
  let given = List.filteri (fun i _ -> i < only) given @ (if only > 0 then [ "/" ] else []) @ List.filteri (fun i _ -> i >= only) given in
  let star = match a.vararg with
    | Some x -> [ "*" ^ x.name ^ hint x ]
    | None -> if a.kwonlyargs <> [] then [ "*" ] else [] in
  let kw = List.map2 param a.kwonlyargs a.kw_defaults in
  let kwargs = match a.kwarg with Some x -> [ "**" ^ x.name ^ hint x ] | None -> [] in
  Printf.sprintf "(%s)%s" (String.concat ", " (given @ star @ kw @ kwargs))
    (match f.returns with Some r -> " -> " ^ text src r.loc | None -> "")

(* A docstring's lines without the indentation they have in common (inspect.cleandoc) *)
let clean doc =
  let blank l = String.trim l = "" in
  let indent l = let rec go i = if i < String.length l && l.[i] = ' ' then go (i + 1) else i in go 0 in
  match String.split_on_char '\n' doc with
  | [] -> []
  | first :: rest ->
    let margin = List.fold_left (fun m l -> if blank l then m else min m (indent l)) max_int rest in
    let cut l = if blank l then "" else String.sub l margin (String.length l - margin) in
    let rec drop = function l :: r when blank l -> drop r | l -> l in
    List.rev (drop (List.rev (drop (String.trim first :: List.map cut rest))))

let doc body = match W.docstring body with Some d -> clean d | None -> []

let indented by = List.map (fun l -> if l = "" then "" else by ^ l)

let function_lines src ?name (f : A.funcdef) =
  ((if f.is_async then "async " else "") ^ Option.value name ~default:f.fname ^ signature src f) :: indented "    " (doc f.body)

let is_public n = n = "" || n.[0] <> '_' || (String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n)

let class_lines src (c : A.classdef) =
  let methods = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when is_public f.fname -> Some f | _ -> None) c.cbody in
  let methods = List.sort (fun (a : A.funcdef) (b : A.funcdef) -> compare a.fname b.fname) methods in
  let bases = match c.bases with [] -> "builtins.object" | bs -> String.concat ", " (List.map (fun (b : A.expr) -> text src b.loc) bs) in
  let body =
    (match doc c.cbody with [] -> [] | d -> d @ [ "" ])
    @ (if methods = [] then [] else "Methods defined here:" :: "" :: List.concat_map (fun f -> function_lines src f @ [ "" ]) methods) in
  let rec no_last_blank = function [ "" ] -> [] | [] -> [] | x :: r -> x :: no_last_blank r in
  Printf.sprintf "class %s(%s)" c.cname bases :: List.map (fun l -> if l = "" then " |" else " |  " ^ l) (no_last_blank body)

(* What a definition named [name] of [body] is *)
let definition name (body : A.stmt list) =
  List.fold_left (fun found (s : A.stmt) -> match s.s with
      | A.FunctionDef f when f.fname = name -> Some s
      | A.ClassDef c when c.cname = name -> Some s
      | _ -> found) None body

(* help() of the definition [s], reached by [path] (Class.method) *)
let rec of_definition src ~path (s : A.stmt) =
  match s.s, path with
  | A.FunctionDef f, [ _ ] ->
    Some (Printf.sprintf "Help on function %s in module %s:" f.fname src.module_ :: "" :: function_lines src f)
  | A.ClassDef c, [ _ ] -> Some (Printf.sprintf "Help on class %s in module %s:" c.cname src.module_ :: "" :: class_lines src c)
  | A.ClassDef c, _ :: m :: rest -> (
    match definition m c.cbody with
    | Some ({ s = A.FunctionDef f; _ }) when rest = [] ->
      Some (Printf.sprintf "Help on function %s in module %s:" f.fname src.module_ :: "" :: function_lines src f)
    | Some inner -> of_definition src ~path:(m :: rest) inner
    | None -> None)
  | _ -> None

let of_module src (body : A.stmt list) =
  let public n = n <> "" && n.[0] <> '_' in
  let defs = List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> public f.fname | A.ClassDef c -> public c.cname | _ -> false) body in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (class_lines src c) | _ -> None) defs in
  let functions = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some (function_lines src f) | _ -> None) defs in
  let section title = function
    | [] -> []
    | items -> title :: List.concat_map (fun lines -> indented "    " lines @ [ "" ]) items in
  let whole = doc body in
  let short, long = match whole with [] -> ("", []) | first :: rest -> (first, rest) in
  let long = match long with "" :: r -> r | r -> r in
  (Printf.sprintf "Help on module %s:" src.module_ :: "" :: section "NAME" [ [ src.module_ ^ (if short = "" then "" else " - " ^ short) ] ])
  @ section "DESCRIPTION" (if long = [] then [] else [ long ])
  @ section "CLASSES" classes @ section "FUNCTIONS" functions

let of_builtin name =
  [ Printf.sprintf "%s is built in: https://docs.python.org/3.14/library/%s" name
      (match name with
       | "int" | "float" -> "stdtypes.html#numeric-types-int-float-complex"
       | "str" -> "stdtypes.html#text-sequence-type-str"
       | "list" | "tuple" | "range" -> "stdtypes.html#sequence-types-list-tuple-range"
       | "dict" -> "stdtypes.html#mapping-types-dict"
       | "set" | "frozenset" -> "stdtypes.html#set-types-set-frozenset"
       | "bytes" | "bytearray" -> "stdtypes.html#binary-sequence-types-bytes-bytearray-memoryview"
       | "exit" | "quit" -> "constants.html#" ^ name
       | _ -> "functions.html#" ^ name) ]

let usage =
  [ "help(f) shows a function's signature and docstring, help(C) a class's and its methods', help(m) an";
    "imported module's, help(x) those of x's class. dir(x) lists the attributes of x." ]
