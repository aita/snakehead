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
  syntax : string option;  (** the file does not parse, and where *)
  imports : string list;  (** the names of the modules that it may import *)
  mentions : string list;  (** the private names in it *)
}

(* pytest's names: a function's and a method's, and a class's *)
let is_test n = String.starts_with ~prefix:"test" n
let is_test_class n = String.starts_with ~prefix:"Test" n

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
  (* (in the order that a module's dict has: a name bound again keeps its place. In a branch, that of either) *)
  let add ?(nested = false) n k =
    tests := if List.mem_assoc n !tests then List.map (fun (m, was) -> if m <> n then (m, was) else match was with Refused _ when nested -> (m, was) | _ -> (m, k)) !tests
      else !tests @ [ (n, k) ] in
  let off = ref false in   (* __test__ = False: pytest takes no test of the file *)
  let import m = if not (List.mem m !imports) then imports := m :: !imports in
  let mention n = if W.is_private n && not (List.mem n !mentions) then mentions := n :: !mentions in
  let rec target (e : A.expr) = match e.desc with
    | A.Name n when is_test n || is_test_class n -> add n Bound
    | A.Name n when List.mem n around -> whole := Some (n ^ "() is not run around the tests yet: call it from them")
    | A.Tuple es | A.List es -> List.iter target es
    | _ -> () in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (c.cname, c) | _ -> None) tree.body in
  let test_off (s : A.stmt) = match s.s with
    | A.Assign ([ { desc = A.Name "__test__"; _ } ], { desc = A.Constant (A.Bool false); _ }) -> true
    | _ -> false in
  (* Whether pytest takes tests of the class: its own, a base's, or those of a class of tests in it *)
  let rec has_tests seen (c : A.classdef) =
    not (List.mem c.cname seen) && not (List.exists test_off c.cbody)
    && (List.exists (fun (m : A.stmt) -> match m.s with
        | A.FunctionDef f -> is_test f.fname
        | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> match t.desc with A.Name n -> is_test n | _ -> false) ts
        | A.ClassDef i -> is_test_class i.cname && collected i && has_tests [] i
        | _ -> false) c.cbody
        || List.exists (fun (b : A.expr) -> match b.desc with
            | A.Name "object" -> false
            | A.Name n when List.mem_assoc n classes -> has_tests (c.cname :: seen) (List.assoc n classes)
            | _ -> not (unittest b)) c.bases)   (* (one of another file: not known here) *)
  and unittest (b : A.expr) = match b.desc with
    | A.Name n when List.mem_assoc n classes -> List.exists unittest (List.assoc n classes).bases
    | A.Name n | A.Attribute (_, n) -> String.ends_with ~suffix:"TestCase" n
    | _ -> false
  (* (one with an __init__ pytest leaves out, and warns) *)
  and collected (c : A.classdef) =
    List.exists unittest c.bases
    || not (List.exists (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> f.fname = "__init__" || f.fname = "__new__" | _ -> false) c.cbody) in
  let rec top ?(nested = false) (s : A.stmt) =
    let add n k = add ~nested n k in
    match s.s with
    | A.FunctionDef f when is_test f.fname -> add f.fname (function_kind f)
    | _ when test_off s -> off := true
    | A.Assign ([ { desc = A.Attribute ({ desc = A.Name n; _ }, "__test__"); _ } ], { desc = A.Constant (A.Bool false); _ }) ->
      tests := List.filter (fun (m, _) -> m <> n) !tests
    | A.FunctionDef f when List.mem f.fname around -> whole := Some (f.fname ^ "() is not run around the tests yet: call it from them")
    | A.ClassDef c ->
      if (is_test_class c.cname || List.exists unittest c.bases) && collected c && has_tests [] c then
        add c.cname (Refused "a class of tests is not run yet: write functions")
    | A.Assign (ts, _) -> List.iter target ts
    | A.AnnAssign (t, _, Some _, _) -> target t
    | A.Import names | A.ImportFrom (_, names, _) ->
      List.iter (fun (a : A.alias) ->
          if a.aname = "*" then whole := Some "`from ... import *` may bind tests, which are not found yet: name what it imports"
          else target (A.mk (A.Name (Option.value a.asname ~default:a.aname)) s.sloc)) names
    | _ -> List.iter (List.iter (fun s -> top ~nested:true s)) (W.blocks s) in
  List.iter (fun s -> top s) tree.body;
  if !off then tests := [];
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
  { path; name; tests = !tests; whole = !whole; syntax = None; imports = List.rev !imports; mentions = !mentions }

(* ... of one that does not parse, that *)
let read path =
  try read path with Syntax.Diag.Error (loc, msg) ->
    Syntax.Diag.file := "";
    { path; name = Filename.remove_extension (Filename.basename path); tests = []; whole = None; syntax = Some (Printf.sprintf "%s (%s, line %d)" msg (Filename.basename path) loc.line);
      imports = []; mentions = [] }

let is_test_file f = Filename.check_suffix f ".py" && (String.starts_with ~prefix:"test_" f || Filename.check_suffix f "_test.py")

(* The test files in a directory and in all below it, but for those that pytest leaves out, in its order: by name, a
   directory's where its name is *)
let files_in dir =
  let left_out d path =
    d.[0] = '.' || List.mem d [ "build"; "dist"; "node_modules"; "venv"; "_darcs"; "CVS"; "{arch}"; "__pycache__" ] || Filename.check_suffix d ".egg"
    || Sys.file_exists (Filename.concat path "pyvenv.cfg") in
  let rec go above dir =
    let real = Unix.realpath dir in
    if List.mem real above then []   (* (a link to a directory that it is in) *)
    else
      List.concat_map (fun f ->
          let path = if dir = "." then f else Filename.concat dir f in
          match Sys.is_directory path with
          | true -> if left_out f path then [] else go (real :: above) path
          | false -> if is_test_file f then [ path ] else []
          | exception Sys_error _ -> []) (List.sort compare (Array.to_list (Sys.readdir dir))) in
  go [] dir

(* Those of the program's directory *)
let found_beside program = files_in (Filename.dirname program)

(* There is nothing to run: pytest's exit status, and why *)
exception No_tests of int * string

(* The files of [given], files and directories; without any, [found_beside]'s *)
let find ~program given =
  let found = match given with
    | [] -> found_beside program
    | _ -> List.concat_map (fun f ->
        if not (Sys.file_exists f) then raise (No_tests (4, "no test file " ^ f))
        else if Sys.is_directory f then files_in f else [ f ]) given in
  let found = List.rev (fst (List.fold_left (fun (out, seen) f -> let r = Unix.realpath f in if List.mem r seen then (out, seen) else (f :: out, r :: seen)) ([], []) found)) in
  if found = [] then raise (No_tests (5, Printf.sprintf "no test files (test_*.py, *_test.py) %s" (if given = [] then "beside " ^ program ^ " or below" else "in " ^ String.concat ", " given)));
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

(* The runner's source. Its argument is a file, the plan (Tests.plan): what test files there are, and their tests. As pytest
   does, it imports all the files first, in one process, then runs the tests. A second file has the test that runs,
   for the one who asks why the process ended, then "done". *)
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
  Buffer.add_string b {|with open(sys.argv[1], encoding="utf-8") as _file:
    _plan = _file.read().split("\n")
_running = sys.argv[2]
del sys.argv[1:]
_count = {"ok": 0, "FAILED": 0, "refused": 0}


def _say(how, name, why):
    _count[how] += 1
    print(f"{how:8}", name + (": " + why if why else ""))


def _call(f, *args):
    _refused()
    value = None
    error = None
    try:
        value = f(*args)
    except KeyboardInterrupt:
        raise
    except BaseException as e:
        error = e
    return value, error, _refused()


def _now(what):
    with open(_running, "w", encoding="utf-8") as file:
        file.write(what)


def _load():
    files = []
    for line in _plan:
        if line.startswith("file "):
            files.append([line[5:], "", "", [], None, None, ""])
        elif line.startswith("dir "):
            files[-1][1] = line[4:]
        elif line.startswith("module "):
            files[-1][2] = line[7:]
        elif line.startswith("whole "):
            files[-1][6] = line[6:]
        elif line.startswith("syntax "):
            files[-1][5] = SyntaxError(line[7:])
        elif line and line != "go on":
            files[-1][3].append(line)
    for file in files:
        if file[1]:
            _now("the import of " + file[0])
            sys.path.insert(0, file[1])
            file[4], file[5], file[6] = _call(import_module, file[2])
    return files


def _run(module, line):
    how, name = line.split(" ", 1)
    if how == "refused":
        name, why = name.split(" ", 1)
        return _say("refused", name, why)
    if how == "bound":
        if callable(getattr(module, name, None)):
            _say("refused", name, "it is not a function or a class that the file defines")
        return None
    if not hasattr(module, name):
        return None
    _now(name)
    value, error, why = _call(getattr(module, name))
    if why:
        _say("refused", name, why)
    elif error is not None:
        _say("FAILED", name, "")
        _report(error)
    else:
        _say("ok", name, "")
    return None


_files = _load()
# (a file that raises when it is imported: pytest runs no test then)
_errors = sum([1 for _file in _files if _file[5] is not None and not _file[6]])
_stop = _errors > 0 and "go on" not in _plan
for _path, _dir, _name, _tests, _module, _error, _why in _files:
    if _stop and not _why and _error is None:
        continue
    print(_path)
    if _why:
        _say("refused", _name + " (the file)", _why)
    elif _error is not None:
        _say("FAILED", _name + " (the file)", "")
        _report(_error)
    else:
        for _test in _tests:
            _run(_module, _test)
            sys.stdout.flush()
    sys.stdout.flush()
_now("done")
if _stop:
    _others = [_file[0] for _file in _files if _file[5] is None and not _file[6]]
    _not = "no test of " + ", ".join(_others) + " ran" if _others else "no test ran"
    print(f"Interrupted: {_errors} error{'s' if _errors > 1 else ''} during collection, so {_not} (--continue-on-collection-errors: the other files' tests do)")
print(f"{_count['ok']} passed, {_count['FAILED']} failed, {_count['refused']} refused")
sys.stdout.flush()
if _stop:
    sys.exit(2)
if _count["FAILED"] or _count["refused"]:
    sys.exit(1)
|};
  Buffer.contents b

(* The runner's plan: a test file's path, the directory of the compiled ones and its module, then its tests, each "run NAME",
   "bound NAME" or "refused NAME WHY"; of one that cannot be run, no directory and "whole WHY". [go_on]: a line "go on", where the
   tests run although a file raised at its import *)
let plan ~go_on files =
  (if go_on then "go on\n" else "") ^ String.concat "" (List.map (fun (f, where) ->
      let line s = s ^ "\n" in
      line ("file " ^ f.path)
      ^ match where with
      | _ when f.syntax <> None -> line ("module " ^ f.name) ^ line ("syntax " ^ Option.get f.syntax)
      | Error why -> line ("module " ^ f.name) ^ line ("whole " ^ why)
      | Ok dir ->
        line ("dir " ^ dir) ^ line ("module " ^ f.name)
        ^ String.concat "" (List.map (fun (n, k) -> line (match k with
            | Runs -> "run " ^ n
            | Bound -> "bound " ^ n
            | Refused why -> Printf.sprintf "refused %s %s" n why)) f.tests)) files)

(* The files that pytest would read for [tests] and that choose or set up what it runs: each conftest.py in their directories
   and those above, up to the program's, and pytest's settings there *)
let conftests ~program tests =
  let top = Unix.realpath (Filename.dirname program) in
  let rec above d = d :: (if d = top || Filename.dirname d = d then [] else above (Filename.dirname d)) in
  let near path =
    let d = Unix.realpath (Filename.dirname path) in
    if d = top || String.starts_with ~prefix:(top ^ Filename.dir_sep) d then above d else [ d ] in
  let says part f = Sys.file_exists f && Str.string_match (Str.regexp (".*" ^ Str.quote part)) (String.map (fun c -> if c = '\n' then ' ' else c) (Syntax.Parse.read_file f)) 0 in
  List.filter Sys.file_exists (List.map (fun d -> Filename.concat d "conftest.py") (List.sort_uniq compare (List.concat_map near tests)))
  @ List.filter_map (fun (n, part) -> let f = Filename.concat top n in if says part f then Some f else None)
    [ ("pytest.ini", ""); (".pytest.ini", ""); ("pyproject.toml", "[tool.pytest"); ("tox.ini", "[pytest]"); ("setup.cfg", "[tool:pytest]") ]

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
      (* (pytest gives a file in a package the package's name, so a file beside it is no module of its own) *)
      let package = Sys.file_exists (beside "__init__") in
      match hs with
      | h :: _ when package && f.whole = None ->
        ({ f with whole = Some (Printf.sprintf "it imports %s, a file beside it, which pytest does not find: the directory has an __init__.py" h.name) }, [])
      | _ -> (f, hs)) files in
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
