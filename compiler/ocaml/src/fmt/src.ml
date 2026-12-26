(* SPDX-License-Identifier: MIT *)
(* What the formatter reads of the source besides the tree: the text (for literals as written
   and blank lines), the tokens (for the parentheses and trailing commas the tree drops) and
   the comments. A tree with no source (Src.none), or a node made after parsing (no_loc, as
   inference makes them), is printed from the tree alone. *)

open Syntax

type comment = {
  start : int;  (** byte offsets in the source *)
  stop : int;
  line : int;
  col : int;
  text : string;
  own_line : bool;  (** nothing but indentation before it on its line *)
  mutable printed : bool;
}

type t = {
  text : string;
  line_starts : int array;  (** the offset of each line (line 1 at index 0) *)
  mutable toks : Lexer.tok array;
  mutable matching : int array;  (** for a bracket token, the index of its partner (else -1) *)
  by_start : (int, int) Hashtbl.t;  (** offset -> index of the token that starts there *)
  by_end : (int, int) Hashtbl.t;
  comments : comment array;
}

let none =
  { text = ""; line_starts = [| 0 |]; toks = [||]; matching = [||]; by_start = Hashtbl.create 1;
    by_end = Hashtbl.create 1; comments = [||] }

let has_source s = s.text <> ""

let offset s line col =
  if line <= 0 || line > Array.length s.line_starts then 0 else s.line_starts.(line - 1) + col

let start_of s (l : Ast.loc) = offset s l.line l.col
let end_of s (l : Ast.loc) = offset s l.end_line l.end_col
let real (l : Ast.loc) = l.line > 0

let is_open = function Parser.LPAR | Parser.LSQB | Parser.LBRACE -> true | _ -> false
let is_close = function Parser.RPAR | Parser.RSQB | Parser.RBRACE -> true | _ -> false

(* Add tokens (the whole file's, or an f-string field's) to the maps. A field's tokens come
   after a separator, so that the token before a field's first is never another field's. *)
let add_tokens s (toks : Lexer.tok array) =
  let base = Array.length s.toks + 1 in
  let sep = { Lexer.t = Parser.NEWLINE; s = { pline = 0; pcol = 0 }; e = { pline = 0; pcol = 0 } } in
  s.toks <- Array.concat [ s.toks; [| sep |]; toks ];
  let m = Array.make (Array.length toks) (-1) in
  let stack = ref [] in
  Array.iteri (fun i (t : Lexer.tok) ->
      if is_open t.t then stack := i :: !stack
      else if is_close t.t then
        match !stack with
        | j :: rest -> m.(i) <- base + j; m.(j) <- base + i; stack := rest
        | [] -> ()) toks;
  s.matching <- Array.concat [ s.matching; [| -1 |]; m ];
  Array.iteri (fun i (t : Lexer.tok) ->
      if t.s <> t.e then begin
        Hashtbl.replace s.by_start (offset s t.s.pline t.s.pcol) (base + i);
        Hashtbl.replace s.by_end (offset s t.e.pline t.e.pcol) (base + i)
      end) toks

let make text (toks : Lexer.tok array) (comments : Lexer.comment list) =
  let starts = ref [ 0 ] in
  (* the lexer counts a lone '\r' as a newline too (newline_at): the table must agree, or
     every offset after it is taken from the wrong line *)
  String.iteri (fun i c ->
      if c = '\n' || (c = '\r' && (i + 1 >= String.length text || text.[i + 1] <> '\n')) then
        starts := (i + 1) :: !starts) text;
  let line_starts = Array.of_list (List.rev !starts) in
  let s = { text; line_starts; toks = [||]; matching = [||]; by_start = Hashtbl.create 1024;
            by_end = Hashtbl.create 1024; comments = [||] } in
  add_tokens s toks;
  let comments =
    List.map (fun (c : Lexer.comment) ->
        let start = offset s c.cs.pline c.cs.pcol in
        let bol = line_starts.(c.cs.pline - 1) in
        let own = ref true in
        for i = bol to start - 1 do if text.[i] <> ' ' && text.[i] <> '\t' && text.[i] <> '\012' then own := false done;
        { start; stop = offset s c.ce.pline c.ce.pcol; line = c.cs.pline; col = c.cs.pcol; text = c.ctext;
          own_line = !own; printed = false }) comments
  in
  { s with comments = Array.of_list comments }

(* -- tokens ------------------------------------------------------------------------- *)

let tok_starting s off = Hashtbl.find_opt s.by_start off
let tok_ending s off = Hashtbl.find_opt s.by_end off
let kind s i = if i >= 0 && i < Array.length s.toks then Some s.toks.(i).Lexer.t else None
let tok_start s i = let t = s.toks.(i) in offset s t.Lexer.s.pline t.Lexer.s.pcol
let tok_end s i = let t = s.toks.(i) in offset s t.Lexer.e.pline t.Lexer.e.pcol

(* An opening parenthesis that groups (rather than opening a call's arguments, a definition's
   parameters or a class's bases): the token before it cannot end an expression. *)
let grouping_paren s i =
  kind s i = Some Parser.LPAR
  && (match kind s (i - 1) with
      | Some (Parser.NAME _ | Parser.RPAR | Parser.RSQB | Parser.RBRACE | Parser.STRING _ | Parser.FSTRING _
             | Parser.NUMBER _ | Parser.NONE | Parser.TRUE | Parser.FALSE | Parser.ELLIPSIS) -> false
      | _ -> true)

(* The index range of the tokens of a node. *)
let tok_range s (l : Ast.loc) =
  if not (real l) || not (has_source s) then None
  else
    match tok_starting s (start_of s l), tok_ending s (end_of s l) with
    | Some a, Some b -> Some (a, b)
    | _ -> None

(* Whether the expression at [l] is written in (grouping) parentheses of its own. *)
let parenthesized s (l : Ast.loc) =
  match tok_range s l with
  | Some (a, b) -> grouping_paren s (a - 1) && s.matching.(a - 1) = b + 1
  | None -> false

(* The loc widened by the grouping parentheses written around it. *)
let rec outer_range s (a, b) =
  if grouping_paren s (a - 1) && s.matching.(a - 1) = b + 1 then outer_range s (a - 1, b + 1) else (a, b)

(* Whether the bracketed list ending at the token before close (a closing bracket) has a
   trailing comma: the magic trailing comma. *)
let trailing_comma_before s close = kind s (close - 1) = Some Parser.COMMA

(* The text of a token, as written. *)
let tok_text s i = let a = tok_start s i and b = tok_end s i in String.sub s.text a (b - a)

let slice s a b = String.sub s.text a (b - a)

(* -- comments ----------------------------------------------------------------------- *)

(* The comments not yet printed that start in [a, b), marked printed. *)
let take s a b =
  let r = ref [] in
  Array.iter (fun c -> if (not c.printed) && c.start >= a && c.start < b then (c.printed <- true; r := c :: !r)) s.comments;
  List.rev !r

let peek s a b = List.filter (fun c -> (not c.printed) && c.start >= a && c.start < b) (Array.to_list s.comments)

let any_in s a b = Array.exists (fun c -> (not c.printed) && c.start >= a && c.start < b) s.comments

let unprinted s = List.filter (fun c -> not c.printed) (Array.to_list s.comments)

(* The number of line breaks between offset [a] and the next text that is not white space
   (comments count as text). *)
let newlines_after s a =
  let n = String.length s.text in
  let rec go i k =
    if i >= n then k
    else match s.text.[i] with
      | '\n' -> go (i + 1) (k + 1)
      | ' ' | '\t' | '\r' | '\012' -> go (i + 1) k
      | '\\' when i + 1 < n && (s.text.[i + 1] = '\n' || s.text.[i + 1] = '\r') -> go (i + 1) k
      | _ -> k
  in
  go a 0

(* The number of line breaks between the text before offset [a] and [a]. *)
let newlines_before s a =
  let rec go i k =
    if i < 0 then k
    else match s.text.[i] with
      | '\n' -> go (i - 1) (k + 1)
      | ' ' | '\t' | '\r' | '\012' -> go (i - 1) k
      | _ -> k
  in
  go (a - 1) 0

(* The end of the line holding offset [a]. *)
let line_end s a =
  match String.index_from_opt s.text a '\n' with Some i -> i | None -> String.length s.text

let line_of s off =
  (* binary search in line_starts *)
  let lo = ref 0 and hi = ref (Array.length s.line_starts - 1) in
  while !lo < !hi do
    let mid = (!lo + !hi + 1) / 2 in
    if s.line_starts.(mid) <= off then lo := mid else hi := mid - 1
  done;
  !lo + 1
