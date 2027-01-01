(* SPDX-License-Identifier: MIT *)
(* The standard library as Snakehead source: modules shipped with the
   compiler in snakehead/stdlib/, found by the loader as the program's own modules are (their
   directory is the last of the search path, Project) and compiled with the program, so the
   build cache keys them as it keys those; and the CPython modules Snakehead does not support,
   whose import is an error saying what to use instead. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

(* The directory of the standard modules: $SNAKEHEAD_STDLIB, or stdlib/ found upward from the
   executable (then from the current directory), as the runtime is found (Place_of_compiler). *)
let dir : string option Lazy.t =
  lazy
    (match Sys.getenv_opt "SNAKEHEAD_STDLIB" with
     | Some d when d <> "" -> Some d
     | _ -> Place_of_compiler.find "stdlib" ~has:"heapq.py")

(* The directories the standard modules add to the search path: theirs. *)
let search_dirs () = Option.to_list (Lazy.force dir)

(* snakehead.ffi's build file of the standard library: snakehead_system, the C functions of the system that
   io and os call (docs/design/files.md). *)
let build_file = function
  | "snakehead_system" -> Option.map (fun d -> Filename.concat d "snakehead_system_build.py") (Lazy.force dir)
  | _ -> None

(* Whether [path] is in the directory of the standard modules. *)
let in_dir =
  let same c = if c = '\\' then '/' else Char.lowercase_ascii c in
  let start = lazy (Option.map (fun d -> String.map same d ^ "/") (Lazy.force dir)) in
  fun path ->   (* (asked for every statement, so it makes no string) *)
    match Lazy.force start with
    | None -> false
    | Some d ->
      let n = String.length d in
      let rec from i = i = n || (same path.[i] = d.[i] && from (i + 1)) in
      String.length path > n && from 0

(* Whether the name [m] is a module's of the standard library, imported or not *)
let has m =
  List.mem m [ "types"; "concurrent"; "typing"; "sys"; "dataclasses"; "collections"; "enum"; "array" ]
  || List.exists (fun d ->
      let f = Filename.concat d (String.concat Filename.dir_sep (String.split_on_char '.' m)) in
      Syntax.Seen.file_exists (f ^ ".py") || Syntax.Seen.file_exists (Filename.concat f "__init__.py")) (search_dirs ())

(* Whether CPython's module [m] has the name [x], supported here or not (hasattr() of a module), or
   why that is not known: the table is Linux's, with Windows' own for the modules whose names are the
   system's (tools/module_names.py, which reads of_the_system). *)
let of_the_system = [ "os"; "sys"; "errno"; "mmap"; "subprocess"; "time"; "stat" ]
let windows_only = [ ("os", "startfile"); ("os", "O_BINARY"); ("sys", "getwindowsversion"); ("sys", "winver") ]
let defines m x =
  let names = if Sys.win32 && List.mem m of_the_system then Module_names_windows.names else Module_names.names in
  match List.assoc_opt m names with
  | None -> Error "its names are not known when compiling"
  | Some _ when List.mem (m, x) windows_only -> Error (x ^ " is there on Windows alone")
  | Some _ when List.mem m of_the_system && not (Sys.win32 || Syntax.Seen.file_exists "/proc/version") ->
    Error "its names differ between systems, and those of this one are not known when compiling"
  | Some names -> Ok (List.mem x (String.split_on_char ' ' names))

(* Whether the C++ module [m] (Hir's module names) is a standard module. *)
(* Library_apart.building and used, which say what they are *)
let library_alone = ref false
let library_shared = ref false

let is_std_module m = match Hashtbl.find_opt Hir.mod_files m with Some f -> in_dir f | None -> false

(* The standard modules that are engines, a loop over a program of their own that everything else
   waits for: the dev profile optimises them too (Toolchain.opt_flags ~engine). C++ module names. *)
let engines = [ "re._engine"; "re._parser"; "re._compiler"; "json._scan"; "json._encode" ]
let is_engine m = List.mem m engines && is_std_module m

(* Whether the module being checked is a standard module: it may take Iterable[T] parameters. *)
let in_std_module () = is_std_module !Hir.cur_mod

(* A field of a class of the library that typed code reads as a float, and dynamic code as it was given (an int stays one, as in CPython):
   the class has both, x and _given_x. The name by which dynamic code finds the field [name] of [c] *)
let given_prefix = "_given_"
let given_as (c : Hir.cls) name = if is_std_module c.cmod && Hir.find_field c (given_prefix ^ name) <> None then given_prefix ^ name else name
let name_in_dynamic_code (c : Hir.cls) name =
  let has n = List.exists (fun (f : Hir.field) -> f.fname = n) c.fields in
  if not (is_std_module c.cmod) then name
  else if String.starts_with ~prefix:given_prefix name then
    let n = String.length given_prefix in
    let rest = String.sub name n (String.length name - n) in
    if has rest then rest else name
  else if has (given_prefix ^ name) then "_snk_typed_" ^ name
  else name

(* -- functions of the runtime's --------------------------------------------------------- *)

(* A standard module's function whose body is C++ of the runtime's (math through libm,
   the clocks; random's Mersenne Twister later):

     @cpp("snakehead::math::erf", pure=True)
     def erf(x: float, /) -> float: ...

   Its signature is checked as any function's; a call of it is a call of the C++ function with
   the arguments in parameter order (Builtin Runtime), and the function as a value is a function
   whose body is that call. `fails` (default True): whether it may fail; `pure` (default
   False): its result depends on its arguments alone, so calls need no order among themselves
   (Hir.level Pure; otherwise Ordered: it reads or writes the runtime's state, as a clock does);
   `keeps` (default False): the runtime keeps its arguments after the call (a thread's), so that
   none of them lives in its function's frame.
   Only a standard module may declare one; user code meets C++ through host APIs (stubs). *)

(* The functions declared so, by Hir.func_key: their facts. *)
let externs : (string, Hir.builtin_info) Hashtbl.t = Hashtbl.create 64

let extern_of (f : Hir.func) = Hashtbl.find_opt externs (Hir.func_key f)

(* Whether [d] is a decorator `cpp(...)`. *)
let is_cpp_decorator (d : A.expr) = match d.desc with A.Call ({ desc = A.Name "cpp"; _ }, _, _) -> true | _ -> false

(* The standard modules over a C library (docs/design/native-libs.md): the C++ namespace of the functions of
   each, snakehead::NAME, which are in a program that imports it alone (runtime/native/NAME.cpp). *)
let native_modules = [ "zlib"; "sqlite3"; "hashlib"; "bz2"; "lzma"; "zstd"; "socket"; "ssl" ]

(* "snakehead::zlib::crc32": ("zlib", "crc32") *)
let native_function f =
  match String.split_on_char ':' f with
  | [ "snakehead"; ""; m; ""; name ] when List.mem m native_modules -> Some (m, name)
  | _ -> None

(* The facts a `@cpp(...)` decorator of a standard module's function gives. *)
let cpp_info (d : A.expr) : Hir.builtin_info =
  match d.desc with
  | A.Call ({ desc = A.Name "cpp"; _ }, [ { desc = A.Constant (A.Str name); _ } ], kws) ->
    let flag k default =
      match List.find_opt (fun (kw : A.keyword) -> kw.arg = Some k) kws with
      | None -> default
      | Some { value = { desc = A.Constant (A.Bool b); _ }; _ } -> b
      | Some kw -> Syntax.Diag.error kw.kloc "@cpp's %s takes True or False" k in
    (* what it allocates, as Builtin_facts.fact's ~allocates: allocates="allocates a str", or None. Always said: one
       that takes and gives numbers only may make big ints inside (random.seed). An int it gives is not to be said
       (Effects.makes_int). *)
    let allocates =
      match List.find_opt (fun (kw : A.keyword) -> kw.arg = Some "allocates") kws with
      | None ->
        Syntax.Diag.error d.loc "@cpp of a standard module's function says what it allocates (allocates=\"allocates a str\", or None: nothing but the int it gives)"
      | Some { value = { desc = A.Constant (A.Str what); _ }; _ } -> Some what
      | Some { value = { desc = A.Constant A.None_; _ }; _ } -> None
      | Some kw -> Syntax.Diag.error kw.kloc "@cpp's allocates takes a str or None" in
    List.iter (fun (kw : A.keyword) ->
        match kw.arg with
        | Some ("raises" | "pure" | "keeps" | "allocates" | "waits") -> ()
        | _ -> Syntax.Diag.error kw.kloc "@cpp of a standard module's function takes raises=, pure=, keeps=, waits= and allocates= only") kws;
    { Hir.bcall = Hir.CFunc name; bfails = flag "raises" true; balloc = allocates; bwaits = flag "waits" false;
      level = (if flag "pure" false then Hir.Pure else Hir.Ordered); writes_receiver = false; args_escape = (if flag "keeps" false then Hir.ArgsPassed else Hir.ArgsPrinted) }
  | _ -> Syntax.Diag.error d.loc "@cpp takes the C++ name, a str"

(* A function's decorators in a standard module: its @cpp, if any, apart from the others. *)
let split_cpp (ds : A.expr list) =
  if not (in_std_module ()) then (None, ds)
  else
    match List.partition is_cpp_decorator ds with
    | [], rest -> (None, rest)
    | [ d ], rest -> (Some d, rest)
    | _ :: d :: _, _ -> Syntax.Diag.error d.loc "a function takes one @cpp"

(* -- abc ------------------------------------------------------------------------------ *)

(* The methods declared @abstractmethod (abc's), by their class's module, class and name. *)
let abstract : (string, unit) Hashtbl.t = Hashtbl.create 8

let abstract_key (c : Hir.cls) m = c.cmod ^ "." ^ c.cname ^ "." ^ m

(* Whether [d], a decorator naming [g] in its module, is abc.abstractmethod. *)
let is_abstractmethod (g : Context.global option) =
  match g with Some (Context.GFunc f) -> f.name = "abstractmethod" && is_std_module f.fmod | _ -> false

(* The abstract methods class [c] leaves without an implementation, sorted (CPython's order):
   those whose nearest definition, from [c] up, is abstract. *)
(* Whether a class of dynamic code has a class attribute of the name itself, as a decorated method is one (Check) *)
let has_attribute : (Hir.cls -> string -> bool) ref = ref (fun _ _ -> false)
let unimplemented (c : Hir.cls) =
  let rec walk below seen acc (k : Hir.cls) =
    let k = Hir.generic_of k in
    let own = List.map (fun (m : Hir.meth) -> m.mname) k.methods in
    let acc = acc @ List.filter (fun n -> not (List.mem n seen || List.exists (fun d -> !has_attribute d n) below) && Hashtbl.mem abstract (abstract_key k n)) own in
    let seen = seen @ own in
    match k.base with Some b -> walk (k :: below) seen acc b | None -> acc in
  List.sort_uniq compare (walk [] [] [] c)

(* Instantiating class [c] at [loc]: CPython's TypeError when it is abstract, at compile time.
   As mypy, whether or not it derives from ABC (CPython checks only under ABCMeta). *)
let missing_abstract (c : Hir.cls) =
  let c = match c.origin with Some g -> g | None -> c in
  match unimplemented c with
    | [] -> None
    | [ m ] -> Some (Printf.sprintf "Can't instantiate abstract class %s without an implementation for abstract method '%s'" c.cname m)
    | ms ->
      Some (Printf.sprintf "Can't instantiate abstract class %s without an implementation for abstract methods %s" c.cname
              (String.concat ", " (List.map (fun m -> "'" ^ m ^ "'") ms)))

(* The methods that a class leaves out of a Protocol it names among its bases, by the same key: the Protocol's name (Decl.leave_out) *)
let left_out : (string, string) Hashtbl.t = Hashtbl.create 8

let check_instantiable loc (c : Hir.cls) =
  let rec whose (k : Hir.cls) n = match Hashtbl.find_opt left_out (abstract_key k n), k.base with
    | Some p, _ -> Some p
    | None, Some b -> whose b n
    | None, None -> None in
  match unimplemented (match c.origin with Some g -> g | None -> c) with
  | n :: _ when whose c n <> None ->
    Syntax.Diag.error loc "%s cannot be made: it has no %s of its own, which the Protocol %s among its bases leaves without a body (as mypy; CPython makes the object, whose %s gives None)"
      c.cname n (Option.get (whose c n)) n
  | _ -> Option.iter (fun msg -> Syntax.Diag.error loc "%s" msg) (missing_abstract c)

(* Whether CPython checks it too: [c] derives from abc.ABC. *)
let rec checks_abstract (c : Hir.cls) =
  (c.cname = "ABC" && is_std_module c.cmod) || (match c.base with Some b -> checks_abstract b | None -> false)

(* An abstract method's body that only says it is abstract: docstring, `...`, pass or raise
   NotImplementedError[(message)]. Gives the message the error reports when it runs. *)
let trivial_abstract_body (body : A.stmt list) =
  let msg = ref "" in
  let ok = List.for_all (fun (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _ | A.Ellipsis); _ } | A.Pass -> true
      | A.Raise (Some { desc = A.Name "NotImplementedError"; _ }, None) -> true
      | A.Raise (Some { desc = A.Call ({ desc = A.Name "NotImplementedError"; _ }, [], []); _ }, None) -> true
      | A.Raise (Some { desc = A.Call ({ desc = A.Name "NotImplementedError"; _ }, [ { desc = A.Constant (A.Str m); _ } ], []); _ }, None) ->
        msg := m; true
      | _ -> false) body in
  if ok then Some !msg else None

(* Whether it only returns None, as CPython runs it: docstring, `...` and pass *)
let gives_none (body : A.stmt list) =
  List.for_all (fun (s : A.stmt) -> match s.s with A.Expr { desc = A.Constant (A.Str _ | A.Ellipsis); _ } | A.Pass -> true | _ -> false) body

(* -- modules Snakehead does not support -------------------------------------------------- *)

(* The CPython modules Snakehead does not support, with what to use instead (no OS, file
   or network modules; no asyncio): what Snakehead offers, or a host API (a stub
   named in snakehead.toml), naming no host. *)
let files = "files and storage come from a host API, a stub named in snakehead.toml"
let jobs = "write `from concurrent.futures import InterpreterPoolExecutor, Future` (or ThreadPoolExecutor), or use async def and await of a host API's awaitables"

let unsupported = [
   
  ("signal", "a compiled program does not handle signals");
  ("asyncio", jobs); ("multiprocessing", jobs); ("concurrent", jobs);
  ("ctypes", "use snakehead.ffi, a static subset of cffi's API mode: a build file with cdef and set_source, named in build-files in [ffi] of snakehead.toml, and `from _mod import lib` (ctypes itself waits for the register VM)");
]

let top n = List.hd (String.split_on_char '.' n)

(* Files and the operating system (docs/design/files.md): open() and these modules, for a program
   with a generated main, or as files = true | false in [build] of snakehead.toml says
   (Project.has_files; Front.load_program sets it). Without them, the import is the error above. *)
let files_modules = [ "io"; "os"; "errno"; "ntpath"; "glob"; "shutil"; "tempfile"; "pathlib"; "subprocess"; "mmap"; "socket"; "ssl"; "socketserver"; "http.client"; "http.server"; "urllib.request"; "wsgiref" ]
let files_allowed = ref true

(* What a build without files finds first: posixpath with the functions that read the string alone. *)
let without_files dirs =
  if !files_allowed then dirs
  else List.concat_map (fun d -> if Some d = Lazy.force dir then [ Filename.concat d "nofiles"; d ] else [ d ]) dirs
let files_refused = files ^ "; files = true in [build] of snakehead.toml gives a program that runs under a host files of its own"

let unsupported_message n =
  (* concurrent.futures is supported: its InterpreterPoolExecutor and Future (jobs, SPEC.md 5.3) *)
  if n = "concurrent.futures" then None else
  (* concurrent's other modules by their own names (concurrent.interpreters) *)
  let m = if top n = "concurrent" && n <> "concurrent" then n else top n in
  if List.mem m files_modules || List.mem n files_modules then
    if !files_allowed then None else Some (Printf.sprintf "import of %s: this build has no files (%s)" n files_refused)
  else
  Option.map (fun why -> Printf.sprintf "import of %s: Snakehead does not support the module %s (%s)" n m why)
    (List.assoc_opt (top n) unsupported)

(* The imports of unsupported modules in [body], nested ones too: each statement's place and
   the error for it. *)
let rec unsupported_imports (body : A.stmt list) : (A.loc * string) list =
  List.concat_map (fun (s : A.stmt) ->
      (match s.s with
       | A.Import aliases -> List.filter_map (fun (a : A.alias) -> Option.map (fun m -> (a.alias_loc, m)) (unsupported_message a.aname)) aliases
       | A.ImportFrom (Some "concurrent", names, 0) when List.for_all (fun (a : A.alias) -> a.aname = "futures") names -> []
       | A.ImportFrom (Some m, _, 0) -> Option.to_list (Option.map (fun msg -> (s.sloc, msg)) (unsupported_message m))
       | A.FunctionDef f -> unsupported_imports f.body
       | A.ClassDef c -> unsupported_imports c.cbody
       | _ -> [])
      @ List.concat_map unsupported_imports (W.blocks s)) body

(* Where the program imports one of the standard modules [names]: the first import of one in a
   module that is not a standard one. *)
let import_place names =
  let rec find (body : A.stmt list) =
    List.find_map (fun (s : A.stmt) ->
        match s.s with
        | A.Import aliases -> List.find_map (fun (a : A.alias) -> if List.mem a.aname names then Some a.alias_loc else None) aliases
        | A.ImportFrom (Some m, _, 0) when List.mem m names -> Some s.sloc
        | A.FunctionDef f -> find f.body
        | A.ClassDef c -> find c.cbody
        | _ -> List.find_map find (W.blocks s)) body in
  let files = List.sort compare (Hashtbl.fold (fun _ f acc -> if in_dir f then acc else f :: acc) Hir.mod_files []) in
  List.find_map (fun f ->
      match Syntax.Parse.module_ (Syntax.Parse.read_file f) with
      | exception _ -> None
      | m -> Option.map (fun loc -> (f, loc)) (find m.body)) files

(* The standard modules that compute on ints of any size, with an int of a fixed size: an error where one is
   imported. *)
let any_size = [ "statistics"; "ipaddress" ]
let rec check_any_size (body : A.stmt list) =
  let one loc n =
    if List.mem n any_size then
      Syntax.Diag.error loc "import of %s: it needs ints of any size, and int has %d bits (--int %d)" n (Syntax.Int_mode.word_bits ()) (Syntax.Int_mode.word_bits ()) in
  if not !Syntax.Int_mode.bigint then
    List.iter (fun (s : A.stmt) ->
        (match s.s with
         | A.Import aliases -> List.iter (fun (a : A.alias) -> one a.alias_loc a.aname) aliases
         | A.ImportFrom (Some m, _, 0) -> one s.sloc m
         | A.FunctionDef f -> check_any_size f.body
         | A.ClassDef c -> check_any_size c.cbody
         | _ -> ());
        List.iter check_any_size (W.blocks s)) body

(* The first import of [body] (a module of the program) that a build without files refuses *)
let check_files (body : A.stmt list) =
  if not !files_allowed then
    match unsupported_imports body with (at, why) :: _ -> Syntax.Diag.error at "%s" why | [] -> ()

let within (outer : A.loc) (l : A.loc) =
  (l.line > outer.line || (l.line = outer.line && l.col >= outer.col))
  && (l.end_line < outer.end_line || (l.end_line = outer.end_line && l.end_col <= outer.end_col))

(* An error the loader or the checker gave at [l] in [file]: where it is on an import of a
   module Snakehead does not support (which neither knows), the error that says so and what to use
   instead; otherwise the error as it is. *)
let explain ~file (l : A.loc) msg =
  match Syntax.Parse.module_ (Syntax.Parse.read_file file) with
  | exception _ -> (l, msg)
  | m -> (
    match List.find_opt (fun (at, _) -> within at l || within l at) (unsupported_imports m.body) with
    | Some (at, why) -> (at, why)
    | None -> (l, msg))

(* A module of the program named like an unsupported one: CPython would import its own (os and
   io are loaded before the program runs), so it is an error. *)
let check_module_name ~pyname =
  if List.mem (top pyname) [ "io"; "os" ] && not (in_std_module ()) then
    Syntax.Diag.error A.no_loc "this module is named like the CPython module %s, which CPython loads before the program runs (its import gives that one): rename it" (top pyname);
  if List.mem_assoc (top pyname) unsupported && not (in_std_module ()) then
    Syntax.Diag.error A.no_loc "this module is named like the CPython module %s, which Snakehead does not support: rename it" (top pyname)

(* open(): no files. *)
let no_files what = Printf.sprintf "%s: this build has no files (%s)" what files_refused

let open_message () =
  if !files_allowed then "open can only be called here" else "open(): this build has no files (" ^ files_refused ^ ")"
