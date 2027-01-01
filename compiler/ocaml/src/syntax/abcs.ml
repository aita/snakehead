(* SPDX-License-Identifier: MIT *)
(* The classes of collections.abc (and typing's of the same names) as dynamic code uses them other than in a hint: isinstance(x, Mapping),
   kinds = (Sequence, Set), class Table(MutableMapping). They are stdlib/_dyn_abc.py's, Protocols of dynamic code (Dyn_protocols) with the
   methods a class that derives from one is given:

       from collections.abc import Mapping       -->    from _dyn_abc import Mapping
       isinstance(x, Mapping)                           the runtime's answer, by what x has

   A hint that names one of these says nothing: an Any. A name the compiler does not take in a hint (Sized, MutableMapping) is not
   imported where only hints read it. One that a module uses in hints alone stays as it is. *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_abc"

(* those that typed code's import takes *)
let in_hints = [ "Hashable"; "Callable"; "Iterable"; "Iterator"; "Generator"; "Sequence"; "Mapping" ]
let names = in_hints @ [ "Sized"; "Container"; "Reversible"; "Collection"; "MutableSequence"; "MutableMapping"; "Set"; "MutableSet" ]

let name_of md n = match md with
  | "collections.abc" when List.mem n names -> Some n
  | "typing" when n = "AbstractSet" -> Some "Set"
  | "typing" when List.mem n names && n <> "Set" -> Some n
  | _ -> None

let module_ (m : A.module_) : A.module_ =
  (* the program's names for them *)
  let ours = Hashtbl.create 8 in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some md, als, 0) ->
       List.iter (fun (a : A.alias) -> Option.iter (fun n -> Hashtbl.replace ours (Option.value a.asname ~default:a.aname) n) (name_of md a.aname)) als
     | _ -> ());
    List.iter (List.iter find) (W.blocks s) in
  List.iter find m.body;
  let assigned = W.assigned_names m.body in
  List.iter (fun (s : A.stmt) -> Option.iter (fun n -> Hashtbl.replace assigned n ()) (W.def_name s)) m.body;
  Hashtbl.iter (fun n () -> Hashtbl.remove ours n) assigned;
  if Hashtbl.length ours = 0 then m
  else begin
    (* the type arguments of a class's bases are hints too (class Fn[U](Base[Callable[[U], int]])), and what an alias stands for
       (type Step = Callable[[int], int]): [outside f s] is [f s] without them *)
    let alias (h : A.expr) = h.desc = A.Name "TypeAlias" in
    let outside f (s : A.stmt) : A.stmt =
      let kept = Hashtbl.create 4 and aliases = Hashtbl.create 4 in
      let rec bases on (s : A.stmt) : A.stmt = match s.s with
        | A.ClassDef c -> { s with s = A.ClassDef { c with bases = List.map on c.bases; cbody = List.map (bases on) c.cbody } }
        | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map (bases on) f.body } }
        | A.AnnAssign (t, h, Some v, simple) when alias h ->
          let v = match Hashtbl.find_opt aliases v.loc with Some v -> v | None -> Hashtbl.replace aliases v.loc v; { v with desc = A.Constant A.None_ } in
          { s with s = A.AnnAssign (t, h, Some v, simple) }
        | _ -> W.map_blocks (List.map (bases on)) s in
      let out (e : A.expr) = match e.desc with
        | A.Subscript (b, i) -> Hashtbl.replace kept e.loc i; { e with desc = A.Subscript (b, { i with desc = A.Constant A.None_ }) }
        | _ -> e in
      let back (e : A.expr) = match e.desc with
        | A.Subscript (b, { desc = A.Constant A.None_; _ }) when Hashtbl.mem kept e.loc -> { e with desc = A.Subscript (b, Hashtbl.find kept e.loc) }
        | _ -> e in
      bases back (f (bases out s)) in
    (* those read as values: outside the hints, which Ctxmgr.map_stmt leaves *)
    let read = Hashtbl.create 8 in
    let rec note (e : A.expr) = match e.desc with
      | A.Name n when Hashtbl.mem ours n -> Hashtbl.replace read n ()
      | _ -> List.iter note (W.children e) in
    List.iter (fun s -> ignore (outside (Ctxmgr.map_stmt (fun e -> (match e.A.desc with A.Name _ -> note e | _ -> ()); e)) s)) m.body;
    let taken n = Hashtbl.mem read n || (match Hashtbl.find_opt ours n with Some k -> not (List.mem k in_hints) | None -> false) in
    (* dynamic code's own hints import these from collections.abc (Semantic.Dynamic): the program's go by another name *)
    let inner = W.inner_names ~functions:true m.body in
    let own_name n = match Hashtbl.find_opt ours n with
      | Some ("Iterator" | "Generator" | "Callable") when Hashtbl.mem read n && not (Hashtbl.mem inner n) -> "_snk_abc_" ^ n
      | _ -> n in
    let made = ref [] in   (* (at the module's top: nothing of the module runs that the program could see) *)
    let rec imports (s : A.stmt) : A.stmt list = match s.s with
      | A.ImportFrom (Some md, als, 0) ->
        let mine, rest = List.partition (fun (a : A.alias) -> name_of md a.aname <> None && taken (Option.value a.asname ~default:a.aname)) als in
        let mine = List.filter_map (fun (a : A.alias) ->
            let bound = Option.value a.asname ~default:a.aname and k = Option.get (name_of md a.aname) in
            if Hashtbl.mem read bound then Some { a with A.aname = k; asname = (if k = own_name bound then None else Some (own_name bound)) } else None) mine in
        List.iter (fun (a : A.alias) ->
            if not (List.exists (fun (b : A.alias) -> b.aname = a.aname && b.asname = a.asname) !made) then made := !made @ [ a ]) mine;
        if rest = [] then [] else [ { s with s = A.ImportFrom (Some md, rest, 0) } ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = filled s (List.concat_map imports f.body) } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = filled s (List.concat_map imports c.cbody) } } ]
      | _ -> [ W.map_blocks (fun b -> if b = [] then b else filled s (List.concat_map imports b)) s ]
    and filled s b = if b = [] then [ { s with s = A.Pass } ] else b in
    let rec hint (e : A.expr) : A.expr = match e.desc with
      | A.Name n | A.Subscript ({ desc = A.Name n; _ }, _) when taken n -> { e with desc = A.Name Decorate.any_name }
      | A.Constant (A.Str s) when Hashtbl.fold (fun n _ any -> any || (taken n && W.mentions_word n s)) ours false -> hint (W.parse_string_annotation e.loc s)
      | A.Subscript (b, i) -> { e with desc = A.Subscript (b, hint i) }
      | A.BinOp (a, A.BitOr, b) -> { e with desc = A.BinOp (hint a, A.BitOr, hint b) }
      | A.Tuple xs -> { e with desc = A.Tuple (List.map hint xs) }
      | A.List xs -> { e with desc = A.List (List.map hint xs) }
      | _ -> e in
    let renamed = Hashtbl.create 4 in
    Hashtbl.iter (fun n () -> Hashtbl.replace renamed (own_name n) ()) read;
    let ho = Option.map hint in
    let arg (a : A.arg) = { a with annotation = ho a.annotation } in
    let rec hints (s : A.stmt) : A.stmt = match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
        { s with s = A.FunctionDef { f with fargs; returns = ho f.returns; body = List.map hints f.body } }
      | A.ClassDef c ->
        let base (b : A.expr) = match b.desc with A.Subscript (({ desc = A.Name n; _ } as b), _) when Hashtbl.mem read n || Hashtbl.mem renamed n -> b
                                            | A.Subscript (x, i) -> { b with desc = A.Subscript (x, hint i) } | _ -> b in
        { s with s = A.ClassDef { c with bases = List.map base c.bases; cbody = List.map hints c.cbody } }
      | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (t, hint h, (if alias h then ho v else v), simple) }
      | _ -> W.map_blocks (List.map hints) s in
    let is_ours (e : A.expr) = match e.desc with A.Name n -> Hashtbl.mem read n || Hashtbl.mem renamed n | _ -> false in
    let expr (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name "isinstance"; _ } as f), ([ _; p ] as args), [])
        when is_ours p || (match p.desc with A.Tuple ps -> List.exists is_ours ps | _ -> false) ->
        { e with desc = A.Call ({ f with desc = A.Name Dyn_protocols.instance }, args, []) }
      | A.Name n when own_name n <> n -> { e with desc = A.Name (own_name n) }
      | _ -> e in
    let put = List.concat_map (fun s -> imports (hints (outside (Ctxmgr.map_stmt expr) s))) in
    let body = put m.body in
    let rec at_top = function
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as s) :: rest -> s :: at_top rest
      | ({ A.s = A.ImportFrom (Some "__future__", _, _); _ } as s) :: rest -> s :: at_top rest
      | rest when !made <> [] -> 
        let at = List.fold_left (fun (l : A.loc) (s : A.stmt) -> if s.sloc.line < l.line then s.sloc else l) (List.hd m.body).sloc m.body in
        { A.s = A.ImportFrom (Some own_module, List.map (fun (a : A.alias) -> { a with alias_loc = at }) !made, 0); sloc = at } :: rest
      | rest -> rest in
    { A.body = at_top body }
  end
