(* SPDX-License-Identifier: MIT *)
(* What dynamic code gives a hint of typed code that no value of it fits: `v = "a"`, then `f(v)` of a typed module's `def f(n: int)`. CPython runs
   that far too, so it is no error of the build, but the warning always-raises (docs/design/types-and-options.md, 8).

   The checker made such a name an Any, whose value is tested where the hint is (Hir.DynTo), and an operation by name
   on an object without a hint (`p.x = v`, `p.m(v)`) is one of dynamic code. This reads the checked program once, as it is, and
   asks of each such place what the flow of types found that the value can be (Flow.misfits): where no type of it
   fits, the place raises whenever it runs, and that is said here, with the text that typed code has for it. Where one may fit, the
   test when the program runs decides, as ever; so it does where the flow was not solved (a host, loaded modules, a name that is
   computed). It looks for no type and changes nothing.

   A place under a test of the value that the flow does not read (`if type(v) is int: f(v)`) is left to run, too.

   An Any that the program wrote is no conflict: `x: Any = "a"`, then `f(x)`. A bool for an int, and an int for a float, are
   conversions. *)
open Hir
module A = Syntax.Ast
module W = Syntax.Ast_walk

let bare = Unchecked.bare

(* The names that the module's source says are an Any or an object: its variables, parameters and fields, and the functions with
   such a result (each by its name alone, wherever it is). Lifetime: the module looked at *)
let written : (string, unit) Hashtbl.t = Hashtbl.create 16

let note_written source =
  Hashtbl.reset written;
  let rec says (a : A.expr) = match a.desc with A.Name ("Any" | "object") | A.Attribute (_, "Any") -> true | _ -> List.exists says (W.children a) in
  let hint n = function Some a when says a -> Hashtbl.replace written n () | _ -> () in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.AnnAssign ({ desc = A.Name n | A.Attribute (_, n); _ }, a, _, _) -> hint n (Some a)
     | A.FunctionDef f ->
       hint f.fname f.returns;
       let a = f.fargs in
       List.iter (fun (x : A.arg) -> hint x.name x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
       List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  match Syntax.Parse.module_ source with
  | (m : A.module_) -> List.iter stmt m.body
  | exception Syntax.Diag.Error _ -> ()

(* Whether the program says itself that this is an Any *)
let written_any (x : expr) = match x.e with
  | Local v -> Hashtbl.mem written v.vname
  | Field (_, _, f) -> Hashtbl.mem written f.fname
  | Call ((Func f | Generic (f, _)), _, _) -> Hashtbl.mem written f.name
  | Call ((Method m | Super m), _, _) -> Hashtbl.mem written m.mname
  | Call (Builtin { bk = Dyn op; _ }, _, _) ->
    (match String.split_on_char ':' op with [ ("getattr" | "callmethod"); n ] -> Hashtbl.mem written (List.hd (String.split_on_char '/' n)) | _ -> false)
  | _ -> false

(* What was found: the file, the place, the types. Lifetime: [check] *)
let found : (string * A.loc * string * string) list ref = ref []
let conflict (x : expr) target got = found := (!Syntax.Diag.file, x.loc, ty_name target, got) :: !found

let refuse (x : expr) target =
  if not (written_any x) then
    Option.iter (fun got -> conflict x target (String.concat " or " (List.map (fun n -> if n = "NoneType" then "None" else n) got)))
      (Flow.misfits !cur_mod x.loc target)

(* a value that goes to a hint of type [target] *)
let into target (x : expr) = match x.e with
  | Call (Builtin { bk = DynTo _; _ }, [ y ], _) ->
    (* (a union: its test stands in the conversion) *)
    let y = match y.e with Call (Builtin { bk = Dyn "builtin:union"; _ }, z :: _, _) -> bare z | _ -> bare y in
    (* (a value that is no Any: Types.tested_misfit) *)
    (match target, y.ty with
     | _, TAny -> refuse y target
     | TInt, TBool | TFloat, (TInt | TBool) -> ()
     | _ when y.ty = TNone || Types.assignable ~target y.ty -> ()
     | _ when Types.dialect_of !cur_mod = Syntax.Dialect.Python && Types.literal y -> conflict y target (ty_name y.ty)
     | _ -> refuse y target)
  | _ -> ()

let own m = not (Stdmods.is_std_module m)

(* the arguments of a call of the program's own code, each to its parameter *)
let arguments (ps : param list) xs =
  if List.compare_lengths ps xs = 0 then
    List.iter2 (fun (p : param) x -> if Types.hinted_var p.pvar then into p.pty x) ps xs

(* [o.name(xs)] and [o.name = x] of an object without a hint, whose classes are known: the first of [xs] that fits none *)
let receivers (o : expr) =
  let ks = Flow.objects !cur_mod (bare o).loc in
  let found = List.filter_map (fun (m, n) -> List.find_opt (fun (c : cls) -> c.cmod = m && c.cname = n && c.tparams = []) !all_classes) ks in
  if List.compare_lengths found ks = 0 then found else []   (* (all that it can be, or nothing is said) *)

(* The hint of `x: int = 1` in the body of the class, or of one above, where the program stores x *)
let rec class_value (c : cls) name = match Hashtbl.find_opt Class_consts.stored_hinted (c.cname, name) with
  | Some t -> t
  | None -> Option.bind c.base (fun b -> class_value b name)

let by_name op (args : expr list) =
  match String.index_opt op ':', args with
  | Some i, o :: xs when !cur_mod <> "" -> (
    let name = String.sub op (i + 1) (String.length op - i - 1) in
    let each (of_class : cls -> param list option) =
      match List.map of_class (receivers o) with
      | [] -> ()
      | pss when List.for_all (function Some ps -> List.compare_length_with ps (List.length xs) >= 0 | None -> false) pss ->
        List.iteri (fun k x ->
            let targets = List.map (fun ps -> List.nth (Option.get ps) k) pss in
            if List.for_all (fun (p : param) -> Types.hinted_var p.pvar && Flow.misfits !cur_mod (bare x).loc p.pty <> None) targets then
              refuse (bare x) (List.hd targets).pty) xs
      | _ -> () in
    match String.sub op 0 i, xs with
    | "setattr", [ x ] ->
      (* (a setter, or the class's __setattr__, takes the value itself) *)
      let plain (c : cls) = find_method c name = None && find_method c "__setattr__" = None in
      let field (c : cls) = match (if plain c then find_field c name else None) with
        | Some f -> if Types.hinted_field c f then Some f.fty else None
        | None -> if plain c then class_value c name else None in
      (match List.map field (receivers o) with
       | Some t :: _ as ts when List.for_all (function Some t -> Flow.misfits !cur_mod (bare x).loc t <> None | None -> false) ts -> refuse (bare x) t
       | _ -> ())
    | "callmethod", _ when not (String.contains name '/') ->
      each (fun c -> match find_method c name with
          (* (an attribute of the object's or of a class below the method's may hide it: `o.send = f`, `send = str`) *)
          | Some m when own m.mcls.cmod && m.mhost = None && not (is_class_level m)
                        && not (Types.own_value_over ~known:true c name || Flow.stored_over (c.cmod, c.cname) name || is_property m)
                        && List.for_all (fun (p : param) -> p.pkind = Positional || p.pkind = PosOnly) m.msig.params -> Some m.msig.params
          | _ -> None)
    | _ -> ())
  | _ -> ()

let expr (x : expr) = match x.e with
  | Call (Builtin { bk = Dyn op; _ }, args, _) -> by_name op args
  | Call (Func f, xs, _) when f.extern = None && own f.fmod -> arguments f.fsig.params xs
  | Call ((Method m | Super m), xs, _) when m.mhost = None && own m.mcls.cmod ->
    arguments m.msig.params (if is_class_level m || xs = [] then xs else List.tl xs)
  | Call (Ctor (c, _), xs, _) when own c.cmod && c.chost = None && c.targs = [] ->
    (match init_source c with `Own m -> arguments m.msig.params xs | _ -> ())
  | _ -> ()

let stmt ~ret (s : stmt) =
  List.iter (iter_expr expr) (stmt_exprs s);
  match s.s with
  | Assign (v, x) when Types.hinted_var v -> into v.vty x
  | Assign (v, x) when v.vglobal <> None && Hashtbl.length Class_consts.stored_hinted > 0 && (bare x).ty <> TNone ->
    (match Syntax.Made.parts v.vname with
     | Some (k, [ c; n ]) when k = Syntax.Made.class_attr ->
       Option.iter (fun t -> match (t, (bare x).ty) with
           | TInt, TBool | TFloat, (TInt | TBool) -> ()
           | (TInt | TFloat | TBool | TStr), ((TInt | TFloat | TBool | TStr) as got) ->
             if not (equal_ty got t) then conflict x t (ty_name got)
           | _ -> refuse (bare x) t) (Option.join (Hashtbl.find_opt Class_consts.stored_hinted (c, n)))
     | _ -> ())
  | SetField (_, c, f, x) when Types.hinted_field c f -> into f.fty x
  | Return (Some x) -> Option.iter (fun t -> into t x) ret
  | _ -> ()

let body (fast : H1.Tree.funcdef) ret b =
  let ret = if Types.ret_written !cur_mod fast.body then Some ret else None in
  List.iter (iter_stmt (stmt ~ret)) b

let look (p : program) =
  if !Flow.solved || !Syntax.Plain_hints.on then begin
    let file = !Syntax.Diag.file in
    List.iter (fun (m : module_) ->
        if own m.mod_name && (Hashtbl.mem Types.dynamic_mods m.mod_name || Types.dialect_of m.mod_name = Syntax.Dialect.Python) then begin
          enter_mod m.mod_name;
          note_written m.source;
          let func (f : func) = body f.fast f.fsig.ret f.body in
          List.iter (function
              | IFunc f -> func f
              | IClass c -> List.iter (fun (me : meth) -> body me.mast me.msig.ret me.mbody) c.methods
              | IEnum en -> List.iter (fun (_, f) -> func f) en.emethods
              | IConst _ -> ()) m.items;
          List.iter (fun (f, _) -> func f) m.closures;
          List.iter (fun (f, _) -> func f) m.method_closures
        end) p.modules;
    Syntax.Diag.file := file
  end

(* A conflict found is looked for again with the names in doubt (Flow.doubted) before it is one: a test that the flow does not
   read, here or in a caller, may keep the place from running. *)
let check (p : program) =
  found := [];
  look p;
  if !found <> [] then begin
    found := [];
    Flow.doubted (fun () -> look p);
    let file = !Syntax.Diag.file in
    List.iter (fun (at, loc, want, got) ->
        Syntax.Diag.file := at;
        Syntax.Diag.warn Syntax.Diag.Raises loc ~hint:"the hint is typed code's: give it a value of that type, or widen the hint" "expected %s, got %s: TypeError when it runs (CPython reads no hint and goes on)" want got)
      (List.sort_uniq compare !found);
    Syntax.Diag.file := file
  end
