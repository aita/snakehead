(* SPDX-License-Identifier: MIT *)
(* The loader (Front): where a module's file is, as CPython finds it or in the standard library, and what is known of
   a module that is being loaded. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

(* The run-time reads of names only an `if TYPE_CHECKING:` block imports, by module:
   (name, place). *)
let type_only_reads : (string, (string * A.loc) list) Hashtbl.t = Hashtbl.create 4

let error = Syntax.Diag.error

let const_shape e = Decl.const_shape (H1.Lower.of_syntax e)

(* The module's C++ name: the file's name made an identifier (my-prog -> my_prog,
   class -> class_). *)
let identifier base =
  let ok c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
  let s = String.map (fun c -> if ok c then c else '_') base in
  let s = if s = "" || (s.[0] >= '0' && s.[0] <= '9') then "m_" ^ s else s in
  Names.cpp s

let module_name file = identifier (Filename.remove_extension (Filename.basename file))

(* The C++ name of a module whose own name the C++ side cannot use: "snk_u_" and the name, the
   form Names.cpp gives a Python name it must escape (Names.escape) and which no Python module's
   name becomes (a module time_.py is time_, not this: the standard module time and a module of
   the program named time_ would be one namespace; a module snk_u_main.py is escaped again). *)
let escaped s = Names.escape s

(* A top-level module's C++ name: main.py's would be the entry point's file and module (main.py is
   the C++ module snk_u_main), and snakehead_impl.py would be built to the object of the
   runtime's implementation unit (snakehead_impl.o:). Its namespace is apart from the C
   library's names in any case (Hir.namespace_of). *)
let top_level s = if s = "main" || s = "snakehead_impl" then escaped s else s

(* A dotted Python module name as a C++ module name: each part an identifier, without the
   double underscores C++ reserves (a package's __main__ is snk_u_main). *)
let cpp_module_name pyname =
  let part p =
    if p = "__main__" then escaped "main"
    else
      let s = identifier p in
      let b = Buffer.create (String.length s) in
      String.iteri (fun i c -> if not (c = '_' && i > 0 && s.[i - 1] = '_') then Buffer.add_char b c) s;
      Buffer.contents b
  in
  match List.map part (String.split_on_char '.' pyname) with
  | first :: rest -> String.concat "." (top_level first :: rest)
  | [] -> ""

(* A module's __all__: the names it lists (other elements are rejected when it is checked). *)
let all_names body =
  Option.map (List.filter_map (fun (x : A.expr) -> match x.desc with A.Constant (A.Str n) -> Some n | _ -> None)) (W.dunder_all body)

(* -- loading ---------------------------------------------------------------------- *)

(* What a name of a module stands for: a definition (module, name) or a module. *)
type target = Def of string * string | Mod of string

type unit_ = {
  pyname : string;  (** the dotted Python name ("geometry.vec"); the first module's file name *)
  cname : string;  (** the C++ module name *)
  path : string;  (** the file *)
  display : string;  (** the file as errors name it *)
  rel : string;  (** the file as tracebacks and the source map name it *)
  package : string option;  (** the package relative imports start from *)
  mutable ast : A.module_;
  mutable h1 : H1.Tree.module_;  (** what the checker was given last: the tree with the hints that the inference found (load_program) *)
  mutable defs : (string, A.stmt) Hashtbl.t;  (** its top-level definitions *)
  mutable names : (string, target * A.loc) Hashtbl.t;  (** names its imports bind, and "m.x" for m.x *)
  mutable aliases : (string, string) Hashtbl.t;  (** module names its imports make usable: "geometry.vec" -> module *)
  mutable exported : (string, unit) Hashtbl.t;
      (** names its imports bind that it re-exports (mypy --strict, no_implicit_reexport): imported
          as themselves (`from m import x as x`, `import m as m`) or by `from m import *` *)
  mutable deps : string list;  (** the modules it imports (Python names) *)
  mutable top_lines : (string, int * bool) Hashtbl.t;
      (** the names its top binds by a def or a class (false) or an import of one of the program's
          modules (true): the line of the first statement that binds each (W.top_uses) *)
  mutable foreign : (string, unit) Hashtbl.t;  (** names its imports bind to other modules' variables (W.module_foreign) *)
  mutable parsed : A.module_;  (** the module as parsed (without its __future__ imports), for a second pass *)
  mutable defs0 : (string, A.stmt) Hashtbl.t;  (** [defs] before its imports are walked, for a second pass *)
  mutable stack_at : string list;  (** the modules being loaded when it was, itself first (a second pass sees the same) *)
  mutable types_at : string list;  (** ... and those of them whose `if TYPE_CHECKING:` imports were *)
  mutable types_only : string list;  (** the names that only its `if TYPE_CHECKING:` blocks import *)
}

(* Whether each function of a module's source has all its hints, its result's too *)
let all_hinted (b : A.stmt list) =
  let hinted ~is_method (f : A.funcdef) =
    let a = f.fargs in
    let ps = a.posonlyargs @ a.args in
    let static = List.exists (fun (d : A.expr) -> d.desc = A.Name "staticmethod") f.decorators in
    let ps = if is_method && not static then (match ps with _ :: r -> r | [] -> []) else ps in
    f.returns <> None && List.for_all (fun (x : A.arg) -> x.annotation <> None) (ps @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec all ~is_method b = List.for_all (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> hinted ~is_method f && all ~is_method:false f.body
      | A.ClassDef c -> all ~is_method:true c.cbody
      | _ -> List.for_all (all ~is_method:false) (Syntax.Ast_walk.blocks s)) b in
  all ~is_method:false b

(* Modules Snakehead knows itself, and the first parts of their names. *)
let builtin_modules = [ "sys"; "typing"; "dataclasses"; "collections"; "enum"; "types"; "concurrent"; "array"; "snakehead" ]

type state = { root_dir : string; root_py : string  (** the first module's Python name *); dirs : string list;
               stubs : Project.stubspec list; dialects : Project.dialects;
 units : (string, unit_) Hashtbl.t;
               mutable order : unit_ list; mutable stack : string list;
               mutable hoisted : A.stmt list  (** imports of built-in modules made inside functions *);
               provisional : (string, unit) Hashtbl.t;
                   (** modules whose names may still be incomplete: being loaded (an import cycle can
                       reach them half way), or loaded with a name of such a module left unresolved *)
               incomplete : (string, unit) Hashtbl.t;  (** modules loaded with a name left unresolved (Defer) *)
               mutable strict : bool  (** the last pass: a name that does not resolve is an error *) }

(* A name of a provisional module that does not resolve (yet): its module may bind it later,
   once the import cycle is loaded. The loader leaves it out and loads the module again
   (settle). *)
exception Defer

let is_stub (st : state) n = List.exists (fun (sp : Project.stubspec) -> sp.module_name = n) st.stubs

(* Whether the module whose imports are being resolved is one of Snakehead's standard modules
   (stdlib/): their imports are found among the standard modules only, never in the program's
   directory or on the user's paths, so a typing.py beside the program does not break them.
   Set by [load] for the unit it loads. *)
let std_importer = ref false

(* The search path an import of the module being resolved looks in: the program's directory,
   the user's paths (paths in [build] of snakehead.toml, SNAKEHEADPATH), then the standard modules'; only
   the standard modules' for an import made by one of them. *)
let search_path (st : state) = Stdmods.without_files (if !std_importer then Stdmods.search_dirs () else st.dirs)

(* Where module [pyname] would be in each of [dirs], in order. *)
let candidates_in dirs pyname =
  List.map (fun dir -> List.fold_left (fun d p -> d ^ "/" ^ p) dir (String.split_on_char '.' pyname)) dirs

let candidates (st : state) pyname = candidates_in (search_path st) pyname

(* The modules a file of the program's (or of the user's paths) cannot shadow:
   exactly CPython 3.14's built-in and frozen modules that Snakehead provides. Its
   import machinery finds those before sys.path (BuiltinImporter, FrozenImporter, or sys.modules
   from startup): sys (built in, in sys.modules from startup), math, time, itertools and gc (built
   in), abc (frozen). A sibling math.py or sys.py never stands for `import math` or `import sys`,
   whether the program or a standard module imports it; it is ignored, as CPython ignores it.
   Every other standard module stays shadowable, as CPython's sys.path[0] shadows it (a
   random.py), with a warning (shadow_warning). *)
let unshadowable = [ "sys"; "math"; "time"; "itertools"; "abc"; "gc"; "_snakehead_heap"; "_snakehead_protocols"; "_snakehead_log"; "snakehead_rational" ]

(* The names of snakehead.runtime (and of snakehead, where 0.2 had them) that are a standard module's, written in Python: importing them imports
   that module (rewritten where imports are read). *)
let heap_names = [ "HeapInfo"; "heap_info"; "collect_for" ]
let type_protocols = [ "Closable"; "Seekable" ]

(* `from snakehead import log` is an import of this module under that name, `from snakehead.log import x` one from it. *)
let log_module = Log_calls.log_module
let rec heap_imports (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some (("snakehead" | "snakehead.runtime") as from), names, 0) ->
        let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname heap_names) names in
        let logs, rest = List.partition (fun (a : A.alias) -> from = "snakehead" && a.aname = "log") rest in
        List.map (fun (a : A.alias) ->
            { s with s = A.Import [ { a with aname = log_module; asname = Some (Option.value a.asname ~default:"log") } ] }) logs
        @ (if rest <> [] || (ours = [] && logs = []) then [ { s with s = A.ImportFrom (Some from, rest, 0) } ] else [])
        @ (if ours = [] then [] else [ { s with s = A.ImportFrom (Some "_snakehead_heap", ours, 0) } ])
      | A.ImportFrom (Some "snakehead.log", names, 0) -> [ { s with s = A.ImportFrom (Some log_module, names, 0) } ]
      (* (and snakehead.types' Protocols as stdlib's _snakehead_protocols) *)
      | A.ImportFrom (Some "snakehead.types", names, 0) when List.exists (fun (a : A.alias) -> List.mem a.aname type_protocols) names ->
        let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname type_protocols) names in
        (if rest <> [] then [ { s with s = A.ImportFrom (Some "snakehead.types", rest, 0) } ] else [])
        @ [ { s with s = A.ImportFrom (Some "_snakehead_protocols", ours, 0) } ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = heap_imports f.body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = heap_imports c.cbody } } ]
      | _ -> [ Syntax.Ast_walk.map_blocks heap_imports s ]) body

(* Those that Snakehead does not provide, built in or frozen in every CPython 3.14: `import gc`
   is never the program's gc.py there, so importing one here is an error (require). *)
let cpythons_own =
  [ "atexit"; "builtins"; "codecs"; "errno"; "faulthandler"; "genericpath"; "io"; "marshal"; "ntpath"; "os"; "posix"; "posixpath";
    "runpy"; "site"; "stat"; "zipimport"; "_abc"; "_ast"; "_codecs"; "_collections"; "_collections_abc"; "_functools"; "_imp"; "_io"; "_locale";
    "_operator"; "_signal"; "_sitebuiltins"; "_sre"; "_stat"; "_string"; "_symtable"; "_thread"; "_tokenize"; "_tracemalloc"; "_types";
    "_typing"; "_warnings"; "_weakref" ]

(* CPython 3.14's standard modules (sys.stdlib_module_names, without the private ones): an import
   of one that Snakehead does not have is an error, not CPython's ImportError. *)
let cpythons_modules =
  [ "abc"; "annotationlib"; "argparse"; "array"; "ast"; "asyncio"; "atexit"; "base64"; "bdb"; "binascii"; "bisect";
    "builtins"; "bz2"; "cProfile"; "calendar"; "cmath"; "cmd"; "code"; "codecs"; "codeop"; "collections"; "colorsys";
    "compileall"; "compression"; "concurrent"; "configparser"; "contextlib"; "contextvars"; "copy"; "copyreg"; "csv";
    "ctypes"; "curses"; "dataclasses"; "datetime"; "dbm"; "decimal"; "difflib"; "dis"; "doctest"; "email";
    "encodings"; "ensurepip"; "enum"; "errno"; "faulthandler"; "fcntl"; "filecmp"; "fileinput"; "fnmatch";
    "fractions"; "ftplib"; "functools"; "gc"; "genericpath"; "getopt"; "getpass"; "gettext"; "glob"; "graphlib";
    "grp"; "gzip"; "hashlib"; "heapq"; "hmac"; "html"; "http"; "imaplib"; "importlib"; "inspect"; "io"; "ipaddress";
    "itertools"; "json"; "keyword"; "linecache"; "locale"; "logging"; "lzma"; "mailbox"; "marshal"; "math";
    "mimetypes"; "mmap"; "modulefinder"; "msvcrt"; "multiprocessing"; "netrc"; "nt"; "ntpath"; "nturl2path";
    "numbers"; "opcode"; "operator"; "optparse"; "os"; "pathlib"; "pdb"; "pickle"; "pickletools"; "pkgutil";
    "platform"; "plistlib"; "poplib"; "posix"; "posixpath"; "pprint"; "profile"; "pstats"; "pty"; "pwd"; "py_compile";
    "pyclbr"; "pydoc"; "pydoc_data"; "pyexpat"; "queue"; "quopri"; "random"; "re"; "readline"; "reprlib"; "resource";
    "rlcompleter"; "runpy"; "sched"; "secrets"; "select"; "selectors"; "shelve"; "shlex"; "shutil"; "signal"; "site";
    "smtplib"; "socket"; "socketserver"; "sqlite3"; "sre_compile"; "sre_constants"; "sre_parse"; "ssl"; "stat";
    "statistics"; "string"; "stringprep"; "struct"; "subprocess"; "symtable"; "sys"; "sysconfig"; "syslog";
    "tabnanny"; "tarfile"; "tempfile"; "termios"; "textwrap"; "threading"; "time"; "timeit"; "tkinter"; "token";
    "tokenize"; "tomllib"; "trace"; "traceback"; "tracemalloc"; "tty"; "turtle"; "types"; "typing"; "unicodedata";
    "unittest"; "urllib"; "uuid"; "venv"; "warnings"; "wave"; "weakref"; "webbrowser"; "winreg"; "winsound";
    "wsgiref"; "xml"; "xmlrpc"; "zipapp"; "zipfile"; "zipimport"; "zlib"; "zoneinfo" ]

(* The file of module [pyname] in the first of [dirs] that has it, a package's __init__.py
   before a module of the same name, as CPython. *)
let found_in : (string, (string list * (string * bool) option) list) Hashtbl.t = Hashtbl.create 64
let find_in_ dirs pyname =
  List.find_map (fun base ->
      let init = base ^ "/__init__.py" in
      if Syntax.Seen.file_exists init then Some (init, true)
      else if Syntax.Seen.file_exists (base ^ ".py") then Some (base ^ ".py", false)
      else None) (candidates_in dirs pyname)
(* ... asked of each dotted name of a program, so the answer is kept for the load *)
let find_in dirs pyname =
  let known = Option.value (Hashtbl.find_opt found_in pyname) ~default:[] in
  match List.assoc_opt dirs known with
  | Some r -> r
  | None -> let r = find_in_ dirs pyname in Hashtbl.replace found_in pyname ((dirs, r) :: known); r

(* A module that the compiler writes for the program, its name and its path for [given]: what a program that loads
   modules gives them (Driver.Exports) *)
let made_modules : (string * string) list ref = ref []

let made (u : unit_) = List.mem_assoc u.pyname !made_modules

(* The file of a module: in the first directory of the search path that has it. For an
   unshadowable name the standard modules' directory comes first. *)
let find_file (st : state) pyname =
  match Hashtbl.find_opt Enum_twins.made pyname, List.assoc_opt pyname !made_modules with
  | Some (path, _), _ | None, Some path -> Some (path, false)
  | None, None ->
  let first = List.hd (String.split_on_char '.' pyname) in
  let dirs = search_path st in
  let dirs = match Lazy.force Stdmods.dir with
    | Some d when List.mem first unshadowable -> d :: dirs
    | _ -> dirs in
  find_in dirs pyname

(* A directory of modules without __init__.py: a namespace package, which defines nothing. *)
let is_namespace (st : state) pyname =
  List.exists (fun base -> Syntax.Seen.file_exists base && Syntax.Seen.is_directory base) (candidates st pyname)

let is_builtin_ (st : state) n first =
  let reserved = first = "sys" || first = "snakehead" in
  (List.mem first builtin_modules && (reserved || (find_file st n = None && not (is_namespace st n))))
  || List.exists (fun (sp : Project.stubspec) -> sp.module_name = n) st.stubs
  || Ffi.is_module n  (* a module a cffi build file generates (snakehead.ffi) *)

(* A module Snakehead provides itself. "sys" always: it is unshadowable (CPython has it built in,
   in sys.modules from startup), so a sibling sys.py is ignored; "snakehead" always: the support
   package (a sibling would hide the decorators and types a program needs). The other standard
   modules only when no module of the program's own has that name: a random.py beside the program
   shadows the standard random, as CPython's sys.path[0] does; never for an import made by
   a standard module (std_importer). *)
let is_builtin (st : state) n =
  let first = List.hd (String.split_on_char '.' n) in
  (* concurrent.futures: stdlib/'s package in a program with thread pools, else the checker's (Pools); the program's own
     package of that name before both *)
  if first = "concurrent" && not (Pools.own_package (fun m -> find_file st m)) then not !Pools.on else is_builtin_ st n first

let rel_path pyname is_pkg =
  let parts = String.split_on_char '.' pyname in
  String.concat "/" parts ^ if is_pkg then "/__init__.py" else ".py"

(* A path's parts, absolute, with / and without . and .. *)
let path_parts p =
  let p = String.map (fun c -> if c = '\\' then '/' else c) p in
  let p = if Filename.is_relative p then String.map (fun c -> if c = '\\' then '/' else c) (Sys.getcwd ()) ^ "/" ^ p else p in
  List.rev (List.fold_left (fun acc x ->
      match x with
      | "" | "." -> acc
      | ".." -> (match acc with _ :: rest -> rest | [] -> [])
      | x -> x :: acc) [] (String.split_on_char '/' p))

(* [file] relative to directory [dir], with / (../lib/m.py for a module of another search
   directory): how tracebacks and the source map name it. *)
let relative_to dir file =
  let rec strip a b = match (a, b) with x :: a', y :: b' when x = y -> strip a' b' | _ -> (a, b) in
  let d, f = strip (path_parts dir) (path_parts file) in
  String.concat "/" (List.map (fun _ -> "..") d @ f)

let new_unit ~pyname ~cname ~path ~display ~rel ~package ast =
  { pyname; cname; path; display; rel; package; ast; h1 = { body = [] }; defs = Hashtbl.create 16; names = Hashtbl.create 16;
    aliases = Hashtbl.create 8; exported = Hashtbl.create 4; deps = []; top_lines = Hashtbl.create 16; foreign = Hashtbl.create 4;
    parsed = ast; defs0 = Hashtbl.create 16; stack_at = []; types_at = []; types_only = [] }

(* The imports that closed an import cycle, in the order the loader met them: the importing
   module's and the imported module's Python names, the importing file and the import's
   place. Build.cycle_error names the first of a cycle's. *)
let closing : (string * string * string * A.loc) list ref = ref []

(* The imports in a try whose except clause was taken (decided_imports): the file, the place, the
   module. Lifetime: one program. *)
let not_there : (string * A.loc * string) list ref = ref []

(* A name of [v] that does not resolve: deferred while [v] may be incomplete (Defer). *)
let miss (st : state) (v : unit_) = if (not st.strict) && Hashtbl.mem st.provisional v.pyname then raise Defer
