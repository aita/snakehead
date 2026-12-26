(* SPDX-License-Identifier: MIT *)
(* A Protocol of dynamic code: an ordinary class, as it is when CPython runs. Typed code's Protocol is a wrapper of the
   objects that conform to it, which an Any cannot be shown to do before the program runs; dynamic code asks nothing of the
   hint `x: P`, as CPython does not, so there it is an Any (Semantic.Types.ann_ty). A class of the module that derives from P
   inherits its methods, which give None where P writes `...`.

       class P(Protocol):                         class P:
           name: str                        -->       def go(self, n):
           def go(self, n: int) -> str: ...               pass

   isinstance(x, P) of a @runtime_checkable P asks for a class derived from P, or hasattr() of each of its members. A Protocol that the module uses as a value in
   another way (P(), which is CPython's TypeError, a list of classes) stays what it is in typed code. *)

module A = Ast
module W = Ast_walk

(* The classes taken so, by their module and name. Lifetime: a load of the module. *)
let names : (string * string, unit) Hashtbl.t = Hashtbl.create 4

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
  if Hashtbl.length protocols = 0 then m
  else begin
    let own (e : A.expr) = match e.desc with A.Name n -> Hashtbl.find_opt protocols n | _ -> None in
    let base (e : A.expr) = match e.desc with A.Subscript (b, _) -> b | _ -> e in
    let above (c : A.classdef) = List.filter (fun b -> not (is "Protocol" b || is "Generic" b)) (List.map base c.bases) in
    (* the members isinstance() looks for; None where a base is not the module's own *)
    let rec members (c : A.classdef) =
      let own_members = List.concat_map (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef f -> [ f.fname ]
          | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) | A.Assign ([ { desc = A.Name n; _ } ], _) -> [ n ]
          | _ -> []) c.cbody in
      List.fold_left (fun ms b -> match ms, Option.bind (own b) members with
          | Some ms, Some more -> Some (more @ ms)
          | _ -> None) (Some own_members) (above c) in
    let checkable (c : A.classdef) = List.exists (is "runtime_checkable") c.cdecorators in
    let rec plain (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (a, _) -> plain a | _ -> false in
    let bad = Hashtbl.create 4 in
    let nominal = "<protocol>" in
    let expr (e : A.expr) =
      let mk desc = { e with A.desc } in
      match e.desc with
      | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; p ], []) when Option.fold ~none:false ~some:checkable (own p) && plain x -> (
        match Option.bind (own p) members with
        | None -> e
        | Some ms ->
          let has n = mk (A.Call (mk (A.Name "hasattr"), [ x; mk (A.Constant (A.Str n)) ], [])) in
          (* (the `and` at another place than the `or`, by whose places the checker names their values) *)
          (* (an object of a class that derives from P is one, whatever it has) *)
          let derived = mk (A.Call (mk (A.Name "isinstance"), [ x; { p with desc = A.Name (nominal ^ (Option.get (own p)).cname) } ], [])) in
          match List.sort_uniq compare ms with
          | [] -> mk (A.Constant (A.Bool true))
          | [ n ] -> mk (A.BoolOp (A.Or, [ derived; has n ]))
          | ns -> mk (A.BoolOp (A.Or, [ derived; A.mk (A.BoolOp (A.And, List.map has ns)) { e.loc with col = e.loc.col + 1 } ])))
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
        ignore (Ctxmgr.map_stmt (fun e -> (match own e with Some c -> Hashtbl.replace bad c.cname () | None -> ()); e) s);
        match s.s, bases with
        | A.ClassDef c, Some (bases, _) -> { s with s = A.ClassDef { c with bases } }
        | _ -> s) m.body in
    if Hashtbl.length bad > 0 then m
    else begin
      let trivial (s : A.stmt) = match s.s with A.Pass | A.Expr { desc = A.Constant (A.Ellipsis | A.Str _); _ } -> true | _ -> false in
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
              | A.FunctionDef f when String.starts_with ~prefix:"__" f.fname && String.ends_with ~suffix:"__" f.fname && List.for_all trivial f.body -> None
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
      { A.body = List.map (fun s -> Ctxmgr.map_stmt expr (protocol s)) body }
    end
  end
