(* SPDX-License-Identifier: MIT *)
(* Dynamic code's locals with a hint (`n: int = 4`), and those of a def in a branch, where a read may come before what binds them
   (Defassign.unset_reads): such a variable holds a value of its type alone, and nothing that says "unbound". So it has a flag beside
   it, a bool local, false where the function starts and true once the variable is assigned, and each such read tests it first:
   CPython's UnboundLocalError. A closure made while the variable may be unset reads the flag as it reads the variable, and raises
   NameError. The hint stays, and a read that surely comes after costs nothing.

   Run once for a body: the flag's name in it says that it was (the analyses run again on a program that is rewritten or read back). *)
open Hir
open Context
module G = Guards

let flag_name (v : var) = Names.set_flag v.vname

let bool b loc = mk (Bool b) TBool loc
let set (f : var) b loc = G.mk_stmt (Assign (f, bool b loc)) loc

(* Every expression of a body, those inside others and the statements of a comprehension included *)
let iter_all f body = List.iter (iter_stmt (fun s -> List.iter (iter_expr f) (stmt_exprs s))) body

(* The flags of [flags] (by the variable's id) set wherever a statement binds the variable *)
let rec set_flags flags (b : stmt list) : stmt list =
  let go = set_flags flags in
  let flag (v : var) = Hashtbl.find_opt flags v.vid in
  let rec ex (x : expr) = G.map_children ex go x in
  List.concat_map (fun (s : stmt) ->
      let sets vs = List.filter_map (fun v -> Option.map (fun f -> set f true s.sloc) (flag v)) vs in
      let unset (h : handler) body = match Option.bind h.hunbind flag with
        | Some f -> [ G.mk_stmt (Try (body, [], [], [ set f false h.hloc ])) h.hloc ]
        | None -> body in
      let s = G.map_stmt ex go s in
      match s.s with
      | Assign (v, _) -> s :: sets [ v ]
      | Unpack (vs, _) -> s :: sets vs
      | Yield (_, v) | YieldFrom (_, v) | Await (_, v) -> s :: sets (Option.to_list v)
      | ForRange (v, a, z, st, body) -> [ { s with s = ForRange (v, a, z, st, sets [ v ] @ body) } ]
      | ForList (v, l, body) -> [ { s with s = ForList (v, l, sets [ v ] @ body) } ]
      | ForIter (v, g, body) -> [ { s with s = ForIter (v, g, sets [ v ] @ body) } ]
      | With (m, v, en, exi, body) -> [ { s with s = With (m, v, en, exi, sets (Option.to_list v) @ body) } ]
      | Try (body, hs, o, f) ->
        [ { s with s = Try (body, List.map (fun (h : handler) -> { h with hbody = sets (Option.to_list h.hvar) @ unset h h.hbody }) hs, o, f) } ]
      | _ -> [ s ]) b

let unbound_local (v : var) f : G.read =
  { md = ""; bound = Flag f; err = "UnboundLocalError"; message = Printf.sprintf "cannot access local variable '%s' where it is not associated with a value" v.vname }
let unbound_free (v : var) f : G.read =
  { md = ""; bound = Flag f; err = "NameError"; message = Printf.sprintf "cannot access free variable '%s' where it is not associated with a value in enclosing scope" v.vname }

(* `v += x` reads v by no expression *)
let rec before_aug need (b : stmt list) =
  List.concat_map (fun (s : stmt) ->
      let s = match s.s with
        | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ -> map_blocks (before_aug need) s
        | _ -> s in
      match s.s with
      | AugLocal (v, _, _) -> List.map (fun r -> G.guard r s.sloc) (need (mk (Local v) v.vty s.sloc)) @ [ s ]
      | _ -> [ s ]) b

(* (ids go up in the order statements run) *)
let guarded places need body = G.renumber places (fst (G.guard_block ~need (before_aug need body)))

(* A closure that captures such a variable: it has the flag too, and tests every read *)
let rec closure places flags (g : func) =
  let taken = List.filter_map (fun (v : var) -> Option.map (fun f -> (v, f)) (Hashtbl.find_opt flags v.vid)) g.captures in
  let fresh = List.filter (fun (_, (f : var)) -> not (List.memq f g.captures)) taken in
  if fresh <> [] then begin
    g.captures <- g.captures @ List.map snd fresh;
    let need (x : expr) = match x.e with
      | Local v -> List.filter_map (fun ((w : var), f) -> if w == v then Some (unbound_free v f) else None) fresh
      | _ -> [] in
    iter_all (fun x -> match x.e with Closure h when h != g -> closure places flags h | _ -> ()) g.body;
    g.body <- guarded places need (set_flags flags g.body)
  end

let body_ places (body : stmt list) =
  (* the variables that a read of this body may find unset *)
  let vars = Hashtbl.create 4 in
  let note loc (v : var) = if Hashtbl.mem Defassign.unset_reads (v.vid, loc) then Hashtbl.replace vars v.vid v in
  iter_all (fun x -> match x.e with
      | Local v -> note x.loc v
      | Closure f -> List.iter (note x.loc) f.captures
      | _ -> ()) body;
  List.iter (iter_stmt (fun s -> match s.s with AugLocal (v, _, _) -> note s.sloc v | _ -> ())) body;
  let had = Hashtbl.create 4 in
  List.iter (iter_stmt (fun s -> match s.s with Assign (v, _) -> Hashtbl.replace had v.vname () | _ -> ())) body;
  Hashtbl.filter_map_inplace (fun _ v -> if Hashtbl.mem had (flag_name v) then None else Some v) vars;
  if Hashtbl.length vars = 0 then body
  else begin
    let loc = (List.hd body).sloc in
    let flags = Hashtbl.create 4 in
    (* (in the variables' own order, whatever their numbers begin from) *)
    List.iter (fun (id, (v : var)) ->
        let f = new_var (flag_name v) TBool in
        f.boxed <- v.boxed;
        Hashtbl.replace flags id f) (List.sort (fun (a, _) (b, _) -> Int.compare a b) (Hashtbl.fold (fun id v l -> (id, v) :: l) vars []));
    iter_all (fun x -> match x.e with Closure g -> closure places flags g | _ -> ()) body;
    let need (x : expr) = match x.e with
      | Local v when Hashtbl.mem Defassign.unset_reads (v.vid, x.loc) -> (match Hashtbl.find_opt flags v.vid with Some f -> [ unbound_local v f ] | None -> [])
      | _ -> [] in
    let body = guarded places need (set_flags flags body) in
    let all = List.sort (fun (a : var) (b : var) -> compare a.vid b.vid) (Hashtbl.fold (fun _ f l -> f :: l) flags []) in
    G.renumber places (List.map (fun f -> set f false loc) all @ body)
  end

let rec func places (f : func) =
  if f.mono = [] then f.body <- body_ places f.body
  else begin
    let before = List.map (fun (_, (g : Hir.func)) -> g.body) f.mono in
    List.iter (fun (_, g) -> func places g) f.mono;
    if not (List.for_all2 (fun b (_, (g : Hir.func)) -> b == g.body) before f.mono) then f.body <- Numeric_args.func_body f
  end
let rec meth places (m : meth) =
  if m.mmono = [] then m.mbody <- body_ places m.mbody
  else begin
    let before = List.map (fun (_, (g : Hir.meth)) -> g.mbody) m.mmono in
    List.iter (fun (_, g) -> meth places g) m.mmono;
    if not (List.for_all2 (fun b (_, (g : Hir.meth)) -> b == g.mbody) before m.mmono) then m.mbody <- Numeric_args.meth_body m
  end

let program (p : program) =
  if Hashtbl.length Defassign.unset_reads > 0 then
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        let func = func m.stmt_locs and meth = meth m.stmt_locs in
        List.iter (function IFunc f -> func f | IClass c -> List.iter meth c.methods | IConst _ | IEnum _ -> ()) m.items;
        List.iter (fun (c, _) -> func c) m.closures;
        List.iter (fun (c, _) -> func c) m.method_closures) p.modules
