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

let rec prec = function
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
  match x with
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
  match e with
  | Id s -> s
  | Line l -> string_of_int (if !src_lines then l else 0)
  | Call (f, args) -> postfix f ^ "(" ^ String.concat ", " (List.map arg args) ^ ")"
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

type out = { buf : Buffer.t; mutable line : int; mutable records : (int * int) list }

(* A line longer than 100 columns is broken after the commas of its first
   argument list (a call's or a brace initialiser's), the continuation lines
   aligned after the opening bracket, as many arguments to a line as fit. *)
let width = 100

(* Without an argument list to break: after the last operator outside brackets
   that fits, the rest aligned under the start of the expression. *)
let rec wrap_binary ~indent text =
  let n = String.length text in
  let ops = [ " / "; " * "; " + "; " - "; " && "; " || " ] in
  let depth = ref 0 and quote = ref false and best = ref None and expr_start = ref 0 in
  let i = ref 0 in
  while !i < n do
    let c = text.[!i] in
    if !quote then (if c = '\\' then incr i else if c = '"' then quote := false)
    else begin
      (match c with
       | '"' -> quote := true
       | '(' | '{' | '[' -> incr depth
       | ')' | '}' | ']' -> decr depth
       | _ -> ());
      if !depth = 0 then begin
        if !expr_start = 0 && !i + 3 <= n && String.sub text !i 3 = " = " then expr_start := !i + 3;
        if !expr_start = 0 && !i = 0 && n > 7 && String.sub text 0 7 = "return " then expr_start := 7;
        List.iter (fun op ->
            let k = String.length op in
            if !i + k <= n && String.sub text !i k = op && indent + !i + k - 1 <= width && !i > !expr_start then
              best := Some (!i, k)) ops
      end
    end;
    incr i
  done;
  match !best with
  | Some (pos, k) ->
    let first = String.sub text 0 (pos + k - 1) in
    let rest = String.make !expr_start ' ' ^ String.sub text (pos + k) (n - pos - k) in
    if String.length rest >= n then [ text ] else first :: wrap_binary ~indent rest
  | None -> [ text ]

let wrap ~indent text =
  let n = String.length text in
  if indent + n <= width || (n >= 2 && String.sub text 0 2 = "//") then [ text ]
  else begin
    (* the first bracket whose contents have commas at their top level *)
    let rec find start =
      if start >= n then None
      else
        (* the next opening bracket outside a string or character literal: one inside a literal
           is not a place to break the line *)
        let rec next_open i quote =
          if i >= n then None
          else
            let c = text.[i] in
            if quote then
              if c = '\\' then next_open (i + 2) true else next_open (i + 1) (c <> '"')
            else
              match c with
              | '"' -> next_open (i + 1) true
              | '\'' when i + 2 < n && text.[i + 1] <> '\\' && text.[i + 2] = '\'' -> next_open (i + 3) false
              | '\'' when i + 3 < n && text.[i + 1] = '\\' && text.[i + 3] = '\'' -> next_open (i + 4) false
              | '(' | '{' -> Some i
              | _ -> next_open (i + 1) false
        in
        match next_open start false with
        | None -> None
        | Some o ->
          let depth = ref 0 and commas = ref [] and close = ref (-1) and quote = ref false in
          let i = ref (o + 1) in
          while !close < 0 && !i < n do
            let c = text.[!i] in
            if !quote then (if c = '\\' then incr i else if c = '"' then quote := false)
            else begin
              match c with
              | '"' -> quote := true
              | '(' | '{' | '[' -> incr depth
              | ')' | '}' | ']' -> if !depth = 0 then close := !i else decr depth
              | ',' when !depth = 0 -> commas := !i :: !commas
              | _ -> ()
            end;
            incr i
          done;
          if !commas <> [] && !close > 0 then Some (o, List.rev !commas, !close) else find (o + 1)
    in
    match find 0 with
    | None -> wrap_binary ~indent text
    | Some (o, commas, close) ->
      let starts = (o + 1) :: List.map (fun c -> c + 2) commas in
      let ends = List.map (fun c -> c + 1) commas @ [ close ] in
      let pieces = List.map2 (fun a b -> String.sub text a (b - a)) starts ends in
      let head = String.sub text 0 (o + 1) and tail = String.sub text close (n - close) in
      let pad = String.make (o + 1) ' ' in
      let lines = ref [] and cur = ref head in
      let count = List.length pieces in
      List.iteri (fun k p ->
          let p = if k = count - 1 then p ^ tail else p in
          let candidate = if k = 0 then !cur ^ p else !cur ^ " " ^ p in
          if k = 0 || indent + String.length candidate <= width then cur := candidate
          else begin
            lines := !cur :: !lines;
            cur := pad ^ p
          end) pieces;
      List.rev (!cur :: !lines)
  end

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

let wrapped_line o indent text =
  if text = "" then (Buffer.add_char o.buf '\n'; o.line <- o.line + 1)
  else
    List.iter (fun t ->
        Buffer.add_string o.buf (String.make (indent * 4) ' ');
        Buffer.add_string o.buf t;
        Buffer.add_char o.buf '\n';
        (* a text may hold line breaks of its own (a template head before its declaration): each
           one is a line of the file, which the records count *)
        o.line <- o.line + List.length (String.split_on_char '\n' t)) (wrap ~indent:(indent * 4) text)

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

(* The frame and line a with_ gives its runtime for an entry (snk_fn_: this frame's, null in a
   library frame); none at line 0. *)
let with_at l =
  let l = if !src_lines then l else 0 in
  if l > 0 then Printf.sprintf "snk_fn_, %d, " l else ""

let rec stmt o ind (x : stmt) =
  (match x.st with Comment _ | Blank -> () | _ -> record o x.src);
  match x.st with
  | Comment ls -> List.iter (fun l -> line o ind (comment_line l)) ls
  | Blank -> line o 0 ""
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
    stmt o (ind + 1) body
  | Test (TCheck l) -> line o ind (Printf.sprintf "SNK_CHECK(%d);" (if !src_lines then l else 0))
  | Test (TRequire (ok, l)) -> line o ind (Printf.sprintf "SNK_REQUIRE(%s, %d);" (macro_arg (expr ok)) (if !src_lines then l else 0))
  | Test TPass -> line o ind "SNK_PASS"
  | Test (TSafepoint l) -> line o ind (Printf.sprintf "SNK_SAFEPOINT(%d);" (if !src_lines then l else 0))
  | Test (TRaise (x, l)) -> line o ind (Printf.sprintf "SNK_RAISE(%s, %d);" (macro_arg (expr x)) (if !src_lines then l else 0))
  | If (c, b, e) ->
    line o ind ("if (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    else_part o ind e
  | While (c, b) ->
    line o ind ("while (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    line o ind "}"
  | For (h, b) ->
    (* no variable: no initialisation (`for (; i < e; ++i)`, a strip-mined loop's inner loop) *)
    let init = if h.fvar = "" then "" else (match h.ftype with Some t -> t ^ " " | None -> "") ^ h.fvar ^ " = " ^ expr h.fstart in
    line o ind ("for (" ^ init ^ "; " ^ expr h.fcond ^ "; " ^ expr h.fstep ^ ") {");
    block o (ind + 1) b;
    line o ind "}"
  | ForEach (t, n, r, b) ->
    line o ind ("for (" ^ t ^ " " ^ n ^ " : " ^ expr r ^ ") {");
    block o (ind + 1) b;
    line o ind "}"
  | Block b ->
    line o ind "{";
    block o (ind + 1) b;
    line o ind "}"
  | Switch (c, b) ->
    line o ind ("switch (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    line o ind "}"
  | Case l -> line o (max 0 (ind - 1)) l
  | TryGuard (body, excepts, otherwise, finally) ->
    line o ind "snakehead::try_(";
    let clauses =
      List.map (fun (ts, v, quiet, b) ->
          let name = match v with Some v -> " " ^ v | None -> "" in
          let head, tail = match ts with
            | [ t ] -> (Printf.sprintf "snakehead::except<%s>([&](%s*%s) {" t t name, "})")
            | c :: classes -> (Printf.sprintf "snakehead::except_as<%s>([&](%s*%s) {" (String.concat ", " (c :: classes)) c name, "})")
            | [] -> invalid_arg "Emit: an except clause of no class" in
          if quiet then ("snakehead::quiet(" ^ head, b, tail ^ ")") else (head, b, tail)) excepts
      @ (match otherwise with Some b -> [ ("snakehead::otherwise([&] {", b, "})") ] | None -> [])
      @ (match finally with Some b -> [ ("snakehead::finally([&] {", b, "})") ] | None -> [])
    in
    let first = o.line in
    line o (ind + 1) "[&] {";
    block o (ind + 2) body;
    let n = List.length clauses in
    frame_record o first (Lambda { last = o.line });
    line o (ind + 1) (if n = 0 then "});" else "},");
    List.iteri (fun i (head, b, tail) ->
        let first = o.line in
        line o (ind + 1) head;
        block o (ind + 2) b;
        frame_record o first (Lambda { last = o.line });
        line o (ind + 1) (tail ^ if i = n - 1 then ");" else ",")) clauses
  | WithGuard (m, t, v, body, [], l) ->
    let param = t ^ (match v with Some v -> " " ^ v | None -> "") in
    let first = o.line in
    line o ind (Printf.sprintf "snakehead::with_(%s%s, [&](%s) {" (with_at l) (expr m) param);
    block o (ind + 1) body;
    frame_record o first (Lambda { last = o.line });
    line o ind "});"
  | WithGuard (m, t, v, body, suppressed, l) ->
    let param = t ^ (match v with Some v -> " " ^ v | None -> "") in
    let first = o.line in
    line o ind (Printf.sprintf "if (snakehead::with_(%s%s, [&](%s) {" (with_at l) (expr m) param);
    block o (ind + 1) body;
    frame_record o first (Lambda { last = o.line });
    line o ind "})) {";
    block o (ind + 1) suppressed;
    line o ind "}"

and else_part o ind = function
  | [] -> line o ind "}"
  | [ ({ st = If (c, b, e); _ } as x) ] ->
    record o x.src;
    line o ind ("} else if (" ^ expr c ^ ") {");
    block o (ind + 1) b;
    else_part o ind e
  | e ->
    line o ind "} else {";
    block o (ind + 1) e;
    line o ind "}"

and block o ind b = List.iter (stmt o ind) b

(* -- declarations ----------------------------------------------------------------- *)

let one_line (x : stmt) = match x.st with Return (Some e) -> "return " ^ expr e ^ ";" | _ -> ""

let signature (f : func) =
  (if f.ret = "" then "" else f.ret ^ " ") ^ f.name ^ "(" ^ String.concat ", " f.params ^ ")" ^ f.qual

let func o ind ~inline (f : func) =
  List.iter (fun l -> line o ind (comment_line l)) f.comment;
  record o f.fsrc;
  let sig_ = f.prefix ^ signature f in
  match (f.inits, f.body) with
  | [], [] when f.ret = "" -> line o ind (sig_ ^ " {}")
  | [], [ ({ st = Return (Some _); _ } as r) ]
    when inline && String.length sig_ + String.length (one_line r) + (ind * 4) + 6 <= 100 ->
    record o r.src;
    line o ind (sig_ ^ " { " ^ one_line r ^ " }")
  | inits, body ->
    let init_texts = List.map (fun (n, e) -> n ^ "(" ^ expr e ^ ")") inits in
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
      block o (ind + 1) body;
      (match fn_constant body with
       | Some (fname, def_line, machine) -> frame_record o first (Func { last = o.line; def_line; fname; machine })
       | None -> ());
      line o ind "}"
    end

let rec decl o ind = function
  | DComment ls -> List.iter (fun l -> line o ind (comment_line l)) ls
  | DText t -> line o ind t
  | DBlank -> line o 0 ""
  | DFunc f -> func o ind ~inline:false f
  | DStruct (comment, name, base, members, src) ->
    List.iter (fun l -> line o ind (comment_line l)) comment;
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
    line o ind ((if exported then "export " else "") ^ "namespace " ^ n ^ " {");
    line o 0 "";
    List.iter (decl o ind) ds;
    line o 0 "";
    line o ind ("}  // namespace " ^ n)

(* [d]'s C++ text alone (Cycle_unit reads what a declaration names). *)
let decl_text d =
  let o = { buf = Buffer.create 1024; line = 1; records = [] } in
  decl o 0 d;
  Buffer.contents o.buf

(* [implementation]: the file is a module implementation unit (`module m;`, Split.split_module),
   not the module's interface unit (`export module m;`). *)
let file ?(implementation = false) (f : file) =
  let o = { buf = Buffer.create 8192; line = 1; records = [] } in
  List.iter (fun l -> line o 0 (comment_line l)) f.header;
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
  let ident_char c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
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
            && (!i = 0 || not (ident_char text.[!i - 1])) then begin
      let j = ref (!i + 1) in
      while !j < n && ident_char text.[!j] do incr j done;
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
    let o = { buf = Buffer.create 256; line = 1; records = [] } in
    let saved = !src_lines in
    src_lines := false;
    Fun.protect ~finally:(fun () -> src_lines := saved) (fun () ->
        func o 0 ~inline:false { fn with comment = [] });
    let lines = String.split_on_char '\n' (Buffer.contents o.buf) in
    let code l = not (String.starts_with ~prefix:"//" (String.trim l)) in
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
