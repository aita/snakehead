(* SPDX-License-Identifier: MIT *)
(* The layout language of the formatter and its printer: a document of text, line breaks and
   groups, printed to fit a line width. It is the IR ruff format's printer works on (itself
   Prettier's): a group is printed flat when it fits on the rest of the line (measured up to the
   next possible line break after it), broken otherwise, and the parts that depend on a group's
   mode (if_breaks) follow it. *)

type mode = Flat | Break

type line =
  | Soft  (** nothing when flat *)
  | Soft_space  (** a space when flat *)
  | Hard  (** always a line break *)
  | Empty  (** a blank line *)

type measure = First_line | All_lines | All_lines_overflow

type t =
  | Nil
  | Text of string * int  (** one line of text and its width *)
  | Multi of string  (** text that may hold line breaks (a triple-quoted string), printed as is *)
  | Space  (** a space before the next text on the line *)
  | Line of line
  | Concat of t list
  | Indent of t
  | Group of group
  | If_break of int option * t * t  (** a group's mode (default the enclosing one): broken, flat *)
  | Indent_if_break of int * t
  | Suffix of t * int  (** printed at the end of the line (a trailing comment), with its width *)
  | Suffix_boundary  (** pending suffixes are printed (with a line break) before what follows *)
  | Expand_parent  (** breaks every enclosing group *)
  | Best_fit of t list * measure  (** the first variant that fits flat; the last one broken *)
  | Fits_expanded of int option * t
      (** measured broken (lines may overflow) while the group (when given) is flat *)

and group = { id : int option; body : t; expand : bool }

(* -- widths ------------------------------------------------------------------------- *)

(* The display width of UTF-8 text: a code point is one column, an East Asian wide one two. *)
let width s =
  let n = String.length s in
  let w = ref 0 and i = ref 0 in
  while !i < n do
    let c = Char.code s.[!i] in
    let len, cp =
      if c < 0x80 then (1, c)
      else if c < 0xE0 && !i + 1 < n then (2, ((c land 0x1F) lsl 6) lor (Char.code s.[!i + 1] land 0x3F))
      else if c < 0xF0 && !i + 2 < n then
        (3, ((c land 0x0F) lsl 12) lor ((Char.code s.[!i + 1] land 0x3F) lsl 6) lor (Char.code s.[!i + 2] land 0x3F))
      else if !i + 3 < n then
        (4, ((c land 0x07) lsl 18) lor ((Char.code s.[!i + 1] land 0x3F) lsl 12)
            lor ((Char.code s.[!i + 2] land 0x3F) lsl 6) lor (Char.code s.[!i + 3] land 0x3F))
      else (1, c)
    in
    let wide =
      (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF && cp <> 0x303F)
      || (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE4F)
      || (cp >= 0xFF00 && cp <= 0xFF60) || (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1F64F)
      || (cp >= 0x1F900 && cp <= 0x1F9FF) || (cp >= 0x20000 && cp <= 0x3FFFD)
    in
    let zero = cp >= 0x0300 && cp <= 0x036F in
    w := !w + (if zero then 0 else if wide then 2 else 1);
    i := !i + len
  done;
  !w

(* -- constructors ------------------------------------------------------------------- *)

let text s = if s = "" then Nil else Text (s, width s)
let multi s = if String.contains s '\n' then Multi s else text s
let space = Space
let soft = Line Soft
let soft_space = Line Soft_space
let hard = Line Hard
let empty_line = Line Empty
let concat l = Concat l
let indent d = Indent d

let rec breaks = function
  | Line (Hard | Empty) | Expand_parent | Multi _ -> true
  | Concat l -> List.exists breaks l
  | Indent d | Indent_if_break (_, d) | Suffix (d, _) -> breaks d
  | If_break (_, a, b) -> breaks a || breaks b
  | Group g -> g.expand
  | Best_fit _ | Fits_expanded _ | Nil | Text _ | Space | Line _ | Suffix_boundary -> false

let group ?id ?(expand = false) body = Group { id; body; expand = expand || breaks body }
let if_break ?id brk flat = If_break (id, brk, flat)
let soft_block_indent d = concat [ indent (concat [ soft; d ]); soft ]
let block_indent d = concat [ indent (concat [ hard; d ]); hard ]

let counter = ref 0
let new_id () = incr counter; !counter

(* -- printing ----------------------------------------------------------------------- *)

let line_width = 88
let indent_width = 4

type cmd = { ind : int; mode : mode; measure : measure; doc : t }

type state = {
  buf : Buffer.t;
  mutable col : int;  (** the width printed on the current line *)
  mutable pending_indent : int;  (** indentation to print before the next text *)
  mutable pending_space : bool;
  mutable suffixes : cmd list;  (** last first *)
  modes : (int, mode) Hashtbl.t;
  mutable measured : bool;  (** a parent group measured that this content fits flat *)
}

exception Fits of bool

(* Whether [next] (then the rest of the commands) fits on the line: measured up to the first
   line break of a broken part. *)
let fits st (next : cmd list) (rest : cmd list) ~must_be_flat =
  let col = ref st.col and pind = ref st.pending_indent and pspace = ref st.pending_space in
  let local_modes = Hashtbl.create 8 in
  let mode_of id = match Hashtbl.find_opt local_modes id with Some m -> m | None -> (match Hashtbl.find_opt st.modes id with Some m -> m | None -> Flat) in
  let has_suffix = ref (st.suffixes <> []) in
  (* lines measured broken inside fits_expanded may overflow, but not the line it starts on *)
  let overflow_ok = ref false in
  let stack = ref next and rest = ref rest in
  let add_text w (c : cmd) =
    if !pind > 0 || !col = 0 then (col := !col + !pind; pind := 0);
    if !pspace then (col := !col + 1; pspace := false);
    col := !col + w;
    if !col > line_width && not (c.measure = All_lines_overflow && !overflow_ok) then raise (Fits false)
  in
  try
    while true do
      let c =
        match !stack with
        | c :: tl -> stack := tl; c
        | [] -> (match !rest with c :: tl -> rest := tl; c | [] -> raise (Fits true))
      in
      match c.doc with
      | Nil -> ()
      | Text (_, w) -> add_text w c
      | Multi s ->
        if must_be_flat then raise (Fits false);
        let first = match String.index_opt s '\n' with Some i -> String.sub s 0 i | None -> s in
        add_text (width first) c;
        if c.measure = First_line then raise (Fits true);
        let last = match String.rindex_opt s '\n' with Some i -> String.sub s (i + 1) (String.length s - i - 1) | None -> s in
        col := width last;
        if !col > line_width && c.measure <> All_lines_overflow then raise (Fits false)
      | Space -> pspace := true
      | Line l -> (
        match c.mode, l with
        | Flat, Soft -> ()
        | Flat, Soft_space -> pspace := true
        | Flat, (Hard | Empty) -> raise (Fits (not must_be_flat))
        | Break, _ ->
          if c.measure = First_line then raise (Fits true);
          overflow_ok := c.measure = All_lines_overflow;
          col := 0; pind := c.ind; pspace := false)
      | Concat l -> stack := List.map (fun d -> { c with doc = d }) l @ !stack
      | Indent d -> stack := { c with ind = c.ind + indent_width; doc = d } :: !stack
      | Group g ->
        if must_be_flat && g.expand then raise (Fits false);
        let mode = if g.expand then Break else c.mode in
        (match g.id with Some id -> Hashtbl.replace local_modes id mode | None -> ());
        stack := { c with mode; doc = g.body } :: !stack
      | If_break (id, brk, flat) ->
        let m = match id with Some id -> mode_of id | None -> c.mode in
        stack := { c with doc = (if m = Break then brk else flat) } :: !stack
      | Indent_if_break (id, d) ->
        let ind = if mode_of id = Break then c.ind + indent_width else c.ind in
        stack := { c with ind; doc = d } :: !stack
      | Suffix (_, w) -> has_suffix := true; if w > 0 then add_text w c
      | Suffix_boundary -> if !has_suffix then raise (Fits false)
      | Expand_parent -> if must_be_flat then raise (Fits false)
      | Best_fit (variants, _) ->
        let v = if c.mode = Flat then List.hd variants else List.nth variants (List.length variants - 1) in
        stack := { c with doc = v } :: !stack
      | Fits_expanded (cond, d) ->
        let met = c.mode = Flat && (match cond with Some id -> mode_of id = Flat | None -> true) in
        if met then stack := { c with mode = Break; measure = All_lines_overflow; doc = d } :: !stack
        else stack := { c with doc = d } :: !stack
    done;
    true
  with Fits b -> b

let print_doc (doc : t) =
  let st = { buf = Buffer.create 4096; col = 0; pending_indent = 0; pending_space = false; suffixes = [];
             modes = Hashtbl.create 64; measured = false } in
  let newline () =
    (* trailing spaces never reach the output: spaces are printed before text only *)
    Buffer.add_char st.buf '\n';
    st.col <- 0;
    st.pending_space <- false
  in
  let print_text s w =
    if st.col = 0 && st.pending_indent > 0 then Buffer.add_string st.buf (String.make st.pending_indent ' ');
    if st.col = 0 then st.col <- st.pending_indent;
    st.pending_indent <- 0;
    if st.pending_space then (Buffer.add_char st.buf ' '; st.col <- st.col + 1; st.pending_space <- false);
    Buffer.add_string st.buf s;
    st.col <- st.col + w
  in
  let stack = ref [ { ind = 0; mode = Break; measure = First_line; doc } ] in
  while !stack <> [] do
    let c = List.hd !stack in
    stack := List.tl !stack;
    match c.doc with
    | Nil -> ()
    | Text (s, w) -> print_text s w
    | Multi s ->
      let first, rest = match String.index_opt s '\n' with
        | Some i -> (String.sub s 0 i, String.sub s i (String.length s - i)) | None -> (s, "") in
      print_text first (width first);
      Buffer.add_string st.buf rest;
      (match String.rindex_opt rest '\n' with
       | Some i -> st.col <- width (String.sub rest (i + 1) (String.length rest - i - 1)); st.pending_indent <- 0
       | None -> ())
    | Space -> st.pending_space <- true
    | Line l -> (
      match c.mode, l with
      | Flat, Soft -> ()
      | Flat, Soft_space -> st.pending_space <- true
      | _ ->
        if st.suffixes <> [] then begin
          (* the trailing comments first, then this line break again *)
          stack := List.rev st.suffixes @ (c :: !stack);
          st.suffixes <- []
        end else begin
          if st.col > 0 then newline ();
          if l = Empty then newline ();
          st.pending_space <- false;
          st.pending_indent <- c.ind;
          st.measured <- false
        end)
    | Concat l -> stack := List.map (fun d -> { c with doc = d }) l @ !stack
    | Indent d -> stack := { c with ind = c.ind + indent_width; doc = d } :: !stack
    | Group g ->
      let mode =
        if g.expand then Break
        else if c.mode = Flat && st.measured then Flat
        else begin
          st.measured <- true;
          (match g.id with Some id -> Hashtbl.replace st.modes id Flat | None -> ());
          if fits st [ { c with mode = Flat; doc = g.body } ] !stack ~must_be_flat:false then Flat else Break
        end
      in
      (match g.id with Some id -> Hashtbl.replace st.modes id mode | None -> ());
      stack := { c with mode; doc = g.body } :: !stack
    | If_break (id, brk, flat) ->
      let m = match id with Some id -> (match Hashtbl.find_opt st.modes id with Some m -> m | None -> Flat) | None -> c.mode in
      stack := { c with doc = (if m = Break then brk else flat) } :: !stack
    | Indent_if_break (id, d) ->
      let m = match Hashtbl.find_opt st.modes id with Some m -> m | None -> Flat in
      stack := { c with ind = (if m = Break then c.ind + indent_width else c.ind); doc = d } :: !stack
    | Suffix (d, _) -> st.suffixes <- { c with doc = d } :: st.suffixes
    | Suffix_boundary ->
      if st.suffixes <> [] then stack := { c with mode = Break; doc = hard } :: !stack
    | Expand_parent -> ()
    | Best_fit (variants, measure) ->
      if c.mode = Flat && st.measured then stack := { c with doc = List.hd variants } :: !stack
      else begin
        st.measured <- true;
        let rec try_ = function
          | [ last ] -> { c with mode = Break; doc = last }
          | v :: more ->
            let probe = { c with mode = Flat; measure; doc = v } in
            if fits st [ probe ] !stack ~must_be_flat:false then { c with mode = Flat; doc = v } else try_ more
          | [] -> { c with doc = Nil }
        in
        stack := try_ variants :: !stack
      end
    | Fits_expanded (cond, d) ->
      (* measured broken as a whole: whether its groups fit is measured again *)
      let met = match cond with Some id -> Hashtbl.find_opt st.modes id <> Some Break | None -> true in
      if met then st.measured <- false;
      stack := { c with doc = d } :: !stack
  done;
  Buffer.contents st.buf

(* The document printed, every trailing comment flushed by a final line break. *)
let print doc = print_doc (Concat [ doc; hard ])
