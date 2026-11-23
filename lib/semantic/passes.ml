(* The whole-program passes after the checker, in their order. Each reads what the ones
   before it left in the HIR (or in their tables):

   1. definite assignment (Defassign), each function and method on its own;
   2. raises and faults (Effects.raises_and_faults): what each function may raise, whether it
      may fault, which functions are recursive, which classes are made in two phases;
   3. escapes (Escape.run): which objects live in their function's frame; it needs the
      recursive functions (their frame budget);
   4. realtime and the rules on effects (Effects.realtime_and_rules): an object in the frame is
      no allocation, so it needs the escapes;
   5. side-effect levels (Levels.compute), which the lowering's evaluation order reads;
   6. the restrictions that depend on how the lowering writes C++ (Restrictions.program),
      which read all of the above.

   They run over all modules at once: a subclass in an importing module can override a method
   of an imported one, which changes what a call of it in the imported module may do. *)

open Hir

let definite_assignment (p : program) =
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> Defassign.check_func f
          | IClass c -> List.iter Defassign.check_meth c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((c : func), _) -> Defassign.check_func c) m.closures;
      List.iter (fun ((c : func), _) -> Defassign.check_func c) m.method_closures) p.modules

let analyse (p : program) =
  definite_assignment p;
  Effects.raises_and_faults p;
  Escape.run p ~is_recursive:(function `F f -> Effects.is_recursive_func f | `M m -> Effects.is_recursive_meth m);
  Effects.realtime_and_rules p;
  Levels.compute p;
  Restrictions.program p
