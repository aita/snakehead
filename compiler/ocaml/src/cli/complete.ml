(* SPDX-License-Identifier: MIT *)
(* What Tab offers at the REPL's prompt (docs/design/repl.md, section 5): after `import` the modules,
   after `from m import` a module's names, after a dot a value's or a module's, else the names in
   sight. A function's name comes with its "(", as CPython's prompt gives it. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

let keywords =
  [ "False"; "None"; "True"; "and"; "as"; "assert"; "async"; "await"; "break"; "class"; "continue"; "def"; "del"; "elif"; "else";
    "except"; "finally"; "for"; "from"; "global"; "if"; "import"; "in"; "is"; "lambda"; "nonlocal"; "not"; "or"; "pass"; "raise";
    "return"; "try"; "while"; "with"; "yield"; "match"; "case"; "type" ]

(* The built-in functions and types dynamic code has *)
let builtins =
  [ "abs"; "all"; "any"; "bin"; "bool"; "bytearray"; "bytes"; "callable"; "chr"; "dict"; "dir"; "divmod"; "enumerate"; "exit"; "filter"; "float";
    "format"; "frozenset"; "getattr"; "hasattr"; "hash"; "help"; "hex"; "id"; "int"; "isinstance"; "issubclass"; "iter"; "len"; "list";
    "map"; "max"; "min"; "next"; "object"; "oct"; "ord"; "pow"; "print"; "quit"; "range"; "repr"; "reversed"; "round"; "set";
    "setattr"; "sorted"; "str"; "sum"; "super"; "tuple"; "type"; "vars"; "zip" ]

(* The modules the compiler knows itself, whose names are in no file (what Check.import_names takes) *)
let own_modules =
  [ ("dataclasses", [ "FrozenInstanceError"; "InitVar"; "KW_ONLY"; "asdict("; "astuple("; "dataclass("; "field("; "fields("; "replace(" ]);
    ("enum", [ "Enum("; "Flag("; "IntEnum("; "IntFlag("; "StrEnum("; "auto(" ]);
    ("random", [ "random("; "seed(" ]);
    ("sys", [ "argv"; "exit("; "maxsize" ]);
    ("typing", [ "Annotated"; "Any"; "Callable"; "ClassVar"; "Coroutine"; "Final"; "Generator"; "Iterator"; "Literal"; "NamedTuple"; "NotRequired";
                 "Optional"; "Protocol"; "Required"; "Self"; "TYPE_CHECKING"; "TypeAlias"; "TypedDict"; "Union"; "assert_never("; "cast(";
                 "final("; "get_type_hints("; "overload("; "override(" ]);
    ("types", [ "TracebackType" ]); ("concurrent", []); ("concurrent.futures", [ "Future"; "InterpreterPoolExecutor(" ]);
    ("collections.abc", [ "Callable"; "Coroutine"; "Generator"; "Iterator" ]) ]

(* -- modules ------------------------------------------------------------------------- *)

(* the program's directory: the current one, or that of the file run first *)
let program_dir = ref ""
let search_dirs () = !program_dir :: Semantic.Stdmods.search_dirs ()
let identifier s = s <> "" && String.for_all (fun c -> c = '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) s

(* The modules of the package [parent] ("": the top) *)
let modules_in parent =
  let of_dir d =
    match Sys.readdir d with
    | exception Sys_error _ -> []
    | files ->
      List.filter_map (fun f ->
          if Filename.check_suffix f ".py" then
            let n = Filename.chop_suffix f ".py" in
            if identifier n && n <> "__init__" && n <> "__main__" then Some n else None
          else if identifier f && Sys.file_exists (Filename.concat (Filename.concat d f) "__init__.py") then Some f
          else None) (Array.to_list files) in
  let under d = List.fold_left Filename.concat d (if parent = "" then [] else String.split_on_char '.' parent) in
  let prefix = if parent = "" then "" else parent ^ "." in
  let own = List.filter_map (fun (m, _) ->
      if String.starts_with ~prefix m then
        let rest = String.sub m (String.length prefix) (String.length m - String.length prefix) in
        if String.contains rest '.' then None else Some rest
      else None) own_modules in
  own @ List.concat_map (fun d -> of_dir (under d)) (search_dirs ())

(* The file of a module; None: it has none *)
let module_file m =
  let parts = String.split_on_char '.' m in
  List.find_map (fun d ->
      let base = List.fold_left Filename.concat d parts in
      List.find_opt Sys.file_exists [ base ^ ".py"; Filename.concat base "__init__.py" ]) (search_dirs ())

let module_body m =
  match Option.map (fun f -> Syntax.Parse.module_ (Syntax.Parse.read_file f)) (module_file m) with
  | None | (exception (Syntax.Diag.Error _ | Sys_error _)) -> None
  | Some tree -> Some tree.body

(* The names a module's top binds, a function's or a class's with "(" *)
let module_names m =
  match List.assoc_opt m own_modules with
  | Some names -> names
  | None ->
    match module_body m with
    | None -> []
    | Some body ->
      let calls = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | A.ClassDef c -> Some c.cname | _ -> None) body in
      let values = Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names body) [] in
      let imported = List.concat_map W.import_names body in
      List.map (fun n -> n ^ "(") calls @ List.filter (fun n -> not (List.mem n calls)) (values @ imported) @ modules_in m

(* -- what is before the cursor ---------------------------------------------------------- *)

type place =
  | Module of string * string   (** the package, what is typed of the name *)
  | From of string * string     (** the module, what is typed of the name *)
  | Attribute of string * string   (** the names before the dot (`a.b`), what is typed after it *)
  | Name of string
  | Nothing

let is_name c = c = '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || Char.code c >= 128

(* [line]: the cursor's line, up to it *)
let place line =
  let n = String.length line in
  let rec back i = if i > 0 && (is_name line.[i - 1] || line.[i - 1] = '.') then back (i - 1) else i in
  let start = back n in
  let word = String.sub line start (n - start) in
  let words = List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun c -> if c = '\t' || c = ',' || c = '(' then ' ' else c) (String.sub line 0 start))) in
  let split w = match String.rindex_opt w '.' with
    | Some k -> (String.sub w 0 k, String.sub w (k + 1) (String.length w - k - 1))
    | None -> ("", w) in
  match words with
  | "import" :: _ when not (List.mem "as" words && List.nth words (List.length words - 1) = "as") -> let p, w = split word in Module (p, w)
  | [ "from" ] -> let p, w = split word in Module (p, w)
  | [ "from"; m ] when word <> "" && String.starts_with ~prefix:word "import" && m <> "" -> Name word
  | "from" :: m :: "import" :: _ -> From (m, word)
  | _ ->
    (* (in a string or a comment: nothing) *)
    let quotes c = List.length (String.split_on_char c (String.sub line 0 start)) - 1 in
    if quotes '"' mod 2 = 1 || quotes '\'' mod 2 = 1 then Nothing
    else match split word with
      | "", w when not (String.contains word '.') -> if w = "" then Nothing else Name w
      | base, w when List.for_all (fun p -> p <> "" && not (p.[0] >= '0' && p.[0] <= '9')) (String.split_on_char '.' base) -> Attribute (base, w)
      | _ -> Nothing

(* The candidates for what is typed, sorted: the names that begin with it, those with an underscore
   first only where one is typed *)
let choose typed names =
  List.sort_uniq compare names
  |> List.filter (fun n -> String.starts_with ~prefix:typed n && (typed <> "" || n.[0] <> '_'))

let common = function
  | [] -> ""
  | first :: rest ->
    let same a b = let rec go i = if i < String.length a && i < String.length b && a.[i] = b.[i] then go (i + 1) else i in String.sub a 0 (go 0) in
    List.fold_left same first rest

(* The candidates in columns of a window [cols] wide, at most [rows] rows *)
let columns ~rows ~cols names =
  let w = 2 + List.fold_left (fun w n -> max w (Term.width n)) 0 names in
  let per = max 1 (cols / w) in
  let count = List.length names in
  let lines = (count + per - 1) / per in
  let table = Array.of_list names in
  let pad s = s ^ String.make (max 0 (w - Term.width s)) ' ' in
  let line i =
    let cells = List.filter_map (fun c -> let k = (c * lines) + i in if k < count then Some table.(k) else None) (List.init per Fun.id) in
    let rec join = function [] -> "" | [ x ] -> x | x :: r -> pad x ^ join r in
    join cells in
  let shown = List.init (min lines rows) line in
  if lines > rows then List.filteri (fun i _ -> i < rows - 1) shown @ [ Printf.sprintf "(%d names)" count ] else shown
