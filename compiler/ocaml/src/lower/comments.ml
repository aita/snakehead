(* SPDX-License-Identifier: MIT *)
(* The Python source in the C++ as comments: each statement's lines, a definition's header,
   a docstring. *)

open Hir

type source = { lines : string array }

let source_of (m : module_) = { lines = Array.of_list (String.split_on_char '\n' m.source) }

let src_line src n =
  if n >= 1 && n <= Array.length src.lines then
    let l = src.lines.(n - 1) in
    if String.length l > 0 && l.[String.length l - 1] = '\r' then String.sub l 0 (String.length l - 1) else l
  else ""

(* The statement's source as comment lines: `L12: first line`, continuation
   lines kept in place under it. *)
let stmt_comment src (loc : Syntax.Ast.loc) =
  let loc = Syntax.Ast.written loc in
  let prefix = Printf.sprintf "L%d: " loc.line in
  List.init (loc.end_line - loc.line + 1) (fun k ->
      let n = loc.line + k in
      let l = src_line src n in
      if k = 0 then prefix ^ String.sub l (min loc.col (String.length l)) (String.length l - min loc.col (String.length l))
      else
        let drop = min loc.col (String.length l - String.length (String.trim l |> fun t -> t) |> max 0) in
        let rest = if String.length l > drop then String.sub l drop (String.length l - drop) else "" in
        String.make (String.length prefix) ' ' ^ rest)
  |> List.map (fun l -> let n = String.length l in let k = ref n in while !k > 0 && l.[!k - 1] = ' ' do decr k done; String.sub l 0 !k)

(* The source's blank lines between the statements of a body: one before the first C++ statement of each Python
   statement with a blank line above it (above the comments over it), before the comment that quotes it. Last, when
   nothing reads the body's statements by their neighbours any more. *)
let blank_lines (m : module_) (body : Cppgen.Cpp.stmt list) : Cppgen.Cpp.stmt list =
  let module C = Cppgen.Cpp in
  let src = source_of m in
  let below_blank id =
    match Hashtbl.find_opt m.stmt_locs id with
    | None -> false
    | Some loc ->
      let rec up n =
        n >= 1
        && (match String.trim (src_line src n) with
            | "" -> true
            | l -> l.[0] = '#' && up (n - 1)) in
      up ((Syntax.Ast.written loc).line - 1) in
  let rec block (xs : C.stmt list) =
    let seen = Hashtbl.create 8 in
    let rec before_comments acc = function
      | ({ C.st = C.Comment _; _ } as c) :: rest -> before_comments (c :: acc) rest
      | [] -> List.rev acc
      | rest -> List.rev_append acc (C.s C.Blank :: rest) in
    List.rev (List.fold_left (fun out (x : C.stmt) ->
        let first = match x.src with
          | Some id when not (Hashtbl.mem seen id) -> Hashtbl.replace seen id (); below_blank id
          | _ -> false in
        inside x :: (if first then before_comments [] out else out)) [] xs)
  and inside (x : C.stmt) =
    { x with C.st = (match x.st with
          | C.If (c, a, b) -> C.If (c, block a, block b)
          | C.While (c, a) -> C.While (c, block a)
          | C.For (h, a) -> C.For (h, block a)
          | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, block a)
          | C.Block a -> C.Block (block a)
          | C.Switch (c, a) -> C.Switch (c, block a)
          | C.TryGuard (a, hs, e, f) ->
            C.TryGuard (block a, List.map (fun (t, v, h) -> (t, v, block h)) hs, Option.map block e, Option.map block f)
          | C.WithGuard (g, t, v, a, b, l) -> C.WithGuard (g, t, v, block a, block b, l)
          | st -> st) } in
  block body

(* A definition's header (decorators, `def ...:` up to its colon) as comment lines. *)
let header_comment src ~(decorators : Syntax.Ast.loc list) (loc : Syntax.Ast.loc) =
  let deco = List.map (fun (d : Syntax.Ast.loc) -> Printf.sprintf "L%d: %s" d.line (String.trim (src_line src d.line))) decorators in
  (* scan from the definition for the colon at depth 0 *)
  let buf = Buffer.create 80 in
  let loc = Syntax.Ast.written loc in
  let depth = ref 0 and fin = ref false and line = ref loc.line and col = ref loc.col in
  let quote = ref None in
  while not !fin && !line <= Array.length src.lines do
    let l = src_line src !line in
    while not !fin && !col < String.length l do
      let c = l.[!col] in
      (match !quote with
       | Some q -> if c = q then quote := None; Buffer.add_char buf c
       | None -> (
         match c with
         | '\'' | '"' -> quote := Some c; Buffer.add_char buf c
         | '(' | '[' | '{' -> incr depth; Buffer.add_char buf c
         (* a function the compiler wrote for an argument (key=len): the argument's text *)
         | ')' | ']' | '}' when !depth = 0 -> fin := true
         | ',' when !depth = 0 && not (String.starts_with ~prefix:"lambda" (Buffer.contents buf)) -> fin := true
         | ')' | ']' | '}' -> decr depth; Buffer.add_char buf c
         | ':' when !depth = 0 -> Buffer.add_char buf c; fin := true
         | '#' -> col := String.length l
         | _ -> Buffer.add_char buf c));
      incr col
    done;
    if not !fin then (Buffer.add_char buf ' '; incr line; col := 0)
  done;
  let text = Buffer.contents buf in
  (* collapse runs of spaces (from line breaks), but not after an opening bracket *)
  let out = Buffer.create (String.length text) in
  let prev = ref ' ' in
  String.iter (fun c ->
      if c = ' ' && (!prev = ' ' || !prev = '(' || !prev = '[') then ()
      else begin
        if (c = ')' || c = ']') && !prev = ' ' then Buffer.truncate out (Buffer.length out - 1);
        Buffer.add_char out c
      end;
      prev := c) text;
  deco @ [ Printf.sprintf "L%d: %s" loc.line (String.trim (Buffer.contents out)) ]

let doc_comment = function
  | None -> []
  | Some d ->
    let ls = String.split_on_char '\n' d in
    let ls = List.map (fun l -> let t = String.trim l in t) ls in
    let rec trim_end = function "" :: rest -> trim_end rest | l -> l in
    List.rev (trim_end (List.rev (trim_end ls)))
