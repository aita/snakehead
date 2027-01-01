(* SPDX-License-Identifier: MIT *)
(* The Snakehead command (specification 7.6). What the commands are and which options each takes: Commands; the forms
   that a program is built in: Kinds. *)

module Unix = Host_unix

type opts = {
  mutable bin : string option;  (** --bin *)
  mutable files : string list;  (** the words that are no options *)
  mutable args : string list;  (** what follows -- *)
  mutable out : string option;  (** -o *)
  mutable build_dir : string option;  (** --build-dir *)
  mutable cc : string;
  mutable vm : bool option;  (** --vm, --native *)
  mutable standalone : bool;  (** --standalone *)
  mutable target : string option;  (** --target *)
  mutable lib : bool;  (** --lib: a module for importlib.import_module *)
  mutable pack : string option;  (** --pack *)
  mutable gc : string option;  (** --gc: mini or incremental (default: None, or the default one asked for by name) *)
  mutable shvm : string option;  (** --shvm *)
  mutable cpp_options : string list;  (** the options given that only a program compiled to C++ has *)
  mutable runtime : string option;
  mutable debug : string option;  (** --debug=full|lines|none; None: the project file's, else the toolchain's own choice *)
  mutable debug_checks : bool;  (** --debug-checks: the runtime's debug checks in the release profile too *)
  mutable profile : string option;  (** --profile, --release, --dev *)
  mutable configured : (Syntax.Options.t * string option) list;  (** what --config says, as options *)
  mutable cpu : string option;  (** --cpu *)
  mutable pgo : bool;  (** --pgo *)
  mutable bolt : bool;  (** --bolt, which is --pgo too *)
  mutable pgo_generate : string option option;  (** --pgo-generate, and the path that run gives it *)
  mutable small : bool option;  (** --size=small, --size=normal *)
  mutable separate_methods : bool;  (** --separate-methods, or the project's separate-methods = true in [profile.release] *)
  mutable static_cxx : bool;  (** --static-cxx, or the project's static-cxx = true in [build] *)
  mutable shipping : bool;  (** --no-interrupt-checks *)
  mutable ast_compare : bool;  (** -X ast-compare *)
  mutable reports : string list;  (** check --report *)
  mutable value_classes : bool;  (** emit cpp -X value-classes *)
  mutable no_opt : string option;  (** -X no-opt (""), -X no-opt=NAMES *)
  mutable project : string option;
  mutable explain : bool;
  mutable modules : bool option;  (** --cxx-modules; the project's cxx-modules in [build] otherwise *)
  mutable emit_annotated : bool;
  mutable write_record : string option;
  mutable jobs : int option;
  mutable for_tests : bool;  (** the library is a test file (Tests.rewrite) *)
  mutable against : string option;  (** build --lib --vm --against PATH: what the program gives (Given_out) *)
  mutable uses : string option;  (** build --vm -X uses=PATH *)
  mutable host_glue : bool;  (** build --vm -X host-glue *)
  mutable device : string option;  (** repl --device CMD *)
  mutable objects : bool;  (** prebuild --objects *)
  mutable library_cpp : string option;  (** prebuild -X library-cpp=KIND *)
  mutable unit : bool;  (** prebuild -X unit *)
  mutable typed_repl : bool;  (** repl --typed *)
  mutable libs : string option;  (** --c-libs=...; the project's c-libs in [build] otherwise *)
  mutable int_size : Syntax.Int_mode.size option;  (** --int; the project's int in [build] otherwise *)
  mutable threads : bool;  (** whether --threads or the comment says how threads are compiled *)
  mutable open_exports : Semantic.Project.modules option;  (** --open-exports; the project's open in [exports] otherwise *)
  mutable dynamic : Semantic.Project.modules option;  (** --dynamic; the project's dynamic in [build] otherwise *)
  mutable from_hir : bool;  (** -X from-hir *)
  mutable analyse : bool;  (** emit hir -X from-hir -X analyse *)
  mutable check : bool;  (** fmt, annotate, stubgen --check *)
  mutable diff : bool;  (** fmt, annotate --diff *)
  mutable each_file : bool;  (** test --each-file *)
  mutable tests : Driver.Tests.options;  (** test's options that are pytest's *)
  mutable given : (Syntax.Options.t * string option) list;  (** the command line's, as written *)
  mutable from_comment : Syntax.Options.word list;  (** the program's options that the main file's comment gave *)
}

(* A command line that is wrong: what is wrong with it, and where to read on *)
let wrong ?cmd why =
  prerr_endline ("snakehead" ^ (match cmd with Some c -> " " ^ c | None -> "") ^ ": " ^ why);
  prerr_endline ("  hint: snakehead " ^ (match cmd with Some c -> c ^ " " | None -> "") ^ "--help");
  exit 2

let jobs_count n =
  match int_of_string_opt n with
  | Some k when k > 0 -> k
  | _ -> raise (Syntax.Options.Wrong ("--jobs takes a number of jobs, not " ^ n))

(* --dynamic, --dynamic=NAME[,NAME] *)
let modules_option name = function
  | None -> Some Semantic.Project.Every
  | Some names ->
    match Semantic.Project.dynamic_named names with
    | Named [] -> raise (Syntax.Options.Wrong (Printf.sprintf "%s= takes the names of modules: %s=NAME[,NAME]" name name))
    | d -> Some d

(* What an option of the table does, given on the command line or, one that is not of a machine, in the main file's comment *)
let rec take ?(comment = false) o (option : Syntax.Options.t) value =
  let text = Option.value value ~default:"" in
  let on = value <> Some "off" in
  (* (how C++ is built is the comment's to say in a program that has an image too) *)
  if option.cpp && not (comment && option.scope <> Syntax.Options.Of_module) then o.cpp_options <- o.cpp_options @ [ Syntax.Options.as_given option value ];
  match option.name with
  | "project" -> o.project <- value
  | "bin" -> o.bin <- value
  | "config" ->
    let given = try Semantic.Project.add_config text with Failure why -> raise (Syntax.Options.Wrong why) in
    (* (what the comment may say too is said here, over it: the project alone would not be) *)
    o.configured <- o.configured @ given;
    List.iter (fun (g, v) -> take ~comment:true o g v) given
  | "build-dir" -> o.build_dir <- value
  | "cc" -> o.cc <- text
  | "vm" -> o.vm <- Some true
  | "native" -> o.vm <- Some false
  | "standalone" -> o.standalone <- true
  | "target" -> o.target <- value
  | "lib" -> o.lib <- true
  | "pack" -> o.pack <- value
  | "shvm" -> o.shvm <- value
  | "runtime" -> o.runtime <- value
  | "debug" -> o.debug <- value
  | "debug-checks" -> o.debug_checks <- true
  | "dump-cpp-tree" -> Driver.Tree_dump.path := value
  | "for-tests" -> o.for_tests <- true
  | "uses" -> o.uses <- value
  | "against" -> o.against <- value
  | "objects" -> o.objects <- true
  | "library-cpp" -> o.library_cpp <- value
  | "unit" -> o.unit <- true
  | "host-glue" -> o.host_glue <- true
  | "device" -> o.device <- value
  | "from-hir" -> o.from_hir <- true
  | "analyse" -> o.analyse <- true
  | "typed" -> o.typed_repl <- true
  | "int" -> o.int_size <- Syntax.Int_mode.size_of_text text
  | "native-bits" -> Syntax.Int_mode.native_bits := int_of_string text
  | "dynamic" -> o.dynamic <- modules_option "--dynamic" value
  | "open-exports" -> o.open_exports <- modules_option "--open-exports" value
  | "threads" -> o.threads <- true; if text = "always" then Syntax.Threads.always := true else Syntax.Threads.racy := text = "racy"   (* (always: a test's) *)
  | "assert-ranges" -> Syntax.Int_mode.assert_ranges := true
  | "hash-seed" ->
    (match Syntax.Options.hash_seed_of_text text with
     | Some n -> Driver.Toolchain.hash_seed := Some n
     | None -> raise (Syntax.Options.Wrong ("--hash-seed takes a number, 0 to 4294967295, not " ^ text)))
  | "no-eager-free" -> Syntax.Int_mode.eager_free := false
  | "c-libs" -> o.libs <- value
  | "profile" -> o.profile <- value
  | "release" | "dev" -> o.profile <- Some option.name
  | "size" -> o.small <- Some (text = "small")
  | "cpu" -> o.cpu <- value
  | "pgo" -> o.pgo <- true
  | "bolt" -> o.pgo <- true; o.bolt <- true
  | "pgo-generate" -> o.pgo_generate <- Some value
  | "static-cxx" -> o.static_cxx <- true
  | "separate-methods" -> o.separate_methods <- true
  | "no-interrupt-checks" -> o.shipping <- true
  | "gc" -> o.gc <- value
  | "ast-compare" -> o.ast_compare <- true
  | "no-ast-compare" -> o.ast_compare <- false
  | "no-relations" -> Semantic.Relations.off := true
  | "host-shares" -> Semantic.Project.host_shares := true
  | "host-enters" -> Semantic.Project.host_enters := true
  | "host-threads" -> Semantic.Relations.host_threads := true
  | "report" ->
    List.iter (fun r ->
        if not (List.mem r Syntax.Options.reports) then
          raise (Syntax.Options.Wrong (Printf.sprintf "--report takes %s, or several with commas, not %s" (String.concat ", " Syntax.Options.reports) r));
        if not (List.mem r o.reports) then o.reports <- o.reports @ [ r ]) (String.split_on_char ',' text);
    if List.mem "relations" o.reports then Semantic.Relations.keep_proofs := true
  | "certificates" -> Semantic.Certificates.file := value
  | "value-classes" -> o.value_classes <- true
  | "no-opt" ->
    if value = Some "" then raise (Syntax.Options.Wrong "-X no-opt= takes the rewrites' names, or -X no-opt alone");
    o.no_opt <- Some text
  | "explain" -> o.explain <- true
  | "timings" -> Syntax.Timing.enabled := true
  | "jobs" -> o.jobs <- Some (jobs_count text)
  | "cxx-modules" -> o.modules <- Some on
  | "emit-annotated" -> o.emit_annotated <- true; Semantic.Const_params.off := true
  | "record" -> Semantic.Infer.record_file := value
  | "write-record" -> o.write_record <- value; Semantic.Const_params.off := true
  | "check" -> o.check <- true
  | "diff" -> o.diff <- true
  | "each-file" -> o.each_file <- true
  | "continue-on-collection-errors" -> o.tests <- { o.tests with go_on = true }
  | _ -> if not (Syntax.Options.set_warnings Syntax.Diag.command option value) then failwith ("--" ^ option.name ^ ": an option that nothing takes")

let no_options () =
  { bin = None; files = []; args = []; out = None; build_dir = None; cc = "clang"; vm = None; standalone = false; target = None; lib = false; pack = None; gc = None; shvm = None;
    cpp_options = []; runtime = None; debug = None; debug_checks = false; profile = None; configured = []; cpu = None; pgo = false; bolt = false; pgo_generate = None; small = None; separate_methods = false; static_cxx = false;
    shipping = false; ast_compare = false; reports = []; value_classes = false; no_opt = None; project = None; explain = false; modules = None; emit_annotated = false; write_record = None;
    jobs = None; for_tests = false; against = None; uses = None; objects = false; library_cpp = None; unit = false; host_glue = false; device = None; typed_repl = false; libs = None; int_size = None; threads = false; open_exports = None; dynamic = None;
    from_hir = false; analyse = false; check = false; diff = false; each_file = false; tests = { Driver.Tests.go_on = false; expression = None; stop_at_first = false };
    given = []; from_comment = [] }

(* The arguments of a command *)
let parse_opts (c : Commands.command) args =
  let o = no_options () in
  let accepted name written =
    if not (Commands.accepts c name) then
      wrong ~cmd:c.name (Printf.sprintf "%s is no option of %s, but of %s" written c.name (Syntax.Options.either (Commands.of_option name))) in
  let rec go = function
    | [] -> ()
    | "--" :: rest -> o.args <- rest
    | ("--help" | "-h") :: _ -> print_string (Commands.of_command c); exit 0
    | "-o" :: d :: rest -> accepted "o" "-o"; o.out <- Some d; go rest
    | "-k" :: e :: rest -> accepted "k" "-k"; o.tests <- { o.tests with expression = Some e }; go rest
    | [ ("-o" | "-k" | "-j") as x ] -> wrong ~cmd:c.name (x ^ (match x with "-o" -> " takes a path" | "-k" -> " needs an expression" | _ -> " takes a number of jobs"))
    | "-x" :: rest -> accepted "x" "-x"; o.tests <- { o.tests with stop_at_first = true }; go rest
    | "-j" :: n :: rest -> accepted "jobs" "-j"; o.jobs <- Some (jobs_count n); go rest
    | x :: rest when String.length x > 2 && String.sub x 0 2 = "-j" -> accepted "jobs" "-j"; o.jobs <- Some (jobs_count (String.sub x 2 (String.length x - 2))); go rest
    | x :: rest as args ->
      match Syntax.Options.of_arguments args with
      | Some (option, value, rest) ->
        accepted option.name (Syntax.Options.as_given option None);
        o.given <- o.given @ [ (option, value) ]; take o option value; go rest
      | None when String.length x > 1 && x.[0] = '-' -> wrong ~cmd:c.name ("there is no option " ^ x)
      | None -> o.files <- o.files @ [ x ]; go rest in
  (try go args with Syntax.Options.Wrong why -> wrong ~cmd:c.name why);
  o

let gives o name = List.exists (fun ((g : Syntax.Options.t), _) -> g.name = name) o.given

(* The one FILE of a command that takes one *)
(* An error of a command, and its exit status. [file]: what an error in a source is of, where no module is known *)
let guarded ?(explain = false) ~file f =
  try f () with
  | Syntax.Diag.Error (l, msg) ->
    (* in a program of several modules, the error's own module *)
    let file = if !Syntax.Diag.file <> "" then !Syntax.Diag.file else file in
    (* an import of a module Snakehead does not support: the error that names what to use *)
    let l, msg = if explain then Semantic.Stdmods.explain ~file l msg else (l, msg) in
    prerr_endline (Syntax.Diag.format ~file l msg); Driver.Check_cache.ended := Some 1; exit 1
  | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1

(* The program that --bin names, a [bin.NAME] of the project file, as a FILE *)
let of_bin o name =
  let project = match (match o.project with Some p -> Some p | None -> Semantic.Project.find_in (Sys.getcwd ())) with
    | Some p -> Semantic.Project.read p
    | None -> failwith (Printf.sprintf "--bin %s names a program of a project file, and there is none here or above" name) in
  Semantic.Front.relative_to (Sys.getcwd ()) (Semantic.Project.program project name).bpath

let one_file ~cmd o = match o.files, o.bin with
  | [ f ], None -> f
  | [], Some name -> guarded ~file:"" (fun () -> of_bin o name)
  | [], None -> wrong ~cmd "it needs a FILE"
  | f :: _, Some name -> wrong ~cmd (Printf.sprintf "%s and --bin %s: one or the other says the program" f name)
  | _ :: x :: _, None -> wrong ~cmd (Printf.sprintf "one FILE, and %s is another (what a program is given follows --)" x)

(* The options of the program in the comment at the top of its main file (docs/design/source-options.md): the command
   line's win. [uses]: whether the command has a use for an option about how it is built. *)
let take_comment o ~uses file =
  (* (a package's directory is its __main__.py; a library's may have none, and says nothing for a program) *)
  let is_dir = Sys.file_exists file && Sys.is_directory file in
  let file = if is_dir then Filename.concat file "__main__.py" else file in
  let words = if file = Driver.Standard.name || file = Driver.Std_library.name || (is_dir && not (Sys.file_exists file)) then [] else begin
      Syntax.Diag.file := file;
      let words = Syntax.Options.in_source (Syntax.Parse.read_file file) in
      Syntax.Diag.file := ""; words
    end in
  List.iter (fun (w : Syntax.Options.word) ->
      let about = Syntax.Options.subject w.option in
      if w.option.scope <> Of_module && not (List.exists (fun (g, _) -> Syntax.Options.subject g = about) (o.given @ o.configured)) then begin
        o.from_comment <- o.from_comment @ [ w ];
        if w.option.scope = Meaning || uses about then take ~comment:true o w.option w.value
      end) words

(* check --show-options: each option that is not the default, and where it is from *)
let show_options o ~(project : Semantic.Project.t) file (p : Hir.program) =
  let open Syntax.Options in
  let of_program = ref (List.map (fun (g, v) -> (g, v, "the command line")) o.given) in
  let said about = List.exists (fun (g, _, _) -> subject g = about) !of_program in
  let add xs = of_program := !of_program @ List.filter (fun (g, _, _) -> g.name = "dynamic" || not (said (subject g))) xs in
  add (List.map (fun (g, v) -> (g, v, "--config")) o.configured);
  add (List.map (fun w -> (w.option, w.value, Printf.sprintf "%s:%d" file w.loc.line)) o.from_comment);
  let own_words = Hashtbl.fold (fun _ ws all -> ws @ all) modules [] in
  add (List.map (fun (g, v) ->
      let from = Option.value (Option.map Filename.basename project.pfile) ~default:"" in
      (* (a module may say otherwise, for itself) *)
      (g, v, if g.name <> "dynamic" && List.exists (fun w -> subject w.option = subject g) own_words then from ^ ", for the other modules" else from)) project.given);
  let of_all about = List.exists (fun (g, _, _) -> subject g = about) !of_program in
  let of_modules = List.concat_map (fun (m : Hir.module_) ->
      let display = Option.value (Hashtbl.find_opt Hir.mod_files m.mod_name) ~default:m.file in
      let standard = match Hashtbl.find_opt Semantic.Log_calls.places m.mod_name with Some (_, _, path) -> Semantic.Stdmods.in_dir path | None -> true in
      if standard then [] else
      List.filter_map (fun w ->
          let about = subject w.option in
          if w.option.scope <> Of_module || (about <> "dynamic" && List.exists (fun (g, _) -> subject g = about) (o.given @ o.configured)) then None
          else Some (w.option, w.value, Printf.sprintf "%s:%d, for that module" display w.loc.line)) (Option.value (Hashtbl.find_opt modules display) ~default:[])) p.modules in
  let of_modules = List.filter (fun (g, v, _) -> not (is_default g v) || of_all (subject g)) of_modules in
  List.iter (fun (g, v, from) -> if g.scope <> Machine && (not (is_default g v) || List.exists (fun (h, _, _) -> h == g) of_modules) then print_endline (Printf.sprintf "%-28s %s" (shown g.name v) from))
    (!of_program @ of_modules);
  let from = Option.value (Option.map Filename.basename project.pfile) ~default:"" in
  (* what the profile has otherwise than dev or release, whichever it comes from *)
  let name, (q : Semantic.Project.profile) = project.built in
  let dev = q.inherits = Some "dev" in
  List.iter (fun (key, said) -> if said then print_endline (Printf.sprintf "%-28s the profile %s" key name))
    [ ("opt-level=0", q.level = Some Plain && not dev); ("opt-level=3", q.level = Some Speed && dev); ("opt-level=s", q.level = Some Size); ("debug=none", q.debug = Some "none"); ("debug=lines", q.debug = Some "lines");
      ("debug-checks", q.checks = Some true && not dev); ("debug-checks=off", q.checks = Some false && dev && q.debug <> Some "none"); ("cpu=" ^ Option.value q.p_cpu ~default:"", q.p_cpu <> None);
      ("separate-methods", q.apart = Some true) ];
  List.iter (fun (r : Semantic.Project.override) ->
      let says name = print_endline (Printf.sprintf "%-28s %s, for %s" name from (String.concat ", " r.modules)) in
      let switch name = Option.iter (fun on -> says (if on then name else name ^ "=off")) in
      switch "dynamic" r.o_dynamic; switch "pedantic" r.o_pedantic;
      List.iter (fun (tag, mode) -> says (Printf.sprintf "%s-warnings=%s" (Syntax.Diag.tag_name tag) (Syntax.Diag.mode_name mode))) (List.rev r.o_lints)) project.overrides

(* --gc mini and --gc generational of a program compiled to C++: every unit is built with the collector's macro
   (docs/design/microcontroller.md; docs/memory.md, "Generations"), through the flags that key the build's objects *)
let compile_with_gc o (project : Semantic.Project.t) =
  let built_with macro =
    let flags = Option.value (Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS") ~default:"" in
    if not (List.mem macro (String.split_on_char ' ' flags)) then Unix.putenv "SNAKEHEAD_CLANG_FLAGS" (String.trim (flags ^ " " ^ macro)) in
  match (match o.gc with Some _ as g -> g | None -> project.gc) with
  | Some "mini" -> built_with "-DSNAKEHEAD_GC_MINI"
  | Some "generational" -> built_with "-DSNAKEHEAD_GC_GENERATIONAL"   (* (the C++ is another too: Lower.Shadow.moving) *)
  | _ -> ()

(* The toolchain of a build in the profile of [project] (Project.choose_profile), over which the command line's own options win *)
let toolchain ?(wasm = false) ?(static_cxx = false) (project : Semantic.Project.t) o ~build_dir =
  let _, (q : Semantic.Project.profile) = project.built in
  (fun (t : Driver.Toolchain.t) -> { t with checks = o.debug_checks || (q.checks = Some true && (o.debug <> Some "none" || project.release)) }) @@
  (fun t -> match (match o.cpu with Some _ as c -> c | None -> q.p_cpu) with
    | None -> t
    | Some c when Driver.Toolchain.valid_cpu c -> Driver.Toolchain.with_cpu c t
    | Some c -> failwith (Printf.sprintf "--cpu takes a processor's name (x86-64-v3, native, baseline), not %S" c)) @@
  (fun t -> if Option.value o.small ~default:project.small then Driver.Toolchain.with_small t else t) @@
  (fun t -> if o.separate_methods || q.apart = Some true then Driver.Toolchain.with_separate_methods t else t) @@
  (fun t -> if o.static_cxx || static_cxx then Driver.Toolchain.with_static_cxx t else t) @@
  let profile = if project.release then Driver.Toolchain.Release else Driver.Toolchain.Dev in
  let asked = match o.debug with Some _ as d -> d | None -> q.debug in
  let debug = asked <> Some "none" in
  (fun t -> { t with Driver.Toolchain.debug_lines = Option.map (( = ) "lines") asked }) @@
  if wasm then Driver.Toolchain.emscripten ~profile ~checks:o.debug_checks ~debug () else
  match String.split_on_char '=' o.cc with
  | [ "clang" ] -> Driver.Toolchain.clang ~profile ~checks:o.debug_checks ~debug ()
  | "clang" :: rest -> Driver.Toolchain.clang ~exe:(String.concat "=" rest) ~profile ~checks:o.debug_checks ~debug ()
  | [ "msvc" ] -> Driver.Toolchain.msvc ~build_dir ~profile ~checks:o.debug_checks ~debug ()
  | [ "gcc" ] -> Driver.Toolchain.gcc ~profile ~checks:o.debug_checks ~debug ()
  | "gcc" :: rest -> Driver.Toolchain.gcc ~exe:(String.concat "=" rest) ~profile ~checks:o.debug_checks ~debug ()
  | [ ("wasm" | "emscripten") ] -> failwith (Printf.sprintf "--cc names a C++ compiler for this machine: write --target=wasm for %s" o.cc)
  | _ -> failwith ("unknown toolchain " ^ o.cc)

(* -- the commands of files ---------------------------------------------------------------- *)

(* snakehead annotate FILE...: type inference over each program, and the hints it filled written into its modules *)
let annotate o : unit =
  Semantic.Const_params.off := true;
  Semantic.Typed_loops.enabled := false;
  if o.files = [] then wrong ~cmd:"annotate" "it needs a FILE";
  guarded ~file:(List.hd o.files) @@ fun () ->
  (* what the program is compiled as (check's): the main file's comment, then the project file *)
  let prepare (project : Semantic.Project.t) file =
    let o = no_options () in
    Syntax.Threads.racy := project.racy; Semantic.Relations.host_threads := project.host_threads;
    take_comment o ~uses:(fun about -> about = "host-threads") file;
    Syntax.Int_mode.set (match o.int_size, project.int_size with Some s, _ | None, Some s -> s | None, None -> Syntax.Int_mode.Big) in
  let changed = Driver.Annotate.run ?project:o.project ?dynamic:o.dynamic ~prepare ~check:o.check ~diff:o.diff o.files in
  if (o.check || o.diff) && changed > 0 then
    prerr_endline (Printf.sprintf "%d file%s would be annotated" changed (if changed = 1 then "" else "s"));
  exit (if (o.check || o.diff) && changed > 0 then 1 else 0)

(* snakehead fmt FILE...: each file formatted in place, as ruff format formats *)
let fmt o =
  if o.files = [] then wrong ~cmd:"fmt" "it needs a FILE";
  let check = o.check and diff = o.diff in
  let failed = ref false and changed = ref 0 in
  List.iter (fun file ->
      try
        let text = Syntax.Parse.read_file file in
        let out = Formatter.Pyfmt.format_source text in
        if out <> text then begin
          incr changed;
          if diff then print_string (Formatter.Udiff.diff ~name:file text out);
          if check then print_endline ("would reformat " ^ file)
          else if not diff then begin
            let oc = open_out_bin file in
            output_string oc out;
            close_out oc
          end
        end
      with
      | Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file l msg); failed := true
      | Formatter.Pyfmt.Lost_comment line ->
        prerr_endline (Syntax.Diag.format ~file { Syntax.Ast.no_loc with line; end_line = line }
                         "snakehead fmt found no place for this comment; the file is left as it is");
        failed := true
      | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); failed := true)
    o.files;
  if (check || diff) && !changed > 0 then
    prerr_endline (Printf.sprintf "%d file%s would be reformatted" !changed (if !changed = 1 then "" else "s"));
  exit (if !failed || ((check || diff) && !changed > 0) then 1 else 0)

(* snakehead symbolize PROG.js [REPORT]: for a report printed where `snakehead run` did not run the program (node
   directly, a browser, a host embedding it) *)
let merge_pgo o : unit =
  guarded ~file:"" @@ fun () ->
  if o.files = [] then wrong ~cmd:"merge-pgo" "it needs a FILE";
  Vm_cmd.merge_pgo ~out:o.out o.files;
  exit 0

let symbolize o : unit =
  guarded ~file:"" @@ fun () ->
  let prog, report = match o.files with
    | [ prog ] -> (prog, None)
    | [ prog; report ] -> (prog, Some report)
    | _ -> wrong ~cmd:"symbolize" "it needs PROG.js, and a file with the report or none" in
  let wasm, _ = Driver.Wasm.program_files prog in
  if not (Sys.file_exists wasm) then failwith (wasm ^ ": No such file or directory");
  let report = match report with None -> In_channel.input_all stdin | Some f -> Syntax.Parse.read_file f in
  (match Driver.Toolchain.((emscripten ~debug:true ()).kind) with
   | Driver.Toolchain.Emscripten em -> print_string (Driver.Wasm.rewrite_report ~em ~exe:prog report)
   | _ -> ());
  exit 0

(* The project file for a command without a program *)
let project_here o = match o.project with
  | Some p -> Some (Semantic.Project.with_config (Semantic.Project.read p))
  | None -> Option.map (fun p -> Semantic.Project.with_config (Semantic.Project.read p)) (Semantic.Project.find_for (Filename.concat (Sys.getcwd ()) "x.py"))

(* snakehead stubgen [FILE.snkstub ...] *)
let stubgen o : unit =
  guarded ~file:"(stub)" @@ fun () ->
  (match List.find_opt (fun f -> not (Filename.check_suffix f ".snkstub")) o.files with
   | Some f -> failwith (f ^ " is no .snkstub file")
   | None -> ());
  (* (from a project: its include directories too, where the headers its C++ includes are) *)
  let project = if o.files <> [] then None else project_here o in
  let specs, include_dirs =
    if o.files <> [] then (List.map Semantic.Project.read_snkstub o.files, [])
    else match project with
      | Some p -> (p.stubs, p.include_dirs)
      | None -> failwith "no .snkstub files given and no snakehead.toml found" in
  let build_dir = Option.value o.build_dir ~default:"build" in
  let t = toolchain (Option.value project ~default:Semantic.Project.empty) o ~build_dir in
  exit (if Driver.Build.stubgen t ?runtime:o.runtime ~include_dirs ~build_dir ~check:o.check specs > 0 then 1 else 0)

(* --shvm of a command that runs the VM: as the variable of the environment *)
let use_shvm o = Option.iter (fun p -> Unix.putenv "SNAKEHEAD_SHVM" p) o.shvm

(* snakehead repl [FILE [-- ARGS]] *)
let repl o : unit =
  let file = if o.files = [] && o.bin = None then None else Some (one_file ~cmd:"repl" o) in
  if file = None && o.args <> [] then wrong ~cmd:"repl" "arguments after -- are a FILE's";
  guarded ~file:(Option.value file ~default:"repl") @@ fun () ->
  (match file with
   | Some f when not (Sys.file_exists f) || Sys.is_directory f -> failwith ("can't open file '" ^ f ^ "'")
   | _ -> ());
  (match List.find_opt (fun ((g : Syntax.Options.t), _) -> g.scope = Of_module && g.name <> "dynamic") o.given with
   | Some (g, v) -> let g = Syntax.Options.as_given g v in failwith (Printf.sprintf "%s: the REPL gives no warnings; `snakehead check %s FILE` does" g g)
   | None -> ());
  let near = match file with Some f -> f | None -> Filename.concat (Sys.getcwd ()) "repl.py" in
  (* (the collector of a machine that --device names is its own) *)
  Option.iter (take_comment o ~uses:(fun about -> about = "gc" && o.device = None || about = "c-libs")) file;
  let project = Semantic.Project.load ?project:o.project near in
  (match o.int_size, project.int_size with
   | (Some (Native | Bits _), _ | None, Some (Native | Bits _)) -> failwith Kinds.no_fixed_int
   | _ -> ());
  if o.gc = Some "incremental" && o.device <> None then
    failwith "--gc incremental: --device names a machine that has its VM already, a board's with the mini collector: the incremental one needs more memory than a board has";
  use_shvm o;
  let project = if o.device <> None then project else Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc project in
  Vm_cmd.repl ~project ?runtime:o.runtime ~device:o.device ~dynamic:(not o.typed_repl) ~program:(match file with Some f -> f :: o.args | None -> []) ()

(* snakehead prebuild [NAME...]: what the first runs, builds and checks would make: the VM and the standard library for modules that
   programs load, the library's C++ that development builds share, a whole check of packages (docs/design/check-cache.md, 5) *)
let prebuild o : unit =
  guarded ~file:"" @@ fun () ->
  match o.library_cpp with
  | Some k ->
    let dir = match o.out with Some d -> d | None -> wrong ~cmd:"prebuild" "-X library-cpp=KIND goes with -o DIR" in
    (match Driver.Library_files.kind_of_name k with
     | Some k -> Driver.Shared_library.make k dir
     | None -> failwith ("-X library-cpp: " ^ k ^ " is none of " ^ String.concat ", " (List.map Driver.Library_files.kind_name Driver.Library_files.kinds)));
    exit 0
  | None ->
    (* (a program of no file, beside the project's) *)
    let here = Filename.concat (Sys.getcwd ()) "snk_prebuild.py" in
    if o.unit then begin
      Option.iter exit (Driver.Check_cache.again ());
      Driver.Check_cache.start ~prune:Driver.Build.prune_cache
    end;
    let project = Semantic.Project.load ?project:o.project here in
    let root = match project.pfile with Some f -> Filename.concat (Filename.dirname f) "snk_prebuild.py" | None -> here in
    Semantic.Project.set_lints project;
    if o.unit then begin
      let n = one_file ~cmd:"prebuild" o in
      let failed = Driver.Prebuild.check_unit ~project ~root n in
      List.iter prerr_endline failed;
      print_endline (if failed = [] then n ^ ": ok" else Printf.sprintf "%s: %d error%s" n (List.length failed) (if List.length failed = 1 then "" else "s"));
      let code = if failed = [] then 0 else 1 in
      Driver.Check_cache.ended := Some code;
      exit code
    end;
    if o.files = [] && o.out = None then begin
      let project = Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc project in
      let building () = prerr_endline "note: building the register VM with runtime/vm/build.py" in
      print_endline (Vm_cmd.shvm ?runtime:o.runtime ~project ~building ());
      print_endline (Vm_cmd.shvm ?runtime:o.runtime ~project ~loading:true ~building ());
      print_endline (Lazy.force Driver.Standard.path);
      flush stdout
    end;
    let jobs = match o.jobs with Some n -> n | None -> Driver.Jobs.default_count () in
    (* (what goes to each part: the options that are not of the whole) *)
    let words = List.concat_map (fun ((g : Syntax.Options.t), v) ->
        if List.mem g.name [ "objects"; "jobs"; "gc" ] then []
        else if g.internal then [ "-X"; Syntax.Options.shown g.name v ] else [ Syntax.Options.as_given g v ]) o.given in
    exit (if Driver.Prebuild.run ~project ~root ~jobs ~objects:o.objects ~out:o.out ~words o.files > 0 then 1 else 0)

(* -- the commands of a program -------------------------------------------------------------- *)

let check o ~(project : Semantic.Project.t) file =
  let has r = List.mem r o.reports in
  (* every restriction is decided before the lowering (Semantic.Restrictions): check does
     not lower *)
  (* (what `snakehead build` would know: Thread_vars.find_alone, Thread_types) *)
  if has "rewrites" then begin
    Syntax.Threads.whole := not (Semantic.Project.has_host project);
    Syntax.Threads.host_keeps := Semantic.Project.host_keeps project
  end;
  Semantic.Value_classes.enabled := has "values";
  (* (the certificates are those of what is built) *)
  if !Semantic.Certificates.file = None then Semantic.Typed_loops.enabled := false;
  let p = Semantic.Front.load_program ~project file in
  let several = List.length p.modules > 1 in
  (match !Semantic.Infer.last with
   | Some r ->
     let r = Semantic.Infer.with_own_names r in
     if has "types" then List.iter print_endline (Semantic.Infer.report r);
     Option.iter (fun f -> Semantic.Infer.Record.write f (Semantic.Infer.record_of r)) o.write_record;
     if o.emit_annotated then
       (match List.rev r.units with
        | u :: _ -> set_binary_mode_out stdout true; print_string (Semantic.Infer.annotated_source r u)
        | [] -> ())
   | None -> ());
  if has "types" && Semantic.Anys_list.on then Semantic.Anys_list.print p;
  if has "types" then List.iter print_endline (Semantic.Anys_report.lines p @ Option.to_list (Syntax.Check_counts.unsettled_text ()));
  if o.emit_annotated then (Driver.Check_cache.ended := Some 0; exit 0);
  (* a program of several modules: each module's lines under its name *)
  if has "values" then List.iter print_endline (Semantic.Value_classes.lines ());
  if has "effects" then
    List.iter (fun (m : Hir.module_) ->
        if several then print_endline ("[" ^ m.file ^ "]");
        List.iter print_endline (Semantic.Effects.report m)) p.modules;
  if has "bounds" then
    List.iter (fun (m : Hir.module_) ->
        if several then print_endline ("[" ^ m.file ^ "]");
        List.iter print_endline (Lowering.Analysis.checks_report m)) p.modules;
  if has "relations" then
    List.iter (fun (m : Hir.module_) ->
        if several then print_endline ("[" ^ m.file ^ "]");
        List.iter print_endline (Semantic.Relations.report m)) p.modules;
  if has "ranges" then
    List.iter (fun (m : Hir.module_) ->
        if several then print_endline ("[" ^ m.file ^ "]");
        List.iter print_endline (Semantic.Ranges.report m)) p.modules;
  if has "escapes" then
    print_string (String.concat "" (List.map (fun l -> l ^ "\n")
      (Semantic.Escape.report (List.map (fun (m : Hir.module_) -> (m.mod_name, if m == p.root then Filename.basename file else m.file)) p.modules))));
  if has "rewrites" then begin
    List.iter print_endline (Semantic.Thread_vars.report () @ Semantic.Thread_types.report ());
    (* after the other reports, which are of the program as written *)
    let met = Opt.run p in
    List.iter (fun (m : Hir.module_) ->
        match Opt.lines (Option.value (List.assoc_opt m.mod_name met) ~default:[]) with
        | [] -> ()
        | ls -> if several then print_endline ("[" ^ m.file ^ "]"); List.iter print_endline ls) p.modules
  end;
  Option.iter (fun f ->
      (* of the code that is compiled: after the rewrites of the HIR, and with every int's range asked *)
      if not (has "rewrites") then ignore (Opt.run p);
      List.iter (fun m -> ignore (Semantic.Ranges.report m)) p.modules;
      Semantic.Certificates.write f ~answers:(Semantic.Relations.relied_on ()) (List.map (fun (m : Hir.module_) -> (m.mod_name, m.file)) p.modules))
    !Semantic.Certificates.file;
  (* every module's file *)
  (if o.ast_compare then
     let root = Filename.dirname (Driver.Build.find_runtime ?runtime:o.runtime ()) in
     (* (but a module made here, which is in no file: Enum_twins) *)
     let made = Hashtbl.fold (fun _ (path, _) acc -> path :: acc) Semantic.Enum_twins.made [] in
     let files = List.filter (fun f -> not (List.mem f made)) (List.map (fun (m : Hir.module_) -> Hashtbl.find Hir.mod_files m.mod_name) p.modules) in
     let note why = prerr_endline ("note: not compared with CPython's ast (" ^ why ^ ")") in
     (* CPython's dumps of every file, from one process *)
     match Driver.Astcheck.cpython_dumps ~root files with
     | Error why -> note why
     | Ok dumps ->
       let rec go = function
         | [] -> ()
         | (f, expected) :: rest -> (
           match Driver.Astcheck.compare_file ~expected f with
           | Driver.Astcheck.Same -> go rest
           | Driver.Astcheck.Different d -> prerr_endline (f ^ ": the tree differs from CPython's ast\n  " ^ d); exit 1
           | Driver.Astcheck.Unavailable why -> note why)
       in
       go (List.combine files dumps));
  if has "options" then show_options o ~project file p;
  print_endline (file ^ ": ok");
  Driver.Check_cache.ended := Some 0

let emit_hir o ?program ~project file =
  let p = match program with
    | Some p -> p
    | None ->
      let p = Semantic.Front.load_program ~project file in
      Driver.Build.check_cycle_reads ();
      p in
  let json = Hirjson.Write.to_string ~source:file p in
  match o.out with
  | Some out -> Out_channel.with_open_bin out (fun oc -> output_string oc json)
  | None -> set_binary_mode_out stdout true; print_string json

let emit_cpp o ?program ~(project : Semantic.Project.t) file =
  let modules = Option.value o.modules ~default:project.modules in
  Semantic.Value_classes.enabled := o.value_classes;
  let share = Driver.Build.library_setting () = Some "1" && program = None && Driver.Build.may_share ~modules project in
  let g = try (if share then Driver.Build.generate_shared ~explain:o.explain ~file else fun make -> make ()) (fun () -> Driver.Build.generate ?program ~project ~modules file)
    with Driver.Generate.Runtime_header_host why ->
      failwith (why ^ ": the module form imports the runtime as a module, so it needs the header form (build falls back to it)") in
  if o.explain && not share && Driver.Build.library_setting () = Some "1" then Driver.Build.explain_unshared g;
  let cppms, main_cpp, register_cpp, smap, spis = Driver.Build.write_generated (Option.value o.out ~default:".") g in
  (* (for a build of the C++ by other means, runtime/mcu/build.py: what the project file asks for) *)
  if Option.value o.small ~default:project.small then
    Option.iter (fun f -> Driver.Toolchain.write_file f (Syntax.Parse.read_file f ^ "\n// size: small\n")) main_cpp;
  List.iter print_endline (List.map snd cppms @ Option.to_list main_cpp @ Option.to_list register_cpp @ [ smap ] @ spis)

(* What is said of the forms on the command line and in the main file's comment, else in the project file *)
let form_of_build o (project : Semantic.Project.t) : Kinds.form =
  match o.vm, o.standalone, o.target with
  | None, false, None ->
    if project.vm then (if project.standalone then Standalone else Image) else if project.target <> None then Wasm else Native
  | Some true, _, Some t -> failwith (Printf.sprintf "--vm and --target=%s: a program is an image for the VM, or compiled to C++" t)
  | Some false, _, Some t -> failwith (Printf.sprintf "--native is for this machine: write --target=%s alone" t)
  | None, false, Some _ -> Wasm
  | Some false, false, None -> Native
  | Some true, false, None -> Image
  | Some true, true, None -> Standalone
  | None, true, None when project.vm -> Standalone
  | _, true, _ -> failwith "--standalone is of the VM: write --vm --standalone. A program compiled to C++ is one file already"

(* build --vm --pgo-generate: the table of places beside the image, which merge-pgo reads *)
let prepare_pgo o = match o.pgo_generate with
  | Some (Some path) -> failwith (Printf.sprintf "--pgo-generate=%s: build runs nothing, so it takes no path: snakehead run writes the file, or SNAKEHEAD_PGO_GENERATE=%s shvm" path path)
  | Some None -> Vmgen.Places.wanted := true
  | None -> ()

let build_dir_of o = Option.value o.build_dir ~default:"build"

(* snakehead build --lib FILE: a module, or a package's directory, that programs load while they run (docs/design/loading.md) *)
let library o ~libs ~(project : Semantic.Project.t) (form : Kinds.form) file =
  let no what = failwith (what ^ ": a library is loaded by a program, and is no program itself") in
  if form = Wasm then no "--target=wasm";
  if o.against <> None && form = Native then failwith "--against is of a library for the VM: build --lib --vm --against APP.exports FILE";
  List.iter (fun n -> if gives o n then no (Syntax.Options.as_given (Option.get (Syntax.Options.find n)) None)) [ "standalone"; "pack"; "pgo"; "bolt"; "shvm"; "gc"; "from-hir"; "uses"; "host-glue" ];
  match form with
  | Image | Standalone ->
    Kinds.check_options ~what:"--lib --vm" ~cpp_options:o.cpp_options Image;
    prepare_pgo o;
    (* (a module's image is one for every size of int: the program's that loads it. The library's has the modules that fit that) *)
    Syntax.Options.of_loaded := true;
    Semantic.Given_std.for_fixed := not !Syntax.Int_mode.bigint;
    Syntax.Int_mode.set Syntax.Int_mode.Big;
    (* (what Driver.Standard runs) *)
    if file = Driver.Standard.name then Vm_cmd.vm_standard ~out:(Option.get o.out)
    else Vm_cmd.vm_module ~project ~for_tests:o.for_tests ~against:o.against ~out:o.out file
  | Native | Wasm when file = Driver.Std_library.name ->
    let build_dir = build_dir_of o in
    let t = toolchain { (Semantic.Project.choose_profile project "release") with static_cxx = false } o ~build_dir in
    print_endline (Vm_cmd.vm_library ?runtime:o.runtime ?jobs:o.jobs ~build_dir ~out:(Option.get o.out) { t with checks = false })
  | Native | Wasm ->
    let build_dir = build_dir_of o in
    if o.shipping then no "--no-interrupt-checks";
    if o.pgo_generate <> None then no "--pgo-generate";
    compile_with_gc o project;
    Syntax.Place.moved := false;
    let t = toolchain ~wasm:(false) ~static_cxx:project.static_cxx project o ~build_dir in
    (* (without the runtime's debug checks, which a dev build has else: it goes with programs that have them and with those that have not) *)
    let t = { t with checks = o.debug_checks } in
    (* (what those options are of is the program) *)
    let project = { project with register = Semantic.Project.Reg_none; load_native = None } in
    Vm_cmd.build_module ?out:o.out file (fun ~loadable root ->
        Driver.Build.build t ~loadable ~project ?runtime:o.runtime ~explain:o.explain ~modules:(Option.value o.modules ~default:project.modules) ~libs ?jobs:o.jobs ~build_dir root)

let run_compiled (t : Driver.Toolchain.t) exe args = match t.kind with
  | Driver.Toolchain.Emscripten em -> Driver.Wasm.run ~em exe args
  | _ -> Driver.Toolchain.run ~program:true exe args

(* snakehead build FILE *)
let build o ?program ~libs ~(project : Semantic.Project.t) (form : Kinds.form) file =
  let build_dir = build_dir_of o in
  Kinds.check_options ~what:"--vm" ~cpp_options:o.cpp_options form;
  if form = Image && gives o "gc" then
    failwith "--gc is of the VM that runs the program, not of its image: --vm makes an image alone";
  if o.shvm <> None && form <> Standalone then failwith "--shvm is the VM that --vm --standalone puts the program in";
  (match form with
   | Image -> ()
   | _ ->
     List.iter (fun n -> if gives o n then failwith (Printf.sprintf "-X %s is of an image for the VM: give it with --vm" n)) [ "from-hir"; "uses"; "host-glue" ]);
  if not (Kinds.on_vm form) then compile_with_gc o project;
  let project = if form = Standalone then Vm_cmd.with_gc ?runtime:o.runtime ?given:o.shvm ~gc:o.gc project else project in
  let packs = Kinds.packs_of_options ~pack:o.pack ~form project in
  let modules = Option.value o.modules ~default:project.modules in
  (* (what goes to another machine has its C libraries in it, unless --c-libs says otherwise) *)
  let libs_to_ship = if o.libs = None && project.libs = None then Driver.Native.Static else libs in
  if o.pgo && form <> Native then failwith "--pgo is of a program compiled to C++ for this machine";
  if o.pgo_generate <> None && form <> Image then
    failwith (if Kinds.on_vm form then "--pgo-generate is of an image, --vm alone: a --standalone program has no table of places beside it"
              else "--pgo-generate records on the VM so far: write --vm, or --pgo for a program compiled to C++");
  prepare_pgo o;
  if o.args <> [] && not o.pgo then failwith "build runs nothing, so it takes no arguments after --: they are for --pgo, or for snakehead run";
  if o.out = Some file then failwith (Printf.sprintf "-o %s is the program itself" file);
  (* a program built to be moved finds its files beside itself; one run here, or a dev build, by
     the source's path (Syntax.Place) *)
  Syntax.Place.moved := Kinds.on_vm form || project.release || packs <> [ "file" ];
  let laid out = if !Syntax.Place.moved then Driver.Build.lay_data ~project (Filename.dirname out); out in
  let without = "without --vm it is compiled to C++" in
  let built = match form with
    | Image ->
      let image, glue = Kinds.image ?program ~std:(Vm_cmd.images_have_std ()) ?runtime:o.runtime ~libs ~host:o.host_glue ~board:(o.uses <> None) ~without ~project file in
      Option.iter (fun path -> Out_channel.with_open_bin path (fun oc -> output_string oc (Vmgen.uses ()))) o.uses;
      let out = Kinds.image_path ?out:o.out ~build_dir file in
      Kinds.write_image ?runtime:o.runtime ~project ~out image;
      laid out :: Vm_cmd.write_glue ~project ~out glue
    | Standalone ->
      (* the image first, which is checked before any file is written *)
      let image, glue = Kinds.image ~host:(o.shvm = None && project.main = None) ~board:false ~without ~project file in
      let needs = List.map (fun (l : Driver.Native.t) -> l.name) (Driver.Native.needed ()) in
      let loading = Vmgen.loads_modules () in
      let shvm = match glue with
        | None -> Vm_cmd.shvm_to_ship ?runtime:o.runtime ?given:o.shvm ~loading ~libs:libs_to_ship ~project ()
        | Some ((text, modules), program) ->
          (* (a VM of the program's own, with its host in it) *)
          let dir = Filename.concat build_dir "bundle-vm" in
          Driver.Toolchain.mkdir_p dir;
          let glue = Filename.concat dir "host.cpp" in
          if not (Sys.file_exists glue && Syntax.Parse.read_file glue = text) then Out_channel.with_open_bin glue (fun oc -> output_string oc text);
          Vm_cmd.shvm_with_host ?runtime:o.runtime ~loading ~ship:true ~libs:libs_to_ship ~project ~program ~glue:(Vm_cmd.absolute glue) ~modules dir in
      let exe = laid (Kinds.write_bundle ?runtime:o.runtime ~needs ~project ~build_dir ~shvm file image) in
      Kinds.packed ?runtime:o.runtime ~project ~build_dir ~packs ~form file exe
    | Native | Wasm ->
      (* (an .AppImage is for systems whose C++ library is another, or missing) *)
      let static_cxx = project.static_cxx || (form = Native && List.mem "appimage" packs) in
      let t = toolchain ~wasm:(form = Wasm) ~static_cxx project o ~build_dir in
      if o.pgo then Syntax.Diag.once_a_build ();
      let build t = laid (Driver.Build.build t ~project ?runtime:o.runtime ~explain:o.explain ~modules ~shipping:o.shipping ~libs:(if packs = [ "file" ] then libs else libs_to_ship) ?jobs:o.jobs ~build_dir file) in
      let exe = if o.pgo then Driver.Build.with_profile t ~bolt:o.bolt ~build_dir ~args:o.args build else build t in
      Kinds.packed ?runtime:o.runtime ~project ~build_dir ~packs ~form file exe in
  let built = match o.out with
    | Some out when form <> Image -> Kinds.deliver ~project ~form ~packs ~out file built
    | _ -> built in
  List.iter print_endline built

(* snakehead run FILE [-- ARGS] *)
let run o ?program ~libs ~(project : Semantic.Project.t) file =
  let build_dir = build_dir_of o in
  Syntax.Place.moved := false;
  (* (native = true in [run]: of a program that the VM cannot run) *)
  match (if o.vm = None && o.target = None && project.run_native then Some false else o.vm), o.target with
  | Some true, Some t -> failwith (Printf.sprintf "--vm and --target=%s: a program runs on the VM, or compiled to C++" t)
  | Some false, Some t -> failwith (Printf.sprintf "--native is for this machine: write --target=%s alone" t)
  | (None | Some true), None ->
    (match o.cpp_options with
     | g :: _ -> failwith (Printf.sprintf "%s is of a program compiled to C++, and `snakehead run` uses the VM: write snakehead run --native %s" g g)
     | [] -> ());
    use_shvm o;
    let pgo = Option.map (function
        | Some path -> Vmgen.Places.wanted := true; path
        | None -> failwith "--pgo-generate needs the file to write: --pgo-generate=PATH") o.pgo_generate in
    let project = Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc project in
    let image, glue = Kinds.image ?program ~std:true ?runtime:o.runtime ~libs ~host:true ~board:false ~without:(Printf.sprintf "`snakehead run --native %s` compiles it to C++" file) ~project file in
    let out = Kinds.image_path ~build_dir file in
    Kinds.write_image ?runtime:o.runtime ~project ~out image;
    exit (Vm_cmd.run ?runtime:o.runtime ?pgo ~libs ~project ~out ~args:o.args glue)
  | _, target ->
    if o.shvm <> None then failwith "--shvm is the VM, which a program compiled to C++ does not run on";
    if o.from_hir then failwith "-X from-hir: a program's HIR runs on the VM alone";
    if o.pgo_generate <> None then failwith "--pgo-generate records on the VM so far: for a program compiled to C++, snakehead build --pgo FILE -- ARGS runs it and uses what it measured";
    compile_with_gc o project;
    let t = toolchain ~wasm:(target <> None) ~static_cxx:project.static_cxx project o ~build_dir in
    let modules = Option.value o.modules ~default:project.modules in
    let exe = Driver.Build.build t ~project ?runtime:o.runtime ~explain:o.explain ~modules ~shipping:o.shipping ~libs ?jobs:o.jobs ~build_dir file in
    exit (run_compiled t exe o.args)

(* snakehead test FILE [TESTS...] *)
let test o ~libs ~(project : Semantic.Project.t) ~given file =
  if o.args <> [] then failwith "test: a test takes no arguments (after --)";
  let build_dir = Filename.concat (build_dir_of o) "test" in
  let native = o.vm = Some false in
  if not native then
    (match o.cpp_options with
     | g :: _ -> failwith (Printf.sprintf "%s is of compiled C++: give it with test --native" g)
     | [] -> ());
  if native && o.shvm <> None then failwith "--shvm: with --native the VM is a part of the program that is tested";
  let t = try Driver.Tests.prepare ~project ~given file
    with Driver.Tests.No_tests (status, why) -> prerr_endline ("snakehead test: " ^ why); exit status in
  Syntax.Place.moved := false;
  if native then begin
    compile_with_gc o project;
    (* (what was built before without `re` is built again: said, as a change of a test does not build else) *)
    let with_re = Filename.concat build_dir "with-re" in
    if t.regexps && not (Sys.file_exists with_re) then begin
      if Sys.file_exists (Filename.concat build_dir "plan.txt") then
        prerr_endline "note: a test file imports pytest now, so the program that runs the tests is built again, once, with `re` for pytest.raises(match=)";
      Driver.Toolchain.mkdir_p build_dir;
      Out_channel.with_open_bin with_re (fun oc -> output_string oc "")
    end;
    let tc = toolchain ~wasm:(false) ~static_cxx:project.static_cxx project o ~build_dir in
    let exe = Driver.Build.build tc ~project:t.project ?runtime:o.runtime ~explain:o.explain ~modules:false ~libs ?jobs:o.jobs ~build_dir t.source in
    Test_cmd.run ~t ~dir:build_dir ~each:o.each_file ~options:o.tests (exe, [])
      ~note:(Some (Printf.sprintf "note: tested: the C++ of a build in the profile %s, made for tests. It keeps functions that the shipped program may leave out, and holds by reference classes that that one may hold by value (docs/usage.md, \"Tests\")"
                     (fst project.built)))
  end
  else begin
    use_shvm o;
    let project = Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc t.project in
    let image, _ = Kinds.image ~host:false ~board:false ~without:"`snakehead test --native` compiles it to C++" ~project t.source in
    let out = Kinds.image_path ~build_dir t.source in
    Kinds.write_image ?runtime:o.runtime ~project ~out image;
    let shvm = Vm_cmd.shvm ?runtime:o.runtime ~libs ~project ~loading:true ~building:(fun () -> prerr_endline "note: building the register VM with runtime/vm/build.py, once") () in
    Test_cmd.run ~t ~dir:build_dir ~each:o.each_file ~options:o.tests (shvm, Vm_cmd.vm_args shvm [ out ]) ~note:None
  end

(* The commands that compile a program: [cmd] is check, build, run, test, or emit's cpp or hir *)
let of_program cmd o =
  let name = match cmd with "cpp" | "hir" -> "emit" | _ -> cmd in
  let file, tests = match o.files with
    | f :: tests when cmd = "test" && o.bin = None -> (f, tests)
    | tests when cmd = "test" && o.bin <> None -> o.files <- []; (one_file ~cmd:name o, tests)
    | _ -> (one_file ~cmd:name o, []) in
  let no what why = wrong ~cmd:name (what ^ " " ^ why) in
  if cmd = "hir" then
    List.iter (fun n -> if gives o n then no ("-X " ^ n) "is of emit cpp") [ "dump-cpp-tree"; "value-classes" ];
  if o.analyse && not (cmd = "hir" && o.from_hir) then no "-X analyse" "goes with emit hir -X from-hir (a program just checked is analysed)";
  if o.from_hir && o.int_size <> None then no "--int" "is of a program's check: its HIR says what int is";
  if o.from_hir && o.dynamic <> None then no "--dynamic" "is of a program's check: its HIR says which modules are dynamic code";
  if o.against <> None && not o.lib then no "--against" "is of a module for a program to load: build --lib --vm --against APP.exports FILE";
  (* (not where it writes a file, or asks a CPython that may be another next time) *)
  if cmd = "check" && not o.ast_compare && o.write_record = None && !Semantic.Certificates.file = None then begin
    Option.iter exit (Driver.Check_cache.again ());
    Driver.Check_cache.start ~prune:Driver.Build.prune_cache
  end;
  guarded ~explain:true ~file @@ fun () ->
  (* a program read from its HIR: its source's name stands for FILE from here on *)
  let program, file =
    if not o.from_hir then (None, file)
    else
      let json = Syntax.Parse.read_file file in
      let source, p = try Hirjson.Read.of_string json with Failure m -> failwith (file ^ ": " ^ m) in
      if cmd <> "hir" || o.analyse then Hirjson.Read.analyse p
      else Semantic.Relations.program p ~texts:(Semantic.Ranges.source_texts p);   (* the ranges, which the writer asks, read them *)
      (Some p, source) in
  (* (run and test choose between the VM and C++ on the command line alone, and what the command line says of the form
     stands for all that the file and the project file say of it) *)
  let formed = o.vm <> None || o.standalone || o.target <> None in
  if program = None && file <> Driver.Standard.name && file <> Driver.Std_library.name then
    take_comment o file ~uses:(function
        | "vm" | "standalone" | "target" -> cmd <> "run" && cmd <> "test" && not formed
        | _ -> true);
  let project = Semantic.Project.load ?project:o.project ?bin:o.bin file in
  let project = Semantic.Project.choose_profile project (match o.profile, project.profile with
      | Some name, _ -> name
      | None, _ when cmd = "test" -> "test"
      | None, Some name when not o.pgo || (Semantic.Project.choose_profile project name).release -> name
      | None, _ -> if o.pgo then "release" else "dev") in
  (* (what emit writes is for a build of the user's own, whose size is that of a release: a board's) *)
  let project = if cmd = "cpp" && project.profile = None then { project with small = (Semantic.Project.choose_profile project "release").small } else project in
  if o.pgo && not project.release then failwith (Printf.sprintf "--pgo measures an optimised build, and the profile %s does not optimise" (fst project.built));
  let project = match o.dynamic with Some d -> { project with dialects = Semantic.Project.with_dialect Syntax.Dialect.Python d project.dialects } | None -> project in
  let project = match o.open_exports with Some d -> { project with open_exports = d } | None -> project in
  Semantic.Project.set_lints project;
  if program = None then begin
    if project.host_threads then Semantic.Relations.host_threads := true;
    if not o.threads then Syntax.Threads.racy := project.racy;
    if !Driver.Toolchain.hash_seed = None then Driver.Toolchain.hash_seed := project.hash_seed;
    match o.int_size, project.int_size with
    | Some s, _ | None, Some s -> Syntax.Int_mode.set s
    | None, None -> Syntax.Int_mode.set Syntax.Int_mode.Big
  end;
  let form : Kinds.form = match cmd with
    | "build" -> form_of_build o project
    | "run" | "test" -> if o.target <> None then Wasm else if o.vm = Some false || (cmd = "run" && o.vm = None && project.run_native) then Native else Image
    | _ -> if o.target <> None || (project.target <> None && not formed) then Wasm else Native in
  (* (the VM's threads take turns, whatever is said of those of C++) *)
  if cmd <> "check" && Kinds.on_vm form then Syntax.Threads.racy := false;
  (* (a VM image runs on any system) *)
  Syntax.Implicit_import.target :=
    (match form with Wasm -> Some "WebAssembly" | Image -> None | Native | Standalone -> if Sys.win32 then Some "Windows" else None);
  let small = Option.value o.small ~default:project.small in
  let inline = (project.release || cmd = "test") && not small && form <> Wasm in
  Opt.configure ~inline ~small ~command:o.no_opt ~project:project.opt;
  Lowering.Quick.enabled := Opt.quick_loops ();
  Semantic.Direct_fns.on := (project.release || cmd = "test") && not small && form <> Image
                            && Sys.getenv_opt "SNAKEHEAD_DIRECT_FNS" <> Some "0";
  Semantic.Quiet.on := Opt.branches ();
  let libs = Option.value (Option.bind (match o.libs with Some _ -> o.libs | None -> project.libs) Driver.Native.mode_of) ~default:Driver.Native.Auto in
  let proves = List.exists (fun r -> List.mem r o.reports) [ "effects"; "bounds"; "relations"; "ranges"; "escapes"; "rewrites" ] || !Semantic.Certificates.file <> None in
  if ((cmd = "build" || cmd = "run") && form = Image) || (cmd = "check" && not proves) then
    Semantic.Relations.standard := false;
  match cmd with
  | "check" -> check o ~project file
  | "hir" -> emit_hir o ?program ~project file
  | "cpp" -> emit_cpp o ?program ~project file
  | "run" -> run o ?program ~libs ~project file
  | "test" -> test o ~libs ~project ~given:tests file
  | _ -> if o.lib then library o ~libs ~project form file else build o ?program ~libs ~project form file

(* snakehead emit ast FILE: the parser's differential test reads it *)
let emit_ast o =
  let file = one_file ~cmd:"emit" o in
  if o.given <> [] || o.out <> None then wrong ~cmd:"emit" "ast takes no options";
  match Syntax.Dump.module_ (Syntax.Parse.module_ (Syntax.Parse.read_file file)) with
  | text -> print_endline text
  | exception Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file l msg); exit 1

(* The files of the standard modules (Driver.Library_units), which every command takes: `library-unit`, one module's, is what a process of
   the compiler runs for them, and `library-units [-o DIR]` makes all, beside the compiler, for a package of Snakehead *)
let compiler_of_files = if Compiler_digest.value = "" then "" else Driver.Tree_bytes.kind ^ Compiler_digest.value
let library_files () =
  match List.tl (Array.to_list Sys.argv) with
  | [ "library-unit"; options; root; name ] ->
    Semantic.Library_store.compiler := compiler_of_files;
    Driver.Library_units.write (Semantic.Library_store.options_of_text options) root name;
    exit 0
  | "library-units" :: ([] | [ "-o"; _ ] as rest) ->
    Semantic.Library_store.compiler := compiler_of_files;
    if Sys.win32 then Syntax.Implicit_import.target := Some "Windows";
    let root = match rest with [ _; d ] -> d | _ -> Driver.Library_units.beside in
    (match Driver.Library_units.write_all ~jobs:(max 1 (Unix.processors ())) root with
     | n, [] -> Printf.printf "%d modules: %s\n" n root; exit 0
     | _, failed -> prerr_endline ("snakehead library-units: failed: " ^ String.concat ", " failed); exit 1
     | exception (Failure m | Sys_error m) -> prerr_endline ("snakehead library-units: " ^ m); exit 1)
  | _ -> Driver.Library_units.use ~compiler:compiler_of_files

let run_command () =
  Driver.Kept_same.on ();
  Driver.Library_bytes.on ();
  library_files ();
  Driver.Loadable.version := Version.number;
  match List.tl (Array.to_list Sys.argv) with
  | [ "--version" ] -> print_endline ("snakehead " ^ Version.number)
  | [ ("--help" | "-h") ] -> print_string (Commands.general ())
  | [ "--help"; "internal" ] -> print_string (Commands.of_internal ())
  | [] -> prerr_string (Commands.general ()); exit 2
  | words ->
    let help, name, rest = match words with "--help" :: name :: _ -> (true, name, []) | name :: rest -> (false, name, rest) | [] -> (true, "", []) in
    let c = match Commands.find name, List.assoc_opt name Commands.renamed with
      | Some c, _ -> c
      | None, Some now -> wrong (Printf.sprintf "there is no command %s any more: %s" name now)
      | None, None -> wrong (Printf.sprintf "there is no command %s%s" name (Syntax.Options.near name (List.map (fun (c : Commands.command) -> c.name) Commands.table))) in
    if help then print_string (Commands.of_command c) else
    let o = parse_opts c rest in
    match name with
    | "annotate" -> annotate o
    | "fmt" -> fmt o
    | "symbolize" -> symbolize o
    | "merge-pgo" -> merge_pgo o
    | "stubgen" -> stubgen o
    | "repl" -> repl o
    | "prebuild" -> prebuild o
    | "emit" ->
      (match o.files with
       | ("cpp" | "hir" as what) :: files -> o.files <- files; of_program what o
       | "ast" :: files -> o.files <- files; emit_ast o
       | what :: _ -> wrong ~cmd:"emit" (Printf.sprintf "it writes cpp, hir or ast, not %s" what)
       | [] -> wrong ~cmd:"emit" "it needs what to write, cpp, hir or ast, and a FILE")
    | _ -> of_program name o
