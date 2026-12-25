(* SPDX-License-Identifier: MIT *)
(* The keys a terminal sends, read from its bytes. *)

type t =
  | Char of string   (** a character, in UTF-8 *)
  | Ctrl of char     (** 'a' for ^A *)
  | Alt of char
  | Enter | Alt_enter | Tab | Backspace | Alt_backspace | Delete
  | Up | Down | Left | Right | Word_left | Word_right | Home | End
  | Paste of string  (** a bracketed paste, its line ends made \n *)
  | End_of_input
  | Unknown

let pending = Buffer.create 64   (* read and not used yet *)

let fill () =
  match Tty.read () with
  | "" -> false
  | s -> Buffer.add_string pending s; true

let take n =
  let s = Buffer.contents pending in
  Buffer.clear pending;
  Buffer.add_substring pending s n (String.length s - n)

let normal_lines s =
  let b = Buffer.create (String.length s) in
  String.iteri (fun i c -> if c = '\r' then Buffer.add_char b '\n' else if c <> '\n' || i = 0 || s.[i - 1] <> '\r' then Buffer.add_char b c) s;
  Buffer.contents b

let find_from s i sub =
  let n = String.length sub in
  let rec go i = if i + n > String.length s then None else if String.sub s i n = sub then Some i else go (i + 1) in
  go i

let paste_start = "\x1b[200~" and paste_end = "\x1b[201~"

(* a sequence ESC [ ... or ESC O x: its parameters and its last character *)
let named params final =
  let modifier = match String.split_on_char ';' params with [ _; m ] -> m | _ -> "" in
  let word = List.mem modifier [ "3"; "5"; "7" ] in
  match final, List.hd (String.split_on_char ';' params) with
  | 'A', _ -> Up
  | 'B', _ -> Down
  | 'C', _ -> if word then Word_right else Right
  | 'D', _ -> if word then Word_left else Left
  | 'H', _ | '~', ("1" | "7") -> Home
  | 'F', _ | '~', ("4" | "8") -> End
  | '~', "3" -> Delete
  | _ -> Unknown

(* The next key. A signal (the window's new size) ends the wait: Unix.EINTR goes to the caller. *)
let rec next () =
  let s = Buffer.contents pending in
  let n = String.length s in
  let key k len = take len; k in
  let more () = if fill () then next () else (Buffer.clear pending; End_of_input) in
  if n = 0 then more ()
  else match s.[0] with
    | '\r' | '\n' -> key Enter 1
    | '\t' -> key Tab 1
    | '\x7f' | '\b' -> key Backspace 1
    | '\x1b' ->
      (* ESC alone is the key; a sequence comes at once *)
      if n = 1 then (if Tty.more 0.05 then more () else key Unknown 1)
      else (match s.[1] with
          | '[' when n = 2 -> more ()
          | '[' when s.[2] = '[' -> if n < 4 then more () else key Unknown 4   (* (F1 to F5 of a Linux console: ESC [ [ A) *)
          | '[' ->
            let rec last i = if i >= n then None else if s.[i] >= '@' && s.[i] <= '~' then Some i else last (i + 1) in
            (match last 2 with
             | None -> more ()
             | Some i when String.sub s 0 (i + 1) = paste_start -> (
               match find_from s (i + 1) paste_end with
               | None -> more ()
               | Some e -> key (Paste (normal_lines (String.sub s (i + 1) (e - i - 1)))) (e + String.length paste_end))
             | Some i -> key (named (String.sub s 2 (i - 2)) s.[i]) (i + 1))
          | 'O' -> if n < 3 then more () else key (named "" s.[2]) 3
          | '\r' | '\n' -> key Alt_enter 2
          | '\x7f' | '\b' -> key Alt_backspace 2
          | c when Char.code c >= 32 && Char.code c < 127 -> key (Alt c) 2
          | _ -> key Unknown 1)
    | c when Char.code c = 0 -> key (Ctrl ' ') 1
    | c when Char.code c < 32 -> key (Ctrl (Char.chr (Char.code c + 96))) 1
    | c ->
      let need = if Char.code c < 0x80 then 1 else if Char.code c < 0xE0 then 2 else if Char.code c < 0xF0 then 3 else 4 in
      if n < need then more () else
        let _, len = Term.decode s 0 in
        if len = 1 && need > 1 then key Unknown 1 else key (Char (String.sub s 0 len)) len
