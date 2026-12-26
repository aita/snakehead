(* SPDX-License-Identifier: MIT *)
(* A Protocol's C++ (COMPILER.md, "Structural types"):

   - the Protocol itself, an abstract struct: a pure virtual function per method, and a
     reference per attribute, bound to the object's own field;
   - its wrapper P_of<T>, a heap object holding a T that conforms, whose functions call the
     object's (type erasure): what a value stored as a P is;
   - a concept P_protocol, the members a class needs, which constrains the template a function
     with a P parameter becomes (static dispatch: the class's own functions, no wrapper). *)

open Hir
open Cnames
open Comments
module C = Cppgen.Cpp

let concept_name (p : cls) = Semantic.Names.join (Semantic.Names.cpp p.cname) "protocol"

let fname f = Semantic.Names.cpp f.fname

let ret_text t = if t = TNone then "void" else cty t

(* The function giving attribute [f] of a Protocol [p] with its set bit (item 6, Lexpr.field_cpp
   names it too), unqualified. *)
let attr_fn (p : cls) f = Semantic.Names.join (Semantic.Names.cpp p.cname) (fname f ^ "_")

(* The function that reads a property of a Protocol of any T that conforms: T's own property, or its field (Lexpr calls it) *)
let property_fn (p : cls) (m : meth) = Semantic.Names.join (Semantic.Names.cpp p.cname) (Semantic.Names.cpp m.mname ^ "_")

(* ... that calls a method whose parameters or result a class has in wider or narrower types (Hir.converted): what is a union on
   both sides may be another there, and anything else converts by itself *)
let is_union t = match base_ty t with TUnion _ -> true | _ -> false
let converting_fn (p : cls) (me : meth) =
  let n = Semantic.Names.cpp me.mname in
  let name (q : param) = Semantic.Names.cpp q.pname in
  let args = List.map (fun (q : param) -> if is_union q.pty then Printf.sprintf "snakehead::wider(%s)" (name q) else name q) me.msig.params in
  let call = Printf.sprintf "o->%s(%s)" n (String.concat ", " args) in
  let call = if is_union me.msig.ret then Printf.sprintf "snakehead::wider(%s)" call else call in
  Printf.sprintf "// %s.%s of a T that conforms, whose method may take more or give less\ntemplate <class T>\ninline %s %s(const T& o%s)\n{\n    %s%s;\n}"
    p.cname me.mname (ret_text me.msig.ret) (property_fn p me)
    (String.concat "" (List.map (fun (q : param) -> ", " ^ param_ty q.pty ^ " " ^ name q) me.msig.params))
    (if me.msig.ret = TNone then "" else "return ") call

let params_text (me : meth) = List.map (fun (q : param) -> param_ty q.pty ^ " " ^ Semantic.Names.cpp q.pname) me.msig.params

let lower_protocol src (p : cls) : C.decl list =
  let name = Semantic.Names.type_cpp p.cname in
  (* the C++ name of Types.wrapper_of's class P_of (of a private _P: P_of_, not P__of) *)
  let wrapper = Semantic.Names.type_cpp (Semantic.Types.wrapper_name p) in
  let comment = header_comment src ~decorators:[] p.cloc @ doc_comment p.doc in
  (* an attribute a bound class may leave unset (item 6, Hir.proto_checked): the wrapped
     object's set bit beside the reference, which a read tests (snakehead::proto_get) *)
  let checked = List.filter (fun f -> proto_checked_attr p f.fname) p.fields in
  let refs = List.map (fun f -> C.MField (field_ty f.fty ^ "&", fname f, C.NoInit)) p.fields
             @ List.map (fun f -> C.MField ("snakehead::SetBit", Semantic.Names.join (fname f) "set_", C.NoInit)) checked in
  let bit_fns = List.concat_map (fun f ->
      [ C.MBlank; C.MText (Printf.sprintf "snakehead::SetBit %s() const { return %s; }" (Semantic.Names.join (fname f) "set_bit_") (Semantic.Names.join (fname f) "set_")) ]) checked in
  let ctor =
    if p.fields = [] then []
    else
      [ C.MBlank;
        C.MFunc { comment = [ "(the attributes: references to the object's own fields" ^ (if checked = [] then ")" else ", and the set bits of those it may not have set)") ];
                  ret = ""; name;
                  params = List.map (fun f -> field_ty f.fty ^ "& " ^ fname f) p.fields
                           @ List.map (fun f -> "snakehead::SetBit " ^ Semantic.Names.join (fname f) "set") checked; qual = "";
                  inits = List.map (fun f -> (fname f, C.Id (fname f))) p.fields
                          @ List.map (fun f -> (Semantic.Names.join (fname f) "set_", C.Id (Semantic.Names.join (fname f) "set"))) checked; body = []; fields = []; fsrc = None;
                  prefix = (if List.length p.fields + List.length checked = 1 then "explicit " else "") } ]
      @ bit_fns in
  let virtuals = List.concat_map (fun (me : meth) ->
      [ C.MBlank ]
      @ List.map (fun l -> C.MText ("// " ^ l)) (header_comment src ~decorators:[] me.mloc)
      @ [ C.MText (Printf.sprintf "virtual %s %s(%s) = 0;" (ret_text me.msig.ret) (Semantic.Names.cpp me.mname) (String.concat ", " (params_text me))) ])
      p.methods in
  let object_ = [ C.MBlank; C.MText "virtual snakehead::Object* snk_object_() const = 0;   // the object it was made from";
                  C.MText "virtual int snk_equal_(snakehead::Object* other, bool right) const = 0;   // (snakehead::object_equal)" ] in
  let iface = C.DStruct (comment, name, Some "snakehead::Object", refs @ ctor @ virtuals @ object_, None) in
  (* the wrapper *)
  let forward (me : meth) =
    let call = if is_property me then C.Call (C.Id (property_fn p me), [ C.Id "obj" ])
      else if converted me then C.Call (C.Id (property_fn p me), C.Id "obj" :: List.map (fun (q : param) -> C.Id (Semantic.Names.cpp q.pname)) me.msig.params) else
      C.Call (C.Arrow (C.Id "obj", Semantic.Names.cpp me.mname), List.map (fun (q : param) -> C.Id (Semantic.Names.cpp q.pname)) me.msig.params) in
    C.MFunc { comment = []; ret = ret_text me.msig.ret; name = Semantic.Names.cpp me.mname; params = params_text me; qual = " override"; inits = [];
              body = [ C.s (if me.msig.ret = TNone then C.ExprS call else C.Return (Some call)) ]; fields = []; fsrc = None; prefix = "" } in
  let base_init =
    if p.fields = [] then []
    else [ (name, C.Id (String.concat ", " (List.map (fun f -> "obj->" ^ fname f) p.fields
                                           @ List.map (fun f -> Printf.sprintf "%s(obj).set" (attr_fn p f)) checked))) ] in
  (* the attribute with its set bit, of any T that conforms: the class's own bit where it has one
     for the field, the wrapped object's for an erased value, none otherwise *)
  let attr_fns = List.concat_map (fun f ->
      let n = fname f in
      let bit = Semantic.Names.join n "set_bit_" in
      (* a line each: the source map counts the lines of the C++ it writes *)
      let text = Printf.sprintf
                 "// %s.%s of a T that conforms, with its set bit where T's object may not have set it (item 6)\ntemplate <class T>\ninline auto %s(T o)\n{\n    using F = std::remove_reference_t<decltype(o->%s)>;\n    if constexpr (requires { o->%s(); })\n        return snakehead::ProtoField<F>{&o->%s, o->%s()};\n    else\n        return snakehead::ProtoField<F>{&o->%s, snakehead::SetBit{}};\n}"
                 p.cname f.fname (attr_fn p f) n bit n bit n in
      List.map (fun l -> C.DText l) (String.split_on_char '
' text) @ [ C.DBlank ]) checked in
  let property_fns = List.concat_map (fun (me : meth) ->
      let n = Semantic.Names.cpp me.mname in
      let text = Printf.sprintf
                 "// %s.%s, a property, of a T that conforms: T's property, or its field\ntemplate <class T>\ninline %s %s(const T& o)\n{\n    if constexpr (requires { requires std::is_member_function_pointer_v<decltype(&std::remove_cvref_t<decltype(*o)>::%s)>; })\n        return o->%s();\n    else\n        return o->%s;\n}"
                 p.cname me.mname (ret_text me.msig.ret) (property_fn p me) n n n in
      List.map (fun l -> C.DText l) (String.split_on_char '\n' text) @ [ C.DBlank ]) (List.filter is_property p.methods)
    @ List.concat_map (fun me -> List.map (fun l -> C.DText l) (String.split_on_char '\n' (converting_fn p me)) @ [ C.DBlank ]) (List.filter converted p.methods) in
  if checked <> [] || List.exists is_property p.methods then need "type_traits";
  let wmembers =
    [ C.MText "static const snakehead::GcType gc_type;"; C.MText "static const snakehead::Descriptor descriptor;"; C.MField ("T", "obj", C.NoInit); C.MBlank;
      C.MFunc { comment = []; ret = ""; name = wrapper; params = [ "T obj" ]; qual = ""; inits = base_init @ [ ("obj", C.Id "obj") ];
                body = []; fields = []; fsrc = None; prefix = "explicit " } ]
    @ List.concat_map (fun me -> [ C.MBlank; forward me ]) p.methods
    @ [ C.MBlank; C.MText "snakehead::Object* snk_object_() const override { return snakehead::proto_object(obj); }";
        C.MText "int snk_equal_(snakehead::Object* other, bool right) const override { return snakehead::object_equal(static_cast<T>(obj), other, right); }" ]
    @ [ C.MBlank;
        C.MFunc { comment = []; ret = "void"; name = "trace_fields"; params = [ "snakehead::Tracer& t" ]; qual = " const"; inits = [];
                  body = [ C.s (C.ExprS (C.Call (C.Id "snakehead::trace", [ C.Id "t"; C.Id "this->obj" ]))) ]; fields = []; fsrc = None; prefix = "" } ] in
  let wrap = C.DStruct ([ Printf.sprintf "a T that conforms to %s, stored as a %s (type erasure): its functions call the object's" p.cname p.cname ],
                        "template <class T> " ^ wrapper ^ " final", Some name, wmembers, None) in
  let gc_type = C.DText (Printf.sprintf "template <class T> const snakehead::GcType %s<T>::gc_type{sizeof(%s<T>), &snakehead::trace_object<%s<T>>, nullptr, false, 0, &%s<T>::descriptor};"
                           wrapper wrapper wrapper wrapper) in
  let desc = C.DText (Printf.sprintf "template <class T> const snakehead::Descriptor %s<T>::descriptor{\"%s\", nullptr, &%s<T>::gc_type, nullptr, 0, snakehead::Kind::Class, 0, snakehead::object_offset_of<%s<T>>};"
                        wrapper p.cname wrapper wrapper) in
  (* the concept *)
  let k = ref 0 in
  let req_params = ref [] in
  let uses = List.map (fun (me : meth) ->
      let args = List.map (fun (q : param) ->
          incr k;
          let a = Printf.sprintf "a%d" !k in
          req_params := !req_params @ [ cty q.pty ^ " " ^ a ];
          a) me.msig.params in
      if is_property me then Printf.sprintf "%s(x);" (property_fn p me)
      else if converted me then Printf.sprintf "%s(x%s);" (property_fn p me) (String.concat "" (List.map (( ^ ) ", ") args))
      else Printf.sprintf "x->%s(%s);" (Semantic.Names.cpp me.mname) (String.concat ", " args)) p.methods
    @ List.map (fun f -> Printf.sprintf "x->%s;" (fname f)) p.fields in
  let concept =
    C.DText (Printf.sprintf "// what %s asks of a class (the checker has checked the types)\ntemplate <class T>\nconcept %s = %s;"
               p.cname (concept_name p)
               (if uses = [] then "true" else Printf.sprintf "requires(%s) { %s }" (String.concat ", " (("T x") :: !req_params)) (String.concat " " uses))) in
  [ iface; C.DBlank ] @ attr_fns @ property_fns @ [ wrap; gc_type; desc; C.DBlank; concept ]
