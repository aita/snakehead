(* SPDX-License-Identifier: MIT *)
(* What the compiler made of the standard modules, kept in files from one run of it to the next (docs/design/check-cache.md, 13):
   for each module its tree as the loader leaves it, what its loading told the rest of the compiler, and which of its
   bodies are known to pass. A program that imports the module takes them (Front_load.load_unit, Unchanged.note) and neither parses
   nor rewrites it, nor checks its bodies while types are inferred.

   Nothing of a program is ever in a file: each is written by a process of its own, `snakehead library-unit`, which loads the
   standard module and nothing else. A program whose own code changes what a standard module becomes (it assigns one's class
   attribute, say: Front_units.kept_key) finds no such variant and makes the module as if there were no files.

   A file is of one compiler, one stdlib/ and one set of the options that a module's tree goes by: these are the directory's name
   ([setting]). In it is the digest of the module's source, and of what it was made with of each module that it
   imports; one that does not fit, or does not read back, counts as none. The files are OCaml's Marshal: only the compiler
   that wrote one reads it, from the user's cache or beside itself.

   SNAKEHEAD_LIBRARY_STORE=0: without. =verify: every standard module is made as without, compared with what is kept, and a
   difference is told of as an internal error (tests/library_store_test.py). *)

module Unix = Host_unix

let wish = lazy (Sys.getenv_opt "SNAKEHEAD_LIBRARY_STORE")
let verified = lazy (Lazy.force wish = Some "verify")

(* -- the settings ------------------------------------------------------------------------------------------- *)

(* The options that a standard module's tree goes by, but for those that a program sets while it is loaded (Front_units.kept_key).
   They are given to the process that makes the files. *)
type options = { bigint : bool; bits : int; native_bits : int; files : bool; web : bool; target : string option; threads : bool; loops : bool }

let options ~files =
  Syntax.{ bigint = !Int_mode.bigint; bits = !Int_mode.bits; native_bits = !Int_mode.native_bits; files; web = !Ffi.web;
           target = !Implicit_import.target; threads = !Threads.always; loops = !Typed_loops.enabled }

let set_options (o : options) =
  Syntax.Int_mode.bigint := o.bigint; Syntax.Int_mode.bits := o.bits; Syntax.Int_mode.native_bits := o.native_bits;
  Ffi.web := o.web; Syntax.Implicit_import.target := o.target; Syntax.Threads.always := o.threads; Typed_loops.enabled := o.loops

(* (an option's text, a word each) *)
let options_text (o : options) =
  String.concat "," [ string_of_bool o.bigint; string_of_int o.bits; string_of_int o.native_bits; string_of_bool o.files; string_of_bool o.web;
                      (match o.target with Some t -> "for " ^ t | None -> ""); string_of_bool o.threads; string_of_bool o.loops ]
let options_of_text s : options =
  match String.split_on_char ',' s with
  | [ bigint; bits; native_bits; files; web; target; threads; loops ] ->
    { bigint = bool_of_string bigint; bits = int_of_string bits; native_bits = int_of_string native_bits; files = bool_of_string files; web = bool_of_string web;
      target = (if target = "" then None else Some (String.sub target 4 (String.length target - 4))); threads = bool_of_string threads; loops = bool_of_string loops }
  | _ -> failwith "library-unit: the options"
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
  String.sub (Digest.to_hex (Digest.string (String.concat "\n" (!compiler :: options_text o :: Lazy.force listing :: environment ())))) 0 24

(* The options of the program being loaded, None: nothing is taken from files ([start]) *)
let current : (options * string Lazy.t) option ref = ref None   (* with the directory's name, for a program that imports a standard module *)

(* Whether this compiler can read the files, whose values are of every type (Driver.Library_bytes) *)
let reads = ref false

(* A program is about to be loaded. [ordinary]: no prompt, no loaded module and nothing else that is loaded another way *)
let start ~files ~ordinary =
  current := if ordinary && !reads && !compiler <> "" && !roots <> [] && Lazy.force wish <> Some "0" then (let o = options ~files in Some (o, lazy (dir_name o))) else None

(* -- the files' types (what they are made of and read by: Driver.Library_bytes) ----------------------------- *)

(* What a module told: its entries of the tables that Driver.Library_bytes names, the attributes without an order (Dynamic.not_in_order), whether it
   has a := *)
type place = string * Syntax.Ast.loc
type entries = {
  ignores : (string * Syntax.Diag.ignore_ list) list; own : (string * Syntax.Diag.settings) list; words : (string * Syntax.Options.word list) list;
  shown_names : (string * string) list; constant_of : (string * (string * string)) list; of_methods : (place * Syntax.Ast.stmt list) list;
  none_params : place list; of_def : (place * Syntax.Read_params.made) list; unhinted : place list; generated : place list;
  passes_on : place list; source_names : ((string * string * int) * string) list; alone : string list;
  attr_places : ((string * string * string) * Syntax.Ast.loc) list; attr_values : ((string * string * string) * Syntax.Ast.expr) list;
  loops_made : (string * int * int) list; own_enums : ((string * string) * (string * string) list) list; flag_enums : (string * string) list; enum_values : ((string * string) * [ `Int | `Float | `Str ]) list; protocol_names : (string * string) list }
let no_entries = { ignores = []; own = []; words = []; shown_names = []; constant_of = []; of_methods = []; none_params = []; of_def = []; unhinted = []; generated = [];
                   passes_on = []; source_names = []; alone = []; attr_places = []; attr_values = []; loops_made = []; own_enums = []; flag_enums = []; enum_values = []; protocol_names = [] }
type told = { entries : entries; unordered : (string * string list) list; walrus : bool }

(* A module's file, with what the loader keeps of it (Front_units.kept) as ['k] and what is known of its bodies (Unchanged) as ['b]. [variants]: []
   for a module that is made with each program (one of an import cycle). [dir]: stdlib/ as it was named then *)
type ('k, 'b) file = { source : string; dir : string; variants : 'k list; bodies : 'b list }

let extension = ".unit"
let path_in root dir cname = Filename.concat (Filename.concat root dir) (cname ^ extension)
