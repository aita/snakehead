(* SPDX-License-Identifier: MIT *)
(* The loader (Front): what is kept of each module from one load of the program to the next, and what a program that
   loads modules while it runs gives them. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Front_find
open Front_scopes

(* Whether module [m] is still being loaded by a module that [u]'s loading started (a package
   whose __init__.py imports the submodule [u]): not [u] itself. *)
let still_loading (st : state) (u : unit_) m = m <> u.pyname && List.mem m st.stack

(* The modules whose `if TYPE_CHECKING:` imports are being loaded *)
let loading_types : string list ref = ref []

(* Whether [m], still being loaded, is so for the types of its `if TYPE_CHECKING:` block alone: when the
   program runs, none of its imports leads to [u], so that it is whole where [u] asks *)
let for_types_alone (st : state) (u : unit_) m =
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
let submodules_of_loading (st : state) (u : unit_) absolute (names : A.alias list) =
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
let enum_twin (st : state) m =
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
