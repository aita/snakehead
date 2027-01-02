(* SPDX-License-Identifier: MIT *)
(* The AST printer of snakehead fmt: a module's tree back to source, formatted as ruff format
   formats (black's style: line length 88, double quotes, magic trailing commas, the blank
   lines between definitions). It works on the tree, so a later pass can add to the tree (the
   type hints inference finds) before printing; the source (Src) gives what the tree drops:
   comments, blank lines, parentheses, trailing commas and literals as written. A node with
   no location (one a pass made) is printed from the tree alone. *)

open Syntax
open Ast
module D = Doc

let src = ref Src.none

(* -- source helpers ------------------------------------------------------------------- *)

let has_src () = Src.has_source !src
let real (l : loc) = Src.real l && has_src ()
let off_start (l : loc) = Src.start_of !src l
let off_end (l : loc) = Src.end_of !src l
let is_paren (e : expr) = real e.loc && Src.parenthesized !src e.loc

(* The offsets of an expression with the grouping parentheses written around it. *)
let span (e : expr) =
  if not (real e.loc) then None
  else
    match Src.tok_range !src e.loc with
    | Some r -> let a, b = Src.outer_range !src r in Some (Src.tok_start !src a, Src.tok_end !src b)
    | None -> Some (off_start e.loc, off_end e.loc)

let loc_span (l : loc) = if real l then Some (off_start l, off_end l) else None

(* -- comments ----------------------------------------------------------------------- *)

let comment_text (c : Src.comment) =
  let t = c.text in
  let n = ref (String.length t) in
  while !n > 0 && (t.[!n - 1] = ' ' || t.[!n - 1] = '\t' || t.[!n - 1] = '\r') do decr n done;
  let t = String.sub t 0 !n in
  if String.length t <= 1 then "#"
  else
    match t.[1] with
    | ' ' | '!' | ':' | '#' | '\'' -> t
    | _ -> "# " ^ String.sub t 1 (String.length t - 1)

let is_pragma s =
  let body = String.trim (String.sub s 1 (String.length s - 1)) in
  let starts p = String.length body >= String.length p && String.sub body 0 (String.length p) = p in
  starts "type:" || starts "noqa" || starts "pyright:" || starts "pylint:" || starts "nosec"

(* End-of-line comments: printed at the end of the line, their width counted. *)
let trailing_comments (cs : Src.comment list) =
  D.concat (List.map (fun c ->
      let t = comment_text c in
      D.Suffix (D.concat [ D.text "  "; D.text t ], if is_pragma t then 0 else 2 + D.width t)) cs)

(* Comments on their own lines before something. *)
let leading_comments (cs : Src.comment list) =
  D.concat (List.map (fun c -> D.concat [ D.text (comment_text c); D.hard ]) cs)

let take a b = if has_src () && a < b then Src.take !src a b else []

(* The end-of-line comments in [a, b) that are on the line where [a] is. *)
let take_eol a b =
  if not (has_src ()) || a >= b then []
  else
    let le = Src.line_end !src a in
    List.filter (fun (c : Src.comment) -> not c.own_line) (Src.peek !src a (min b (le + 1)))
    |> List.map (fun (c : Src.comment) -> c.printed <- true; c)

(* -- levels ------------------------------------------------------------------------- *)

(* Where an expression is: at a statement, inside an expression without brackets, inside the
   optional parentheses group [id] (which adds parentheses only when it breaks), or inside
   brackets (where it may break freely). *)
type nl = Stmt | Ex_none | Ex_some of int | Paren

type ctx = { nl : nl; fq : char option  (** inside an f-string field: the f-string's quote *) }

let top_ctx = { nl = Stmt; fq = None }
let in_paren ctx = { ctx with nl = Paren }

let soft_space_in ctx =
  match ctx.nl with
  | Stmt | Ex_none -> D.space
  | Ex_some id -> D.if_break ~id D.soft_space D.space
  | Paren -> D.soft_space

let group_in ctx d =
  match ctx.nl with
  | Stmt | Ex_none -> d
  | Ex_some id -> D.if_break ~id (D.group d) d
  | Paren -> D.group d

let parenthesized ?(open_comments = []) o d c =
  D.group (D.concat [ D.text o; trailing_comments open_comments;
                      (if open_comments <> [] then D.Expand_parent else D.Nil);
                      D.soft_block_indent d; D.text c ])

(* -- expression shapes -------------------------------------------------------------- *)

let tuple_parenthesized (e : expr) =
  match e.desc with
  | Tuple [] -> true
  | Tuple _ ->
    real e.loc
    && (match Src.tok_range !src e.loc with
        | Some (a, b) -> Src.kind !src a = Some Token.LPAR && !src.Src.matching.(a) = b
        | None -> false)
  | _ -> false

let genexp_own_parens (e : expr) =
  match e.desc with
  | GeneratorExp _ ->
    real e.loc && (match Src.tok_range !src e.loc with Some (a, _) -> Src.kind !src a = Some Token.LPAR | None -> false)
  | _ -> false

(* Non-empty brackets of its own. *)
let has_own_parens (e : expr) =
  match e.desc with
  | List (_ :: _) | Set (_ :: _) | ListComp _ | SetComp _ | DictComp _ | Subscript _ -> true
  | Dict (_ :: _, _) -> true
  | Tuple (_ :: _) -> tuple_parenthesized e
  | GeneratorExp _ -> genexp_own_parens e
  | Call (_, a, k) -> a <> [] || k <> []
  | _ -> false

let rec is_chain_node (e : expr) = match e.desc with Attribute _ | Call _ | Subscript _ -> true | _ -> false

(* The number of attribute accesses after a call or a subscript in a chain: two or more make a
   fluent chain (one call per line when it breaks). *)
and call_chain_count (e : expr) =
  let rec go (e : expr) n =
    match e.desc with
    | Attribute (v, _) ->
      if is_paren v then n + 1
      else
        let n = match v.desc with Call _ | Subscript _ -> n + 1 | _ -> n in
        if is_paren v then n else go v n
    | Call (f, _, _) -> if is_paren f then n else go f n
    | Subscript (v, _) -> if is_paren v then n else go v n
    | _ -> n
  in
  go e 0

let fluent ctx e = ctx.nl = Paren && call_chain_count e >= 2

let string_tokens (e : expr) =
  match Src.tok_range !src e.loc with
  | Some (a, b) when real e.loc ->
    let l = ref [] in
    for i = b downto a do
      match Src.kind !src i with
      | Some (Token.STRING _ | Token.FSTRING _) -> l := i :: !l
      | _ -> ()
    done;
    !l
  | _ -> []

let is_string (e : expr) = match e.desc with Constant (Str _ | Bytes _) | JoinedStr _ -> true | _ -> false

let is_multiline_string (e : expr) =
  is_string e && List.exists (fun i -> let t = Src.tok_text !src i in String.contains t '\n') (string_tokens e)

let is_implicit_concat (e : expr) = is_string e && List.length (string_tokens e) > 1

(* Whether a call is exec("""..."""): a string of several lines in three quotes, all that there is between the parentheses, which it
   begins on the line of. It stays so, and the call is not put in parentheses for its length *)
let hugs (call : expr) = match call.desc with
  | Call (_, [ a ], []) when real call.loc && is_multiline_string a -> (
    match string_tokens a, Src.tok_range !src call.loc with
    | [ i ], Some (_, close) ->
      let n = String.length (Src.tok_text !src i) in
      let opn = !src.Src.matching.(close) in
      let between x y = if y < x then "" else String.sub !src.Src.text x (y - x) in
      n >= 6 && (let e = String.sub (Src.tok_text !src i) (n - 3) 3 in e = {|"""|} || e = "'''")
      && opn >= 0 && String.for_all (fun c -> c = ' ') (between (Src.tok_end !src opn) (Src.tok_start !src i))
      && String.trim (between (Src.tok_end !src i) (Src.tok_start !src close)) = ""
    | _ -> false)
  | _ -> false

(* -- optional parentheses ----------------------------------------------------------- *)

type opt_parens = Multiline | Best_fit | Never | Always

type parent = P_assign | P_test | P_expr_stmt | P_other | P_return

let rec needs_parens ~parent (e : expr) =
  match e.desc with
  | Call _ when hugs e && call_chain_count e < 2 -> Never
  | Name _ -> Best_fit
  | Constant (Str _ | Bytes _) | JoinedStr _ ->
    if is_implicit_concat e then Multiline else if is_multiline_string e then Never else Best_fit
  | Constant _ -> Best_fit
  | Attribute (v, _) ->
    if call_chain_count e >= 2 then Multiline
    else (match v.desc with Name _ -> Best_fit | _ -> if is_paren v then Never else needs_parens ~parent v)
  | Call (f, _, _) ->
    if call_chain_count e >= 2 then Multiline else if is_paren f then Never else needs_parens ~parent f
  | Subscript (v, _) ->
    if call_chain_count e >= 2 then Multiline
    else if is_paren v then Never
    else (match needs_parens ~parent v with Best_fit -> Never | p -> p)
  | UnaryOp (_, o) ->
    (* a power operand is written in parentheses (-(x**y), see [inner]), as if the source had them *)
    if is_paren o || (match o.desc with BinOp (_, Pow, _) -> true | _ -> false) then Never else needs_parens ~parent o
  | BinOp _ | BoolOp _ | Compare _ | IfExp _ -> Multiline
  | Lambda _ -> Never
  | Await v -> if is_paren v then Never else needs_parens ~parent v
  | Starred v -> needs_parens ~parent v
  | List _ | Set _ | Dict _ | ListComp _ | SetComp _ | DictComp _ -> Never
  | Tuple _ -> if tuple_parenthesized e then Never else Multiline
  | GeneratorExp _ -> Never
  | NamedExpr _ -> (match parent with P_assign | P_return | P_other -> Always | _ -> Never)
  (* a yield is written without parentheses only as a statement and as the value of an assignment
     (`x = yield`): a `return`, a lambda body, a condition, an iterable, a context manager and the
     value of another yield all need them *)
  | Yield _ | YieldFrom _ -> (match parent with P_assign | P_expr_stmt -> Never | _ -> Always)
  | Slice _ | FormattedValue _ -> Never

(* Ruff's test for splitting an expression at its own brackets instead of adding
   parentheses around it. *)
let can_omit (e : expr) =
  let any_paren = ref false and max_prec = ref 0 and count = ref 0 in
  let first = ref `None and last = ref None in
  let update p n =
    if p > !max_prec then (max_prec := p; count := n) else if p = !max_prec then count := !count + n in
  let rec visit_sub (e : expr) =
    match e.desc with
    | List _ | Set _ | Dict _ | ListComp _ | SetComp _ | DictComp _ -> any_paren := true
    | Tuple _ when tuple_parenthesized e -> any_paren := true
    | GeneratorExp _ when genexp_own_parens e -> any_paren := true
    | BoolOp (_, vs) -> update 11 (List.length vs - 1); List.iter visit vs
    | BinOp (l, op, r) ->
      let p = match op with
        | BitOr -> 9 | BitXor -> 8 | BitAnd -> 7 | LShift | RShift -> 6 | Add | Sub -> 5
        | Mult | MatMult | Div | Mod | FloorDiv -> 4 | Pow -> 2 in
      update p 1; visit l; visit r
    | IfExp (t, b, o) -> update 12 2; visit b; visit t; visit o
    | Compare (l, ops, cs) -> update 10 (List.length ops); visit l; List.iter visit cs
    | Call (f, _, _) -> any_paren := true; visit f; last := Some e
    | Subscript (v, _) -> any_paren := true; visit v; last := Some e
    | UnaryOp (op, o) ->
      if op = Invert then update 3 1;
      if !first = `None then first := `Token;
      visit o
    | Attribute (v, _) ->
      visit v;
      if has_own_parens v || is_paren v then update 1 1;
      last := Some e
    | NamedExpr (a, b) -> visit a; visit b
    | GeneratorExp _ | Tuple _ -> ()
    | Lambda (_, b) -> if !first = `None then first := `Token; visit b
    | Await v | YieldFrom v | Starred v -> if !first = `None then first := `Token; visit v
    | Yield v -> if !first = `None then first := `Token; Option.iter visit v
    | _ -> ()
  and visit (e : expr) =
    last := Some e;
    if is_paren e then any_paren := true else visit_sub e;
    if !first = `None then first := `Expr e
  in
  (match e.desc with
   (* a tuple without parentheses (a return's): its commas come before every operator, so one comma alone leaves
      the brackets of the first or last item to split at *)
   | Tuple es when not (tuple_parenthesized e) -> update 13 (List.length es - 1); List.iter visit es
   | _ -> visit_sub e);
  let parenthesized_ (x : expr) = (match x.desc with Subscript _ -> false | _ -> true) && (has_own_parens x || is_paren x) in
  if not !any_paren then false
  else if !count > 1 then false
  else if !max_prec = 0 && !count = 0 then true
  else if !max_prec = 1 then true
  else if (match !last with Some l -> parenthesized_ l | None -> false) then true
  else match !first with `Expr f -> parenthesized_ f | _ -> false

(* -- literals ------------------------------------------------------------------------- *)

let preferred_quote ctx = match ctx.fq with Some q -> Strings.other q | None -> '"'

let constant_doc ctx (e : expr) c =
  match c with
  | Bool true -> D.text "True"
  | Bool false -> D.text "False"
  | None_ -> D.text "None"
  | Ellipsis -> D.text "..."
  | Int s -> (match Src.tok_range !src e.loc with
      | Some (a, _) when real e.loc -> D.text (Strings.format_number (Src.tok_text !src a))
      | _ -> D.text s)
  | Float (_, t) -> (match Src.tok_range !src e.loc with
      | Some (a, _) when real e.loc -> D.text (Strings.format_number (Src.tok_text !src a))
      | _ -> D.text (Strings.format_number t))
  | Imag f -> (match Src.tok_range !src e.loc with
      | Some (a, _) when real e.loc -> D.text (Strings.format_number (Src.tok_text !src a))
      | _ -> D.text (Printf.sprintf "%gj" f))
  | Str _ | Bytes _ -> D.Nil

(* A string without source: written with double quotes and escapes. *)
let quote_string ?(bytes = false) s =
  let b = Buffer.create (String.length s + 2) in
  if bytes then Buffer.add_char b 'b';
  Buffer.add_char b '"';
  String.iter (fun c -> match c with
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\r' -> Buffer.add_string b "\\r"
      | '\t' -> Buffer.add_string b "\\t"
      | c when Char.code c < 0x20 -> Buffer.add_string b (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"';
  Buffer.contents b

(* -- the expression printer ----------------------------------------------------------- *)

(* The end-of-line comments after the opening parenthesis written around [e]. *)
let open_paren_comments (e : expr) =
  match Src.tok_range !src e.loc with
  | Some (a, _) when real e.loc && Src.grouping_paren !src (a - 1) -> take_eol (Src.tok_end !src (a - 1)) (Src.tok_start !src a)
  | _ -> []

(* The comments on their own lines between that parenthesis and [e]. *)
let paren_leading_comments (e : expr) =
  match Src.tok_range !src e.loc with
  | Some (a, _) when real e.loc && Src.grouping_paren !src (a - 1) -> leading_comments (take (Src.tok_end !src (a - 1)) (Src.tok_start !src a))
  | _ -> D.Nil

let rec expr ctx (e : expr) : D.t =
  if is_paren e then expr_always ctx e
  else
    let ctx = if ctx.nl = Stmt then { ctx with nl = Ex_none } else ctx in
    let d = inner ctx e in
    match ctx.nl with
    | Ex_some id when has_own_parens e -> D.Fits_expanded (Some id, d)
    | _ -> d

(* Always in parentheses. *)
and expr_always ctx e =
  let oc = open_paren_comments e in
  let lead = paren_leading_comments e in
  parenthesized ~open_comments:oc "(" (D.concat [ lead; inner (in_paren ctx) e ]) ")"

(* The source's parentheses dropped. *)
and expr_never ctx e =
  let ctx = { ctx with nl = (if ctx.nl = Stmt then Ex_none else ctx.nl) } in
  let d = inner ctx e in
  match ctx.nl with
  | Ex_some id when has_own_parens e -> D.Fits_expanded (Some id, d)
  | _ -> d

and inner ctx (e : expr) : D.t =
  match e.desc with
  | Name n -> D.text n
  | Constant (Str _ | Bytes _) | JoinedStr _ -> string_doc ctx e
  | Constant c -> constant_doc ctx e c
  | Attribute _ | Call _ | Subscript _ ->
    let fl = fluent ctx e in
    let d = chain ctx fl e in
    if fl then D.group d else d
  | BinOp _ | BoolOp _ | Compare _ -> binary ctx e
  | UnaryOp (op, o) ->
    let ops = match op with Not -> "not" | USub -> "-" | UAdd -> "+" | Invert -> "~" in
    (* a power as the operand is put in parentheses, as ruff does: -(x**y), not -x**y *)
    let operand = match o.desc with BinOp (_, Pow, _) -> expr_always ctx o | _ -> expr ctx o in
    D.concat [ D.text ops; (if op = Not then D.space else D.Nil); operand ]
  | Lambda (a, b) ->
    let params = lambda_params ctx a in
    let empty = param_items ctx ~lambda:true a = [] in
    let body = if ctx.nl = Ex_none then stmt_value ctx b else expr ctx b in
    D.concat [ D.text "lambda"; (if empty then D.Nil else D.concat [ D.space; params ]); D.text ":"; D.space; body ]
  | IfExp _ -> group_in ctx (ifexp ctx e)
  | Dict (ks, vs) ->
    let items = List.map2 (fun k v ->
        match k with
        | Some k ->
          let sp = match span k, span v with Some (a, _), Some (_, b) -> Some (a, b) | _ -> None in
          (sp, fun ctx -> D.group (D.concat [ expr ctx k; D.text ":"; D.space; expr ctx v ]))
        | None ->
          let sp = match span v with Some (_, b) -> Some (b - 1, b) | None -> None in
          let sp = match sp, loc_span e.loc with
            | Some (_, b), _ -> (match span v with Some (a, _) -> Some (a - 2, b) | None -> None) | _ -> None in
          (sp, fun ctx -> D.concat [ D.text "**"; expr ctx v ])) ks vs in
    bracketed ctx e "{" "}" items
  | Set es -> bracketed ctx e "{" "}" (List.map (item_of ctx) es)
  | List es -> bracketed ctx e "[" "]" (List.map (item_of ctx) es)
  | Tuple es -> tuple ctx `Default e es
  | ListComp (elt, gens) -> comprehension ctx e "[" "]" (fun c -> expr c elt) gens
  | SetComp (elt, gens) -> comprehension ctx e "{" "}" (fun c -> expr c elt) gens
  | DictComp (k, v, gens) ->
    comprehension ctx e "{" "}" (fun c -> D.concat [ expr c k; D.text ":"; D.space; expr c v ]) gens
  | GeneratorExp (elt, gens) ->
    if genexp_own_parens e || not (real e.loc) then comprehension ctx e "(" ")" (fun c -> expr c elt) gens
    else genexp_bare ctx elt gens
  | Yield None -> D.text "yield"
  | Yield (Some v) -> D.concat [ D.text "yield"; D.space; stmt_value ~parent:P_other ~mode:`Optional ctx v ]
  | YieldFrom v -> D.concat [ D.text "yield from"; D.space; stmt_value ~parent:P_other ~mode:`Optional ctx v ]
  | Await v -> D.concat [ D.text "await"; D.space; expr ctx v ]
  | Starred v -> D.concat [ D.text "*"; expr ctx v ]
  | NamedExpr (t, v) -> D.group (D.concat [ expr ctx t; D.space; D.text ":="; D.space; expr ctx v ])
  | Slice _ -> slice ctx e
  | FormattedValue _ -> D.Nil

and item_of ctx (x : expr) = (span x, fun c -> expr c x)

(* -- chains (a.b(c)[d]) -- *)
and chain ctx fl (e : expr) =
  let part (v : expr) =
    if is_paren v then expr ctx v
    else if is_chain_node v then chain ctx fl v
    else expr ctx v
  in
  match e.desc with
  | Attribute (v, a) ->
    let vd =
      if fl && not (is_paren v) then
        (match v.desc with
         | Call _ | Subscript _ -> D.concat [ chain ctx fl v; D.soft ]
         | _ -> part v)
      else
        match v.desc with
        | Constant (Int _) when not (is_paren v) -> D.concat [ D.text "("; expr ctx v; D.text ")" ]
        | _ -> part v
    in
    D.concat [ vd; D.text "."; D.text a ]
  | Call (f, args, kws) -> D.concat [ part f; expanded ctx (args <> [] || kws <> []) (arguments ctx e args kws) ]
  | Subscript (v, s) -> D.concat [ part v; expanded ctx true (subscript ctx e s) ]
  | _ -> expr ctx e

(* Brackets inside the optional parentheses group: measured broken while that group is flat. *)
and expanded ctx nonempty d = match ctx.nl with Ex_some id when nonempty -> D.Fits_expanded (Some id, d) | _ -> d

and arguments ctx (call : expr) args kws =
  let close = match Src.tok_range !src call.loc with Some (_, b) when real call.loc -> Some b | _ -> None in
  let opn = match close with Some b -> Some !src.Src.matching.(b) | None -> None in
  let items =
    List.map (fun a -> (span a, `Pos a)) args
    @ List.map (fun (k : keyword) -> (loc_span k.kloc, `Kw k)) kws
  in
  let items =
    if close = None then items
    else List.stable_sort (fun (a, _) (b, _) -> match a, b with Some (x, _), Some (y, _) -> compare x y | _ -> 0) items
  in
  match items with
  | [] ->
    let dangling = match opn, close with Some o, Some c -> take (Src.tok_end !src o) (Src.tok_start !src c) | _ -> [] in
    if dangling = [] then D.text "()"
    else D.concat [ D.text "("; D.indent (D.concat [ D.hard; leading_comments dangling ]); D.text ")" ]
  | [ (_, `Pos ({ desc = GeneratorExp (elt, gens); _ } as g)) ]
    when (not (real g.loc)) || (match Src.tok_range !src g.loc with Some (a, _) -> Some a = opn | None -> false) ->
    (* the generator's parentheses are the call's *)
    let oc = match opn with Some o -> take_eol (Src.tok_end !src o) (match span elt with Some (a, _) -> a | None -> 0) | None -> [] in
    parenthesized ~open_comments:oc "(" (genexp_inner (in_paren ctx) elt gens) ")"
  | [ (_, `Pos a) ] when hugs call ->
    D.concat [ D.text "("; expr (in_paren ctx) a; D.text ")" ]
  | _ ->
    let built = List.map (fun (sp, it) ->
        (sp, fun c -> match it with
           | `Pos a -> expr c a
           | `Kw (k : keyword) ->
             (match k.arg with
              | Some n -> D.concat [ D.text n; D.text "="; expr c k.value ]
              | None -> D.concat [ D.text "**"; expr c k.value ]))) items in
    let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
    let body, open_comments = comma_list ctx ~opn ~close ~magic built in
    parenthesized ~open_comments "(" (D.group body) ")"

(* Comma-separated items (each its span and a builder) between brackets [opn] and [close]
   (token indexes), with the comments around them; a trailing comma when broken. Returns the
   items and the end-of-line comments right after the opening bracket. *)
and comma_list ?(tc = `If_break) ?(one_or_more = false) ctx ~opn ~close ~magic items =
  let c = in_paren ctx in
  let open_end = match opn with Some o -> Src.tok_end !src o | None -> 0 in
  let close_start = match close with Some b -> Src.tok_start !src b | None -> 0 in
  let use = opn <> None && close <> None in
  let open_comments = if use then (match items with (Some (a, _), _) :: _ -> take_eol open_end a | _ -> take_eol open_end close_start) else [] in
  let n = List.length items in
  let prev_end = ref open_end in
  let any = ref (open_comments <> []) in
  let arr = Array.of_list items in
  let parts =
    List.mapi (fun i (sp, build) ->
        let leading = match sp with Some (a, _) when use -> take !prev_end a | _ -> [] in
        let d = build c in
        let next_start = if i + 1 < n then (match fst arr.(i + 1) with Some (a, _) -> a | None -> close_start) else close_start in
        let trailing = match sp with Some (_, b) when use -> take_eol b next_start | _ -> [] in
        (match sp with Some (_, b) -> prev_end := max !prev_end b | None -> ());
        if leading <> [] || trailing <> [] then any := true;
        let comma =
          if i + 1 < n then D.text ","
          else match tc with
            | `If_break -> if n = 1 && not magic && not one_or_more then D.Nil else D.if_break (D.text ",") D.Nil
            | `Always -> D.text ","
            | `Never -> D.Nil
        in
        D.concat [ leading_comments leading; d; comma; trailing_comments trailing ]) items
  in
  let dangling_end = if use then take !prev_end close_start else [] in
  if dangling_end <> [] then any := true;
  let sep = D.soft_space in
  let rec join = function [] -> [] | [ x ] -> [ x ] | x :: r -> x :: sep :: join r in
  let body = D.concat (join parts @ (if dangling_end = [] then [] else [ D.concat (List.map (fun cm -> D.concat [ D.hard; D.text (comment_text cm) ]) dangling_end) ])
                       @ (if magic || !any then [ D.Expand_parent ] else [])) in
  (body, open_comments)

and bracketed ctx (e : expr) o c items =
  let range = Src.tok_range !src e.loc in
  let opn, close = match range with Some (a, b) when real e.loc -> (Some a, Some b) | _ -> (None, None) in
  match items with
  | [] ->
    let dangling = match opn, close with Some o', Some c' -> take (Src.tok_end !src o') (Src.tok_start !src c') | _ -> [] in
    if dangling = [] then D.text (o ^ c)
    else
      let eol, own = List.partition (fun (cm : Src.comment) -> not cm.own_line) dangling in
      D.concat [ D.text o; trailing_comments eol;
                 (if own = [] then D.hard else D.concat [ D.indent (D.concat [ D.hard; leading_comments own ]) ]); D.text c ]
  | _ ->
    let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
    let body, open_comments = comma_list ctx ~opn ~close ~magic items in
    parenthesized ~open_comments o body c

and tuple ctx mode (e : expr) es =
  let paren = tuple_parenthesized e && not (mode = `Never_preserve && es <> []) in
  let range = Src.tok_range !src e.loc in
  let opn, close = match range with Some (a, b) when real e.loc && paren -> (Some a, Some b) | _ -> (None, None) in
  let items = List.map (item_of ctx) es in
  match es with
  | [] -> bracketed ctx e "(" ")" []
  | [ x ] ->
    if mode = `Preserve && not paren then D.concat [ expr ctx x; D.text "," ]
    else
      let body, open_comments = comma_list ~tc:`Always ctx ~opn ~close ~magic:false items in
      parenthesized ~open_comments "(" body ")"
  | _ ->
    if paren then bracketed ctx e "(" ")" items
    else
      let magic = match Src.tok_range !src e.loc with
        | Some (_, b) when real e.loc -> Src.kind !src b = Some Token.COMMA | _ -> false in
      let body, _ = comma_list ctx ~opn:None ~close:None ~magic:false items in
      let body = if magic then D.concat [ body; D.Expand_parent ] else body in
      match mode with
      | `Preserve -> D.group body
      | `Never_preserve -> optional_parens ctx (fun _ -> body)
      | `Default -> paren_if_expands (fun _ -> body)
      | `Flat ->
        D.concat (List.concat (List.mapi (fun i x -> (if i > 0 then [ D.text ","; D.space ] else []) @ [ expr ctx x ]) es))

and subscript ctx (e : expr) s =
  let c = in_paren ctx in
  let body = match s.desc with
    | Tuple es when not (tuple_parenthesized s) -> tuple c `Preserve s es
    | _ -> expr c s in
  parenthesized "[" body "]"

and slice ctx (e : expr) =
  match e.desc with
  | Slice (lo, hi, step) ->
    let rec simple (x : expr) = match x.desc with
      | Name _ | Constant _ -> true
      | UnaryOp ((USub | UAdd | Invert), o) -> simple o
      | _ -> false in
    let all_simple = List.for_all (function Some x -> simple x | None -> true) [ lo; hi; step ] in
    let second_colon = step <> None || (
        match Src.tok_range !src e.loc with
        | Some (a, b) when real e.loc ->
          let n = ref 0 and depth = ref 0 in
          for i = a to b do
            match Src.kind !src i with
            | Some k when Src.is_open k -> incr depth
            | Some k when Src.is_close k -> decr depth
            | Some Token.COLON when !depth = 0 -> incr n
            | _ -> ()
          done;
          !n >= 2
        | _ -> false) in
    let sp = if all_simple then D.Nil else D.space in
    D.concat [
      (match lo with Some x -> D.concat [ expr ctx x; sp ] | None -> D.Nil);
      D.text ":";
      (match hi with Some x -> D.concat [ sp; expr ctx x; (if second_colon then sp else D.Nil) ] | None -> D.Nil);
      (if second_colon then D.text ":" else D.Nil);
      (match step with Some x -> D.concat [ sp; expr ctx x ] | None -> D.Nil) ]
  | _ -> expr ctx e

and comprehension ctx (e : expr) o c elt gens =
  let pc = in_paren ctx in
  let range = Src.tok_range !src e.loc in
  let opn = match range with Some (a, _) when real e.loc -> Some a | _ -> None in
  let close = match range with Some (_, b) when real e.loc -> Some b | _ -> None in
  let open_comments = match opn, close with
    | Some a, Some b -> take_eol (Src.tok_end !src a) (Src.tok_start !src b) | _ -> [] in
  parenthesized ~open_comments o (genexp_inner_with pc elt gens) c

and genexp_inner ctx elt gens = genexp_inner_with ctx (fun c -> expr c elt) gens

and genexp_inner_with ctx elt gens =
  D.group (D.concat [ D.group (elt ctx); D.concat (List.map (fun g -> D.concat [ D.soft_space; comp_for ctx g ]) gens) ])

(* (whether an iterable or a manager stands after `async`: python.polypact's $async(e)) *)
and unasync (e : expr) = match e.desc with Call ({ desc = Name "$async"; _ }, [ x ], []) -> (true, x) | _ -> (false, e)

and genexp_bare ctx elt gens = genexp_inner (in_paren ctx) elt gens

and comp_for ctx (g : comprehension) =
  let target = match g.target.desc with
    | Tuple es when not (tuple_parenthesized g.target) -> tuple ctx `Flat g.target es
    | _ -> expr ctx g.target in
  let is_async, iter = unasync g.iter in
  D.concat [
    D.text (if is_async then "async for" else "for"); D.space; target; D.space; D.text "in"; D.space; expr ctx iter;
    D.concat (List.map (fun cond -> D.concat [ D.soft_space; D.group (D.concat [ D.text "if"; D.space; expr ctx cond ]) ]) g.ifs) ]

and ifexp ctx (e : expr) =
  match e.desc with
  | IfExp (t, b, o) ->
    let orelse = match o.desc with
      | IfExp _ when not (is_paren o) -> ifexp ctx o
      | _ -> group_in ctx (expr ctx o) in
    D.concat [ group_in ctx (expr ctx b); soft_space_in ctx; D.text "if"; D.space; group_in ctx (expr ctx t);
               soft_space_in ctx; D.text "else"; D.space; orelse ]
  | _ -> expr ctx e

(* -- binary-like chains (operators, comparisons, and/or): split at the lowest precedence
   first, each run of higher precedence its own group -- *)
and binary ctx (e : expr) =
  let items = ref [] in
  let add x = items := x :: !items in
  let rec flat (e : expr) top =
    if (not top) && is_paren e then add (`Opd e)
    else
      match e.desc with
      | BinOp (l, op, r) ->
        let p, s = match op with
          | BitOr -> (3, "|") | BitXor -> (4, "^") | BitAnd -> (5, "&") | LShift -> (6, "<<") | RShift -> (6, ">>")
          | Add -> (7, "+") | Sub -> (7, "-") | Mult -> (8, "*") | MatMult -> (8, "@") | Div -> (8, "/")
          | Mod -> (8, "%") | FloorDiv -> (8, "//") | Pow -> (9, "**") in
        flat l false; add (`Op (p, s, op = Pow, l, r)); flat r false
      | BoolOp (op, vs) ->
        let s = if op = And then "and" else "or" in
        List.iteri (fun i v -> if i > 0 then add (`Op (1, s, false, v, v)); flat v false) vs
      | Compare (l, ops, cs) ->
        flat l false;
        List.iter2 (fun op c ->
            let s = match op with
              | Eq -> "==" | NotEq -> "!=" | Lt -> "<" | LtE -> "<=" | Gt -> ">" | GtE -> ">=" | Is -> "is"
              | IsNot -> "is not" | In -> "in" | NotIn -> "not in" in
            add (`Op (2, s, false, c, c)); flat c false) ops cs
      | _ -> add (`Opd e)
  in
  flat e true;
  let items = Array.of_list (List.rev !items) in
  let rec simple_pow (x : expr) = match x.desc with
    | Name _ | Constant (Int _ | Float _ | Imag _) -> not (is_paren x)
    | UnaryOp ((USub | UAdd | Invert), o) -> not (is_paren x) && simple_pow o
    | Attribute (v, _) -> not (is_paren x) && simple_pow v
    | _ -> false in
  (* the operands of a power operator, for its spacing *)
  let rec fmt_slice a b =
    (* items.(a .. b), a and b operands *)
    if a = b then (match items.(a) with
        | `Opd x ->
          (* an end-of-line comment after an operand stays after it, and breaks the chain *)
          let d = expr ctx x in
          let next = if a + 2 < Array.length items then (match items.(a + 2) with `Opd y -> (match span y with Some (s, _) -> s | None -> 0) | _ -> 0) else 0 in
          let tr = match span x with Some (_, e) when next > e -> take_eol e next | _ -> [] in
          if tr = [] then d else D.concat [ d; trailing_comments tr; D.Expand_parent ]
        | `Op _ -> D.Nil)
    else begin
      let low = ref max_int in
      let i = ref (a + 1) in
      while !i < b do (match items.(!i) with `Op (p, _, _, _, _) -> if p < !low then low := p | _ -> ()); i := !i + 2 done;
      let parts = ref [] and start = ref a in
      let i = ref (a + 1) in
      while !i < b do
        (match items.(!i) with
         | `Op (p, s, pow, _, _) when p = !low -> parts := (!start, !i - 1, Some (s, pow, !i)) :: !parts; start := !i + 1
         | _ -> ());
        i := !i + 2
      done;
      parts := (!start, b, None) :: !parts;
      let parts = List.rev !parts in
      let part (x, y) = if x = y then fmt_slice x y else group_in ctx (fmt_slice x y) in
      let rec go prev_op = function
        | [] -> []
        | (x, y, op) :: rest ->
          let pre = match prev_op with
            | None -> []
            | Some (s, pow, oi) ->
              let simple = pow && (match items.(oi - 1), items.(oi + 1) with
                  | `Opd l, `Opd r -> simple_pow l && simple_pow r | _ -> false) in
              if simple then [ D.text s ] else [ soft_space_in ctx; D.text s; D.space ]
          in
          pre @ [ part (x, y) ] @ go op rest
      in
      D.concat (go None parts)
    end
  in
  group_in ctx (fmt_slice 0 (Array.length items - 1))

(* -- strings -- *)
and string_doc ctx (e : expr) =
  let toks = string_tokens e in
  if toks = [] then
    match e.desc with
    | Constant (Str s) -> D.text (quote_string s)
    | Constant (Bytes s) -> D.text (quote_string ~bytes:true s)
    | JoinedStr parts -> D.text (fstring_of_tree parts)
    | _ -> D.Nil
  else begin
    let fvs = ref (match e.desc with
        | JoinedStr parts -> List.filter (fun (p : expr) -> match p.desc with FormattedValue _ -> true | _ -> false) parts
        | _ -> []) in
    let part_text i =
      match Src.kind !src i with
      | Some (Token.FSTRING _) -> fstring_text ctx (Src.tok_text !src i) (Src.tok_start !src i) fvs
      | _ -> Strings.format_plain ~preferred:(preferred_quote ctx) (Src.tok_text !src i)
    in
    match toks with
    | [ i ] -> D.multi (part_text i)
    | _ ->
      let texts = List.map part_text toks in
      let parts = List.map D.multi texts in
      let expanded = group_in ctx (D.concat (List.concat (List.mapi (fun k d -> (if k > 0 then [ soft_space_in ctx ] else []) @ [ d ]) parts))) in
      match merge_strings ctx toks texts with
      | Some m -> D.if_break expanded (D.text m)
      | None -> expanded
  end

(* Implicitly concatenated strings joined into one, when no part is raw or triple-quoted. *)
and merge_strings ctx toks texts =
  let lits = List.map Strings.parse texts in
  if List.exists (fun (l : Strings.lit) -> l.triple || Strings.is_raw l.prefix) lits then None
  else if List.exists (fun i -> Src.any_in !src (Src.tok_start !src i) (Src.tok_end !src i)) toks then None
  else begin
    let any_f = List.exists (fun (l : Strings.lit) -> Strings.is_f l.prefix) lits in
    let bytes = List.exists (fun (l : Strings.lit) -> Strings.is_bytes l.prefix) lits in
    (* the bodies unescaped of their own quote, braces doubled in plain parts of an f-string *)
    let unq (l : Strings.lit) =
      let b = Buffer.create (String.length l.body) in
      let n = String.length l.body in
      let i = ref 0 in
      while !i < n do
        let ch = l.body.[!i] in
        if ch = '\\' && !i + 1 < n then begin
          if l.body.[!i + 1] = l.quote then Buffer.add_char b l.quote
          else (Buffer.add_char b '\\'; Buffer.add_char b l.body.[!i + 1]);
          i := !i + 2
        end else begin
          if any_f && not (Strings.is_f l.prefix) && (ch = '{' || ch = '}') then Buffer.add_char b ch;
          Buffer.add_char b ch;
          incr i
        end
      done;
      Buffer.contents b
    in
    let bodies = List.map unq lits in
    (* an f-string field's text can hold a quote: then the quote of the field's string stays *)
    let field_quotes = List.exists2 (fun (l : Strings.lit) body -> Strings.is_f l.prefix && (String.contains body '"' || String.contains body '\'')) lits bodies in
    if any_f && field_quotes then None
    else begin
      let preferred = preferred_quote ctx in
      let s, d = List.fold_left (fun (s, d) b -> let s', d' = Strings.count_quotes b in (s + s', d + d')) (0, 0) bodies in
      let pn, on = if preferred = '"' then (d, s) else (s, d) in
      let q = if pn > on then Strings.other preferred else preferred in
      let body = Strings.reescape ~raw:false ~triple:false ~q (String.concat "" bodies) in
      Some ((if any_f then "f" else if bytes then "b" else "") ^ String.make 1 q ^ body ^ String.make 1 q)
    end
  end

(* An f-string token: the literal parts normalised as strings are, each field's expression
   formatted (flat). *)
and fstring_text ctx text tok_off fvs =
  let l = Strings.parse text in
  let prefix = Strings.normalize_prefix l.prefix in
  let raw = Strings.is_raw prefix in
  let ql = if l.triple then 3 else 1 in
  let body_off = tok_off + String.length l.prefix + ql in
  let body = l.body in
  let n = String.length body in
  (* split the body into literal runs and fields (field text from its { to its }) *)
  let pieces = ref [] in
  let lit = Buffer.create n in
  let i = ref 0 in
  let flush () = if Buffer.length lit > 0 then (pieces := `Lit (Buffer.contents lit) :: !pieces; Buffer.clear lit) in
  while !i < n do
    let ch = body.[!i] in
    if ch = '\\' && not raw && !i + 1 < n then (Buffer.add_char lit ch; Buffer.add_char lit body.[!i + 1]; i := !i + 2)
    else if (ch = '{' || ch = '}') && !i + 1 < n && body.[!i + 1] = ch then (Buffer.add_char lit ch; Buffer.add_char lit ch; i := !i + 2)
    else if ch = '{' then begin
      flush ();
      let start = !i in
      let expr_stop, field_stop = Lexer.field_extent body ~start:(start + 1) ~stop:n { Lexer.q = l.quote; triple = l.triple } ~raw in
      let field = String.sub body start (field_stop - start) in
      let fv = match !fvs with x :: r -> fvs := r; Some x | [] -> None in
      pieces := `Field (field, body_off + start, body_off + expr_stop, fv) :: !pieces;
      i := field_stop
    end else (Buffer.add_char lit ch; incr i)
  done;
  flush ();
  let pieces = List.rev !pieces in
  (* a field holding a quote or a backslash keeps the f-string's quotes *)
  let fields_have q = List.exists (function `Field (f, _, _, _) -> String.contains f q | `Lit _ -> false) pieces in
  let lits = List.filter_map (function `Lit s -> Some s | _ -> None) pieces in
  let q0 =
    if l.triple then Strings.choose ~preferred:'"' l lits
    else if fields_have '\\' then l.quote
    else Strings.choose ~preferred:(preferred_quote ctx) l lits in
  let field_text q (f, off, expr_stop, fv) =
    let fctx = { nl = Ex_none; fq = Some q } in
    match fv with
    | Some { desc = FormattedValue (v, _, _); _ } when real v.loc && not (String.contains f '\n') ->
      (* the field's tokens (for the parentheses in it): from after { to the conversion, the
         spec or the closing } *)
      let a = off + 1 and b = expr_stop in
      if Src.tok_starting !src a = None || true then begin
        let line = Src.line_of !src a in
        (try Src.add_tokens !src (Parse.expr_tokens !src.Src.text a b line (Src.offset !src line 0)) with _ -> ())
      end;
      (* the expression formatted; what follows it (conversion, spec) as written *)
      let vend = match span v with Some (_, b) -> b | None -> off_end v.loc in
      let rest = String.sub !src.Src.text vend (off + String.length f - vend) in
      let rest = let k = ref 0 in while !k < String.length rest && rest.[!k] = ' ' do incr k done; String.sub rest !k (String.length rest - !k) in
      (* (f"{x = }" prints its text: it stays as it is) *)
      if String.length rest > 0 && rest.[0] = '=' then f else
      let s = flat_string (expr fctx v) in
      (* (a space before a brace, which would else read as {{; and, as ruff has it, one before the field's } too. The expression's place is
         that in its own parentheses, which are kept: ({1}) has the spaces, ({1}).pop() has not) *)
      if !src.Src.text.[off_start v.loc] = '{' then "{ " ^ s ^ (if rest = "}" then " }" else rest) else "{" ^ s ^ rest
    | _ -> f
  in
  let render q = List.map (function `Field x -> `F (field_text q x) | `Lit s -> `L s) pieces in
  let q, rendered =
    let r = render q0 in
    if l.triple || not (List.exists (function `F s -> String.contains s q0 | `L _ -> false) r) then (q0, r)
    else (l.quote, render l.quote) in
  let out = Buffer.create (n + 8) in
  List.iter (function
      | `L s ->
        let s = Strings.normalize_escapes ~raw ~bytes:false s in
        Buffer.add_string out (if q = l.quote && (l.triple || raw) then s else Strings.reescape ~raw ~triple:l.triple ~q s)
      | `F s -> Buffer.add_string out s) rendered;
  let qs = String.make ql q in
  prefix ^ qs ^ Buffer.contents out ^ qs

and fstring_of_tree parts =
  let b = Buffer.create 32 in
  List.iter (fun (p : expr) -> match p.desc with
      | Constant (Str s) ->
        let q = quote_string s in
        let s = String.sub q 1 (String.length q - 2) in
        String.iter (fun c -> if c = '{' || c = '}' then Buffer.add_char b c; Buffer.add_char b c) s
      | FormattedValue (v, conv, _) ->
        Buffer.add_char b '{';
        let s = flat_string (expr { nl = Ex_none; fq = Some '"' } v) in
        let apart = String.starts_with ~prefix:"{" s in
        if apart then Buffer.add_char b ' ';
        Buffer.add_string b s;
        if apart && conv <= 0 then Buffer.add_char b ' ';
        if conv > 0 then (Buffer.add_char b '!'; Buffer.add_char b (Char.chr conv));
        Buffer.add_char b '}'
      | _ -> ()) parts;
  "f\"" ^ Buffer.contents b ^ "\""

(* A document printed flat. *)
and flat_string d =
  let b = Buffer.create 32 in
  let pend = ref false in
  let rec go = function
    | D.Nil | D.Suffix_boundary | D.Expand_parent | D.Suffix _ -> ()
    | D.Text (s, _) | D.Multi s -> if !pend then (Buffer.add_char b ' '; pend := false); Buffer.add_string b s
    | D.Space -> pend := true
    | D.Line D.Soft -> ()
    | D.Line _ -> pend := true
    | D.Concat l -> List.iter go l
    | D.Indent d | D.Indent_if_break (_, d) | D.Fits_expanded (_, d) -> go d
    | D.Group g -> go g.body
    | D.If_break (_, _, f) -> go f
    | D.Best_fit (v, _) -> go (List.hd v)
  in
  go d;
  Buffer.contents b

(* -- parameters -- *)
and param_items ctx ~lambda (a : arguments) =
  let pos = a.posonlyargs @ a.args in
  let nd = List.length a.defaults and np = List.length pos in
  let one (x : arg) default =
    let sp = match loc_span x.aloc, default with
      | Some (s, e), Some (d : expr) -> (match span d with Some (_, de) -> Some (s, de) | None -> Some (s, e))
      | sp, _ -> sp in
    (sp, fun c ->
        let ann = match x.annotation with Some t when not lambda -> D.concat [ D.text ":"; D.space; expr c t ] | _ -> D.Nil in
        let def = match default with
          | Some d -> if x.annotation <> None && not lambda then D.concat [ D.space; D.text "="; D.space; expr c d ]
            else D.concat [ D.text "="; expr c d ]
          | None -> D.Nil in
        D.concat [ D.text x.name; ann; def ])
  in
  let star prefix (x : arg) =
    (loc_span x.aloc, fun c ->
        let ann = match x.annotation with Some t when not lambda -> D.concat [ D.text ":"; D.space; expr c t ] | _ -> D.Nil in
        D.concat [ D.text prefix; D.text x.name; ann ])
  in
  let items = ref [] in
  let add x = items := x :: !items in
  List.iteri (fun i x ->
      let d = if i >= np - nd then Some (List.nth a.defaults (i - (np - nd))) else None in
      add (one x d);
      if i = List.length a.posonlyargs - 1 then add (None, fun _ -> D.text "/")) pos;
  (match a.vararg with
   | Some v -> add (star "*" v)
   | None -> if a.kwonlyargs <> [] then add (None, fun _ -> D.text "*"));
  List.iter2 (fun x d -> add (one x d)) a.kwonlyargs a.kw_defaults;
  (match a.kwarg with Some k -> add (star "**" k) | None -> ());
  List.rev !items

and lambda_params ctx a =
  let items = param_items ctx ~lambda:true a in
  D.concat (List.concat (List.mapi (fun i (_, b) -> (if i > 0 then [ D.text ","; D.space ] else []) @ [ b ctx ]) items))

(* -- optional parentheses at a statement -- *)
and paren_if_expands build =
  let d = build { nl = Paren; fq = None } in
  D.group (D.concat [ D.if_break (D.text "(") D.Nil; D.indent (D.concat [ D.soft; d ]); D.soft; D.if_break (D.text ")") D.Nil ])

and optional_parens ctx build =
  let id = D.new_id () in
  let d = build { ctx with nl = Ex_some id } in
  D.group ~id (D.concat [ D.if_break ~id (D.text "(") D.Nil; D.Indent_if_break (id, D.concat [ D.soft; d ]); D.soft;
                          D.if_break ~id (D.text ")") D.Nil ])

and best_fit_paren ctx build =
  let id = D.new_id () in
  let d = build { ctx with nl = Ex_some id } in
  D.Best_fit ([ D.group d; D.group ~expand:true (D.concat [ D.text "("; D.soft_block_indent d; D.text ")" ]);
                D.group ~expand:true d ], D.All_lines)

and stmt_value ?(parent = P_other) ?(mode = `If_breaks) ctx (e : expr) =
  let has_comments = is_paren e && (match span e with
      | Some (a, b) -> List.exists (fun (c : Src.comment) -> c.own_line || Src.newlines_before !src c.start = 0 && Src.line_of !src c.start = Src.line_of !src a) (Src.peek !src a b)
      | None -> false) in
  if (mode = `Optional && is_paren e) || has_comments then expr_always ctx e
  else
    let plain c = expr_never c e in
    match needs_parens ~parent e with
    | Always -> expr_always ctx e
    | Multiline -> (
      match mode with
      | `If_required -> plain ctx
      | _ -> if can_omit e then optional_parens ctx plain else paren_if_expands plain)
    | Best_fit -> (
      match mode with
      | `Optional | `If_required -> plain ctx
      | `If_breaks -> if can_omit e then optional_parens ctx plain else best_fit_paren ctx plain
      | `If_breaks_parenthesized -> if can_omit e then optional_parens ctx plain else paren_if_expands plain)
    | Never -> (
      match mode with
      | `If_breaks_parenthesized when not (has_own_parens e) -> paren_if_expands plain
      | _ -> plain ctx)

(* -- statements ------------------------------------------------------------------------ *)

type kind = K_top | K_class | K_func | K_other

let is_def (s : stmt) = match s.s with FunctionDef _ | ClassDef _ -> true | _ -> false
let is_import (s : stmt) = match s.s with Import _ | ImportFrom _ -> true | _ -> false

let is_ellipsis_body (b : stmt list) =
  match b with [ { s = Expr { desc = Constant Ellipsis; _ }; _ } ] -> true | _ -> false

let is_stub_func (s : stmt) = match s.s with FunctionDef f -> is_ellipsis_body f.body | _ -> false

let rec last_body (s : stmt) =
  match s.s with
  | If (_, b, []) | For (_, _, b, []) | While (_, b, []) | With (_, b) -> Some b
  | If (_, _, o) | For (_, _, _, o) | While (_, _, o) -> Some o
  | Try (_, _, _, (_ :: _ as f)) -> Some f
  | Try (_, _, (_ :: _ as e), []) -> Some e
  | Try (_, hs, [], []) when hs <> [] -> Some (List.nth hs (List.length hs - 1)).hbody
  | Try (b, _, _, _) -> Some b
  | Match (_, cs) when cs <> [] -> Some (List.nth cs (List.length cs - 1)).mbody
  | _ -> None

let rec ends_with_def (s : stmt) =
  match last_body s with
  | Some b when b <> [] -> let l = List.nth b (List.length b - 1) in is_def l || ends_with_def l
  | _ -> false

let empty_lines top n =
  if n <= 1 then D.hard else if n = 2 || not top then D.concat [ D.hard; D.empty_line ] else D.concat [ D.hard; D.empty_line; D.empty_line ]

let blank top k = (* k blank lines *)
  if k <= 0 then D.hard else if k = 1 || not top then D.concat [ D.hard; D.empty_line ] else D.concat [ D.hard; D.empty_line; D.empty_line ]

let is_docstring_stmt (s : stmt) =
  match s.s with
  | Expr ({ desc = Constant (Str _); _ } as e) -> List.length (string_tokens e) <= 1
  | _ -> false

(* A docstring: quotes normalised, the first line stripped, the others re-indented to the
   block. [depth] is the block's indentation in columns. *)
let docstring_text depth (e : expr) =
  match string_tokens e with
  | [ i ] ->
    let text = Src.tok_text !src i in
    let l = Strings.parse text in
    let prefix = Strings.normalize_prefix l.prefix in
    let body = Strings.normalize_escapes ~raw:(Strings.is_raw prefix) ~bytes:false l.body in
    let q = Strings.choose ~preferred:'"' l [ body ] in
    let body = if q = l.quote then body else Strings.reescape ~raw:(Strings.is_raw prefix) ~triple:l.triple ~q body in
    let body = if q = l.quote && not l.triple && not (Strings.is_raw prefix) then Strings.reescape ~raw:false ~triple:false ~q body else body in
    let qs = if l.triple then String.make 3 q else String.make 1 q in
    let is_ws c = c = ' ' || c = '\t' || c = '\r' || c = '\012' || c = '\011' in
    let trim_end s = let n = ref (String.length s) in while !n > 0 && is_ws s.[!n - 1] do decr n done; String.sub s 0 !n in
    let trim_start s = let k = ref 0 in while !k < String.length s && is_ws s.[!k] do incr k done; String.sub s !k (String.length s - !k) in
    let lines = String.split_on_char '\n' body in
    let first = match lines with f :: _ -> f | [] -> "" in
    let rest = match lines with _ :: r -> r | [] -> [] in
    let first_t = trim_start (trim_end first) in
    let chaperone s = String.length s > 0 && (s.[String.length s - 1] = q || (
        let k = ref 0 and j = ref (String.length s - 1) in
        while !j >= 0 && s.[!j] = '\\' do incr k; decr j done; !k mod 2 = 1)) in
    let buf = Buffer.create (String.length body + 16) in
    Buffer.add_string buf prefix; Buffer.add_string buf qs;
    if String.length first_t > 0 && first_t.[0] = q then Buffer.add_char buf ' ';
    Buffer.add_string buf first_t;
    if String.trim (String.concat "\n" rest) = "" && List.for_all (fun l -> String.trim l = "") rest then begin
      if chaperone first_t || (first_t = "" && body <> "") then Buffer.add_char buf ' ';
      Buffer.add_string buf qs
    end else begin
      let indent_of s =
        let c = ref 0 and k = ref 0 in
        while !k < String.length s && (s.[!k] = ' ' || s.[!k] = '\t') do
          (if s.[!k] = '\t' then c := (!c / 8 + 1) * 8 else incr c); incr k done;
        (!c, !k) in
      let nonblank = List.filter (fun l -> String.trim l <> "") rest in
      let strip = List.fold_left (fun m l -> min m (fst (indent_of l))) max_int nonblank in
      let strip = if strip = max_int then 0 else strip in
      let ind = String.make depth ' ' in
      let nrest = List.length rest in
      List.iteri (fun k line ->
          Buffer.add_char buf '\n';
          let t = trim_end line in
          if String.trim t = "" then (if k = nrest - 1 then Buffer.add_string buf ind)
          else begin
            let cols, chars = indent_of t in
            Buffer.add_string buf ind;
            Buffer.add_string buf (String.make (cols - strip) ' ');
            Buffer.add_string buf (String.sub t chars (String.length t - chars))
          end) rest;
      let s = Buffer.contents buf in
      let s = if String.length s > 0 && chaperone s then s ^ " " else s in
      Buffer.clear buf; Buffer.add_string buf s;
      Buffer.add_string buf qs
    end;
    Buffer.contents buf
  | _ -> ""

(* The offset of the first keyword token [k] at or after offset [from]. *)
let find_kw k from =
  if not (has_src ()) then None
  else begin
    let r = ref None in
    let n = Array.length !src.Src.toks in
    let i = ref 0 in
    (* tokens are in source order in the main stream *)
    while !r = None && !i < n do
      let t = !src.Src.toks.(!i) in
      if t.Lexer.t = k && t.Lexer.s <> t.Lexer.e && Src.tok_start !src !i >= from then r := Some (Src.tok_start !src !i);
      incr i
    done;
    !r
  end

let rec stmt_start (s : stmt) = if real s.sloc then off_start s.sloc else 0

(* The start of a statement with its decorators. *)
let stmt_first (s : stmt) =
  let decos = match s.s with FunctionDef f -> f.decorators | ClassDef c -> c.cdecorators | _ -> [] in
  match decos with
  | d :: _ when real d.loc -> (match span d with Some (a, _) -> a - 1 | None -> stmt_start s)
  | _ -> stmt_start s

let stmt_end (s : stmt) = if real s.sloc then off_end s.sloc else 0

let rec suite ~kind ~depth ~start ~limit (stmts : stmt list) : D.t =
  let top = kind = K_top in
  let parts = ref [] in
  let add d = parts := d :: !parts in
  let prev : (stmt * int) option ref = ref None in
  let after_doc = ref false in
  let n = List.length stmts in
  let arr = Array.of_list stmts in
  List.iteri (fun i s ->
      let s_start = stmt_first s in
      let real_s = real s.sloc in
      let gap_start = match !prev with None -> start | Some (_, e) -> e in
      let cs = if real_s then take gap_start s_start else [] in
      (* comments followed by a blank line before the statement stay with the previous one *)
      let cs = Array.of_list cs in
      let k = ref (Array.length cs) in
      let next_start = ref s_start in
      let stop = ref false in
      while not !stop && !k > 0 do
        let c = cs.(!k - 1) in
        if !prev <> None && Src.newlines_after !src c.Src.stop > 1 then stop := true
        else (next_start := c.Src.start; decr k)
      done;
      let trailing_prev = Array.to_list (Array.sub cs 0 !k) in
      let leading = Array.to_list (Array.sub cs !k (Array.length cs - !k)) in
      (match !prev with
       | Some (p, pend) ->
         let last_end = ref pend in
         List.iteri (fun j (c : Src.comment) ->
             let nl = Src.newlines_before !src c.start in
             let d =
               if j = 0 && is_def p then
                 let want = if top then 2 else 1 in
                 blank top (max want (nl - 1))
               else empty_lines top nl in
             add d; add (D.text (comment_text c)); last_end := c.stop) trailing_prev;
         let lines = if real_s then Src.newlines_after !src !last_end else 1 in
         let sep =
           if is_def p || is_def s || ends_with_def p then
             if is_stub_func p && (match s.s with FunctionDef _ -> true | _ -> false) && lines <= 1 && trailing_prev = [] then D.hard
             else blank top (if top then 2 else 1)
           else if !after_doc && (kind = K_class || kind = K_top) then blank top 1
           else if is_import p && not (is_import s) then blank top (if top && lines >= 4 then 2 else 1)
           else empty_lines top lines
         in
         add sep
       | None ->
         let first_off = match leading with c :: _ -> c.Src.start | [] -> s_start in
         (match kind with
          | K_func when not (is_docstring_stmt s) && real_s && Src.newlines_before !src first_off > 1 -> add D.empty_line
          | K_other when is_def s && leading = [] -> add D.empty_line
          | _ -> ()));
      add (leading_comments leading);
      (match List.rev leading with
       | [] -> ()
       | (c : Src.comment) :: _ ->
         let lines = if real_s then Src.newlines_after !src c.stop else 1 in
         if lines > 1 then add (empty_lines top lines));
      let next = if i + 1 < n then stmt_first arr.(i + 1) else limit in
      let is_doc = i = 0 && (kind = K_top || kind = K_class || kind = K_func) && is_docstring_stmt s in
      let d, e = stmt ~depth ~limit:next ~doc:is_doc s in
      add d;
      after_doc := is_doc;
      prev := Some (s, e)) stmts;
  (* comments after the last statement, indented at least as deep as the block *)
  (match !prev with
   | Some (p, pend) when has_src () ->
     let col = match stmts with s :: _ when real s.sloc -> s.sloc.col | _ -> depth in
     let cs = Src.peek !src pend limit in
     let rec mine = function
       | (c : Src.comment) :: r when c.own_line && c.col >= col -> c :: mine r
       | _ -> [] in
     let cs = mine cs in
     List.iteri (fun j (c : Src.comment) ->
         c.printed <- true;
         let nl = Src.newlines_before !src c.start in
         let d =
           if j = 0 && is_def p then blank top (max (if top then 2 else 1) (nl - 1))
           else empty_lines top nl in
         add d; add (D.text (comment_text c))) cs
   | _ -> ());
  D.concat (List.rev !parts)

(* A statement's document and the offset its trailing comments end at. *)
and stmt ~depth ~limit ~doc (s : stmt) : D.t * int =
  let send = stmt_end s in
  let simple d =
    (* end-of-line comments after a simple statement *)
    let tr = if real s.sloc then take_eol send limit else [] in
    let e = List.fold_left (fun _ (c : Src.comment) -> c.stop) send tr in
    (* comments left inside the statement (where the formatter has no place for them) *)
    let left = if real s.sloc then take (off_start s.sloc) send else [] in
    (D.concat [ d; trailing_comments (left @ tr) ], e)
  in
  let c = top_ctx in
  match s.s with
  | Expr e when doc -> simple (D.multi (docstring_text depth e))
  | Expr e -> simple (stmt_value ~parent:P_expr_stmt ~mode:`Optional c e)
  | Pass -> simple (D.text "pass")
  | Break -> simple (D.text "break")
  | Continue -> simple (D.text "continue")
  | Return None -> simple (D.text "return")
  | Return (Some v) -> simple (D.concat [ D.text "return"; D.space; value_tuple ~parent:P_return c v ])
  | Raise (None, _) -> simple (D.text "raise")
  | Raise (Some x, cause) ->
    simple (D.concat [ D.text "raise"; D.space; stmt_value ~mode:`Optional c x;
                       (match cause with Some y -> D.concat [ D.space; D.text "from"; D.space; stmt_value ~mode:`Optional c y ] | None -> D.Nil) ])
  | Assert (t, m) ->
    simple (D.concat [ D.text "assert"; D.space; stmt_value ~parent:P_other c t;
                       (match m with Some m -> D.concat [ D.text ","; D.space; stmt_value ~mode:`If_breaks_parenthesized c m ] | None -> D.Nil) ])
  | Delete [ t ] -> simple (D.concat [ D.text "del"; D.space; stmt_value c t ])
  | Delete ts ->
    let body, _ = comma_list c ~opn:None ~close:None ~magic:false (List.map (item_of c) ts) in
    simple (D.concat [ D.text "del"; D.space; paren_if_expands (fun _ -> body) ])
  | Global ns -> simple (D.text ("global " ^ String.concat ", " ns))
  | Nonlocal ns -> simple (D.text ("nonlocal " ^ String.concat ", " ns))
  | Import names ->
    simple (D.text ("import " ^ String.concat ", " (List.map (fun a -> a.aname ^ (match a.asname with Some n -> " as " ^ n | None -> "")) names)))
  | ImportFrom (m, names, level) ->
    let modname = String.make level '.' ^ Option.value m ~default:"" in
    let items = List.map (fun a -> (loc_span a.alias_loc, fun _ -> D.text (a.aname ^ (match a.asname with Some n -> " as " ^ n | None -> "")))) names in
    let star = match names with [ { aname = "*"; _ } ] -> true | _ -> false in
    let close = match Src.tok_range !src s.sloc with
      | Some (_, b) when real s.sloc && Src.kind !src b = Some Token.RPAR -> Some b | _ -> None in
    let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
    let opn = match close with Some b -> Some !src.Src.matching.(b) | None -> None in
    let body =
      if star then D.text "*"
      else
        let body, oc = comma_list ~one_or_more:true c ~opn ~close ~magic items in
        D.group (D.concat [ D.if_break (D.text "(") D.Nil; trailing_comments oc; D.indent (D.concat [ D.soft; body ]); D.soft;
                            D.if_break (D.text ")") D.Nil ]) in
    simple (D.concat [ D.text "from"; D.space; D.text modname; D.space; D.text "import"; D.space; body ])
  | Assign (targets, v) ->
    let ts = List.map (fun t -> D.concat [ target c t; D.space; D.text "="; D.space ]) targets in
    simple (D.concat (ts @ [ value_tuple ~parent:P_assign c v ]))
  | AugAssign (t, op, v) ->
    let ops = match op with
      | Add -> "+=" | Sub -> "-=" | Mult -> "*=" | MatMult -> "@=" | Div -> "/=" | Mod -> "%=" | Pow -> "**="
      | LShift -> "<<=" | RShift -> ">>=" | BitOr -> "|=" | BitXor -> "^=" | BitAnd -> "&=" | FloorDiv -> "//=" in
    simple (D.concat [ target c t; D.space; D.text ops; D.space; value_tuple ~parent:P_assign c v ])
  | AnnAssign (t, a, Some v, _) when a.loc = type_statement ->
    simple (D.concat [ D.text "type"; D.space; target c t; D.space; D.text "="; D.space; value_tuple ~parent:P_assign c v ])
  | AnnAssign (t, a, v, is_simple) ->
    (* (the parentheses of `(x): int` mean something: it declares no local x) *)
    let name = match t.desc with Name _ when not is_simple -> D.concat [ D.text "("; target c t; D.text ")" ] | _ -> target c t in
    simple (D.concat [ name; D.text ":"; D.space; stmt_value c a;
                       (match v with Some v -> D.concat [ D.space; D.text "="; D.space; value_tuple ~parent:P_assign c v ] | None -> D.Nil) ])
  | If _ | While _ | For _ | Try _ | With _ | FunctionDef _ | ClassDef _ | Match _ ->
    (compound ~depth ~limit s, send)

and target c (t : expr) =
  match t.desc with
  | Tuple es when not (tuple_parenthesized t) -> tuple c `Default t es
  | _ -> expr_never c t

(* An assignment's or return's value: an unparenthesized tuple stays so while it fits. A return's of two items
   may break at its first or last item's brackets instead, as ruff has it. *)
and value_tuple ~parent c (v : expr) =
  match v.desc with
  | Tuple (_ :: _ :: _ as es) when not (tuple_parenthesized v) ->
    (* a trailing comma or a comment of its own: the parentheses *)
    let written =
      (match Src.tok_range !src v.loc with
       | Some (_, b) when real v.loc -> Src.kind !src b = Some Token.COMMA || Src.kind !src (b + 1) = Some Token.COMMA
       | _ -> false)
      || (match span v with Some (a, b) -> Src.peek !src a b <> [] | None -> false) in
    if parent = P_return && not written && can_omit v then
      optional_parens c (fun inner ->
          let id = match inner.nl with Ex_some id -> id | _ -> assert false in
          let items = List.map (fun x -> snd (item_of inner x) inner) es in
          let rec join = function
            | [] -> []
            | [ x ] -> [ x; D.if_break ~id (D.text ",") D.Nil ]
            | x :: r -> x :: D.text "," :: soft_space_in inner :: join r in
          D.concat (join items))
    else tuple c `Default v es
  | _ -> stmt_value ~parent c v

(* A clause: its header (built after its leading comments are taken), then its body. *)
and clause ~depth ~limit ~kind ?(stub_ok = false) ~header ~header_end (body : stmt list) =
  let h = header () in
  let body_start = match body with b :: _ -> stmt_first b | [] -> limit in
  let hc = if has_src () && header_end > 0 then take_eol header_end body_start else [] in
  let collapse = stub_ok && is_ellipsis_body body && hc = [] && not (List.exists (fun (b : stmt) -> Src.any_in !src (stmt_start b) (Src.line_end !src (stmt_end b))) body) in
  if collapse then D.concat [ h; D.text ":"; D.space; D.text "..." ]
  else
    D.concat [ h; D.text ":"; trailing_comments hc;
               D.indent (D.concat [ D.hard; suite ~kind ~depth:(depth + 4) ~start:header_end ~limit body ]) ]

(* Comments before an else/elif/except/finally/case, at the clause's indentation. *)
and before_clause ~kw_off ~prev_end =
  if not (has_src ()) || kw_off <= 0 then D.hard
  else begin
    let cs = take prev_end kw_off in
    match cs with
    | [] -> if Src.newlines_after !src prev_end > 1 then D.concat [ D.hard; D.empty_line ] else D.hard
    | c :: _ ->
      D.concat [ empty_lines false (Src.newlines_before !src c.Src.start);
                 D.concat (List.mapi (fun i cm -> D.concat [ (if i > 0 then empty_lines false (Src.newlines_before !src cm.Src.start) else D.Nil); D.text (comment_text cm) ]) cs);
                 D.hard ]
  end

and compound ~depth ~limit (s : stmt) =
  let c = top_ctx in
  let send_of (b : stmt list) = match List.rev b with x :: _ -> stmt_end x | [] -> 0 in
  let hend (e : expr) = match span e with Some (_, b) -> b | None -> 0 in
  match s.s with
  | If (t, b, o) ->
    let kw_else = if o <> [] then find_kw Token.ELSE (send_of b) else None in
    let elif = match o with
      | [ ({ s = If _; _ } as x) ] when real x.sloc && Src.tok_starting !src (off_start x.sloc) <> None
                                       && Src.kind !src (Option.get (Src.tok_starting !src (off_start x.sloc))) = Some Token.ELIF -> Some x
      | _ -> None in
    let first_limit = match elif, kw_else with
      | Some x, _ -> off_start x.sloc | None, Some k when o <> [] -> k | _ -> limit in
    let head = clause ~depth ~limit:first_limit ~kind:K_other ~header:(fun () -> D.concat [ D.text "if"; D.space; stmt_value ~parent:P_test c t ]) ~header_end:(hend t) b in
    let rest =
      match elif with
      | Some x ->
        (match x.s with
         | If _ ->
           let pre = before_clause ~kw_off:(off_start x.sloc) ~prev_end:(send_of b) in
           let d = compound ~depth ~limit x in
           (* the nested if printed as elif *)
           D.concat [ pre; D.text "el"; d ]
         | _ -> D.Nil)
      | None when o <> [] ->
        let k = Option.value kw_else ~default:0 in
        D.concat [ before_clause ~kw_off:k ~prev_end:(send_of b);
                   clause ~depth ~limit ~kind:K_other ~header:(fun () -> D.text "else") ~header_end:(k + 4) o ]
      | None -> D.Nil
    in
    D.concat [ head; rest ]
  | While (t, b, o) ->
    let kw = if o <> [] then find_kw Token.ELSE (send_of b) else None in
    let head = clause ~depth ~limit:(match kw with Some k -> k | None -> limit) ~kind:K_other
        ~header:(fun () -> D.concat [ D.text "while"; D.space; stmt_value ~parent:P_test c t ]) ~header_end:(hend t) b in
    D.concat [ head; else_clause ~depth ~limit kw b o ]
  | For (t, it, b, o) ->
    let is_async, it = unasync it in
    let kw = if o <> [] then find_kw Token.ELSE (send_of b) else None in
    let tgt () = match t.desc with
      | Tuple es when not (tuple_parenthesized t) || true -> (match t.desc with Tuple (_ :: _ as es) -> tuple c `Never_preserve t es | _ -> expr c t)
      | _ -> stmt_value c t in
    let head = clause ~depth ~limit:(match kw with Some k -> k | None -> limit) ~kind:K_other
        ~header:(fun () -> D.concat [ D.text (if is_async then "async for" else "for"); D.space; tgt (); D.space; D.text "in"; D.space; value_tuple ~parent:P_other c it ])
        ~header_end:(hend it) b in
    D.concat [ head; else_clause ~depth ~limit kw b o ]
  | With (items, b) ->
    let is_async = List.exists (fun (w : withitem) -> fst (unasync w.context_expr)) items in
    let items = List.map (fun (w : withitem) -> { w with context_expr = snd (unasync w.context_expr) }) items in
    (* the parentheses around the items, where the source has them *)
    let parens = match (if real s.sloc then Src.tok_starting !src (off_start s.sloc) else None) with
      | None -> None
      | Some k ->
        let opn = if is_async then k + 2 else k + 1 in
        if Src.kind !src opn <> Some Token.LPAR then None
        else begin
          let rec close i depth = match Src.kind !src i with
            | Some t when Src.is_open t -> close (i + 1) (depth + 1)
            | Some t when Src.is_close t -> if depth = 1 then Some i else close (i + 1) (depth - 1)
            | Some _ -> close (i + 1) depth
            | None -> None in
          match close opn 0 with
          | Some c when Src.kind !src (c + 1) = Some Token.COLON && (List.length items > 1 || (List.hd items).optional_vars <> None) -> Some (opn, c)
          | _ -> None
        end in
    let header () =
      let item c (w : withitem) =
        D.concat [ (if List.length items = 1 && parens = None then stmt_value c w.context_expr else expr c w.context_expr);
                   (match w.optional_vars with Some v -> D.concat [ D.space; D.text "as"; D.space; expr c v ] | None -> D.Nil) ] in
      let ds = match items, parens with
        | [ w ], None -> [ item c w ]
        | _ ->
          let opn = Option.map fst parens and close = Option.map snd parens in
          let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
          let spans (w : withitem) = match span w.context_expr, Option.bind w.optional_vars span with
            | Some (a, _), Some (_, b) -> Some (a, b) | r, _ -> r in
          let body, oc = comma_list ~one_or_more:true c ~opn ~close ~magic (List.map (fun w -> (spans w, fun c -> item c w)) items) in
          [ D.group (D.concat [ D.if_break (D.text "(") D.Nil; trailing_comments oc; D.indent (D.concat [ D.soft; body ]); D.soft; D.if_break (D.text ")") D.Nil ]) ] in
      D.concat (D.text (if is_async then "async with" else "with") :: D.space :: ds) in
    let he = match List.rev items with
      | _ when parens <> None -> Src.tok_end !src (snd (Option.get parens))
      | w :: _ -> (match w.optional_vars with Some v -> hend v | None -> hend w.context_expr) | [] -> 0 in
    clause ~depth ~limit ~kind:K_other ~header ~header_end:he b
  | Try (b, hs, o, f) ->
    let kw_try_end = if real s.sloc then off_start s.sloc + 3 else 0 in
    let hs_arr = Array.of_list hs in
    let nh = Array.length hs_arr in
    let kw_else = if o <> [] then find_kw Token.ELSE (if nh > 0 then send_of hs_arr.(nh - 1).hbody else send_of b) else None in
    let kw_fin = if f <> [] then find_kw Token.FINALLY (send_of (if o <> [] then o else if nh > 0 then hs_arr.(nh - 1).hbody else b)) else None in
    let first_h = if nh > 0 && real hs_arr.(0).hloc then Some (off_start hs_arr.(0).hloc) else None in
    let lim_after_body = match first_h, kw_else, kw_fin with Some x, _, _ -> x | None, Some x, _ -> x | None, None, Some x -> x | _ -> limit in
    let parts = ref [ clause ~depth ~limit:lim_after_body ~kind:K_other ~header:(fun () -> D.text "try") ~header_end:kw_try_end b ] in
    let prev_end = ref (send_of b) in
    Array.iteri (fun i (h : handler) ->
        let ho = if real h.hloc then off_start h.hloc else 0 in
        let lim = if i + 1 < nh && real hs_arr.(i + 1).hloc then off_start hs_arr.(i + 1).hloc
          else match kw_else, kw_fin with Some x, _ -> x | None, Some x -> x | _ -> limit in
        let pre = before_clause ~kw_off:ho ~prev_end:!prev_end in
        let header () =
          D.concat [ D.text (if is_star h then "except*" else "except");
                     (match star_type h with
                      | Some t -> D.concat [ D.space; (match t.desc with
                          | Tuple (_ :: _ as es) when not (tuple_parenthesized t) -> tuple c `Default t es
                          | _ -> stmt_value c t) ] | None -> D.Nil);
                     (match h.hname with Some n -> D.text (" as " ^ n) | None -> D.Nil) ] in
        let he = match star_type h with
          | Some t -> (match h.hname with
              | Some n -> (match find_kw (Token.NAME n) (hend t) with Some x -> x + String.length n | None -> hend t)
              | None -> hend t)
          | None -> ho + 6 in
        parts := D.concat [ pre; clause ~depth ~limit:lim ~kind:K_other ~header ~header_end:he h.hbody ] :: !parts;
        prev_end := send_of h.hbody) hs_arr;
    (match kw_else with
     | Some k ->
       let lim = match kw_fin with Some x -> x | None -> limit in
       parts := D.concat [ before_clause ~kw_off:k ~prev_end:!prev_end;
                           clause ~depth ~limit:lim ~kind:K_other ~header:(fun () -> D.text "else") ~header_end:(k + 4) o ] :: !parts;
       prev_end := send_of o
     | None -> ());
    (match kw_fin with
     | Some k ->
       parts := D.concat [ before_clause ~kw_off:k ~prev_end:!prev_end;
                           clause ~depth ~limit ~kind:K_other ~header:(fun () -> D.text "finally") ~header_end:(k + 7) f ] :: !parts
     | None -> if f <> [] then parts := D.concat [ D.hard; clause ~depth ~limit ~kind:K_other ~header:(fun () -> D.text "finally") ~header_end:0 f ] :: !parts);
    D.concat (List.rev !parts)
  | FunctionDef fd ->
    let decos = decorators ~start:(stmt_first s) fd.decorators (stmt_start s) in
    let name_tok = if real s.sloc then find_kw (Token.NAME fd.fname) (off_start s.sloc) else None in
    (* the parameters' parentheses *)
    let lp = match name_tok with
      | Some o ->
        let i = Option.get (Src.tok_starting !src o) in
        let j = if Src.kind !src (i + 1) = Some Token.LSQB then !src.Src.matching.(i + 1) + 1 else i + 1 in
        if Src.kind !src j = Some Token.LPAR then Some j else None
      | None -> None in
    let rp = match lp with Some j -> Some !src.Src.matching.(j) | None -> None in
    let header () =
      let items = param_items c ~lambda:false fd.fargs in
      let params =
        match items with
        | [] ->
          let dangling = match lp, rp with Some a, Some b -> take (Src.tok_end !src a) (Src.tok_start !src b) | _ -> [] in
          if dangling = [] then D.text "()" else D.concat [ D.text "("; D.indent (D.concat [ D.hard; leading_comments dangling ]); D.text ")" ]
        | _ ->
          let magic = match rp with Some b -> Src.trailing_comma_before !src b | None -> false in
          let body, oc = comma_list ~one_or_more:true c ~opn:lp ~close:rp ~magic items in
          let single = List.length items = 1 && fd.fargs.posonlyargs = [] && fd.fargs.kwonlyargs = [] in
          D.concat [ D.text "("; trailing_comments oc; (if oc <> [] then D.Expand_parent else D.Nil);
                     D.soft_block_indent (if single then body else D.group body); D.text ")" ]
      in
      let ret = match fd.returns with
        | Some r ->
          let mode = if items = [] then `If_breaks_parenthesized else `If_breaks in
          D.concat [ D.space; D.text "->"; D.space;
                     (match r.desc with Tuple _ -> expr_never c r | _ -> stmt_value ~mode c r) ]
        | None -> D.Nil in
      D.concat [ D.text (if fd.is_async then "async def" else "def"); D.space; D.text fd.fname; type_params c s fd.type_params;
                 D.group (D.concat [ params; ret ]) ]
    in
    let he = match fd.returns, rp with
      | Some r, _ -> hend r | None, Some b -> Src.tok_end !src b | None, None -> 0 in
    D.concat [ decos; clause ~depth ~limit ~kind:K_func ~stub_ok:true ~header ~header_end:he fd.body ]
  | ClassDef cd ->
    let decos = decorators ~start:(stmt_first s) cd.cdecorators (stmt_start s) in
    let name_off = if real s.sloc then find_kw (Token.NAME cd.cname) (off_start s.sloc) else None in
    let lp = match name_off with
      | Some o ->
        let i = Option.get (Src.tok_starting !src o) in
        let j = if Src.kind !src (i + 1) = Some Token.LSQB then !src.Src.matching.(i + 1) + 1 else i + 1 in
        if Src.kind !src j = Some Token.LPAR then Some j else None
      | None -> None in
    let rp = match lp with Some j -> Some !src.Src.matching.(j) | None -> None in
    let header () =
      let items =
        List.map (fun b -> (span b, `Pos b)) cd.bases @ List.map (fun (k : keyword) -> (loc_span k.kloc, `Kw k)) cd.keywords in
      let args =
        match items with
        | [] ->
          let dangling = match lp, rp with Some a, Some b -> take (Src.tok_end !src a) (Src.tok_start !src b) | _ -> [] in
          if dangling = [] then D.Nil else D.concat [ D.text "("; D.indent (D.concat [ D.hard; leading_comments dangling ]); D.text ")" ]
        | _ ->
          let built = List.map (fun (sp, it) ->
              (sp, fun c -> match it with
                 | `Pos a -> expr c a
                 | `Kw (k : keyword) -> (match k.arg with
                     | Some n -> D.concat [ D.text n; D.text "="; expr c k.value ]
                     | None -> D.concat [ D.text "**"; expr c k.value ]))) items in
          let magic = match rp with Some b -> Src.trailing_comma_before !src b | None -> false in
          let body, oc = comma_list c ~opn:lp ~close:rp ~magic built in
          parenthesized ~open_comments:oc "(" (D.group body) ")"
      in
      D.concat [ D.text "class"; D.space; D.text cd.cname; type_params c s cd.ctype_params; args ]
    in
    let he = match rp with
      | Some b -> Src.tok_end !src b
      | None -> (match name_off with Some o -> o + String.length cd.cname | None -> 0) in
    let he = match cd.ctype_params, rp with
      | _ :: _, None -> (match name_off with
          | Some o -> let i = Option.get (Src.tok_starting !src o) in
            if Src.kind !src (i + 1) = Some Token.LSQB then Src.tok_end !src !src.Src.matching.(i + 1) else he
          | None -> he)
      | _ -> he in
    D.concat [ decos; clause ~depth ~limit ~kind:K_class ~stub_ok:true ~header ~header_end:he cd.cbody ]
  | Match (subject, cases) ->
    let header () =
      let sd = match subject.desc with
        | Tuple (_ :: _ as es) when not (tuple_parenthesized subject) -> tuple c `Default subject es
        | _ -> stmt_value ~parent:P_test c subject in
      D.concat [ D.text "match"; D.space; sd; D.text ":" ] in
    let h = header () in
    let hc = if has_src () then take_eol (hend subject) (match cases with cs :: _ -> off_start cs.pattern.ploc | [] -> limit) else [] in
    let n = List.length cases in
    let carr = Array.of_list cases in
    let case_kw (cs : match_case) = if real cs.pattern.ploc then (match find_kw Token.CASE (Src.offset !src cs.pattern.ploc.line 0) with Some x -> x | None -> off_start cs.pattern.ploc) else 0 in
    let prev_end = ref (hend subject) in
    let docs = List.mapi (fun i (cs : match_case) ->
        let k = case_kw cs in
        let lim = if i + 1 < n then case_kw carr.(i + 1) else limit in
        let pre =
          if i = 0 then
            let lead = if has_src () && k > 0 then take !prev_end k else [] in
            D.concat [ D.hard; leading_comments lead ]
          else before_clause ~kw_off:k ~prev_end:!prev_end in
        let header () =
          D.concat [ D.text "case"; D.space; pattern c cs.pattern;
                     (match cs.guard with Some g -> D.concat [ D.space; D.text "if"; D.space; stmt_value ~parent:P_test c g ] | None -> D.Nil) ] in
        let he = match cs.guard with Some g -> hend g | None -> if real cs.pattern.ploc then off_end cs.pattern.ploc else 0 in
        let he = if real cs.pattern.ploc then (match Src.tok_ending !src he with
            | Some j when Src.kind !src (j + 1) = Some Token.RPAR -> Src.tok_end !src (Src.outer_range !src (j, j) |> snd) | _ -> he) else he in
        let d = clause ~depth:(depth + 4) ~limit:lim ~kind:K_other ~header ~header_end:he cs.mbody in
        prev_end := send_of cs.mbody;
        D.concat [ pre; d ]) cases in
    D.concat [ h; trailing_comments hc; D.indent (D.concat docs) ]
  | _ -> D.Nil

and else_clause ~depth ~limit kw b o =
  match kw with
  | Some k when o <> [] ->
    let send = match List.rev b with x :: _ -> stmt_end x | [] -> 0 in
    D.concat [ before_clause ~kw_off:k ~prev_end:send; clause ~depth ~limit ~kind:K_other ~header:(fun () -> D.text "else") ~header_end:(k + 4) o ]
  | _ when o <> [] -> D.concat [ D.hard; clause ~depth ~limit ~kind:K_other ~header:(fun () -> D.text "else") ~header_end:0 o ]
  | _ -> D.Nil

and decorators ~start decos def_start =
  let c = top_ctx in
  D.concat (List.mapi (fun i (d : expr) ->
      let doc = D.concat [ D.text "@"; stmt_value ~mode:`Optional c d ] in
      let dend = match span d with Some (_, b) -> b | None -> 0 in
      let next = if i + 1 < List.length decos then (match span (List.nth decos (i + 1)) with Some (a, _) -> a - 1 | None -> def_start) else def_start in
      let tr = if has_src () && real d.loc then take_eol dend next else [] in
      let own = if has_src () && real d.loc then take dend next else [] in
      D.concat [ doc; trailing_comments tr; D.hard; leading_comments own ]) decos)

and type_params c (s : stmt) tps =
  match tps with
  | [] -> D.Nil
  | _ ->
    let items = List.map (fun (tp : type_param) ->
        (loc_span tp.tloc, fun c -> D.concat [ D.text tp.tname; (match tp.tbound with
             (* constraints made after parsing (inference's) have no parentheses in the source *)
             | Some ({ desc = Tuple _; _ } as b) when not (tuple_parenthesized b) -> D.concat [ D.text ":"; D.space; D.text "("; expr c b; D.text ")" ]
             | Some b -> D.concat [ D.text ":"; D.space; expr c b ]
             | None -> D.Nil) ])) tps in
    (* no trailing comma when split: the subset's grammar has none after type parameters *)
    let body, oc = comma_list ~tc:`Never c ~opn:None ~close:None ~magic:false items in
    parenthesized ~open_comments:oc "[" body "]"

and pattern c (p : pattern) : D.t =
  let d =
    match p.p with
    | MatchValue e -> expr c e
    | MatchSingleton k -> constant_doc c (mk (Constant k) no_loc) k
    | MatchSequence ps ->
      let first = match Src.tok_range !src p.ploc with Some (a, _) when real p.ploc -> Src.kind !src a | _ -> Some Token.LSQB in
      let items = List.map (fun q -> (loc_span q.ploc, fun c -> pattern c q)) ps in
      let range = Src.tok_range !src p.ploc in
      (match first with
       | Some Token.LPAR ->
         let opn, close = match range with Some (a, b) -> (Some a, Some b) | None -> (None, None) in
         let magic = match close with Some b -> List.length ps > 1 && Src.trailing_comma_before !src b | None -> false in
         let body, oc = comma_list ~tc:(if List.length ps = 1 then `Always else `If_break) c ~opn ~close ~magic items in
         parenthesized ~open_comments:oc "(" body ")"
       | Some Token.LSQB ->
         let opn, close = match range with Some (a, b) when real p.ploc -> (Some a, Some b) | _ -> (None, None) in
         let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
         let body, oc = comma_list c ~opn ~close ~magic items in
         parenthesized ~open_comments:oc "[" body "]"
       | _ ->
         D.concat (List.concat (List.mapi (fun i q -> (if i > 0 then [ D.text ","; D.space ] else []) @ [ pattern c q ]) ps)
                   @ (if List.length ps = 1 then [ D.text "," ] else [])))
    | MatchMapping (ks, ps, rest) ->
      let items = List.map2 (fun k q -> ((None : (int * int) option), fun c -> D.concat [ expr c k; D.text ":"; D.space; pattern c q ])) ks ps
                  @ (match rest with Some r -> [ (None, fun _ -> D.text ("**" ^ r)) ] | None -> []) in
      let range = Src.tok_range !src p.ploc in
      let close = match range with Some (_, b) when real p.ploc -> Some b | _ -> None in
      let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
      let body, _ = comma_list c ~opn:None ~close:None ~magic items in
      if items = [] then D.text "{}" else parenthesized "{" body "}"
    | MatchClass (cls, ps, kws, kps) ->
      let items = List.map (fun q -> (loc_span q.ploc, fun c -> pattern c q)) ps
                  @ List.map2 (fun k q -> (None, fun c -> D.concat [ D.text k; D.text "="; pattern c q ])) kws kps in
      if items = [] then D.concat [ expr c cls; D.text "()" ]
      else
        let close = match Src.tok_range !src p.ploc with Some (_, b) when real p.ploc -> Some b | _ -> None in
        let magic = match close with Some b -> Src.trailing_comma_before !src b | None -> false in
        let body, _ = comma_list c ~opn:None ~close:None ~magic items in
        D.concat [ expr c cls; parenthesized "(" (D.group body) ")" ]
    | MatchStar None -> D.text "*_"
    | MatchStar (Some n) -> D.text ("*" ^ n)
    | MatchAs (None, None) -> D.text "_"
    | MatchAs (None, Some n) -> D.text n
    | MatchAs (Some q, Some n) -> D.concat [ pattern c q; D.text " as "; D.text n ]
    | MatchAs (Some q, None) -> pattern c q
    | MatchOr qs -> D.concat (List.concat (List.mapi (fun i q -> (if i > 0 then [ D.space; D.text "|"; D.space ] else []) @ [ pattern c q ]) qs))
  in
  let paren = real p.ploc && (match Src.tok_range !src p.ploc with
      | Some (a, b) -> Src.grouping_paren !src (a - 1) && !src.Src.matching.(a - 1) = b + 1
      | None -> false) in
  if paren then parenthesized "(" d ")" else d

(* -- entry points ---------------------------------------------------------------------- *)

exception Lost_comment of int

(* The module formatted. [source]: the text it was parsed from, its tokens and comments (none:
   the tree alone, as a pass that made it would print it). *)
let format_module ?(source = Src.none) (m : module_) =
  src := source;
  let doc = suite ~kind:K_top ~depth:0 ~start:0 ~limit:(String.length source.Src.text + 1) m.body in
  (* comments before the first statement and after the last one at the top level *)
  let rest = Src.unprinted source in
  (match rest with c :: _ -> raise (Lost_comment c.Src.line) | [] -> ());
  let out = D.print doc in
  if m.body = [] then "" else out

(* Source text formatted: parsed (a syntax error raises Diag.Error), printed, the line endings
   (CRLF or LF, from the first line) and a byte order mark kept. *)
let format_source (text : string) =
  let bom = String.length text >= 3 && String.sub text 0 3 = "\xEF\xBB\xBF" in
  let text = if bom then String.sub text 3 (String.length text - 3) else text in
  let crlf = match String.index_opt text '\n' with Some i -> i > 0 && text.[i - 1] = '\r' | None -> false in
  let text = if String.contains text '\r' then String.concat "\n" (List.map (fun l ->
      if String.length l > 0 && l.[String.length l - 1] = '\r' then String.sub l 0 (String.length l - 1) else l)
      (String.split_on_char '\n' text)) else text in
  let m, toks, comments = Parse.module_with_trivia text in
  let source = Src.make text toks comments in
  let out =
    if m.body = [] then
      (* a file of comments alone: each on its line, the blank lines between them kept (two at most) *)
      String.concat "" (List.mapi (fun i (c : Src.comment) ->
          let blank = if i = 0 then 0 else min 2 (Src.newlines_before source c.Src.start - 1) in
          String.make (max 0 blank) '\n' ^ comment_text c ^ "\n") (Array.to_list source.Src.comments))
    else format_module ~source m in
  let out = if crlf then String.concat "\r\n" (String.split_on_char '\n' out) else out in
  if bom then "\xEF\xBB\xBF" ^ out else out

(* -- one statement, for snakehead annotate ------------------------------------------------- *)

(* [d] printed at [indent] columns: its lines, without a line break after the last. *)
let print_at ~indent d =
  let levels = indent / D.indent_width and extra = String.make (indent mod D.indent_width) ' ' in
  let rec ind k d = if k = 0 then d else D.indent (ind (k - 1) d) in
  let out = D.print (ind levels (D.concat [ D.hard; d ])) in
  let lines = String.split_on_char '\n' out in
  let lines = match lines with "" :: rest -> rest | l -> l in
  let n = List.length lines in
  let lines = List.filteri (fun i l -> not (i = n - 1 && l = "")) lines in
  String.concat "\n" (List.map (fun l -> if l = "" then l else extra ^ l) lines)

(* A def's header with the hints inference wrote, as snakehead fmt prints it (to its colon): its
   parameters, type parameters and result. What it quotes (defaults, written hints) is printed
   from [source] where the nodes have places there; the hints made after parsing have none. *)
let def_header ?(source = Src.none) ~indent (s : stmt) =
  src := source;
  match s.s with
  | FunctionDef fd ->
    let c = top_ctx in
    let name_tok = if real s.sloc then find_kw (Token.NAME fd.fname) (off_start s.sloc) else None in
    let lp = match name_tok with
      | Some o -> (
        match Src.tok_starting !src o with
        | Some i ->
          let j = if Src.kind !src (i + 1) = Some Token.LSQB then !src.Src.matching.(i + 1) + 1 else i + 1 in
          if Src.kind !src j = Some Token.LPAR then Some j else None
        | None -> None)
      | None -> None in
    let rp = match lp with Some j -> Some !src.Src.matching.(j) | None -> None in
    let items = param_items c ~lambda:false fd.fargs in
    let params =
      match items with
      | [] -> D.text "()"
      | _ ->
        let magic = match rp with Some b -> Src.trailing_comma_before !src b | None -> false in
        let body, oc = comma_list ~one_or_more:true c ~opn:lp ~close:rp ~magic items in
        let single = List.length items = 1 && fd.fargs.posonlyargs = [] && fd.fargs.kwonlyargs = [] in
        D.concat [ D.text "("; trailing_comments oc; (if oc <> [] then D.Expand_parent else D.Nil);
                   D.soft_block_indent (if single then body else D.group body); D.text ")" ] in
    let ret = match fd.returns with
      | Some r ->
        let mode = if items = [] then `If_breaks_parenthesized else `If_breaks in
        D.concat [ D.space; D.text "->"; D.space; (match r.desc with Tuple _ -> expr_never c r | _ -> stmt_value ~mode c r) ]
      | None -> D.Nil in
    let d = D.concat [ D.text (if fd.is_async then "async def" else "def"); D.space; D.text fd.fname; type_params c s fd.type_params;
                       D.group (D.concat [ params; ret ]); D.text ":" ] in
    let out = print_at ~indent d in
    src := Src.none;
    out
  | _ -> invalid_arg "Pyfmt.def_header"

(* A simple statement (an assignment with the hint inference wrote) as snakehead fmt prints it,
   without the comments after it. *)
let simple_stmt ?(source = Src.none) ~indent (s : stmt) =
  src := source;
  let d, _ = stmt ~depth:indent ~limit:(if real s.sloc then off_end s.sloc else 0) ~doc:false s in
  let out = print_at ~indent d in
  src := Src.none;
  out
