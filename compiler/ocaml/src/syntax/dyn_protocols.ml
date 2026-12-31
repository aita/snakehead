(* SPDX-License-Identifier: MIT *)
(* A Protocol of dynamic code: an ordinary class, as it is when CPython runs. Typed code's Protocol is a wrapper of the
   objects that conform to it, which an Any cannot be shown to do before the program runs; dynamic code asks nothing of the
   hint `x: P`, as CPython does not, so there it is an Any (Semantic.Types.ann_ty). A class of the module that derives from P
   inherits its methods, which give None where P writes `...`.

       class P(Protocol):                         class P:
           name: str                        -->       def go(self, n):
           def go(self, n: int) -> str: ...               pass

   isinstance(x, P) of a @runtime_checkable P asks for a class derived from P, or hasattr() of each of its members. Where P is a value (for p in [P, Q]:
   isinstance(x, p)) the runtime does, from what the statement after the class notes there ([noted]). A Protocol that the module uses in
   another way (P(), which is CPython's TypeError, issubclass(C, P), case P():) stays what it is in typed code. *)

module A = Ast
module W = Ast_walk

(* The classes taken so, by their module and name. Lifetime: a load of the module. *)
let names : (string * string, unit) Hashtbl.t = Hashtbl.create 4

(* The names that the statement after the class calls, and an isinstance() that the runtime answers (Semantic.Names) *)
let noted = "protocol of dynamic code" and instance = "isinstance of a protocol"

let forget md = List.iter (fun (m, n) -> if m = md then Hashtbl.remove names (m, n)) (List.of_seq (Hashtbl.to_seq_keys names))

let module_ ~md (m : A.module_) : A.module_ =
  forget md;
  (* what the module's names of typing's Protocol, runtime_checkable, Generic and cast are, and of typing itself *)
  let of_typing = Hashtbl.create 4 and typing = Hashtbl.create 2 in
  let is_typing n = n = "typing" || n = "typing_extensions" in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some t, als, 0) when is_typing t ->
        List.iter (fun (a : A.alias) -> Hashtbl.replace of_typing (Option.value a.asname ~default:a.aname) a.aname) als
      | A.Import als -> List.iter (fun (a : A.alias) -> if is_typing a.aname then Hashtbl.replace typing (Option.value a.asname ~default:a.aname) ()) als
      | _ -> ()) m.body;
  let rec typing_name (e : A.expr) = match e.desc with
    | A.Name n -> Hashtbl.find_opt of_typing n
    | A.Attribute ({ desc = A.Name t; _ }, n) when Hashtbl.mem typing t -> Some n
    | A.Subscript (b, _) -> typing_name b
    | _ -> None in
  let is n e = typing_name e = Some n in
  let protocols = Hashtbl.create 4 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c when List.exists (is "Protocol") c.bases -> Hashtbl.replace protocols c.cname c
      | _ -> ()) m.body;
  (* (one whose name a function has for something else is not known by its name) *)
  let inner = if Hashtbl.length protocols = 0 then Hashtbl.create 1 else Ast_walk.inner_names ~functions:true m.body in
  if Hashtbl.length protocols = 0 || Hashtbl.fold (fun n _ any -> any || Hashtbl.mem inner n) protocols false then m
  else begin
    let own (e : A.expr) = match e.desc with A.Name n -> Hashtbl.find_opt protocols n | _ -> None in
    let base (e : A.expr) = match e.desc with A.Subscript (b, _) -> b | _ -> e in
    let above (c : A.classdef) = List.filter (fun b -> not (is "Protocol" b || is "Generic" b)) (List.map base c.bases) in
    (* the members isinstance() looks for; None where a base is not the module's own *)
    let rec members (c : A.classdef) =
      let own_members = List.concat_map (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef f -> [ (f.fname, true) ]
          | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) | A.Assign ([ { desc = A.Name n; _ } ], _) -> [ (n, false) ]
          | _ -> []) c.cbody in
      List.fold_left (fun ms b -> match ms, Option.bind (own b) members with
          | Some ms, Some more -> Some (more @ ms)
          | _ -> None) (Some own_members) (above c) in
    let trivial (s : A.stmt) = match s.s with A.Pass | A.Expr { desc = A.Constant (A.Ellipsis | A.Str _); _ } -> true | _ -> false in
    let special n = String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n in
    (* the special methods that some Protocol only says are there, which its class has not (below): an object of a class that derives
       from it has them in CPython, which the runtime knows *)
    let only_said = Hashtbl.create 4 in
    Hashtbl.iter (fun _ (c : A.classdef) -> List.iter (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f when special f.fname && List.for_all trivial f.body -> Hashtbl.add only_said f.fname c.cname
        | _ -> ()) c.cbody) protocols;
    let of_another (p : A.classdef) (n, _) = List.exists (( <> ) p.cname) (Hashtbl.find_all only_said n) in
    let checkable (c : A.classdef) = List.exists (is "runtime_checkable") c.cdecorators in
    let rec plain (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (a, _) -> plain a | _ -> false in
    let bad = Hashtbl.create 4 in
    (* the places where the name is a value like any other, and those inside an isinstance() that asks for it by name *)
    let value = Hashtbl.create 8 and asked = Hashtbl.create 4 in
    let is_value (e : A.expr) = if own e <> None then Hashtbl.replace value e.loc () in
    let values (e : A.expr) =
      (match e.desc with
       | A.List xs | A.Tuple xs | A.Set xs -> List.iter is_value xs
       | A.Dict (ks, vs) -> List.iter is_value (List.filter_map Fun.id ks @ vs)
       | A.IfExp (_, a, b) -> is_value a; is_value b
       | A.Call ({ desc = A.Name "isinstance"; _ }, [ _; { desc = A.Name _; _ } as p ], []) -> is_value p
       | A.Call ({ desc = A.Name "issubclass"; _ }, args, _) ->
         ignore (List.exists (Ast_walk.exists_expr (fun x -> if own x <> None then Hashtbl.replace asked x.A.loc (); false)) args)
       | A.Call (f, _, _) when own f <> None -> Diag.error e.loc "%s is a Protocol: it cannot be made" (match f.desc with A.Name n -> n | _ -> "")
       | A.Call (f, args, kws) when not (is "cast" f) -> List.iter is_value args; List.iter (fun (k : A.keyword) -> is_value k.value) kws
       | _ -> ());
      e in
    let rec value_stmts (s : A.stmt) =
      (match s.s with
       | A.Assign (_, v) | A.Return (Some v) -> is_value v
       | A.FunctionDef f -> List.iter value_stmts f.body
       | A.ClassDef c -> List.iter value_stmts c.cbody
       | _ -> ());
      List.iter (List.iter value_stmts) (Ast_walk.blocks s) in
    List.iter (fun s -> value_stmts s; ignore (Ctxmgr.map_stmt values s)) m.body;
    let nominal = "<protocol>" in
    let expr (e : A.expr) =
      let mk desc = { e with A.desc } in
      match e.desc with
      | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; p ], []) when Option.fold ~none:false ~some:checkable (own p) && plain x -> (
        match Option.bind (own p) members with
        | None -> e
        | Some ms when List.exists (of_another (Option.get (own p))) ms -> { e with desc = A.Call (mk (A.Name instance), [ x; p ], []) }
        | Some ms ->
          (* (a method that is None says that the class has it not, as __hash__ = None does) *)
          let has (n, is_method) =
            let name = mk (A.Constant (A.Str n)) and none = mk (A.Constant A.None_) in
            if is_method then mk (A.Compare (mk (A.Call (mk (A.Name "getattr"), [ x; name; none ], [])), [ A.IsNot ], [ none ]))
            else mk (A.Call (mk (A.Name "hasattr"), [ x; name ], [])) in
          (* (the `and` at another place than the `or`, by whose places the checker names their values) *)
          (* (an object of a class that derives from P is one, whatever it has) *)
          let derived = mk (A.Call (mk (A.Name "isinstance"), [ x; { p with desc = A.Name (nominal ^ (Option.get (own p)).cname) } ], [])) in
          match List.sort_uniq compare ms with
          | [] -> mk (A.Constant (A.Bool true))
          | [ n ] -> mk (A.BoolOp (A.Or, [ derived; has n ]))
          | ns -> mk (A.BoolOp (A.Or, [ derived; A.mk (A.BoolOp (A.And, List.map has ns)) { e.loc with col = e.loc.col + 1 } ])))
      | A.Call ({ desc = A.Name "isinstance"; _ } as f, ([ _; p ] as args), [])
        when own p <> None || (match p.desc with A.Tuple ps -> List.exists (fun p -> own p <> None) ps | _ -> false) ->
        mk (A.Call ({ f with desc = A.Name instance }, args, []))
      | A.Attribute (p, "__name__") -> (match own p with Some c -> mk (A.Constant (A.Str c.cname)) | None -> e)
      | A.Call (f, [ t; x ], []) when is "cast" f && Ast_walk.exists_expr (fun e -> own e <> None) t -> x
      | _ -> e in
    let body = List.map (fun (s : A.stmt) ->
        let bases = match s.s with A.ClassDef c -> Some (c.bases, c.cdecorators) | _ -> None in
        let bare = match s.s with
          | A.ClassDef c when Hashtbl.mem protocols c.cname -> { s with s = A.ClassDef { c with bases = []; cdecorators = List.filter (fun d -> not (is "runtime_checkable" d)) c.cdecorators } }
          | A.ClassDef c -> { s with s = A.ClassDef { c with bases = [] } }
          | _ -> s in
        let s = Ctxmgr.map_stmt expr bare in
        ignore (Ctxmgr.map_stmt (fun e -> (match own e with
            | Some c when Hashtbl.mem asked e.loc || not (Hashtbl.mem value e.loc) -> Hashtbl.replace bad c.cname ()
            | _ -> ()); e) s);
        match s.s, bases with
        | A.ClassDef c, Some (bases, _) -> { s with s = A.ClassDef { c with bases } }
        | _ -> s) m.body in
    if Hashtbl.length bad > 0 then m
    else begin
      let unhinted (f : A.funcdef) =
        let arg (a : A.arg) = { a with annotation = None } in
        let value (e : A.expr) = if e.desc = A.Constant A.Ellipsis then { e with desc = A.Constant A.None_ } else e in
        let a = f.fargs in
        { f with returns = None; type_params = [];
                 fargs = { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                  kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg;
                                  defaults = List.map value a.defaults; kw_defaults = List.map (Option.map value) a.kw_defaults };
                 body = (if List.for_all trivial f.body then [ { (List.hd f.body) with s = A.Pass } ] else f.body) } in
      (* a class has one base here. Of the Protocols beside it, whose methods do nothing, the class needs none; of several alone it derives
         from the first and has the others' methods itself *)
      let rec methods_of (c : A.classdef) =
        let mine = List.filter_map (fun (st : A.stmt) -> match st.s with
            | A.FunctionDef f when List.for_all trivial f.body && not (String.starts_with ~prefix:"__" f.fname) -> Some (f.fname, { st with s = A.FunctionDef (unhinted f) })
            | _ -> None) c.cbody in
        List.fold_left (fun ms (n, st) -> if List.mem_assoc n ms then ms else ms @ [ (n, st) ]) mine
          (List.concat_map (fun b -> match own b with Some p -> methods_of p | None -> []) (above c)) in
      let does_nothing (c : A.classdef) = List.for_all (fun (st : A.stmt) -> match st.s with
          | A.FunctionDef f -> List.for_all trivial f.body
          | A.AnnAssign (_, _, None, _) -> true
          | _ -> trivial st) c.cbody && not (checkable c) in
      let one_base (c : A.classdef) bases cbody =
        let spare, kept = List.partition (fun b -> match own (base b) with Some p -> does_nothing p | None -> false) bases in
        match kept, spare with
        | _, [] | [], [ _ ] -> (bases, cbody)
        | [], first :: others ->
          let has = List.map fst (methods_of c @ methods_of (Option.get (own (base first)))) @ List.filter_map W.def_name c.cbody in
          let more = List.concat_map (fun b -> methods_of (Option.get (own (base b)))) others in
          let more = List.fold_left (fun ms (n, st) -> if List.mem n has || List.mem_assoc n ms then ms else ms @ [ (n, st) ]) [] more in
          ([ first ], cbody @ List.map snd more)
        | _ -> (kept, cbody) in
      let protocol (s : A.stmt) = match s.s with
        | A.ClassDef c when Hashtbl.mem protocols c.cname ->
          Hashtbl.replace names (md, c.cname) ();
          let cbody = List.filter_map (fun (st : A.stmt) -> match st.s with
              | A.AnnAssign (_, _, None, _) -> None
              | A.AnnAssign (t, _, Some v, _) -> Some { st with s = A.Assign ([ t ], v) }
              (* (a special method that only says it is there would give None to an operator, a TypeError either way) *)
              | A.FunctionDef f when special f.fname && List.for_all trivial f.body -> None
              | A.FunctionDef f -> Some { st with s = A.FunctionDef (unhinted f) }
              | A.Expr { desc = A.Constant A.Ellipsis; _ } -> None
              | _ -> Some st) c.cbody in
          let bases, cbody = one_base c (above c) cbody in
          { s with s = A.ClassDef { c with bases; ctype_params = []; cbody = (if cbody = [] then [ { s with s = A.Pass } ] else cbody) } }
        | A.ClassDef c when List.exists (fun b -> own (base b) <> None) c.bases ->
          (* (`Source[int]` is the class Source, which has no parameters here) *)
          let bases = List.map (fun b -> if own (base b) <> None then base b else b) c.bases in
          let bases, cbody = one_base c bases c.cbody in
          { s with s = A.ClassDef { c with bases; cbody } }
        | A.ImportFrom (t, als, 0) when Option.fold ~none:false ~some:is_typing t ->
          let als = List.filter (fun (a : A.alias) -> a.aname <> "runtime_checkable") als in
          if als = [] then { s with s = A.Pass } else { s with s = A.ImportFrom (t, als, 0) }
        | _ -> s in
      let k = String.length nominal in
      let expr (e : A.expr) = match e.desc with
        | A.Name n when String.starts_with ~prefix:nominal n -> { e with desc = A.Name (String.sub n k (String.length n - k)) }
        | _ -> e in
      (* what isinstance() looks for, by the class itself: its own methods and other members, and whether it is @runtime_checkable *)
      let note (s : A.stmt) (c : A.classdef) =
        let loc = { s.sloc with line = s.sloc.end_line; col = 100_000 } in   (* (after the class: its name is bound) *)
        let at desc = A.mk desc loc in
        let methods, others = List.fold_left (fun (ms, os) (st : A.stmt) -> match st.s with
            | A.FunctionDef f when f.decorators = [] -> (f.fname :: ms, os)
            | A.FunctionDef f -> (ms, f.fname :: os)
            | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) | A.Assign ([ { desc = A.Name n; _ } ], _) -> (ms, n :: os)
            | _ -> (ms, os)) ([], []) c.cbody in
        let text ns = at (A.Constant (A.Str (String.concat " " (List.sort_uniq compare ns)))) in
        { A.sloc = loc; s = A.Expr (at (A.Call (at (A.Name noted), [ at (A.Name c.cname); text methods; text others; at (A.Constant (A.Bool (checkable c))) ], []))) } in
      { A.body = List.concat_map (fun (s : A.stmt) ->
            let s' = Ctxmgr.map_stmt expr (protocol s) in
            match s.s with
            | A.ClassDef c when Hashtbl.mem protocols c.cname -> [ s'; note s (Hashtbl.find protocols c.cname) ]
            | _ -> [ s' ]) body }
    end
  end
