(* SPDX-License-Identifier: MIT *)
(* The classes of dynamic code whose objects never get an attribute that the class does not have.

   An object of a plain class of dynamic code has a place for a dict of the attributes that are set after its __init__
   (dyn_attrs_: Lower.Dyn_conv.carries_extras), as `o.anything = 1` may do so. It is two words of each object, which every
   collection reads too. A class goes without it where the whole program is seen (Flow.solved: no host, no module that is loaded,
   no name of an attribute that is computed) and each store by a name into what may be an object of it is of a field of it.

   What stores so is one operation, `setattr:NAME` (a store to a field that the checker knows is a SetField). Anything else that
   could reach the dict, or the mention of a name through which it is had, keeps every class as it is. *)

open Hir

(* Lifetime: one program *)
let without : (string * string, unit) Hashtbl.t = Hashtbl.create 16

(* What the HIR of a program said, where it was read from one (Hirjson.Read): the solver did not run then *)
let read : (string * string, unit) Hashtbl.t option ref = ref None
let start_read () = Hashtbl.reset without; read := Some (Hashtbl.create 16)
let read_one c = Hashtbl.replace without c (); Option.iter (fun t -> Hashtbl.replace t c ()) !read

let has part s =
  let n = String.length part in
  let rec go i = i + n <= String.length s && (String.sub s i n = part || go (i + 1)) in go 0

let after prefix s = if String.starts_with ~prefix s then let n = String.length prefix in Some (String.sub s n (String.length s - n)) else None

let rec chain (c : cls) = c :: (match c.base with Some b -> chain (generic_of b) | None -> [])

let program (p : program) =
  Hashtbl.reset without;
  match !read with Some t -> Hashtbl.iter (Hashtbl.replace without) t | None ->
  if !Flow.solved && Hashtbl.length Types.dynamic_mods > 0 then begin
    let open_ = ref false in
    let opens what = if !Dynamic.why && not !open_ then prerr_endline (Printf.sprintf "extras: every class may get attributes, by %s of %s" what !cur_mod); open_ := true in
    let known = program_classes p in
    (* the names, and what the object is: of this very class; of one or a class below it; of any *)
    let stores : (string, [ `Of of cls | `Below of cls | `Any ]) Hashtbl.t = Hashtbl.create 16 in
    (* the class of what an Any was made of *)
    let rec of_object (x : expr) = match x.ty, x.e with
      | (TClass c | TOptional (TClass c)), _ -> Some (generic_of c)
      | _, Call (Builtin _, [ y ], _) when x.ty = TAny && y.ty <> TAny -> of_object y
      | _ -> None in
    let typed o = match of_object o with Some c -> `Below c | None -> `Any in
    let expr ~std (x : expr) = match x.e with
      | Call (Builtin { bk = Dyn spec; _ }, args, _) ->
        (match after "setattr:" spec, args with
         | Some n, o :: _ ->
           (* (what the solver has for the object, where all of it is of the program's classes) *)
           let classes = match Flow.objects !cur_mod o.loc with
             | [] -> [ typed o ]
             | cs -> List.map (fun (m, c) -> match List.find_opt (fun (k : cls) -> k.cmod = m && k.cname = c) known with Some k -> `Of k | None -> typed o) cs in
           if not (std && !cur_mod = "_enum") then List.iter (Hashtbl.add stores n) classes
         | Some _, [] -> opens spec
         | None, _ ->
           if List.exists (fun part -> has part spec) [ "setattr"; "delattr"; "vars"; "__dict__"; "__setstate__"; "__reduce" ] then opens spec)
      | Call (Builtin { bk = Reflect (what, _); _ }, _, _) -> opens what
      | _ -> () in
    let body b = List.iter (iter_stmt (fun s -> List.iter (iter_expr (expr ~std:(Stdmods.in_std_module ()))) (stmt_exprs s))) b in
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        List.iter (function
            | IFunc f -> body f.body; List.iter (fun (_, (g : func)) -> body g.body) f.mono
            | IClass c ->
              List.iter (fun (m : meth) -> body m.mbody; List.iter (fun (_, (g : meth)) -> body g.mbody) m.mmono) c.methods;
              List.iter (fun (f : field) -> Option.iter (iter_expr (expr ~std:false)) f.fdefault) c.fields
            | IConst k -> iter_expr (expr ~std:false) k.kvalue
            | IEnum _ -> ()) m.items;
        List.iter (fun ((f : func), _) -> body f.body) m.closures;
        List.iter (fun ((f : func), _) -> body f.body) m.method_closures) p.modules;
    if !Dynamic.why then begin
      Hashtbl.iter (fun n o -> prerr_endline (Printf.sprintf "extras: .%s is stored into %s" n (match o with `Of (c : cls) -> "an object of " ^ c.cname | `Below (c : cls) -> "an object of " ^ c.cname ^ " or below" | `Any -> "an Any"))) stores
    end;
    if not !open_ then begin
      let classes = known in
      let plain (c : cls) = List.for_all (fun (k : cls) -> not k.cbuiltin && k.chost = None && k.tparams = [] && not (Stdmods.is_std_module k.cmod)) (chain c) in
      let field (c : cls) n = List.exists (fun (k : cls) -> List.exists (fun (f : field) -> f.fname = n) k.fields) (chain c) in
      let apart (c : cls) (d : cls) = not (List.memq d (chain c) || List.memq c (chain d)) in
      let kept (c : cls) = Hashtbl.fold (fun n o any -> any || (not (field c n) && (match o with `Of d -> c == d | `Below d -> not (apart c d) | `Any -> true))) stores false in
      (* (the place is of the topmost class, for all of those below it) *)
      let top c = List.hd (List.rev (chain c)) in
      let bad = List.filter_map (fun c -> if not (plain c) || kept c then Some (top c) else None) classes in
      (* (of a class of typed code nobody asks: it has no such place) *)
      List.iter (fun (c : cls) -> if Hashtbl.mem Types.dynamic_mods c.cmod && plain c && not (List.memq (top c) bad) then Hashtbl.replace without (c.cmod, c.cname) ()) classes
    end
  end

let never (c : cls) = let c = generic_of c in Hashtbl.mem without (c.cmod, c.cname)
