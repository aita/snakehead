(* SPDX-License-Identifier: MIT *)
(* The types of snakehead.reflect and dataclasses.fields() (step 1; COMPILER.md, Reflection),
   which the runtime defines (runtime/include/snakehead/reflect.hpp): records of the compiler's own,
   as a host class's are, so that their fields are read as any object's.

   - reflect.Kind: an Enum of the runtime's (snakehead::reflect::Kind), one member per snakehead::Kind.
   - reflect.FieldInfo: what reflect.fields() lists (snakehead::reflect::FieldInfo). Its `cls` is a
     type value, which step 2 brings; until then reading it is rejected.
   - dataclasses.Field: what dataclasses.fields() gives (snakehead::reflect::DcField). *)

open Hir
open Context

(* The module an Enum of the runtime's names as its own: Cnames writes snakehead::reflect::NAME. *)
let runtime_mod = "@reflect"

let kind_names =
  [ "NONE"; "BOOL"; "INT"; "FLOAT"; "STR"; "FIXED"; "ENUM"; "CLASS"; "VALUE"; "LIST"; "DICT"; "SET"; "TUPLE"; "TYPE";
    "FUNCTION"; "ANY" ]

let kind_enum : enum_ =
  { ename = "Kind"; eloc = Syntax.Ast.no_loc; members = List.mapi (fun i n -> (n, EInt (Int64.of_int i))) kind_names;
    edoc = None; ekind = EPlain; emod = runtime_mod; emethods = []; ealiases = []; estatics = []; eprops = [];
    estr = None; erepr = None }

(* The position of a kind's member (Kind.FLOAT is 3). *)
let kind_index n = Option.get (List.find_index (( = ) n) kind_names)

let field name ty = { fname = name; fty = ty; fdefault = None; floc = Syntax.Ast.no_loc; fopts = plain_fopts () }

let runtime_class name cpp fields =
  { (builtin_class name None) with cbuiltin = false; chost = Some cpp; frozen = true; fields; drepr = false; deq = false }

let field_info =
  runtime_class "FieldInfo" "snakehead::reflect::FieldInfo"
    [ field "name" TStr; field "kind" (TEnum kind_enum); field "optional" TBool;
      field "metadata" (TDict (TStr, TAny)) ]

let dc_field =
  runtime_class "Field" "snakehead::reflect::DcField"
    [ field "name" TStr; field "init" TBool; field "repr" TBool; field "compare" TBool;
      field "hash" (TUnion [ TBool; TNone ]); field "kw_only" TBool; field "metadata" (TDict (TStr, TAny)) ]

(* Whether [c] is one of these. *)
let is_runtime_class (c : cls) = c == field_info || c == dc_field

(* The attributes CPython has that step 1 does not read yet, with why. *)
let later_attribute (c : cls) a =
  match (c == field_info, c == dc_field, a) with
  | true, _, "cls" -> Some "FieldInfo.cls is a type value, which reflection's step 2 brings"
  | _, true, ("type" | "default" | "default_factory") ->
    Some (Printf.sprintf "Field.%s is not supported (Field.type is rejected; defaults are read from an object)" a)
  | _ -> None
