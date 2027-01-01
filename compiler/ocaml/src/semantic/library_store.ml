(* SPDX-License-Identifier: MIT *)
(* What the compiler made of the standard modules, kept in files from one run of it to the next (docs/design/check-cache.md, 13):
   for each module its tree as the loader leaves it, what its loading told the rest of the compiler, and which of its
   bodies are known to pass. A program that imports the module takes them (Front.load_unit, Unchanged.note) and neither parses
   nor rewrites it, nor checks its bodies while types are inferred.

   Nothing of a program is ever in a file: each is written by a process of its own, `snakehead library-unit`, which loads the
   standard module and nothing else. A program whose own code changes what a standard module becomes (it assigns one's class
   attribute, say: Front.kept_key) finds no such variant and makes the module as if there were no files.

   A file is of one compiler, one stdlib/ and one set of the options that a module's tree goes by: these are the directory's name
   ([setting]). In it is the digest of the module's source, and of what it was made with of each module that it
   imports; one that does not fit, or does not read back, counts as none. The files are OCaml's Marshal: only the compiler
   that wrote one reads it, from the user's cache or beside itself.

   SNAKEHEAD_LIBRARY_STORE=0: without. =verify: every standard module is made as without, compared with what is kept, and a
   difference is told of as an internal error (tests/library_store_test.py). *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let wish = lazy (Sys.getenv_opt "SNAKEHEAD_LIBRARY_STORE")
let verified = lazy (Lazy.force wish = Some "verify")

(* -- the settings ------------------------------------------------------------------------------------------- *)

(* The options that a standard module's tree goes by, but for those that a program sets while it is loaded (Front.kept_key).
   They are given to the process that makes the files. *)
type options = { bigint : bool; bits : int; native_bits : int; files : bool; web : bool; target : string option; threads : bool; loops : bool }

let options ~files =
  Syntax.{ bigint = !Int_mode.bigint; bits = !Int_mode.bits; native_bits = !Int_mode.native_bits; files; web = !Ffi.web;
           target = !Implicit_import.target; threads = !Threads.always; loops = !Typed_loops.enabled }

let set_options (o : options) =
  Syntax.Int_mode.bigint := o.bigint; Syntax.Int_mode.bits := o.bits; Syntax.Int_mode.native_bits := o.native_bits;
  Ffi.web := o.web; Syntax.Implicit_import.target := o.target; Syntax.Threads.always := o.threads; Typed_loops.enabled := o.loops

let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))
let of_hex s = String.init (String.length s / 2) (fun i -> Char.chr (int_of_string ("0x" ^ String.sub s (2 * i) 2)))
let options_text (o : options) = hex (Marshal.to_string o [])
let options_of_text s : options = Marshal.from_string (of_hex s) 0

(* What the environment sets of the passes. (Those that only show something are left out.) *)
let shows = [ "SNAKEHEAD_CHECK_AGAIN"; "SNAKEHEAD_CHECK_STATS"; "SNAKEHEAD_DYNAMIC_WHY"; "SNAKEHEAD_FLOW_SHOW"; "SNAKEHEAD_FLOW_STATS"; "SNAKEHEAD_FLOW_WHY";
              "SNAKEHEAD_INFER_STATS"; "SNAKEHEAD_GIVEN" ]
let passes_set = [ "ANY_HINTS"; "APART"; "FLOW"; "HELD_TABLES"; "INFER_RESTART"; "LATE_FIELDS"; "NUMBERS"; "SPLIT_OBJECTS"; "TYPED_LOOPS"; "TYPE_COPIES"; "UNIONS"; "VALUE_CLASSES" ]
let environment () =
  List.sort compare (List.filter (fun l ->
      let name = List.hd (String.split_on_char '=' l) in
      not (List.mem name shows) && List.exists (fun p -> String.starts_with ~prefix:("SNAKEHEAD_" ^ p) name) passes_set) (Array.to_list (Unix.environment ())))

(* The names of the files of stdlib/ (a module that is new there may come in the place of a name that was none), and the text of its
   build file for C functions *)
let listing = lazy (
  match Lazy.force Stdmods.dir with
  | None -> ""
  | Some dir ->
    let rec names d = List.concat_map (fun f ->
        let p = d ^ "/" ^ f in
        if Filename.check_suffix f ".py" then [ f ] else if not (String.contains f '.') && f <> "__pycache__" && Syntax.Seen.is_directory p then f :: names p @ [ "/" ] else [])
        (List.sort compare (Array.to_list (Syntax.Seen.readdir d))) in
    String.concat "\n" (names dir) ^ (match Stdmods.build_file "snakehead_system" with Some f when Syntax.Seen.file_exists f -> Digest.to_hex (Digest.string (Syntax.Seen.read_file f)) | _ -> ""))

(* -- where the files are ------------------------------------------------------------------------------------ *)

(* The digest of the compiler's own source and the OCaml that compiled it (cli/dune): "" where nobody gave it, and nothing is kept *)
let compiler = ref ""
(* The directories of the settings, those that are only read first; the last is written to if [writable] *)
let roots : string list ref = ref []
(* How the files of a module that has none are made: a process of the compiler, by the module's name (Driver.Library_units). False: it
   could not *)
let make : (options -> string -> bool) ref = ref (fun _ _ -> false)

(* Told of the directory that a file was read from (the user's cache keeps what is used) *)
let used : (string -> unit) ref = ref ignore

let dir_name (o : options) =
  String.sub (Digest.to_hex (Digest.string (String.concat "\n" (!compiler :: Marshal.to_string o [] :: Lazy.force listing :: environment ())))) 0 24

(* The options of the program being loaded, None: nothing is taken from files ([start]) *)
let current : (options * string Lazy.t) option ref = ref None   (* with the directory's name, for a program that imports a standard module *)

(* A program is about to be loaded. [ordinary]: no prompt, no loaded module and nothing else that is loaded another way *)
let start ~files ~ordinary =
  current := if ordinary && !compiler <> "" && !roots <> [] && Lazy.force wish <> Some "0" then (let o = options ~files in Some (o, lazy (dir_name o))) else None

(* -- what a module's loading tells --------------------------------------------------------------------------- *)

(* Whose entries of a table are the module's: by its file, by its C++ name, or by the names that its tree has ([defs]: those of its defs) *)
type who = { file : string; cname : string; names : (string, unit) Hashtbl.t; defs : (string, unit) Hashtbl.t }
type table = Table : { table : ('k, 'v) Hashtbl.t; mine : who -> 'k -> bool } -> table

(* The tables that a load fills as it rewrites a module, and that no pass fills again from the tree that it left. Those that Front.take_kept
   fills are not here, nor what only the pass that is running reads. One that is missing is found by tests/library_store_test.py, which compares all that the compiler holds. *)
let tables =
  let by_file w (f, _) = f = w.file and by_module w (m, _) = m = w.cname and by_file3 w (f, _, _) = f = w.file and by_name w n = Hashtbl.mem w.names n in
  Syntax.[ Table { table = Diag.ignores; mine = (fun w f -> f = w.file) };
           Table { table = Diag.own; mine = (fun w f -> f = w.file) };
           Table { table = Options.modules; mine = (fun w f -> f = w.file) };
           Table { table = Diag.shown_names; mine = (fun w n -> by_name w n && not (String.starts_with ~prefix:"_snk_" n && (not (Hashtbl.mem w.defs n) || List.exists (fun (_, h) -> h = n) Attribute_hooks.(late :: methods)))) };   (* (one that the module only asks for, or has for objects of a class without it, is of the program's classes: stdlib/_dyn_attributes.py, _dyn_descriptors.py) *)
           Table { table = Class_consts.constant_of; mine = by_name };
           Table { table = Overloads.of_methods; mine = by_module };
           Table { table = Overloads.none_params; mine = by_file };
           Table { table = Read_params.of_def; mine = by_module };
           Table { table = Exit_args.unhinted; mine = by_file };
           Table { table = Ctxmgr.generated; mine = by_file };
           Table { table = Ctxmgr.passes_on; mine = by_file };
           Table { table = Ctxmgr.source_names; mine = by_file3 };
           Table { table = Made.alone; mine = by_name };
           Table { table = Dynamic.attr_places; mine = by_file3 };
           Table { table = Dynamic.attr_values; mine = by_file3 };
           Table { table = Dynamic.own_enums; mine = by_file };
           Table { table = Dynamic.flag_enums; mine = by_file };
           Table { table = Dynamic.enum_values; mine = by_file };
           Table { table = Typed_loops.made; mine = by_file3 };
           Table { table = Dyn_protocols.names; mine = by_module } ]

(* What a module told: the entries of each of [tables], the attributes without an order (Dynamic.not_in_order), whether it has a := *)
type told = { entries : (Obj.t * Obj.t) list list; unordered : (string * string list) list; walrus : bool }

let names_of ~defs (m : A.module_) =
  let t = Hashtbl.create 256 in
  let add n = Hashtbl.replace t n () in
  let expr (e : A.expr) = (match e.desc with
      | A.Name n | A.Attribute (_, n) -> add n
      | A.Call (_, _, ks) -> List.iter (fun (k : A.keyword) -> Option.iter add k.arg) ks
      | _ -> ()); e in
  let arguments (a : A.arguments) =
    List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec stmt (s : A.stmt) =
    ignore (Syntax.Ctxmgr.map_stmt expr s);
    match s.s with
    | A.FunctionDef f -> add f.fname; Hashtbl.replace defs f.fname (); arguments f.fargs; List.iter stmt f.body
    | A.ClassDef c -> add c.cname; List.iter stmt c.cbody
    | A.Import l | A.ImportFrom (_, l, _) -> List.iter (fun (a : A.alias) -> add a.aname; Option.iter add a.asname) l
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  t

let has_walrus (m : A.module_) =
  let found = ref false in
  List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.NamedExpr _ -> found := true | _ -> ()); e) s)) m.body;
  !found

let told ~file ~cname ~unordered (trees : A.module_ list) : told =
  let names = Hashtbl.create 256 and defs = Hashtbl.create 64 in
  List.iter (fun t -> Hashtbl.iter (Hashtbl.replace names) (names_of ~defs t)) trees;
  let who = { file; cname; names; defs } in
  { entries = List.map (fun (Table t) -> Hashtbl.fold (fun k v l -> if t.mine who k then (Obj.repr k, Obj.repr v) :: l else l) t.table []) tables;
    unordered;
    walrus = List.exists has_walrus trees }

let tell (t : told) =
  List.iter2 (fun (Table t) entries -> List.iter (fun (k, v) -> Hashtbl.replace t.table (Obj.obj k) (Obj.obj v)) entries) tables t.entries;
  List.iter (fun (n, xs) -> Dynamic.not_in_order n xs) t.unordered;
  if t.walrus then W.any_walrus := true

(* -- the files ------------------------------------------------------------------------------------------------ *)

(* A module's file, with what the loader keeps of it (Front.kept) as ['k] and what is known of its bodies (Unchanged) as ['b]. [variants]: []
   for a module that is made with each program (one of an import cycle). [dir]: stdlib/ as it was named then *)
type ('k, 'b) file = { source : string; dir : string; variants : 'k list; bodies : 'b list }

(* [v], a value of its own, with the paths in stdlib/ [from] as those of [dir], in it. (A file beside the compiler was made where Snakehead was
   packaged.) *)
let moved ~from ~dir (v : 'a) : 'a =
  let n = String.length from in
  let rec go o =
    if Obj.is_block o && Obj.tag o < Obj.no_scan_tag then
      for i = 0 to Obj.size o - 1 do
        let x = Obj.field o i in
        if Obj.is_block x && Obj.tag x = Obj.string_tag then begin
          let s : string = Obj.obj x in
          if String.starts_with ~prefix:from s then Obj.set_field o i (Obj.repr (dir ^ String.sub s n (String.length s - n)))
        end
        else go x
      done in
  go (Obj.repr v); v

(* A copy of [v] whose paths in stdlib/ do not say where that is *)
let anywhere (v : 'a) : 'a =
  moved ~from:(Option.value (Lazy.force Stdmods.dir) ~default:"") ~dir:"<stdlib>" (Marshal.from_string (Marshal.to_string v [ Marshal.No_sharing ]) 0)

let extension = ".unit"
let path_in root dir cname = Filename.concat (Filename.concat root dir) (cname ^ extension)

(* (a digest of the rest comes first) *)
let write ~path (f : ('k, 'b) file) =
  let body = Marshal.to_string f [] in
  let tmp = Printf.sprintf "%s.%d.new" path (Unix.getpid ()) in
  Out_channel.with_open_bin tmp (fun oc -> output_string oc (Digest.string body); output_string oc body);
  Sys.rename tmp path

let read path : ('k, 'b) file option =
  match In_channel.with_open_bin path In_channel.input_all with
  | exception Sys_error _ -> None
  | s ->
    if String.length s > 16 && String.sub s 0 16 = Digest.substring s 16 (String.length s - 16) then Some (Marshal.from_string s 16) else None

(* The files read, and those looked for in vain, by their name in the directory: a program may be loaded several times. Lifetime: the process *)
let known : (string * string, Obj.t option) Hashtbl.t = Hashtbl.create 16

(* The file of the standard module [pyname], read or made; None: there is none. [parts]: what of a variant has paths *)
let find ~(parts : 'k -> Obj.t list) ~pyname ~cname ~source_path : ('k, 'b) file option =
  match !current with
  | None -> None
  | Some (o, name) ->
    let name = Lazy.force name in
    let key = (name, cname) in
    match Hashtbl.find_opt known key with
    | Some f -> Option.map Obj.obj f
    | None ->
      let source = Digest.string (Syntax.Seen.read_file source_path) in
      let look () = List.find_map (fun r -> match read (path_in r name cname) with Some f when f.source = source -> !used (Filename.concat r name); Some f | _ -> None) !roots in
      let f = match look () with
        | Some f -> Some f
        | None -> if !make o pyname then look () else None in
      let dir = Option.value (Lazy.force Stdmods.dir) ~default:"" in
      Option.iter (fun f -> if f.dir <> dir then List.iter (fun v -> List.iter (fun p -> ignore (moved ~from:f.dir ~dir p)) (parts v)) f.variants) f;
      Hashtbl.replace known key (Option.map Obj.repr f);
      f
