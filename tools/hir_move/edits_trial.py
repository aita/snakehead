# SPDX-License-Identifier: MIT
from edit import run
run([
("List.assq_opt e l with","List.assq_opt (U.to_ast e) l with   (*T*)"),
("Some s -> s != e | None -> true) ->","Some s -> not (same_expr e s) | None -> true) ->   (*T*)"),
("{ U.desc = U.Name (n, _); loc } fn.name None","(a_name n loc) fn.name None"),
("""    let xs = List.mapi (fun k _ -> { A.name = Hidden.shorter_arg k; annotation = None; aloc = loc }) pts in
    let args = { A.posonlyargs = []; args = xs; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
""","""    let xs = List.mapi (fun k _ -> Hidden.shorter_arg k) pts in
    let args = U.params loc xs in
""",2),
("List.map (fun (x : A.arg) -> U.mk (U.Name (x.name, Made)) loc) xs","List.map (fun x -> a_name x loc) xs",2),
("""          let p = { A.name = "_value"; annotation = None; aloc = loc } in
""",""),
("""{ A.posonlyargs = []; args = [ p ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } body""","""(U.params loc [ "_value" ]) body"""),
("ann_ty fs.menv f in","ann_ty fs.menv (U.to_ast f) in",2),
("match ann_ty fs.menv f with","match ann_ty fs.menv (U.to_ast f) with"),
("let u = ann_ty fs.menv t in","let u = ann_ty fs.menv (U.to_ast t) in"),
("~body:f.fast.body","~body:(body_of f.fast)   (*T*)\n           "),
("~body:fn.fast.body","~body:(body_of fn.fast)",2),
("~body:m.mast.body","~body:(body_of m.mast)   (*T*)\n   "),
("(check_block fs f.fast.body)","(check_block fs (body_of f.fast))",2),
("f.fsig.params f.fast.body in","f.fsig.params (body_of f.fast) in   (*T*)"),
("~gen_elt:generator params f.fast.body in","~gen_elt:generator params (body_of f.fast) in   (*T*)"),
("Some cs -> st == cs.cs_append | None -> false) -> Some (Option.get fs.comp_state).cs_elts","Some cs -> same_stmt st cs.cs_append | None -> false) -> Some (List.map U.of_ast (Option.get fs.comp_state).cs_elts)   (*T*)"),
("stmt_call := Some e","stmt_call := Some (U.to_ast e)"),
("  current_unit := (match head with Some h -> h | None -> W.stmt_exprs st);","  let unit = (match head with Some h -> h | None -> W.stmt_exprs st) in\n  current_unit := List.map U.to_ast unit;   (*T*)"),
("drop_rebound fs !current_unit","drop_rebound fs unit   (*T*)"),
("forget_met !current_unit","forget_met unit   (*T*)"),
("W.overtaken !current_unit","W.overtaken unit"),
("let unit = !current_unit and bound_before","let bound_before"),
("cs_elts = [ elt ]; _ } as cs) when st == cs.cs_append -> comp_answer","cs_elts = [ elt ]; _ } as cs) when same_stmt st cs.cs_append -> Check.comp_answer"),
("when st == cs.cs_done","when same_stmt st cs.cs_done"),
("Some cs when st == cs.cs_append","Some cs when same_stmt st cs.cs_append"),
("List.memq st !never","List.memq (U.to_stmt st) !never"),
("never_checked := st :: !never","never_checked := U.to_stmt st :: !never"),
("fun s -> s != st) !never","fun s -> s != U.to_stmt st) !never"),
("List.find_map stored m.mast.body","List.find_map stored (body_of m.mast)"),
("W.binding_sites fs.body_ast","W.binding_sites (body_ast fs)"),
("fun (e, _) -> e == test) !match","fun (e, _) -> same_expr test e) !match"),
("[ s ] -> s == cs_append && target.desc = U.Name (Hidden.elt, _)","[ s ] -> same_stmt s cs_append && (match target.desc with U.Name (n, _) -> n = Hidden.elt | _ -> false)"),
])
run([
("  | A.Try (body, handlers, orelse, final) -> check_try","  | U.Try { s = A.Try (body, handlers, orelse, final); _ } -> Check.check_try"),
("  | A.Match (subject, cases) -> check_match","  | U.Match { s = A.Match (subject, cases); _ } -> Check.check_match"),
("  | A.Global _ -> []","  | U.Scope { s = A.Global _; _ } -> []"),
("  | A.Nonlocal names ->","  | U.Scope { s = A.Nonlocal names; _ } ->"),
("  | A.Import _ | A.ImportFrom _ ->","  | U.Import _ ->"),
("  | A.FunctionDef f -> nested_def fs loc f","  | U.FunctionDef f -> nested_def fs loc f"),
("  | A.ClassDef _ -> error","  | U.ClassDef _ -> error"),
])
run([
("    | A.Try (b, hs, o, f) -> re (A.Try (block b, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block o, block f))\n","    | U.Try st | U.Match st -> [ U.of_stmt (Syntax.Ast_walk.map_blocks (fun b -> List.map U.to_stmt (block (List.map U.of_stmt b))) st) ]   (*T*)\n"),
("    | A.Match (x, cases) -> re (A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = block c.mbody }) cases))\n",""),
("    | A.FunctionDef f -> Some f.fname","    | U.FunctionDef { s = A.FunctionDef f; _ } -> Some f.fname   (*T*)"),
])
