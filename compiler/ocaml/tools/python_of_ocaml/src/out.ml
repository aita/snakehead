(* SPDX-License-Identifier: MIT *)
(* The Python that is written: blocks of lines, and expressions with their precedence. *)

type line = L of string | B of string * block | At of int   (* the OCaml's line, for its comments *)
and block = line list

(* When an expression may be worked out later than the OCaml does: a constant always, a read if nothing is written
   between, anything else never. *)
type kind = Const | Read | Eff

type pe = { t : string; p : int; k : kind }

let atom ?(k = Const) t = { t; p = 14; k }
let worse a b = match a, b with Eff, _ | _, Eff -> Eff | Read, _ | _, Read -> Read | _ -> Const
let kinds l = List.fold_left (fun k e -> worse k e.k) Const l
let paren n e = if e.p < n then "(" ^ e.t ^ ")" else e.t
let call ?(k = Eff) f args = { t = f ^ "(" ^ String.concat ", " (List.map (paren 0) args) ^ ")"; p = 14; k = worse k (kinds args) }

(* the left operand of the same precedence needs no parentheses; a comparison's always do *)
let binary op p a b =
  let l = if p = 5 then 6 else p in
  { t = paren l a ^ " " ^ op ^ " " ^ paren (p + 1) b; p; k = worse a.k b.k }

let rec exits (b : block) = match List.rev b with
  | At _ :: r -> exits (List.rev r)
  | L s :: _ -> List.exists (fun p -> s = p || String.starts_with ~prefix:(p ^ " ") s) [ "return"; "raise"; "continue"; "break" ]
  | _ -> false

let rec nothing = function [] -> true | At _ :: r -> nothing r | _ -> false

let if_ cond (a : block) (b : block) : block =
  let neg c = if String.starts_with ~prefix:"not " c.t && c.p = 4 then String.sub c.t 4 (String.length c.t - 4) else "not " ^ paren 5 c in
  if nothing a && nothing b then (if cond.k = Eff then [ L cond.t ] else [])
  else if nothing a then [ B ("if " ^ neg cond ^ ":", b) ]
  else if nothing b then [ B ("if " ^ cond.t ^ ":", a) ]
  else if exits a then B ("if " ^ cond.t ^ ":", a) :: b
  else match List.filter (function At _ -> false | _ -> true) b with
    | B (h, x) :: rest when String.starts_with ~prefix:"if " h && List.for_all (function B (h, _) -> h = "else:" || String.starts_with ~prefix:"elif " h | _ -> false) rest ->
      B ("if " ^ cond.t ^ ":", a) :: B ("el" ^ h, x) :: rest
    | _ -> [ B ("if " ^ cond.t ^ ":", a); B ("else:", b) ]

module Str_find = struct
  (* where the last [p] is in [s] *)
  let last s p =
    let n = String.length p in
    let rec go i = if String.sub s i n = p then i else go (i - 1) in
    go (String.length s - n)

  (* [s] at the commas that no bracket holds *)
  let split_top s =
    let depth = ref 0 and parts = ref [] and start = ref 0 in
    String.iteri (fun i c -> match c with
        | '[' | '(' -> incr depth | ']' | ')' -> decr depth
        | ',' when !depth = 0 -> parts := String.sub s !start (i - !start) :: !parts; start := i + 1
        | _ -> ()) s;
    List.rev_map String.trim (String.sub s !start (String.length s - !start) :: !parts)
end

(* -- text: a character's code carries what it is, for a comment at the line's end ------------- *)

let char_code c = Printf.sprintf "%d\001%s\002" (Char.code c) (if c = ' ' then "' '" else Char.escaped c)

let split_marks s =
  let b = Buffer.create 80 and seen = ref [] and i = ref 0 in
  while !i < String.length s do
    if s.[!i] = '\001' then begin
      let j = String.index_from s !i '\002' in
      let c = String.sub s (!i + 1) (j - !i - 1) in
      if not (List.mem c !seen) then seen := c :: !seen;
      i := j + 1
    end else (Buffer.add_char b s.[!i]; incr i)
  done;
  (Buffer.contents b, List.rev !seen)

(* a long line that is one list: the line's start, the items, its end *)
let split_list s =
  let n = String.length s in
  let last = if n > 1 && s.[n - 1] = ')' then n - 2 else n - 1 in
  if last < 0 || s.[last] <> ']' then None
  else begin
    let depth = ref 0 and i = ref last and start = ref (-1) in
    while !start < 0 && !i >= 0 do
      (match s.[!i] with ']' | ')' -> incr depth | '[' | '(' -> decr depth; if !depth = 0 then start := !i | _ -> ());
      decr i
    done;
    if !start < 0 || String.contains (String.sub s !start (n - !start)) '"' && String.contains (String.sub s !start (n - !start)) '\\' then None
    else
      let inside = String.sub s (!start + 1) (last - !start - 1) in
      let h = String.sub s 0 !start in
      (* (an empty list stays on its line: it has no item to put on one) *)
      if String.trim inside = "" then None
      else if String.ends_with ~suffix:"= " h || String.ends_with ~suffix:"of_array(" h then Some (h, Str_find.split_top inside, String.sub s (last + 1) (n - last - 1))
      else None
  end

let print buf (comments : (int * string list) list ref) (b : block) =
  (* a long def, with a line for each parameter *)
  let wrapped pad h =
    let start = String.index h '(' and stop = String.rindex_from h (Str_find.last h ") -> ") ')' in
    let inside = String.sub h (start + 1) (stop - start - 1) in
    let add s = Buffer.add_string buf (pad ^ s ^ "\n") in
    (* (a function of no parameter keeps its one line: there is none to put on one) *)
    if String.trim inside = "" then add h
    else begin
      add (String.sub h 0 (start + 1));
      List.iter (fun s -> add ("    " ^ s ^ ",")) (Str_find.split_top inside);
      add (String.sub h stop (String.length h - stop))
    end in
  (* [top]: the statements are a function's own, or the module's, in no block *)
  (* a variable's type stands at the first of its assignments in the function's text *)
  let first annotated s =
    match String.index_opt s ':' with
    | Some i when i > 0 && i + 1 < String.length s && s.[i + 1] = ' ' && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) (String.sub s 0 i) ->
      let n = String.sub s 0 i in
      if not (Hashtbl.mem annotated n) then (Hashtbl.replace annotated n (); s)
      else
        let rec value j = if j + 3 > String.length s then None else if String.sub s j 3 = " = " then Some j else value (j + 1) in
        (match value i with Some j -> n ^ String.sub s j (String.length s - j) | None -> s)
    | _ -> s in
  let rec go ?(top = true) ?(annotated = Hashtbl.create 8) ind b =
    let pad = String.make (4 * ind) ' ' in
    let text s =
      let s, chars = split_marks s in
      Buffer.add_string buf (pad ^ s);
      if chars <> [] then Buffer.add_string buf ("  # " ^ String.concat " " chars);
      Buffer.add_char buf '\n' in
    let inner = go ~annotated in
    List.iter (fun line -> match (match line with L s -> L (first annotated s) | l -> l) with
        | At n ->
          let rec flush () = match !comments with
            | (line, c) :: rest when line <= n -> List.iter (fun l -> Buffer.add_string buf (pad ^ (if l = "" then "#" else if String.starts_with ~prefix:"snakehead:" l then "#: " ^ l (* (no option of the source) *) else "# " ^ l) ^ "\n")) c; comments := rest; flush ()
            | _ -> () in
          flush ()
        | L "" -> Buffer.add_char buf '\n'
        | L s when String.length pad + String.length s > 120 && split_list s <> None ->
          let h, l, t = Option.get (split_list s) in
          text (h ^ "["); List.iter (fun x -> text ("    " ^ x ^ ",")) l; text ("]" ^ t)
        | L s -> text s
        | B (h, body) when String.starts_with ~prefix:"def " h && String.length pad + String.length h > 120 -> wrapped pad h; go (ind + 1) body
        (* functions that call each other: where a block holds them, Snakehead takes them in a function of their own alone *)
        | B (h, body) when h <> "" && h.[0] = '\003' ->
          if top then inner ind body
          else begin
            match String.split_on_char '\004' h with
            | [ _; group; names; types ] ->
              inner ~top:false ind [ B (Printf.sprintf "def %s() -> tuple[%s]:" group types, body @ [ L (Printf.sprintf "return (%s)" names) ]); L (Printf.sprintf "%s = %s()" names group) ]
            | _ -> assert false
          end
        | B (h, body) when not (String.starts_with ~prefix:"def " h) -> text h; inner ~top:false (ind + 1) (if nothing body then body @ [ L "pass" ] else body)
        | B (h, body) -> text h; go (ind + 1) (if nothing body then body @ [ L "pass" ] else body)) b in
  go 0 b

let split_on sep s =
  let n = String.length sep in
  let rec go start i =
    if i + n > String.length s then [ String.sub s start (String.length s - start) ]
    else if String.sub s i n = sep then String.sub s start (i - start) :: go (i + n) (i + n)
    else go start (i + 1) in
  go 0 0

(* The comments of an OCaml source, with the line each begins on *)
let comments_of file =
  let src = In_channel.with_open_bin file In_channel.input_all in
  let n = String.length src and line = ref 1 and i = ref 0 and out = ref [] in
  let next () = if src.[!i] = '\n' then incr line; incr i in
  let string_ () = next (); while !i < n && src.[!i] <> '"' do if src.[!i] = '\\' then next (); next () done; next () in
  while !i < n do
    let c = src.[!i] in
    if c = '"' then string_ ()
    else if c = '\'' && !i + 2 < n && src.[!i + 1] = '\\' then begin next (); next (); next (); while !i < n && src.[!i] <> '\'' do next () done; next () end
    else if c = '\'' && !i + 2 < n && src.[!i + 2] = '\'' then (next (); next (); next ())
    else if c = '(' && !i + 1 < n && src.[!i + 1] = '*' && not (!i + 2 < n && src.[!i + 2] = ')') then begin
      let start = !i and at = !line and depth = ref 0 in
      let continue = ref true in
      while !continue do
        if !i + 1 < n && src.[!i] = '(' && src.[!i + 1] = '*' then (incr depth; next (); next ())
        else if !i + 1 < n && src.[!i] = '*' && src.[!i + 1] = ')' then (decr depth; next (); next (); if !depth = 0 then continue := false)
        else if src.[!i] = '"' then string_ ()
        else next ()
      done;
      let t = String.sub src (start + 2) (!i - start - 4) in
      let t = if String.length t > 0 && t.[0] = '*' then String.sub t 1 (String.length t - 1) else t in
      let ls = List.map String.trim (String.split_on_char '\n' (String.trim t)) in
      (* (what Snakehead reads as a comment of the type checker's) *)
      let ls = List.map (fun l -> String.concat "#-type:" (split_on "# type:" l)) ls in
      let ls = List.map (fun l -> if String.starts_with ~prefix:"type:" l then "- " ^ l else l) ls in
      if not (List.exists (fun l -> String.starts_with ~prefix:"SPDX" l) ls) then out := (at, ls) :: !out
    end
    else next ()
  done;
  List.rev !out

let bytes_literal s =
  let b = Buffer.create (String.length s + 4) in
  let q = if String.contains s '"' && not (String.contains s '\'') then '\'' else '"' in
  Buffer.add_char b 'b'; Buffer.add_char b q;
  String.iter (fun c -> match c with
      | '\n' -> Buffer.add_string b "\\n" | '\t' -> Buffer.add_string b "\\t" | '\r' -> Buffer.add_string b "\\r" | '\\' -> Buffer.add_string b "\\\\"
      | c when c = q -> Buffer.add_char b '\\'; Buffer.add_char b c
      | ' ' .. '~' -> Buffer.add_char b c
      | c -> Buffer.add_string b (Printf.sprintf "\\x%02x" (Char.code c))) s;
  Buffer.add_char b q;
  Buffer.contents b
