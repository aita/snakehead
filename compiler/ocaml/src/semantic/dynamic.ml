(* SPDX-License-Identifier: MIT *)
(* Dynamic code (docs/design/microcontroller.md, 9.8). A module that says `# snakehead: mode=python`
   on a line of its own near its top, or the REPL's program, is rewritten before it is checked so
   that every name it leaves unannotated is an Any; the checker then lets an Any of such a module
   be used without narrowing, each use a dynamic operation (Hir.Dyn) that only the register VM
   runs. Annotated names keep their types and stay as checked as in any module.

   The rewrite:
   - a parameter without an annotation: `: Any` (a method's self excepted); a function without a
     return annotation: `-> Any`, or `-> None` for __init__ and the protocol's type for the
     dunders whose result Snakehead types (__str__, __repr__: str; __len__, __hash__: int;
     __bool__ and the comparisons: bool);
   - each local a function assigns (not a parameter, a global, a nonlocal, a name it annotates,
     a function, a class or an import): `x: Any = None` first thing in its body;
   - each global the module's top level assigns without an annotation: `x: Any = None` before the
     module's first statement that is not a docstring or an import;
   - a for loop's targets: a hidden name each, the variables assigned from them first thing in
     the body, so that a typed iterable (a range) still runs typed;
   - in a class's __init__, `self.x = v`, the first for each x the class does not annotate:
     `self.x: Any = v` (fields).
   A local read before it is assigned raises UnboundLocalError, as in CPython (local_declaration);
   a module variable read before it is assigned holds None, where CPython raises NameError.

   It is made of the files below, each of which uses only those before it. *)

open Syntax
include Dynamic_locals
include Dynamic_fields
include Dynamic_enums
include Dynamic_classes
include Dynamic_stores
include Dynamic_rewrites
module A = Ast

(* The trees that the passes which only tell something read in the last module_: note_stores, and note_module *)
let told_of : (A.module_ * A.module_) ref = ref (A.{ body = [] }, A.{ body = [] })
(* What the rewriting of a standard module told, told again: for a load that takes its tree from the one before (Front_load.take_kept) *)
let tell_again ~path:p (stores, named) =
  path := p;
  note_stores ~std:true stores.A.body;
  note_module named

(* [note] is given the tree with the rewrites above made, whose names may still be typed (Anys.trees) *)
let module_ ~path:p ?(md = "") ?package ?(known = []) ?(note = fun (_ : A.module_) -> ()) (m : A.module_) : A.module_ =
  path := p;
  asks_vars := (let found = ref false in
                List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with
                    | A.Name "vars" | A.Attribute (_, "__dict__") | A.Constant (A.Str "__dict__") -> found := true | _ -> ()); e) s)) m.body;
                !found);
  let m = { A.body = decorated_methods m.body } in   (* (first: such a method is an attribute that the class is given) *)
  if not !adapters then note_stores ~std:(Stdmods.in_dir p) m.body;
  let stores = m in
  if not (Stdmods.in_dir p) then (note_given m.body; note_meanings ~md ~package m.body);
  let body, tuples = named_tuples m.body in
  let body, built_in = built_in_values ~std:(Stdmods.in_dir p || !late_names) ~known (base_inits (enums (own_built_ins (union_aliases (cached_properties ((subclass_hooks ~std:(Stdmods.in_dir p) (if Stdmods.in_dir p then body else builtin_bases ~md (starred_lambdas (named_factories (except_names (computed_handlers (own_match_args (special_getattrs body)))))))))))))) in
  needs_field := false;
  let m = { A.body = defaults ~loop:false body } in
  note m;
  note_module m;
  told_of := (stores, m);
  let m = { A.body = class_attrs m.body } in
  let declared = List.filter global (to_declare ~params:[] m.body) in
  let declared = known @ List.filter (fun n -> not (List.mem n known)) declared in
  let first = if !late_names || Stdmods.in_dir p then [] else List.filter (fun n -> List.mem n declared) (Syntax.Early_names.built_ins_first ~known:has_first_value m.body) in
  let built_in = built_in
                 @ (if List.exists (fun n -> List.mem n built_ins) first
                       && not (List.exists (fun (s : A.stmt) -> match s.s with A.Import [ a ] -> a.aname = built_ins_module | _ -> false) built_in)
                    then [ { A.s = A.Import [ { A.aname = built_ins_module; asname = None; alias_loc = A.no_loc } ]; sloc = { A.no_loc with line = 0 } } ] else []) in
  let body = loops declared (nested m.body) in
  (* the declarations after the docstring and the imports at the top *)
  let rec split acc = function
    | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as s) :: rest when acc = [] -> split [ s ] rest
    | ({ A.s = A.Import _ | A.ImportFrom _; _ } as s) :: rest -> split (acc @ [ s ]) rest
    | rest -> (acc, rest) in
  let head, rest = split [] body in
  (* at line 0: the REPL compiles a chunk's lines only, and must not set a global again *)
  let loc = { (match rest with s :: _ -> s.sloc | [] -> A.no_loc) with line = 0; end_line = 0 } in
  let import modname name =
    if imports ~modname name m.body then [] else [ { A.s = A.ImportFrom (Some modname, [ { A.aname = name; asname = None; alias_loc = loc } ], 0); sloc = loc } ] in
  let import = import "typing" "Any" @ (if has_generator m.body || has_genexp m then import "collections.abc" "Iterator" @ import "collections.abc" "Generator" else [])
               @ (if has_genexp m then import "collections.abc" "Callable" else [])
               @ (if !needs_field then import "dataclasses" "field" @ [ { A.s = A.ImportFrom (Some "_dyn_cell", [ { A.aname = "field_value"; asname = Some field_value; alias_loc = loc } ], 0); sloc = loc } ] else [])
               @ built_in
               @ (if tuples then import "typing" "NamedTuple" else []) in
  asks_vars := false;
  { A.body = head @ import @ List.map (fun n ->
        if List.mem n first then { A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, Some (first_value loc n), true); sloc = loc }
        else (if !late_names then declaration else local_declaration) loc n) declared @ rest }

(* functools.wraps and functools.partial for the solver, which has no objects of them: what they give is told by a function of the program's own.

       wraps(f)(g)            <wraps>(f, g)          g, which has f as its __wrapped__
       partial(f, x, k=y)     (lambda _f, _0, _k: <partial>(lambda *a, **b: _f(_0, *a, k=_k, **b), _f, _0, _k))(f, x, y)

   The solver takes the two names as they are meant where nothing looks into such an object (Flow_std.looked_into). Another use is a standard module's, as
   it was. *)
let wraps_mark = "<wraps>"
let partial_mark = "<partial>"
let partial_args = "_snk_partial_args"
let function_makers (body : A.stmt list) =
  let named = Hashtbl.create 4 and bound = Ast_walk.assigned_names body in
  let home m = m = "functools" || m = "_dyn_functools" in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some m, als, 0) when home m ->
       List.iter (fun (a : A.alias) -> let n = Option.value a.asname ~default:a.aname in
                   if (a.aname = "wraps" || a.aname = "partial") && not (Hashtbl.mem bound n) then Hashtbl.replace named n a.aname) als
     | _ -> ());
    List.iter (List.iter imports) (Ast_walk.blocks s) in
  List.iter imports body;
  let is which (e : A.expr) = match e.desc with
    | A.Name n -> Hashtbl.find_opt named n = Some which
    | A.Attribute ({ desc = A.Name m; _ }, x) -> home m && x = which && not (Hashtbl.mem bound m)
    | _ -> false in
  let plain (x : A.expr) = match x.desc with A.Starred _ -> false | _ -> true in
  List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
      | A.Call ({ desc = A.Call (w, [ f ], []); _ }, [ g ], []) when is "wraps" w && plain f && plain g ->
        { e with desc = A.Call (A.mk (A.Name wraps_mark) w.loc, [ f; g ], []) }
      | A.Call (p, (_ :: _ as args), kws) when is "partial" p && List.for_all plain args && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
        let mk d = A.mk d p.loc in
        let name n = mk (A.Name n) and arg n = { A.name = n; annotation = None; aloc = p.loc } in
        let none = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
        let ps = List.mapi (fun i _ -> Printf.sprintf "_snk_partial_%d" i) args and ks = List.map (fun (k : A.keyword) -> "_snk_partial_k_" ^ Option.get k.arg) kws in
        let spread = { A.arg = None; value = name "_snk_partial_keywords"; kloc = p.loc } in
        let call = mk (A.Call (name (List.hd ps), List.map name (List.tl ps) @ [ mk (A.Starred (name partial_args)) ],
                               List.map2 (fun (k : A.keyword) n -> { k with value = name n }) kws ks @ [ spread ])) in
        let inner = mk (A.Lambda ({ none with vararg = Some (arg partial_args); kwarg = Some (arg "_snk_partial_keywords") }, call)) in
        let made = A.mk (A.Call (name partial_mark, inner :: List.map name (ps @ ks), [])) p.loc in
        { e with desc = A.Call (A.mk (A.Lambda ({ none with args = List.map arg (ps @ ks) }, made)) e.loc, args @ List.map (fun (k : A.keyword) -> k.value) kws, []) }
      | _ -> e)) body

(* A module as the solver of the flow of types reads it (Flow.own_load): as it is written, but for the namedtuples, which are classes, the
   cached properties, and the methods with decorators of the program's, whose calls it then sees. A `del` of what an import binds says nothing of a type, and would be a read of a module as a value *)
let for_solver ~path:p ~md ~package (m : A.module_) : A.module_ =
  path := p;
  note_meanings ~md ~package m.body;
  let rec imported (s : A.stmt) = Ast_walk.import_names s @ List.concat_map (List.concat_map imported) (Ast_walk.blocks s) in
  let imports = List.concat_map imported m.body in
  let rec kept (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> s
    | A.Delete ts ->
      (match List.filter (fun (t : A.expr) -> match t.desc with A.Name n -> not (List.mem n imports) | _ -> true) ts with
       | [] -> { s with s = A.Pass }
       | ts -> { s with s = A.Delete ts })
    | _ -> Ast_walk.map_blocks (List.map kept) s in
  let body, tuples = named_tuples ~alone:true (function_makers (cached_properties (decorated_methods (List.map kept m.body)))) in
  if tuples then { A.body = Syntax.Implicit_import.add ~m:"typing" "NamedTuple" body } else { A.body }

(* The dynamic operations (Hir.Dyn), numbered as snakehead::dyn::Op
   (runtime/include/snakehead/dynamic.hpp): keep the two in the same order. *)
let ops =
  List.mapi (fun i n -> (n, i))
    [ "add"; "sub"; "mul"; "matmul"; "truediv"; "floordiv"; "mod"; "pow"; "lshift"; "rshift"; "and"; "or"; "xor";
      "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "contains"; "notcontains"; "is"; "isnot";
      "neg"; "pos"; "invert"; "abs"; "truth"; "len"; "str"; "repr"; "int"; "float";
      "format"; "getattr"; "setattr"; "callmethod"; "call"; "getitem"; "setitem"; "aslist"; "boxlist"; "next"; "iter"; "getslice"; "setslice"; "delitem"; "delslice"; "unpack"; "builtin";
      "iadd"; "isub"; "imul"; "imatmul"; "itruediv"; "ifloordiv"; "imod"; "ipow"; "ilshift"; "irshift"; "iand"; "ior"; "ixor" ]

(* an Any where an int or a float is expected (Check_expr.overload_by_kind) *)
let to_int_name = "<int>"
let to_float_name = "<float>"
let to_real_name = "<real>"
(* an Any's items, as a list of Anys, of floats, ... (Decl.dynamic_instances) *)
let items_names = [ (Hir.TAny, "<items>"); (TFloat, "<items float>"); (TInt, "<items int>"); (TStr, "<items str>") ]
let items_name t = Option.map snd (List.find_opt (fun (u, _) -> Hir.equal_ty t u) items_names)

(* random.choice() and choices(), a function or a method of Random, whose first argument is any value with an item at each index *)
let chooses home name = (name = "choice" || name = "choices") && home = "random" && Stdmods.is_std_module home

(* An augmented assignment's operation as a call in the syntax tree, <isub>(x, v), which the
   checker makes of `x[k] -= v` *)
let inplace_name op = "<i" ^ op ^ ">"
let inplace_op n =
  if String.length n > 3 && String.starts_with ~prefix:"<i" n then Some (String.sub n 1 (String.length n - 2)) else None
