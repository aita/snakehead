(* SPDX-License-Identifier: MIT *)
(* Modules whose names the compiler has elsewhere:

       import builtins                          builtins.print(x)               -->     print(x)
       from builtins import open as first                                       -->     first = open
       import importlib.metadata                importlib.metadata.version(n)   -->     _importlib_metadata.version(n)

   A name of builtins that the module binds itself, anywhere, is taken from _dyn_builtins, which has the built-in functions; its types are not
   there. importlib.metadata is a module of its own (stdlib/_importlib_metadata.py), so that a program that asks for a version does not get
   what importlib.import_module() takes; where the module calls a load(), which gives a module by its name, it gets that too. It is told where the
   module is, [up] packages below where packages are installed. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

let known = String.split_on_char ' ' "ArithmeticError AssertionError AttributeError BaseException BaseExceptionGroup BlockingIOError BrokenPipeError \
                                             BufferError BytesWarning ChildProcessError ConnectionAbortedError ConnectionError ConnectionRefusedError \
                                             ConnectionResetError DeprecationWarning EOFError Ellipsis EncodingWarning EnvironmentError Exception \
                                             ExceptionGroup False FileExistsError FileNotFoundError FloatingPointError FutureWarning GeneratorExit IOError \
                                             ImportError ImportWarning IndentationError IndexError InterruptedError IsADirectoryError KeyError \
                                             KeyboardInterrupt LookupError MemoryError ModuleNotFoundError NameError None NotADirectoryError NotImplemented \
                                             NotImplementedError OSError OverflowError PendingDeprecationWarning PermissionError ProcessLookupError \
                                             PythonFinalizationError RecursionError ReferenceError ResourceWarning RuntimeError RuntimeWarning \
                                             StopAsyncIteration StopIteration SyntaxError SyntaxWarning SystemError SystemExit TabError TimeoutError True \
                                             TypeError UnboundLocalError UnicodeDecodeError UnicodeEncodeError UnicodeError UnicodeTranslateError \
                                             UnicodeWarning UserWarning ValueError Warning ZeroDivisionError abs aiter all anext any ascii bin bool \
                                             breakpoint bytearray bytes callable chr classmethod compile complex delattr dict dir divmod enumerate eval \
                                             exec filter float format frozenset getattr globals hasattr hash hex id input int isinstance issubclass iter \
                                             len list locals map max memoryview min next object oct open ord pow print property range repr reversed round \
                                             set setattr slice sorted staticmethod str sum super tuple type vars zip __import__ __build_class__ __debug__"
let functions = [ "abs"; "all"; "any"; "bin"; "callable"; "chr"; "divmod"; "getattr"; "hasattr"; "hash"; "hex"; "id"; "isinstance"; "iter"; "len"; "max"; "min"; "next"; "oct";
                  "ord"; "pow"; "print"; "repr"; "round"; "setattr"; "sorted"; "sum" ]   (* (stdlib/_dyn_builtins.py) *)
let metadata = "_importlib_metadata"

let module_ ~dynamic ~up (m : A.module_) : A.module_ =
  (* what the program calls builtins; whether it says importlib.metadata.NAME; whether it imports either *)
  let builtins = Hashtbl.create 2 and dotted = ref false and seen = ref false in
  let bound (a : A.alias) = Option.value a.asname ~default:a.aname in
  let rec look (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> List.iter look f.body
     | A.ClassDef c -> List.iter look c.cbody
     | A.Import als ->
       List.iter (fun (a : A.alias) ->
           if a.aname = "builtins" then (seen := true; Hashtbl.replace builtins (bound a) ())
           else if a.aname = "importlib.metadata" then (seen := true; if a.asname = None then dotted := true)) als
     | A.ImportFrom (Some ("builtins" | "importlib.metadata"), _, 0) -> seen := true
     | A.ImportFrom (Some "importlib", als, 0) when List.exists (fun (a : A.alias) -> a.aname = "metadata") als -> seen := true
     | _ -> ());
    List.iter (List.iter look) (W.blocks s) in
  List.iter look m.body;
  if not !seen then m
  else begin
    (* (the module's own names, wherever they are bound) *)
    let own = Hashtbl.create 32 in
    let rec names (s : A.stmt) =
      (match s.s with
       | A.FunctionDef f -> Hashtbl.replace own f.fname (); Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.own_names f)
       | A.ClassDef c -> Hashtbl.replace own c.cname (); Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.assigned_names c.cbody)
       | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname <> "builtins" then Hashtbl.replace own (bound a) ()) als
       | A.ImportFrom (src, als, _) -> List.iter (fun (a : A.alias) -> if src <> Some "builtins" || (a.asname <> None && a.asname <> Some a.aname) then Hashtbl.replace own (bound a) ()) als
       | _ -> ());
      List.iter (List.iter names) (W.blocks s) in
    List.iter names m.body;
    Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.assigned_names m.body);
    let hidden = ref [] and loads = ref false and rest_of_importlib = ref false in
    let builtin ?(import = false) loc n : A.expr_desc =
      if not (List.mem n known) then begin
        (* (as the program runs: a version of Python that has it may be asked for first) *)
        if not dynamic then error loc "module 'builtins' has no attribute '%s'" n;
        if not (List.mem "missing" !hidden) then hidden := "missing" :: !hidden;
        A.Call (A.mk (A.Name "_snk_builtins_missing") loc, [ A.mk (A.Constant (A.Str n)) loc; A.mk (A.Constant (A.Bool import)) loc ], [])
      end
      else if not (Hashtbl.mem own n) then A.Name n
      else if dynamic && List.mem n functions then begin
        if not (List.mem n !hidden) then hidden := n :: !hidden;
        A.Name ("_snk_builtins_" ^ n)
      end
      else error loc "builtins.%s in a module that has a name %s of its own is not supported yet" n n in
    let of_builtins (e : A.expr) = match e.desc with A.Name b -> Hashtbl.mem builtins b && not (Hashtbl.mem own b) | _ -> false in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (b, n) when of_builtins b -> { e with desc = builtin e.loc n }
      | A.Call ({ desc = A.Name "hasattr"; _ }, [ b; { desc = A.Constant (A.Str n); _ } ], []) when of_builtins b -> { e with desc = A.Constant (A.Bool (List.mem n known)) }
      | A.Call ({ desc = A.Name "getattr"; _ }, b :: { desc = A.Constant (A.Str n); _ } :: other, []) when of_builtins b && (other = [] || List.mem n known) ->
        { e with desc = builtin e.loc n }
      | A.Call ({ desc = A.Name "getattr"; _ }, [ b; { desc = A.Constant (A.Str _); _ }; other ], []) when of_builtins b -> other
      | A.Attribute ({ desc = A.Name "importlib"; _ } as i, "metadata") when !dotted -> { i with desc = A.Name metadata }
      | A.Attribute ({ desc = A.Name "importlib"; _ }, _) when !dotted -> rest_of_importlib := true; e
      | A.Call ({ desc = A.Attribute (_, "load"); _ }, _, _) -> loads := true; e
      | _ -> e in
    let stored (s : A.stmt) = match s.s with
      | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with
          | A.Attribute (b, n) when of_builtins b -> error t.loc "builtins.%s = ...: giving a built-in name another value for every module is not supported" n
          | _ -> ()) ts
      | _ -> () in
    let some desc = function [] -> [] | als -> [ desc als ] in
    let filled (s : A.stmt) b = if b = [] then [ { s with s = A.Pass } ] else b in
    let rec stmt (s : A.stmt) : A.stmt list =
      stored s;
      match s.s with
      | A.Import als ->
        let als = List.filter_map (fun (a : A.alias) ->
            if a.aname = "builtins" then None
            else if a.aname = "importlib.metadata" then Some { a with aname = metadata } else Some a) als in
        some (fun als -> { s with s = A.Import als }) als
      | A.ImportFrom (Some "importlib.metadata", als, 0) -> [ { s with s = A.ImportFrom (Some metadata, als, 0) } ]
      | A.ImportFrom (Some "importlib", als, 0) when List.exists (fun (a : A.alias) -> a.aname = "metadata") als ->
        let ours, rest = List.partition (fun (a : A.alias) -> a.aname = "metadata") als in
        some (fun als -> { s with s = A.ImportFrom (Some "importlib", als, 0) }) rest
        @ [ { s with s = A.Import (List.map (fun (a : A.alias) -> { a with aname = metadata; asname = Some (bound a) }) ours) } ]
      | A.ImportFrom (Some "builtins", als, 0) ->
        List.concat_map (fun (a : A.alias) ->
            if a.aname = "*" then []
            else
              let value = { A.desc = builtin ~import:true a.alias_loc a.aname; loc = a.alias_loc } in
              if bound a = a.aname && List.mem a.aname known then [] else [ { s with s = A.Assign ([ { value with desc = A.Name (bound a) } ], value) } ]) als
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = filled s (List.concat_map stmt f.body) } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = filled s (List.concat_map stmt c.cbody) } } ]
      | _ -> [ W.map_blocks (fun b -> if b = [] then b else filled s (List.concat_map stmt b)) s ] in
    (* (the stores are looked at before the names in them are changed) *)
    let body = List.concat_map stmt m.body in
    let body = List.map (fun s -> Ctxmgr.map_hints (Ctxmgr.map_expr expr) (Ctxmgr.map_stmt expr s)) body in
    let body = List.fold_left (fun body n -> Implicit_import.add ~m:"_dyn_builtins" ~as_:("_snk_builtins_" ^ n) (n ^ "_") body) body !hidden in
    let first = Implicit_import.first and loc = Implicit_import.first_loc body in
    let e desc = A.mk desc loc and st s = { A.s; sloc = loc } in
    let import ?asname aname = st (A.Import [ { A.aname; asname; alias_loc = loc } ]) in
    let body = if !dotted && !rest_of_importlib then first [ import "importlib" ] body else body in
    let asks (s : A.stmt) = match s.s with A.Import als -> List.exists (fun (a : A.alias) -> a.aname = metadata) als | A.ImportFrom (Some m, _, 0) -> m = metadata | _ -> false in
    let rec asked (s : A.stmt) = asks s || (match s.s with A.FunctionDef f -> List.exists asked f.body | A.ClassDef c -> List.exists asked c.cbody | _ -> false) || List.exists (List.exists asked) (W.blocks s) in
    let body = if List.exists asked body then
        let call f args = st (A.Expr (e (A.Call (e (A.Attribute (e (A.Name "_snk_metadata"), f)), args, [])))) in
        first ([ import ~asname:"_snk_metadata" metadata; call "_found_at" [ e (A.Name "__file__"); e (A.Constant (A.Int (string_of_int up))) ] ]
               @ if !loads then [ import ~asname:"_snk_importlib" "importlib"; call "_load_by" [ e (A.Attribute (e (A.Name "_snk_importlib"), "import_module")) ] ] else []) body
      else body in
    { A.body }
  end
