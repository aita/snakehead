(* SPDX-License-Identifier: MIT *)
(* The names that code mentions, as Unreached finds them, asked of H1 (Early_reads). *)
open Unreached   (* (its lists of names, and Open; what follows are the twins of its functions) *)
module A = H1.Tree
module W = H1.Walk

let rec expr use (e : A.expr) =
  (match e.desc with
   | A.Name (n, where) when List.mem n listing && where <> A.Local && where <> A.Outer -> raise (Open "")
   | A.Attribute (_, n) when List.mem n listing && not (List.mem n built_in_listing) -> raise (Open "")
   (* (a copy of a method, for a constant or for a type, is called by the method's own name on an object whose class is not known) *)
   | A.Attribute (_, n) when Names.is_hidden n -> use n; Option.iter use (Hashtbl.find_opt Syntax.Diag.shown_names n)
   | A.Name (n, _) | A.Attribute (_, n) -> use n
   | A.Constant (A.Str s) -> List.iter use (words s)
   | A.Call (f, args, _) when (match f.desc with A.Name (n, _) | A.Attribute (_, n) -> List.mem n by_name | _ -> false) ->
     let n = match f.desc with A.Name (n, _) | A.Attribute (_, n) -> n | _ -> "" in
     let named = match n, args with
       | ("attrgetter" | "methodcaller"), xs -> xs
       | _, _ :: x :: _ -> [ x ]
       | _ -> raise (Open "") in
     if not (List.for_all (fun (x : A.expr) -> match x.desc with A.Constant _ -> true | _ -> n = "methodcaller" && x != List.hd args) named) then raise (Open "")
   | _ -> ());
  List.iter (expr use) (W.children e)

let rec pattern use (p : A.pattern) = match p.p with
  | A.MatchClass (_, ps, names, qs) -> List.iter use names; List.iter (pattern use) (ps @ qs)
  | A.MatchSequence ps | A.MatchOr ps -> List.iter (pattern use) ps
  | A.MatchMapping (_, ps, _) -> List.iter (pattern use) ps
  | A.MatchAs (Some p, _) -> pattern use p
  | A.MatchValue _ | A.MatchSingleton _ | A.MatchStar _ | A.MatchAs (None, _) -> ()

let defaults (f : A.funcdef) = f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults

(* ([own]: Unreached.stmts) *)
let rec stmts use own cls (body : A.stmt list) = List.iter (stmt use own cls) body
and stmt use own cls (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Constant (A.Str _); _ } -> ()   (* (a docstring) *)
  | A.Expr { desc = A.Call ({ desc = A.Name (n, _); _ }, _, _); _ } when n = Names.copied -> ()
  | A.FunctionDef f ->
    List.iter (expr use) (f.decorators @ defaults f);
    if not (own cls s f) then stmts use (fun _ _ _ -> false) None f.body
  | A.ClassDef c ->
    List.iter (Unreached.expr use) c.bases;
    List.iter (expr use) (List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators);
    stmts use own (Some c.cname) c.cbody
  | A.ImportFrom (_, names, _) -> List.iter (fun (a : A.alias) -> use a.aname) names
  | _ ->
    (match s.s with
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> pattern use c.pattern) cases
     | A.Delete ts -> List.iter (expr use) ts   (* (not among own_exprs) *)
     | _ -> ());
    List.iter (expr use) (W.own_exprs s);
    List.iter (stmts use own cls) (W.blocks s)
