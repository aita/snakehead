(* SPDX-License-Identifier: MIT *)
(* The standard library compiled apart from the programs that use it (docs/design/check-cache.md, 7: a development build takes
   the C++ of its standard modules from one text for all programs; Driver.Shared_library).

   [building]: the program that is compiled is the library itself, which its users are not seen from: every function of it is
   reached, every method that a user may ask for is written, and what its code calls of a user's may do anything (the first
   module, which the driver writes, has a class that does: Driver.Shared_library.root).
   [used]: a program that may take that text. What of a standard module both lower must come out the same: names are chosen module by module. *)

open Hir

let building = Stdmods.library_alone
let used = Stdmods.library_shared
let apart () = !building || !used

(* (a decorator that the compiler knows, whose function is its type alone, and a list that is no code) *)
let left_out ~md n = n = "__all__" || (md = "contextlib" && n = "contextmanager")

(* The modules that `snakehead prebuild` checks whole, whoever calls what of them, and of these the functions and classes found not to compile
   (Driver.Prebuild): by the Python name *)
let whole : string list ref = ref []
let excluded : (string * string) list ref = ref []

(* Whether the definition [n] of the module [md] is reached though nothing may call it ([std]: of the library) *)
let reached ~std ~md n =
  ((!building && std) || List.mem md !whole) && not (left_out ~md n || List.mem (md, n) !excluded)

(* Every method that is written only where the program asks for it, of each class of the library *)
let all_traits () =
  let quietly f = try f () with Syntax.Diag.Error _ | Failure _ -> () in
  let warnings = !Syntax.Diag.warnings in
  List.iter (fun (c : cls) ->
      if c.chost = None && (not c.cbuiltin) && Stdmods.is_std_module c.cmod then begin
        let t = TClass c in
        (* (one with a field that has no text is refused where it is printed: Restrictions.cls) *)
        let textless = c.dataclass && find_method c "__repr__" = None && List.exists (fun f -> Types.mentions_any f.fty) c.dfields in
        if not textless then begin
          quietly (fun () -> Builtins.printable_check ~try_:true ~as_repr:true c.cloc t);
          Option.iter (fun d -> quietly (fun () -> Builtins.use_default c.cloc d)) c.dstr;
          Option.iter (fun d -> quietly (fun () -> Builtins.use_default c.cloc d)) c.dfmt
        end;
        if (not (is_protocol c)) && (try Builtins.eq_comparable t with Syntax.Diag.Error _ -> false) then quietly (fun () -> Builtins.mark_compared t);
        if c.dhash || Types.has_gen_eq c then quietly (fun () -> Types.require_hashable `Key c.cloc t);
        if c.dorder then quietly (fun () -> Check_comparisons.order_check c.cloc c)
      end) !all_classes;
  Syntax.Diag.warnings := warnings
