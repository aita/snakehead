(* SPDX-License-Identifier: MIT *)
(* A small local function that is only called is written where it is called, before the translation: as Python
   it would be a function object made anew each time, with the variables it shares in cells.

   A function is so written where it is bound by a [let] of its own, not recursive, every use of it is a call
   with all its arguments (none in a [when]), its parameters are plain names, [_] or [()] (no labels, no
   format), no function is written inside it, and it is small: [small] expressions at most, and at most [grown]
   more of them in all the places it is written. A function given for a parameter that is only called, with all
   its arguments, is written at those calls too. *)
open Typedtree

let small = 100
let grown = 400

let the_ident e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Some i | _ -> None
let is id e = match the_ident e with Some i -> Ident.same i id | None -> false

let size e =
  let n = ref 0 in
  let it = { Tast_iterator.default_iterator with expr = (fun self e -> incr n; Tast_iterator.default_iterator.expr self e) } in
  it.expr it e;
  !n

let writes_no_function e =
  let ok = ref true in
  let it = { Tast_iterator.default_iterator with expr = (fun self e -> match e.exp_desc with
      | Texp_function _ -> ok := false
      | _ -> Tast_iterator.default_iterator.expr self e) } in
  it.expr it e;
  !ok

let is_format t = match Types.get_desc t with
  | Tconstr (p, _, _) -> List.mem (Path.last p) [ "format"; "format4"; "format6" ]
  | _ -> false

(* a parameter's name, where it has one *)
let name (p : pattern) = match p.pat_desc with
  | Tpat_var (id, _, _) | Tpat_alias ({ pat_desc = Tpat_any; _ }, id, _, _) -> Some id
  | _ -> None

let plain (p : pattern) = not (is_format p.pat_type) && (name p <> None || match p.pat_desc with
  | Tpat_any | Tpat_construct (_, { cstr_name = "()"; _ }, _, _) -> true
  | _ -> false)

(* The parameters and the body of a function that may be written elsewhere *)
let parts e = match e.exp_desc with
  | Texp_function (ps, Tfunction_body body) when size body <= small && writes_no_function body ->
    let pats = List.filter_map (fun p -> match p.fp_arg_label, p.fp_kind with
        | Asttypes.Nolabel, Tparam_pat q when plain q -> Some q
        | _ -> None) ps in
    if List.length pats = List.length ps then Some (pats, body) else None
  | _ -> None

let called_with n args = List.length args = n && List.for_all (fun (l, a) -> l = Asttypes.Nolabel && a <> None) args

(* The number of calls of [id] in [e], or None where it is used in another way *)
let calls id n e =
  let count = ref 0 and ok = ref true in
  let expr self e = match e.exp_desc with
    | Texp_apply (f, args) when is id f && called_with n args ->
      incr count;
      List.iter (fun (_, a) -> Option.iter (self.Tast_iterator.expr self) a) args
    | Texp_ident _ when is id e -> ok := false
    | _ -> Tast_iterator.default_iterator.expr self e in
  let case : type k. Tast_iterator.iterator -> k case -> unit = fun self c ->
    Option.iter (fun g -> let before = !count in self.expr self g; if !count <> before then ok := false) c.c_guard;
    Tast_iterator.default_iterator.case self c in
  let it = { Tast_iterator.default_iterator with expr; case } in
  it.expr it e;
  if !ok then Some !count else None

(* [e] with [at] in place of what it says Some of, the inner ones first *)
let replace at e =
  let expr self e =
    let e = Tast_mapper.default.expr self e in
    Option.value (at e) ~default:e in
  let m = { Tast_mapper.default with expr } in
  m.expr m e

(* The parameters and the body of a function with names of their own, for each place they are written: one call may
   stand in an argument of another (mk (Call (mk x))), and the two are not the same variable. *)
let copy ?(types = []) (pats : pattern list) body =
  (* (a function of any type is written with the types that the call has: [types], its variables and what they are there) *)
  let vars = List.map fst types and insts = List.map snd types in
  let typed t = if types = [] || not (List.exists (fun v -> Trans.occurs v t) vars) then t else (try Ctype.apply Env.empty vars t insts with _ -> t) in
  let own = Hashtbl.create 8 in
  let note i = if not (Hashtbl.mem own (Ident.unique_name i)) then Hashtbl.replace own (Ident.unique_name i) (Ident.create_local (Ident.name i)) in
  let pat : type k. Tast_iterator.iterator -> k general_pattern -> unit = fun self p ->
    (match p.pat_desc with Tpat_var (i, _, _) -> note i | Tpat_alias (_, i, _, _) -> note i | _ -> ());
    Tast_iterator.default_iterator.pat self p in
  let expr self e = (match e.exp_desc with Texp_for (i, _, _, _, _, _) -> note i | _ -> ()); Tast_iterator.default_iterator.expr self e in
  let it = { Tast_iterator.default_iterator with pat; expr } in
  List.iter (it.pat it) pats; it.expr it body;
  let named i = Option.value (Hashtbl.find_opt own (Ident.unique_name i)) ~default:i in
  let pat : type k. Tast_mapper.mapper -> k general_pattern -> k general_pattern = fun self p ->
    let p = Tast_mapper.default.pat self p in
    let p = { p with pat_type = typed p.pat_type } in
    match p.pat_desc with
    | Tpat_var (i, s, u) -> { p with pat_desc = Tpat_var (named i, s, u) }
    | Tpat_alias (q, i, s, u) -> { p with pat_desc = Tpat_alias (q, named i, s, u) }
    | _ -> p in
  let expr self e =
    let e = Tast_mapper.default.expr self e in
    let e = { e with exp_type = typed e.exp_type } in
    match e.exp_desc with
    | Texp_ident (Path.Pident i, l, d) -> { e with exp_desc = Texp_ident (Path.Pident (named i), l, { d with val_type = typed d.val_type }) }
    | Texp_for (i, p, a, b, dir, body) -> { e with exp_desc = Texp_for (named i, p, a, b, dir, body) }
    | _ -> e in
  let m = { Tast_mapper.default with pat; expr } in
  (List.map (m.pat m) pats, m.expr m body)

(* [body] after its parameters are given [args]: a [let] for each, the last argument's outermost, for OCaml
   works them out from the last to the first. A name or a constant goes in the parameter's place. [vb] is the
   function's binding, whose other fields the new ones take. *)
let rec given ?types vb pats args body =
  let pats, body = copy ?types pats body in
  List.fold_left2 (fun body (p : pattern) (a : expression) ->
      let trivial = match a.exp_desc with
        | Texp_ident (Path.Pident _, _, _) | Texp_constant _ | Texp_construct (_, _, []) -> true
        | _ -> false in
      let called = match name p, parts a with
        | Some id, Some (qs, inner) when calls id (List.length qs) body <> None -> Some (id, qs, inner)
        | _ -> None in
      match name p, called with
      | _, Some (id, qs, inner) ->
        replace (fun e -> match e.exp_desc with
            | Texp_apply (f, args) when is id f -> Some (given vb qs (List.filter_map snd args) inner)
            | _ -> None) body
      | Some id, None when trivial -> replace (fun e -> if is id e then Some a else None) body
      | Some _, None -> { body with exp_desc = Texp_let (Nonrecursive, [ { vb with vb_pat = p; vb_expr = a } ], body) }
      | None, None when trivial -> body
      | None, None -> { body with exp_desc = Texp_sequence (a, body) }) body pats args

let expand e = match e.exp_desc with
  | Texp_let (Nonrecursive, [ ({ vb_pat = { pat_desc = Tpat_var (id, _, _); _ }; _ } as vb) ], rest) ->
    (match parts vb.vb_expr with
     | Some (pats, body) ->
       let n = List.length pats in
       (match calls id n rest with
        | Some count when count > 0 && size body * (count - 1) <= grown ->
          Some (replace (fun e -> match e.exp_desc with
              | Texp_apply (f, args) when is id f ->
                let types = ref [] in
                Mono.matches types vb.vb_pat.pat_type f.exp_type;
                Some (given ~types:!types vb pats (List.filter_map snd args) body)
              | _ -> None) rest)
        | _ -> None)
     (* (let all = List.for_all: another name of a function of any type is that function, at each type) *)
     | None when Trans.tvars vb.vb_pat.pat_type [] <> [] ->
       (match vb.vb_expr.exp_desc with
        | Texp_ident _ as f when Types.(match get_desc vb.vb_pat.pat_type with Tarrow _ -> true | _ -> false) ->
          Some (replace (fun e -> if is id e then Some { e with exp_desc = f } else None) rest)
        | _ -> None)
     | None -> None)
  | _ -> None

(* A function of any type inside another, used with several types: one of each, for Python's subset has no generic
   function there (with one type alone, Mono gives it that) *)
let specialize (str : structure) : structure =
  let depth = ref 0 in
  (* (let f = .. and g = ..: one after the other, neither sees the other) *)
  let is_function vb = match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with Tpat_var _, Texp_function _ -> true | _ -> false in
  let rec apart e = match e.exp_desc with
    | Texp_let (Nonrecursive, (vb :: (_ :: _ as more)), rest) when !depth > 0 && List.for_all is_function (vb :: more) ->
      { e with exp_desc = Texp_let (Nonrecursive, [ vb ], apart { e with exp_desc = Texp_let (Nonrecursive, more, rest) }) }
    | _ -> e in
  let split e = let e = apart e in match e.exp_desc with
    | Texp_let (r, [ ({ vb_pat = { pat_desc = Tpat_var (id, s, u); _ } as p; vb_expr = { exp_desc = Texp_function _; _ } as f; _ } as vb) ], rest) when !depth > 0 ->
      let uses = ref [] and whole = ref true in
      Trans.iter_exprs (fun e -> (if is id e then begin
          let l = ref [] in
          Mono.matches l p.pat_type e.exp_type;
          if List.exists (fun (_, t) -> Trans.tvars t [] <> []) !l then whole := false;
          let key = String.concat ", " (List.map (fun (_, t) -> Trans.ty t) (List.sort (fun (a, _) (b, _) -> compare (Types.get_id a) (Types.get_id b)) !l)) in
          if !l <> [] && not (List.mem_assoc key !uses) then uses := (key, (!l, Ident.create_local (Ident.name id))) :: !uses
        end); true) rest;
      if not !whole || List.length !uses < 2 then e
      else begin
        let of_use e =
          let l = ref [] in
          Mono.matches l p.pat_type e.exp_type;
          String.concat ", " (List.map (fun (_, t) -> Trans.ty t) (List.sort (fun (a, _) (b, _) -> compare (Types.get_id a) (Types.get_id b)) !l)) in
        let named i e = match e.exp_desc with Texp_ident (_, l, d) -> { e with exp_desc = Texp_ident (Path.Pident i, l, d) } | _ -> e in
        let rest = replace (fun e -> if is id e then Option.map (fun (_, i) -> named i e) (List.assoc_opt (of_use e) !uses) else None) rest in
        List.fold_left (fun rest (_, (types, i)) ->
            let _, f = copy ~types [] f in
            let f = replace (fun e -> if is id e then Some (named i e) else None) f in
            let p = { p with pat_desc = Tpat_var (i, s, u); pat_type = f.exp_type } in
            { e with exp_desc = Texp_let (r, [ { vb with vb_pat = p; vb_expr = f } ], rest) }) rest !uses
      end
    | _ -> e in
  let expr self e = let e = split e in incr depth; let e = Tast_mapper.default.expr self e in decr depth; e in
  let m = { Tast_mapper.default with expr } in
  m.structure m str

(* List.iter (walk (f x)) l: what some of a function's arguments are is worked out once, after the list, and has a name;
   then the call can be written as a loop (Trans.opened) *)
let named_arguments (str : structure) : structure =
  let bind name (a : expression) rest =
    let id = Ident.create_local name in
    let p = { pat_desc = Tpat_var (id, Location.mknoloc name, Types.Uid.internal_not_actually_unique); pat_loc = a.exp_loc; pat_extra = []; pat_type = a.exp_type; pat_env = a.exp_env; pat_attributes = [] } in
    let e = { a with exp_extra = []; exp_attributes = [];
                     exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident name),
                                            { Types.val_type = a.exp_type; val_kind = Types.Val_reg; val_loc = a.exp_loc; val_attributes = []; val_uid = Types.Uid.internal_not_actually_unique }) } in
    let body = rest e in
    { body with exp_desc = Texp_let (Nonrecursive, [ { vb_pat = p; vb_expr = a; vb_rec_kind = Value_rec_types.Dynamic; vb_attributes = []; vb_loc = a.exp_loc } ], body) } in
  let rec named e = match e.exp_desc with
    | Texp_apply (f, args) when Trans.full args ->
      (match Option.bind (Trans.std_ident f) (fun n -> List.assoc_opt n Trans.as_loops) with
       | Some (count, at, all) when List.length args = all ->
         (match Trans.some_given (Trans.plain_call (List.nth (Trans.the args) at)) with
          | Some (_, _, _, given, missing) when List.length missing = count && List.for_all (fun (p : Trans.param) -> p.lbl = Asttypes.Nolabel) missing
                                             && List.exists (fun a -> not (Trans.stays a)) (Trans.the given)
                                             && List.for_all (fun a -> Trans.stays a || match a.exp_desc with Texp_function _ -> false | _ -> not (Trans.is_arrow a.exp_type) && not (Trans.is_unit a.exp_type)) (Trans.the given) ->
            named_ e args at
          | _ -> e)
       | _ -> e)
    | _ -> e
  (* (the arguments beside the function first, from the last, where they come after it) *)
  and named_ e args at =
    let f = match e.exp_desc with Texp_apply (f, _) -> f | _ -> assert false in
    let rec others i done_ = if i < 0 then func done_ else
        let l, a = List.nth args i in
        let a = Option.get a in
        if i = at then others (i - 1) done_
        else if Trans.stays a then others (i - 1) ((i, (l, Some a)) :: done_)
        else bind "given" a (fun x -> others (i - 1) ((i, (l, Some x)) :: done_))
    and func done_ =
      let g = Trans.plain_call (Option.get (snd (List.nth args at))) in
      match g.exp_desc with
      | Texp_apply (h, given) ->
        let rec go i done' = if i < 0 then
            let g = { g with exp_desc = Texp_apply (h, done') } in
            { e with exp_desc = Texp_apply (f, List.mapi (fun i (l, _) -> if i = at then (l, Some g) else List.assoc i done_) args) }
          else match List.nth given i with
            | (_, None) as a -> go (i - 1) (a :: done')
            | (_, Some a) as x when Trans.stays a -> go (i - 1) (x :: done')
            | l, Some a -> bind "given" a (fun x -> go (i - 1) ((l, Some x) :: done')) in
        go (List.length given - 1) []
      | _ -> e in
    if at = 0 then others (List.length args - 1) [] else func (List.mapi (fun i a -> (i, a)) args) in
  (* (not in a case's condition, where no statement goes) *)
  let case : type k. Tast_mapper.mapper -> k case -> k case = fun self c -> { c with c_rhs = self.expr self c.c_rhs } in
  let expr self e = named (Tast_mapper.default.expr self e) in
  let m = { Tast_mapper.default with expr; case } in
  m.structure m str

let run (str : structure) : structure =
  let expr self e =
    let e = Tast_mapper.default.expr self e in
    Option.value (expand e) ~default:e in
  let m = { Tast_mapper.default with expr } in
  named_arguments (m.structure m str)
