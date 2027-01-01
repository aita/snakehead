(* SPDX-License-Identifier: MIT *)
(* JSON (RFC 8259): what `snakehead hir`, `cpp --dump-cpp-tree` and `build --timings` write, and what clang and `hir` give. A text
   is bytes in UTF-8; an int past 63 bits is a Float. *)

type t =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | List of t list
  | Assoc of (string * t) list  (** in the order written *)

exception Error of string

(* -- writing -- *)

let escaped c = match c with
  | '"' -> "\\\"" | '\\' -> "\\\\" | '\b' -> "\\b" | '\012' -> "\\f" | '\n' -> "\\n" | '\r' -> "\\r" | '\t' -> "\\t"
  | c when c < ' ' || c = '\127' -> Printf.sprintf "\\u%04x" (Char.code c)
  | _ -> ""

let write_string b s =
  Buffer.add_char b '"';
  (* (the parts between what is escaped are copied whole) *)
  let n = String.length s in
  let rec go start i =
    if i = n then Buffer.add_string b (String.sub s start (i - start))
    else match escaped s.[i] with
      | "" -> go start (i + 1)
      | e -> Buffer.add_string b (String.sub s start (i - start)); Buffer.add_string b e; go (i + 1) (i + 1) in
  go 0 0;
  Buffer.add_char b '"'

let float_text f =
  if Float.is_nan f || Float.is_integer f && Float.abs f = infinity then raise (Error "no number of JSON's");
  let s = Printf.sprintf "%.16g" f in
  let s = if float_of_string s = f then s else Printf.sprintf "%.17g" f in
  if String.exists (fun c -> c = '.' || c = 'e') s then s else s ^ ".0"

let rec write b = function
  | Null -> Buffer.add_string b "null"
  | Bool x -> Buffer.add_string b (if x then "true" else "false")
  | Int n -> Buffer.add_string b (string_of_int n)
  | Float f -> Buffer.add_string b (float_text f)
  | String s -> write_string b s
  | List l ->
    Buffer.add_char b '[';
    List.iteri (fun i x -> if i > 0 then Buffer.add_char b ','; write b x) l;
    Buffer.add_char b ']'
  | Assoc l ->
    Buffer.add_char b '{';
    List.iteri (fun i (k, x) -> if i > 0 then Buffer.add_char b ','; write_string b k; Buffer.add_char b ':'; write b x) l;
    Buffer.add_char b '}'

let to_string j = let b = Buffer.create 256 in write b j; Buffer.contents b

(* A line for each part of what does not fit in one *)
let to_lines j =
  let b = Buffer.create 4096 in
  let rec go indent j =
    let text = match j with List _ | Assoc _ -> to_string j | _ -> "" in
    let inside = indent ^ "  " in
    match j with
    | List l when String.length text > 100 ->
      Buffer.add_string b "[\n";
      List.iteri (fun i x -> if i > 0 then Buffer.add_string b ",\n"; Buffer.add_string b inside; go inside x) l;
      Buffer.add_string b ("\n" ^ indent ^ "]")
    | Assoc l when String.length text > 100 ->
      Buffer.add_string b "{\n";
      List.iteri (fun i (k, x) -> if i > 0 then Buffer.add_string b ",\n"; Buffer.add_string b inside; write_string b k; Buffer.add_string b ": "; go inside x) l;
      Buffer.add_string b ("\n" ^ indent ^ "}")
    | j -> write b j in
  go "" j;
  Buffer.contents b

(* -- reading -- *)

let of_string (s : string) : t =
  let n = String.length s and at = ref 0 in
  let bad what = raise (Error (Printf.sprintf "%s at byte %d" what !at)) in
  let rec blanks () = if !at < n && (s.[!at] = ' ' || s.[!at] = '\n' || s.[!at] = '\r' || s.[!at] = '\t') then (incr at; blanks ()) in
  let expect c = if !at < n && s.[!at] = c then incr at else bad (Printf.sprintf "expected %C" c) in
  let word w j = if !at + String.length w <= n && String.sub s !at (String.length w) = w then (at := !at + String.length w; j) else bad "an unknown word" in
  let hex4 () =
    if !at + 4 > n then bad "a short \\u";
    match int_of_string_opt ("0x" ^ String.sub s !at 4) with
    | Some v -> at := !at + 4; v
    | None -> bad "a \\u without four digits" in
  let text () =
    expect '"';
    let b = Buffer.create 32 in
    let rec go start =
      if !at >= n then bad "a string without an end";
      match s.[!at] with
      | '"' -> Buffer.add_string b (String.sub s start (!at - start)); incr at
      | '\\' ->
        Buffer.add_string b (String.sub s start (!at - start));
        incr at;
        if !at >= n then bad "a string without an end";
        let c = s.[!at] in
        incr at;
        (match c with
         | '"' | '\\' | '/' -> Buffer.add_char b c
         | 'b' -> Buffer.add_char b '\b' | 'f' -> Buffer.add_char b '\012' | 'n' -> Buffer.add_char b '\n'
         | 'r' -> Buffer.add_char b '\r' | 't' -> Buffer.add_char b '\t'
         | 'u' ->
           let u = hex4 () in
           let u =
             if u >= 0xD800 && u < 0xDC00 && !at + 1 < n && s.[!at] = '\\' && s.[!at + 1] = 'u' then begin
               at := !at + 2;
               let low = hex4 () in
               if low < 0xDC00 || low > 0xDFFF then bad "half a pair";
               0x10000 + ((u - 0xD800) * 0x400) + (low - 0xDC00)
             end
             else u in
           let add x = Buffer.add_char b (Char.chr x) in
           if u < 0x80 then add u
           else if u < 0x800 then (add (0xC0 lor (u lsr 6)); add (0x80 lor (u land 63)))
           else if u < 0x10000 then (add (0xE0 lor (u lsr 12)); add (0x80 lor ((u lsr 6) land 63)); add (0x80 lor (u land 63)))
           else (add (0xF0 lor (u lsr 18)); add (0x80 lor ((u lsr 12) land 63)); add (0x80 lor ((u lsr 6) land 63)); add (0x80 lor (u land 63)))
         | _ -> bad "an unknown escape");
        go !at
      | c when c < ' ' -> bad "a control character in a string"
      | _ -> incr at; go start in
    go !at;
    Buffer.contents b in
  let number () =
    let start = !at and whole = ref true in
    let rec go () =
      if !at < n then
        match s.[!at] with
        | '0' .. '9' | '-' -> incr at; go ()
        | '+' | '.' | 'e' | 'E' -> whole := false; incr at; go ()
        | _ -> () in
    go ();
    let t = String.sub s start (!at - start) in
    match if !whole then int_of_string_opt t else None with
    | Some v -> Int v
    | None -> (match float_of_string_opt t with Some f -> Float f | None -> bad "no number") in
  let rec value () =
    blanks ();
    if !at >= n then bad "nothing";
    let j = match s.[!at] with
      | '{' -> incr at; blanks (); if !at < n && s.[!at] = '}' then (incr at; Assoc []) else fields []
      | '[' -> incr at; blanks (); if !at < n && s.[!at] = ']' then (incr at; List []) else items []
      | '"' -> String (text ())
      | 't' -> word "true" (Bool true)
      | 'f' -> word "false" (Bool false)
      | 'n' -> word "null" Null
      | _ -> number () in
    blanks ();
    j
  and items l =
    let l = value () :: l in
    if !at < n && s.[!at] = ',' then (incr at; items l) else (expect ']'; List (List.rev l))
  and fields l =
    blanks ();
    let k = text () in
    blanks ();
    expect ':';
    let v = value () in
    let l = (k, v) :: l in
    if !at < n && s.[!at] = ',' then (incr at; fields l) else (expect '}'; Assoc (List.rev l)) in
  let j = value () in
  if !at < n then bad "more than one value";
  j

(* The value of a key; Null: there is none *)
let member k = function
  | Assoc l -> Option.value (List.assoc_opt k l) ~default:Null
  | _ -> Null
