(* What the subset does not support yet, decided on a checked module's HIR, so that the
   lowering does not have to reject a program the checker accepted (the checker runs this at
   the end of each module). The lowering still meets a few restrictions of its own, which
   depend on the C++ it writes: the statements an expression needs before it (a call that can
   raise inside an initial value, a comparison chain or a base class's arguments), its
   evaluation order (a host call that can re-enter script code inside an expression), the
   order of a module's definitions (generators that make each other, a closure in a generic
   method moved out of line), the C++ names it gives, and whether the program has an entry
   point. *)

open Hir

(* A module constant is a C++ constexpr: of a type C++ can make one of. *)
let constants (m : module_) =
  List.iter (function
      | IConst k -> (
        match k.kty with
        | TInt | TFloat | TBool | TEnum _ | TFixed _ -> ()
        | _ -> Syntax.Diag.error k.kvalue.loc "only int, float, bool, Enum and fixed-width constants are supported yet")
      | _ -> ()) m.items

(* A value class (a C++ struct) holds its value fields' structs: two cannot hold each other.
   The same walk as Module_order.order_classes, which puts a base or a value field's class
   first. *)
let value_classes (m : module_) =
  let classes = List.filter_map (function IClass c -> Some c | _ -> None) m.items in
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
  List.iter place classes

let check (m : module_) =
  value_classes m;
  constants m
