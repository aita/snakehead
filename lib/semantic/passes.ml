(* The whole-program passes after the checker, in their order. Each reads what the ones
   before it left in the HIR (or in their tables):

   1. definite assignment (Defassign), each function and method on its own; the fields that may
      be read before they are set (Unset.classes), which the effects and the lowering read;
   2. raises and faults (Effects.raises_and_faults): what each function may raise, whether it
      may fault, which functions are recursive, which classes are made in two phases;
   3. escapes (Escape.run): which objects live in their function's frame; it needs the
      recursive functions (their frame budget);
   4. realtime and the rules on effects (Effects.realtime_and_rules): an object in the frame is
      no allocation, so it needs the escapes;
   5. side-effect levels (Levels.compute), which the lowering's evaluation order reads;
   6. the restrictions that depend on how the lowering writes C++ (Restrictions.program),
      which read all of the above;
   7. a call returning None used as a value (none_values).

   Before them, the dataclasses hashed by their fields (check_hashed), wherever the program
   uses them as keys.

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

(* A call that returns None as an operand (`print(xs.remove(x))`, `str(f())`): C++ has no
   value of a void call, and mypy rejects it too (func-returns-value). Only as a statement,
   or as what a function returning None returns (a lambda's body). After the restrictions,
   whose messages say more of the cases they know (a raising call, a re-entering host call). *)
let none_values (m : module_) =
  let returns_none (x : expr) = match x.e with Call _ | CallValue _ -> x.ty = TNone | _ -> false in
  let rec operand (x : expr) =
    if returns_none x then
      Syntax.Diag.error x.loc "this call returns None, which is not a value: make the call a statement of its own";
    List.iter operand (children x)
  in
  let top (x : expr) = if returns_none x then List.iter operand (children x) else operand x in
  let body (b : stmt list) =
    List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with
        | ExprStmt x | Return (Some x) -> top x
        | _ -> List.iter operand (stmt_exprs s))) b
  in
  List.iter (function
      | IFunc f -> body f.body
      | IClass c -> List.iter (fun me -> body me.mbody) c.methods
      | IConst _ | IEnum _ -> ()) m.items;
  List.iter (fun ((f : func), _) -> body f.body) m.closures;
  List.iter (fun ((f : func), _) -> body f.body) m.method_closures

(* A dataclass hashed by its fields (a dict key or set element) hashes them as CPython's tuple
   of them would, which the runtime can do for ints, strs, bools, Enums and objects hashed so
   themselves; a float field is left out yet (CPython finds a nan only as the same object). *)
let check_hashed (p : program) =
  let seen = ref [] in
  let rec hashed (cls : cls) =
    if not (List.memq cls !seen) then begin
      seen := cls :: !seen;
      if cls.subclasses <> [] then
        Syntax.Diag.error cls.cloc "%s, a class with subclasses, as a dict key or set element (hashed by its fields) is not supported yet" cls.cname;
      if cls.tparams <> [] then Syntax.Diag.error cls.cloc "a generic dataclass as a dict key or set element (hashed by its fields) is not supported yet";
      cls.hashed <- true;
      List.iter (fun (f : field) ->
          let ok = match f.fty with
            | TInt | TStr | TBool | TEnum _ -> true
            | TClass k when find_method k "__hash__" <> None -> true
            | TClass k when is_namedtuple k -> Types.hashable f.fty   (* as its tuple (Structural.nt_decls) *)
            | TClass k when (generic_of k).dhash -> hashed (generic_of k); true
            | _ -> false in
          if not ok then
            Syntax.Diag.error f.floc "%s is a dict key or set element, hashed by its fields, but its field %s is a %s: not supported yet (int, str, bool, Enum and hashable objects are)"
              cls.cname f.fname (ty_name f.fty)) (List.filter hash_field (dc_fields cls));
      Builtins.mark_compared (TClass cls);
      (* a missing key's KeyError shows its repr: generated where it can be *)
      (try Builtins.printable_check cls.cloc (TClass cls) with Syntax.Diag.Error _ -> ())
    end in
  List.iter (fun (cls : cls) -> if cls.hashed && cls.dhash then (enter_mod cls.cmod; hashed cls)) (program_classes p)

let analyse (p : program) =
  check_hashed p;
  definite_assignment p;
  Unset.classes p;
  Effects.raises_and_faults p;
  Escape.run p ~is_recursive:(function `F f -> Effects.is_recursive_func f | `M m -> Effects.is_recursive_meth m);
  Effects.realtime_and_rules p;
  Levels.compute p;
  Restrictions.program p;
  List.iter (fun (m : module_) -> enter_mod m.mod_name; none_values m) p.modules
