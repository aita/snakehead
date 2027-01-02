(* SPDX-License-Identifier: MIT *)
(* Checking formats: `%`, str.format() and its specifications, struct's formats, and re's groups. *)

open Hir
open Context
open Types
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_classes
open Check_attributes
open Check_reflection
module A = H1.Tree
module W = H1.Walk

(* The function of the module re a call's [f] names *)
let re_function fs (f : A.expr) =
  match f.desc with
  | A.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) -> (
    match global_of fs n with
    | Some (GFunc fn) when fn.fmod = "re" && Stdmods.is_std_module fn.fmod -> Some fn.name
    | _ -> None)
  | _ -> None

(* typeshed's overloads of Match.group(): the whole match, group() and group(0), is no `T | Any`;
   several groups at once are a tuple. The method of Match that gives each. *)
let match_group (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  match b.ty, attr with
  | TClass c, "group" when kws = [] && (generic_of c).cname = "Match" && (generic_of c).cmod = "re" && Stdmods.is_std_module c.cmod -> (
    match args with
    | [] | [ { desc = A.Constant (A.Int "0"); _ } ] -> Some ("_whole", [])
    | _ :: _ :: _ -> Some ("_several", args)
    | _ -> None)
  | _ -> None

(* od.pop(key, None) of an OrderedDict whose values may not be None: its key. The value or None is
   what _taken(key) holds (its own pop() takes a V; a dict's pop is container_method_call's) *)
let ordered_pop (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  match b.ty, attr, args with
  | TClass c, "pop", [ k; { desc = A.Constant A.None_; _ } ]
    when kws = [] && (generic_of c).cname = "OrderedDict" && (generic_of c).cmod = "collections" && Stdmods.is_std_module c.cmod -> (
    match find_method c "_dict" with
    | Some m -> (match member_ty c m.msig.ret with TDict (_, v) when not (takes_none v) -> Some k | _ -> None)
    | None -> None)
  | _ -> None

(* The one value a name is bound to where the program reads it: a local's of this function, or a
   module variable's *)
let name_value fs n =
  let top = match !top_scope with Some t -> t == fs | None -> false in
  if List.mem n fs.param_names then None   (* bound by the call too *)
  else if Hashtbl.mem fs.local_names n && not top then Re_groups.single_value fs.body_ast n
  else if lookup_local fs n <> None && not top then None
  else Re_groups.single_value !W.module_body n

(* The groups of the pattern [p] gives re's functions (Re_groups), a literal or a name bound to one,
   or to re.compile() of one; None where nothing says *)
let rec pattern_groups fs ~flags (p : A.expr) =
  match p.desc with
  | A.Constant (A.Str s | A.Bytes s) -> Re_groups.count ~flags s
  | A.Name (n, _) -> Option.bind (name_value fs n) (fun (v : A.expr) -> match v.desc with
      | A.Name _ -> None
      | _ -> pattern_groups fs ~flags v)
  | A.Call (f, a :: more, kws) when re_function fs f = Some "compile" ->
    pattern_groups fs ~flags:(flags || more <> [] || kws <> []) a
  | _ -> None

(* The method of Pattern that gives findall()'s or split()'s result ([attr]) of its own type for a
   pattern of that many groups *)
let typed_find attr = function
  | Some (0 | 1) when attr = "findall" -> Some "_findall_texts"
  | Some _ when attr = "findall" -> Some "_findall_groups"
  | Some 0 when attr = "split" -> Some "_split_texts"
  | _ -> None

(* re.findall(p, s), re.split(p, s) of a pattern whose groups are known: p compiled, then that
   method called *)
let re_find fs name (args : A.expr list) (kws : A.keyword list) : (A.expr * A.expr list * A.keyword list) option =
  let kw n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
  let plain = List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
              && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
  let at = if name = "split" then 3 else 2 in   (* the place of flags *)
  match args with
  | p :: rest when plain && List.length args <= at + 1 -> (
    let flags = match List.nth_opt args at, kw "flags" with Some f, _ -> [ f ] | None, Some k -> [ k.value ] | None, None -> [] in
    match typed_find name (pattern_groups fs ~flags:(flags <> []) p) with
    | None -> None
    | Some meth ->
      let compile = Names.hidden "re_compile" in
      (match Option.bind (Hashtbl.find_opt pctx.module_globals "re") (fun g -> Hashtbl.find_opt g "compile") with
       | Some g ->
         Hashtbl.replace fs.menv.globals compile g;
         let made = A.mk (A.Call (A.mk (A.Name (compile, A.Made)) p.loc, p :: flags, [])) p.loc in
         Some (A.mk (A.Attribute (made, meth)) p.loc, List.filteri (fun i _ -> i < at - 1) rest,
               List.filter (fun (k : A.keyword) -> k.arg <> Some "flags") kws)
       | None -> None))
  | _ -> None

(* ... of a Pattern: re.compile() of a literal, or a name bound to one *)
let compiled_groups fs (p : A.expr) =
  let made (v : A.expr) = match v.desc with
    | A.Call (f, _ :: _, _) when re_function fs f = Some "compile" -> pattern_groups fs ~flags:false v
    | _ -> None in
  match p.desc with
  | A.Name (n, _) -> Option.bind (name_value fs n) made
  | _ -> made p

(* Whether a call of struct's is typed code's: the module's own functions, which read a format when
   they run, call one another, and dynamic code calls them *)
let struct_typed m = struct_module m && !cur_mod <> m && not (dynamic_now ())

(* Whether no statement of a module's top before [st] may call a function of the module, which would read the variable that [st]
   assigns too soon: CPython's NameError, which a read whose value is known when compiling would not raise *)
let quiet_before m (body : A.stmt list) (st : A.stmt) =
  let library (f : A.expr) =
    let known n = Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) in
    let std md = Stdmods.is_std_module md in
    match f.desc with
    | A.Attribute ({ desc = A.Name (n, _); _ }, _) -> (match known n with Some (GModule _) -> true | Some (GClass c) -> std c.cmod | _ -> false)
    | A.Name (n, _) -> (match known n with
        | Some (GClass c) -> std c.cmod
        | Some (GFunc f) -> std f.fmod
        (* ("struct.Struct": what a module's name and an attribute of it have become) *)
        | _ -> (match String.rindex_opt n '.' with Some i -> Stdmods.has (String.sub n 0 i) | None -> false))
    | _ -> false in
  let rec plain (e : A.expr) = match e.desc with
    | A.Constant _ | A.Name _ | A.Lambda _ -> true
    | A.List _ | A.Tuple _ | A.Dict _ | A.Set _ | A.BinOp _ | A.UnaryOp _ -> List.for_all plain (W.children e)
    (* (of a standard module: struct.Struct("<h"), re.compile("a")) *)
    | A.Call ({ desc = A.Attribute ({ desc = A.Name _; _ }, _) | A.Name _; _ } as f, args, kws) when library f ->
      List.for_all plain args && List.for_all (fun (k : A.keyword) -> plain k.value) kws
    | A.Call ({ desc = A.Name (("len" | "ord" | "chr" | "bytes" | "range" | "int" | "float" | "str" | "frozenset" | "set" | "dict" | "list" | "tuple"), _); _ }, args, []) ->
      List.for_all plain args
    | _ -> false in
  let rec go = function
    | [] -> true
    | s :: _ when s == st -> true
    | (s : A.stmt) :: rest ->
      (W.marker_module s <> None || match s.s with
       | A.Import _ | A.ImportFrom _ | A.Pass | A.FunctionDef { decorators = []; _ } -> true
       | A.ClassDef c -> c.cdecorators = [] && c.keywords = [] && go c.cbody
       | A.Assign (_, x) | A.AnnAssign (_, _, Some x, _) | A.Expr x -> plain x
       | _ -> false)
      && go rest in
  go body

(* What the module [m] assigns its variable [n], where it does once, at its top: the expression
   and that module *)
let assigned_once m n =
  let body = if m = !cur_mod then !W.module_body else Option.value (Hashtbl.find_opt module_bodies m) ~default:[] in
  if List.mem n (W.rebound_globals body) then None
  else match List.filter (fun s -> Hashtbl.mem (W.assigned_names [ s ]) n) body with
    | [ { A.s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } as st ]
      when not (Hashtbl.mem marked_mods m || Hashtbl.mem mixed_mods m || Hashtbl.mem dynamic_mods m) || quiet_before m body st -> Some (m, x)
    | _ -> None

(* ... of a module variable. Hir.var.vglobal is set after the top is checked, and a function
   without hints is checked where the top calls it: until then the variable is the top's. *)
let only_value (v : var) =
  let home = match v.vglobal, !top_scope with
    | None, Some t when Hashtbl.fold (fun _ (w : var) found -> found || w == v) t.vars false -> Some !cur_mod
    | m, _ -> m in
  Option.bind home (fun m -> assigned_once m v.vname)

let joined a b = match a, b with Some a, Some b -> Some (a ^ b) | _ -> None

(* The text of a constant str or bytes, known when compiling *)
let rec constant_text (x : expr) : string option =
  match x.e with
  | Str s | Bytes s -> Some s
  | Const k -> constant_text k.kvalue
  | ToUnion (_, x) -> constant_text x   (* (an argument of Struct(): a str or bytes) *)
  | Arith (A.Add, a, b) -> joined (constant_text a) (constant_text b)
  | Local v -> Option.bind (only_value v) (fun (m, e) -> written_text m e)
  | _ -> None

and written_text m (e : A.expr) =
  match e.desc with
  | A.Constant (A.Str s | A.Bytes s) -> Some s
  | A.BinOp (a, A.Add, b) -> joined (written_text m a) (written_text m b)
  | A.Name (n, _) -> (
    match Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) with
    | Some (GConst k) -> constant_text k.kvalue
    | Some (GVar v) -> Option.bind (only_value v) (fun (m, e) -> written_text m e)
    | Some _ -> None
    | None -> Option.bind (assigned_once m n) (fun (m, e) -> written_text m e))   (* (the top being checked) *)
  | _ -> None

(* The constant format of a struct.Struct: made here, or a module variable's one value *)
let rec struct_format (x : expr) =
  match x.e with
  | Call (Ctor _, [ f ], _) -> constant_text f
  | Const k -> struct_format k.kvalue
  | Local v -> (
    match only_value v with
    | Some (m, { desc = A.Call (_, [ f ], []); _ }) -> written_text m f
    | _ -> None)
  | _ -> None

(* What a format of dynamic code may be, as far as its text is known: each text, and whether it is that very one or has
   a 2 for each count that is computed ("<%dI" % n, f"<{n}I"). None where some part is not known *)
let rec struct_texts fs ?(depth = 0) (e : A.expr) : (string * bool) list option =
  let texts = struct_texts fs ~depth:(depth + 1) in
  let both a b = match a, b with
    | Some xs, Some ys when List.length xs * List.length ys <= 16 -> Some (List.concat_map (fun (x, p) -> List.map (fun (y, q) -> (x ^ y, p && q)) ys) xs)
    | _ -> None in
  let known (e : A.expr) = match (try Syntax.Diag.quietly (fun () -> Some (check_expr fs e)) with Syntax.Diag.Error _ -> None) with
    | Some x -> (match constant_text x with
        | Some s -> Some [ (s, true) ]
        | None -> if x.ty = TInt then Some [ ("2", false) ] else None)
    | None -> None in
  let text e = Option.bind (if depth > 6 then None else texts e) (fun ts -> if List.for_all (fun (t, exact) -> exact || t <> "2") ts then Some ts else None) in
  match e.desc with
  | A.Constant (A.Str s | A.Bytes s) -> Some [ (s, true) ]
  | _ when depth > 6 -> None
  | A.BinOp (a, A.Add, b) -> both (text a) (text b)
  | A.BinOp ({ desc = A.Constant (A.Str s); _ }, A.Mod, given) ->
    let rec go i (given : A.expr list) = match String.index_from_opt s i '%', given with
      | None, [] -> Some [ (String.sub s i (String.length s - i), true) ]
      | Some k, x :: rest when k + 1 < String.length s && (s.[k + 1] = 'd' || s.[k + 1] = 's') ->
        let part = match texts x with
          | Some [ ("2", false) ] as p -> p
          | p when s.[k + 1] = 's' -> p
          | _ -> None in
        both (Some [ (String.sub s i (k - i), true) ]) (both part (go (k + 2) rest))
      | _ -> None in
    go 0 (match given.desc with A.Tuple xs -> xs | _ -> [ given ])
  | A.JoinedStr parts ->
    List.fold_left (fun before (p : A.expr) -> match p.desc with
        | A.Constant (A.Str s) -> both before (Some [ (s, true) ])
        | A.FormattedValue (x, conversion, None) when conversion = -1 -> both before (texts x)
        | _ -> None) (Some [ ("", true) ]) parts
  | A.IfExp (_, a, b) -> (match text a, text b with Some a, Some b -> Some (a @ b) | _ -> None)
  | A.Name (n, _) when fs.outer = None && not (List.mem n fs.param_names) && not (Hashtbl.mem fs.cells n) && Hashtbl.mem fs.local_names n -> (
    (* a local that one statement of the body's own binds, before this place *)
    let rec binds (s : A.stmt) = Hashtbl.mem (W.assigned_names [ s ]) n || (match s.s with A.Delete ts -> List.exists (fun (t : A.expr) -> A.is_name n t) ts | _ -> false) || List.exists (List.exists binds) (W.blocks s) in
    match List.filter binds fs.body_ast with
    | [ { A.s = A.Assign ([ { desc = A.Name (m, _); _ } ], x); sloc } ] when m = n && (sloc.line, sloc.col) < (e.loc.line, e.loc.col) -> texts x
    | [] -> known e
    | _ -> None)
  | _ -> known e

let struct_call fs loc home name layout (args : A.expr list) (kws : A.keyword list) =
  (* (unpack_from's buffer= and offset=, the only ones taken by keyword) *)
  let args = match name with
    | "unpack_from" when kws <> [] ->
      let named n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
      List.iter (fun (k : A.keyword) -> if not (List.mem k.arg [ Some "buffer"; Some "offset" ]) then error k.kloc "unpack_from() takes buffer= and offset=") kws;
      let at i n = match List.nth_opt args i, named n with
        | Some _, Some k -> error k.kloc "unpack_from() got %s twice" n
        | Some a, None -> [ a ]
        | None, Some k -> [ k.value ]
        | None, None -> [] in
      let b = at 0 "buffer" in
      if b = [] then error loc "unpack_from() takes a buffer";
      (match args, named "buffer", named "offset" with
       | [], Some b, Some o when (o.kloc.line, o.kloc.col) < (b.kloc.line, b.kloc.col) -> error o.kloc "unpack_from(): write buffer= before offset="
       | _ -> ());
      b @ at 1 "offset"
    | _ -> if kws <> [] then error loc "struct.%s() takes no keyword arguments" name else args in
  if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then
    error loc "* in a call of struct.%s() is not supported yet" name;
  let call f xs =
    match Option.bind (Hashtbl.find_opt pctx.module_globals home) (fun g -> Hashtbl.find_opt g f) with
    | Some (GFunc fn) -> (
      let order = List.mapi (fun i _ -> i) xs in
      match Stdmods.extern_of fn with
      | Some info -> call_rt_ info fn.fsig.ret loc xs order
      | None -> mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
    | _ -> error loc "internal error: stdlib/struct.py has no %s" f in
  let hold what x = let v, s = hold_hidden fs loc ("struct_" ^ what) loc x in (mk (Local v) v.vty loc, s) in
  Struct_expand.expand { call; hold; own = own_local fs } loc name layout (List.map (fun a -> as_bound (check_expr fs a)) args)

(* unpack(), unpack_from() and iter_unpack() in dynamic code whose types are looked for: what they give has the types
   that the format says. Of a bytes, a bytearray or a view the items are read in place, as typed code's are; of what
   is not known to be one, by the module's own function, whose tuple is then read as that. [general]: that call *)
let struct_unpack fs loc home name ~texts (args : A.expr list) (kws : A.keyword list) general =
  let ty a = try Syntax.Diag.quietly (fun () -> (as_bound (check_expr fs a)).ty) with Syntax.Diag.Error _ -> TNone in
  let star (a : A.expr) = match a.desc with A.Starred _ -> true | _ -> false in
  let bytes t = t = TBytes || t = TByteArray || Bytes_check.is_view t || (match t with TArray _ -> true | _ -> false) in
  let text = match texts with Some [ (f, true) ] -> Some f | _ -> None in
  let layout = Option.bind text (fun f -> match Struct_expand.layout f with l when l.items <> [] -> Some l | _ -> None | exception Struct_expand.Bad _ -> None) in
  let typed = match layout with
    | Some l when not (dynamic_now ()) ->
      let warned = !Syntax.Diag.warnings in
      (try Some (struct_call fs loc home name l args kws) with Syntax.Diag.Error _ -> Syntax.Diag.warnings := warned; None)
    | _ -> None in
  if Option.is_some typed then Option.get typed   (* (what typed code compiles is the same with the marker) *)
  else
  let place = List.for_all (fun (k : A.keyword) -> List.mem k.arg [ Some "buffer"; Some "offset" ]) kws && name = "unpack_from" || kws = [] in
  let types = if List.exists star args || not place then [] else
      List.map ty args @ (match name with "unpack_from" -> List.map (fun (k : A.keyword) -> ty k.value) kws | _ -> []) in
  match layout, types, name with
  | Some l, [ b ], ("unpack" | "unpack_from") when bytes b -> struct_call fs loc home name l args kws
  | Some l, [ b; TInt ], "unpack_from" when bytes b && kws = [] -> struct_call fs loc home name l args kws
  | Some l, [ TBytes ], "iter_unpack" -> struct_call fs loc home name l args kws
  | _, _, "iter_unpack" -> general ()
  | _ -> (
    match Struct_expand.unpacked (Option.value texts ~default:[]) with
    | Some (TTuple _ as t) -> for_dynamic (fun () -> dyn_to loc ~target:t (to_any loc (general ())))
    | Some t ->
      let tuple = general () in
      let saved = !any_checked and hinted = !into_hinted in
      any_checked := true; into_hinted := Hinted;
      Fun.protect ~finally:(fun () -> any_checked := saved; into_hinted := hinted) (fun () -> expect_ty loc ~target:t tuple)
    | None -> to_any loc (general ()))

let struct_layout loc = function
  | None -> error loc "struct: the format is not a constant here, so the types it holds are not known: write it in the call, or as a module variable assigned once (HEADER = struct.Struct(\"<4sI\")); dynamic code takes any format"
  | Some f -> (try Struct_expand.layout f with Struct_expand.Bad m -> error loc "struct: %s (the format %S)" m f)

(* what a translate table may map to: an int (a code point), a str, None (dropped) *)
let translate_value = function
  | TInt | TStr -> true
  | TUnion ts -> List.for_all (function TInt | TStr | TNone -> true | _ -> false) ts
  | _ -> false

(* str.maketrans(x, y[, z]) and str.maketrans(d): a dict[int, ...] for str.translate *)
let str_maketrans fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "str.maketrans() takes no keyword arguments";
  let xs = List.map (fun a -> check_expr fs a) args in
  let rt = runtime ~fails:true ~allocates:(Some "allocates a dict") (CFunc "snakehead::str_maketrans") in
  let points s = String.fold_left (fun n c -> if Char.code c land 0xC0 = 0x80 then n else n + 1) 0 s in
  (match xs with
   | { e = Str a; _ } :: { e = Str b; _ } :: _ when points a <> points b ->
     error loc "the first two maketrans arguments must have equal length"
   | _ -> ());
  match xs with
  | [ { ty = TStr; _ }; { ty = TStr; _ } ] -> call_rt rt (TDict (TInt, TInt)) loc xs
  | [ { ty = TStr; _ }; { ty = TStr; _ }; { ty = TStr; _ } ] -> call_rt rt (TDict (TInt, TUnion [ TInt; TNone ])) loc xs
  | [ { ty = TDict ((TStr | TInt), v); _ } ] when translate_value v -> call_rt rt (TDict (TInt, v)) loc xs
  | _ -> error loc "str.maketrans() takes two or three strs, or a dict with int or str keys and int, str or None values"

(* One replacement field of an f-string or str.format(): the value with its conversion (!r,
   !s) and spec, written out (checked here as CPython would check it) or made when the program
   runs (checked then). *)
let format_field (loc : A.loc) (v' : expr) conv spec : fpart =
  match spec with
  | `Lit s when dyn_any [ v' ] && conv <> 114 && conv <> 115 -> FValue (dyn ("format:" ^ s) TStr v'.loc [ v' ])
  | `None when dyn_any [ v' ] && conv <> 114 && conv <> 115 -> FValue (dyn "format:" TStr v'.loc [ v' ])
  | `Dyn parts when dyn_any [ v' ] ->
    let v' = if conv = 114 || conv = 115 then dyn (if conv = 114 then "repr" else "str") TStr v'.loc [ v' ] else v' in
    FValue (dyn_to loc ~target:TStr (dyn "builtin:format" TAny loc [ v'; mk (Format parts) TStr loc ]))
  | _ ->
  (* an Any of dynamic code: its str() or repr(), formatted as a str (without either, format()'s:
     a class's __format__) *)
  let v', conv = if dyn_any [ v' ] then (dyn (if conv = 114 then "repr" else if conv = 115 then "str" else "format:") TStr v'.loc [ v' ], 0) else (v', conv) in
  let v', conv = match as_text ~as_repr:(conv = 114) v' with
    | x when x == v' -> (v', conv)
    | x -> (dyn (if conv = 114 then "repr" else if conv = 115 then "str" else "format:") TStr x.loc [ x ], 0) in
  no_any v' "formatting it";
  (* an exception (or None) formats as the str of its str() or repr() (SPEC.md 4.2) *)
  let v', conv = if exc_class v'.ty <> None then (exc_text ~repr:(conv = 114) loc v', 0) else (v', conv) in
  (* !r: repr (quotes a str; the same text for numbers); !s: str, as without a conversion *)
  let v' = match v'.ty with
    | TStr | TEnum _ | TUnion _ | TClass _ | TTuple _ | TVar _ when conv = 114 -> printable_check ~as_repr:true loc v'.ty; call_builtin_ ReprOf TStr v'.loc [ v' ] [ 0 ]
    | _ -> v' in
  (* with a spec, !s and !r format the converted str, not the value: f"{True!s:>5}" is " True",
     f"{5!r:3}" is left-aligned *)
  let v' = match (spec, v'.ty) with
    (* (and without a spec, where the value may be an object, whose own __format__ is not asked then) *)
    | `None, (TClass _ | TVar _ | TUnion _ | TOptional _) when conv = 115 -> str_builtin loc v'
    | `None, TOptional _ when conv = 114 -> repr_of loc v'
    | `None, _ | _, TStr -> v'
    | _ when conv = 115 -> str_builtin loc v'
    | _ when conv = 114 -> repr_of loc v'
    | _ -> v' in
  (* with a spec an IntEnum or StrEnum member formats as its value, as in CPython *)
  let v' = if spec <> `None then enum_as_value v' else v' in
  (* a u64 with a spec: formatted as itself, its whole range *)
  let as_u64 (v : expr) = match v.e with Widen ({ ty = TFixed k; _ } as x) when past_int k -> x | _ -> v in
  let fn () = match v'.ty with
    | TInt when as_u64 v' != v' -> if (as_u64 v').ty = TFixed I64 then "snakehead::format_i64" else "snakehead::format_u64"
    | TInt -> "snakehead::format_int" | TFloat -> "snakehead::format_float"
    | TStr -> "snakehead::format_str" | TBool -> "snakehead::format_bool"
    | t -> error loc "a format spec on a %s is not supported yet" (ty_name t) in
  (* an object whose class has a __format__ of its own (or an inherited one): it takes the spec *)
  let own_format = match v'.ty with TClass c -> find_method c "__format__" | _ -> None in
  match spec with
  | `None ->
    if own_format = None then printable_check loc v'.ty;
    FValue (via_format v')
  | (`Lit _ | `Dyn _) when own_format <> None ->
    let spec = match spec with `Lit s -> mk (Str s) TStr v'.loc | `Dyn parts -> mk (Format parts) TStr v'.loc | `None -> assert false in
    FValue (mk (Call (Method (Option.get own_format), [ v'; spec ], [ 0; 1 ])) TStr loc)
  | `Lit s ->
    (* Python's format-spec mini-language, checked here as CPython would check it *)
    let generic () =
      let fn = fn () in
      (match Format_parse.spec_error v'.ty s with Some why -> error loc "format spec %S: %s" s why | None -> ());
      FValue (call_rt_ (runtime ~allocates:(Some "allocates a str") (CFunc fn)) TStr v'.loc [ as_u64 v'; mk (Str s) TStr v'.loc ] [ 0; 1 ]) in
    if String.length s >= 3 && s.[0] = '.' && s.[String.length s - 1] = 'f' then begin
      let digits = String.sub s 1 (String.length s - 2) in
      if String.for_all (fun c -> c >= '0' && c <= '9') digits then begin
        (* the fixed-point fast path, for a small precision; a larger one is CPython's too *)
        if v'.ty <> TFloat && v'.ty <> TInt then error loc "the format .Nf needs a number";
        (* CPython's limit is sys.maxsize, the largest Int64 *)
        if Int64.of_string_opt digits = None then error loc "Too many decimal digits in format string";
        match int_of_string_opt digits with
        | Some n when n <= 100 -> FFixed (to_float v', n)
        | _ -> generic ()
      end else generic ()
    end else generic ()
  | `Dyn parts ->
    (* the value first, then the spec's fields, as CPython evaluates them; an invalid spec is
       CPython's ValueError *)
    let fn = fn () in
    FValue (call_rt_ (runtime ~fails:true ~allocates:(Some "allocates a str") (CFunc fn)) TStr v'.loc [ as_u64 v'; mk (Format parts) TStr v'.loc ] [ 0; 1 ])

(* The keyword arguments of a str method as positional ones (split(maxsplit=1) is
   split(None, 1)); a skipped sep of split is None. *)
let str_kw_args loc attr (args : A.expr list) (kws : A.keyword list) =
  let names = match attr with
    | "split" | "rsplit" -> [ "sep"; "maxsplit" ]
    | "splitlines" -> [ "keepends" ]
    | "expandtabs" -> [ "tabsize" ]
    | "replace" -> [ "old"; "new"; "count" ]
    | _ -> if kws = [] then [] else error loc "str.%s() takes no keyword arguments here" attr in
  if kws = [] then args
  else begin
    let slots = Array.make (List.length names) None in
    if List.length args > Array.length slots then error loc "str.%s() takes at most %d arguments" attr (Array.length slots);
    List.iteri (fun i a -> slots.(i) <- Some a) args;
    List.iter (fun (k : A.keyword) ->
        match Option.bind k.arg (fun n -> List.find_index (( = ) n) names) with
        | Some i when slots.(i) = None -> slots.(i) <- Some k.value
        | Some _ -> error k.kloc "argument given twice"
        | None -> error k.kloc "str.%s() has no keyword argument %s" attr (Option.value k.arg ~default:"**")) kws;
    let last = ref (-1) in
    Array.iteri (fun i s -> if s <> None then last := i) slots;
    List.init (!last + 1) (fun i ->
        match slots.(i) with
        | Some a -> a
        | None when i = 0 && (attr = "split" || attr = "rsplit") -> A.mk (A.Constant A.None_) loc
        | None -> error loc "str.%s(): argument %s is missing" attr (List.nth names i))
  end

(* {0.x} and {0[k]} in a str.format() template: an attribute, or an item (an int index of a
   list, a tuple or a str, or a key of a dict: an int where the key is digits, as CPython
   reads it, a str otherwise). *)
let format_lookup fs loc (x : expr) = function
  | `Attr a ->
    let x = unwiden x in
    let a = match x.ty with TClass c | TOptional (TClass c) -> ensure_fields fs.menv c ~reader:fs; seen_of c a | _ -> a in
    widen (field_access fs loc x a)
  | `Key k ->
    let x = unwiden x in
    let index = if String.for_all (fun c -> c >= '0' && c <= '9') k then int_of_string_opt k else None in
    let r = match (x.ty, index) with
      | TList t, Some i -> mk (Index (x, mk (Int (Int64.of_int i)) TInt loc)) t loc
      | TStr, Some i -> mk (Index (x, mk (Int (Int64.of_int i)) TInt loc)) TStr loc
      | TTuple ts, Some i ->
        if i >= List.length ts then error loc "tuple index out of range";
        tuple_item loc x i
      | TDict (TInt, v), Some i -> mk (Index (x, mk (Int (Int64.of_int i)) TInt loc)) v loc
      | TDict (TStr, v), None -> mk (Index (x, mk (Str k) TStr loc)) v loc
      | TDict (TStr, _), Some _ -> error loc "the key [%s] is an int in a format field, and this dict's keys are strs" k
      | t, _ -> error loc "the lookup [%s] in a format field on a %s is not supported" k (ty_name t) in
    widen r

(* The text of a format's parts, after the statements [pre] that bind its arguments. *)
let formatted loc pre parts =
  let text = mk (Format parts) TStr loc in
  if pre = [] then text
  else begin
    let res = new_var Hidden.formatted TStr in
    res.cname_ <- Hidden.formatted_cpp loc;
    mk (Comp (pre @ [ mk_stmt (Assign (res, text)) loc ], res)) TStr loc
  end

(* "...".format(args): the template's fields as an f-string's, its numbered ({0}, {}) and
   named ({x}) fields taking the arguments. The arguments are evaluated first, once each, in
   order (hidden locals where they could have effects), as CPython evaluates them before
   formatting. *)
let str_format fs loc (tmpl : string) (args : A.expr list) (kws : A.keyword list) =
  let simple (x : expr) = match x.e with Local _ | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> true | _ -> false in
  let pre = ref [] in
  let bind k (x : expr) =
    if simple x && not (match x.e with Local v -> module_var fs v | _ -> false) then x
    else begin
      let v = new_var (Hidden.arg k) x.ty in
      v.cname_ <- Hidden.arg_cpp k loc;
      pre := !pre @ [ mk_stmt (Assign (v, x)) loc ];
      mk (Local v) x.ty x.loc
    end in
  let positional = List.mapi (fun k a -> bind k (unwiden (check_expr fs a))) args in
  let named = List.mapi (fun k (kw : A.keyword) ->
      match kw.arg with
      | Some n -> (n, bind (List.length args + k) (unwiden (check_expr fs kw.value)))
      | None -> error kw.kloc "** arguments are not supported") kws in
  let positional k =
    match List.nth_opt positional k with Some x -> widen x | None -> error loc "Replacement index %d out of range for positional args tuple" k in
  let named name =
    match List.assoc_opt name named with
    | Some x -> widen x
    | None -> error loc "no keyword argument %s for the field {%s}" name name in
  let parts =
    Format_parse.str_format loc tmpl ~positional ~named ~lit:(fun s -> FLit s) ~lookup:(format_lookup fs loc)
      ~field:(format_field loc) in
  formatted loc !pre parts

(* "...".format_map(d): the template's named fields are d's items (a KeyError where d has
   none); d is evaluated once, first. *)
let str_format_map fs loc (tmpl : string) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "format_map() takes no keyword arguments";
  let d = match args with [ a ] -> unwiden (check_expr fs a) | _ -> error loc "format_map() takes exactly one argument" in
  let v = match d.ty with
    | TDict (TStr, v) -> v
    | t -> error d.loc "format_map() takes a dict[str, ...] here, not a %s" (ty_name t) in
  let pre, d = bind_once fs loc 0 d in
  let positional _ = error loc "Format string contains positional fields" in
  let named name = widen (mk (Index (d, mk (Str name) TStr loc)) v loc) in
  let parts =
    Format_parse.str_format loc tmpl ~positional ~named ~lit:(fun s -> FLit s) ~lookup:(format_lookup fs loc)
      ~field:(format_field loc) in
  formatted loc pre parts

(* fmt % args with a literal fmt: each conversion as the f-string field it amounts to, the
   arguments in order (a tuple literal, or one value). CPython's TypeErrors for a wrong count
   or type are errors here. *)
let percent_format fs loc (fmt : string) (b : expr) : expr =
  (* the arguments: a tuple's items (written out, or read from a tuple value evaluated once), a
     dict's for %(name) conversions, or the one value *)
  let keyed = ref false and positional = ref false in
  ignore (Format_parse.percent loc fmt ~lit:(fun _ -> false) ~conversion:(fun (c : Format_parse.conversion) ->
      if c.key <> None then keyed := true else positional := true; false));
  if !keyed && !positional then error loc "%%(name) conversions mixed with positional ones are not supported";
  let pre = ref [] in
  let mapping, args = match (b.e, b.ty) with
    | _, TDict (TStr, v) when !keyed ->
      let p, d = bind_once fs loc 0 b in
      pre := p;
      (Some (d, v), [])
    | _ when !keyed -> error b.loc "format requires a mapping (a dict[str, ...] here)"
    | TupleLit xs, _ -> (None, xs)
    | _, TTuple ts ->
      let p, t = bind_once fs loc 0 b in
      pre := p;
      (None, List.mapi (fun k _ -> tuple_item b.loc t k) ts)
    | _ -> (None, [ b ]) in
  (* a * width or precision takes an argument before the value: the arguments are evaluated
     first, in order, as CPython builds the tuple before formatting *)
  let stars = ref false in
  ignore (Format_parse.percent loc fmt ~lit:(fun _ -> false) ~conversion:(fun (c : Format_parse.conversion) ->
      if c.star_width || c.star_precision then stars := true; false));
  (* so are they where the text of one that is not the last may run the program's code, but for a format that CPython
     compiles as an f-string *)
  let in_turn = match b.e with TupleLit xs -> Format_parse.as_fstring fmt = Some (List.length xs) | _ -> false in
  (match List.rev args with _ :: before when not in_turn && List.exists (fun (x : expr) -> Runtime_calls.runs_text x.ty) before -> stars := true | _ -> ());
  let args =
    if not !stars then args
    else List.mapi (fun k x -> let p, x = bind_once fs loc (k + 1) x in pre := !pre @ p; x) args in
  let rest = ref args in
  let next () = match !rest with x :: r -> rest := r; x | [] -> error loc "not enough arguments for format string" in
  let conversion (cv : Format_parse.conversion) =
    let c = cv.conv and spec = cv.spec and precision = cv.precision in
    let star_arg what =
      let w = widen (next ()) in
      if w.ty <> TInt then error w.loc "* wants int (the %s), not %s" what (ty_name w.ty);
      w in
    let width = if cv.star_width then Some (star_arg "width") else None in
    let prec = if cv.star_precision then Some (star_arg "precision") else None in
    let x = match (mapping, cv.key) with
      | Some (d, v), Some k -> widen (mk (Index (d, mk (Str k) TStr loc)) v loc)
      | _ -> widen (next ()) in   (* a tuple's u8 item: read as an int, as %d reads it *)
    (* the spec: written out, or made when the program runs from the * arguments *)
    let dyn_spec ty =
      if width = None && prec = None then None
      else begin
        let int_of d = function Some (e : expr) -> e | None -> mk (Int d) TInt loc in
        let number what s = match Int64.of_string_opt s with Some n -> n | None -> error loc "%s too big" what in
        let lit_width = if cv.width = "" then 0L else number "width" cv.width in
        let lit_prec = match precision with Some p when p <> "" -> number "precision" p | _ -> 0L in
        let spec = call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::percent_spec")) TStr loc
            [ mk (Str cv.flags) TStr loc; mk (Str (String.make 1 c)) TStr loc; mk (Str ty) TStr loc;
              int_of lit_width width; mk (Bool (precision <> None)) TBool loc; int_of lit_prec prec ] in
        Some (`Dyn [ FValue spec ])
      end in
    let num_spec t = match dyn_spec (String.make 1 t) with Some s -> s | None -> `Lit (spec ^ String.make 1 t) in
    match c with
    | 'd' | 'i' | 'u' ->
      if precision <> None then error loc "a precision with %%%c is not supported yet" c;
      let x = match x.ty with
        | TInt | TBool -> x
        | TFloat -> call_builtin FloatToInt TInt x.loc [ x ]
        | t -> error x.loc "%%%c format: a real number is required, not %s" c (ty_name t) in
      format_field loc x 0 (num_spec 'd')
    | 'x' | 'X' | 'o' ->
      if precision <> None then error loc "a precision with %%%c is not supported yet" c;
      (match x.ty with TInt | TBool -> () | t -> error x.loc "%%%c format: an integer is required, not %s" c (ty_name t));
      format_field loc x 0 (num_spec c)
    | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' ->
      let x = match x.ty with
        | TInt -> to_float x
        | TFloat -> x
        | t -> error x.loc "%%%c format: a real number is required, not %s" c (ty_name t) in
      format_field loc x 0 (num_spec c)
    | 's' | 'r' | 'c' ->
      let text = match c with
        | 's' -> str_of x.loc x
        | 'r' -> repr_of x.loc x
        | _ -> (match x.ty with
            (* not chr(): CPython's %c raises OverflowError past the range, as format(n, "c") *)
            | TInt -> call_rt (runtime ~fails:true ~allocates:(Some "allocates a str") (CFunc "snakehead::percent_chr")) TStr x.loc [ x ]
            | t -> error x.loc "%%c of a %s is not supported yet (of an int it is)" (ty_name t)) in
      (match dyn_spec "" with
       | Some s -> format_field loc text 0 s
       | None -> if spec = "" then FValue text else format_field loc text 0 (`Lit spec))
    | 'a' -> error loc "%%a is not supported"
    | _ -> error loc "unsupported format character '%s'" cv.shown in
  let parts = Format_parse.percent loc fmt ~lit:(fun s -> FLit s) ~conversion in
  if !rest <> [] && Option.is_none mapping then error loc "not all arguments converted during string formatting";
  formatted loc !pre parts
