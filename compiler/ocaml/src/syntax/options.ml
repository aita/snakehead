(* SPDX-License-Identifier: MIT *)
(* The compiler's options, in one table: the command line (Main.parse_opts), the comment `# snakehead: OPTION, ...` at
   a file's top (docs/design/source-options.md) and the project file's [build] read their names and values here. *)

(* What an option is about, which says where the comment may have it: a module; what the program does; how it is
   built; its profile, chosen at each build; the machine, or what a command prints. *)
type scope = Of_module | Meaning | Build | Profile | Machine

type values =
  | Flag
  | Switch  (** alone, or =on, or =off, which takes back what another place says *)
  | One of string list
  | Several of string list  (** one or more of them with commas; read by who takes it (Kinds) *)
  | Text of string  (** anything: what it is, for a message *)
  | Flag_or of string  (** alone, or with a value after "=" *)

type t = {
  name : string;  (** as on the command line, without the dashes *)
  values : values;
  scope : scope;
  cpp : bool;  (** of a program compiled to C++ alone *)
  key : string option;  (** as [build] of the project file has it *)
  internal : bool;  (** for work on the compiler and its tests: the command line has it as -X NAME[=VALUE] *)
}

let flag ?(cpp = false) ?key scope name = { name; values = Flag; scope; cpp; key; internal = false }
let valued ?(cpp = false) ?key scope name values = { name; values; scope; cpp; key; internal = false }
let internal o = { o with internal = true }

(* What `check --report=` prints *)
let reports = [ "effects"; "ranges"; "values"; "rewrites"; "escapes"; "bounds"; "relations"; "types"; "options" ]

(* What --hash-seed takes: a seed as the runtime's SNAKEHEAD_HASH_SEED, in digits alone *)
let hash_seed_of_text s =
  if s <> "" && String.length s <= 10 && String.for_all (fun c -> c >= '0' && c <= '9') s then
    let n = int_of_string ("0u" ^ s) in
    if n <= 0xFFFF_FFFF then Some n else None
  else None

let table =
  [ valued Of_module "mode" (One (List.map fst Dialect.table)) ~key:"mode in [build]"; valued Of_module "pedantic" Switch ~key:"pedantic = true in [lints]" ]
  @ List.map (fun (k : Diag.kind) -> valued Of_module (k.name ^ "-warnings") (One [ "error"; "warn"; "off" ])) Diag.kinds
  @ [
    valued Meaning "int" (One [ "big"; "native"; "64"; "32" ]) ~key:"int in [build]";
    valued Meaning "threads" (One [ "racy"; "atomic" ]) ~cpp:true ~key:"threads = \"racy\" in [build]";
    internal (flag Meaning "threads-always" ~cpp:true);
    (* the form a program is built in (docs/design/build-kinds.md) *)
    flag Build "vm" ~key:"vm = true in [build]";
    flag Build "standalone" ~key:"standalone = true in [build]";
    valued Build "target" (One [ "wasm" ]) ~key:"target = \"wasm\" in [build]";
    valued Build "gc" (One [ "mini"; "incremental"; "generational"; "default" ]) ~key:"gc in [build]";
    valued Build "c-libs" (One [ "auto"; "system"; "static"; "source" ]) ~key:"c-libs in [build]";
    flag Build "static-cxx" ~cpp:true ~key:"static-cxx = true in [build]";
    flag Build "separate-methods" ~cpp:true ~key:"separate-methods = true in [profile.release]";
    valued Build "cxx-modules" Switch ~cpp:true ~key:"cxx-modules = true in [build]";
    valued Build "hash-seed" (Text "a number, 0 to 4294967295") ~cpp:true ~key:"hash-seed in [build]";
    internal (flag Build "no-eager-free" ~cpp:true);
    internal (flag Build "assert-ranges" ~cpp:true);
    internal (flag Build "host-threads" ~key:"threads = true in [host]");
    internal (flag Build "host-shares" ~key:"shares = true in [host]");
    internal (flag Build "host-enters" ~key:"enters = true in [host]");
    valued Profile "profile" (Text "a profile's name") ~cpp:true ~key:"profile in [build]";
    flag Profile "release" ~cpp:true ~key:"profile = \"release\" in [build]";
    flag Machine "native";
    flag Machine "lib";
    valued Machine "pack" (Several [ "file"; "appimage"; "app" ]) ~key:"pack in [build]";
    valued Machine "manifest-path" (Text "a project file");
    valued Machine "bin" (Text "a program that the project file names");
    valued Machine "config" (Text "a setting of the project file: KEY=VALUE, as in TOML");
    valued Machine "build-dir" (Text "a directory");
    valued Machine "cc" (Text "a C++ compiler") ~cpp:true;
    valued Machine "device" (Text "a command");
    flag Machine "pgo" ~cpp:true;
    flag Machine "bolt" ~cpp:true;
    valued Machine "pgo-generate" (Flag_or "a file");
    valued Machine "jobs" (Text "a number");
    flag Machine "verbose";
    flag Machine "quiet";
    valued Machine "color" (One [ "auto"; "always"; "never" ]);
    flag Machine "timings" ~cpp:true;
    valued Machine "report" (Several reports);
    valued Machine "against" (Text "a file") ]
  @ List.map (flag Machine) [ "objects"; "check"; "diff" ]
  @ List.map internal
    ([ valued Machine "runtime" (Text "a directory");
       valued Machine "native-bits" (One [ "32"; "64" ]);
       valued Machine "record" (Text "a file");
       valued Machine "write-record" (Text "a file");
       valued Machine "certificates" (Text "a file");
       valued Machine "dump-cpp-tree" (Text "a file");
       valued Machine "uses" (Text "a file");
       valued Machine "library-cpp" (Text "a kind of the library's C++");
       valued Machine "no-opt" (Flag_or "the rewrites' names") ~key:"opt in [build]" ]
     @ List.map (flag Machine) [ "for-tests"; "from-hir"; "analyse"; "host-glue"; "value-classes"; "ast-compare"; "no-ast-compare"; "no-relations"; "emit-annotated"; "unit" ])

(* What an option of before is called now, for the error that names it *)
let find name = List.find_opt (fun o -> o.name = name) table

(* "big, native, 64 or 32" *)
let rec either = function [] -> "" | [ x ] -> x | [ x; y ] -> x ^ " or " ^ y | x :: rest -> x ^ ", " ^ either rest
let choices o = match o.values with One vs | Several vs -> vs | Switch -> [ "on"; "off" ] | Flag | Text _ | Flag_or _ -> []
let takes o = either (choices o)
(* "mode takes python or snakehead, not x"; one of the modes to come is said to be that *)
let not_taken name known v =
  if name = "mode" && List.mem v Dialect.later then Printf.sprintf "mode=%s is not in this version yet: a module is written in %s" v known
  else Printf.sprintf "%s takes %s, not %s" name known v

(* What an option says, by what it is about: --native is no --vm, and --release is a --profile. Two options of one
   subject and another answer contradict each other. *)
let says o value =
  let value = Option.value value ~default:"on" in
  match o.name with
  | "native" -> ("vm", "off")
  | "release" -> ("profile", o.name)
  | n -> (n, value)
let subject o = fst (says o None)

let shown name = function Some v -> name ^ "=" ^ v | None -> name

(* What the project file alone says, and --config for once: options that the comment has too, and some that were options of the command
   line. How they are written after --config *)
let as_config name value =
  let text = Option.value value ~default:"" in
  let str v = "\"" ^ v ^ "\"" in
  let build v = Some (Printf.sprintf "build.%s=%s" name v) in
  match name with
  | "int" -> build (if text = "64" || text = "32" then text else str (if text = "" then "native" else text))
  | "threads" | "gc" | "c-libs" -> build (str text)
  | "hash-seed" -> build (if text = "" then "0" else text)
  | "static-cxx" -> build "true"
  | "cxx-modules" -> build (if text = "off" then "false" else "true")
  | "no-interrupt-checks" -> Some "build.interrupt-checks=false"
  | "size" -> Some ("profile.release.opt-level=" ^ if text = "normal" then "3" else str "s")
  | "cpu" -> Some ("profile.release.cpu=" ^ str (if text = "" then "native" else text))
  | "no-debug" -> Some ("profile.dev.debug=" ^ str "none")
  | "debug" -> Some ("profile.release.debug=" ^ str (if text = "" then "full" else text))
  | "debug-checks" -> Some "profile.release.debug-checks=true"
  | "separate-methods" -> Some "profile.release.separate-methods=true"
  | "each-file" | "continue-on-collection-errors" -> Some (Printf.sprintf "test.%s=true" name)
  | "shvm" -> Some ("vm.path=" ^ str (if text = "" then "PATH" else text))
  | _ when String.ends_with ~suffix:"-warnings" name && find name <> None ->
    Some (Printf.sprintf "lints.%s=%s" (String.sub name 0 (String.length name - 9)) (str (if text = "" then "warn" else text)))
  | _ -> None

(* [a="b"] for a shell *)
let quoted s = if String.contains s '"' then "'" ^ s ^ "'" else s

(* As the command line has it *)
let as_given o value = match as_config o.name value with
  | Some c -> "--config " ^ quoted c
  | None -> (if o.internal then "-X " else "--") ^ shown o.name value

(* Options that are gone, by the words that say the same now: as the comment has them *)
let renamed name value =
  let report = function
    | "effects" | "ranges" | "values" | "escapes" | "relations" as r -> Some r
    | "opts" -> Some "rewrites" | "checks" -> Some "bounds" | "show-inferred" -> Some "types" | "show-options" -> Some "options"
    | _ -> None in
  let tag = "-warnings" in
  match name, value with
  | "dynamic", _ -> Some "mode=python"
  | "typed", _ -> Some "mode=snakehead"
  | "no-debug", _ -> Some "debug=none"
  | "no-bigint", _ -> Some "int=native"
  | "no-pedantic", _ -> Some "pedantic=off"
  | "modules", _ -> Some "cxx-modules"
  | "no-modules", _ -> Some "cxx-modules=off"
  | "libs", Some v -> Some ("c-libs=" ^ v)
  | "libs", None -> Some "c-libs"
  | "shipping", _ -> Some "no-interrupt-checks"
  | "dev", _ -> Some "profile=dev"
  | "project", _ -> Some (shown "manifest-path" value)
  | "explain", _ -> Some "verbose"
  | "kind", Some "bytecode" -> Some "vm"
  | "kind", Some "bundle" -> Some "vm, standalone"
  | "kind", Some "wasm" -> Some "target=wasm"
  | "kind", Some "native" -> Some "native"
  | "kind", _ -> Some "vm"
  | _ when String.starts_with ~prefix:"no-" name && String.ends_with ~suffix:tag name -> Some (String.sub name 3 (String.length name - 3) ^ "=off")
  | _ -> Option.map (fun r -> "report=" ^ r) (report name)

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

(* ": did you mean NAME?", where one of the names is near *)
let near name names =
  match List.sort compare (List.map (fun n -> (distance name n, n)) names) with
  | (d, n) :: _ when d <= max 1 ((String.length name + 1) / 3) -> ": did you mean " ^ n ^ "?"
  | _ -> ""

exception Wrong of string

let split_word w = match String.index_opt w '=' with
  | Some i -> (String.sub w 0 i, Some (String.sub w (i + 1) (String.length w - i - 1)))
  | None -> (w, None)

(* The option at the head of a command's arguments, with its value and what is left: --NAME, --NAME=VALUE or
   --NAME VALUE; of an internal one -X NAME or -X NAME=VALUE. None: the head is no option. Wrong: one that there is not,
   or with a value that it does not take. *)
let of_arguments args =
  let read ~internal word rest =
    let name, value = split_word word in
    let dashes n = if internal then "-X " ^ n else "--" ^ n in
    (* (one that is in the project file alone; its value may be the next word) *)
    let moved now = Printf.sprintf "there is no option %s: it is a setting of the project file (docs/options.md), for once --config %s" (dashes name) (quoted now) in
    let setting = function
      | n, None when n <> "cxx-modules" ->
        as_config n (match rest with v :: _ when not (String.starts_with ~prefix:"-" v) -> Some v | _ -> None)
      | n, v -> as_config n v in
    match find name with
    | _ when not internal && setting (name, value) <> None -> raise (Wrong (moved (Option.get (setting (name, value)))))
    | None when not internal && name = "runtime" -> raise (Wrong "--runtime is written -X runtime=DIR: it is for work on the compiler")
    | None ->
      raise (Wrong (match (if internal then None else renamed name value) with
          | Some now ->
            let gone = Printf.sprintf "there is no option %s any more: write " (dashes name) in
            let words = List.map String.trim (String.split_on_char ',' now) in
            gone ^ String.concat " " (List.map (fun w ->
                let n, v = split_word w in match as_config n v with Some c -> "--config " ^ quoted c | None -> "--" ^ w) words)
          | None ->
            Printf.sprintf "there is no option %s%s" (dashes name)
              (near (dashes name) (List.filter_map (fun o -> if o.internal = internal then Some (dashes o.name) else None) table))))
    | Some o when o.internal && not internal -> raise (Wrong (Printf.sprintf "--%s is written -X %s: it is for work on the compiler" name (shown name value)))
    | Some o when internal && not o.internal -> raise (Wrong (Printf.sprintf "-X %s is written --%s" name (shown name value)))
    | Some o ->
      let bad v = raise (Wrong (if name = "mode" && List.mem v Dialect.later then not_taken name (takes o) v else Printf.sprintf "%s takes %s, not %s" (dashes name) (takes o) v)) in
      let checked v rest = match o.values with
        | One _ | Switch when not (List.mem v (choices o)) -> bad v
        | _ -> (o, Some v, rest) in
      (match o.values, value with
       | (Flag | Flag_or _ | Switch), None -> (o, None, rest)
       | Flag, Some _ -> raise (Wrong (dashes name ^ " takes no value"))
       | _, Some v -> checked v rest
       | _, None ->
         match rest with
         | v :: rest when not internal -> checked v rest
         | _ -> raise (Wrong (Printf.sprintf "%s takes %s" (dashes name) (match o.values with Text what -> what | _ -> takes o)))) in
  match args with
  | "-X" :: w :: rest -> Some (read ~internal:true w rest)
  | [ "-X" ] -> raise (Wrong "-X takes an option for work on the compiler: snakehead --help internal")
  | x :: rest when String.length x > 2 && String.starts_with ~prefix:"--" x -> Some (read ~internal:false (String.sub x 2 (String.length x - 2)) rest)
  | _ -> None

(* -- the comment at a file's top ------------------------------------------------------- *)

type word = { option : t; value : string option; loc : Ast.loc }

let marker = "# snakehead:"
let lines_read = 10   (* the lines of the file that may have it *)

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
        (match if List.mem name [ "dev"; "project"; "explain" ] then None else renamed name value with
         | Some "native" -> error loc "there is no option kind any more: leave it out, the program is compiled to C++ without it"
         | Some now when name <> "shipping" && not (String.starts_with ~prefix:"report=" now) -> error loc "there is no option %s any more: write %s" name now
         | _ when as_config name value <> None ->
           error loc "%s is no option of the source, but of the project file: give --config %s, or write it in snakehead.toml" name (quoted (Option.get (as_config name value)))
         | _ when List.mem name [ "dev"; "project"; "explain" ] -> error loc "%s is no option of the source, but of the command line" name
         | _ -> error loc "there is no option %s%s" name (near name (List.filter_map (fun o -> if o.scope <> Machine && o.scope <> Profile then Some o.name else None) table)))
      | Some ({ scope = (Profile | Machine) as scope; _ } as o) ->
        error loc "%s is no option of the source, %s: give %s on the command line%s" name
          (if scope = Profile then "as the same program is built both ways" else "but of the machine or of one command")
          (as_given o None) (match o.key with Some k -> Printf.sprintf ", or write %s of snakehead.toml" k | None -> "")
      | Some o ->
        let more, rest = match o.values, value with
          | Several vs, Some _ ->
            let rec go = function (_, w) :: rest when List.mem w vs -> let more, rest = go rest in (w :: more, rest) | rest -> ([], rest) in
            go rest
          | _ -> ([], rest) in
        let known = choices o in
        (match o.values, value with
         | _, Some v when String.contains v '#' -> error loc "a note cannot follow the options on their line: write it in a comment of its own"
         | (Flag | Flag_or _), Some _ -> error loc "%s takes no value here" name
         | Text what, None -> error loc "%s takes a value: %s=N, %s" name name what
         | (One _ | Several _), None -> error loc "%s takes a value: %s" name (either (List.map (fun v -> name ^ "=" ^ v) known))
         | Text what, Some v when name = "hash-seed" && hash_seed_of_text v = None -> error loc "%s takes %s, not %s" name what v
         | (One _ | Several _), Some v ->
           List.iter (fun v -> if not (List.mem v known) then error loc "%s" (not_taken name (either known) v)) (String.split_on_char ',' v)
         | Switch, Some v when not (List.mem v known) -> error loc "%s takes %s, not %s" name (either known) v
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
    if not colon && j = i + n && j < String.length text then None   (* (snakehead.toml, snakehead's) *)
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
  let plain = marker ^ " mode=python" in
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

(* What its top says that it is written in, if anything; an error there is said where the module is read (note) *)
let dialect_at src =
  match fst (comments src) with
  | words -> List.find_map (List.find_map (fun (at, w) -> match String.split_on_char '=' w with
      | [ n; v ] when String.trim n = "mode" -> Option.map (fun d -> (at, d)) (Dialect.of_name (String.trim v))
      | _ -> None)) words
  | exception Diag.Error _ -> None
let dialect src = Option.map snd (dialect_at src)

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
  | ("mode", "snakehead") | ("int", "big") | ("threads", "atomic") | ("gc", "default") | ("c-libs", "auto") | (("cxx-modules" | "pedantic" | "vm"), "off") | ("profile", "dev") -> true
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
let of_loaded = ref false   (* `snakehead build --lib --vm` *)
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
        Diag.error w.loc "this module is written for %s, and the program is compiled with %s: write `%s %s` in its main file too, or give %s"
          word (compiled_with w.option) marker word (as_given w.option w.value)) words;
  (* (of a module that is not the program's own, what it says of the warnings does not count) *)
  Hashtbl.replace modules file (List.filter (fun w -> own || subject w.option = "mode") words)
