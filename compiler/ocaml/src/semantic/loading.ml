(* SPDX-License-Identifier: MIT *)
(* importlib.import_module and sys.path in a program compiled to C++ (docs/design/loading.md, 3): what they load is
   bytecode, which only a program that runs on the register VM can. An error when the program is compiled, at the
   import or the read that needs it. *)
module A = Syntax.Ast

let place (m : Hir.module_) =
  let found = ref None in
  let at (loc : A.loc) = if !found = None then found := Some loc in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Import names when List.exists (fun (a : A.alias) -> a.aname = "importlib") names -> at s.sloc
     | A.ImportFrom (Some "importlib", _, 0) -> at s.sloc
     | _ -> ());
    List.iter (fun e -> ignore (Syntax.Ast_walk.exists_expr (fun (e : A.expr) ->
        (match e.desc with A.Attribute ({ desc = A.Name "sys"; _ }, "path") -> at e.loc | _ -> ()); false) e)) (Syntax.Ast_walk.stmt_exprs s);
    List.iter (List.iter stmt) (Syntax.Ast_walk.blocks s);
    match s.s with A.FunctionDef f -> List.iter stmt f.body | A.ClassDef c -> List.iter stmt c.cbody | _ -> () in
  (match Syntax.Parse.module_ m.source with
   | tree -> List.iter stmt tree.body
   | exception Syntax.Diag.Error _ -> ());
  !found

(* A program compiled to C++ that loads modules holds the register VM (docs/design/vm-in-programs.md), which has
   one thread, and an int of any size or of 64 bits. What else it needs is of the toolchain (Driver.Build). *)
let check_compiled (p : Hir.program) =
  (* [tested]: what is said where the tests of the program load them, by a runner that is in no file (Driver.Tests) *)
  let refuse ~tested msg =
    if !Context.test_names <> None then failwith ("snakehead test --native: " ^ tested);
    let places = List.filter_map (fun (m : Hir.module_) ->
        if Stdmods.is_std_module m.mod_name then None else Option.map (fun loc -> (m, loc)) (place m)) p.modules in
    (match places with (m, _) :: _ -> Syntax.Diag.file := m.file | [] -> ());
    raise (Syntax.Diag.Error ((match places with (_, loc) :: _ -> loc | [] -> A.no_loc), msg)) in
  if !Syntax.Threads.on then
    refuse ~tested:"the program imports threading, and the register VM that the tests run on has one thread" "a program that imports threading cannot load modules (importlib.import_module, sys.path) yet: the bytecode they are in runs on one thread";
  if not !Syntax.Int_mode.bigint && !Syntax.Int_mode.bits = 32 then   (* (its instructions have ints of 64 bits for the ends of slices and the like) *)
    refuse ~tested:"the register VM that the tests run on has no ints of 32 bits: not with --int 32 (build(int=...) in the project file)" "importlib.import_module and sys.path load bytecode, whose ints have 64 bits at least: not with --int 32 (build(int=...) in the project file)"
