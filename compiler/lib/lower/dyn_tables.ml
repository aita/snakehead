(* SPDX-License-Identifier: MIT *)
(* The classes of dynamic code on the C++ path (docs/design/microcontroller.md 9.8, stage 3):
   one snakehead::dyn::ClassTable for each class of a dynamic module, filed when the program
   starts (register_class), through which the runtime's getattr, setattr, method calls and the
   operators' dunder methods reach an object of it by name, as the VM reaches its image's classes
   (runtime/src/dynamic.cpp).

   - fields: its own fields, each read boxed and written from an Any converted to its type;
   - methods: its own methods, each called with its arguments bound to its parameters by the
     runtime (an omitted one missing(): its default here), converted to their types, and its
     result boxed;
   - class attributes (class C: x = 1): the module variables _dyncls_C__x (Semantic.Dynamic);
   - extras: on the root of a chain of plain classes, the member dyn_attrs_ where an object keeps
     the attributes set after __init__ (`p.y = 5`), as the VM's "<attrs>" field.

   What dynamic code does not pass yet (a parameter of a class type, *args, a generator's
   result) is a function that raises the runtime's "does not run on the C++ path yet". *)

open Hir
open Cnames

(* The member holding the attributes set after __init__. *)
let extras_member = "dyn_attrs_"

(* Whether [c] is a class of a dynamic module. *)
let dynamic (c : cls) = Hashtbl.mem Semantic.Types.dynamic_mods c.cmod && not c.cbuiltin && c.chost = None && not c.value

(* Whether objects of [c] keep the attributes set after __init__ in [c]'s own dyn_attrs_: the root
   of a chain of plain classes (no dataclass, no exception), as Vmgen.carries_attrs. *)
let carries_extras (c : cls) = dynamic c && c.base = None && not c.dataclass && c.tparams = []

(* [c] (an expression of C++ type [ty]) as an Any, or None for a type dynamic code does not box
   here yet *)
let rec box_text ?(field = false) (t : ty) (c : string) =
  match t with
  | TAny -> Some c
  | TInt | TFloat | TBool | TStr | TList _ | TDict _ | TTuple _ -> Some ("snakehead::box(" ^ c ^ ")")
  (* a field of an object type is a snakehead::member *)
  | (TClass k | TOptional (TClass k)) when not k.value && not field -> Some ("snakehead::box(" ^ c ^ ")")
  | TLiteral (b, _) -> box_text ~field b c
  | _ -> None

(* An Any [v] as a [t] (Hir.DynTo's conversions), or None *)
let to_text (t : ty) (v : string) =
  let f n = Some (Printf.sprintf "snakehead::dyn::%s(%s)" n v) in
  match t with
  | TAny -> Some v
  | TInt -> f "to_int"
  | TFloat -> f "to_float"
  | TBool -> f "to_bool"
  | TStr -> f "to_str"
  | TList TAny -> f "to_list"
  | TList TInt -> f "to_list_int"
  | TList TFloat -> f "to_list_float"
  | TList TBool -> f "to_list_bool"
  | TList TStr -> f "to_list_str"
  | TDict (TStr, TAny) -> f "to_dict"
  | _ -> None

let not_yet what =
  Printf.sprintf "snakehead::dyn::not_supported(%s)" (c_string what)

let field_entry ~cn ~(self_of : string) (name : string) (t : ty) (read : string) =
  let get = match box_text ~field:true t read with
    | Some b -> Printf.sprintf "[](snakehead::Object* %s) -> snakehead::Any { return %s; }" self_of b
    | None -> Printf.sprintf "[](snakehead::Object*) -> snakehead::Any { %s; }" (not_yet (Printf.sprintf "reading the attribute '%s' of a '%s'" name cn)) in
  let set = match to_text t "v" with
    | Some x -> Printf.sprintf "[](snakehead::Object* %s, const snakehead::Any& v) { %s = %s; }" self_of read x
    | None -> "nullptr" in
  Printf.sprintf "    {%s, %s, %s}," (c_string name) get set

(* Whether a method is a plain instance method (no @staticmethod, @classmethod, @property): the
   others are listed, and calling them stops as not run yet *)
let plain_method (me : meth) = me.mast.decorators = []

(* A class's table; [default_of] a parameter's default as C++ (Decls.default_text's) *)
let class_decls ~(cpp_name : meth -> string) ~(default_of : param -> string option) (mod_vars : var list) (c : cls) =
  if not (dynamic c) then []
  else begin
    let cn = cls_cpp c in
    let id = Semantic.Names.cpp c.cname in
    let pre = "snk_dyn_" ^ id in
    let cast = Printf.sprintf "static_cast<%s*>(o)" cn in
    let fields = List.map (fun (f : field) ->
        field_entry ~cn:c.cname ~self_of:"o" f.fname f.fty (cast ^ "->" ^ Semantic.Names.cpp f.fname)) c.fields in
    let prefix = "_dyncls_" ^ c.cname ^ "__" in
    let attrs = List.filter_map (fun (v : var) ->
        if String.starts_with ~prefix v.vname && String.length v.vname > String.length prefix then
          let name = String.sub v.vname (String.length prefix) (String.length v.vname - String.length prefix) in
          (* the object is not read: the lambdas name no parameter *)
          let e = field_entry ~cn:c.cname ~self_of:"" name v.vty (Lexpr.var_id v) in
          Some e
        else None) mod_vars in
    let methods = List.filter (fun (me : meth) -> me.mhost = None && me.mmono = [] && me.mname <> "__init__") c.methods in
    (* each method's parameters, by the method's index *)
    let params_name i = Printf.sprintf "%s_params%d_" pre i in
    let param_tables = List.concat (List.mapi (fun i (me : meth) ->
        match me.msig.params with
        | [] -> []
        | ps ->
          [ Printf.sprintf "inline const snakehead::dyn::Param %s[] = {%s};" (params_name i)
              (String.concat ", " (List.map (fun (p : param) ->
                   Printf.sprintf "{%s, %d, %b}" (c_string p.pname)
                     (match p.pkind with PosOnly -> 1 | KwOnly -> 2 | _ -> 0) (p.pdefault <> None)) ps)) ]) methods) in
    let method_entry i (me : meth) =
      let ps = me.msig.params in
      let args = List.mapi (fun i (p : param) ->
          let a = Printf.sprintf "a[%d]" i in
          if p.pkind = VarArgs then None
          else match to_text p.pty a with
            | None -> None
            | Some x ->
              match p.pdefault with
              | None -> Some x
              | Some _ ->
                match default_of p with
                | Some d -> Some (Printf.sprintf "(snakehead::dyn::missing(%s) ? %s(%s) : %s)" a (cty p.pty) d x)
                | None -> None) ps in
      let call = Printf.sprintf "%s->%s(%s)" cast (cpp_name me) (String.concat ", " (List.filter_map Fun.id args)) in
      let body =
        if List.mem None args || not (plain_method me) then None
        else if me.msig.ret = TNone then Some (call ^ "; return snakehead::Any();")
        else Option.map (fun b -> "return " ^ b ^ ";") (box_text me.msig.ret call) in
      let fn = match body with
        | Some b -> Printf.sprintf "[](snakehead::Object* o, [[maybe_unused]] const snakehead::Any* a) -> snakehead::Any { %s }" b
        | None -> "nullptr" in
      Printf.sprintf "    {%s, %s, %d, %s}," (c_string me.mname)
        (if ps = [] then "nullptr" else params_name i) (List.length ps) fn in
    let array name ty entries =
      if entries = [] then ([], "nullptr")
      else ([ Printf.sprintf "inline const snakehead::dyn::%s %s_%s_[] = {" ty pre name ] @ entries @ [ "};" ], Printf.sprintf "%s_%s_" pre name) in
    let fdecl, fref = array "fields" "Field" fields in
    let mdecl, mref = array "methods" "Method" (List.mapi method_entry methods) in
    let adecl, aref = array "attrs" "Field" attrs in
    let extras = if carries_extras c then Printf.sprintf "[](snakehead::Object* o) -> snakehead::Any* { return &%s->%s; }" cast extras_member else "nullptr" in
    let lines =
      [ Printf.sprintf "// the names of class %s for dynamic code (snakehead::dyn::ClassTable)" c.cname ]
      @ fdecl @ param_tables @ mdecl @ adecl
      @ [ Printf.sprintf "inline const snakehead::dyn::ClassTable %s_{&%s::descriptor, %s, %d, %s, %d, %s, %d, %s};"
            pre cn fref (List.length fields) mref (List.length methods) aref (List.length attrs) extras;
          Printf.sprintf "inline const bool %s_registered_ = snakehead::dyn::register_class(&%s_);" pre pre ] in
    [ String.concat "\n" lines ]
  end
