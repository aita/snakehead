(* SPDX-License-Identifier: MIT *)
(* The classes that an Any may be of, at a place of dynamic code that calls a method or reads an attribute by its name
   (docs/design/dynamic-speed.md, 4): where few classes of the program have the name, the place asks for each, with a
   constant that the C++ compiler knows, and calls the method or reads the field itself; any other value goes the general way. What is taken here is what
   the runtime's own look-up would find (dynamic.cpp, make_answer), so a wrong guess costs a comparison and never a result. *)
open Hir
open Cnames
module C = Cppgen.Cpp

(* The program, the module being lowered, and the class attributes (a class's name, the attribute's). Lifetime: a build *)
let program : module_ list ref = ref []
let here = ref ""
let attrs : (string * string * string, unit) Hashtbl.t = Hashtbl.create 16

let start ~(vars_of : module_ -> var list) (p : program) =
  program := p.modules;
  Hashtbl.reset attrs;
  if Hashtbl.length Semantic.Types.dynamic_mods > 0 then
    List.iter (fun (m : module_) ->
        List.iter (fun (v : var) -> match Syntax.Made.parts v.vname with
            | Some (kind, [ c; n ]) when kind = Syntax.Made.class_attr -> Hashtbl.replace attrs (m.mod_name, c, n) ()
            | _ -> ()) (vars_of m)) p.modules

(* Where more families of classes than this have the name, the place asks for none *)
let most = 3

let rec above (c : cls) = match c.base with Some b -> b :: above b | None -> []
let rec below (c : cls) = List.concat_map (fun (d : cls) -> d :: below d) c.subclasses

let own_field (c : cls) name = List.find_opt (fun (f : field) -> f.fname = name) c.fields
let own_method (c : cls) name = List.find_opt (fun (me : meth) -> me.mname = name) c.methods
let own_attr (c : cls) name = Hashtbl.mem attrs (c.cmod, c.cname, name) || List.exists (fun (x : const) -> x.kname = name) c.classvars
(* (a standard module's private one that CPython's class has not is found by no name of the program's: Syntax.Own_member) *)
let has (c : cls) name =
  (own_field c name <> None || own_method c name <> None || own_attr c name) && not (!Syntax.Own_member.is_ours c.cmod c.cname name)

(* The classes of the program that are the first of their line to have the name: what is asked is whether a value's class is one of
   them or below it. Those this module's C++ may name; None: more have it than are asked for *)
let families name =
  let all = List.concat_map (fun (m : module_) -> List.filter_map (function IClass c -> Some (m, c) | _ -> None) m.items) !program in
  let first = List.filter (fun (_, c) -> has c name && not (List.exists (fun b -> has b name) (above c))) all in
  if List.length first > most then None
  else
    match List.find_opt (fun (m : module_) -> m.mod_name = !here) !program with
    | None -> None
    | Some mine ->
      Some (List.filter_map (fun ((m : module_), (c : cls)) ->
          let ordinary (c : cls) = Dyn_conv.reached c && not c.value && not (value_boxes c) && c.targs = [] && c.ckind = CKPlain in
          if (m == mine || (List.mem m.mod_name mine.imports && not (Syntax.Ast_walk.is_private c.cname))) && List.for_all ordinary (c :: below c)
          then Some c else None) first)

(* a method that takes its arguments as they come, all Anys, by position *)
let plain nargs (me : meth) =
  me.mhost = None && me.mmono = [] && me.mast.decorators = [] && me.mast.type_params = [] && shown_own me.mname = me.mname
  && not (Semantic.Decl.is_bridge me) && List.length me.msig.params = nargs
  && List.for_all2 (fun (p : param) l -> p.pty = TAny && (p.pkind = Positional || p.pkind = PosOnly) && Dyn_conv.lent_text l TAny "x" = Some "x")
    me.msig.params (Semantic.Given.meth_lents me)

(* a value read twice with nothing of the program's between *)
let rec settled (o : C.expr) = match o with
  | C.Id s -> not (String.contains s '(')
  | C.Arrow (b, _) -> settled b
  | _ -> false

let asks (o : C.expr) = Hashtbl.length Semantic.Types.dynamic_mods > 0 && not (Syntax.Threads.atomic_fields ()) && settled o

(* [x] boxed, as a tree: a temporary in it may be given another name later (Temps) *)
let boxed ?field (t : ty) (x : C.expr) =
  match t with
  | TNone -> Some (C.Bin (",", x, C.Id "snakehead::Any()"))
  | _ -> Option.bind (Dyn_conv.box_text ?field t "\001") (fun text ->
      (* f(g(x)), each of one argument *)
      let at = String.index text '\001' in
      let depth = String.length text - at - 1 in
      if String.sub text (at + 1) depth <> String.make depth ')' then None
      else
        let rec wrap x text depth =
          if depth = 0 then if text = "" then Some x else None
          else
            let text = String.sub text 0 (String.length text - 1) in   (* (its "(") *)
            if depth = 1 then Some (C.Call (C.Id text, [ x ]))
            else
              let start = String.rindex text '(' + 1 in
              wrap (C.Call (C.Id (String.sub text start (String.length text - start)), [ x ])) (String.sub text 0 start) (depth - 1) in
        wrap x (String.sub text 0 at) depth)

let as_class (c : cls) (o : C.expr) = C.Call (C.Id (Printf.sprintf "snakehead::dyn::as_a<%s>" (cls_cpp c)), [ o ])

(* what [does] gives for each family, asked for in turn, those of one class first; [general] for any other value *)
let choose ~plainly (o : C.expr) name (general : C.expr) (does : cls -> C.expr option) =
  match if asks o then families name else None with
  | None -> general
  | Some cs ->
    let alone, more = List.partition (fun (c : cls) -> c.subclasses = []) cs in
    List.fold_right (fun (c : cls) rest -> match does c with
        | None -> rest
        | Some x ->
          let test = (if c.subclasses = [] then "is_exactly" else "is_a") ^ (if plainly then "_plainly" else "") in
          C.Cond (C.Call (C.Id (Printf.sprintf "snakehead::dyn::%s<%s>" test (cls_cpp c)), [ o ]), x, rest)) (alone @ more) general

(* o.name(args): [general] is the call by name *)
let call (o : C.expr) name (args : C.expr list) (general : C.expr) =
  if String.starts_with ~prefix:"__" name then general
  else choose ~plainly:true o name general (fun c ->
      match own_method c name with
      (* (typed code's class, of whose subclasses' objects some keep attributes set later: [plainly] does not see those) *)
      | Some _ when not (List.exists Dyn_conv.carries_extras (c :: above c)) && List.exists Dyn_conv.carries_extras (below c) -> None
      | Some me when plain (List.length args) me && own_field c name = None && not (own_attr c name)
                     && List.for_all (fun (d : cls) -> match own_method d name with
                         | None -> not (has d name)
                         | Some below -> me.mvirtual && plain (List.length args) below && equal_ty below.msig.ret me.msig.ret && own_field d name = None && not (own_attr d name)) (below c) ->
        let run = C.Call (C.Arrow (as_class c o, Semantic.Names.cpp name), args) in
        boxed me.msig.ret (if Semantic.Field_ranges.gives (Method me) <> None then C.Call (C.Id "snakehead::Int", [ run ]) else run)
      | _ -> None)

(* a field that is always there, and that no class below has another meaning for *)
let field_of (c : cls) name =
  match own_field c name with
  | Some f when own_method c name = None && not (own_attr c name) && not (List.exists (fun d -> has d name) (below c)) ->
    (match bit_field c name with Some (g, _) when not (is_defaultable g name) -> None | _ -> Some f)
  | _ -> None

let member (c : cls) (o : C.expr) (f : field) = C.Arrow (as_class c o, Semantic.Names.cpp f.fname)

(* o.name *)
let read (o : C.expr) name (general : C.expr) =
  choose ~plainly:false o name general (fun c ->
      Option.bind (field_of c name) (fun (f : field) ->
          let at = member c o f in
          boxed ~field:true f.fty (if Semantic.Field_ranges.is_machine c f then C.Call (C.Id "snakehead::Int", [ at ]) else at)))

(* o.name = v, of a field that takes any value *)
let store (o : C.expr) name (v : C.expr) (general : C.expr) =
  choose ~plainly:false o name general (fun c ->
      match field_of c name with
      | Some { fty = TAny; _ } as f when not c.frozen && not (List.exists (fun (d : cls) -> d.frozen) (below c)) ->
        Some (C.Call (C.Id "static_cast<void>",
                      [ C.Bin ("=", member c o (Option.get f), C.Call (C.Id "snakehead::stored<snakehead::Any>", [ as_class c o; v ])) ]))
      | _ -> None)
