(* The names the tools look for: environment variables, the project file, the hints record,
   a stub's suffix and the language module. Everything is written under these names
   only. *)

(* An environment variable (SNAKEHEAD...). *)
let getenv name =
  match Sys.getenv_opt name with
  | Some _ as v -> v
  | None ->
    let p = "SNAKEHEAD" in
    let n = String.length p in
    if String.length name >= n && String.sub name 0 n = p then
      Sys.getenv_opt ("SNAKEHEAD" ^ String.sub name n (String.length name - n))
    else None

(* The project file, in the order a directory is searched. *)
let project_files = [ "snakehead.build" ]

(* The record of written hints. *)
let hints_files = [ "snakehead.hints" ]

(* A stub generator's input file. *)
let is_stubspec path = Filename.check_suffix path ".snkstub"

(* The module a program imports the language part from: `import snakehead`. *)
let is_language_module m = m = "snakehead"
