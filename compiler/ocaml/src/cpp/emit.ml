(* SPDX-License-Identifier: MIT *)
(* The emitter: prints the C++ tree with its own formatting (4-space indents,
   functions with the brace on its own line, statements K&R style) and records
   which C++ line each statement starts on, for the source map. *)

open Cpp

(* -- expressions ------------------------------------------------------------------ *)

let bin_prec = function
  | "*" | "/" | "%" -> 12
  | "+" | "-" -> 11
  | "<<" | ">>" -> 10
  | "<" | "<=" | ">" | ">=" -> 9
  | "==" | "!=" -> 8
  (* the bit operators (a constant (1 | 4) ^ x lost its parentheses) *)
  | "&" -> 7
  | "^" -> 6
  | "|" -> 5
  | "&&" -> 4
  | "||" -> 3
  | "=" | "+=" | "-=" | "*=" | "/=" -> 2
  | _ -> 1

(* A Lined operand's mark in the text of a line: the line breaks there (line). *)
let mark_start = '\001' and mark_end = '\002'

(* The line breaks of a table of rows in the text of a line (Rows, table_lines): the next line one level
   further in, one level out, at the same level. *)
let break_in = '\003' and break_out = '\004' and break_same = '\005'
let is_break c = c >= break_in && c <= break_same

(* Whether the Python source lines the generated code carries for error messages print as
   themselves (a build) or as 0 (the function digests of --timings, which must not change when
   a line moves above a function: B6). Lowering's error lines and the tests' traceback
   lines are the same kind of constant. *)
let src_lines = ref true

(* A line of the program as a traceback's entry has it: a number, or for code in the place of its call the lines of the
   calls and of the code (SNK_IN, check.hpp) *)
let place_text l =
  if not !src_lines then "0"
  else
    let rec entries acc l =
      match Syntax.Ast.taken_from l with
      | None -> (List.rev acc, l)
      | Some (t, _) when t.library -> entries acc t.from
      | Some (t, own) -> entries (Printf.sprintf "{{\"%s\", snk_file_, %d}, %d}" t.callee t.def_line own :: acc) t.from in
    match entries [] l with
    | [], l -> string_of_int l
    | es, l -> Printf.sprintf "SNK_IN(%d, %s)" l (String.concat ", " es)

(* -- the shadow stack's roots, by name -------------------------------------------------- *)

(* What the lowering calls (Lower.Shadow), which the printer spells with the words of snakehead/roots.hpp. *)
let shadow_ns = "snakehead::shadow::"
let frame_var = "snk_roots_"

let starts = Spelling.starts
let after p s = String.sub s (String.length p) (String.length s - String.length p)

(* The slot a call names: "snakehead::shadow::root<3>" is [slot_of "root" f] = Some 3. *)
let slot_of what f =
  let p = shadow_ns ^ what ^ "<" in
  if starts p f && String.ends_with ~suffix:">" f then
    int_of_string_opt (String.sub f (String.length p) (String.length f - String.length p - 1))
  else None

(* A store into a slot: root<k>(snk_roots_, x) *)
let root_store = function
  | Call (Id f, [ Id v; x ]) when v = frame_var -> Option.map (fun k -> (k, x)) (slot_of "root" f)
  | _ -> None

(* The names of the slots of the function being printed: each its local's. *)
let slot_names : (int, string) Hashtbl.t = Hashtbl.create 16
let slot_name k = Option.value (Hashtbl.find_opt slot_names k) ~default:(Printf.sprintf "slot_%d" k)

let is_ident_char = Spelling.is_ident_char
let local = Spelling.local

(* The fields of its object that the method being printed names alone (func.fields). *)
let fields : (string, unit) Hashtbl.t = Hashtbl.create 16
let is_name s = s <> "" && String.for_all is_ident_char s && not (s.[0] >= '0' && s.[0] <= '9')

let assigns op = op <> "" && op.[String.length op - 1] = '=' && not (List.mem op [ "=="; "!="; "<="; ">=" ])

(* -- the program's own spellings -------------------------------------------------------- *)

let respell = Spelling.respell

(* Whether two expressions read one place, and call nothing. *)
let rec same_place a b =
  match a, b with
  | Lined (id, a), _ when id < 0 -> same_place a b
  | _, Lined (id, b) when id < 0 -> same_place a b
  | Id s, Id t -> s = t && not (String.contains s '(')
  | Dot (a, m), Dot (b, n) | Arrow (a, m), Arrow (b, n) -> m = n && same_place a b
  | Un ("*", a), Un ("*", b) -> same_place a b
  | _ -> false

(* The Optional whose value is read by an expression, if it reads one's. *)
let optional_read = function
  | Un ("*", Lined (id, Call (_, [ Un ("&", c) ]))) when id = mark_optional -> Some c
  | _ -> None

let none = Id "snakehead::none"

(* An expression as the program has it: x == none for a null pointer's test and for the test of a union's member, *x
   for an Optional's value, truthy(x) for its truth; by the marks of the lowering's (Cpp), which are gone after it. *)
let rec shown e =
  match e with
  | Bin (("==" | "!=") as op, Call (Dot (c, "index"), []), Lined (id, _)) when id = mark_none -> Bin (op, c, none)
  | Bin ("&&", Bin ("!=", Call (Dot (c, "index"), []), Lined (id, _)), truth) when id = mark_none -> (
    let read = match truth with
      | Bin ("!=", Call (Id "snakehead::len", [ x ]), Id "0") | Bin ("!=", x, Id ("0" | "0.0")) -> optional_read x
      | x -> optional_read x in
    match read with
    | Some x when same_place x c -> Call (Id "snakehead::truthy", [ c ])
    | _ -> e)
  | Un ("*", _) -> (match optional_read e with Some c -> Un ("*", c) | None -> e)
  | Un ("!", a) -> (match shown a with Bin ("!=", c, x) when x = none -> Bin ("==", c, none) | _ -> e)
  | Lined (id, _) when id = mark_none -> none
  | Lined (id, a) when id < 0 -> shown a
  | e -> e

let rec prec e = prec_ (shown e)

and prec_ = function
  | Lined (_, e) -> prec e
  | Id s -> if String.length s > 0 && s.[0] = '-' then 14 else 16
  | Line _ -> 16
  | Call _ | Dot _ | Arrow _ | Index _ | Braced _ | Rows _ | Post _ -> 15
  | Un _ -> 14
  | Bin (op, _, _) -> bin_prec op
  | Cond _ -> 2

(* Parentheses C++ does not need but -Wparentheses and MSVC's C4554 ask for, which also keep
   the C++ reading as the Python does: & inside ^ or |, ^ inside |, + or - inside a shift. *)
let rec clarify op (x : expr) =
  match shown x with
  | Lined (_, a) -> clarify op a
  | Bin (inner, _, _) -> (
    match op with
    | "^" -> inner = "&"
    | "|" -> inner = "&" || inner = "^"
    | "<<" | ">>" -> inner = "+" || inner = "-"
    | _ -> false)
  | _ -> false

(* A call's argument: one on a continuation line through snakehead::line_arg (core.hpp), which
   keeps its line under GCC. *)
let rec arg e =
  match e with
  | Lined (id, a) when id >= 0 -> String.make 1 mark_start ^ string_of_int id ^ String.make 1 mark_end
                     ^ "snakehead::line_arg(" ^ expr a ^ ")"
  | e -> expr e

and expr e =
  match shown e with
  | Id s -> if Hashtbl.mem fields s then "this->" ^ s else s
  | Line l -> place_text l
  | Call (f, args) -> (
    match root_store (Call (f, args)) with
    | Some (k, x) -> "SNK_KEEP_AS(" ^ slot_name k ^ ", " ^ expr x ^ ")"
    | None -> postfix f ^ "(" ^ String.concat ", " (List.map arg args) ^ ")")
  | Dot (b, m) -> postfix b ^ "." ^ m
  | Arrow (b, m) -> postfix b ^ "->" ^ m
  | Index (b, i) -> postfix b ^ "[" ^ expr i ^ "]"
  | Braced (t, xs) -> Option.value t ~default:"" ^ "{" ^ String.concat ", " (List.map expr xs) ^ "}"
  | Rows (make, row, xs) ->
    let break c = String.make 1 c in
    "[] {" ^ break break_in ^ "static constexpr " ^ row ^ " snk_rows_[] = {" ^ break break_in
    ^ String.concat ("," ^ break break_same) (List.map expr xs)
    ^ "," ^ break break_out ^ "};" ^ break break_same ^ "return " ^ make ^ "(snk_rows_);" ^ break break_out ^ "}()"
  | Post (op, a) -> postfix a ^ op
  | Lined (id, a) when id < 0 -> expr a   (* Cpp's marks of a call *)
  | Lined (id, a) -> String.make 1 mark_start ^ string_of_int id ^ String.make 1 mark_end ^ expr a
  | Un (op, a) ->
    let inner = expr a in
    let needs = prec a < 14 || (String.length inner > 0 && inner.[0] = op.[0]) in
    op ^ if needs then "(" ^ inner ^ ")" else inner
  | Bin (op, a, b) ->
    let p = bin_prec op in
    let right_assoc = p = 2 in
    let l = if prec a < p || (right_assoc && prec a <= p) || clarify op a then "(" ^ expr a ^ ")" else expr a in
    let r = if prec b < p || ((not right_assoc) && prec b <= p) || clarify op b then "(" ^ expr b ^ ")" else expr b in
    l ^ " " ^ op ^ " " ^ r
  | Cond (c, a, b) ->
    let wrap x = if prec x <= 2 then "(" ^ expr x ^ ")" else expr x in
    wrap c ^ " ? " ^ wrap a ^ " : " ^ (match b with Cond _ -> expr b | _ -> wrap b)

and postfix e = if prec e < 15 then "(" ^ expr e ^ ")" else expr e

(* -- output with line numbers ----------------------------------------------------- *)

type out = {
  buf : Buffer.t;
  mutable line : int;
  mutable records : (int * int) list;
  mutable room : int;  (* the columns of the last line that are left for words after its statement; -1: none may go there *)
}

(* A line longer than 100 columns is broken, and goes on 8 columns further in than it started. *)
let width = 100
let further = 8

(* The columns for a text [indent] columns in: some, however deep it stands. *)
let room_at indent = max 30 (width - indent)

(* Where [text] may be broken so that its first line has at most [room] columns: the place where the rest starts. The
   one outside the most brackets, the last of those; an operator's and an opening bracket's count as further in than
   a comma's, and so does one that leaves a short line. Without one that fits, the first past the room. The text is the
   one from [base] on, and the places are counted from there. *)
let break_at ~room text base =
  let n = String.length text - base in
  let at i = text.[base + i] in
  let best = ref None and past = ref None in
  let depth = ref 0 and angles = ref 0 and quote = ref false and fin = ref false in
  let is_at p s = p + String.length s <= n && String.sub text (base + p) (String.length s) = s in
  (* [upto]: the end of the line; [from]: the start of the rest *)
  let place upto from cost =
    if upto > 0 && from < n && not (is_at from "[[") then
      if upto <= room then begin
        let cost = (4 * !depth) + (8 * !angles) + cost + if upto * 3 < room then 4 else 0 in
        match !best with
        | Some (c, _, _) when c < cost -> ()
        | _ -> best := Some (cost, upto, from)
      end
      else if !past = None then past := Some (0, upto, from) in
  let i = ref 0 in
  while not !fin && !i < n do
    let c = at !i in
    (if !quote then (if c = '\\' then incr i else if c = '"' then quote := false)
     else
       match c with
       | '"' -> quote := true
       | '\'' when !i + 2 < n && at (!i + 1) <> '\\' && at (!i + 2) = '\'' -> i := !i + 2
       | '\'' when !i + 3 < n && at (!i + 1) = '\\' && at (!i + 3) = '\'' -> i := !i + 3
       | '(' | '{' | '[' ->
         incr depth;
         if c <> '[' then place (!i + 1) (!i + 1) 2
       | ')' | '}' | ']' -> decr depth
       | '<' when !i > 0 && is_ident_char (at (!i - 1)) -> incr angles
       | '>' when !angles > 0 && at (!i - 1) <> '-' -> decr angles
       | (',' | ';') when !i + 1 < n && at (!i + 1) = ' ' -> place (!i + 1) (!i + 2) 0
       | ' ' ->
         if is_at !i " // " then (place !i (!i + 1) 0; fin := true)
         else if is_at !i " && " || is_at !i " || " then place (!i + 3) (!i + 4) 1
         else if is_at !i " ? " || is_at !i " : " then place !i (!i + 1) 1
         else if is_at !i " + " || is_at !i " - " || is_at !i " * " || is_at !i " / " then place (!i + 2) (!i + 3) 2
         else if is_at !i " == " || is_at !i " != " || is_at !i " <= " || is_at !i " >= " then place (!i + 3) (!i + 4) 2
         else if is_at !i " < " || is_at !i " > " then place (!i + 2) (!i + 3) 2
         else if is_at !i " = " then place (!i + 2) (!i + 3) 3
       | _ -> ());
    (* (past the room no place is better than one found: the rest of a long text is not read again for each of its lines) *)
    if !i > room && (!best <> None || !past <> None) then fin := true;
    incr i
  done;
  match !best with Some (_, upto, from) -> Some (upto, from) | None -> Option.map (fun (_, upto, from) -> (upto, from)) !past

let wrap ~indent text =
  let n = String.length text in
  let pad = String.make further ' ' in
  (* (the rest is not copied for each line: a table's text may have megabytes) *)
  let rec go acc base =
    let first = base = 0 in
    let left = n - base in
    let line k = let t = String.sub text base k in if first then t else pad ^ t in
    let room = room_at (indent + if first then 0 else further) in
    if left <= room || (left >= 2 && text.[base] = '/' && text.[base + 1] = '/') then List.rev (line left :: acc)
    else
      match break_at ~room text base with
      | None -> List.rev (line left :: acc)
      | Some (upto, from) -> go (line upto :: acc) (base + from) in
  if n <= room_at indent || starts "//" text || starts "#" text then [ text ] else go [] 0

(* A comment's line, broken at a space where it is long. *)
let wrap_comment ~indent text =
  let rec go text =
    let n = String.length text in
    let room = room_at indent in
    if n <= room then [ text ]
    else
      let rec space i = if i <= 12 then None else if text.[i] = ' ' && text.[i - 1] <> ' ' then Some i else space (i - 1) in
      match space room with
      | None -> [ text ]
      | Some i -> String.sub text 0 i :: go ("//         " ^ String.trim (String.sub text i (n - i))) in
  go text

let record o = function Some id -> o.records <- (o.line, id) :: o.records | None -> ()

(* The source map's frame records (specification 7.5, E3), given to it among the
   statement records under negative ids: a function of the program (one with a fn_, which a
   traceback names) from its opening brace to its closing one, with its Python name and def line;
   and a guard's lambda (a try's body or clause, a with's body), which is part of the function
   around it. The report reads them to turn the return addresses of the frames an error's jump
   left into the program's frames. *)
type frame = Func of { last : int; def_line : int; fname : string; machine : bool } | Lambda of { last : int }

let frames : (int, frame) Hashtbl.t = Hashtbl.create 64
let next_frame = ref 0

(* The record of a frame whose text starts at C++ line [first]. *)
let frame_record o first f =
  decr next_frame;
  Hashtbl.replace frames !next_frame f;
  o.records <- (first, !next_frame) :: o.records

(* The frame record a negative id stands for (Decls.source_map). *)
let frame_of id = Hashtbl.find_opt frames id

(* The name and def line of a function body's fn_ (C++ string literal, number), if it has one,
   and whether it is a generator's machine function (its fn_ is [[maybe_unused]]: Decls.
   lower_generator), which is part of the generator's frame as a guard's lambda is part of its
   function's. *)
let fn_constant (body : stmt list) =
  let line_of = function Id s -> int_of_string_opt s | Line l -> Some l | _ -> None in
  List.find_map (fun (x : stmt) ->
      match x.st with
      | Decl (t, "fn_", Brace [ Id name; _; def ]) when String.length name >= 2 ->
        Option.map (fun d -> (String.sub name 1 (String.length name - 2), d, String.starts_with ~prefix:"[[maybe_unused]]" t))
          (line_of def)
      | _ -> None) body

let put o indent text =
  Buffer.add_string o.buf (String.make indent ' ');
  Buffer.add_string o.buf text;
  Buffer.add_char o.buf '\n';
  o.line <- o.line + 1;
  o.room <- width - indent - String.length text

let blank_line o =
  Buffer.add_char o.buf '\n';
  o.line <- o.line + 1;
  o.room <- -1

(* A comment's text: "// ..." *)
let comment_text o indent text =
  List.iter (fun t -> put o indent (if t.[String.length t - 1] = '\\' then t ^ " (end of line)" else t)) (wrap_comment ~indent text);
  o.room <- -1

let wrapped_line o indent text =
  if text = "" then blank_line o
  else if starts "//" text && not (String.contains text '\n') then comment_text o (indent * 4) text
  else
    (* (a text may hold line breaks of its own, a template head before its declaration) *)
    List.iter (fun part -> List.iter (put o (indent * 4)) (wrap ~indent:(indent * 4) part)) (String.split_on_char '\n' text)

(* A line with the breaks of a table's rows in it (Rows): each piece a line of its own. *)
let plain_line o indent text =
  let n = String.length text in
  let rec go indent start =
    let rec next i = if i < n && not (is_break text.[i]) then next (i + 1) else i in
    let i = next start in
    wrapped_line o indent (String.sub text start (i - start));
    if i < n then go (if text.[i] = break_in then indent + 1 else if text.[i] = break_out then indent - 1 else indent) (i + 1) in
  go indent 0

(* A line, broken before each Lined operand's mark: the operand starts a C++ line of its own,
   two levels in, recorded for its Python line, so that an error in it is reported there (a
   compiler gives an operation the line where it starts). *)
let line o indent text =
  let text = respell text in
  match String.index_opt text mark_start with
  | None -> plain_line o indent text
  | Some _ ->
    let rstrip s =
      let n = ref (String.length s) in
      while !n > 0 && s.[!n - 1] = ' ' do decr n done;
      String.sub s 0 !n in
    let pieces = String.split_on_char mark_start text in
    let first = rstrip (List.hd pieces) in
    if first <> "" then plain_line o indent first;
    List.iter (fun p ->
        let k = String.index p mark_end in
        record o (Some (int_of_string (String.sub p 0 k)));
        plain_line o (indent + 2) (rstrip (String.sub p (k + 1) (String.length p - k - 1)))) (List.tl pieces)

let init_text = function
  | NoInit -> ""
  | Eq e -> " = " ^ expr e
  | Brace xs -> "{" ^ String.concat ", " (List.map expr xs) ^ "}"

(* A comment line. A backslash at its end would splice the next line of C++
   into the comment, so such a line gets a closing mark. *)
let comment_line l =
  (* a Lined operand's marks never come from a comment's text (a Python line quoted in it may
     hold the bytes, in a string literal): written as escapes there *)
  let l =
    let is_mark c = c >= mark_start && c <= break_same in
    if String.exists is_mark l then
      String.concat "" (List.map (fun c -> if is_mark c then Printf.sprintf "\\x%02x" (Char.code c) else String.make 1 c)
                          (List.init (String.length l) (String.get l)))
    else l in
  if l = "" then "//"
  else if l.[String.length l - 1] = '\\' then "// " ^ l ^ " (end of line)"
  else "// " ^ l

let comment o ind lines = List.iter (fun l -> comment_text o (ind * 4) (comment_line l)) lines

(* An argument of a test macro: in parentheses where a comma outside parentheses (a template's
   arguments, `make<Pair<A, B>>()`, a braced list's items) would split it into two of the preprocessor's. *)
let macro_arg text =
  let n = String.length text in
  let rec top_comma i depth quote =
    if i >= n then false
    else
      let c = text.[i] in
      if quote then if c = '\\' then top_comma (i + 2) depth true else top_comma (i + 1) depth (c <> '"')
      else
        match c with
        | '"' -> top_comma (i + 1) depth true
        | '(' -> top_comma (i + 1) (depth + 1) false
        | ')' -> top_comma (i + 1) (depth - 1) false
        | ',' when depth = 0 -> true
        | c when is_break c -> true   (* (a table's rows: commas in braces, which are none to the preprocessor) *)
        | _ -> top_comma (i + 1) depth false
  in
  if top_comma 0 0 false then "(" ^ text ^ ")" else text

(* -- statements ------------------------------------------------------------------- *)

(* -- what stands behind a statement ------------------------------------------------- *)

(* What a function does for the runtime between its statements, in few words (snakehead/check.hpp, roots.hpp), printed
   behind the statement it belongs to (docs/design/readable-cpp.md). *)
type word =
  | Keep of string  (** a local into its slot *)
  | Drop of string  (** a slot emptied *)
  | Checked of int
  | Gc
  | Poll of int
  | Other of string

let shown_line l = if !src_lines then l else 0

let raised = Call (Id "snakehead::raised", [])

(* How a test leaves a generator's machine: the statements in its if, whose first may be the traceback's entry. *)
let leaves_machine (b : stmt list) =
  let leaves = function
    | [ { st = ExprS (Bin ("=", Id "state", Id "-1")); _ }; { st = Return (Some (Call (Id "snakehead::raised_out", [ Id "this" ]))); _ } ] -> true
    | _ -> false in
  match b with
  | { st = ExprS (Call (Id "snakehead::tb_here", [ Id "&fn_"; Line l ])); _ } :: rest when leaves rest -> Some (Some l)
  | b when leaves b -> Some None
  | _ -> None

(* The words of a statement that is nothing of the program's; none for one of the program's. *)
let words (x : stmt) : word list option =
  let call name xs = Some [ Other (name ^ "(" ^ String.concat ", " (List.map expr xs) ^ ")") ] in
  match x.st with
  | Test (TCheck l) -> Some [ Checked l ]
  | Test TPass -> Some [ Other "SNK_PASS()" ]
  | Test (TSafepoint l) -> Some [ Poll l ]
  | ExprS (Call (Id f, xs)) when starts shadow_ns f -> (
    match root_store (Call (Id f, xs)), xs with
    | Some (k, Id v), _ when local v = slot_name k -> Some [ Keep (local v) ]
    | Some (k, Call (Id "snakehead::Int", [])), _ -> Some [ Drop (slot_name k) ]
    | Some (_, Bin (op, Id _, _)), _ when assigns op -> None
    | Some (k, x), _ -> Some [ Other ("SNK_KEEP_AS(" ^ slot_name k ^ ", " ^ expr x ^ ")") ]
    | None, _ ->
      match slot_of "unroot" f, slot_of "root_moved" f, after shadow_ns f with
      | Some k, _, _ -> Some [ Drop (slot_name k) ]
      | _, Some k, _ when (match xs with [ _; Id v ] -> local v = slot_name k | _ -> false) -> Some [ Other ("SNK_KEEP_MOVED(" ^ slot_name k ^ ")") ]
      | _, _, "safe_point" -> Some [ Gc ]
      | _, _, "safe_point_with" -> call "SNK_GC_WITH" xs
      | _, _, "safe_point_big" -> call "SNK_GC_BIG" xs
      | _, _, "safe_point_big_with" -> call "SNK_GC_BIG_WITH" xs
      | _ -> call f xs)
  | ExprS (Call (Id (("snakehead::expect_none_left" | "snakehead::expect_only_exit_left") as f), [])) -> call f []
  | If (c, b, []) when c = raised -> (
    match leaves_machine b with
    | Some (Some l) -> Some [ Other (Printf.sprintf "SNK_LEAVE_CHECK(%s)" (place_text l)) ]
    | Some None -> Some [ Other "SNK_LEAVE_PASS()" ]
    | None -> None)
  | If (Un ("!", Call (Id "SNK_POLLED", [])), b, []) when leaves_machine b = Some None -> Some [ Other "SNK_LEAVE_POLL()" ]
  | _ -> None

(* The words' text, one string for each: neighbours joined (up to eight locals, in [room] columns), and the two pairs. *)
let word_texts ~room words =
  let list word name more rest =
    let rec go text n = function
      | w :: rest when n < 8 -> (
        match more w with
        | Some b when String.length text + 2 + String.length b + 2 <= room -> go (text ^ ", " ^ b) (n + 1) rest
        | _ -> (text ^ ");", w :: rest))
      | rest -> (text ^ ");", rest) in
    go (word ^ "(" ^ name) 1 rest in
  let rec go = function
    | [] -> []
    | Keep a :: rest ->
      let t, rest = list "SNK_KEEP" a (function Keep b -> Some b | _ -> None) rest in
      t :: go rest
    | Drop a :: rest ->
      let t, rest = list "SNK_DROP" a (function Drop b -> Some b | _ -> None) rest in
      t :: go rest
    | Checked l :: Gc :: rest -> Printf.sprintf "SNK_CHECK_GC(%s);" (place_text l) :: go rest
    | Gc :: Poll l :: rest -> Printf.sprintf "SNK_GC_POLL(%s);" (place_text l) :: go rest
    | Checked l :: rest -> Printf.sprintf "SNK_CHECK(%s);" (place_text l) :: go rest
    | Poll l :: rest -> Printf.sprintf "SNK_POLL(%s);" (place_text l) :: go rest
    | Gc :: rest -> "SNK_GC();" :: go rest
    | Other t :: rest -> (t ^ ";") :: go rest in
  go words

(* Words behind the last line, where they all fit there; else on lines of their own, two levels in. *)
let rec behind ?(first = []) o ind src words =
  (* (a frame of roots, a long word, does not take those before it to its line) *)
  let is_roots = function Other t -> starts "SNK_ROOTS" t | _ -> false in
  let rec before acc = function w :: rest when not (is_roots w) -> before (w :: acc) rest | rest -> (List.rev acc, rest) in
  match before [] words with
  | (_ :: _ as ws), (_ :: _ as rest) -> behind ~first o ind src ws; behind o ind src rest
  | _ ->
  let first = List.map respell first and words = List.map (function Other t -> Other (respell t) | w -> w) words in
  let texts = first @ word_texts ~room:(room_at ((ind + 2) * 4)) words in
  let text = String.concat " " texts in
  if texts = [] then ()
  else if 2 + String.length text <= o.room then begin
    Buffer.truncate o.buf (Buffer.length o.buf - 1);
    Buffer.add_string o.buf ("  " ^ text ^ "\n");
    o.room <- o.room - 2 - String.length text
  end
  else begin
    record o src;
    let indent = (ind + 2) * 4 in
    let rec lines cur = function
      | [] -> [ cur ]
      | t :: rest when String.length cur + 1 + String.length t <= room_at indent -> lines (cur ^ " " ^ t) rest
      | t :: rest -> cur :: lines t rest in
    List.iter (line o (ind + 2)) (lines (List.hd texts) (List.tl texts))
  end

(* The frame of roots: SNK_ROOTS(context, T0, T1, ...) of the tree, and the stores after it, to its elements by
   name; and the statements after them. A slot whose local is stored at once is its bare name, which gives the type. *)
let roots_of (body : stmt list) =
  match body with
  | { st = ExprS (Call (Id "SNK_ROOTS", Id context :: types)); _ } :: rest ->
    (* (each type with the number of its slot: a function may have a frame in each of its branches) *)
    let slots = List.map (function Index (Id t, Id k) -> (int_of_string k, t) | t -> invalid_arg ("Emit: a slot " ^ expr t)) types in
    let bare = Hashtbl.create 8 in
    let rec stores = function
      | ({ st = ExprS e; _ } : stmt) :: rest as all -> (
        match root_store e with
        | Some (k, Id v) when local v = slot_name k && List.exists (fun (j, t) -> j = k && not (starts (shadow_ns ^ "Erased") t)) slots && not (Hashtbl.mem bare k) -> Hashtbl.replace bare k (); stores rest
        | _ -> all)
      | rest -> rest in
    let rest = stores rest in
    let elements = List.map (fun (k, t) -> if Hashtbl.mem bare k then slot_name k else "(" ^ t ^ ") " ^ slot_name k) slots in
    let rec groups = function
      | [] -> []
      | xs -> ("(" ^ String.concat ", " (List.filteri (fun i _ -> i < 64) xs) ^ ")") :: groups (List.filteri (fun i _ -> i >= 64) xs) in
    let name, elements = if List.length elements > 64 then ("SNK_ROOTS_GROUPS", groups elements) else ("SNK_ROOTS", elements) in
    let name, elements = if context = "depth_.context()" then (name, elements) else (name ^ "_IN", context :: elements) in
    Some (name ^ "(" ^ String.concat ", " elements ^ ")", rest)
  | _ -> None

(* The words the statements start with, and the statements after those. *)
let words_of (b : stmt list) =
  let rec go acc b =
    match roots_of b with
    | Some (roots, rest) -> go ([ Other roots ] :: acc) rest
    | None ->
      match b with
      | x :: rest when words x <> None -> go (Option.get (words x) :: acc) rest
      | _ -> (List.concat (List.rev acc), b) in
  go [] b

(* The names of the slots of a function: each its local's, with a number after it where another slot has it (a
   with's `as` value may have a local's name). *)
let name_slots (body : stmt list) =
  Hashtbl.reset slot_names;
  let taken = Hashtbl.create 16 in
  let name k v =
    if not (Hashtbl.mem slot_names k) then begin
      let rec free i = let n = if i = 1 then v else Printf.sprintf "%s_%d" v i in if Hashtbl.mem taken n then free (i + 1) else n in
      let n = free 1 in
      Hashtbl.replace taken n ();
      Hashtbl.replace slot_names k n
    end in
  let rec ex e =
    (match root_store e with
     | Some (k, (Id v | Bin (_, Id v, _))) when is_name v -> name k (local v)
     | _ -> ());
    match e with
    | Id _ | Line _ | Rows _ -> ()
    | Call (g, xs) -> ex g; List.iter ex xs
    | Bin (_, a, b) | Index (a, b) -> ex a; ex b
    | Un (_, a) | Dot (a, _) | Arrow (a, _) | Post (_, a) | Lined (_, a) -> ex a
    | Cond (a, b, c) -> ex a; ex b; ex c
    | Braced (_, xs) -> List.iter ex xs in
  let init = function NoInit -> () | Eq e -> ex e | Brace es -> List.iter ex es in
  let rec st (x : stmt) = match x.st with
    | Decl (_, _, i) -> init i
    | ExprS e | Return (Some e) | Test (TRequire (e, _) | TMissed (e, _) | TRaise (e, _)) -> ex e
    | If (c, a, b) -> ex c; List.iter st a; List.iter st b
    | Check (c, s) -> ex c; st s
    | While (c, a) | Switch (c, a) -> ex c; List.iter st a
    | For (h, a) -> ex h.fstart; ex h.fcond; ex h.fstep; List.iter st a
    | ForEach (_, _, r, a) -> ex r; List.iter st a
    | Block a -> List.iter st a
    | TryGuard (a, hs, e, f) ->
      List.iter st a;
      List.iter (fun (_, _, h) -> List.iter st h) hs;
      Option.iter (List.iter st) e;
      Option.iter (List.iter st) f
    | WithGuard (m, _, _, a, b, _) -> ex m; List.iter st a; List.iter st b
    | Comment _ | Return None | Test (TCheck _ | TPass | TSafepoint _) | Break | Continue | Case _ | Blank -> () in
  List.iter st body

(* -- statements ----------------------------------------------------------------------- *)

(* Whether the function being printed names its frame (SNK_FRAME, SNK_LIB_FRAME), which its guards' blocks then use. *)
let framed = ref false

(* A guard's block without its lambda's own frame, where the function has one: the words of check.hpp say what a
   test in a block returns. *)
let block_body = function
  | { st = ExprS (Call (Id ("SNK_FRAME" | "SNK_LIB_FRAME"), [ Id "void" ])); _ } :: rest when !framed -> rest
  | b -> b

(* Whether the text may stand as an argument of a macro's in the middle: no comma outside parentheses. *)
let plain_arg t = macro_arg t = t

let rec stmt o ind (x : stmt) =
  (match x.st with Comment _ | Blank -> () | _ -> record o x.src);
  match x.st with
  | Comment ls -> comment o ind ls
  | Blank -> blank_line o
  | Decl (t, n, i) ->
    (* a function's fn_ is {name, file, line}: its line is a source position like a Line's *)
    let i = if not !src_lines && n = "fn_" then
        match i with
        | Brace (a :: b :: _ :: rest) -> Brace (a :: b :: Id "0" :: rest)
        | _ -> i
      else i in
    line o ind (t ^ " " ^ n ^ init_text i ^ ";")
  | ExprS e -> line o ind (expr e ^ ";")
  | Return None -> line o ind "return;"
  | Return (Some e) -> line o ind ("return " ^ expr e ^ ";")
  | Break -> line o ind "break;"
  | Continue -> line o ind "continue;"
  | Check (c, body) ->
    line o ind ("if (" ^ expr c ^ ")");
    (match words body with
     | Some ws -> List.iter (line o (ind + 1)) (word_texts ~room:width ws)
     | None -> stmt o (ind + 1) body)
  | Test (TRequire (ok, l)) -> line o ind (Printf.sprintf "SNK_REQUIRE(%s, %s);" (macro_arg (expr ok)) (place_text l))
  | Test (TMissed (ok, f)) -> line o ind (Printf.sprintf "SNK_MISSED(%s, %s);" (macro_arg (expr ok)) f)
  | Test (TRaise (x, l)) -> line o ind (Printf.sprintf "SNK_RAISE(%s, %s);" (macro_arg (expr x)) (place_text l))
  | Test (TCheck _ | TPass | TSafepoint _) -> behind o ind x.src (Option.value (words x) ~default:[])
  | If (Un ("!", ok), b, []) when (match leaves_machine b with Some (Some _) -> true | _ -> false) ->
    (match leaves_machine b with
     | Some (Some l) -> line o ind (Printf.sprintf "SNK_LEAVE_REQUIRE(%s, %s);" (macro_arg (expr ok)) (place_text l))
     | _ -> ())
  | If (c, b, e) ->
    line o ind ("if (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    else_part o ind e
  | While (c, b) ->
    line o ind ("while (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    close o ind "}"
  | For (h, b) ->
    (* no variable: no initialisation (`for (; i < e; ++i)`, a strip-mined loop's inner loop) *)
    let init = if h.fvar = "" then "" else (match h.ftype with Some t -> t ^ " " | None -> "") ^ h.fvar ^ " = " ^ expr h.fstart in
    line o ind ("for (" ^ init ^ "; " ^ expr h.fcond ^ "; " ^ expr h.fstep ^ ") {");
    block o (ind + 1) b;
    close o ind "}"
  | ForEach (t, n, r, b) ->
    line o ind ("for (" ^ t ^ " " ^ n ^ " : " ^ expr r ^ ") {");
    block o (ind + 1) b;
    close o ind "}"
  | Block b ->
    line o ind "{";
    block o (ind + 1) b;
    close o ind "}"
  | Switch (c, b) ->
    line o ind ("switch (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    close o ind "}"
  | Case l -> line o (max 0 (ind - 1)) l
  | TryGuard (body, excepts, otherwise, finally) ->
    let clauses =
      List.map (fun (ts, v, b) ->
          let name = match v with Some v -> ", " ^ v | None -> "" in
          match ts with
          | [ t ] when plain_arg t -> (Printf.sprintf "SNK_EXCEPT(%s%s)" t name, b)
          | c :: classes when plain_arg c -> (Printf.sprintf "SNK_EXCEPT_OF(%s, (%s)%s)" c (String.concat ", " classes) name, b)
          | _ -> invalid_arg "Emit: an except clause of no class, or of one with a comma in its name") excepts
      @ (match otherwise with Some b -> [ ("SNK_ELSE", b) ] | None -> [])
      @ (match finally with Some b -> [ ("SNK_FINALLY", b) ] | None -> [])
    in
    (* (the line of a block's head is the function's own, which calls snakehead::try_: the lambda's start under it) *)
    let part b =
      let first = o.line in
      o.room <- -1;
      block o (ind + 1) (block_body b);
      frame_record o first (Lambda { last = o.line }) in
    line o ind "SNK_TRY {";
    part body;
    List.iter (fun (head, b) -> line o ind ("} " ^ head ^ " {"); part b) clauses;
    line o ind "} SNK_END_GUARD"
  | WithGuard (m, t, v, body, suppressed, l) ->
    let param = t ^ (match v with Some v -> " " ^ v | None -> "") in
    let first = o.line in
    let asked = suppressed <> [] in
    if shown_line l > 0 || not !src_lines then begin
      line o ind (Printf.sprintf "%s(%s, %d, %s) {" (if asked then "SNK_WITH_ASKED" else "SNK_WITH") (macro_arg (expr m)) (shown_line l) param);
      o.room <- -1;
      block o (ind + 1) (block_body body);
      frame_record o first (Lambda { last = o.line });
      line o ind (if asked then "} SNK_SUPPRESSED {" else "} SNK_END_WITH")
    end else begin
      line o ind (Printf.sprintf "%ssnakehead::with_(%s, [&](%s) {" (if asked then "if (" else "") (expr m) param);
      o.room <- -1;
      block o (ind + 1) body;
      frame_record o first (Lambda { last = o.line });
      line o ind (if asked then "})) {" else "});")
    end;
    if asked then begin
      block o (ind + 1) suppressed;
      close o ind "}"
    end

(* A closing brace: words never stand behind one. *)
and close o ind text =
  line o ind text;
  o.room <- -1

and else_part o ind = function
  | [] -> close o ind "}"
  | [ ({ st = If (c, b, e); _ } as x) ] when words x = None && leaves_machine b = None ->
    record o x.src;
    line o ind ("} else if (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    else_part o ind e
  | e ->
    line o ind "} else {";
    block o (ind + 1) e;
    close o ind "}"

(* The statements of a block, each with the words that follow it behind it. A comment that stands before words is
   the next statement's: the words come first. *)
and block o ind b =
  let is_layout (x : stmt) = match x.st with Comment _ | Blank -> true | _ -> false in
  (* a comment and a blank line go after the words that follow them *)
  let rec words_first held = function
    | x :: rest when is_layout x -> words_first (x :: held) rest
    | [] -> List.rev held
    | all when held <> [] ->
      let n = List.length all in
      let _, rest = words_of all in
      let k = n - List.length rest in
      List.filteri (fun i _ -> i < k) all @ List.rev_append held (words_first [] rest)
    | x :: rest -> x :: words_first [] rest in
  let rec go = function
    | [] -> ()
    | (x : stmt) :: rest as all ->
      match words_of all with
      | (_ :: _ as ws), rest ->
        behind o ind x.src ws;
        go rest
      | [], _ ->
        match x.st with
        (* x = e, its value into x's slot *)
        | ExprS e when root_store e <> None ->
          let k, e = Option.get (root_store e) in
          let v = match e with Bin (_, Id v, _) -> local v | _ -> "" in
          stmt o ind { x with st = ExprS e };
          let ws, rest = words_of rest in
          let own = if v = slot_name k then Keep v else Other ("SNK_KEEP_AS(" ^ slot_name k ^ ", " ^ v ^ ")") in
          behind o ind x.src (own :: ws);
          go rest
        (* a guard after which the pending exception is passed on *)
        | TryGuard _ when (match rest with { st = Test TPass; _ } :: _ -> true | _ -> false) ->
          stmt o ind x;
          Buffer.truncate o.buf (Buffer.length o.buf - String.length "SNK_END_GUARD\n");
          Buffer.add_string o.buf "SNK_END_TRY\n";
          o.room <- o.room + 2;
          go (List.tl rest)
        | _ -> stmt o ind x; go rest in
  go (words_first [] b)

(* -- a function's body ------------------------------------------------------------------ *)

(* Its head (its frame in a traceback, what a failed test returns, its depth, its roots) and the statements after it. *)
let head_of (body : stmt list) =
  let shown = function Id s -> s | Line l -> string_of_int (shown_line l) | e -> expr e in
  let fn, rest = match body with
    | { st = Decl (t, "fn_", Brace [ name; Id "snk_file_"; l ]); _ } :: rest -> (Some (t, shown name, shown l), rest)
    | _ -> (None, body) in
  let frame, rest = match rest with
    | { st = ExprS (Call (Id (("SNK_FRAME" | "SNK_LIB_FRAME") as f), [ Id ret ])); _ } :: rest -> (Some (f, ret), rest)
    | _ -> (None, rest) in
  let enter, rest = match rest with
    | { st = ExprS (Call (Id (("SNK_ENTER" | "SNK_ENTER_POLL") as f), [])); _ } :: rest when frame <> None -> (Some f, rest)
    | _ -> (None, rest) in
  let head = match fn, frame, enter with
    | Some (_, name, l), Some ("SNK_FRAME", ret), e ->
      let word = match e with Some "SNK_ENTER" -> "SNK_DEF" | Some _ -> "SNK_DEF_RECURSIVE" | None -> "SNK_DEF_LEAF" in
      Some (Printf.sprintf "%s(%s, %s, %s);" word name l ret)
    | Some (t, name, l), None, None when starts "[[maybe_unused]]" t -> Some (Printf.sprintf "SNK_PART_OF(%s, %s);" name l)
    | None, Some ("SNK_LIB_FRAME", ret), Some "SNK_ENTER" -> Some (Printf.sprintf "SNK_LIB_DEF(%s);" ret)
    | None, Some ("SNK_LIB_FRAME", ret), Some _ -> Some (Printf.sprintf "SNK_LIB_DEF_RECURSIVE(%s);" ret)
    | None, Some (f, ret), None -> Some (Printf.sprintf "%s(%s);" f ret)
    | _ -> None in
  let rest = if head = None then body else rest in
  (* the roots right under it, before the comment of the first statement *)
  let rec comments acc = function
    | ({ st = Comment _ | Blank; _ } as c) :: rest -> comments (c :: acc) rest
    | rest -> (List.rev acc, rest) in
  let cs, under = comments [] rest in
  match roots_of under with
  | Some (roots, rest) -> (Option.to_list head @ [ roots ^ ";" ], cs @ rest)
  | None -> (Option.to_list head, rest)

let rec func_body o ind (body : stmt list) =
  match body with
  (* (a large frame's: the whole body is a lambda's, whose head follows) *)
  | ({ st = ExprS (Call (Id ("SNK_LARGE_FRAME" | "SNK_LARGE_FRAME_DEV"), _)); _ } as x) :: rest -> stmt o ind x; func_body o ind rest
  | _ ->
  name_slots body;
  framed := List.exists (fun (x : stmt) -> match x.st with ExprS (Call (Id ("SNK_FRAME" | "SNK_LIB_FRAME"), _)) -> true | _ -> false) body;
  let head, rest = head_of body in
  (match head with
   | [] -> ()
   | first :: more ->
     line o ind first;
     List.iter (fun t -> if 2 + String.length (respell t) <= o.room then behind ~first:[ t ] o ind None [] else line o ind t) more;
     (* the words before the first statement are the head's *)
     let ws, rest' = words_of rest in
     behind o ind None ws;
     let rec drop = function { st = Blank; _ } :: r -> drop r | r -> r in
     let rest' = drop rest' in
     if rest' <> [] then blank_line o;
     block o ind rest');
  if head = [] then block o ind rest;
  Hashtbl.reset slot_names

(* -- declarations ----------------------------------------------------------------- *)

let one_line (x : stmt) = match x.st with Return (Some e) -> "return " ^ expr e ^ ";" | _ -> ""

let signature (f : func) =
  (if f.ret = "" then "" else f.ret ^ " ") ^ f.name ^ "(" ^ String.concat ", " f.params ^ ")" ^ f.qual

let rec func o ind ~inline (f : func) =
  (* (its locals' names and its fields, while it is printed) *)
  Spelling.name_locals f;
  List.iter (fun n -> Hashtbl.replace fields n ()) f.fields;
  Fun.protect ~finally:(fun () -> Hashtbl.reset Spelling.locals; Hashtbl.reset fields) (fun () -> func_ o ind ~inline f)

and func_ o ind ~inline (f : func) =
  comment o ind f.comment;
  record o f.fsrc;
  let sig_ = respell (f.prefix ^ signature f) in
  let one_line x = respell (one_line x) in
  match (f.inits, f.body) with
  | [], [] when f.ret = "" -> line o ind (sig_ ^ " {}")
  | [], [ ({ st = Return (Some _); _ } as r) ]
    when inline && String.length sig_ + String.length (one_line r) + (ind * 4) + 6 <= 100 ->
    record o r.src;
    line o ind (sig_ ^ " { " ^ one_line r ^ " }")
  | inits, body ->
    let init_texts = List.map (fun (n, e) -> respell (n ^ "(" ^ expr e ^ ")")) inits in
    let one = sig_ ^ (if inits = [] then "" else " : " ^ String.concat ", " init_texts) in
    if body = [] && String.length one + (ind * 4) + 3 <= 100 then line o ind (one ^ " {}")
    else begin
      if inits <> [] && String.length one + (ind * 4) > 100 then begin
        line o ind sig_;
        List.iteri (fun i t ->
            let last = i = List.length init_texts - 1 in
            line o (ind + 1) ((if i = 0 then ": " else "  ") ^ t ^ if last then "" else ",")) init_texts
      end else line o ind one;
      let first = o.line in
      line o ind "{";
      func_body o (ind + 1) body;
      (match fn_constant body with
       | Some (fname, def_line, machine) -> frame_record o first (Func { last = o.line; def_line; fname; machine })
       | None -> ());
      line o ind "}"
    end

let comment_lines = comment

(* The short names of the file being printed. *)
let file_names : names list ref = ref []

(* A class's tables (Lower.Decls) with the words of check.hpp, where they are the usual ones: the texts of its GcType
   and its Descriptor. The usual class has no base and no finalizer, and == of its objects is `is` (DescFlags::identity_eq). *)
let tables gc_type descriptor =
  (* (one that is traced with no lock: Lower.Decls_functions.by_words) *)
  let made = "::gc_type = snakehead::by_words(snakehead::GcType{" in
  let gc_type, words = match String.split_on_char '=' gc_type with
    | [ owner; rest ] when String.ends_with ~suffix:"});" gc_type && String.ends_with ~suffix:"::gc_type " owner ->
      let from = String.length owner - 10 and n = String.length made in
      if String.length gc_type > from + n && String.sub gc_type from n = made && rest <> "" then
        (String.sub gc_type 0 from ^ "::gc_type{" ^ String.sub gc_type (from + n) (String.length gc_type - from - n - 3) ^ "};", true)
      else (gc_type, false)
    | _ -> (gc_type, false) in
  let quoted s = String.length s >= 2 && s.[0] = '"' in
  match String.split_on_char ' ' gc_type with
  | "const" :: "snakehead::GcType" :: owner :: _ when String.contains owner '{' ->
    let c = String.sub owner 0 (String.index owner '{') in
    let c = if String.ends_with ~suffix:"::gc_type" c then String.sub c 0 (String.length c - 9) else "" in
    let gc flag = Printf.sprintf "const snakehead::GcType %s::gc_type{sizeof(%s), &snakehead::trace_object<%s>, nullptr, %s, 0, &%s::descriptor};" c c c flag c in
    let head = Printf.sprintf "const snakehead::Descriptor %s::descriptor{" c in
    let tail_of flags = Printf.sprintf "snakehead::Kind::Class, %s, snakehead::object_offset_of<%s>};" flags c in
    let mid s = String.sub s (String.length head) (String.length s - String.length head) in
    if is_name c && starts head descriptor then
      match String.split_on_char ',' (mid descriptor) with
      | name :: " nullptr" :: _ :: md :: _ when quoted name && gc_type = gc "false" && String.length md > 1 && quoted (after " " md) ->
        let md = after " " md in
        if descriptor = Printf.sprintf "%s%s, nullptr, &%s::gc_type, %s, snakehead::type_id(%s, %s), %s" head name c md md name (tail_of "snakehead::DescFlags::identity_eq")
        then Some (Printf.sprintf "SNK_CLASS_TABLES%s(%s, %s, %s);" (if words then "_BY_WORDS" else "") c name md) else None
      | name :: _ when quoted name && gc_type = gc "true"
                       && descriptor = Printf.sprintf "%s%s, nullptr, &%s::gc_type, nullptr, 0, %s" head name c (tail_of "0") ->
        Some (Printf.sprintf "SNK_GENERATOR_TABLES(%s, %s);" c name)
      | _ -> None
    else None
  | _ -> None

let rec decls o ind = function
  | DText g :: (DText d :: rest as after) -> (
    match tables g d with
    | Some t -> line o ind t; decls o ind rest
    | None -> decl o ind (DText g); decls o ind after)
  | d :: rest -> decl o ind d; decls o ind rest
  | [] -> ()

and decl o ind = function
  | DComment ls -> comment o ind ls
  | DText t -> line o ind t
  | DBlank -> line o 0 ""
  | DFunc f -> func o ind ~inline:false f
  | DStruct (comment, name, base, members, src) ->
    comment_lines o ind comment;
    record o src;
    (* a template: "template <class T> Name", its head on a line of its own *)
    let name =
      if String.starts_with ~prefix:"template <" name then begin
        let k = String.index name '>' in
        line o ind (String.sub name 0 (k + 1));
        String.trim (String.sub name (k + 1) (String.length name - k - 1))
      end else name in
    line o ind ("struct " ^ name ^ (match base with Some b -> " : " ^ b | None -> "") ^ " {");
    List.iter (function
        | MField (t, n, i) -> line o (ind + 1) (t ^ " " ^ n ^ init_text i ^ ";")
        | MText t -> line o (ind + 1) t
        | MBlank -> line o 0 ""
        | MFunc f -> func o (ind + 1) ~inline:true f) members;
    line o ind "};"
  | DNamespace (n, exported, ds) ->
    let outer = !Spelling.names in
    line o ind ((if exported then "export " else "") ^ "namespace " ^ n ^ " {");
    Spelling.names := List.find_opt (fun (s : names) -> s.ns = n) !file_names;
    line o 0 "";
    decls o ind ds;
    line o 0 "";
    Spelling.names := outer;
    line o ind ("}  // namespace " ^ n)

(* [d]'s C++ text alone (Cycle_unit reads what a declaration names). *)
let decl_text d =
  let o = { buf = Buffer.create 1024; line = 1; records = []; room = -1 } in
  decl o 0 d;
  Buffer.contents o.buf

(* [implementation]: the file is a module implementation unit (`module m;`, Split.split_module),
   not the module's interface unit (`export module m;`). *)
let file ?(implementation = false) (f : file) =
  let o = { buf = Buffer.create 8192; line = 1; records = []; room = -1 } in
  file_names := f.names;
  comment o 0 f.header;
  (match f.module_name with
   | Some m ->
     if f.includes <> [] || f.local_includes <> [] then begin
       (* the global module fragment: headers stay outside the module *)
       line o 0 "module;";
       line o 0 "";
       List.iter (fun i -> line o 0 ("#include <" ^ i ^ ">")) f.includes;
       List.iter (fun i -> line o 0 ("#include \"" ^ i ^ "\"")) f.local_includes;
       line o 0 ""
     end;
     line o 0 ((if implementation then "module " else "export module ") ^ m ^ ";");
     line o 0 ""
   | None ->
     (* an ordinary header or source (the header form) *)
     if f.pragma_once then (line o 0 "#pragma once"; line o 0 "");
     if f.includes <> [] || f.local_includes <> [] then begin
       List.iter (fun i -> line o 0 ("#include <" ^ i ^ ">")) f.includes;
       if f.includes <> [] && f.local_includes <> [] then line o 0 "";
       List.iter (fun i -> line o 0 ("#include \"" ^ i ^ "\"")) f.local_includes
     end);
  List.iter (fun i -> line o 0 ("import " ^ i ^ ";")) f.imports;
  List.iter (fun d -> line o 0 ""; decl o 0 d) f.decls;
  file_names := [];
  (Buffer.contents o.buf, List.rev o.records)

(* The locals the compiler made for the function (`snk_h_comp_39_15`, `snk_h_v_x_39_15`: the
   prefix Semantic.Names.hidden_prefix, which only those names begin with), by
   their first appearance in its text, so that the name no longer holds the Python line. The
   order is the code's, not the file's: moving a line above the function leaves it alone. The
   scanner skips string literals (a program string may contain such a name), so a changed
   literal still changes the digest. *)
let canonical_hidden text =
  let buf = Buffer.create (String.length text) in
  let tbl = Hashtbl.create 8 and next = ref 0 in
  let n = String.length text in
  let canon s =
    match Hashtbl.find_opt tbl s with
    | Some c -> c
    | None -> let c = Printf.sprintf "snk_h_%d" !next in incr next; Hashtbl.add tbl s c; c in
  let i = ref 0 and in_str = ref false and esc = ref false in
  while !i < n do
    let c = text.[!i] in
    if !in_str then begin
      Buffer.add_char buf c;
      (if !esc then esc := false else if c = '\\' then esc := true else if c = '"' then in_str := false);
      incr i
    end else if c = '"' then (Buffer.add_char buf c; in_str := true; incr i)
    else if c = 's' && !i + 6 <= n && String.sub text !i 6 = "snk_h_"
            && (!i = 0 || not (is_ident_char text.[!i - 1])) then begin
      let j = ref (!i + 1) in
      while !j < n && is_ident_char text.[!j] do incr j done;
      Buffer.add_string buf (canon (String.sub text !i (!j - !i)));
      i := !j
    end else (Buffer.add_char buf c; incr i)
  done;
  Buffer.contents buf

(* Each function of [f] (namespace-scope functions and member functions, by their qualified C++
   name, in the file's order) with a digest of its C++ text, its comment lines dropped (the
   `// file.py:N` lines among them, so re-wrapping a Python statement changes no digest of a
   function whose code holds no Python line, although it moves the lines of what follows).
   snakehead build --timings writes them (the per-function grain that
   B6's cache keeps).

   Independent of where the function is (B6): the Python source lines the code carries are
   printed as 0 (Emit.src_lines: every function's fn_, each test's traceback line, and a Line
   the assert, enum-lookup and overflow helpers take); the locals the compiler made are named
   by their first appearance in the function (canonical_hidden), not by their line; and a
   closure's struct is named by an ordinal within the module (Cnames.closure_struct). A class
   template's member gets one spelling, the class without its type arguments, whether it is
   defined in the class (Tagged::trace_fields) or outside it (Tagged<T>::init_). *)
let function_digests (f : file) : (string * string) list =
  let digest (fn : func) =
    let o = { buf = Buffer.create 256; line = 1; records = []; room = -1 } in
    let saved = !src_lines in
    src_lines := false;
    Fun.protect ~finally:(fun () -> src_lines := saved) (fun () ->
        func o 0 ~inline:false { fn with comment = [] });
    let lines = String.split_on_char '\n' (Buffer.contents o.buf) in
    let code l = let l = String.trim l in l <> "" && not (starts "//" l) in
    Digest.to_hex (Digest.string (canonical_hidden (String.concat "\n" (List.filter code lines)))) in
  let first_word s = match String.split_on_char ' ' s with w :: _ -> w | [] -> s in
  (* a class template's member defined outside its class names the class `Tagged<T>`; the
     member defined inside it names it `Tagged`. The digest's key uses the bare name, so that
     the two spellings are one function (B6). *)
  let bare_template s =
    match (String.index_opt s '<', String.index_opt s ':') with
    | Some lt, Some co when lt < co -> (
      match String.index_from_opt s lt '>' with
      | Some gt -> String.sub s 0 lt ^ String.sub s (gt + 1) (String.length s - gt - 1)
      | None -> s)
    | _ -> s in
  let rec go scope acc = function
    | DFunc fn -> (scope ^ bare_template fn.name, digest fn) :: acc
    | DStruct (_, name, _, members, _) ->
      let name = if String.starts_with ~prefix:"template <" name then String.trim (String.sub name (String.index name '>' + 1) (String.length name - String.index name '>' - 1)) else name in
      let cls = scope ^ first_word name ^ "::" in
      List.fold_left (fun acc -> function MFunc fn -> (cls ^ fn.name, digest fn) :: acc | _ -> acc) acc members
    | DNamespace (n, _, ds) -> List.fold_left (go (scope ^ n ^ "::")) acc ds
    | DComment _ | DText _ | DBlank -> acc in
  List.rev (List.fold_left (go "") [] f.decls)
