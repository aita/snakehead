(* SPDX-License-Identifier: MIT *)
(* Typed trees to Python (Trans): questions about the trees, and formats. *)

open Typedtree
open Names
open Out
open Trans_types

(* -- questions about trees ------------------------------------------------------------------- *)

let stdname p = match vflat p with "Stdlib" :: l -> Some (String.concat "." l) | _ -> None
let std_ident e = match e.exp_desc with Texp_ident (p, _, _) -> stdname p | _ -> None
let full args = List.for_all (fun (_, a) -> a <> None) args
let the = List.filter_map snd

let iter_exprs f e =
  let it = { Tast_iterator.default_iterator with expr = (fun self e -> if f e then Tast_iterator.default_iterator.expr self e) } in
  it.expr it e

(* Is x (of [let x = ref ..]) only read and written, never handed on? Then it is a variable. *)
let only_read_and_written id body =
  let ok = ref true in
  let is e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Ident.same i id | _ -> false in
  let rec look e = match e.exp_desc with
    | Texp_apply (f, args) when full args && List.mem (std_ident f) [ Some "!"; Some ":="; Some "incr"; Some "decr" ] ->
      (match the args with
       | [ a ] when is a -> false
       | [ a; b ] when is a -> iter_exprs look b; false
       | _ -> true)
    | _ -> if is e then ok := false; true in
  iter_exprs look body;
  !ok

(* Integers that OCaml's 63 bits always hold: [bits e] is b where e is less than 2^b either way. What is worked out of
   them within 61 bits is written with Python's own operators, as it wraps nowhere. A length is less than 2^57, and so is
   what starts below that and is counted up or down by steps of less than 2^10, for no program takes as many. *)
let small : (string, int) Hashtbl.t = Hashtbl.create 256    (* by the name of a variable, or of a ref *)
let is_int e = match Types.get_desc e.exp_type with Types.Tconstr (p, [], _) -> Path.same p Predef.path_int | _ -> false
(* The integers that the module's top names once and for all *)
let int_constants : (string, int) Hashtbl.t = Hashtbl.create 16
let rec const_int e = match e.exp_desc with
  | Texp_constant (Const_int n) -> Some n
  | Texp_ident (Path.Pident i, _, _) when is_int e -> Hashtbl.find_opt int_constants (Ident.unique_name i)
  | Texp_apply (f, args) when is_int e && full args ->
    (match std_ident f, List.map const_int (the args) with
     | Some "+", [ Some a; Some b ] -> Some (a + b)
     | Some "-", [ Some a; Some b ] -> Some (a - b)
     | Some "*", [ Some a; Some b ] -> Some (a * b)
     | Some "~-", [ Some a ] -> Some (- a)
     | Some "land", [ Some a; Some b ] -> Some (a land b)
     | Some "lor", [ Some a; Some b ] -> Some (a lor b)
     | Some "lsl", [ Some a; Some b ] when b >= 0 && b < 63 -> Some (a lsl b)
     | _ -> None)
  | _ -> None
let rec bits e =
  let of_const n = let rec go b = if b > 61 then None else if abs n < 1 lsl b then Some b else go (b + 1) in go 0 in
  let within = function Some b when b <= 61 -> Some b | _ -> None in
  let both f a b = match bits a, bits b with Some a, Some b -> within (Some (f a b)) | _ -> None in
  match const_int e with Some n -> of_const n | None ->
  match e.exp_desc with
  | Texp_ident (Path.Pident i, _, _) when is_int e -> Hashtbl.find_opt small (Ident.unique_name i)
  | Texp_ifthenelse (_, a, Some b) -> both max a b
  | Texp_let (_, _, b) | Texp_sequence (_, b) -> bits b
  | Texp_apply (f, args) when full args ->
    (match std_ident f, the args with
     | Some ("String.length" | "Bytes.length" | "Buffer.length" | "List.length" | "Array.length" | "Hashtbl.length"), [ _ ] -> Some 57
     | Some ("String.index" | "String.rindex"), [ _; _ ] | Some ("String.index_from" | "String.rindex_from"), [ _; _; _ ] -> Some 57
     | Some "Char.code", [ _ ] -> Some 8
     | Some "!", [ { exp_desc = Texp_ident (Path.Pident i, _, _); _ } ] -> Hashtbl.find_opt small (Ident.unique_name i)
     | Some ("+" | "-"), [ a; b ] -> both (fun a b -> max a b + 1) a b
     | Some "*", [ a; b ] -> both ( + ) a b
     | Some ("min" | "max"), [ a; b ] when is_int e -> both max a b
     | Some (("land" | "mod" | "lsl" | "lsr" | "asr") as op), [ a; b ] ->
       (match op, const_int a, const_int b with
        | "land", _, Some n when n >= 0 -> of_const n
        | "land", Some n, _ when n >= 0 -> of_const n
        | "mod", _, Some n when n > 0 -> of_const n
        | "lsr", _, Some k when k >= 2 && k < 63 -> Some (63 - k)
        | "asr", _, Some k when k >= 1 && k < 63 -> Some (62 - k)
        | "lsl", _, Some k when k >= 0 && k < 62 -> within (Option.map (fun b -> b + k) (bits a))
        | _ -> None)
     | Some ("/" | "abs" | "~-"), a :: _ -> bits a
     | Some ("succ" | "pred"), [ a ] -> within (Option.map succ (bits a))
     | _ -> None)
  | _ -> None
let wraps_nowhere e = bits e <> None

(* A length, or one counted up or down *)
let rec is_count e =
  (match bits e with Some b -> b <= 57 | None -> false)
  || match e.exp_desc with
  | Texp_ifthenelse (_, a, Some b) -> is_count a && is_count b
  | Texp_let (_, _, b) | Texp_sequence (_, b) -> is_count b
  | Texp_apply (f, args) when full args ->
    (match std_ident f, the args with
     | Some ("+" | "-"), [ a; b ] -> is_count a && (match bits b with Some b -> b <= 10 | None -> false)
     | Some ("succ" | "pred"), [ a ] -> is_count a
     | Some ("min" | "max"), [ a; b ] -> is_int e && is_count a && is_count b
     | _ -> false)
  | _ -> false

let rec all_params e = match e.exp_desc with
  | Texp_function (ps, body) ->
    List.map (fun p -> match p.fp_kind with
        | Tparam_pat { pat_desc = Tpat_var (i, _, _); pat_type; _ } when (match Types.get_desc pat_type with Types.Tconstr (t, [], _) -> Path.same t Predef.path_int | _ -> false) -> Some i
        | _ -> None) ps
    @ (match body with Tfunction_body b -> all_params b | Tfunction_cases _ -> [])
  | _ -> []

let gives_position e = match e.exp_desc with
  | Texp_apply (f, args) when full args ->
    List.mem (std_ident f) [ Some "String.index_opt"; Some "String.rindex_opt"; Some "String.index_from_opt"; Some "String.rindex_from_opt" ]
  | _ -> false
let numbered = List.map Option.some [ "List.iteri"; "List.mapi"; "List.init"; "List.filteri"; "List.find_mapi"; "Array.iteri"; "Array.mapi"; "Array.init"; "String.iteri"; "String.mapi"; "String.init" ]

(* Fills [small] with a module's variables: the parameters of its inner functions and its refs are taken to be counts, and
   those that are given something else are left out, until nothing more is. *)
let find_small (str : structure) =
  let large = Hashtbl.create 64 and again = ref true in
  let name = Ident.unique_name in
  let bound = Hashtbl.create 256 in
  let drop i = if not (Hashtbl.mem large (name i)) then (Hashtbl.replace large (name i) (); again := true) in
  (* (a function written out where it is called twice binds its variables twice) *)
  let set i b =
    if Hashtbl.mem bound (name i) then drop i else Hashtbl.replace bound (name i) ();
    if not (Hashtbl.mem large (name i)) then Hashtbl.replace small (name i) b in
  while !again do
    again := false;
    Hashtbl.reset small; Hashtbl.reset bound; Hashtbl.reset int_constants;
    (* (what the iterator meets first is bound before what reads it) *)
    let funcs = Hashtbl.create 64 and refs = Hashtbl.create 64 and depth = ref 0 in
    let binding self (vb : value_binding) =
      (match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with
       | Tpat_var (id, _, _), Texp_function _ when !depth > 0 ->
         let ps = all_params vb.vb_expr in
         Hashtbl.replace funcs (name id) ps;
         List.iter (Option.iter (fun i -> set i 57)) ps
       | Tpat_var (id, _, _), Texp_apply (f, [ (_, Some init) ]) when !depth > 0 && std_ident f = Some "ref" && is_int init ->
         Hashtbl.replace refs (name id) id;
         set id 57
       | _ -> ());
      incr depth;
      Tast_iterator.default_iterator.value_binding self vb;
      decr depth;
      match vb.vb_pat.pat_desc with
      | Tpat_var (id, _, _) when !depth = 0 && const_int vb.vb_expr <> None -> Hashtbl.replace int_constants (name id) (Option.get (const_int vb.vb_expr))
      | Tpat_var (id, _, _) when is_int vb.vb_expr ->
        (match bits vb.vb_expr with
         | Some b -> set id b
         | None -> if is_count vb.vb_expr then set id 57 else drop id)
      | _ -> () in
    let expr self e =
      (match e.exp_desc with
       | Texp_for (id, _, a, _, _, _) -> if is_count a then set id 57 else drop id
       (* where a character stands, and the number of an item *)
       | Texp_match (x, cases, _, _) when gives_position x ->
         List.iter (fun c -> match c.c_lhs.pat_desc with
             | Tpat_value p ->
               (match (p :> value general_pattern).pat_desc with
                | Tpat_construct (_, { cstr_name = "Some"; _ }, [ { pat_desc = Tpat_var (i, _, _); _ } ], _) -> set i 57
                | _ -> ())
             | _ -> ()) cases
       | Texp_apply (f, args) when full args && List.mem (std_ident f) numbered ->
         List.iter (fun a -> match a.exp_desc, all_params a with Texp_function _, Some i :: _ -> set i 57 | _ -> ()) (the args)
       | _ -> ());
      Tast_iterator.default_iterator.expr self e in
    let it = { Tast_iterator.default_iterator with value_binding = binding; expr } in
    it.structure it str;
    let ref_of e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.find_opt refs (name i) | _ -> None in
    let func_of e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.find_opt funcs (name i) | _ -> None in
    let expr self e =
      match e.exp_desc with
      | Texp_apply (f, args) when full args && func_of f <> None && List.length args >= List.length (Option.get (func_of f)) ->
        List.iteri (fun k p -> Option.iter (fun i -> if not (is_count (List.nth (the args) k)) then drop i) p) (Option.get (func_of f));
        List.iter (self.Tast_iterator.expr self) (the args)
      | Texp_apply (f, (_, Some r) :: rest) when ref_of r <> None && List.mem (std_ident f) [ Some "!"; Some "incr"; Some "decr"; Some ":=" ] ->
        List.iter (fun v -> if not (is_count v) then drop (Option.get (ref_of r)); self.Tast_iterator.expr self v) (the rest)
      | Texp_ident _ ->
        Option.iter drop (ref_of e);
        Option.iter (List.iter (Option.iter drop)) (func_of e)
      | _ -> Tast_iterator.default_iterator.expr self e in
    let value_binding self (vb : value_binding) =
      (match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with
       | Tpat_var (id, _, _), Texp_apply (_, [ (_, Some init) ]) when Hashtbl.mem refs (name id) -> if not (is_count init) then drop id
       | _ -> ());
      Tast_iterator.default_iterator.value_binding self vb in
    let it = { Tast_iterator.default_iterator with expr; value_binding } in
    it.structure it str
  done

(* Functions that run what they are given before they return: a function written there keeps nothing *)
let runs_at_once f = match std_ident f with
  | Some n -> List.exists (fun p -> String.starts_with ~prefix:p n) [ "List."; "Option."; "String."; "Array."; "Hashtbl."; "Fun.protect"; "Printf." ]
  | None -> false

(* Does a function made in [e] and kept use something bound in [e]? A loop would change it under it. *)
let keeps_bound ?(at_once = fun e -> match e.exp_desc with Texp_apply (f, _) -> runs_at_once f | _ -> false) ?(named = true) extra e =
  let bound = Hashtbl.create 16 and found = ref false in
  List.iter (fun i -> Hashtbl.replace bound (Ident.unique_name i) ()) extra;
  let kept = ref [] in
  (* a function with a name that is only called is done when the turn is *)
  let only_called id =
    let ok = ref true in
    let rec look e = match e.exp_desc with
      | Texp_apply (f, args) when full args ->
        let head = match f.exp_desc with Texp_ident (Path.Pident i, _, _) -> Ident.same i id | _ -> false in
        if not head then iter_exprs look f;
        List.iter (fun a -> match a.exp_desc with
            | Texp_ident (Path.Pident i, _, _) when Ident.same i id && runs_at_once f -> ()
            | _ -> iter_exprs look a) (the args);
        false
      | Texp_ident (Path.Pident i, _, _) -> if Ident.same i id then ok := false; true
      | _ -> true in
    iter_exprs look e;
    !ok in
  let rec expr self e =
    match e.exp_desc with
    | Texp_let (_, vbs, b) ->
      List.iter (fun vb -> match vb.vb_expr.exp_desc, var_of vb.vb_pat with
          | Texp_function _, Some id when named && only_called id ->
            Hashtbl.replace bound (Ident.unique_name id) ();
            (match vb.vb_expr.exp_desc with
             | Texp_function (_, Tfunction_body b) -> expr self b
             | Texp_function (_, Tfunction_cases c) -> List.iter (fun c -> expr self c.c_rhs) c.cases
             | _ -> ())
          | _ -> self.Tast_iterator.value_binding self vb) vbs;
      expr self b
    | Texp_function _ | Texp_lazy _ -> kept := e :: !kept   (* (a lazy's body is a function that is kept too) *)
    | Texp_apply (_, args) when at_once e ->
      List.iter (fun (_, a) -> Option.iter (fun a -> match a.exp_desc with
          | Texp_function (_, Tfunction_body b) -> expr self b
          | Texp_function (_, Tfunction_cases c) -> List.iter (fun c -> expr self c.c_rhs) c.cases
          | Texp_apply _ when is_arrow a.exp_type -> Tast_iterator.default_iterator.expr self a
          | _ -> expr self a) a) args
    (* (a function of the arguments that are missing, which has the others) *)
    | Texp_apply _ when is_arrow e.exp_type -> kept := e :: !kept; Tast_iterator.default_iterator.expr self e
    | _ -> Tast_iterator.default_iterator.expr self e
  and pat : type k. Tast_iterator.iterator -> k general_pattern -> unit = fun self p ->
    (match p.pat_desc with
     | Tpat_var (i, _, _) -> Hashtbl.replace bound (Ident.unique_name i) ()
     | Tpat_alias (_, i, _, _) -> Hashtbl.replace bound (Ident.unique_name i) ()
     | _ -> ());
    Tast_iterator.default_iterator.pat self p in
  let it = { Tast_iterator.default_iterator with expr; pat } in
  it.expr it e;
  List.iter (iter_exprs (fun e -> (match e.exp_desc with
      | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem bound (Ident.unique_name i) -> found := true
      | _ -> ()); true)) !kept;
  !found

(* Is it a call that is written as a loop ([opens], below)? *)
let is_opened : (expression -> bool) ref = ref (fun _ -> false)

(* Can Python say it in one expression? (nearly: what looks so and is not is written as statements after all) *)
let simple e =
  let ok = ref true in
  iter_exprs (fun e -> match e.exp_desc with
      | Texp_function _ -> false
      | Texp_let _ | Texp_match _ | Texp_try _ | Texp_sequence _ | Texp_while _ | Texp_for _ | Texp_setfield _ | Texp_assert _
      | Texp_ifthenelse (_, _, None) | Texp_letmodule _ | Texp_letexception _ -> ok := false; false
      | Texp_apply _ when !is_opened e -> ok := false; false
      | Texp_apply (f, _) when List.mem (std_ident f) [ Some ":="; Some "incr"; Some "decr"; Some "raise"; Some "failwith"; Some "invalid_arg"; Some "Buffer.add_char"; Some "Buffer.add_string"; Some "Array.set" ] -> ok := false; false
      | _ -> !ok) e;
  !ok

let rec tail_calls id e = match e.exp_desc with
  | Texp_apply ({ exp_desc = Texp_ident (Path.Pident i, _, _); _ }, args) -> Ident.same i id && full args
  | Texp_let (_, _, b) | Texp_sequence (_, b) | Texp_open (_, b) -> tail_calls id b
  | Texp_ifthenelse (_, a, b) -> tail_calls id a || Option.fold ~none:false ~some:(tail_calls id) b
  | Texp_match (_, cs, _, _) -> List.exists (fun c -> tail_calls id c.c_rhs) cs
  | Texp_apply (f, args) when full args && List.mem (std_ident f) [ Some "&&"; Some "||" ] -> tail_calls id (List.nth (the args) 1)
  | _ -> false

(* -- formats --------------------------------------------------------------------------------- *)

let format_text e = match e.exp_desc with
  | Texp_construct (_, { cstr_name = "Format"; _ }, [ _; { exp_desc = Texp_constant (Const_string (s, _, _)); _ } ]) -> Some s
  | _ -> None

(* The bytes a format makes of its values *)
let formatted loc s (vals : pe list) : pe =
  let parts = ref [] and text = Buffer.create 16 and vals = ref vals and i = ref 0 and n = String.length s in
  let flush () = if Buffer.length text > 0 then (parts := atom (bytes_literal (Buffer.contents text)) :: !parts; Buffer.clear text) in
  let next () = match !vals with v :: r -> vals := r; v | [] -> unsupported loc "a format with a value missing" in
  while !i < n do
    if s.[!i] <> '%' then (Buffer.add_char text s.[!i]; incr i)
    else begin
      let start = !i in
      incr i;
      while !i < n && String.contains "-+ #0123456789.*" s.[!i] do incr i done;
      let flags = String.sub s (start + 1) (!i - start - 1) in
      (* the bits that x, X and o show of a negative number: 63 of an int *)
      let mask = match s.[!i] with
        | 'L' -> "0xFFFFFFFFFFFFFFFF" | 'l' -> "0xFFFFFFFF"
        | 'n' when !i + 1 < n && String.contains "diuxXo" s.[!i + 1] -> "0xFFFFFFFFFFFFFFFF" | _ -> "0x7FFFFFFFFFFFFFFF" in
      if mask <> "0x7FFFFFFFFFFFFFFF" then incr i;
      let wide mask = mask = "0xFFFFFFFFFFFFFFFF" in
      let c = s.[!i] in
      incr i;
      if c = '%' || c = '!' then (if c = '%' then Buffer.add_char text '%')
      else begin
        flush ();
        (* (%.*g: the precision is a value of its own, before the number) *)
        let precision = if flags = ".*" then Some (next ()) else None in
        let v = next () in
        let one = match c, flags with
          | ('g' | 'f' | 'e' | 'h'), ".*" -> call ~k:Const (rt ("format_" ^ String.make 1 c)) [ atom (strf "f\".{%s}\"" (Option.get precision).t); v ]
          | _ when String.contains flags '*' -> unsupported loc "%%%s%c in a format" flags c
          | 's', "" -> v
          (* (unsigned: a negative number's bits, 63 of an int) *)
          | 'u', "" when wide mask -> call ~k:Const (rt "format_unsigned64") [ atom "\"\""; atom "\"d\""; v ]
          | ('x' | 'X' | 'o'), _ when wide mask -> call ~k:Const (rt "format_unsigned64") [ atom (strf "%S" flags); atom (strf "\"%c\"" c); v ]
          | 'u', "" -> call ~k:Const (rt "string_of_int") [ binary "&" 8 v (atom mask) ]
          | 'd', "" | 'i', "" -> call ~k:Const (rt "string_of_int") [ v ]
          | 'c', "" -> call ~k:Const (rt "string_of_char") [ v ]
          | 'S', "" -> call ~k:Const (rt "string_quoted") [ v ]
          | 'b', "" | 'B', "" -> call ~k:Const (rt "string_of_bool") [ v ]
          | 'C', "" -> call ~k:Const (rt "char_quoted") [ v ]
          | 'x', _ when mask <> "0x7FFFFFFFFFFFFFFF" -> call ~k:Const (rt "format_x") [ atom (strf "%S" flags); binary "&" 8 v (atom mask) ]
          | ('d' | 'x' | 's' | 'g' | 'f' | 'e' | 'h'), _ -> call ~k:Const (rt ("format_" ^ String.make 1 c)) [ atom (strf "%S" flags); v ]
          | ('X' | 'o'), _ -> { t = strf "format(%s, %S).encode()" (binary "&" 8 v (atom mask)).t (flags ^ String.make 1 c); p = 14; k = v.k }
          | _ -> unsupported loc "%%%s%c in a format" flags c in
        parts := one :: !parts
      end
    end
  done;
  flush ();
  match List.rev !parts with
  | [] -> atom "b\"\""
  | p :: r -> List.fold_left (fun a b -> binary "+" 10 a b) p r
