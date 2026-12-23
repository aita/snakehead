(* SPDX-License-Identifier: MIT *)
(* The prompt's editor (docs/design/repl.md, section 4): a text of one or more lines edited as a
   whole, with the keys of CPython's prompt, which are Emacs's. *)

type t = {
  mutable text : string;
  mutable pos : int;   (* the cursor, a byte of text (a character's first) *)
  mutable history : string list;   (* the entries, the last first *)
  mutable at : int;    (* the entry shown: 0 what is being typed, n the n-th of history *)
  mutable typed : string;   (* what was being typed, while an entry of history is shown *)
  mutable killed : string;  (* what ^Y puts back *)
  mutable undo : (string * int) list;
  mutable search : search option;
  mutable message : string list;   (* lines shown under the text until the next key (completions) *)
  (* what is on the screen: the rows drawn and the one the cursor is in *)
  mutable drawn : string list;
  mutable row : int;
}

(* ^R: the text looked for; the entry found (as [at]); what to go back to *)
and search = { query : string; back : bool; from_text : string; from_pos : int; from_at : int; failing : bool }

let create history =
  { text = ""; pos = 0; history; at = 0; typed = ""; killed = ""; undo = []; search = None; message = []; drawn = []; row = 0 }

(* -- the text ---------------------------------------------------------------------- *)

(* The byte after the character at i, with the marks that combine with it *)
let rec after s i =
  if i >= String.length s then String.length s
  else
    let _, n = Term.decode s i in
    let j = i + n in
    if j < String.length s then
      let c, m = Term.decode s j in
      if c = 0x200D then after s (j + m)   (* (an emoji joined to the next) *)
      else if s.[i] <> '\n' && Term.char_width c = 0 then after_marks s j
      else j
    else j
and after_marks s j =
  if j >= String.length s then j
  else
    let c, m = Term.decode s j in
    if c = 0x200D then after s (j + m) else if Term.char_width c = 0 then after_marks s (j + m) else j

(* The first byte of the character before i: found from the line's start, as marks go with what is before *)
let line_start s i = match String.rindex_from_opt s (i - 1) '\n' with Some k -> k + 1 | None -> 0 | exception Invalid_argument _ -> 0
let line_end s i = Option.value (String.index_from_opt s i '\n') ~default:(String.length s)
let before s i =
  if i = 0 then 0
  else if s.[i - 1] = '\n' then i - 1
  else
    let rec go j = let k = after s j in if k >= i then j else go k in
    go (line_start s i)

let is_word s i = match s.[i] with
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true
  | c -> Char.code c >= 128
let word_right s i =
  let n = String.length s in
  let rec skip want i = if i < n && is_word s i = want then skip want (i + 1) else i in
  skip true (skip false i)
let word_left s i =
  let rec skip want i = if i > 0 && is_word s (i - 1) = want then skip want (i - 1) else i in
  skip true (skip false i)

let set e text pos =
  if text <> e.text then e.undo <- (e.text, e.pos) :: e.undo;
  e.text <- text; e.pos <- pos
let insert e s =
  set e (String.sub e.text 0 e.pos ^ s ^ String.sub e.text e.pos (String.length e.text - e.pos)) (e.pos + String.length s)
let delete e a b =
  if b > a then set e (String.sub e.text 0 a ^ String.sub e.text b (String.length e.text - b)) a
let kill e a b = if b > a then (e.killed <- String.sub e.text a (b - a); delete e a b)

(* the cursor to the line above or below, at the same column; false: there is none *)
let vertical e down =
  let s = e.text in
  let start = line_start s e.pos in
  let column = Term.width (String.sub s start (e.pos - start)) in
  let target = if down then (match line_end s e.pos with k when k < String.length s -> Some (k + 1) | _ -> None)
    else if start > 0 then Some (line_start s (start - 1)) else None in
  match target with
  | None -> false
  | Some t ->
    let stop = line_end s t in
    let rec go i w = if i >= stop then stop else
        let j = after s i in
        let w' = w + Term.width (String.sub s i (j - i)) in
        if w' > column then i else go j w' in
    e.pos <- go t 0;
    true

let show_entry e n =
  if n >= 0 && n <= List.length e.history then begin
    if e.at = 0 then e.typed <- e.text;
    e.at <- n;
    e.text <- (if n = 0 then e.typed else List.nth e.history (n - 1));
    e.pos <- String.length e.text;
    e.undo <- []
  end

(* -- searching the history ------------------------------------------------------------ *)

let find_last s sub = 
  let rec go i = if i < 0 then None else if i + String.length sub <= String.length s && String.sub s i (String.length sub) = sub then Some i else go (i - 1) in
  go (String.length s - String.length sub)

(* the next entry with the text looked for, from entry [n] on *)
let look e (q : search) n =
  let count = List.length e.history in
  let rec go n =
    if n < 1 || n > count then None
    else match find_last (List.nth e.history (n - 1)) q.query with
      | Some k -> Some (n, k)
      | None -> go (if q.back then n + 1 else n - 1) in
  match if q.query = "" then None else go n with
  | Some (n, k) ->
    e.at <- n; e.text <- List.nth e.history (n - 1); e.pos <- k;
    e.search <- Some { q with failing = false }
  | None -> e.search <- Some { q with failing = q.query <> "" }

(* -- drawing ------------------------------------------------------------------------ *)

(* The rows the text takes in [cols] columns and where the cursor is in them. *)
let layout e ~cols =
  let rows = ref [] and row = Buffer.create 80 and w = ref 0 and at = ref (0, 0) in
  let count = ref 0 in
  let flush () = rows := Buffer.contents row :: !rows; incr count; Buffer.clear row; w := 0 in
  let put s width =
    if !w + width > cols then flush ();
    Buffer.add_string row s;
    w := !w + width in
  let prompt first = match e.search with
    | Some q when first ->
      Printf.sprintf "(%s%s-search `%s') " (if q.failing then "failed " else "") (if q.back then "r" else "i") q.query
    | _ -> if first then ">>> " else "... " in
  let rec words ?(i = 0) s =
    if i < String.length s then begin
      let c, len = Term.decode s i in
      put (String.sub s i len) (Term.char_width c);
      words ~i:(i + len) s
    end in
  words (prompt true);
  let mark () = at := if !w >= cols then (!count + 1, 0) else (!count, !w) in
  let n = String.length e.text in
  let rec go i =
    if i = e.pos then mark ();
    if i < n then
      if e.text.[i] = '\n' then (flush (); words (prompt false); go (i + 1))
      else begin
        let c, len = Term.decode e.text i in
        (match c with
         | 9 -> put "    " 4
         | c when c < 32 || c = 127 -> put (Printf.sprintf "^%c" (Char.chr (c lxor 64))) 2
         | _ -> put (String.sub e.text i len) (Term.char_width c));
        go (i + len)
      end in
  go 0;
  flush ();
  let text_rows = !count in
  if fst !at >= text_rows then rows := "" :: !rows;   (* (the cursor after a full row) *)
  List.iter (fun m -> rows := m :: !rows) e.message;
  (List.rev !rows, !at)

(* The rows drawn again where they changed, from the first; the cursor left at its place *)
let draw e =
  let height, cols = Tty.size () in
  let rows, (row, col) = layout e ~cols in
  (* (of a text higher than the window, the part around the cursor) *)
  let total = List.length rows in
  let top = if total <= height then 0 else max 0 (min (total - height) (row - (height / 2))) in
  let rows = if total <= height then rows else List.filteri (fun i _ -> i >= top && i < top + height) rows in
  let row = row - top in
  let b = Buffer.create 256 in
  let add = Buffer.add_string b in
  if e.row > 0 then add (Printf.sprintf "\x1b[%dA" e.row);
  add "\r";
  let rec go i old rows =
    match rows with
    | [] -> if old <> [] then add "\x1b[J"
    | r :: rest ->
      (match old with
       | o :: _ when o = r -> ()
       | [] -> add r
       (* (a row that only got longer: what is new) *)
       | o :: _ when o <> "" && String.starts_with ~prefix:o r && Term.width o < cols ->
         add (Printf.sprintf "\x1b[%dC" (Term.width o)); add (String.sub r (String.length o) (String.length r - String.length o))
       | _ -> add r; if Term.width r < cols then add "\x1b[K");
      if rest <> [] then add "\r\n" else if List.length old > 1 then add "\r\n\x1b[J\x1b[A";
      go (i + 1) (match old with [] -> [] | _ :: o -> if rest = [] then [] else o) rest in
  go 0 e.drawn rows;
  let below = List.length rows - 1 - row in
  if below > 0 then add (Printf.sprintf "\x1b[%dA" below);
  add "\r";
  if col > 0 then add (Printf.sprintf "\x1b[%dC" col);
  e.drawn <- rows;
  e.row <- row;
  Tty.write (Buffer.contents b)

let clear e = Tty.write "\x1b[H\x1b[2J"; e.drawn <- []; e.row <- 0

(* The cursor to the row after the text, which stays as it is drawn *)
let leave e =
  e.message <- [];
  e.pos <- String.length e.text;
  e.search <- None;
  draw e;
  Tty.write "\r\n";
  e.drawn <- []; e.row <- 0

(* -- the keys ------------------------------------------------------------------------ *)

type 'a outcome = Go_on | Finished of 'a

type result = Text of string | Dropped   (** ^C *) | End   (** ^D at an empty prompt *)

(* The blanks a new line starts with: those of the line before the cursor, one level more after a
   line that opens a block. *)
let new_line ~opens e =
  let start = line_start e.text e.pos in
  let line = String.sub e.text start (e.pos - start) in
  let rec blanks i = if i < String.length line && (line.[i] = ' ' || line.[i] = '\t') then blanks (i + 1) else i in
  insert e ("\n" ^ String.sub line 0 (blanks 0) ^ if opens line then "    " else "")

let backspace e =
  let start = line_start e.text e.pos in
  let line = String.sub e.text start (e.pos - start) in
  if line <> "" && String.trim line = "" && not (String.contains line '\t') then
    (* in a line's indentation: a level of it *)
    let n = String.length line in
    delete e (start + ((n - 1) / 4 * 4)) e.pos
  else delete e (before e.text e.pos) e.pos

let rec press ~finished ~opens ~complete e (k : Keys.t) : result outcome =
  e.message <- [];
  match e.search with
  | Some q -> press_search ~finished ~opens ~complete e q k
  | None ->
    let s = e.text in
    let go p = e.pos <- p; Go_on in
    let did () = Go_on in
    match k with
    | Char c -> insert e c; Go_on
    | Paste t ->
      (* (its tabs as they are, no blanks of its last line lost; other control characters are not text) *)
      insert e (String.concat "" (List.map (String.make 1) (List.filter (fun c -> Char.code c >= 32 || c = '\n' || c = '\t') (List.of_seq (String.to_seq t)))));
      Go_on
    | Enter | Ctrl 'j' ->
      if String.contains_from s (min e.pos (String.length s)) '\n' || not (finished s) then (new_line ~opens e; Go_on)
      else Finished (Text s)
    | Alt_enter -> insert e "\n"; Go_on
    | Tab ->
      let start = line_start s e.pos in
      let line = String.sub s start (e.pos - start) in
      if String.trim line = "" then insert e (String.make (4 - (Term.width line mod 4)) ' ') else complete e;
      Go_on
    | Backspace | Ctrl 'h' -> backspace e; Go_on
    | Ctrl 'd' when s = "" -> Finished End
    | Delete | Ctrl 'd' -> delete e e.pos (after s e.pos); Go_on
    | Left | Ctrl 'b' -> go (before s e.pos)
    | Right | Ctrl 'f' -> go (after s e.pos)
    | Word_left | Alt 'b' -> go (word_left s e.pos)
    | Word_right | Alt 'f' -> go (word_right s e.pos)
    | Home | Ctrl 'a' -> go (line_start s e.pos)
    | End | Ctrl 'e' -> go (line_end s e.pos)
    | Alt '<' -> show_entry e (List.length e.history); Go_on
    | Alt '>' -> show_entry e 0; Go_on
    | Up -> if not (vertical e false) then show_entry e (e.at + 1); Go_on
    | Down -> if not (vertical e true) then show_entry e (e.at - 1); Go_on
    | Ctrl 'p' -> show_entry e (e.at + 1); Go_on
    | Ctrl 'n' -> show_entry e (e.at - 1); Go_on
    | Ctrl 'k' -> let stop = line_end s e.pos in kill e e.pos (if stop = e.pos then min (String.length s) (stop + 1) else stop); did ()
    | Ctrl 'u' -> kill e (line_start s e.pos) e.pos; did ()
    | Ctrl 'w' | Alt_backspace -> kill e (word_left s e.pos) e.pos; did ()
    | Alt 'd' -> kill e e.pos (word_right s e.pos); did ()
    | Ctrl 'y' -> insert e e.killed; Go_on
    | Ctrl '\x7f' ->   (* ^_ *)
      (match e.undo with (t, p) :: rest -> e.text <- t; e.pos <- p; e.undo <- rest | [] -> ()); Go_on
    | Ctrl 'l' -> clear e; Go_on
    | Ctrl ('r' | 's' as c) ->
      e.search <- Some { query = ""; back = c = 'r'; from_text = s; from_pos = e.pos; from_at = e.at; failing = false };
      if e.at = 0 then e.typed <- s;
      Go_on
    | Ctrl 'c' -> Finished Dropped
    | Ctrl 'z' when not Sys.win32 ->
      Tty.write "\r\n"; !Tty.stop (); e.drawn <- []; e.row <- 0; Go_on
    | End_of_input -> if s = "" then Finished End else Finished (Text s)
    | Ctrl _ | Alt _ | Unknown -> Go_on

and press_search ~finished ~opens ~complete e q k =
  match k with
  | Char c -> look e { q with query = q.query ^ c } (max 1 e.at); Go_on
  | Backspace | Ctrl 'h' ->
    let query = String.sub q.query 0 (before q.query (String.length q.query)) in
    e.at <- q.from_at;
    look e { q with query } (max 1 q.from_at); Go_on
  | Ctrl 'r' -> look e { q with back = true } (e.at + 1); Go_on
  | Ctrl 's' -> look e { q with back = false } (e.at - 1); Go_on
  | Ctrl 'l' -> clear e; Go_on
  | Ctrl ('g' | 'c') ->
    e.search <- None; e.text <- q.from_text; e.pos <- q.from_pos; e.at <- q.from_at; Go_on
  | k ->
    (* any other key takes the entry found, and does what it does *)
    e.search <- None;
    press ~finished ~opens ~complete e k

let resized = ref false

(* A text typed at the prompt; None: this terminal has no editor. [finished]: whether Enter ends
   the text; [opens]: whether a line opens a block; [complete]: Tab. *)
let read ~history ~finished ~opens ~complete () =
  Tty.raw @@ fun () ->
  let e = create history in
  if not Sys.win32 then
    (try Sys.set_signal Sys.sigwinch (Sys.Signal_handle (fun _ -> resized := true)) with Invalid_argument _ | Sys_error _ -> ());
  Tty.write "\x1b[?2004h";
  Fun.protect ~finally:(fun () -> Tty.write "\x1b[?2004l") @@ fun () ->
  let rec loop () =
    draw e;
    match Keys.next () with
    | exception Unix.Unix_error (Unix.EINTR, _, _) ->
      if !resized then begin
        (* (where the terminal moved the rows to is not known: drawn again from the row of the cursor) *)
        resized := false;
        Tty.write (Printf.sprintf "%s\r\x1b[J" (if e.row > 0 then Printf.sprintf "\x1b[%dA" e.row else ""));
        e.drawn <- []; e.row <- 0
      end;
      loop ()
    | k ->
      match press ~finished ~opens ~complete e k with
      | Go_on -> loop ()
      | Finished r -> leave e; r in
  loop ()
