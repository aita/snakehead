(* SPDX-License-Identifier: MIT *)
(* The functions that Syntax.Complex_forms.both wrote twice, once they are checked: the one whose powers are floats is kept
   where it only computes numbers of known types. One that runs code of the program's (an operator of an object, a function
   of the module's under a built-in's name) may not run twice, and one that holds Anys is no faster: the first try of the
   function itself is taken away then, and the other function with it. *)

open Hir

let number = function TInt | TFloat | TBool -> true | _ -> false

let rec simple = function
  | TInt | TFloat | TBool | TStr | TNone | TBytes -> true
  | TList t | TTupleOf t | TOptional t | TIter t -> simple t
  | TTuple ts | TUnion ts -> List.for_all simple ts
  | TDict (k, v) -> simple k && simple v
  | _ -> false

(* (what a second run would find changed: a variable's iterator, read on; a list that [+=] makes longer) *)
let rec has_iter = function TIter _ -> true | TList t | TTupleOf t | TOptional t -> has_iter t | TTuple ts | TUnion ts -> List.exists has_iter ts | TDict (k, v) -> has_iter k || has_iter v | _ -> false
let value = function TInt | TFloat | TBool | TStr -> true | _ -> false

(* (the number that a function with an Any for its result gives) *)
let returned (x : expr) = match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y | _ -> x

let rec expr (x : expr) =
  simple x.ty
  && (match x.e with
      | Int _ | BigInt _ | Float _ | Bool _ | Str _ | None_ | Const _ -> true
      | Local _ -> not (has_iter x.ty)
      | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | TupleLit _ | ListLit _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _
      | UnionCast _ | UnionGet _ | IsInstance _ | Truth _ | IsNone _ | NotNone _ -> List.for_all expr (children x)
      | Call (Builtin { bk = Dyn _ | DynTo _ | AnyBox | AnyIs _ | IsType _ | AnyGet _; _ }, _, _) -> false
      | Call (Builtin b, xs, _) -> b.info.level = Pure && List.for_all expr xs
      (* (stdlib/snakehead_complex.py's not_real, which raises; math's functions) *)
      | Call (Func f, xs, _) -> ((f.fmod = "snakehead_complex" && f.name = "not_real") || f.fmod = "math") && Stdmods.is_std_module f.fmod && List.for_all expr xs
      | Comp (b, v) -> simple v.vty && List.for_all stmt b
      | _ -> false)

and stmt (s : stmt) =
  (match s.s with
   | Assign (v, _) -> v.vglobal = None && simple v.vty
   | AugLocal (v, _, _) -> v.vglobal = None && value v.vty
   | Unpack (vs, _) -> List.for_all (fun (v : var) -> v.vglobal = None && simple v.vty) vs
   | ExprStmt _ | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Break | Continue | Pass -> true
   | Return (Some x) -> number (returned x).ty
   | _ -> false)
  && List.for_all expr (match s.s with Return (Some x) -> [ returned x ] | _ -> stmt_exprs s) && List.for_all (List.for_all stmt) (stmt_blocks s)

let is_real (f : func) = Syntax.Complex_forms.is_real f.name

let settle (p : program) =
  let refused = ref [] in
  List.iter (fun m -> List.iter (function IFunc f when is_real f && not (List.for_all stmt f.body) -> refused := f :: !refused | _ -> ()) m.items) p.modules;
  if !refused = [] then p
  else begin
    let calls (s : stmt) = match s.s with
      | Try ([ { s = Return (Some x); _ } ], _, _, _) ->
        exists_expr (fun x -> match x.e with Call (Func f, _, _) -> List.memq f !refused | _ -> false) x
      | _ -> false in
    let module_ (m : module_) =
      if not (List.exists (function IFunc f -> List.memq f !refused | _ -> false) m.items) then m
      else begin
        List.iter (function IFunc f when List.exists calls f.body -> f.body <- List.filter (fun s -> not (calls s)) f.body | _ -> ()) m.items;
        { m with items = List.filter (function IFunc f -> not (List.memq f !refused) | _ -> true) m.items }
      end in
    let modules = List.map module_ p.modules in
    { p with modules; root = List.nth modules (List.length modules - 1) }
  end
