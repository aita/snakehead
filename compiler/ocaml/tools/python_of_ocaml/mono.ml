(* SPDX-License-Identifier: MIT *)
(* A function of any type that the module uses at one type alone is made one of that type. Python's subset has no
   generic function inside a function, and no order or hash of values of any type. *)

open Typedtree
module T = Types

let generic t = match T.get_desc t with T.Tvar _ -> T.get_level t = Btype.generic_level | _ -> false

(* what each variable of the scheme [s] is in its instance [i] *)
let rec matches acc s i =
  if generic s then (if List.exists (fun (v, _) -> T.get_id v = T.get_id s) !acc then () else acc := (s, i) :: !acc)
  else match T.get_desc s, T.get_desc i with
    | T.Tarrow (_, a, b, _), T.Tarrow (_, c, d, _) -> matches acc a c; matches acc b d
    | Ttuple l, Ttuple m when List.length l = List.length m -> List.iter2 (matches acc) l m
    | Tconstr (_, l, _), Tconstr (_, m, _) when List.length l = List.length m -> List.iter2 (matches acc) l m
    | Tpoly (a, _), _ -> matches acc a i
    | _, Tpoly (b, _) -> matches acc s b
    | _ -> ()

let orders_any e =
  let found = ref false in
  Trans.iter_exprs (fun e -> (match e.exp_desc with
      | Texp_apply (f, (_, Some a) :: _) when List.mem (Trans.std_ident f) [ Some "compare"; Some "<"; Some ">"; Some "<="; Some ">="; Some "min"; Some "max"; Some "="; Some "<>" ] ->
        (match T.get_desc a.exp_type with T.Tvar _ -> found := true | _ -> ())
      | _ -> ()); true) e;
  !found

let run (str : structure) =
  let uses : (string, T.type_expr) Hashtbl.t = Hashtbl.create 64 in
  let depth = ref 0 and defs = ref [] in
  let it = { Tast_iterator.default_iterator with
             expr = (fun self e ->
                 (match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.add uses (Ident.unique_name i) e.exp_type | _ -> ());
                 incr depth; Tast_iterator.default_iterator.expr self e; decr depth);
             value_binding = (fun self vb ->
                 (match vb.vb_pat.pat_desc with
                  | Tpat_var (id, _, _) when !depth > 0 || orders_any vb.vb_expr -> defs := (id, vb.vb_pat.pat_type) :: !defs
                  | _ -> ());
                 Tast_iterator.default_iterator.value_binding self vb) } in
  it.structure it str;
  (* from the outside in: an outer one's types are those of the inner's uses *)
  List.iter (fun (id, t) ->
      let l = Hashtbl.find_all uses (Ident.unique_name id) |> List.map (fun u -> let acc = ref [] in matches acc t u; !acc) in
      match l with
      | [] -> ()
      | first :: rest ->
        List.iter (fun (v, i) ->
            let others = List.filter_map (fun m -> List.find_opt (fun (w, _) -> w == v || T.get_id w = T.get_id v) m) rest |> List.map snd in
            let others = List.filter (fun o -> T.get_id o <> T.get_id v) others in
            if T.get_id i <> T.get_id v && generic v && List.for_all (fun o -> try Ctype.is_equal Env.empty false [ o ] [ i ] with _ -> false) others then T.link_type v i) first)
    (List.rev !defs)
