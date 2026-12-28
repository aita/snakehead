(* SPDX-License-Identifier: MIT *)
(* What dynamic code's names are where CPython decides by a whole text, and not by what ran (docs/design/microcontroller.md, dynamic code):

   - an except clause's `as` name that something outside the clause names is the function's own, unbound there: an Any, as every
     name that an `x = v` binds (Semantic.Dynamic). One with a hint, and a def's, is tested where it is read (Semantic.Unset_locals);
   - a built-in's name that the module's top gives another value. *)
module A = Ast
module W = Ast_walk
module S = Set.Make (String)

let names_in e = let rec go (e : A.expr) = (match e.desc with A.Name n -> [ n ] | _ -> []) @ List.concat_map go (W.children e) in go e

(* What a statement of its own evaluates or takes apart, without its blocks; a def's or class's body is not among it *)
let evaluated (s : A.stmt) = W.own_exprs s @ (match s.s with
    | A.Delete ts -> ts
    | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults
    | A.ClassDef c -> c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords
    | A.Try (_, hs, _, _) -> List.filter_map (fun (h : A.handler) -> h.htype) hs
    | _ -> [])

(* Every name that a body says, those of the defs and classes in it too, but where [but] leaves a clause's own name out *)
let rec said ~clauses (body : A.stmt list) : S.t =
  List.fold_left (fun acc (s : A.stmt) ->
      let acc = S.union acc (S.of_list (List.concat_map names_in (evaluated s))) in
      match s.s with
      | A.FunctionDef f -> S.union acc (said ~clauses f.body)
      | A.ClassDef c -> S.union acc (said ~clauses c.cbody)
      | A.Try (b, hs, o, f) ->
        List.fold_left (fun acc (h : A.handler) ->
            let inner = said ~clauses h.hbody in
            S.union acc (match h.hname with
                (* (a clause inside this one that has the name too unbinds it for the rest of this one) *)
                | Some n when clauses && not (Hashtbl.mem (W.handler_names h.hbody) n) -> S.remove n inner
                | _ -> inner)) (S.union acc (said ~clauses (b @ o @ f))) hs
      | _ -> List.fold_left (fun acc b -> S.union acc (said ~clauses b)) acc (W.blocks s)) S.empty body

let clause_names (body : A.stmt list) =
  let clauses = W.handler_names body in
  if Hashtbl.length clauses = 0 then S.empty
  else
    let said = said ~clauses:true body in
    Hashtbl.fold (fun n () acc -> if S.mem n said then S.add n acc else acc) clauses S.empty

(* Those of a function: its own, and no parameter's *)
let of_function (f : A.funcdef) =
  let a = f.fargs in
  let not_own = S.of_list (List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
                           @ List.map fst (W.global_decls f.body) @ W.nonlocal_names f.body) in
  S.diff (clause_names f.body) not_own

(* The names that the defs and classes among these say and do not bind themselves *)
let rec free (body : A.stmt list) =
  List.fold_left (fun acc (s : A.stmt) ->
      S.union acc (match s.s with
          | A.FunctionDef f ->
            let a = f.fargs in
            let own = S.of_list (Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names f.body) []
                                 @ List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)) in
            S.union (S.of_list (List.concat_map names_in (evaluated s))) (S.diff (said ~clauses:false f.body) (S.diff own (S.of_list (List.map fst (W.global_decls f.body)))))
          | A.ClassDef c -> S.union (S.of_list (List.concat_map names_in (evaluated s))) (free c.cbody)
          | _ -> said ~clauses:false [ s ])) S.empty body

(* The built-ins that a module's top gives another value (`tuple = int`) after it may have run a function of the module that
   names them, or has named them itself: until then CPython finds the built-in. Not where nothing of the module's runs before
   (`input = sys.stdin.readline` below the imports). [known]: those that can be asked for *)
let built_ins_first ~known (body : A.stmt list) =
  let def_name (s : A.stmt) = match s.s with A.FunctionDef f -> Some f.fname | A.ClassDef c -> Some c.cname | _ -> None in
  let assigned (s : A.stmt) = List.filter known (if def_name s <> None || W.import_names s <> [] then [] else Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names [ s ]) []) in
  if List.for_all (fun s -> assigned s = []) body then []
  else begin
    let defs = List.filter (fun (s : A.stmt) -> def_name s <> None) body in
    let own = S.of_list (List.filter_map def_name defs) and in_defs = lazy (free defs) in
    (* (a def or an import of the name: as it is) *)
    let elsewhere n = List.exists (fun (s : A.stmt) -> def_name s = Some n || List.mem n (W.import_names s)) body in
    let rec go before = function
      | [] -> []
      | (s : A.stmt) :: rest ->
        let here = if def_name s <> None then S.of_list (List.concat_map names_in (evaluated s)) else said ~clauses:false [ s ] in
        let ran = S.union before here in
        List.filter (fun n -> not (elsewhere n) && (S.mem n ran || (not (S.disjoint own ran) && S.mem n (Lazy.force in_defs)))) (assigned s)
        @ go ran rest in
    List.sort_uniq compare (go S.empty body)
  end
