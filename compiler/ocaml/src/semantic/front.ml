(* SPDX-License-Identifier: MIT *)
(* The front end as one call: load the program's modules, parse, check, definite
   assignment, effects, escapes and levels (Passes.analyse; specification 7.2).

   A program is its first module (the file given, or a package's __main__.py) and the
   modules it imports from beside it, as CPython finds them with the first module's
   directory first on sys.path. Each becomes its own C++ module. Modules may import each
   other in a cycle: a cycle's modules share one C++ unit (Cppgen.Cycle_unit), and a read
   of a name of a module still initialising is checked where it runs (cycle_guards). The loader:

   - finds and parses each module, depth first; an import of a module still being loaded
     closes a cycle, and a name of it that is not bound yet is resolved once the cycle is
     loaded (Defer, settle);
   - resolves `from m import x` to the definition it names (through re-exports), and
     rewrites `m.x` (after `import m`, `import pkg.m`, `from pkg import m`) into the name
     "m.x", which the checker sees bound to the definition;
   - finds what the program reaches from its roots across modules: only that is checked and
     compiled, as in a program of one module;
   - checks the modules with the imported ones first (a cycle's modules together, phase by
     phase: Check.check_cycle), then runs the effects (raises, fails,
     allocation, escapes) over the whole program, since a subclass in an importing module can
     override a method of the imported one. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir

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

let is_stub st n = List.exists (fun (sp : Project.stubspec) -> sp.module_name = n) st.stubs

(* Whether the module whose imports are being resolved is one of Snakehead's standard modules
   (stdlib/): their imports are found among the standard modules only, never in the program's
   directory or on the user's paths, so a typing.py beside the program does not break them.
   Set by [load] for the unit it loads. *)
let std_importer = ref false

(* The search path an import of the module being resolved looks in: the program's directory,
   the user's paths (paths in [build] of snakehead.toml, SNAKEHEADPATH), then the standard modules'; only
   the standard modules' for an import made by one of them. *)
let search_path st = Stdmods.without_files (if !std_importer then Stdmods.search_dirs () else st.dirs)

(* Where module [pyname] would be in each of [dirs], in order. *)
let candidates_in dirs pyname =
  List.map (fun dir -> List.fold_left (fun d p -> d ^ "/" ^ p) dir (String.split_on_char '.' pyname)) dirs

let candidates st pyname = candidates_in (search_path st) pyname

(* The modules a file of the program's (or of the user's paths) cannot shadow:
   exactly CPython 3.14's built-in and frozen modules that Snakehead provides. Its
   import machinery finds those before sys.path (BuiltinImporter, FrozenImporter, or sys.modules
   from startup): sys (built in, in sys.modules from startup), math, time, itertools and gc (built
   in), abc (frozen). A sibling math.py or sys.py never stands for `import math` or `import sys`,
   whether the program or a standard module imports it; it is ignored, as CPython ignores it.
   Every other standard module stays shadowable, as CPython's sys.path[0] shadows it (a
   random.py), with a warning (shadow_warning). *)
let unshadowable = [ "sys"; "math"; "time"; "itertools"; "abc"; "gc"; "_snakehead_heap"; "_snakehead_protocols"; "_snakehead_log"; "snakehead_rational"; "_dyn_make" ]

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
let find_file st pyname =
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
let is_namespace st pyname =
  List.exists (fun base -> Syntax.Seen.file_exists base && Syntax.Seen.is_directory base) (candidates st pyname)

(* A module Snakehead provides itself. "sys" always: it is unshadowable (CPython has it built in,
   in sys.modules from startup), so a sibling sys.py is ignored; "snakehead" always: the support
   package (a sibling would hide the decorators and types a program needs). The other standard
   modules only when no module of the program's own has that name: a random.py beside the program
   shadows the standard random, as CPython's sys.path[0] does; never for an import made by
   a standard module (std_importer). *)
let rec is_builtin st n =
  let first = List.hd (String.split_on_char '.' n) in
  (* concurrent.futures: stdlib/'s package in a program with thread pools, else the checker's (Pools); the program's own
     package of that name before both *)
  if first = "concurrent" && not (Pools.own_package (fun m -> find_file st m)) then not !Pools.on else is_builtin_ st n first

and is_builtin_ st n first =
  let reserved = first = "sys" || first = "snakehead" in
  (List.mem first builtin_modules && (reserved || (find_file st n = None && not (is_namespace st n))))
  || List.exists (fun (sp : Project.stubspec) -> sp.module_name = n) st.stubs
  || Ffi.is_module n  (* a module a cffi build file generates (snakehead.ffi) *)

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
let miss st (v : unit_) = if (not st.strict) && Hashtbl.mem st.provisional v.pyname then raise Defer

(* [f ()], or [none] when it defers: [u] is then loaded again once the cycle is (settle). *)
let deferring st (u : unit_) ~none f =
  try f () with Defer -> Hashtbl.replace st.incomplete u.pyname (); none

(* -- scopes ----------------------------------------------------------------------- *)

(* Dynamic code reads [x] of module [m], which has no such name: CPython's AttributeError where that runs. The
   parts that follow it. *)
exception Absent of string * string * string list
(* The first such read in the first load of a program with the marker, which is that of an ordinary program and ends for it: not
   before the flow of types has had its turn, which comes in that load alone (load_program_once) *)
let absent_read : (string * exn) option ref = ref None
let absent_ended = ref false   (* (the load ended for it) *)

(* What a name stands for in a scope, as far as imports go: a module, another module's
   definition (the name the checker sees bound to it), or a local of the scope that hides
   both. An import inside a function binds its names only after it ([since]). *)
type bind = BMod of string | BKey of string | BLocal

(* [top]: the module's own scope's entry (a def, a class, an import at the top), not a local's. *)
type entry = { bind : bind; since : A.loc option; top : bool }

module Scope = Map.Make (String)
type env = entry Scope.t

(* [names] in the scope [env]: of two of a name the first counts, and before any of [env] *)
let within (env : env) (names : (string * entry) list) : env = List.fold_left (fun env (n, e) -> Scope.add n e env) env (List.rev names)
let lookup (env : env) n = Scope.find_opt n env

let module_of env n = match lookup env n with Some { bind = BMod m; _ } -> Some m | _ -> None

(* The direct subexpressions of [e], not inside a lambda (a scope of its own). *)
let children (e : A.expr) : A.expr list = match e.desc with A.Lambda _ -> [] | _ -> W.children e

let target_names = W.target_names

(* x := ... binds x in the enclosing function, even inside a comprehension. *)
let rec walrus_names (e : A.expr) =
  (match e.desc with A.NamedExpr ({ desc = A.Name n; _ }, _) -> [ n ] | _ -> []) @ List.concat_map walrus_names (children e)

(* The names a scope's body binds (Python: assigned anywhere in it, not in a nested scope),
   other than by imports; and the names it declares global. *)
let rec scope_names (body : A.stmt list) : string list * string list =
  let w = walrus_names and opt f = Option.fold ~none:[] ~some:f in
  let both = List.map (fun (s : A.stmt) ->
      let own = match s.s with
        | A.FunctionDef f -> ([ f.fname ], [])
        | A.ClassDef c -> ([ c.cname ], [])
        | A.Assign (ts, v) -> (List.concat_map target_names ts @ w v, [])
        | A.AugAssign (t, _, v) -> (target_names t @ w v, [])
        | A.AnnAssign (t, _, v, _) -> (target_names t @ opt w v, [])
        | A.Delete ts -> (List.concat_map target_names ts, [])
        | A.For (t, it, _, _) -> (target_names t @ w it, [])
        | A.While (t, _, _) | A.If (t, _, _) -> (w t, [])
        | A.With (items, _) -> (List.concat_map (fun (it : A.withitem) -> w it.context_expr @ opt target_names it.optional_vars) items, [])
        | A.Try (_, hs, _, _) -> (List.filter_map (fun (h : A.handler) -> h.hname) hs, [])
        | A.Return (Some e) | A.Expr e -> (w e, [])
        | A.Raise (a, b) -> (opt w a @ opt w b, [])
        | A.Assert (a, b) -> (w a @ opt w b, [])
        | A.Global ns -> ([], ns)
        | A.Match (x, cases) ->
          (w x @ List.concat_map (fun (c : A.match_case) -> W.pattern_names c.pattern @ opt w c.guard) cases, [])
        | A.Return None | A.Import _ | A.ImportFrom _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue -> ([], []) in
      let inner = List.map scope_names (W.blocks s) in
      (fst own @ List.concat_map fst inner, snd own @ List.concat_map snd inner)) body in
  (List.concat_map fst both, List.concat_map snd both)

(* The imports inside the compound statements of a function (if, for, while, try, with), where each stands. Whether one ran decides
   whether its names are bound: they may be read after it in its own block alone, where it ran. *)
let inside_blocks : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 4   (* (by their module's name) *)
let nested_imports (body : A.stmt list) : A.stmt list =
  let places n b =
    let found = ref [] in
    List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> if e.desc = A.Name n then found := e.loc :: !found; e) s)) b;
    List.length !found in
  let imports = ref [] in
  let rec block ~top (b : A.stmt list) = match b with
    | [] -> ()
    | s :: rest ->
      (match s.s with
       | A.Import _ | A.ImportFrom _ -> if not top then imports := (s, rest) :: !imports
       | _ -> List.iter (block ~top:false) (W.blocks s));
      block ~top rest in
  block ~top:true body;
  if !imports <> [] then begin
    let rec bound (s : A.stmt) = W.import_names s @ List.concat_map (List.concat_map bound) (W.blocks s) in
    let all = List.concat_map bound body and assigned, globals = scope_names body in
    List.iter (fun ((s : A.stmt), rest) ->
        List.iter (fun n ->
            if List.length (List.filter (( = ) n) all) > 1 || List.mem n assigned || List.mem n globals || places n body <> places n rest then
              error s.sloc "an import inside an if, a for, a while, a try or a with of a function binds %s, which may be read only after it in the same block: whether it ran would decide what the name is" n)
          (W.import_names s)) !imports
  end;
  List.rev_map fst !imports

(* The module's `from __future__ import ...` statements (specification 3.2), as CPython 3.14
   takes them: only as the module's first statements after its docstring, and only the
   features CPython defines. `annotations` postpones every annotation (PEP 563), which changes
   nothing here: Snakehead already reads annotations as CPython 3.14 evaluates them, lazily
   (PEP 649), so a class defined below may be named unquoted in either case. The features
   always on in Python 3 (generator_stop, division...) are no-ops, as in CPython.
   barry_as_FLUFL, which changes the grammar (`<>` for `!=`), is not supported. Gives the
   module's body without them. *)
let future_noops = [ "nested_scopes"; "generators"; "division"; "absolute_import"; "with_statement"; "print_function";
                     "unicode_literals"; "generator_stop"; "annotations" ]

let strip_future (body : A.stmt list) =
  let is_future (s : A.stmt) = match s.s with A.ImportFrom (Some "__future__", _, 0) -> true | _ -> false in
  let feature (a : A.alias) =
    if List.mem a.aname future_noops then ()
    else if a.aname = "barry_as_FLUFL" then
      error a.alias_loc "from __future__ import barry_as_FLUFL is not supported: it changes the grammar (`<>` for `!=`), which Snakehead's parser does not"
    else error a.alias_loc "future feature %s is not defined" a.aname in
  let doc, rest = match body with
    | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
    | _ -> ([], body) in
  let rec leading = function
    | { A.s = A.ImportFrom (Some "__future__", names, 0); _ } :: rest -> List.iter feature names; leading rest
    | rest -> rest in
  let rest = leading rest in
  let rec misplaced (b : A.stmt list) =
    List.iter (fun (s : A.stmt) ->
        if is_future s then error s.sloc "from __future__ imports must occur at the beginning of the file";
        (match s.s with A.FunctionDef f -> misplaced f.body | A.ClassDef c -> misplaced c.cbody | _ -> ());
        List.iter misplaced (W.blocks s)) b in
  misplaced rest;
  doc @ rest

(* -- loading ---------------------------------------------------------------------- *)

(* [x], which module [m] imports, named through [m]: mypy --strict takes it as private to [m]. *)
let not_reexported loc m x =
  error loc "module %s imports %s but does not re-export it (mypy --strict: no implicit re-export): import it from where it is defined, or write `import ... as %s` / `from ... import %s as %s` in %s, or list it in its __all__"
    m x x x x m

(* [x], which module [m] does not define: a name of a standard module that is not there yet
   (stdlib/traceback.py, SPEC.md 4.2) is labelled as such. *)
let no_name loc m x =
  let not_yet =
    [ ( "traceback",
        [ "format_exception_only"; "format_list"; "format_stack"; "print_tb"; "print_list"; "print_last"; "print_stack";
          "extract_stack"; "walk_stack"; "walk_tb"; "clear_frames"; "TracebackException"; "StackSummary" ] ) ] in
  (* threading's (SPEC.md 5.3), each with what does its work here *)
  let threading =
    [ ("current_thread", "give the thread's function its Thread or a name, or compare get_ident()");
      ("main_thread", "keep get_ident() of the main thread");
      ("local", "keep what is a thread's own in an object made by its function");
      ("Timer", "a Thread that waits on an Event with a timeout (event.wait(interval)) and then calls the function");
      ("Semaphore", "a Condition and a count"); ("BoundedSemaphore", "a Condition and a count");
      ("excepthook", "catch the exception in the thread's function");
      ("enumerate", "keep the Threads in a list"); ("active_count", "keep the Threads in a list") ] in
  (* gc's, which say how CPython's own collector works *)
  let gc =
    [ ("get_count", "there are no generations; snakehead.heap_info() has the heap's figures");
      ("get_stats", "there are no generations; snakehead.heap_info() has the heap's figures");
      ("get_threshold", "there are no generations, and the collector paces itself");
      ("set_threshold", "there are no generations, and the collector paces itself; disable() and enable() hold it off for a while") ] in
  match List.assoc_opt m not_yet with
  | _ when m = "concurrent.futures" -> Pools.no_name loc x
  | _ when m = "gc" && List.mem_assoc x gc -> error loc "gc.%s is not supported: %s" x (List.assoc x gc)
  | _ when m = "gc" && List.mem x [ "callbacks"; "garbage"; "get_debug"; "set_debug"; "get_objects"; "get_referents"; "get_referrers"; "is_finalized"; "is_tracked"; "DEBUG_COLLECTABLE"; "DEBUG_LEAK"; "DEBUG_SAVEALL"; "DEBUG_STATS"; "DEBUG_UNCOLLECTABLE" ] ->
    error loc "gc.%s is not supported: Snakehead's gc has collect, enable, disable, isenabled, freeze, unfreeze and get_freeze_count" x
  | _ when m = "threading" && List.mem_assoc x threading ->
    error loc "threading.%s is not supported by Snakehead yet (SPEC.md 5.3): %s" x (List.assoc x threading)
  | Some names when List.mem x names -> error loc "%s.%s is not supported by Snakehead yet (SPEC.md 4.2)" m x
  | _ when Hashtbl.mem Syntax.Decorate.left_out x ->
    error loc "%s of module %s takes a ParamSpec's Callable: it is supported only as a decorator of its own module's functions (docs/design/decorators.md)" x m
  | _ when m = Log_calls.log_module ->
    error loc "snakehead.log has no %s%s" x
      (match x with
       | "critical" | "fatal" -> ": write log.log(log.CRITICAL, ...), or log.error(...)"
       | "exception" -> ": write log.error(..., error=e)"
       | "getLogger" -> ": a call logs under its module's name; log.logger(name) is for another"
       | "File" | "on_error" | "span" | "traced" | "current_span" | "adopt_logging" -> " yet"
       | _ -> "")
  | _ when m = "contextlib" && (x = "AbstractContextManager" || x = "AbstractAsyncContextManager") ->
    error loc "from contextlib import %s is not supported yet: name the class of the objects, with its __enter__ and __exit__" x
  | _ -> error loc "module %s has no name %s" m x

(* Where a module imports one of the program's modules, a marker of it in its place: the
   module's initialisation (or the function) runs that one's there (W.import_marker). *)
(* The packages above module [m] that have an __init__.py, outermost first: importing
   a.b.c runs a's, then a.b's, as CPython runs them. A package being loaded is left out: its
   __init__.py is running already (CPython finds it in sys.modules). *)
let parent_packages st m =
  let parts = String.split_on_char '.' m in
  let n = List.length parts in
  List.filter_map (fun i ->
      let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
      if i < n - 1 && find_file st p <> None && not (List.mem p st.stack) then Some p else None) (List.init n Fun.id)

let marker (s : A.stmt) pyname =
  let l = s.sloc in
  { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name W.import_marker) l, [ A.mk (A.Constant (A.Str (cpp_module_name pyname))) l ], [])) l); sloc = l }

(* The markers of an import inside a function: each of the program's modules it imports (a
   package before the submodules taken from it), whose initialisation runs there, at the first
   call that reaches it, as CPython runs it. *)
let function_markers st (s : A.stmt) ~need absolute_of =
  let has m = find_file st m <> None in
  let with_parents m = List.map (fun p -> need p; marker s p) (parent_packages st m) @ [ marker s m ] in
  match s.s with
  | A.Import aliases -> List.concat_map (fun (a : A.alias) -> if has a.aname then with_parents a.aname else []) aliases
  | A.ImportFrom (modname, names, level) ->
    let absolute = absolute_of modname level in
    (if has absolute then with_parents absolute else List.map (fun p -> need p; marker s p) (parent_packages st absolute))
    @ List.filter_map (fun (a : A.alias) -> let sub = absolute ^ "." ^ a.aname in if has sub then Some (marker s sub) else None) names
  | _ -> []

(* An operator as an augmented assignment writes it (`+` of `+=`). *)
let binop_text (o : A.binop) =
  match o with
  | A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | A.MatMult -> "@" | A.Div -> "/" | A.Mod -> "%" | A.Pow -> "**"
  | A.LShift -> "<<" | A.RShift -> ">>" | A.BitOr -> "|" | A.BitXor -> "^" | A.BitAnd -> "&" | A.FloorDiv -> "//"

(* The scope the loader is rewriting (W.top_uses): where it starts. *)
let cur_scope : A.loc ref = ref A.no_loc

let in_scope (loc : A.loc) f =
  let saved = !cur_scope in
  cur_scope := loc;
  Fun.protect ~finally:(fun () -> cur_scope := saved) f

(* Whether uses are recorded: not in an annotation, which CPython does not evaluate where it is
   written (PEP 649: a function's, a class's and the module's are evaluated lazily, a local
   variable's never). *)
let recording = ref true

let in_annotation f =
  let saved = !recording in
  recording := false;
  Fun.protect ~finally:(fun () -> recording := saved) f

(* The parameter that is the object or the class in the method being rewritten, and its class. *)
let receiver : (string * string) option ref = ref None
let with_receiver r f =
  let saved = !receiver in
  receiver := r;
  Fun.protect ~finally:(fun () -> receiver := saved) f

(* Where self.B read a class defined inside a class: the file, the place, the method's class and B
   (inner_overridden). Lifetime: one program. *)
let method_def = ref false   (* the def rewritten next is a method's own *)
let through_object : (string * A.loc * (unit_ * string) * string) list ref = ref []

(* A use of [n] in the scope being rewritten, when [u]'s top binds it by a def, a class, an
   import (of the program's modules or of the standard library's) or a constant (u.top_lines). *)
let top_use (u : unit_) n =
  match Hashtbl.find_opt u.top_lines n with
  | Some (line, import) when !recording ->
    let key = (u.cname, !cur_scope.line, !cur_scope.col) in
    let old = Option.value (Hashtbl.find_opt W.top_uses key) ~default:[] in
    if not (List.exists (fun (x : W.top_use) -> x.tu_name = n) old) then
      Hashtbl.replace W.top_uses key ({ W.tu_name = n; tu_line = line; tu_import = import } :: old)
  | _ -> ()

(* The unit [u] needs module [n]: load it (depth first) unless it is loaded; a module still
   being loaded closes an import cycle, and is given as it is (partly loaded). A package's
   __init__.py naming itself (`from . import sub`, a submodule) is no cycle: [u] is what it
   finds. *)
(* Whether module [m] is still being loaded by a module that [u]'s loading started (a package
   whose __init__.py imports the submodule [u]): not [u] itself. *)
let still_loading st (u : unit_) m = m <> u.pyname && List.mem m st.stack

(* The modules whose `if TYPE_CHECKING:` imports are being loaded *)
let loading_types : string list ref = ref []

(* Whether [m], still being loaded, is so for the types of its `if TYPE_CHECKING:` block alone: when the
   program runs, none of its imports leads to [u], so that it is whole where [u] asks *)
let for_types_alone st (u : unit_) m =
  let seen = Hashtbl.create 8 in
  let rec leads n =
    n = u.pyname || not (Hashtbl.mem seen n) && begin
      Hashtbl.replace seen n ();
      match find_file st n, Hashtbl.find_opt st.units n with
      | None, _ -> false
      | Some (path, _), _ when Stdmods.in_dir path -> false
      | _, None -> true   (* (not read yet: it may) *)
      | _, Some v -> List.exists leads (imported v)
    end
  and imported (v : unit_) =
    let rec every (b : A.stmt list) = List.concat_map (fun (s : A.stmt) ->
        (match s.s with
         | A.Import aliases -> List.map (fun (a : A.alias) -> a.aname) aliases
         | A.ImportFrom (m, names, level) ->
           let parts = String.split_on_char '.' (Option.value v.package ~default:"") in
           let base = if level = 0 then "" else String.concat "." (List.filteri (fun j _ -> j <= List.length parts - level) parts) in
           let from = match m with Some m when base = "" -> m | Some m -> base ^ "." ^ m | None -> base in
           from :: List.map (fun (a : A.alias) -> from ^ "." ^ a.aname) names
         | A.FunctionDef f -> every f.body
         | A.ClassDef c -> every c.cbody
         | _ -> []) @ List.concat_map every (W.blocks s)) b in
    (* (a.b.c runs a and a.b too) *)
    List.concat_map (fun n ->
        let parts = String.split_on_char '.' n in
        List.mapi (fun i _ -> String.concat "." (List.filteri (fun j _ -> j <= i) parts)) parts) (every v.parsed.body) in
  List.mem m !loading_types && (match Hashtbl.find_opt st.units m with Some v -> not (List.exists leads (imported v)) | None -> false)

(* Whether `from absolute import names` in [u] takes only submodules of a package still being
   loaded (`from . import b` in pkg/a.py while pkg/__init__.py imports a): CPython imports each
   submodule, so the loader loads pkg.b itself and needs nothing of the package. *)
let submodules_of_loading st (u : unit_) absolute (names : A.alias list) =
  still_loading st u absolute
  && List.for_all (fun (a : A.alias) -> a.aname <> "*" && find_file st (absolute ^ "." ^ a.aname) <> None) names

(* The copies an import inside a function makes (D6): by the module and the import's
   location, (the local name, the name bound for the checker) *)
let fn_copies : (string * A.loc, (string * string) list) Hashtbl.t = Hashtbl.create 8

(* A module as a tool gives it, by the path of its file, instead of the file read and parsed: its
   source and its tree. The REPL's: the first module's tree is what is still defined of all that was
   typed, and another module is what its file was when it was first imported, as in CPython. *)
let given : (string -> (string * A.module_) option) ref = ref (fun _ -> None)
(* A module beside the first that runs as __main__ too: a file the REPL runs before it prompts *)
let main_module = ref ""

(* The files of a module or a package that is compiled alone, for a program to load while it runs
   (`snakehead build --lib --vm`; Syntax.Loaded), and the module's or the package's name; none for a program.
   Lifetime: one command. *)
let loaded : (string * string list) option ref = ref None
let () = Effects.is_loaded := fun () -> !loaded <> None
let in_loaded path = match !loaded with Some (_, files) -> List.mem path files | None -> false
let own_of_loaded m = match !loaded with
  | Some (name, _) -> m = name || String.starts_with ~prefix:(name ^ ".") m || List.mem m Syntax.Loaded.compiled || String.starts_with ~prefix:"snakehead." m
  | None -> true

(* What a module's names stand for, for one that is loaded and those of the program that it may import
   (modules in [exports]), by Python's name: its own definitions and what its imports bind. The program's other modules
   have none ([shown] false). For the image (Vmgen); lifetime: until the next program is loaded. *)
type export_target = Defined of string * string  (** the C++ module's name, the definition's *) | Module of string
                   | Unnamed  (** a private name that no test file mentions, in a program built for its tests *)
                   | Unseen  (** a name that the module's top binds to something that is of no use to others here: an import of a standard module's, an alias *)
type export = { of_module : string; in_cpp : string; shown : bool; binds : (string * export_target * int) list  (** each with the line that binds it *) }
let exports : export list ref = ref []

(* The standard modules that the program's own modules import and that it shares with those that it loads (Given_std).
   Lifetime: as [exports]'. *)
let shares : string list ref = ref []

(* Whether the program loads modules while it runs (importlib.import_module, sys.path). Lifetime: as [exports]'. *)
let loads = Effects.loads

(* The source of the module whose file is [path], and its tree if it does not have to be parsed *)
let given_or_made path =
  match Hashtbl.fold (fun _ (p, (src, tree)) acc -> if p = path then Some (src, Some tree) else acc) Enum_twins.made None with
  | Some m -> Some m
  | None -> Option.map (fun (src, tree) -> (src, Some tree)) (!given path)

(* What a module is written in, by its source, its tree and the options: dynamic code is one that says so, the REPL's, one
   that its prompt imports itself and, of the others there, one without hints (what its functions take would be inferred from the calls
   typed so far, another thing at each chunk); and one of the program's that imports importlib: what
   import_module gives has no type, and its names are read as dynamic code reads them *)
let dialect_of (ds : Project.dialects) ~name path src (tree : A.module_) =
  let rec imports (s : A.stmt) = (match s.s with
      | A.Import names -> List.exists (fun (a : A.alias) -> a.aname = "importlib") names
      | A.ImportFrom (Some "importlib", _, 0) -> true
      | A.FunctionDef f -> List.exists imports f.body
      | A.ClassDef c -> List.exists imports c.cbody
      | _ -> false) || List.exists (List.exists imports) (W.blocks s) in
  if List.mem path !Dynamic.forced then Syntax.Dialect.Python
  else match Syntax.Options.dialect src with
    | Some d -> d
    | None when Hashtbl.mem Dynamic.session_modes path -> Hashtbl.find Dynamic.session_modes path
    | None when not (Stdmods.in_dir path) && List.exists imports tree.body -> Syntax.Dialect.Python
    | None ->
      match Project.dialect_of ds ~name ~path with
      | Some d -> d
      | None when !Dynamic.late_names && not (Stdmods.in_dir path) && (List.mem name !Dynamic.at_prompt || Dynamic.lacks_hints tree.body) -> Syntax.Dialect.Python
      | None -> Syntax.Dialect.default
let is_dynamic ds ~name path src tree = dialect_of ds ~name path src tree = Syntax.Dialect.Python

(* The files as they are parsed, for the loads of one program (forget_sources) *)
let read_trees : (string, string * A.module_) Hashtbl.t = Hashtbl.create 8
let read_tree path = match Hashtbl.find_opt read_trees path with
  | Some read -> read
  | None ->
    let src = Syntax.Parse.read_file path in
    let read = (src, Syntax.Parse.module_ src) in
    Hashtbl.replace read_trees path read; read

(* The twin of module [m] of the program (Enum_twins), made at its first use, and the names it has;
   None for a module that is dynamic itself or has no Enum, and for a standard one but those of [std_twins]. *)
let std_twins = [ "http"; "calendar"; "snakehead_sockets"; "snakehead_tls" ]
let enum_twin st m =
  if String.contains m '/' || Enum_twins.is_twin m then None
  else
    let name = Enum_twins.twin_name m in
    let names tree = List.map (fun (_, (c : A.classdef), _) -> c.cname) (Enum_twins.enums_of tree) in
    match Hashtbl.find_opt Enum_twins.made name with
    | Some (_, (_, tree)) -> Some (name, names tree)
    | None ->
      match find_file st m with
      | Some (path, _) when not (Stdmods.in_dir path) || List.mem m std_twins ->
        let src, tree = match !given path with
          | Some given -> given
          | None -> read_tree path in
        if Enum_twins.enums_of tree = [] || is_dynamic st.dialects ~name:m path src tree then None
        else begin
          let twin = Enum_twins.make m ~cname:(cpp_module_name m) tree in
          (* (not in the library's directory: dynamic code as a program's) *)
          let place = if Stdmods.in_dir path then "<" ^ m ^ ".py>" else path in
          Hashtbl.replace Enum_twins.made name (place ^ " (its Enums in dynamic code)", ("# snakehead: mode=python\n", twin));
          Hashtbl.replace Enum_twins.mods (cpp_module_name name) (cpp_module_name m);
          List.iter (fun n -> Hashtbl.replace Enum_twins.has (cpp_module_name m, n) ()) (names tree);
          Some (name, names tree)
        end
      | _ -> None

(* `type Name = T` stands at the top of a module, as every alias does *)
let rec type_statements ~top (body : A.stmt list) =
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.AnnAssign (_, ann, _, _) when ann.loc = A.type_statement && not top ->
        error s.sloc "a type statement is supported only at the top of a module yet, outside functions, classes and blocks"
      | A.FunctionDef f -> type_statements ~top:false f.body
      | A.ClassDef c -> type_statements ~top:false c.cbody
      | _ -> List.iter (type_statements ~top:false) (W.blocks s)) body
(* The files read and parsed for this program, by path: its loads (load_program) parse each once.
   The tree is after the rewritings of the source that no choice of a load changes *)
let parsed_files : (string, string * A.module_) Hashtbl.t = Hashtbl.create 8
(* ... and those in python mode as they are without their hints (Syntax.Plain_hints): an Any written there is no hint to leave out. Lifetime: as parsed_files *)
let without_hints : (string, A.module_) Hashtbl.t = Hashtbl.create 8
(* the modules that use a thread pool, which dynamic code does not: the error, by path. Lifetime: as parsed_files *)
let pool_errors : (string, A.loc * string) Hashtbl.t = Hashtbl.create 2

(* What each module's names are read by (reach), of the load before this one: a load that looks for Anys
   takes it, as a name's hint changes nothing of it *)
let last_reach : (string, string list) Hashtbl.t option ref = ref None
let reach_of = ref 0   (* with how many typed functions that calls ask for (Syntax.Twins) *)
let last_unreached : (string * A.loc, unit) Hashtbl.t option ref = ref None   (* (unreached_functions) *)
let unreached_now : (string * A.loc, unit) Hashtbl.t option ref = ref None   (* those of this load *)

(* What the loading of a standard module made of it, for the next load of the program to take (load_unit): a load that looks for Anys
   changes the program's own trees, seldom one of these. Not of a module of an import cycle or one below such: each module
   it imports is one kept too, of the same version. What the loading tells other modules in tables that a load starts anew is told again:
   the passes that only read the tree run on it as they had it ([noted], [constants], [scanned]), the entries of the others are held.
   Lifetime: one program. SNAKEHEAD_CHECK_AGAIN=1 is without, =verify compares each with what a loading makes (Unchanged) *)
type kept = {
  version : int;
  key : kept_key;
  kdeps : (string * int) list;  (** in the order it asked for them *)
  kast : A.module_; kparsed : A.module_;
  kdefs : (string, A.stmt) Hashtbl.t; kdefs0 : (string, A.stmt) Hashtbl.t;
  knames : (string, target * A.loc) Hashtbl.t; kaliases : (string, string) Hashtbl.t; kexported : (string, unit) Hashtbl.t;
  ktop_lines : (string, int * bool) Hashtbl.t; kforeign : (string, unit) Hashtbl.t;
  noted : A.module_; constants : A.module_; scanned : A.module_;
  kreads : (string * A.loc) list;
  kuses : ((string * int * int) * W.top_use list) list;
  told : Class_consts.told;
  dyn : (A.module_ * A.module_) option;  (** of a dynamic module, every name of which is an Any: Dynamic.told_of *)
}
(* What of the program's state a standard module's tree goes by *)
and kept_key = { held : Class_consts.held; defaults : (string * int * int) list; typed : (string * string) list;
                 dynamic_of : dynamic_key }
(* ... a dynamic one's: the methods whose result is an Any for another's, the classes with a hook, the loops not to write twice, the hints
   dropped, the names that the program gives other values *)
and dynamic_key = { more : (string * (int * int)) list; hooks : ((string * string) * (string * string) option) list; loops : (string * int * int) list;
                    dropped : (int * int) list; wider : int; imports : (string * string) list; patched : string list }

(* Whether two loads kept different things (Unchanged.verified, for the tests): Driver.Kept_same, which compares values of any type *)
let kept_differ : (kept -> kept -> bool) ref = ref (fun (_ : kept) (_ : kept) -> false)

let kept_units : (string, kept) Hashtbl.t = Hashtbl.create 16   (* by path: the last *)
let versions = ref 0
(* the version of each module of this load that has one, by its Python name *)
let version_of : (string, int) Hashtbl.t = Hashtbl.create 16

(* ... and what is kept of it from one run of the compiler to the next (Library_store): what [unit_] is, with what its loading told in
   tables that the next load of the same program would find as they were, for the state [unit_.key]. [stamp] stands for the source, the key
   and [on], the modules it imports with their stamps *)
type stored = { stamp : string; on : (string * string) list; unit_ : kept; said : Library_store.told }

(* The version that stands for a stamp in this process, and back. Lifetime: the process *)
let version_at : (string, int) Hashtbl.t = Hashtbl.create 16
let stamp_of : (int, string) Hashtbl.t = Hashtbl.create 16
let version_for stamp = match Hashtbl.find_opt version_at stamp with
  | Some v -> v
  | None -> incr versions; Hashtbl.replace version_at stamp !versions; Hashtbl.replace stamp_of !versions stamp; !versions

(* `snakehead library-unit`: the variants of the standard modules made in this process, the last first, by the C++ name, and what
   is known of their bodies in each state ([library_unit]) *)
let making_units = ref false
let unordered_last : (string * string list) list ref = ref []   (* what Dynamic.not_in_order was told of the module just made *)
let recorded : (string, stored list) Hashtbl.t = Hashtbl.create 16
let recorded_bodies : (string * bool list, Unchanged.stored) Hashtbl.t = Hashtbl.create 16

(* (SNAKEHEAD_LIBRARY_STORE=verify) the modules compared in this process: the passes after a load add to the tables of a module too, so
   that at the next load of the program these may have more than its loading told *)
let compared : (string, unit) Hashtbl.t = Hashtbl.create 16

(* What reads, makes and compares them (Driver.Library_bytes): the file of a module, a stamp of its source's digest, its state and what it imports, what its
   loading told, and that told again *)
let file_of : (unit_ -> (stored, Unchanged.stored) Library_store.file option) ref = ref (fun (_ : unit_) -> (None : (stored, Unchanged.stored) Library_store.file option))
let stamp : (string -> kept_key -> (string * string) list -> string) ref = ref (fun _ (_ : kept_key) _ -> "")
let said : (file:string -> cname:string -> unordered:(string * string list) list -> A.module_ list -> Library_store.told) ref =
  ref (fun ~file:_ ~cname:_ ~unordered _ -> { Library_store.entries = Library_store.no_entries; unordered; walrus = false })
let say : (Library_store.told -> unit) ref = ref (fun (_ : Library_store.told) -> ())
let same_said : (first:bool -> Library_store.told -> Library_store.told -> bool) ref = ref (fun ~first:_ (_ : Library_store.told) (_ : Library_store.told) -> true)

let key_now (u : unit_) =
  { held = Class_consts.held ~md:u.cname; defaults = Def_defaults.computed_in u.display;
    typed = List.sort compare (Hashtbl.fold (fun k () l -> k :: l) Syntax.Twins.wanted []);
    dynamic_of = { more = List.sort compare (Hashtbl.fold (fun ((p, _) as k) () l -> if p = u.path then k :: l else l) Dynamic.gives_more []);
                   hooks = List.sort compare (Hashtbl.fold (fun k v l -> (k, v) :: l) Dynamic.hooked []);
                   loops = List.sort compare (Hashtbl.fold (fun ((p, _, _) as k) () l -> if p = u.path then k :: l else l) Typed_loops.refused []);
                   dropped = List.sort compare (Hashtbl.fold (fun (p, at) _ l -> if p = u.path then at :: l else l) Dropped_hints.dropped []); wider = Wider_hints.in_module u.cname;
                   imports = Hashtbl.find_all Anys.type_imports u.path; patched = Syntax.Module_stores.of_module "re" @ Syntax.Module_stores.of_module "warnings" } }

let rec require st (u : unit_) (n : string) (loc : A.loc) : unit_ =
  let package_self = n = u.pyname && u.package = Some u.pyname in
  if not (List.mem n u.deps) && not package_self then u.deps <- u.deps @ [ n ];
  match Hashtbl.find_opt st.units n with
  | Some v when package_self -> v
  | Some _ when n = st.root_py ->
    (* D7 (provisional): CPython runs the first module as __main__, and an import of it
       by its name runs it again, as another module *)
    Syntax.Diag.file := u.display;
    error loc "%s imports %s, the program's first module, by its name: CPython would run that module a second time, as the module %s besides __main__; not supported (a compile-time difference): move what other modules import from it into a module of its own"
      u.pyname n n
  | Some v ->
    (* a module still being loaded (on the stack) is an import cycle: CPython finds it partly
       initialised in sys.modules; its names are resolved once the cycle is loaded (Defer) *)
    if List.mem n st.stack && not (List.exists (fun (a, b, _, _) -> a = u.pyname && b = n) !closing) then
      closing := !closing @ [ (u.pyname, n, u.display, loc) ];
    v
  | None ->
    let path, is_pkg = match find_file st n with
      | Some f -> f
      | None -> Syntax.Diag.file := u.display; error loc "no module %s beside the program (%s)" n (rel_path n false) in
    if List.mem (List.hd (String.split_on_char '.' n)) cpythons_own && not (Stdmods.in_dir path) then begin
      Syntax.Diag.file := u.display;
      error loc "import of %s: CPython has a module of that name built in, which it imports instead of %s: rename the file" n (rel_path n is_pkg)
    end;
    let package = if is_pkg then Some n else (match String.rindex_opt n '.' with Some k -> Some (String.sub n 0 k) | None -> None) in
    (* a module of another search directory: named from the program's directory *)
    let rel = match st.dirs with
      | _ when String.starts_with ~prefix:"<" path -> path   (* (made here: Enum_twins) *)
      | first :: _ when find_in [ first ] n = Some (path, is_pkg) -> rel_path n is_pkg
      | _ -> relative_to st.root_dir path in
    let v = new_unit ~pyname:n ~cname:(cpp_module_name n) ~path ~display:path ~rel ~package (A.{ body = [] }) in
    load st v;
    Syntax.Diag.file := u.display;
    v

(* The absolute name of the module `from ... import` names. *)
and from_module (u : unit_) (s : A.stmt) modname level =
  if level = 0 then Option.get modname
  else begin
    let base = match u.package with
      | Some p -> p
      | None -> error s.sloc "a relative import outside a package (run the package's __main__.py, or import by the full name)" in
    let parts = String.split_on_char '.' base in
    let keep = List.length parts - (level - 1) in
    if keep <= 0 then error s.sloc "this relative import goes beyond the top-level package";
    let base = String.concat "." (List.filteri (fun j _ -> j < keep) parts) in
    match modname with Some m -> base ^ "." ^ m | None -> base
  end

(* What `from m import *` binds: m's __all__, or its names that do not start with _ (its
   definitions and what its own imports bind), as targets; and its imports of built-in
   modules and host APIs that bind such names, as statements to repeat. *)
and star_names st (u : unit_) (v : unit_) loc : (string * target) list * A.stmt list =
  (* a module still being loaded (an import cycle): what it binds is known once it is *)
  miss st v;
  let all = all_names v.ast.body in
  let wanted n =
    (match all with Some names -> List.mem n names | None -> n <> "" && n.[0] <> '_' && not (String.contains n '.') && not (Apart.is_temp n))
    && not (hidden v n) in
  let keys tbl = Hashtbl.fold (fun k _ acc -> k :: acc) tbl [] in
  let candidates = List.sort_uniq compare (List.filter wanted (keys v.defs @ keys v.names @ keys v.aliases @ Option.value all ~default:[])) in
  let targets = List.filter_map (fun n ->
      match resolve v n with
      | Some t -> Some (n, t)
      | None ->
        (* a submodule __all__ names, which the star import imports *)
        let sub = v.pyname ^ "." ^ n in
        if find_file st sub <> None then (ignore (require st u sub loc); Some (n, Mod sub)) else None) candidates in
  let stmts = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import aliases ->
        let kept = List.filter (fun (a : A.alias) ->
            let n = Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)) in
            wanted n && reexported_import v n (a.asname = Some (List.nth (String.split_on_char '.' a.aname) (List.length (String.split_on_char '.' a.aname) - 1)))) aliases in
        if kept = [] then None else Some { A.s = A.Import (List.map (fun (a : A.alias) -> { a with alias_loc = loc }) kept); sloc = loc }
      | A.ImportFrom (m, aliases, 0) ->
        let kept = List.filter (fun (a : A.alias) ->
            let n = Option.value a.asname ~default:a.aname in
            wanted n && reexported_import v n (a.asname = Some a.aname)) aliases in
        if kept = [] then None else Some { A.s = A.ImportFrom (m, List.map (fun (a : A.alias) -> { a with alias_loc = loc }) kept, 0); sloc = loc }
      | _ -> None) v.ast.body in
  (targets, stmts)

(* Parse [u], load what it imports, resolve and rewrite its uses of them. [again]: a second
   pass over a module loaded already, whose names an import cycle left unresolved (settle):
   from its parsed tree, with the modules it needs all loaded. *)
and load ?again st (u : unit_) =
  (* a standard module's imports are found among the standard modules only (std_importer) *)
  let saved = !std_importer in
  std_importer := Stdmods.in_dir u.path;
  Fun.protect ~finally:(fun () -> std_importer := saved) (fun () -> load_unit ?again st u)

(* The module's top with its `try: import m ... except ImportError: ...` decided: a module is there
   or not when the program is compiled. Where all are, the imports (and the else clause) stand at
   the top; where one is not, the imports before it and the clause that catches the error. So is an `if`
   after the imports whose test is hasattr() of one of them (module_test), with a raise of an ImportError in it. *)
and decided_imports st (u : unit_) (m : A.module_) : A.module_ =
  let is_import (s : A.stmt) = match s.s with A.Import _ | A.ImportFrom _ -> true | _ -> false in
  let there loc n =
    let first = List.hd (String.split_on_char '.' n) in
    let it = is_builtin st n || find_file st n <> None || is_namespace st n in
    if (not it) && List.mem first cpythons_modules then
      error loc "import %s in a try: CPython has this module and Snakehead does not, so the except clause would run here and not there; not supported" n;
    it in
  (* the name of the first module of an import that is not there *)
  let absent_of (s : A.stmt) = match s.s with
    | A.Import names -> Option.map (fun (a : A.alias) -> a.aname) (List.find_opt (fun (a : A.alias) -> not (there a.alias_loc a.aname)) names)
    | A.ImportFrom (name, _, level) -> let n = from_module u s name level in if there s.sloc n then None else Some n
    | _ -> None in
  let missing s = absent_of s <> None in
  let absent s = Option.value (absent_of s) ~default:"" in
  let catches = Syntax.Implicit_import.catches_import in
  let inert (s : A.stmt) = match s.s with
    | A.Pass | A.Expr { desc = A.Constant _; _ } -> true
    | A.Assign (ts, v) -> List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) ts
                          && (match v.desc with A.Constant _ | A.Name _ -> true | _ -> false)
    | A.AnnAssign ({ desc = A.Name _; _ }, _, Some { desc = A.Constant _ | A.Name _; _ }, _) -> true
    | _ -> false in
  (* the modules that these imports bind *)
  let bound (imports : A.stmt list) : env =
    let entry n m = (n, { bind = BMod m; since = None; top = true }) in
    within Scope.empty @@ List.concat_map (fun (s : A.stmt) -> match s.s with
        | A.Import names -> List.concat_map (fun (a : A.alias) -> match a.asname with
            | Some n -> [ entry n a.aname ]
            | None -> if String.contains a.aname '.' then [] else [ entry a.aname a.aname ]) names
        | A.ImportFrom (name, names, level) ->
          let m = from_module u s name level in
          List.filter_map (fun (a : A.alias) ->
              let sub = m ^ "." ^ a.aname in
              if find_file st sub <> None then Some (entry (Option.value a.asname ~default:a.aname) sub) else None) names
        | _ -> []) (List.rev imports) in
  let answer before (t : A.expr) =
    if List.exists (fun (s : A.stmt) -> W.def_name s = Some "hasattr" || List.mem "hasattr" (fst (scope_names [ s ]))) m.body then None
    else begin
      let r = module_test st u (bound before) t in
      Syntax.Diag.file := u.display;   (* (the module was loaded to be asked) *)
      r
    end in
  (* the import error that the one statement of a branch raises, with nothing to run for it *)
  let raised = function
    | [ { A.s = A.Raise (Some e, None); _ } ] when not (W.exists_expr (fun x -> x != e && match x.A.desc with A.Call _ | A.NamedExpr _ -> true | _ -> false) e) -> (
      match (match e.desc with A.Call (f, _, _) -> f.desc | d -> d) with
      | A.Name ("ImportError" | "ModuleNotFoundError" as n) -> Some n
      | _ -> None)
    | _ -> None in
  let catches_raised n (h : A.handler) =
    let rec named (e : A.expr) = match e.desc with
      | A.Name x -> x = n || List.mem x [ "ImportError"; "Exception"; "BaseException" ]
      | A.Tuple xs -> List.exists named xs
      | _ -> false in
    match h.htype with None -> true | Some e -> named e in
  let rec raises (s : A.stmt) = match s.s with
    | A.Raise _ -> error s.sloc "a raise in the except clause of an import that is not there is not supported yet"
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter raises) (W.blocks s) in
  (* imports that ran, and whose names the statements after them bind anew: under names of their own *)
  let replaced after (imports : A.stmt list) =
    let binds (s : A.stmt) = match s.s with
      | A.Import names -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) names
      | A.ImportFrom (_, names, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) names
      | _ -> fst (scope_names [ s ]) in
    let anew = List.concat_map binds after in
    let alias plain (a : A.alias) =
      let n = Option.value a.asname ~default:(plain a.aname) in
      if List.mem n anew then { a with asname = Some (Printf.sprintf "%s@replaced%d" n a.alias_loc.line) } else a in
    List.map (fun (s : A.stmt) -> match s.s with
        | A.Import names -> { s with A.s = A.Import (List.map (alias (fun n -> List.hd (String.split_on_char '.' n))) names) }
        | A.ImportFrom (m, names, level) -> { s with A.s = A.ImportFrom (m, List.map (alias Fun.id) names, level) }
        | _ -> s) imports in
  let rec stmt (s : A.stmt) : A.stmt list = match s.s with
    | A.Try (body, handlers, orelse, final) when List.exists is_import body ->
      let rec split before = function
        | ({ A.s = A.If (t, x, y); _ } as c) :: rest when List.exists is_import before -> (
          match answer before t with
          | None -> `There (List.rev before, c :: rest)
          | Some v ->
            let live = if v then x else y in
            match raised live with
            | Some n when List.exists (catches_raised n) handlers -> `Raised (List.find (catches_raised n) handlers, List.rev before)
            | _ -> split before (live @ rest))
        | (x : A.stmt) :: rest when is_import x -> if missing x then `Missing (x, List.rev before) else split (x :: before) rest
        | x :: rest when inert x -> split (x :: before) rest
        | rest -> `There (List.rev before, rest) in
      (match split [] body with
       | `Missing (x, before) -> (
         match List.find_opt catches handlers with
         | None -> body   (* (the import's own error says that there is no such module) *)
         | Some h ->
           let at = (u.display, x.sloc, absent x) in
           if not (List.mem at !not_there) then not_there := at :: !not_there;
           if h.hname <> None then error x.sloc "this module is not there, and `except ... as %s` of an import decided when compiling is not supported yet: leave the name out" (Option.get h.hname);
           List.iter raises h.hbody;
           List.concat_map stmt (before @ h.hbody @ final))
       | `Raised (h, before) ->
         if h.hname <> None then error s.sloc "`except ... as %s` of an import decided when compiling is not supported yet: leave the name out" (Option.get h.hname);
         List.iter raises h.hbody;
         let after = List.concat_map stmt (h.hbody @ final) in
         replaced after before @ after
       | `There (imports, []) -> imports @ List.concat_map stmt (orelse @ final)
       | `There (imports, rest) ->
         if List.exists is_import rest then error s.sloc "an import after other code in a try is not supported yet: put the imports first";
         imports @ [ { s with s = A.Try (rest, handlers, orelse, final) } ])
    | _ -> [ s ] in
  { A.body = List.concat_map stmt m.body }

and load_unit ?(again = false) st (u : unit_) =
  let may = not again && Lazy.force Unchanged.enabled && Stdmods.in_dir u.path && !loading_types = [] && Hashtbl.length Const_params.copies = 0 in
  match if may && not (Lazy.force Unchanged.verified) then Hashtbl.find_opt kept_units u.path else None with
  | Some k when k.key = key_now u && take_kept st u k -> ()
  | _ ->
    let there = may && not !making_units in
    match if there && not (Lazy.force Library_store.verified) then stored_variant u else None with
    | Some s when take_stored st u s -> ()
    | _ ->
      load_unit_anew ~again ~may st u;
      if there && Lazy.force Library_store.verified then compare_stored u

(* The variant of [u] in its file for the state that the program has *)
and stored_variant (u : unit_) =
  match !file_of u with
  | Some { variants = _ :: _ as l; _ } -> let key = key_now u in List.find_opt (fun s -> s.unit_.key = key) l
  | _ -> None

and take_stored st (u : unit_) s =
  let k = { s.unit_ with version = version_for s.stamp; kdeps = List.map (fun (n, d) -> (n, version_for d)) s.on } in
  take_kept st u k && (!say s.said; Hashtbl.replace kept_units u.path k; true)

(* (SNAKEHEAD_LIBRARY_STORE=verify) [u], just made, and its file's variant *)
and compare_stored (u : unit_) =
  match Hashtbl.find_opt kept_units u.path, !file_of u with
  | Some k, Some f when Hashtbl.mem version_of u.pyname ->
    (match List.find_opt (fun s -> s.unit_.key = k.key) f.variants with
     | Some s when List.for_all (fun (n, d) -> Option.bind (Hashtbl.find_opt version_of n) (Hashtbl.find_opt stamp_of) = Some d) s.on ->
       let now : Library_store.told = said_of u k and first = not (Hashtbl.mem compared u.path) in
       Hashtbl.replace compared u.path ();
       let same = List.map fst k.kdeps = List.map fst s.on && not (!kept_differ k s.unit_) && !same_said ~first now s.said in
       if same then begin
         let version = version_for s.stamp in
         Hashtbl.replace version_of u.pyname version; Hashtbl.replace kept_units u.path { k with version }
       end
       else prerr_endline (Printf.sprintf "%s: internal error: the module %s is not loaded as its file in the library's store has it" u.display u.pyname)
     | _ -> ())
  | _ -> ()

and said_of (u : unit_) (k : kept) =
  !said ~file:u.display ~cname:u.cname ~unordered:!unordered_last
    (k.kast :: k.kparsed :: k.noted :: k.scanned :: (match k.dyn with Some (a, b) -> [ a; b ] | None -> []))

(* [u] as [k] has it; whether it could be: a module that it imports may be another now, and [u] is loaded then *)
and take_kept st (u : unit_) (k : kept) =
  let hoisted = st.hoisted in
  Syntax.Diag.file := u.display;
  Hashtbl.replace st.units u.pyname u;
  st.stack <- u.pyname :: st.stack;
  u.stack_at <- st.stack; u.types_at <- [];
  Hashtbl.replace st.provisional u.pyname ();
  Syntax.Dyn_protocols.forget u.cname;
  (* (a module it imports is loaded now, for the first time, or was before) *)
  List.iter (fun (n, _) -> ignore (require st u n A.no_loc)) k.kdeps;
  st.stack <- List.tl st.stack;
  if not (List.for_all (fun (n, v) -> Hashtbl.find_opt version_of n = Some v) k.kdeps) then begin
    u.deps <- []; Hashtbl.remove st.units u.pyname; Hashtbl.remove st.provisional u.pyname; st.hoisted <- hoisted;
    false
  end
  else begin
    Syntax.Diag.file := u.display;
    Hashtbl.replace Types.dialects u.cname (if k.dyn = None then Syntax.Dialect.default else Syntax.Dialect.Python);
    Dynamic.note_bases ~dynamic:(k.dyn <> None) k.noted.body;
    Whose.note ~std:u.cname k.noted.body;
    (match k.dyn with
     | None -> Class_consts.note_assignments ~standard:true k.constants
     | Some trees ->
       Anys.everything u.path;
       Hashtbl.replace Types.dynamic_mods u.cname ();
       Dynamic.own_kinds := [ "Enum" ];
       Dynamic.tell_again ~path:u.path trees);
    Class_consts.tell k.told;
    Ffi.scan ~cname:u.cname k.scanned.body;
    (* (copies, as this load may add to them) *)
    u.defs <- Hashtbl.copy k.kdefs; u.defs0 <- Hashtbl.copy k.kdefs0; u.names <- Hashtbl.copy k.knames; u.aliases <- Hashtbl.copy k.kaliases;
    u.exported <- Hashtbl.copy k.kexported; u.top_lines <- Hashtbl.copy k.ktop_lines; u.foreign <- Hashtbl.copy k.kforeign;
    u.ast <- k.kast; u.parsed <- k.kparsed;
    Hashtbl.replace type_only_reads u.cname k.kreads;
    List.iter (fun (at, uses) -> Hashtbl.replace W.top_uses at uses) k.kuses;
    st.order <- st.order @ [ u ];
    Hashtbl.remove st.provisional u.pyname;
    Hashtbl.replace version_of u.pyname k.version;
    true
  end

(* [u], just loaded, for the next load *)
and keep st (u : unit_) key dyn (noted, constants, scanned) =
  let ours = List.map (fun n -> (n, Hashtbl.find_opt version_of n)) u.deps in
  if not (Hashtbl.mem st.incomplete u.pyname) && u.types_only = [] && List.for_all (fun (_, v) -> v <> None) ours
     && not (Hashtbl.fold (fun (file, _, _) _ any -> any || file = u.display) Syntax.Typing_forms.declared_twice false) then begin
    incr versions;
    let k = { version = !versions; key; kdeps = List.map (fun (n, v) -> (n, Option.get v)) ours; kast = u.ast; kparsed = u.parsed;
              kdefs = Hashtbl.copy u.defs; kdefs0 = Hashtbl.copy u.defs0; knames = Hashtbl.copy u.names; kaliases = Hashtbl.copy u.aliases;
              kexported = Hashtbl.copy u.exported; ktop_lines = Hashtbl.copy u.top_lines; kforeign = Hashtbl.copy u.foreign; noted; constants; scanned;
              kreads = Option.value (Hashtbl.find_opt type_only_reads u.cname) ~default:[];
              kuses = Hashtbl.fold (fun ((c, _, _) as at) uses l -> if c = u.cname then (at, uses) :: l else l) W.top_uses [];
              told = Class_consts.told ~md:u.cname; dyn } in
    let version = match Hashtbl.find_opt kept_units u.path with
      | Some b when Lazy.force Unchanged.verified && b.key = key && b.kdeps = k.kdeps ->
        if !kept_differ b k then
          prerr_endline (Printf.sprintf "%s: internal error: the module %s is not loaded as it was in the load before" u.display u.pyname);
        b.version
      | _ -> k.version in
    Hashtbl.replace kept_units u.path { k with version };
    Hashtbl.replace version_of u.pyname version;
    if !making_units then begin
      let on = List.map (fun (n, v) -> (n, Hashtbl.find stamp_of v)) k.kdeps in
      let stamp = !stamp (Digest.file u.path) key on in
      Hashtbl.replace stamp_of version stamp;
      let made = Option.value (Hashtbl.find_opt recorded u.cname) ~default:[] in
      if not (List.exists (fun s -> s.stamp = stamp) made) then
        Hashtbl.replace recorded u.cname ({ stamp; on; unit_ = { k with version = 0; kdeps = [] }; said = said_of u k } :: made)
    end
  end

and load_unit_anew ~again ~may st (u : unit_) =
  let key = if may then Some (key_now u) else None in
  let typed = ref false and dyn = ref None and noted = ref A.{ body = [] } and constants = ref A.{ body = [] } and scanned = ref A.{ body = [] } in
  let saved_hoisted = st.hoisted in
  st.hoisted <- [];
  let unordered = !Dynamic.not_in_order_now in
  Dynamic.not_in_order_now := [];
  Syntax.Diag.file := u.display;
  let ast =
    if again then begin
      st.stack <- u.stack_at; loading_types := u.types_at;
      Hashtbl.reset u.defs;
      Hashtbl.iter (Hashtbl.replace u.defs) u.defs0;
      Hashtbl.filter_map_inplace (fun (c, _, _) uses -> if c = u.cname then None else Some uses) W.top_uses;
      u.ast <- u.parsed;
      u.parsed
    end
    else begin
      Hashtbl.replace st.units u.pyname u;
      st.stack <- u.pyname :: st.stack;
      u.stack_at <- st.stack; u.types_at <- !loading_types;
      Hashtbl.replace st.provisional u.pyname ();
      let source () =
        let src, parsed = match given_or_made u.path with
          | Some (src, Some tree) -> (src, tree)
          | Some (src, None) -> (src, Syntax.Parse.module_ src)
          | None -> read_tree u.path in
        if not (is_dynamic st.dialects ~name:u.pyname u.path src parsed) then Syntax.Type_comments.refuse src;
        (* what CPython 3.14 warns of when it compiles the tree: always an error here *)
        Syntax.Cpython_warnings.check parsed;
        if Project.own_module u.path then Syntax.Diag.override ~file:u.display ~name:u.pyname else Hashtbl.remove Syntax.Diag.overridden u.display;
        Syntax.Ignores.note ~file:u.display ~own:(Project.own_module u.path) src;
        Syntax.Options.note ~file:u.display ~own:(Project.own_module u.path) ~main:(u.pyname = st.root_py) src;
        Syntax.Walrus.check parsed;
        Syntax.Scope_errors.check parsed;
        type_statements ~top:true parsed.body;
        if not (Stdmods.in_dir u.path) then Stdmods.check_files parsed.body;
        (* (before the types in python mode's expressions go: Plain_hints) *)
        let parsed = Syntax.Make_forms.module_ ~dynamic:(is_dynamic st.dialects ~name:u.pyname u.path src parsed) parsed in
        (* open(), input() and sys.stdin, which every module sees, are io's *)
        let parsed = if u.pyname <> "io" && u.pyname <> "snakehead_sys" then Syntax.Implicit_import.files ~allowed:!Stdmods.files_allowed parsed else parsed in
        let parsed = if Stdmods.in_dir u.path then parsed else
            Syntax.Decided_ifs.module_ ~dynamic:(is_dynamic st.dialects ~name:u.pyname u.path src parsed) ~standard:Stdmods.has parsed in
        let parsed = if Stdmods.in_dir u.path || in_loaded u.path then parsed else Syntax.Implicit_import.on_some_systems (Syntax.Network_names.module_ parsed) in
        let parsed = if Stdmods.in_dir u.path then parsed else
            let dynamic = is_dynamic st.dialects ~name:u.pyname u.path src parsed in
            if dynamic && not (Enum_twins.is_twin u.pyname) then Syntax.Plain_hints.refuse_fixed parsed;
            (* (a typed module's Enums as dynamic code has them, Enum_twins, keep its hints) *)
            (* (and so does what the compiler writes for the modules that the program loads: Driver.Exports, Driver.Adapters) *)
            let plain = !Syntax.Plain_hints.on && dynamic && not (Enum_twins.is_twin u.pyname || made u) in
            if !Syntax.Plain_hints.on && not dynamic then Syntax.Plain_hints.typed_code := true;
            if not dynamic then Dynamic.note_typed_stores parsed;
            if !Syntax.Plain_hints.on && not (in_loaded u.path) then
              (if dynamic then Syntax.Crossing_names.note_python u.pyname else Syntax.Crossing_names.note_typed) ~absolute:(from_module u) parsed;
            if !Syntax.Plain_hints.on && dynamic && !Syntax.Plain_hints.found = None && List.exists Syntax.Diag.anywhere Syntax.Plain_hints.of_hints then raise Syntax.Plain_hints.Hints_looked_at;
            if plain && not (Stdmods.in_dir u.path) then Dropped_hints.note_said u.path parsed;
            let parsed = if plain then Syntax.Plain_hints.module_ ~keeps:(Syntax.Crossing_names.keeps u.pyname) (Syntax.Singledispatch.module_ parsed) else parsed in
            let parsed = if dynamic then Syntax.Type_aliases.module_ parsed else parsed in
            let parsed = if plain then Syntax.Plain_hints.without_unread parsed else parsed in
            if plain then Hashtbl.replace without_hints u.path parsed;
            Syntax.Complex_forms.module_ ~dynamic ~loaded:(in_loaded u.path) (Syntax.Except_star.module_ ~dynamic parsed) in
        let parsed = if Stdmods.in_dir u.path then parsed else Syntax.Std_names.module_ ~dynamic:(is_dynamic st.dialects ~name:u.pyname u.path src parsed)
            ~up:(List.length (String.split_on_char '.' u.pyname) - if Filename.basename u.path = "__init__.py" && not (String.ends_with ~suffix:"__init__" u.pyname) then 0 else 1) parsed in
        let parsed = if Stdmods.in_dir u.path then parsed else Syntax.Warn_places.module_ ~file:u.display ~name:(if u.pyname = st.root_py then "__main__" else u.pyname) ~src parsed in
        let parsed = if Stdmods.in_dir u.path then parsed else Syntax.Place.expand ~pyname:u.pyname ~path:u.path parsed in
        let parsed = if Stdmods.in_dir u.path || in_loaded u.path || not (is_dynamic st.dialects ~name:u.pyname u.path src parsed) then parsed else Syntax.Const_eval.module_ parsed in
        (* (dataclasses' functions copy() values: the program's copy) *)
        let parsed = if in_loaded u.path || (!loaded <> None && u.pyname = "_dyn_dataclasses") then
            Syntax.Loaded.module_ ~file:u.path ~twins:(in_loaded u.path && not !Syntax.Loaded.native) ~own:own_of_loaded ~standard:Stdmods.has ~given:Given_std.has ~absolute:(from_module u) (Syntax.Bare_locals.module_ ~dynamic:true (Syntax.Singledispatch.module_ parsed)) else parsed in   (* (it leaves hints out) *)
        let parsed = decided_imports st u parsed in
        if not (Stdmods.in_dir u.path) then Stdmods.check_any_size parsed.body;
        let parsed = if not (Stdmods.in_dir u.path) && (is_dynamic st.dialects ~name:u.pyname u.path src parsed)
          then Syntax.Coroutines.module_ parsed else parsed in
        let ast = Syntax.Suspend.module_ parsed in
        let ast = { A.body = strip_future ast.body } in
        let ast = { A.body = heap_imports ast.body } in
        (* the functions and classes defined more than once (Syntax.Redefined); the REPL names its definitions itself *)
        let ast = if not (Stdmods.in_dir u.path) && not (List.mem u.path !Dynamic.forced)
                     && (is_dynamic st.dialects ~name:u.pyname u.path src parsed)
          then begin
            Syntax.Local_classes.marks := true;
            Syntax.Cells.module_ (Syntax.Class_scopes.module_ (Syntax.Redefined.module_ ast))
          end else ast in
        (* the classes defined inside functions (Syntax.Local_classes), and inside classes (Syntax.Nested) *)
        Syntax.Local_classes.marks := not (Stdmods.in_dir u.path) && (is_dynamic st.dialects ~name:u.pyname u.path src parsed);
        let ast = Syntax.Nested.module_ (Syntax.Local_classes.module_ ast) in
        if not (Stdmods.in_dir u.path) && not (Pools.own_package (fun m -> find_file st m)) then begin
          (try Pools.check ~dynamic:true ast.body with Syntax.Diag.Error (l, why) -> Hashtbl.replace pool_errors u.path (l, why));
          Pools.check ~dynamic:false ast.body
        end;
        let ast = if Stdmods.in_dir u.path then ast else Pools.module_ ast in
        (* @contextmanager and nullcontext() (Syntax.Ctxmgr), before the imports are resolved:
           the rewrite imports what it uses *)
        let ast = Syntax.Ctxmgr.module_ ast in
        (* Thread(target=f, args=(...)) (Syntax.Threads), the same way *)
        (src, Syntax.Threads.module_ ast) in
      let src, ast = match Hashtbl.find_opt parsed_files u.path with
        | Some m -> m
        | None -> let m = source () in Hashtbl.replace parsed_files u.path m; m in
      (* the program's own decorators (Syntax.Decorate) *)
      let forced = List.mem u.path !Dynamic.forced in
      let dialect = dialect_of st.dialects ~name:u.pyname u.path src ast in
      Hashtbl.replace Types.dialects u.cname dialect;
      let marked = dialect = Syntax.Dialect.Python in
      (* (at the REPL's prompt nothing is inferred: what a function takes would be told from the calls typed so
         far, another thing at each chunk) *)
      if forced || (marked && (Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname || !Dynamic.late_names
                                || Hashtbl.mem Syntax.Ctxmgr.unannotated !Syntax.Diag.file)) then Anys.everything u.path;
      (* (names of a standard module that the program gives other values are dynamic code's: Syntax.Module_stores) *)
      if not (Stdmods.in_dir u.path) && (Syntax.Module_stores.takes_patched ast || Syntax.Module_stores.of_module u.pyname <> []) then
        if marked then Hashtbl.replace Anys.some u.path ()
        else error A.no_loc "this module uses a module whose names another one gives other values: mark it as dynamic code (# snakehead: mode=python)";
      let whole = Hashtbl.mem Anys.whole u.path and some = Hashtbl.mem Anys.some u.path in
      let dynamic = whole || some in
      Class_consts.one_meaning ~dynamic:(dynamic || marked) ast;
      if dynamic then Option.iter (fun (l, why) -> error l "%s" why) (Hashtbl.find_opt pool_errors u.path)
      else Option.iter (fun (l, why) -> error l "%s" why) (Hashtbl.find_opt Syntax.Ctxmgr.unannotated !Syntax.Diag.file);
      if marked && not dynamic && all_hinted ast.body then Hashtbl.replace Types.hinted_mods u.cname ();
      if marked && not dynamic then (Hashtbl.replace Types.marked_mods u.cname (); Hashtbl.replace Anys.marked u.display u.path);
      (* `import typing as t` and the like (Syntax.Module_forms) *)
      let ast = Class_consts.plain_texts ~md:u.cname (Syntax.Module_forms.module_ ~dynamic (Syntax.Bare_locals.module_ ~dynamic ast)) in
      Syntax.Dyn_protocols.forget u.cname;
      (* (the solver's own load has the program as it is written, whose special methods, descriptors and the like the solver knows: Flow.own_load) *)
      let formed = dynamic && not (!Flow.own_load && not (Stdmods.in_dir u.path) && not whole) in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Class_facts.module_ ast else ast in
      let ast = if Stdmods.in_dir u.path then ast else Syntax.Docs.module_ ~name:(if u.pyname = st.root_py then "__main__" else u.pyname) ~dynamic ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Abcs.module_ ast else ast in
      let ast = if formed && (u.pyname = Syntax.Abcs.own_module || not (Stdmods.in_dir u.path)) then Syntax.Dyn_protocols.module_ ~md:u.cname ast else ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Str_results.module_ ast else ast in
      if (marked || dynamic) && not (formed || Stdmods.in_dir u.path) then ignore (Syntax.Str_results.look ast);
      let ast = if dynamic && not (Stdmods.in_dir u.path) then Syntax.Method_forms.module_ ast else ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Small_forms.module_ (Syntax.Attribute_hooks.module_ (Syntax.Class_forms.module_ (Syntax.Descriptors.module_ ast))) else ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Globals_read.module_ @@ Syntax.Locals_read.module_ (Syntax.Function_attrs.module_ ~main:(u.pyname = st.root_py) ast) else ast in
      let ast = if dynamic && not (Stdmods.in_dir u.path) then Module_values.module_ ~path:u.path (Syntax.Sys_forms.module_ ast) else ast in
      let ast = if not dynamic then ast
        else if Stdmods.in_dir u.path then (match u.pyname with
            | "_dyn_re" -> Syntax.Module_stores.settable ~md:"re" ~apart:true ast
            | "warnings" -> Syntax.Module_stores.settable ~md:"warnings" ~apart:false ast
            | _ -> ast)
        else
          Syntax.Module_stores.with_flags @@ Syntax.Module_stores.calls
            ~own:(fun m -> find_file st m <> None && not (Stdmods.is_std_module m) && not (Hashtbl.mem st.units m))
            ~std:(fun m n -> m = "warnings" && not (Hashtbl.mem st.units "warnings") && List.mem n [ "showwarning"; "formatwarning"; "filters"; "defaultaction"; "onceregistry" ]
                             || m = "re" && not (Hashtbl.mem st.units "_dyn_re") && List.mem n [ "compile"; "match"; "fullmatch"; "search"; "sub"; "subn"; "split"; "findall"; "finditer"; "escape" ])
            (Syntax.Module_stores.settable ~md:u.pyname ~apart:false (Syntax.Coroutines.by_name ~names:(Syntax.Module_stores.of_module u.pyname) ast)) in
      if not dynamic then Syntax.Final_names.module_ ast;
      let ast = if dynamic || Stdmods.in_dir u.path then ast else Final_values.module_ ast in
      (* (of a module in python mode only what typed code goes by has its hints: Crossing_names) *)
      let generics = not dynamic || !Syntax.Plain_hints.on && Syntax.Crossing_names.keeps_any u.pyname in
      let ast = Syntax.New_types.module_ (if generics then Syntax.Old_generics.module_ ast else ast) in
      let ast = Syntax.Typing_forms.module_ ~dynamic ast in
      let ast = if Stdmods.in_dir u.path then ast else Syntax.Split_empties.module_ ~dynamic ast in
      let ast = if (marked || dynamic) && not (Stdmods.in_dir u.path) then Syntax.Held_ranges.module_ (Syntax.Seen_dels.module_ ast) else ast in
      if !Syntax.Plain_hints.on then
        List.iter (fun (file, (h : A.expr), f) ->
            if file = u.display then begin
              if whole || !Syntax.Plain_hints.no_guess || Hashtbl.mem Anys.names (Anys.Field f) then
                ignore (Dropped_hints.drop u.path h f "it is given a value that is not shown to be of that type")
              else Hashtbl.replace Types.inferred_anns (u.cname, h.loc) ()
            end) !Syntax.Plain_hints.guessed;
      let ast = if marked then Anys.with_type_imports u.path (if dynamic then Dropped_hints.without u.path ast else ast) else ast in
      (* collections, heapq and the like as dynamic code has them (Syntax.Twins) *)
      (* (a module that a program loads may not copy objects, as asdict() of any object does: the compiler's own there) *)
      (* (typed code's form, until something wants the other: Anys.std_other) *)
      let late m = not whole && Syntax.Module_stores.of_module m = [] && List.mem m Syntax.Twins.by_module && not (Hashtbl.mem Anys.std_modules m) in
      let twin m = match Syntax.Twins.of_std m with Some _ when late m -> None | Some t -> Some t | None -> enum_twin st m in
      let absolute ~level m = if level = 0 then m else
          (match u.package with Some _ -> Some (from_module u { A.s = A.Pass; sloc = A.no_loc } m level) | None -> None) in
      let ast = if dynamic && not (Stdmods.in_dir u.path) && not (Enum_twins.is_twin u.pyname)
        then Syntax.Twins.module_ ~twin ~absolute
            ~note:(fun m l -> Hashtbl.replace Anys.std_uses (u.path, Anys.at l) m) { A.body = Dynamic.library_names ast.body } else ast in
      let ast = if dynamic then ast else Total_ordering.take ~md:u.cname ast in
      let ast = if dynamic && not (Stdmods.in_dir u.path) then Syntax.Singledispatch.module_ (Total_ordering.written_out ast) else ast in
      let ast = Syntax.Decorate.module_ ~dynamic ~typed:(not whole && not (Stdmods.in_dir u.path)) ast in
      (* the classes with a __next__ (Syntax.Iterclass); dynamic code walks its objects itself *)
      let ast = if not dynamic then Syntax.Iterclass.module_ ast
        else if whole || Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname then ast
        else Syntax.Iterclass.module_ ast in
      (* private names in class bodies: `self.__x` in class C is `self._C__x`, as CPython
         compiles it (Syntax.Mangle) *)
      let ast = Syntax.Mangle.module_ ast in
      let ast = if not (Stdmods.in_dir u.path) then Syntax.Several_bases.module_ ~dynamic ~md:u.pyname
            ~absolute:(fun m level -> match from_module u { A.s = A.Pass; sloc = A.no_loc } m level with n -> Some n | exception Syntax.Diag.Error _ -> None) ast else ast in
      (* (where every class has one base, copies too) *)
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.New_method.module_ ast else ast in
      let ast = if Stdmods.in_dir u.path then ast else Syntax.Own_member.module_ ast in
      let ast = Syntax.Read_params.numeric ast in
      let ast = if (dynamic && not (Class_consts.is_adapter u.cname)) || Stdmods.in_dir u.path then ast else Syntax.Read_params.module_ ~md:u.cname ast in
      let ast = Syntax.Overloads.module_ ~md:u.cname ast in
      let ast = Super_args.module_ ast in
      let ast = if (marked || dynamic) && not (Stdmods.in_dir u.path) then Bare_hints.module_ ~any:((dynamic || !Flow.all_names) && !Flow.solved) ~written:(lazy (match Hashtbl.find_opt without_hints u.path, Hashtbl.find_opt parsed_files u.path with
          | Some m, _ -> m | None, Some (src, _) -> Syntax.Parse.module_ src | None, None -> ast)) u.path ast else ast in
      let ast = Class_copies.module_ ~file:u.display ast in
      let ast = if (marked || dynamic) && not (Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname || Class_consts.is_adapter u.pyname || !loaded <> None && not (List.mem u.path !Dynamic.forced)) then begin
          if not (Hashtbl.mem Wider_hints.places u.cname) then Option.iter (Wider_hints.note_source u.cname) (Hashtbl.find_opt without_hints u.path);
          Wider_hints.module_ ~whole:(dynamic && whole) ~path:u.path u.cname ast end else ast in
      let ast = Apart.module_ ~file:u.display ast in
      let ast = Const_params.module_ ~file:u.display ast in
      (* dynamic code (Dynamic): a module marked `# snakehead: mode=python` has its unannotated
         names declared as Any, and its Any values used without narrowing *)
      Dynamic.adapters := Class_consts.is_adapter u.pyname;
      (* (super().$set_x(v): the setter of the class above, which Python has no name for: Driver.Adapters) *)
      let ast = if not !Dynamic.adapters then ast else
          let setter = "_snk_set_" in
          { A.body = List.map (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
                | A.Attribute (o, n) when String.starts_with ~prefix:setter n ->
                  let k = String.length setter in { e with desc = A.Attribute (o, setter_prefix ^ String.sub n k (String.length n - k)) }
                | _ -> e)) ast.body } in
      if not !Dynamic.adapters then Dynamic.note_bases ~dynamic ast.body;
      Whose.note ?std:(if Stdmods.in_dir u.path then Some u.cname else None) ast.body;
      typed := not marked || (whole && not some && not forced);
      noted := ast;
      let ast =
        if dynamic && !Flow.own_load && not (whole || Stdmods.in_dir u.path || forced) then begin
          Hashtbl.replace Types.dynamic_mods u.cname ();
          Hashtbl.replace Types.mixed_mods u.cname ();
          Dynamic.for_solver ~path:u.path ~md:u.pyname ~package:u.package ast
        end
        else if dynamic then begin
          Hashtbl.replace Types.dynamic_mods u.cname ();
          if not whole then Hashtbl.replace Types.mixed_mods u.cname ();
          let ast = if Stdmods.in_dir u.path then ast else Class_consts.slice_objects ast in
          let ast = if Stdmods.in_dir u.path || forced then ast else Before_dynamic.module_ (Class_consts.unpacked ast) in
          Dynamic.own_kinds := if Stdmods.in_dir u.path then [ "Enum" ] else Dynamic.enum_kinds;
          Dynamic.module_ ~path:u.path ~md:u.pyname ?package:u.package ~known:(if forced then !Dynamic.known else [])
            ~note:(fun tree ->
                if not (Stdmods.in_dir u.path) then Hashtbl.replace Dropped_hints.trees u.path (u.display, tree);
                if not whole then (Hashtbl.replace Anys.trees u.path (u.display, tree); ignore (Anys.start u.path)))
            (Def_defaults.module_ ~const_shape ~dynamic ~inferred:(not whole) (Class_consts.unpacked ast))
          |> fun tree -> dyn := Some !Dynamic.told_of; tree
        end
        else
          let ast = if Stdmods.in_dir u.path then ast else Syntax.Local_classes.without_hooks ast in
          let () = if not (Stdmods.in_dir u.path) then Dynamic.note_meanings ~md:u.pyname ~package:u.package ast.body in
          (* the built-in slice as a name (a parameter's type, isinstance(k, slice), slice(1, 2)): stdlib/'s class *)
          let ast = if u.pyname <> "snakehead_slice" && Syntax.Implicit_import.(reads "slice" ast.body || annotates "slice" ast.body) && not (Syntax.Implicit_import.binds "slice" ast.body) then
              { A.body = Syntax.Implicit_import.add ~m:"snakehead_slice" "slice" ast.body } else ast in
          (* the built-in memoryview, alike *)
          let ast = if u.pyname <> "snakehead_memoryview" && Syntax.Implicit_import.(reads "memoryview" ast.body || annotates "memoryview" ast.body)
                       && not (Syntax.Implicit_import.binds "memoryview" ast.body) then
              { A.body = Syntax.Implicit_import.add ~m:"snakehead_memoryview" "memoryview" ast.body } else ast in
          (* __exit__(self, *exc: object) (Syntax.Exit_args) *)
          let ast = Syntax.Exit_args.module_ ast in
          let ast = if marked || Stdmods.in_dir u.path then ast else Late_attributes.module_ ast in
          constants := ast;
          Def_defaults.module_ ~const_shape ~dynamic ~inferred:true (Class_consts.module_ ~const_shape ~md:u.cname ast) in
      (* the modules of snakehead.ffi it imports (Ffi): the checker sees their lib as a module of
         host functions *)
      Ffi.scan ~cname:u.cname ast.body;
      scanned := ast;
      let ast = { A.body = Cdata_check.callbacks ~cname:u.cname ast.body } in
      (* as parsed: a module of an import cycle may be read (its __all__, its `global`s) before
         it is loaded. An `if TYPE_CHECKING:` block's imports of the program's modules are not
         run-time imports: they are left out here too, so the import-cycle simulation below does
         not take them for ones. (The standard modules' stay: a second pass binds them again.) *)
      let type_only (s : A.stmt) =
        match s.s with
        | A.Import aliases ->
          let kept = List.filter (fun (a : A.alias) -> is_builtin st a.aname || find_file st a.aname = None) aliases in
          if kept = [] then None else Some { s with s = A.Import kept }
        | A.ImportFrom (modname, _, level) ->
          let absolute = from_module u s modname level in
          if is_builtin st absolute || find_file st absolute = None then Some s else None
        | _ -> Some s in
      let parsed = List.concat_map (fun (s : A.stmt) ->
          match s.s with
          | A.If (test, block, []) when (match test.desc with A.Name "TYPE_CHECKING" -> true | _ -> false) ->
            [ { s with s = A.If (test, List.filter_map type_only block, []) } ]
          | _ -> [ s ]) ast.body in
      u.parsed <- { A.body = parsed };
      u.ast <- ast;
      u.types_only <- Hashtbl.fold (fun n () acc -> n :: acc) (W.type_only_names ast.body) [];
      ast
    end in

  let bound_at (s : A.stmt) import n = if not (Hashtbl.mem u.top_lines n) then Hashtbl.replace u.top_lines n (s.sloc.line, import) in
  if not again then begin
    List.iter (fun (s : A.stmt) -> match W.def_name s with Some n -> Hashtbl.replace u.defs n s | None -> ()) ast.body;
    W.with_module_body ast.body (fun () ->
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef f -> bound_at s false f.fname
            | A.ClassDef c -> bound_at s false c.cname
            | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) when W.is_module_constant s -> bound_at s false n
            | _ -> ()) ast.body);
    statement_defs u ast.body;
    Hashtbl.iter (Hashtbl.replace u.defs0) u.defs
  end;
  let import_stmts (s : A.stmt) =
      match s.s with
      | A.Import aliases ->
        let markers = ref [] in
        let kept = List.filter (fun (a : A.alias) ->
            if is_builtin st a.aname || (find_file st a.aname = None && not (is_namespace st a.aname)) then begin
              (* the standard library's: bound here too *)
              bound_at s true (match a.asname with Some x -> x | None -> List.hd (String.split_on_char '.' a.aname));
              true
            end
            else begin
              if find_file st a.aname <> None then begin
                (* the packages above it first: their __init__.py run before it *)
                List.iter (fun p ->
                    ignore (require st u p a.alias_loc);
                    markers := !markers @ [ marker s p ]) (parent_packages st a.aname);
                ignore (require st u a.aname a.alias_loc);
                markers := !markers @ [ marker s a.aname ]
              end;
              (match a.asname with
               | Some x ->
                 bound_at s true x;
                 Hashtbl.replace u.aliases x a.aname;
                 if x = List.nth (String.split_on_char '.' a.aname) (List.length (String.split_on_char '.' a.aname) - 1) then
                   Hashtbl.replace u.exported x ()
               | None ->
                 (* import a.b.c makes a, a.b and a.b.c usable *)
                 let parts = String.split_on_char '.' a.aname in
                 List.iteri (fun i _ ->
                     let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
                     bound_at s true p;
                     Hashtbl.replace u.aliases p p) parts);
              false
            end) aliases in
        (if kept = [] then [] else [ { s with s = A.Import kept } ]) @ !markers
      | A.ImportFrom (modname, names, level) ->
        let absolute = from_module u s modname level in
        let missing = find_file st absolute = None && not (is_namespace st absolute) in
        (* a module of a package beside the program that is not there: say so here *)
        let first = List.hd (String.split_on_char '.' absolute) in
        let in_package = first <> absolute && (find_file st first <> None || is_namespace st first) in
        (* a module of the program's named snakehead would hide the support package (under
           CPython too): rename it, as one named like an unsupported module (Stdmods) *)
        if level = 0 && first = "snakehead" && not !std_importer && (find_file st first <> None || is_namespace st first) then
          error s.sloc "from %s import ...: a module of the program is named snakehead (%s), the name of Snakehead's support package, which it would hide: rename it"
            absolute (rel_path first (find_file st first |> Option.map snd |> Option.value ~default:true));
        if level = 0 && (is_builtin st absolute || (missing && not in_package)) then begin
          List.iter (fun (a : A.alias) -> if a.aname <> "*" then bound_at s true (Option.value a.asname ~default:a.aname)) names;
          [ s ]
        end
        else begin
          if missing then error s.sloc "no module %s beside the program (%s)" absolute (rel_path absolute false);
          let above = List.map (fun p -> ignore (require st u p s.sloc); marker s p) (parent_packages st absolute) in
          let src = if find_file st absolute <> None && not (submodules_of_loading st u absolute names) then Some (require st u absolute s.sloc) else None in
          (* (a TypeVar that hints alone read, there and here: Plain_hints) *)
          let names = match src with
            | None -> names
            | Some v -> List.filter (fun (a : A.alias) ->
                let local = Option.value a.asname ~default:a.aname in
                not (Hashtbl.mem Syntax.Plain_hints.gone (v.display, a.aname) && Hashtbl.mem Syntax.Plain_hints.unread (u.display, local)
                     && (Hashtbl.replace Syntax.Plain_hints.gone (u.display, local) (); true))) names in
          let own = above @ if src <> None then [ marker s absolute ] else [] in
          (* the submodules it imports (from pkg import sub), each after the package *)
          let subs () = List.filter_map (fun (a : A.alias) ->
              let sub = absolute ^ "." ^ a.aname in
              (* (the name may be the submodule already: bound by the package, or, in the second pass
                 over an import cycle, by this very import) *)
              let own = match Option.bind src (fun v -> resolve v a.aname) with None -> true | Some (Mod m) -> m = sub | Some _ -> false in
              if a.aname <> "*" && own && find_file st sub <> None then Some (marker s sub)
              else None) names in
          own @
          match names with
          | [ { aname = "*"; alias_loc; _ } ] -> (
            match src with
            | None -> error alias_loc "from %s import *: %s is a namespace package, which defines nothing" absolute absolute
            | Some v ->
              let targets, stmts = deferring st u ~none:([], []) (fun () -> star_names st u v alias_loc) in
              List.iter (fun (n, t) ->
                  (match Hashtbl.find_opt u.defs n with
                   | Some d ->
                     error alias_loc "from %s import * binds %s, which this module also defines (line %d): rename one, or import names one by one"
                       absolute n d.sloc.line
                   | None -> ());
                  Hashtbl.replace u.exported n ();
                  bound_at s true n;
                  match t with
                  | Def _ -> Hashtbl.remove u.aliases n; Hashtbl.replace u.names n (t, alias_loc)
                  | Mod m -> Hashtbl.remove u.names n; Hashtbl.replace u.aliases n m) targets;
              stmts)
          | _ ->
            let copies = List.filter_map (fun (a : A.alias) ->
                let local = Option.value a.asname ~default:a.aname in
                if a.asname = Some a.aname then Hashtbl.replace u.exported local ();
                bound_at s true local;
                match deferring st u ~none:None (fun () -> Some (import_target st u absolute src a)) with
                | None -> None
                | Some (Def (m, x) as t) when rebound st m x || cycle_variable st u m x ->
                  (* a variable a function of m rebinds (`global x`), or one of a module of this
                     module's import cycle still initialising (its top may assign it again
                     D6): the import copies its value at import time, as CPython's does, into a
                     variable of this module *)
                  let key = bind_key u (m ^ "." ^ x) t a.alias_loc in
                  let l = a.alias_loc in
                  let copy = { A.s = A.Assign ([ A.mk (A.Name local) l ], A.mk (A.Name key) l); sloc = s.sloc } in
                  Hashtbl.remove u.aliases local;
                  Hashtbl.replace u.defs local copy;
                  Some copy
                | Some (Def _ as t) -> Hashtbl.remove u.aliases local; Hashtbl.replace u.names local (t, a.alias_loc); None
                | Some (Mod m) -> Hashtbl.remove u.names local; Hashtbl.replace u.aliases local m; None) names in
            subs () @ copies
        end
      | _ -> [ s ] in
  (* a name only an `if TYPE_CHECKING:` block imports is never bound when CPython runs the
     module: a read of it that runs is CPython's NameError. type_only_guards warns of
     each read and makes it raise that NameError where it runs; annotations are not run (3.14
     evaluates them lazily). *)
  let reads = W.runtime_reads (W.type_only_names ast.body) ast.body in
  Hashtbl.replace type_only_reads u.cname reads;
  (* The twins (Enum_twins) of the typed modules that the imports so far have loaded: an Enum's member
     of any of them may reach dynamic code from here, given by a function or passed to one, so their tops
     have run by then. *)
  let twins (s : A.stmt) =
    (* (a standard module of dynamic code that holds such a member in an Any: socket, http.server) *)
    if (!std_importer && not (Hashtbl.mem Types.dynamic_mods u.cname && List.exists (fun n -> List.mem n std_twins) u.deps)) || Enum_twins.is_twin u.pyname then []
    else begin
      let seen = Hashtbl.create 8 in
      let rec visit acc n =
        if Hashtbl.mem seen n then acc
        else begin
          Hashtbl.replace seen n ();
          match Hashtbl.find_opt st.units n with
          | Some v when (not (Stdmods.in_dir v.path) || List.mem n std_twins) && not (Enum_twins.is_twin n) -> List.fold_left visit (acc @ [ v ]) v.deps
          | _ -> acc
        end in
      let loaded = List.fold_left visit [] u.deps in
      let dynamic (v : unit_) = Hashtbl.mem Types.dynamic_mods v.cname in
      if not (List.exists dynamic (u :: loaded)) then []
      else List.filter_map (fun (v : unit_) ->
          if dynamic v || v == u || List.mem v.pyname st.stack then None
          else match enum_twin st v.pyname with
            | Some (n, _) when not (List.mem n u.deps) -> ignore (require st u n s.sloc); Some (marker s n)
            | _ -> None) loaded
    end in
  let body = List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> let own = import_stmts s in own @ twins s
      | A.If (test, block, []) when (match test.desc with A.Name "TYPE_CHECKING" -> true | _ -> false) ->
        (* `if TYPE_CHECKING:` (CPython does not run it): its imports bind their names for the
           checker but none is run, so their markers are dropped. The standard modules' imports
           move to the module's top, where the checker binds them (a typing name emits nothing);
           the block stays, with its imports taken out, for the checker to read. *)
        loading_types := u.pyname :: !loading_types;
        let hoisted = Fun.protect ~finally:(fun () -> loading_types := List.tl !loading_types) @@ fun () -> List.concat_map (fun (st : A.stmt) ->
            match st.s with
            | A.Import _ | A.ImportFrom _ ->
              List.filter (fun (r : A.stmt) -> match r.s with A.Import _ | A.ImportFrom _ -> true | _ -> false)
                (import_stmts st)
            | _ -> []) block in
        let rest = List.filter (fun (st : A.stmt) -> match st.s with A.Import _ | A.ImportFrom _ -> false | _ -> true) block in
        hoisted @ [ { s with s = A.If (test, rest, []) } ]
      | _ -> [ s ]) ast.body in
  (* `python -m pkg` imports pkg (its __init__.py, and the packages above it) before it runs
     pkg/__main__.py: the program's first module, when it is a package's __main__, runs the
     package's initialisation first, without binding a name *)
  let body = match u.package with
    | Some p when u.pyname = st.root_py && u.pyname = p ^ ".__main__" ->
      let at : A.stmt = { s = A.Pass; sloc = { Syntax.Ast.line = 1; col = 0; end_line = 1; end_col = 0 } } in
      let markers = List.map (fun q -> ignore (require st u q at.sloc); marker at q) (parent_packages st (p ^ ".__main__")) in
      (* after the docstring, which stays the module's *)
      (match body with
       | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: markers @ rest
       | _ -> markers @ body)
    | _ -> body in
  u.ast <- { body };
  (* __name__ assigned at the top: rejected, a compile-time difference (the loader takes each
     module's __name__ as a constant, for m.__name__ and the main guard) *)
  let rec no_dunder_name (s : A.stmt) =
    let targets = match s.s with
      | A.Assign (ts, _) -> List.concat_map W.target_names ts
      | A.AnnAssign (t, _, Some _, _) | A.AugAssign (t, _, _) -> W.target_names t
      | A.For (t, _, _, _) -> W.target_names t
      | A.With (items, _) -> List.concat_map (fun (it : A.withitem) -> match it.optional_vars with Some t -> W.target_names t | None -> []) items
      | A.Import aliases -> List.map (fun (a : A.alias) -> match a.asname with Some x -> x | None -> List.hd (String.split_on_char '.' a.aname)) aliases
      | A.ImportFrom (_, aliases, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) aliases
      | A.FunctionDef f -> [ f.fname ]
      | A.ClassDef c -> [ c.cname ]
      | _ -> [] in
    if List.mem "__name__" targets || List.exists (fun e -> List.mem "__name__" (W.walrus_in e)) (W.own_exprs s) then
      error s.sloc "binding __name__ at a module's top (an assignment, import, def or class) is not supported (a compile-time difference from CPython: snakehead takes each module's __name__ as a constant, for m.__name__ and the main guard); use another name";
    match s.s with
    | A.If (_, b, e) | A.While (_, b, e) | A.For (_, _, b, e) -> List.iter no_dunder_name b; List.iter no_dunder_name e
    | A.With (_, b) -> List.iter no_dunder_name b
    | A.Try (b, hs, e, f) ->
      List.iter no_dunder_name b; List.iter (fun (h : A.handler) -> List.iter no_dunder_name h.hbody) hs;
      List.iter no_dunder_name e; List.iter no_dunder_name f
    | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter no_dunder_name c.mbody) cases
    | _ -> () in
  List.iter no_dunder_name ast.body;
  (* a name the top both imports and assigns: rejected, as in a function (the imported
     module's variable and this module's would be one) *)
  List.iter (fun (s : A.stmt) ->
      let targets = match s.s with
        | A.Assign (ts, _) -> List.concat_map W.target_names ts
        | A.AnnAssign (t, _, Some _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> W.target_names t
        | A.With (items, _) -> List.concat_map (fun (it : A.withitem) -> match it.optional_vars with Some t -> W.target_names t | None -> []) items
        | _ -> [] in
      let targets = targets @ List.concat_map W.walrus_in (W.own_exprs s) in
      List.iter (fun n ->
          match Hashtbl.find_opt u.top_lines n with
          | Some (line, true) when Hashtbl.mem u.names n || Hashtbl.mem u.aliases n ->
            error s.sloc "%s is both imported (line %d) and assigned at the module's top: not supported (rename one)" n line
          | _ -> ()) targets) body;
  (* the module's own scope: its definitions hide modules of the same name *)
  let env = Hashtbl.fold (fun d _ env -> Scope.add d { bind = BLocal; since = None; top = true } env) u.defs
      (Hashtbl.fold (fun k m env -> Scope.add k { bind = BMod m; since = None; top = true } env) u.aliases Scope.empty) in
  (* m.x in expressions: the name "m.x" *)
  (* a top-level def's decorators and defaults run where the def is, its body where it is called:
     two scopes (W.def_time); the main guard, `if __name__ == "__main__": main()`, stays as
     written (its __name__ too); a guard with any other body keeps its test as written, for
     W.main_block, and has its body rewritten *)
  u.ast <- { body = List.concat_map (fun (s : A.stmt) ->
      if W.is_main_guard s <> None then [ s ]
      else if W.main_block s <> None then
        match s.s, (in_scope s.sloc (fun () -> rewrite_stmt st u env ~fn_env:env s)).s with
        | A.If (test, _, _), A.If (_, body, orelse) -> [ { s with s = A.If (test, body, orelse) } ]
        | _, r -> [ { s with s = r } ]
      else
        let scope = match s.s with A.FunctionDef _ -> W.def_time s.sloc | _ -> s.sloc in
        in_scope scope (fun () -> rewrite_stmts st u env ~fn_env:env s)) u.ast.body };
  u.ast <- { body = imported_aliases st u u.ast.body };
  (* the definitions as rewritten: what the program reaches is found from them *)
  List.iter (fun (s : A.stmt) -> match W.def_name s with
      | Some n when Hashtbl.mem u.defs n -> Hashtbl.replace u.defs n s
      | _ -> ()) u.ast.body;
  statement_defs ~again:true u u.ast.body;
  u.ast <- { body = u.ast.body @ st.hoisted };
  st.hoisted <- saved_hoisted;
  if again then (st.stack <- []; loading_types := [])
  else begin
    st.stack <- List.tl st.stack;
    st.order <- st.order @ [ u ]
  end;
  if not (Hashtbl.mem st.incomplete u.pyname) then Hashtbl.remove st.provisional u.pyname;
  unordered_last := List.rev !Dynamic.not_in_order_now;
  if !typed then Option.iter (fun key -> keep st u key !dyn (!noted, !constants, !scanned)) key;
  Dynamic.not_in_order_now := unordered

(* `P = D | other.C`, a union with a class (or an alias) of another module, which its spelling alone
   does not show (it may be `other.FLAG`): written `P: TypeAlias = ...` for all that read the module,
   the annotation without a place (Decl.declare_aliases asks no import for it) *)
and imported_aliases st (u : unit_) (body : A.stmt list) =
  let imported n = match Hashtbl.find_opt u.names n with
    | Some (Def (m, x), _) -> (
      match Hashtbl.find_opt st.units m with
      | Some v -> (match Hashtbl.find_opt v.defs x with
          | Some ({ s = A.ClassDef _; _ }) -> true
          | Some d -> W.type_alias v.ast.body d <> None
          | None -> false)
      | None -> false)
    | _ -> false in
  let rec go before = function
    | [] -> List.rev before
    | (s : A.stmt) :: rest ->
      let s = match s.s with
        | A.Assign ([ ({ desc = A.Name _; _ } as t) ], ({ desc = A.BinOp (_, A.BitOr, _); _ } as v))
          when (let whole = List.rev_append before (s :: rest) in W.type_alias whole s = None && W.type_alias ~imported whole s <> None) ->
          { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some v, true) }
        | _ -> s in
      go (s :: before) rest in
  go [] body

(* The names a module statement of the top binds (a for loop's target, a with's `as`, a tuple
   assignment's names), not defined otherwise: each is a module variable, its definition the
   first such statement. A main guard's block is left out: it runs only in the first module.
   [again]: the statements as rewritten replace those first found. *)
and statement_defs ?(again = false) (u : unit_) (body : A.stmt list) =
  let found = Hashtbl.create 8 in
  List.iteri (fun i (s : A.stmt) ->
      (* (`base = (n := 3) + 1` binds n too) *)
      let walrus = List.exists (fun e -> W.walrus_in e <> []) (W.own_exprs s) in
      if (walrus || W.is_module_statement ~first:(i = 0) s) && W.main_block s = None && W.is_main_guard s = None then
        Hashtbl.iter (fun n () ->
            if not (Hashtbl.mem found n) && (again || not (Hashtbl.mem u.defs n)) then begin
              Hashtbl.replace found n ();
              match Hashtbl.find_opt u.defs n with
              | Some d when again && W.def_name d = Some n -> ()   (* defined by an assignment of its own *)
              | _ -> Hashtbl.replace u.defs n s
            end) (W.assigned_names [ s ])) body

(* Whether [x] of module [m] is a variable some function of [m] rebinds (`global x`). *)
and rebound st m x =
  match Hashtbl.find_opt st.units m with
  | Some v -> Hashtbl.mem v.defs x && W.is_module_var (Hashtbl.find v.defs x) && List.mem x (W.rebound_globals v.ast.body)
  | None -> false

(* Whether [x] of module [m] is a variable of a module still being loaded when [u] is: one of
   [u]'s import cycle, whose top is still running where [u]'s runs (D6). *)
and cycle_variable st (u : unit_) m x =
  m <> u.pyname && List.mem m st.stack
  && match Hashtbl.find_opt st.units m with
  | Some v -> Hashtbl.mem v.defs x && W.with_module_body ~foreign:v.foreign v.ast.body (fun () -> W.is_module_var (Hashtbl.find v.defs x))
  | None -> false

(* What `from absolute import a` binds: a definition of the module (or one it re-exports), or
   a submodule. *)
and import_target st (u : unit_) absolute (src : unit_ option) (a : A.alias) : target =
  if a.aname = "*" then error a.alias_loc "from %s import * must be the only name imported" absolute;
  let sub = absolute ^ "." ^ a.aname in
  match Option.bind src (fun v -> resolve ~through:(let_through v a.aname a.alias_loc absolute) v a.aname) with
  | Some t -> t
  | None when find_file st sub <> None -> ignore (require st u sub a.alias_loc); Mod sub
  | None when is_namespace st sub -> Mod sub
  | None ->
    Option.iter (miss st) src;
    if (match src with Some v -> hidden v a.aname | None -> false) then not_reexported a.alias_loc absolute a.aname
    else if (match src with Some v -> Hashtbl.mem st.incomplete v.pyname && imports_name v a.aname | None -> false) then
      (* the modules of an import cycle re-export it from each other, and none defines it *)
      error a.alias_loc "cannot import name %s from %s: the modules of an import cycle import it from each other, and none of them defines it" a.aname absolute
    else no_name a.alias_loc absolute a.aname

(* Whether [v]'s top binds [x] by a from-import (one a cycle may have left unresolved). *)
and imports_name (v : unit_) x =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (_, names, _) -> List.exists (fun (n : A.alias) -> n.aname = "*" || Option.value n.asname ~default:n.aname = x) names
      | _ -> false) v.parsed.body

(* What name [x] of module [v] stands for, as seen from [u] (which needs [v] loaded): its own
   definition, or a name its imports bind that it re-exports. [through]: one that it does not, too, for the module that gives
   the program's names to those it loads ([made]): `app.Item` is there in CPython whoever defines Item. *)
and resolve ?(through = false) (v : unit_) x =
  if Hashtbl.mem v.defs x then Some (Def (v.pyname, x))
  else if hidden v x && not through then None
  else match Hashtbl.find_opt v.names x with
    | Some (t, _) -> Some t
    | None -> Option.map (fun m -> Mod m) (Hashtbl.find_opt v.aliases x)

(* Whether [x] is a name [v]'s imports bind without re-exporting it: mypy --strict
   (no_implicit_reexport) takes it as private to [v], unless it is imported as itself, by a star
   import, or listed in __all__. *)
and hidden (v : unit_) x =
  (Hashtbl.mem v.names x || Hashtbl.mem v.aliases x)
  && not (Hashtbl.mem Types.dynamic_mods v.cname)   (* (mypy reads no unhinted code so) *)
  && not (Hashtbl.mem v.exported x || (match all_names v.ast.body with Some ns -> List.mem x ns | None -> false))

(* Whether the name [x] that [v]'s imports bind for itself alone is given to others after all: in the first load of a program with the
   marker, as in the loads after it, where [v] is dynamic code. The first is that of an ordinary program and ends for it, once the flow
   of types has had its turn ([absent_read]) *)
and let_through (v : unit_) x loc m =
  hidden v x && first_of_marked v && begin
    if !absent_read = None then absent_read := (try not_reexported loc m x with err -> Some (!Syntax.Diag.file, err));
    true
  end

(* Whether an import of a built-in module or host API in [v] binding [n] re-exports it ([as_itself]:
   imported as itself). *)
and reexported_import (v : unit_) n as_itself =
  as_itself || (match all_names v.ast.body with Some ns -> List.mem n ns | None -> false)

(* The name the checker sees bound to [t]: [base], or base#2... when a name of another scope
   already stands for something else. *)
and bind_key (u : unit_) base t loc =
  let rec go k i =
    match Hashtbl.find_opt u.names k with
    | Some (t', _) when t' <> t -> go (Printf.sprintf "%s#%d" base i) (i + 1)
    | _ -> Hashtbl.replace u.names k (t, loc); k
  in
  go base 2

(* The bindings of an import inside a function: modules, and other modules' definitions as
   names bound for the checker; an import of a built-in module becomes one at the top of the
   module under a name of the function's own. *)
and function_import st (u : unit_) fname (s : A.stmt) : (string * entry) list =
  let since = Some s.sloc in
  let unknown (a : A.alias) n =
    error a.alias_loc "import %s: there is no such module: neither a standard one Snakehead has (docs/stdlib.md), nor a host API (stubs in snakehead.toml), nor one of the program's own (no %s.py beside it)" n n in
  match s.s with
  | A.Import aliases ->
    List.concat_map (fun (a : A.alias) ->
        if is_stub st a.aname then error a.alias_loc "import %s inside a function: import a host API at the top of the module" a.aname
        else if is_builtin st a.aname then begin
          if String.contains a.aname '.' || a.aname <> "sys" then
            error a.alias_loc "import %s inside a function is not supported: import it at the top of the module" a.aname;
          let local = Option.value a.asname ~default:a.aname in
          let key = Printf.sprintf "%s@%s" local fname in
          st.hoisted <- st.hoisted @ [ { A.s = A.Import [ { a with asname = Some key } ]; sloc = s.sloc } ];
          [ (local, { bind = BKey key; since; top = false }) ]
        end
        else begin
          if find_file st a.aname = None && not (is_namespace st a.aname) then unknown a a.aname;
          if find_file st a.aname <> None then ignore (require st u a.aname a.alias_loc);
          match a.asname with
          | Some x -> [ (x, { bind = BMod a.aname; since; top = false }) ]
          | None ->
            let parts = String.split_on_char '.' a.aname in
            List.mapi (fun i _ ->
                let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
                (p, { bind = BMod p; since; top = false })) parts
        end) aliases
  | A.ImportFrom (modname, names, level) ->
    let absolute = from_module u s modname level in
    if List.exists (fun (a : A.alias) -> a.aname = "*") names then
      error s.sloc "from %s import * is allowed only at the top of a module" absolute;
    if level = 0 && is_builtin st absolute then
      error s.sloc "from %s import ... inside a function is not supported: import it at the top of the module" absolute;
    if find_file st absolute = None && not (is_namespace st absolute) then
      error s.sloc "no module %s beside the program (%s)" absolute (rel_path absolute false);
    let src = if find_file st absolute <> None && not (submodules_of_loading st u absolute names) then Some (require st u absolute s.sloc) else None in
    List.concat_map (fun (a : A.alias) ->
        let local = Option.value a.asname ~default:a.aname in
        match deferring st u ~none:None (fun () -> Some (import_target st u absolute src a)) with
        | None -> []
        | Some (Def (m, x)) when rebound st m x ->
          error a.alias_loc "from %s import %s inside a function: some function of %s rebinds %s (global %s), and CPython's import copies the value it has when the import runs; not supported (a compile-time difference): read %s.%s, or import it at the module's top"
            absolute a.aname absolute x x absolute x
        | Some (Def (m, x) as t) when cycle_variable st u m x ->
          (* a variable of a module of this module's import cycle still initialising: the
             import copies its value into a local, as CPython's does (D6) *)
          let key = bind_key u (m ^ "." ^ x) t a.alias_loc in
          let k = (u.pyname, s.sloc) in
          let l = Option.value ~default:[] (Hashtbl.find_opt fn_copies k) in
          if not (List.mem_assoc local l) then Hashtbl.replace fn_copies k (l @ [ (local, key) ]);
          [ (local, { bind = BLocal; since; top = false }) ]
        | Some (Def (m, x) as t) -> [ (local, { bind = BKey (bind_key u (m ^ "." ^ x) t a.alias_loc); since; top = false }) ]
        | Some (Mod m) -> [ (local, { bind = BMod m; since; top = false }) ]) names
  | _ -> []

(* A dotted chain a.b.c... naming another module's definition: Some (the name "a.b", the
   parts after it). Errors for a module without that name, unless [quiet]. *)
and module_ref st (u : unit_) (env : env) ~quiet (parts : string list) loc =
  match parts with
  | first :: (_ :: _ as rest) when module_of env first <> None ->
    check_since env first loc;
    let rec walk m prefix = function
      | [] -> None
      | x :: tail ->
        let x = Syntax.Own_member.unmarked x in   (* (a module's name is no member) *)
        let here = prefix ^ "." ^ x in
        let found =
          match find_file st m with
          | Some _ when still_loading st u m && module_of env here <> None -> None
          | Some _ -> let v = require st u m loc in resolve ~through:(made u || (not quiet && let_through v x loc m)) v x
          | None -> None in
        match found with
        | Some (Def _ as t) -> Some (bind_key u here t loc, tail)
        | Some (Mod m') -> walk m' here tail
        | None -> (
          match module_of env here with
          | Some m' -> walk m' here tail
          | None when quiet -> None
          | None ->
            (match find_file st m with Some _ -> miss st (require st u m loc) | None -> ());
            if (match find_file st m with Some _ -> hidden (require st u m loc) x | None -> false) then not_reexported loc m x;
            if absent st u m x then raise (Absent (m, x, tail));
            no_name loc m x)
    in
    walk (Option.get (module_of env first)) first rest
  | _ -> None

(* The module that a whole dotted chain stands for: os.path, xml.etree.ElementTree *)
and module_of_chain st (u : unit_) (env : env) (parts : string list) loc =
  let rec walk m prefix = function
    | [] -> Some m
    | x :: tail ->
      let here = prefix ^ "." ^ x in
      match (if find_file st m = None || still_loading st u m then None else let v = require st u m loc in resolve ~through:(made u || let_through v x loc m) v x) with
      | Some (Mod m') -> walk m' here tail
      | Some (Def _) -> None
      | None -> Option.bind (module_of env here) (fun m' -> walk m' here tail) in
  match parts with
  | first :: (_ :: _ as rest) -> Option.bind (module_of env first) (fun m -> walk m first rest)
  | _ -> None

(* Whether dynamic code has an object for the module [m] (Module_values) *)
and module_as_value st (u : unit_) m = Hashtbl.mem Types.dynamic_mods u.cname && not (Stdmods.in_dir u.path) && Hashtbl.mem st.units m

(* [e], a read of the module [m] as a value: the object is there in the next load *)
and meet_module st (u : unit_) (e : A.expr) m : A.expr =
  let v = Hashtbl.find st.units m in
  let own = List.filter (fun n -> not (String.contains n '.')) (Hashtbl.fold (fun n _ acc -> n :: acc) v.defs []) in
  let bound = Hashtbl.fold (fun n (t, _) acc -> if String.contains n '.' then acc else (n, t) :: acc) v.names [] in
  let hidden n = String.starts_with ~prefix:"_" n || (match all_names v.ast.body with Some names -> not (List.mem n names) | None -> false) in
  let given = List.filter (fun n -> not (hidden n)) own
              @ List.filter_map (fun (n, t) -> match t with Def _ when Hashtbl.mem v.exported n && not (hidden n) -> Some n | _ -> None) bound in
  let others = List.filter (fun n -> not (List.mem n given || String.starts_with ~prefix:"_snk_" n)) (own @ List.map fst bound) in
  Module_values.meet ~path:u.path e m ~names:given ~others;
  { e with desc = A.Constant A.None_ }

(* The class defined inside another (Syntax.Nested) that a dotted chain names (A.B, m.A.B, D.B where D derives
   from A): the name the checker sees it by, and the parts after it. The chain may be of a chain that module_ref
   resolved: [key] a name of [u.names]. *)
and inner_class st (u : unit_) (env : env) (parts : string list) loc : (string * string list) option =
  let start = match parts with
    | p :: rest when module_of env p = None -> (
      let imported k = Option.bind (Hashtbl.find_opt u.names k) (function (Def (m, x), _) -> Some ((Hashtbl.find st.units m, x), rest) | _ -> None) in
      match lookup env p with
      | Some { bind = BKey k; _ } -> imported k
      | Some { bind = BLocal; top = true; _ } | None -> if Hashtbl.mem u.defs p then Some ((u, p), rest) else imported p
      | _ -> None)
    | _ :: _ :: _ :: _ -> (
      match deferring st u ~none:None (fun () -> module_ref st u env ~quiet:true parts loc) with
      | Some (key, rest) -> Option.bind (Hashtbl.find_opt u.names key) (function (Def (m, x), _) -> Some ((Hashtbl.find st.units m, x), rest) | _ -> None)
      | None -> None)
    | _ -> None in
  let rec walk (at, rest) = match rest with
    | b :: tail -> (match inner_of st at b with Some found -> walk (found, tail) | None -> (at, rest))
    | [] -> (at, rest) in
  match start with
  | None -> None
  | Some ((v, x), rest) ->
    let (v', x'), rest' = walk ((v, x), rest) in
    if List.length rest' = List.length rest then None else Some (inner_key u (v', x') loc, rest')

and inner_key (u : unit_) ((v : unit_), x) loc = if v == u then x else bind_key u (v.pyname ^ "." ^ x) (Def (v.pyname, x)) loc

(* The class [b] of the body of class [x] of [v], or of a base's: where it is defined *)
and inner_of st ((v : unit_), x) b : (unit_ * string) option =
  match Hashtbl.find_opt v.defs x with
  | Some { s = A.ClassDef c; _ } ->
    let b = Syntax.Own_member.unmarked b in   (* (a class of the module by now, whose name has no mark) *)
    let full = x ^ "." ^ b in
    if Hashtbl.mem v.defs full then Some (v, full)
    else if List.exists (fun (s : A.stmt) -> W.def_name s = Some b) c.cbody then None
    else List.find_map (fun (e : A.expr) ->
        match base_class st v (match e.desc with A.Subscript (e, _) -> e | _ -> e) with
        | Some (w, y) when not (w == v && y = x) -> inner_of st (w, y) b
        | _ -> None) c.bases   (* (class C(C): the name is the class itself here) *)
  | _ -> None

(* The class of the program that a class statement of [v] names as a base *)
and base_class st (v : unit_) (e : A.expr) : (unit_ * string) option =
  match W.dotted_name e with
  | None -> None
  | Some n when Hashtbl.mem v.defs n -> Some (v, n)
  | Some n -> (
    match Hashtbl.find_opt v.names n with
    | Some (Def (m, x), _) -> Option.map (fun w -> (w, x)) (Hashtbl.find_opt st.units m)
    | Some _ -> None
    | None ->
      (* (a base not rewritten yet: m.A by the import of m) *)
      match String.rindex_opt n '.' with
      | Some i -> (
        let m = String.sub n 0 i and x = String.sub n (i + 1) (String.length n - i - 1) in
        let m = Option.value (Hashtbl.find_opt v.aliases m) ~default:m in
        match Hashtbl.find_opt st.units m with
        | Some w when Hashtbl.mem w.defs x -> Some (w, x)
        | _ -> None)
      | None -> None)

(* A name an import inside the function binds, used before the import. *)
and check_since env n (loc : A.loc) =
  match lookup env n with
  | Some { since = Some (at : A.loc); _ } when (loc.line, loc.col) < (at.line, at.col) ->
    error loc "%s is imported later in this function (line %d): CPython would raise UnboundLocalError here" n at.line
  | _ -> ()

(* The module a dotted chain a.b.c names, all its parts modules (after `import a.b.c`, `from a
   import b`...), as its Python name: for m.__name__. *)
and module_path st (u : unit_) (env : env) (parts : string list) loc =
  match parts with
  | first :: rest when module_of env first <> None ->
    check_since env first loc;
    let rec walk m prefix = function
      | [] -> Some m
      | x :: tail ->
        let here = prefix ^ "." ^ x in
        let found = match find_file st m with
          | Some _ when still_loading st u m && module_of env here <> None -> None
          | Some _ -> resolve ~through:(made u) (require st u m loc) x
          | None -> None in
        match (found, module_of env here) with
        | Some (Mod m'), _ -> walk m' here tail
        | Some (Def _), _ -> None
        | None, Some m' -> walk m' here tail
        | None, None -> None
    in
    walk (Option.get (module_of env first)) first rest
  | _ -> None

(* A module's __name__: "__main__" in the program's first module (as CPython runs it, also a
   package's __main__.py), its dotted name in the others. A constant, as each module's is. *)
and dunder_name st pyname = if pyname = st.root_py || pyname = !main_module then "__main__" else pyname

(* self.B and cls.B in a method of a class, or in a function or lambda inside it: the class B defined inside that class
   or a base. It is found by the class of the text: one a subclass defines anew is refused (inner_overridden). *)
and receivers_class st (u : unit_) (env : env) (parts : string list) loc =
  match parts, !receiver with
  (* (dynamic code reads it from the object, as any class attribute) *)
  | p :: b :: rest, Some (name, x) when p = name && not (Hashtbl.mem Types.dynamic_mods u.cname) && (match lookup env p with Some { bind = BLocal; top = false; _ } -> true | _ -> false) ->
    Option.map (fun k ->
        through_object := (u.display, loc, (u, x), b) :: !through_object;
        (inner_key u k loc, rest)) (inner_of st (u, x) b)
  | _ -> None

(* hasattr(m, "name") of a module: of a standard one what CPython's says, whether or not the name is supported here; of
   the program's own whether it defines the name, always and before anything can ask. *)
and module_has st (u : unit_) (env : env) m x loc =
  let unsure why = error loc "hasattr() of module %s: %s" m why in
  match find_file st m with
  | _ when module_of env (m ^ "." ^ x) <> None -> true   (* (a submodule that is imported) *)
  | Some (path, _) when not (Stdmods.in_dir path) ->
    let whole = not (still_loading st u m) || for_types_alone st u m in
    if not whole then unsure "it is being imported (an import cycle), and what it defines by then is not known when compiling";
    let v = require st u m loc in
    let rec binds (s : A.stmt) = W.def_name s = Some x || (match s.s with
        | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> List.mem x (W.target_names t)) ts
        | A.AnnAssign ({ desc = A.Name n; _ }, _, value, _) -> n = x && value <> None
        | _ -> false) in
    let dropped (s : A.stmt) = match s.s with A.Delete ts -> List.exists (fun (t : A.expr) -> t.desc = A.Name x) ts | _ -> false in
    if List.exists dropped v.ast.body then unsure (Printf.sprintf "whether %s is there still is known only when the program runs" x);
    let imports (s : A.stmt) = List.mem x (W.import_names s) in
    if List.mem x v.types_only then false
    else if List.exists binds v.ast.body || List.exists imports v.ast.body || Hashtbl.mem v.names x || Hashtbl.mem v.aliases x then true
    else if List.mem x [ "__name__"; "__file__"; "__doc__"; "__dict__"; "__spec__"; "__loader__"; "__package__"; "__builtins__" ] then true
    else if Hashtbl.mem v.defs x then unsure (Printf.sprintf "whether %s is assigned is known only when the program runs" x)
    else false
  | _ -> (match Stdmods.defines m x with Ok b -> b | Error why -> unsure why)

(* The answer of hasattr(m, "name") for a module m, where [e] is one; of a test made of them (not, and,
   or), its answer where they decide it: what it leaves out is not compiled, so that it may use the names
   that are not there, as CPython never runs it. *)
and module_test st (u : unit_) (env : env) (e : A.expr) : bool option =
  match e.desc with
  | A.Call ({ desc = A.Name "hasattr"; _ }, [ m; { desc = A.Constant (A.Str x); _ } ], [])
    when lookup env "hasattr" = None && not (Hashtbl.mem u.defs "hasattr" || Hashtbl.mem u.names "hasattr") -> (
    match W.dotted_parts m with
    | None -> None
    | Some parts -> (
      match module_path st u env parts e.loc with
      | Some path ->
        top_use u (List.hd parts);
        Some (module_has st u env path x e.loc)
      | None -> (
        (* sys and array are no files: an import at the module's top binds them *)
        let bound (s : A.stmt) = match s.s with
          | A.Import aliases ->
            List.find_map (fun (a : A.alias) ->
                if List.mem a.aname [ "sys"; "array" ] && [ Option.value a.asname ~default:a.aname ] = parts then Some a.aname else None) aliases
          | _ -> None in
        match parts, List.find_map bound u.ast.body with
        | [ n ], Some path when (match lookup env n with Some { top; _ } -> top | None -> true) -> Some (module_has st u env path x e.loc)
        | _ -> None)))
  | A.UnaryOp (A.Not, a) -> Option.map not (module_test st u env a)
  | A.BoolOp (o, xs) ->
    let stop = o = A.Or in
    let rec go = function
      | [] -> Some (not stop)
      | x :: rest -> (match module_test st u env x with
          | Some v when v = stop -> Some v
          | Some _ -> go rest
          | None -> None) in
    go xs
  | _ -> None

(* The operands of an `and` or an `or` that can run: none after one whose answer ends it, and of those that
   cannot end it only the last. *)
and live_operands st u env o (xs : A.expr list) =
  match xs with
  | [] | [ _ ] -> xs
  | x :: rest -> (match module_test st u env x with
      | Some v when v = (o = A.Or) -> [ x ]
      | Some _ -> live_operands st u env o rest
      | None -> x :: live_operands st u env o rest)

(* Whether a read of [x] of module [m] by [u] is left to run: only in dynamic code, and where CPython has not the
   name either (what Snakehead lacks stays an error). *)
and absent st (u : unit_) m x =
  (Hashtbl.mem Types.dynamic_mods u.cname || first_of_marked u) && not (String.starts_with ~prefix:"__" x)
  && (match find_file st m with
      | Some (path, _) when not (Stdmods.in_dir path) -> true
      | Some _ -> Stdmods.defines m x = Ok false
      | None -> false)

and first_of_marked (u : unit_) =
  Hashtbl.mem Types.marked_mods u.cname && Hashtbl.length Anys.some = 0 && not !Flow.solved && not (Flow.off ())

and rewrite_expr st u (env : env) (e : A.expr) : A.expr =
  let r = rewrite_expr st u env in
  match e.desc with
  | A.Call ({ desc = A.Name "hasattr"; _ }, _, _) when module_test st u env e <> None ->
    { e with desc = A.Constant (A.Bool (Option.get (module_test st u env e))) }
  | A.Attribute (b, "__name__") when (match W.dotted_parts b with Some parts -> module_path st u env parts e.loc <> None | None -> false) ->
    let m = Option.get (module_path st u env (Option.get (W.dotted_parts b)) e.loc) in
    { e with desc = A.Constant (A.Str (dunder_name st m)) }
  | A.Name "__name__" when lookup env "__name__" = None -> { e with desc = A.Constant (A.Str (dunder_name st u.pyname)) }
  | A.Attribute _ when (match W.dotted_parts e with Some parts -> receivers_class st u env parts e.loc <> None | None -> false) ->
    let key, tail = Option.get (receivers_class st u env (Option.get (W.dotted_parts e)) e.loc) in
    List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name key; loc = e.loc } tail
  | A.Attribute _ when (match W.dotted_parts e with Some parts -> inner_class st u env parts e.loc <> None | None -> false) ->
    let parts = Option.get (W.dotted_parts e) in
    top_use u (List.hd parts);
    let key, tail = Option.get (inner_class st u env parts e.loc) in
    List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name key; loc = e.loc } tail
  | A.Constant (A.Str s) when not !recording && String.contains s '.'
                             && (match W.parse_string_annotation e.loc s with
                                 | x -> W.exists_expr (fun x -> match W.dotted_parts x with Some (_ :: _ :: _ as p) -> inner_class st u env p e.loc <> None | _ -> false) x
                                 | exception Syntax.Diag.Error _ -> false) ->
    r (W.parse_string_annotation e.loc s)
  | A.Attribute _ when (match W.dotted_parts e with Some (p :: _ :: _) -> module_of env p <> None | _ -> false) -> (
    (match W.dotted_parts e with
     | Some (p :: _) when (match lookup env p with Some { top = true; _ } -> true | _ -> false) -> top_use u p
     | _ -> ());
    match deferring st u ~none:None (fun () -> module_ref st u env ~quiet:false (Option.get (W.dotted_parts e)) e.loc) with
    | Some (name, tail) ->
      List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name name; loc = e.loc } tail
    | None -> (
      let parts = Option.get (W.dotted_parts e) in
      match deferring st u ~none:None (fun () -> module_of_chain st u env parts e.loc) with
      | Some m when module_as_value st u m -> meet_module st u e m
      | Some _ ->
        let n = String.concat "." parts in
        error e.loc "module %s is used as a value: only %s.name is supported (a module's type, types.ModuleType, says nothing of its names, so the subset cannot type it)" n n
      | None -> e)
    | exception Absent (m, x, tail) ->
      if first_of_marked u then begin
        if !absent_read = None then absent_read := (try no_name e.loc m x with err -> Some (!Syntax.Diag.file, err))
      end else
      Syntax.Diag.warn Syntax.Diag.Raises e.loc ~hint:"test hasattr() of the module first"
        "module %s has no name %s: AttributeError when it runs, as in CPython" m x;
      let at desc = { A.desc; loc = e.loc } in
      let raises = at (A.Call (at (A.Name Names.module_attribute), [ at (A.Constant (A.Str (if m = "os.path" then "posixpath" else m))); at (A.Constant (A.Str x)) ], [])) in
      List.fold_left (fun acc x -> at (A.Attribute (acc, x))) raises tail)
  (* the names that OSError had before Python 3.3, and still has *)
  | A.Name ("EnvironmentError" | "IOError") when (match lookup env (match e.desc with A.Name n -> n | _ -> "") with None -> true | Some _ -> false) ->
    { e with desc = A.Name "OSError" }
  | A.Name n -> (
    match lookup env n with
    | Some { bind = BKey k; _ } -> check_since env n e.loc; { e with desc = A.Name k }
    | Some { bind = BMod m; _ } when module_as_value st u m -> meet_module st u e m
    | Some { bind = BMod m; _ } ->
      error e.loc "module %s is used as a value: only %s.name is supported (a module's type, types.ModuleType, says nothing of its names, so the subset cannot type it)"
        (if m = n then n else n ^ " (" ^ m ^ ")") n
    | Some { bind = BLocal; top = true; _ } | None -> top_use u n; e
    | Some { bind = BLocal; _ } -> e)
  | A.Constant (A.Str s) ->
    (* a string annotation naming m.X: bind the name for the checker *)
    (try
       let x = W.parse_string_annotation e.loc s in
       let rec scan (x : A.expr) =
         (match W.dotted_parts x with Some parts -> ignore (module_ref st u env ~quiet:true parts e.loc) | None -> ());
         match x.desc with
         | A.BinOp (a, _, b) | A.Subscript (a, b) -> scan a; scan b
         | A.Tuple xs | A.List xs -> List.iter scan xs
         | _ -> ()
       in
       scan x
     with Syntax.Diag.Error _ -> ());
    e
  | A.BoolOp (o, xs) -> (
    match live_operands st u env o xs with
    | [ x ] -> r x
    | xs -> { e with desc = A.BoolOp (o, List.map r xs) })
  | A.NamedExpr (a, b) -> { e with desc = A.NamedExpr (r a, r b) }
  | A.BinOp (a, o, b) -> { e with desc = A.BinOp (r a, o, r b) }
  | A.UnaryOp (o, a) -> { e with desc = A.UnaryOp (o, r a) }
  | A.Lambda (args, b) ->
    let inner = within env (List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) (arg_names args)) in
    let args = rewrite_args st u env args in
    let kept = match !receiver with Some (n, _) when List.mem n (arg_names args) -> None | r -> r in
    { e with desc = A.Lambda (args, with_receiver kept (fun () -> in_scope e.loc (fun () -> rewrite_expr st u inner b))) }
  | A.IfExp (a, b, c) -> (
    match module_test st u env a with
    | Some v -> r (if v then b else c)
    | None -> { e with desc = A.IfExp (r a, r b, r c) })
  | A.Dict (ks, vs) -> { e with desc = A.Dict (List.map (Option.map r) ks, List.map r vs) }
  | A.Set xs -> { e with desc = A.Set (List.map r xs) }
  | A.ListComp (x, cs) -> let cs, inner = rewrite_comps st u env cs in { e with desc = A.ListComp (rewrite_expr st u inner x, cs) }
  | A.SetComp (x, cs) -> let cs, inner = rewrite_comps st u env cs in { e with desc = A.SetComp (rewrite_expr st u inner x, cs) }
  | A.DictComp (k, v, cs) ->
    let cs, inner = rewrite_comps st u env cs in
    { e with desc = A.DictComp (rewrite_expr st u inner k, rewrite_expr st u inner v, cs) }
  | A.GeneratorExp (x, cs) -> let cs, inner = rewrite_comps st u env cs in { e with desc = A.GeneratorExp (rewrite_expr st u inner x, cs) }
  | A.Yield x -> { e with desc = A.Yield (Option.map r x) }
  | A.YieldFrom x -> { e with desc = A.YieldFrom (r x) }
  | A.Await x -> { e with desc = A.Await (r x) }
  | A.Compare (a, ops, cs) -> { e with desc = A.Compare (r a, ops, List.map r cs) }
  | A.Call (f, args, kws) ->
    { e with desc = A.Call (r f, List.map r args, List.map (fun (k : A.keyword) -> { k with value = r k.value }) kws) }
  | A.FormattedValue (v, c, spec) -> { e with desc = A.FormattedValue (r v, c, Option.map r spec) }
  | A.JoinedStr xs -> { e with desc = A.JoinedStr (List.map r xs) }
  | A.Attribute (b, x) -> { e with desc = A.Attribute (r b, x) }
  | A.Subscript (a, b) -> { e with desc = A.Subscript (r a, r b) }
  | A.Starred a -> { e with desc = A.Starred (r a) }
  | A.List xs -> { e with desc = A.List (List.map r xs) }
  | A.Tuple xs -> { e with desc = A.Tuple (List.map r xs) }
  | A.Slice (a, b, c) -> { e with desc = A.Slice (Option.map r a, Option.map r b, Option.map r c) }
  | A.Constant _ -> e

(* A comprehension's generators: the first iterable in the enclosing scope, the rest (and the
   element) where the targets so far are locals. *)
and rewrite_comps st u env (cs : A.comprehension list) =
  let inner = ref env in
  let cs = List.mapi (fun i (c : A.comprehension) ->
      let iter = rewrite_expr st u (if i = 0 then env else !inner) c.iter in
      inner := within !inner (List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) (target_names c.target));
      { A.target = c.target; iter; ifs = List.map (rewrite_expr st u !inner) c.ifs }) cs in
  (cs, !inner)

and arg_names (a : A.arguments) =
  List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg)

and rewrite_args st u env (a : A.arguments) =
  let r = rewrite_expr st u env in
  let arg (x : A.arg) = { x with annotation = Option.map (fun a -> in_annotation (fun () -> r a)) x.annotation } in
  { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
           kwonlyargs = List.map arg a.kwonlyargs; kw_defaults = List.map (Option.map r) a.kw_defaults;
           kwarg = Option.map arg a.kwarg; defaults = List.map r a.defaults }

(* [env]: the scope the statement is in; [fn_env]: the scope a function defined here sees
   (in a class body, the scope around the class: a method does not see the class's names). *)
(* A store into another module's name (`m.X = v`, `m.X += 1`, `for m.X in ...`, `del m.X`):
   not supported yet, rejected when compiling. A store into what the name holds (`m.X.f = v`,
   `m.X[i] = v`) is supported. *)
(* [form]: the statement as the error shows it, around the name. *)
and no_module_store st u (env : env) ?(form = fun n -> n ^ " = ...") (t : A.expr) =
  match t.desc with
  | A.Attribute _ when (match W.dotted_parts t with
      | Some parts -> (match inner_class st u env parts t.loc, receivers_class st u env parts t.loc with Some (_, []), _ | _, Some (_, []) -> true | _ -> false)
      | None -> false) ->
    let name = Option.get (W.dotted_name t) in
    error t.loc "%s: %s is a class defined inside a class, which cannot be given another value yet" (form name) name
  | A.Tuple xs | A.List xs -> List.iter (no_module_store st u env ~form) xs
  | A.Starred x -> no_module_store st u env ~form x
  | A.Attribute _ -> (
    match W.dotted_parts t with
    | Some (p :: (_ :: _ as rest)) when module_of env p <> None -> (
      match module_ref st u env ~quiet:true (p :: rest) t.loc with
      | Some (_, []) ->
        let name = String.concat "." (p :: rest) in
        if String.starts_with ~prefix:"del " (form name) then
          error t.loc "deleting another module's name (%s) is not supported yet: delete it in its own module" (form name)
        else error t.loc "assigning another module's name (%s) is not supported yet: assign it in its own module" (form name)
      | _ -> ())
    | _ -> ())
  | _ -> ()

(* [s] rewritten; of an `if` that a module's hasattr() decides (module_test), the statements that run. The
   other branch stays, and is compiled, where it decides what the rest means: a name of the module's that it
   makes the function's, a global, a yield. *)
and rewrite_stmts st u (env : env) ~(fn_env : env) (s : A.stmt) : A.stmt list =
  let ordinary () = [ rewrite_stmt st u env ~fn_env s ] in
  match s.s with
  | A.Import _ | A.ImportFrom _ when Hashtbl.mem inside_blocks (u.pyname, s.sloc) -> import_markers st u s
  | A.If (t, x, y) when W.main_block s = None -> (
    match module_test st u env t with
    | None -> ordinary ()
    | Some v ->
      let live, dead = if v then (x, y) else (y, x) in
      let assigned, globals = scope_names dead in
      let hides n = (Hashtbl.mem u.defs n || Hashtbl.mem u.aliases n || Hashtbl.mem u.names n)
                    && (match lookup env n with Some { top; _ } -> not top | None -> false) in
      if globals <> [] || List.exists hides assigned || W.contains_yield dead then ordinary ()
      else match List.concat_map (rewrite_stmts st u env ~fn_env) live with
        | [] -> [ { s with s = A.Pass } ]
        | live -> live)
  | _ -> ordinary ()

(* An import inside a function: where the modules' initialisation runs, and the names that it copies *)
and import_markers st u (st' : A.stmt) : A.stmt list =
  let copies = List.map (fun (local, key) ->
      { st' with A.s = A.Assign ([ A.mk (A.Name local) st'.sloc ], A.mk (A.Name key) st'.sloc) })
      (Option.value ~default:[] (Hashtbl.find_opt fn_copies (u.pyname, st'.sloc))) in
  match function_markers st st' ~need:(fun p -> ignore (require st u p st'.sloc))
          (fun modname level -> from_module u st' modname level) with
  | [] when copies = [] -> [ { st' with s = A.Pass } ]
  | ms -> ms @ copies

and rewrite_stmt st u (env : env) ~(fn_env : env) (s : A.stmt) : A.stmt =
  let r = rewrite_expr st u env and b = List.concat_map (rewrite_stmts st u env ~fn_env) in
  (match s.s with
   | A.Assign (ts, _) -> List.iter (no_module_store st u env) ts
   | A.AnnAssign (t, _, _, _) -> no_module_store st u env t
   | A.Delete ts -> List.iter (no_module_store st u env ~form:(fun n -> "del " ^ n)) ts
   | A.AugAssign (t, op, _) -> no_module_store st u env ~form:(fun n -> Printf.sprintf "%s %s= ..." n (binop_text op)) t
   | A.For (t, _, _, _) -> no_module_store st u env ~form:(fun n -> "for " ^ n ^ " in ...") t
   | A.With (items, _) ->
     List.iter (fun (it : A.withitem) -> Option.iter (no_module_store st u env ~form:(fun n -> "with ... as " ^ n)) it.optional_vars) items
   | _ -> ());
  let d = match s.s with
    | A.FunctionDef f ->
      let nested = nested_imports f.body in
      List.iter (fun (s : A.stmt) -> Hashtbl.replace inside_blocks (u.pyname, s.sloc) ()) nested;
      let assigned, globals = scope_names f.body in
      let locals = List.filter (fun n -> not (List.mem n globals)) (arg_names f.fargs @ assigned) in
      let imported = List.concat_map (fun (st' : A.stmt) -> function_import st u f.fname st') (f.body @ nested) in
      List.iter (fun (n, e) ->
          if List.mem n locals then
            error (Option.value e.since ~default:s.sloc) "%s is both imported and assigned in %s: not supported (rename one)" n f.fname)
        imported;
      let inner = within fn_env (imported @ List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) locals) in
      let kept = match !receiver with Some (n, _) when not !method_def && List.mem n locals -> None | r -> r in
      method_def := false;
      let body = with_receiver kept (fun () -> in_scope s.sloc (fun () -> List.concat_map (fun (st' : A.stmt) ->
          match st'.s with
          | A.Import _ | A.ImportFrom _ -> import_markers st u st'
          | _ -> rewrite_stmts st u inner ~fn_env:inner st') f.body)) in
      A.FunctionDef { f with fargs = rewrite_args st u env f.fargs; body; decorators = List.map r f.decorators;
                             returns = Option.map (fun a -> in_annotation (fun () -> r a)) f.returns }
    | A.ClassDef c ->
      let assigned, _ = scope_names c.cbody in
      let inner = within env (List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) assigned) in
      let cbody = List.map (fun (st' : A.stmt) ->
          match st'.s with
          | A.Import _ | A.ImportFrom _ -> error st'.sloc "an import in a class body is not supported: import at the top of the module"
          | A.FunctionDef { fname; fargs = a; decorators; body; _ } ->
            let is n = List.exists (fun (d : A.expr) -> d.desc = A.Name n) decorators in
            let first = match a.posonlyargs @ a.args with
              | p :: _ when not (is "staticmethod") && fname <> "__new__" && not (List.mem p.name (fst (scope_names body))) -> Some (p.name, c.cname)
              | _ -> None in
            method_def := true;
            Fun.protect ~finally:(fun () -> method_def := false) (fun () -> with_receiver first (fun () -> rewrite_stmt st u inner ~fn_env st'))
          | _ -> rewrite_stmt st u inner ~fn_env st') c.cbody in
      A.ClassDef { c with bases = List.map r c.bases; keywords = List.map (fun (k : A.keyword) -> { k with value = r k.value }) c.keywords;
                          cbody; cdecorators = List.map r c.cdecorators }
    | A.Return x -> A.Return (Option.map r x)
    | A.Delete xs -> A.Delete (List.map r xs)
    | A.Assign (ts, v) -> A.Assign (List.map r ts, r v)
    | A.AugAssign (t, o, v) -> A.AugAssign (r t, o, r v)
    | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (r t, in_annotation (fun () -> r a), Option.map r v, simple)
    | A.For (t, it, x, y) -> A.For (r t, r it, b x, b y)
    | A.While (t, x, y) -> A.While (r t, b x, b y)
    | A.If (t, x, y) -> A.If (r t, b x, b y)
    | A.With (items, x) ->
      A.With (List.map (fun (it : A.withitem) -> { A.context_expr = r it.context_expr; optional_vars = Option.map r it.optional_vars }) items, b x)
    | A.Raise (x, y) -> A.Raise (Option.map r x, Option.map r y)
    | A.Try (x, hs, y, z) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with htype = Option.map r h.htype; hbody = b h.hbody }) hs, b y, b z)
    | A.Assert (x, y) -> A.Assert (r x, Option.map r y)
    | A.Expr x -> A.Expr (r x)
    | A.Match (x, cases) ->
      let rec rp (p : A.pattern) : A.pattern =
        let d = match p.p with
          | A.MatchValue e -> A.MatchValue (r e)
          | (A.MatchSingleton _ | A.MatchStar _) as d -> d
          | A.MatchSequence ps -> A.MatchSequence (List.map rp ps)
          | A.MatchOr ps -> A.MatchOr (List.map rp ps)
          | A.MatchMapping (ks, ps, rest) -> A.MatchMapping (List.map r ks, List.map rp ps, rest)
          | A.MatchClass (c, ps, kws, kps) -> A.MatchClass (r c, List.map rp ps, kws, List.map rp kps)
          | A.MatchAs (q, n) -> A.MatchAs (Option.map rp q, n) in
        { p with p = d } in
      A.Match (r x, List.map (fun (c : A.match_case) -> { A.pattern = rp c.pattern; guard = Option.map r c.guard; mbody = b c.mbody }) cases)
    | (A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue) as d -> d
  in
  { s with s = d }

(* -- import cycles ---------------------------------------------------------------- *)

(* After the first module is loaded: the modules an import cycle left with names unresolved
   (a name of a module that was still being loaded, or of one left so), loaded again in a
   second pass, with every module's names now bound, until none is left; a pass that resolves
   nothing more is the last, where a name that does not resolve is an error (a name the
   cycle's modules import from each other, none defining it, or a missing one). *)
let rec settle st =
  let todo = List.filter (fun (u : unit_) -> Hashtbl.mem st.incomplete u.pyname) st.order in
  if todo <> [] then begin
    let size () = Hashtbl.fold (fun _ (u : unit_) n -> n + Hashtbl.length u.names + Hashtbl.length u.aliases) st.units 0 in
    let before = size () in
    Hashtbl.reset st.provisional;
    List.iter (fun (u : unit_) -> Hashtbl.replace st.provisional u.pyname ()) todo;
    Hashtbl.reset st.incomplete;
    List.iter (fun (u : unit_) -> load ~again:true st u) todo;
    let left = List.filter (fun (u : unit_) -> Hashtbl.mem st.incomplete u.pyname) st.order in
    if left <> [] && size () = before && List.length left = List.length todo then begin
      st.strict <- true;
      List.iter (fun (u : unit_) -> load ~again:true st u) left
    end
    else settle st
  end

(* The import cycles: the strongly connected components of the modules' imports (at their top
   and inside functions, Front.require's [deps]) that hold more than one module or a module
   importing itself, each in the modules' order of loading (CPython's order of finishing their
   tops). *)
let cycles (order : unit_ list) : unit_ list list =
  let index = Hashtbl.create 16 in
  List.iteri (fun i (u : unit_) -> Hashtbl.replace index u.pyname i) order;
  let units = Array.of_list order in
  let succ = Array.map (fun (u : unit_) -> Array.of_list (List.filter_map (Hashtbl.find_opt index) u.deps)) units in
  List.filter_map (fun comp ->
      let comp = List.sort compare comp in
      match comp with
      | [ i ] when not (Array.mem i succ.(i)) -> None
      | _ -> Some (List.map (fun i -> units.(i)) comp)) (Callgraph.sccs_of succ)

(* -- reachability across modules -------------------------------------------------- *)

(* The standard modules whose class is a Numeric in a program that loads them *)
let number_classes = [ ("decimal", "Decimal"); ("fractions", "Fraction") ]

(* A program that loads one of them and names Numeric: the module, with what it imports, comes before the modules that
   name Numeric, whose functions have an instance for a Decimal and a Fraction *)
let numbers_first st =
  let names_numeric (u : unit_) =
    let bound (p : A.type_param) = match p.tbound with
      | Some { desc = A.Tuple [ _; { desc = A.Name n; _ } ]; _ } -> n = Syntax.Read_params.numeric_mark
      | _ -> false in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f -> List.exists bound f.type_params
      | A.ClassDef c -> List.exists bound c.ctype_params || List.exists stmt c.cbody
      | _ -> false in
    List.exists stmt u.ast.body in
  match List.filter (fun (d : unit_) -> Stdmods.in_dir d.path) (List.filter_map (fun (m, _) -> Hashtbl.find_opt st.units m) number_classes) with
  | [] -> ()
  | loaded ->
    let users = List.filter names_numeric st.order in
    if users <> [] then begin
      let first = ref [] in
      let rec visit py =
        if not (List.mem py !first) then
          Option.iter (fun (u : unit_) -> first := py :: !first; List.iter visit u.deps) (Hashtbl.find_opt st.units py) in
      List.iter (fun (d : unit_) -> visit d.pyname) loaded;
      let before, after = List.partition (fun (u : unit_) -> List.mem u.pyname !first) st.order in
      st.order <- before @ after;
      List.iter (fun (d : unit_) ->
          List.iter (fun (u : unit_) -> if not (List.mem u.pyname !first || List.mem d.pyname u.deps) then u.deps <- u.deps @ [ d.pyname ]) users) loaded
    end

let is_private_in (u : unit_) n =
  (match all_names u.ast.body with Some names -> not (List.mem n names) | None -> W.is_private n)
  && not (Context.kept_for_tests ~private_:(W.is_private n) n && not (Stdmods.in_dir u.path))
  && not (Syntax.Module_stores.is_setter n) && not (Context.sets_for_loaded n) && not (Hashtbl.mem Types.opened (u.cname, n)) && not (Context.wanted_elsewhere u.cname n)

(* The function of bisect or heapq that the function [n] is for objects ordered by a method of their
   class (stdlib/heapq.py) *)
let objects_variant = Check.objects_variant

(* Whether modules in [exports] names the module [u]: one of the program's own *)
let registered (r : Project.register) (u : unit_) =
  match r with
  | Reg_none -> false
  | Reg_all -> not (Stdmods.in_dir u.path)
  | Reg_modules names -> List.mem u.pyname names

(* The program's units, of the load that is going on or was last *)
let all_units : (string, unit_) Hashtbl.t ref = ref (Hashtbl.create 1)


(* Whether one of them imports what loads modules, as far as the load came *)
let may_load () = List.exists (Hashtbl.mem !all_units) [ "importlib"; "_snakehead_path" ]

(* What modules in [exports] asks that this program does not have, and a main guard whose call would run in
   the modules' tops, which a host starts *)
let check_register (r : Project.register) st (root : unit_) =
  (match r with
   | Reg_modules names ->
     List.iter (fun n ->
         match List.find_opt (fun (u : unit_) -> u.pyname = n) st.order with
         | None -> error A.no_loc "modules in [exports] of snakehead.toml names %s, which is no module of the program" n
         | Some u when Stdmods.in_dir u.path -> error A.no_loc "modules in [exports] of snakehead.toml names %s, a standard module: only the program's own are registered" n
         | Some _ -> ()) names
   | Reg_none | Reg_all -> ());
  if r <> Reg_none then begin
    Syntax.Diag.file := root.display;
    let rec guards = function
      | [] -> ()
      | (s : A.stmt) :: rest ->
        if W.main_block s <> None && (W.is_main_guard s = None || List.exists (W.is_module_statement ~first:false) rest || List.exists W.is_module_var rest) then
          error s.sloc "with modules in [exports] of snakehead.toml a host runs the module's top, and this main guard with it: make it one call of a function, at the end of the module";
        guards rest in
    W.with_module_body ~foreign:root.foreign root.ast.body (fun () -> guards root.ast.body)
  end

(* For each module, the names of it the program reaches: from the first module's main guard,
   or (a module a host drives) its public names. Only these are checked and compiled. *)
let reach ?(register = Project.Reg_none) st (root : unit_) =
  let seen : (string * string, unit) Hashtbl.t = Hashtbl.create 64 in
  let rec visit_stmt (u : unit_) (s : A.stmt) =
    let acc = Hashtbl.create 16 in
    W.names_in_stmt acc s;
    Hashtbl.iter (fun k () -> visit_name u k) acc
  and visit_name (u : unit_) k =
    if Hashtbl.mem u.defs k then visit u k
    else match Hashtbl.find_opt u.names k with
      | Some (Def (m, x), _) -> visit (Hashtbl.find st.units m) x
      | _ -> ()
  and visit (u : unit_) n =
    if Hashtbl.mem u.defs n && not (Hashtbl.mem seen (u.pyname, n)) then begin
      Hashtbl.replace seen (u.pyname, n) ();
      List.iter (visit u) (Syntax.Memo.parts n);
      List.iter (visit u) (Syntax.Overloads.parts n);
      (* a generic class of stdlib/ whose calls and instances are definitions beside it (Types.maker, given_class); random.choice(range(n)) *)
      if Stdmods.in_dir u.path then List.iter (visit u) [ "_snk_new_" ^ n; "_snk_class_" ^ n ^ "_str"; "_snk_class_" ^ n ^ "_bytes"; "_snk_" ^ n ^ "_of_range"; "snk_real_" ^ n ];
      (* (and those of iterables of several types: Check.mixed_variant) *)
      if Stdmods.in_dir u.path && u.pyname = "itertools" then List.iter (fun k -> visit u ("_snk_" ^ n ^ "_mixed" ^ k)) [ ""; "_2"; "_3"; "_4" ];
      let acc = Hashtbl.create 16 in
      let d = Hashtbl.find u.defs n in
      (* a module variable: every top-level assignment of it *)
      if W.with_module_body ~foreign:u.foreign u.ast.body (fun () -> W.is_module_var d) then
        W.with_module_body ~foreign:u.foreign u.ast.body (fun () ->
            List.iter (fun (s : A.stmt) -> if W.is_module_var s && W.def_name s = Some n then W.names_in_stmt acc s) u.ast.body)
      else W.names_in_stmt acc d;
      Hashtbl.iter (fun k () ->
          if Hashtbl.mem u.defs k then visit u k
          else match Hashtbl.find_opt u.names k with
            | Some (Def (m, x), loc) ->
              let v = Hashtbl.find st.units m in
              if is_private_in v x && Types.dialect_of u.cname = Syntax.Dialect.Python && not (Stdmods.in_dir v.path) then Hashtbl.replace Types.opened (v.cname, x) ();
              if is_private_in v x && not (u == root && !Context.test_names <> None) (* (the runner's, which the compiler wrote) *) then begin
                Syntax.Diag.file := u.display;
                error loc "%s is private to module %s (it starts with _ or is not in __all__): it is not exported from %s's C++ module"
                  x m m
              end;
              visit v x
            | _ -> ()) acc
    end
  in
  let roots =
    match W.main_guard root.ast.body with
    | Some (main, _) -> [ main ]
    | None -> Hashtbl.fold (fun k _ acc -> if is_private_in root k then acc else k :: acc) root.defs []
  in
  List.iter (visit root) roots;
  (* reflect.find_type (reflection's step 4) reads any module's names by name: every definition
     of every module is reached (compiled), as each is an attribute of its module in CPython *)
  let is_find (e : A.expr) = match e.desc with A.Attribute (_, "find_type") | A.Name "find_type" -> true | _ -> false in
  let rec uses (s : A.stmt) =
    List.exists (W.exists_expr is_find) (W.stmt_exprs s)
    || List.exists (List.exists uses) (W.blocks s)
    || (match s.s with A.FunctionDef f -> List.exists uses f.body | A.ClassDef c -> List.exists uses c.cbody | _ -> false) in
  let finds_types = List.exists (fun (u : unit_) -> List.exists uses u.ast.body) st.order in
  let finds_types = finds_types || !making_units in   (* (whatever a program may call) *)
  if finds_types then List.iter (fun (u : unit_) -> Hashtbl.iter (fun k _ -> visit u k) u.defs) st.order;
  (* the library compiled apart, and what is built beforehand: all that a user may call *)
  if !Library_apart.building || !Library_apart.whole <> [] then
    List.iter (fun (u : unit_) ->
        let std = Stdmods.in_dir u.path in
        Hashtbl.iter (fun k _ -> if Library_apart.reached ~std ~md:u.pyname k then visit u k) u.defs) st.order;
  (* pickle is told which modules are the program's: it takes no object of another's by its private fields *)
  let own (u : unit_) = not (Stdmods.in_dir u.path) && not (Enum_twins.is_twin u.pyname) in
  List.iter (fun (p : unit_) ->
      if p.pyname = "pickle" && Stdmods.in_dir p.path then begin
        let names = List.filter_map (fun (u : unit_) -> if not (own u) then None else Some (if u == root then "__main__" else u.pyname)) st.order in
        p.ast <- { A.body = List.map (fun (s : A.stmt) -> match s.s with
            | A.Assign ([ { desc = A.Name "_program_modules"; _ } ] as t, v) -> { s with s = A.Assign (t, { v with desc = A.Constant (A.Str (String.concat " " names)) }) }
            | A.Assign ([ { desc = A.Name "_library_modules"; _ } ] as t, v) when List.exists (fun (u : unit_) -> u.pyname = "importlib" && Stdmods.in_dir u.path) st.order ->
              let library = Given_std.all @ Syntax.Loaded.compiled @ List.filter_map (fun (u : unit_) -> if own u then None else Some u.pyname) st.order in
              { s with s = A.Assign (t, { v with desc = A.Constant (A.Str (String.concat " " (List.sort_uniq compare library))) }) }
            | _ -> s) p.ast.body }
      end) st.order;
  (* what a host finds by name: the public names of the registered modules *)
  List.iter (fun (u : unit_) ->
      if registered register u then Hashtbl.iter (fun k _ -> if not (is_private_in u k) then visit u k) u.defs) st.order;
  (* all of a module that a program loads: what it reads of it is not known here *)
  List.iter (fun (u : unit_) -> if in_loaded u.path then Hashtbl.iter (fun k _ -> visit u k) u.defs) st.order;
  (* the functions C calls (snakehead.ffi's extern "Python") *)
  List.iter (fun (d : Ffi.defined) ->
      List.iter (fun (u : unit_) -> if u.cname = d.in_module then visit u d.pyname) st.order) !Ffi.defined;
  (* the typed functions that calls of dynamic code's other forms of them are (Syntax.Twins) *)
  Hashtbl.iter (fun (m, n) () -> Option.iter (fun u -> visit u n) (Hashtbl.find_opt st.units m)) Syntax.Twins.wanted;
  (* each module's top: its initialisation runs it all (its variables, its statements), as
     CPython does *)
  List.iter (fun (u : unit_) ->
      W.with_module_body ~foreign:u.foreign u.ast.body (fun () ->
          List.iteri (fun i (s : A.stmt) ->
              if W.is_module_var s then Option.iter (visit u) (W.def_name s)
              else if (W.is_module_statement ~first:(i = 0) s && W.is_main_guard s = None)
                   && (W.main_block s = None || u == root) then
                visit_stmt u s) u.ast.body)) st.order;
  (* pickle.loads reached, by whatever name the program calls it: a stream names a class of any module of the program *)
  if (match Hashtbl.find_opt st.units "pickle" with Some p -> Stdmods.in_dir p.path && Hashtbl.mem seen ("pickle", "loads") | None -> false) then
    List.iter (fun (u : unit_) -> if own u then Hashtbl.iter (fun k _ -> visit u k) u.defs) st.order;
  (* bisect's and heapq's functions for objects (Check.objects_function), where the program has a class
     whose objects are ordered *)
  let ordered (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      List.exists (fun (m : A.stmt) -> match m.s with A.FunctionDef { fname = "__lt__" | "__gt__"; _ } -> true | _ -> false) c.cbody
      || List.exists (fun (d : A.expr) -> match d.desc with A.Call (_, _, kws) -> List.exists (fun (k : A.keyword) -> k.arg = Some "order") kws | _ -> false) c.cdecorators
    | _ -> false in
  if Hashtbl.length Total_ordering.marked > 0 || List.exists (fun (u : unit_) -> List.exists ordered u.ast.body) st.order then
    List.iter (fun (u : unit_) ->
        if List.mem u.pyname [ "bisect"; "heapq" ] then
          List.iter (fun n -> if Hashtbl.mem seen (u.pyname, n) then visit u (objects_variant n)) (List.of_seq (Hashtbl.to_seq_keys u.defs))) st.order;
  (* the functions that a thread pool's submit(f, a) and map(f, xs) are calls of (Check.pool_call) *)
  (match Hashtbl.find_opt st.units "concurrent.futures.thread" with
   | None -> ()
   | Some pool ->
     let asks (e : A.expr) = match e.desc with
       | A.Call ({ desc = A.Attribute (_, (("submit" | "map") as m)); _ }, args, _) -> let n = List.length args - 1 in
         visit pool (Printf.sprintf "_%s%d" m n); visit pool (Printf.sprintf "_none%d" n); false
       | A.Call ({ desc = A.Attribute (_, "add_done_callback"); _ }, _, _) -> visit pool "_done1"; visit pool "_none1"; false
       | _ -> false in
     let rec look (s : A.stmt) =
       List.iter (fun e -> ignore (W.exists_expr asks e)) (W.stmt_exprs s);
       List.iter (List.iter look) (W.blocks s);
       match s.s with A.FunctionDef f -> List.iter look f.body | A.ClassDef c -> List.iter look c.cbody | _ -> () in
     List.iter (fun (u : unit_) -> if not (Stdmods.in_dir u.path) then List.iter look u.ast.body) st.order);
  (* what make() is written with (Check.made_as) *)
  Option.iter (fun u -> List.iter (visit u) Syntax.Make_forms.names) (Hashtbl.find_opt st.units Syntax.Make_forms.source);
  let of_module = Hashtbl.create 64 in
  Hashtbl.iter (fun (m, n) () -> Hashtbl.replace of_module m (n :: Option.value (Hashtbl.find_opt of_module m) ~default:[])) seen;
  Hashtbl.filter_map_inplace (fun _ l -> Some (List.sort compare l)) of_module;
  fun (u : unit_) -> Option.value (Hashtbl.find_opt of_module u.pyname) ~default:[]

(* -- reads of a module still initialising (PR 4b, 4c) ------------------------- *)

(* A read of a name of a module of an import cycle that may run while that module is still
   initialising (CPython's partly initialised module) gets a run-time check (Guards), which
   raises CPython's error where the name is not bound yet. What cpp and build still reject of a
   cycle (Build): its file, place and message. snakehead check accepts it. *)
let cycle_rejected : (string * A.loc * string) option ref = ref None

type init_state = Running of int  (** at the top-level statement of this line *) | Finished

(* The earliest state a module of a cycle was in where code ran while it was still initialising
   (not started, at a statement, or never). *)
type earliest = ENot | EAt of int | EDone

let earlier a b =
  match (a, b) with
  | ENot, _ | _, ENot -> ENot
  | EAt x, EAt y -> EAt (min x y)
  | (EAt _ as w), EDone | EDone, (EAt _ as w) -> w
  | EDone, EDone -> EDone

(* A read a top-level statement makes itself: `m.x` (in the statement's HIR, or only in its
   source: a class's bases, a def's decorators and defaults), or `from m import x`. *)
type top_read = TRead of A.loc | TSource of A.loc | TImport of int  (** the import's line *)

(* a function or a method, for its body *)
type bodied = Of_func of func | Of_meth of meth

(* Which reads need a check, found by running the tops as CPython does, from the first module's
   top (the import markers, depth first: a module not started runs its top in place, one running
   or finished does nothing), and from each import inside a function of a module of a cycle (the
   cycle entered there, its modules not started). At each top-level statement of a module of a
   cycle, the modules of the cycle are running (at a statement), finished or not started, and:
   - a read the statement makes itself of a name of a module of the cycle (`from m import x`,
     `m.x`, at its top, in a def's decorators and defaults, a class's bases, decorators and
     body; not in annotations, which CPython 3.14 evaluates lazily) is checked unless that
     module is finished, or running past the statement binding the name (a def, a class, a
     constant, an import, or an assignment outside compound statements);
   - while another module of the cycle is not finished, the code the statement runs (the
     functions and methods it calls or makes values of, every method of the classes whose values
     it handles, and so on through their bodies, into every module: a function of another
     module may call back into the cycle, a class's methods with those of its subclasses, and a
     call of a value may run any function or class the program uses as a value) is reached: a
     read in it of a name of a module of a cycle is checked unless that module was finished, or
     past the statement binding it, everywhere code ran while it was still initialising. The
     module's own names count only there (in code its own top runs, they are the checker's:
     Check.check_init_order).
   An import inside that code of a module of a cycle (its top may run there, in an order the
   simulation does not follow) makes the cycle dynamic: every read of its names in its tops and
   in the code they reach is checked. A check costs a test where it runs; code the tops do not
   reach (main() and what it calls, usually) has none.

   `from m import *` of a module still initialising stays a compile-time rejection: CPython binds
   the names bound so far, which the program's names do not follow. *)
(* Each such read raises CPython's NameError where it runs: the HIR expression made of it (the
   first, innermost, at its place) in a temporary after an unconditional raise (Guards); a read
   with no expression of its own left (folded, or a class's base, a decorator or a default the
   def or class statement evaluates) raises before the statement holding it. *)
let type_only_guards (checked : (unit_ * module_) list) =
  List.iter (fun ((u : unit_), (m : module_)) ->
      match Hashtbl.find_opt type_only_reads u.cname with
      | None | Some [] -> ()
      | Some reads ->
        let saved = !Syntax.Diag.file in
        Syntax.Diag.file := u.display;
        List.iter (fun (n, loc) ->
            Syntax.Diag.warn Syntax.Diag.Raises loc
              ~hint:(Printf.sprintf "import %s outside the `if TYPE_CHECKING:` block, or name it in annotations only" n)
              "%s is only imported for type checking (in `if TYPE_CHECKING:`): this read raises NameError (name '%s' is not defined) when it runs, as in CPython" n n) reads;
        Syntax.Diag.file := saved;
        let at = Hashtbl.create 8 in
        List.iter (fun (n, (l : A.loc)) -> Hashtbl.replace at (l.line, l.col) n) reads;
        let read n : Guards.read = { md = u.cname; bound = Guards.Never; err = "NameError"; message = Printf.sprintf "name '%s' is not defined" n } in
        let found = Hashtbl.create 8 in
        let guard_body (b : stmt list) =
          let seen = Hashtbl.create 4 in
          fst (Guards.guard_block ~need:(fun (e : expr) ->
              let k = (e.loc.line, e.loc.col) in
              match Hashtbl.find_opt at k with
              | Some n when not (Hashtbl.mem seen k) -> Hashtbl.replace seen k (); Hashtbl.replace found k (); [ read n ]
              | _ -> []) b) in
        let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items in
        let meths = List.concat_map (function IClass c -> c.methods | _ -> []) m.items in
        List.iter (fun ((f : func), _) -> f.body <- guard_body f.body) m.closures;
        List.iter (fun ((f : func), _) -> f.body <- guard_body f.body) m.method_closures;
        List.iter (fun (mt : meth) -> mt.mbody <- guard_body mt.mbody) meths;
        List.iter (fun (f : func) -> f.body <- guard_body f.body) funcs;
        (* the rest: before the innermost statement holding the read, in the innermost body *)
        let left = List.filter (fun (_, (l : A.loc)) -> not (Hashtbl.mem found (l.line, l.col))) reads in
        let rec place line g (b : stmt list) : stmt list option =
          let holds (s : stmt) = s.sloc.line <= line && line <= max s.sloc.line s.sloc.end_line in
          if not (List.exists holds b) then None
          else
            Some (List.concat_map (fun (s : stmt) ->
                if not (holds s) then [ s ]
                else
                  let inner = ref false in
                  let sub (x : stmt list) = match (if !inner then None else place line g x) with
                    | Some y -> inner := true; y
                    | None -> x in
                  let s' = { s with s = (match s.s with
                      | If (c, a, o) -> let a = sub a in If (c, a, sub o)
                      | While (c, x) -> While (c, sub x)
                      | ForRange (v, a, z, st, x) -> ForRange (v, a, z, st, sub x)
                      | ForList (v, x, y) -> ForList (v, x, sub y)
                      | ForIter (v, x, y) -> ForIter (v, x, sub y)
                      | With (a, v, en, ex, x) -> With (a, v, en, ex, sub x)
                      | Try (x, hs, o, f) ->
                        let x = sub x in
                        let hs = List.map (fun (h : handler) -> { h with hbody = sub h.hbody }) hs in
                        let o = sub o in
                        Try (x, hs, o, sub f)
                      | d -> d) } in
                  if !inner then [ s' ] else [ g; s' ]) b) in
        let bodies = List.map (fun ((f : func), _) -> Of_func f) m.closures @ List.map (fun ((f : func), _) -> Of_func f) m.method_closures
                     @ List.map (fun mt -> Of_meth mt) meths @ List.map (fun f -> Of_func f) funcs in
        (* whether a line is inside a def's body (not its decorators or defaults) *)
        let rec in_body line (b : H1.Tree.stmt list) =
          List.exists (fun (s : H1.Tree.stmt) ->
              match s.s with
              | H1.Tree.FunctionDef { body = first :: _ as body; _ } ->
                (first.sloc.line <= line && line <= s.sloc.end_line) || in_body line body
              | H1.Tree.ClassDef c -> in_body line c.cbody
              | _ -> List.exists (in_body line) (H1.Walk.blocks s)) b in
        let top = ref [] in
        List.iter (fun (n, (l : A.loc)) ->
            let g = Guards.guard (read n) l in
            let rec go = function
              | of_ :: rest ->
                (match place l.line g (match of_ with Of_func f -> f.body | Of_meth mt -> mt.mbody) with
                 | Some b -> (match of_ with Of_func f -> f.body <- b | Of_meth mt -> mt.mbody <- b)
                 | None -> go rest)
              | [] ->
                (* a class's base, a def's decorator or default, an alias's value: the def or
                   class statement has none of its own; the read raises before the first
                   statement after it *)
                if not (in_body l.line u.h1.body) then top := (l.line, [ g ]) :: !top in
            go bodies) left;
        if !top <> [] then
          match List.find_opt (fun (f : func) -> f.name = Names.hidden "init" && f.extern = None) funcs with
          | Some f -> f.body <- Guards.before_lines (List.rev !top) f.body
          | None -> ()) checked

let cycle_guards st (cycles : unit_ list list) (checked : (unit_ * module_) list) =
  let scc = Hashtbl.create 16 in
  List.iter (fun (c : unit_ list) ->
      let names = List.map (fun (u : unit_) -> u.cname) c in
      List.iter (fun (u : unit_) -> Hashtbl.replace scc u.cname names) c) cycles;
  let by_cname = Hashtbl.create 16 in
  List.iter (fun (u : unit_) -> Hashtbl.replace by_cname u.cname u) st.order;
  let hir_of = Hashtbl.create 16 in
  List.iter (fun ((u : unit_), (m : module_)) -> Hashtbl.replace hir_of u.cname m) checked;
  let init_name = Names.hidden "init" in
  let is_init (f : func) = f.name = init_name && f.extern = None in
  let funcs_of = Hashtbl.create 16 in
  let module_funcs c =
    match Hashtbl.find_opt funcs_of c with
    | Some l -> l
    | None ->
      let l = match Hashtbl.find_opt hir_of c with
        | Some m -> List.filter_map (function IFunc f -> Some f | _ -> None) m.items
        | None -> [] in
      Hashtbl.replace funcs_of c l;
      l in
  let init_of c = List.find_opt is_init (module_funcs c) in
  (* whether [f] is a function of its module's top (by name, then identity) *)
  let by_name = Hashtbl.create 16 in
  let is_module_func (f : func) =
    let t = match Hashtbl.find_opt by_name f.fmod with
      | Some t -> t
      | None ->
        let t = Hashtbl.create 64 in
        List.iter (fun (g : func) -> Hashtbl.add t g.name g) (module_funcs f.fmod);
        Hashtbl.replace by_name f.fmod t;
        t in
    List.memq f (Hashtbl.find_all t f.name) in
  (* where [u]'s top binds [x]: the first def, class, constant or import binding it, or an
     assignment outside compound statements; none: only once its top has run *)
  let assigned_at = Hashtbl.create 16 in
  let bound_line (u : unit_) x =
    let a = Option.map fst (Hashtbl.find_opt u.top_lines x) in
    let lines = match Hashtbl.find_opt assigned_at u.cname with
      | Some t -> t
      | None ->
        (* each name's first assignment at the top, once per module *)
        let t = Hashtbl.create 64 in
        let add n line = if not (Hashtbl.mem t n) then Hashtbl.replace t n line in
        List.iter (fun (s : A.stmt) ->
            List.iter (fun n -> add n s.sloc.line) (List.concat_map W.walrus_in (W.own_exprs s));
            match s.s with
            | A.Assign (ts, _) -> List.iter (fun n -> add n s.sloc.line) (List.concat_map W.target_names ts)
            (* (the line of ours that says that a variable of dynamic code is unbound binds nothing) *)
            | A.AnnAssign (_, _, Some { desc = A.Name v; _ }, _) when v = Dynamic.unbound_name -> ()
            | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> add n s.sloc.line
            | _ -> ()) u.parsed.body;
        Hashtbl.replace assigned_at u.cname t;
        t in
    let b = Hashtbl.find_opt lines x in
    match (a, b) with Some a, Some b -> Some (min a b) | (Some _ as l), None | None, l -> l in
  (* the markers of [u]'s imports at its top (not inside functions): their lines and modules *)
  let markers (u : unit_) =
    let acc = ref [] in
    let rec go (s : H1.Tree.stmt) =
      match H1.Walk.marker_module s with
      | Some c -> acc := (s.sloc.line, c) :: !acc
      | None -> (match s.s with H1.Tree.FunctionDef _ | H1.Tree.ClassDef _ -> () | _ -> List.iter (List.iter go) (H1.Walk.blocks s)) in
    List.iter go u.h1.body;
    List.rev !acc in
  (* -- the code a statement may run (not the state: what it reaches is checked against the
     earliest state its modules were in where code ran) -- *)
  (* whether a value of type [a] may be passed where [b] is expected, or the reverse: false
     only for shapes that cannot meet (an int and a str, a list and a dict...) *)
  let rec may_match (a : ty) (b : ty) =
    let shape = function
      | TInt | TFloat | TBool | TFixed _ -> Some 0 | TStr -> Some 1 | TBytes -> Some 2 | TNone -> Some 3
      | TList _ -> Some 4 | TDict _ -> Some 5 | TSet _ -> Some 6 | TTuple _ | TTupleOf _ -> Some 7
      | TFunc _ -> Some 8 | TFrozenSet _ -> Some 9 | TByteArray -> Some 10 | TArray TInt -> Some 11 | TArray _ -> Some 12
      | _ -> None in
    match (a, b) with
    | TList x, TList y | TSet x, TSet y | TFrozenSet x, TFrozenSet y -> may_match x y
    | TDict (k, v), TDict (k', v') -> may_match k k' && may_match v v'
    | TTuple xs, TTuple ys -> List.length xs = List.length ys && List.for_all2 may_match xs ys
    | TFunc (ps, r), TFunc (qs, r') -> List.length ps = List.length qs && List.for_all2 may_match ps qs && may_match r r'
    | TOptional x, TOptional y -> may_match x y
    | (TOptional _, TNone) | (TNone, TOptional _) -> true
    | (TOptional x, y) | (y, TOptional x) -> may_match x y
    | _ -> (match (shape a, shape b) with Some s, Some s' -> s = s' | _ -> true) in
  let take n l = List.filteri (fun i _ -> i < n) l in
  (* whether a call of a value of type Callable[[args], r] may run [f] *)
  let func_matches (f : func) args r =
    let pos = List.filter (fun (p : param) -> p.pkind = Positional || p.pkind = PosOnly) f.fsig.params in
    let required = List.length (List.filter (fun (p : param) -> p.pdefault = None) pos) in
    let var = List.exists (fun (p : param) -> p.pkind = VarArgs) f.fsig.params in
    let n = List.length args in
    let k = min n (List.length pos) in
    n >= required && (var || n <= List.length pos)
    && List.for_all2 (fun (p : param) a -> may_match p.pty a) (take k pos) (take k args)
    && (f.generator <> None || f.fast.is_async || may_match f.fsig.ret r) in
  (* the functions, classes and bound methods' classes the program uses as values *)
  let escaped = lazy (
    let fs = ref [] and cs = ref [] in
    let add_c c = if not (List.memq c !cs) then cs := c :: !cs in
    List.iter (fun ((_ : unit_), (m : module_)) ->
        let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items
                    @ List.map fst m.closures @ List.map fst m.method_closures in
        let bodies = List.map (fun (f : func) -> f.body) funcs
                     @ List.concat_map (function IClass c -> List.map (fun (me : meth) -> me.mbody) c.methods | _ -> []) m.items in
        List.iter (fun b ->
            List.iter (Hir.iter_expr (fun (e : expr) ->
                match e.e with
                | FuncRef f | GenericRef (f, _) | Closure f -> if not (List.memq f !fs) then fs := f :: !fs
                | TypeRef ty -> List.iter add_c (classes_in_ty [] ty)
                | BoundMethod (_, me) -> add_c me.mcls
                | _ -> ())) (Hir.block_exprs b)) bodies) checked;
    (!fs, !cs)) in
  (* the nodes: functions and classes (by name, then identity: a structural compare could loop
     on cyclic records), and the calls of values of one type *)
  let ids_f = Hashtbl.create 256 and ids_c = Hashtbl.create 64 and ids_v = Hashtbl.create 16 in
  let node_of = Hashtbl.create 256 in
  let count = ref 0 in
  let id_of tbl key v mk =
    let l = Option.value ~default:[] (Hashtbl.find_opt tbl key) in
    match List.find_opt (fun (v', _) -> v' == v) l with
    | Some (_, i) -> i
    | None ->
      let i = !count in
      incr count;
      Hashtbl.replace tbl key ((v, i) :: l);
      Hashtbl.replace node_of i (mk v);
      i in
  let id_f (f : func) = id_of ids_f (f.fmod, f.name) f (fun f -> `F f) in
  let id_c (c : cls) = let c = generic_of c in id_of ids_c (c.cmod, c.cname) c (fun c -> `C c) in
  let id_v (t : ty) = let k = ty_name t in
    match Hashtbl.find_opt ids_v k with
    | Some i -> i
    | None -> let i = !count in incr count; Hashtbl.replace ids_v k i; Hashtbl.replace node_of i (`V t); i in
  (* the names of modules a read finds (module, name): a module variable, a constant, an enum,
     a function of a module's top, a class *)
  let reads_of (e : expr) =
    match e.e with
    | Local { vglobal = Some md; vname; _ } when Hashtbl.mem Class_consts.constant_of vname ->
      [ (md, fst (Hashtbl.find Class_consts.constant_of vname)) ]   (* a class's attribute: the class *)
    | Const { kcls = Some c; _ } | Call (Builtin { bk = ClassObject c; _ }, _, _) -> let g = generic_of c in [ (g.cmod, g.cname) ]
    | Const k when Hashtbl.mem Class_consts.constant_of k.kname -> [ (k.kmod, fst (Hashtbl.find Class_consts.constant_of k.kname)) ]
    | Local { vglobal = Some md; vname; _ } when vname <> "" && vname.[0] <> '$' -> [ (md, vname) ]
    | Const k when k.kcls = None -> [ (k.kmod, k.kname) ]
    | EnumMember (en, _) | Call (Builtin { bk = EnumOf en | EnumNamed en | EnumAll en; _ }, _, _) -> [ (en.emod, en.ename) ]
    | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) when (not (is_init f)) && is_module_func f -> [ (f.fmod, f.name) ]
    | Call (Ctor (c, _), _, _) -> let g = generic_of c in [ (g.cmod, g.cname) ]
    | TypeRef ty -> List.map (fun (c : cls) -> (c.cmod, c.cname)) (classes_in_ty [] ty)
    | _ -> [] in
  (* what code reads and runs directly: the reads of names of modules of cycles (module,
     name), the imports inside functions of modules of cycles, and the nodes it reaches; [top]:
     the statement itself (its own module's names are the checker's) *)
  let scan ~top ~reader (bodies : stmt list list) =
    let reads = ref [] and imports = ref [] and succ = ref [] in
    let cls c = succ := id_c c :: !succ in
    let rec expr (e : expr) =
      List.iter cls (classes_in_ty [] e.ty);
      List.iter (fun ((md, _) as r) -> if Hashtbl.mem scc md && not (top && md = reader) then reads := r :: !reads) (reads_of e);
      (match e.e with
       | Call (Func f, _, _) when is_init f ->
         (* an import inside a function: it runs a module's top that has not started there *)
         if (not top) && Hashtbl.mem scc f.fmod then imports := f.fmod :: !imports
       | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) -> if f.extern = None then succ := id_f f :: !succ
       | Closure f -> succ := id_f f :: !succ
       | CallValue (c, _, _) -> succ := id_v c.ty :: !succ
       | Call (Ctor (c, _), _, _) -> cls (generic_of c)
       | Call ((Method m | GenericMethod (m, _) | Super m), _, _) | BoundMethod (_, m) | Operator (_, _, m, _, _) -> cls m.mcls
       | TypeRef ty -> List.iter cls (classes_in_ty [] ty)
       | _ -> ());   (* (a Comp's statements: [body]) *)
      List.iter expr (Hir.children e)
    and body (b : stmt list) =
      List.iter (Hir.iter_stmt (fun (s : stmt) ->
          match s.s with
          | With (_, _, enter, exit, _) -> cls enter.mcls; cls exit.mcls
          | BaseInit (m, _, _) -> cls m.mcls
          | _ -> ())) b;
      List.iter expr (Hir.block_exprs b) in
    List.iter body bodies;
    (!reads, !imports, !succ) in
  (* a node's imports and successors, once *)
  let edges = Hashtbl.create 256 in
  let direct i =
    match Hashtbl.find_opt edges i with
    | Some r -> r
    | None ->
      let r = match Hashtbl.find node_of i with
        | `F (f : func) ->
          let _, im, s = scan ~top:false ~reader:f.fmod [ f.body ] in
          (im, s @ List.map (fun (_, g) -> id_f g) f.mono)
        | `C (c : cls) ->
          let _, im, s = scan ~top:false ~reader:c.cmod (List.map (fun (m : meth) -> m.mbody) c.methods) in
          (im, s @ Option.to_list (Option.map id_c c.base) @ List.map id_c c.subclasses)
        | `V t ->
          (* a callback: a function used as a value whose type may match, or a class *)
          let fs, cs = Lazy.force escaped in
          let fs = match t with
            | TFunc (args, r) -> List.filter (fun f -> func_matches f args r) fs
            | _ -> fs in
          let cs = match t with
            | TFunc (_, r) -> List.filter (fun (c : cls) -> may_match (TClass c) r) cs
            | _ -> cs in
          ([], List.map id_f fs @ List.map id_c cs) in
      Hashtbl.replace edges i r;
      r in
  (* the HIR of the top-level statement [t] of module [c]: its initialisation's statements on
     its lines (grouped once per module) *)
  let tops = Hashtbl.create 16 in
  let here_of c (t : A.stmt) =
    let by_line = match Hashtbl.find_opt tops c with
      | Some h -> h
      | None ->
        let h = Hashtbl.create 64 in
        (match init_of c with
         | Some f -> List.iter (fun (s : stmt) -> Hashtbl.add h s.sloc.line s) f.body
         | None -> ());
        Hashtbl.replace tops c h;
        h in
    List.concat_map (fun l -> List.rev (Hashtbl.find_all by_line l)) (List.init (t.sloc.end_line - t.sloc.line + 1) (fun i -> t.sloc.line + i)) in
  let reject (u : unit_) loc msg = if !cycle_rejected = None then cycle_rejected := Some (u.display, loc, msg) in
  (* -- D1: a read the order of initialisation shows always fails stays
     CPython's run-time error, and is also warned of when compiling ([certain]). Only where it is
     sure: in the simulation from the first module's top while every statement run so far (in
     any module) is inert, so that the imports at the tops are all that decides the order; the
     read made by a statement at its module's top itself, before anything in that statement may
     run code or branch; the module read running at a statement, and the name bound in it only
     later (at its top, outside compound statements), not by any statement up to the running
     one, nor by a function (`global`), nor as a submodule; and its cycle not dynamic. -- *)
  let plain_decorator (d : A.expr) =
    match d.desc with
    | A.Name ("dataclass" | "staticmethod" | "classmethod" | "property" | "abstractmethod" | "final" | "override" | "overload" | "noalloc" | "noraise") -> true
    | _ -> false in
  (* whether [u] binds `print` itself *)
  let print_bound = Hashtbl.create 8 in
  let own_print (u : unit_) =
    match Hashtbl.find_opt print_bound u.cname with
    | Some b -> b
    | None ->
      let b = Hashtbl.mem u.top_lines "print" || List.mem "print" (fst (scope_names u.parsed.body))
              || List.exists (fun (s : A.stmt) -> match s.s with
                  | A.ImportFrom (_, aliases, _) -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:a.aname = "print" || a.aname = "*") aliases
                  | _ -> false) u.parsed.body in
      Hashtbl.replace print_bound u.cname b;
      b in
  (* no call, but of the built-in print *)
  let rec no_call (u : unit_) (e : A.expr) =
    match e.desc with
    | A.Call ({ desc = A.Name "print"; _ }, args, kws) when not (own_print u) ->
      List.for_all (no_call u) (args @ List.map (fun (k : A.keyword) -> k.value) kws)
    | A.Call _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> false
    | _ -> List.for_all (no_call u) (W.children e) in
  (* a statement of [u]'s top that runs no code of the program and imports nothing but by its own
     import markers: with no call (but print), no object of a class of the program exists for an
     operator or an attribute to run code of *)
  let rec inert (u : unit_) ~in_class (t : A.stmt) =
    let no_call = no_call u in
    match t.s with
    | A.Import _ | A.ImportFrom _ -> not in_class   (* (a class's body imports where no marker is) *)
    | A.Pass | A.Global _ -> true
    | A.Assign (ts, v) -> List.for_all no_call (v :: ts)
    | A.AugAssign (x, _, v) -> no_call x && no_call v
    | A.AnnAssign (x, _, v, _) -> no_call x && Option.fold ~none:true ~some:no_call v
    | A.Expr e -> no_call e
    | A.FunctionDef f ->
      List.for_all plain_decorator f.decorators && List.for_all no_call (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
    | A.ClassDef c ->
      List.for_all plain_decorator c.cdecorators
      && List.for_all no_call (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords)
      && List.for_all (inert u ~in_class:true) c.cbody
    | _ -> false in
  (* the dotted reads ([A.Attribute]s, by place) a statement of a module's top makes before
     anything in it may run code (a call) or branch, in the order it makes them *)
  let sure_reads (t : A.stmt) =
    let acc = ref [] in
    let rec walk sure (e : A.expr) =
      let rest_unsure xs = List.iter (fun x -> ignore (walk false x)) xs in
      match e.desc with
      | A.Attribute (o, _) ->
        if sure then acc := e.loc :: !acc;
        walk sure o
      | A.Name _ | A.Constant _ | A.Lambda _ -> sure
      | A.Call (f, args, kws) ->
        let s = List.fold_left walk (walk sure f) args in
        ignore (List.fold_left (fun s (k : A.keyword) -> walk s k.value) s kws);
        false
      | A.IfExp (c, a, b) -> ignore (walk sure c); rest_unsure [ a; b ]; false
      | A.BoolOp (_, v :: rest) -> ignore (walk sure v); rest_unsure rest; false
      | A.Compare (l, _, c :: rest) ->
        let s = walk (walk sure l) c in
        rest_unsure rest;
        if rest = [] then s else false
      | A.ListComp (x, g :: gs) | A.SetComp (x, g :: gs) | A.GeneratorExp (x, g :: gs) ->
        ignore (walk sure g.iter); rest_unsure (x :: g.ifs @ List.concat_map (fun (c : A.comprehension) -> c.iter :: c.ifs) gs); false
      | A.DictComp (k, v, g :: gs) ->
        ignore (walk sure g.iter); rest_unsure (k :: v :: g.ifs @ List.concat_map (fun (c : A.comprehension) -> c.iter :: c.ifs) gs); false
      | A.Dict (ks, vs) ->
        List.fold_left2 (fun s k v -> walk (match k with Some k -> walk s k | None -> s) v) sure ks vs
      | A.Yield _ | A.YieldFrom _ | A.Await _ -> rest_unsure (W.children e); false
      | A.BinOp _ | A.UnaryOp _ | A.Set _ | A.List _ | A.Tuple _ | A.Subscript _ | A.Starred _ | A.Slice _ | A.JoinedStr _
      | A.FormattedValue _ | A.NamedExpr _ ->
        List.fold_left walk sure (W.children e)
      | _ -> rest_unsure (W.children e); false in
    let walk_all xs = ignore (List.fold_left walk true xs) in
    (match t.s with
     | A.Assign (ts, v) -> walk_all (v :: ts)
     | A.AugAssign (x, _, v) -> walk_all [ x; v ]
     | A.AnnAssign (x, _, Some v, _) -> walk_all [ v; x ]
     | A.Expr e -> walk_all [ e ]
     | A.FunctionDef f -> walk_all (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
     | A.ClassDef c -> walk_all (c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords)
     | _ -> ());
    List.rev !acc in
  (* the names [v]'s top binds in its statements up to line [at] (in their blocks too) *)
  let bound_by (v : unit_) at =
    let stmts = List.filter (fun (s : A.stmt) -> s.sloc.line <= at) v.parsed.body in
    let rec imported (s : A.stmt) =
      (match s.s with
       | A.Import aliases ->
         List.map (fun (a : A.alias) -> match a.asname with Some x -> x | None -> List.hd (String.split_on_char '.' a.aname)) aliases
       | A.ImportFrom (_, aliases, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) aliases
       | _ -> [])
      @ List.concat_map (List.concat_map imported) (W.blocks s) in
    fst (scope_names stmts) @ List.concat_map imported stmts in
  (* whether `from v import x` imports the submodule v.x: CPython finds it in sys.modules, however
     far v and it are initialised *)
  let own_submodule (v : unit_) x = match resolve v x with Some (Mod m) -> m = v.pyname ^ "." ^ x | _ -> false in
  let sure = ref false in
  (* the reads certain to fail: (reader, place, module read, name, its order in the statement,
     the statement's line), and whether it is a `from m import x` *)
  let certain = Hashtbl.create 8 in
  let certain_unbound state md x =
    match Hashtbl.find_opt state md with
    | Some (Running at) -> (
      let v = Hashtbl.find by_cname md in
      match bound_line v x with
      | Some l when l >= at ->
        (* (a module-level __getattr__ is rejected:) *)
        (not (List.mem x (bound_by v at))) && (not (List.mem x (W.rebound_globals v.parsed.body)))
        && (not (Hashtbl.mem st.units (v.pyname ^ "." ^ x))) && not (rebound st v.pyname x)
      | _ -> false)
    | _ -> false in
  let note_certain (u : unit_) (t : A.stmt) loc md x order import =
    let k = (u.cname, t.sloc.line) in
    match Hashtbl.find_opt certain k with
    | Some (_, _, _, _, o, _) when o <= order -> ()
    | _ -> Hashtbl.replace certain k (u, loc, md, x, order, import) in
  (* -- what the simulation finds -- *)
  let earliest = Hashtbl.create 16 in
  let lower md w = Hashtbl.replace earliest md (earlier w (Option.value (Hashtbl.find_opt earliest md) ~default:EDone)) in
  let roots = ref [] in
  (* where a module's top runs code while the other modules of its cycle are finished: the
     earliest such statement's line; that code's reads of the module's names, from another
     module's code, are CPython's AttributeError (the checker takes the module's own) *)
  let solo = Hashtbl.create 8 in
  (* the reads each top-level statement makes itself that need a check: (module, statement's
     line) -> (module read, name, where) *)
  let top_reads = Hashtbl.create 16 in
  let add_top (u : unit_) (t : A.stmt) md x where =
    let k = (u.cname, t.sloc.line) in
    let l = Option.value ~default:[] (Hashtbl.find_opt top_reads k) in
    if not (List.mem (md, x, where) l) then Hashtbl.replace top_reads k ((md, x, where) :: l) in
  (* the statement [t] of [u]'s top, run with the modules in [state]; [force]: in any state *)
  let check_stmt ~force state (u : unit_) members (t : A.stmt) =
    let mine c = List.mem c members in
    let sure_locs = if !sure && not force then sure_reads t else [] in
    let sure_at loc = List.find_index (( = ) loc) sure_locs in
    let unsafe m x =
      force
      || match Hashtbl.find_opt state m with
      | Some Finished -> false
      | Some (Running at) -> not (match bound_line (Hashtbl.find by_cname m) x with Some l -> l < at | None -> false)
      | None -> true in
    let unit_of py = Hashtbl.find_opt st.units py in
    (* a dotted name naming a module of the cycle's name: m.x, pkg.m.x (the module found
       through the names the top's imports make usable) *)
    let dotted_read (e : A.expr) =
      match W.dotted_parts e with
      | Some parts when List.length parts >= 2 ->
        let n = List.length parts in
        let rec longest k =
          if k = 0 then None
          else
            let prefix = String.concat "." (List.filteri (fun i _ -> i < k) parts) in
            match Hashtbl.find_opt u.aliases prefix with
            | Some m when k < n -> Some (m, List.nth parts k)
            | _ -> longest (k - 1) in
        (match longest (n - 1) with
         | Some (m, x) -> (
           match unit_of m with
           | Some v when mine v.cname && resolve v x <> None ->
             if unsafe v.cname x then begin
               add_top u t v.cname x (TSource e.loc);
               match sure_at e.loc with
               | Some order when certain_unbound state v.cname x -> note_certain u t e.loc v.cname x order false
               | _ -> ()
             end;
             true
           | Some _ -> true
           | None -> true)
         | None -> false)
      | _ -> false in
    let others_open () = force || List.exists (fun c -> c <> u.cname && Hashtbl.find_opt state c <> Some Finished) members in
    let rec expr (e : A.expr) = if not (dotted_read e) then List.iter expr (children e) in
    let rec stmt (s : A.stmt) =
      match s.s with
      | A.FunctionDef f -> List.iter expr (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
      | A.ClassDef c ->
        List.iter expr (c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords);
        List.iter stmt c.cbody
      | A.ImportFrom (modname, names, level) -> (
        match unit_of (from_module u s modname level) with
        | Some v when mine v.cname ->
          List.iteri (fun order (a : A.alias) ->
              if a.aname = "*" then begin
                if force || Hashtbl.find_opt state v.cname <> Some Finished then
                  reject u s.sloc (Printf.sprintf "from %s import * while module %s is still initialising (an import cycle): CPython binds only the names %s has bound so far, which Snakehead does not follow; not supported (a compile-time difference): import the names one by one" v.pyname v.pyname v.pyname)
              end
              else if not (own_submodule v a.aname) && resolve v a.aname <> None && unsafe v.cname a.aname then begin
                add_top u t v.cname a.aname (TImport s.sloc.line);
                if s == t && !sure && (not force) && certain_unbound state v.cname a.aname then
                  note_certain u t a.alias_loc v.cname a.aname order true
              end) names
        | _ -> ())
      | _ ->
        List.iter expr (W.stmt_exprs s);
        (* the defs, classes and from-imports in its blocks (their expressions are its own) *)
        let rec nested (b : A.stmt) =
          match b.s with
          | A.FunctionDef _ | A.ClassDef _ | A.ImportFrom _ -> stmt b
          | _ -> List.iter (List.iter nested) (W.blocks b) in
        List.iter (List.iter nested) (W.blocks s) in
    stmt t;
    (* where the statement runs code: [u] is running; the other members each running (R),
       finished (F) or not started (N). What records the reads of names that code makes:
         others            the others' names         u's names
         some R            lowered (R: EAt, F: EDone, N: ENot)
                                                     lowered (EAt): read by any code
         no R, some N      lowered (F: EDone, N: ENot)
                                                     solo: read by another module's code
                                                     (u's own code: the checker's)
         all F             -                         solo
       force (a dynamic cycle): every member lowered to ENot. *)
    let solo_at () =
      match Hashtbl.find_opt state u.cname with
      | Some (Running at) ->
        if not (match Hashtbl.find_opt solo u.cname with Some a -> a <= at | None -> false) then Hashtbl.replace solo u.cname at
      | _ -> () in
    (* the reads in the statement's HIR, and the code it runs, while another module of the
       cycle is not finished *)
    if others_open () then begin
      let r, _, s = scan ~top:true ~reader:u.cname [ here_of u.cname t ] in
      List.iter (fun (md, x) -> if mine md && unsafe md x then add_top u t md x (TRead t.sloc)) r;
      if s <> [] then begin
        roots := s @ !roots;
        let other_running = force || List.exists (fun c -> c <> u.cname && (match Hashtbl.find_opt state c with Some (Running _) -> true | _ -> false)) members in
        List.iter (fun c ->
            if c <> u.cname || other_running then
              lower c (if force then ENot else match Hashtbl.find_opt state c with
                  | Some Finished -> EDone | Some (Running at) -> EAt at | None -> ENot)) members;
        if not other_running then solo_at ()
      end
    end
    else begin
      let _, _, s = scan ~top:true ~reader:u.cname [ here_of u.cname t ] in
      if s <> [] then begin
        roots := s @ !roots;
        solo_at ()
      end
    end in
  (* [c]'s top, run where its import is *)
  let rec run state c =
    if not (Hashtbl.mem state c) then
      match Hashtbl.find_opt by_cname c with
      | None -> ()
      | Some u ->
        let pending = ref (markers u) in
        let take upto =
          let now, later = List.partition (fun (l, _) -> l <= upto) !pending in
          pending := later;
          List.iter (fun (_, m) -> run state m) now in
        List.iter (fun (t : A.stmt) ->
            Hashtbl.replace state c (Running t.sloc.line);
            (* a compound statement may run its imports or not: the order is not sure from it on *)
            if W.blocks t <> [] then sure := false;
            take t.sloc.end_line;
            (match Hashtbl.find_opt scc c with
             | Some members -> check_stmt ~force:false state u members t
             | None -> ());
            (* (a statement certain to raise ends the top: nothing after it is sure) *)
            if Hashtbl.mem certain (c, t.sloc.line) || not (inert u ~in_class:false t) then sure := false) u.parsed.body;
        take max_int;
        Hashtbl.replace state c Finished in
  (match List.rev st.order with
   | root :: _ ->
     sure := true;
     run (Hashtbl.create 16) root.cname;
     sure := false
   | [] -> ());
  (* the cycles entered by an import inside a function *)
  let entries = ref [] in
  List.iter (fun ((_ : unit_), (m : module_)) ->
      (* (not the initialisations, whose markers are the imports at the tops) *)
      let funcs = List.filter_map (function IFunc f when not (String.starts_with ~prefix:"$" f.name) -> Some f | _ -> None) m.items
                  @ List.map fst m.closures @ List.map fst m.method_closures in
      let bodies = List.map (fun (f : func) -> f.body) funcs
                   @ List.concat_map (function IClass c -> List.map (fun (me : meth) -> me.mbody) c.methods | _ -> []) m.items in
      List.iter (fun b ->
          List.iter (Hir.iter_expr (fun (e : expr) ->
              match e.e with
              | Call (Func f, _, _) when is_init f && Hashtbl.mem scc f.fmod && not (List.mem f.fmod !entries) -> entries := f.fmod :: !entries
              | _ -> ())) (Hir.block_exprs b)) bodies) checked;
  List.iter (fun c -> run (Hashtbl.create 16) c) (List.rev !entries);
  (* the code reached while a module of a cycle is still initialising; an import of a module of
     a cycle in it makes that cycle dynamic: each statement of its tops checked in any state *)
  let reached = Hashtbl.create 256 and order = ref [] in
  let dynamic = Hashtbl.create 4 in
  let rec reach () =
    match !roots with
    | [] -> ()
    | i :: rest ->
      roots := rest;
      if not (Hashtbl.mem reached i) then begin
        Hashtbl.replace reached i ();
        order := i :: !order;
        let im, s = direct i in
        roots := s @ !roots;
        List.iter (fun md ->
            let members = Hashtbl.find scc md in
            let first = List.hd members in
            (* only an import that may start the module changes the order: one of a module
               every statement running code has seen started does not *)
            let may_start = match Hashtbl.find_opt earliest md with Some (EAt _ | EDone) -> false | Some ENot | None -> true in
            if may_start && not (Hashtbl.mem dynamic first) then begin
              Hashtbl.replace dynamic first ();
              List.iter (fun c ->
                  match Hashtbl.find_opt by_cname c with
                  | Some u -> List.iter (check_stmt ~force:true (Hashtbl.create 1) u members) u.parsed.body
                  | None -> ()) members
            end) im
      end;
      reach () in
  reach ();
  (* D1's warnings: the reads certain to fail, in a cycle the simulation follows *)
  let saved_file = !Syntax.Diag.file in
  Hashtbl.iter (fun _ ((u : unit_), loc, md, x, _, import) ->
      let members = Hashtbl.find scc md in
      let v = Hashtbl.find by_cname md in
      match bound_line v x with
      | Some l when not (Hashtbl.mem dynamic (List.hd members)) ->
        Syntax.Diag.file := u.display;
        let hint = Printf.sprintf "bind %s in %s before the import that leads here, or import %s and read %s.%s where its top has run" x v.pyname v.pyname v.pyname x in
        if import then
          Syntax.Diag.warn Syntax.Diag.Raises loc ~hint
            "`from %s import %s` runs while module %s is still initialising (an import cycle), before line %d of %s binds %s: ImportError when it runs, as in CPython"
            v.pyname x v.pyname l v.rel x
        else
          Syntax.Diag.warn Syntax.Diag.Raises loc ~hint
            "%s of module %s is read while %s is still initialising (an import cycle), before line %d of %s binds it: AttributeError when it runs, as in CPython"
            x v.pyname v.pyname l v.rel
      | _ -> ()) certain;
  Syntax.Diag.file := saved_file;
  (* -- the checks -- *)
  let shadowing (u : unit_) =
    (* a top-level module or package in the first directory of the search path: CPython 3.13+
       names it as a module that may hide a library *)
    (not (String.contains u.pyname '.'))
    && (match st.dirs with first :: _ -> find_in [ first ] u.pyname <> None | [] -> false) in
  let attr_message (u : unit_) x =
    if shadowing u then
      Printf.sprintf "module '%s' has no attribute '%s' (consider renaming '%s' if it has the same name as a library you intended to import)" u.pyname x u.rel
    else Printf.sprintf "partially initialized module '%s' from '%s' has no attribute '%s' (most likely due to a circular import)" u.pyname u.rel x in
  let import_message (u : unit_) x =
    if shadowing u then
      Printf.sprintf "cannot import name '%s' from '%s' (consider renaming '%s' if it has the same name as a library you intended to import)" x u.pyname u.rel
    else Printf.sprintf "cannot import name '%s' from partially initialized module '%s' (most likely due to a circular import) (%s)" x u.pyname u.rel in
  (* each module's variables, by name (what its initialisation assigns) *)
  let vars = Hashtbl.create 16 in
  let var_of md x =
    let t = match Hashtbl.find_opt vars md with
      | Some t -> t
      | None ->
        let t = Hashtbl.create 32 in
        let add (v : var) = if v.vglobal = Some md && not (Hashtbl.mem t v.vname) then Hashtbl.replace t v.vname v in
        (match init_of md with
         | Some f ->
           List.iter (Hir.iter_stmt (fun (s : stmt) ->
               match s.s with
               | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> add v
               | Unpack (vs, _) -> List.iter add vs
               | With (_, Some v, _, _, _) -> add v
               | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter add h.hvar) hs
               | _ -> ())) f.body
         | None -> ());
        Hashtbl.replace vars md t;
        t in
    Hashtbl.find_opt t x in
  (* the top-level statements of [u]'s top: their first and last lines, and the one holding a
     line (once per module) *)
  let spans (u : unit_) = List.map (fun (s : A.stmt) -> (s.sloc.line, s.sloc.end_line)) u.parsed.body in
  let holders = Hashtbl.create 16 in
  let holding (u : unit_) line =
    let h = match Hashtbl.find_opt holders u.cname with
      | Some h -> h
      | None -> let h = Guards.holding (spans u) in Hashtbl.replace holders u.cname h; h in
    h line in
  let flagged = Hashtbl.create 8 in
  let marked = Hashtbl.create 8 in
  (* what says that [x] of [md] is bound *)
  let bound md x : Guards.bound =
    let u = Hashtbl.find by_cname md in
    let flag () =
      match var_of md x with
      | Some v ->
        if not v.vmaybe then Hashtbl.replace flagged (md, v.vid) v;
        Some (Guards.Flag (Check.flag_var v))
      | None -> None in
    let b = match bound_line u x with
      | _ when rebound st u.pyname x -> Option.value (flag ()) ~default:Guards.Finished
      | Some l -> (
        match holding u l with
        | Some (a, _) when a = l -> Guards.Line l
        | Some (a, _) -> Option.value (flag ()) ~default:(Guards.Line a)
        | None -> Guards.Line l)
      | None -> Option.value (flag ()) ~default:Guards.Finished in
    (match b with Guards.Line _ | Guards.Finished -> Hashtbl.replace marked md () | Guards.Flag _ | Guards.Never -> ());
    b in
  let read_of ~reader md x : Guards.read =
    let u = Hashtbl.find by_cname md in
    if md = reader then { md; bound = bound md x; err = "NameError"; message = Printf.sprintf "name '%s' is not defined" x }
    else { md; bound = bound md x; err = "AttributeError"; message = attr_message u x } in
  (* in the code reached: the reads of names of modules found still initialising there *)
  let needs ~reader md x =
    let late at = not (match bound_line (Hashtbl.find by_cname md) x with Some l -> l < at | None -> false) in
    (match Hashtbl.find_opt earliest md with
     | None | Some EDone -> false
     | Some (EAt at) -> late at
     | Some ENot -> true)
    || (reader <> md && match Hashtbl.find_opt solo md with Some at -> late at | None -> false) in
  let need reader (e : expr) =
    List.filter_map (fun (md, x) -> if Hashtbl.mem scc md && needs ~reader md x then Some (read_of ~reader md x) else None) (reads_of e) in
  (* the imports inside functions of names of modules of cycles: (module, the def's line) ->
     (the import's line, module imported, name) *)
  let fn_imports = Hashtbl.create 8 in
  List.iter (fun (u : unit_) ->
      let rec go ~def (s : A.stmt) =
        match s.s with
        | A.FunctionDef f -> List.iter (go ~def:(Some s.sloc.line)) f.body
        | A.ClassDef c -> List.iter (go ~def) c.cbody
        | A.ImportFrom (modname, names, level) when def <> None -> (
          let k = (u.cname, Option.get def) in
          match Hashtbl.find_opt st.units (from_module u s modname level) with
          | Some v when Hashtbl.mem scc v.cname ->
            List.iter (fun (a : A.alias) ->
                if a.aname <> "*" && not (own_submodule v a.aname) && resolve v a.aname <> None then
                  Hashtbl.replace fn_imports k ((s.sloc.line, v.cname, a.aname) :: Option.value ~default:[] (Hashtbl.find_opt fn_imports k))) names
          | _ -> ())
        | _ -> List.iter (List.iter (go ~def)) (W.blocks s) in
      List.iter (go ~def:None) u.parsed.body) st.order;
  let is_marker (s : stmt) = match s.s with ExprStmt { e = Call (Func f, _, _); _ } -> is_init f | _ -> false in
  (* the checks of `from m import x` ([imports]: by the import's line) placed in [b] after the
     markers of their line, or, where the line has none (m imported before, its marker left
     out), before the first statement after it *)
  let place_imports imports b =
    if Hashtbl.length imports = 0 then b
    else
      let b = Guards.after_markers ~is_marker b ~take:(fun line ->
          let gs = Hashtbl.find_opt imports line in
          Hashtbl.remove imports line;
          gs) in
      Guards.before_lines (Hashtbl.fold (fun l gs acc -> (l, gs) :: acc) imports []) b in
  (* a function's body with its reads checked, and its imports' `from m import x` after their
     markers *)
  let guard_fn reader (def : A.loc) (b : stmt list) =
    let b = fst (Guards.guard_block ~need:(need reader) b) in
    let imports = Hashtbl.create 4 in
    List.iter (fun (line, md, x) ->
        if needs ~reader md x then begin
          let r = read_of ~reader md x in
          let loc = { Syntax.Ast.line; col = 0; end_line = line; end_col = 0 } in
          let g = Guards.guard { r with err = "ImportError"; message = import_message (Hashtbl.find by_cname md) x } loc in
          Hashtbl.replace imports line (Option.value ~default:[] (Hashtbl.find_opt imports line) @ [ g ])
        end) (List.rev (Option.value ~default:[] (Hashtbl.find_opt fn_imports (reader, def.line))));
    place_imports imports b in
  List.iter (fun i ->
      match Hashtbl.find node_of i with
      | `F (f : func) -> f.body <- guard_fn f.fmod f.floc_ f.body
      | `C (c : cls) -> List.iter (fun (m : meth) -> m.mbody <- guard_fn c.cmod m.mloc m.mbody) c.methods
      | `V _ -> ()) (List.rev !order);
  (* in the tops: each statement's own reads *)
  List.iter (fun (u : unit_) ->
      match init_of u.cname with
      | None -> ()   (* (a module of a cycle has one: its imports of the others run there) *)
      | Some f ->
        let reads_at line = Option.value ~default:[] (Hashtbl.find_opt top_reads (u.cname, line)) in
        if List.exists (fun (t : A.stmt) -> reads_at t.sloc.line <> []) u.parsed.body then begin
          (* the reads in the statement's HIR: each in a temporary after its check *)
          let found = Hashtbl.create 8 in
          let body = List.concat_map (fun (s : stmt) ->
              match holding u s.sloc.line with
              | None -> [ s ]
              | Some (a, _) ->
                let want = List.filter_map (fun (md, x, w) -> match w with TImport _ -> None | _ -> Some (md, x)) (reads_at a) in
                if want = [] then [ s ]
                else
                  fst (Guards.guard_block ~need:(fun e ->
                      List.filter_map (fun ((md, x) as r) ->
                          if List.mem r want then (Hashtbl.replace found (a, md, x) (); Some (read_of ~reader:u.cname md x)) else None) (reads_of e)) [ s ])) f.body in
          (* the reads only in the source (a class's bases, a def's decorators and defaults),
             before the first statement at their line; each `from m import x` after the
             markers of its line *)
          let sources = ref [] and imports = Hashtbl.create 8 in
          List.iter (fun (t : A.stmt) ->
              List.iter (fun (md, x, w) ->
                  match w with
                  | TSource loc when not (Hashtbl.mem found (t.sloc.line, md, x)) ->
                    Hashtbl.replace found (t.sloc.line, md, x) ();
                    sources := (loc.line, [ Guards.guard (read_of ~reader:u.cname md x) loc ]) :: !sources
                  | TImport line ->
                    let r = read_of ~reader:u.cname md x in
                    let loc = { t.sloc with line; end_line = line } in
                    let g = Guards.guard { r with err = "ImportError"; message = import_message (Hashtbl.find by_cname md) x } loc in
                    Hashtbl.replace imports line (Option.value ~default:[] (Hashtbl.find_opt imports line) @ [ g ])
                  | _ -> ()) (List.rev (reads_at t.sloc.line))) u.parsed.body;
          f.body <- place_imports imports (Guards.before_lines (List.rev !sources) body)
        end) st.order;
  (* the flags of the variables bound inside compound statements, and the progress marks *)
  Hashtbl.iter (fun md () ->
      match (init_of md, Hashtbl.find_opt by_cname md) with
      | Some f, Some u -> f.body <- Guards.mark_progress md (spans u) f.body
      | _ -> ()) marked;
  let by_module = Hashtbl.create 8 in
  Hashtbl.iter (fun (md, _) v -> Hashtbl.replace by_module md (v :: Option.value ~default:[] (Hashtbl.find_opt by_module md))) flagged;
  (* set where the top assigns them, and where a function assigns them (`global x`) *)
  Hashtbl.iter (fun md vs ->
      let set b = Check.set_flags ~want:(fun v -> List.exists (fun (w : var) -> w.vid = v.vid) vs) b in
      List.iter (fun (f : func) -> f.body <- set f.body) (module_funcs md);
      match Hashtbl.find_opt hir_of md with
      | Some m ->
        List.iter (function IClass c -> List.iter (fun (mt : meth) -> mt.mbody <- set mt.mbody) c.methods | _ -> ()) m.items;
        List.iter (fun ((f : func), _) -> f.body <- set f.body) m.closures;
        List.iter (fun ((f : func), _) -> f.body <- set f.body) m.method_closures
      | None -> ()) by_module

(* -- the program ------------------------------------------------------------------ *)

(* The first module of [source]: a .py file, or a package directory with __main__.py (run as
   `python -m package` from its parent). *)
let root_of source =
  if Syntax.Seen.file_exists source && Syntax.Seen.is_directory source then begin
    let rec strip d = if String.length d > 1 && (d.[String.length d - 1] = '/' || d.[String.length d - 1] = '\\') then strip (String.sub d 0 (String.length d - 1)) else d in
    let dir = strip source in
    let main = Filename.concat dir "__main__.py" in
    if not (Syntax.Seen.file_exists main) then failwith (source ^ " is a directory without __main__.py");
    let pkg = Filename.basename dir in
    (main, Filename.dirname dir, pkg ^ ".__main__", Some pkg, identifier pkg, pkg ^ "/__main__.py")
  end else
    let pyname = Filename.remove_extension (Filename.basename source) in
    (source, Filename.dirname source, pyname, None, module_name source, Filename.basename source)

(* The names of Snakehead's standard modules: those it knows itself and those of stdlib/. *)
let std_module_names () =
  let files = match Lazy.force Stdmods.dir with
    | Some d when Syntax.Seen.file_exists d && Syntax.Seen.is_directory d ->
      List.filter_map (fun f ->
          if Filename.check_suffix f ".py" then Some (Filename.chop_suffix f ".py")
          else if Syntax.Seen.file_exists (Filename.concat (Filename.concat d f) "__init__.py") then Some f
          else None) (Array.to_list (Syntax.Seen.readdir d))
    | _ -> [] in
  List.filter (fun n -> n <> "snakehead") builtin_modules @ files

(* A top-level module of the program (not its first one, which runs as __main__) named like a
   standard module shadows it for the program's imports, as CPython's sys.path[0] does: a
   warning with CPython 3.13's hint. The standard modules' own imports
   still find theirs (std_importer), where CPython's would find this file. *)
let shadow_warnings st =
  let std = std_module_names () in
  List.iter (fun (u : unit_) ->
      if u.pyname <> st.root_py && not (String.contains u.pyname '.') && List.mem u.pyname std
         && not (Stdmods.in_dir u.path) then begin
        let saved = !Syntax.Diag.file in
        (* a module of the user's paths is found by an absolute path: named from the current
           directory where it is below it *)
        let shown = relative_to (Sys.getcwd ()) u.display in
        Syntax.Diag.file := if Filename.is_relative u.display || String.starts_with ~prefix:".." shown then u.display else shown;
        Syntax.Diag.warn Syntax.Diag.May_diff A.no_loc
          ~hint:(Printf.sprintf "consider renaming '%s' since it has the same name as the standard library module named '%s'" u.rel u.pyname)
          "this module has the same name as the standard module %s and shadows it for the program's imports, as a module on CPython's sys.path does; Snakehead's standard modules still import their own %s (CPython's would import this file)"
          u.pyname u.pyname;
        Syntax.Diag.file := saved
      end) st.order

(* The search path: the program's directory, paths in [build] of snakehead.toml, then SNAKEHEADPATH's
   directories (separated as PYTHONPATH's are). *)
let search_dirs ~(project : Project.t) source =
  let _, root_dir, _, _, _, _ = root_of source in
  let env_paths = match Sys.getenv_opt "SNAKEHEADPATH" with
    | Some v -> List.filter (fun d -> d <> "") (String.split_on_char (if Sys.win32 then ';' else ':') v)
    | None -> [] in
  (* the program's directory, the user's paths (paths in [build] of snakehead.toml, then SNAKEHEADPATH),
     the standard modules' last *)
  let std = Stdmods.search_dirs () in
  (root_dir :: List.filter (fun d -> not (List.mem d std)) project.paths) @ env_paths @ std

(* self.B, where a subclass of the method's class has a B of its own: the object's class decides in CPython which it is,
   and here the method's did. *)
let inner_overridden st =
  let binds (c : A.classdef) b = List.exists (fun (s : A.stmt) -> W.def_name s = Some b) c.cbody in
  List.iter (fun (file, loc, ((u : unit_), x), b) ->
      let owner = inner_of st (u, x) b in
      let rec derives ((v : unit_), y) = match Hashtbl.find_opt v.defs y with
        | Some { s = A.ClassDef c; _ } ->
          List.exists (fun e -> match base_class st v e with Some (w, z) -> (w == u && z = x) || derives (w, z) | None -> false) c.bases
        | _ -> false in
      List.iter (fun (v : unit_) ->
          Hashtbl.iter (fun y (d : A.stmt) -> match d.s with
              | A.ClassDef c when derives (v, y) && (binds c b || Hashtbl.mem v.defs (y ^ "." ^ b) || inner_of st (v, y) b <> owner) ->
                Syntax.Diag.file := file;
                error loc "%s here is a class that %s, a subclass, has another of: which one an object has is decided when the program runs, which is not supported yet (write %s.%s, or a method that subclasses override)" b y x b
              | _ -> ()) v.defs) st.order) !through_object
(* The functions of the dynamic modules that nothing in the program can call (Unreached): of a program seen whole,
   that runs something when it is started *)
(* Whether all that runs of the program is in it: no host, no modules loaded as it runs, a main that runs *)
let whole_program ~(project : Project.t) st (root : unit_) reached =
  let loads = List.exists (fun (u : unit_) ->
      List.exists (fun (m, name) -> u.pyname = m && List.mem name (reached u)) [ ("importlib", "_import_module"); ("importlib", "_provide"); ("_snakehead_path", "_search_path") ]) st.order in
  let runs = W.main_guard root.ast.body <> None
             || W.with_module_body ~foreign:root.foreign root.ast.body (fun () ->
                 List.exists (fun (s : A.stmt) -> W.main_block s <> None || match s.s with
                   | A.Expr { desc = A.Call ({ desc = A.Name "$import"; _ }, _, _); _ } | A.Pass -> false
                   | A.Assign (_, v) -> W.exists_expr (fun (e : A.expr) -> match e.desc with A.Call _ -> true | _ -> false) v
                   | _ -> W.is_module_statement ~first:(s == List.hd root.ast.body) s) root.ast.body) in
  not (loads || not runs || Project.has_host project || project.register <> Project.Reg_none || !loaded <> None || !Ffi.defined <> [] || !Dynamic.late_names)

(* What the program's own modules have that no run of it comes to, by [find], in another form ([without]): in modules whose types are
   looked for, of a program that is seen whole *)
let simplify find without ~(project : Project.t) st =
  let looked_for (u : unit_) = Hashtbl.mem Types.mixed_mods u.cname in
  let own = List.filter (fun (u : unit_) -> not (Stdmods.in_dir u.path)) st.order in
  if List.exists looked_for own && not !Flow.own_load && not (!Class_consts.open_ended || Project.has_host project || project.register <> Project.Reg_none || !loaded <> None
                                        || !Dynamic.late_names || !Context.test_names <> None || Hashtbl.mem st.units "importlib") then begin
    let found = find (List.map (fun (u : unit_) -> (u.path, u.ast.body)) own) in
    if Hashtbl.length found > 0 then begin
      List.iter (fun (u : unit_) -> if looked_for u then begin
          let was = u.ast.body in
          u.ast <- { A.body = without found u.path was };
          List.iter2 (fun (old : A.stmt) (s : A.stmt) -> match W.def_name s with Some n when s != old -> Hashtbl.replace u.defs n s | _ -> ()) was u.ast.body
        end) own;
      Anys.map_trees (fun path (m : A.module_) -> { A.body = without found path m.body })
    end
  end
(* The tables that nothing reads: None in their place. The methods that every class below replaces: they raise *)
let drop_tables ~project st = simplify Unreached.tables Unreached.without_tables ~project st
let replace_methods ~project st = simplify Unreached.replaced Unreached.without_replaced ~project st

let unreached_functions ~(project : Project.t) ~looked_for st (root : unit_) reached =
  if not (whole_program ~project st root reached) then Hashtbl.create 1
  else
    let given = List.exists (fun (u : unit_) -> not (Stdmods.in_dir u.path) && Flow.gives_namespace u.ast) st.order in
    Unreached.find ~never_run:Flow.never_reached (List.map (fun (u : unit_) ->
      let std = Stdmods.in_dir u.path in
      { Unreached.path = u.path; ast = u.ast; inferred = looked_for u; reached = reached u; std; given = std && Flow.may_come u.cname;
        own = std && List.mem u.pyname Types.own_names && not (u.pyname = "argparse" && given);
        means = (fun n -> match Hashtbl.find_opt u.names n with
            | Some (Def (_, x), _) -> x
            | _ -> match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n) }) st.order)

(* The copies of functions for the constants that calls pass them (Const_params): whether there are more to make *)
let constants_passed ~(project : Project.t) st =
  let looked_for (u : unit_) = Hashtbl.mem Types.mixed_mods u.cname || Hashtbl.mem Types.marked_mods u.cname in
  Hashtbl.reset Const_params.struct_fields;
  if !Class_consts.open_ended || Project.has_host project || project.register <> Project.Reg_none || !loaded <> None || !Dynamic.late_names
     || not (List.exists looked_for st.order) then false
  else
    let cyclic (u : unit_) =
      let seen = Hashtbl.create 8 in
      let rec leads n = n = u.pyname || (not (Hashtbl.mem seen n) && (Hashtbl.replace seen n (); match Hashtbl.find_opt st.units n with
          | Some v when not (Stdmods.in_dir v.path) -> List.exists leads v.deps
          | _ -> false)) in
      List.exists leads u.deps in
    let units = List.filter_map (fun (u : unit_) ->
      if Stdmods.in_dir u.path then None else
        let imported n =
          match Hashtbl.find_opt u.names n with
          | Some (Def (m, x), _) -> Some (m, x)
          | Some (Mod _, _) -> None
          | None -> Option.bind (String.rindex_opt n '.') (fun i ->
              Option.map (fun m -> (m, String.sub n (i + 1) (String.length n - i - 1))) (Hashtbl.find_opt u.aliases (String.sub n 0 i))) in
        let by_from n = List.exists (fun (s : A.stmt) -> match s.s with
            | A.ImportFrom (_, names, _) -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:a.aname = n) names
            | _ -> false) u.parsed.body in
        Some { Const_params.name = u.pyname; file = u.display; ast = u.ast; takes_part = looked_for u; defs = u.defs; imported; by_from; cyclic = cyclic u }) st.order in
    Const_params.find_stores units;
    if Hashtbl.mem st.units "struct" then Const_params.find_struct_fields units;
    let cname n = match Hashtbl.find_opt st.units n with Some u -> u.cname | None -> n in
    let constants = not (!Const_params.off || !Anys.trial) && (let d = Const_params.find_defaults units in Const_params.find units || d) in
    (!Flow.solved && not !Anys.trial && Type_copies.find ~cname units) || constants

(* ... those for types (Type_copies), after a program's last load, which sets it *)
let more_copies : (unit -> bool) ref = ref (fun () -> false)

(* What becomes of the lists that dynamic code passes to typed code, written into a checked program (Opt.Lend, which
   sets it) *)
let lend : (program -> unit) ref = ref ignore

(* What is read from the files once for a program, which may be loaded several times *)
let forget_sources () =
  Hashtbl.reset found_in;
  Hashtbl.reset Given.fixed;
  Hashtbl.reset read_trees; Hashtbl.reset parsed_files; Hashtbl.reset without_hints; Hashtbl.reset pool_errors;
  not_there := []; Syntax.Place.named := []; Syntax.Implicit_import.unclosed := []; Syntax.Implicit_import.uncaught := []

(* The ignore comments of the program's own modules in code that was checked: not in a function that nothing
   reaches, as what an ignore there would silence is not known *)
let judged_ignores (p : program) =
  let checked = Hashtbl.create 64 in
  let at m (l : A.loc) = Hashtbl.replace checked (Hashtbl.find_opt mod_files m, (A.written l).line) () in
  List.iter (fun f -> at f.fmod f.floc_) (program_funcs p);
  List.iter (fun (m : module_) ->
      List.iter (function
          | IClass c -> at m.mod_name c.cloc; List.iter (fun (x : meth) -> at m.mod_name x.mloc) c.methods
          | _ -> ()) m.items) p.modules;
  List.concat_map (fun (m : module_) ->
      match Hashtbl.find_opt mod_files m.mod_name with
      | None -> []
      | Some file ->
        List.filter_map (fun (i : Syntax.Diag.ignore_) ->
            let known = match i.within with
              | None -> true
              | Some (first, last) -> List.exists (fun l -> Hashtbl.mem checked (Some file, l)) (List.init (last - first + 1) (fun k -> first + k)) in
            if i.own && known then Some (file, i) else None)
          (Option.value (Hashtbl.find_opt Syntax.Diag.ignores file) ~default:[])) p.modules

(* The tables of a load that name its classes: the instances of generic Protocols, the Protocols among bases, TypeIs *)
(* What is known of a variable or a statement by its id: ids start again *)
let reset_by_id () =
  Hashtbl.reset Context.pctx.stmt_ids; Hashtbl.reset Defassign.covering; Hashtbl.reset Check.default_locals;
  Hashtbl.reset Check.flags; Hashtbl.reset Check.typed_lambdas; Hashtbl.reset Check.first_met; Hashtbl.reset Narrow.shared_vars; Hashtbl.reset Narrow.walrus_ends;
  Hashtbl.reset Narrow.held_reads; Hashtbl.reset Narrow.subjects; Hashtbl.reset Narrow.by_assignment

let reset_generic_tables () =
  Types.protocol_instances := []; Decl.named_protocols := []; Decl.made_of_named := []; Hashtbl.reset Stdmods.left_out; Hashtbl.reset Types.protocols_ready;
  Narrow.told_by := []; Narrow.told_of := []; Hashtbl.reset Narrow.asked_as; Hashtbl.reset Decl.type_is

(* What the file of the standard module [u] knows of its bodies, where the program has the module as the file does *)
let bodies_known (u : unit_) ~state =
  if !making_units || Lazy.force Unchanged.verified || Lazy.force Library_store.verified || not (Stdmods.in_dir u.path) then None
  else match Option.bind (Hashtbl.find_opt version_of u.pyname) (Hashtbl.find_opt stamp_of), Hashtbl.find_opt kept_units u.path with
    | Some stamp, Some k when k.kast == u.ast ->
      Option.bind (!file_of u) (fun f -> List.find_opt (fun (b : Unchanged.stored) -> b.of_stamp = stamp && b.in_state = state) f.bodies)
    | _ -> None

let record_bodies ~state (u : unit_) =
  match Option.bind (Hashtbl.find_opt version_of u.pyname) (Hashtbl.find_opt stamp_of), Unchanged.bodies_of u.cname with
  | Some of_stamp, Some bodies when Stdmods.in_dir u.path -> Hashtbl.replace recorded_bodies (u.cname, state) { Unchanged.of_stamp; in_state = state; bodies }
  | _ -> ()

(* Called when a load has read all modules, before anything is made of them: what a test looks at (compiler/ocaml/tests/program_state) *)
let on_loaded : (unit -> unit) ref = ref ignore

(* The order with the solver first (Flow.first) did not do for the program, which is loaded in the present one;
   the loads it took already, for SNAKEHEAD_FLOW_STATS *)
exception Turned_gave_up
let extra_loads = ref 0

(* In dynamic code, `class Nodes(Set)` of a `class Set[T]` of the program: `class Nodes[T_of_Set](Set[T_of_Set])`, whose T is found
   for each object as that of a Set is. (A type checker reads the base as a Set[Any], where the items would be boxes.) *)
let bare_bases st =
  List.iter (fun (u : unit_) ->
      if Hashtbl.mem Types.dynamic_mods u.cname || Hashtbl.mem Types.marked_mods u.cname then begin
        let generic (v : unit_) n = if Stdmods.in_dir v.path then None else
            List.find_map (fun (s : A.stmt) -> match s.s with
                | A.ClassDef c when c.cname = n && c.ctype_params <> [] && List.for_all (fun (t : A.type_param) -> t.tbound = None) c.ctype_params -> Some c
                | _ -> None) v.ast.body in
        let base n = match Hashtbl.find_opt u.names n with
          | Some (Def (m, x), _) -> Option.bind (Hashtbl.find_opt st.units m) (fun v -> generic v x)
          | Some (Mod _, _) -> None
          | None -> generic u n in
        (* (a class may derive from one above it in the module that is made generic here) *)
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.ClassDef ({ ctype_params = []; bases = [ ({ desc = A.Name b; loc } as at) ]; _ } as c) -> (
              match base b with
              | None -> ()
              | Some g ->
                let own = List.map (fun (t : A.type_param) -> { t with tname = t.tname ^ "_of_" ^ b }) g.ctype_params in
                let args = match List.map (fun (t : A.type_param) -> A.mk (A.Name t.tname) loc) own with [ x ] -> x | xs -> A.mk (A.Tuple xs) loc in
                let made = { s with s = A.ClassDef { c with ctype_params = own; bases = [ A.mk (A.Subscript (at, args)) loc ] } } in
                u.ast <- { A.body = List.map (fun x -> if x == s then made else x) u.ast.body };
                Hashtbl.replace u.defs c.cname made)
            | _ -> ()) u.ast.body
      end) st.order

(* What the loads of a program in the order with the solver first came to, name by name: the Anys with their causes, the names without their
   hint, those that no hint was taken for, and the attributes that are declared (Late_fields). A program that is loaded from the start for its
   copies for types (Type_copies) goes on from there: it is the same but for the copies, whose names are new, and a load for each step to
   the same names would take as long again as the whole program did. A name that is an Any or lost its hint is that again where the solver
   has the same hint for it; one that has another, now that calls are of the copies, has it tried. A few names may be Anys so that would be none
   if all were looked for anew, so that is done for a program that took fewer than [many_loads], and where this comes to nothing. Lifetime: from the end of the program
   without the copies to that of the one with them *)
type settled = { s_some : string list; s_names : (Anys.key * Anys.cause option) list; s_postponed : Anys.key list;
                 s_untaken : (Anys.key * string list) list; s_late : unit -> unit;
                 s_left : Anys.key list;  (** the names that were Anys from the start (Anys.start) and are none at the end *)
                 s_fell_back : bool  (** the tries at the end were given up for the load before them (typed_more) *) }
let settled : settled option ref = ref None
let many_loads = 16
let note_settled ~fell_back =
  let keys t = Hashtbl.fold (fun k () acc -> k :: acc) t [] in
  let names = keys Anys.names in
  settled := Some { s_some = keys Anys.some; s_names = List.map (fun k -> (k, Hashtbl.find_opt Anys.causes k)) names;
                    (* (one that the last tries typed has its hint) *)
                    s_postponed = List.filter (fun k -> Hashtbl.mem Anys.names k || not (Hashtbl.mem Flow.live k)) (keys Flow.postponed);
                    s_untaken = List.map (fun k -> (k, Flow.texts_of k)) (List.sort_uniq compare (names @ keys Flow.rejected));
                    s_late = Late_fields.kept ();
                    s_left = List.filter (fun k -> not (Hashtbl.mem Anys.names k)) (keys Anys.from_start); s_fell_back = fell_back }
let go_on_from s =
  List.iter (fun p -> Hashtbl.replace Anys.some p ()) s.s_some;
  List.iter (fun k -> Hashtbl.replace Anys.not_at_start k ()) s.s_left;
  let still = Hashtbl.create 64 in
  List.iter (fun (k, texts) -> if Flow.texts_of k = texts then (Hashtbl.replace still k (); Hashtbl.replace Flow.rejected k ())) s.s_untaken;
  List.iter (fun (k, cause) -> if Hashtbl.mem still k then (Hashtbl.replace Anys.names k (); Option.iter (Hashtbl.replace Anys.causes k) cause)) s.s_names;
  List.iter (fun k -> Hashtbl.replace Flow.postponed k ()) s.s_postponed
(* The first load of such a program ends when it is solved: that it is no ordinary one is known *)
exception Goes_on
(* So does always the load that is made for the solver alone (Flow.own_load), whose trees are no program to check *)
exception Solver_done

(* The types of what the program gives by name to the modules that it loads (build(register=...)); and a module's path, by its C++ name *)
let exported_types () =
  List.concat_map (fun (e : export) -> if not e.shown then [] else List.concat_map (fun (_, (t : export_target), _) -> match t with
        | Defined (m, x) -> (match Option.bind (Hashtbl.find_opt Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x) with
            | Some (Context.GVar v) -> [ v.vty ]
            | Some (GConst c) -> [ c.kty ]
            | Some (GFunc f) -> [ f.fsig.ret ]
            | Some (GClass c) -> [ TClass c ]
            | _ -> [])
        | _ -> []) e.binds) !exports
let exported_places () =
  let named = List.concat_map (fun (e : export) -> if not e.shown then [] else List.filter_map (fun (_, (t : export_target), _) -> match t with
        | Defined (m, x) -> Option.bind (Hashtbl.find_opt Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x)
        | _ -> None) e.binds) !exports in
  (List.filter_map (function Context.GVar v -> Some v | _ -> None) named, List.filter_map (function Context.GFunc f -> Some f | _ -> None) named)
let path_of_module md = Option.map (fun (_, _, path) -> path) (Hashtbl.find_opt Log_calls.places md)

(* The program of [source]. The marker of dynamic code is a permission (SPEC.md 3.2): a module with it is
   checked as an ordinary one first, its types inferred; one that does not pass is taken again with the names
   concerned as Anys, more of them until it does, at last all of them (Anys). The error of a program that does
   not pass so either is that of all of them taken as Anys. *)
let rec load_program ?(project : Project.t = Project.empty) source : program =
  Wider_hints.told := false; Syntax.Make_forms.asked := !Dynamic.late_names;
  Hashtbl.reset Whose.no_proof; Types.Later_none.reset (); Types.param_asked := false;
  Anys.reset (); Hashtbl.reset Context.wanted_names; Hashtbl.reset Types.wanted_bridges; Late_fields.reset (); Dropped_hints.reset (); Module_values.reset (); Int_literals.reset (); Syntax.Memo.reset (); Syntax.Module_stores.reset (); Typed_loops.reset (); Types.typed_rules := false; Types.typed_takes := false; Types.identity_asked := false; Types.identity_solved := false;
  Check.same_name := None;
  Flow.reset (); Anys.upgrading := false; Flow.every_load := !extra_loads; extra_loads := 0;
  Flow.all_names := false; Anys.flow_first := false; Flow.own_load := false; Flow.had_turn := false;
  Project.main_path := (let path, _, _, _, _, _ = root_of source in path);
  Hashtbl.reset Dynamic.gives_more; Syntax.Docs.asked := false; Hashtbl.reset Class_consts.stored_hinted; Dynamic.forget_given (); Hashtbl.reset Dynamic.hooked; Hashtbl.reset Dynamic.hook_facts; Dynamic.found_more := false; Const_params.reset (); Type_copies.reset (); Apart.reset (); if not !Class_copies.barred then Class_copies.reset (); Hashtbl.reset Dynamic.unordered;
  let first_id = !next_id and first_site = !next_site and first_var = Context.pctx.var_count in
  if not !Type_copies.on then settled := None;
  Pools.on := false;
  Library_store.start ~files:(Project.has_files project)
    ~ordinary:(!loaded = None && not !Dynamic.late_names && !Dynamic.forced = [] && !Context.test_names = None
               && not !Class_consts.all_plain && not !Class_consts.open_ended && not !Library_apart.building && !Library_apart.whole = []);
  forget_sources (); Unchanged.reset (); Hashtbl.reset kept_units; last_reach := None; last_unreached := None; Hashtbl.reset Types.hinted_sites; Hashtbl.reset Types.field_hints;
  Syntax.Str_results.forget (); Hashtbl.reset Syntax.Own_member.names; Hashtbl.reset Syntax.Own_member.sought; Hashtbl.reset Syntax.Several_bases.exported; Syntax.Class_facts.asked := false; Syntax.Class_facts.at_prompt := !Dynamic.late_names; Hashtbl.reset Syntax.Descriptors.known; Hashtbl.reset Syntax.Descriptors.makers; Syntax.Attribute_hooks.forget (); Hashtbl.reset Syntax.Descriptors.stored; Hashtbl.reset Syntax.Several_bases.unions;
  let runs = ref 0 and late_known = ref false and turned_order = ref false and fell_back = ref false in
  (* (the first load is that of an ordinary program: one that passes is the same with the marker as without, SPEC.md 3.2.
     Where it does not, the solver's hints come into the next) *)
  let hints_wait = ref (Flow.first () && not (Flow.off ())) in
  let loop_refused (l : A.loc) m = if !Dynamic.why then prerr_endline (Printf.sprintf "%d line %d: this loop is written once, for: %s" !runs l.line m) in
  let drop_hint ((file, (l : A.loc), m, (_ : Anys.blamed option)) as f) =
    let any = Dropped_hints.unmade f || Dropped_hints.unreadable f in
    if any && !Dynamic.why then prerr_endline (Printf.sprintf "%d %s:%d:%d: a hint dropped, for: %s" !runs file l.line (l.col + 1) m);
    any in
  (* In a program that loads modules, the hints that say the items of a list, in its own dynamic code (Dropped_hints.without_lists). Asked after each
     load: whether it loads any is known then *)
  let drop_lists (passed : (program, exn) result) =
    let own (u : unit_) =
      not (Stdmods.in_dir u.path) && not (made u) && (List.mem u.path !Dynamic.forced || Hashtbl.mem Anys.some u.path || Hashtbl.mem Anys.whole u.path || Hashtbl.mem Types.marked_mods u.cname) in
    let ask goes =
      Hashtbl.fold (fun _ (u : unit_) any ->
          if not (Stdmods.in_dir u.path) then Dropped_hints.note_properties u.parsed;
          (own u && begin
              let globals = Hashtbl.find_opt Context.pctx.module_globals u.cname in
              let alias n = match Option.bind globals (fun g -> Hashtbl.find_opt g n) with Some (Context.GAlias t) -> Some t | _ -> None in
              Dropped_hints.without_lists u.path ~alias ~goes u.parsed
            end) || any) !all_units false in
    not !Dropped_hints.keep_lists && !loaded = None && (match passed with Ok _ -> !loads | Error _ -> may_load ())
    && begin
      Dropped_hints.any_lists := false;
      (* (asked first for whether there are such hints, and whose they are) *)
      let gone = ask (fun _ -> false) in
      (* (those that python mode left out: what they say of lists is used from now on) *)
      let said = Result.is_ok passed && not !Dropped_hints.expecting && Hashtbl.length Dropped_hints.said > 0 in
      if said then (Dropped_hints.expecting := true; Dropped_hints.lists_dropped := true);
      said || gone || !Dropped_hints.any_lists && (match passed with
          | _ when !Dropped_hints.all_lists -> ask (fun _ -> true)
          | Error e ->
            let at = (match e with Syntax.Diag.Error (l, m) -> [ (!Syntax.Diag.file, l, m) ] | _ -> []) @ List.map (fun (f, l, m, _) -> (f, l, m)) !Anys.failures in
            List.fold_left (fun any (f, l, m) -> Dropped_hints.drop_at f l m || any) false at
          | Ok p -> ask (Dropped_hints.shown ~file_of:path_of_module ~given:(exported_types ()) ~named:(exported_places ()) p))
    end
    && begin
      (* (a module that passed as an ordinary one is dynamic code from now on, where hints are left out) *)
      Hashtbl.iter (fun _ path -> if Hashtbl.fold (fun (p, _) _ any -> any || p = path) Dropped_hints.dropped false then Hashtbl.replace Anys.some path ()) Anys.marked;
      true
    end in
  (* ... and those of them that a name has which gives its list to typed code, which would make a copy of a list of dynamic code *)
  let lists_back p =
    let back = Dropped_hints.given_to_typed ~file_of:path_of_module p in
    back && !Dropped_hints.lists_dropped in
  (* whether the statement of a failure, or its message, speaks of an attribute `.f` *)
  let speaks (file, (l : A.loc), m, _) f =
    let l = A.written l in
    Late_fields.text_speaks m f || Hashtbl.fold (fun _ (d, (t : A.module_)) any -> any || (d = file && Late_fields.statement_speaks t l f)) Anys.trees false in
  (* (the order turned round: the names with the solver's hint that an error of the load is about lose it) *)
  let laid_back = ref 0 and waves = ref 0 in
  let lay_back e =
    !Flow.all_names && begin
      let blamed = List.sort_uniq compare (List.filter (Hashtbl.mem Flow.live) !Anys.flow_blamed) in
      if !Dynamic.why && blamed <> [] then
        prerr_endline (Printf.sprintf "flow first: %s; without their hint: %s"
                         (match e with Some (Syntax.Diag.Error (l, m)) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | Some e -> Printexc.to_string e | None -> "the load passed")
                         (String.concat ", " (List.map Anys.text blamed)));
      List.iter (fun k -> Hashtbl.replace Flow.rejected k (); Hashtbl.remove Flow.live k; incr laid_back) blamed;
      let later = List.sort_uniq compare (List.filter (Hashtbl.mem Flow.live) !Anys.flow_postponed) in
      if !Dynamic.why && later <> [] then prerr_endline ("flow first: an Any reaches them, tried again at the end: " ^ String.concat ", " (List.map Anys.text later));
      List.iter (fun k -> Hashtbl.replace Flow.postponed k (); Hashtbl.remove Flow.live k) later;
      if blamed <> [] || later <> [] then (incr waves; if !waves > Flow.waves then raise Turned_gave_up);
      blamed <> [] || later <> []
    end in
  let param_asked () = !Types.param_asked && begin
      Types.param_asked := false;
      Hashtbl.length Anys.marked > 0 && (Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked; true)
    end in
  let later_none () =
    let some = !Types.Later_none.asked || !Wider_hints.asked in
    if !Dynamic.why && !Wider_hints.asked then prerr_endline (Printf.sprintf "%d hints that None comes to" (Hashtbl.length Wider_hints.known));
    Types.Later_none.asked := false; Wider_hints.asked := false; some in
  let rec go again =
    (* (another form of a standard module: other functions are reached) *)
    if Hashtbl.length Anys.std_added > 0 then (last_reach := None; last_unreached := None);
    Infer.notes := []; Infer.dynamic_notes := []; Anys.failures := []; Anys.start_round (); Anys.imports_asked := false;
    Anys.flow_blamed := []; Anys.flow_failed := false; Anys.flow_postponed := [];
    incr runs;
    (* (with the solver's hints an error seldom spreads further than its own names) *)
    Anys.coarse := !runs > (if !Flow.all_names then 60 else 30);
    Typed_loops.dropped := false; Module_values.start_load (); Int_literals.start_load ();
    Late_fields.start_run (); absent_read := None; absent_ended := false;
    let as_before = Anys.kept () in
    let once_more () = as_before (); last_reach := None; last_unreached := None in
    match load_program_once ~first:(!runs = 1) ~again ~project source with
    (* (the solver's own load ended before it: it is done without) *)
    | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened | Not_found | Invalid_argument _) as e) when !Flow.own_load ->
      if !Dynamic.why then
        prerr_endline ("flow: not solved, its own load ended before it: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | e -> Printexc.to_string e));
      Flow.own_load := false;
      once_more ();
      go false
    | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when Syntax.Memo.refuse_asked () -> go true
    (* (a standard module is dynamic code's from now on: what this load found of names was of the other form) *)
    | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when Hashtbl.length Anys.std_added > 0 -> once_more (); go false
    | p when drop_lists (Ok p) -> once_more (); go false
    | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened) as e) when drop_lists (Error e) -> once_more (); go false
    | p when !Dropped_hints.lists_dropped && lists_back p -> once_more (); go false
    | _ when lay_back None -> go false
    | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened) as e) when lay_back (Some e) -> go false
    | exception Goes_on ->
      hints_wait := false; Flow.all_names := true; Anys.flow_first := true;
      once_more ();
      Option.iter go_on_from !settled;
      Anys.trial := true;
      go false
    | exception Solver_done ->
      Flow.own_load := false;
      if !hints_wait && !Flow.solved then begin
        hints_wait := false;
        if Flow.worth () then (Flow.all_names := true; Anys.flow_first := true)
        else if Apart.any () then raise Turned_gave_up
        else Flow.gave_up := true
      end;
      once_more ();
      go false
    (* (int literals that are floats by what is asked of their names) *)
    | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened | Int_literals.Again) as e)
      when Int_literals.again (match e with Syntax.Diag.Error (l, _) -> Some (!Syntax.Diag.file, l) | _ -> None) -> once_more (); go again
    (* (what was one name for a field and a method are two in the next) *)
    (* (a class of several bases that another module may read: Syntax.Several_bases) *)
    | exception Syntax.Several_bases.Load_again -> go again
    (* (a value of any type that make() is given in typed code) *)
    | exception Syntax.Make_forms.Load_again -> Hashtbl.reset parsed_files; once_more (); go again
    | _ when !Syntax.Own_member.found -> Check.same_name := None; go true
    | exception (Syntax.Diag.Error _ | Failure _) when !Syntax.Own_member.found -> Check.same_name := None; go true
    | exception (Module_values.Load_again | Syntax.Diag.Error _ | Failure _ | Anys.Widened) when Module_values.again () -> go true
    | exception Syntax.Diag.Error (l, m) when Module_values.refuse l m -> go true
    | exception Anys.Widened when List.fold_left (fun any (_, l, m, _) -> Module_values.refuse l m || any) false !Anys.failures -> go true
    | _ when !Typed_loops.dropped -> go again
    (* (what the load found of other names may be of a local's type that is too narrow: Types.Later_none) *)
    | _ when later_none () -> once_more (); go again
    | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when later_none () -> once_more (); go again
    | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when param_asked () -> once_more (); go false
    | _ when Late_fields.more Anys.trees ->
      (* (all of those that the program without the copies had. Not sooner: a load that ends early sees no call of a method of an object in one) *)
      if !Type_copies.on && not !late_known then (late_known := true; Option.iter (fun s -> s.s_late ()) !settled);
      once_more (); go false
    | p ->
      if Hashtbl.length Anys.some > 0 && (dynamic_copies (); let given = lists_handed_out p in Anys.close () || given) then (Anys.trial := true; go false)
      else if later_none () then (once_more (); go again)
      (* (... and the parameters with the solver's hint that a call by name reaches, which does not convert to their type. A field
         set by its name tests the value) *)
      else if (Anys.flow_postponed := List.filter (function Anys.Local _ -> true | Anys.Field x -> Hashtbl.mem Anys.remade x | _ -> false) !Anys.flow_postponed; lay_back None) then go false
      else if !Anys.trial then (Anys.trial := false; go false)
      else if !Anys.imports_asked then go false   (* (the program asks for an identity: Types.note_identity) *)
      else if Whose.disproved () then go false
      else p
    | exception Class_consts.Load_again ->
      (* (with fewer copies other functions are called: what was reached is asked again) *)
      if !Const_params.forgotten then (Const_params.forgotten := false; Anys.trial := false; last_reach := None; last_unreached := None);
      (* (what makes slice objects is reached from now on) *)
      if Class_consts.slices_asked () then (last_reach := None; last_unreached := None);
      go true
    (* (every copy with an error goes at once) *)
    | exception Anys.Widened when List.fold_left (fun any (_, l, m, _) -> (Typed_loops.refuse l && (loop_refused l m; true)) || any) false !Anys.failures -> go again
    | exception Syntax.Diag.Error (l, m) when Typed_loops.refuse l -> loop_refused l m; go again
    | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when !Typed_loops.dropped -> go again
    | exception Anys.Widened when !Anys.imports_asked && !Anys.failures = [] && Hashtbl.length Anys.added = 0 -> go false
    | exception Pools.Load_again -> forget_sources (); Hashtbl.reset kept_units; go again
    | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened) as e)
      when not !Types.typed_rules && (Hashtbl.length Types.marked_mods > 0 || Hashtbl.fold (fun p () any -> any || not (Hashtbl.mem Anys.whole p)) Anys.some false) ->
      (match e with
       | Syntax.Diag.Error (l, m) -> Anys.fail !Syntax.Diag.file l m
       | Failure m -> Anys.fail "" A.no_loc m
       | _ -> ());
      if Const_params.failures (List.map (fun (f, l, m, _) -> (f, l, m)) !Anys.failures) then begin
        Const_params.forgotten := false; last_reach := None; last_unreached := None;
        go true
      end else
      if Late_fields.rejects speaks (List.rev !Anys.failures)
         (* (an error that is about none of them would only come again: it is looked at now, and they are declared in the next load) *)
         || (Late_fields.more Anys.trees && (e = Anys.Widened || List.compare_length_with !Anys.failures 1 <> 0 || List.exists (fun f -> List.exists (fun x -> speaks x f) !Anys.failures) !Late_fields.found_now)) then begin
        once_more ();
        go false
      end else
      (* (an error before the flow of types had its turn: it has it in a load of its own, of dynamic code's trees as they are written) *)
      if Hashtbl.length Anys.some = 0 && Hashtbl.length Anys.marked > 0 && not (!Flow.solved || !Flow.open_ || !Flow.had_turn || Flow.off ()) then begin
        if !Dynamic.why then
          List.iter (fun (f, (l : A.loc), m, _) -> prerr_endline (Printf.sprintf "flow: asked in the next load, this one ended before it: %s:%d:%d: %s" f l.line (l.col + 1) m)) (List.rev !Anys.failures);
        Flow.had_turn := true; Flow.own_load := true;
        Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked;
        once_more ();
        go false
      end else
      (* (where the solver has few hints the present order goes on from here: its first load is this one) *)
      let turned = !hints_wait && !Flow.solved && begin
          hints_wait := false;
          if !Dynamic.why then
            List.iter (fun (f, (l : A.loc), m, _) -> prerr_endline (Printf.sprintf "%s:%d:%d: not an ordinary program: %s" f l.line (l.col + 1) m)) (List.rev !Anys.failures);
          Flow.worth () || begin
            if Apart.any () then raise Turned_gave_up;
            Flow.gave_up := true;
            false
          end
        end in
      if turned then begin
        Flow.all_names := true; Anys.flow_first := true;
        (* (it reads a name that is not there, which only dynamic code may) *)
        if !absent_ended then Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked;
        once_more ();
        go false
      end else
      let failures = Anys.first (List.rev !Anys.failures) in
      if List.fold_left (fun any f -> drop_hint f || any) false failures then go false else begin
      if !Dynamic.why then
        List.iter (fun (f, (l : A.loc), m, _) -> prerr_endline (Printf.sprintf "%d %s:%d:%d: Anys, for: %s" !runs f l.line (l.col + 1) m)) failures;
      (* (all of them at once: an Any of one reaches the others) *)
      let ordinary = Hashtbl.length Anys.marked > 0 in
      Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked;
      let widened = Hashtbl.length Anys.added > 0 || Hashtbl.length Anys.std_added > 0 || !Anys.imports_asked in
      let widened = List.fold_left (fun any f -> Anys.widen f || any) widened failures in
      if Hashtbl.length Anys.std_added > 0 then (once_more (); go false) else begin
      if e = Anys.Widened then (dynamic_copies (); ignore (Anys.close ()));
      (* (what fails is of an ordinary module, or known no better) *)
      if not (ordinary || widened) || !runs > 200 then ignore (Anys.all_of_them "(no name to add)");
      (* (the order with the solver first is given up for that: now, and not after the loads that it still takes) *)
      if !Flow.all_names && Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false then raise Turned_gave_up;
      Anys.trial := Hashtbl.length Anys.some > Hashtbl.length Anys.whole;
      ignore (lay_back None);
      go false
      end
      end
    (* (with every name an Any, a hint that cannot be made is left: without it types are looked for again) *)
    | exception (Syntax.Diag.Error (l, m) as e) when not !Types.typed_rules && Hashtbl.length Anys.whole > 0 ->
      let f = (!Syntax.Diag.file, l, m, None) in
      if drop_hint f || (!Dropped_hints.any_lists && not !Dropped_hints.keep_lists && Dropped_hints.drop_at ~any:true !Syntax.Diag.file l m) then begin
        let paths = Hashtbl.fold (fun p () acc -> p :: acc) Anys.whole [] in
        Anys.reset_names ();
        List.iter (fun p -> if not (Stdmods.in_dir p) then Hashtbl.replace Anys.some p ()) paths;
        go false
      end else raise e in
  (* the functions without hints that nothing calls (D7) *)
  let never_called () =
    let file = !Syntax.Diag.file in
    List.iter (fun (display, loc, name) ->
        Syntax.Diag.file := display;
        Syntax.Diag.warn Syntax.Diag.Never_called loc ~hint:"add hints to its parameters, or call it"
          "nothing in the program calls %s, so its types are not inferred and it is not compiled" name) !Infer.notes;
    Infer.notes := [];
    Syntax.Diag.file := file in
  let finish ?(kept = true) p =
    if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None then prerr_endline (Printf.sprintf "loads: %d, names that are Anys: %d, Anys read as proved: %d" !Flow.every_load (Hashtbl.length Anys.names) !Types.converted);
    never_called ();
    let left_out = List.map (fun (display, loc, name) -> (display, loc, name, false)) !Infer.dynamic_notes @ (match !unreached_now with
        | None -> []
        | Some found -> List.concat_map (fun (m : module_) ->
            match Hashtbl.find_opt Log_calls.places m.mod_name, Hashtbl.find_opt mod_files m.mod_name with
            | Some (_, _, path), Some display when Project.own_module path ->
              List.map (fun (loc, name) -> (display, loc, name, true)) (Unreached.left_out found path (Syntax.Mangle.module_ (Syntax.Parse.module_ m.source)))
            | _ -> []) p.modules) in
    let of_hints tag = List.mem tag Syntax.Plain_hints.of_hints in
    let look () = let reported = Untyped.warn ~left_out p in Hint_conflicts.check p; Unchecked.warn ~reported p in
    if !Syntax.Plain_hints.looking then begin
      look ();
      (* (one that was loaded before has had its say: load_as_hinted) *)
      if not !Syntax.Diag.said then Syntax.Plain_hints.found := Some (List.filter (fun (w : Syntax.Diag.warning) -> of_hints w.wtag) !Syntax.Diag.warnings,
                                        List.filter (fun (_, (i : Syntax.Diag.ignore_)) -> of_hints i.itag) (judged_ignores p))
    end else begin
      let judged = match !Syntax.Plain_hints.found with
        | Some (ws, ignores) when !Syntax.Plain_hints.on ->
          Hint_conflicts.check p;
          Syntax.Diag.warnings := ws @ !Syntax.Diag.warnings;
          ignores @ List.filter (fun (_, (i : Syntax.Diag.ignore_)) -> not (of_hints i.itag)) (judged_ignores p)
        | _ -> look (); judged_ignores p in
      Wider_hints.told := true;
      Syntax.Diag.flush_warnings ~judged ~default:source ();
      Wider_hints.told := false   (* (a try that passed may be given up for another: together) *)
    end;
    if kept && Hashtbl.length Types.dynamic_mods > 0 then !lend p;
    if Lazy.force Syntax.Check_counts.enabled then Syntax.Check_counts.report ();
    p in
  (* (one name for a field and a method stays an error with every name an Any, which may fail for that sooner) *)
  let fail e = match !Check.same_name with
    | Some (file, loc, msg) -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (loc, msg))
    | None -> raise e in
  (* The names that are Anys now and for which the flow of types has one type are tried without their Any, in
     loads of their own: one that passes with nothing new in the set keeps them typed. A name that an error of such
     a load is about is an Any again in the next; an error about none of them makes all of them Anys again, as
     they were (Flow; docs/design/flow-types.md, 4). *)
  (* (in the turned order the load before the tries had the solver's hints) *)
  let as_it_was () =
    fell_back := true;
    if not (Flow.first ()) || Flow.off () then go false
    else (Flow.all_names := true; Anys.flow_first := true;
          Fun.protect ~finally:(fun () -> Flow.all_names := false; Anys.flow_first := false) (fun () -> go false)) in
  let whole_any () = Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false in
  let rec typed_more tries p =
    (* (not after so many loads: few names are left that it could type) *)
    let tried = if tries > Flow.rounds || !runs > 30 then [] else Hashtbl.fold (fun k () acc -> if Hashtbl.mem Flow.live k || Flow.candidate k then k :: acc else acc)
          (let t = Hashtbl.copy Anys.names in Hashtbl.iter (fun k () -> Hashtbl.replace t k ()) Flow.live; t) [] in
    let tried = if tries > Flow.rounds || !runs > 30 then tried else tried @ List.filter (fun k -> not (List.mem k tried)) (Flow.tuple_fields ()) in
    let tried = List.filter (fun k -> not (Hashtbl.mem Flow.support k) || Hashtbl.mem Flow.live k) tried in
    let tried = List.filter (fun k -> not (Hashtbl.mem Flow.rejected k)) tried in
    (* (with them, the parameters of the classes' __init__ that have no hint: Flow.supporting) *)
    let tried = if List.for_all (Hashtbl.mem Flow.support) tried then [] else begin
        let more = List.filter (fun k -> not (List.mem k tried)) (Flow.supporting ()) in
        List.iter (fun k -> Hashtbl.replace Flow.support k ()) more;
        tried @ more
      end in
    Hashtbl.reset Flow.live;
    if !Dynamic.why && tries = 0 then
      prerr_endline ("flow: no type for: " ^ String.concat ", " (Hashtbl.fold (fun k () acc -> if List.mem k tried then acc else Anys.text k :: acc) Anys.names []));
    (* (none is left: the load that counts is the one before the tries, done again) *)
    if tried = [] then (if tries = 0 then p else as_it_was ())
    else begin
      let stats = Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None in
      List.iter (fun k -> Hashtbl.replace Flow.live k (); Hashtbl.remove Anys.names k) tried;
      let back ks = List.iter (fun k ->
          if not (Hashtbl.mem Flow.support k) then Hashtbl.replace Anys.names k ();
          Hashtbl.replace Flow.rejected k (); Hashtbl.remove Flow.live k) ks in
      Infer.notes := []; Infer.dynamic_notes := []; Anys.failures := []; Anys.start_round (); Anys.imports_asked := false;
      Anys.flow_blamed := []; Anys.flow_failed := false; Typed_loops.dropped := false;
      Anys.upgrading := true; incr Flow.loads;
      let rec load again n =
        match load_program_once ~first:false ~again ~project source with
        | p ->
          if Hashtbl.length Anys.some > 0 then (dynamic_copies (); ignore (Anys.close ()));
          if later_none () && n < 12 then load false (n + 1) else
          if !Typed_loops.dropped || !Anys.flow_failed || !Anys.flow_blamed <> [] then None
          (* (the program asks for an identity, a proof of who has an attribute fell: the same load again, as go has it) *)
          else if n < 4 && (!Anys.imports_asked || Whose.disproved ()) then (Anys.imports_asked := false; load false (n + 1))
          else if !Anys.imports_asked || Whose.disproved () then None
          else Some p
        | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when n < 12 && later_none () ->
          Anys.failures := []; Anys.flow_blamed := []; Anys.flow_failed := false;
          load false (n + 1)
        (* (a class that a hint names is imported for the types alone, and a class's constant is moved: the same load again) *)
        | exception Anys.Widened when n < 4 && !Anys.imports_asked && !Anys.failures = [] && not !Anys.flow_failed && !Anys.flow_blamed = [] ->
          Anys.imports_asked := false; load false (n + 1)
        | exception Class_consts.Load_again when n < 4 ->
          if !Const_params.forgotten || Class_consts.slices_asked () then (Const_params.forgotten := false; last_reach := None; last_unreached := None);
          load true (n + 1)
        | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened | Class_consts.Load_again | Pools.Load_again | Anys.Another_form | Not_found | Invalid_argument _) as e) ->
          if !Dynamic.why then prerr_endline ("flow: the try ended with: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | e -> Printexc.to_string e));
          (match e with Syntax.Diag.Error (l, m) -> Anys.fail !Syntax.Diag.file l m | _ -> ());
          (* (an error in a copy of a function for a constant is the copy's: loaded again without it) *)
          if n < 4 && Const_params.failures (List.map (fun (f, l, m, _) -> (f, l, m)) !Anys.failures) then begin
            Const_params.forgotten := false; last_reach := None; last_unreached := None;
            Anys.failures := []; Anys.flow_blamed := []; Anys.flow_failed := false;
            load true (n + 1)
          end
          else None in
      let result = load false 0 in
      Anys.upgrading := false;
      match result with
      (* (a name that is typed now and only ever made an Any of: it was better off as one) *)
      | Some p when Flow.only_boxed p tried <> [] && tries < Flow.rounds ->
        let boxed = Flow.only_boxed p tried in
        if !Dynamic.why then prerr_endline ("flow: only used as Anys, so Anys again: " ^ String.concat ", " (List.map Anys.text boxed));
        back boxed;
        typed_more (tries + 1) p
      | Some p ->
        if stats then prerr_endline (Printf.sprintf "flow: %d names are typed that were Anys, %d stay Anys, in %d loads more; the solver took %.3f s"
                                       (List.length (List.filter (fun k -> not (Hashtbl.mem Flow.support k)) tried))
                                       (Hashtbl.fold (fun k () n -> if Hashtbl.mem Flow.support k then n else n + 1) Flow.rejected 0) !Flow.loads !Flow.seconds);
        p
      | None ->
        let blamed = List.sort_uniq compare (List.filter (Hashtbl.mem Flow.live) (!Anys.flow_blamed @ List.concat_map (fun f -> !Anys.flow_blame (Anys.involved f)) !Anys.failures)) in
        if !Dynamic.why then
          List.iter (fun ((f, (l : A.loc), m, _) as failure) ->
              prerr_endline (Printf.sprintf "flow: %s:%d:%d: not taken: %s (for: %s)" f l.line (l.col + 1) m
                               (String.concat ", " (List.map Anys.text (!Anys.flow_blame (Anys.involved failure))))))
            (List.rev !Anys.failures);
        (* (an error that is about none of them: those of one kind go back, the likeliest first) *)
        let blamed = if blamed <> [] && not !Anys.flow_failed then blamed else begin
            let rest = List.filter (fun k -> not (List.mem k blamed)) tried in
            let first = List.fold_left (fun r k -> min r (Flow.rank k)) max_int rest in
            blamed @ List.filter (fun k -> Flow.rank k = first) rest
          end in
        if !Dynamic.why then prerr_endline ("flow: Anys again: " ^ String.concat ", " (List.map Anys.text blamed));
        back blamed;
        if List.length blamed = List.length tried then begin
          (* (as it was: the load that counts is the one before the tries) *)
          if stats then prerr_endline (Printf.sprintf "flow: none of %d names is typed, in %d loads more" (Hashtbl.length Flow.rejected) (!Flow.loads + 1));
          as_it_was ()
        end
        else typed_more (tries + 1) p
    end in
  let typed_more p =
    if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None then
      prerr_endline (Printf.sprintf "flow: solved %b, %d names are Anys, %d modules with every name an Any" !Flow.solved (Hashtbl.length Anys.names) (Hashtbl.length Anys.whole));
    if !Flow.solved && (Hashtbl.length Anys.names > 0 || not !turned_order && Flow.tuple_fields () <> []) then typed_more 0 p else p in
  let typed_more p =
    if not !Flow.all_names then typed_more p
    else begin
      if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None then
        prerr_endline (Printf.sprintf "flow first: solved %b, %d names have the solver's hint, %d lost it, %d names are Anys, %d loads; the solver took %.3f s"
                         !Flow.solved (Hashtbl.length Flow.live) !laid_back (Hashtbl.length Anys.names) !runs !Flow.seconds);
      Flow.all_names := false; Anys.flow_first := false;
      turned_order := not !Flow.gave_up;
      (* (it ended with every name of a module an Any, which the present order may do better than: that order, from
         the start. The solver's sets stay) *)
      if Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false && !Flow.solved then raise Turned_gave_up
      else
      (* (the names that an Any reached, and are Anys now: tried without it, as in the present order) *)
      if !Flow.solved && Hashtbl.fold (fun k () any -> any || Flow.candidate k) Anys.names false
         && not (match !settled with Some s -> !Type_copies.on && s.s_fell_back | None -> false) then typed_more p else p
    end in
  (* (from the start, in the order that a program is first loaded in) *)
  let together () =
    let place = match !Apart.failed with
      | Some p when Hashtbl.mem Apart.calls p && not (Hashtbl.mem Apart.refused p) && Hashtbl.length Apart.refused < Apart.retries -> Some p
      | _ -> None in
    Apart.failed := None;
    if !Dynamic.why then prerr_endline (match place with
        | Some (f, l) -> Printf.sprintf "apart: %s:%d:%d: the object's type is not known here, its classes stay as they are" f l.line (l.col + 1)
        | None -> "apart: given up, the program does not pass so or an object's type is not known where its index is");
    let loads = !Flow.every_load and was = !Flow.gave_up in
    next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
    (match place with Some p -> Hashtbl.replace Apart.refused p () | None -> Apart.barred := true);
    Flow.gave_up := false;
    Fun.protect ~finally:(fun () -> (match place with Some p -> Hashtbl.remove Apart.refused p | None -> Apart.barred := false); Flow.gave_up := was) (fun () -> extra_loads := loads; load_program ~project source) in
  let present_order () =
    if Class_copies.any () then begin
      if !Dynamic.why then prerr_endline "class copies: given up, the program does not pass so";
      let loads = !Flow.every_load and was = !Flow.gave_up in
      next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
      Class_copies.reset (); Class_copies.barred := true; Flow.gave_up := false;
      Fun.protect ~finally:(fun () -> Class_copies.barred := false; Flow.gave_up := was) (fun () -> extra_loads := loads; load_program ~project source)
    end else
    if Apart.any () then together () else begin
    if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None || !Dynamic.why then prerr_endline "flow first: given up, the present order instead";
    let loads = !Flow.every_load in
    Flow.gave_up := true;
    next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
    Fun.protect ~finally:(fun () -> Flow.gave_up := false) (fun () -> extra_loads := loads; load_program ~project source) end in
  (* (from the start, with the copies of functions for the types that calls pass: Type_copies. A program that does not pass so, or
     only with more Anys, is loaded without them. Not one that passed as an ordinary program, which is the same
     without the marker) *)
  let finish p =
    if !Type_copies.on then (if whole_any () || Type_copies.worse () then raise Type_copies.Gave_up else finish p)
    else if !hints_wait || Type_copies.off () || !Types.typed_rules || whole_any () || not (!more_copies ()) then finish p
    else begin
      let was = !Flow.gave_up in
      let again flag =
        let loads = !Flow.every_load in
        next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
        Flow.gave_up := false; flag := true;
        Fun.protect ~finally:(fun () -> flag := false; Const_params.keep := false; Flow.gave_up := was) (fun () -> extra_loads := loads; load_program ~project source) in
      Type_copies.note_anys ();
      if !turned_order && !runs >= many_loads then note_settled ~fell_back:!fell_back;
      (* (what is told is of the program as it is written) *)
      ignore (finish ~kept:false p);
      Const_params.keep := true;
      Syntax.Diag.already_said (fun () ->
          let with_copies () = try again Type_copies.on with
            | (Syntax.Diag.Error _ | Failure _ | Type_copies.Gave_up | Not_found | Invalid_argument _) when Option.is_some !settled ->
              if !Dynamic.why then prerr_endline "copies for types: looked for anew";
              settled := None; Const_params.keep := true; again Type_copies.on in
          try with_copies () with Syntax.Diag.Error _ | Failure _ | Type_copies.Gave_up | Not_found | Invalid_argument _ as e ->
            if !Dynamic.why then prerr_endline ("copies for types: given up, for: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%d: %s" l.line m | e -> Printexc.to_string e));
            again Type_copies.barred)
    end in
  match go false with
  | exception Class_consts.Together -> together ()
  | p ->
    (* (every name of a module may be an Any only after the last tries, too) *)
    let turned = !Flow.all_names in
    (match typed_more p with
     | _ when turned && Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false -> present_order ()
     | p -> finish p
     | exception Class_consts.Together -> together ()
     | exception Turned_gave_up -> present_order ())
  | exception Turned_gave_up -> present_order ()
  (* (a program is refused for what the present order says of it) *)
  | exception (Syntax.Diag.Error _ | Failure _) when !Flow.all_names -> present_order ()
  | exception ((Syntax.Diag.Error _ | Failure _) as e) when !Types.typed_takes && not !Syntax.Plain_hints.on ->
    (* (what compiles without the marker compiles with it) *)
    let file = !Syntax.Diag.file in
    Anys.reset (); Dropped_hints.reset (); Wider_hints.reset (); Wider_hints.level := Off;
    Types.typed_rules := true;
    next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
    (match go false with
     | p -> finish p
     | exception _ -> Syntax.Diag.file := file; fail e)
  | exception e when !Type_copies.on -> raise e
  | exception e -> Syntax.Diag.warn_before_error ~default:source never_called; fail e

(* Fields and results an Any reaches whose value would be copied to become one, or cannot: Anys *)
and dynamic_copies () =
  (* (a run that failed may not know a type yet) *)
  (* (a tuple would be another object each time) *)
  let tuple = function Hir.TTuple _ | TTupleOf _ | TOptional (TTuple _ | TTupleOf _) -> true | _ -> false in
  let hidden t = not (Implicit.mentions_placeholder t) && (Types.copied t || tuple t || Types.unboxable t <> None) in
  let path_of cmod = Hashtbl.fold (fun _ (u : unit_) p -> if u.cname = cmod then u.path else p) !all_units "" in
  List.iter (fun (c : cls) ->
      (* (a module with every name an Any, as the standard library's dynamic code is, has nothing more to give up) *)
      if Hashtbl.mem Types.mixed_mods c.cmod && not (Hashtbl.mem Anys.whole (path_of c.cmod)) then begin
        (* (by a name that is computed) *)
        let by r = Anys.reached_of r (path_of c.cmod) c.cname in
        let set_by_any = List.filter (fun origin -> Anys.reaches_by ~origin Anys.Any_set (path_of c.cmod) c.cname) (Anys.from Anys.Any_set) in
        let known origin = Flow.names_known ~origin (path_of c.cmod) c.cname in
        let set_any n = List.exists (fun origin -> not (known origin) || !Dynamic.stores_so ~cname:(Syntax.Nested.own_name c.cname) n) set_by_any in
        let read_any = by Anys.Any_read in
        let reached n = by (Anys.Called n) || by (Anys.Read n) in
        let stored_by_std n = List.exists (fun o -> o <> "" && Anys.reaches_by ~origin:o (Anys.Set n) (path_of c.cmod) c.cname) (Anys.from (Anys.Set n)) in
        (* (copy.deepcopy stores lists and dicts of its own making into the copy: a typed list made of one would refuse a change) *)
        let deep_copied = !Anys.reaches ~origin:Flow.deep_copied ~computed:None (path_of c.cmod) c.cname in
        (* (a field with a hint keeps its type: a list goes by reference) *)
        List.iter (fun (f : field) -> if not (Types.hinted_field c f) && (set_any f.fname && not (List.for_all known set_by_any && Flow.holds_only (path_of c.cmod) c.cname f.fname f.fty) || stored_by_std f.fname || hidden f.fty && (read_any || deep_copied || reached f.fname)) then
                      begin
                        (* (and `o.t is o.t`, where the program asks, would say False: its hint goes too) *)
                        if tuple f.fty then (if !Types.identity_asked then Hashtbl.replace Anys.remade f.fname () else Types.tuples_made := true);
                        Anys.reach ~by:"" (Anys.Set f.fname)
                      end) c.fields;
        List.iter (fun (m : meth) -> if hidden m.msig.ret && (read_any || reached m.mname) then
                      Anys.reach ~by:"" (Anys.Result_of m.mname)) c.methods
      end) !all_classes

(* In a program that loads modules: the fields without a hint that hold typed lists, of objects that a loaded module may come to have, which it may give
   a list of its own (`b.xs = xs`), or put one into the dict there; and the methods that it may call with one. Anys (Dropped_hints, "the lists of a
   program that loads modules") *)
and lists_handed_out (p : program) =
  let added = ref false in
  let reach r = Dropped_hints.lists_dropped := true; Anys.reach r in
  if !loads && !loaded = None && not !Dropped_hints.keep_lists then begin
    let own c = Hashtbl.mem Types.mixed_mods c.cmod in
    let given = exported_types () in
    (* (what it imports: a variable that it sets, a function that it calls) *)
    let imported (e : export) =
      if e.shown then List.iter (fun (_, (t : export_target), _) -> match t with
          | Defined (m, x) when Hashtbl.mem Types.mixed_mods m -> (
            match Option.bind (Hashtbl.find_opt Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x), Hashtbl.find_opt Log_calls.places m with
            | Some (Context.GVar v), Some (_, _, path) when not (Types.hinted_var v) && Dropped_hints.holds_list v.vty ->
              Dropped_hints.lists_dropped := true;
              if Anys.add [ Anys.Global (path, x) ] then added := true
            | Some (GFunc f), _ when List.exists (fun (p : param) -> Dropped_hints.holds_list p.pty) f.fsig.params -> reach (Anys.Value f.name)
            | _ -> ())
          | _ -> ()) e.binds in
    if Hashtbl.length Types.mixed_mods > 0 then begin
      List.iter imported !exports;
      List.iter (fun (c : cls) ->
          if own c then begin
            List.iter (fun (f : field) -> if not (Types.hinted_field c f) && Dropped_hints.holds_list f.fty then reach (Anys.Set f.fname)) c.fields;
            List.iter (fun (m : meth) ->
                if List.exists (fun (p : param) -> Dropped_hints.holds_list p.pty) m.msig.params then reach (Anys.Called m.mname)) c.methods
          end) (Dropped_hints.handed_out ~given p)
    end
  end;
  !added

and load_program_once ~first ~again ~project source : program =
  incr Syntax.Check_counts.loads;
  Passes.given := None;   (* (an earlier load's program is not the one that an error of this is about) *)
  Dynamic.forget_stored (); Whose.reset ();
  Bare_hints.reset (); Hashtbl.reset Types.dynamic_mods; Hashtbl.reset Types.dialects; Hashtbl.reset Types.opened; Hashtbl.reset Types.mixed_mods; Hashtbl.reset Anys.trees; Hashtbl.reset Types.marked_mods; Hashtbl.reset Types.hinted_mods; Hashtbl.reset Anys.marked; Hashtbl.reset Types.inferred_anns;
  Class_consts.reset ~again ~first; Dynamic.hooks_found := false;
  Def_defaults.reset ~again ~standard:(fun file -> not first && Stdmods.in_dir file);
  Hashtbl.reset mod_files;
  Log_calls.reset ();
  Syntax.Own_member.found := false;
  Syntax.Several_bases.found := false;
  Syntax.Place.project_dir := Option.map Filename.dirname project.pfile;
  through_object := [];
  closing := []; loading_types := [];
  cycle_rejected := None;
  Guards.reset ();
  Hashtbl.reset fn_copies;
  Hashtbl.reset mod_private;
  Hashtbl.reset rebound_vars;
  Hashtbl.reset mod_pynames;
  Hashtbl.reset W.top_uses; Hashtbl.reset version_of;
  Hashtbl.reset nt_order_used;
  Hashtbl.reset protocol_tvars;
  reset_generic_tables ();
  Hashtbl.reset pattern_fields;
  Hashtbl.reset Context.erased;
  Hashtbl.reset Context.mod_inits;
  W.var_cache := [];
  Hashtbl.reset Context.overloads;
  Hashtbl.reset Context.pctx.module_globals;
  Hashtbl.reset Stubs.cache;
  Enum_twins.reset ();
  (* snakehead.ffi's build files, read once for the program; each set_source library key
     resolved for the build's target (a WebAssembly build takes only web= entries) *)
  Ffi.reset ();
  Ffi.std_build_file := Stdmods.build_file;
  Ffi.of_std := (fun () -> !std_importer || Stdmods.in_std_module ());
  Stdmods.files_allowed := Project.has_files project;
  List.iter (fun f ->
      let m = Ffi.read_build_file f in
      if Ffi.is_module m.mname then failwith (Printf.sprintf "snakehead.toml: two build files generate the module %s" m.mname);
      Hashtbl.replace Ffi.modules m.mname m) project.cffi_modules;
  Ffi.library_of := (fun key ->
      let system = if !Ffi.web then "web" else Project.ffi_system () in
      let entry = if !Ffi.web then
          Option.map (fun _ -> List.assoc_opt "web" (fst (List.assoc key project.ffi_libraries))) (List.assoc_opt key project.ffi_libraries)
        else Project.ffi_library_for project ~system key in
      Option.map (Option.map (fun path -> { Ffi.key; path; beside = Ffi.is_file path })) entry);
  all_classes := [];
  attr_checks := [];
  Check.reflect_checks := [];
  H1.Walk.var_cache := [];
  program_reflects := false; Effects.runtime_text := [];
  ne_defaults := [];
  Type_args.reset (); Numeric_args.reset (); Decl.protocol_calls := []; Eq_object.reset (); Closed_world.reset ();
  let path, root_dir, pyname, package, prog_name, rel = root_of source in
  Hashtbl.reset found_in;
  let st = { root_dir; root_py = pyname; dirs = search_dirs ~project source; stubs = project.stubs; dialects = project.dialects; units = Hashtbl.create 8;
             order = []; stack = []; hoisted = []; provisional = Hashtbl.create 8; incomplete = Hashtbl.create 8; strict = false } in
  all_units := st.units;
  let cname = if package = None then top_level (module_name source) else cpp_module_name pyname in
  let root = new_unit ~pyname ~cname ~path ~display:path ~rel ~package (A.{ body = [] }) in
  (* parsing every module and resolving the imports (snakehead build --timings: "parse") *)
  Syntax.Timing.phase "parse" (fun () -> load st root; settle st);
  !on_loaded ();
  (* (before anything is told of the names whose value is not there yet) *)
  if !Syntax.Several_bases.found && Hashtbl.fold (fun _ (u : unit_) n -> if Stdmods.in_dir u.path then n else n + 1) st.units 0 > 1 then raise Syntax.Several_bases.Load_again;
  if Module_values.again () then raise Module_values.Load_again;
  (* a program that imports threading (T7): how its units are lowered and built *)
  Syntax.Threads.on := !Syntax.Threads.always || Hashtbl.mem st.units "threading";
  Syntax.Threads.alone := false;
  inner_overridden st;
  bare_bases st;
  if !Syntax.Threads.on then Hashtbl.iter (fun _ (u : unit_) -> u.ast <- Syntax.Memo.for_threads u.ast) st.units;
  (* a class attribute some module assigns: a variable where the class is (Class_consts) *)
  if Class_consts.found_assigned () || (!Syntax.Docs.asked && not !Syntax.Docs.asked_at_load) then raise Class_consts.Load_again;
  let path_of m = Option.map (fun (v : unit_) -> v.path) (Hashtbl.find_opt st.units m) in
  Hashtbl.reset Anys.bound;
  List.iter (fun (u : unit_) ->
      if Hashtbl.mem Anys.trees u.path then begin
        Hashtbl.iter (fun n (t, _) -> match t with
            | Def (m, x) -> Option.iter (fun p -> Hashtbl.replace Anys.bound (u.path, n) (Anys.Name_of (p, x))) (path_of m)
            | Mod m -> Option.iter (fun p -> Hashtbl.replace Anys.bound (u.path, n) (Anys.Module p)) (path_of m)) u.names;
        Hashtbl.iter (fun n m -> Option.iter (fun p -> Hashtbl.replace Anys.bound (u.path, n) (Anys.Module p)) (path_of m)) u.aliases
      end) st.order;
  numbers_first st;
  let cycles = cycles st.order in
  (* a package's name and its submodule's would be one C++ namespace *)
  List.iter (fun (u : unit_) ->
      match String.rindex_opt u.pyname '.' with
      | Some k -> (
        let parent = String.sub u.pyname 0 k and last = String.sub u.pyname (k + 1) (String.length u.pyname - k - 1) in
        match Hashtbl.find_opt st.units parent with
        | Some p when Hashtbl.mem p.defs last ->
          Syntax.Diag.file := p.display;
          error (Hashtbl.find p.defs last).sloc
            "%s defines %s, which is also its submodule %s: they would be one C++ namespace (rename one)" parent last u.pyname
        | _ -> ())
      | None -> ()) st.order;
  (* the names each module's imports bind to other modules' variables, the imported modules
     first (a Final of such a name is a variable, and so is a Final naming that one) *)
  List.iter (fun (u : unit_) ->
      Hashtbl.iter (fun k (t, _) ->
          match t with
          | Def (m, x) -> (
            let v = Hashtbl.find st.units m in
            match Hashtbl.find_opt v.defs x with
            | Some d when W.with_module_body ~foreign:v.foreign v.ast.body (fun () -> W.is_module_var d || W.is_module_statement ~first:false d) ->
              Hashtbl.replace u.foreign k ()
            | _ -> ())
          | Mod _ -> ()) u.names) st.order;
  check_register project.register st root;
  drop_tables ~project st;
  let typed_functions = Hashtbl.length Syntax.Twins.wanted in
  let reached = match if !reach_of = typed_functions then !last_reach else None with
    | Some names when !Anys.trial -> fun (u : unit_) -> Option.value (Hashtbl.find_opt names u.pyname) ~default:[]
    | _ ->
      let reached = reach ~register:project.register st root in
      let names = Hashtbl.create 8 in
      List.iter (fun (u : unit_) -> Hashtbl.replace names u.pyname (reached u)) st.order;
      last_reach := (if !Anys.trial then Some names else None); reach_of := typed_functions;
      reached in
  let imports_of (u : unit_) = Hashtbl.fold (fun n (t, _) acc -> match t with Def (m, x) -> (n, (m, x)) :: acc | Mod _ -> acc) u.names [] in
  let flow_units (tree : unit_ -> A.module_) =
    List.map (fun (u : unit_) -> { Flow.cname = u.cname; py = u.pyname; path = u.path; display = u.display; ast = tree u; imports = imports_of u;
                                   reachable = reached u; deps = u.deps; root = u == root; std = Stdmods.in_dir u.path || (Enum_twins.is_twin u.pyname && Stdmods.is_std_module (Enum_twins.python_name u.pyname)) }) st.order in
  Flow.loaded := lazy (flow_units (fun u -> u.ast));
  unreached_now := None;
  if constants_passed ~project st then raise Class_consts.Load_again;
  let copied = Hashtbl.length Const_params.copies > 0 in   (* (a function whose calls all call copies of it is no longer called) *)
  let looked_for (u : unit_) = (not !Flow.own_load && Hashtbl.mem Types.mixed_mods u.cname) || (copied && Hashtbl.mem Types.marked_mods u.cname) in
  if List.exists looked_for st.order then begin
    let found = match !last_unreached with
      | Some found when !Anys.trial -> found
      | _ -> unreached_functions ~project ~looked_for st root reached in
    last_unreached := (if !Anys.trial then Some found else None);
    unreached_now := Some found;
    let without = Unreached.without found in
    List.iter (fun (u : unit_) -> if looked_for u then u.ast <- without u.path u.ast) st.order;
    Anys.map_trees without
    ;
    replace_methods ~project st
  end;
  List.iter (fun (u : unit_) ->
      Hashtbl.replace mod_files u.cname u.display;
      Hashtbl.replace Log_calls.places u.cname (u.pyname, u.rel, u.path);
      if u != root && u.pyname <> !main_module then Hashtbl.replace mod_pynames u.cname (Enum_twins.python_name (Syntax.Twins.python_name u.pyname))) st.order;
  let cname_of py = (Hashtbl.find st.units py).cname in
  loads := List.exists (fun (u : unit_) ->
      List.exists (fun (m, name) -> u.pyname = m && List.mem name (reached u)) [ ("importlib", "_import_module"); ("importlib", "_provide"); ("_snakehead_path", "_search_path") ]) st.order;
  Hashtbl.reset Early_reads.open_to_loaded;
  (let rec reach (u : unit_) =
     if not (Hashtbl.mem Early_reads.open_to_loaded u.cname) then begin
       Hashtbl.replace Early_reads.open_to_loaded u.cname ();
       List.iter (fun m -> Option.iter reach (Hashtbl.find_opt st.units m)) u.deps
     end in
   if !loads then List.iter (fun (u : unit_) -> if not (Stdmods.in_dir u.path) && registered project.register u then reach u) st.order);
  shares := List.filter (fun m -> Given_std.has m && not (List.mem m Syntax.Loaded.compiled) && not (List.mem m project.Project.refuse))
      (Given_std.with_kin (List.concat_map (fun (u : unit_) -> if Stdmods.in_dir u.path || made u then [] else u.deps) st.order));
  exports := List.filter_map (fun (u : unit_) ->
      if Stdmods.in_dir u.path || (!loaded <> None && not (in_loaded u.path)) then None
      else
        let shown = in_loaded u.path || registered project.register u in
        let plain n = not (String.exists (fun c -> c = '.' || c = '$') n || String.starts_with ~prefix:"_snk_" n || String.starts_with ~prefix:"_dyncls_" n)
                      && not (!Syntax.Loaded.native && W.is_private n && not (Syntax.Loaded.kept n)) in
        let own = Hashtbl.fold (fun n (d : A.stmt) acc -> if plain n && (in_loaded u.path || not (is_private_in u n)) then (n, Defined (u.cname, n), d.sloc.line) :: acc else acc) u.defs [] in
        let own = if !Context.test_names = None then own
          else Hashtbl.fold (fun n (d : A.stmt) acc -> if plain n && is_private_in u n then (n, Unnamed, d.sloc.line) :: acc else acc) u.defs own in
        let bound = Hashtbl.fold (fun n (t, (l : A.loc)) acc ->
            if not (plain n) || List.exists (fun (k, _, _) -> k = n) own then acc
            else match t with
              | Def (m, x) -> (n, Defined ((Hashtbl.find st.units m).cname, x), l.line) :: acc
              | Mod m -> (n, Module m, l.line) :: acc) u.names [] in
        (* (CPython's module has every name that its top binds, whatever it stands for) *)
        let rest =
          if !Context.test_names = None || !loaded <> None then [] else
            let there = own @ bound and out = ref [] in
            let add n (l : A.loc) = if plain n && not (List.exists (fun (k, _, _) -> k = n) there || List.exists (fun (k, _, _) -> k = n) !out) then out := (n, Unseen, l.line) :: !out in
            let rec target (e : A.expr) = match e.desc with
              | A.Name n -> add n e.loc
              | A.Tuple es | A.List es -> List.iter target es
              | A.Starred e -> target e
              | _ -> () in
            let rec stmt (s : A.stmt) =
              (match s.s with
               | A.Import l -> List.iter (fun (a : A.alias) -> add (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) s.sloc) l
               | A.ImportFrom (m, l, _) -> if m <> Some "__future__" then List.iter (fun (a : A.alias) -> if a.aname <> "*" then add (Option.value a.asname ~default:a.aname) s.sloc) l
                 else List.iter (fun (a : A.alias) -> add a.aname s.sloc) l
               | A.FunctionDef f -> add f.fname s.sloc
               | A.ClassDef c -> add c.cname s.sloc
               | A.Assign (ts, _) -> List.iter target ts
               | A.AnnAssign (t, _, Some _, _) | A.For (t, _, _, _) -> target t
               | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
               | _ -> ());
              match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks s) in
            List.iter stmt u.parsed.body;
            !out in
        let bound = bound @ rest in
        Some { of_module = (if u == root && !loaded = None then "__main__" else u.pyname); in_cpp = u.cname; shown; binds = if shown then List.sort compare (own @ bound) else [] }) st.order;
  (* type inference fills the hints the program leaves out (Infer); the checker then checks the
     filled trees as if the hints were written *)
  Implicit.join_any := Hashtbl.length Types.mixed_mods > 0;
  let snapshot = ref (!next_id, !next_site, Context.pctx.var_count, Context.pctx.generic_count) in
  let fresh = ref true in
  let reset_check () =
    (* each run of the checker starts from the state a first run starts from *)
    if not !fresh then begin
      let id, site, vars, gens = !snapshot in
      next_id := id; next_site := site; Context.pctx.var_count <- vars; Context.pctx.generic_count <- gens;
      reset_by_id (); Effects.runtime_text := [];
      Context.pctx.instances <- []; Hashtbl.reset Types.instance_table; Hashtbl.reset Types.read_only; Hashtbl.reset Syntax.Typing_forms.declared_twice; Hashtbl.reset Context.pctx.module_globals;
      Hashtbl.reset mod_private; Hashtbl.reset nt_order_used; Hashtbl.reset protocol_tvars; Hashtbl.reset pattern_fields; Hashtbl.reset Context.erased; Hashtbl.reset Context.mod_inits;
      Hashtbl.reset Context.overloads; Hashtbl.reset Stubs.cache; Hir.bridges := [];
      Context.match_narrowing := []; Narrow.always_so := []; reset_generic_tables (); Decl.dc_unsafe_hash := []; Decl.dc_kw_only := []; Decl.dc_no_match_args := [];
      Hashtbl.reset Decl.final_methods; Hashtbl.reset Decl.override_methods; Hashtbl.reset Decl.final_classes;
      all_classes := []; ne_defaults := []; attr_checks := []; Check.reflect_checks := []; Check.field_defaults := []; program_reflects := false; Type_args.reset (); Numeric_args.reset (); Decl.protocol_calls := []; Eq_object.reset (); Closed_world.reset (); Hashtbl.reset exception_sites
    end;
    fresh := false in
  (* each module's source, read once: every run of the checker takes it *)
  let sources = Hashtbl.create 8 in
  let source_of (u : unit_) =
    match Hashtbl.find_opt sources u.path with
    | Some s -> s
    | None ->
      let s = match given_or_made u.path with Some (s, _) -> s | None -> Syntax.Parse.read_file u.path in
      Hashtbl.replace sources u.path s; s in
  let check_all ~(dropped : string list) (asts : H1.Tree.module_ list) =
    incr Syntax.Check_counts.checks;
    if !Anys.imports_asked then raise Anys.Widened;
    reset_check ();
    Anys.start_run ();
    Hashtbl.reset Types.any_defs; Hashtbl.reset Types.hinted_defs; Hashtbl.reset Types.def_params; Hashtbl.reset Types.var_hints; Hashtbl.reset Types.ret_hints; Hashtbl.reset Types.Later_none.sites; Hashtbl.reset Types.hinted_vars; Hashtbl.reset Types.hinted_temps; Types.tuples_made := false;
    (* (the first load with the flow of types asks anew, of what it has not seen to be no tuple) *)
    if !Flow.solved && not !Types.identity_solved then (Types.identity_solved := true; Types.identity_asked := false);
    Hashtbl.reset Types.hinted_rets; Hashtbl.reset Types.hinted_fields;
    Syntax.Diag.reset_warnings ();
    shadow_warnings st;
    Syntax.Implicit_import.warn_unclosed ();
    Syntax.Implicit_import.warn_uncaught ();
    List.iter (fun (file, loc, n) ->
        let saved = !Syntax.Diag.file in
        Syntax.Diag.file := file;
        Syntax.Diag.warn Syntax.Diag.May_diff loc ~hint:"add the module to the program, or its directory to snakehead.toml's paths, to take the import"
          "there is no module %s when the program is compiled, so its except clause runs; CPython runs it only where the module is not installed" n;
        Syntax.Diag.file := saved) !not_there;
    List.iter2 (fun (u : unit_) h1 -> u.h1 <- h1) st.order asts;
    let reachable (u : unit_) = List.filter (fun n -> not (List.mem (u.pyname ^ "." ^ n) dropped)) (reached u) @ Value_classes.added u.cname in
    let imported (u : unit_) = Hashtbl.fold (fun k _ acc -> k :: acc) u.names [] @ Hashtbl.fold (fun k _ acc -> k :: acc) u.aliases [] in
    let checked : (string, module_) Hashtbl.t = Hashtbl.create 8 in
    (* (what a run of the inference need not check again: Unchanged) *)
    let program = lazy (List.map (fun (u : unit_) -> u.h1) st.order) in
    let waiting = lazy (
      let imported = List.concat_map (fun (u : unit_) ->
          Hashtbl.fold (fun local (t, _) acc -> match t with Def (_, n) when n <> local -> (local, n) :: acc | _ -> acc) u.names []) st.order in
      Infer.waiting ~imported (Lazy.force program)) in
    Unchanged.start_check ();
    Init_facts.start_check ();
    let state = [ Hashtbl.length Types.mixed_mods > 0; Hashtbl.length Types.dynamic_mods > 0; Hashtbl.length Types.marked_mods > 0; !Types.identity_asked;
                  !Types.typed_rules; !Syntax.Threads.on; !Implicit.join_any; !Dynamic.late_names; !Anys.upgrading; !Anys.flow_first; !loads ] in
    let dynamic (u : unit_) = List.exists (fun t -> Hashtbl.mem t u.cname) [ Types.mixed_mods; Types.dynamic_mods; Types.marked_mods ] in
    List.iter (fun (u : unit_) ->
        match List.find_opt (List.memq u) cycles with
        | None ->
          Syntax.Diag.file := u.display;
          let bindings = Hashtbl.fold (fun local (t, _) acc ->
              match t with
              | Def (m, x) -> (
                match Hashtbl.find_opt Context.pctx.module_globals (cname_of m) with
                | Some g -> (match Hashtbl.find_opt g x with Some gl -> (local, gl) :: acc | None -> acc)
                | None -> acc)
              | Mod _ -> acc) u.names [] in
          if !Implicit.active then
            Unchanged.note ~path:u.path ~cname:u.cname ~tree:u.h1 ~deps:(List.map cname_of u.deps) ~state ~stored:(bodies_known u ~state)
              ~bodies:(if Hashtbl.length Types.mixed_mods = 0 && Hashtbl.length Types.marked_mods = 0 && Hashtbl.length Types.dynamic_mods = 0 then
                         Some (Lazy.force waiting, Infer.complete (Lazy.force program) u.h1) else None)
              (if dynamic u then None else Some (fun () -> Infer.is_settled (List.map (fun (u : unit_) -> u.h1) st.order) u.h1));
          let m = Check.check_module ~mod_name:u.cname ~file:u.rel ~source:(source_of u) ~stubs:project.stubs
              ~bindings ~reachable:(reachable u) ~root:(u == root) ~imports:(List.map cname_of u.deps) ~imported:(imported u) u.h1 in
          Hashtbl.replace mod_private u.cname m.private_names;
          (match List.assoc_opt u.pyname number_classes with
           | Some n when Stdmods.in_dir u.path ->
             Option.iter (function Context.GClass c -> Types.numeric := !Types.numeric @ [ TClass c ] | _ -> ())
               (Option.bind (Hashtbl.find_opt Context.pctx.module_globals u.cname) (fun g -> Hashtbl.find_opt g n))
           | _ -> ());
          Hashtbl.replace checked u.pyname m
        | Some members when List.memq u members && u == List.nth members (List.length members - 1) ->
          (* an import cycle, once its last module is loaded (every module it imports from
             outside the cycle is checked by then): its modules' phases together *)
          let member (v : unit_) =
            { Check.cm_mod = v.cname; cm_py = v.pyname; cm_file = v.rel; cm_display = v.display; cm_source = source_of v;
              cm_imports_of = Hashtbl.fold (fun local (t, _) acc ->
                  match t with
                  | Def (m, x) ->
                    let final = match Hashtbl.find_opt (Hashtbl.find st.units m).defs x with
                      | Some { s = A.AnnAssign (_, { desc = A.Name "Final"; _ }, _, _); _ } -> true
                      | _ -> false in
                    (local, (cname_of m, m, x, final)) :: acc
                  | Mod _ -> acc) v.names [];
              cm_foreign = Hashtbl.fold (fun k () acc -> k :: acc) v.foreign []; cm_reachable = reachable v; cm_root = v == root;
              cm_imports = List.map cname_of v.deps; cm_imported = imported v; cm_ast = v.h1 } in
          let ms = Check.check_cycle ~stubs:project.stubs (List.map member members) in
          List.iter2 (fun (v : unit_) (m : module_) ->
              Hashtbl.replace mod_private v.cname m.private_names;
              Hashtbl.replace checked v.pyname m) members ms
        | Some _ -> ()) st.order;
    let modules = List.map (fun (u : unit_) -> Hashtbl.find checked u.pyname) st.order in
    (* the instances of generic Protocols, each before what its module defines *)
    let modules = List.map (fun (m : module_) ->
        match List.filter_map (fun (i : Types.protocol_instance) ->
            if i.pcls.cmod = m.mod_name && not (List.exists has_type_var i.pargs) then Some (IClass i.pcls) else None) !Types.protocol_instances with
        | [] -> m
        | is -> { m with items = is @ m.items }) modules in
    if !Implicit.active then begin
      (* (with the solver's hints beside other errors too, which would take a load of their own) *)
      if Hashtbl.length Anys.added = 0 || !Anys.flow_first then Implicit.run_unseen ();
      Implicit.run_postponed ~go_on:(Hashtbl.length Types.mixed_mods > 0) ()
    end;
    Check.recheck_attributes ();
    Decl.check_protocol_calls ();
    Check.recheck_closed_world ();
    Check.check_type_ids ();
    if not (!Implicit.active && !Implicit.settled_some) then Std_uses.check modules;
    if not (!Implicit.active && !Implicit.settled_some) || Hashtbl.length Anys.added > 0 then Anys.finish_run ();
    if !making_units && !Implicit.active then List.iter (record_bodies ~state) st.order;
    if !Int_literals.taken <> [] then raise Int_literals.Again;
    modules in
  (* the flow of types over the program (Flow, by flow_units above): its sets are found in the first load, on the trees of ordinary
     modules; its hints go to the inference in the loads that try them (load_program). Not where functions are kept
     that nothing reaches (a host, register=, loaded modules: whole_program) *)
  let as_loaded (u : unit_) = u.ast in
  let own_all p = List.for_all (fun (u : unit_) -> Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname || p u.cname) st.order in
  if Flow.always_late && not !Flow.had_turn && Hashtbl.length Anys.some = 0 && Hashtbl.length Types.marked_mods > 0 then error A.no_loc "SNAKEHEAD_FLOW_LATE";
  let whole () = whole_program ~project st root reached || begin
      if !Dynamic.why then prerr_endline "flow: not solved: the program is not seen whole";
      Flow.had_turn := true;
      false
    end in
  if not !Flow.solved
     && (if !Flow.own_load then own_all (fun c -> Hashtbl.mem Types.mixed_mods c || not (Hashtbl.mem Types.dynamic_mods c))
         else Hashtbl.length Anys.some = 0 && Hashtbl.length Types.marked_mods > 0 && own_all (fun c -> not (Hashtbl.mem Types.dynamic_mods c)))
     && whole () then begin
    Flow.had_turn := true;
    Syntax.Timing.phase "flow" (fun () -> Flow.solve_once (flow_units as_loaded));
    if !Dynamic.why && not !Flow.solved then prerr_endline ("flow: not solved: " ^ Option.value !Flow.why_open ~default:"off");
    if !Type_copies.on && constants_passed ~project st then (Flow.reset (); raise Class_consts.Load_again);
    if Class_copies.found () then (Flow.reset (); raise Class_consts.Load_again);
    if Apart.found (flow_units as_loaded) then (Flow.reset (); raise Class_consts.Load_again);
    if !Type_copies.on && Option.is_some !settled && Flow.first () && !Flow.solved && Flow.worth () then raise Goes_on;
  end;
  if !Flow.own_load && Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" = None then raise Solver_done;
  Option.iter (fun (file, e) -> absent_read := None; absent_ended := true; Syntax.Diag.file := file; raise e) !absent_read;
  incr Flow.every_load; Types.converted := 0;
  (match Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" with
   | Some "tree" -> List.iter (fun (u : unit_) -> if not (Stdmods.in_dir u.path) then (print_endline ("# " ^ u.path); List.iter (fun x -> print_endline (Syntax.Dump.stmt x)) u.ast.body)) st.order; exit 0
   | Some _ when not !Anys.trial ->
     (* (the sets, for the tests: tests/flow_test.py) *)
     let units = flow_units as_loaded in
     if not (whole_program ~project st root reached) then prerr_endline "flow: not solved: the program is not seen whole"
     else if !Flow.had_turn && not !Flow.own_load && Hashtbl.length Types.mixed_mods > 0 then prerr_endline "flow: not solved: the load that is made for it ended before it"
     else if Flow.names_computed units then prerr_endline ("flow: not solved: " ^ Option.value !Flow.why_open ~default:"a name may be computed")
     else (match Flow.solve units with () -> Flow.show () | exception Unreached.Open what -> prerr_endline ("flow: not solved: " ^ what));
     exit 0
   | _ -> ());
  let record_path = match !Infer.record_file with
    | Some f -> f
    | None -> Infer.default_record ~pfile:project.pfile ~root_dir:(let _, d, _, _, _, _ = root_of source in d) in
  Infer.record_used := Some record_path;
  Infer.record_written := Some (match !Infer.record_file with Some f -> f | None -> Infer.written_record record_path);
  let record = Infer.Record.read record_path in
  (* the trees without the hints that are inferred again; the inference and the checker have H1 of them, made once for a load, and the
     flow of types reads them as they are *)
  let source_trees = Hashtbl.create 8 in
  List.iter (fun (u : unit_) -> Hashtbl.replace source_trees u.cname (Infer.Record.strip record u.path u.ast)) st.order;
  let source_tree (u : unit_) = Hashtbl.find source_trees u.cname in
  let units = List.map (fun (u : unit_) ->
      { Infer.py = u.pyname; cname = u.cname; display = u.display; path = u.path; ast = Int_literals.apply u.cname (H1.Lower.module_ (source_tree u)); reachable = reached u; root = u == root; registered = (if registered project.register u then List.filter (fun n -> not (is_private_in u n)) (reached u) else []);
        imports = imports_of u }) st.order in
  let flow () =
    if not (!Anys.upgrading || !Flow.all_names) then ([], [])
    else begin
      let fns, vars = Flow.hints (flow_units source_tree) in
      (List.map (fun (h : Flow.fn_hint) -> (h.fu, h.floc, h.params, h.ret)) fns, List.map (fun (h : Flow.var_hint) -> (h.vu, h.vloc, h.target, h.hint)) vars)
    end in
  Value_classes.current := Value_classes.nothing;
  let inferred, units = Syntax.Timing.phase "infer" (fun () ->
      Infer.run ~stubs:project.stubs ~flow ~check:(fun asts -> ignore (check_all ~dropped:[] asts)) units) in
  Infer.last := Some inferred;
  more_copies := (fun () -> Type_copies.note_wanted inferred; Hashtbl.length Type_copies.wanted > 0 && begin
      (* (Const_params reads the syntax tree: of what was checked, with its hints) *)
      List.iter (fun (u : unit_) -> u.ast <- H1.Lower.back_module u.h1) st.order;
      constants_passed ~project st
    end);
  if Infer.keep_cached inferred || Syntax.Memo.refuse_asked () then raise Class_consts.Load_again;
  (* the unannotated functions never called (D7) are not compiled *)
  let dropped = List.concat_map (fun (u : Infer.unit_in) ->
      List.filter_map (fun (s : H1.Tree.stmt) -> match s.s with
          | H1.Tree.FunctionDef f when List.mem (u.cname, s.sloc) inferred.dropped -> Some (u.py ^ "." ^ f.fname)
          | _ -> None) u.ast.body) units in
  (* the ordinary classes held by value: none in the first check, which finds them (Value_classes) *)
  let by_value = Value_classes.current in
  let split = ref Split_objects.nothing in
  let tree (u : Infer.unit_in) = Value_classes.rewrite !by_value (Split_objects.rewrite !split { cname = u.cname; ast = Infer.apply inferred u }) in
  (* a function whose hints have several forms is written in its first; where the checker
     rejects it inside the function, in the next *)
  let rec attempt () =
    let moved = ref [] in
    Anys.next_form := Infer.retry_later inferred moved;
    try check_all ~dropped (List.map tree units) with
    | Anys.Another_form -> attempt ()
    | Syntax.Diag.Error (l, _) as ex ->
      if !moved <> [] || Infer.retry_at inferred ~file:!Syntax.Diag.file l then attempt () else raise ex in
  let checked () =
    let modules = Syntax.Timing.phase "check" attempt in
    type_only_guards (List.combine st.order modules);
    if cycles <> [] then Syntax.Timing.phase "cycle guards" (fun () -> cycle_guards st cycles (List.combine st.order modules));
    let p = Real_loops.settle { name = prog_name; root = List.nth modules (List.length modules - 1); modules } in
    Check.check_field_defaults ();
    Hold.unseen_classes := !loaded <> None || !loads || !Library_apart.building;
    Hold.program p;
    if !Library_apart.building then Library_apart.all_traits ();
    Syntax.Timing.phase "analyses" (fun () -> Passes.analyse ~trial:!Anys.trial p);
    p in
  let p = checked () in
  (* why the compiler does not see all that may be done with an object *)
  let module V = Value_classes in
  let unseen =
    let dynamic = Hashtbl.fold (fun m () acc -> Option.value (Hashtbl.find_opt mod_pynames m) ~default:m :: acc) Types.dynamic_mods []
                  @ Hashtbl.fold (fun m _ acc -> Option.value (Hashtbl.find_opt mod_pynames m) ~default:m :: acc) Types.mixed_mods [] in
    let shown = List.filter (fun m -> m.[0] <> '_') (List.sort_uniq compare dynamic) in
    if V.setting () = Some "off" then Some "SNAKEHEAD_VALUE_CLASSES=off"
    else if Project.has_host project || project.register <> Project.Reg_none then Some "the program has a host"
    else if dynamic <> [] then Some ("the program has dynamic code (" ^ String.concat ", " shown ^ ")")
    else None in
  let seen_whole = !V.enabled && (not !Anys.trial) && unseen = None in
  V.off := unseen;
  V.report := [];
  let p =
    if not seen_whole then p
    else begin
      let trees = List.map (fun (u : unit_) -> { Value_classes.cname = u.cname; ast = u.h1 }) st.order in
      let choose based = Syntax.Timing.phase "value classes" (fun () ->
          Value_classes.choose ~based p trees) in
      let plan = choose true in
      let apart (plan : Value_classes.plan) = if Sys.getenv_opt "SNAKEHEAD_SPLIT_OBJECTS" = Some "off" then Split_objects.nothing else Split_objects.choose p trees plan.names in
      let parts = apart plan in
      if Sys.getenv_opt "SNAKEHEAD_SPLIT_OBJECTS" = Some "show" then List.iter prerr_endline (Split_objects.lines parts);
      if plan.names = [] && Split_objects.is_empty parts then p
      else begin
        (* checked again with them; what the program is warned for is the first check's *)
        let warnings = !Syntax.Diag.warnings and file = !Syntax.Diag.file in
        let checked_with ?(parts = Split_objects.nothing) plan =
          by_value := plan;
          split := parts;
          (* (numbered on from the check before: the analyses keep tables by these numbers) *)
          let _, _, _, gens = !snapshot in
          snapshot := (!next_id, !next_site, Context.pctx.var_count, gens);
          checked () in
        (* (one that fails: without the objects taken apart, without the classes that have a base, then without any) *)
        let rec tried ?(parts = Split_objects.nothing) (plan : Value_classes.plan) = match checked_with ~parts plan with
          | p -> p
          | exception ((Syntax.Diag.Error _ | Failure _) as e) when Value_classes.setting () <> Some "check" ->
            Syntax.Diag.file := file;
            if not (Split_objects.is_empty parts) then tried plan else
            let rest = if plan.based = [] then Value_classes.nothing else choose false in
            if rest.names <> [] then tried rest
            else begin
              Value_classes.gave_up (match e with Syntax.Diag.Error (_, m) | Failure m -> m | _ -> "");
              checked_with Value_classes.nothing
            end in
        let p = tried ~parts plan in
        Syntax.Diag.warnings := warnings;
        p
      end
    end in
  let root_m = p.root in
  Anys.finish_run ();
  enter_mod root_m.mod_name;
  p

(* The program as it is written, and once more without its Any hints where it has such and the solver sees it whole (Bare_hints): what
   compiles, and what is warned of, is what the first load says *)
let load_as_hinted ?(project : Project.t = Project.empty) source : program =
  let ids = !next_id, !next_site, Context.pctx.var_count in
  let from_start () = let a, b, c = ids in next_id := a; next_site := b; Context.pctx.var_count <- c; reset_by_id () in
  let load_program ~project source =
    let load () = Flow.gave_up := false; load_program ~project source in
    Dropped_hints.keep_lists := false; Dropped_hints.all_lists := false; Dropped_hints.lists_dropped := false; Dropped_hints.any_lists := false;
    let again flag =
      flag := true;
      from_start ();
      Fun.protect ~finally:(fun () -> flag := false) load in
    match load () with
    | p -> p
    (* (a program that loads modules and does not compile with the hints of the lists that stay, or with none of them: Dropped_hints, "the lists of a
       program that loads modules") *)
    | exception ((Syntax.Diag.Error _ | Failure _) as e) when !Dropped_hints.any_lists ->
      if !Dynamic.why then
        prerr_endline ("without all hints of lists, for: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | e -> Printexc.to_string e));
      let file = !Syntax.Diag.file in
      (match again Dropped_hints.all_lists with
       | p -> p
       | exception (Syntax.Diag.Error _ | Failure _) ->
         (match again Dropped_hints.keep_lists with
          | p -> p
          | exception (Syntax.Diag.Error _ | Failure _) -> Syntax.Diag.file := file; raise e)) in
  (* (a program that does not pass with None where its hints say T, or only with every name of a module an Any, has the None let through where
     one is known to come alone, and then nowhere: Wider_hints. In a module that a program loads only the second; at the prompt none, where
     the code of earlier lines stays as it is: Dynamic.erase_hints) *)
  let load_program ~project source =
    let at level = Wider_hints.reset (); Wider_hints.ever := false; Wider_hints.level := level; load_program ~project source in
    let whole () = Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false in
    (* (the VM has no class default of a field of such a type, for the objects that may lack the field: Vmgen) *)
    let lacks_default () = List.exists (fun (c : cls) ->
        Hashtbl.mem Types.dynamic_mods c.cmod && List.exists (fun (k : cls) -> k.maybe_unset <> []) (Unset.chain c)
        && List.exists (fun (f : field) -> match class_default_of c f.fname with
            | Some { fdefault = Some { e = None_ | Int _ | Float _ | Bool _ | Str _ | ToFloat _; _ }; _ } | None -> false
            | Some _ -> (match Types.field_hint c f with Some h -> Wider_hints.is_known h | None -> false)) (List.concat_map (fun (k : cls) -> k.fields) (Unset.chain c))) !all_classes in
    let forced = !loaded <> None in   (* (every name is an Any there from the start) *)
    let unfit () = if whole () && not forced then Some ("every name of a module would be an Any: " ^ !Anys.whole_for) else if lacks_default () then Some "the class default of a field" else None in
    let tell why = if !Dynamic.why then prerr_endline (Printf.sprintf "the hints stay as they are written%s, for: %s" (if !Wider_hints.level = All then " but where a None is seen to come" else "") why) in
    (* (one that does not pass so either is refused for what it was first: a None that is written there is no error of it) *)
    let rec go ?refused ~passed = function
      | [] ->
        (match at Off with
         | p -> p
         | exception (Syntax.Diag.Error (_, m) as e) ->
           (match refused with
            | Some (file, first) when not passed && String.ends_with ~suffix:", got None" m -> Syntax.Diag.file := file; raise first
            | _ -> raise e))
      | level :: less ->
        let stays _ = not !Wider_hints.ever || unfit () = None in
        match Syntax.Diag.said_if stays (fun () -> at level) with
        | p when stays p -> p
        | p ->
          tell (Option.get (unfit ()));
          let said = !Syntax.Diag.warnings in
          from_start ();
          let q = Syntax.Diag.said_if (fun _ -> passed || unfit () = None) (fun () -> go ~passed:true less) in
          (* (it is so anyway) *)
          if passed || unfit () = None then q else (ignore p; from_start (); Syntax.Diag.warnings := said; at level)
        (* (a report that counts as an error is of a program that passed) *)
        | exception (Syntax.Diag.Error (l, m) as e) when !Wider_hints.ever && not !Wider_hints.told ->
          let file = !Syntax.Diag.file in
          tell (Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m);
          from_start (); go ~refused:(Option.value refused ~default:(file, e)) ~passed less in
    Fun.protect ~finally:(fun () -> Wider_hints.level := All) (fun () ->
        Syntax.Diag.held_back ~again:(fun _ -> false) @@ fun () -> go ~passed:false (if !Dynamic.late_names then [] else if forced then [ Known ] else [ All; Known ])) in
  let as_written () = Bare_hints.keep_any := true; Fun.protect ~finally:(fun () -> Bare_hints.keep_any := false) (fun () -> load_program ~project source) in
  Bare_hints.any_seen := false;
  let p = as_written () in
  if not !Bare_hints.any_seen then p
  else
    Syntax.Diag.already_said (fun () ->
        from_start ();
        match load_program ~project source with
        | p -> p
        | exception (Syntax.Diag.Error _ | Failure _) -> from_start (); as_written ())

(* ... and without the hints of its modules, where all of them are in python mode and nothing but they calls them (Syntax.Plain_hints) *)
let load_program ?(project : Project.t = Project.empty) source : program =
  if !loaded = None then Hashtbl.reset Dynamic.typed_stores;
  let alone = Syntax.Plain_hints.allowed && not (Project.has_host project) && !loaded = None
              && not !making_units
              && Filename.basename source <> "<standard>.py" (* (the library's modules for a program that loads: what it writes itself has the hints it needs) *) in
  if not alone then load_as_hinted ~project source
  else
    let warnings = !Syntax.Diag.warnings in
    let module P = Syntax.Plain_hints in
    Syntax.Crossing_names.reset ();
    Hashtbl.reset P.unread; Hashtbl.reset P.gone; P.found := None; P.guessed := []; P.no_guess := false; P.typed_code := false; P.python_code := false;
    let plain () =
      Hashtbl.reset P.shown; Hashtbl.reset P.origins; Hashtbl.reset P.functions;
      Fun.protect ~finally:(fun () -> P.on := false) (fun () -> P.on := true; load_as_hinted ~project source) in
    let ids = !next_id, !next_site, Context.pctx.var_count in
    let again () = let a, b, c = ids in next_id := a; next_site := b; Context.pctx.var_count <- c; reset_by_id (); Syntax.Diag.warnings := warnings in
    let without_types _ = !P.guessed <> [] && not !P.no_guess && Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false in
    let rec loaded () = match Syntax.Diag.said_if (fun p -> not (without_types p)) plain with
    (* (a guess that is no field's fault leaves a program without any type: once more without the guesses) *)
    | p when without_types p ->
      again ();
      P.no_guess := true;
      ignore p;
      if !Dynamic.why then prerr_endline "once more without the hints of fields";
      plain ()
    | p -> p
    | exception P.Hints_looked_at -> looked ()
    (* (what its hints leave open, as its hints have it; where that is an error, so is a hint that the program contradicts) *)
    and looked () =
      let strict = List.exists (fun t -> Syntax.Diag.mode_of t = As_error || Hashtbl.fold (fun file _ any -> any || Syntax.Diag.mode_in file t = As_error) Syntax.Diag.own false) P.of_hints in
      Syntax.Diag.warnings := warnings;
      P.looking := true;
      (match Fun.protect ~finally:(fun () -> P.looking := false) (fun () -> load_as_hinted ~project source) with
       | _ -> ()
       | exception (Syntax.Diag.Error _ | Failure _) when not strict -> ());
      if !P.found = None then P.found := Some ([], []);
      again ();
      loaded () in
    (* (at the prompt never: a hint typed there would bind in some chunks and not in others) *)
    let both = function Syntax.Diag.Error _ | Failure _ -> not !Dynamic.late_names && !P.typed_code && !P.python_code | _ -> false in
    match Syntax.Diag.held_back ~again:both loaded with
    | p -> p
    (* (with typed code in it: what goes between the two may need hints still, as a generic class of dynamic code that typed code names with its
       type arguments does. Those of the names that cross are kept: Syntax.Crossing_names. One that does not compile so either has the first error) *)
    | exception e when both e ->
      let file = !Syntax.Diag.file in
      let rec kept = function
        | [] -> Syntax.Diag.file := file; raise e
        | all :: rest ->
          if not (Syntax.Crossing_names.keep ~all) then kept rest
          else begin
            if !Dynamic.why then prerr_endline (Printf.sprintf "%s: the hints of %s bind, for: %s" file
                                                  (String.concat ", " (List.sort compare (Hashtbl.fold (fun (m, n) () l -> (m ^ "." ^ n) :: l) Syntax.Crossing_names.kept [])))
                                                  (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%d:%d: %s" l.line (l.col + 1) m | e -> Printexc.to_string e));
            again ();
            match Syntax.Diag.held_back ~again:(fun e -> rest <> [] && both e) loaded with
            | p -> p
            | exception again_ when both again_ -> if !Dynamic.why then (match again_ with Syntax.Diag.Error (l, m) -> prerr_endline (Printf.sprintf "%s: still %d:%d: %s" !Syntax.Diag.file l.line (l.col + 1) m) | _ -> ()); kept rest
          end in
      kept [ false; true ]

(* `snakehead library-unit NAME`: the standard module [name] and those that it imports, loaded by a program that does nothing else, and
   checked whole, in typed code and in dynamic code: gives the file of each, by its C++ name *)
let library_unit ~project name : (string * (stored, Unchanged.stored) Library_store.file) list =
  making_units := true;
  let units = Hashtbl.create 16 in
  let program = Filename.concat (Filename.concat "." "<library>") "unit.py" in
  (* (its function without hints is there for the inference to run) *)
  let text = Printf.sprintf "import %s\n\n\ndef same(x):\n    return x\n\n\nsame(1)\n" name in
  let load marker =
    let src = marker ^ text in
    given := (fun path -> if path = program then Some (src, Syntax.Parse.module_ src) else None);
    let note () = Hashtbl.iter (fun _ (u : unit_) -> if Stdmods.in_dir u.path then Hashtbl.replace units u.cname u.path) !all_units in
    match load_program ~project program with
    | _ -> note ()
    | exception (Syntax.Diag.Error _ | Failure _ | Not_found | Invalid_argument _) -> note () in
  List.iter load [ ""; "# snakehead: mode=python\n" ];
  Hashtbl.fold (fun cname path l ->
      let bodies = Hashtbl.fold (fun (c, _) b l -> if c = cname then b :: l else l) recorded_bodies [] in
      (cname, { Library_store.source = Digest.file path; dir = Option.value (Lazy.force Stdmods.dir) ~default:"";
                variants = Option.value (Hashtbl.find_opt recorded cname) ~default:[]; bodies }) :: l) units []

let load ?project file : module_ = (load_program ?project file).root
