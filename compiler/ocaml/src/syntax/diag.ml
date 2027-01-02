(* SPDX-License-Identifier: MIT *)
(* Located errors, shared by every pass. *)

exception Error of Ast.loc * string

(* How a message shows a name the compiler made for a thing of the program (a class's constant kept
   in a module variable: `C.NAMES`), by that name. Lifetime: the process. *)
let shown_names : (string, string) Hashtbl.t = Hashtbl.create 8

(* (a class of a module that is loaded while the program runs, and its functions: Loaded.derived) *)
let own_class = "_snk_own_"
let is_own_class cname = String.starts_with ~prefix:own_class (List.hd (List.rev (String.split_on_char '.' cname)))   (* (f.<locals>._snk_own_C) *)
let without_own_class msg =
  let k = String.length own_class and n = String.length msg in
  let b = Buffer.create n in
  let rec go i =
    if i < n then
      if msg.[i] = '_' && i + k <= n && String.sub msg i k = own_class then go (i + k) else (Buffer.add_char b msg.[i]; go (i + 1)) in
  go 0;
  Buffer.contents b

let show_names msg =
  let msg = if String.contains msg '_' then without_own_class msg else msg in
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

(* Whether what is said of errors and warnings has colours: --color, or where the standard error is a terminal (Main) *)
let painted = ref false
let severity s = if !painted then (if s = "error" then "\027[1;31m" else "\027[1;33m") ^ s ^ ":\027[0m" else s ^ ":"

(* A note of the command's own work, on the standard error ("note: ..."): not with --quiet *)
let silent = ref false
let notice text = if not !silent then prerr_endline text

(* How every user error prints: "WHERE: error: MESSAGE", WHERE the file, line and column
   (file:line:col), the file alone for an error of the whole file (a no_loc one), or "snakehead"
   for one of no file (a missing toolchain, a bad option). *)
let format ~file (loc : Ast.loc) msg =
  if loc = Ast.no_loc then Printf.sprintf "%s: %s %s" file (severity "error") msg else
  let loc = Ast.written loc in
  Printf.sprintf "%s:%d:%d: %s %s" file loc.line (loc.col + 1) (severity "error") msg

(* -- warnings: compiled code that differs from CPython, or that is likely broken --------- *)

(* The kinds of warnings, by the tag each is printed with. [Diff]: the compiled program certainly does
   what CPython would not (an int converted where a float is expected prints 2.0); [May_diff]: it may,
   depending on the run (a recursion's depth). [Raises]: code that raises whenever it runs, as it does in
   CPython (a read the order of initialisation shows always fails, D1). [Unused_ignore]: an ignore comment
   that silences nothing. [Untyped]: a name of dynamic code whose type inference leaves open (Untyped).
   [Unchecked_any]: an operation of dynamic code on an Any that nothing has narrowed (Unchecked).
   [Never_called]: a function without hints that nothing calls, so that it is not compiled (Infer, D7). Each prints as "WHERE: warning: HEADING: WHAT [NAME]", then a hint line that says
   what to write instead. *)
type tag = Diff | May_diff | Raises | Unused_ignore | Untyped | Unchecked_any | Never_called

(* Each tag on its own: printed, off, or an error that stops the build. *)
type mode = Warn | Off | As_error

(* [pedantic]: --pedantic makes it an error (docs/design/pedantic.md, 4.2) *)
type kind = { tag : tag; name : string; heading : string; default : mode; pedantic : bool }

let kinds = [
  { tag = Diff; name = "cpython-diff"; heading = "differs from CPython"; default = Warn; pedantic = false };
  { tag = May_diff; name = "cpython-may-diff"; heading = "may differ from CPython"; default = Warn; pedantic = false };
  { tag = Raises; name = "always-raises"; heading = "always raises"; default = Warn; pedantic = true };
  { tag = Unused_ignore; name = "unused-ignore"; heading = "unused ignore"; default = Off; pedantic = true };
  { tag = Untyped; name = "untyped"; heading = "no type found"; default = Off; pedantic = true };
  { tag = Unchecked_any; name = "unchecked-any"; heading = "unchecked Any"; default = Off; pedantic = true };
  { tag = Never_called; name = "never-called"; heading = "never called"; default = Warn; pedantic = false };
]

let kind_of tag = List.find (fun k -> k.tag = tag) kinds
let tag_name tag = (kind_of tag).name
let tag_named name = Option.map (fun k -> k.tag) (List.find_opt (fun k -> k.name = name) kinds)
let tag_names = List.map (fun k -> k.name) kinds

(* What the command line says, and what the project file does ([lints]). A tag's own
   mode wins over --pedantic, whichever is said where; of two that say the same thing, the command line's wins. *)
type settings = { mutable modes : (tag * mode) list; mutable pedantic : bool option }
let command = { modes = []; pedantic = None }
let project = { modes = []; pedantic = None }

(* A module of the program's own has a place of its own between the two ([own], by the file as errors name it: noted as
   the module is parsed). In any other, one of stdlib/ or of an installed package, a tag keeps its default: no option
   raises it there, as the code is not the program's to mend; one that turns it off does so there too. *)
let own : (string, settings) Hashtbl.t = Hashtbl.create 8

(* Whether one of [patterns] names the module [name]: a.b, or a.* for a and all below it *)
let names_module patterns name =
  List.exists (fun p ->
      if String.ends_with ~suffix:".*" p then
        let above = String.sub p 0 (String.length p - 2) in name = above || String.starts_with ~prefix:(above ^ ".") name
      else p = name) patterns

(* What the project file says of some modules alone, [[overrides]], by their patterns; and what holds of each module of [own] by
   them: between what its own comment says and what the project file says of all *)
let overrides : (string list * settings) list ref = ref []
let overridden : (string, settings) Hashtbl.t = Hashtbl.create 8
let override ~file ~name =
  match List.filter (fun (ms, _) -> names_module ms name) !overrides with
  | [] -> Hashtbl.remove overridden file
  | mine ->
    (* (the last that names it holds) *)
    let mine = List.rev_map snd mine in
    Hashtbl.replace overridden file { modes = List.concat_map (fun s -> s.modes) mine; pedantic = List.find_map (fun s -> s.pedantic) mine }
let of_file file = Option.to_list (Hashtbl.find_opt own file) @ Option.to_list (Hashtbl.find_opt overridden file)

let mode_by levels tag =
  match List.find_map (fun s -> List.assoc_opt tag s.modes) levels with
  | Some m -> m
  | None ->
    let k = kind_of tag in
    if k.pedantic && List.find_map (fun s -> s.pedantic) levels = Some true then As_error else k.default

(* The mode for the program: of what no module says otherwise *)
let mode_of tag = mode_by [ command; project ] tag

(* Whether --pedantic is said for a file *)
let is_pedantic file =
  List.find_map (fun s -> s.pedantic) ([ command ] @ of_file file @ [ project ]) = Some true

let mode_in file tag =
  match Hashtbl.find_opt own file with
  | Some _ -> mode_by ([ command ] @ of_file file @ [ project ]) tag
  | None when file = "" -> mode_of tag
  | None -> if mode_of tag = Off then Off else (kind_of tag).default

(* Whether any module of the program has the tag *)
let anywhere tag = mode_of tag <> Off || Hashtbl.fold (fun file _ found -> found || mode_in file tag <> Off) own false

let mode_named = function "error" -> Some As_error | "warn" -> Some Warn | "off" -> Some Off | _ -> None
let mode_name = function As_error -> "error" | Warn -> "warn" | Off -> "off"

(* No warning at all, whatever the project says (the tests' tools) *)
let quiet = ref false
let all_off () = quiet := true; command.modes <- List.map (fun k -> (k.tag, Off)) kinds

(* The texts of the warnings as they were printed, the last first: a build keeps them, and says them again when nothing has
   changed (Driver.Build) *)
let said_texts : string list ref = ref []

(* A warning of no tag, about a comment for the compiler: printed at once, once for a place *)
let remarked : (string * Ast.loc, unit) Hashtbl.t = Hashtbl.create 4
let remark ~file (loc : Ast.loc) text =
  if not (!quiet || Hashtbl.mem remarked (file, loc)) then begin
    Hashtbl.replace remarked (file, loc) ();
    let text = Printf.sprintf "%s:%d:%d: %s %s" file loc.line (loc.col + 1) (severity "warning") text in
    said_texts := text :: !said_texts;
    prerr_endline text
  end

(* [once]: a cause that does not depend on the site (math's ulps, the hash of a str), printed once
   per build, at its first site, with how many more sites it has; None: one warning per site. *)
type warning = { wfile : string; wloc : Ast.loc; wtag : tag; what : string; hint : string; once : string option }

(* The warnings of the program being checked; a new run of the checker starts them again. *)
let warnings : warning list ref = ref []
let reset_warnings () = warnings := []

(* [what] differs from CPython at [loc], of the file being checked; [hint] says what to write. *)
let warn ?once tag loc ~hint fmt =
  Printf.ksprintf (fun what ->
      if mode_in !file tag <> Off && not (Ast.in_second_form loc) then begin
        let w = { wfile = !file; wloc = loc; wtag = tag; what = show_names what; hint; once } in
        (* (each once: given) *)
        warnings := w :: !warnings
      end) fmt

(* `# snakehead: ignore[TAG, ...]` on a line silences the warnings of those tags there: one of these for each
   tag of each such comment, at the tag's place. By the file as errors name it; filled as each module is
   parsed (Ignores). [own]: in a module of the program's own; [within]: the lines of the header of the
   function or the class it is in, whose body is not checked where nothing reaches it. *)
type ignore_ = { itag : tag; at : Ast.loc; own : bool; within : (int * int) option }
let ignores : (string, ignore_ list) Hashtbl.t = Hashtbl.create 8

let ignores_at file tag (loc : Ast.loc) =
  List.filter (fun i -> i.itag = tag && i.at.line = loc.line) (Option.value (Hashtbl.find_opt ignores file) ~default:[])
let ignored_by (w : warning) = ignores_at w.wfile w.wtag w.wloc

let format_warning ~severity:kind (w : warning) =
  let where = if w.wloc = Ast.no_loc then w.wfile else Printf.sprintf "%s:%d:%d" w.wfile w.wloc.line (w.wloc.col + 1) in
  Printf.sprintf "%s: %s %s: %s [%s]\n  hint: %s" where (severity kind)
    (kind_of w.wtag).heading w.what (tag_name w.wtag) w.hint

(* What a tool shows of a warning, or None to leave it out: the REPL shows only the chunk's, at
   its own lines. *)
let warning_view : (warning -> warning option) ref = ref (fun w -> Some w)

(* A build of several kinds checks the program once for each: a warning printed for one is not
   printed for the next. The texts printed so far, when it is to be so. *)
let printed : (string, unit) Hashtbl.t option ref = ref None
let once_a_build () = printed := Some (Hashtbl.create 16)

(* The ignores of [judged], a file and one of its ignores, that silence none of [ws] and are of a tag that is
   not off (what an ignore of one that is off would silence is not known) *)
let unused_ignores judged ws =
  let find judged ws =
    let used = List.concat_map (fun w -> List.map (fun i -> (w.wfile, i)) (ignored_by w)) ws in
    List.filter_map (fun (file, i) ->
        if mode_in file Unused_ignore = Off || mode_in file i.itag = Off || List.mem (file, i) used then None
        else Some { wfile = file; wloc = i.at; wtag = Unused_ignore; once = None;
                    what = Printf.sprintf "no %s warning is given on this line" (tag_name i.itag);
                    hint = "take the tag out of the comment, or put the comment on the line that the warning names" }) judged in
  if not (anywhere Unused_ignore) then []
  else begin
    let own, others = List.partition (fun (_, i) -> i.itag = Unused_ignore) judged in
    let found = find others ws in
    (* (an ignore[unused-ignore] is judged by those, and not silenced by itself) *)
    List.filter (fun w -> ignored_by w = []) found @ find own found
  end

(* The warnings given, each once, the first given first *)
let given ~default =
  let seen = Hashtbl.create 64 in
  List.filter (fun w ->
      let key = (w.wfile, w.wloc, w.wtag, w.what, w.hint, w.once) in
      not (Hashtbl.mem seen key) && (Hashtbl.replace seen key (); true))
    (List.rev_map (fun w -> if w.wfile = "" then { w with wfile = default } else w) !warnings)

(* The same as they are to be shown: in the order of their places *)
let take_warnings ~judged ~default =
  let ws = List.rev (given ~default) in
  (* a copy's (Ast.copied) once, at the place in the file *)
  let ws = List.fold_left (fun acc w ->
      let at = { w with wloc = Ast.written w.wloc } in
      if at.wloc <> w.wloc && (List.mem at ws || List.mem at acc) then acc else at :: acc) [] ws |> List.rev in
  warnings := [];
  let ws = List.filter (fun w -> ignored_by w = []) ws @ unused_ignores judged ws in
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
  ws

(* What is printed of warnings, kept back while a program is compiled in a way that may be given up for another (held_back) *)
let back : string list option ref = ref None
let shown text = said_texts := text :: !said_texts; prerr_endline text
let say text = match !back with None -> shown text | Some l -> back := Some (text :: l)
(* [f ()]: its warnings are printed once it is done, or once it failed for good ([again]: an error for which another way is tried, which has its own) *)
let held_back ~again f =
  let outer = !back in   (* (one of a way that is itself kept back is said where that one is) *)
  back := Some [];
  let out () = let l = Option.value !back ~default:[] in back := outer; l in
  match f () with
  | r -> List.iter say (List.rev (out ())); r
  | exception e -> let l = out () in if not (again e) then List.iter say (List.rev l); raise e
(* What [f ()] gives, and its warnings only where [keep] says that it is not given up for another way *)
let said_if keep f =
  let before = !back in
  let r = f () in
  if before <> None && not (keep r) then back := before;
  r

let print_text text =
  match !printed with
  | Some seen when Hashtbl.mem seen text -> if !back = None then said_texts := text :: !said_texts
  | seen -> Option.iter (fun seen -> Hashtbl.replace seen text ()) seen; say text
let print_warning w = print_text (format_warning ~severity:"warning" w)

(* Whether the program is one that was loaded before (Front.load_program): what is to be said of it has been *)
let said = ref false
let already_said f =
  let warnings_before = !warnings in
  said := true;
  Fun.protect ~finally:(fun () -> said := false; warnings := warnings_before) f

(* [judged]: the ignores that silence nothing unless a warning says otherwise (unused_ignores) *)
(* The checked program's warnings, printed in the order of their files and places, after the
   last run of the checker; those of a tag made an error are printed as errors, the last of them
   raised. [default]: the file of a warning given while no file was set. *)
let flush_warnings ?(judged = []) ~default () =
  if !said then warnings := [] else
  let ws = take_warnings ~judged ~default in
  let errors = List.filter (fun w -> mode_in w.wfile w.wtag = As_error) ws in
  List.iter (fun w -> if mode_in w.wfile w.wtag = Warn then print_warning w) ws;
  match List.rev errors with
  | [] -> ()
  | first :: earlier ->
    List.iter (fun w -> say (format_warning ~severity:"error" w)) (List.rev earlier);
    file := first.wfile;
    let msg = format_warning ~severity:"error" first in
    (* as an Error: "WHERE: error: " is printed before the rest *)
    let prefix = (if first.wloc = Ast.no_loc then first.wfile else Printf.sprintf "%s:%d:%d" first.wfile first.wloc.line (first.wloc.col + 1)) ^ ": " ^ severity "error" ^ " " in
    raise (Error (first.wloc, String.sub msg (String.length prefix) (String.length msg - String.length prefix)))

(* The warnings [f] gives, shown before the error of a program that does not compile, which they may explain *)
let warn_before_error ~default f =
  let saved = !file in
  warnings := [];
  f ();
  if not !said then
  List.iter (fun w -> if mode_in w.wfile w.wtag = Warn then print_warning w else say (format_warning ~severity:"error" w))
    (take_warnings ~judged:[] ~default);
  file := saved

(* [f ()] without the warnings it gives: a probe whose code is not compiled. *)
let probing = ref false   (* (while it goes on: an error is the answer) *)
let quietly f =
  let saved = !warnings and was = !probing in
  probing := true;
  Fun.protect ~finally:(fun () -> warnings := saved; probing := was) f
