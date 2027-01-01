(* SPDX-License-Identifier: MIT *)
(* Names of types in dynamic code that are made of typing's forms, and that only hints read:

       Table = Dict[str, List[int]]                  Table: TypeAlias = Any
       def f(t: Table): ...                 -->      def f(t: Dict[str, List[int]]): ...

   CPython makes an object of each, which nothing asks. A hint says the type itself then, and is one that counts as none where the type cannot
   be made (Semantic.Dropped_hints); another module that imports the name has no hint by it. A union of plain types stays
   (Semantic.Dynamic.union_aliases), and so does a name that an expression reads. typing.cast(T, x) in dynamic code is x. *)

module A = Ast
module W = Ast_walk

(* typing's names that make a type with arguments, and collections.abc's *)
let forms = [ "Union"; "Optional"; "List"; "Dict"; "Set"; "FrozenSet"; "Tuple"; "Type"; "Callable"; "Literal"; "Annotated"; "DefaultDict"; "OrderedDict"; "Counter"; "Deque";
              "ChainMap"; "Iterable"; "Iterator"; "Generator"; "AsyncIterable"; "AsyncIterator"; "AsyncGenerator"; "Awaitable"; "Coroutine"; "Sequence"; "MutableSequence";
              "Mapping"; "MutableMapping"; "AbstractSet"; "MutableSet"; "Collection"; "Container"; "Reversible"; "KeysView"; "ValuesView"; "ItemsView"; "MappingView";
              "ContextManager"; "AsyncContextManager"; "Pattern"; "Match"; "SupportsInt"; "SupportsFloat"; "SupportsIndex"; "Concatenate"; "TypeGuard"; "TypeIs"; "ClassVar"; "Final" ]
(* ... and those that are types alone *)
let plain_names = [ "Any"; "AnyStr"; "Text"; "Hashable"; "Sized"; "NoReturn"; "Never"; "Self" ]
let sources = [ "typing"; "typing_extensions"; "collections.abc" ]

let module_ (m : A.module_) : A.module_ =
  let names = Hashtbl.create 8 and modules = Hashtbl.create 4 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some src, als, 0) when List.mem src sources -> List.iter (fun (a : A.alias) -> Hashtbl.replace names (Option.value a.asname ~default:a.aname) a.aname) als
     | A.ImportFrom (Some "collections", als, 0) -> List.iter (fun (a : A.alias) -> if a.aname = "abc" then Hashtbl.replace modules (Option.value a.asname ~default:"abc") ()) als
     | A.Import als -> List.iter (fun (a : A.alias) -> if List.mem a.aname sources then Hashtbl.replace modules (Option.value a.asname ~default:a.aname) ()) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s) in
  List.iter imports m.body;
  if Hashtbl.length names = 0 && Hashtbl.length modules = 0 then m
  else begin
    let known (e : A.expr) = match e.desc with
      | A.Name n -> Hashtbl.find_opt names n
      | A.Attribute (x, n) -> (match W.dotted_name x with Some d when Hashtbl.mem modules d -> Some n | _ -> None)
      | _ -> None in
    let aliases : (string, A.expr) Hashtbl.t = Hashtbl.create 8 in
    let form (e : A.expr) = match e.desc with
      | A.Subscript (f, _) -> (match known f with Some n -> List.mem n forms | None -> false)
      | A.Name _ | A.Attribute _ -> (match known e with Some n -> List.mem n forms || List.mem n plain_names | None -> false)
      | _ -> false in
    (* a union of types by their names alone: union_aliases' *)
    let rec plain (e : A.expr) = match e.desc with
      | A.Name n -> not (Hashtbl.mem names n) && not (Hashtbl.mem aliases n)
      | A.Constant A.None_ -> true
      | A.BinOp (a, A.BitOr, b) -> plain a && plain b
      | A.Subscript (f, x) when (match known f with Some ("Union" | "Optional") -> true | _ -> false) ->
        (match x.desc with A.Tuple xs -> List.for_all plain xs | _ -> plain x)
      | _ -> false in
    let rec has_form (e : A.expr) = form e || (match e.desc with A.Name n -> Hashtbl.mem aliases n | _ -> List.exists has_form (W.children e)) in
    (* what an alias's value may be: types, unions, subscripts *)
    let rec of_types (e : A.expr) = match e.desc with
      | A.Name _ | A.Attribute _ | A.Constant _ -> true
      | A.BinOp (a, A.BitOr, b) -> of_types a && of_types b
      | A.Subscript (a, b) -> of_types a && of_types b
      | A.Tuple xs | A.List xs -> List.for_all of_types xs
      | _ -> false in
    let once n = W.binding_sites m.body n = 1 && not (List.mem n (W.rebound_globals m.body)) in
    let value (s : A.stmt) = match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], v) | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "TypeAlias" | A.Attribute (_, "TypeAlias"); _ }, Some v, _) -> Some (n, v)
      | _ -> None in
    List.iter (fun (s : A.stmt) -> match value s with
        | Some (n, v) when once n && of_types v && has_form v && not (plain v) -> Hashtbl.replace aliases n v
        | _ -> ()) m.body;
    (* typing.cast(T, x) is x *)
    let cast (e : A.expr) = match e.desc with
      | A.Call (f, [ _; x ], []) when known f = Some "cast" -> x
      | _ -> e in
    (* those that an expression reads stay *)
    let body = List.map (Ctxmgr.map_stmt cast) m.body in
    let see (e : A.expr) = (match e.desc with A.Name n -> Hashtbl.remove aliases n | _ -> ()); e in
    List.iter (fun s -> match value s with Some (n, _) when Hashtbl.mem aliases n -> () | _ -> ignore (Ctxmgr.map_stmt see s)) body;
    if Hashtbl.length aliases = 0 then { A.body }
    else begin
      let rec written depth (e : A.expr) = Ctxmgr.map_expr (fun (x : A.expr) -> match x.desc with
          | A.Name n when depth < 20 && Hashtbl.mem aliases n -> { (at x.loc (written (depth + 1) (Hashtbl.find aliases n))) with loc = x.loc }
          | _ -> x) e
      and at loc (e : A.expr) = Ctxmgr.map_expr (fun (x : A.expr) -> { x with loc }) e in
      (* (a hint in a string is read where its type is made, and has the alias's own) *)
      let hint = Option.map (written 0) in
      let arg (a : A.arg) = { a with annotation = hint a.annotation } in
      let rec stmt (s : A.stmt) : A.stmt = match s.s with
        | A.FunctionDef f ->
          let a = f.fargs in
          let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                               kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
          { s with s = A.FunctionDef { f with fargs; returns = hint f.returns; body = List.map stmt f.body } }
        | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
        | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (t, written 0 h, v, simple) }
        | _ -> W.map_blocks (List.map stmt) s in
      let top (s : A.stmt) = match value s with
        | Some (n, _) when Hashtbl.mem aliases n ->
          { s with s = A.AnnAssign (A.mk (A.Name n) s.sloc, A.mk (A.Name "TypeAlias") A.no_loc, Some (A.mk (A.Name "Any") s.sloc), true) }
        | _ -> stmt s in
      { A.body = List.map top body }   (* (Any: Semantic.Dynamic.module_ imports it) *)
    end
  end
