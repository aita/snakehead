(* SPDX-License-Identifier: MIT *)
(* The Python source in the C++ as comments: each statement's lines, a definition's header,
   a docstring. *)

open Hir

type source = { lines : string array }

(* (the last module's is kept: each of its functions asks) *)
let last_source = ref None
let source_of (m : module_) =
  match !last_source with
  | Some (text, src) when text == m.source -> src
  | _ ->
    let src = { lines = Array.of_list (String.split_on_char '\n' m.source) } in
    last_source := Some (m.source, src); src

let src_line src n =
  if n >= 1 && n <= Array.length src.lines then
    let l = src.lines.(n - 1) in
    if String.length l > 0 && l.[String.length l - 1] = '\r' then String.sub l 0 (String.length l - 1) else l
  else ""

(* What follows the statement on its last line belongs to it in a comment (a remark), but not where it is the rest of an
   expression: the element of a comprehension, whose loop has it as its statement. *)
let ends_inside src (loc : Syntax.Ast.loc) =
  let l = src_line src loc.end_line in
  let n = String.length l in
  (loc.line < loc.end_line || loc.col < loc.end_col) && loc.end_col > 0 && loc.end_col < n
  && (match String.trim (String.sub l loc.end_col (n - loc.end_col)) with
      | "" -> false
      | rest -> rest.[0] <> '#' && rest.[0] <> ';')

(* The statement's source as comment lines: `L12: first line`, continuation
   lines kept in place under it. *)
let stmt_comment src (loc : Syntax.Ast.loc) =
  let loc = Syntax.Ast.written loc in
  (* (a place the checker moved by a column, to tell it from its call's: max(xs)) *)
  let loc =
    let l = src_line src loc.line in
    let rec word k = if k > 0 && k <= String.length l && Cppgen.Spelling.is_ident_char l.[k - 1] then word (k - 1) else k in
    { loc with col = word loc.col } in
  let prefix = Printf.sprintf "L%d: " loc.line in
  let inside = ends_inside src loc in
  List.init (loc.end_line - loc.line + 1) (fun k ->
      let n = loc.line + k in
      let l = src_line src n in
      let l = if n = loc.end_line && inside then String.sub l 0 loc.end_col else l in
      if k = 0 then prefix ^ String.sub l (min loc.col (String.length l)) (String.length l - min loc.col (String.length l))
      else
        let drop = min loc.col (String.length l - String.length (String.trim l |> fun t -> t) |> max 0) in
        let rest = if String.length l > drop then String.sub l drop (String.length l - drop) else "" in
        String.make (String.length prefix) ' ' ^ rest)
  |> List.map (fun l -> let n = String.length l in let k = ref n in while !k > 0 && l.[!k - 1] = ' ' do decr k done; String.sub l 0 !k)

(* A comment whose lines are a part of those of the last one above it goes: a comprehension's element, under the
   statement that has it. *)
let no_repeats (body : Cppgen.Cpp.stmt list) : Cppgen.Cpp.stmt list =
  let module C = Cppgen.Cpp in
  (* `L12: text` and what follows: the first line's number, and the lines *)
  let quoted = function
    | first :: rest ->
      let n = String.length first in
      let rec digits i = if i < n && first.[i] >= '0' && first.[i] <= '9' then digits (i + 1) else i in
      let rec blanks i = if i < n && first.[i] = ' ' then blanks (i + 1) else i in
      let stop = digits 1 in
      (match if n > 0 && first.[0] = 'L' && stop > 1 && stop < n && first.[stop] = ':' then Some (int_of_string (String.sub first 1 (stop - 1)), blanks (stop + 1)) else None with
        | Some (n, k) -> Some (n, List.map String.trim (String.sub first k (String.length first - k) :: rest))
        | None -> None)
    | [] -> None in
  let above = ref None in
  let repeats (n, lines) =
    match !above with
    | Some (m, had) when n >= m && n + List.length lines <= m + List.length had ->
      let had = List.filteri (fun i _ -> i >= n - m && i < n - m + List.length lines) had in
      had <> lines && List.for_all2 (fun h l -> Cppgen.Spelling.contains h l) had lines
    | _ -> false in
  let rec block xs = List.filter_map stmt xs
  and stmt (x : C.stmt) =
    match x.st with
    | C.Comment ls -> (match quoted ls with
        | Some q when repeats q -> None
        | q -> (if q <> None then above := q); Some x)
    | _ ->
      Some { x with C.st = (match x.st with
          | C.If (c, a, b) -> let a = block a in C.If (c, a, block b)
          | C.While (c, a) -> C.While (c, block a)
          | C.For (h, a) -> C.For (h, block a)
          | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, block a)
          | C.Block a -> C.Block (block a)
          | C.Switch (c, a) -> C.Switch (c, block a)
          | C.TryGuard (a, hs, e, f) ->
            let a = block a in
            let hs = List.map (fun (t, v, h) -> (t, v, block h)) hs in
            let e = Option.map block e in
            C.TryGuard (a, hs, e, Option.map block f)
          | C.WithGuard (g, t, v, a, b, l) -> let a = block a in C.WithGuard (g, t, v, a, block b, l)
          | st -> st) } in
  block body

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
  block (no_repeats body)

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
