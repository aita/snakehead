(* SPDX-License-Identifier: MIT *)
(* The order of a module's definitions in C++ (specification 7.5), which needs a class complete
   before its fields, bases and value uses: Enums and constants first, then classes (a base or a
   value field before its user), then generators (one before a generator that makes it), then
   functions. Methods using a later class or generator move out of line; functions called before
   their definition get prototypes, and classes named before theirs forward declarations. *)

open Hir
open Cnames
open Genregions


type plan = {
  ordered : item list;  (** the module's items in C++ order *)
  out_of_line : cls -> bool;  (** a class whose methods are defined after the last class *)
  gens_in_body : stmt list -> string list;  (** the generators a body makes *)
  used_early : (string, func) Hashtbl.t;  (** functions called before their definition: prototypes *)
  forward : cls list;  (** classes named before their definition: forward declarations *)
}

(* The classes and generators a method body names (a comprehension's statements are blocks of
   the statement holding it; a closure's body is its own). *)
let rec named_in_expr acc (x : expr) =
  let acc = classes_in_ty acc x.ty in
  let acc = match x.e with
    | Call (Ctor (c, _), _, _) -> c :: acc
    | Call ((Method mm | GenericMethod (mm, _) | Super mm), _, _) | BoundMethod (_, mm) -> mm.mcls :: acc
    | Field (_, c, _) -> c :: acc
    | TypeRef t -> classes_in_ty acc t
    | InstanceOf (_, c) -> c :: acc
    | Closure fn -> named_in_body fn.body @ acc
    | _ -> acc in
  List.fold_left named_in_expr acc (Hir.children x)

and named_in_body (body : stmt list) = List.concat_map (named_in_expr []) (Hir.block_exprs body)

(* The generators a body makes (a generator method's body makes its generator), and those of the
   module being lowered it makes of a generator method it iterates, for x in bag.each(), whose struct
   it names itself (direct_gen). *)
let gens_in_body (body : stmt list) =
  let rec gens_in_expr (x : expr) =
    (match x.e with
     | Call ((Func g | Generic (g, _)), _, _) when g.generator <> None -> [ g.name ]
     | _ -> (match direct_gen x with Some (g, _) when g.fmod = !cur_mod -> [ g.name ] | _ -> []))
    @ List.concat_map gens_in_expr (Hir.children x) in
  List.concat_map gens_in_expr (Hir.block_exprs body)

(* Whether a body reads a variable of the module being lowered (declared after the classes). *)
let reads_module_var (body : stmt list) =
  let mine (v : var) = v.vglobal = Some !cur_mod in
  let rec e (x : expr) = (match x.e with Local v -> mine v | _ -> false) || List.exists e (Hir.children x) in
  (* or assigns one (`global x`) *)
  let writes = ref false in
  List.iter (Hir.iter_stmt (fun (s : stmt) ->
      match s.s with
      | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) when mine v -> writes := true
      | Unpack (vs, _) when List.exists mine vs -> writes := true
      | With (_, Some v, _, _, _) when mine v -> writes := true
      | _ -> ())) body;
  !writes || List.exists e (Hir.block_exprs body)

(* The Protocols of [m]'s own that constrain the template [f] is: C++ knows one's concept only
   after its definition, so [f]'s prototype follows it. *)
let constraints (m : string) (f : func) =
  List.filter_map (fun (t : Syntax.Ast.type_param) ->
      match Hashtbl.find_opt protocol_tvars t.tname with
      | Some p when p.cmod = m -> Some p
      | _ -> None) f.fast.type_params

let rec funcs_called (body : stmt list) =
  let rec e (x : expr) =
    (match x.e with
     | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) -> [ f ]
     | Closure c -> funcs_called c.body
     | _ -> [])
    @ List.concat_map e (Hir.children x) in
  List.concat_map e (Hir.block_exprs body)

(* A class whose methods name a class or a generator defined after it, call a function that a
   Protocol defined after it constrains, or read a module variable: they are defined out of line,
   after the last class. *)
let names_later (ordered : item list) (classes : cls list) (c : cls) (methods : meth list) =
  let index name = let rec go i = function
      | [] -> max_int
      | x :: rest -> (match x with IClass c when c.cname = name -> i | IFunc f when f.name = name -> i | _ -> go (i + 1) rest) in
    go 0 ordered in
  let i = index c.cname in
  List.exists (fun me ->
      List.exists (fun (d : cls) -> d != c && List.memq d classes && index d.cname > i) (named_in_body me.mbody)
      || List.exists (fun g -> index g > i) (gens_in_body me.mbody)
      || List.exists (fun f -> List.exists (fun (p : cls) -> List.memq p classes && index p.cname > i) (constraints c.cmod f)) (funcs_called me.mbody)
      || reads_module_var me.mbody) methods

let out_of_line ordered classes (c : cls) = names_later ordered classes c c.methods

(* The type arguments that a body calls the function [f] with. *)
let rec own_types (f : func) (body : stmt list) =
  let rec e (x : expr) =
    (match x.e with
     | Call (Generic (g, tys), _, _) | GenericRef (g, tys) when g.name = f.name && g.fmod = f.fmod -> [ tys ]
     | Closure c -> own_types f c.body
     | _ -> [])
    @ List.concat_map e (Hir.children x) in
  List.concat_map e (Hir.block_exprs body)

(* The functions of the module called before their definition: they need prototypes. *)
let used_early (m : module_) =
  let defined = Hashtbl.create 16 in
  let used_early = Hashtbl.create 16 in
  let rec calls_in ?(closures_only = false) (body : stmt list) =
    let rec e (x : expr) =
      (match x.e with
       | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) when f.extern = None && f.fmod = m.mod_name && not closures_only -> [ f ]
       | Closure c -> calls_in c.body   (* its struct comes before the function it is in *)
       | _ -> [])
      @ List.concat_map e (Hir.children x)
    in
    List.concat_map e (Hir.block_exprs body)
  in
  List.iter (function
      | IFunc f ->
        List.iter (fun (g : func) -> if not (Hashtbl.mem defined g.name) && g.name <> f.name then Hashtbl.replace used_early g.name g) (calls_in f.body);
        (* (one checked once for each type, whose body for one calls the one for a type after it: C++ takes no specialisation after the call) *)
        let rec later = function
          | [] -> false
          | (_, (one : func)) :: rest -> List.exists (fun tys -> List.exists (fun (ts, _) -> List.map cty ts = List.map cty tys) rest) (own_types f one.body) || later rest in
        if later f.mono then Hashtbl.replace used_early f.name f;
        (* (a template's own inner function that calls it: its struct is a template too, before the function) *)
        if f.fast.type_params <> [] && List.memq f (calls_in ~closures_only:true f.body) then Hashtbl.replace used_early f.name f;
        Hashtbl.replace defined f.name ()
      | IClass c ->
        List.iter (fun me -> List.iter (fun (g : func) -> if not (Hashtbl.mem defined g.name) then Hashtbl.replace used_early g.name g) (calls_in me.mbody)) c.methods
      | IConst _ | IEnum _ -> ()) m.items;
  used_early

(* The classes named before their definition (by pointer fields, prototypes and out-of-line
   methods): they need forward declarations. [m]'s items are in C++ order. *)
let forward_classes (m : module_) used_early =
  let seen = Hashtbl.create 16 and forward = ref [] in
  let note_ty t = List.iter (fun (c : cls) -> if not (Hashtbl.mem seen c.cname) && not (List.memq c !forward) then forward := !forward @ [ c ]) (classes_in_ty [] t) in
  let note_sig (g : func) = List.iter (fun p -> note_ty p.pty) g.fsig.params; note_ty g.fsig.ret in
  Hashtbl.iter (fun _ (g : func) -> note_sig g; List.iter (fun (_, one) -> note_sig one) g.mono) used_early;
  List.iter (function
      | IClass c ->
        Hashtbl.replace seen c.cname ();   (* named in its own body: declared by `struct C {` *)
        List.iter (fun f -> note_ty f.fty) c.fields;
        List.iter (fun me -> List.iter (fun p -> note_ty p.pty) me.msig.params; note_ty me.msig.ret) c.methods;
        (* (the structs of the inner functions of its methods come right before it) *)
        List.iter (fun ((f : func), (o : cls)) ->
            if o == c then begin
              List.iter (fun p -> note_ty p.pty) f.fsig.params;
              note_ty f.fsig.ret;
              List.iter (fun (v : var) -> note_ty v.vty) f.captures
            end) m.method_closures
      | IFunc f -> List.iter (fun p -> note_ty p.pty) f.fsig.params; note_ty f.fsig.ret
      | IConst _ | IEnum _ -> ()) m.items;
  List.filter (fun c -> List.exists (function IClass c' -> c' == c | _ -> false) m.items) !forward

let plan (m : module_) : plan =
  let classes = List.filter_map (function IClass c -> Some c | _ -> None) m.items in
  (* the order and the C++ names are restrictions too (Restrictions.program) *)
  let ordered = match Semantic.Cpp_shape.order_items m.items with
    | Ok o -> o
    | Error (`Generator f) -> internal "generators that make each other (%s) (Restrictions rejects them)" f.name
    | Error (`Class c) -> internal "value classes that contain each other (%s) (Restrictions rejects them)" c.cname in
  (match Semantic.Cpp_shape.cpp_name_clash ordered with
   | Some (n, _) -> internal "two definitions have the C++ name %s (Restrictions rejects them)" n
   | None -> ());
  let m = { m with items = ordered } in
  let used_early = used_early m in
  let forward = forward_classes m used_early in
  { ordered; out_of_line = out_of_line ordered classes;
    gens_in_body; used_early; forward }
