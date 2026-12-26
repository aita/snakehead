(* SPDX-License-Identifier: MIT *)
(* snakehead test (docs/design/test-native.md): the program's test files, and the runner that a build of the program for
   them starts with.

   A test file is compiled to bytecode as a module that a program loads while it runs (`vm --module`). The program is one
   more module of dynamic code, written here: it imports the program's modules, which build(register=True) then gives
   the files that it loads, and calls each file's tests. It is in no file, but beside the program's first module, where
   the program's modules are found (Front.given).

   What a test file has that would not run is said, never left out: by [refused] of one test, or of the whole file. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module Front = Semantic.Front

let runner_name = "_snakehead_tests"

type kind = Runs | Refused of string  (** why *) | Bound  (** a name that something else than a def binds: a test if it can be called *)
type file = {
  path : string;
  name : string;  (** the module's *)
  tests : (string * kind) list;
  whole : string option;  (** why none of the file's tests can run *)
  imports : string list;  (** the names of the modules that it may import *)
  mentions : string list;  (** the private names in it *)
}

let is_test n = String.starts_with ~prefix:"test_" n

(* pytest's and unittest's functions around the tests of a file *)
let around = [ "setup_module"; "teardown_module"; "setup_function"; "teardown_function"; "setUpModule"; "tearDownModule" ]

let rec yields (s : A.stmt) =
  List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ -> true | _ -> false)) (W.own_exprs s)
  || List.exists (List.exists yields) (W.blocks s)

let function_kind (f : A.funcdef) =
  let a = f.fargs in
  let names = List.map (fun (x : A.arg) -> x.name) in
  let positional = names (a.posonlyargs @ a.args) in
  let required = List.filteri (fun i _ -> i < List.length positional - List.length a.defaults) positional
                 @ List.concat (List.map2 (fun n d -> if d = None then [ n ] else []) (names a.kwonlyargs) a.kw_defaults) in
  if f.is_async then Refused "it is a coroutine function"
  else if List.exists yields f.body then Refused "it is a generator function: a call would run nothing of it"
  else if required <> [] then Refused (Printf.sprintf "it takes arguments (%s), and there are no fixtures yet" (String.concat ", " required))
  else Runs

let read path =
  let name = Filename.remove_extension (Filename.basename path) in
  Syntax.Diag.file := path;
  let tree = Syntax.Parse.module_ (Syntax.Parse.read_file path) in
  Syntax.Diag.file := "";
  let tests = ref [] and whole = ref None and imports = ref [] and mentions = ref [] in
  let add n k = tests := List.filter (fun (m, _) -> m <> n) !tests @ [ (n, k) ] in
  let import m = if not (List.mem m !imports) then imports := m :: !imports in
  let mention n = if W.is_private n && not (List.mem n !mentions) then mentions := n :: !mentions in
  let rec target (e : A.expr) = match e.desc with
    | A.Name n when is_test n -> add n Bound
    | A.Tuple es | A.List es -> List.iter target es
    | _ -> () in
  let rec top (s : A.stmt) =
    match s.s with
    | A.FunctionDef f when is_test f.fname -> add f.fname (function_kind f)
    | A.FunctionDef f when List.mem f.fname around -> whole := Some (f.fname ^ "() is not run around the tests yet: call it from them")
    | A.ClassDef c ->
      let case (b : A.expr) = match b.desc with A.Name n | A.Attribute (_, n) -> String.ends_with ~suffix:"TestCase" n | _ -> false in
      let has_tests = List.exists (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> String.starts_with ~prefix:"test" f.fname | _ -> false) c.cbody in
      if has_tests && (String.starts_with ~prefix:"Test" c.cname || List.exists case c.bases) then
        add c.cname (Refused "a class of tests is not run yet: write functions")
    | A.Assign (ts, _) -> List.iter target ts
    | A.AnnAssign (t, _, Some _, _) -> target t
    | A.Import names | A.ImportFrom (_, names, _) ->
      List.iter (fun (a : A.alias) -> let n = Option.value a.asname ~default:a.aname in if is_test n then add n Bound) names
    | _ -> List.iter (List.iter top) (W.blocks s) in
  List.iter top tree.body;
  let rec all (s : A.stmt) =
    (match s.s with
     | A.Import names -> List.iter (fun (a : A.alias) -> import a.aname) names
     | A.ImportFrom (Some m, names, 0) ->
       import m;
       List.iter (fun (a : A.alias) -> import (m ^ "." ^ a.aname); mention a.aname) names
     | A.FunctionDef f -> List.iter all f.body
     | A.ClassDef c -> List.iter all c.cbody
     | _ -> ());
    List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) ->
        (match e.desc with A.Attribute (_, n) | A.Constant (A.Str n) -> mention n | _ -> ()); false) e)) (W.stmt_exprs s);
    List.iter (List.iter all) (W.blocks s) in
  List.iter all tree.body;
  { path; name; tests = !tests; whole = !whole; imports = List.rev !imports; mentions = !mentions }

let is_test_file f = Filename.check_suffix f ".py" && (is_test f || Filename.check_suffix f "_test.py")

(* The test files in a directory; [deep]: and in those in it, but for what pytest leaves out too *)
let rec files_in ~deep dir =
  let entries = List.sort compare (Array.to_list (Sys.readdir dir)) in
  let path f = if dir = "." then f else Filename.concat dir f in
  let dirs, files = List.partition (fun f -> Sys.is_directory (path f)) entries in
  List.map path (List.filter is_test_file files)
  @ (if deep then
       List.concat_map (fun d -> if d.[0] = '.' || List.mem d [ "build"; "_build"; "dist"; "node_modules"; "venv"; "__pycache__" ] then [] else files_in ~deep (path d)) dirs
     else [])

(* The files beside the program and in tests/ there *)
let found_beside program =
  let beside = Filename.dirname program in
  let tests = if beside = "." then "tests" else Filename.concat beside "tests" in
  files_in ~deep:false beside @ (if Sys.file_exists tests && Sys.is_directory tests then files_in ~deep:true tests else [])

(* The files of [given], files and directories; without any, [found_beside]'s *)
let find ~program given =
  let found = match given with
    | [] -> found_beside program
    | _ -> List.concat_map (fun f ->
        if not (Sys.file_exists f) then failwith ("no test file " ^ f)
        else if Sys.is_directory f then files_in ~deep:true f else [ f ]) given in
  if found = [] then failwith (Printf.sprintf "no test files (test_*.py, *_test.py) %s" (if given = [] then "beside " ^ program ^ " or in tests/ there" else "in " ^ String.concat ", " given));
  found

(* The modules beside a test file that it imports, directly or not, which are compiled as it is *)
let helpers ~is_program (f : file) =
  let dir = Filename.dirname f.path in
  let rec go found = function
    | [] -> List.rev found
    | m :: rest ->
      let path = Filename.concat dir (m ^ ".py") in
      if String.contains m '.' || m = f.name || is_program m || List.exists (fun h -> h.name = m) found || not (Sys.file_exists path) then go found rest
      else let h = read path in go (h :: found) (h.imports @ rest) in
  go [] f.imports

let guard = "_snk_main_guard"

(* The first module with its main guard as a function, which no one calls while the tests run: what the guard calls
   the inference then sees, as in the program that is shipped *)
let with_guard (tree : A.module_) : A.module_ =
  let made = ref false in
  let body = List.map (fun (s : A.stmt) ->
      match W.main_block s with
      | Some block when not !made ->
        made := true;
        (match (Syntax.Parse.module_ (Printf.sprintf "def %s() -> None:\n    pass\n" guard)).body with
         | [ { s = A.FunctionDef f; _ } ] -> { s with A.s = A.FunctionDef { f with body = block } }
         | _ -> s)
      | _ -> s) tree.body in
  { body }

let has_guard (tree : A.module_) = List.exists (fun s -> W.main_block s <> None) tree.body

(* The runner's source. Its arguments: the directory of the compiled test files, a file's module, and its tests, each
   "run NAME", "bound NAME" or "refused NAME WHY". *)
let runner ~first ~guarded modules =
  let b = Buffer.create 2048 in
  let line s = Buffer.add_string b s; Buffer.add_char b '\n' in
  line "# snakehead: dynamic";
  line "import sys";
  line "import traceback";
  line "from importlib import _refused, import_module";
  line "";
  line "";
  line "def _program():";
  List.iter (fun m -> line ("    import " ^ m)) modules;
  if guarded then line (Printf.sprintf "    %s.%s()" first guard);
  line "";
  line "";
  (* (the runner's own lines are not of the test. Never so many arguments: the program's code is what its modules hold, and each runs its top where a test file imports it) *)
  line "def _report(error):";
  line "    for part in traceback.format_exception(error):  # snakehead: ignore[cpython-may-diff]";
  line (Printf.sprintf "        if '\"%s.py\"' not in part:" runner_name);
  line "            print(part, end='')";
  line "";
  line "";
  line "if len(sys.argv) > 1000000000:";
  line "    _program()";
  Buffer.add_string b {|sys.path.insert(0, sys.argv[1])
_ok = 0
_failed = 0
_unable = 0
_module = None
_error = None
try:
    _module = import_module(sys.argv[2])
except KeyboardInterrupt:
    raise
except BaseException as e:
    _error = e
_why = _refused()
if _why:
    print("refused ", sys.argv[2], "(the file): " + _why)
    _unable = 1
elif _error is not None:
    print("FAILED  ", sys.argv[2], "(the file)")
    _report(_error)
    _failed = 1
else:
    for _test in sys.argv[3:]:
        _how, _name = _test.split(" ", 1)
        if _how == "refused":
            _name, _why = _name.split(" ", 1)
            print("refused ", _name + ": " + _why)
            _unable += 1
            continue
        if _how == "bound":
            if callable(getattr(_module, _name, None)):
                print("refused ", _name + ": it is not a function that the file defines")
                _unable += 1
            continue
        if not hasattr(_module, _name):
            continue
        _error = None
        _refused()
        try:
            getattr(_module, _name)()
        except KeyboardInterrupt:
            raise
        except BaseException as e:
            _error = e
        _why = _refused()
        if _why:
            print("refused ", _name + ": " + _why)
            _unable += 1
        elif _error is not None:
            print("FAILED  ", _name)
            _report(_error)
            _failed += 1
        else:
            print("ok      ", _name)
            _ok += 1
        sys.stdout.flush()
print(f"{_ok} passed, {_failed} failed, {_unable} refused")
sys.stdout.flush()
if _failed or _unable:
    sys.exit(1)
|};
  Buffer.contents b

let argument (n, k) = match k with
  | Runs -> "run " ^ n
  | Bound -> "bound " ^ n
  | Refused why -> Printf.sprintf "refused %s %s" n why

(* The conftest.py files that pytest would read for [tests]: in their directories and those above, up to the program's *)
let conftests ~program tests =
  let top = Unix.realpath (Filename.dirname program) in
  let rec above d = d :: (if d = top || Filename.dirname d = d then [] else above (Filename.dirname d)) in
  let near path =
    let d = Unix.realpath (Filename.dirname path) in
    if d = top || String.starts_with ~prefix:(top ^ Filename.dir_sep) d then above d else [ d ] in
  List.filter Sys.file_exists (List.map (fun d -> Filename.concat d "conftest.py") (List.sort_uniq compare (List.concat_map near tests)))

type t = {
  conftests : string list;  (** files that pytest reads and this command does not *)
  source : string;  (** the runner's path, where no file is *)
  project : Semantic.Project.t;
  files : (file * file list) list;  (** each test file, and the modules beside it that it imports *)
}

(* The program [program] with the runner in front, for the test files [given]: from here on the front end, asked
   for [source], loads that *)
let prepare ~(project : Semantic.Project.t) ~given program =
  if Sys.file_exists program && Sys.is_directory program then failwith (program ^ " is a directory: name the program's first file");
  if not (Sys.file_exists program) then failwith ("no file " ^ program);
  if Semantic.Project.has_host project then failwith "snakehead test: a program with a host is not tested this way yet (snakehead.build names the host's C++)";
  let first = Filename.remove_extension (Filename.basename program) in
  let ident = first <> "" && not (first.[0] >= '0' && first.[0] <= '9') && String.for_all (fun c -> c = '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || Char.code c >= 128) first in
  if not ident then failwith (Printf.sprintf "%s: %S is not a module's name, so no test can import it" program first);
  let dir = Filename.dirname program in
  let source = dir ^ "/" ^ runner_name ^ ".py" in
  let std = Semantic.Stdmods.search_dirs () in
  let dirs = List.filter (fun d -> not (List.mem d std)) (Front.search_dirs ~project source) in
  let place m = Option.map fst (Front.find_in dirs m) in
  let same a b = Unix.realpath a = Unix.realpath b in
  let files = List.map read (find ~program given) in
  (* what is built is for all the tests that are found, so that it stays as it is where some of them are named. One that
     does not parse is told of when it is run *)
  let others = if given = [] then [] else
      List.filter_map (fun path ->
          if List.exists (fun f -> same path f.path) files then None
          else try Some (read path) with Syntax.Diag.Error _ -> None) (found_beside program) in
  Syntax.Diag.file := "";
  let tests = List.map (fun f -> f.path) (files @ others) in
  let is_program m = match place m with Some p -> not (List.exists (same p) tests) | None -> false in
  let files = List.map (fun f ->
      let hs = helpers ~is_program f in
      let beside m = Filename.concat (Filename.dirname f.path) (m ^ ".py") in
      List.iter (fun m -> match place m with
          | Some p when is_program m && Sys.file_exists (beside m) && not (same p (beside m)) ->
            failwith (Printf.sprintf "%s imports %s, which is a module of the program (%s) and a file beside the test (%s): rename one" f.path m p (beside m))
          | _ -> ()) f.imports;
      (f, hs)) files in
  let all = List.concat_map (fun (f, hs) -> f :: hs) files
            @ List.concat_map (fun f -> f :: (try helpers ~is_program f with Syntax.Diag.Error _ -> [])) others in
  (* (a module that the tests alone import is in the program too) *)
  let modules = List.sort_uniq compare (List.filter (fun m -> m <> first && is_program m) (List.concat_map (fun f -> f.imports) all)) in
  Syntax.Diag.file := program;
  let text = Syntax.Parse.read_file program in
  let tree = Syntax.Parse.module_ text in
  Syntax.Diag.file := "";
  let own = runner ~first ~guarded:(has_guard tree) (first :: modules) in
  let own_tree = Syntax.Parse.module_ own and guarded = with_guard tree in
  let program_path = Unix.realpath program in
  Front.given := (fun path ->
      if path = source then Some (own, own_tree)
      else if Filename.basename path = Filename.basename program && Sys.file_exists path && Unix.realpath path = program_path then Some (text, guarded)
      else None);
  Semantic.Context.test_names := Some (guard :: List.sort_uniq compare (List.concat_map (fun f -> f.mentions) all));
  let cwd = Unix.realpath (Sys.getcwd ()) ^ Filename.dir_sep in
  let shown p = if String.starts_with ~prefix:cwd p then String.sub p (String.length cwd) (String.length p - String.length cwd) else p in
  { conftests = List.map shown (conftests ~program (List.map (fun (f, _) -> f.path) files)); source; project = { project with register = Semantic.Project.Reg_all }; files }
