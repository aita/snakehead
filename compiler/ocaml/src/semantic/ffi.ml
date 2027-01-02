(* SPDX-License-Identifier: MIT *)
(* snakehead.ffi, tier 1 (decision D6; docs/ffi.md,
   "snakehead.ffi"): a static subset of cffi's API mode. A build file, which CPython runs with
   the real cffi and the compiler only reads,

     from cffi import FFI
     ffibuilder = FFI()
     ffibuilder.cdef("""
         int tiny_add(int a, int b);
     """)
     ffibuilder.set_source("_tiny", '#include "tiny.h"', libraries=["tiny"], include_dirs=["."])

   is named by snakehead.toml's cffi_modules("tiny_build.py"); a module of the program imports
   what it generates, `from _tiny import ffi, lib`, and calls `lib.tiny_add(1, 2)`.

   [read_build_file] reads the build file with literals only (the compiler runs no Python);
   Cdef parses its declarations. [scan] records which generated modules a module of the
   program imports; the checker sees `lib` as a module whose functions are host functions
   (Check_library.call_module_fn, [signature_text]) and `ffi` as the operations of cdata
   (Cdata_check); the lowering writes how each is reached and a
   wrapper per function (Lower.Ffi_cpp); the build compiles the C translation unit [c_unit],
   which includes the real header, checks every declaration against it and holds the
   set_source code, and puts the libraries next to the executable (desktop) or links them
   (WebAssembly). *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let error = Syntax.Diag.error

(* -- a build file ------------------------------------------------------------------ *)

(* A library of set_source's libraries=, for the build's target: snakehead.toml's
   [ffi.libraries] entry. *)
type lib = {
  key : string;
  path : string;  (** a file of the project's (absolute), or a name the system's loader finds *)
  beside : bool;
      (** a file: on desktop the build copies it next to the executable, which opens it there by
          its absolute path (the library is a build input on desktop too) *)
}

(* A module a build file generates. *)
type cmod = {
  mname : string;  (** set_source's module name, which the program imports *)
  build_file : string;  (** absolute *)
  fns : Cdef.fn list;
  callbacks : Cdef.callback list;  (** the functions extern "Python" declares: the program's *)
  tdefs : Cdef.tdef list;  (** the cdef's typedefs, which the C translation unit checks *)
  records : Cdef.record list;  (** the structs and unions whose members the cdef gives, a member's before its holder's *)
  consts : Cdef.const list;  (** its integer constants: #define's, enumerators *)
  enums : Cdef.enum_ list;
  env : Cdef.env;  (** the cdef's names, which the C types the program writes are read with *)
  csource : string option;  (** set_source's C source; None: cffi's ABI mode, whose program opens a library with ffi.dlopen *)
  keys : (string * A.loc) list;  (** set_source's libraries=: keys of [ffi.libraries] of snakehead.toml *)
  include_dirs : string list;  (** set_source's include_dirs=, absolute (against the build file's directory) *)
  sloc : A.loc;  (** the set_source call *)
}

(* Whether an entry of [ffi.libraries] is a file (Project.ffi_library_path made it absolute) *)
let is_file p = String.contains p '/' || String.contains p (Char.chr 92)

(* set_source's keywords this step reads, and the ones of cffi's it does not yet (with why). *)
let set_source_later = [
  ("sources", "more C sources come later: write C helpers in the source string");
  ("define_macros", "define_macros comes later: write #define in the source string");
  ("undef_macros", "undef_macros comes later");
  ("extra_compile_args", "extra_compile_args comes later");
  ("extra_objects", "extra_objects comes later: name the library in [ffi.libraries] of snakehead.toml");
  ("source_extension", "the source is compiled as C");
  ("py_limited_api", "py_limited_api is CPython's");
]

let lit_str what (e : A.expr) =
  match e.desc with
  | A.Constant (A.Str s) -> s
  | _ -> error e.loc "%s is a literal string in a build file (the compiler reads it without running it)" what

let lit_strs what (e : A.expr) =
  match e.desc with
  | A.List xs | A.Tuple xs -> List.map (fun x -> (lit_str what x, x.A.loc)) xs
  | _ -> error e.loc "%s is a literal list of strings in a build file" what

let resolve dir p =
  let p = if Filename.is_relative p then Filename.concat dir p else p in
  if Filename.is_relative p then Filename.concat (Sys.getcwd ()) p else p

(* The columns a string literal at [at] in [text] takes before its contents: its prefix
   letters and its opening quotes (one or three). *)
let opening text (at : A.loc) =
  match List.nth_opt (String.split_on_char '
' text) (at.line - 1) with
  | None -> 0
  | Some l ->
    let n = String.length l in
    let rec prefix i = if i < n && String.contains "rRbBuUfF" l.[i] then prefix (i + 1) else i in
    let i = prefix at.col in
    let triple = i + 2 < n && (l.[i] = '"' || l.[i] = '\'') && l.[i + 1] = l.[i] && l.[i + 2] = l.[i] in
    i - at.col + if triple then 3 else 1

(* The build file [path] (absolute), read with literals only. *)
let read_build_file path : cmod =
  let saved = !Syntax.Diag.file in
  Syntax.Diag.file := path;
  let dir = Filename.dirname path in
  let file_text = Syntax.Parse.read_file path in
  let m = Syntax.Parse.module_once file_text in
  let imported = ref false and builder = ref None in
  (* set_source("module", None), known before the declarations are read *)
  let no_source = List.exists (fun (s : A.stmt) -> match s.s with
      | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "set_source"); _ }, [ _; { desc = A.Constant A.None_; _ } ], _); _ } -> true
      | _ -> false) m.body in
  let env = Cdef.new_env ~no_source () in   (* one for the file's cdef() calls, as cffi's FFI() has *)
  let cdefs = ref [] and source = ref None in
  let is_builder n = !builder = Some n in
  let none_yet loc = if !builder = None then error loc "the build file makes its FFI() first: ffibuilder = FFI()" in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.ImportFrom (Some "cffi", names, 0) ->
        List.iter (fun (a : A.alias) ->
            if a.aname <> "FFI" || a.asname <> None then error a.alias_loc "a build file imports FFI alone: from cffi import FFI") names;
        imported := true
      | A.Import names when List.exists (fun (a : A.alias) -> a.aname = "cffi") names ->
        error s.sloc "write `from cffi import FFI` in a build file"
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call ({ desc = A.Name "FFI"; _ }, args, kws); loc }) ->
        if not !imported then error loc "FFI is imported first: from cffi import FFI";
        if args <> [] || kws <> [] then error loc "FFI() takes no arguments";
        if !builder <> None then error s.sloc "a build file makes one FFI()";
        builder := Some n
      | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ }, "cdef"); _ }, args, kws); loc } when is_builder b -> (
        if kws <> [] then error loc "cdef(...) takes the declarations alone in this step (no override=, packed=, pack=)";
        match args with
        | [ { desc = A.Constant (A.Str text); loc = at } ] -> cdefs := !cdefs @ [ Cdef.parse ~env { Cdef.text; at; skip = opening file_text at } ]
        | [ { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "open"; _ }, _, _); _ }, "read"); _ }, _, _); loc } ] ->
          error loc "cdef(open(...).read()): a cdef file comes later; write the declarations as a literal string"
        | _ -> error loc "cdef(...) takes the declarations as a literal string (tier 2, a cdef built by code, is not supported)")
      | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ }, "set_source"); _ }, args, kws); loc } when is_builder b ->
        if !source <> None then error loc "a build file calls set_source once";
        let mname, csource = match args with
          | [ n; { desc = A.Constant A.None_; _ } ] ->
            if kws <> [] then error loc "set_source(\"module\", None) takes no keywords: the program chooses the library, with ffi.dlopen(path)";
            (lit_str "set_source's module name" n, None)
          | [ n; c ] -> (lit_str "set_source's module name" n, Some (lit_str "set_source's C source" c))
          | _ -> error loc "set_source(...) takes the module's name and the C source (literal strings; None for a library the program opens with ffi.dlopen), then keywords" in
        let ident p = p <> "" && String.for_all (fun c -> c = '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) p
                      && not (p.[0] >= '0' && p.[0] <= '9') in
        if not (List.for_all ident (String.split_on_char '.' mname)) then error loc "%S is not a module name" mname;
        let keys = ref [] and include_dirs = ref [] in
        List.iter (fun (k : A.keyword) ->
            match k.arg with
            | Some "libraries" -> keys := lit_strs "libraries=" k.value
            | Some "include_dirs" -> include_dirs := List.map (fun (d, _) -> resolve dir d) (lit_strs "include_dirs=" k.value)
            | Some "library_dirs" ->
              (* CPython's linker reads them; the compiler finds each library by its key *)
              ignore (lit_strs "library_dirs=" k.value)
            | Some "runtime_library_dirs" ->
              (* where CPython's extension looks its libraries up when it runs: the program has
                 them next to its executable, or by the names of [ffi.libraries] *)
              ignore (lit_strs "runtime_library_dirs=" k.value)
            | Some "extra_link_args" ->
              (* the same, as the linker's option; another option would change what is linked *)
              List.iter (fun (a, loc) ->
                  if not (String.starts_with ~prefix:"-Wl,-rpath" a) then
                    error loc "extra_link_args: only -Wl,-rpath,DIR (where CPython looks the library up; not read here) is supported, not %S" a)
                (lit_strs "extra_link_args=" k.value)
            | Some n -> (
              match List.assoc_opt n set_source_later with
              | Some why -> error k.kloc "set_source's %s= is not supported: %s" n why
              | None -> error k.kloc "set_source(...) has no %s= that this step reads (libraries, include_dirs, library_dirs, runtime_library_dirs, extra_link_args)" n)
            | None -> error k.kloc "** is not allowed in a build file") kws;
        source := Some (mname, csource, !keys, !include_dirs, loc)
      | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ }, meth); _ }, _, _); loc } when is_builder b ->
        error loc "%s.%s(...) is not read by the compiler: a build file has cdef and set_source (and compile under the main guard)" b meth
      | A.If ({ desc = A.Compare ({ desc = A.Name "__name__"; _ }, [ A.Eq ], [ { desc = A.Constant (A.Str "__main__"); _ } ]); _ }, _, []) ->
        (* CPython's: it builds the extension module (ffibuilder.compile()) *)
        ()
      | _ ->
        none_yet s.sloc;
        error s.sloc "a build file has `from cffi import FFI`, `ffibuilder = FFI()`, cdef and set_source calls with literals, and the main guard: the compiler reads it without running it") m.body;
  let mname, csource, keys, include_dirs, sloc = match !source with
    | Some x -> x
    | None -> error A.no_loc "the build file calls no set_source(\"module\", \"C source\", ...)" in
  let fns = List.concat_map (fun (d : Cdef.decls) -> d.fns) !cdefs in
  let tdefs = List.concat_map (fun (d : Cdef.decls) -> d.tdefs) !cdefs in
  let callbacks = List.concat_map (fun (d : Cdef.decls) -> d.callbacks) !cdefs in
  let consts = List.concat_map (fun (d : Cdef.decls) -> d.consts) !cdefs in
  let enums = List.concat_map (fun (d : Cdef.decls) -> d.enums) !cdefs in
  List.iter (fun (f : Cdef.fn) ->
      List.iter (fun (t : Cdef.ctype) -> match t.d with
          | Cdef.Rec r when Cdef.unsized t -> error f.floc "cdef: %s passes or returns %s by value, whose members the cdef does not declare" f.name r.rname
          | _ -> ()) (f.ret :: f.args)) (fns @ List.map (fun (c : Cdef.callback) -> c.cfn) callbacks);
  (* without a C source no header says what the cdef leaves out *)
  if no_source then begin
    List.iter (fun (c : Cdef.const) ->
        if c.value = None then error c.cloc "cdef: the value of %s has to be written here: set_source(\"%s\", None) has no C source to take it from" c.cname mname) consts;
    List.iter (fun (r : Cdef.record) ->
        if r.partial then error r.rloc "cdef: %s leaves members out (...;): set_source(\"%s\", None) has no C source to take them from" r.rname mname) env.defined;
    List.iter (fun (c : Cdef.callback) ->
        error c.cfn.floc "cdef: extern \"Python\" needs set_source's C source, which calls %s: set_source(\"%s\", None) has none" c.cfn.name mname) callbacks
  end;
  let owned (r : Cdef.record) = r.rmod <- mname in
  Hashtbl.iter (fun _ r -> owned r) env.records;
  Hashtbl.iter (fun _ (t : Cdef.ctype) -> match t.d with Cdef.Rec r -> owned r | _ -> ()) env.typedefs;
  Syntax.Diag.file := saved;
  { mname; build_file = path; fns; callbacks; tdefs; records = List.rev env.defined; consts; enums; env; csource; keys; include_dirs; sloc }

(* -- the program's modules ------------------------------------------------------------ *)

(* The generated modules of the program's project (build-files in [ffi] of snakehead.toml), by name;
   the [ffi.libraries] resolution for the build's target; which of them each module of the program
   imports (by its C++ module name), in order. Lifetime: one program (Front.load_program sets
   them). *)
let modules : (string, cmod) Hashtbl.t = Hashtbl.create 4
let library_of : (string -> lib option option) ref = ref (fun _ -> None)
let web = ref false
let imports : (string, string list) Hashtbl.t = Hashtbl.create 4

(* The C types whose cdata a module of the program makes (by its C++ module name), each after
   the types it is made of: Lower.Ffi_cpp writes a snakehead::ffi::CType for each. Lifetime: one
   program. *)
let types_made : (string, Cdef.ctype list) Hashtbl.t = Hashtbl.create 4

(* The program's functions that @ffi.def_extern() makes an extern "Python" function's
   (Cdata_check.callbacks): the module (its C++ name) and the function's name, the generated
   module and the C function, and what C is given when the function raises (def_extern(error=)).
   Lifetime: one program. *)
type defined = { in_module : string; pyname : string; cmod : cmod; cb : Cdef.callback; on_error : Syntax.Ast.expr option }
let defined : defined list ref = ref []

(* The same of a program read from its HIR's JSON (Hirjson), which has no cdefs: whether C may
   call the program, and its functions that C calls (module, name). Lifetime: one program. *)
let read_called_by_c : (string * string) list option ref = ref None
(* and whether that program has such modules (in_use) *)
let read_in_use = ref false
let called_by_c in_module pyname =
  match !read_called_by_c with
  | Some fs -> List.mem (in_module, pyname) fs
  | None -> List.exists (fun d -> d.in_module = in_module && d.pyname = pyname) !defined

(* A list that lives as long as they do (Cdata_check's classes): emptied with them *)
let resets : (unit -> unit) list ref = ref []
let on_reset (l : 'a list ref) = resets := (fun () -> l := []) :: !resets; l

let reset () = Hashtbl.reset modules; Hashtbl.reset imports; Hashtbl.reset types_made; defined := []; read_called_by_c := None; read_in_use := false; List.iter (fun f -> f ()) !resets

(* The standard library's own build file for the generated module of a name (Stdmods.build_file):
   read when a module imports it, not named in snakehead.toml. *)
let std_build_file : (string -> string option) ref = ref (fun _ -> None)
(* Whether a module of stdlib/ is being loaded or checked: no other sees that build file's module *)
let of_std : (unit -> bool) ref = ref (fun () -> false)
let is_module n =
  if !std_build_file n <> None && not (!of_std ()) then false
  else
  Hashtbl.mem modules n
  || (match !std_build_file n with
      | Some path -> Hashtbl.replace modules n (read_build_file path); true
      | None -> false)
(* Whether the program has such a module: ffi.from_buffer may lend a bytearray, whose resizing
   raises BufferError meanwhile (stdlib/'s own module lends none) *)
let in_use () = !read_in_use || Hashtbl.fold (fun n _ own -> own || !std_build_file n = None) modules false
let find n = Hashtbl.find modules n
let imports_of cname = Option.value (Hashtbl.find_opt imports cname) ~default:[]

(* The generated modules the program imports, each once, in the order first imported. *)
let used () =
  let seen = Hashtbl.create 4 in
  Hashtbl.fold (fun _ ms acc -> ms :: acc) imports [] |> List.concat
  |> List.sort_uniq compare
  |> List.filter_map (fun n -> if Hashtbl.mem seen n then None else (Hashtbl.replace seen n (); Some (find n)))

(* The build files of the standard library's that the program uses *)
let std_files () = List.filter_map (fun m -> if !std_build_file m.mname = Some m.build_file then Some m.build_file else None) (used ())

(* Whether the program's own code may leave a pointer in C memory, so that its locals keep what
   they hold until their function returns (Lower.Shadow): not for the standard library's module,
   whose C keeps no pointer it is given. *)
let program_uses () = List.exists (fun m -> !std_build_file m.mname <> Some m.build_file) (used ())

(* [m]'s libraries for the target: each key's [ffi.libraries] entry. *)
let libs (m : cmod) =
  let saved = !Syntax.Diag.file in
  Syntax.Diag.file := m.build_file;
  let ls = List.map (fun (k, loc) ->
      match !library_of k with
      | Some (Some l) -> l
      | Some None ->
        error loc "[ffi.libraries] of snakehead.toml names no library for %s on %s" k (if !web then "web" else Project.ffi_system ())
      | None ->
        error loc "the library %S is not in snakehead.toml for %s: add %s = \"path or name\" to [ffi.libraries] (the library is a build input; its key is the name set_source's libraries= gives)"
          k (if !web then "web" else Project.ffi_system ()) k) m.keys in
  Syntax.Diag.file := saved;
  ls

(* Whether [m]'s functions are looked up at run time in its libraries (desktop, with
   libraries=), or linked (WebAssembly, or no libraries: the C runtime and the set_source
   code). *)
let looked_up (m : cmod) = (not !web) && m.keys <> []

(* Whether the program chooses [m]'s library while it runs: ffi.dlopen *)
let by_dlopen (m : cmod) = m.csource = None

(* The library files the program loads on desktop (snakehead build copies them next to the
   executable) or links on the web, each once. *)
let files () =
  List.concat_map (fun m -> List.filter_map (fun l -> if l.beside then Some l.path else None) (libs m)) (used ())
  |> List.sort_uniq compare

(* -- reading a module of the program --------------------------------------------------- *)

(* The imports of generated modules in a module of the program (the loader's view: it treats
   them as it treats host APIs, Front_find.is_builtin). Records them under [cname]; an import the
   compiler does not read is an error. *)
let scan ~cname (body : A.stmt list) =
  let found = ref [] in
  let rec stmt top (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some m, names, 0) when is_module m ->
       if not top then error s.sloc "from %s import ... inside a function: import a generated module at the top of the module" m;
       List.iter (fun (a : A.alias) ->
           if a.aname = "lib" && by_dlopen (find m) then
             error a.alias_loc "the module %s has no lib: its build file's set_source(\"%s\", None) names no C source: write `from %s import ffi`, then lib = ffi.dlopen(path)" m m m;
           if a.aname <> "lib" && a.aname <> "ffi" then
             error a.alias_loc "the module %s that cffi generates has ffi and lib: write `from %s import ffi, lib`" m m) names;
       if not (List.mem m !found) then found := !found @ [ m ]
     | A.Import names ->
       List.iter (fun (a : A.alias) ->
           if is_module a.aname then error a.alias_loc "import %s: write `from %s import ffi, lib`" a.aname a.aname;
           if a.aname = "snakehead.ffi" then
             error a.alias_loc "snakehead.ffi is the feature's name, not a module: write a cffi build file (cdef and set_source), name it in build-files in [ffi] of snakehead.toml, and import the module it generates (D6)";
           if a.aname = "cffi" then
             error a.alias_loc "cffi is imported by a build file (build-files in [ffi] of snakehead.toml), which the compiler reads; the program imports the module it generates") names
     | A.ImportFrom (Some "snakehead.ffi", _, 0) ->
       error s.sloc "snakehead.ffi follows cffi's API mode (D6): write a build file with cdef and set_source, name it in build-files in [ffi] of snakehead.toml, and import the module it generates, `from _mod import ffi, lib`"
     | A.ImportFrom (Some "snakehead", names, 0) when List.exists (fun (a : A.alias) -> a.aname = "ffi") names ->
       error s.sloc "snakehead.ffi is the feature's name, not a module: write a cffi build file (cdef and set_source), name it in build-files in [ffi] of snakehead.toml, and import the module it generates (D6)"
     | A.ImportFrom (Some "cffi", _, 0) ->
       error s.sloc "cffi's FFI is used in a build file (build-files in [ffi] of snakehead.toml), which the compiler reads; the program imports the module it generates, `from _mod import ffi, lib` (for ffi.dlopen: set_source(\"_mod\", None) there)"
     | _ -> ());
    List.iter (List.iter (stmt false)) (W.blocks s);
    match s.s with
    | A.FunctionDef fd -> List.iter (stmt false) fd.body
    | A.ClassDef c -> List.iter (stmt false) c.cbody
    | _ -> () in
  List.iter (stmt true) body;
  if !found <> [] then Hashtbl.replace imports cname !found

(* -- names and signatures ---------------------------------------------------------------- *)

(* The Python signature the checker reads for [f], as a stub would write it: positional-only
   parameters (cffi's functions take no keywords), int, float or bool for each scalar C type;
   `object` stands for the others, whose types the checker puts in (Cdata_check.signature). *)
let signature_text (f : Cdef.fn) =
  let py_type (t : Cdef.ctype) = match t.d with
    | Cdef.Scalar (_, _, Cdef.KInt) -> "int" | Cdef.Scalar (_, _, Cdef.KFloat) -> "float" | Cdef.Scalar (_, _, Cdef.KBool) -> "bool"
    | Cdef.Void -> "None"
    | _ -> "object" in
  let ps = List.mapi (fun i t -> Printf.sprintf "a%d: %s" i (py_type t)) f.args in
  let ps = if ps = [] then [] else ps @ [ "/" ] in
  Printf.sprintf "def %s(%s) -> %s: ...\n" f.name (String.concat ", " ps) (py_type f.ret)

(* The C++ names of the generated pieces (Lower.Ffi_cpp), in the importing module's namespace,
   and the C names of the C translation unit's (global: the generated module's name in them);
   the trailing _ keeps the former apart from the program's names, as the other helpers'. *)
let mangle (m : cmod) = String.map (fun c -> if c = '.' then '_' else c) m.mname
let lib_cpp (m : cmod) i = Printf.sprintf "ffi_lib_%s_%d_" (mangle m) i
let sym_cpp (m : cmod) (f : Cdef.fn) = Printf.sprintf "ffi_sym_%s_%s_" (mangle m) f.name
let wrapper_cpp (m : cmod) (f : Cdef.fn) = Printf.sprintf "ffi_fn_%s_%s_" (mangle m) f.name

(* The functions of the system that may wait (for a pipe's other end, a terminal, a disk, another thread's
   use of the same file): in a program with threads the other threads' collections go on meanwhile, and what the
   call reads is in a frame (Lower.Ffi_cpp, Effects.find_stops) *)
let waiting = [ "sys_open"; "sys_open_as"; "sys_close"; "sys_read"; "sys_read_to"; "sys_read_on"; "sys_write_fd"; "sys_fsync"; "sys_truncate";
                "sys_listdir"; "sys_copy"; "sys_rmtree"; "file_write"; "file_put"; "file_flush"; "file_close"; "file_pending";
                "random_fill"; "random_settle"; "random_seek"; "random_put";
                "child_start"; "child_sleep"; "child_ready" ]
let system_waits = lazy (List.map (fun n -> "ffi_fn_snakehead_system_" ^ n ^ "_") waiting)
let system_wrapper = "ffi_fn_snakehead_system_"

(* Whether a host function's C++ name is a wrapper's (wrapper_cpp): it takes an int argument as
   the snakehead::Int *)
let is_wrapper_cpp s = String.starts_with ~prefix:"ffi_fn_" s

(* Whether a call of it is a wait, in a program with threads: any C function of the program's may take long, and
   only those of the system named above do *)
let waits cpp = if String.starts_with ~prefix:system_wrapper cpp then List.mem cpp (Lazy.force system_waits) else is_wrapper_cpp cpp

(* Whether the program defines functions that C calls (extern "Python"), in any generated module
   it imports *)
let defines_callbacks (m : cmod) = m.callbacks <> []
(* Whether a call of a C function may run the program's code. Any may once there is one that C
   calls: a pointer to it goes to a function of another generated module too. *)
let may_call_back () = !read_called_by_c <> None || List.exists defines_callbacks (used ())
let wrapper_calls_back cpp = is_wrapper_cpp cpp && may_call_back ()

(* ffi.gc's destructor [f] (snakehead::ffi::Destructor): the runtime's own C, or a program's, which may
   call the program where that has functions C calls. Which is known once every module is read:
   [destructor_runs], where the C++ is written. *)
let destructor_prefix = "snakehead::ffi::Destructor{"
let runs_c = "snakehead::ffi::Destructor::Runs::c}"
let destructor_cpp (m : cmod) (f : Cdef.fn) =
  "Destructor{&" ^ wrapper_cpp m f ^ if !std_build_file m.mname = Some m.build_file then "}" else ", " ^ runs_c
let programs_destructor cpp = String.starts_with ~prefix:destructor_prefix cpp && String.ends_with ~suffix:runs_c cpp
let destructor_runs cpp =
  if programs_destructor cpp && may_call_back () then
    String.sub cpp 0 (String.length cpp - String.length runs_c) ^ "snakehead::ffi::Destructor::Runs::program}"
  else cpp
let slot_c (m : cmod) (f : Cdef.fn) = Printf.sprintf "snakehead_ffi_%s_%s" (mangle m) f.name

(* Whether the header defines [f]'s name as a macro (a constant of the C translation unit's): then a call
   goes through a function of that unit's, [macro_c], which calls it by its name, as cffi's C does,
   and not to what a library has under the name *)
let is_macro_c (m : cmod) (f : Cdef.fn) = Printf.sprintf "snakehead_ffi_is_macro_%s_%s" (mangle m) f.name
let macro_c (f : Cdef.fn) = "snakehead_ffi_macro_" ^ f.name

(* The C function that gives a constant's value, where the cdef leaves it to the header *)
let const_c (m : cmod) (c : Cdef.const) = Printf.sprintf "snakehead_ffi_const_%s_%s" (mangle m) c.cname

(* A function pointer's type, spelled for C or C++: ret ( *name)(args). *)
let fn_ptr (f : Cdef.fn) : Cdef.ctype = Cdef.plain (Cdef.Ptr (Cdef.plain (Cdef.Fn (f.ret, f.args))))
let fn_type ~cpp (f : Cdef.fn) name =
  if cpp && List.exists (fun (t : Cdef.ctype) -> match t.d with Cdef.Rec _ -> true | _ -> false) (f.ret :: f.args) then "void (*" ^ name ^ ")()"
  else Cdef.declare_as ~cpp (fn_ptr f) name

(* A name for a C type in C++ names: `int *` is int_P. No two types have the same one: an
   underscore and a letter of [marks] stand for punctuation, and what a C name has of that kind
   (a_P) is written with a U between (a_UP). M: the struct's module (type_cpp); N: an enum's table
   of names (Lower.Ffi_cpp). *)
let marks = "PQSABLRCMNU"
let mangle_type name =
  let n = String.length name and b = Buffer.create 32 in
  let at i = if i < n then name.[i] else ' ' in
  let rec go i =
    if i < n then
      match name.[i] with
      | ' ' when at (i + 1) = '*' -> Buffer.add_string b "_P"; go (i + 2)
      | '_' when String.contains marks (at (i + 1)) -> Buffer.add_string b "_U"; go (i + 1)
      | c ->
        (match c with
         | ' ' -> Buffer.add_string b "_S" | '*' -> Buffer.add_string b "_Q" | '[' -> Buffer.add_string b "_A" | ']' -> Buffer.add_string b "_B"
         | '(' -> Buffer.add_string b "_L" | ')' -> Buffer.add_string b "_R" | ',' -> Buffer.add_string b "_C" | c -> Buffer.add_char b c);
        go (i + 1) in
  go 0; Buffer.contents b
(* the generated module whose struct is in [t], if one is *)
let rec record_module (t : Cdef.ctype) = match t.d with
  | Cdef.Rec r -> Some r.rmod
  | Cdef.Ptr b | Cdef.Arr (b, _) -> record_module b
  | Cdef.Fn (r, xs) -> List.find_map record_module (r :: xs)
  | Cdef.Void | Cdef.Scalar _ -> None
let mangle_name = String.map (fun c -> if c = '.' then '_' else c)
let type_cpp t =
  "ffi_type_" ^ mangle_type (Cdef.show t) ^ (match record_module t with Some m -> "_M" ^ mangle_name m | None -> "") ^ "_"

(* The C array of a struct's size and its members' offsets, in the cdef's order *)
let layout_c (r : Cdef.record) = Printf.sprintf "snakehead_ffi_layout_%s_%s" (mangle_name r.rmod) (mangle_type r.rname)

(* A function extern "Python" declares: the C variable that points to the program's function (the
   generated C++ sets it before main; null when nothing defines it), which takes what
   [by_value_decl]'s does (a struct by its address, a struct result's address first), and the
   address of the C function that calls it, which lib.NAME is. *)
let python_c (m : cmod) (f : Cdef.fn) = Printf.sprintf "snakehead_ffi_python_%s_%s" (mangle m) f.name
let python_address_c (m : cmod) (f : Cdef.fn) = Printf.sprintf "snakehead_ffi_address_%s_%s" (mangle m) f.name
let is_record (t : Cdef.ctype) = match t.d with Cdef.Rec _ -> true | _ -> false
let python_decl ~cpp (f : Cdef.fn) name =
  let params = (if is_record f.ret then [ "void* result" ] else [])
               @ List.mapi (fun i t -> if is_record t then Printf.sprintf "const void* a%d" i else Cdef.declare_as ~cpp t (Printf.sprintf "a%d" i)) f.args in
  Printf.sprintf "%s(%s)" (Cdef.declare_as ~cpp (if is_record f.ret then Cdef.void else f.ret) name) (if params = [] then "void" else String.concat ", " params)

(* What calls the functions of a library opened by ffi.dlopen: a wrapper for each type of function the cdef
   declares, which takes the function first, a cdata of its pointer type. [callers]: those types, each as a
   function whose name is made of the type (mangle_type); [with_callee]: with that first parameter *)
let caller (f : Cdef.fn) = { f with name = mangle_type (Cdef.show (Cdef.plain (Cdef.Fn (f.ret, f.args)))) }
let callers (m : cmod) =
  List.fold_left (fun acc f -> let c = caller f in if List.exists (fun (d : Cdef.fn) -> d.name = c.name) acc then acc else c :: acc) [] m.fns
  |> List.rev
let with_callee (f : Cdef.fn) = { f with args = fn_ptr f :: f.args }
(* The module's functions, for ffi.dlopen (snakehead::ffi::LibraryType) *)
let library_cpp (m : cmod) = Printf.sprintf "ffi_library_%s_" (mangle m)

(* Whether [f] passes or returns a struct by value: its call goes through a C function of the
   module's unit ([by_value_c]), since the generated C++ does not know the struct. That function
   takes the function to call, where to write a struct result, and the arguments, each struct by
   its address. *)
let by_value (f : Cdef.fn) = List.exists (fun (t : Cdef.ctype) -> match t.d with Cdef.Rec _ -> true | _ -> false) (f.ret :: f.args)
let by_value_c (m : cmod) (f : Cdef.fn) = Printf.sprintf "snakehead_ffi_by_value_%s_%s" (mangle m) f.name
let by_value_decl ~cpp (m : cmod) (f : Cdef.fn) =
  let is_record (t : Cdef.ctype) = match t.d with Cdef.Rec _ -> true | _ -> false in
  Printf.sprintf "%s(void (*fn)(void)%s%s)"
    (Cdef.declare_as ~cpp (if is_record f.ret then Cdef.void else f.ret) (by_value_c m f))
    (if is_record f.ret then ", void* result" else "")
    (String.concat "" (List.mapi (fun i t ->
         ", " ^ if is_record t then Printf.sprintf "const void* a%d" i else Cdef.declare_as ~cpp t (Printf.sprintf "a%d" i)) f.args))

let by_value_def (m : cmod) (f : Cdef.fn) =
  let spell = Cdef.c_name in
  let call = Printf.sprintf "((%s)fn)(%s)" (fn_type ~cpp:false f "")
      (String.concat ", " (List.mapi (fun i t -> if is_record t then Printf.sprintf "*(const %s*)a%d" (spell t) i else Printf.sprintf "a%d" i) f.args)) in
  Printf.sprintf "%s { %s%s; }" (by_value_decl ~cpp:false m f)
    (match f.ret.d with Cdef.Rec _ -> Printf.sprintf "*(%s*)result = " (spell f.ret) | Cdef.Void -> "" | _ -> "return ") call

(* The C type [t], noted in types_made for the module [cname]. *)
let rec note_type cname (t : Cdef.ctype) =
  let made () = Option.value (Hashtbl.find_opt types_made cname) ~default:[] in
  if not (List.exists (fun u -> type_cpp u = type_cpp t) (made ())) then begin
    (match t.d with Cdef.Ptr b | Cdef.Arr (b, _) -> note_type cname b | _ -> ());
    Hashtbl.replace types_made cname (made () @ [ t ])
  end

(* The C name of the stand-in of a looked-up function on Windows (one per function name in the
   program: the linker takes one /alternatename per symbol), and of its pointer, which stands in
   for the import's (__imp_f, a function the header declares __declspec(dllimport)). *)
let absent_c (f : Cdef.fn) = "snakehead_ffi_absent_" ^ f.name
let absent_ptr_c (f : Cdef.fn) = "snakehead_ffi_absent_ptr_" ^ f.name

(* The looked-up module of the program that defines [f]'s stand-in: the first, by name, that
   declares it ([m] itself when it is not one of the program's, as in a test). *)
let absent_owner (m : cmod) (f : Cdef.fn) =
  match List.find_opt (fun o -> looked_up o && List.exists (fun (g : Cdef.fn) -> g.name = f.name) o.fns) (used ()) with
  | Some o -> o.mname = m.mname
  | None -> true

(* [f]'s declaration with const on what its pointers point to added or left out in every way: a
   cdef that writes `char *` where the header has `const char *` (or the other way round) builds
   with cffi, whose own C calls the function, so it does here. Only the cdef's own spelling for
   one with many pointers. *)
let rec type_variants (m : cmod) (t : Cdef.ctype) : Cdef.ctype list =
  (* (a typedef that is const itself, `typedef const int c;`: const c is the same type) *)
  let const_alias (b : Cdef.ctype) = match b.alias with
    | Some n -> (match Hashtbl.find_opt m.env.typedefs n with Some (t : Cdef.ctype) -> t.const | None -> true)
    | None -> false in
  match (t.alias, t.d) with
  | None, Cdef.Ptr b ->
    let bs = type_variants m b in
    let bs = match b.d with
      | (Cdef.Void | Cdef.Scalar _ | Cdef.Rec _ | Cdef.Ptr _) when not (b.const && const_alias b) ->
        List.concat_map (fun (b : Cdef.ctype) -> [ b; { b with const = not b.const } ]) bs
      | _ -> bs in
    List.map (fun b -> { t with d = Cdef.Ptr b }) bs
  | _ -> [ t ]
let const_variants (m : cmod) (f : Cdef.fn) : Cdef.fn list =
  let variants = type_variants m in
  let all = List.fold_right (fun t acc -> List.concat_map (fun v -> List.map (fun r -> v :: r) acc) (variants t)) (f.ret :: f.args) [ [] ] in
  if List.length all > 64 then [ f ]
  else List.map (function ret :: args -> { f with ret; args } | [] -> f) all

(* The C translation unit of [m]: set_source's code (with the real header), a check of each
   typedef and declaration against the header (a cdef that does not match it is a compile
   error, which names its line in the build file), and the functions' slots, which
   Lower.Ffi_cpp reaches as extern "C" pointers. Compiled as C, it is the only unit that sees
   the library's header.

   A function's slot is the address of what this unit sees under its name. In a linked module
   that is the function. In a looked-up module the slot is where a call goes when no library
   has the function (Lower.Ffi_cpp): every function of the cdef that cffi can call is callable,
   on every system. That is a function this unit or the linked program defines: set_source's
   code, an inline function of the header, the C runtime (which GetProcAddress does not find in
   a library, where Linux's dlsym does). For the rest the slot is null on ELF and Mach-O (a
   weak reference) and a stand-in on Windows (/alternatename, the linker's fallback for a
   symbol nothing defines), which raises the same AttributeError. *)
let c_unit_of (m : cmod) csource =
  let b = Buffer.create 1024 in
  let p fmt = Printf.bprintf b fmt in
  let spell = Cdef.c_name in
  let file = Filename.basename m.build_file in
  p "/* The C of %s, which cffi generates from %s: written by snakehead; do not edit. */
" m.mname m.build_file;
  p "/* as Python.h, which cffi's C includes first: everything the system declares */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

";
  p "/* set_source's code */
%s

" csource;
  p "/* the cdef, checked against the declarations above */
";
  List.iter (fun (t : Cdef.tdef) ->
      let declared = Cdef.declare_as ~cpp:false t.base t.tname in
      let one, other = match t.base.d with
        | Cdef.Scalar _ -> (Printf.sprintf "(%s)0" t.tname, spell t.base)
        | _ -> (Printf.sprintf "(%s *)0" t.tname, spell (Cdef.plain (Cdef.Ptr t.base))) in
      p "_Static_assert(_Generic(%s, %s: 1, default: 0), \"%s:%d: the cdef declares typedef %s, which the header declares otherwise\");
"
        one other file t.tloc.line declared) m.tdefs;
  (* each struct's size and offsets, for the generated C++; its members' types against the
     header's; and unless the cdef leaves some out, its size and offsets against those of the
     same struct made of the cdef's members alone, so that one it forgot is found *)
  List.iter (fun (r : Cdef.record) ->
      let ms = Option.value r.members ~default:[] in
      p "const size_t %s[] = { sizeof(%s)%s };
" (layout_c r) r.rname
        (String.concat "" (List.map (fun (f : Cdef.member) -> Printf.sprintf ", offsetof(%s, %s)" r.rname f.mname) ms));
      List.iter (fun (f : Cdef.member) ->
          let one (t : Cdef.ctype) =
            let pointer t = spell (Cdef.plain (Cdef.Ptr t)) in
            pointer t :: (match t.d with Cdef.Arr _ -> [] | _ when t.const && t.alias <> None -> [] | _ -> [ pointer { t with const = not t.const } ]) in
          let types = List.concat_map one (type_variants m f.mty) in
          p "_Static_assert(_Generic(&((%s*)0)->%s, %s, default: 0), \"%s:%d: the cdef declares %s in %s, which the header declares otherwise\");
"
            r.rname f.mname (String.concat ", " (List.map (fun t -> t ^ ": 1") types)) file f.mloc.line
            (Cdef.declare_as ~cpp:false f.mty f.mname) r.rname) ms;
      if not r.partial then begin
        let same = Printf.sprintf "%s snakehead_ffi_same_%s" (if r.union then "union" else "struct") (mangle_type r.rname) in
        p "%s { %s };
" same (String.concat " " (List.map (fun (f : Cdef.member) -> Cdef.declare_as ~cpp:false f.mty f.mname ^ ";") ms));
        p "_Static_assert(sizeof(%s) == sizeof(%s)%s, \"%s:%d: %s has other members in the header: declare them all, or end the cdef's with ...;\");
" same r.rname
          (String.concat "" (List.map (fun (f : Cdef.member) -> Printf.sprintf " && offsetof(%s, %s) == offsetof(%s, %s)" same f.mname r.rname f.mname) ms))
          file r.rloc.line r.rname
      end) m.records;
  (* an enum's type: its size, and its sign where the compiler gives it one by its values *)
  List.iter (fun (e : Cdef.enum_) ->
      p "_Static_assert(sizeof(%s) == sizeof(int), \"%s:%d: %s is not the size of an int\");
" e.ename file e.eloc.line e.ename;
      p "#if !defined(_MSC_VER)
_Static_assert(((%s)-1 < 0) == %d, \"%s:%d: %s\");
#endif
"
        e.ename (if e.signed then 1 else 0) file e.eloc.line
        (if e.signed then "the cdef gives " ^ e.ename ^ " a negative value, which the header does not"
         else e.ename ^ " has a negative value in the header: write one of them in the cdef")) m.enums;
  List.iter (fun (c : Cdef.const) ->
      match c.value with
      | Some v ->
        p "_Static_assert((%s) == %s && ((%s) < 0) == %d, \"%s:%d: the cdef says %s is %Ld, which the header defines otherwise\");
"
          c.cname (if v = Int64.min_int then "(-9223372036854775807LL - 1)" else Printf.sprintf "(%LdLL)" v) c.cname (if Int64.compare v 0L < 0 then 1 else 0)
          file c.cloc.line c.cname v
      | None when c.ctype <> None ->
        let t = Option.get c.ctype in
        p "void %s(void* to) { *(%s)to = (%s); }
" (const_c m c) (spell (Cdef.plain (Cdef.Ptr t))) c.cname
      | None ->
        (* (| 0: an integer, or it does not compile, as cffi checks it) *)
        p "unsigned long long %s(int* negative) { *negative = (%s) < 0; return (unsigned long long)((%s) | 0); }
"
          (const_c m c) c.cname c.cname) m.consts;
  (* a function the header defines as a macro (deflateInit): called by its name. In a looked-up
     module on ELF alone, where the link takes the library for what the macro calls (Build) *)
  if looked_up m then p "#if !defined(_WIN32) && !defined(__APPLE__)
#define SNAKEHEAD_FFI_MACROS
#endif
"
  else p "#define SNAKEHEAD_FFI_MACROS
";
  List.iter (fun (f : Cdef.fn) ->
      let params = List.mapi (fun i t -> Cdef.declare_as ~cpp:false t (Printf.sprintf "a%d" i)) f.args in
      p "#if defined(SNAKEHEAD_FFI_MACROS) && defined(%s)
static %s(%s) { %s%s(%s); }
const unsigned char %s = 1;
#else
const unsigned char %s = 0;
" f.name (Cdef.declare_as ~cpp:false f.ret (macro_c f))
        (match params with [] -> "void" | ps -> String.concat ", " ps)
        (if f.ret.d = Cdef.Void then "" else "return ") f.name
        (String.concat ", " (List.mapi (fun i _ -> Printf.sprintf "a%d" i) f.args)) (is_macro_c m f) (is_macro_c m f);
      p "_Static_assert(_Generic(&%s, %s, default: 0), \"%s:%d: the cdef declares %s, which the header declares otherwise\");
#endif
"
        f.name (String.concat ", " (List.map (fun v -> fn_type ~cpp:false v "" ^ ": 1") (const_variants m f)))
        file f.floc.line (fn_type ~cpp:false f f.name)) m.fns;
  List.iter (fun (f : Cdef.fn) ->
      if by_value f then p "%s
" (by_value_def m f)) m.fns;
  if defines_callbacks m then begin
    p "
/* the functions of extern \"Python\": each calls the program's */
void snakehead_ffi_no_python(const char* mod, const char* name);
";
    List.iter (fun (c : Cdef.callback) ->
        let f = c.cfn in
        p "%s = 0;
" (python_decl ~cpp:false f (Printf.sprintf "(*%s)" (python_c m f)));
        let args = List.mapi (fun i t -> if is_record t then Printf.sprintf "&a%d" i else Printf.sprintf "a%d" i) f.args in
        let ps = List.mapi (fun i t -> Cdef.declare_as ~cpp:false t (Printf.sprintf "a%d" i)) f.args in
        let returns = f.ret.d <> Cdef.Void in
        let call extra = Printf.sprintf "%s(%s);" (python_c m f) (String.concat ", " (extra @ args)) in
        p "%s%s(%s)
{
" (if c.exported then "" else "static ") (Cdef.declare_as ~cpp:false f.ret f.name) (if ps = [] then "void" else String.concat ", " ps);
        if returns then p "    static %s;
" (Cdef.declare_as ~cpp:false f.ret "none");
        p "    if (%s == 0) {
        snakehead_ffi_no_python(\"%s\", \"%s\");
        return%s;
    }
" (python_c m f) m.mname f.name (if returns then " none" else "");
        if is_record f.ret then p "    %s = none;
    %s
    return result;
" (Cdef.declare_as ~cpp:false f.ret "result") (call [ "&result" ])
        else p "    %s%s
" (if returns then "return " else "") (call []);
        p "}
const void* const %s = (const void*)&%s;
" (python_address_c m f) f.name) m.callbacks
  end;
  if not (looked_up m) then begin
    p "
/* the functions, linked */
";
    List.iter (fun (f : Cdef.fn) ->
        let slot = fn_type ~cpp:false f ("const " ^ slot_c m f) in
        p "#if defined(%s)
%s = &%s;
#else
%s = (%s)&%s;
#endif
" f.name slot (macro_c f) slot (fn_type ~cpp:false f "") f.name) m.fns
  end
  else begin
    p "
/* the functions no library has, if this unit or the program defines them */
";
    p "#if defined(_WIN32)
";
    p "void snakehead_host_fault(const char* kind, const char* text, size_t size);
";
    List.iter (fun (f : Cdef.fn) ->
        if absent_owner m f then begin
          let params = List.mapi (fun i t -> Cdef.declare_as ~cpp:false t (Printf.sprintf "a%d" i)) f.args in
          let ret = spell f.ret in
          let text = Printf.sprintf "cffi library '%s' has no function '%s': its libraries do not define it" m.mname f.name in
          p "%s %s(%s)
{
" ret (absent_c f) (match params with [] -> "void" | ps -> String.concat ", " ps);
          List.iteri (fun i _ -> p "    (void)a%d;
" i) f.args;
          p "    snakehead_host_fault(\"AttributeError\", \"%s\", %d);
" text (String.length text);
          (match f.ret.d with
           | Cdef.Void -> ()
           | Cdef.Rec _ -> p "    static %s r;
    return r;
" (spell f.ret)
           | _ -> p "    return (%s)0;
" (spell f.ret));
          p "}
%s = &%s;
" (fn_type ~cpp:false f ("const " ^ absent_ptr_c f)) (absent_c f);
          p "#pragma comment(linker, \"/alternatename:%s=%s\")
" f.name (absent_c f);
          p "#pragma comment(linker, \"/alternatename:__imp_%s=%s\")
" f.name (absent_ptr_c f)
        end;
        p "%s = (%s)&%s;
" (fn_type ~cpp:false f ("const " ^ slot_c m f)) (fn_type ~cpp:false f "") f.name) m.fns;
    p "#else
";
    List.iter (fun (f : Cdef.fn) ->
        let r = "snakehead_ffi_ref_" ^ f.name in
        let args = match f.args with [] -> "void" | ts -> String.concat ", " (List.map spell ts) in
        let slot = fn_type ~cpp:false f ("const " ^ slot_c m f) in
        p "#if defined(SNAKEHEAD_FFI_MACROS) && defined(%s)
%s = &%s;
#else
" f.name slot (macro_c f);
        p "static %s %s(%s) __attribute__((weakref(\"%s\")));
" (spell f.ret) r args f.name;
        p "%s = &%s;
#endif
" slot r) m.fns;
    p "#endif
"
  end;
  Buffer.contents b

(* The C translation unit of a module without C source (by_dlopen): the structs as the cdef declares
   them, whose layout the C compiler gives, and the calls that pass one by value. No header says
   whether the library has them so. *)
let c_unit_no_source (m : cmod) =
  let b = Buffer.create 1024 in
  let p fmt = Printf.bprintf b fmt in
  let fns = List.map (fun (f : Cdef.fn) -> { f with ret = Cdef.bare f.ret; args = List.map Cdef.bare f.args }) (List.filter by_value (callers m)) in
  p "/* The C of %s, which cffi reads from %s: written by snakehead; do not edit. */\n" m.mname m.build_file;
  p "#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n\n/* the cdef's structs, those members name first */\n";
  let seen = Hashtbl.create 8 in
  let tag (r : Cdef.record) =
    let word = if r.union then "union" else "struct" in
    if String.starts_with ~prefix:(word ^ " ") r.rname then r.rname else word ^ " snakehead_ffi_tag_" ^ mangle_type r.rname in
  let rec declare (t : Cdef.ctype) = match t.d with
    | Cdef.Rec r when not (Hashtbl.mem seen r.rname) ->
      Hashtbl.replace seen r.rname ();
      p "%s;\n" (tag r);
      if tag r <> r.rname then p "typedef %s %s;\n" (tag r) r.rname;
      List.iter (fun (f : Cdef.member) -> declare f.mty) (Option.value r.members ~default:[])
    | Cdef.Ptr t | Cdef.Arr (t, _) -> declare t
    | Cdef.Fn (r, xs) -> List.iter declare (r :: xs)
    | Cdef.Rec _ | Cdef.Void | Cdef.Scalar _ -> () in
  List.iter (fun r -> declare (Cdef.plain (Cdef.Rec r))) m.records;
  List.iter (fun (f : Cdef.fn) -> List.iter declare (f.ret :: f.args)) fns;
  List.iter (fun (r : Cdef.record) ->
      let ms = Option.value r.members ~default:[] in
      p "%s { %s };\n" (tag r) (String.concat " " (List.map (fun (f : Cdef.member) -> Cdef.declare_as ~cpp:false (Cdef.bare f.mty) f.mname ^ ";") ms));
      p "const size_t %s[] = { sizeof(%s)%s };\n" (layout_c r) r.rname
        (String.concat "" (List.map (fun (f : Cdef.member) -> Printf.sprintf ", offsetof(%s, %s)" r.rname f.mname) ms))) m.records;
  List.iter (fun (f : Cdef.fn) -> p "%s\n" (by_value_def m f)) fns;
  Buffer.contents b

let c_unit (m : cmod) = match m.csource with Some c -> c_unit_of m c | None -> c_unit_no_source m
