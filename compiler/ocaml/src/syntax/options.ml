(* SPDX-License-Identifier: MIT *)
(* The compiler's options, in one table: the command line (Main.parse_opts), the comment `# snakehead: OPTION, ...` at
   a file's top (docs/design/source-options.md) and the project file's build(...) read their names and values here. *)

(* What an option is about, which says where the comment may have it: a module; what the program does; how it is
   built; its profile, chosen at each build; the machine, or what a command prints. *)
type scope = Of_module | Meaning | Build | Profile | Machine

type values =
  | Flag
  | One of string list
  | Several of string list  (** one or more of them with commas; read by who takes it (Kinds) *)
  | Text of string  (** anything: what it is, for a message *)
  | Flag_or of string  (** alone, or with a value after "=" *)

type t = {
  name : string;  (** as on the command line, without the dashes *)
  values : values;
  scope : scope;
  cpp : bool;  (** of a program compiled to C++ alone *)
  key : string option;  (** as build(...) in the project file has it *)
}

let flag ?(cpp = false) ?key scope name = { name; values = Flag; scope; cpp; key }
let valued ?(cpp = false) ?key scope name values = { name; values; scope; cpp; key }

(* What --hash-seed takes: a seed as the runtime's SNAKEHEAD_HASH_SEED, in digits alone *)
let hash_seed_of_text s =
  if s <> "" && String.length s <= 10 && String.for_all (fun c -> c >= '0' && c <= '9') s then
    let n = int_of_string ("0u" ^ s) in
    if n <= 0xFFFF_FFFF then Some n else None
  else None

let table =
  [ valued Of_module "dynamic" (Flag_or "the names of modules") ~key:"dynamic=True"; flag Of_module "pedantic" ~key:"pedantic=True"; flag Of_module "no-pedantic";
    valued Of_module "no-plugins" (Flag_or "the tags of the project's own checks") ]
  @ List.concat_map (fun (k : Diag.kind) ->
      [ valued Of_module (k.name ^ "-warnings") (One [ "error"; "warn"; "off" ]); flag Of_module ("no-" ^ k.name ^ "-warnings") ]) Diag.kinds
  @ [
    valued Meaning "int" (One [ "big"; "native"; "64"; "32" ]) ~key:"int=...";
    valued Meaning "open-exports" (Flag_or "the names of modules") ~key:"open_exports=True";
    flag Meaning "no-bigint" ~key:"int=\"native\"";
    valued Meaning "threads" (One [ "racy"; "atomic"; "always" ]) ~cpp:true;   (* (always: a test's) *)
    valued Build "gc" (One [ "mini"; "incremental"; "default" ]);
    valued Build "kind" (Several [ "native"; "bytecode"; "bundle"; "wasm" ]) ~key:"kind=...";
    valued Build "libs" (One [ "auto"; "system"; "static"; "source" ]) ~key:"libs=...";
    flag Build "static-cxx" ~cpp:true ~key:"static_cxx=True";
    flag Build "separate-methods" ~key:"separate_methods=True";
    flag Build "modules" ~cpp:true ~key:"modules=True";
    flag Build "no-modules" ~cpp:true;
    flag Build "no-eager-free" ~cpp:true;
    flag Build "assert-ranges" ~cpp:true;
    valued Build "hash-seed" (Text "a number, 0 to 4294967295") ~cpp:true ~key:"hash_seed=...";
    flag Build "host-threads" ~key:"host_threads=True";
    flag Build "host-shares" ~key:"host_shares=True";
    flag Build "host-enters" ~key:"host_enters=True";
    flag Profile "release" ~cpp:true ~key:"release=True";
    flag Profile "dev" ~cpp:true;
    valued Profile "size" (One [ "small"; "normal" ]) ~cpp:true ~key:"size=...";
    flag Profile "debug-checks" ~cpp:true;
    flag Profile "no-debug" ~cpp:true;
    valued Machine "project" (Text "a project file");
    valued Machine "plugin" (Text "a Python file") ~key:"checks=[...]";
    flag Machine "trust-plugins";
    valued Machine "cc" (Text "a C++ compiler");
    valued Machine "runtime" (Text "a directory");
    valued Machine "shvm" (Text "a VM");
    valued Machine "device" (Text "a command");
    valued Machine "cpu" (Text "a processor's name") ~cpp:true ~key:"cpu=...";
    flag Machine "pgo" ~cpp:true;
    valued Machine "native-bits" (One [ "32"; "64" ]);
    valued Machine "pack" (Several [ "file"; "appimage"; "app" ]) ~key:"pack=...";
    flag Machine "shipping" ~cpp:true;
    valued Machine "jobs" (Text "a number");
    valued Machine "record" (Text "a file");
    valued Machine "write-record" (Text "a file");
    valued Machine "certificates" (Text "a file");
    valued Machine "dump-cpp-tree" (Text "a file");
    valued Machine "uses" (Text "a file");
    valued Machine "no-opt" (Flag_or "the rewrites' names") ~key:"opt=...";
    flag Machine "explain" ~cpp:true;
    flag Machine "timings" ~cpp:true ]
  @ List.map (flag Machine) [ "run"; "module"; "for-tests"; "from-hir"; "analyse"; "typed"; "no-ast-compare"; "effects"; "escapes"; "checks"; "no-relations"; "relations"; "ranges";
                              "opts"; "values"; "show-inferred"; "emit-annotated"; "show-options" ]

let find name = List.find_opt (fun o -> o.name = name) table

(* "big, native, 64 or 32" *)
let rec either = function [] -> "" | [ x ] -> x | [ x; y ] -> x ^ " or " ^ y | x :: rest -> x ^ ", " ^ either rest
let choices o = match o.values with One vs | Several vs -> vs | Flag | Text _ | Flag_or _ -> []
let takes o = either (choices o)

(* What an option says, by what it is about: --no-bigint is --int native, and --dev is no --release. Two options of one
   subject and another answer contradict each other. *)
let says o value =
  let value = Option.value value ~default:"on" in
  match o.name with
  | "no-bigint" -> ("int", "native")
  | "no-pedantic" -> ("pedantic", "off")
  | "no-modules" -> ("modules", "off")
  | "no-plugins" -> ("plugins", "off")
  | "dev" -> ("release", "off")
  | n when o.scope = Of_module && String.starts_with ~prefix:"no-" n -> (String.sub n 3 (String.length n - 3), "off")
  | n -> (n, value)
let subject o = fst (says o None)

let shown name = function Some v -> name ^ "=" ^ v | None -> name

exception Wrong of string

(* The option at the head of a command's arguments, with its value and what is left: --NAME, --NAME=VALUE or
   --NAME VALUE. None: no option of the table. Wrong: one with a value that it does not take. *)
let of_arguments args =
  match args with
  | x :: rest when String.length x > 2 && String.starts_with ~prefix:"--" x ->
    let body = String.sub x 2 (String.length x - 2) in
    let name, value = match String.index_opt body '=' with
      | Some i -> (String.sub body 0 i, Some (String.sub body (i + 1) (String.length body - i - 1)))
      | None -> (body, None) in
    Option.bind (find name) (fun o ->
        let checked v rest = match o.values with
          | One vs when not (List.mem v vs) -> raise (Wrong (Printf.sprintf "--%s takes %s, not %s" name (takes o) v))
          | _ -> Some (o, Some v, rest) in
        match o.values, value, rest with
        | Flag, None, _ | Flag_or _, None, _ -> Some (o, None, rest)
        | Flag, Some _, _ -> None
        | _, Some v, _ -> checked v rest
        | _, None, v :: rest -> checked v rest
        | _, None, [] -> raise (Wrong (Printf.sprintf "--%s takes %s" name (match o.values with Text what | Flag_or what -> what | _ -> takes o))))
  | _ -> None

(* -- the comment at a file's top ------------------------------------------------------- *)

type word = { option : t; value : string option; loc : Ast.loc }

let marker = "# snakehead:"
let lines_read = 10   (* the lines of the file that may have it *)

(* How far two names are apart: the letters put in, left out or changed *)
let distance a b =
  let n = String.length b in
  let row = Array.init (n + 1) Fun.id in
  String.iteri (fun i c ->
      let above = ref row.(0) in
      row.(0) <- i + 1;
      for j = 1 to n do
        let was = row.(j) in
        row.(j) <- min (min (was + 1) (row.(j - 1) + 1)) (!above + if c = b.[j - 1] then 0 else 1);
        above := was
      done) a;
  row.(n)

let of_words (words : (Ast.loc * string) list) : word list =
  let error = Diag.error in
  (* a list's further values: kind=native, bytecode *)
  let rec read = function
    | [] -> []
    | (loc, w) :: rest ->
      let name, value = match String.index_opt w '=' with
        | Some i -> (String.trim (String.sub w 0 i), Some (String.trim (String.sub w (i + 1) (String.length w - i - 1))))
        | None -> (w, None) in
      if String.starts_with ~prefix:"-" name then begin
        let rec bare s = if String.starts_with ~prefix:"-" s then bare (String.sub s 1 (String.length s - 1)) else s in
        error loc "an option has no dashes in this comment: write %s" (bare w)
      end;
      if String.starts_with ~prefix:"ignore[" name then error loc "`# snakehead: %s` is about its own line: write it as a comment of its own" name;
      let first, more_text = match String.index_opt w ' ' with Some i -> (String.sub w 0 i, String.trim (String.sub w i (String.length w - i))) | None -> (w, "") in
      match find name with
      | None when String.contains w '#' -> error loc "a note cannot follow the options on their line: write it in a comment of its own"
      | None when more_text <> "" && value = None && (match find first with Some { values = One _ | Several _ | Text _; _ } -> true | _ -> false) ->
        error loc "an option's value stands after a =: write %s=%s" first more_text
      | None when more_text <> "" && find first <> None -> error loc "%s takes no value here, and options are parted by commas" first
      | None ->
        let near = List.sort compare (List.map (fun o -> (distance name o.name, o.name)) (List.filter (fun o -> o.scope <> Machine && o.scope <> Profile) table)) in
        error loc "there is no option %s%s" name (match near with (d, n) :: _ when d <= max 1 (String.length name / 3) -> ": did you mean " ^ n ^ "?" | _ -> "")
      | Some ({ scope = (Profile | Machine) as scope; _ } as o) ->
        error loc "%s is no option of the source, %s: give --%s on the command line%s" name
          (if scope = Profile then "as the same program is built both ways" else "but of the machine or of one command")
          name (match o.key with Some k -> Printf.sprintf ", or build(%s) in snakehead.build" k | None -> "")
      | Some o ->
        let more, rest = match o.values, value with
          | _, Some _ when o.name = "no-plugins" ->
            let rec go = function (_, w) :: rest when Diag.is_own_tag w && not (String.contains w '=') -> let more, rest = go rest in (w :: more, rest) | rest -> ([], rest) in
            go rest
          | Several vs, Some _ ->
            let rec go = function (_, w) :: rest when List.mem w vs -> let more, rest = go rest in (w :: more, rest) | rest -> ([], rest) in
            go rest
          | _ -> ([], rest) in
        let known = if name = "threads" then [ "racy"; "atomic" ] else choices o in
        (match o.values, value with
         | _, Some v when String.contains v '#' -> error loc "a note cannot follow the options on their line: write it in a comment of its own"
         | (Flag | Flag_or _), Some _ when name <> "no-plugins" -> error loc "%s takes no value here" name
         | Text what, None -> error loc "%s takes a value: %s=N, %s" name name what
         | (One _ | Several _), None -> error loc "%s takes a value: %s" name (either (List.map (fun v -> name ^ "=" ^ v) known))
         | Text what, Some v when name = "hash-seed" && hash_seed_of_text v = None -> error loc "%s takes %s, not %s" name what v
         | (One _ | Several _), Some v ->
           List.iter (fun v -> if not (List.mem v known) then error loc "%s takes %s, not %s" name (either known) v) (String.split_on_char ',' v)
         | _ -> ());
        { option = o; value = Option.map (fun v -> String.concat "," (v :: more)) value; loc } :: read rest in
  let read = read words in
  ignore (List.fold_left (fun before w ->
      let about, answer = says w.option w.value in
      (match List.find_opt (fun v -> let a, b = says v.option v.value in a = about && b <> answer) before with
       | Some v ->
         error w.loc "%s contradicts %s%s" (shown w.option.name w.value) (shown v.option.name v.value)
           (if v.loc.line = w.loc.line then "" else Printf.sprintf " of line %d" v.loc.line)
       | None -> ());
      w :: before) [] read);
  read

(* The words of a line's comment that starts at [col], each with its place; None: it is no such comment *)
let words_of ~line ~col text =
  let m = String.length marker and n = String.length text in
  if not (String.starts_with ~prefix:marker text) then None
  else
    let rec go from acc =
      let stop = match String.index_from_opt text from ',' with Some i -> i | None -> n in
      let a = ref from and b = ref stop in
      while !a < !b && (text.[!a] = ' ' || text.[!a] = '\t' || text.[!a] = '\r') do incr a done;
      while !b > !a && (text.[!b - 1] = ' ' || text.[!b - 1] = '\t' || text.[!b - 1] = '\r') do decr b done;
      let acc = if !a = !b then acc else ({ Ast.line; col = col + !a; end_line = line; end_col = col + !b }, String.sub text !a (!b - !a)) :: acc in
      if stop = n then List.rev acc else go (stop + 1) acc in
    match go m [] with
    | (_, w) :: _ when w = "ignore" || String.starts_with ~prefix:"ignore[" w -> None   (* (Ignores') *)
    | words -> Some words

(* The blanks at [i] of a text, one byte or a no-break space's two: how many bytes; 0: none *)
let blank text i =
  if i < String.length text && (text.[i] = ' ' || text.[i] = '\t') then 1
  else if i + 1 < String.length text && text.[i] = '\xc2' && text.[i + 1] = '\xa0' then 2 else 0

(* What a comment says after its #s, if that is the marker's word, whatever is around it: `# snakehead: x`,
   `##snakehead : x`, `# snakehead x`; with whether a colon follows *)
let speaks text =
  let rec skip i = if i < String.length text && text.[i] = '#' then skip (i + 1) else match blank text i with 0 -> i | n -> skip (i + n) in
  let rec blanks i = match blank text i with 0 -> i | n -> blanks (i + n) in
  let i = skip 0 and word = "snakehead" in
  let n = String.length word in
  if i + n > String.length text || String.sub text i n <> word then None
  else
    let j = blanks (i + n) in
    let colon = j < String.length text && text.[j] = ':' in
    if not colon && j = i + n && j < String.length text then None   (* (snakehead.build, snakehead's) *)
    else let k = blanks (if colon then j + 1 else j) in Some (colon, String.sub text k (String.length text - k))

(* The places of a source where a # has that word after it: in a comment, or a str that looks like one *)
let mentions src =
  let word = "snakehead" in
  let n = String.length word in
  let rec before i =   (* whether blanks and then a # stand before i *)
    i > 0 && match src.[i - 1] with
    | '#' -> true
    | ' ' | '\t' -> before (i - 1)
    | '\xa0' when i > 1 && src.[i - 2] = '\xc2' -> before (i - 2)
    | _ -> false in
  let rec go i acc = match String.index_from_opt src i 's' with
    | None -> List.rev acc
    | Some i when i + n <= String.length src && String.sub src i n = word -> go (i + n) (if before i then i :: acc else acc)
    | Some i -> go (i + 1) acc in
  go 0 []

let too_late = Printf.sprintf "this comes too late to count: the options stand among the first %d lines, before the first statement" lines_read
let not_alone = "this does not count: a comment with options stands on a line of its own"
let other_form = Printf.sprintf "this is not written as the compiler reads it, so it does nothing: write `%s OPTION`" marker
let no_option = Printf.sprintf "this names no option, so it does nothing: write `%s OPTION`" marker

(* The comments of the marker that count, and what to say of those that look like one and do not *)
let comments = Parse.once @@ fun src ->
  let plain = marker ^ " dynamic" in
  (* the comments and blank lines before anything else: what a file with the marker alone has there *)
  let rec top line from acc =
    if line > lines_read || from >= String.length src then (from, acc)
    else
      let stop = match String.index_from_opt src from '\n' with Some i -> i | None -> String.length src in
      let text = String.sub src from (stop - from) in
      let bare = String.trim text in
      if bare <> "" && bare.[0] <> '#' then (from, acc)
      else top (line + 1) (stop + 1) (if bare = plain then (line, String.index text '#') :: acc else acc) in
  match mentions src with
  | [] -> ([], [])
  | places ->
    let stop, marked = top 1 0 [] in
    if List.length places = List.length marked && List.for_all (fun i -> i < stop) places then
      (* (what most have: no need to read the file for it) *)
      (List.rev_map (fun (line, col) -> Option.get (words_of ~line ~col plain)) marked, [])
    else
      let tree, _, comments = Parse.module_with_trivia src in
      let statement = match tree.body with
        | { s = Ast.Expr { desc = Ast.Constant (Ast.Str _); _ }; _ } :: rest -> List.nth_opt rest 0
        | body -> List.nth_opt body 0 in
      let last = match statement with Some s -> min lines_read (s.sloc.line - 1) | None -> lines_read in
      let lines = Array.of_list (String.split_on_char '\n' src) in
      let found = List.filter_map (fun (c : Lexer.comment) ->
          let loc = Lexer.loc_of c.cs c.ce in
          let alone = String.trim (String.sub lines.(loc.line - 1) 0 (min loc.col (String.length lines.(loc.line - 1)))) = "" in
          let first_word s = List.hd (String.split_on_char ' ' (List.hd (String.split_on_char ',' s))) in
          match words_of ~line:loc.line ~col:loc.col c.ctext, speaks c.ctext with
          | Some [], _ -> Some (Error (loc, no_option))
          | Some ws, _ -> Some (if not alone then Error (loc, not_alone) else if loc.line > last then Error (loc, too_late) else Ok ws)
          (* (ignore's are Ignores') *)
          | None, Some (_, rest) when String.starts_with ~prefix:"ignore" rest && (match find (first_word rest) with None -> true | Some _ -> false) -> None
          | None, Some (true, _) -> Some (Error (loc, other_form))
          (* `# snakehead dynamic`, but not a sentence about the command *)
          | None, Some (false, rest) ->
            (match find (List.hd (String.split_on_char '=' (first_word rest))) with
             | Some o when o.scope <> Machine && o.scope <> Profile -> Some (Error (loc, other_form))
             | _ -> None)
          | None, None -> None) comments in
      (List.filter_map Result.to_option found, List.filter_map (function Error e -> Some e | Ok _ -> None) found)

(* The options that a file's top has *)
let in_source src = of_words (List.concat (fst (comments src)))

(* Whether it is dynamic code, by its top; an error there is said where the module is read (note) *)
let is_dynamic src =
  match fst (comments src) with
  | words -> List.exists (List.exists (fun (_, w) -> w = "dynamic")) words
  | exception Diag.Error _ -> false

(* What a word sets of the warnings, in a place's settings *)
let set_warnings (s : Diag.settings) o value =
  match says o value with
  | "pedantic", answer -> s.pedantic <- Some (answer = "on"); true
  | about, answer when o.scope = Of_module && String.ends_with ~suffix:"-warnings" about ->
    (match Diag.tag_named (String.sub about 0 (String.length about - 9)), Diag.mode_named answer with
     | Some tag, Some m -> s.modes <- (tag, m) :: List.remove_assoc tag s.modes; true
     | _ -> false)
  | _ -> false

(* Whether it is what the compiler does with no option *)
let is_default o value =
  match says o value with
  | ("int", "big") | ("threads", "atomic") | ("gc", "default") | ("kind", "native") | ("libs", "auto") | ("size", "normal") | (("modules" | "pedantic" | "release"), "off") -> true
  | about, answer when String.ends_with ~suffix:"-warnings" about ->
    (match Diag.tag_named (String.sub about 0 (String.length about - 9)) with
     | Some tag -> Diag.mode_name (Diag.kind_of tag).default = answer
     | None -> false)
  | _ -> false

(* The words of each module's top, by the file as errors name it *)
let modules : (string, word list) Hashtbl.t = Hashtbl.create 8

(* Whether the program is compiled as a word asks of what it does *)
let met o value =
  match says o value with
  | "int", v -> (match Int_mode.size_of_text v with
      | Some Int_mode.Big -> !Int_mode.bigint
      | Some Native -> not !Int_mode.bigint && !Int_mode.bits = !Int_mode.native_bits
      | Some (Bits n) -> not !Int_mode.bigint && !Int_mode.bits = n
      | None -> true)
  | "threads", v -> !Threads.racy = (v = "racy")
  | _ -> true
let compiled_with o = match subject o with
  | "int" -> if !Int_mode.bigint then "an int of any size" else Printf.sprintf "an int of %d bits" !Int_mode.bits
  | _ -> if !Threads.racy then "threads=racy" else "threads that keep each object whole"

(* The options of a module as it is read: the errors in them; its warnings' levels, for a module of the program's own; and
   of an imported one ([main] false) what it demands of the program. [file]: as errors name it. *)
let of_loaded = ref false   (* `snakehead vm --module` *)
let note ~file ~own ~main src =
  let words, others = comments src in
  if own then List.iter (fun (loc, why) -> Diag.remark ~file loc why) others;
  let words = of_words (List.concat words) in
  List.iter (fun w ->
      (match Hashtbl.find_opt Diag.own file with
       | Some s when own -> ignore (set_warnings s w.option w.value)
       | _ -> ());
      if w.option.scope = Meaning && not main && not (met w.option w.value) then
        let word = shown w.option.name w.value in
        if !of_loaded && subject w.option = "int" then
          Diag.error w.loc "a module that programs load has the int of the program that loads it, and its image is one for all of them: leave %s out" word;
        Diag.error w.loc "this module is written for %s, and the program is compiled with %s: write `%s %s` in its main file too, or give --%s"
          word (compiled_with w.option) marker word word) words;
  (* (of a module that is not the program's own, what it says of the warnings does not count) *)
  Hashtbl.replace modules file (List.filter (fun w -> own || subject w.option = "dynamic") words)
