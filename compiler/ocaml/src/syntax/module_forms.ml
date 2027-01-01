(* SPDX-License-Identifier: MIT *)
(* `import typing as t`, and the same of dataclasses, enum, types and collections.abc (`from collections import abc`
   too): modules whose names stand for something when compiling and are no values. What the module reads of one is
   imported by its own name, and read by it:

       import dataclasses as dc          from dataclasses import dataclass, field
       @dc.dataclass                     @dataclass
       class P:                          class P:
           xs: list[int] = dc.field()        xs: list[int] = field()

   so that what reads these names after it (the passes, the checker) has one form of them. A name the module has for
   something else where it is read cannot be imported this way: an error. Of dynamic code, whose modules are
   values (Semantic.Dynamic), all but enum. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

let modules = [ "typing"; "dataclasses"; "enum"; "types"; "collections.abc" ]

(* The name read in place of a module's, until the attribute read of it is found *)
let mark = "$module "

(* What an import at the top binds: the name, and the module *)
let bound_by (s : A.stmt) = match s.s with
  | A.Import als ->
    List.filter_map (fun (a : A.alias) -> match a.asname with
        | Some n -> if List.mem a.aname modules then Some (n, a.aname) else None
        | None when a.aname = "collections.abc" || a.aname = "collections" -> Some ("collections", "collections")
        | None -> if List.mem a.aname modules then Some (a.aname, a.aname) else None) als
  | A.ImportFrom (Some "collections", als, 0) ->
    List.filter_map (fun (a : A.alias) -> if a.aname = "abc" then Some (Option.value a.asname ~default:"abc", "collections.abc") else None) als
  | _ -> []

(* The statements of the module's top, those of its `if` blocks (TYPE_CHECKING) included *)
let rec top (body : A.stmt list) = List.concat_map (fun (s : A.stmt) -> match s.s with A.If (_, a, b) -> (s :: top a) @ top b | _ -> [ s ]) body

(* Whether [body] reads `collections.abc`, which `import collections` alone gives as well *)
let reads_abc (body : A.stmt list) =
  let found = ref false in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) ->
      (match e.desc with A.Attribute ({ desc = A.Name "collections"; _ }, "abc") -> found := true | _ -> ()); e) s)) body;
  !found

(* What the names of a scope are bound to by its own statements, imports included *)
let bindings (body : A.stmt list) =
  let names = W.assigned_names body in
  Hashtbl.iter (Hashtbl.replace names) (W.handler_names body);
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.ClassDef c -> Hashtbl.replace names c.cname ()
     | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace names (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) ()) als
     | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> Hashtbl.replace names (Option.value a.asname ~default:a.aname) ()) als
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  names

(* super(C, self) in a method of C is super(): the two names of the class and of the method's first parameter, which neither the
   module nor the method binds again *)
let two_argument_super (m : A.module_) : A.module_ =
  let used = ref false in
  let rec look (s : A.stmt) = ignore (Ctxmgr.map_stmt (fun (e : A.expr) ->
      (match e.desc with A.Call ({ desc = A.Name "super"; _ }, [ _; _ ], []) -> used := true | _ -> ()); e) s) in
  List.iter look m.body;
  if not !used then m
  else
    let assigned = W.assigned_names m.body in
    let count n = List.length (List.filter (fun (s : A.stmt) -> W.def_name s = Some n) m.body) + (if Hashtbl.mem assigned n then 1 else 0) in
    let rec stmt (s : A.stmt) = match s.s with
      | A.ClassDef c when count c.cname <= 1 ->
        let cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.FunctionDef ({ fargs = { posonlyargs = self :: _; _ } | { posonlyargs = []; args = self :: _; _ }; _ } as f) ->
              let bound = W.assigned_names f.body in
              if Hashtbl.mem bound self.name || Hashtbl.mem bound c.cname then b
              else Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
                  | A.Call (({ desc = A.Name "super"; _ } as f), [ { desc = A.Name k; _ }; { desc = A.Name o; _ } ], []) when k = c.cname && o = self.name ->
                    { e with desc = A.Call (f, [], []) }
                  | _ -> e) b
            | _ -> stmt b) c.cbody in
        { s with s = A.ClassDef { c with cbody } }
      | _ -> s in
    { A.body = List.map stmt m.body }

(* `import types` and `from typing import Any` inside a function of dynamic code: nothing of such a module runs, so the import is one of
   the module's top, where the module and the function have the name for nothing else (else it stays, and is an error) *)
let hoisted (m : A.module_) : A.module_ =
  let top_names = lazy (bindings (List.filter (fun (s : A.stmt) -> match s.s with A.Import _ | A.ImportFrom _ -> false | _ -> true) m.body)) in
  let given = lazy (List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Import als -> List.map (fun (a : A.alias) -> (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)), a.aname)) als
      | A.ImportFrom (md, als, _) -> List.map (fun (a : A.alias) -> (Option.value a.asname ~default:a.aname, Option.value md ~default:"" ^ ":" ^ a.aname)) als
      | _ -> []) (top m.body)) in
  let made = ref [] in
  let free own n what =
    not (Hashtbl.mem own n) && not (Hashtbl.mem (Lazy.force top_names) n)
    && List.for_all (fun (n', what') -> n' <> n || what' = what) (Lazy.force given @ List.map fst !made) in
  let rec func own (s : A.stmt) : A.stmt list = match s.s with
    | A.FunctionDef f ->
      let own' = bindings (without f.body) in
      let a = f.fargs in
      List.iter (fun (x : A.arg) -> Hashtbl.replace own' x.name ()) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg);
      [ { s with s = A.FunctionDef { f with body = block (Some own') f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = block own c.cbody } } ]
    | A.Import als when own <> None ->
      let own = Option.get own in
      let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname modules
                                                            && free own (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) a.aname) als in
      List.iter (fun (a : A.alias) -> note (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)), a.aname) { s with s = A.Import [ a ] }) ours;
      if ours = [] then [ s ] else if rest = [] then [] else [ { s with s = A.Import rest } ]
    | A.ImportFrom (Some md, als, 0) when own <> None && (List.mem md modules || (md = "collections" && List.for_all (fun (a : A.alias) -> a.aname = "abc") als))
                                          && List.for_all (fun (a : A.alias) -> free (Option.get own) (Option.value a.asname ~default:a.aname) (md ^ ":" ^ a.aname)) als ->
      List.iter (fun (a : A.alias) -> note (Option.value a.asname ~default:a.aname, md ^ ":" ^ a.aname) { s with s = A.ImportFrom (Some md, [ a ], 0) }) als;
      []
    | _ -> [ W.map_blocks (block own) s ]
  and block own body = match List.concat_map (func own) body with
    | [] when body <> [] -> [ { (List.hd body) with s = A.Pass } ]
    | b -> b
  and note key s = if not (List.mem_assoc key !made || List.mem key (Lazy.force given)) then made := !made @ [ (key, s) ]
  and without body = List.filter (fun (s : A.stmt) -> match s.s with A.Import _ | A.ImportFrom _ -> false | _ -> true) (List.map (W.map_blocks without) body) in
  let body = block None m.body in
  if !made = [] then m
  else
    let rec put = function
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as s) :: rest -> s :: put rest
      | rest -> List.map snd !made @ rest in
    { A.body = put body }

let module_ ?(dynamic = false) (m : A.module_) : A.module_ =
  let m = two_argument_super (if dynamic then hoisted m else m) in
  let tops = top m.body in
  let named = List.filter (fun (_, md) -> not dynamic || List.mem md [ "typing"; "dataclasses"; "types"; "collections.abc"; "collections" ]) (List.concat_map bound_by tops) in
  if List.for_all (fun (_, md) -> md = "collections") named
     && (not (List.exists (fun (s : A.stmt) -> match s.s with A.Import als -> List.exists (fun (a : A.alias) -> a.aname = "collections.abc") als | _ -> false) tops))
     && not (named <> [] && reads_abc m.body)
  then m
  else begin
    let is_import (s : A.stmt) = match s.s with A.Import _ | A.ImportFrom _ -> true | _ -> false in
    (* a name that is something else as well is left to the import's own error *)
    let others = bindings (List.filter (fun s -> not (is_import s)) m.body) in
    let named = List.filter (fun (n, md) -> not (Hashtbl.mem others n) && List.for_all (fun (n', md') -> n' <> n || md' = md) named) named in
    (* the names already imported by their own names from those modules, and what else the top binds *)
    let direct = List.concat_map (fun (s : A.stmt) -> match s.s with
        | A.ImportFrom (Some md, als, 0) when List.mem md modules ->
          List.filter_map (fun (a : A.alias) -> if a.asname = None || a.asname = Some a.aname then Some (md, a.aname) else None) als
        | _ -> []) tops in
    let used = ref [] in   (* (module, name), where first *)
    let use ~scopes md x loc =
      let taken n = List.exists (fun s -> Hashtbl.mem s n) scopes in
      let twice = List.exists (fun ((md', x'), _) -> x' = x && md' <> md) !used in
      if twice || (taken x && not (List.mem (md, x) direct)) then
        error loc "%s.%s: the module has another %s here, and what is read of the module %s is imported by its own name; not supported yet (give the other %s another name)" md x x md x;
      if not (List.mem_assoc (md, x) !used) then used := !used @ [ ((md, x), loc) ];
      A.Name x in
    let top_names = bindings m.body in
    (* [hidden]: the names the functions around bind; [scopes]: what each scope around binds, for the names imported *)
    let expr ~hidden ~scopes (e : A.expr) =
      let marked = W.replace_names (fun n loc ->
          if List.mem_assoc n named && not (List.exists (fun h -> Hashtbl.mem h n) hidden) then
            Some (A.mk (A.Name (mark ^ List.assoc n named)) loc)
          else None) e in
      if marked = e then e
      else
        let module_of (e : A.expr) = match e.desc with
          | A.Name n when String.starts_with ~prefix:mark n -> Some (String.sub n (String.length mark) (String.length n - String.length mark))
          | _ -> None in
        let own n = match List.find_opt (fun (_, md) -> md = n) named with Some (n, _) -> n | None -> n in
        let inner = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
            | A.Attribute (b, x) -> (match module_of b with
                | Some "collections" when x = "abc" -> { e with desc = A.Name (mark ^ "collections.abc") }
                | Some "collections" -> { e with desc = A.Attribute ({ b with desc = A.Name "collections" }, x) }
                | Some md -> { e with desc = use ~scopes md x e.loc }
                | None -> e)
            | _ -> e) marked in
        W.replace_names (fun n loc -> match module_of (A.mk (A.Name n) loc) with
            | Some "collections" -> Some (A.mk (A.Name "collections") loc)
            | Some md -> error loc "the module %s is read as a value: write %s.name" md (own md)
            | None -> None) inner in
    let rec hint ~hidden ~scopes (e : A.expr) : A.expr =
      let h = hint ~hidden ~scopes in
      match e.desc with
      | A.Constant (A.Str s) when List.exists (fun (n, _) -> W.mentions_word n s) named -> h (W.parse_string_annotation e.loc s)
      | A.Subscript (({ desc = A.Name "Literal" | A.Attribute (_, "Literal"); _ } as a), b) -> { e with desc = A.Subscript (expr ~hidden ~scopes a, b) }
      | A.Subscript (({ desc = A.Name "Annotated" | A.Attribute (_, "Annotated"); _ } as a), ({ desc = A.Tuple (t :: extras); _ } as b)) ->
        let x = expr ~hidden ~scopes in
        { e with desc = A.Subscript (x a, { b with desc = A.Tuple (h t :: List.map x extras) }) }
      | A.Subscript (a, b) -> { e with desc = A.Subscript (h a, h b) }
      | A.BinOp (a, o, b) -> { e with desc = A.BinOp (h a, o, h b) }
      | A.Tuple xs -> { e with desc = A.Tuple (List.map h xs) }
      | A.List xs -> { e with desc = A.List (List.map h xs) }
      | _ -> expr ~hidden ~scopes e in
    (* [own]: what the class body around the statement gives a value, which its expressions read *)
    let rec stmt ?(own = []) ~hidden ~scopes (s : A.stmt) : A.stmt =
      let x = expr ~hidden:(own @ hidden) ~scopes and h = hint ~hidden ~scopes in
      (* what is bound is no read of the module *)
      let rec target (t : A.expr) = match t.desc with
        | A.Name _ -> t
        | A.Tuple ts -> { t with desc = A.Tuple (List.map target ts) }
        | A.List ts -> { t with desc = A.List (List.map target ts) }
        | A.Starred u -> { t with desc = A.Starred (target u) }
        | _ -> x t in
      let xo = Option.map x and xs = List.map x in
      let kws = List.map (fun (k : A.keyword) -> { k with value = x k.value }) in
      let params = List.map (fun (p : A.type_param) -> { p with tbound = Option.map h p.tbound }) in
      let rec pattern (p : A.pattern) : A.pattern =
        let ps = List.map pattern in
        { p with p = (match p.p with
              | A.MatchValue e -> A.MatchValue (x e)
              | A.MatchSequence qs -> A.MatchSequence (ps qs)
              | A.MatchMapping (ks, qs, r) -> A.MatchMapping (xs ks, ps qs, r)
              | A.MatchClass (c, qs, ns, ks) -> A.MatchClass (x c, ps qs, ns, ps ks)
              | A.MatchAs (q, n) -> A.MatchAs (Option.map pattern q, n)
              | A.MatchOr qs -> A.MatchOr (ps qs)
              | A.MatchSingleton _ | A.MatchStar _ as d -> d) } in
      let desc = match s.s with
        | A.FunctionDef f ->
          let a = f.fargs in
          let arg (a : A.arg) = { a with annotation = Option.map h a.annotation } in
          let fargs = { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                        kwonlyargs = List.map arg a.kwonlyargs; kw_defaults = List.map xo a.kw_defaults;
                        kwarg = Option.map arg a.kwarg; defaults = xs a.defaults } in
          let own = W.scope_bindings f in
          Hashtbl.iter (Hashtbl.replace own) (bindings f.body);
          List.iter (fun (n, _) -> Hashtbl.remove own n) (W.global_decls f.body);
          (* (a class body is no scope for what is inside its functions) *)
          let around = List.filter (fun t -> t == top_names || List.memq t hidden) scopes in
          let body = List.map (stmt ~hidden:(own :: hidden) ~scopes:(own :: around)) f.body in
          A.FunctionDef { f with fargs; body; decorators = xs f.decorators; returns = Option.map h f.returns; type_params = params f.type_params }
        | A.ClassDef c ->
          A.ClassDef { c with bases = xs c.bases; keywords = kws c.keywords; cdecorators = xs c.cdecorators; ctype_params = params c.ctype_params;
                              cbody = (
                                let valued = bindings (List.filter (fun (s : A.stmt) -> match s.s with A.AnnAssign (_, _, None, _) -> false | _ -> true) c.cbody) in
                                List.map (stmt ~own:[ valued ] ~hidden ~scopes:(bindings c.cbody :: scopes)) c.cbody) }
        | A.Return v -> A.Return (xo v)
        | A.Delete ts -> A.Delete (List.map target ts)
        | A.Assign (ts, v) -> A.Assign (List.map target ts, x v)
        | A.AugAssign (t, o, v) -> A.AugAssign (target t, o, x v)
        | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (target t, h a, xo v, simple)
        | A.For (t, it, a, b) -> A.For (target t, x it, a, b)
        | A.While (c, a, b) -> A.While (x c, a, b)
        | A.If (c, a, b) -> A.If (x c, a, b)
        | A.With (items, b) ->
          A.With (List.map (fun (i : A.withitem) -> { A.context_expr = x i.context_expr; optional_vars = Option.map target i.optional_vars }) items, b)
        | A.Raise (a, b) -> A.Raise (xo a, xo b)
        | A.Try (b, hs, o, f) -> A.Try (b, List.map (fun (k : A.handler) -> { k with htype = xo k.htype }) hs, o, f)
        | A.Assert (a, b) -> A.Assert (x a, xo b)
        | A.Expr e -> A.Expr (x e)
        | A.Match (e, cs) -> A.Match (x e, List.map (fun (c : A.match_case) -> { c with pattern = pattern c.pattern; guard = xo c.guard }) cs)
        | A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue as d -> d in
      W.map_blocks (List.map (stmt ~own ~hidden ~scopes)) { s with s = desc } in
    let body = List.map (stmt ~hidden:[] ~scopes:[ top_names ]) m.body in
    (* the imports: each module's names where it was first imported *)
    let left = ref (List.filter (fun (k, _) -> not (List.mem k direct)) !used) in
    let names_of md loc =
      let mine, rest = List.partition (fun ((md', _), _) -> md' = md) !left in
      left := rest;
      if mine = [] then []
      else [ { A.s = A.ImportFrom (Some md, List.map (fun ((_, x), at) -> { A.aname = x; asname = None; alias_loc = at }) mine, 0); sloc = loc } ] in
    let or_pass (s : A.stmt) = function [] -> [ { s with s = A.Pass } ] | l -> l in
    let bound n md = List.mem (n, md) named in
    let rec imports (s : A.stmt) : A.stmt list = match s.s with
      | A.Import als ->
        or_pass s (List.concat_map (fun (a : A.alias) ->
            match a.asname with
            | None when a.aname = "collections.abc" && bound "collections" "collections" ->
              { s with s = A.Import [ { a with aname = "collections" } ] } :: names_of "collections.abc" s.sloc
            | None when a.aname = "collections" && bound "collections" "collections" -> { s with s = A.Import [ a ] } :: names_of "collections.abc" s.sloc
            | _ when bound (Option.value a.asname ~default:a.aname) a.aname -> names_of a.aname s.sloc
            | _ -> [ { s with s = A.Import [ a ] } ]) als)
      | A.ImportFrom (Some "collections", als, 0) ->
        let mine, rest = List.partition (fun (a : A.alias) -> a.aname = "abc" && bound (Option.value a.asname ~default:"abc") "collections.abc") als in
        if mine = [] then [ s ]
        else or_pass s ((if rest = [] then [] else [ { s with s = A.ImportFrom (Some "collections", rest, 0) } ]) @ names_of "collections.abc" s.sloc)
      | A.If (c, a, b) -> [ { s with s = A.If (c, List.concat_map imports a, List.concat_map imports b) } ]
      | _ -> [ s ] in
    { A.body = List.concat_map imports body }
  end
