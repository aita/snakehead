(* SPDX-License-Identifier: MIT *)
(* Located errors, shared by every pass. *)

exception Error of Ast.loc * string

(* How a message shows a name the compiler made for a thing of the program (a class's constant kept
   in a module variable: `C.NAMES`), by that name. Lifetime: the process. *)
let shown_names : (string, string) Hashtbl.t = Hashtbl.create 8

let show_names msg =
  if Hashtbl.length shown_names = 0 || not (String.contains msg '$') then msg
  else begin
    let b = Buffer.create (String.length msg) and n = String.length msg in
    let ident c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || Char.code c >= 128 in
    let rec go i =
      if i < n then
        if msg.[i] <> '$' then (Buffer.add_char b msg.[i]; go (i + 1))
        else begin
          let j = ref (i + 1) in
          (* (a "$" within: Made) *)
          while !j < n && (ident msg.[!j] || (msg.[!j] = '$' && !j + 1 < n && ident msg.[!j + 1])) do incr j done;
          let name = String.sub msg i (!j - i) in
          Buffer.add_string b (Option.value (Hashtbl.find_opt shown_names name) ~default:name);
          go !j
        end in
    go 0;
    Buffer.contents b
  end

(* What a message says of the compiler's own names in the user's words (Cdata_check: a cdata's class) *)
let reword : (string -> string) ref = ref Fun.id

let error loc fmt = Printf.ksprintf (fun msg -> raise (Error (loc, !reword (show_names msg)))) fmt

(* The file errors are in, when the program has several (set as each module is checked,
   analysed and lowered); empty: the file the command was given. *)
let file = ref ""

(* How every user error prints: "WHERE: error: MESSAGE", WHERE the file, line and column
   (file:line:col), the file alone for an error of the whole file (a no_loc one), or "snakehead"
   for one of no file (a missing toolchain, a bad option). *)
let format ~file (loc : Ast.loc) msg =
  if loc = Ast.no_loc then Printf.sprintf "%s: error: %s" file msg else
  let loc = Ast.written loc in
  Printf.sprintf "%s:%d:%d: error: %s" file loc.line (loc.col + 1) msg

(* -- warnings: compiled code that differs from CPython, or that always raises ---------- *)

(* Where the compiled program does what CPython would not: [Diff], it certainly differs (an int
   converted where a float is expected prints 2.0); [May_diff], it may, depending on the run (a
   recursion's depth). Each prints as "WHERE: warning: differs from CPython: WHAT [cpython-diff]"
   or "WHERE: warning: may differ from CPython: WHAT [cpython-may-diff]", then a hint line that
   says how to write it so that it matches. [Raises]: code that raises whenever it runs, as it
   does in CPython (a read the order of initialisation shows always fails, D1): "WHERE: warning: always raises: WHAT [always-raises]". *)
type tag = Diff | May_diff | Raises

let tag_name = function Diff -> "cpython-diff" | May_diff -> "cpython-may-diff" | Raises -> "always-raises"

(* Each tag on its own: printed (the default), off, or an error that stops the build. *)
type mode = Warn | Off | As_error

let diff_mode = ref Warn
let may_diff_mode = ref Warn
let raises_mode = ref Warn
let mode_of = function Diff -> !diff_mode | May_diff -> !may_diff_mode | Raises -> !raises_mode

(* A command-line option of the warnings, set: --no-cpython-diff-warnings,
   --cpython-diff-warnings=error|warn|off, the same for cpython-may-diff and always-raises.
   false: not one. *)
let warning_option arg =
  let set tag m = (match tag with Diff -> diff_mode := m | May_diff -> may_diff_mode := m | Raises -> raises_mode := m); true in
  let value = function "error" -> Some As_error | "warn" -> Some Warn | "off" -> Some Off | _ -> None in
  let prefixed p = String.length arg > String.length p && String.sub arg 0 (String.length p) = p in
  let rest p = String.sub arg (String.length p) (String.length arg - String.length p) in
  List.exists (fun tag ->
      let n = tag_name tag in
      if arg = "--no-" ^ n ^ "-warnings" then set tag Off
      else if prefixed ("--" ^ n ^ "-warnings=") then
        match value (rest ("--" ^ n ^ "-warnings=")) with
        | Some m -> set tag m
        | None -> prerr_endline ("snakehead: error: " ^ arg ^ ": expected error, warn or off"); exit 2
      else false) [ Diff; May_diff; Raises ]

(* [once]: a cause that does not depend on the site (math's ulps, the hash of a str), printed once
   per build, at its first site, with how many more sites it has; None: one warning per site. *)
type warning = { wfile : string; wloc : Ast.loc; wtag : tag; what : string; hint : string; once : string option }

(* The warnings of the program being checked; a new run of the checker starts them again. *)
let warnings : warning list ref = ref []
let reset_warnings () = warnings := []

(* [what] differs from CPython at [loc], of the file being checked; [hint] says what to write. *)
let warn ?once tag loc ~hint fmt =
  Printf.ksprintf (fun what ->
      if mode_of tag <> Off && not (Ast.in_loop_copy loc) then begin
        let w = { wfile = !file; wloc = loc; wtag = tag; what = show_names what; hint; once } in
        if not (List.mem w !warnings) then warnings := w :: !warnings
      end) fmt

(* `# snakehead: ignore[TAG, ...]` on a line silences the warnings of those tags there. *)
let ignored_on =
  let lines = Hashtbl.create 4 in
  fun (w : warning) ->
    let text =
      match Hashtbl.find_opt lines w.wfile with
      | Some t -> t
      | None ->
        let t = try In_channel.with_open_bin w.wfile In_channel.input_all |> String.split_on_char '\n' |> Array.of_list
          with Sys_error _ -> [||] in
        Hashtbl.replace lines w.wfile t; t in
    w.wloc.line >= 1 && w.wloc.line <= Array.length text &&
    let line = text.(w.wloc.line - 1) in
    let marker = "# snakehead: ignore[" in
    let rec find i =
      if i + String.length marker > String.length line then false
      else if String.sub line i (String.length marker) = marker then
        match String.index_from_opt line i ']' with
        | Some j ->
          let start = i + String.length marker in
          List.mem (tag_name w.wtag) (List.map String.trim (String.split_on_char ',' (String.sub line start (j - start))))
          || find (i + 1)
        | None -> false
      else find (i + 1) in
    find 0

let format_warning ~severity (w : warning) =
  let where = if w.wloc = Ast.no_loc then w.wfile else Printf.sprintf "%s:%d:%d" w.wfile w.wloc.line (w.wloc.col + 1) in
  Printf.sprintf "%s: %s: %s: %s [%s]\n  hint: %s" where severity
    (match w.wtag with Diff -> "differs from CPython" | May_diff -> "may differ from CPython" | Raises -> "always raises")
    w.what (tag_name w.wtag) w.hint

(* The checked program's warnings, printed in the order of their files and places, after the
   last run of the checker; those of a tag made an error are printed as errors, the last of them
   raised. [default]: the file of a warning given while no file was set. *)
(* What a tool shows of a warning, or None to leave it out: the REPL shows only the chunk's, at
   its own lines. *)
let warning_view : (warning -> warning option) ref = ref (fun w -> Some w)

(* Whether the last flush had a warning to show: such a build is not left out as unchanged (Driver.Build),
   so that its warnings are printed again. *)
let warned = ref false

(* A build of several kinds checks the program once for each: a warning printed for one is not
   printed for the next. The texts printed so far, when it is to be so. *)
let printed : (string, unit) Hashtbl.t option ref = ref None
let once_a_build () = printed := Some (Hashtbl.create 16)

let flush_warnings ~default =
  let ws = List.map (fun w -> if w.wfile = "" then { w with wfile = default } else w) !warnings in
  (* a copy's (Ast.copied) once, at the place in the file *)
  let ws = List.fold_left (fun acc w ->
      let at = { w with wloc = Ast.written w.wloc } in
      if at.wloc <> w.wloc && (List.mem at ws || List.mem at acc) then acc else at :: acc) [] ws |> List.rev in
  warnings := [];
  let ws = List.filter (fun w -> not (ignored_on w)) ws in
  let ws = List.filter_map (fun w -> !warning_view w) ws in
  let ws = List.sort (fun a b -> compare (a.wfile, a.wloc.line, a.wloc.col, a.what) (b.wfile, b.wloc.line, b.wloc.col, b.what)) ws in
  (* one warning per cause that does not depend on the site: its first, with the count of the rest *)
  let ws = List.filter_map (fun w ->
      match w.once with
      | None -> Some w
      | Some key ->
        match List.filter (fun v -> v.once = Some key) ws with
        | first :: rest when first == w ->
          if rest = [] then Some w
          else Some { w with what = Printf.sprintf "%s (and %d more site%s)" w.what (List.length rest) (if List.length rest = 1 then "" else "s") }
        | _ -> None) ws in
  warned := ws <> [];
  let errors = List.filter (fun w -> mode_of w.wtag = As_error) ws in
  let print text = match !printed with
    | Some seen when Hashtbl.mem seen text -> ()
    | seen -> Option.iter (fun seen -> Hashtbl.replace seen text ()) seen; prerr_endline text in
  List.iter (fun w -> if mode_of w.wtag = Warn then print (format_warning ~severity:"warning" w)) ws;
  match List.rev errors with
  | [] -> ()
  | first :: earlier ->
    List.iter (fun w -> prerr_endline (format_warning ~severity:"error" w)) (List.rev earlier);
    file := first.wfile;
    let msg = format_warning ~severity:"error" first in
    (* as an Error: "WHERE: error: " is printed before the rest *)
    let prefix = (if first.wloc = Ast.no_loc then first.wfile else Printf.sprintf "%s:%d:%d" first.wfile first.wloc.line (first.wloc.col + 1)) ^ ": error: " in
    raise (Error (first.wloc, String.sub msg (String.length prefix) (String.length msg - String.length prefix)))

(* [f ()] without the warnings it gives: a probe whose code is not compiled. *)
let quietly f =
  let saved = !warnings in
  Fun.protect ~finally:(fun () -> warnings := saved) f
