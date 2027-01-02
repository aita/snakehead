(* SPDX-License-Identifier: MIT *)
(* The C++ of the standard modules that every development build takes, made once from the library alone
   (docs/design/check-cache.md, 7; Semantic.Library_apart): so that their objects are one set for all programs, and a program's own
   files are what a build compiles. *)

open Library_files

(* Those that no text can be of: they are written anew for each program (pickle has the names of its modules, Front_reach.reach; importlib and _snakehead_derive what it may
   load), are a build file, or stand for others where a target has no files *)
let left_out n =
  List.exists (fun p -> n = p || String.starts_with ~prefix:(p ^ ".") n)
    [ "pickle"; "importlib"; "_snakehead_derive"; "_snakehead_load"; "_snakehead_path"; "_snakehead_pickle"; "_snakehead_plain"; "_given_files"; "_given_subprocess"; "_given_tools"; "_given_urls"; "nofiles";
      "snakehead_test"; "snakehead_system_build" ]

(* (each that imports threading, or comes to it by what it imports, is one of a program with threads: [modules]) *)
(* (imported by those alone) *)
let parts = [ "concurrent"; "concurrent.futures._base"; "concurrent.futures.thread" ]

let modules (k : kind) =
  let dir = match Lazy.force Semantic.Stdmods.dir with Some d -> d | None -> failwith "the standard library (stdlib/) is not found" in
  let rec files package d =
    List.concat_map (fun f ->
        let p = Filename.concat d f in
        let name n = if package = "" then n else package ^ "." ^ n in
        if Sys.is_directory p then (if Sys.file_exists (Filename.concat p "__init__.py") then files (name f) p else [])
        else if f = "__init__.py" then [ (package, p) ]
        else if Filename.check_suffix f ".py" then [ (name (Filename.chop_suffix f ".py"), p) ] else [])
      (List.sort compare (Array.to_list (Sys.readdir d))) in
  let all = files "" dir in
  (* a module that is dynamic code, or comes to one by what it imports: with it a program has dynamic code *)
  (* (an import of a.b loads a) *)
  let rec packages n = n :: match String.rindex_opt n '.' with Some k -> packages (String.sub n 0 k) | None -> [] in
  let sources = Hashtbl.create 64 in
  let reading n path = match Hashtbl.find_opt sources n with
    | Some x -> x
    | None ->
      let source = Syntax.Parse.read_file path in
      let x = (source, Syntax.Parse.module_ source) in
      Hashtbl.replace sources n x; x in
  (* whether [is], of its source, holds of a module or of one that it comes to *)
  let comes_to is =
    let known = Hashtbl.create 64 in
    let rec found n = match Hashtbl.find_opt known n, List.assoc_opt n all with
    | Some d, _ -> d
    | None, None -> false
    | None, Some path ->
      Hashtbl.replace known n false;
      let source, tree = reading n path in
      let rec imports (s : Syntax.Ast.stmt) = (match s.s with
          | Import names -> List.map (fun (a : Syntax.Ast.alias) -> a.aname) names
          | ImportFrom (m, names, level) ->
            let rec above k p = if k = 0 then p else above (k - 1) (match String.rindex_opt p '.' with Some i -> String.sub p 0 i | None -> "") in
            let base = if level = 0 then "" else above (if Filename.basename path = "__init__.py" then level - 1 else level) n in
            let m = match m with Some m when base = "" -> m | Some m -> base ^ "." ^ m | None -> base in
            m :: List.map (fun (a : Syntax.Ast.alias) -> m ^ "." ^ a.aname) names
          | FunctionDef f -> List.concat_map imports f.body
          | ClassDef c -> List.concat_map imports c.cbody
          | _ -> []) @ List.concat_map (List.concat_map imports) (Syntax.Ast_walk.blocks s) in
      let d = is n source || List.exists found (List.concat_map packages (List.concat_map imports tree.body)) in
      Hashtbl.replace known n d; d in
    found in
  let dynamic = comes_to (fun _ source -> Semantic.Dynamic.is_dynamic_source source) and threaded = comes_to (fun n _ -> n = "threading") in
  List.filter_map (fun (n, _) ->
      if left_out n || List.mem n parts || ((not k.threads) && List.exists threaded (packages n)) || ((not k.dynamic) && List.exists dynamic (packages n)) then None else Some n) all

(* The library's first module. Its class does what any class of a user's may do where the library's code meets one: as a type argument, as
   what conforms to a Protocol. Each method keeps what it is given, calls what is not known and raises what it likes *)
let root_text (k : kind) =
  let b = Buffer.create 4096 in
  let line s = Buffer.add_string b s; Buffer.add_char b '\n' in
  line "from __future__ import annotations";
  line "from collections.abc import Callable";
  List.iter (fun m -> line ("import " ^ m)) (modules k);
  Buffer.add_string b {|

class Worst:
    def __init__(self) -> None:
        self.other: Worst | None = None

    def __eq__(self, other: object) -> bool:
        anything(self)
        return self is other

    def __hash__(self) -> int:
        anything(self)
        return 0

    def __lt__(self, other: Worst) -> bool:
        self.other = other
        anything(self)
        return False

    def __repr__(self) -> str:
        anything(self)
        return ""

    def __str__(self) -> str:
        anything(self)
        return ""

    def __fspath__(self) -> str:
        anything(self)
        return ""

    def write(self, s: str, /) -> int:
        anything(self)
        return 0

    def readinto(self, buffer: bytearray, /) -> int:
        buffers.append(buffer)
        anything(self)
        return 0

    def readable(self) -> bool:
        anything(self)
        return True

    def close(self) -> None:
        anything(self)

    def seek(self, pos: int, whence: int = 0, /) -> int:
        anything(self)
        return pos

    def tell(self) -> int:
        anything(self)
        return 0

    def _snk_redirect(self, which: int, on: bool, /) -> None:
        anything(self)


kept: list[Worst] = []
buffers: list[bytearray] = []
calls: list[Callable[[], None]] = []
raised: list[BaseException] = []


def anything(w: Worst) -> None:
    kept.append(w)
    for f in calls:
        f()
    if raised:
        raise raised.pop()


def met(w: Worst) -> None:
    held = [w]
    if w in held and w < held[0]:
        print(held, {w: 1}[w])
    for c in contextlib.closing(w), contextlib.closing(w):
        with c:
            pass
    with contextlib.redirect_stdout(w):
        print(os.fspath(w))
    print(hashlib.file_digest(w, "md5").hexdigest())
|};
  if List.mem "csv" (modules k) then line {|    csv.writer(w).writerow(["a"])|};
  Buffer.add_string b {|

if calls:
    met(Worst())
|};
  Buffer.contents b

(* The library's first module, which is in no file: beside stdlib/, so that the text names each file of the library as stdlib/... and is the
   same wherever Snakehead lies *)
let root () = match Lazy.force Semantic.Stdmods.dir with
  | Some d -> Filename.concat (Filename.dirname d) "snk_library.py"
  | None -> failwith "the standard library (stdlib/) is not found"

(* Makes the text of [k] in [dir]: of each unit its header, its source, its part of the source map and what the header declares; the list of
   the units; and at last the file that says that all are there *)
let make (k : kind) dir =
  Toolchain.mkdir_p dir;
  let path n = Filename.concat dir n in
  (try Sys.remove (path made_file) with Sys_error _ -> ());
  let root = root () and text = root_text k in
  let tree = Syntax.Parse.module_ text in
  Semantic.Front_units.given := (fun f -> if f = root then Some (text, tree) else None);
  Semantic.Library_apart.building := true;
  Opt.off := Opt.in_development;
  (* (of the library: nothing to mend for who builds) *)
  Syntax.Diag.warning_view := (fun _ -> None);
  let g = Build.generate ~project:Semantic.Project.empty root in
  (* (one whose code holds its file's name, which a program has from where it lies: that is each program's own) *)
  (* (the text of a source, in however many files) *)
  let source c = String.concat "" (List.map snd c) in
  let placed n = List.exists (fun (n', h, c) -> n = n' && (Build.contains h "\"stdlib/" || Build.contains (source c) "\"stdlib/")) g.headers in
  let space = "::" ^ Hir.namespace_of g.root_name ^ "::" in
  List.iter (fun (n, h, c) ->
      if n <> g.root_name && (Build.contains h space || Build.contains (source c) space) then
        failwith ("internal error: the library's " ^ n ^ " names the class that stands for its users")) g.headers;
  let std n = n <> g.root_name && not (placed n) in
  List.iter (fun (n, h, c) ->
      if std n then begin
        Toolchain.write_file (path (n ^ ".hpp")) h;
        if c <> [] then Toolchain.write_file (path (n ^ ".cpp")) (source c);
        Toolchain.write_file (path (n ^ ".map")) (Build.map_of g.smap n);
        Option.iter (fun d -> Toolchain.write_file (path (n ^ ".declared")) (String.concat "\n" d)) (List.assoc_opt n g.declared)
      end) g.headers;
  let units = List.filter_map (fun (n, _, _) -> if std n then Some (String.concat " " ("unit" :: n :: Option.value (List.assoc_opt n g.imports) ~default:[])) else None) g.headers in
  let members = List.map (fun (m, u) -> "member " ^ m ^ " " ^ u) g.owners in
  Toolchain.write_file (path made_file) (String.concat "\n" ((Lazy.force key :: units) @ members) ^ "\n")
