(* The order of a module's definitions in C++ (specification 7.5), which needs a class complete
   before its fields, bases and value uses: Enums and constants first, then classes (a base or a
   value field before its user), then generators (one before a generator that makes it), then
   functions. Methods using a later class or generator move out of line; functions called before
   their definition get prototypes, and classes named before theirs forward declarations. *)

open Hir
open Cnames
open Genregions

let rec classes_in_ty acc = function
  | TClass c when not c.cbuiltin -> generic_of c :: List.fold_left classes_in_ty acc c.targs
  | TList t | TOptional t | TIter t | TSet t -> classes_in_ty acc t
  | TTuple ts | TUnion ts -> List.fold_left classes_in_ty acc ts
  | TDict (k, v) -> classes_in_ty (classes_in_ty acc k) v
  | TFunc (ps, r) -> List.fold_left classes_in_ty acc (r :: ps)
  | _ -> acc

type plan = {
  ordered : item list;  (** the module's items in C++ order *)
  out_of_line : cls -> bool;  (** a class whose methods are defined after the last class *)
  gens_in_body : stmt list -> string list;  (** the generators a body makes *)
  used_early : (string, func) Hashtbl.t;  (** functions called before their definition: prototypes *)
  forward : cls list;  (** classes named before their definition: forward declarations *)
}

(* Generators in an order where one making another comes after it (its struct must be complete
   there); one making itself (recursion) needs nothing. *)
let order_generators (gens : func list) =
  let rec made_in_expr (x : expr) =
    (match direct_gen x with Some (g, _) -> [ g ] | None -> [])
    @ List.concat_map made_in_expr (Hir.children x) in
  let made_in (body : stmt list) = List.concat_map made_in_expr (Hir.block_exprs body) in
  let gen_order = ref [] and gen_visiting = ref [] in
  let rec place_gen (f : func) =
    if not (List.memq f !gen_order) then begin
      if List.memq f !gen_visiting then
        Syntax.Diag.error f.floc_ "generators that make each other (%s and another) are not supported yet" f.name;
      gen_visiting := f :: !gen_visiting;
      List.iter (fun (g : func) -> if g != f && List.memq g gens then place_gen g) (made_in f.body);
      gen_visiting := List.filter (fun g -> g != f) !gen_visiting;
      gen_order := !gen_order @ [ f ]
    end in
  List.iter place_gen gens;
  !gen_order

(* Classes in an order where a base or a value field's class comes before its user. *)
let order_classes (classes : cls list) =
  let in_module (d : cls) = List.memq d classes in
  let needs (c : cls) =
    (match c.base with Some b when in_module b -> [ b ] | _ -> [])
    @ List.concat_map (fun f -> List.filter (fun (d : cls) -> d.value && in_module d) (classes_in_ty [] f.fty)) c.fields
  in
  let sorted = ref [] and visiting = ref [] in
  let rec place (c : cls) =
    if not (List.memq c !sorted) then begin
      if List.memq c !visiting then Syntax.Diag.error c.cloc "value classes that contain each other are not supported";
      visiting := c :: !visiting;
      List.iter place (needs c);
      sorted := !sorted @ [ c ]
    end
  in
  List.iter place classes;
  !sorted

(* The classes and generators a method body names (a comprehension's statements are blocks of
   the statement holding it; a closure's body is its own). *)
let rec named_in_expr acc (x : expr) =
  let acc = classes_in_ty acc x.ty in
  let acc = match x.e with
    | Call (Ctor c, _, _) -> c :: acc
    | Call ((Method mm | GenericMethod (mm, _)), _, _) | BoundMethod (_, mm) -> mm.mcls :: acc
    | Field (_, c, _) -> c :: acc
    | Closure fn -> named_in_body fn.body @ acc
    | _ -> acc in
  List.fold_left named_in_expr acc (Hir.children x)

and named_in_body (body : stmt list) = List.concat_map (named_in_expr []) (Hir.block_exprs body)

(* The generators a body makes (a generator method's body makes its generator). *)
let gens_in_body (body : stmt list) =
  let rec gens_in_expr (x : expr) =
    (match x.e with Call (Func g, _, _) when g.generator <> None -> [ g.name ] | _ -> [])
    @ List.concat_map gens_in_expr (Hir.children x) in
  List.concat_map gens_in_expr (Hir.block_exprs body)

(* A class whose methods name a class or a generator defined after it: they are defined out of
   line, after the last class. *)
let out_of_line (ordered : item list) (classes : cls list) (c : cls) =
  let index name = let rec go i = function
      | [] -> max_int
      | x :: rest -> (match x with IClass c when c.cname = name -> i | IFunc f when f.name = name -> i | _ -> go (i + 1) rest) in
    go 0 ordered in
  let i = index c.cname in
  List.exists (fun me ->
      List.exists (fun (d : cls) -> d != c && List.memq d classes && index d.cname > i) (named_in_body me.mbody)
      || List.exists (fun g -> index g > i) (gens_in_body me.mbody)) c.methods

(* The functions of the module called before their definition: they need prototypes. *)
let used_early (m : module_) =
  let defined = Hashtbl.create 16 in
  let used_early = Hashtbl.create 16 in
  let rec calls_in (body : stmt list) =
    let rec e (x : expr) =
      (match x.e with
       | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) when f.extern = None && f.fmod = m.mod_name -> [ f ]
       | Closure c -> calls_in c.body   (* its struct comes before the function it is in *)
       | _ -> [])
      @ List.concat_map e (Hir.children x)
    in
    List.concat_map e (Hir.block_exprs body)
  in
  List.iter (function
      | IFunc f ->
        List.iter (fun (g : func) -> if not (Hashtbl.mem defined g.name) && g.name <> f.name then Hashtbl.replace used_early g.name g) (calls_in f.body);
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
  Hashtbl.iter (fun _ (g : func) -> List.iter (fun p -> note_ty p.pty) g.fsig.params; note_ty g.fsig.ret) used_early;
  List.iter (function
      | IClass c ->
        Hashtbl.replace seen c.cname ();   (* named in its own body: declared by `struct C {` *)
        List.iter (fun f -> note_ty f.fty) c.fields;
        List.iter (fun me -> List.iter (fun p -> note_ty p.pty) me.msig.params; note_ty me.msig.ret) c.methods
      | IFunc f -> List.iter (fun p -> note_ty p.pty) f.fsig.params; note_ty f.fsig.ret
      | IConst _ | IEnum _ -> ()) m.items;
  List.filter (fun c -> List.exists (function IClass c' -> c' == c | _ -> false) m.items) !forward

(* C++ names must be distinct (_Foo and Foo_ both become Foo_). *)
let check_cpp_names (m : module_) =
  let cpp_names = List.map (function
      | IConst k -> Semantic.Names.cpp k.kname
      | IClass c -> cls_name c
      | IFunc f -> func_cpp f
      | IEnum en -> enum_cpp en) m.items in
  List.iter (fun n ->
      if List.length (List.filter (( = ) n) cpp_names) > 1 then
        Syntax.Diag.error Syntax.Ast.no_loc "two definitions have the C++ name %s: rename one" n) cpp_names

let plan (m : module_) : plan =
  let enums = List.filter (function IEnum _ -> true | _ -> false) m.items in
  let consts = List.filter (function IConst _ -> true | _ -> false) m.items in
  let classes = List.filter_map (function IClass c -> Some c | _ -> None) m.items in
  let gens = List.filter_map (function IFunc f when f.generator <> None -> Some f | _ -> None) m.items in
  let funcs = List.filter (function IFunc f -> f.generator = None | _ -> false) m.items in
  let gens = List.map (fun f -> IFunc f) (order_generators gens) in
  let ordered = enums @ consts @ List.map (fun c -> IClass c) (order_classes classes) @ gens @ funcs in
  let m = { m with items = ordered } in
  let used_early = used_early m in
  let forward = forward_classes m used_early in
  check_cpp_names m;
  { ordered; out_of_line = out_of_line ordered classes; gens_in_body; used_early; forward }
