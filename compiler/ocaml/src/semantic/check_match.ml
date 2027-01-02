(* SPDX-License-Identifier: MIT *)
(* Checking match statements (PEP 634). *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_classes
open Check_assign
module A = H1.Tree
module W = H1.Walk

(* A step of a case's pattern, in order: a test of the subject, or a statement naming a part of
   it, true for a capture (bound only once every test passed) and false for a hidden local that
   later tests read. *)
type mstep = MTest of A.expr | MLet of A.stmt * bool

(* The statements a case's steps are: each run of tests an `if` around the steps after it,
   [inner] where every test passed. A | pattern's flag is tested by itself, for the narrowing
   recorded with it (match_narrowing) and for Defassign, which follows it. *)
let nest_steps (steps : mstep list) (inner : A.stmt list) (l : A.loc) =
  let flag (e : A.expr) = match e.desc with A.Name (n, _) -> Hidden.is_matched_alt n | _ -> false in
  let rec nest = function
    | [] -> inner
    | MLet (s, _) :: r -> s :: nest r
    | MTest e :: r when flag e -> [ a_if e (nest r) [] l ]
    | (MTest _ :: _) as r ->
      let rec take acc = function MTest e :: r when not (flag e) -> take (e :: acc) r | r -> (List.rev acc, r) in
      let ts, r = take [] r in
      [ a_if (a_and ts l) (nest r) [] l ] in
  nest steps

(* Whether a pattern always matches a value of its subject's type (once its class tests pass):
   captures and wildcards. *)
let rec irrefutable (p : A.pattern) =
  match p.p with
  | A.MatchAs (None, _) -> true
  | A.MatchAs (Some q, _) -> irrefutable q
  | A.MatchOr qs -> List.exists irrefutable qs
  | _ -> false

(* A match with a case for each member of the Enum of dynamic code that its subject's hint names: no value
   goes past it, which a last case says (a typed Enum's cases are known to cover it by its type). *)
let covering_match fs (subject : A.expr) (cases : A.match_case list) =
  let subject_class = match subject.desc with
    | A.Name (n, _) when dynamic_now () -> (match lookup_local fs n with Some { vty = TClass c; _ } -> Some c | _ -> None)
    | _ -> None in
  match Option.bind subject_class (fun c -> if Dynamic.is_flag_class c then None else Option.map (fun ms -> (c, ms)) (Dynamic.enum_members c)) with
  | None -> cases
  | Some (c, members) ->
    let rec covered (p : A.pattern) = match p.p with
      | A.MatchValue { desc = A.Attribute (b, x); _ } when (match Option.bind (W.dotted_name b) (global_of fs) with Some (GClass k) -> k == c | _ -> false) -> Option.to_list (List.assoc_opt x members)
      | A.MatchOr qs -> List.concat_map covered qs
      | A.MatchAs (Some q, _) -> covered q
      | _ -> [] in
    let seen = List.concat_map (fun (k : A.match_case) -> if k.guard = None then covered k.pattern else []) cases in
    if List.exists (fun (k : A.match_case) -> k.guard = None && irrefutable k.pattern) cases || not (List.for_all (fun (_, m) -> List.mem m seen) members) then cases
    else
      let l = (List.nth cases (List.length cases - 1)).pattern.ploc in
      cases @ [ { A.pattern = { A.p = A.MatchAs (None, None); ploc = l }; guard = None;
                  mbody = [ { A.s = A.Raise (Some (A.mk (A.Name ("AssertionError", A.Made)) l), None); sloc = l } ] } ]

(* Whether a module of the program's own is dynamic code, whose values of any type (a deque, a range, a dict of int
   keys) an object of typed code may then hold; what stdlib/'s dynamic modules (json, copy) give typed code is none *)
let own_dynamic_modules () = Hashtbl.fold (fun m () own -> own || not (Stdmods.is_std_module m)) Types.dynamic_mods false

(* A match statement being checked: what its cases are made into statements with *)
type matching = {
  fs : Context.fscope;  (** the scope it is in *)
  guarded : A.loc list ref;  (** whether a case has a guard *)
  tuple_elems : (string, string list) Hashtbl.t;  (** the hidden locals that hold a tuple subject's elements, by its name *)
}

(* a name of the module for a union's member, for the isinstance() test of it *)
let global_name (mt : matching) pred (l : A.loc) what =
  let { fs; _ } = mt in
  let ks = Hashtbl.fold (fun k g acc -> if pred g && global_of fs k <> None then k :: acc else acc) fs.menv.globals [] in
  match List.sort compare ks with k :: _ -> a_name k l | [] -> error l "%s has no name in this module" what

(* A type as the second argument of isinstance() *)
let type_expr (mt : matching) (m : ty) (l : A.loc) =
  match m with
  | TInt -> a_name "int" l | TFloat -> a_name "float" l | TBool -> a_name "bool" l | TStr -> a_name "str" l
  | TList _ -> a_name "list" l | TDict _ -> a_name "dict" l | TTuple _ | TTupleOf _ -> a_name "tuple" l | TSet _ -> a_name "set" l | TFrozenSet _ -> a_name "frozenset" l
  | TClass c -> global_name mt (function GClass d -> d == c | _ -> false) l c.cname
  | TEnum en -> global_name mt (function GEnum e -> e == en | _ -> false) l en.ename
  | t -> error l "a pattern testing for a %s is not supported" (ty_name t)

(* None, at the place [l] *)
let none (l : A.loc) = A.mk (A.Constant A.None_) l

(* isinstance(path, t) *)
let isinstance (mt : matching) path t (l : A.loc) = a_call (own_builtin mt.fs "isinstance") [ path; t ] l

(* Whether a pattern is a sequence, or whatever a case is *)
let rec top_sequence (p : A.pattern) =
  match p.p with
  | A.MatchSequence _ | A.MatchAs (None, None) -> true
  | A.MatchOr qs -> List.for_all top_sequence qs
  | _ -> false

(* Whether an element of a display is starred *)
let starred (e : A.expr) = match e.desc with A.Starred _ -> true | _ -> false

(* -- a pattern's steps, for a part of the subject ([path]) of type [ty] *)
let rec compile (mt : matching) (path : A.expr) (ty : ty) (p : A.pattern) : mstep list =
  let l = p.ploc in
  match p.p with
  | A.MatchAs (None, None) -> []
  | A.MatchAs (None, Some n) -> [ MLet (a_assign n path l, true) ]
  | A.MatchAs (Some q, n) -> compile mt path ty q @ (match n with Some n -> [ MLet (a_assign n path l, true) ] | None -> [])
  | A.MatchOr qs ->
    let names q = List.sort_uniq compare (W.pattern_names q) in   (* (a | inside: its names once) *)
    let first = names (List.hd qs) in
    List.iter (fun (q : A.pattern) -> if names q <> first then error q.ploc "alternative patterns bind different names") qs;
    let compiled = List.map (fun q -> (q, compile mt path ty q)) qs in
    (* a name is read again under its alternative's tests, which narrow the subject for it; of
       several tests, their failing narrows nothing for the alternatives after *)
    let several (_, steps) =
      let tests = List.filter_map (function MTest e -> Some e | MLet _ -> None) steps in
      List.length tests > 1
      && List.exists (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Name ("isinstance", _); _ }, _, _) | A.Compare (_, [ A.IsNot ], _) -> true
          | _ -> false) tests in
    let retold = first = [] || not (List.exists several compiled) in
    if (not retold) || List.exists (fun (_, steps) -> List.exists takes_apart steps) compiled then alternatives mt path ty compiled first l
    else
    (* each alternative: its tests, and the value of each name it binds *)
    let alts = List.map (fun ((_ : A.pattern), steps) ->
        let tests = List.filter_map (function MTest e -> Some e | MLet _ -> None) steps in
        let binds = List.filter_map (function
            | MTest _ -> None
            | MLet ({ s = A.Assign ([ { desc = A.Name (n, _); _ } ], v); _ }, true) -> Some (n, v)
            | MLet _ -> assert false (* takes_apart *)) steps in
        (tests, binds)) compiled in
    let rec upto = function
      | [] -> []
      | (([], _) as a) :: _ -> [ a ]   (* an irrefutable alternative: the later ones never run *)
      | a :: rest -> a :: upto rest in
    let alts = upto alts in
    let test = if List.exists (fun (ts, _) -> ts = []) alts then [] else [ MTest (a_or (List.map (fun (ts, _) -> a_and ts l) alts) l) ] in
    (* a name takes its value from the first alternative that matched (its tests again: they
       are pure) *)
    let value n =
      let rec chain = function
        | [] -> assert false
        | [ (_, bs) ] -> List.assoc n bs
        | (ts, bs) :: rest -> A.mk (A.IfExp (a_and ts l, List.assoc n bs, chain rest)) l in
      chain alts in
    test @ List.map (fun n -> MLet (a_assign n (value n) l, true)) first
  | A.MatchValue e -> value_test mt path ty e l
  | A.MatchSingleton c -> singleton_test mt path ty c l
  | A.MatchClass (ce, ps, kws, kps) -> class_pattern mt path ty ce ps kws kps l
  | A.MatchSequence ps -> sequence_pattern mt path ty ps l
  | A.MatchMapping (ks, ps, rest) -> mapping_pattern mt path ty ks ps rest l
  | A.MatchStar _ -> error l "a starred name is only allowed in a sequence pattern"

(* a step an alternative of a | pattern cannot test again to choose a name's value: a part of
   the subject held in a local, or a tuple unpacked into the captures *)
and takes_apart = function
  | MTest _ | MLet ({ s = A.Assign ([ { desc = A.Name _; _ } ], _); _ }, true) -> false
  | MLet _ -> true

(* alternatives that take parts out, `TList(TInt()) | TFun(_, TInt())`: a flag, set by the
   first that matches (`if not flag:` around each after it); the names it binds are held in
   hidden locals until the whole pattern has matched, as CPython binds them only then *)
and alternatives (mt : matching) path ty compiled names l =
  let { fs; _ } = mt in
  let flag = Hidden.matched_alt l in
  let held n = Hidden.part ("capture_" ^ n) l in
  let set b = a_assign flag (A.mk (A.Constant (A.Bool b)) l) l in
  let rec target (t : A.expr) = match t.desc with
    | A.Name (n, _) when List.mem n names -> { t with desc = A.Name (held n, A.Made) }
    | A.Tuple ts -> { t with desc = A.Tuple (List.map target ts) }
    | _ -> t in
  let alternative ((q : A.pattern), steps) =
    let captures, steps = List.partition (function MLet (_, true) -> true | _ -> false) steps in
    let captures = List.map (function
        | MLet ({ A.s = A.Assign (ts, v); sloc }, _) -> { A.s = A.Assign (List.map target ts, v); sloc }
        | _ -> assert false) captures in
    nest_steps steps (captures @ [ set true ]) q.ploc in
  let rec chain first = function
    | [] -> []
    | alt :: rest ->
      let body = alternative alt in
      (if first then body else [ a_if (A.mk (A.UnaryOp (A.Not, a_name flag l)) l) body [] l ])
      @ (if List.exists (function MTest _ -> true | _ -> false) (snd alt) then chain false rest else []) in
  let test = a_name flag l in
  (* the members of the subject some alternative takes, where the subject is a local already *)
  (match path.desc with
   | A.Name (n, _) when lookup_local fs n <> None -> (
     let left = List.sort_uniq compare (List.concat_map (fun (q, _) -> taken mt ty q) compiled) in
     match (narrow_key (check_expr fs path), ty) with
     | Some id, (TUnion _ | TOptional _) ->
       let ts = match ty with TUnion ts -> ts | TOptional t -> [ t; TNone ] | _ -> [] in
       (match List.filter (fun m -> List.mem (ty_name m) left) ts with
        | [ m ] when m <> TNone -> match_narrowing := (test, [ (id, m) ]) :: !match_narrowing
        | ms when List.length ms > 1 && List.length ms < List.length ts ->
          match_narrowing := (test, [ (id, TUnion ms) ]) :: !match_narrowing
        | _ -> ())
     | _ -> ())
   | _ -> ());
  List.map (fun s -> MLet (s, false)) (set false :: chain true compiled)
  @ MTest test :: List.map (fun n -> MLet (a_assign n (a_name (held n) l) l, true)) names

(* the members of the union [ty] a pattern may match (all of them where it does not say) *)
and taken (mt : matching) ty (q : A.pattern) =
  let { fs; _ } = mt in
  let ms = match ty with TUnion ts -> ts | TOptional t -> [ t; TNone ] | _ -> [] in
  match q.p with
  | A.MatchAs (Some q, _) -> taken mt ty q
  | A.MatchOr qs -> List.concat_map (taken mt ty) qs
  | A.MatchClass ({ desc = A.Name (n, _); _ }, _, _, _) when (match global_of fs n with Some (GClass _) -> true | _ -> false) ->
    List.filter_map (fun m -> match (global_of fs n, m) with
        | Some (GClass d), TClass c when subclass (generic_of c) d || subclass d (generic_of c) -> Some (ty_name m)
        | _ -> None) ms
  | _ -> List.map ty_name ms

(* a pattern of a part of the subject: tested on a hidden local holding that part where the
   tests need a local (to narrow it) *)
and sub (mt : matching) (path : A.expr) ty (q : A.pattern) what =
  let rec needs (q : A.pattern) =
    match q.p with
    | A.MatchAs (None, _) | A.MatchStar _ -> false
    | A.MatchAs (Some q, _) -> needs q
    | A.MatchOr qs -> List.exists needs qs
    | A.MatchValue _ | A.MatchSingleton _ -> (match ty with TUnion _ | TOptional _ -> true | _ -> false)
    | A.MatchClass _ | A.MatchSequence _ | A.MatchMapping _ -> true in
  match path.desc with
  | A.Name _ -> compile mt path ty q
  | _ when not (needs q) -> compile mt path ty q
  | _ ->
    let t = Hidden.part what q.ploc in
    MLet (a_assign t path q.ploc, false) :: compile mt (a_name t q.ploc) ty q

(* A value's pattern: the subject's part is equal to it, where it can be *)
and value_test (mt : matching) path ty (e : A.expr) l =
  let { fs; _ } = mt in
  let tv = (check_expr fs e).ty in
  let eq = a_cmp path A.Eq e l in
  match ty with
  | TUnion ts ->
    let ms = List.filter (fun m -> equal_ty m tv || (m = TFloat && tv = TInt) || (m = TInt && tv = TFloat)) ts in
    if ms = [] then error l "this value (a %s) never matches a %s" (ty_name tv) (ty_name ty);
    [ MTest (a_or (List.map (fun m -> a_and [ isinstance mt path (type_expr mt m l) l; eq ] l) ms) l) ]
  | TOptional _ -> [ MTest (a_and [ a_cmp path A.IsNot (none l) l; eq ] l) ]
  | _ -> [ MTest eq ]

(* The patterns None, True and False *)
and singleton_test (mt : matching) path ty (c : A.constant) l =
  match c with
  | A.None_ -> (
    match ty with
    | TOptional _ -> [ MTest (a_cmp path A.Is (none l) l) ]
    | TUnion ts when List.exists (( = ) TNone) ts -> [ MTest (a_cmp path A.Is (none l) l) ]
    | TNone -> []
    | TAny -> [ MTest (a_cmp path A.Is (none l) l) ]
    | t -> error l "None never matches a %s" (ty_name t))
  | A.Bool b -> (
    (* by identity: only a bool is True or False *)
    let test = if b then path else A.mk (A.UnaryOp (A.Not, path)) l in
    match ty with
    | TBool -> [ MTest test ]
    | TUnion ts when List.exists (( = ) TBool) ts -> [ MTest (a_and [ isinstance mt path (a_name "bool" l) l; test ] l) ]
    | TAny -> [ MTest (a_and [ isinstance mt path (a_name "bool" l) l; test ] l) ]
    | t -> error l "%s matches only a bool, never a %s" (if b then "True" else "False") (ty_name t))
  | _ -> error l "this literal pattern is not supported"

(* C(p, .., k=q): its class tested, then a pattern for each attribute *)
and class_pattern (mt : matching) path ty (ce : A.expr) ps kws kps l =
  let { fs; guarded; _ } = mt in
  let n = match ce.desc with A.Name (n, _) -> n | _ -> error ce.loc "a class pattern names a class" in
  let builtin_types = [ "int"; "float"; "str"; "bool"; "bytes"; "bytearray"; "list"; "dict"; "tuple"; "set"; "frozenset" ] in
  let matches_builtin m =
    match (n, m) with
    | "int", TInt | "float", TFloat | "bool", TBool | "str", TStr | "list", TList _ | "dict", TDict _
    | "bytes", TBytes | "bytearray", TByteArray
    | "tuple", (TTuple _ | TTupleOf _) | "set", TSet _ | "frozenset", TFrozenSet _ -> true
    | _ -> false in
  let self_sub ty' =
    (* int(x), Color(c): the one positional pattern matches the subject itself *)
    if kws <> [] then error l "%s() takes no keyword sub-patterns" n;
    match ps with
    | [] -> []
    | [ q ] -> compile mt path ty' q
    | _ -> error l "%s() accepts one positional sub-pattern" n in
  match global_of fs n with
  | None when List.mem n builtin_types && builtin_name fs n ->
    let tests, ty' =
      match ty with
      | TUnion ts -> (
        match List.filter matches_builtin ts with
        | [ m ] -> ([ MTest (isinstance mt path ce l) ], m)
        | [] -> error l "%s() never matches a %s" n (ty_name ty)
        | _ -> error l "%s() of a %s, which has several such members, is not supported" n (ty_name ty))
      | t when matches_builtin t -> ([], t)
      | TAny -> (
        (* the box's tag, as isinstance tests it (an int pattern matches a bool too) *)
        match n with
        (* (dynamic code's capture may be bound to another type by another case) *)
        | _ when dynamic_now () -> ([ MTest (isinstance mt path ce l) ], TAny)
        | "int" -> ([ MTest (isinstance mt path ce l) ], TInt)
        | "float" -> ([ MTest (isinstance mt path ce l) ], TFloat)
        | "bool" -> ([ MTest (isinstance mt path ce l) ], TBool)
        | "str" -> ([ MTest (isinstance mt path ce l) ], TStr)
        | "list" -> ([ MTest (isinstance mt path ce l) ], TList TAny)
        | "dict" -> ([ MTest (isinstance mt path ce l) ], if dynamic_now () then TAny else TDict (TStr, TAny))
        | "bytes" when not (dynamic_now ()) -> ([ MTest (isinstance mt path ce l) ], TBytes)
        | "bytearray" when not (dynamic_now ()) -> ([ MTest (isinstance mt path ce l) ], TByteArray)
        | "tuple" when not (dynamic_now ()) -> ([ MTest (isinstance mt path ce l) ], TTupleOf TAny)
        | _ -> error l "%s() of an Any is not supported (an Any holds no %s)" n n)
      | t -> error l "%s() never matches a %s" n (ty_name t) in
    tests @ self_sub ty'
  | Some (GEnum en) ->
    let tests, ty' =
      match ty with
      | TEnum e' when e' == en -> ([], ty)
      | TUnion ts when List.exists (function TEnum e' -> e' == en | _ -> false) ts -> ([ MTest (isinstance mt path ce l) ], TEnum en)
      | t -> error l "%s() never matches a %s" n (ty_name t) in
    tests @ self_sub ty'
  | Some (GClass d) ->
    let tests, c =
      match ty with
      | TClass c when (derives c d || generic_of c == d) -> ([], c)
      | TOptional (TClass c) when (derives c d || generic_of c == d) -> ([ MTest (a_cmp path A.IsNot (none l) l) ], c)
      (* (a Protocol's value: the object's class asked) *)
      | (TClass c | TOptional (TClass c)) when subclass d c || subclass d (generic_of c) || (is_protocol c && not d.value) -> ([ MTest (isinstance mt path ce l) ], d)
      | (TClass c | TOptional (TClass c)) when d.tparams <> [] && derives d c && ps = [] && kws = [] -> ([ MTest (isinstance mt path ce l) ], d)
      | (TClass c | TOptional (TClass c)) when derives d c && (c.tparams <> [] || List.exists has_type_var c.targs) ->
        error l "%s() on a %s, whose type arguments are type parameters, is not supported yet" n (ty_name ty)
      | TUnion ts when List.exists (function TClass m -> m == d | _ -> false) ts -> ([ MTest (isinstance mt path ce l) ], d)
      (* a generic member class: the member, with what its parameters are *)
      | TUnion ts when (match List.filter (function TClass m -> generic_of m == d | _ -> false) ts with [ _ ] -> true | _ -> false) ->
        ([ MTest (isinstance mt path ce l) ], List.find_map (function TClass m when generic_of m == d -> Some m | _ -> None) ts |> Option.get)
      (* a subclass of a member class: isinstance narrows the subject to it *)
      | TUnion ts when List.exists (function TClass m -> not m.value && subclass d (generic_of m) | _ -> false) ts -> ([ MTest (isinstance mt path ce l) ], d)
      | TAny -> ([ MTest (isinstance mt path ce l) ], d)   (* the box's descriptor, by the subtype test *)
      | t -> error l "%s() never matches a %s" n (ty_name t) in
    ensure_fields fs.menv c ~reader:fs;
    let positional =
      match ps with
      | [] -> []
      | _ when not d.dataclass && not (is_namedtuple d) ->
        error l "%s has no __match_args__ (only a dataclass or a NamedTuple has one here): match its fields by keyword, %s(name=...)" d.cname d.cname
      | _ ->
        (* a dataclass's __match_args__: the fields that its __init__ takes by position, its bases' first (with
           match_args=False, those of the dataclass above, as any attribute's); a NamedTuple's: its fields *)
        let rec own (k : cls) =
          let g = generic_of k in
          if g.dataclass && not (List.memq g !Decl.dc_no_match_args) then List.filter (fun (f : field) -> not f.fopts.fkw_only) (Decl.dc_init_fields k)
          else match k.base with Some b -> own b | None -> [] in
        let fields = if is_namedtuple d then (generic_of d).fields else own d in
        (match List.find_opt (fun (f : field) -> f.fopts.finitvar) (List.filteri (fun i _ -> i < List.length ps) fields) with
         | Some f -> error l "a positional sub-pattern of %s() that is for the InitVar %s, which the object does not have, is not supported: name the fields" d.cname f.fname
         | None -> ());
        let names = List.map (fun (f : field) -> f.fname) fields in
        let k = List.length names in
        if List.length ps > k then
          error l "%s() accepts %d positional sub-pattern%s (its __match_args__)" d.cname k (if k = 1 then "" else "s");
        List.mapi (fun i q -> (List.nth names i, q)) ps in
    let attrs = positional @ List.combine kws kps in
    let rec dup = function
      | [] -> ()
      | (a, _) :: rest ->
        (match List.assoc_opt a rest with
         | Some (q : A.pattern) -> error q.ploc "%s() matches the attribute %s twice" d.cname a
         | None -> ());
        dup rest in
    dup attrs;
    (* a field that may not be set (item 6): CPython finds no match where it is not, so the
       pattern tests its bit first (hasattr, Hir.HasField) and goes on to the next case *)
    let unset = List.filter (fun (a, _) -> match find_field c a with Some _ -> pattern_field_may_be_unset fs c a | None -> false) attrs in
    if unset <> [] then guarded := l :: !guarded;
    if dynamic_now () && Hashtbl.mem dynamic_mods d.cmod && attrs <> [] then begin
      (* dynamic code: any attribute the object has when it runs (a property, one set later) *)
      let t = Hidden.part "object" l in
      tests @ [ MLet ({ A.s = A.AnnAssign (a_name t l, Dynamic.any_ann l, Some path, true); sloc = l }, false) ]
      @ List.concat_map (fun (a, (q : A.pattern)) ->
          MTest (a_call (own_builtin fs "hasattr") [ a_name t l; A.mk (A.Constant (A.Str a)) q.ploc ] q.ploc)
          :: sub mt (A.mk (A.Attribute (a_name t l, a)) q.ploc) TAny q a) attrs
    end else
    (* an Any's test leaves the subject an Any's read: the object in a hidden local, which
       hasattr() takes *)
    let path, held = match ty with
      | TAny when unset <> [] ->
        let t = Hidden.part "object" l in
        (a_name t l, [ MLet (a_assign t path l, false) ])
      | _ -> (path, []) in
    tests @ held
    @ List.concat_map (fun (a, (q : A.pattern)) ->
        match find_field c a with
        | Some _ when has_class_value c a -> error q.ploc "a class pattern on %s, an attribute of the class %s that objects are given too, is not supported yet: test it in a guard" a c.cname
        | Some f ->
          if List.mem_assoc a unset then
            MTest (a_call (own_builtin fs "hasattr") [ path; A.mk (A.Constant (A.Str a)) q.ploc ] q.ploc)
            :: sub mt (A.mk (A.Attribute (path, a)) q.ploc) (member_ty c f.fty) q a
          else begin
            (* taken as always set: Unset.pattern_reads checks that it is, once every class is
               known (a subclass in a module checked later may skip an __init__) *)
            Hashtbl.replace pattern_fields (!Syntax.Diag.file, q.ploc) ();
            sub mt (A.mk (A.Attribute (path, a)) q.ploc) (member_ty c f.fty) q a
          end
        | None -> error q.ploc "%s has no field %s (a class pattern matches fields)" c.cname a) attrs
  | Some _ -> error ce.loc "%s is not a class" n
  | None -> error ce.loc "unknown class %s" n

(* [p, .., *rest]: its length tested, then a pattern for each element *)
and sequence_pattern (mt : matching) path ty ps l =
  let { fs; tuple_elems; _ } = mt in
  let indexed = List.mapi (fun i q -> (i, q)) ps in
  let star = List.filter_map (fun (i, (q : A.pattern)) -> match q.p with A.MatchStar nm -> Some (i, nm) | _ -> None) indexed in
  if List.length star > 1 then error l "a sequence pattern has one starred name at most";
  let n = List.length ps in
  let k = match star with [ (k, _) ] -> k | _ -> n in
  let whole = path in
  let path = if ty = TAny && not (dynamic_now ()) then a_name (Hidden.part "sequence" l) l else path in
  let tests, ty' =
    match ty with
    | TList _ | TTuple _ | TTupleOf _ -> ([], ty)
    | TAny when not (dynamic_now ()) ->
      (* of what an object holds in typed code a list and a tuple are sequences: held as a list[Any] *)
      if own_dynamic_modules () then
        error l "a sequence pattern on an object, in a program with a module of its own of dynamic code, is not supported yet: a deque or a range of theirs matches in CPython (test isinstance(x, list) first)";
      let is n = isinstance mt whole (a_name n l) l in
      let as_list = A.mk (A.IfExp (is "list", whole, A.mk (A.IfExp (is "tuple", a_call (own_builtin fs "list") [ whole ] l, A.mk (A.List []) l)) l)) l in
      ([ MTest (a_or [ is "list"; is "tuple" ] l); MLet (a_assign (Hidden.part "sequence" l) as_list l, false) ], TList TAny)
    | TUnion ts -> (
      match List.filter (function TList _ | TTuple _ | TTupleOf _ -> true | _ -> false) ts with
      | [ m ] -> ([ MTest (isinstance mt path (type_expr mt m l) l) ], m)
      | [] -> error l "a sequence pattern never matches a %s" (ty_name ty)
      | _ -> error l "a sequence pattern on a %s, which has several list or tuple members, is not supported" (ty_name ty))
    | TAny when dynamic_now () ->
      (* a list, a tuple, a range, a deque (and a NamedTuple): collections.abc.Sequence's here *)
      ([ MTest (a_or (List.map (fun n -> isinstance mt path n l) [ a_name "list" l; a_name "tuple" l; A.mk (A.Constant (A.Str "<sequence>")) l ]) l) ], TAny)
    (* (a class below list: stdlib/_dyn_bases.py) *)
    | TClass c when dynamic_now () && List.exists (fun (k : cls) -> k.cname = "ListObject" && k.cmod = "_dyn_bases") (strict_ancestors c) ->
      ([ MLet (a_assign (Hidden.part "sequence" l) (a_call "list" [ path ] l) l, false) ], TList TAny)
    | TStr -> error l "a sequence pattern never matches a str (CPython does not match a str as a sequence)"
    | t -> error l "a sequence pattern matches a list or a tuple, never a %s" (ty_name t) in
  let index i = A.mk (A.Subscript (path, if i >= 0 then a_int i l else A.mk (A.UnaryOp (A.USub, a_int (-i) l)) l)) l in
  match (match ty' with TAny -> TTupleOf TAny | t -> t) with
  | TList t | TTupleOf t ->
    let len = a_call (own_builtin fs "len") [ path ] l in
    let size = if star = [] then a_cmp len A.Eq (a_int n l) l else a_cmp len A.GtE (a_int (n - 1) l) l in
    tests @ (if n = 1 && star <> [] then [] else [ MTest size ])   (* [*rest]: any list *)
    @ List.concat_map (fun (i, (q : A.pattern)) ->
        if i < k then sub mt (index i) t q "item"
        else if i > k then sub mt (index (i - n)) t q "item"
        else
          match q.p with
          | A.MatchStar (Some name) ->
            let after = n - 1 - k in
            let stop = if after = 0 then None else Some (A.mk (A.UnaryOp (A.USub, a_int after l)) l) in
            (* (a deque has no slices) *)
            let path = match ty' with TAny -> a_call (own_builtin fs "list") [ path ] l | _ -> path in
            let rest = A.mk (A.Subscript (path, A.mk (A.Slice (Some (a_int k l), stop, None)) l)) l in
            (* (of a tuple[T, ...] too, a starred name is a list) *)
            let rest = match ty' with TTupleOf _ | TAny -> a_call (own_builtin fs "list") [ rest ] l | _ -> rest in
            [ MLet (a_assign name rest q.ploc, true) ]
          | _ -> []) indexed
  | TTuple ts ->
    let m = List.length ts in
    if (star = [] && m <> n) || (star <> [] && m < n - 1) then
      error l "a sequence pattern of %d element%s never matches a %s" (if star = [] then n else n - 1)
        (if n = 1 then "" else "s") (ty_name ty');
    (* the element of pattern [i] *)
    let pos i = if i < k then i else m - (n - i) in
    let plain_captures = star = [] && List.for_all (fun (q : A.pattern) -> match q.p with A.MatchAs (None, _) -> true | _ -> false) ps in
    (match path.desc with
     | A.Name (s, _) when Hashtbl.mem tuple_elems s ->
       let names = Hashtbl.find tuple_elems s in
       tests @ elements mt names ts indexed k star pos l
     | _ when plain_captures ->
       (* case (x, y): unpacked into the captures *)
       let names = List.map (fun (q : A.pattern) -> match q.p with A.MatchAs (None, Some x) -> x | _ -> Hidden.part "_" q.ploc) ps in
       tests @ [ MLet ({ A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun x -> a_name x l) names)) l ], path); sloc = l }, true) ]
     | _ ->
       let names = List.init m (fun i -> Hidden.part ("item" ^ string_of_int i) l) in
       tests
       @ [ MLet ({ A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun x -> a_name x l) names)) l ], path); sloc = l }, false) ]
       @ elements mt names ts indexed k star pos l)
  | _ -> assert false

(* the patterns of a tuple's elements, held by locals [names] *)
and elements (mt : matching) names ts indexed k star pos l =
  let m = List.length ts in
  let n = List.length indexed in
  List.concat_map (fun (i, (q : A.pattern)) ->
      if i <> k || star = [] then compile mt (a_name (List.nth names (pos i)) l) (List.nth ts (pos i)) q
      else
        match q.p with
        | A.MatchStar (Some name) -> (
          let taken = List.init (m - (n - 1)) (fun j -> k + j) in
          match List.map (List.nth ts) taken with
          | [] -> error q.ploc "a starred name that takes no element of a tuple is not supported (its list has no element type)"
          | t0 :: rest ->
            if not (List.for_all (equal_ty t0) rest) then
              error q.ploc "a starred name over tuple elements of different types is not supported";
            [ MLet (a_assign name (A.mk (A.List (List.map (fun j -> a_name (List.nth names j) l) taken)) l) q.ploc, true) ])
        | _ -> []) indexed

(* {k: p, .., **rest}: each key looked for, then a pattern for its value *)
and mapping_pattern (mt : matching) path ty ks ps rest l =
  let { fs; _ } = mt in
  let tests, ty' =
    match ty with
    | TDict _ -> ([], ty)
    | TUnion ts -> (
      match List.filter (function TDict _ -> true | _ -> false) ts with
      | [ m ] -> ([ MTest (isinstance mt path (a_name "dict" l) l) ], m)
      | [] -> error l "a mapping pattern never matches a %s" (ty_name ty)
      | _ -> error l "a mapping pattern on a %s, which has several dict members, is not supported" (ty_name ty))
    | TAny when dynamic_now () -> ([ MTest (isinstance mt path (a_name "dict" l) l) ], TAny)
    | TAny ->   (* (what an object holds in typed code: a dict[str, Any]) *)
      if own_dynamic_modules () then
        error l "a mapping pattern on an object, in a program with a module of its own of dynamic code, is not supported yet (test isinstance(x, dict) first)";
      ([ MTest (isinstance mt path (a_name "dict" l) l) ], TDict (TStr, TAny))
    | t -> error l "a mapping pattern matches a dict, never a %s" (ty_name t) in
  let vt = match ty' with TDict (_, v) -> v | TAny -> TAny | _ -> assert false in
  let rec dup = function
    | [] -> ()
    | (k : A.expr) :: rest ->
      (match k.desc with
       | A.Constant c when List.exists (fun (k' : A.expr) -> k'.desc = A.Constant c) rest ->
         error k.loc "the mapping pattern has this key twice"
       | _ -> ());
      dup rest in
  dup ks;
  let below_dict = ty' = TAny && Hashtbl.mem pctx.module_globals "_dyn_bases" in
  let len = a_call (own_builtin fs "len") [ path ] l in
  tests
  (* (CPython asks len() first, which a class below dict may have of its own) *)
  @ (if below_dict && ks <> [] then [ MTest (a_cmp len A.GtE (A.mk (A.Constant (A.Int (string_of_int (List.length ks)))) l) l) ] else [])
  @ List.map (fun k -> MTest (a_cmp k A.In path l)) ks
  @ List.concat (List.map2 (fun (k : A.expr) (q : A.pattern) ->
      (* (CPython asks get(), which a class below dict may have beside a __getitem__ of its own) *)
      let value = if below_dict then A.mk (A.Call (A.mk (A.Attribute (path, "get")) q.ploc, [ k ], [])) q.ploc
        else A.mk (A.Subscript (path, k)) q.ploc in
      sub mt value vt q "value") ks ps)
  @ (match rest with
     | None -> []
     | Some r ->
       (* **rest: the other items, in order *)
       let kn = a_name Hidden.rest_key l and vn = a_name Hidden.rest_value l in
       let cond = List.map (fun k -> a_cmp kn A.NotEq k l) ks in
       let items = A.mk (A.Call (A.mk (A.Attribute (path, "items")) l, [], [])) l in
       let gen = { A.target = A.mk (A.Tuple [ kn; vn ]) l; iter = items; ifs = (if cond = [] then [] else [ a_and cond l ]) } in
       [ MLet (a_assign r (A.mk (A.Comp (`Dict, [ kn; vn ], [ gen ])) l) l, true) ])

let check_match_ fs loc (subject : A.expr) (cases : A.match_case list) =
  let cases = covering_match fs subject cases in
  let captured = List.concat_map (fun (c : A.match_case) -> W.pattern_names c.pattern) cases in
  (* the class patterns (their places) with a field that may not be set (item 6): such a
     pattern does not match where it is not set, so it covers no member of the subject's type *)
  let guarded = ref [] in
  let ncases = List.length cases in
  (* CPython rejects these when it compiles the statement *)
  List.iteri (fun i (c : A.match_case) ->
      if i < ncases - 1 && c.guard = None && irrefutable c.pattern then
        error c.pattern.ploc "this pattern makes the cases after it unreachable";
      let rec bound (p : A.pattern) = match p.p with
        | A.MatchOr (q :: _) -> bound q   (* every alternative binds the same names *)
        | A.MatchAs (Some q, n) -> bound q @ Option.to_list n
        | A.MatchSequence ps -> List.concat_map bound ps
        | A.MatchClass (_, ps, _, kps) -> List.concat_map bound (ps @ kps)
        | A.MatchMapping (_, ps, rest) -> List.concat_map bound ps @ Option.to_list rest
        | _ -> W.pattern_names p in
      let names = bound c.pattern in
      List.iter (fun n -> if List.length (List.filter (( = ) n) names) > 1 then
                    error c.pattern.ploc "the pattern binds %s twice" n) names) cases;
  (* -- the subject *)
  (* a name that a := of the subject or of a guard binds is another value by then *)
  let rebound = bound_by (subject :: List.filter_map (fun (c : A.match_case) -> c.guard) cases) in
  let simple n = lookup_local fs n <> None && not (List.mem n captured) && not (List.mem n rebound) in
  let tuple_elems : (string, string list) Hashtbl.t = Hashtbl.create 4 in
  let mt = { fs; guarded; tuple_elems } in
  let pre, subj =
    match subject.desc with
    | A.Name (n, _) when simple n -> ([], n)
    | A.Tuple elts when elts <> [] && not (List.exists starred elts) ->
      (* match a, b: each element once, matched by the sequence patterns element by element *)
      let pre, names = List.split (List.mapi (fun k (e : A.expr) ->
          match e.desc with
          | A.Name (n, _) when simple n -> ([], n)
          | _ -> let t = Hidden.subject_item k loc in ([ a_assign t e loc ], t)) elts) in
      let whole = Hidden.subject loc in
      Hashtbl.replace tuple_elems whole names;
      let need_whole = not (List.for_all (fun (c : A.match_case) -> top_sequence c.pattern) cases) in
      (List.concat pre
       @ (if need_whole then [ a_assign whole (A.mk (A.Tuple (List.map (fun n -> a_name n subject.loc) names)) subject.loc) loc ] else []),
       whole)
    | _ -> let t = Hidden.subject loc in ([ a_assign t subject loc ], t) in
  (* `match x.e:`: what the cases tell of the subject they tell of x.e (Narrow.note_subject) *)
  let held = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ { desc = A.Name (n, _); _ } ], ({ desc = A.Attribute _; _ } as e)) -> Some (n, e)
      | _ -> None) pre in
  let pre = check_block fs pre in
  if not (dynamic_now ()) then
    List.iter (fun (n, e) ->
        match (lookup_local fs n, narrow_key (check_expr fs e)) with
        | Some v, Some key when key < 0 -> note_subject fs v key
        | _ -> ()) held;
  (* (`v = "a"`, then match v: a case for an int may stand there, though it never runs) *)
  List.iter (fun n -> Option.iter (forget_assigned fs) (lookup_local fs n))
    (match Hashtbl.find_opt tuple_elems subj with Some names -> names | None -> [ subj ]);
  let type_of n = (check_expr fs (a_name n subject.loc)).ty in
  let ty = match Hashtbl.find_opt tuple_elems subj with
    | Some names -> TTuple (List.map type_of names)
    | None -> type_of subj in
  (* a tuple's elements, taken out once where a case matches them one by one *)
  let pre = match ty with
    | TTuple ts when not (Hashtbl.mem tuple_elems subj)
                  && List.exists (fun (c : A.match_case) -> match c.pattern.p with A.MatchSequence _ -> true | _ -> false) cases ->
      let names = List.mapi (fun k _ -> Hidden.subject_item k loc) ts in
      Hashtbl.replace tuple_elems subj names;
      pre @ check_stmt fs { A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun n -> a_name n loc) names)) loc ], a_name subj loc); sloc = loc }
    | _ -> pre in
  (* -- the cases *)
  let compiled =
    List.map (fun (c : A.match_case) ->
        let steps = compile mt (a_name subj c.pattern.ploc) ty c.pattern in
        let caps = List.filter_map (function MLet (s, true) -> Some s | _ -> None) steps in
        let rest = List.filter (function MLet (_, true) -> false | _ -> true) steps in
        (c, rest, caps)) cases in
  let tests_of rest = List.filter_map (function MTest e -> Some e | MLet _ -> None) rest in
  let lets_of rest = List.filter_map (function MLet (s, _) -> Some s | MTest _ -> None) rest in
  let flat ((c : A.match_case), rest, caps) =
    let rec let_then_test seen = function
      | [] -> false
      | MLet _ :: r -> let_then_test true r
      | MTest _ :: r -> seen || let_then_test seen r in
    (not (let_then_test false rest)) && (c.guard = None || caps = []) in
  (* the last case of a match that covers every value of the subject's type (every member of an
     Enum or a union, True and False) is its `else`: it can be no other way, as mypy finds *)
  let atoms =
    match ty with
    | TEnum en when not (is_flag en) -> Some (List.map (fun (m, _) -> "." ^ m) en.members)
    | TBool -> Some [ "True"; "False" ]
    | TUnion ts -> Some (List.map ty_name ts)
    | TOptional t -> Some [ ty_name t; "None" ]
    | _ -> None in
  let rec covers (p : A.pattern) =
    match (p.p, atoms) with
    | _, None -> []
    | A.MatchAs (None, _), Some all -> all
    | A.MatchAs (Some q, _), _ -> covers q
    | A.MatchOr qs, _ -> List.concat_map covers qs
    | A.MatchValue e, _ -> (
      match ((check_expr fs e).e, ty) with
      | EnumMember (en, i), TEnum en' when en == en' -> [ "." ^ fst (List.nth en.members i) ]
      | _ -> [])
    | A.MatchSingleton A.None_, _ -> [ "None" ]
    | A.MatchSingleton (A.Bool b), _ when ty = TBool -> [ (if b then "True" else "False") ]
    | A.MatchClass ({ desc = A.Name (n, _); _ }, ps, _, kps), _ when List.for_all irrefutable (ps @ kps) && not (List.mem p.ploc !guarded) ->
      let members = match ty with TUnion ts -> ts | TOptional t -> [ t ] | _ -> [] in
      List.filter_map (fun m ->
          let hit = match (global_of fs n, m) with
            | Some (GClass d), TClass c -> subclass (generic_of c) d
            | Some (GEnum en), TEnum e -> en == e
            | None, _ -> (match (n, m) with
                | "int", TInt | "float", TFloat | "bool", TBool | "str", TStr | "list", TList _ | "dict", TDict _
                | "bytes", TBytes | "bytearray", TByteArray
                | "tuple", (TTuple _ | TTupleOf _) | "set", TSet _ | "frozenset", TFrozenSet _ -> builtin_name fs n
                | _ -> false)
            | _ -> false in
          if hit then Some (ty_name m) else None) members
    | _ -> [] in
  let compiled =
    match (atoms, List.rev compiled) with
    | Some all, ((last : A.match_case), rest, caps) :: earlier when last.guard = None && flat (last, rest, caps) && tests_of rest <> [] ->
      let covered = List.concat_map (fun ((c : A.match_case), _, _) -> if c.guard = None then covers c.pattern else []) earlier in
      let mine = covers last.pattern in
      let remaining = List.filter (fun a -> not (List.mem a covered)) all in
      if remaining <> [] && List.for_all (fun a -> List.mem a mine) remaining then
        List.rev ((last, List.filter (function MTest _ -> false | MLet _ -> true) rest, caps) :: earlier)
      else List.rev ((last, rest, caps) :: earlier)
    | _ -> compiled in
  let matched = Hidden.matched loc in
  let needs_flag = List.exists (fun x -> not (flat x)) compiled in
  (* where no case of [earlier] matched: the subject without the members they took in full *)
  let exclusion (earlier : A.match_case list) =
    let covered = List.concat_map (fun (c : A.match_case) -> if c.guard = None then covers c.pattern else []) earlier in
    let key = match ty with TUnion _ | TOptional _ -> narrow_key (check_expr fs (a_name subj loc)) | _ -> None in
    match (key, ty) with
    | Some id, (TUnion ms) ->
      let left = List.filter (fun m -> not (List.mem (ty_name m) covered)) ms in
      (match left with
       | [] -> Some [ nothing_left id ]
       | [ m ] when m <> TNone -> Some [ (id, m) ]
       | _ when List.length left < List.length ms -> Some [ (id, TUnion left) ]
       | _ -> None)
    | Some id, TOptional t when List.mem "None" covered -> Some [ (if List.mem (ty_name t) covered then nothing_left id else (id, t)) ]
    | _ -> None in
  let flag_read = ref false in
  let rec build ?(set_flag = true) earlier = function
    | [] -> []
    | (((c : A.match_case), rest, caps) as x) :: more when flat x ->
      let l = c.pattern.ploc in
      let tests = tests_of rest @ Option.to_list c.guard in
      let body = lets_of rest @ caps @ c.mbody in
      if tests = [] then body   (* the last case, or one only `if not matched` reaches *)
      else [ a_if (a_and tests l) body (build ~set_flag (earlier @ [ c ]) more) l ]
    | ((c : A.match_case), rest, caps) :: more ->
      let l = c.pattern.ploc in
      let success = (if set_flag then [ a_assign matched (A.mk (A.Constant (A.Bool true)) l) l ] else []) @ c.mbody in
      let success = caps @ (match c.guard with None -> success | Some g -> [ a_if g success [] l ]) in
      let nothing (st : A.stmt) = match st.s with A.Pass -> true | _ -> false in
      let later = match more with
        | [] -> []
        | _ ->
          (* (made once: made again to be looked at, it would take twice as long with each case) *)
          let after = build ~set_flag (earlier @ [ c ]) more in
          if List.for_all nothing after then []   (* case _: pass *)
          else begin
            let cond = A.mk (A.UnaryOp (A.Not, a_name matched l)) l in
            (match exclusion (earlier @ [ c ]) with
             | Some n -> match_narrowing := (cond, n) :: !match_narrowing
             | None -> ());
            flag_read := true;
            [ a_if cond after [] l ]
          end in
      nest_steps rest success l @ later in
  let chain = build [] compiled in
  (* no case after the one that would set it: no flag *)
  let needs_flag = needs_flag && !flag_read in
  let chain = if needs_flag then chain else build ~set_flag:false [] compiled in
  let flag = if needs_flag then [ a_assign matched (A.mk (A.Constant (A.Bool false)) loc) loc ] else [] in
  let out = pre @ check_block fs (flag @ chain) in
  (* every case returns or raises: the C++ compiler cannot see it past `if (!matched)` *)
  if needs_flag && not (Defassign.completes out) then
    out @ [ mk_stmt (ExprStmt (call_rt (runtime ~allocates:nothing ~level:Ordered (CFunc "snakehead::unreachable")) TNone loc [])) loc ]
  else out

(* A match statement, checked as the if statements it is: the subject evaluated once (into a
   hidden local, unless it is a local already, which then narrows as mypy narrows it), then each
   case's tests in turn. Cases made of tests alone (their captures bound after the tests pass)
   are an if/elif chain; a case with a guard and captures, or whose pattern takes a part of the
   subject out before testing it further, sets a flag that the later cases test instead (CPython
   binds the captures before it runs the guard). *)
let check_match fs loc (subject : A.expr) (cases : A.match_case list) =
  Crossing.ask fs (Match (loc, subject, cases)) Crossing.stmts (fun () -> check_match_ fs loc subject cases)
