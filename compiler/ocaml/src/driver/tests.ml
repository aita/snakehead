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

type case =
  | Test of { path : string list;  (** its classes, then its name *)
              required : string list; takes : string list;  (** its parameters without a default, and all *)
              owner : string  (** the class that defines the method, where that is a base of its class; "" *) }
  | Refused of string list * string  (** its path, and why *)
  | Yields of string list  (** a generator, which pytest does not take: an error of the file *)
  | Bound of string  (** a name that something else than a def binds: a test if it can be called *)
type file = {
  path : string;
  name : string;  (** the module's *)
  tests : case list;
  whole : string option;  (** why none of the file's tests can run *)
  syntax : string option;  (** the file does not parse, and where *)
  around : (string * string) list;  (** the functions around tests, a class's as CLASS::NAME: "1" where one takes what it is around,
                                        "cls" where one of a class uses that, else "0" *)
  derived : (string * string list) list;  (** of each class of tests those that it is derived from, the first last *)
  imports : string list;  (** the names of the modules that it may import *)
  mentions : string list;  (** the private names in it *)
  names : string list;  (** the names that its top binds, one of which may be a fixture's *)
  fixtures : (string * (string * string) list) list;  (** of each class of tests the methods that are fixtures, each with its owner as in [Test] *)
  conftests : string list;  (** each conftest.py that pytest reads for it, the outermost first ([prepare]) *)
  needs : string list;  (** which of the words [tools] are in it *)
  sets : (string * string) list;  (** the attributes that it sets, `X.name = v`, by X's last name *)
}

(* The fixtures that need something of the runner's module, which is built again when a test first has one *)
let tools = [ "capsys"; "tmp_path" ]

let nothing ~name path =
  { path; name; tests = []; whole = None; syntax = None; around = []; derived = []; imports = []; mentions = []; names = []; fixtures = []; conftests = []; needs = []; sets = [] }

(* pytest's names: a function's and a method's, and a class's *)
let is_test n = String.starts_with ~prefix:"test" n
let is_test_class n = String.starts_with ~prefix:"Test" n

(* The functions around the tests of a module, and of a class; and unittest's, which this does not run *)
let around_module = [ "setup_module"; "teardown_module"; "setup_function"; "teardown_function" ]
let around_class = [ "setup_class"; "teardown_class"; "setup_method"; "teardown_method" ]
let around_unittest = [ "setUpModule"; "tearDownModule" ]

let rec yields (s : A.stmt) =
  List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ -> true | _ -> false)) (W.own_exprs s)
  || List.exists (List.exists yields) (W.blocks s)

(* Whether an expression is one of pytest's marks (`pytest.mark.slow`, `mark.skipif(...)`, a name of the module's that is one),
   and whether it is its fixture (`pytest.fixture`, `fixture(scope="module")`): by the names that the module binds *)
let marks_in (tree : A.module_) =
  let modules = ref [] and marks = ref [] and names = ref [] and fixtures = ref [] in
  let rec is (e : A.expr) = match e.desc with
    | A.Name n -> List.mem n !names
    | A.Call (f, _, _) -> is f
    | A.Attribute ({ desc = A.Attribute ({ desc = A.Name m; _ }, "mark"); _ }, _) -> List.mem m !modules
    | A.Attribute ({ desc = A.Name m; _ }, _) when List.mem m !marks -> true
    | A.Attribute (x, "with_args") -> is x
    | _ -> false in
  let rec is_fixture (e : A.expr) = match e.desc with
    | A.Name n -> List.mem n !fixtures
    | A.Call (f, _, _) -> is_fixture f
    | A.Attribute ({ desc = A.Name m; _ }, "fixture") -> List.mem m !modules
    | _ -> false in
  let named (a : A.alias) = Option.value a.asname ~default:a.aname in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Import l -> List.iter (fun (a : A.alias) -> if a.aname = "pytest" then modules := named a :: !modules) l
      | A.ImportFrom (Some "pytest", l, 0) ->
        List.iter (fun (a : A.alias) -> if a.aname = "mark" then marks := named a :: !marks else if a.aname = "fixture" then fixtures := named a :: !fixtures) l
      | A.Assign (ts, v) when is v || is_fixture v ->
        List.iter (fun (t : A.expr) -> match t.desc with
            | A.Name n -> if is v then names := n :: !names else (match v.desc with A.Call (_, _ :: _, _) -> () | _ -> fixtures := n :: !fixtures)
            | _ -> ()) ts
      | _ -> ()) tree.body;
  (is, is_fixture)

let has_name n (e : A.expr) = match e.desc with A.Name m -> m = n | _ -> false

let rec uses_name n (s : A.stmt) = List.exists (W.exists_expr (has_name n)) (W.own_exprs s) || List.exists (List.exists (uses_name n)) (W.blocks s)

(* A function's or a method's own parameters (a method's without its first), those without a default first *)
let parameters ~is_method (f : A.funcdef) =
  let a = f.fargs in
  let names = List.map (fun (x : A.arg) -> x.name) in
  let positional = names (a.posonlyargs @ a.args) in
  let required = List.filteri (fun i _ -> i < List.length positional - List.length a.defaults) positional in
  let drop l = if is_method && not (List.exists (has_name "staticmethod") f.decorators) then (match l with _ :: r -> r | [] -> []) else l in
  (drop required @ List.concat (List.map2 (fun n d -> if d = None then [ n ] else []) (names a.kwonlyargs) a.kw_defaults),
   drop positional @ names a.kwonlyargs)

(* What pytest gives a fixture's function, and why it cannot be one here, "" *)
let fixture_parts ~is_fixture ~is_method (f : A.funcdef) =
  let required, _ = parameters ~is_method f in
  let bound d = is_method && (has_name "staticmethod" d || has_name "classmethod" d) in
  let why = match f.decorators with
    | _ when f.is_async -> "it is a coroutine function"
    | first :: rest when is_fixture first && List.for_all bound rest -> ""
    | _ -> "it has another decorator than pytest.fixture" in
  (required, List.exists yields f.body, why)

let case ~is_mark ?(owner = "") ~classes (f : A.funcdef) =
  let path = classes @ [ f.fname ] in
  let required, takes = parameters ~is_method:(classes <> []) f in
  let own (d : A.expr) = not (is_mark d || (classes <> [] && (has_name "staticmethod" d || has_name "classmethod" d))) in
  let rec above = function   (* (the decorators as written, the last to be applied first) *)
    | d :: rest -> (own d && List.exists is_mark rest) || above rest
    | [] -> false in
  if f.is_async then Refused (path, "it is a coroutine function")
  else if List.exists yields f.body && not (List.exists own f.decorators) then Yields path
  else if List.exists yields f.body then Refused (path, "it is a generator function: a call would run nothing of it")
  else if above f.decorators then Refused (path, "a decorator is above one of its marks, which would not be found: write the marks above")
  else if List.exists own f.decorators && takes <> [] then Refused (path, Printf.sprintf "it takes arguments (%s) below a decorator, which may give them" (String.concat ", " takes))
  else Test { path; required; takes; owner }

let false_test (s : A.stmt) = match s.s with
  | A.Assign ([ { desc = A.Name "__test__"; _ } ], { desc = A.Constant (A.Bool false); _ }) -> true
  | _ -> false

let read path =
  let name = Filename.remove_extension (Filename.basename path) in
  Syntax.Diag.file := path;
  let tree = Syntax.Parse.module_ (Syntax.Parse.read_file path) in
  Syntax.Diag.file := "";
  let is_mark, is_fixture = marks_in tree in
  let made (f : A.funcdef) = List.exists is_fixture f.decorators in
  let names = ref [] and fixtures = ref [] and needs = ref [] in
  let need n = if List.mem n tools && not (List.mem n !needs) then needs := n :: !needs in
  let tests = ref [] and whole = ref None and imports = ref [] and mentions = ref [] and sets = ref [] and arounds = ref [] and derived = ref [] in
  let import m = if not (List.mem m !imports) then imports := m :: !imports in
  let mention n = if W.is_private n && not (List.mem n !mentions) then mentions := n :: !mentions in
  (* (in the order that a module's dict has: a name bound again keeps its place. In a branch, that of either) *)
  let add ?(nested = false) n cases =
    tests := if List.mem_assoc n !tests then
        List.map (fun (m, was) -> if m <> n then (m, was) else match was with [ Refused _ ] when nested -> (m, was) | _ -> (m, cases)) !tests
      else !tests @ [ (n, cases) ] in
  let around prefix ~is_method (f : A.funcdef) =
    let required, takes = parameters ~is_method f in
    let decorated n = List.exists (has_name n) f.decorators in
    if List.length required > 1 || List.length f.decorators > (if decorated "classmethod" || decorated "staticmethod" then 1 else 0)
       || (is_method && String.ends_with ~suffix:"_class" f.fname && (not (decorated "classmethod" || decorated "staticmethod") || takes <> []))
    then whole := Some (Printf.sprintf "%s%s() is not called this way around the tests yet%s" prefix f.fname
                          (if is_method && String.ends_with ~suffix:"_class" f.fname then ": make it a class method" else ""))
    else begin
      let cls = match f.fargs.args with a :: _ when is_method && decorated "classmethod" -> a.name | _ -> "" in
      let uses = cls <> "" && List.exists (uses_name cls) f.body in
      arounds := (prefix ^ f.fname, if takes <> [] then "1" else if uses then "cls" else "0") :: List.remove_assoc (prefix ^ f.fname) !arounds
    end in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (c.cname, c) | _ -> None) tree.body in
  let rec unittest (b : A.expr) = match b.desc with
    | A.Name n when List.mem_assoc n classes -> List.exists unittest (List.assoc n classes).bases
    | A.Name n | A.Attribute (_, n) -> String.ends_with ~suffix:"TestCase" n
    | _ -> false in
  (* The class and those of the file that it is derived from, itself first; Error: one is not known here *)
  let rec line seen (c : A.classdef) =
    match List.filter (fun b -> not (has_name "object" b)) c.bases with
    | [] -> Ok [ c ]
    | [ { desc = A.Name n; _ } ] when List.mem_assoc n classes && not (List.mem n seen) -> Result.map (fun l -> c :: l) (line (c.cname :: seen) (List.assoc n classes))
    | [ _ ] -> Error "its base class is not in this file"
    | _ -> Error "it has more than one base class" in
  let method_named n (c : A.classdef) = List.exists (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> f.fname = n | _ -> false) c.cbody in
  let binds n (c : A.classdef) = List.exists (fun (m : A.stmt) -> match m.s with
      | A.Assign (ts, _) -> List.exists (has_name n) ts
      | A.AnnAssign (t, _, Some _, _) -> has_name n t
      | _ -> false) c.cbody in
  let dataclass (c : A.classdef) = List.exists (fun (d : A.expr) -> match d.desc with
      | A.Call (f, _, _) -> has_name "dataclass" f | A.Attribute (_, "dataclass") -> true | _ -> has_name "dataclass" d) c.cdecorators in
  (* What pytest takes of a class of tests, in its order: a base's before those of the class itself *)
  let rec class_cases outer (c : A.classdef) =
    let path = outer @ [ c.cname ] in
    let shown = String.concat "::" path in
    match line [] c with
    | Error why -> [ Refused (path, why) ]
    | Ok _ when List.exists unittest c.bases -> [ Refused (path, "it is a class of unittest's") ]
    | Ok l when List.exists (fun k -> dataclass k || method_named "__init__" k || method_named "__new__" k) l -> []   (* (pytest warns) *)
    | Ok l when (match List.find_opt (binds "__test__") l with Some k -> List.exists false_test k.cbody | None -> false) -> []
    | Ok l when List.length (List.filter (binds "pytestmark") l) > 1 -> [ Refused (path, "it and a base of it have a pytestmark") ]
    | Ok l when List.exists (fun (k : A.classdef) -> List.exists (fun d -> not (is_mark d)) k.cdecorators) l -> [ Refused (path, "it has a decorator that is no mark") ]
    | Ok l ->
      if List.length l > 1 then derived := (shown, List.rev_map (fun (k : A.classdef) -> k.cname) (List.tl l)) :: !derived;
      let seen = ref [] in
      let of_class (k : A.classdef) =
        let owner = if k == c then "" else k.cname in
        let own = ref [] in
        let put n x = if not (List.mem n !seen) then own := List.filter (fun (m, _) -> m <> n) !own @ [ (n, x) ] in
        let here l = fixtures := (shown, l (Option.value (List.assoc_opt shown !fixtures) ~default:[])) :: List.remove_assoc shown !fixtures in
        List.iter (fun (m : A.stmt) -> match m.s with
            | A.FunctionDef f when made f ->
              if not (List.mem f.fname !seen) then here (fun l -> l @ [ (f.fname, owner) ]);
              put f.fname []
            | A.FunctionDef f when is_test f.fname -> put f.fname [ case ~is_mark ~owner ~classes:path f ]
            | A.FunctionDef f when List.mem f.fname around_class ->
              if not (List.mem f.fname !seen) then around (shown ^ "::") ~is_method:true f;
              put f.fname []
            | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with
                | A.Name n when is_test n -> put n [ Refused (path @ [ n ], "it is not a method that the class defines") ]
                | _ -> ()) ts
            | A.FunctionDef f -> put f.fname []   (* (it hides a base's of that name) *)
            | A.ClassDef i when is_test_class i.cname -> put i.cname (if k == c then class_cases path i else [ Refused (path @ [ i.cname ], "it is in a base of its class") ])
            | _ -> ()) k.cbody;
        seen := List.map fst !own @ !seen;
        List.concat_map snd !own in
      List.concat (List.rev (List.map of_class l)) in
  let off = ref false in   (* __test__ = False: pytest takes no test of the file *)
  let rec target ?(nested = false) (e : A.expr) = match e.desc with
    | A.Name n when is_test n || is_test_class n -> add ~nested n [ Bound n ]
    | A.Name n when List.mem n (around_module @ around_unittest) -> whole := Some (n ^ " is not a function that the file defines")
    | A.Tuple es | A.List es -> List.iter target es
    | _ -> () in
  let rec top ?(nested = false) (s : A.stmt) =
    let add n k = add ~nested n k in
    match s.s with
    | A.FunctionDef f when made f -> add f.fname []
    | A.FunctionDef f when String.starts_with ~prefix:"pytest_" f.fname -> whole := Some (Printf.sprintf "it has the hook %s of pytest's, which is not called" f.fname)
    | A.Assign ([ { desc = A.Name ("pytest_plugins" as n); _ } ], _) -> whole := Some (n ^ " is not supported: plugins of pytest's are not loaded")
    | A.Assign ([ { desc = A.Name ("collect_ignore" | "collect_ignore_glob"); _ } ], _) when name = "conftest" -> whole := Some "it says which files are left out"
    | A.FunctionDef f when is_test f.fname -> add f.fname [ case ~is_mark ~classes:[] f ]
    | _ when false_test s -> off := true
    | A.Assign ([ { desc = A.Attribute ({ desc = A.Name n; _ }, "__test__"); _ } ], { desc = A.Constant (A.Bool false); _ }) ->
      tests := List.filter (fun (m, _) -> m <> n) !tests
    | A.FunctionDef f when List.mem f.fname around_unittest -> whole := Some (f.fname ^ "() is unittest's")
    | A.FunctionDef f when List.mem f.fname around_module -> around "" ~is_method:false f
    | A.ClassDef c when nested && (is_test_class c.cname || List.exists unittest c.bases) -> add c.cname [ Refused ([ c.cname ], "a class of tests in a branch is not found yet") ]
    | A.ClassDef c -> if is_test_class c.cname || List.exists unittest c.bases then add c.cname (class_cases [] c)
    | A.Assign (ts, _) -> List.iter (target ~nested) ts
    | A.AnnAssign (t, _, Some _, _) -> target ~nested t
    | A.Import names | A.ImportFrom (_, names, _) ->
      List.iter (fun (a : A.alias) ->
          if a.aname = "*" then whole := Some "`from ... import *` may bind tests, which are not found yet: name what it imports"
          else target ~nested (A.mk (A.Name (Option.value a.asname ~default:a.aname)) s.sloc)) names
    | _ -> List.iter (List.iter (fun s -> top ~nested:true s)) (W.blocks s) in
  List.iter (fun s -> top s) tree.body;
  if !off then tests := [];
  let rec setting (t : A.expr) = match t.desc with
    | A.Attribute ({ desc = A.Name x | A.Attribute (_, x); _ }, n) -> if not (List.mem (x, n) !sets) then sets := (x, n) :: !sets
    | A.Tuple l | A.List l -> List.iter setting l
    | _ -> () in
  (* (a method that is a fixture is a method still, which pytest does not let a test call) *)
  let methods = List.concat_map (fun (_, l) -> List.map fst l) !fixtures in
  let rec all (s : A.stmt) =
    (match s.s with
     | A.Assign (ts, _) -> List.iter setting ts
     | A.AugAssign (t, _, _) -> setting t
     | A.Import names -> List.iter (fun (a : A.alias) -> import a.aname) names
     | A.ImportFrom (Some m, names, 0) ->
       import m;
       List.iter (fun (a : A.alias) -> import (m ^ "." ^ a.aname); mention a.aname) names
     | A.FunctionDef f ->
       List.iter (fun (a : A.arg) -> need a.name) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs);
       List.iter all f.body
     | A.ClassDef c -> List.iter all c.cbody
     | _ -> ());
    List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) ->
        (match e.desc with
         | A.Call ({ desc = A.Name "setattr"; _ }, of_ :: { desc = A.Constant (A.Str n); _ } :: _, _) -> setting (A.mk (A.Attribute (of_, n)) e.loc)
         | _ -> ());
        (match e.desc with
         | A.Call ({ desc = A.Attribute ({ desc = A.Name o; _ }, n); _ }, _, _) when List.mem n methods && (List.mem o [ "self"; "cls" ] || List.mem_assoc o classes) ->
           whole := Some (Printf.sprintf "%s.%s() calls a fixture, which pytest does not let a test do" o n)
         | _ -> ());
        (match e.desc with A.Attribute (_, n) | A.Constant (A.Str n) -> mention n; need n | _ -> ()); false) e)) (W.stmt_exprs s);
    List.iter (List.iter all) (W.blocks s) in
  List.iter all tree.body;
  let rec binding (s : A.stmt) = match s.s with
    | A.FunctionDef f -> if made f then names := f.fname :: !names
    | A.ClassDef _ -> ()
    | A.Assign (ts, { desc = A.Call _ | A.Name _ | A.Attribute _; _ }) -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> names := n :: !names | _ -> ()) ts
    | A.ImportFrom (_, l, _) -> List.iter (fun (a : A.alias) -> if a.aname <> "*" then names := Option.value a.asname ~default:a.aname :: !names) l
    | _ -> List.iter (List.iter binding) (W.blocks s) in
  List.iter binding tree.body;
  { path; name; tests = List.concat_map snd !tests; whole = !whole; syntax = None; around = !arounds; derived = !derived; imports = List.rev !imports; mentions = !mentions;
    names = List.sort_uniq compare !names; fixtures = !fixtures; conftests = []; needs = !needs; sets = !sets }

(* ... of one that does not parse, that *)
let read path =
  try read path with Syntax.Diag.Error (loc, msg) ->
    Syntax.Diag.file := "";
    { (nothing ~name:(Filename.remove_extension (Filename.basename path)) path) with syntax = Some (Printf.sprintf "%s (%s, line %d)" msg (Filename.basename path) loc.line) }

let own_pytest = "_snk_pytest"

(* A test file as it is compiled. Dynamic code has no decorators of methods, and few of classes: a mark there becomes a
   call after the class (`_snk_pytest._on(TestA, "test_x", pytest.mark.slow)`, the nearest first), and so does a fixture
   (`_snk_pytest._method(TestA, "app", ..., pytest.fixture)`). What a fixture's function takes, by its names, whether it is a
   generator and why it cannot be one are written there, or in a decorator of a function's *)
let rewrite (tree : A.module_) : A.module_ =
  let is_mark, is_fixture = marks_in tree in
  let made (f : A.funcdef) = List.exists is_fixture f.decorators in
  let changed = ref false in
  let own loc n args =
    changed := true;
    let mk d = A.mk d loc in
    mk (A.Call (mk (A.Attribute (mk (A.Name own_pytest), n)), args, [])) in
  let parts ~is_method loc f =
    let required, yields, why = fixture_parts ~is_fixture ~is_method f in
    List.map (fun c -> A.mk (A.Constant c) loc) [ A.Str (String.concat "," required); A.Bool yields; A.Str why ] in
  let call loc n (of_ : A.expr) name args = { A.s = A.Expr (own loc n ([ of_; A.mk (A.Constant (A.Str name)) loc ] @ args)); sloc = loc } in
  let on of_ name marks loc = call loc "_on" of_ name (List.rev marks) in
  (* (a class's name is bound after its last statement) *)
  let after (c : A.classdef) (s : A.stmt) = List.fold_left (fun l (m : A.stmt) -> if m.sloc.line > l.A.line then m.sloc else l) s.sloc c.cbody in
  let rec of_class (at : A.expr) (c : A.classdef) =
    let calls = ref [] in
    let body = List.map (fun (m : A.stmt) -> match m.s with
        | A.FunctionDef f when made f ->
          let bound d = has_name "staticmethod" d || has_name "classmethod" d in
          calls := !calls @ [ call m.sloc "_method" at f.fname (parts ~is_method:true m.sloc f @ [ List.find is_fixture f.decorators ]) ];
          { m with s = A.FunctionDef { f with decorators = List.filter bound f.decorators } }
        | A.FunctionDef f ->
          let marks, rest = List.partition is_mark f.decorators in
          if marks <> [] then calls := !calls @ [ on at f.fname marks m.sloc ];
          { m with s = A.FunctionDef { f with decorators = rest } }
        | A.ClassDef i ->
          let marks, rest = List.partition is_mark i.cdecorators in
          let inner = A.mk (A.Attribute (at, i.cname)) m.sloc in
          let i, more = of_class inner { i with cdecorators = rest } in
          calls := !calls @ more @ (if marks = [] then [] else [ on inner "" marks (after i m) ]);
          { m with s = A.ClassDef i }
        | _ -> m) c.cbody in
    ({ c with cbody = body }, !calls) in
  let body = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        let name = A.mk (A.Name c.cname) s.sloc in
        let marks, rest = List.partition is_mark c.cdecorators in
        let c, calls = of_class name { c with cdecorators = rest } in
        ({ s with s = A.ClassDef c } :: calls) @ (if marks = [] then [] else [ on name "" marks (after c s) ])
      | A.FunctionDef f when made f ->
        [ { s with s = A.FunctionDef { f with decorators = [ List.find is_fixture f.decorators; own s.sloc "_takes" (parts ~is_method:false s.sloc f) ] } } ]
      | _ -> [ s ]) tree.body in
  if not !changed then tree
  else begin
    let first (s : A.stmt) = match s.s with
      | A.ImportFrom (Some "__future__", _, _) | A.Expr { desc = A.Constant (A.Str _); _ } -> true
      | _ -> false in
    let rec split = function s :: rest when first s -> let a, b = split rest in (s :: a, b) | rest -> ([], rest) in
    let head, rest = split body in
    (* (at the line of what follows it: an import is looked for by its line) *)
    let own = (Syntax.Parse.module_ (Printf.sprintf "import pytest as %s\n" own_pytest)).body in
    let own = match rest with r :: _ -> List.map (fun (s : A.stmt) -> { s with A.sloc = r.sloc }) own | [] -> own in
    { body = head @ own @ rest }
  end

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

(* FILE::TEST in its two parts *)
let split_node a =   (* (a test's name has any text in its brackets) *)
  let rec go i = if i + 1 >= String.length a then (a, None) else if a.[i] = ':' && a.[i + 1] = ':' then (String.sub a 0 i, Some (String.sub a (i + 2) (String.length a - i - 2))) else go (i + 1) in
  go 0

(* The files of [given], files and directories, or without any [found_beside]'s; and what runs, in the order given: a file, and a
   test or a class of it, FILE::CLASS::TEST, or "" for all. What another one of them has in it is left out, as pytest does *)
let find ~program given =
  let found = match given with
    | [] -> List.map (fun f -> (f, None)) (found_beside program)
    | _ -> List.concat_map (fun a ->
        let f, node = split_node a in
        if not (Sys.file_exists f) then raise (No_tests (4, "no test file " ^ f))
        else if Sys.is_directory f then List.map (fun f -> (f, None)) (files_in f) else [ (f, node) ]) given in
  if found = [] then raise (No_tests (5, Printf.sprintf "no test files (test_*.py, *_test.py) %s" (if given = [] then "beside " ^ program ^ " or below" else "in " ^ String.concat ", " given)));
  let found = List.mapi (fun i (f, node) -> (i, f, Unix.realpath f, Option.value node ~default:"")) found in
  let has a b = a = "" || a = b || String.starts_with ~prefix:(a ^ "::") b || (not (String.contains a '[') && String.starts_with ~prefix:(a ^ "[") b) in
  let kept = List.filter (fun (i, _, r, b) -> not (List.exists (fun (j, _, s, a) -> i <> j && r = s && has a b && (a <> b || j < i)) found)) found in
  let path r = let _, f, _, _ = List.find (fun (_, _, s, _) -> s = r) kept in f in
  let runs = List.map (fun (_, _, r, node) -> (path r, node)) kept in
  (List.fold_left (fun l (f, _) -> if List.mem f l then l else l @ [ f ]) [] runs, runs)

(* The modules beside a test file that it imports, directly or not, or in one of the directories [also], which are compiled as it is *)
let helpers ?(also = []) ~is_program (f : file) =
  let dirs = Filename.dirname f.path :: also in
  let rec go found = function
    | [] -> List.rev found
    | m :: rest ->
      let skip = String.contains m '.' || m = f.name || is_program m || List.exists (fun h -> h.name = m) found in
      match if skip then None else List.find_opt Sys.file_exists (List.map (fun d -> Filename.concat d (m ^ ".py")) dirs) with
      | None -> go found rest
      | Some path -> let h = read path in go (h :: found) (h.imports @ rest) in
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

(* A module of the program with a function that nothing calls and that sets each class attribute that a test sets, so that it is
   a variable for the program (Class_consts) *)
let with_sets sets (tree : A.module_) : A.module_ =
  if sets = [] then tree
  else
    let line = List.fold_left (fun n (s : A.stmt) -> max n s.sloc.end_line) 0 tree.body + 1 in
    let text = String.make line '\n' ^ "def _snk_sets() -> None:\n" ^ String.concat "" (List.map (fun (c, n) -> Printf.sprintf "    %s.%s = %s.%s\n" c n c n) sets) in
    { body = tree.body @ (Syntax.Parse.module_ text).body }

(* The logging module where a test has capsys: it notes what it writes to stderr. Under pytest there are handlers of pytest's own, and a
   handler may have the stderr from before the test, so that what capsys sees of a log is not known here *)
let with_aside (tree : A.module_) : A.module_ =
  let parsed text loc = List.map (fun (s : A.stmt) -> { s with A.sloc = loc }) (Syntax.Parse.module_ text).body in
  let to_stderr (s : A.stmt) = match s.s with
    | A.Expr { desc = A.Call ({ desc = A.Name "print"; _ }, _, kws); _ } ->
      List.exists (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with A.Attribute (_, "stderr") -> true | _ -> false)) kws
    | _ -> false in
  let rec body l = List.concat_map (fun (s : A.stmt) -> match s.s with
      | _ when to_stderr s -> parsed "_snk_aside(True)\n" s.sloc @ [ s ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = body f.body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = body c.cbody } } ]
      | _ -> [ W.map_blocks body s ]) l in
  let rec first = function
    | ({ A.s = A.Import _; _ } as s : A.stmt) :: rest -> parsed "from importlib import _aside as _snk_aside\n" s.sloc @ (s :: rest)
    | s :: rest -> s :: first rest
    | [] -> [] in
  { body = first (body tree.body) }

let has_guard (tree : A.module_) = List.exists (fun s -> W.main_block s <> None) tree.body

(* The runner's source: the module that is compiled with the program, and with it to C++. What runs the tests is a module that
   it loads (stdlib/snakehead_test/pytest.py, `pytest` for the test files), to which it gives what a loaded module cannot have.
   Its arguments are two files: the plan ([plan]), and one that has the test that runs, for the one who asks why the process
   ended, then "done"; and two directories: of that module, and of those that tmp_path gives. [regexps]: with `re`, for
   pytest.raises(match=); [needs]: with what the fixtures of [tools] need *)
let runner ~first ~guarded ~regexps ~needs ~enums modules =
  let temporary = List.mem "tmp_path" needs and captured = List.mem "capsys" needs in
  let b = Buffer.create 2048 in
  let line s = Buffer.add_string b s; Buffer.add_char b '\n' in
  line "# snakehead: dynamic";
  if regexps then line "import re";
  line "import sys";
  line "import traceback";
  line (Printf.sprintf "from importlib import %s_refused, import_module" (if captured then "_aside, _capture, _captured, " else ""));
  if temporary then line "from pathlib import Path";
  line "";
  line "";
  line "def _program():";
  List.iter (fun m -> line ("    import " ^ m)) modules;
  (* (an Enum of typed code is known to dynamic code where such code imports it) *)
  List.iteri (fun i (m, n) -> line (Printf.sprintf "    from %s import %s as _e%d" m n i)) enums;
  if guarded then line (Printf.sprintf "    %s.%s()" first guard);
  line "";
  line "";
  (* (the runner's own lines are not of the test. Never so many arguments: the program's code is what its modules hold, and each runs its top where a test file imports it) *)
  line "def _report(error):";
  line "    for part in traceback.format_exception(error):  # snakehead: ignore[cpython-may-diff]";
  line (Printf.sprintf "        if '\"%s.py\"' not in part and '\"pytest.py\"' not in part:" runner_name);
  line "            print(part, end='')";
  line "";
  line "";
  line "if len(sys.argv) > 1000000000:";
  line "    _program()";
  Buffer.add_string b {|with open(sys.argv[1], encoding="utf-8") as _file:
    _plan = _file.read()
_running = sys.argv[2]
sys.path.insert(0, sys.argv[3])
_temporary = sys.argv[4]
del sys.argv[1:]


def _now(what):
    with open(_running, "w", encoding="utf-8") as file:
        file.write(what)


def _import(where, name):
    sys.path.insert(0, where)
    return import_module(name)


def _asked():
    return _refused()


def _search(pattern, text):
|};
  line (if regexps then "    return re.search(pattern, text) is not None" else "    raise NotImplementedError(\"pytest.raises(match=) is not supported by Snakehead here\")");
  line "";
  line "";
  if captured then begin
    line "def _written(err):";
    line "    return _captured(bool(err)), _aside(False)";
    line "";
    line "";
    line "def _kept(on):";
    line "    _capture(bool(on))";
    line "";
    line ""
  end;
  if temporary then begin
    line "def _directory(name):";
    line "    path = Path(_temporary) / name";
    line "    path.mkdir()";
    line "    return path";
    line "";
    line ""
  end;
  line (Printf.sprintf "_tools = {\"report\": _report, \"refused\": _asked, \"search\": _search%s%s}"
          (if captured then ", \"written\": _written, \"capture\": _kept" else "") (if temporary then ", \"directory\": _directory" else ""));
  line "sys.exit(import_module(\"pytest\")._main(_plan, _now, _import, _tools))";
  Buffer.contents b

(* The plan, a line for each thing, its fields with tabs between them: a test file's path, the directory of the compiled ones and
   its module, what is around its tests, then its tests; of one that cannot be run, no directory and why. The conftest.py files
   come first, each with its directory and its module *)
type options = {
  go_on : bool;  (** the tests run although a file raised when it was imported *)
  expression : string option;  (** -k *)
  stop_at_first : bool;  (** -x *)
}
let plan (o : options) ~runs ~conftests files =
  let line l = String.concat "\t" l ^ "\n" in
  (if o.go_on then line [ "go on" ] else "") ^ (if o.stop_at_first then line [ "-x" ] else "")
  ^ (match o.expression with Some e -> line [ "-k"; e ] | None -> "")
  ^ String.concat "" (List.map (fun ((f : file), first, dir, name) ->
      line [ "conftest"; f.path ] ^ line [ "dir"; dir ] ^ line [ "module"; name ] ^ line [ "names"; String.concat "," f.names ] ^ (if first then line [ "first" ] else "")) conftests)
  ^ String.concat "" (List.map (fun (f, where) ->
      let path = String.concat "::" in
      line [ "file"; f.path ]
      ^ match where with
      | _ when f.syntax <> None -> line [ "module"; f.name ] ^ line [ "syntax"; Option.get f.syntax ]
      | Error why -> line [ "module"; f.name ] ^ line [ "whole"; why ]
      | Ok dir ->
        line [ "dir"; dir ] ^ line [ "module"; f.name ]
        ^ String.concat "" (List.map (fun (n, takes) -> line [ "around"; n; takes ]) f.around)
        ^ line [ "names"; String.concat "," f.names ] ^ String.concat "" (List.map (fun c -> line [ "under"; c ]) f.conftests)
        ^ String.concat "" (List.map (fun (c, l) -> line [ "fixtures"; c; String.concat "," (List.map (fun (n, owner) -> n ^ "=" ^ owner) l) ]) f.fixtures)
        ^ String.concat "" (List.map (fun (n, l) -> line [ "bases"; n; String.concat "," l ]) f.derived)
        ^ String.concat "" (List.map (function
            | Test t -> line [ "test"; path t.path; String.concat "," t.required; String.concat "," t.takes; t.owner ]
            | Bound n -> line [ "bound"; n ]
            | Yields p -> line [ "yields"; path p ]
            | Refused (p, why) -> line [ "refused"; path p; why ]) f.tests)) files)
  ^ String.concat "" (List.filter_map (fun (p, node) -> if List.exists (fun (f, _) -> f.path = p) files then Some (line [ "run"; p; node ]) else None) runs)

(* The directories in which pytest looks for what belongs to the files in [dir]: the program's and those from it down to [dir] *)
let directories ~program dir =
  let top = Unix.realpath (Filename.dirname program) and dir = Unix.realpath dir in
  let rec down d below = if d = top || Filename.dirname d = d then d :: below else down (Filename.dirname d) (d :: below) in
  if dir = top || String.starts_with ~prefix:(top ^ Filename.dir_sep) dir then down dir [] else [ dir ]

(* The conftest.py files of those directories *)
let conftests_of ~program dir = List.filter Sys.file_exists (List.map (fun d -> Filename.concat d "conftest.py") (directories ~program dir))

(* ... that pytest imports before it looks for tests: those of what is asked for, and of the directories test* in it *)
let first_conftests ~program given =
  let given = if given = [] then [ Filename.dirname program ] else given in
  let is_dir d = Sys.file_exists d && Sys.is_directory d in
  List.concat_map (fun a ->
      if not (is_dir a) then conftests_of ~program (Filename.dirname a)
      else
        let below = List.filter (fun n -> String.starts_with ~prefix:"test" n && is_dir (Filename.concat a n)) (List.sort compare (Array.to_list (Sys.readdir a))) in
        conftests_of ~program a @ List.concat_map (fun n -> conftests_of ~program (Filename.concat a n)) below) given

(* pytest's settings in the program's directory, which choose or change what it runs *)
let settings ~program =
  let top = Filename.dirname program in
  let says part f = Sys.file_exists f && Str.string_match (Str.regexp (".*" ^ Str.quote part)) (String.map (fun c -> if c = '\n' then ' ' else c) (Syntax.Parse.read_file f)) 0 in
  List.filter_map (fun (n, part) -> let f = Filename.concat top n in if says part f then Some (if top = "." then n else f) else None)
    [ ("pytest.ini", ""); (".pytest.ini", ""); ("pyproject.toml", "[tool.pytest"); ("tox.ini", "[pytest]"); ("setup.cfg", "[tool:pytest]") ]

type t = {
  settings : string list;  (** files that pytest reads and this command does not *)
  conftests : (file * file list * bool) list;  (** each conftest.py, the modules that it imports, and whether pytest reads it first *)
  source : string;  (** the runner's path, where no file is *)
  project : Semantic.Project.t;
  files : (file * file list) list;  (** each test file, and the modules beside it that it imports *)
  runs : (string * string) list;  (** what runs, in its order: a file's path, and a test or a class of it, or "" *)
  regexps : bool;  (** a test file imports pytest: the runner has `re` *)
  needs : string list;  (** ... and what of [tools] they take *)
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
  let cwd = Unix.realpath (Sys.getcwd ()) ^ Filename.dir_sep in
  let shown p = if String.starts_with ~prefix:cwd p then String.sub p (String.length cwd) (String.length p - String.length cwd) else p in
  let read_first = first_conftests ~program (List.map (fun a -> fst (split_node a)) given) in
  let files, runs = find ~program given in
  let read_test path = { (read path) with conftests = List.map shown (conftests_of ~program (Filename.dirname path)) } in
  let files = List.map read_test files in
  (* what is built is for all the tests that are found, so that it stays as it is where some of them are named. One that
     does not parse is told of when it is run *)
  let others = if given = [] then [] else
      List.filter_map (fun path ->
          if List.exists (fun f -> same path f.path) files then None
          else try Some (read_test path) with Syntax.Diag.Error _ -> None) (found_beside program) in
  Syntax.Diag.file := "";
  let tests = List.map (fun f -> f.path) (files @ others) in
  let is_program m = match place m with Some p -> not (List.exists (same p) tests) | None -> false in
  let also (f : file) = List.rev_map Filename.dirname f.conftests in
  let read_conftest path =
    let f : file = { (read path) with conftests = List.map shown (List.filter (fun c -> shown c <> path) (conftests_of ~program (Filename.dirname path))) } in
    { f with whole = match f.syntax with
        | Some why -> Some why
        | None -> f.whole } in
  let conftests = List.map (fun path -> let f = read_conftest path in (f, helpers ~also:(also f) ~is_program f, List.exists (fun c -> shown c = path) read_first))
      (List.sort_uniq compare (List.concat_map (fun (f : file) -> f.conftests) (files @ others) @ List.map shown read_first)) in
  let conftest_refused (f : file) = List.find_map (fun (c, _, _) -> if List.mem c.path f.conftests then Option.map (fun why -> Printf.sprintf "%s: %s" c.path why) c.whole else None) conftests in
  let files = List.map (fun f ->
      let f = if f.whole <> None then f
        else if List.mem "conftest" f.imports then { f with whole = Some "it imports conftest, whose fixtures it has without that" }
        else { f with whole = conftest_refused f } in
      let hs = helpers ~also:(also f) ~is_program f in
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
            @ List.concat_map (fun f -> f :: (try helpers ~also:(also f) ~is_program f with Syntax.Diag.Error _ -> [])) others
            @ List.concat_map (fun (c, hs, _) -> c :: hs) conftests in
  (* (a module that the tests alone import is in the program too) *)
  let modules = List.sort_uniq compare (List.filter (fun m -> m <> first && is_program m) (List.concat_map (fun f -> f.imports) all)) in
  Syntax.Diag.file := program;
  let text = Syntax.Parse.read_file program in
  let tree = Syntax.Parse.module_ text in
  Syntax.Diag.file := "";
  let regexps = List.exists (fun f -> List.mem "pytest" f.imports) all in
  let needs = if regexps || conftests <> [] then List.filter (fun n -> List.exists (fun (f : file) -> List.mem n f.needs) all) tools else tools in
  let enums_of name (tree : A.module_) =
    let enum (b : A.expr) = match b.desc with A.Name n | A.Attribute (_, n) -> List.mem n [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ] | _ -> false in
    List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c when List.exists enum c.bases && not (W.is_private c.cname) -> Some (name, c.cname)
        | _ -> None) tree.body in
  let trees = (first, tree) :: List.filter_map (fun m -> match place m with
      | Some p when Filename.check_suffix p ".py" -> (try Some (m, Syntax.Parse.module_ (Syntax.Parse.read_file p)) with Syntax.Diag.Error _ -> None)
      | _ -> None) modules in
  let enums = List.concat_map (fun (m, t) -> enums_of m t) trees in
  let sets_of name (tree : A.module_) =
    let final (a : A.expr) = W.exists_expr (fun e -> match e.desc with A.Name "Final" | A.Attribute (_, "Final") -> true | _ -> false) a in
    let binds n (s : A.stmt) = match s.s with
      | A.Assign ([ t ], _) -> has_name n t
      | A.AnnAssign (t, a, Some _, _) -> has_name n t && not (final a)
      | _ -> false in
    let made (c : A.classdef) = c.cdecorators <> [] || List.exists (fun (b : A.expr) -> List.exists (fun n -> has_name n b) [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag"; "NamedTuple"; "TypedDict" ]) c.bases in
    List.concat_map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c when not (made c) ->
          List.filter_map (fun (x, n) -> if x = c.cname && List.exists (binds n) c.cbody && not (W.is_private n) then Some (name, x, n) else None)
            (List.sort_uniq compare (List.concat_map (fun f -> f.sets) all))
        | _ -> []) tree.body in
  let sets = List.concat_map (fun (m, t) -> sets_of m t) trees in
  let own = runner ~first ~guarded:(has_guard tree) ~regexps ~needs ~enums (first :: modules) in
  let sets_in m = List.filter_map (fun (k, c, n) -> if k = m then Some (c, n) else None) sets in
  let own_tree = Syntax.Parse.module_ own and guarded = with_sets (sets_in first) (with_guard tree) in
  let changed = List.filter_map (fun (m, t) -> match place m with
      | Some p when m <> first && sets_in m <> [] -> Some (Unix.realpath p, (Syntax.Parse.read_file p, with_sets (sets_in m) t))
      | _ -> None) trees in
  let program_path = Unix.realpath program in
  Front.given := (fun path ->
      if path = source then Some (own, own_tree)
      else if Filename.basename path = Filename.basename program && Sys.file_exists path && Unix.realpath path = program_path then Some (text, guarded)
      else if List.mem "capsys" needs && Filename.basename path = "__init__.py" && Filename.basename (Filename.dirname path) = "logging" && Semantic.Stdmods.in_dir path && Sys.file_exists path then
        let text = Syntax.Parse.read_file path in Some (text, with_aside (Syntax.Parse.module_ text))
      else if changed <> [] && Sys.file_exists path then List.assoc_opt (Unix.realpath path) changed
      else None);
  Semantic.Context.test_names := Some (guard :: List.sort_uniq compare (List.concat_map (fun f -> f.mentions) all));
  { settings = settings ~program; conftests; source; project = { project with register = Semantic.Project.Reg_all }; files; runs; regexps; needs }
