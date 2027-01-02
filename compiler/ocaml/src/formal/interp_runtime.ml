(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): the calls of the runtime's functions (Hir.Runtime), by their C++ names. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
open Interp_func
open Interp_objects
module F = Formal_hir

(* snakehead.reflect.fields() of a class, or of an object by its own class, as the CPython
   module answers it (its _classify): the kinds both sides agree on, others not run *)
let rf_fields_value env ctx pre (a : expr) : F.expr =
  let kind_member n = expr env ctx pre { e = EnumMember (Semantic.Reflect_types.kind_enum, Semantic.Reflect_types.kind_index n);
                                         ty = TEnum Semantic.Reflect_types.kind_enum; loc = a.loc } in
  let rec kind (t : ty) : string * bool =
    match t with
    | TNone -> ("NONE", false) | TBool -> ("BOOL", false) | TInt -> ("INT", false) | TFloat -> ("FLOAT", false)
    | TStr -> ("STR", false) | TFixed _ -> ("FIXED", false) | TEnum _ -> ("ENUM", false) | TAny -> ("ANY", false)
    | TList _ -> ("LIST", false) | TDict _ -> ("DICT", false)
    | TClass c ->
      let c = canon c and g = generic_of c in
      if c.value || g.frozen || c.tparams <> [] || c.origin <> None || c.chost <> None || c.cbuiltin
         || Semantic.Reflect_types.is_runtime_class c
         || (match c.ckind with CKPlain -> false | CKNamedTuple | CKTypedDict _ | CKProtocol | CKErased _ -> true)
      then outside "reflect.fields() of a field of class %s" c.cname
      else ("CLASS", false)
    | TOptional t | TUnion [ t; TNone ] | TUnion [ TNone; t ] ->
      (match[@warning "-4"] t with TNone | TOptional _ | TUnion _ -> outside "reflect.fields() of this optional" | _ -> ());
      (fst (kind t), true)
    | TBytes | TByteArray | TArray _ | TTuple _ | TTupleOf _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _
    | TFrozenSet _ | TExcType | TTraceback | TFunc _ | TVar _ | TUnion _ | TType _ | TLiteral _ | TMaybe _ ->
      outside "reflect.fields() of a field of type %s" (ty_name t) in
  let rec tag_val (t : tagv) : string * F.expr =
    match t with
    | TagInt n -> ("int", F.Int (Z.of_int64 n))
    | TagFloat (fl, _) -> ("float", F.X (F.XFloat fl, []))
    | TagBool b -> ("bool", F.Bool b)
    | TagStr s -> ("str", str s)
    | TagNone -> ("None", F.None_)
    | TagEnum (e, i) -> (tag_key env (TEnum e), expr env ctx pre { e = EnumMember (e, i); ty = TEnum e; loc = a.loc })
    | TagValue (c, vs) ->
      let c = canon c in
      let args = List.map (fun v -> snd (tag_val v)) vs in
      (tag_key env (TClass c), F.Call (F.Func (fidx env (KCtor (c, List.length args, None, c.targs))), args)) in
  let tuple_of (k : cls) =
    if not (generic_of k).dataclass then outside "reflect.fields() of a class that is not a dataclass itself";
    xp F.PList (List.map (fun (f : field) ->
        if f.fopts.fmeta_src <> [] && f.fopts.fmeta = [] then outside "a metadata not resolved to constants";
        if f.fopts.ftags_src <> [] && List.length f.fopts.ftags <> List.length f.fopts.ftags_src then outside "tags not resolved to constants";
        let kn, opt = kind f.fty in
        let d = fresh ctx in
        push pre (F.Assign (d, xp F.PDict []));
        List.iter (fun (key, t) -> push pre (F.ExprStmt (xp F.PSetItem [ F.Local d; str key; snd (tag_val t) ]))) f.fopts.fmeta;
        let tags = List.map (fun t -> let key, v = tag_val t in xp F.PTuple [ str key; v ]) f.fopts.ftags in
        xp F.PTuple [ str (pub k f.fname); kind_member kn; F.Bool opt; F.Local d; F.ListLit (F.TNone, tags) ])
        (dc_fields k)) in
  match[@warning "-4"] a.e, a.ty with
  | TypeRef (TClass c), _ -> tuple_of (canon c)
  | _, TClass c0 ->
    let v = spill ctx pre (expr env ctx pre a) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below (canon c0)) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let r = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun k rest -> F.If (class_test env k v, [ F.Assign (r, tuple_of k) ], [ rest ]))
                ks (F.ExprStmt (F.Neg (F.Bool true))));
    F.Local r
  | _ -> outside "reflect.fields() of this argument"

(* dataclasses.fields() of a class, or of an object by its own class *)
let dc_fields_value env ctx pre (a : expr) : F.expr =
  let tuple_of (k : cls) =
    if not (generic_of k).dataclass then outside "fields() of a class that is not a dataclass itself";
    let meta (f : field) =
      if f.fopts.fmeta_src <> [] && f.fopts.fmeta = [] then outside "a metadata not resolved to constants";
      let d = fresh ctx in
      push pre (F.Assign (d, xp F.PDict []));
      List.iter (fun (key, t) ->
          let v = match t with
            | TagInt n -> F.Int (Z.of_int64 n)
            | TagFloat (fl, _) -> F.X (F.XFloat fl, [])
            | TagBool b -> F.Bool b
            | TagStr s -> str s
            | TagNone -> F.None_
            | TagEnum (e, i) -> expr env ctx pre { e = EnumMember (e, i); ty = TEnum e; loc = f.floc }
            | TagValue _ -> outside "a value struct in a field's metadata" in
          push pre (F.ExprStmt (xp F.PSetItem [ F.Local d; str key; v ]))) f.fopts.fmeta;
      F.Local d in
    xp F.PTuple (List.map (fun (f : field) ->
        xp F.PTuple [ str (pub k f.fname); F.Bool f.fopts.finit; F.Bool f.fopts.frepr; F.Bool f.fopts.fcompare; F.Bool f.fopts.fkw_only; meta f ])
        (dc_fields k)) in
  match[@warning "-4"] a.e, a.ty with
  | TypeRef (TClass c), _ -> tuple_of (canon c)
  | _, TClass c0 ->
    let v = spill ctx pre (expr env ctx pre a) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below (canon c0)) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let r = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun k rest -> F.If (class_test env k v, [ F.Assign (r, tuple_of k) ], [ rest ]))
                ks (F.ExprStmt (F.Neg (F.Bool true))));
    F.Local r
  | _ -> outside "fields() of this argument"

(* The exception classes a type value may name: the built-in ones and the program's, each with
   its text (a type value is its text) and its bases' texts, itself first *)
let exc_classes env : (cls * string * string list) list =
  let users = List.filter (fun (c : cls) -> is_exc_class c && (try ignore (class_text c); ignore (cls_index env c); true with Outside _ -> false)) env.classes in
  let all = List.map snd Semantic.Exceptions.classes @ users in
  let rec up (c : cls) = class_text (canon c) :: (match c.base with Some b -> up (canon b) | None -> []) in
  List.map (fun c -> (canon c, class_text (canon c), up c)) all

(* type(e) of an exception e, as a type value: the deepest class it is an instance of *)
let exc_class_text env ctx pre (e : F.expr) : F.expr =
  let ks = List.stable_sort (fun (_, _, a) (_, _, b) -> Int.compare (List.length b) (List.length a)) (exc_classes env) in
  let r = fresh ctx in
  push pre (F.Assign (r, F.None_));
  push pre (List.fold_right (fun (k, t, _) rest -> F.If (xp (F.PIsExc [ exc_of_cls env k ]) [ e ], [ F.Assign (r, str t) ], [ rest ]))
              ks (F.ExprStmt (F.Neg (F.Bool true))));
  F.Local r

(* issubclass(c, b) of two type values *)
let exc_subtype env ctx pre (c : F.expr) (b : F.expr) : F.expr =
  let c = spill ctx pre c and b = spill ctx pre b in
  List.fold_right (fun (_, t, ups) rest ->
      F.IfExp (xp (F.PCmp F.Eq0) [ c; str t ], xp F.PContains [ b; F.ListLit (F.TNone, List.map str ups) ], rest))
    (exc_classes env) (F.Neg (F.Bool true))

(* a type value's __name__ or __module__: by the types the program names, else a built-in's *)
let type_attr env (t : F.expr) ~(name : bool) : F.expr =
  let classes = List.filter_map (fun (c : cls) -> match class_text c with
      | x -> Some (x, if name then c.cname else py_module_of c) | exception Outside _ -> None) env.classes in
  let enums = List.map (fun ((e : enum_), _) -> (enum_text e, if name then e.ename else enum_module e)) env.enums in
  let classes = classes @ enums in
  let fallback = if name then xp F.PSlice [ t; int 8; int (-2); F.None_ ] else str "builtins" in
  List.fold_right (fun (x, v) rest -> F.IfExp (xp (F.PCmp F.Eq0) [ t; str x ], str v, rest)) classes fallback

let rec runtime env ctx pre (x : expr) (b : builtin) args order vs =
  let p op = xp op (vs ()) in
  let recv_ty = match args with a :: _ -> a.ty | [] -> TNone in
  let u64_method fn =
    (* xs.count(m), s.discard(m)...: a u64 compared by its value, which here is the int's *)
    let pre_, post = ("snakehead::", "_u64") in
    if String.starts_with ~prefix:pre_ fn && String.ends_with ~suffix:post fn then
      let m = String.sub fn (String.length pre_) (String.length fn - String.length pre_ - String.length post) in
      if List.mem m [ "count"; "index"; "remove"; "get"; "pop"; "discard" ] then Some m else None
    else None in
  match b.info.bcall with
  | CFunc fn when u64_method fn <> None ->
    runtime env ctx pre x { b with info = { b.info with bcall = CMethod (Option.get (u64_method fn)) } } args order vs
  | CFunc "snakehead::contains_u64" -> (
    match (args, vs ()) with
    | [ c; _ ], [ cv; v ] when not (user_eq c.ty) -> xp F.PContains [ v; view_val c cv ]
    | _, _ -> outside "a u64 in a container of objects")
  | CFunc "snakehead::delitem_u64" -> (
    match[@warning "-4"] (args, vs ()) with
    | [ { ty = TDict (kt, _); _ }; _ ], [ d; k ] when not (user_eq kt) -> xp F.PDelItem [ d; k ]
    | _, _ -> outside "del of a u64 key in a dict of objects")
  | CFunc fn -> (
    let excw = "snakehead::exception_with<snakehead::" in
    if String.starts_with ~prefix:excw fn then
      let name = String.sub fn (String.length excw) (String.length fn - String.length excw - 1) in
      F.X (F.XExc (xb name), vs ())
    else if user_eq recv_ty && List.mem fn [ "snakehead::py_contains"; "snakehead::py_index"; "snakehead::py_count" ] then
      match vs () with
      | [ c; v ] -> user_search env ctx pre (match fn with "snakehead::py_contains" -> `Contains | "snakehead::py_index" -> `Index | _ -> `Count) recv_ty c v
      | _ -> outside "%s of values with a user __eq__" fn
    else if user_eq recv_ty && fn = "snakehead::py_remove" then
      match vs () with
      | [ c; v ] ->
        (* list.remove(x): the first item == x (index's search), popped *)
        let c = spill ctx pre c in
        let i = spill ctx pre (user_search env ctx pre `Remove recv_ty c v) in
        push pre (F.ExprStmt (xp F.PPop [ c; i ]));
        F.None_
      | _ -> outside "%s of values with a user __eq__" fn
    else if fn = "snakehead::iter_view" || fn = "snakehead::reversed_view" then
      match args with
      | [ a ] -> (
        match sized_source a with
        | Some (d, kind, msg) ->
          (* the dict's iterator (or its reverse one), as a loop over it steps (sized_step) *)
          let rev = fn = "snakehead::reversed_view" in
          ignore msg;
          let dv = spill ctx pre (expr env ctx pre d) in
          let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx in
          List.iter (push pre) (dict_iter_init dv ~back:rev ~pos ~left ~used0 ~ver0);
          (* its state: pos, left, the dict, used0, ver0, the kind, back *)
          F.ListLit (F.TNone, [ F.X (F.XFn (fidx env (KIterGen ("view", 1))), []); int 0; F.None_;
                                F.Local pos; F.Local left; dv; F.Local used0; F.Local ver0; int kind; F.Bool rev ])
        | None -> outside "iter() of a dict view held elsewhere (%s)" (match[@warning "-4"] a.e with Call (Builtin { info = { bcall = CFunc m; _ }; _ }, _, _) -> m | Call (Builtin b, _, _) -> bk_name b | Call _ -> "call" | Local _ -> "local" | (Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Self | Field _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> "other"))
      | _ -> outside "iter_view"
    else if fn = "snakehead::free_var" then
      (* a closure's read of a local its function assigns later: the value once assigned (read
         only then); before, CPython's NameError *)
      match args with
      | [ v; bound; name ] ->
        let bound = expr env ctx pre bound and name = expr env ctx pre name in
        (* the flag's box holds None until the assignment sets it *)
        push pre (F.If (xp F.PIs [ bound; F.Bool true ], [], [ raise_ (new_exc "NameError" [ F.Format [ str "cannot access free variable '"; name;
                                                                              str "' where it is not associated with a value in enclosing scope" ] ]) ]));
        expr env ctx pre v
      | _ -> outside "free_var"
    else if fn = "snakehead::is_subtype" then
      (match vs () with [ c; b ] -> exc_subtype env ctx pre c b | _ -> outside "is_subtype")
    else if fn = "snakehead::type_repr" && (match[@warning "-4"] args with [ { ty = (TType _ | TExcType); _ } ] -> true | _ -> false) then
      List.hd (vs ())   (* a type value is its text *)
    else if fn = "snakehead::type_attr_name" || fn = "snakehead::type_attr_module" then
      match[@warning "-4"] args with
      | [ { e = TypeOf a; _ } ] when fn = "snakehead::type_attr_name" ->
        let v = spill ctx pre (expr env ctx pre a) in
        unseen_check env ctx pre a v;
        xp F.PTypeName [ v ]
      | [ { e = TypeRef (TClass c); _ } ] when fn = "snakehead::type_attr_name" -> str (canon c).cname
      | [ a ] -> type_attr env (spill ctx pre (expr env ctx pre a)) ~name:(fn = "snakehead::type_attr_name")
      | _ -> outside "a type's name"
    else
      match[@warning "-4"] fn, vs () with
      | ("snakehead::exception_str" | "snakehead::exception_str_or_none"), [ e ] -> F.X (F.XShow false, [ e ])
      | ("snakehead::exception_repr" | "snakehead::exception_repr_or_none"), [ e ] -> F.X (F.XShow true, [ e ])
      | "snakehead::exception_args", [ e ] -> xp F.PExcArgs [ e ]
      | "snakehead::with_cause", [ e; c ] ->
        let e = spill ctx pre e in
        push pre (F.ExprStmt (xp F.PSetItem [ F.Global (causes_global env); e; c ]));
        e
      | f, [ v ] when String.starts_with ~prefix:"snakehead::overload_member<" f || f = "snakehead::overload_not_none" ->
        (* the overload's result type: when the value has it, the value; otherwise the TypeError
           compiled code raises (SPEC.md 4.3 row 12; CPython goes on with the value):
           "f() returned U, but the overload chosen for this call gives T" *)
        let v = spill ctx pre v in
        let ok = if f = "snakehead::overload_not_none" then xp F.PNot [ xp F.PIs [ v; F.None_ ] ]
                 else if x.ty = TInt then F.Or (type_test env TInt v, type_test env TBool v)
                 else type_test env x.ty v in
        let fname = match[@warning "-4"] args with { e = Call (Func fn, _, _); _ } :: _ -> Some fn.name | _ -> None in
        (match fname with
         | Some fname ->
           let got = F.IfExp (xp F.PIs [ v; F.None_ ], str "None", xp F.PTypeName [ v ]) in
           push pre (F.If (ok, [], [ raise_ (new_exc "TypeError" [ F.Format [ str (fname ^ "() returned "); got;
                                                                              str (", but the overload chosen for this call gives " ^ py_type_name x.ty) ] ]) ]))
         | None -> push pre (F.If (ok, [], [ F.ExprStmt (F.Neg (F.Bool true)) ])));
        v
      | "snakehead::handling", [] when !track_context ->
        let st = F.Global (handling_global env) in
        F.IfExp (xp (F.PCmp F.Gt0) [ xp F.PLen [ st ]; int 0 ], xp F.PGetItem [ st; int (-1) ], F.None_)
      | "snakehead::exception_add_note", [ e; n ] ->
        let e = spill ctx pre e and n = spill ctx pre n in
        let notes = F.Global (notes_global env) in
        push pre (F.If (xp F.PContains [ e; notes ], [], [ F.ExprStmt (xp F.PSetItem [ notes; e; F.ListLit (F.TNone, []) ]) ]));
        push pre (F.ExprStmt (xp F.PAppend [ xp F.PGetItem [ notes; e ]; n ]));
        F.None_
      | "snakehead::exception_notes", [ e ] ->
        let e = spill ctx pre e in
        let notes = F.Global (notes_global env) in
        push pre (F.If (xp F.PContains [ e; notes ], [],
                        [ raise_ (new_exc "AttributeError" [ F.Format [ str "'"; xp F.PTypeName [ e ]; str "' object has no attribute '__notes__'" ] ]) ]));
        xp F.PGetItem [ notes; e ]
      | "snakehead::with_traceback", [ e; tb ] when !tb_watch ->
        let e = spill ctx pre e in
        push pre (F.SetField (e, 0, tb_slot, tb));
        e
      | "snakehead::exception_traceback_read", [ e ] when !tb_watch -> tb_value e
      | ("snakehead::traceback_name" | "snakehead::traceback_filename" | "snakehead::traceback_lineno"
        | "snakehead::traceback_source" | "snakehead::traceback_next"), [ tb ] when !tb_watch ->
        let k = match fn with
          | "snakehead::traceback_name" -> 0 | "snakehead::traceback_filename" -> 1 | "snakehead::traceback_lineno" -> 2
          | "snakehead::traceback_source" -> 3 | _ -> 4 in
        xp F.PGetItem [ tb; int k ]
      | "snakehead::exception_type_name", [ e ] ->
        (* the report's name: the module before it outside __main__ *)
        let e = spill ctx pre e in
        let k = exc_class_text env ctx pre e in
        let r = fresh ctx in
        push pre (F.Assign (r, F.None_));
        push pre (List.fold_right (fun (_, t, _) rest ->
            let n = String.sub t 8 (String.length t - 10) in
            let n = if String.starts_with ~prefix:"__main__." n then String.sub n 9 (String.length n - 9) else n in
            F.If (xp (F.PCmp F.Eq0) [ k; str t ], [ F.Assign (r, str n) ], [ rest ])) (exc_classes env) (F.ExprStmt (F.Neg (F.Bool true))));
        F.Local r
      | "snakehead::exception_report_str", [ e ] ->
        (* str(e), or "<exception str() failed>" when its __str__ raises (a fatal error stops) *)
        let e = spill ctx pre e in
        let r = fresh ctx in
        push pre (F.Try ([ F.Assign (r, F.X (F.XShow false, [ e ])) ], [ ([ xb "Exception" ], [ F.Assign (r, str "<exception str() failed>") ]) ], [], []));
        F.Local r
      | "snakehead::with_traceback", [ e; tb ] ->
        (* with None, or __exit__'s stand-in for the traceback it was given: e itself (what a
           traceback holds reaches only the text of an uncaught one, on stderr, and reads of it,
           which are not modelled); another traceback object is not modelled *)
        let e = spill ctx pre e and tb = spill ctx pre tb in
        push pre (F.If (F.Or (xp F.PIs [ tb; F.None_ ], xp (F.PCmp F.Eq0) [ tb; str "<traceback>" ]), [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
        e
      | "snakehead::list_as_floats", [ l ] ->
        let src = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
        push pre (F.Assign (src, xp F.PListOf [ l ]));
        push pre (F.Assign (out, F.ListLit (F.TNone, [])));
        push pre (F.Assign (k, int 0));
        push pre (F.ListLoop (it, src, k, [ F.ExprStmt (xp F.PAppend [ F.Local out; xp F.PToFloat [ F.Local it ] ]) ]));
        F.Local out
      | ("snakehead::time::perf_counter" | "snakehead::time::perf_counter_ns" | "snakehead::time::time" | "snakehead::time::time_ns"), [] ->
        let g = clock_global env in
        push pre (F.SetGlobal (g, xp (F.PBin F.Add) [ F.Global g; int 1 ]));
        let ns = if String.ends_with ~suffix:"::time" fn || String.ends_with ~suffix:"::time_ns" fn
          then xp (F.PBin F.Add) [ F.Global g; F.Int (Z.of_string "1800000000000000000") ] else F.Global g in
        if String.ends_with ~suffix:"_ns" fn then ns else xp F.PTrueDiv [ ns; F.X (F.XFloat 1e9, []) ]
      | "snakehead::time::sleep", [ secs ] ->
        let secs = spill ctx pre secs in
        let g = clock_global env in
        (* CPython's _PyTime_FromSecondsObject first: a NaN, and nanoseconds past a 64-bit count *)
        let lo = F.Int (Z.neg (Z.shift_left Z.one 63)) and hi = F.Int (Z.shift_left Z.one 63) in
        let out_of v = F.Or (xp (F.PCmp F.Lt0) [ v; lo ], xp (F.PCmp F.GtE) [ v; hi ]) in
        push pre (F.If (type_test env TFloat secs,
                        [ F.If (xp (F.PCmp F.NotEq) [ secs; secs ], [ raise_ (new_exc "ValueError" [ str "Invalid value NaN (not a number)" ]) ], []);
                          F.If (out_of (xp (F.PBin F.Mult) [ secs; F.X (F.XFloat 1e9, []) ]),
                                [ raise_ (new_exc "OverflowError" [ str "timestamp out of range for platform time_t" ]) ], []) ],
                        [ F.If (out_of (xp (F.PBin F.Mult) [ secs; F.Int (Z.of_int 1000000000) ]),
                                [ raise_ (new_exc "OverflowError" [ str "timestamp too large to convert to C PyTime_t" ]) ], []) ]));
        push pre (F.If (xp (F.PCmp F.Lt0) [ secs; int 0 ], [ raise_ (new_exc "ValueError" [ str "sleep length must be non-negative" ]) ], []));
        push pre (F.SetGlobal (g, xp (F.PBin F.Add) [ F.Global g; xp F.PIntOf [ xp (F.PBin F.Mult) [ secs; F.X (F.XFloat 1e9, []) ] ] ]));
        F.None_
      | "snakehead::percent_spec", [ fl; c; t; w; hp; pr ] ->
        xp (F.PStrOp 25) [ fl; c; t; F.X (F.XShow false, [ w ]); F.X (F.XShow false, [ hp ]); F.X (F.XShow false, [ pr ]) ]
      | "snakehead::str_maketrans", xs ->
        (* the table as a dict of code points *)
        let d = fresh ctx in
        push pre (F.Assign (d, xp F.PDict []));
        let loop src body =
          let l = fresh ctx and it = fresh ctx and k = fresh ctx in
          push pre (F.Assign (l, src)); push pre (F.Assign (k, int 0));
          push pre (F.ListLoop (it, l, k, body (F.Local it) (F.Local k))) in
        let set k v = F.ExprStmt (xp F.PSetItem [ F.Local d; k; v ]) in
        (match[@warning "-4"] args, xs with
         | { ty = TStr; _ } :: _, x :: y :: z ->
           let x = spill ctx pre x and y = spill ctx pre y in
           push pre (F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ x ]; xp F.PLen [ y ] ],
                           [ raise_ (new_exc "ValueError" [ str "the first two maketrans arguments must have equal length" ]) ], []));
           loop (xp F.PListOf [ x ]) (fun c i -> [ set (xp F.POrd [ c ]) (xp F.POrd [ xp F.PGetItem [ y; xp (F.PBin F.Sub) [ i; int 1 ] ] ]) ]);
           (match z with [ z ] -> loop (xp F.PListOf [ z ]) (fun c _ -> [ set (xp F.POrd [ c ]) F.None_ ]) | _ -> ())
         | [ { ty = TDict (TStr, _); _ } ], [ m ] ->
           let m = spill ctx pre m in
           loop (xp F.PListOf [ m ]) (fun key _ ->
               [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ key ]; int 1 ],
                       [ raise_ (new_exc "ValueError" [ str "string keys in translatetable must be of length 1" ]) ], []);
                 set (xp F.POrd [ key ]) (xp F.PGetItem [ m; key ]) ])
         | [ { ty = TDict (TInt, _); _ } ], [ m ] ->
           let m = spill ctx pre m in
           loop (xp F.PListOf [ m ]) (fun key _ -> [ set key (xp F.PGetItem [ m; key ]) ])
         | _, _ -> outside "str.maketrans of these");
        F.Local d
      | "snakehead::str_translate", [ s0; tbl ] ->
        let s0 = spill ctx pre s0 and tbl = spill ctx pre tbl in
        let out = fresh ctx and l = fresh ctx and it = fresh ctx and k = fresh ctx and v = fresh ctx and c = fresh ctx in
        push pre (F.Assign (out, str ""));
        push pre (F.Assign (l, xp F.PListOf [ s0 ])); push pre (F.Assign (k, int 0));
        let add e = F.Assign (out, xp (F.PBin F.Add) [ F.Local out; e ]) in
        push pre (F.ListLoop (it, l, k,
          [ F.Assign (c, xp F.POrd [ F.Local it ]);
            F.If (xp F.PContains [ F.Local c; tbl ],
                  [ F.Assign (v, xp F.PGetItem [ tbl; F.Local c ]);
                    F.If (xp F.PIs [ F.Local v; F.None_ ], [],
                          [ F.If (F.Or (type_test env TInt (F.Local v), type_test env TBool (F.Local v)),
                                  [ F.If (F.Or (xp (F.PCmp F.Lt0) [ F.Local v; int 0 ], xp (F.PCmp F.GtE) [ F.Local v; int 0x110000 ]),
                                          [ raise_ (new_exc "ValueError" [ str "character mapping must be in range(0x110000)" ]) ], []);
                                    add (xp F.PChr [ F.Local v ]) ],
                                  [ add (F.Local v) ]) ]) ],
                  [ add (F.Local it) ]) ]));
        F.Local out
      | "snakehead::view_eq", [ a; b ] ->
        (* keys and items views as sets of their elements; values views (by identity) not modelled *)
        let fresh_view (e : expr) = match[@warning "-4"] e.e with
          | Call (Builtin { bk = DictView _; _ }, _, _)
          | Call (Builtin { info = { bcall = CMethod ("keys_view" | "values_view" | "items_view"); _ }; _ }, _, _) -> true
          | Int _
          | Float _
          | Bool _
          | Str _
          | None_
          | Local _
          | Const _
          | Self
          | Field _
          | Call _
          | Arith _
          | Neg _
          | Not _
          | Compare _
          | Chain _
          | And _
          | Or _
          | IfExp _
          | Index _
          | ListLit _
          | TupleLit _
          | Pack _
          | Format _
          | ToFloat _
          | Widen _
          | ToUnion _
          | WidenUnion _
          | UnionCast _
          | UnionGet _
          | IsInstance _
          | InstanceOf _
          | NarrowedAs _
          | TypeOf _
          | TypeRef _
          | Closure _
          | FuncRef _
          | GenericRef _
          | BoundMethod _
          | NotNone _
          | HasField _
          | CallValue _
          | Truth _
          | IsNone _
          | Operator _
          | EnumMember _
          | Comp _
          | Bytes _ | BigInt _ -> false in
        if List.exists (fun (e : expr) -> match[@warning "-4"] e.ty with TDictView (VValues, _, _) -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) args then
          (* values views by identity: one local with itself, or a view made for this == *)
          match[@warning "-4"] args with
          | [ { e = Local v; _ }; { e = Local w; _ } ] when v == w -> F.Bool true
          | [ x1; x2 ] when fresh_view x1 || fresh_view x2 -> ignore (spill ctx pre a); ignore (spill ctx pre b); F.Bool false
          | _ -> outside "== of values views held elsewhere"
        else
        let sa = spill ctx pre (xp F.PSetOf [ xp F.PListOf [ a ] ]) and sb = spill ctx pre (xp F.PSetOf [ xp F.PListOf [ b ] ]) in
        let empty x y = xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PBin F.Sub) [ x; y ] ]; int 0 ] in
        F.And (empty sa sb, empty sb sa)
      | "snakehead::frozenset_isdisjoint", [ a; b ] ->
        xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PBin F.BitAnd) [ a; b ] ]; int 0 ]
      | "snakehead::exception_cause", [ e ] -> xp F.PDGet [ F.Global (causes_global env); e; F.None_ ]
      | "snakehead::exception_suppress_context", [ e ] ->
        (* set by raise ... from (a cause given, None too) *)
        xp F.PContains [ e; F.Global (causes_global env) ]
      | "snakehead::exception_context", [ e ] when !track_context -> xp F.PDGet [ F.Global (contexts_global env); e; F.None_ ]
      | "snakehead::exception_code", [ e ] ->
        (* SystemExit.code: None for no args, the one arg, or the args *)
        let a = spill ctx pre (xp F.PExcArgs [ e ]) in
        let n = xp F.PLen [ a ] in
        F.IfExp (xp (F.PCmp F.Eq0) [ n; int 0 ], F.None_, F.IfExp (xp (F.PCmp F.Eq0) [ n; int 1 ], xp F.PGetItem [ a; int 0 ], a))
      | "snakehead::unreachable", _ ->
        (* a branch the checker proved unreachable: reached, the run is not modelled *)
        push pre (F.ExprStmt (F.Neg (F.Bool true))); F.None_
      | "snakehead::set_exception_args", e :: a -> xp F.PSetArgs [ e; xp F.PTuple a ]
      | "snakehead::type_attr_name", _ -> (
        match args with
        | [ { e = TypeOf a; _ } ] -> xp F.PTypeName [ expr env ctx pre a ]
        | [ { e = TypeRef (TClass c); _ } ] -> str (canon c).cname
        | _ -> outside "a type's name")
      | "snakehead::any_is", [ a; b ] ->
        (* an Any and an object (the checker's restriction): whether the box holds that very
           object; an Any is its value here *)
        xp F.PIs [ a; b ]
      | "snakehead::hash_result", [ r ] ->
        (* a user __hash__'s result as CPython's slot keeps it: the int where it fits a
           Py_ssize_t, -1 made -2, else the int's own hash *)
        let r = spill ctx pre r in
        let fits = F.And (xp (F.PCmp F.GtE) [ r; F.Int (Z.neg (Z.shift_left Z.one 63)) ], xp (F.PCmp F.Lt0) [ r; F.Int (Z.shift_left Z.one 63) ]) in
        F.IfExp (fits, F.IfExp (xp (F.PCmp F.Eq0) [ r; int (-1) ], int (-2), r), xp F.PHash [ r ])
      | "snakehead::list_sum", [ a ] -> xp F.PSum [ a; int 0 ]
      | "snakehead::list_sum", [ a; s ] -> xp F.PSum [ a; s ]
      | "snakehead::list_fsum", [ a; s ] -> xp F.PSum [ a; s ]
      | "snakehead::list_fsum", [ a ] -> xp F.PSum [ a; F.X (F.XFloat 0.0, []) ]
      | ("snakehead::list_max" | "snakehead::list_max_or"), [ a ] -> xp F.PMax [ a ]
      | ("snakehead::list_max_or" | "snakehead::list_min_or"), [ a; d ] ->
        (* max(xs, default=d): d for an empty xs; d evaluated before (both are arguments) *)
        let a = spill ctx pre a and d = spill ctx pre d in
        let p = if fn = "snakehead::list_max_or" then F.PMax else F.PMin in
        F.IfExp (xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; int 0 ], d, xp p [ a ])
      | "snakehead::exception_value", [ e ] ->
        (* StopIteration.value: its first arg, or None *)
        let a = spill ctx pre (xp F.PExcArgs [ e ]) in
        F.IfExp (xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; int 0 ], F.None_, xp F.PGetItem [ a; int 0 ])
      | ("snakehead::list_min" | "snakehead::list_min_or"), [ a ] -> xp F.PMin [ a ]
      | "snakehead::sorted", [ a ] -> xp F.PSorted [ a; F.Bool false ]
      | "snakehead::sorted", [ a; r ] -> xp F.PSorted [ a; r ]
      | "snakehead::sorted_by", a :: key :: r ->
        let ks, a = keyed env ctx pre key a in
        xp F.PSortBy [ ks; a; (match r with [ r ] -> r | _ -> F.Bool false) ]
      | "snakehead::list_max_by", [ a; key ] -> let ks, a = keyed env ctx pre key a in xp F.PMaxBy [ ks; a ]
      | "snakehead::list_min_by", [ a; key ] -> let ks, a = keyed env ctx pre key a in xp F.PMinBy [ ks; a ]
      | ("snakehead::list_max_by" | "snakehead::list_min_by"), [ a; key; d ] ->
        (* with a default: the default when the list is empty *)
        let a = spill ctx pre a and key = spill ctx pre key in
        let d = spill ctx pre d in
        let ks, a = keyed env ctx pre key a in
        let r = fresh ctx in
        let op = if fn = "snakehead::list_max_by" then F.PMaxBy else F.PMinBy in
        push pre (F.If (xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; int 0 ], [ F.Assign (r, d) ], [ F.Assign (r, xp op [ ks; a ]) ]));
        F.Local r
      | ("snakehead::max_by" | "snakehead::min_by"), key :: (_ :: _ as xs) ->
        (* max(a, b, ..., key=f): over the arguments *)
        let ks, a = keyed env ctx pre key (F.ListLit (F.TNone, xs)) in
        xp (if fn = "snakehead::max_by" then F.PMaxBy else F.PMinBy) [ ks; a ]
      (* an int whose text is made later: its error, past 4300 digits, here *)
      | "snakehead::int_text", [ a ] -> short_int ctx pre a
      | "snakehead::same_object", [ a; b ] -> xp F.PIs [ a; b ]
      | "snakehead::decline", [] -> declined   (* (rich_eq asks the other operand then) *)
      (* (a declined answer is a value here, which nothing a finally clause does can reach) *)
      | "snakehead::put_aside", [] -> F.Bool false
      | "snakehead::put_back", [ a ] -> a
      | "snakehead::undeclined", [ a ] ->
        let r = spill ctx pre a in
        F.IfExp (has_declined r, F.Bool false, r)
      | "snakehead::Int", [ a ] -> xp F.PIntOf [ a ]   (* int() of a bool *)
      (* id() of an object: its place in the heap. A value's (an int, a str) hangs on the
         implementation: outside *)
      | "snakehead::id_of", [ a ] when (match[@warning "-4"] (List.hd args).ty with
          | TList _ | TDict _ | TSet _ | TClass _ | TByteArray -> true | _ -> false) -> xp F.PId [ a ]
      | "snakehead::int_bit_length", [ a ] ->
        let v = spill ctx pre a in
        F.IfExp (xp (F.PCmp F.Eq0) [ v; int 0 ], int 0,
                 xp (F.PBin F.Sub) [ xp F.PLen [ xp F.PBin2 [ xp F.PAbs [ v ] ] ]; int 2 ])
      | "snakehead::math::gcd2", [ a; b ] ->
        (* Euclid's: while y: x, y = y, x % y *)
        let x = fresh ctx and y = fresh ctx and t = fresh ctx in
        push pre (F.Assign (x, xp F.PAbs [ a ]));
        push pre (F.Assign (y, xp F.PAbs [ b ]));
        push pre (F.While (xp (F.PCmp F.NotEq) [ F.Local y; int 0 ],
                           [ F.Assign (t, xp (F.PBin F.Mod) [ F.Local x; F.Local y ]);
                             F.Assign (x, F.Local y); F.Assign (y, F.Local t) ]));
        F.Local x
      | "snakehead::py_contains", [ c; v ] -> xp F.PContains [ v; c ]
      | "snakehead::abs_int", [ a ] -> (
        match args with
        | [ { e = Widen { ty = TFixed k; _ }; _ } ] when not !Syntax.Int_mode.bigint ->
          (* abs of a fixed-width value: a 64-bit int (a u64 above 2**63 - 1 does not fit), wrapped
             as its arithmetic wraps; a plain int's abs is CPython's *)
          let v = spill ctx pre a in
          if k = U64 then
            push pre (F.If (xp (F.PCmp F.GtE) [ v; F.Int (Z.shift_left Z.one 63) ],
                            [ raise_ (new_exc "OverflowError" [ str "a u64 value above 2**63 - 1 does not fit in an int" ]) ], []));
          wrap_fixed I64 (xp F.PAbs [ v ])
        | _ -> xp F.PAbs [ a ])
      (* a container of constants looked into where it is written, and not made (Opt.Literals): each key in turn *)
      | "snakehead::in_literals", v :: ks -> xp F.PContains [ v; xp F.PTuple ks ]
      | ("snakehead::literal_item" | "snakehead::literal_get" | "snakehead::literal_get_or_none"), v :: rest ->
        let v = spill ctx pre v in
        let rec among otherwise = function
          | k :: value :: more -> F.IfExp (xp (F.PCmp F.Eq0) [ v; k ], value, among otherwise more)
          | _ -> otherwise in
        let rec keys = function k :: _ :: more -> k :: keys more | _ -> [] in
        (match fn, rest with
         | "snakehead::literal_item", _ ->
           push pre (F.If (xp F.PContains [ v; xp F.PTuple (keys rest) ], [], [ raise_ (new_exc "KeyError" [ v ]) ]));
           among F.None_ rest
         | "snakehead::literal_get", otherwise :: entries -> among (spill ctx pre otherwise) entries
         | _ -> among F.None_ rest)
      | "snakehead::py_index", [ c; v ] -> xp F.PIndexOf [ c; v ]
      | "snakehead::py_count", [ c; v ] -> xp F.PCount [ c; v ]
      | "snakehead::py_remove", [ c; v ] -> xp F.PRemove [ c; v ]
      | "snakehead::to_tuple", [ a ] -> xp F.PTupleOf [ a ]
      | "snakehead::set_of", [ a ] -> xp F.PSetOf [ a ]
      | ("snakehead::format_int" | "snakehead::format_float" | "snakehead::format_str" | "snakehead::format_u64"), [ v; s ] -> xp F.PFormat [ v; s ]
      | "snakehead::tuple_index", [ t; i ] -> xp F.PGetItem [ t; i ]
      | "snakehead::percent_chr", [ n ] ->
        let n = spill ctx pre n in
        push pre (F.If (F.Or (xp (F.PCmp F.Lt0) [ n; int 0 ], xp (F.PCmp F.Gt0) [ n; int 0x10FFFF ]),
                        [ raise_ (new_exc "OverflowError" [ str "%c arg not in range(0x110000)" ]) ], []));
        xp F.PChr [ n ]
      | "snakehead::format_bool", [ v; s ] ->
        (* bool.__format__: str(b) for an empty spec, else int's *)
        let v = spill ctx pre v and s = spill ctx pre s in
        F.IfExp (xp (F.PCmp F.Eq0) [ s; str "" ], F.X (F.XShow false, [ v ]), xp F.PFormat [ v; s ])
      | ("snakehead::has_key" | "snakehead::key_check" | "snakehead::key_add" | "snakehead::del_key"), d :: F.Int i :: _ -> (
        match args with
        | { ty = TClass c; _ } :: _ ->
          let c = canon c in
          let ci = cls_index env c in
          let d = spill ctx pre d in
          let n = str (List.nth (layout c) (Z.to_int i)).fname in
          let keys = F.Field (d, ci, keys_slot c) in
          let has = xp F.PContains [ n; keys ] in
          (match fn with
           | "snakehead::has_key" -> has
           | "snakehead::key_check" -> push pre (F.If (has, [], [ raise_ (new_exc "KeyError" [ n ]) ])); d
           | "snakehead::key_add" -> push pre (F.If (has, [], [ F.ExprStmt (xp F.PAppend [ keys; n ]) ])); d
           | _ -> push pre (F.If (has, [ F.ExprStmt (xp F.PRemove [ keys; n ]) ], [ raise_ (new_exc "KeyError" [ n ]) ])); F.None_)
        | _ -> assert false)
      | "as_tuple_", [ o ] -> (
        match args with
        | [ { ty = TClass c; _ } ] ->
          let c = canon c in
          let ci = cls_index env c in
          let o = spill ctx pre o in
          xp F.PTuple (List.map (fun f -> F.Field (o, ci, field_index c f)) (layout c))
        | _ -> assert false)
      | "snakehead::key_count", [ d ] -> (
        match args with
        | [ { ty = TClass c; _ } ] -> xp F.PLen [ F.Field (d, cls_index env c, keys_slot (canon c)) ]
        | _ -> assert false)
      | "enum_invert_", [ a ] -> (
        match x.ty with
        | TEnum e ->
          let ci = enum_index env e in
          let v = spill ctx pre (F.Field (a, ci, 1)) in
          let mask = F.Int (flag_mask e) in
          let r = if e.ekind = EIntFlag then begin
              (* its bits flipped up to the highest of its members' and its own *)
              let all = fresh ctx and top = fresh ctx in
              push pre (F.Assign (top, xp F.PMax [ xp F.PTuple [ mask; v ] ]));
              push pre (F.Assign (all, int 0));
              push pre (F.While (xp (F.PCmp F.Lt0) [ F.Local all; F.Local top ],
                                 [ F.Assign (all, xp (F.PBin F.BitOr) [ xp (F.PBin F.LShift) [ F.Local all; int 1 ]; int 1 ]) ]));
              xp (F.PBin F.BitXor) [ F.Local all; v ]
            end else xp (F.PBin F.BitXor) [ v; mask ] in
          F.Call (F.Func (fidx env (KFlagOf e)), [ r ])
        | TInt
        | TFloat
        | TBool
        | TStr
        | TBytes
        | TByteArray
        | TArray _
        | TNone
        | TList _
        | TTuple _
        | TTupleOf _
        | TClass _
        | TOptional _
        | TIter _
        | TGen _
        | TCoro _
        | TJob _
        | TExecutor
        | TDict _
        | TDictView _
        | TSet _
        | TFrozenSet _
        | TExcType
        | TTraceback
        | TFixed _
        | TFunc _
        | TVar _
        | TUnion _
        | TAny
        | TType _
        | TLiteral _ | TMaybe _ -> outside "~ of a %s" (ty_name x.ty))
      | "enum_contains_", [ w; pt ] -> (
        match args with
        | { ty = TEnum e; _ } :: _ ->
          let ci = enum_index env e in
          let pv = spill ctx pre (F.Field (pt, ci, 1)) in
          xp (F.PCmp F.Eq0) [ xp (F.PBin F.BitAnd) [ F.Field (w, ci, 1); pv ]; pv ]
        | _ -> assert false)
      | "enum_name_or_none_", [ a ] -> (
        match args with [ { ty = TEnum e; _ } ] -> F.Field (a, enum_index env e, 0) | _ -> assert false)
      | "enum_bit_count_", [ a ] -> (
        match args with
        | [ { ty = TEnum e; _ } ] ->
          let b = fresh ctx and n = fresh ctx in
          push pre (F.Assign (b, F.Field (a, enum_index env e, 1)));
          push pre (F.Assign (n, int 0));
          push pre (F.While (xp (F.PCmp F.NotEq) [ F.Local b; int 0 ],
                             [ F.Assign (b, xp (F.PBin F.BitAnd) [ F.Local b; xp (F.PBin F.Sub) [ F.Local b; int 1 ] ]);
                               F.Assign (n, xp (F.PBin F.Add) [ F.Local n; int 1 ]) ]));
          F.Local n
        | _ -> assert false)
      | "enum_value_members_", [ a ] -> (
        match args with
        | [ { ty = TEnum e; _ } ] ->
          let ci = enum_index env e in
          let v = spill ctx pre (F.Field (a, ci, 1)) in
          let l = fresh ctx in
          push pre (F.Assign (l, F.ListLit (F.TNone, [])));
          List.iter (fun k ->
              let mv = F.Int (flag_value e k) in
              push pre (F.If (xp (F.PCmp F.Eq0) [ xp (F.PBin F.BitAnd) [ v; mv ]; mv ],
                              [ F.ExprStmt (xp F.PAppend [ F.Local l; xp F.PGetItem [ F.Global (enum_global env ci); int k ] ]) ], [])))
            (canonical_index e);
          F.Local l
        | _ -> assert false)
      | "snakehead::sys_platform", [] ->
        (* (the machine this runs on, as a build for it says: modules.hpp) *)
        str (if Sys.win32 then "win32" else if Sys.file_exists "/System/Library" then "darwin" else "linux")
      | "snakehead::system_exit", [ a ] ->
        (* sys.exit(None) (and sys.exit()): SystemExit(), no args, as CPython's *)
        let a = spill ctx pre a in
        F.IfExp (xp F.PIs [ a; F.None_ ], F.X (F.XExc (xb "SystemExit"), []), F.X (F.XExc (xb "SystemExit"), [ a ]))
      | "snakehead::bytes", [] -> xp F.PBytes [ F.Str [] ]
      | "snakehead::bytearray", [] -> xp F.PByteArrayOf [ int 0 ]
      | ("snakehead::bytes::of_count" | "snakehead::bytes::of_view" | "snakehead::bytes::of_ints"), [ a ] -> xp F.PBytesOf [ a ]
      | ("snakehead::bytearray::of_count" | "snakehead::bytearray::of_view" | "snakehead::bytearray::of_ints"), [ a ] -> xp F.PByteArrayOf [ a ]
      | "snakehead::bytes::fromhex", [ a ] -> xp (F.PCodec 2) [ a ]
      | "snakehead::bytearray::fromhex", [ a ] -> xp F.PByteArrayOf [ xp (F.PCodec 2) [ a ] ]
      | "snakehead::encode_utf8", [ a ] -> xp (F.PCodec 0) [ a; str "utf-8"; str "strict" ]
      | "snakehead::encode_ascii", [ a ] -> xp (F.PCodec 0) [ a; str "ascii"; str "strict" ]
      | "snakehead::encode_latin1", [ a ] -> xp (F.PCodec 0) [ a; str "latin-1"; str "strict" ]
      | "snakehead::encode_named", [ a; n; e ] -> xp (F.PCodec 0) [ a; n; e ]
      | f, xs when String.starts_with ~prefix:"std::get<" f ->
        let k = int_of_string (String.sub f 9 (String.length f - 10)) in
        xp F.PGetItem [ List.hd xs; int k ]
      | f, xs when String.starts_with ~prefix:"snakehead::min_of" f -> xp F.PMin [ xp F.PTuple xs ]
      | f, xs when String.starts_with ~prefix:"snakehead::max_of" f -> xp F.PMax [ xp F.PTuple xs ]
      | f, xs when String.starts_with ~prefix:"snakehead::math::" f -> (
        let n = String.sub f 17 (String.length f - 17) in
        match (n, xs) with
        | ("floor" | "ceil" | "trunc"), [ a ] ->
          let k = match n with "floor" -> 15 | "ceil" -> 16 | _ -> 22 in
          if x.ty = TInt then xp F.PIntOf [ xp (F.PFloatOp k) [ xp F.PToFloat [ a ] ] ] else xp (F.PFloatOp k) [ a ]
        | "fma", [ a; b; c ] ->
          (* x * y + z rounded once; CPython's ValueError for a nan from numbers, OverflowError
             for an infinity from finite ones *)
          let fs = List.map (fun v -> spill ctx pre (xp F.PToFloat [ v ])) [ a; b; c ] in
          let r = spill ctx pre (xp (F.PFloatOp 28) fs) in
          let nan v = xp (F.PCmp F.NotEq) [ v; v ] in
          let inf v = xp (F.PCmp F.Eq0) [ xp F.PAbs [ v ]; F.X (F.XFloat Float.infinity, []) ] in
          let any f = List.fold_left (fun acc v -> F.Or (acc, f v)) (F.Bool false) fs in
          push pre (F.If (F.And (nan r, xp F.PNot [ any nan ]), [ raise_ (new_exc "ValueError" [ str "invalid operation in fma" ]) ], []));
          push pre (F.If (F.And (inf r, xp F.PNot [ F.Or (any nan, any inf) ]), [ raise_ (new_exc "OverflowError" [ str "overflow in fma" ]) ], []));
          r
        | "nextafter", [ a; b ] -> xp (F.PFloatOp 29) [ xp F.PToFloat [ a ]; xp F.PToFloat [ b ]; F.X (F.XFloat 1.0, []) ]
        | "nextafter_steps", [ a; b; st ] ->
          let st = spill ctx pre (xp F.PIntOf [ st ]) in
          push pre (F.If (xp (F.PCmp F.Lt0) [ st; int 0 ], [ raise_ (new_exc "ValueError" [ str "steps must be a non-negative integer" ]) ], []));
          (* steps past 2**53: not exact as the float the runtime takes *)
          push pre (F.If (xp (F.PCmp F.Gt0) [ st; F.Int (Z.shift_left Z.one 53) ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []));
          xp (F.PFloatOp 29) [ xp F.PToFloat [ a ]; xp F.PToFloat [ b ]; xp F.PToFloat [ st ] ]
        | "ulp", [ a ] -> xp (F.PFloatOp 30) [ xp F.PToFloat [ a ] ]
        | "frexp_exponent", [ a ] -> xp F.PIntOf [ xp (F.PFloatOp 46) [ xp F.PToFloat [ a ] ] ]
        | "ldexp", [ a; i ] ->
          (* an exponent past 100000 gives what 100000 gives (0, or an infinity: the range error) *)
          let i = xp F.PMax [ xp F.PTuple [ int (-100000); xp F.PMin [ xp F.PTuple [ int 100000; i ] ] ] ] in
          xp (F.PFloatOp 26) [ xp F.PToFloat [ a ]; xp F.PToFloat [ i ] ]
        | "vector_norm", [ vec; mx; nan ] -> xp (F.PFloatOp 31) [ mx; xp F.PToFloat [ nan ]; vec ]
        | ("isnan" | "isinf" | "isfinite"), [ a ] ->
          let t = spill ctx pre (xp F.PToFloat [ a ]) in
          let nan = xp (F.PCmp F.NotEq) [ t; t ] in
          let inf = xp (F.PCmp F.Eq0) [ xp F.PAbs [ t ]; F.X (F.XFloat Float.infinity, []) ] in
          (match n with "isnan" -> nan | "isinf" -> inf | _ -> xp F.PNot [ F.Or (nan, inf) ])
        | _, _ -> (
          match List.assoc_opt n Runtime.float_ops with
          | Some k -> xp (F.PFloatOp k) (List.map (fun a -> xp F.PToFloat [ a ]) xs)
          | None -> outside "math.%s" n))
      | ("snakehead::truediv_u64" | "snakehead::truediv_u64_int" | "snakehead::truediv_int_u64"), [ a; b ] ->
        (* a u64 is an int here: CPython's true division of the two ints, rounded once *)
        xp F.PTrueDiv [ a; b ]
      | "snakehead::hash_u64", [ a ] -> xp F.PHash [ a ]   (* the int's, as CPython hashes it *)
      | f, _ -> outside "the runtime's %s" f)
  | CMethod (("upper" | "lower") as m) when (match recv_ty with TBytes | TByteArray -> true | (TArray _ | TInt | TFloat | TBool | TStr | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) ->
    (* ASCII letters' case only, byte by byte *)
    let lo, hi, d = if m = "upper" then (97, 122, -32) else (65, 90, 32) in
    let src = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
    push pre (F.Assign (src, xp F.PListOf [ List.hd (vs ()) ]));
    push pre (F.Assign (out, F.ListLit (F.TNone, [])));
    push pre (F.Assign (k, int 0));
    let b = F.Local it in
    let letter = F.And (xp (F.PCmp F.GtE) [ b; int lo ], xp (F.PCmp F.LtE) [ b; int hi ]) in
    push pre (F.ListLoop (it, src, k, [ F.ExprStmt (xp F.PAppend [ F.Local out; F.IfExp (letter, xp (F.PBin F.Add) [ b; int d ], b) ]) ]));
    xp (if recv_ty = TByteArray then F.PByteArrayOf else F.PBytesOf) [ F.Local out ]
  | CMethod m when (match recv_ty with TBytes | TByteArray -> true | (TArray _ | TInt | TFloat | TBool | TStr | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false)
                  && List.mem m [ "find"; "rfind"; "count"; "startswith"; "endswith"; "replace"; "strip"; "lstrip"; "rstrip";
                                  "split"; "split_whitespace"; "join" ] ->
    (* a bytes method that acts on the bytes as on a str of the same code points (latin-1):
       the receiver and the bytes (or a byte) it is given made strs, the str method run, a bytes
       result made bytes again *)
    let to_s v = xp (F.PCodec 1) [ v; str "latin-1"; str "strict" ] in
    let map_list f l =
      let src = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
      push pre (F.Assign (src, xp F.PListOf [ l ]));
      push pre (F.Assign (out, F.ListLit (F.TNone, [])));
      push pre (F.Assign (k, int 0));
      push pre (F.ListLoop (it, src, k, [ F.ExprStmt (xp F.PAppend [ F.Local out; f (F.Local it) ]) ]));
      F.Local out in
    let xs = List.map2 (fun (a : expr) v ->
        match a.ty with
        | TArray _ -> v
        | TBytes | TByteArray -> to_s v
        | (TList (TBytes | TByteArray) | TTupleOf (TBytes | TByteArray)) when m = "join" -> map_list to_s v
        | TInt when a != List.hd args && List.mem m [ "find"; "rfind"; "count" ] && a == List.nth args 1 -> to_s (xp F.PByteArrayOf [ xp F.PTuple [ v ] ])
        | TInt
        | TFloat
        | TBool
        | TStr
        | TNone
        | TList _
        | TTuple _
        | TTupleOf _
        | TClass _
        | TOptional _
        | TIter _
        | TGen _
        | TCoro _
        | TJob _
        | TExecutor
        | TDict _
        | TDictView _
        | TSet _
        | TFrozenSet _
        | TExcType
        | TTraceback
        | TEnum _
        | TFixed _
        | TFunc _
        | TVar _
        | TUnion _
        | TAny
        | TType _
        | TLiteral _ | TMaybe _ -> v) args (List.map (spill ctx pre) (vs ())) in
    let args' = List.map (fun (a : expr) -> match a.ty with
        | TArray _ -> a
        | TBytes | TByteArray -> { a with ty = TStr }
        | TList (TBytes | TByteArray) | TTupleOf (TBytes | TByteArray) -> { a with ty = TList TStr }
        | TInt
        | TFloat
        | TBool
        | TStr
        | TNone
        | TList _
        | TTuple _
        | TTupleOf _
        | TClass _
        | TOptional _
        | TIter _
        | TGen _
        | TCoro _
        | TJob _
        | TExecutor
        | TDict _
        | TDictView _
        | TSet _
        | TFrozenSet _
        | TExcType
        | TTraceback
        | TEnum _
        | TFixed _
        | TFunc _
        | TVar _
        | TUnion _
        | TAny
        | TType _
        | TLiteral _ | TMaybe _ -> a) args in
    let args' = match (m, args') with
      | ("find" | "rfind" | "count"), r :: k :: rest when k.ty = TInt -> r :: { k with ty = TStr } :: rest
      | _, _ -> args' in
    (* bytes' whitespace, case and letters are ASCII's: the same as a str's for ASCII text
       without \x1c to \x1f (a str's separators); other text is not modelled *)
    let classed = List.mem m [ "split_whitespace" ]
                  || (List.mem m [ "strip"; "lstrip"; "rstrip"; "split" ] && List.length args = 1) in
    if classed then begin
      let s0 = spill ctx pre (List.hd xs) in
      let ascii = xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PCodec 0) [ s0; str "ascii"; str "ignore" ] ]; xp F.PLen [ s0 ] ] in
      let seps = List.map (fun c -> xp F.PContains [ str (String.make 1 (Char.chr c)); s0 ]) [ 0x1c; 0x1d; 0x1e; 0x1f ] in
      let bad = List.fold_left (fun acc c -> F.Or (acc, c)) (xp F.PNot [ ascii ]) seps in
      push pre (F.If (bad, [ F.ExprStmt (F.Neg (F.Bool true)) ], []))
    end;
    let r = runtime env ctx pre x b args' order (fun () -> xs) in
    let back r =
      let back = xp (F.PCodec 0) [ r; str "latin-1"; str "strict" ] in
      if recv_ty = TByteArray then xp F.PByteArrayOf [ back ] else back in
    (match m with
     | "replace" | "strip" | "lstrip" | "rstrip" | "join" -> back r
     | "split" | "split_whitespace" ->
       (* each part made bytes again *)
       let parts = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
       push pre (F.Assign (parts, r));
       push pre (F.Assign (out, F.ListLit (F.TNone, [])));
       push pre (F.Assign (k, int 0));
       push pre (F.ListLoop (it, parts, k,
                             [ F.ExprStmt (xp F.PAppend [ F.Local out; back (F.Local it) ]) ]));
       F.Local out
     | _ -> r)
  (* (k, v) in d.items(): the entry of k looked up, its value compared *)
  | CMethod "contains" when (match[@warning "-4"] recv_ty with TDictView (VItems, kt, vt) -> user_eq kt || user_eq vt | _ -> false) -> (
    match[@warning "-4"] recv_ty, exprs env ctx pre (List.rev args) with
    | TDictView (_, kt, vt), [ p; d ] when not (user_eq vt) ->
      let p = spill ctx pre p in
      let d = spill ctx pre d in
      let part i = xp F.PGetItem [ p; int i ] in
      let absent = xp F.PTuple [ str "\000absent" ] in
      let found = Option.get (user_keyed env ctx pre kt ~is_set:false "get" d [ part 0; absent ]) in
      xp (F.PCmp F.Eq0) [ found; part 1 ]
    | _ -> outside "a pair in d.items(), its value with a user __eq__")
  | CMethod m -> (
    let xs = vs () in
    let str_op n = xp (F.PStrOp n) xs in
    let ukeyed = match (ukey recv_ty, xs) with
      | Some kt, c :: rest when List.mem m [ "get"; "get_or_none"; "setdefault"; "pop"; "add"; "discard"; "remove"; "contains"; "clear" ] ->
        let is_set = match recv_ty with TDict _ -> false | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true in
        let op, rest = match m, rest with
          | "get_or_none", _ -> ("get", rest @ [ F.None_ ])
          | "setdefault", [ _ ] -> ("setdefault", rest @ [ F.None_ ])
          | _, _ -> (m, rest) in
        (match user_keyed env ctx pre kt ~is_set op c rest with
         | Some r -> Some r
         | None -> outside "%s of values with a user __eq__" m)
      | _, _ -> None in
    match ukeyed with
    | Some r -> r
    | None ->
    if user_eq (match recv_ty with TDict (k, _) -> k | ((TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) as t) -> t) && List.mem m [ "index"; "count"; "remove"; "contains"; "pop"; "get"; "setdefault"; "discard"; "add" ]
       && not (m = "pop" && (match recv_ty with TList _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false)) then
      outside "%s of values with a user __eq__" m;
    (match recv_ty with
     | TArray _ -> outside "the array method %s" m
     | TBytes | TByteArray ->
       if not (List.mem m [ "index"; "append"; "extend"; "pop"; "insert"; "remove"; "clear"; "reverse"; "copy"; "slice"; "set_slice"; "erase_slice";
                            "decode_utf8"; "decode_ascii"; "decode_latin1"; "decode_named"; "contains"; "hex"; "to_list" ]) then outside "the bytes method %s" m
     | TInt
     | TFloat
     | TBool
     | TStr
     | TNone
     | TList _
     | TTuple _
     | TTupleOf _
     | TClass _
     | TOptional _
     | TIter _
     | TGen _
     | TCoro _
     | TJob _
     | TExecutor
     | TDict _
     | TDictView _
     | TSet _
     | TFrozenSet _
     | TExcType
     | TTraceback
     | TEnum _
     | TFixed _
     | TFunc _
     | TVar _
     | TUnion _
     | TAny
     | TType _
     | TLiteral _ | TMaybe _ -> ());
    match[@warning "-4"] (m, recv_ty, xs) with
    | "contains", (TBytes | TByteArray), [ b; x ] -> xp F.PContains [ x; b ]
    | "hex", (TBytes | TByteArray), [ b ] -> xp (F.PCodec 3) [ b ]
    | "decode_utf8", _, [ b ] -> xp (F.PCodec 1) [ b; str "utf-8"; str "strict" ]
    | "decode_ascii", _, [ b ] -> xp (F.PCodec 1) [ b; str "ascii"; str "strict" ]
    | "decode_latin1", _, [ b ] -> xp (F.PCodec 1) [ b; str "latin-1"; str "strict" ]
    | "decode_named", _, [ b; n; e ] -> xp (F.PCodec 1) [ b; n; e ]
    | "pop", TDict _, _ -> xp F.PDPop xs
    | "pop", _, _ -> xp F.PPop xs
    | "join", _, _ -> xp F.PJoin xs
    | "slice", _, [ s; a; b ] -> xp F.PSlice [ s; a; b; F.None_ ]
    | "slice", _, [ s; a; b; st ] -> xp F.PSlice [ s; a; b; st ]
    | "set_slice", _, [ s; a; b; v ] when !sort_watch ->
      let s = spill ctx pre s and a = spill ctx pre a and b = spill ctx pre b and v = spill ctx pre v in
      List.iter (push pre) (grow_note env s (Some v)); xp F.PSetSlice [ s; a; b; v ]
    | "set_slice", _, [ s; a; b; v ] -> xp F.PSetSlice [ s; a; b; v ]
    | "set_slice", _, [ s; a; b; st; v ] -> xp F.PSetSlice [ s; a; b; st; v ]
    | "erase_slice", _, [ s; a; b ] -> xp F.PDelSlice [ s; a; b; F.None_ ]
    | "erase_slice", _, [ s; a; b; st ] -> xp F.PDelSlice [ s; a; b; st ]
    | "index", _, [ c; v ] -> xp F.PIndexOf [ c; v ]
    | "find", TStr, [ s; t ] -> xp F.PFind [ s; t; F.Bool false ]
    | "rfind", TStr, [ s; t ] -> xp F.PFind [ s; t; F.Bool true ]
    | ("find" | "rfind" | "index" | "rindex"), TStr, s :: t :: range ->
      str_find ctx pre ~rev:(m = "rfind" || m = "rindex") ~must:(m = "index" || m = "rindex") s t range
    | "chars", TStr, [ s ] -> xp F.PListOf [ s ]
    | "to_list", (TBytes | TByteArray), [ b ] -> xp F.PListOf [ b ]   (* its byte values *)
    | "count", _, [ c; v ] -> xp F.PCount [ c; v ]
    | "count", TStr, s :: t :: (([ _ ] | [ _; _ ]) as range) ->
      (* s[start:end].count(t), but 0 where start is past the end (CPython's, even of "") *)
      let s = spill ctx pre s and t = spill ctx pre t in
      let a = spill ctx pre (List.hd range) in
      let b = match range with [ _; b ] -> b | _ -> F.None_ in
      let n = xp F.PLen [ s ] in
      let a' = F.IfExp (xp (F.PCmp F.Lt0) [ a; int 0 ], xp F.PMax [ xp F.PTuple [ xp (F.PBin F.Add) [ a; n ]; int 0 ] ], a) in
      F.IfExp (xp (F.PCmp F.Gt0) [ a'; n ], int 0, xp F.PCount [ xp F.PSlice [ s; a; b; F.None_ ]; t ])
    | "clear", _, _ -> xp F.PClear xs
    | "add", _, _ -> xp F.PAdd xs
    | "splitlines", _, ([ _ ] | [ _; _ ]) -> xp F.PSplitLines xs
    | ("split" | "split_whitespace"), _, [ s ] -> xp F.PSplit [ s; F.None_; int (-1) ]
    | "split_whitespace", TStr, [ s; n ] -> xp F.PSplit [ s; F.None_; n ]
    | "split_whitespace", TStr, [ s; n; F.Bool r ] -> xp (if r then F.PRSplit else F.PSplit) [ s; F.None_; n ]
    | "split", _, [ s; t ] -> xp F.PSplit [ s; t; int (-1) ]
    | "split", _, [ s; t; n ] -> xp F.PSplit [ s; t; n ]
    | "rsplit", _, [ s ] -> xp F.PRSplit [ s; F.None_; int (-1) ]
    | "rsplit", _, [ s; t ] -> xp F.PRSplit [ s; t; int (-1) ]
    | "rsplit", _, [ s; t; n ] -> xp F.PRSplit [ s; t; n ]
    | "copy", TTupleOf _, [ t ] -> xp F.PListOf [ t ]   (* list(t) of a tuple[T, ...] *)
    | "copy", TList _, [ l ] ->
      (* a tuple[T, ...] the type calls a list (args, a sequence view of one): list(t) *)
      let l = spill ctx pre l in
      F.IfExp (xp (F.PTypeIs 5) [ l ], xp F.PCopy [ l ], xp F.PListOf [ l ])
    | "copy", _, _ -> xp F.PCopy xs
    | "sort", _, [ l ] -> xp F.PSort [ l; F.Bool false ]
    | "sort", _, [ l; r ] -> xp F.PSort [ l; r ]
    | "sort_by", _, l :: key :: r ->
      (* CPython empties the list while the keys are computed: a key reading it sees it empty;
         what a key leaves in it means the list was changed (ValueError, the list sorted) *)
      let l = spill ctx pre l in
      let items = fresh ctx in
      push pre (F.Assign (items, xp F.PListOf [ l ]));
      push pre (F.ExprStmt (xp F.PClear [ l ]));
      let ks = fresh ctx in
      let restore = [ F.ExprStmt (xp F.PClear [ l ]); F.ExprStmt (xp F.PExtend [ l; F.Local items ]) ] in
      let grows = match[@warning "-4"] args with _ :: { e = Closure f | FuncRef f; _ } :: _ -> may_grow_lists f | _ -> true in
      if grows && not !sort_watch then outside "a sort key that may add to a list";
      (* the list watched while the keys are computed (an outer sort's after) *)
      let sg = sorting_global env and gg = grown_global env in
      let s0 = fresh ctx and g0 = fresh ctx in
      let watch = if grows then [ F.Assign (s0, F.Global sg); F.Assign (g0, F.Global gg); F.SetGlobal (sg, l); F.SetGlobal (gg, F.Bool false) ] else [] in
      let unwatch = if grows then [ F.SetGlobal (sg, F.Local s0); F.SetGlobal (gg, F.Local g0) ] else [] in
      let sub = ref [] in
      let kl, _ = keyed env ctx sub key (F.Local items) in
      let changed = fresh ctx in
      List.iter (push pre) watch;
      push pre (F.Try (stmts_of sub @ [ F.Assign (ks, kl) ],
                       [ ([ xb "BaseException" ], unwatch @ restore @ [ raise_ (F.X (F.XCurExc, [])) ]) ], [], []));
      push pre (F.Assign (changed, F.Or ((if grows then F.Global gg else F.Bool false), xp (F.PCmp F.NotEq) [ xp F.PLen [ l ]; int 0 ])));
      List.iter (push pre) unwatch;
      push pre (F.ExprStmt (xp F.PSort [ F.Local items; F.Local ks; (match r with [ r ] -> r | _ -> F.Bool false) ]));
      List.iter (push pre) restore;
      push pre (F.If (F.Local changed, [ raise_ (new_exc "ValueError" [ str "list modified during sort" ]) ], []));
      F.None_
    | "get", _, [ d; k; v ] -> xp F.PDGet [ d; k; v ]
    | "get_or_none", _, [ d; k ] -> xp F.PDGet [ d; k; F.None_ ]
    | ("strip" | "lstrip" | "rstrip"), _, s :: r ->
      let side = match m with "strip" -> 0 | "lstrip" -> 1 | _ -> 2 in
      xp F.PStrip [ s; (match r with [ c ] -> c | _ -> F.None_); int side ]
    | ("startswith" | "startswith_any"), _, [ s; t ] -> xp F.PStartsWith [ s; t ]
    | ("startswith" | "startswith_any" | "endswith" | "endswith_any"), _, s :: t :: (([ _ ] | [ _; _ ]) as range) ->
      (* s[start:end].startswith(t), but False where start is past the end (CPython's, even of "") *)
      let s = spill ctx pre s and t = spill ctx pre t in
      let a = spill ctx pre (List.hd range) in
      let b = match range with [ _; b ] -> b | _ -> F.None_ in
      let n = xp F.PLen [ s ] in
      let a' = F.IfExp (xp (F.PCmp F.Lt0) [ a; int 0 ], xp F.PMax [ xp F.PTuple [ xp (F.PBin F.Add) [ a; n ]; int 0 ] ], a) in
      let p = if m = "startswith" || m = "startswith_any" then F.PStartsWith else F.PEndsWith in
      F.IfExp (xp (F.PCmp F.Gt0) [ a'; n ], F.Bool false, xp p [ xp F.PSlice [ s; a; b; F.None_ ]; t ])
    | ("endswith" | "endswith_any"), _, [ s; t ] -> xp F.PEndsWith [ s; t ]
    | "insert", _, l :: rest when !sort_watch ->
      let l = spill ctx pre l in
      let rest = List.map (spill ctx pre) rest in
      List.iter (push pre) (grow_note env l None); xp F.PInsert (l :: rest)
    | "extend", _, [ l; a ] when !sort_watch ->
      let l = spill ctx pre l and a = spill ctx pre a in
      List.iter (push pre) (grow_note env l (Some a)); xp F.PExtend [ l; a ]
    | "insert", _, _ -> xp F.PInsert xs
    | "extend", _, _ -> xp F.PExtend xs
    | "remove", TSet _, _ -> xp F.PSRemove xs
    | "remove", _, _ -> xp F.PRemove xs
    | "discard", _, _ -> xp F.PDiscard xs
    | "update", _, _ -> xp F.PUpdate xs
    | "setdefault", _, _ -> xp F.PSetDefault xs
    | "reverse", _, _ -> xp F.PReverse xs
    | "append", _, [ l; x ] when !sort_watch ->
      let l = spill ctx pre l and x = spill ctx pre x in
      List.iter (push pre) (grow_note env l None); xp F.PAppend [ l; x ]
    | "append", _, _ -> xp F.PAppend xs
    | "contains", _, [ c; v ] -> xp F.PContains [ v; c ]
    (* d[k] = d.get(k, c) + x, one lookup (Opt's probe) *)
    | "add_or", TDict _, [ d; k; c; x ] ->
      let d = spill ctx pre d in
      let k = spill ctx pre k in
      let c = spill ctx pre c in
      let x = spill ctx pre x in
      push pre (F.ExprStmt (xp F.PSetItem [ d; k; arith Add (F.IfExp (xp F.PContains [ k; d ], xp F.PGetItem [ d; k ], c)) x ]));
      F.None_
    | ("keys_view" | "values_view" | "items_view"), _, [ d ] -> d   (* the view's value: its dict *)
    | "replace", _, [ s; a; b ] -> xp F.PReplace [ s; a; b; F.None_ ]
    | "replace", _, [ s; a; b; n ] -> xp F.PReplace [ s; a; b; n ]
    | "zfill", _, _ -> xp F.PZfill xs
    | "partition", _, [ s; t ] -> xp F.PPartition [ s; t; F.Bool false ]
    | "rpartition", _, [ s; t ] -> xp F.PPartition [ s; t; F.Bool true ]
    | ("ljust" | "rjust" | "center"), _, s :: w :: r ->
      let side = match m with "ljust" -> 0 | "rjust" -> 1 | _ -> 2 in
      xp (F.PJust side) [ s; w; (match r with [ f ] -> f | _ -> str " ") ]
    | "expandtabs", _, [ _ ] -> str_op 7
    | "expandtabs", TStr, [ s; n ] ->
      (* a C int: past its range CPython's OverflowError; a tab size past a million (the result's
         length, another OverflowError or memory) not modelled *)
      let n = spill ctx pre n in
      push pre (F.If (F.Or (xp (F.PCmp F.Gt0) [ n; F.Int (Z.of_string "2147483647") ], xp (F.PCmp F.Lt0) [ n; F.Int (Z.of_string "-2147483648") ]),
                      [ raise_ (new_exc "OverflowError" [ str "Python int too large to convert to C int" ]) ], []));
      push pre (F.If (xp (F.PCmp F.Gt0) [ n; int 1000000 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []));
      xp (F.PStrOp 7) [ s; F.X (F.XShow false, [ n ]) ]
    | n, TStr, _ -> (
      let n' = if String.length n > 2 && n.[String.length n - 1] = '_' then String.sub n 0 (String.length n - 1) else n in
      match List.assoc_opt n' Runtime.str_ops with
      | Some k when String.length n' > 2 && String.sub n' 0 2 = "is" -> truth (str_op k)
      | Some k -> str_op k
      | None -> outside "the str method %s" n)
    (* a dict view is a list of its elements underneath (taken where it is made) *)
    | "list", TDictView _, [ v ] -> xp F.PListOf [ v ]
    | "mapping", TDictView _, [ F.X (F.XPrim F.PListOf, [ F.X (F.XPrim F.PKeys, [ d ]) ]) ] -> d   (* the view's dict *)
    | "mapping", TDictView _, _ -> outside "a view's mapping"
    | n, (TInt | TFloat | TBool | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), _ -> outside "the runtime's method %s" n)
  | CForm -> outside "a built-in the lowering writes"
