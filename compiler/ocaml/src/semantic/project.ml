(* SPDX-License-Identifier: MIT *)
(* The project file `snakehead.build` and the stub generator's `.snkstub` files.
   Both are Python syntax restricted to literals and a few known calls; they are
   read by Snakehead's own parser, never executed. Paths are relative to the file
   that writes them. *)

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

(* Each statement of the file: (loc, function name, positional args, keywords). *)
let calls path =
  let src = Syntax.Parse.read_file path in
  let m = Syntax.Parse.module_ src in
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } -> None   (* a docstring *)
      | A.Expr { desc = A.Call ({ desc = A.Name f; _ }, args, kws); loc } ->
        Some (loc, f, List.map value args, keywords kws)
      | _ -> error s.sloc "only calls such as build(...) are allowed in %s" (Filename.basename path)) m.body

let str loc what = function VStr s -> s | _ -> error loc "%s must be a string" what
let strs loc what = function VList xs -> List.map (str loc what) xs | VStr s -> [ s ] | _ -> error loc "%s must be a list of strings" what
let bool_ loc what = function VBool b -> b | _ -> error loc "%s must be True or False" what

let resolve dir p = if Filename.is_relative p then Filename.concat dir p else p

(* -- .snkstub -------------------------------------------------------------------- *)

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

let read_snkstub path : stubspec =
  let dir = Filename.dirname path in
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
    { spfile = path; header; module_interface;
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
  | (loc, _, _, _) :: _ -> error loc "a .snkstub file holds exactly one stubgen(...) call"

(* -- snakehead.build ---------------------------------------------------------------- *)

(* The system snakehead.ffi's libraries are chosen for (ffi_library's keywords) in a desktop
   build: the one the compiler runs on, which builds for it. A WebAssembly build takes the web=
   entry (Ffi.web). *)
let ffi_system () =
  if Sys.win32 then "windows"
  else if Syntax.Seen.file_exists "/System/Library/CoreServices" then "macos"
  else "linux"

(* A library of ffi_library: an entry with a directory part is a file of the project's, made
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

(* Which modules an option is of besides those that say so in a line of their own: every module of the program (build(dynamic=True),
   --dynamic), or those named (dynamic=["a", "b.c"], --dynamic=a,b.c) *)
type modules = Marked | Every | Named of string list
(* What the program's modules are written in where they do not say so themselves *)
type dialects = (Syntax.Dialect.t * modules) list
(* The files an executable is packed in *)
let packs = Syntax.Options.(choices (Option.get (find "pack")))

(* application(...): what a packed program says of itself to the system it is installed on *)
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

(* Which of the program's own modules a host finds by name (build(register=...); Register_cpp) *)
type register = Reg_none | Reg_all | Reg_modules of string list

type t = {
  pfile : string option;
  pack : string list;  (** build(pack="appimage"), or a list: those of [packs] that snakehead build makes; none: file *)
  application : application option;
  vm : bool;  (** build(vm=True): snakehead build makes an image for the register VM (docs/design/build-kinds.md) *)
  standalone : bool;  (** build(vm=True, standalone=True): one file of the VM and the image *)
  run_native : bool;  (** run(native=True): snakehead run compiles the program to C++, as with --native; --vm goes back *)
  target : string option;  (** build(target="wasm"): compiled from C++ for WebAssembly *)
  given : (Syntax.Options.t * string option) list;  (** the options that build(...) gives, as the command line has them *)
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
  modules : bool;  (** C++20 modules, or (the default) headers and sources: build(cxx_modules=True) *)
  include_dirs : string list;  (** more directories the program's C++ is compiled with: -I (/I) *)
  defines : string list;  (** more macros it is compiled with: NAME or NAME=VALUE, as -D (/D) *)
  libraries : string list;  (** more libraries it is linked with: a path, or a name the linker finds *)
  static_cxx : bool;  (** the C++ standard library linked into the program: build(static_cxx=True) *)
  release : bool;  (** the release profile by default: build(release=True) (--dev overrides it) *)
  cpu : string option;  (** the processor a release build is for: build(cpu="x86-64-v3") (--cpu overrides it) *)
  separate_methods : bool;  (** a release build's methods compiled in their module alone: build(separate_methods=True) *)
  small : bool;  (** a release build for size before speed: build(size="small") (--size overrides it) *)
  int_size : Syntax.Int_mode.size option;
      (** build(int="big" | "native" | 64 | 32) *)
  hash_seed : int option;
      (** build(hash_seed=N): the seed of the hashes of strs and bytes, a constant of a program compiled to C++ (--hash-seed) *)
  host_threads : bool;
      (** build(host_threads=True) (--host-threads): threads of the host's run the program's code,
          so what is proven of an object holds only of one no other thread can reach (Relations) *)
  host_shares : bool;
      (** build(host_shares=True) (--host-shares): the host makes objects of the program any thread's
          (Handle::share, begin_sharing), so none is proven to be one thread's own (Thread_types) *)
  host_enters : bool;
      (** build(host_enters=True) (--host-enters): the host uses the program's objects inside its entries and by
          Handles alone, on its main thread too (docs/hosts.md) *)
  register : register;
      (** build(register=True), or a list of modules' Python names: a record of their public functions and
          classes for a host (docs/hosts.md) *)
  refuse : string list;
      (** build(refuse=[...]): standard modules that the modules which the program loads while it runs may not import *)
  open_exports : modules;
      (** build(open_exports=True), or a list of modules' Python names, and --open-exports: of those that register= names, the ones
          whose containers a module loaded while the program runs may put anything in, whatever their hints say (Syntax.Open_containers) *)
  load_native : bool option;
      (** build(load_native=False): the program loads no modules that are compiled to C++ (Driver.Loadable), which nothing can check. None: it
          loads them where they are supported; True: a build where they are not is an error *)
  pedantic : bool;  (** build(pedantic=True) (--pedantic=off overrides it) *)
  warnings : (Syntax.Diag.tag * Syntax.Diag.mode) list;
      (** warnings(always_raises="error", ...): the mode of a tag, which the tag's own option overrides *)
  opt : opt;  (** the rewrites of the HIR (docs/design/hir-opt.md): build(opt=...) *)
  dialects : dialects;
  notices : string list;
      (** the hosts' third-party notices (text files): snakehead build appends them to the
          runtime's in the THIRD-PARTY-NOTICES.txt it writes beside the program *)
  ffi_libraries : (string * ((string * string) list * string option)) list;
      (** snakehead.ffi's libraries, ffi_library(key, ...): the key a cffi build file's
          set_source(libraries=[...]) names, each system's entry (windows, linux, macos, web) and
          the one for every other system; an entry is an absolute path or a name the system's
          loader finds (ffi_library_path) *)
  cffi_modules : string list;  (** snakehead.ffi's build files, absolute: cffi_modules(...) *)
  libs : string option;
      (** where the C libraries of standard modules come from (Driver.Native): build(c_libs="auto" |
          "system" | "static" | "source"); --c-libs overrides it *)
  gc : string option;  (** the collector, of the VM and of a program compiled to C++: build(gc="mini"); --gc overrides it *)
  racy : bool;  (** build(threads="racy"): no locks in a program that imports threading; --threads overrides it *)
  files : bool option;
      (** build(files=True | False): whether the program has open() and the modules of the operating
          system ([has_files]) *)
  vm_profile : string option;
      (** the register VM's options by profile: build(vm_profile="desktop" | "mcu" | "mcu-fast")
          (runtime/vm/profiles.py; shvm's default is desktop) *)
  vm_options : string list;
      (** the VM's options over the profile's: build(vm_options=["quicken=off", ...]), each
          NAME=VALUE of runtime/vm/profiles.py (image, quicken, caches, hot_sram, dispatch) *)
}

let empty = { pfile = None; given = []; pack = []; application = None; vm = false; standalone = false; target = None; run_native = false; gc = None; racy = false; entry = None; runner = None; source_path = false; main = None; sources = []; stubs = []; paths = Stdmods.search_dirs (); modules = false;
          include_dirs = []; defines = []; libraries = []; release = false; static_cxx = false; separate_methods = false; small = false; cpu = None; int_size = None; hash_seed = None; host_threads = false; host_shares = false; host_enters = false; register = Reg_none; refuse = []; open_exports = Marked; load_native = None; pedantic = false; warnings = []; dialects = []; opt = Opt_all; notices = []; ffi_libraries = []; cffi_modules = []; files = None; libs = None; vm_profile = None; vm_options = [] }

(* The modules of --dynamic=NAME[,NAME] *)
let dynamic_named text = Named (List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' text)))

(* (for a cache's key: "python=every", "python=a,b") *)
let dialects_key (ds : dialects) =
  let which = function Marked -> "marked" | Every -> "every" | Named ns -> String.concat "," ns in
  String.concat " " (List.filter_map (fun (d, m) -> if m = Marked then None else Some (Syntax.Dialect.name d ^ "=" ^ which m)) ds)
(* ... [d] for [m] alone *)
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

(* What the module [name], a file at [path], is written in by the options; None: they do not say *)
let dialect_of (ds : dialects) ~name ~path =
  let is = function
    | Marked -> false
    | Every -> own_module path
    | Named ns -> List.mem name ns in
  Option.map fst (List.find_opt (fun (_, m) -> is m) ds)

(* Whether the build's program has files: as build(files=) says; else one with a generated main
   does, and one that runs under a host has the host's (docs/design/files.md) *)
let has_files (p : t) = Option.value p.files ~default:(p.main = None && p.runner = None)

(* Whether C++ that is not Snakehead's is part of the program: it may have threads that run the program's code. *)
(* --host-shares *)
let host_shares = ref false
(* --host-enters *)
let host_enters = ref false

(* A keyword of build(...) that is an option too, of the values that the table of options has for it *)
let dashed k = String.map (fun c -> if c = '_' then '-' else c) k
let choice loc k v =
  let vs = Syntax.Options.(choices (Option.get (find (dashed k)))) and s = str loc k v in
  if not (List.mem s vs) then error loc "%s= takes %s, not %S" k (Syntax.Options.either (List.map (Printf.sprintf "%S") vs)) s;
  s

(* What a keyword of build(...) is as an option; none for one that is no option, or that leaves the default *)
let option_of k v =
  let find n = Syntax.Options.find (dashed n) in
  let of_ name value = match find name with Some o -> [ (o, value) ] | None -> [] in
  match k, v with
  | "opt", VBool false -> of_ "no-opt" None
  | ("opt" | "main" | "paths"), _ -> []
  | ("int" | "hash_seed"), VInt n -> of_ k (Some (string_of_int n))
  | _, VBool true -> of_ k None
  | _, VStr s -> of_ k (Some s)
  | _, VList vs -> of_ k (Some (String.concat "," (List.filter_map (function VStr s -> Some s | _ -> None) vs)))
  | _ -> []

let has_host p = p.entry <> None || p.runner <> None || p.main <> None || p.sources <> [] || p.stubs <> [] || p.libraries <> [] || p.cffi_modules <> []

(* Whether the program has a host that says it shares no object of it *)
let host_keeps p = has_host p && not (p.host_shares || !host_shares || p.host_threads || !Relations.host_threads)

(* Whether it has one that says it keeps to its entries *)
let enters p = has_host p && (p.host_enters || !host_enters)

let read path : t =
  let dir = Filename.dirname path in
  let p = ref { empty with pfile = Some path } in
  let seen_build = ref false and seen_warnings = ref false in
  List.iter (fun (loc, f, args, kws) ->
      match f with
      | "build" ->
        if !seen_build then error loc "build(...) may appear only once";
        seen_build := true;
        if args <> [] then error loc "build(...) takes keyword arguments";
        List.iter (fun (k, v) ->
            p := { !p with given = !p.given @ option_of k v };
            match k with
            | "entry" -> p := { !p with entry = Some (str loc "entry" v) }
            | "runner" -> p := { !p with runner = Some (str loc "runner" v) }
            | "source_path" -> p := { !p with source_path = bool_ loc "source_path" v }
            | "main" -> p := { !p with main = Some (resolve dir (str loc "main" v)) }
            | "paths" -> p := { !p with paths = List.map (resolve dir) (strs loc "paths" v) @ Stdmods.search_dirs () }
            | "cxx_modules" -> p := { !p with modules = bool_ loc k v }
            | "vm" -> p := { !p with vm = bool_ loc k v }
            | "standalone" -> p := { !p with standalone = bool_ loc k v }
            | "target" -> p := { !p with target = Some (choice loc k v) }
            | "gc" -> p := { !p with gc = Some (choice loc k v) }
            | "threads" ->
              (match str loc k v with
               | "racy" -> p := { !p with racy = true }
               | "atomic" -> ()
               | t -> error loc "threads= takes \"racy\" or \"atomic\", not %S" t)
            | "pack" ->
              let ps = strs loc "pack" v in
              List.iter (fun k -> if not (List.mem k packs) then
                            error loc "pack= takes %s, or a list of them, not %S" (String.concat " or " (List.map (Printf.sprintf "%S") packs)) k) ps;
              if ps = [] then error loc "pack= takes at least one packing";
              p := { !p with pack = List.fold_left (fun acc k -> if List.mem k acc then acc else acc @ [ k ]) [] ps }
            | "pedantic" -> p := { !p with pedantic = bool_ loc "pedantic" v }
            | "release" -> p := { !p with release = bool_ loc "release" v }
            | "dynamic" ->
              p := { !p with dialects = with_dialect Syntax.Dialect.Python (match v with
                  | VList _ | VStr _ -> Named (strs loc "dynamic" v)
                  | _ -> if bool_ loc "dynamic" v then Every else Marked) !p.dialects }
            | "int" ->
              p := { !p with int_size = Some (match v with
                  | VInt (32 | 64 as n) -> Syntax.Int_mode.Bits n
                  | VStr "big" -> Big
                  | VStr "native" -> Native
                  | _ -> error loc "int= takes \"big\", \"native\", 64 or 32") }
            | "size" ->
              p := { !p with small = choice loc "size" v = "small" }
            | "hash_seed" ->
              p := { !p with hash_seed = (match v with
                  | VInt n when n >= 0 && n <= 0xFFFF_FFFF -> Some n
                  | _ -> error loc "hash_seed= takes a number, 0 to 4294967295") }
            | "cpu" -> p := { !p with cpu = Some (str loc "cpu" v) }
            | "separate_methods" -> p := { !p with separate_methods = bool_ loc "separate_methods" v }
            | "static_cxx" -> p := { !p with static_cxx = bool_ loc "static_cxx" v }
            | "c_libs" ->
              p := { !p with libs = Some (choice loc k v) }
            | "files" -> p := { !p with files = Some (bool_ loc "files" v) }
            | "host_threads" -> p := { !p with host_threads = bool_ loc "host_threads" v }
            | "host_shares" -> p := { !p with host_shares = bool_ loc "host_shares" v }
            | "host_enters" -> p := { !p with host_enters = bool_ loc "host_enters" v }
            | "register" ->
              p := { !p with register = (match v with
                  | VBool true -> Reg_all
                  | VBool false -> Reg_none
                  | VList (_ :: _) -> Reg_modules (strs loc "register" v)
                  | _ -> error loc "register= takes True, False or a list of the names of modules") }
            | "open_exports" ->
              p := { !p with open_exports = (match v with
                  | VList _ | VStr _ -> Named (strs loc "open_exports" v)
                  | _ -> if bool_ loc "open_exports" v then Every else Marked) }
            | "load_native" -> p := { !p with load_native = Some (bool_ loc "load_native" v) }
            | "refuse" -> p := { !p with refuse = strs loc "refuse" v }
            | "opt" ->
              p := { !p with opt = (match v with
                  | VBool true -> Opt_all
                  | VBool false -> Opt_none
                  | VList _ -> Opt_only (strs loc "opt" v)
                  | _ -> error loc "opt must be True, False or a list of the rewrites' names") }
            | "vm_profile" ->
              let prof = str loc "vm_profile" v in
              if not (List.mem prof [ "desktop"; "mcu"; "mcu-fast" ]) then
                error loc "vm_profile= takes \"desktop\", \"mcu\" or \"mcu-fast\", not %S" prof;
              p := { !p with vm_profile = Some prof }
            | "vm_options" ->
              let os = strs loc "vm_options" v in
              let known = [ ("image", [ "ram"; "flash" ]); ("quicken", [ "on"; "off" ]); ("caches", [ "on"; "off" ]);
                            ("hot_sram", [ "on"; "off" ]); ("dispatch", [ "goto"; "switch" ]) ] in
              List.iter (fun o ->
                  match String.index_opt o '=' with
                  | Some k when (match List.assoc_opt (String.sub o 0 k) known with
                      | Some vs -> List.mem (String.sub o (k + 1) (String.length o - k - 1)) vs
                      | None -> false) -> ()
                  | _ -> error loc "vm_options= takes NAME=VALUE: image=ram|flash, quicken=on|off, caches=on|off, hot_sram=on|off, dispatch=goto|switch; not %S" o) os;
              p := { !p with vm_options = os }
            | "include_dirs" -> p := { !p with include_dirs = List.map (resolve dir) (strs loc "include_dirs" v) }
            | "defines" ->
              let ds = strs loc "defines" v in
              List.iter (fun d ->
                  let name = match String.index_opt d '=' with Some k -> String.sub d 0 k | None -> d in
                  let ident = name <> "" && not (name.[0] >= '0' && name.[0] <= '9')
                              && String.for_all (fun c -> c = '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) name in
                  if not ident then error loc "defines= takes NAME or NAME=VALUE, not %S" d) ds;
              p := { !p with defines = ds }
            | "libraries" ->
              (* an entry with a directory part is a file of the project's; any other (m, ws2_32.lib)
                 is a name for the linker, passed as written *)
              let is_path l = String.contains l '/' || String.contains l (Char.chr 92) in
              p := { !p with libraries = List.map (fun l -> if is_path l then resolve dir l else l) (strs loc "libraries" v) }
            | "kind" -> error loc "there is no kind= any more: write vm=True, vm=True with standalone=True, or target=\"wasm\"; without them the program is compiled to C++"
            | "modules" -> error loc "there is no modules= any more: write cxx_modules="
            | "libs" -> error loc "there is no libs= any more: write c_libs="
            | "bigint" -> error loc "there is no bigint= any more: write int=\"native\" for bigint=False, int=\"big\" for bigint=True"
            | _ -> error loc "unknown build argument %s" k) kws;
        if !p.standalone && not !p.vm then error loc "build(...) takes standalone= only with vm=True: a program compiled to C++ is one file already";
        if !p.vm && !p.target <> None then error loc "build(...) takes vm= or target=, not both";
        if !p.entry <> None && !p.main <> None then error loc "build(...) takes entry= or main=, not both";
        if !p.runner <> None && !p.main <> None then error loc "build(...) takes runner= or main=, not both";
        if !p.source_path && !p.runner = None then error loc "build(...) takes source_path= only with runner="
      | "warnings" ->
        (* a tag's name with _ for -, as a keyword is a name *)
        if !seen_warnings then error loc "warnings(...) may appear only once";
        seen_warnings := true;
        if args <> [] then error loc "warnings(...) takes keyword arguments";
        p := { !p with warnings = List.map (fun (k, v) ->
            let dashed = dashed k in
            match Syntax.Diag.tag_named dashed with
            | None ->
              error loc "there is no warning tag %s: warnings(...) takes %s" k
                (String.concat ", " (List.map (String.map (fun c -> if c = '-' then '_' else c)) Syntax.Diag.tag_names))
            | Some tag ->
              match Syntax.Diag.mode_named (str loc k v) with
              | Some mode -> (tag, mode)
              | None -> error loc "%s= takes \"error\", \"warn\" or \"off\"" k) kws }
      | "run" ->
        if args <> [] || List.exists (fun (k, _) -> k <> "native") kws then error loc "run(...) takes native=True";
        List.iter (fun (k, v) -> p := { !p with run_native = bool_ loc k v }) kws
      | "application" ->
        if !p.application <> None then error loc "application(...) may appear only once";
        if args <> [] then error loc "application(...) takes keyword arguments";
        let text k v =
          let s = str loc k v in
          if s = "" || String.exists (fun c -> Char.code c < 32) s then error loc "%s must be a line of text" k;
          Some s in
        p := { !p with application = Some (List.fold_left (fun a (k, v) ->
            match k with
            | "name" -> { a with name = text k v }
            | "identifier" ->
              let i = text k v in
              if not (is_identifier (Option.get i)) then
                error loc "identifier must be names with dots between, of letters, digits and -, as org.example.app";
              { a with identifier = i }
            | "version" -> { a with version = text k v }
            | "icon" -> { a with icon = Some (resolve dir (str loc k v)) }
            | "data" ->
              { a with data = List.map (fun d ->
                    let d = String.map (fun c -> if c = '\\' then '/' else c) d in
                    let parts = List.filter (fun p -> p <> "" && p <> ".") (String.split_on_char '/' d) in
                    if parts = [] || List.mem ".." parts || not (Filename.is_relative d) || String.contains d ':' then
                      error loc "data= takes files and directories inside the project file's directory, not %S" d;
                    let d = String.concat "/" parts in
                    if not (Syntax.Seen.file_exists (Filename.concat dir d)) then error loc "data= names %s, which does not exist" d;
                    d) (strs loc k v) }
            | "terminal" -> { a with terminal = bool_ loc k v }
            | _ -> error loc "unknown application argument %s" k) no_application kws) }
      | "sources" ->
        if kws <> [] then error loc "sources(...) takes file names";
        p := { !p with sources = !p.sources @ List.map (fun v -> resolve dir (str loc "a source" v)) args }
      | "stubgen_files" ->
        if kws <> [] then error loc "stubgen_files(...) takes file names";
        let files = List.map (fun v -> resolve dir (str loc "a .snkstub file" v)) args in
        p := { !p with stubs = !p.stubs @ List.map read_snkstub files }
      | "notices" ->
        if kws <> [] then error loc "notices(...) takes file names";
        p := { !p with notices = !p.notices @ List.map (fun v -> resolve dir (str loc "a notices file" v)) args }
      | "ffi_library" ->
        (* ffi_library("key", "path or name", windows=..., linux=..., macos=..., web=...): the
           library a cffi build file's libraries=["key"] names; a keyword is that system's (web:
           a static library a WebAssembly build links), the positional entry every other's *)
        let key, common = match args with
          | [ k ] -> (str loc "ffi_library's key" k, None)
          | [ k; v ] -> (str loc "ffi_library's key" k, Some (ffi_library_path dir (str loc "ffi_library's library" v)))
          | _ -> error loc "ffi_library(...) takes a key, then a library (a path or a name) or windows=, linux=, macos=, web=" in
        let entries = List.map (fun (k, v) ->
            if not (List.mem k [ "windows"; "linux"; "macos"; "web" ]) then error loc "unknown ffi_library argument %s (windows, linux, macos, web)" k;
            (k, ffi_library_path dir (str loc ("ffi_library's " ^ k) v))) kws in
        if List.mem_assoc key !p.ffi_libraries then error loc "ffi_library: the key %S is given twice" key;
        p := { !p with ffi_libraries = !p.ffi_libraries @ [ (key, (entries, common)) ] }
      | "cffi_modules" ->
        (* cffi_modules("x_build.py", ...): the build files, as setuptools' cffi_modules= names
           them ("x_build.py:ffibuilder" is read too) *)
        if kws <> [] then error loc "cffi_modules(...) takes the build files' names";
        let files = List.map (fun v ->
            let f = str loc "a build file" v in
            let f = match String.rindex_opt f ':' with
              | Some k when k > 1 && Filename.check_suffix (String.sub f 0 k) ".py" -> String.sub f 0 k
              | _ -> f in
            let f = resolve dir f in
            if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f) args in
        p := { !p with cffi_modules = !p.cffi_modules @ files }
      | _ -> error loc "unknown call %s (snakehead.build knows build, run, warnings, application, sources, stubgen_files, notices, ffi_library, cffi_modules)" f) (calls path);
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

(* snakehead.build in the source's directory or above it. *)
let find_for source =
  let rec up d =
    let cand = Filename.concat d "snakehead.build" in
    if Syntax.Seen.file_exists cand then Some cand
    else
      let parent = Filename.dirname d in
      if parent = d then None else up parent
  in
  let dir = Filename.dirname source in
  up (if Filename.is_relative dir then Filename.concat (Sys.getcwd ()) dir else dir)

(* snakehead.build's ffi_library entry for [key] on [system]: None when the key is not there,
   Some None when it names no library for that system. *)
let ffi_library_for (p : t) ~system key =
  match List.assoc_opt key p.ffi_libraries with
  | None -> None
  | Some (entries, common) -> Some (match List.assoc_opt system entries with Some e -> Some e | None -> common)

let load ?project source = match (match project with Some p -> Some p | None -> find_for source) with
  | Some f -> read f
  | None -> empty
