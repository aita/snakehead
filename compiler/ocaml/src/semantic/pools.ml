(* SPDX-License-Identifier: MIT *)
(* The two kinds of executor of concurrent.futures (SPEC.md 5.3), of which a program has one.

   InterpreterPoolExecutor's jobs run on heaps of their own, and its Future is the checker's (TJob). A
   ThreadPoolExecutor's share the program's heap: it, its Future, wait() and as_completed() are
   stdlib/concurrent/futures. CPython has one class Future for both, so a program that names both executors is an
   error, and which of the two its Future is depends on the whole program: the first module met that takes a
   name of the package's other than the first executor and Future loads the program again, with thread pools. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let error = Syntax.Diag.error

(* Whether concurrent.futures is stdlib/'s package. Lifetime: one program. *)
let on = ref false

exception Load_again

(* Whether the program has a package of that name itself, which [find] finds before stdlib/'s *)
let own_package find =
  List.exists (fun m -> match find m with Some (path, _) -> not (Stdmods.in_dir path) | None -> false) [ "concurrent"; "concurrent.futures" ]

let both loc =
  error loc "a program that uses ThreadPoolExecutor cannot use InterpreterPoolExecutor too yet: their Futures are of two kinds here (a job's result comes from a heap of its own)"

(* A name the package does not have here *)
let no_name loc x = match x with
  | "InterpreterPoolExecutor" ->
    error loc "InterpreterPoolExecutor is imported by its name here, in a program without the other names of concurrent.futures: from concurrent.futures import InterpreterPoolExecutor, Future"
  | "ProcessPoolExecutor" -> error loc "ProcessPoolExecutor is not supported: a program starts no processes (ThreadPoolExecutor, or InterpreterPoolExecutor for jobs on heaps of their own)"
  | _ -> error loc "module concurrent.futures has no name %s" x

(* The imports of a module of the program's: they may turn thread pools on *)
let check ~dynamic (body : A.stmt list) =
  let turn_on (l : A.loc) =
    if dynamic then error l "a thread pool in dynamic code is not supported yet: its Future is generic, which no Any holds (write the module that uses it with type hints)";
    if not !on then (on := true; raise Load_again) in
  let rec walk (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some "concurrent.futures", names, 0) ->
       List.iter (fun (a : A.alias) -> match a.aname with
           | "InterpreterPoolExecutor" -> if !on then both a.alias_loc
           | "Future" -> ()
           | "ProcessPoolExecutor" -> no_name a.alias_loc a.aname
           | _ -> turn_on a.alias_loc) names
     | A.ImportFrom (Some "snakehead.futures", _, 0) -> if !on then both s.sloc
     | A.ImportFrom (Some "concurrent", names, 0) when List.exists (fun (a : A.alias) -> a.aname = "futures") names -> turn_on s.sloc
     | A.Import names when List.exists (fun (a : A.alias) -> a.aname = "concurrent.futures") names -> turn_on s.sloc
     | A.FunctionDef f -> List.iter walk f.body
     | A.ClassDef c -> List.iter walk c.cbody
     | _ -> ());
    match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter walk) (W.blocks s) in
  List.iter walk body

(* The package's TimeoutError, the built-in one by another name: its import is dropped, and what reads it from the
   package reads the built-in. *)
let module_ (m : A.module_) : A.module_ =
  if not !on then m
  else begin
    let packages = ref [] in   (* what the package is called: concurrent.futures, cf *)
    let rec imports (s : A.stmt) : A.stmt list = match s.s with
      | A.ImportFrom (Some "concurrent.futures", names, 0) when List.exists (fun (a : A.alias) -> a.aname = "TimeoutError") names ->
        List.iter (fun (a : A.alias) -> if a.aname = "TimeoutError" && a.asname <> None && a.asname <> Some "TimeoutError" then
                      error a.alias_loc "concurrent.futures.TimeoutError is the built-in TimeoutError: write that name") names;
        (match List.filter (fun (a : A.alias) -> a.aname <> "TimeoutError") names with
         | [] -> [ { s with s = A.ImportFrom (Some "concurrent.futures", [ { (List.hd names) with aname = "Future"; asname = Some "$Future" } ], 0) } ]
         | rest -> [ { s with s = A.ImportFrom (Some "concurrent.futures", rest, 0) } ])
      | A.ImportFrom (Some "concurrent", names, 0) ->
        List.iter (fun (a : A.alias) -> if a.aname = "futures" then packages := Option.value a.asname ~default:"futures" :: !packages) names; [ s ]
      | A.Import names ->
        List.iter (fun (a : A.alias) -> if a.aname = "concurrent.futures" then packages := Option.value a.asname ~default:"concurrent.futures" :: !packages) names; [ s ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map imports f.body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map imports c.cbody } } ]
      | _ -> [ W.map_blocks (List.concat_map imports) s ] in
    let body = List.concat_map imports m.body in
    let own = List.exists (fun s -> W.def_name s = Some "TimeoutError") body in
    let read (e : A.expr) = match e.desc with
      | A.Attribute (b, "TimeoutError") when (match W.dotted_name b with Some n -> List.mem n !packages | None -> false) ->
        if own then error e.loc "concurrent.futures.TimeoutError is the built-in TimeoutError, whose name this module gives to something else: rename that";
        { e with desc = A.Name "TimeoutError" }
      | _ -> e in
    { A.body = if !packages = [] then body else List.map (Syntax.Ctxmgr.map_stmt read) body }
  end
