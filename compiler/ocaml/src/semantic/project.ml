(* SPDX-License-Identifier: MIT *)
(* The project file, `snakehead.toml` or [tool.snakehead] of a `pyproject.toml` (docs/options.md), and the stub
   generator's files NAME.stubgen.py: Python of literals and two known calls, read by Snakehead's own
   parser and never executed. Paths are relative to the file that writes them. *)

module A = Syntax.Ast

let error = Syntax.Diag.error

(* -- literal values ------------------------------------------------------------- *)

type value =
  | VStr of string
  | VInt of int
  | VBool of bool
  | VNone
  | VList of value list
  | VDict of (string * value) list
  | VCall of string * (string * value) list  (** a known constructor: function(...) *)

let rec value (e : A.expr) : value =
  match e.desc with
  | A.Constant (A.Str s) -> VStr s
  | A.Constant (A.Int s) -> VInt (int_of_string s)
  | A.Constant (A.Bool b) -> VBool b
  | A.Constant A.None_ -> VNone
  | A.List xs | A.Tuple xs -> VList (List.map value xs)
  | A.Dict (ks, vs) ->
    VDict (List.map2 (fun (k : A.expr option) v ->
        match k with
        | Some { desc = A.Constant (A.Str s); _ } -> (s, value v)
        | _ -> error e.loc "dictionary keys must be strings") ks vs)
  | A.Call ({ desc = A.Name f; _ }, [], kws) -> VCall (f, keywords kws)
  | _ -> error e.loc "only literals (strings, numbers, lists, dicts) are allowed here"

and keywords (kws : A.keyword list) =
  List.map (fun (k : A.keyword) ->
      match k.arg with
      | Some n -> (n, value k.value)
      | None -> error k.kloc "** is not allowed here") kws

(* Each call of the file: (loc, function name, positional args, keywords). What Python needs to know the names is asked for too, so that
   the file is a program of CPython's that runs (cpython-compat/snakehead/stubs.py) *)
let calls path =
  let src = Syntax.Parse.read_file path in
  let m = Syntax.Parse.module_ src in
  let imported = ref [] in
  let known loc f = if not (List.mem f !imported) then error loc "%s is not imported: write `from snakehead.stubs import %s`" f f in
  let rec used (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Name f; loc; _ }, _, kws) -> known loc f; List.iter (fun (k : A.keyword) -> used k.value) kws
    | A.Dict (_, vs) | A.List vs | A.Tuple vs -> List.iter used vs
    | _ -> () in
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } -> None   (* a docstring *)
      | A.ImportFrom (Some "snakehead.stubs", names, 0) ->
        List.iter (fun (n : A.alias) ->
            if n.asname <> None || not (List.mem n.aname [ "stubgen"; "function" ]) then error s.sloc "snakehead.stubs has stubgen and function, which keep their names here";
            imported := n.aname :: !imported) names;
        None
      | A.Expr ({ desc = A.Call ({ desc = A.Name f; _ }, args, kws); loc; _ } as e) ->
        used e;
        Some (loc, f, List.map value args, keywords kws)
      | _ -> error s.sloc "%s is read, not run: it has `from snakehead.stubs import stubgen, function` and one call stubgen(...)" (Filename.basename path)) m.body

let str loc what = function VStr s -> s | _ -> error loc "%s must be a string" what
let strs loc what = function VList xs -> List.map (str loc what) xs | VStr s -> [ s ] | _ -> error loc "%s must be a list of strings" what
let bool_ loc what = function VBool b -> b | _ -> error loc "%s must be True or False" what

let resolve dir p = if Filename.is_relative p then Filename.concat dir p else p

(* -- NAME.stubgen.py -------------------------------------------------------------------- *)

type fnspec = { reenters : bool; allocates : bool; rename : string option;
                args : string option;  (** the parameter that is *args, a std::span<const T> *)
                keyword_only : string option;  (** the first parameter passed only by keyword *)
                optional : bool;  (** its result, a class pointer, may be null: `T | None` *)
                property : bool;  (** a method read as an attribute (it takes no arguments) *)
                setter : string option;
                    (** with property: the method of the same class (its unqualified name) that
                        `obj.name = v` calls *)
                no_override : string option;
                    (** a method script classes may not override, with why (the checker's message) *)
                noraise : bool
                    (** a method claimed @noraise (SPEC.md 5.2 B5): neither the host's
                        implementation nor a script override of it lets an exception out *) }

type stubspec = {
  spfile : string;
  header : string option;
  module_interface : string option;
  output : string;
  trace_output : string option;  (** the generated trace functions (SPEC.md 5.2 B3), which the build compiles *)
  descriptors : bool;  (** the classes' gc_type and descriptor are generated too, into trace_output *)
  attributes : bool;
      (** the classes' public value fields as attributes, their constructors as __init__, the API's
          variables of its class pointers as module variables, and parameters' default values *)
  module_name : string;
  namespace : string option;
  clang_args : string list;
  exclude : string list;
  functions : (string * fnspec) list;
}

let read_stub_file path : stubspec =
  let dir = Filename.dirname path in
  (* (an error there is of this file: Diag.file stays) *)
  let before = !Syntax.Diag.file in
  Syntax.Diag.file := path;
  let done_ (s : stubspec) = Syntax.Diag.file := before; s in
  match calls path with
  | [ (loc, "stubgen", [], kws) ] ->
    let get k = List.assoc_opt k kws in
    let req k = match get k with Some v -> v | None -> error loc "stubgen(...) needs %s=" k in
    List.iter (fun (k, _) ->
        if not (List.mem k [ "header"; "module_interface"; "output"; "trace_output"; "descriptors"; "attributes"; "module";
                             "namespace"; "clang_args"; "exclude"; "functions" ])
        then error loc "unknown stubgen argument %s" k) kws;
    let header = Option.map (fun v -> resolve dir (str loc "header" v)) (get "header") in
    let module_interface = Option.map (fun v -> resolve dir (str loc "module_interface" v)) (get "module_interface") in
    if (header = None) = (module_interface = None) then error loc "stubgen(...) needs header= or module_interface=, not both";
    let functions =
      match get "functions" with
      | None -> []
      | Some (VDict kvs) ->
        List.map (fun (name, v) ->
            match v with
            | VCall ("function", ks) ->
              List.iter (fun (k, _) -> if not (List.mem k [ "reenters"; "allocates"; "name"; "optional"; "property"; "setter"; "no_override"; "noraise"; "args"; "keyword_only" ]) then error loc "unknown function argument %s" k) ks;
              (name, { reenters = (match List.assoc_opt "reenters" ks with Some b -> bool_ loc "reenters" b | None -> false);
                       allocates = (match List.assoc_opt "allocates" ks with Some b -> bool_ loc "allocates" b | None -> false);
                       args = Option.map (str loc "args") (List.assoc_opt "args" ks);
                       keyword_only = Option.map (str loc "keyword_only") (List.assoc_opt "keyword_only" ks);
                       rename = Option.map (str loc "name") (List.assoc_opt "name" ks);
                       optional = (match List.assoc_opt "optional" ks with Some b -> bool_ loc "optional" b | None -> false);
                       property = (match List.assoc_opt "property" ks with Some b -> bool_ loc "property" b | None -> false);
                       setter = Option.map (str loc "setter") (List.assoc_opt "setter" ks);
                       no_override = Option.map (str loc "no_override") (List.assoc_opt "no_override" ks);
                       noraise = (match List.assoc_opt "noraise" ks with Some b -> bool_ loc "noraise" b | None -> false) })
            | _ -> error loc "functions values must be function(...)") kvs
      | Some _ -> error loc "functions= must be a dict"
    in
    done_ { spfile = path; header; module_interface;
      output = resolve dir (str loc "output" (req "output"));
      trace_output = Option.map (fun v -> resolve dir (str loc "trace_output" v)) (get "trace_output");
      descriptors =
        (match get "descriptors" with
         | Some v ->
           let d = bool_ loc "descriptors" v in
           if d && get "trace_output" = None then error loc "descriptors=True needs trace_output=, the file they are written to";
           d
         | None -> false);
      attributes = (match get "attributes" with Some v -> bool_ loc "attributes" v | None -> false);
      module_name = str loc "module" (req "module");
      namespace = Option.map (str loc "namespace") (get "namespace");
      clang_args = (match get "clang_args" with Some v -> strs loc "clang_args" v | None -> []);
      exclude = (match get "exclude" with Some v -> strs loc "exclude" v | None -> []);
      functions }
  | [] -> error A.no_loc "%s: expected one stubgen(...) call" path
  | (loc, _, _, _) :: _ -> error loc "a file for snakehead stubgen has one call stubgen(...)"

(* -- snakehead.toml ---------------------------------------------------------------- *)

(* The system snakehead.ffi's libraries are chosen for ([ffi.libraries]'s keywords) in a desktop
   build: the one the compiler runs on, which builds for it. A WebAssembly build takes the web=
   entry (Ffi.web). *)
let ffi_system () =
  if Sys.win32 then "windows"
  else if Syntax.Seen.file_exists "/System/Library/CoreServices" then "macos"
  else "linux"

(* A library of [ffi.libraries]: an entry with a directory part is a file of the project's, made
   absolute (with forward slashes; the loader turns them round on Windows); any other is a name
   the system's loader finds (ucrtbase.dll, libm.so.6), kept as written. *)
let ffi_library_path dir l =
  let is_path = String.contains l '/' || String.contains l (Char.chr 92) in
  if not is_path then l
  else begin
    let f = resolve dir l in
    let f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f in
    String.map (fun c -> if c = Char.chr 92 then '/' else c) f
  end

(* Which modules an option is of besides those that say so in a line of their own: every module of the program (dynamic = true in
   [build], --dynamic), or those named (dynamic = ["a", "b.c"], --dynamic=a,b.c) *)
type modules =
  | Marked
  | Every
  | Named of string list
  | Ruled of modules * (string list * bool) list  (** what [[overrides]] say of some modules: the last that names one holds *)
(* What the program's modules are written in where they do not say so themselves *)
type dialects = (Syntax.Dialect.t * modules) list

(* A group of modules with settings of its own: [[overrides]] *)
type override = {
  modules : string list;  (** a.b, or a.* for a and all below it (Syntax.Diag.names_module) *)
  o_dynamic : bool option;
  o_lints : (Syntax.Diag.tag * Syntax.Diag.mode) list;
  o_pedantic : bool option;
}

(* What [profile.NAME] says; what it does not say is as in the profile that it inherits *)
type level = Plain  (** 0: quick to compile *) | Speed  (** 3 *) | Size  (** "s" *)
type profile = {
  inherits : string option;
  level : level option;
  p_cpu : string option;  (** the processor it is for *)
  apart : bool option;  (** separate-methods: compiled in their module alone *)
  debug : string option;  (** the debug information: full, lines or none; None: as the toolchain has it *)
  checks : bool option;  (** the runtime's debug checks *)
}

let no_profile = { inherits = None; level = None; p_cpu = None; apart = None; debug = None; checks = None }

(* A program that the project names: [bin.NAME] *)
type bin = { bname : string; bpath : string; bkeys : Syntax.Toml.table  (** path, and what it says otherwise than [build] *) }

(* The files an executable is packed in *)
let packs = Syntax.Options.(choices (Option.get (find "pack")))

(* [application]: what a packed program says of itself to the system it is installed on *)
type application = {
  name : string option;  (** as people read it: "Star Chart" *)
  identifier : string option;  (** "org.example.starchart" *)
  version : string option;
  icon : string option;  (** a PNG file of 512 or 1024 pixels a side *)
  terminal : bool;  (** it is used in a terminal *)
  data : string list;
      (** files and directories laid beside a program that is built to be moved, named from the
          project file's directory, with / between their parts: where __file__ finds them *)
}

let no_application = { name = None; identifier = None; version = None; icon = None; terminal = false; data = [] }

(* Letters, digits, - and . between: what every system takes as an identifier *)
let is_identifier s =
  let parts = String.split_on_char '.' s in
  List.length parts > 1
  && List.for_all (fun p -> p <> "" && String.for_all (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '-') p) parts
(* Which rewrites of the HIR run (docs/design/hir-opt.md): all, none, or those named *)
type opt = Opt_all | Opt_none | Opt_only of string list

(* Which of the program's own modules a host finds by name (modules in [exports]; Register_cpp) *)
type register = Reg_none | Reg_all | Reg_modules of string list

type t = {
  pfile : string option;
  bins : bin list;
  overrides : override list;
  pack : string list;  (** pack = "appimage" in [build], or a list: those of [packs] that snakehead build makes; none: file *)
  application : application option;
  vm : bool;  (** vm = true in [build]: snakehead build makes an image for the register VM (docs/design/build-kinds.md) *)
  standalone : bool;  (** vm = true, standalone = true in [build]: one file of the VM and the image *)
  run_native : bool;  (** native = true in [run]: snakehead run compiles the program to C++, as with --native; --vm goes back *)
  target : string option;  (** target = "wasm" in [build]: compiled from C++ for WebAssembly *)
  given : (Syntax.Options.t * string option) list;  (** the options that [build] gives, as the command line has them *)
  entry : string option;  (** the C++ function the generated main calls *)
  runner : string option;
      (** a host function the generated main hands the entry to, runner(entry, argc, argv,
          program) instead of snakehead::run_main(entry, argc, argv): an engine that owns main
          (SPEC.md 9.3 rule 2) *)
  source_path : bool;
      (** with runner=: program is the first module's source file (absolute), for a development
          build that finds the game's files next to it; otherwise nullptr *)
  main : string option;  (** a hand-written translation unit with main() instead *)
  sources : string list;  (** host C++: module interfaces first, then the rest, as listed *)
  stubs : stubspec list;
  paths : string list;
      (** more directories to find the program's modules in, after its own; the standard modules' last (Stdmods) *)
  modules : bool;  (** C++20 modules, or (the default) headers and sources: cxx-modules = true in [build] *)
  include_dirs : string list;  (** more directories the program's C++ is compiled with: -I (/I) *)
  defines : string list;  (** more macros it is compiled with: NAME or NAME=VALUE, as -D (/D) *)
  libraries : string list;  (** more libraries it is linked with: a path, or a name the linker finds *)
  static_cxx : bool;  (** the C++ standard library linked into the program: static-cxx = true in [build] *)
  profiles : (string * profile) list;  (** [profile.NAME] *)
  profile : string option;  (** profile in [build] or [bin.NAME] *)
  built : string * profile;  (** the profile of this build, with all that it inherits (choose_profile) *)
  checked : bool;  (** whether debug-checks = true is written in the profile, or in one that it inherits *)
  interrupt_checks : bool;  (** interrupt-checks = false in [build]: under a host, a running script cannot be interrupted *)
  fma : bool;  (** fma = true in [build]: x * y + z of floats in one expression may be rounded once (the program's own modules, compiled to C++) *)
  each_file : bool;  (** each-file = true in [test]: a process for each test file *)
  go_on : bool;  (** continue-on-collection-errors = true in [test] *)
  vm_path : string option;  (** path in [vm]: the shvm to use *)
  release : bool;  (** whether that one optimises *)
  small : bool;  (** ... for size before speed *)
  int_size : Syntax.Int_mode.size option;
      (** int = "big" | "native" | 64 | 32 in [build] *)
  hash_seed : int option;
      (** hash-seed in [build]: the seed of the hashes of strs and bytes, a constant of a program compiled to C++ *)
  host_threads : bool;
      (** threads = true in [host] (--host-threads): threads of the host's run the program's code,
          so what is proven of an object holds only of one no other thread can reach (Relations) *)
  host_shares : bool;
      (** shares = true in [host] (--host-shares): the host makes objects of the program any thread's
          (Handle::share, begin_sharing), so none is proven to be one thread's own (Thread_types) *)
  host_enters : bool;
      (** enters = true in [host] (--host-enters): the host uses the program's objects inside its entries and by
          Handles alone, on its main thread too (docs/hosts.md) *)
  register : register;
      (** modules = true in [exports], or a list of modules' Python names: a record of their public functions and
          classes for a host (docs/hosts.md) *)
  refuse : string list;
      (** refuse in [load]: standard modules that the modules which the program loads while it runs may not import *)
  open_exports : modules;
      (** open = true in [exports], or a list of modules' Python names: of those that register= names, the ones
          whose containers a module loaded while the program runs may put anything in, whatever their hints say (Syntax.Open_containers) *)
  load_native : bool option;
      (** native = false in [load]: the program loads no modules that are compiled to C++ (Driver.Loadable), which nothing can check. None: it
          loads them where they are supported; True: a build where they are not is an error *)
  pedantic : bool;  (** pedantic = true in [lints] (--pedantic=off overrides it) *)
  warnings : (Syntax.Diag.tag * Syntax.Diag.mode) list;
      (** warnings(always_raises="error", ...): the mode of a tag, which the tag's own option overrides *)
  opt : opt;  (** the rewrites of the HIR (docs/design/hir-opt.md): opt in [build] *)
  dialects : dialects;
  notices : string list;
      (** the hosts' third-party notices (text files): snakehead build appends them to the
          runtime's in the THIRD-PARTY-NOTICES.txt it writes beside the program *)
  ffi_libraries : (string * ((string * string) list * string option)) list;
      (** snakehead.ffi's libraries, [ffi.libraries]: the key a cffi build file's
          set_source(libraries=[...]) names, each system's entry (windows, linux, macos, web) and
          the one for every other system; an entry is an absolute path or a name the system's
          loader finds (ffi_library_path) *)
  cffi_modules : string list;  (** snakehead.ffi's build files, absolute: build-files in [ffi] *)
  libs : string option;
      (** where the C libraries of standard modules come from (Driver.Native): c-libs = "auto" |
          "system" | "static" | "source" in [build] *)
  gc : string option;  (** the collector, of the VM and of a program compiled to C++: gc = "mini" in [build] *)
  racy : bool;  (** threads = "racy" in [build]: no locks in a program that imports threading *)
  files : bool option;
      (** files = true | false in [build]: whether the program has open() and the modules of the operating
          system ([has_files]) *)
  vm_profile : string option;
      (** the register VM's options by profile: preset = "desktop" | "mcu" | "mcu-fast" in [vm]
          (runtime/vm/profiles.py; shvm's default is desktop) *)
  vm_options : string list;
      (** the VM's options over the profile's: [vm], each
          NAME=VALUE of runtime/vm/profiles.py (image, quicken, caches, hot_sram, dispatch) *)
}

let empty = { pfile = None; bins = []; overrides = []; given = []; pack = []; application = None; vm = false; standalone = false; target = None; run_native = false; gc = None; racy = false; entry = None; runner = None; source_path = false; main = None; sources = []; stubs = []; paths = Stdmods.search_dirs (); modules = false;
          include_dirs = []; defines = []; libraries = []; profiles = []; profile = None; built = ("dev", { no_profile with level = Some Plain; debug = None; checks = Some true }); checked = false; interrupt_checks = true; fma = false; each_file = false; go_on = false; vm_path = None; release = false; static_cxx = false; small = false; int_size = None; hash_seed = None; host_threads = false; host_shares = false; host_enters = false; register = Reg_none; refuse = []; open_exports = Marked; load_native = None; pedantic = false; warnings = []; dialects = []; opt = Opt_all; notices = []; ffi_libraries = []; cffi_modules = []; files = None; libs = None; vm_profile = None; vm_options = [] }

(* The modules of --dynamic=NAME[,NAME] *)
let dynamic_named text = Named (List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' text)))

(* [d], and the modules [names] too *)
let rec also d names = match d with
  | Marked -> Named names
  | Named ns -> Named (ns @ names)
  | Every -> Every
  | Ruled (d, rules) -> Ruled (also d names, rules @ [ (names, true) ])

let rec modules_key = function
  | Marked -> "marked" | Every -> "every" | Named ns -> String.concat "," ns
  | Ruled (d, rules) -> String.concat ";" (modules_key d :: List.map (fun (ms, on) -> String.concat "," ms ^ (if on then "=on" else "=off")) rules)
(* (for a cache's key: "python=every", "python=a,b") *)
let dialects_key (ds : dialects) =
  String.concat " " (List.filter_map (fun (d, m) -> if m = Marked then None else Some (Syntax.Dialect.name d ^ "=" ^ modules_key m)) ds)
(* Which modules are written in [d]; ... [d] for [m] alone *)
let said_of d (ds : dialects) = Option.value (List.assoc_opt d ds) ~default:Marked
let with_dialect d m (ds : dialects) : dialects = List.sort compare ((d, m) :: List.remove_assoc d ds)

(* The installed package that a path is in: its parts, to the name after site-packages; None: in none *)
let installed path =
  let parts = List.filter (fun p -> p <> "" && p <> ".") (String.split_on_char '/' (String.map (fun c -> if c = '\\' then '/' else c) path)) in
  let rec upto before = function
    | [] -> None
    | p :: rest -> (match upto (p :: before) rest with
        | Some found -> Some found
        | None when p = "site-packages" || p = "dist-packages" -> Some (List.rev (List.filteri (fun i _ -> i = 0) rest @ (p :: before)))
        | None -> None) in
  upto [] parts

(* The first module of the program being compiled (Front.load_program): where that is an installed package's, the
   package is the program *)
let main_path = ref ""

(* Whether a module found at [path] is the program's: no standard module, nor one of an installed package *)
let own_module path =
  not (Stdmods.in_dir path) && (match installed path with None -> true | package -> package = installed !main_path)

(* Whether the module [name], a file at [path], is among [d] *)
let rec takes d ~name ~path =
  match d with
  | Marked -> false
  | Every -> own_module path
  | Named ns -> List.mem name ns
  | Ruled (d, rules) ->
    (match List.find_opt (fun (ms, _) -> Syntax.Diag.names_module ms name) (List.rev rules) with
     | Some (_, on) -> on
     | None -> takes d ~name ~path)
(* What the module [name], a file at [path], is written in by the options; None: they do not say *)
let dialect_of (ds : dialects) ~name ~path = Option.map fst (List.find_opt (fun (_, m) -> takes m ~name ~path) ds)

(* Whether the build's program has files: as files in [build] says; else one with a generated main
   does, and one that runs under a host has the host's (docs/design/files.md) *)
let has_files (p : t) = Option.value p.files ~default:(p.main = None && p.runner = None)

(* Whether C++ that is not Snakehead's is part of the program: it may have threads that run the program's code. *)
(* --host-shares *)
let host_shares = ref false
(* --host-enters *)
let host_enters = ref false

let has_host p = p.entry <> None || p.runner <> None || p.main <> None || p.sources <> [] || p.stubs <> [] || p.libraries <> [] || p.cffi_modules <> []

(* Whether the program has a host that says it shares no object of it *)
let host_keeps p = has_host p && not (p.host_shares || !host_shares || p.host_threads || !Relations.host_threads)

(* Whether it has one that says it keeps to its entries *)
let enters p = has_host p && (p.host_enters || !host_enters)

(* -- snakehead.toml -------------------------------------------------------------------- *)

module T = Syntax.Toml

(* What reads a value, each with the key as the message names it *)
let wants what key (v : T.value) = error v.loc "%s takes %s, not %s" key what (T.kind v)
let t_str key (v : T.value) = match v.d with T.String s -> s | _ -> wants "a string" key v
let t_bool key (v : T.value) = match v.d with T.Bool b -> b | _ -> wants "true or false" key v
let t_strs key (v : T.value) = match v.d with
  | T.Array vs -> List.map (fun (x : T.value) -> match x.d with T.String s -> s | _ -> error x.loc "%s takes an array of strings, and %s is in it" key (T.kind x)) vs
  | _ -> wants "an array of strings" key v
let t_table key (v : T.value) = match v.d with T.Table t -> t | _ -> wants "a table" key v
let one_of vs key v =
  let s = t_str key v in
  if not (List.mem s vs) then error v.T.loc "%s takes %s, not %S" key (Syntax.Options.either (List.map (Printf.sprintf "%S") vs)) s;
  s
(* true, false, or the names of modules *)
let t_modules key (v : T.value) = match v.d with
  | T.Bool true -> Every
  | T.Bool false -> Marked
  | T.Array (_ :: _) -> Named (t_strs key v)
  | _ -> error v.loc "%s takes true, false or an array with the names of modules" key

(* The keys of a table, each with what it does; another is an error, with the nearest of them. [at]: the table's name *)
let each_key at (known : (string * (string -> T.value -> unit)) list) (t : T.table) =
  List.iter (fun (f : T.field) ->
      match List.assoc_opt f.key known with
      | Some set -> set (if at = "" then f.key else Printf.sprintf "%s in [%s]" f.key at) f.value
      | None ->
        let names = List.map fst known in
        error f.at "there is no %s in %s%s" f.key (if at = "" then "the project file" else "[" ^ at ^ "]")
          (match Syntax.Options.near f.key names with "" -> ": it has " ^ String.concat ", " names | near -> near)) (T.fields t)

(* What the option [name] says as the command line has it, for `check --report=options` *)
let option_of name (v : T.value) = match Syntax.Options.find name, v.d with
  | Some o, T.Bool true -> [ (o, None) ]
  | Some ({ values = Syntax.Options.Switch; _ } as o), T.Bool false -> [ (o, Some "off") ]
  | Some o, T.String s -> [ (o, Some s) ]
  | Some o, T.Int n -> [ (o, Some (string_of_int n)) ]
  | Some o, T.Array vs -> [ (o, Some (String.concat "," (List.filter_map (fun (x : T.value) -> match x.d with T.String s -> Some s | _ -> None) vs))) ]
  | _ -> []

(* [p], whose file says this of the option [name], and nothing that it said of it before *)
let saying (p : t) name said = { p with given = List.filter (fun ((o : Syntax.Options.t), _) -> o.name <> name) p.given @ said }

(* pack's names, which stand once each *)
let t_packs key (v : T.value) =
  let ps = match v.d with T.String s -> [ s ] | _ -> t_strs key v in
  List.iter (fun k -> if not (List.mem k packs) then
                error v.loc "%s takes %s, or an array of them, not %S" key (Syntax.Options.either (List.map (Printf.sprintf "%S") packs)) k) ps;
  if ps = [] then error v.loc "%s takes at least one packing" key;
  List.fold_left (fun acc k -> if List.mem k acc then acc else acc @ [ k ]) [] ps

(* [lints]: pedantic, and a level for each tag *)
let lints at (p : (Syntax.Diag.tag * Syntax.Diag.mode) list ref) pedantic t =
  each_key at (("pedantic", fun key v -> pedantic (t_bool key v))
               :: List.map (fun (k : Syntax.Diag.kind) ->
                   (k.name, fun key v ->
                      match Syntax.Diag.mode_named (one_of [ "error"; "warn"; "off" ] key v) with
                      | Some mode -> p := (k.tag, mode) :: List.remove_assoc k.tag !p
                      | None -> ())) Syntax.Diag.kinds) t

(* The keys of [build], which a [bin.NAME] has too: there they win *)
let build_keys dir (p : t ref) =
  let plain name set = (name, fun key v -> p := saying (set key v) name (option_of name v)) in
  [ plain "vm" (fun key v -> { !p with vm = t_bool key v });
    plain "standalone" (fun key v -> { !p with standalone = t_bool key v });
    plain "target" (fun key v -> { !p with target = Some (one_of Syntax.Options.(choices (Option.get (find "target"))) key v) });
    plain "pack" (fun key v -> { !p with pack = t_packs key v });
    plain "profile" (fun key v -> { !p with profile = Some (t_str key v) });
    plain "int" (fun key v -> { !p with int_size = Some (match v.d with
        | T.Int (32 | 64 as n) -> Syntax.Int_mode.Bits n
        | T.String "big" -> Big
        | T.String "native" -> Native
        | _ -> error v.loc "%s takes \"big\", \"native\", 64 or 32" key) });
    plain "dynamic" (fun key v -> { !p with dialects = with_dialect Syntax.Dialect.Python (t_modules key v) !p.dialects });
    plain "gc" (fun key v -> { !p with gc = Some (one_of Syntax.Options.(choices (Option.get (find "gc"))) key v) });
    plain "threads" (fun key v -> { !p with racy = one_of [ "racy"; "atomic" ] key v = "racy" });
    plain "hash-seed" (fun key v -> { !p with hash_seed = (match v.d with
        | T.Int n when n >= 0 && n <= 0xFFFF_FFFF -> Some n
        | _ -> error v.loc "%s takes a number, 0 to 4294967295" key) });
    ("files", fun key v -> p := { !p with files = Some (t_bool key v) });
    ("paths", fun key v -> p := { !p with paths = List.map (resolve dir) (t_strs key v) @ Stdmods.search_dirs () });
    plain "c-libs" (fun key v -> { !p with libs = Some (one_of Syntax.Options.(choices (Option.get (find "c-libs"))) key v) });
    plain "cxx-modules" (fun key v -> { !p with modules = t_bool key v });
    plain "static-cxx" (fun key v -> { !p with static_cxx = t_bool key v });
    ("fma", fun key v -> p := { !p with fma = t_bool key v });
    ("interrupt-checks", fun key v -> p := { !p with interrupt_checks = t_bool key v });
    ("opt", fun key v ->
        let opt = match v.d with
          | T.Bool true -> Opt_all | T.Bool false -> Opt_none | T.Array _ -> Opt_only (t_strs key v)
          | _ -> error v.loc "%s takes true, false or an array with the rewrites' names" key in
        p := saying { !p with opt } "no-opt" (if opt = Opt_none then option_of "no-opt" { v with d = T.Bool true } else [])) ]

(* [profile.NAME], over what is said of it already *)
let profile_keys (p : profile ref) =
  [ ("inherits", fun key (v : T.value) -> p := { !p with inherits = Some (t_str key v) });
    ("opt-level", fun key (v : T.value) ->
        let level = match v.d with
          | T.Int 0 -> Plain | T.Int 3 -> Speed | T.String "s" -> Size
          | _ -> error v.loc "%s takes 0 (quick to compile), 3 (for speed) or \"s\" (for size)" key in
        p := { !p with level = Some level });
    ("debug", fun key v -> p := { !p with debug = Some (one_of [ "full"; "lines"; "none" ] key v) });
    ("debug-checks", fun key v -> p := { !p with checks = Some (t_bool key v) });
    ("cpu", fun key v -> p := { !p with p_cpu = Some (t_str key v) });
    ("separate-methods", fun key v -> p := { !p with apart = Some (t_bool key v) }) ]

(* The profiles that are there without being written, and what they inherit *)
let own_profiles = [ ("dev", None); ("release", None); ("test", Some "release") ]

let profiles_of (p : t) (t : T.table) =
  List.fold_left (fun all (f : T.field) ->
      let r = ref (Option.value (List.assoc_opt f.key all) ~default:no_profile) in
      each_key ("profile." ^ f.key) (profile_keys r) (t_table ("[profile." ^ f.key ^ "]") f.value);
      (match List.assoc_opt f.key own_profiles, !r.inherits with
       | Some None, Some _ -> error f.at "[profile.%s] inherits nothing: it is what others inherit" f.key
       | None, None -> error f.at "[profile.%s] needs inherits, the profile that it is like: inherits = \"release\"" f.key
       | _ -> ());
      (f.key, !r) :: List.remove_assoc f.key all) p.profiles (T.fields t)

(* [p] built in the profile [name]. *)
let choose_profile (p : t) name =
  let first a b = match a with Some _ -> a | None -> b in
  let rec whole seen name =
    if List.mem name seen then failwith (Printf.sprintf "[profile.%s] inherits itself: %s" name (String.concat ", " (List.rev (name :: seen))));
    let own = List.assoc_opt name p.profiles in
    let q = Option.value own ~default:no_profile in
    match q.inherits, List.assoc_opt name own_profiles with
    | None, None ->
      let names = List.sort_uniq compare (List.map fst own_profiles @ List.map fst p.profiles) in
      failwith (Printf.sprintf "there is no profile %s%s" name
                  (match Syntax.Options.near name names with
                   | "" -> Printf.sprintf ": there is %s%s" (String.concat ", " names) (if p.pfile = None then "" else "; write [profile." ^ name ^ "] for another")
                   | near -> near))
    | None, Some None -> { q with inherits = Some name }   (* (the one at the root) *)
    | Some above, _ | None, Some (Some above) ->
      let a = whole (name :: seen) above in
      { inherits = a.inherits; level = first q.level a.level; p_cpu = first q.p_cpu a.p_cpu; apart = first q.apart a.apart; debug = first q.debug a.debug; checks = first q.checks a.checks } in
  let q = whole [] name in
  let dev = q.inherits = Some "dev" in
  let level = Option.value q.level ~default:(if dev then Plain else Speed) in
  if level = Plain && (q.p_cpu <> None || q.apart = Some true) then
    failwith (Printf.sprintf "the profile %s has %s, which is of an optimised build, and its opt-level is 0" name (if q.p_cpu <> None then "cpu" else "separate-methods"));
  let debug = q.debug <> Some "none" in
  (* (the checks of a dev build are read by its lines) *)
  let checks = Option.value q.checks ~default:(dev && debug) in
  { p with built = (name, { q with level = Some level; checks = Some checks }); checked = q.checks = Some true; release = level <> Plain; small = level = Size }

let vm_keys dir (p : t ref) =
  let add name value =
    p := { !p with vm_options = List.filter (fun o -> not (String.starts_with ~prefix:(name ^ "=") o)) !p.vm_options @ [ name ^ "=" ^ value ] } in
  let on name = (name, fun key v -> add (String.map (fun c -> if c = '-' then '_' else c) name) (if t_bool key v then "on" else "off")) in
  [ ("path", fun key v -> p := { !p with vm_path = Some (resolve dir (t_str key v)) });
    ("preset", fun key v -> p := { !p with vm_profile = Some (one_of [ "desktop"; "mcu"; "mcu-fast" ] key v) });
    ("image", fun key v -> add "image" (one_of [ "ram"; "flash" ] key v)); on "quicken"; on "caches"; on "hot-sram";
    ("dispatch", fun key v -> add "dispatch" (one_of [ "goto"; "switch" ] key v)) ]

(* NAME or NAME=VALUE, of -D *)
let macro key (v : T.value) =
  let d = t_str key v in
  let name = match String.index_opt d '=' with Some k -> String.sub d 0 k | None -> d in
  let ident = name <> "" && not (name.[0] >= '0' && name.[0] <= '9')
              && String.for_all (fun c -> c = '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) name in
  if not ident then error v.loc "%s takes NAME or NAME=VALUE, not %S" key d;
  d

let has_directory l = String.contains l '/' || String.contains l (Char.chr 92)

let host_keys dir (p : t ref) =
  let files key v = List.map (resolve dir) (t_strs key v) in
  let internal name set = (name, fun key v -> p := saying (set (t_bool key v)) ("host-" ^ name) (option_of ("host-" ^ name) v)) in
  [ ("main", fun key v -> p := { !p with main = Some (resolve dir (t_str key v)) });
    ("runner", fun key v -> p := { !p with runner = Some (t_str key v) });
    ("entry", fun key v -> p := { !p with entry = Some (t_str key v) });
    ("source-path", fun key v -> p := { !p with source_path = t_bool key v });
    ("sources", fun key v -> p := { !p with sources = files key v });
    ("stubs", fun key v -> p := { !p with stubs = List.map read_stub_file (files key v) });
    ("include-dirs", fun key v -> p := { !p with include_dirs = files key v });
    ("defines", fun key v ->
        ignore (t_strs key v);
        p := { !p with defines = (match v.d with T.Array vs -> List.map (macro key) vs | _ -> []) });
    (* (one with a directory part is a file of the project's; any other (m, ws2_32.lib) is a name for the linker) *)
    ("libraries", fun key v -> p := { !p with libraries = List.map (fun l -> if has_directory l then resolve dir l else l) (t_strs key v) });
    ("notices", fun key v -> p := { !p with notices = files key v });
    internal "threads" (fun on -> { !p with host_threads = on });
    internal "shares" (fun on -> { !p with host_shares = on });
    internal "enters" (fun on -> { !p with host_enters = on }) ]

(* [ffi]: the cffi build files, as setuptools' cffi_modules= names them ("x_build.py:ffibuilder" is read too), and the library
   that each key of their libraries=[...] names: one for every system, or a table with one for each (web: a static library,
   which a WebAssembly build links) and `default` for the others *)
let ffi_keys dir (p : t ref) =
  [ ("build-files", fun key v ->
        let files = List.map (fun f ->
            let f = match String.rindex_opt f ':' with
              | Some k when k > 1 && Filename.check_suffix (String.sub f 0 k) ".py" -> String.sub f 0 k
              | _ -> f in
            let f = resolve dir f in
            if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f) (t_strs key v) in
        p := { !p with cffi_modules = files });
    ("libraries", fun key v ->
        p := { !p with ffi_libraries = List.map (fun (f : T.field) ->
            let library key v = ffi_library_path dir (t_str key v) in
            match f.value.d with
            | T.String _ -> (f.key, ([], Some (library f.key f.value)))
            | T.Table t ->
              let entries = ref [] and common = ref None in
              each_key ("ffi.libraries." ^ f.key)
                (("default", fun key v -> common := Some (library key v))
                 :: List.map (fun s -> (s, fun key v -> entries := !entries @ [ (s, library key v) ])) [ "windows"; "linux"; "macos"; "web" ]) t;
              (f.key, (!entries, !common))
            | _ -> error f.value.loc "%s in [ffi.libraries] takes a library (a path or a name), or a table with windows, linux, macos, web or default" f.key) (T.fields (t_table key v)) }) ]

(* [package]: the version in pyproject.toml's [project] *)
let application_keys dir ~package (a : application ref) =
  let text key (v : T.value) =
    let s = t_str key v in
    if s = "" || String.exists (fun c -> Char.code c < 32) s then error v.loc "%s must be a line of text" key;
    Some s in
  [ ("name", fun key v -> a := { !a with name = text key v });
    ("identifier", fun key v ->
        let i = text key v in
        if not (is_identifier (Option.get i)) then
          error v.loc "%s must be names with dots between, of letters, digits and -, as org.example.app" key;
        a := { !a with identifier = i });
    ("version", fun key v ->
        if package <> None then error v.loc "%s: the version is in [project] of pyproject.toml already, and stands once: leave it out here" key;
        a := { !a with version = text key v });
    ("icon", fun key v -> a := { !a with icon = Some (resolve dir (t_str key v)) });
    ("data", fun key v ->
        a := { !a with data = List.map (fun d ->
            let d = String.map (fun c -> if c = '\\' then '/' else c) d in
            let parts = List.filter (fun p -> p <> "" && p <> ".") (String.split_on_char '/' d) in
            if parts = [] || List.mem ".." parts || not (Filename.is_relative d) || String.contains d ':' then
              error v.loc "%s takes files and directories inside the project file's directory, not %S" key d;
            let d = String.concat "/" parts in
            if not (Syntax.Seen.file_exists (Filename.concat dir d)) then error v.loc "%s names %s, which does not exist" key d;
            d) (t_strs key v) });
    ("terminal", fun key v -> a := { !a with terminal = t_bool key v }) ]

(* [[overrides]]: what holds for some modules alone *)
let override at (t : T.table) : override =
  let modules = ref [] and dynamic = ref None and levels = ref [] and pedantic = ref None in
  each_key "[overrides]" [
    ("module", (fun key v ->
         modules := (match v.d with T.String s -> [ s ] | _ -> t_strs key v);
         List.iter (fun m ->
             let name = if String.ends_with ~suffix:".*" m then String.sub m 0 (String.length m - 2) else m in
             if name = "" || String.contains name '*' then error v.loc "%s takes a module's name (a.b), or with .* after it that module and all below it, not %S" key m) !modules));
    ("dynamic", (fun key v -> dynamic := Some (t_bool key v)));
    ("lints", (fun key v -> lints "overrides.lints" levels (fun b -> pedantic := Some b) (t_table key v))) ] t;
  if !modules = [] then error at "[[overrides]] needs module, the names of modules";
  { modules = !modules; o_dynamic = !dynamic; o_lints = !levels; o_pedantic = !pedantic }

(* [bin.NAME] *)
let bin dir (f : T.field) =
  let t = t_table f.key f.value in
  let path = match T.find t "path" with
    | Some p -> resolve dir (t_str (Printf.sprintf "path in [bin.%s]" f.key) p.value)
    | None -> error f.at "[bin.%s] needs path, the program's file" f.key in
  { bname = f.key; bpath = path; bkeys = t }

let check_build loc (p : t) =
  if p.standalone && not p.vm then error loc "standalone goes with vm = true: a program compiled to C++ is one file already";
  if p.vm && p.target <> None then error loc "vm and target: a program is an image for the VM, or compiled to C++";
  if p.entry <> None && p.main <> None then error loc "[host] takes entry or main, not both";
  if p.runner <> None && p.main <> None then error loc "[host] takes runner or main, not both";
  if p.source_path && p.runner = None then error loc "source-path in [host] goes with runner"

(* [f] with errors said to be in the file [path] *)
let within path f =
  let before = !Syntax.Diag.file in
  let here = Sys.getcwd () ^ "/" in
  Syntax.Diag.file := (if String.starts_with ~prefix:here path then String.sub path (String.length here) (String.length path - String.length here) else path);
  let r = f () in
  Syntax.Diag.file := before;
  r

(* What a file holds for Snakehead: all of a snakehead.toml, and [tool.snakehead] of a pyproject.toml, where it has one *)
let is_pyproject path = Filename.basename path = "pyproject.toml"
let settings path : T.table option = within path @@ fun () ->
  let t = T.read (Syntax.Seen.read_file path) in
  if not (is_pyproject path) then Some t
  else match T.find t "tool" with
    | Some { value = { d = T.Table tools; _ }; _ } -> Option.map (fun (f : T.field) -> t_table "tool.snakehead" f.value) (T.find tools "snakehead")
    | _ -> None

(* The version that [project] of the pyproject.toml in [dir] has *)
let package_version dir =
  let path = Filename.concat dir "pyproject.toml" in
  if not (Syntax.Seen.file_exists path) then None
  else within path @@ fun () ->
    match T.find (T.read (Syntax.Seen.read_file path)) "project" with
    | Some { value = { d = T.Table t; _ }; _ } ->
      (match T.find t "version" with Some { value = { d = T.String v; _ }; _ } -> Some v | _ -> None)
    | _ -> None

(* [p] as the keys of [bin.NAME] have it, over those of [build] *)
let with_bin (p : t) b =
  let p' = ref p in
  each_key ("bin." ^ b.bname) (("path", fun _ _ -> ()) :: build_keys (Filename.dirname (Option.value p.pfile ~default:"")) p') b.bkeys;
  !p'

(* The tables of a project file, into [p] *)
let tables dir (p : t ref) =
  let table name keys = (name, fun key v -> each_key name (keys ()) (t_table key v)) in
  [
    table "build" (fun () -> build_keys dir p);
    table "run" (fun () -> [ ("native", fun key v -> p := { !p with run_native = t_bool key v }) ]);
    table "test" (fun () -> [
          ("each-file", (fun key v -> p := { !p with each_file = t_bool key v }));
          ("continue-on-collection-errors", (fun key v -> p := { !p with go_on = t_bool key v })) ]);
    ("profile", (fun key v -> p := { !p with profiles = profiles_of !p (t_table key v) }));
    table "exports" (fun () -> [
          ("modules", (fun key v ->
               p := { !p with register = (match t_modules key v with Every -> Reg_all | Named ns -> Reg_modules ns | _ -> Reg_none) }));
          ("open", fun key v -> p := saying { !p with open_exports = t_modules key v } "open-exports" (option_of "open-exports" v)) ]);
    table "load" (fun () -> [
          ("native", (fun key v -> p := { !p with load_native = Some (t_bool key v) }));
          ("refuse", fun key v -> p := { !p with refuse = t_strs key v }) ]);
    ("lints", (fun key v ->
         let levels = ref !p.warnings and t = t_table key v in
         lints "lints" levels (fun b -> p := { !p with pedantic = b }) t;
         p := { !p with warnings = !levels };
         List.iter (fun (f : T.field) ->
             let name = if f.key = "pedantic" then "pedantic" else f.key ^ "-warnings" in
             p := saying !p name (option_of name f.value)) (T.fields t)));
    ("overrides", (fun key v -> match v.d with
         | T.Tables ts -> p := { !p with overrides = !p.overrides @ List.rev_map (override v.loc) ts.all }
         | _ -> error v.loc "%s is written [[%s]], once for each group of modules" key key));
    table "host" (fun () -> host_keys dir p);
    table "ffi" (fun () -> ffi_keys dir p);
    table "vm" (fun () -> vm_keys dir p);
    ("application", (fun key v ->
         let package = package_version dir in
         let was = Option.value !p.application ~default:no_application in
         let a = ref { was with version = (match package with Some _ -> package | None -> was.version) } in
         each_key "application" (application_keys dir ~package a) (t_table key v);
         p := { !p with application = Some !a })) ]

let read path : t =
  let dir = Filename.dirname path in
  let p = ref { empty with pfile = Some path } in
  let t = match settings path with
    | Some t -> t
    | None -> failwith (path ^ " has no [tool.snakehead]") in
  within path @@ fun () ->
  each_key "" (tables dir p @ [ ("bin", fun key v -> p := { !p with bins = List.map (bin dir) (T.fields (t_table key v)) }) ]) t;
  check_build A.no_loc !p;
  (* (a program's own keys are read when it is chosen: here for their errors) *)
  List.iter (fun b -> ignore (with_bin !p b)) !p.bins;
  (* one stub file per Python module *)
  let rec dups = function
    | [] -> ()
    | s :: rest ->
      (match List.find_opt (fun o -> o.module_name = s.module_name) rest with
       | Some o -> failwith (Printf.sprintf "module %s is generated by both %s and %s" s.module_name s.spfile o.spfile)
       | None -> ());
      dups rest
  in
  dups !p.stubs;
  !p

(* The rules of [[overrides]] for dynamic code, over what [build] or the program's own table says *)
let ruled (p : t) =
  match List.filter_map (fun (o : override) -> Option.map (fun d -> (o.modules, d)) o.o_dynamic) p.overrides with
  | [] -> p
  | rules -> { p with dialects = with_dialect Syntax.Dialect.Python (Ruled (said_of Syntax.Dialect.Python p.dialects, rules)) p.dialects }

(* What the project says of the warnings, where Diag looks for it *)
let set_lints (p : t) =
  Syntax.Diag.project.pedantic <- Some p.pedantic;
  Syntax.Diag.project.modes <- p.warnings;
  Syntax.Diag.overrides := List.map (fun (o : override) -> (o.modules, { Syntax.Diag.modes = o.o_lints; pedantic = o.o_pedantic })) p.overrides

(* The project file for a program in [dir]: in it, or in the nearest directory above that has one: snakehead.toml, or a pyproject.toml
   with [tool.snakehead] *)
let find_in dir =
  let rec up d =
    let named n = Filename.concat d n in
    let toml = named "snakehead.toml" and python = named "pyproject.toml" and old = named "snakehead.build" in
    let ours = Syntax.Seen.file_exists toml in
    let theirs = Syntax.Seen.file_exists python && Syntax.Find.first "snakehead" (Syntax.Seen.read_file python) 0 <> None && settings python <> None in
    if ours then begin
      if theirs then prerr_endline (Printf.sprintf "%s: warning: [tool.snakehead] is not read: %s is beside it" python (Filename.basename toml));
      Some toml
    end
    else if theirs then Some python
    else if Syntax.Seen.file_exists old then
      failwith (old ^ " is no project file any more: write it as snakehead.toml (docs/options.md, \"The project file\")")
    else
      let parent = Filename.dirname d in
      if parent = d then None else up parent in
  up (if dir = "." then Sys.getcwd () else if Filename.is_relative dir then Filename.concat (Sys.getcwd ()) dir else dir)

let find_for source = find_in (Filename.dirname source)

(* [path] from the root, without . and .. *)
let whole path =
  let path = if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path else path in
  List.rev (List.fold_left (fun acc part -> match part, acc with
      | ("" | "."), _ -> acc
      | "..", _ :: above -> above
      | _ -> part :: acc) [] (String.split_on_char '/' (String.map (fun c -> if c = '\\' && Sys.win32 then '/' else c) path)))

(* The program [name] of the project [p]: [bin.NAME] *)
let program (p : t) name =
  match List.find_opt (fun b -> b.bname = name) p.bins with
  | Some b -> b
  | None ->
    let names = List.map (fun b -> b.bname) p.bins and file = Option.value p.pfile ~default:"" in
    failwith (Printf.sprintf "--bin %s: %s" name
                (if names = [] then file ^ " names no program: write [bin." ^ name ^ "] with path = \"FILE.py\""
                 else Printf.sprintf "%s has %s" file (String.concat ", " (List.map (fun n -> "[bin." ^ n ^ "]") names))))

(* --config KEY=VALUE, each as TOML of its own ([gc], [build.gc="mini"]), over all that the project file says: its text, and what it holds.
   Lifetime: the process, set by the command line *)
let config : (string * T.table) list ref = ref []

let with_config (p : t) =
  List.fold_left (fun p (text, t) ->
      let r = ref p in
      (match each_key "" (tables (Sys.getcwd ()) r) t with
       | () -> ()
       | exception Syntax.Diag.Error (_, msg) -> failwith (Printf.sprintf "--config %s: %s" text msg));
      !r) p !config

(* One more --config, and the options that it is as the command line has them *)
let add_config text =
  let t = match T.read text with
    | t -> t
    | exception Syntax.Diag.Error (_, msg) -> failwith (Printf.sprintf "--config %s: %s" text msg) in
  let before = !config in
  config := [ (text, t) ];
  let given = (with_config empty).given in
  config := before @ [ (text, t) ];
  given

(* The VM to use: of --config, of the environment, of the project file *)
let shvm (p : t) = match (with_config empty).vm_path, Sys.getenv_opt "SNAKEHEAD_SHVM" with
  | (Some _ as said), _ | None, (Some _ as said) -> said
  | None, None -> p.vm_path

(* What the project file says of the program [source]: with [bin], or where one [bin.NAME] alone has it as its path, that table's too *)
let load ?project ?bin source =
  let done_ p = let p = with_config p in check_build A.no_loc p; ruled p in
  match (match project with Some p -> Some p | None -> find_for source) with
  | None ->
    Option.iter (fun n -> failwith (Printf.sprintf "--bin %s names a program of a project file, and there is none" n)) bin;
    done_ empty
  | Some f ->
    let p = read f in
    let mine = match bin with
      | Some n -> [ program p n ]
      | None -> let at = whole source in List.filter (fun b -> whole b.bpath = at) p.bins in
    within f @@ fun () ->
    done_ (match mine with
        | [ b ] -> with_bin p b
        | [] -> p
        | b :: c :: _ -> failwith (Printf.sprintf "%s: [bin.%s] and [bin.%s] both have the path %s: say which with --bin" f b.bname c.bname source))

(* [ffi.libraries] of snakehead.toml entry for [key] on [system]: None when the key is not there,
   Some None when it names no library for that system. *)
let ffi_library_for (p : t) ~system key =
  match List.assoc_opt key p.ffi_libraries with
  | None -> None
  | Some (entries, common) -> Some (match List.assoc_opt system entries with Some e -> Some e | None -> common)
