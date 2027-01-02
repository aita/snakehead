(* SPDX-License-Identifier: MIT *)
(* A function of any type that the module uses at one type alone is made one of that type. Python's subset has no
   generic function inside a function, and no order or hash of values of any type. *)

open Typedtree
module T = Types

let generic = Trans.generic_var
let matches = Trans.matches

let orders_any ordering e =
  let found = ref false in
  Trans.iter_exprs (fun e -> (match e.exp_desc with
      | Texp_apply (f, (_, Some a) :: _) when List.mem (Trans.std_ident f) [ Some "compare"; Some "<"; Some ">"; Some "<="; Some ">="; Some "min"; Some "max"; Some "="; Some "<>";
                                                                        Some "List.mem"; Some "List.assoc"; Some "List.assoc_opt"; Some "List.mem_assoc"; Some "List.remove_assoc";
                                                                        Some "List.memq"; Some "List.assq"; Some "List.assq_opt"; Some "List.mem_assq"; Some "=="; Some "!=" ] ->
        (match T.get_desc a.exp_type with T.Tvar _ -> found := true | _ -> ())
      (* (compare handed on: List.sort_uniq compare) *)
      | Texp_ident _ when Trans.std_ident e = Some "compare" ->
        (match T.get_desc e.exp_type with T.Tarrow (_, a, _, _) when Trans.tvars a [] <> [] -> found := true | _ -> ())
      (* (a function that itself orders them) *)
      | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem ordering (Ident.unique_name i) -> found := true
      | _ -> ()); true) e;
  !found

(* Whether a table is asked in [e] for a key of any type: the key of a type that is known is written otherwise *)
let keys_any e =
  let found = ref false in
  Trans.iter_exprs (fun e -> (match e.exp_desc with
      | Texp_apply (f, _ :: (_, Some k) :: _) when (match Trans.std_ident f with
          | Some n -> List.mem n [ "Hashtbl.add"; "Hashtbl.replace"; "Hashtbl.remove"; "Hashtbl.mem"; "Hashtbl.find"; "Hashtbl.find_opt"; "Hashtbl.find_all" ] | None -> false) ->
        if Trans.tvars k.exp_type [] <> [] then found := true
      | _ -> ()); true) e;
  !found

(* Whether a function's result has a type that no parameter says: Snakehead has nothing to take it from *)
let result_alone t =
  let ps, res = Trans.signature t in
  ps <> [] && (match T.get_desc res with T.Tvar _ -> false | _ -> true)
  && List.exists (fun v -> generic v && not (List.exists (fun (p : Trans.param) -> Trans.occurs v p.pty) ps)) (Trans.tvars res [])

let is_unit_type t = match T.get_desc t with T.Tconstr (p, [], _) -> Path.last p = "unit" | _ -> false

(* Whether a function of the type [t], whose result is of a type it leaves open, is used, as one of [uses], with a unit for
   that: None says no type to Snakehead. (Where the result only holds such values, they are bools.) *)
let unit_given t uses =
  let ps, res = Trans.signature t in
  (* (one whose result no parameter says never returns) *)
  generic res && List.exists (fun (p : Trans.param) -> not p.fmt && Trans.occurs res p.pty) ps && List.exists (fun u -> let l = ref [] in matches l t u; List.exists (fun (_, i) -> is_unit_type i) !l) uses

(* "Module.value" of a value that [m] has: of the module that defines it, where [m] only includes that one *)
let key_of (m : Names.modinfo) n =
  let home = if Hashtbl.mem m.values n then m else
      match Hashtbl.find_opt m.included_values n with
      | Some (i, py) when Hashtbl.find_opt i.values n = Some py -> i
      | _ -> m in
  home.mname ^ "." ^ n

(* The idents that a module's values have in one that includes it *)
let included_idents (str : structure) =
  let t = Hashtbl.create 64 in
  List.iter (fun it -> match it.str_desc with
      | Tstr_include { incl_type; _ } ->
        List.iter (function T.Sig_value (id, _, _) -> Hashtbl.replace t (Ident.unique_name id) () | _ -> ()) incl_type
      | _ -> ()) str.str_items;
  t

(* What the other modules use a module's values as: "Module.value", its types *)
let elsewhere : (string, Names.modinfo * T.type_expr) Hashtbl.t Lazy.t = lazy (
  let t = Hashtbl.create 1024 in
  let here = !Names.current in
  Hashtbl.iter (fun n _ ->
      if not (Hashtbl.mem Names.wrappers n || Hashtbl.mem Names.given n) then begin
        let m = Names.load n in
        Names.current := Some m;
        let included = included_idents m.str in
        let it = { Tast_iterator.default_iterator with expr = (fun self e ->
            (match e.exp_desc with
             | Texp_ident ((Path.Pdot _ as p), _, _) ->
               (match Names.vflat p with
                | u :: (_ :: _ as l) when u <> "Stdlib" ->
                  let n = String.concat "." l in
                  Hashtbl.add t (if Hashtbl.mem Names.units u then key_of (Names.load u) n else u ^ "." ^ n) (m, e.exp_type)
                | _ -> ())
             | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem included (Ident.unique_name i) ->
               Hashtbl.add t (key_of m (Ident.name i)) (m, e.exp_type)
             | _ -> ());
            Tast_iterator.default_iterator.expr self e) } in
        it.structure it m.str
      end) (Hashtbl.copy Names.units);
  Names.current := here;
  t)

let run (str : structure) =
  let uses : (string, T.type_expr) Hashtbl.t = Hashtbl.create 64 in
  let depth = ref 0 and defs = ref [] and ordering = Hashtbl.create 8 in
  let from_elsewhere id = match !Names.current with
    | Some m -> List.map snd (Hashtbl.find_all (Lazy.force elsewhere) (m.mname ^ "." ^ Ident.name id))
    | None -> [] in
  let it = { Tast_iterator.default_iterator with
             expr = (fun self e ->
                 (match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.add uses (Ident.unique_name i) e.exp_type | _ -> ());
                 incr depth; Tast_iterator.default_iterator.expr self e; decr depth);
             value_binding = (fun self vb ->
                 (match vb.vb_pat.pat_desc with
                  | Tpat_var (id, _, _) when !depth > 0 || orders_any ordering vb.vb_expr || keys_any vb.vb_expr || result_alone vb.vb_pat.pat_type
                                             || unit_given vb.vb_pat.pat_type (from_elsewhere id) ->
                    if !depth = 0 then Hashtbl.replace ordering (Ident.unique_name id) ();
                    if !depth = 0 then
                      List.iter (Hashtbl.add uses (Ident.unique_name id)) (from_elsewhere id);
                    defs := (id, vb.vb_pat.pat_type, !depth = 0) :: !defs
                  | _ -> ());
                 Tast_iterator.default_iterator.value_binding self vb) } in
  it.structure it str;
  (* from the outside in: an outer one's types are those of the inner's uses; and once more, for a function of the
     module that a later one uses *)
  let link () = List.iter (fun (id, t, top) ->
      let l = Hashtbl.find_all uses (Ident.unique_name id) |> List.map (fun u -> let acc = ref [] in matches acc t u; !acc) in
      match l with
      | [] -> ()
      | first :: rest ->
        List.iter (fun (v, i) ->
            let others = List.filter_map (fun m -> List.find_opt (fun (w, _) -> w == v || T.get_id w = T.get_id v) m) rest |> List.map snd in
            let others = List.filter (fun o -> not (T.eq_type o v)) others in
            if not (T.eq_type i v) && generic v
               (* (a unit that the result only holds is a bool there: the function does not know it) *)
               && not (top && is_unit_type i && T.get_id (snd (Trans.signature t)) <> T.get_id v) && List.for_all (fun o -> (try Ctype.is_equal Env.empty false [ o ] [ i ] with _ -> false)
                                                                                  (* (an abbreviation of the module's, and what it stands for) *)
                                                                                  || (Trans.tvars o [] = [] && Trans.tvars i [] = [] && Trans.ty o = Trans.ty i)) others then T.link_type v i) first)
    (List.rev !defs) in
  link (); link ()

(* The functions of the module's top that are written once for each type they are used with: those above that have several,
   where each use says all of its types *)
let variants (m : Names.modinfo) =
  let uses : (string, Names.modinfo * T.type_expr) Hashtbl.t = Hashtbl.create 64 in
  let it = { Tast_iterator.default_iterator with expr = (fun self e ->
      (match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.add uses (Ident.unique_name i) (m, e.exp_type) | _ -> ());
      Tast_iterator.default_iterator.expr self e) } in
  it.structure it m.str;
  (* (what a function that is written for a unit calls is so used too: the later ones first) *)
  List.iter (fun it -> match it.str_desc with
      | Tstr_value (_, vbs) ->
        List.iter (fun vb -> match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with
            | Tpat_var (id, _, _), Texp_function _ ->
              let t = vb.vb_pat.pat_type in
              let all = Hashtbl.find_all uses (Ident.unique_name id) @ Hashtbl.find_all (Lazy.force elsewhere) (m.mname ^ "." ^ Ident.name id) in
              if unit_given t (List.map snd all) then
                List.iter (fun (_, u) ->
                    let l = ref [] in
                    matches l t u;
                    if unit_given t [ u ] && List.for_all (fun (_, b) -> Trans.tvars b [] = []) !l then
                      Trans.iter_exprs (fun e -> (match e.exp_desc with
                          | Texp_ident (Path.Pident i, _, _) when Trans.tvars e.exp_type [] <> [] ->
                            (match Ctype.apply Env.empty (List.map fst !l) e.exp_type (List.map snd !l) with
                             | u when Trans.tvars u [] = [] -> Hashtbl.add uses (Ident.unique_name i) (m, u)
                             | _ | exception _ -> ())
                          | _ -> ()); true) vb.vb_expr) all
            | _ -> ()) vbs
      | _ -> ()) (List.rev m.str.str_items);
  let ordering = Hashtbl.create 8 in
  List.iter (fun it -> match it.str_desc with
      | Tstr_value (_, vbs) ->
        List.iter (fun vb -> match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with
            | Tpat_var (id, _, _), Texp_function _ when orders_any ordering vb.vb_expr || keys_any vb.vb_expr || result_alone vb.vb_pat.pat_type
                                                        || unit_given vb.vb_pat.pat_type (List.map snd (Hashtbl.find_all uses (Ident.unique_name id) @ Hashtbl.find_all (Lazy.force elsewhere) (m.mname ^ "." ^ Ident.name id))) ->
              let t = vb.vb_pat.pat_type in
              let of_each = orders_any ordering vb.vb_expr || keys_any vb.vb_expr || result_alone t in
              if of_each then Hashtbl.replace ordering (Ident.unique_name id) ();
              let all = Hashtbl.find_all uses (Ident.unique_name id) @ Hashtbl.find_all (Lazy.force elsewhere) (m.mname ^ "." ^ Ident.name id) in
              let instances = List.filter_map (fun (u, i) ->
                  let l = ref [] in
                  matches l t i;
                  (* (its own call of itself is of its own type) *)
                  if List.for_all (fun (a, b) -> T.eq_type a b) !l then None else Some (u, !l)) all in
              let ground (_, l) = List.for_all (fun (_, b) -> Trans.tvars b [] = []) l in
              if not of_each then begin
                (* (that of any type stays, and the units' is beside it: one of each type would import the modules of those) *)
                let l = List.fold_left (fun acc (u, types) ->
                    let key = Trans.within u (fun () -> Trans.type_key types) in
                    if List.mem_assoc key acc then acc else (key, types) :: acc) []
                    (List.filter (fun (u, l) -> ground (u, l) && List.exists (fun (_, b) -> is_unit_type b) l) instances) in
                if l <> [] then
                  Option.iter (fun py ->
                      Hashtbl.replace Trans.variants (m.mname ^ "." ^ py)
                        (t, ("any", [], py) :: List.mapi (fun i (key, types) -> (key, types, Trans.helper_name py (i + 2))) (List.rev l)))
                    (Hashtbl.find_opt m.stamps (Ident.unique_name id))
              end
              else if instances <> [] && List.for_all (fun (_, l) -> List.for_all (fun (_, b) -> Trans.tvars b [] = []) l) instances then begin
                let l = List.fold_left (fun acc (u, types) ->
                    let key = Trans.within u (fun () -> Trans.type_key types) in
                    if List.mem_assoc key acc then acc else (key, types) :: acc) [] instances in
                if List.length l > 1 && List.length l <= 16 then
                  Option.iter (fun py ->
                      Hashtbl.replace Trans.variants (m.mname ^ "." ^ py)
                        (t, List.mapi (fun i (key, types) -> (key, types, if i = 0 then py else Trans.helper_name py (i + 1))) (List.rev l)))
                    (Hashtbl.find_opt m.stamps (Ident.unique_name id))
              end
            | _ -> ()) vbs
      | _ -> ()) m.str.str_items
