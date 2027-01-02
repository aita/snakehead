(* SPDX-License-Identifier: MIT *)
(* Built-in names that are functions of stdlib/: a module that uses one, and does not bind the
   name itself, imports it. open() is io's (docs/design/files.md). *)

module A = Ast
module W = Ast_walk

(* `from [m] import [name]` (as [as_]) first in [body], after its docstring and its __future__ imports *)
let add ~m ?as_ name (body : A.stmt list) =
  let at = match body with s :: _ -> { s.A.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
  (* (one that a pass makes in place of a statement of its own has no line: a def may be the module's first, which this one is not) *)
  let at_def = match body with { s = A.FunctionDef _ | A.ClassDef _; _ } :: _ -> true | _ -> false in
  let at = if m = "_dyn_cell" || (at_def && (m = "snakehead_complex" || m = "snakehead_groups")) then { at with line = 0; end_line = 0 } else at in
  let import = { A.s = A.ImportFrom (Some m, [ { A.aname = name; asname = (if as_ = Some name then None else as_); alias_loc = at } ], 0); sloc = at } in
  let rec future = function
    | ({ A.s = A.ImportFrom (Some "__future__", _, _); _ } as f) :: rest -> f :: future rest
    | rest -> import :: rest in
  match body with
  | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: future rest
  | _ -> future body

(* The place of what a pass puts first in [body], and [stmts] there: after the docstring and the imports of __future__ *)
let rec first_loc = function
  | { A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } :: (_ :: _ as rest) -> first_loc rest
  | (s : A.stmt) :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col }
  | [] -> A.no_loc
let rec first stmts = function
  | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ } | A.ImportFrom (Some "__future__", _, _); _ } as s) :: rest -> s :: first stmts rest
  | rest -> stmts @ rest

(* Whether [body] reads the name [n] anywhere *)
let reads n (body : A.stmt list) =
  let found = ref false in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.Name x when x = n -> found := true | _ -> ()); e) s)) body;
  !found

(* Whether an annotation in [body] names [n], in a string or not *)
let annotates n (body : A.stmt list) =
  let rec has (e : A.expr) = match e.desc with
    | A.Name x -> x = n
    | A.Constant (A.Str t) ->
      let k = String.length n in
      let rec at i = i + k <= String.length t && (String.sub t i k = n || at (i + 1)) in
      at 0
    | _ -> List.exists has (W.children e) in
  let opt = Option.fold ~none:false ~some:has in
  let arg (a : A.arg) = opt a.annotation in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       let a = f.fargs in
       List.exists arg (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
       || opt f.returns || List.exists stmt f.body
     | A.ClassDef c -> List.exists stmt c.cbody
     | A.AnnAssign (_, a, _, _) -> has a
     | _ -> false)
    || List.exists (List.exists stmt) (W.blocks s) in
  List.exists stmt body

(* Whether the module's top binds [n]: a def, a class, an import, an assignment *)
let binds n (body : A.stmt list) =
  let rec target (e : A.expr) = match e.desc with
    | A.Name x -> x = n
    | A.Tuple xs | A.List xs -> List.exists target xs
    | A.Starred x -> target x
    | _ -> false in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> f.fname = n
     | A.ClassDef c -> c.cname = n
     | A.Import als -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)) = n) als
     | A.ImportFrom (_, als, _) -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:a.aname = n) als
     | A.Assign (ts, _) -> List.exists target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
     | A.For (t, _, _, _) -> target t
     | A.With (items, _) -> List.exists (fun (i : A.withitem) -> Option.fold ~none:false ~some:target i.optional_vars) items
     | _ -> false)
    || (match s.s with A.FunctionDef _ | A.ClassDef _ -> false | _ -> List.exists (List.exists stmt) (W.blocks s)) in
  List.exists stmt body

(* The files of sys, which io makes when they are first read, and io's function for each *)
let sys_files = [ ("stdin", "_sys_stdin"); ("stdout", "_sys_stdout"); ("stderr", "_sys_stderr");
                  ("__stdout__", "_own_sys_stdout"); ("__stderr__", "_own_sys_stderr") ]

(* The rest of sys, which stdlib/snakehead_sys.py defines (sys.path: stdlib/_snakehead_path.py, which a program that
   does not read it is without) *)
let sys_values = List.map (fun n -> (n, "_sys_" ^ n))
    [ "platform"; "byteorder"; "maxunicode"; "float_info"; "getdefaultencoding"; "getfilesystemencoding"; "exit"; "path" ]

(* sys.version_info, the CPython whose behaviour is Snakehead's: read as a constant *)
let version = [ 3; 14 ]
let int_ loc n = A.mk (A.Constant (A.Int (string_of_int n))) loc

(* typing's names of files, and the classes of io's they are to typed code *)
let typing_files = [ ("TextIO", "TextIOBase"); ("BinaryIO", "_BinaryBase") ]

(* The names any block of [body] binds to the module [m] (import m [as x]) *)
let module_names m (body : A.stmt list) =
  let found = ref [] in
  let rec walk (s : A.stmt) =
    (match s.s with
     | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = m then found := Option.value a.asname ~default:m :: !found) als
     | _ -> ());
    List.iter (List.iter walk) (W.blocks s);
    match s.s with A.FunctionDef f -> List.iter walk f.body | A.ClassDef c -> List.iter walk c.cbody | _ -> () in
  List.iter walk body;
  !found

(* `f = open(p)` whose f is only read, written or iterated, with no `with` and no f.close(): CPython
   closes it at its last reference, Snakehead at a collection or when the program ends *)
let unclosed : (string * A.loc * string) list ref = ref []

let warn_unclosed () =
  let file = !Diag.file in
  List.iter (fun (path, loc, n) ->
      Diag.file := path;
      Diag.warn Diag.May_diff loc
        ~hint:(Printf.sprintf "write `with open(...) as %s:`, or call %s.close()" n n)
        "the file %s is never closed: it is when a collection finds it or the program ends, where CPython closes it at its last reference" n)
    (List.rev !unclosed);
  Diag.file := file

let find_unclosed (m : A.module_) =
  let is_open (e : A.expr) = match e.desc with A.Call ({ desc = A.Name "open"; _ }, _, _) -> true | _ -> false in
  let rec opened (s : A.stmt) = match s.s with
    | A.Assign ([ { desc = A.Name n; _ } ], v) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _) when is_open v -> [ (n, v) ]
    | A.FunctionDef _ | A.ClassDef _ -> []
    | _ -> List.concat_map (List.concat_map opened) (W.blocks s) in
  let scope (body : A.stmt list) =
    List.iter (fun (n, (v : A.expr)) ->
        (* a use that is not a method called on it, but close(): it is closed, or something else has it *)
        let all = ref 0 and plain = ref 0 in
        List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) ->
            (match e.desc with
             | A.Name x when x = n -> incr all
             | A.Attribute ({ desc = A.Name x; _ }, a) when x = n && a <> "close" -> incr plain
             | _ -> ()); e) s)) body;
        let rec loops (s : A.stmt) =
          (match s.s with A.For (_, { desc = A.Name x; _ }, _, _) when x = n -> incr plain | _ -> ());
          (match s.s with A.Assign ([ { desc = A.Name x; _ } ], _) | A.AnnAssign ({ desc = A.Name x; _ }, _, _, _) when x = n -> decr all | _ -> ());
          List.iter (List.iter loops) (W.blocks s) in
        List.iter loops body;
        if !all = !plain then unclosed := (!Diag.file, v.loc, n) :: !unclosed)
      (List.concat_map opened body) in
  scope m.body;
  let rec defs (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> scope f.body; List.iter defs f.body
     | A.ClassDef c -> List.iter defs c.cbody
     | _ -> List.iter (List.iter defs) (W.blocks s)) in
  List.iter defs m.body

(* The files of stdlib/io.py that a module uses by names of other modules, or by none: open() and
   input(); sys.stdin, sys.stdout and sys.stderr, calls of io's functions that give them (but for
   print()'s file=sys.stdout and file=sys.stderr, which print() writes to itself); typing's TextIO,
   BinaryIO and IO[str | bytes], io's classes. And print(..., file=f, flush=True) becomes two statements. *)
let files ~allowed (m : A.module_) : A.module_ =
  let used = ref [] and values = ref [] in
  if allowed && not (binds "open" m.body) then find_unclosed m;
  let sys_files = if allowed then sys_files else [] and typing_files = if allowed then typing_files else [] in
  let use n = if not (List.mem n !used) then used := !used @ [ n ] in
  (* snakehead.log's names here, and those of its Text and Json *)
  let imported from names =
    let found = ref [] in
    let rec walk (s : A.stmt) =
      (match s.s with
       | A.ImportFrom (Some f, als, 0) when f = from ->
         List.iter (fun (a : A.alias) -> if List.mem a.aname names then found := Option.value a.asname ~default:a.aname :: !found) als
       | _ -> ());
      match s.s with A.FunctionDef f -> List.iter walk f.body | A.ClassDef c -> List.iter walk c.cbody | _ -> List.iter (List.iter walk) (W.blocks s) in
    List.iter walk m.body;
    !found in
  let logs = imported "snakehead" [ "log" ] and log_names = imported "snakehead.log" [ "Text"; "Json" ] in
  let sys = module_names "sys" m.body and typing = module_names "typing" m.body in
  (* `from sys import stdin`: the names, whose reads are the calls *)
  let from_sys = Hashtbl.create 4 in
  let rec imports (s : A.stmt) : A.stmt list =
    match s.s with
    | A.ImportFrom (Some "sys", als, 0) when List.exists (fun (a : A.alias) -> List.mem_assoc a.aname sys_files) als ->
      let mine, rest = List.partition (fun (a : A.alias) -> List.mem_assoc a.aname sys_files) als in
      List.iter (fun (a : A.alias) -> Hashtbl.replace from_sys (Option.value a.asname ~default:a.aname) a.aname) mine;
      [ { s with s = (if rest = [] then A.Pass else A.ImportFrom (Some "sys", rest, 0)) } ]
    | A.ImportFrom (Some "typing", als, 0) when List.exists (fun (a : A.alias) -> List.mem_assoc a.aname typing_files || a.aname = "IO") als ->
      let mine, rest = List.partition (fun (a : A.alias) -> List.mem_assoc a.aname typing_files) als in
      let rest = List.filter (fun (a : A.alias) -> a.aname <> "IO") rest in
      (if rest = [] then [] else [ { s with s = A.ImportFrom (Some "typing", rest, 0) } ])
      @ (if mine = [] then [ { s with s = A.Pass } ]
         else [ { s with s = A.ImportFrom (Some "io", List.map (fun (a : A.alias) ->
             { a with aname = List.assoc a.aname typing_files; asname = Some (Option.value a.asname ~default:a.aname) }) mine, 0) } ])
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map imports f.body } } ]
    | A.If (c, x, o) -> [ { s with s = A.If (c, List.concat_map imports x, List.concat_map imports o) } ]
    | _ -> [ s ] in
  let io_name = List.exists (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "typing", als, 0) -> List.exists (fun (a : A.alias) -> a.aname = "IO" && a.asname = None) als | _ -> false) m.body in
  let body = List.concat_map imports m.body in
  let file name loc = use (List.assoc name sys_files); A.Call (A.mk (A.Name (List.assoc name sys_files)) loc, [], []) in
  (* (children first, so print's own file= was rewritten: put back) *)
  let expr (e : A.expr) =
    match e.desc with
    | A.Attribute ({ desc = A.Name s; _ }, f) when List.mem s sys && List.mem_assoc f sys_files -> { e with desc = file f e.loc }
    | A.Attribute ({ desc = A.Name s; _ }, f) when List.mem s sys && List.mem_assoc f sys_values ->
      let n = List.assoc f sys_values in
      if not (List.mem n !values) then values := !values @ [ n ];
      { e with desc = A.Name n }
    | A.Attribute ({ desc = A.Attribute ({ desc = A.Name s; _ }, "version_info"); _ }, ("major" | "minor" as f)) when List.mem s sys ->
      int_ e.loc (List.nth version (if f = "major" then 0 else 1))
    | A.Subscript ({ desc = A.Attribute ({ desc = A.Name s; _ }, "version_info"); _ }, { desc = A.Constant (A.Int ("0" | "1" as i)); _ }) when List.mem s sys ->
      int_ e.loc (List.nth version (int_of_string i))
    | A.Compare ({ desc = A.Attribute ({ desc = A.Name s; _ }, "version_info"); _ }, [ op ], [ { desc = A.Tuple xs; _ } ])
      when List.mem s sys && xs <> [] && List.for_all (fun (x : A.expr) -> match x.desc with A.Constant (A.Int _) -> true | _ -> false) xs ->
      (* against (3, 11): the versions that are asked about are other than 3.14.0's own last parts *)
      let given = List.map (fun (x : A.expr) -> match x.desc with A.Constant (A.Int n) -> int_of_string n | _ -> 0) xs in
      let c = compare (version @ [ 0 ]) given in
      let v = match op with A.Lt -> c < 0 | A.LtE -> c <= 0 | A.Gt -> c > 0 | A.GtE -> c >= 0 | A.Eq -> c = 0 | _ -> c <> 0 in
      { e with desc = A.Constant (A.Bool v) }
    | A.Call ({ desc = A.Name "_sys_exit"; loc }, args, kws) ->   (* the compiler's own statement *)
      { e with desc = A.Call (A.mk (A.Attribute (A.mk (A.Name (List.hd sys)) loc, "exit")) loc, args, kws) }
    | A.Name n when Hashtbl.mem from_sys n -> { e with desc = file (Hashtbl.find from_sys n) e.loc }
    | A.Attribute ({ desc = A.Name t; _ }, f) when List.mem t typing && List.mem_assoc f typing_files ->
      let c = List.assoc f typing_files in use c; { e with desc = A.Name c }
    (* log.Text(sys.stderr): the runtime's own stream, as print's (Check_library.log_std) *)
    | A.Call (f, { desc = A.Call ({ desc = A.Name ("_sys_stdout" | "_sys_stderr" as std); loc }, [], []); _ } :: args, kws)
      when sys <> [] && (match f.desc with
          | A.Attribute ({ desc = A.Name l; _ }, ("Text" | "Json")) -> List.mem l logs
          | A.Name n -> List.mem n log_names
          | _ -> false) ->
      { e with desc = A.Call (f, A.mk (A.Attribute (A.mk (A.Name (List.hd sys)) loc, if std = "_sys_stdout" then "stdout" else "stderr")) loc :: args, kws) }
    | A.Call (({ desc = A.Name "input"; _ } as p), [ x ], []) when (match x.desc with A.Constant (A.Str _) | A.Starred _ -> false | _ -> true) ->
      { e with desc = A.Call (p, [ A.mk (A.JoinedStr [ A.mk (A.FormattedValue (x, 115, None)) x.loc ]) x.loc ], []) }
    | A.Call (({ desc = A.Name "print"; _ } as p), args, kws) ->
      let native (k : A.keyword) = match (k.arg, k.value.desc) with
        | Some "file", A.Call ({ desc = A.Name ("_sys_stdout" | "_sys_stderr" as f); _ }, [], []) ->
          { k with value = A.mk (A.Attribute (A.mk (A.Name "sys") k.value.loc, if f = "_sys_stdout" then "stdout" else "stderr")) k.value.loc }
        | _ -> k in
      let kws = List.filter (fun (k : A.keyword) -> match (k.arg, k.value.desc) with
          | Some "file", A.Constant A.None_ | Some "flush", A.Constant (A.Bool false) -> false | _ -> true) kws in
      { e with desc = A.Call (p, args, List.map native kws) }
    | _ -> e in
  let rec annotation (e : A.expr) =
    let e = Ctxmgr.map_expr expr e in
    Ctxmgr.map_expr (fun (e : A.expr) ->
        let is_io (b : A.expr) = match b.desc with
          | A.Name "IO" -> io_name
          | A.Attribute ({ desc = A.Name t; _ }, "IO") -> List.mem t typing
          | _ -> false in
        match e.desc with
        | A.Subscript (b, { desc = A.Name "str"; _ }) when is_io b -> use "TextIOBase"; { e with desc = A.Name "TextIOBase" }
        | A.Subscript (b, { desc = A.Name "bytes"; _ }) when is_io b -> use "_BinaryBase"; { e with desc = A.Name "_BinaryBase" }
        | A.Constant (A.Str t) when String.length t > 1 && (io_name || typing <> []) && String.length t < 200
                                    && (let n = String.length t in let rec has i = i + 1 < n && ((t.[i] = 'I' && t.[i + 1] = 'O') || has (i + 1)) in has 0) ->
          annotation (W.parse_string_annotation e.loc t)
        | _ -> e) e in
  let arg (a : A.arg) = { a with annotation = Option.map annotation a.annotation } in
  let rec stmt (s : A.stmt) : A.stmt list =
    let b = List.concat_map stmt in
    match s.s with
    | A.FunctionDef f ->
      let a = f.fargs in
      let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                           kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
      [ { s with s = A.FunctionDef { f with fargs; returns = Option.map annotation f.returns; body = b f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = b c.cbody } } ]
    | A.Assign ([ { desc = A.Call ({ desc = A.Name ("_sys_stdout" | "_sys_stderr" as n); _ } as f, [], []); _ } as t ], v) ->
      use ("_set" ^ n);
      [ { s with s = A.Expr { t with desc = A.Call ({ f with desc = A.Name ("_set" ^ n) }, [ v ], []) } } ]
    (* (buf = sys.stdout = v) *)
    | A.Assign ([ ({ desc = A.Name _; _ } as x); ({ desc = A.Call ({ desc = A.Name ("_sys_stdout" | "_sys_stderr"); _ }, [], []); _ } as t) ], v) ->
      { s with s = A.Assign ([ x ], v) } :: stmt { s with s = A.Assign ([ t ], x) }
    | A.AnnAssign (t, a, v, simple) -> [ { s with s = A.AnnAssign (t, annotation a, v, simple) } ]
    | A.If (c, x, o) -> [ { s with s = A.If (c, b x, b o) } ]
    | A.While (c, x, o) -> [ { s with s = A.While (c, b x, b o) } ]
    | A.For (t, it, x, o) -> [ { s with s = A.For (t, it, b x, b o) } ]
    | A.With (items, x) -> [ { s with s = A.With (items, b x) } ]
    | A.Try (x, hs, o, f) -> [ { s with s = A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b o, b f) } ]
    | A.Match (x, cases) -> [ { s with s = A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = b c.mbody }) cases) } ]
    | A.Expr ({ desc = A.Call (({ desc = A.Name "print"; _ } as p), args, kws); _ } as e)
      when List.exists (fun (k : A.keyword) -> k.arg = Some "flush") kws
           (* (the standard streams' is the checker's own: flushed_print) *)
           && List.exists (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with
               | A.Attribute ({ desc = A.Name "sys"; _ }, ("stdout" | "stderr")) -> false | _ -> true)) kws ->
      let flush, kws = List.partition (fun (k : A.keyword) -> k.arg = Some "flush") kws in
      let target = match List.find_opt (fun (k : A.keyword) -> k.arg = Some "file") kws with
        | Some { value = { desc = A.Name _ | A.Attribute ({ desc = A.Name _; _ }, _); _ } as v; _ } -> v
        | Some k -> Diag.error k.value.loc "print(file=..., flush=...) takes the file's name here: assign it to a variable first"
        | None -> assert false in
      let done_ = { s with s = A.Expr (A.mk (A.Call (A.mk (A.Attribute (target, "flush")) e.loc, [], [])) e.loc) } in
      [ { s with s = A.Expr { e with desc = A.Call (p, args, kws) } };
        (match flush with
         | { value = { desc = A.Constant (A.Bool true); _ }; _ } :: _ -> done_
         | k :: _ -> { s with s = A.If (k.value, [ done_ ], []) }
         | [] -> done_) ]
    | _ -> [ s ] in
  let body = List.concat_map (fun s -> stmt (Ctxmgr.map_stmt expr s)) body in
  if allowed then List.iter (fun n -> if reads n body && not (binds n body) then use n) [ "open"; "input" ];
  (* sys.stdout = f, and what the module reads of it then *)
  let assigned = List.filter (fun n -> List.mem ("_set" ^ n) !used) [ "_sys_stdout"; "_sys_stderr" ] in
  let body = if assigned = [] then body else List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
      | A.Name n when List.mem n assigned -> use ("_now" ^ n); { e with desc = A.Name ("_now" ^ n) }
      | _ -> e)) body in
  (* (sys.exit read alone among calls of it) *)
  let values = List.filter (fun n -> reads n body) !values in
  (* (a standard stream that only a print() names is the print()'s own) *)
  let used = List.filter (fun n -> not (String.starts_with ~prefix:"_sys_" n) || reads n body) !used in
  let body = List.fold_left (fun body n -> add ~m:"io" n body) body used in
  { A.body = List.fold_left (fun body n -> add ~m:(if n = "_sys_path" then "_snakehead_path" else "snakehead_sys") n body) body values }

(* -- modules of stdlib/ that some systems do not have yet ------------------------------------------- *)

(* The module, the function of its own that raises ImportError on such a system, and those systems. An
   import of it is there for the checker on every system; when it runs, it calls the function, as
   CPython's import of a module its platform is without raises (docs/differences.md). *)
let some_systems = [ ("subprocess", "_snk_on_this_system", [ "Windows"; "WebAssembly" ]); ("socket", "_snk_on_this_system", [ "WebAssembly" ]) ]

(* The system the program is built for, where it is one of those *)
let target : string option ref = ref None

(* Their imports that no `except ImportError` is around: where, and the module *)
let uncaught : (string * A.loc * string) list ref = ref []

let warn_uncaught () =
  let file = !Diag.file in
  List.iter (fun (path, loc, m) ->
      let _, _, without = List.find (fun (n, _, _) -> n = m) some_systems in
      match !target with
      | Some system when List.mem system without ->
        Diag.file := path;
        Diag.warn Diag.May_diff loc ~hint:(Printf.sprintf "put it in a try with an `except ImportError`, and do without %s there" m)
          "%s is not supported on %s yet, which this program is built for: this import raises ImportError when it runs" m system
      | _ -> ()) (List.rev !uncaught);
  Diag.file := file

(* Whether the except clause takes an ImportError *)
let catches_import (h : A.handler) =
  let rec named (e : A.expr) = match e.desc with
    | A.Name ("ImportError" | "ModuleNotFoundError" | "Exception" | "BaseException") -> true
    | A.Tuple xs -> List.exists named xs
    | _ -> false in
  match h.htype with None -> true | Some t -> named t

let on_some_systems (m : A.module_) : A.module_ =
  let used = ref [] in
  let here n = "_snk_on_this_system_" ^ n in
  let named n = List.find_opt (fun (m, _, _) -> m = n) some_systems in
  let limited (s : A.stmt) = match s.s with
    | A.Import als -> List.filter_map (fun (a : A.alias) -> Option.map (fun (m, _, _) -> (a.alias_loc, m)) (named a.aname)) als
    | A.ImportFrom (Some n, _, 0) -> Option.to_list (Option.map (fun (m, _, _) -> (s.sloc, m)) (named n))
    | _ -> [] in
  let is_import (s : A.stmt) = match s.s with A.Import _ | A.ImportFrom _ -> true | _ -> false in
  let calls ~caught (s : A.stmt) =
    List.map (fun (loc, n) ->
        if not (List.mem n !used) then used := !used @ [ n ];
        if not caught then uncaught := (!Diag.file, loc, n) :: !uncaught;
        { s with s = A.Expr (A.mk (A.Call (A.mk (A.Name (here n)) loc, [], [])) loc) }) (limited s) in
  let rec block ~top (body : A.stmt list) = List.concat_map (stmt ~top) body
  and stmt ~top (s : A.stmt) : A.stmt list = match s.s with
    | A.Import _ | A.ImportFrom _ -> s :: calls ~caught:false s
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = block ~top:false f.body } } ]
    | A.ClassDef c ->
      [ { s with s = A.ClassDef { c with cbody = List.concat_map (fun (x : A.stmt) -> match x.s with A.FunctionDef _ | A.ClassDef _ -> stmt ~top:false x | _ -> [ x ]) c.cbody } } ]
    | A.Try (body, handlers, orelse, final) when List.exists (fun x -> limited x <> []) body ->
      (* the imports first, then the calls: an import of a module that is there does nothing that can fail *)
      let caught = List.exists catches_import handlers in
      let rec leading seen = function
        | (x : A.stmt) :: rest when is_import x -> leading (x :: seen) rest
        | rest -> (List.rev seen, rest) in
      let imports, rest = leading [] body in
      let asked = List.concat_map (calls ~caught) imports in
      if top then [ { s with s = A.Try (imports @ asked @ rest, handlers, orelse, final) } ]
      else
        (* in a function an import stands before the try *)
        let there, others = List.partition (fun x -> limited x <> []) imports in
        there @ [ { s with s = A.Try (others @ asked @ rest, handlers, orelse, final) } ]
    | _ -> [ s ] in
  let body = block ~top:true m.body in
  let add body n =
    let _, ask, _ = List.find (fun (m, _, _) -> m = n) some_systems in
    List.map (fun (s : A.stmt) -> match s.s with
        | A.ImportFrom (Some m, [ { A.aname; asname = None; _ } as a ], 0) when m = n && aname = ask ->
          { s with s = A.ImportFrom (Some m, [ { a with asname = Some (here n) } ], 0) }
        | _ -> s) (add ~m:n ask body) in
  if !used = [] then m else { A.body = List.fold_left add body !used }
