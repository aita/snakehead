(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): the methods that the compiler adds: for default values that overrides do not share
   (trampolines), and for what dynamic code makes (makers). *)

open Hir
open Context
open Types
open Decl_defaults
open Decl_signatures
open Decl_classes
open Decl_members
module A = H1.Tree
module W = H1.Walk

let error = Syntax.Diag.error

(* The generic methods of a standard module's classes for dynamic code, which looks a method up by name
   when it runs (r.sample(xs, 2)): each with Any for its type parameters, under the hidden name whose
   shown one the engines' tables have (Hir.shown_own), calling the generic one. Of a method that takes
   or gives what dynamic code does not pass yet, none. *)
let dynamic_instances classes =
  if Hashtbl.length dynamic_mods > 0 then
    List.iter (fun ((cls : cls), _, _) ->
        if Stdmods.is_std_module cls.cmod && cls.tparams = [] then
          cls.methods <- List.concat_map (fun (m : meth) ->
              let tparams = m.mast.type_params in
              let rec any (t : ty) = match t with
                | TVar n when List.exists (fun (p : A.type_param) -> p.tname = n) tparams -> TAny
                | t -> map_ty any t in
              let kind (p : param) = match any p.pty with
                | TList TAny when Dynamic.chooses cls.cmod m.mname -> Some (TAny, `Sequence)
                | TIter TAny when cls.cmod = "random" && m.mname = "sample" -> Some (TAny, `Sequence)
                | TIter t when Dynamic.items_name t <> None -> Some (TAny, `Items (Option.get (Dynamic.items_name t)))
                | TOptional (TIter t) when Dynamic.items_name t <> None -> Some (TAny, `Items_or_none (Option.get (Dynamic.items_name t)))
                | t when dyn_reads_as t -> Some (t, `Same)
                | _ -> None in
              let kinds = List.map kind m.msig.params in
              if tparams = [] || List.exists (fun (p : A.type_param) -> p.tbound <> None) tparams || is_class_level m || is_user_property m
                 || List.exists (fun (p : param) -> p.pkind = VarArgs || p.pkind = KwArgs) m.msig.params
                 || List.mem None kinds || not (any m.msig.ret = TNone || dyn_reads_as (any m.msig.ret)) then [ m ]
              else begin
                let loc = m.mloc in
                let e d = A.mk d loc in
                let params = List.map2 (fun (p : param) k -> (p, Option.get k)) m.msig.params kinds in
                let given ((p : param), (_, how)) =
                  let x = e (A.Name (p.pname, A.Made)) in
                  let call n = e (A.Call (e (A.Name (n, A.Made)), [ x ], [])) in
                  match how with
                  | `Same -> x
                  | `Sequence -> W.of_sequence x
                  | `Items name -> call name
                  | `Items_or_none name ->
                    let items = e (A.Call (e (A.Name (Hidden.builtin "iter", A.Made)), [ call name ], [])) in
                    e (A.IfExp (e (A.Compare (x, [ A.Is ], [ e (A.Constant A.None_) ])), e (A.Constant A.None_), items)) in
                let by_name, positional = List.partition (fun ((p : param), _) -> p.pkind = KwOnly) params in
                let call = e (A.Call (e (A.Attribute (e (A.Name ("self", A.Made)), m.mname)), List.map given positional,
                                      List.map (fun ((p : param), k) -> { A.arg = Some p.pname; value = given (p, k); kloc = loc }) by_name)) in
                (* random.Random's choice(xs) of dynamic code: xs[self._index_below(len(xs))], as choices() and sample() *)
                let call = match List.partition (fun (_, (_, k)) -> k = `Sequence) params with
                  | [ ((p : param), _) ], rest ->
                    let xs = e (A.Name (p.pname, A.Made)) in
                    let special n args = e (A.Call (e (A.Name (n, A.Made)), args, [])) in
                    let own n args = e (A.Call (e (A.Attribute (e (A.Name ("self", A.Made)), n)), special "<len>" [ xs ] :: args, [])) in
                    let floats ((p : param), (_, how)) = match how with
                      | `Items_or_none name ->
                        let x = e (A.Name (p.pname, A.Made)) in
                        e (A.IfExp (e (A.Compare (x, [ A.Is ], [ e (A.Constant A.None_) ])), e (A.Constant A.None_), special name [ x ]))
                      | `Items (_ : string) | `Sequence | `Same -> e (A.Name (p.pname, A.Made)) in
                    if m.mname = "choice" then special "<at>" [ xs; own "_index_below" [] ]
                    else
                      let places = own (if m.mname = "sample" then "_sample_indices" else "_weighted") (List.map floats rest) in
                      let i = e (A.Name ("at", A.Made)) in
                      e (A.Comp (`List, [ special "<at>" [ xs; i ] ], [ { A.target = i; iter = places; ifs = [] } ]))
                  | _ -> call in
                let name = Printf.sprintf "%s%d_%s_%s" own_prefix (String.length m.mname) m.mname cls.cname in
                Hashtbl.replace Syntax.Diag.shown_names name m.mname;
                [ m;
                  { m with mname = name;
                           mast = { m.mast with fname = name; type_params = []; returns = None;
                                                body = [ { A.s = (if m.msig.ret = TNone then A.Expr call else A.Return (Some call)); sloc = loc } ] };
                           msig = { params = List.map (fun ((p : param), (t, _)) -> { p with pty = t; pdefault = default_as t p; pvar = new_var p.pname t }) params; ret = any m.msig.ret };
                           mbody = []; moverrides = []; mdoc = None } ]
              end) cls.methods) classes

(* What a maker that always raises says, by its Hir.meth_key: its class's __init__ takes an
   argument of the shape in another type. Lifetime: the process. *)
let misfits : (string, string) Hashtbl.t = Hashtbl.create 8

(* Each maker's call shape, by its name (add_makers). Lifetime: the process (the name says the
   shape). *)
let makers : (string, int * string list) Hashtbl.t = Hashtbl.create 8

(* -- default values of overrides ------------------------------------------------------ *)

(* A call leaves an argument out: CPython fills it with the default of the function it calls, the
   override of the receiver's class. Where the overrides of a
   method disagree on a default (another value, or none), every method of the family gets a
   trampoline `$dflt_<name>(mask, params...)` (C++ `snk_h_dflt_<name>`, a hidden name), virtual as the method is: each class's fills
   the parameters the mask names with its own defaults (CPython's TypeError for one it has no
   default for) and calls its own method. A call that leaves out such a parameter calls the
   trampoline (Check_expr.object_method_call); a call that passes every argument, or leaves out only
   parameters whose default the whole family shares, calls the method itself. *)
let default_trampolines : (meth * meth) list ref = ref []

let trampoline_of (m : meth) = List.assq_opt m !default_trampolines

(* A trampoline's name: its frame is hidden from a traceback (CPython's TypeError for a missing
   argument comes from the call's frame). *)
let trampoline_prefix = Names.hidden "dflt_"

(* The makers: what `cls(...)` in a class method calls (add_makers). *)
let maker_prefix = Names.hidden "new_"

(* a method the compiler made between a call and what it calls, which no traceback shows *)
let trampoline_of_name n = String.starts_with ~prefix:trampoline_prefix n || String.starts_with ~prefix:maker_prefix n

(* Whether [m] is a bridge (Hir.bridges), read from its checked body, which a program read from HIR
   JSON has too: a call of the method behind it; or from the list of them, where the body is no such call any more
   (a release build's inlining puts the method behind it there) *)
let is_bridge (m : meth) =
  List.mem_assq m !bridges ||
  let behind (x : expr) = match x.e with
    | Call (Method w, { e = Self; _ } :: _, _) when String.starts_with ~prefix:trampoline_prefix w.mname ->
      (* (through the trampoline of defaults the overrides disagree on) *)
      let k = String.length trampoline_prefix in
      shown_own ("$" ^ String.sub w.mname k (String.length w.mname - k)) = shown_own m.mname
    | Call (Method w, { e = Self; _ } :: _, _) -> String.starts_with ~prefix:own_prefix w.mname && w.mname <> m.mname && shown_own w.mname = shown_own m.mname
    | _ -> false in
  match m.mbody with
  | [ { s = Return (Some x) | ExprStmt x; _ } ] ->
    let rec any (x : expr) = behind x || List.exists any (children x) in
    any x
  | _ -> false

let hidden_frame (m : meth) = trampoline_of_name m.mname || is_bridge m || Class_consts.is_adapter m.mcls.cmod

let rec family_members (m : meth) = m :: List.concat_map family_members m.moverrides

(* For each parameter of [m]: whether an override below [m] gives it another default or none, so
   that a call through [m] leaving it out must take the receiver's (the trampoline). *)
let varying_defaults (m : meth) =
  let below = List.concat_map family_members m.moverrides in
  List.mapi (fun i (p : param) ->
      p.pdefault <> None
      && List.exists (fun (o : meth) -> match List.nth_opt o.msig.params i with Some q -> not (same_default p q) | None -> true) below)
    m.msig.params

(* CPython's TypeError for arguments missing from a call of [qual] (Python/ceval.c
   missing_arguments): "C.f() missing 2 required positional arguments: 'a' and 'b'". *)
let missing_message qual kind (names : string list) =
  let q = List.map (fun n -> "'" ^ n ^ "'") names in
  let listed = match List.rev q with
    | [ a ] -> a
    | [ b; a ] -> a ^ " and " ^ b
    | last :: rest -> String.concat ", " (List.rev rest) ^ ", and " ^ last
    | [] -> "" in
  let n = List.length names in
  Printf.sprintf "%s() missing %d required %s argument%s: %s" qual n kind (if n = 1 then "" else "s") listed

(* The trampoline of [m] (its class's own method of the family): see default_trampolines. *)
let make_trampoline (m : meth) =
  let loc = m.mloc in
  let e d = A.mk d loc in
  let st s = { A.s; sloc = loc } in
  let name n = e (A.Name (n, A.Made)) in
  let int k = e (A.Constant (A.Int (string_of_int k))) in
  let mask = Names.hidden "mask" in
  let params = m.msig.params in
  let defaults = default_exprs m.mast in
  let bit i = 1 lsl i in
  if List.length params > 30 then error loc "a method with more than 30 parameters whose overrides differ in their default values is not supported by Snakehead yet";
  let masked i = e (A.BinOp (name mask, A.BitAnd, int (bit i))) in
  (* the parameters this class has defaults for, filled where the mask names them *)
  let fills = List.concat (List.mapi (fun i ((p : param), d) ->
      match d with
      | Some (d : A.expr) when p.pkind <> VarArgs && p.pkind <> KwArgs -> [ st (A.If (masked i, [ st (A.Assign ([ name p.pname ], d)) ], [])) ]
      | _ -> []) (List.combine params defaults)) in
  (* those it has none for: CPython's TypeError, positional ones reported first *)
  let lacking = List.filter_map (fun (i, ((p : param), d)) -> if d = None && p.pkind <> VarArgs && p.pkind <> KwArgs then Some (i, p) else None)
      (List.mapi (fun i x -> (i, x)) (List.combine params defaults)) in
  if List.length lacking > 6 then error loc "an override leaving out the defaults of more than 6 parameters is not supported by Snakehead yet";
  let qual = m.mcls.cname ^ "." ^ m.mname in
  let all_bits = List.fold_left (fun acc (i, _) -> acc lor bit i) 0 lacking in
  let rec subsets = function [] -> [ [] ] | x :: rest -> let r = subsets rest in List.map (fun s -> x :: s) r @ r in
  let raises = List.filter_map (fun combo ->
      if combo = [] then None
      else
        let pos = List.filter (fun (_, (p : param)) -> p.pkind <> KwOnly) combo in
        let msg = if pos <> [] then missing_message qual "positional" (List.map (fun (_, (p : param)) -> p.pname) pos)
          else missing_message qual "keyword-only" (List.map (fun (_, (p : param)) -> p.pname) combo) in
        let bits = List.fold_left (fun acc (i, _) -> acc lor bit i) 0 combo in
        let test = e (A.Compare (e (A.BinOp (name mask, A.BitAnd, int all_bits)), [ A.Eq ], [ int bits ])) in
        let exc = e (A.Call (name "TypeError", [ e (A.Constant (A.Str msg)) ], [])) in
        Some (st (A.If (test, [ st (A.Raise (Some exc, None)) ], [])))) (subsets lacking) in
  let pos_args = List.filter_map (fun (p : param) ->
      match p.pkind with
      | Positional | PosOnly -> Some (name p.pname)
      | VarArgs -> Some (e (A.Starred (name p.pname)))
      | KwOnly | KwArgs -> None) params in
  let kw_args = List.filter_map (fun (p : param) ->
      if p.pkind = KwOnly then Some { A.arg = Some p.pname; value = name p.pname; kloc = loc }
      else if p.pkind = KwArgs then Some { A.arg = None; value = name p.pname; kloc = loc } else None) params in
  let call = e (A.Call (e (A.Attribute (name "self", m.mname)), pos_args, kw_args)) in
  let last = if m.msig.ret = TNone then [ st (A.Expr call) ] else [ st (A.Return (Some call)) ] in
  let arg n = { A.name = n; annotation = None; aloc = loc } in
  let tname = trampoline_prefix ^ (if Names.is_hidden m.mname then String.sub m.mname 1 (String.length m.mname - 1) else m.mname) in
  let fargs = { A.posonlyargs = []; args = List.map arg ("self" :: mask :: List.filter_map (fun (p : param) -> if p.pkind = Positional || p.pkind = PosOnly then Some p.pname else None) params);
                vararg = List.find_map (fun (p : param) -> if p.pkind = VarArgs then Some (arg p.pname) else None) params;
                kwonlyargs = List.filter_map (fun (p : param) -> if p.pkind = KwOnly then Some (arg p.pname) else None) params;
                kw_defaults = List.filter_map (fun (p : param) -> if p.pkind = KwOnly then Some None else None) params;
                kwarg = List.find_map (fun (p : param) -> if p.pkind = KwArgs then Some (arg p.pname) else None) params; defaults = [] } in
  let fast = { A.fname = tname; fargs; body = raises @ fills @ last; decorators = []; returns = None; type_params = []; is_async = false } in
  let fresh (p : param) = { p with pdefault = None; pvar = new_var p.pname p.pty } in
  let msig = { params = { pname = mask; pty = TInt; pdefault = None; pvar = new_var mask TInt; pkind = PosOnly } :: List.map fresh params;
               ret = m.msig.ret } in
  { m with mname = tname; msig; mbody = []; mdoc = None; mast = fast; mraises = []; mfails = false;
           mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] }

(* The trampolines of this module's method families whose overrides disagree on a default
   (default_trampolines): added to each class of the family, and overriding one another as the
   methods do. *)
let add_default_trampolines classes =
  let implicit (s : signature) = List.exists Implicit.open_param s.params || Implicit.is_placeholder s.ret in
  let script_base (x : meth) = match x.mcls.base with
    | Some b -> (match plain_method b x.mname with
        (* (one that dynamic code calls by name is not of its overrides' family: loose_methods) *)
        | Some bm when bm.mcls.chost = None && not bm.mcls.cbuiltin && not (by_name bm && not (List.memq x bm.moverrides)) -> Some bm
        | _ -> None)
    | None -> None in
  let same_defaults (a : meth) (b : meth) =
    List.length a.msig.params = List.length b.msig.params && List.for_all2 same_default a.msig.params b.msig.params in
  List.iter (fun (cls, _, _) ->
      List.iter (fun (m : meth) ->
          if m.mname <> "__init__" then
            match script_base m with
            | Some bm ->
              (* an override: its family's top decides, unless the top is in another module, whose
                 calls were checked without a trampoline *)
              let rec root (x : meth) = match script_base x with Some y -> root y | None -> x in
              let r = root m in
              (* (a family that is called by name has no trampolines: nor are the calls through [bm] for its default) *)
              if by_name r && not (same_defaults bm m) && loosely bm m then note_loose bm;
              if r.mcls.cmod <> cls.cmod && not (same_defaults bm m) then
                error m.mloc "%s overrides %s.%s with different default argument values, %s being defined in another module: not supported by Snakehead yet (CPython uses the override's default; define the override in %s's module, or give it the same defaults)"
                  (shown_own m.mname) bm.mcls.cname (shown_own m.mname) r.mcls.cname r.mcls.cname
            | None when by_name m -> ()   (* (its calls take the default of the method they find) *)
            | None ->
              let members = family_members m in
              if m.moverrides <> [] && trampoline_of m = None && List.exists (fun o -> not (same_defaults m o)) members then begin
                List.iter (fun (o : meth) ->
                    if implicit o.msig then
                      error o.mloc "%s overrides %s.%s with different default argument values in a method without type hints: not supported by Snakehead yet (annotate it)" (shown_own o.mname) m.mcls.cname (shown_own m.mname)) members;
                let pairs = List.map (fun (o : meth) -> (o, make_trampoline o)) members in
                default_trampolines := pairs @ !default_trampolines;
                List.iter (fun ((o : meth), t) ->
                    o.mcls.methods <- o.mcls.methods @ [ t ];
                    let subs = List.map (fun x -> List.assq x pairs) o.moverrides in
                    if subs <> [] then begin t.mvirtual <- true; t.moverrides <- subs end) pairs
              end) cls.methods) classes

(* The calls of a Protocol's method that leave arguments out or give some by keyword: the method, the places of those
   parameters, where. CPython takes the default and the names of the object's class, compiled code the Protocol's *)
let protocol_calls : (meth * int list * int list * A.loc * string) list ref = ref []

(* Each class that may be called so, and those below it, must have the Protocol's there *)
let check_protocol_calls () =
  (* (once the types are inferred) *)
  if not !Implicit.active then List.iter (fun (file, loc, (c : cls), (p : cls)) ->
      if c.tparams = [] && not (Hashtbl.mem Types.dynamic_mods c.cmod) then
        match Types.conform_error c p with
        (* (a class below may have it) *)
        | Some why when String.starts_with ~prefix:"it has no attribute" why ->
          List.iter (fun (file, loc, (k : cls)) ->
              if k == c || List.memq c (List.map generic_of (strict_ancestors k)) then
                match Types.conform_error k p with
                | Some why -> Syntax.Diag.file := file; error loc "%s cannot be made: it names the Protocol %s among its bases and has not what it asks for: %s" k.cname p.cname why
                | None -> ()) (List.rev !made_of_named)
        | Some why -> Syntax.Diag.file := file; error loc "%s names the Protocol %s among its bases and has not what it asks for: %s" c.cname p.cname why
        | None -> ()) (List.rev !named_protocols);
  List.iter (fun ((pm : meth), left_out, by_keyword, loc, file) ->
      let what = pm.mcls.cname ^ "." ^ pm.mname in
      let seen = ref [] in
      let same (m : meth) =
        let at i = List.nth_opt m.msig.params i and of_p i = List.nth pm.msig.params i in
        let whose = m.mcls.cname ^ "." ^ pm.mname in
        let stop fmt = Printf.ksprintf (fun s -> Syntax.Diag.file := file; error loc "%s" s) fmt in
        List.iter (fun i -> match (of_p i).pdefault, at i with
            | Some d, Some { pdefault = Some e; pname; _ } when not (const_same d e) ->
              stop "this call through %s gives its default value of %s, where %s, which it may call, has another (CPython gives the object's class's): give the argument here, or write the same default value there" what pname whose
            | _ -> ()) left_out;
        List.iter (fun i -> match at i with
            | Some q when (q.pkind = Positional || q.pkind = KwOnly) && q.pname = (of_p i).pname -> ()
            | Some q ->
              stop "this call through %s gives %s by keyword, where the parameter of %s, which it may call, is %s%s (CPython reads the names of the object's class): give it by position, or name it alike"
                what (of_p i).pname whose q.pname (if q.pkind = PosOnly then ", taken by position alone" else "")
            | None -> ()) (by_keyword @ List.filter (fun i -> (of_p i).pkind = KwOnly) left_out) in
      let rec below (c : cls) =
        List.iter (fun (m : meth) -> if shown_own m.mname = pm.mname && not (trampoline_of_name m.mname) then same m) c.methods;
        List.iter below c.subclasses in
      let rec from (m : meth) =
        if not (List.memq m !seen) then begin
          seen := m :: !seen;
          if is_protocol m.mcls then List.iter from m.moverrides
          else begin same m; List.iter below (generic_of m.mcls).subclasses end
        end in
      if is_protocol pm.mcls then List.iter from pm.moverrides else from pm) (List.rev !protocol_calls)

(* -- cls(...) in a class method ------------------------------------------------------- *)

(* `cls(a, k=b)` makes an object of the class the method is called on, a subclass's too: its
   __init__, its defaults. Class C whose class methods call cls gets, for each shape of
   such a call (how many positional arguments, which keywords), a maker: a hidden class
   method `$new_<n>_C_<shape>(args)` that returns C(args), its parameters of the types C's own
   __init__ takes there (what mypy checks the call by); each class below C overrides it with
   its own call. A class whose __init__ does not take the arguments raises CPython's TypeError. *)
let depth (c : cls) = List.length (strict_ancestors (generic_of c))

let maker_name (c : cls) npos kws =
  Printf.sprintf "%s%d_%s_%s" maker_prefix (depth c) (generic_of c).cname (String.concat "_" (string_of_int npos :: kws))

(* What the arguments of a shape bind to among [params]: each argument's parameter, or CPython's
   TypeError (its text after the function's name). *)
let bind_shape (params : param list) npos kws =
  let positional = List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params in
  let vararg = List.find_opt (fun p -> p.pkind = VarArgs) params in
  let quoted (ps : param list) = List.map (fun p -> p.pname) ps in
  let elt (p : param) = match p.pty with TTupleOf t -> { p with pty = t } | _ -> p in
  let given = List.filteri (fun i _ -> i < npos) positional in
  let n = List.length positional in
  let rec keywords acc = function
    | [] -> Ok (List.rev acc)
    | k :: rest -> (
      match List.find_opt (fun p -> p.pname = k && (p.pkind = Positional || p.pkind = KwOnly)) params with
      | None -> Error (Printf.sprintf " got an unexpected keyword argument '%s'" k)
      | Some p when List.memq p given -> Error (Printf.sprintf " got multiple values for argument '%s'" k)
      | Some p -> keywords (p :: acc) rest) in
  match keywords [] kws with
  | Error e -> Error e
  | Ok byname when npos > n && vararg = None ->   (* (after the keywords' errors, as CPython looks) *)
    let required = List.length (List.filter (fun p -> p.pdefault = None) positional) in
    let takes = if required < n then Printf.sprintf "from %d to %d" (required + 1) (n + 1) else string_of_int (n + 1) in
    let kwonly = match List.length (List.filter (fun p -> p.pkind = KwOnly) byname) with
      | 0 -> ""
      | k -> Printf.sprintf " positional arguments (and %d keyword-only argument%s)" k (if k = 1 then "" else "s") in
    Error (Printf.sprintf " takes %s positional argument%s but %d%s were given" takes (if n = 0 then "" else "s") (npos + 1) kwonly)
  | Ok byname -> (
    let missing kind = List.filter (fun p -> kind p.pkind && p.pdefault = None && not (List.memq p given) && not (List.memq p byname)) params in
    let tail kind ps = let full = missing_message "" kind (quoted ps) in String.sub full 2 (String.length full - 2) in
    match (missing (fun k -> k = Positional || k = PosOnly), missing (fun k -> k = KwOnly)) with
    | (_ :: _ as ps), _ -> Error (tail "positional" ps)
    | [], (_ :: _ as ps) -> Error (tail "keyword-only" ps)
    | [], [] ->
      let extra = List.init (max 0 (npos - n)) (fun _ -> elt (Option.get vararg)) in
      Ok (given @ extra @ byname))

(* A class whose `cls(...)` is C(...) itself: nothing derives from it. *)
let makes_itself (c : cls) = c.value || Hashtbl.mem final_classes (Stdmods.abstract_key (generic_of c) "")

(* What a call of [cls] of a shape binds to: bind_shape of its __init__'s parameters, or, of an
   exception class without one, any positional arguments (BaseException's *args: object). *)
let bind_ctor (cls : cls) npos kws =
  if init_source cls = `None && subclass cls Exceptions.base_exc then
    if kws <> [] then Error (cls.cname ^ "() takes no keyword arguments")
    else Ok (List.init npos (fun i -> let n = Hidden.maker_arg i in { pname = n; pty = TAny; pdefault = None; pvar = new_var n TAny; pkind = PosOnly }))
  else
    match bind_shape (ctor_params cls) npos kws with
    | Ok ps -> Ok ps
    | Error msg -> Error (match init_source cls with
        | `None -> Syntax.Redefined.written_name cls.cname ^ "() takes no arguments"
        | `Own _ | `Gen _ -> ctor_shown cls ^ "()" ^ msg)

(* The types a value of type [t] may be of, a union's members *)
let members_of = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ]

(* The method that makes an object of [cls] from values of dynamic code, [ptys] the types of __init__'s parameters, of which the first
   [npos] are given by position: each is tested ([test_name]: what the test of a type is called) *)
let maker_method ~test_name (cls : cls) loc name npos kws (ptys : ty list) ret =
  let e d = A.mk d loc in
  let params = List.mapi (fun i ty ->
      let n = Hidden.maker_arg i in { pname = n; pty = ty; pdefault = None; pvar = new_var n ty; pkind = PosOnly }) ptys in
  let arg i = e (A.Name (Hidden.maker_arg i, A.Made)) in
  let raise_expr x = A.Raise (Some (e (A.Call (e (A.Name ("TypeError", A.Made)), [ x ], []))), None) in
  let raises msg = raise_expr (e (A.Constant (A.Str msg))) in
  let stmt s = { A.s; sloc = loc } in
  let body =
    match Stdmods.missing_abstract cls with
    | Some msg when Stdmods.checks_abstract cls -> [ stmt (raises msg) ]
    | Some msg -> error cls.cloc "%s, which cls(...) in a class method makes: not supported where the class does not derive from abc.ABC (CPython makes it)" msg
    | None -> (
      match bind_ctor cls npos kws with
      | Error msg -> [ stmt (raises msg) ]
      | Ok ps ->
        (* [nones]: the arguments that are None there *)
        let made nones =
          let arg i = if List.mem i nones then e (A.Constant A.None_) else arg i in
          let kw = List.mapi (fun i k -> { A.arg = Some k; value = arg (npos + i); kloc = loc }) kws in
          (* (an adapter's: the class of the loaded module that the method is called on, Driver.Adapters) *)
          let made = if not (Class_consts.is_adapter cls.cmod) then e (A.Name (cls.cname, A.Made))
            else e (A.Call (e (A.Name ("_over", A.Made)), [ e (A.Name ("cls", A.Made)); e (A.Constant (A.Str "$class")) ], [])) in
          [ stmt (A.Return (Some (e (A.Call (made, List.init npos arg, kw))))) ] in
        (* each argument of a type the __init__'s parameter takes, tested where only the value
           tells; another raises TypeError before the object is made *)
        let owner = match init_source cls with `Own m -> m.mcls.cname | `Gen d -> d.cname | `None -> cls.cname in
        let rec fit nones i = function
          | [] -> made nones
          | ((p : param), t) :: rest when Implicit.is_placeholder p.pty || assignable ~target:p.pty t || (p.pty = TFloat && t = TInt) -> fit nones (i + 1) rest
          | (p, t) :: rest ->
            let unsupported () =
              error cls.cloc "the __init__ of %s takes %s: %s, where cls(...) in a class method of a class above passes %s: not supported yet"
                cls.cname p.pname (ty_name p.pty) (ty_name t) in
            let must = Printf.sprintf "%s.__init__() argument %s must be %s, not " owner
                (if i < npos then string_of_int (i + 1) else "'" ^ List.nth kws (i - npos) ^ "'") (ty_name p.pty) in
            let is_a (m : ty) =
              if m = TNone then e (A.Compare (arg i, [ A.Is ], [ e (A.Constant A.None_) ]))
              else match test_name m with
                | Some n -> e (A.Call (e (A.Name ("isinstance", A.Made)), [ arg i; e (A.Name (n, A.Made)) ], []))
                | None -> unsupported () in
            let wrong (m : ty) = match m with
              | TAny ->
                List.map (fun m -> stmt (A.If (is_a m, [ stmt (raises (must ^ ty_name m)) ], [])))
                  (List.filter (fun m -> not (List.exists (equal_ty m) (members_of p.pty))) [ TNone; TBool; TInt; TFloat; TStr ])
                @ [ stmt (raises (must ^ "a value of another type")) ]
              | TClass _ ->
                let name = e (A.Attribute (e (A.Call (e (A.Name ("type", A.Made)), [ arg i ], [])), "__name__")) in
                [ stmt (raise_expr (e (A.BinOp (e (A.Constant (A.Str must)), A.Add, name)))) ]
              | m -> [ stmt (raises (must ^ ty_name m)) ] in
            let members = members_of t and wanted = members_of p.pty in
            let takes m = List.exists (fun w -> equal_ty w m || assignable ~target:w m) (p.pty :: wanted) || (m = TInt && List.mem TFloat wanted) in
            (* the types [m] may turn out to be that the parameter takes *)
            let below (m : ty) = match m with
              | TClass c -> List.filter (function TClass d -> not (is_protocol d) && derives d c | _ -> false) wanted
              | TAny ->
                List.iter (function TInt | TFloat | TBool | TStr | TNone | TClass { origin = None; _ } -> () | _ -> unsupported ()) wanted;
                wanted @ (if List.mem TFloat wanted && not (List.mem TInt wanted) then [ TInt ] else [])
              | _ -> [] in
            let taken = List.filter takes members in
            let tested = List.concat_map (fun m -> if takes m then [] else below m) members in
            let refused = List.filter (fun m -> not (takes m) && below m = []) members in
            if taken = [] && tested = [] then begin
              Hashtbl.replace misfits (Printf.sprintf "m:%s:%s.%s" cls.cmod cls.cname name) (must ^ ty_name t);
              let rec each = function
                | [] -> []
                | [ m ] -> wrong m
                | m :: ms -> stmt (A.If (is_a m, wrong m, [])) :: each ms in
              each refused
            end
            else
              List.map (fun m -> stmt (A.If (is_a m, wrong m, []))) refused
              @ (match taken, tested with
                  | _, [] -> fit nones (i + 1) rest
                  | [], [ d ] ->
                    let other = List.find (fun m -> below m <> []) members in
                    stmt (A.If (e (A.UnaryOp (A.Not, is_a d)), wrong other, [])) :: fit nones (i + 1) rest
                  | _ ->
                    let other = List.find (fun m -> below m <> []) members in
                    List.map (fun m -> stmt (A.If (is_a m, fit (if m = TNone then i :: nones else nones) (i + 1) rest, []))) (taken @ tested)
                    @ wrong other) in
        fit [] 0 (List.combine ps ptys)) in
  let arg n = { A.name = n; annotation = None; aloc = loc } in
  let fargs = { A.posonlyargs = []; args = arg "cls" :: List.map (fun p -> arg p.pname) params; vararg = None; kwonlyargs = [];
                kw_defaults = []; kwarg = None; defaults = [] } in
  let mast = { A.fname = name; fargs; body; decorators = [ e (A.Name ("classmethod", A.Made)) ]; returns = None;
               type_params = []; is_async = false } in
  { mname = name; mcls = cls; msig = { params; ret }; mbody = []; mloc = loc; mdoc = None; mast; mraises = []; mfails = false;
    mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] }

let add_makers menv classes =
  (* a name for isinstance() of type [t] in the module, or none *)
  let test_name (t : ty) =
    let bound n g same =
      if Option.fold ~none:false ~some:same (Hashtbl.find_opt menv.globals n) then Some n
      else (let h = Names.hidden ("type_" ^ n) in Hashtbl.replace menv.globals h g; Some h) in
    match t with
    | TInt -> Some "int" | TFloat -> Some "float" | TBool -> Some "bool" | TStr -> Some "str"
    | TList _ -> Some "list" | TDict _ -> Some "dict" | TSet _ -> Some "set" | TTuple _ -> Some "tuple"
    | TClass c when c.tparams = [] && c.origin = None && c.ckind = CKPlain -> bound c.cname (GClass c) (function GClass d -> d == c | _ -> false)
    | TEnum en -> bound en.ename (GEnum en) (function GEnum d -> d == en | _ -> false)
    | _ -> None in
  let implicit (ps : param list) = List.exists Implicit.open_param ps in
  List.iter (fun ((cls : cls), _, _) ->
      if not cls.value && cls.ckind = CKPlain then begin
        (* the makers of the classes above, for this class (a @final one's too) *)
        let rec above seen = function
          | Some (b : cls) when b.chost = None && not b.cbuiltin ->
            let b = generic_of b in
            let own = List.filter (fun (m : meth) -> String.starts_with ~prefix:maker_prefix m.mname && not (List.mem m.mname seen)) b.methods in
            own @ above (List.map (fun (m : meth) -> m.mname) own @ seen) b.base
          | _ -> [] in
        List.iter (fun (bm : meth) ->
            if cls.tparams <> [] then
              error cls.cloc "a generic class deriving from %s, whose class methods call cls(...), is not supported yet" bm.mcls.cname;
            let npos, kws = Hashtbl.find makers bm.mname in
            let m = maker_method ~test_name cls cls.cloc bm.mname npos kws (List.map (fun p -> p.pty) bm.msig.params) bm.msig.ret in
            cls.methods <- cls.methods @ [ m ];
            bm.mvirtual <- true;
            bm.moverrides <- bm.moverrides @ [ m ]) (above [] cls.base);
        (* its own *)
        if cls.tparams = [] && not (makes_itself cls) then
          List.iter (fun (m : meth) ->
              if not (String.starts_with ~prefix:maker_prefix m.mname) then
                List.iter (fun (npos, kws) ->
                    let name = maker_name cls npos kws in
                    let params = ctor_params cls in
                    if not (List.exists (fun (x : meth) -> x.mname = name) cls.methods) && not (implicit params) then
                      match bind_ctor cls npos kws with
                      | Error _ -> ()   (* the call's error is reported where it is *)
                      | Ok ps ->
                        Hashtbl.replace makers name (npos, kws);
                        Hashtbl.replace Syntax.Diag.shown_names name "cls(...)";
                        cls.methods <- cls.methods @ [ maker_method ~test_name cls m.mloc name npos kws (List.map (fun p -> p.pty) ps) (TClass cls) ])
                  (Option.value (Hashtbl.find_opt class_method_calls (meth_key m)) ~default:[])) cls.methods
      end) classes
