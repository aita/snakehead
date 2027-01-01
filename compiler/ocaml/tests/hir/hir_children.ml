(* SPDX-License-Identifier: MIT *)
(* Hir.children, Hir.stmt_exprs and Hir.stmt_blocks reach every operand of every constructor:
   one sample of each constructor, whose operands are distinct leaves, against the operands it
   holds. [expr_tag] and [stmt_tag] match every constructor without a catch-all (warning 8 is an
   error here), so a constructor added to the HIR fails this build until it has a sample. *)

open Hir

let loc = Syntax.Ast.no_loc
let leaf n = mk (Int (Int64.of_int n)) TInt loc
let var n = { vname = "v" ^ string_of_int n; vty = TInt; vid = n; raw = false; boxed = false; cname_ = ""; vglobal = None; vmaybe = false; vforward = None }

let funcdef : H1.Tree.funcdef =
  { fname = "f"; body = []; decorators = []; returns = None; type_params = []; is_async = false;
    fargs = { posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } }

let cls =
  { cname = "C"; cloc = loc; cbuiltin = false; chost = None; base = None; dataclass = false; frozen = false; value = false;
    fields = []; methods = []; fields_done = true; decorators = []; doc = None; printed = false; compared = false;
    host_export = false; cmod = "m"; two_phase = false; init_skipped = false; skips_base_init = false; maybe_unset = []; tparams = []; targs = []; origin = None; cself = false; selfty = None;
    deq = true; dorder = false; dhash = false; drepr = true; dfields = []; classvars = []; moved = []; finals = []; subclasses = []; dinit = None; dnoinit = false;
    ordered = false; hashed = false; ckind = CKPlain; dslots = false; dstr = None; dstr_used = false; dfmt = None;
    dfmt_used = false; mark = 0 }

let field = { fname = "x"; fty = TInt; fdefault = None; floc = loc; fopts = plain_fopts () }
let signature = { params = []; ret = TNone }

let meth =
  { mname = "m"; mcls = cls; msig = signature; mbody = []; mloc = loc; mdoc = None; mast = funcdef; mraises = [];
    mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] }

let func =
  { name = "f"; fsig = signature; body = []; floc_ = loc; fdoc = None; fast = funcdef; generator = None;
    raises = []; fails = false; extern = None; noalloc = None; noraise = None; unsafe = None; captures = []; captures_self = None; fmod = "m"; fcname = None; mono = []; keyed = Hir.not_keyed }

let enum =
  { ename = "E"; eloc = loc; members = [ ("A", EInt 1L) ]; edoc = None; ekind = EPlain; emod = "m"; emethods = [];
    ealiases = []; estatics = []; eprops = []; estr = None; erepr = None }

let const = { kname = "K"; kty = TInt; kvalue = leaf 99; kint = Some 99L; kmod = "m"; kruntime = None; kcls = None }
let stmt n d = { s = d; id = n; sloc = loc }
let block n = [ stmt n Pass ]

(* each constructor's index, in declaration order *)
let expr_tag (x : edesc) =
  match x with
  | Int _ -> 0 | Float _ -> 1 | Bool _ -> 2 | Str _ -> 3 | None_ -> 4 | Local _ -> 5 | Const _ -> 6 | Self -> 7
  | Field _ -> 8 | Call _ -> 9 | Arith _ -> 10 | Neg _ -> 11 | Not _ -> 12 | Compare _ -> 13 | Chain _ -> 14
  | And _ -> 15 | Or _ -> 16 | IfExp _ -> 17 | Index _ -> 18 | ListLit _ -> 19 | TupleLit _ -> 20 | Format _ -> 21
  | ToFloat _ -> 22 | Widen _ -> 23 | ToUnion _ -> 24 | UnionGet _ -> 25 | IsInstance _ -> 26 | Closure _ -> 27
  | FuncRef _ -> 28 | GenericRef _ -> 29 | BoundMethod _ -> 30 | NotNone _ -> 31 | CallValue _ -> 32 | Truth _ -> 33
  | IsNone _ -> 34 | Operator _ -> 35 | EnumMember _ -> 36 | Comp _ -> 37 | WidenUnion _ -> 38 | UnionCast _ -> 39
  | InstanceOf _ -> 40 | NarrowedAs _ -> 41 | TypeOf _ -> 42 | TypeRef _ -> 43
  | Pack _ -> 44 | HasField _ -> 45 | Bytes _ -> 46 | BigInt _ -> 47

let expr_count = 48

(* a sample of each constructor, with the leaves it holds as operands *)
let expr_samples =
  let l = leaf in
  [ (Int 0L, []); (Float (1.0, "1.0"), []); (Bool true, []); (Str "s", []); (None_, []); (Local (var 1), []);
    (Const const, []); (Self, []); (Field (l 1, cls, field), [ 1 ]); (Call (Func func, [ l 1; l 2 ], [ 1; 0 ]), [ 1; 2 ]);
    (Arith (Syntax.Ast.Add, l 1, l 2), [ 1; 2 ]); (Neg (l 1), [ 1 ]); (Not (l 1), [ 1 ]);
    (Compare (Syntax.Ast.Lt, l 1, l 2), [ 1; 2 ]); (Chain ([ l 1; l 2; l 3 ], [ Syntax.Ast.Lt; Syntax.Ast.Lt ]), [ 1; 2; 3 ]);
    (And [ l 1; l 2 ], [ 1; 2 ]); (Or [ l 1; l 2 ], [ 1; 2 ]); (IfExp (l 1, l 2, l 3), [ 1; 2; 3 ]);
    (Index (l 1, l 2), [ 1; 2 ]); (ListLit [ l 1; l 2 ], [ 1; 2 ]); (TupleLit [ l 1; l 2 ], [ 1; 2 ]);
    (Format [ FLit "a"; FValue (l 1); FFixed (l 2, 3) ], [ 1; 2 ]); (ToFloat (l 1), [ 1 ]); (Widen (l 1), [ 1 ]);
    (ToUnion (0, l 1), [ 1 ]); (WidenUnion (l 1), [ 1 ]); (UnionCast (l 1), [ 1 ]); (UnionGet (l 1, 0), [ 1 ]); (IsInstance (l 1, 0), [ 1 ]); (Closure func, []);
    (FuncRef func, []); (GenericRef (func, [ TInt ]), []); (BoundMethod (l 1, meth), [ 1 ]); (NotNone (l 1, Passed), [ 1 ]);
    (CallValue (l 1, [ l 2; l 3 ], [ 0; 1 ]), [ 1; 2; 3 ]); (Truth (l 1), [ 1 ]); (IsNone (l 1, true), [ 1 ]);
    (Operator ("__add__", cls, meth, l 1, l 2), [ 1; 2 ]); (EnumMember (enum, 0), []);
    (Comp ([ stmt 1 (ExprStmt (l 1)) ], var 2), []);
    (InstanceOf (l 1, cls), [ 1 ]); (NarrowedAs (l 1, cls, Some "a", Passed), [ 1 ]); (TypeOf (l 1), [ 1 ]); (TypeRef TInt, []);
    (Pack [ (l 1, false); (l 2, true) ], [ 1; 2 ]); (HasField (l 1, field, false), [ 1 ]); (Bytes "b", []); (BigInt Syntax.Bigint.one, []) ]

let stmt_tag (s : sdesc) =
  match s with
  | Assign _ -> 0 | SetField _ -> 1 | SetIndex _ -> 2 | AugLocal _ -> 3 | AugField _ -> 4 | AugIndex _ -> 5
  | Unpack _ -> 6 | ExprStmt _ -> 7 | If _ -> 8 | While _ -> 9 | ForRange _ -> 10 | ForList _ -> 11 | ForIter _ -> 12
  | Return _ -> 13 | Break -> 14 | Continue -> 15 | Pass -> 16 | Raise _ -> 17 | Try _ -> 18 | With _ -> 19
  | Yield _ -> 20 | YieldFrom _ -> 21 | Await _ -> 22 | SuperInit -> 23 | BaseInit _ -> 24

let stmt_count = 25

(* a sample of each constructor, with the leaves it holds as expressions and the ids of the
   blocks it holds *)
let stmt_samples =
  let l = leaf and v = var and b = block in
  let h n = { htype = cls; hclasses = [ cls ]; hvar = None; hunbind = None; hbody = b n; hloc = loc } in
  [ (Assign (v 1, l 1), [ 1 ], []); (SetField (l 1, cls, field, l 2), [ 1; 2 ], []); (SetIndex (l 1, l 2, l 3), [ 1; 2; 3 ], []);
    (AugLocal (v 1, Syntax.Ast.Add, l 1), [ 1 ], []); (AugField (l 1, cls, field, Syntax.Ast.Add, l 2), [ 1; 2 ], []);
    (AugIndex (l 1, l 2, Syntax.Ast.Add, l 3), [ 1; 2; 3 ], []); (Unpack ([ v 1; v 2 ], l 1), [ 1 ], []);
    (ExprStmt (l 1), [ 1 ], []); (If (l 1, b 10, b 11), [ 1 ], [ 10; 11 ]); (While (l 1, b 10), [ 1 ], [ 10 ]);
    (ForRange (v 1, l 1, l 2, 1L, b 10), [ 1; 2 ], [ 10 ]); (ForList (v 1, l 1, b 10), [ 1 ], [ 10 ]);
    (ForIter (v 1, l 1, b 10), [ 1 ], [ 10 ]); (Return (Some (l 1)), [ 1 ], []); (Break, [], []); (Continue, [], []);
    (Pass, [], []); (Raise (Some (l 1), None), [ 1 ], []); (Try (b 10, [ h 11; h 12 ], b 13, b 14), [], [ 10; 11; 12; 13; 14 ]);
    (With (l 1, None, meth, meth, b 10), [ 1 ], [ 10 ]); (Yield (l 1, None), [ 1 ], []); (YieldFrom (l 1, None), [ 1 ], []);
    (Await (l 1, None), [ 1 ], []); (SuperInit, [], []); (BaseInit (meth, [ l 1; l 2 ], [ 0; 1 ]), [ 1; 2 ], []) ]

let leaves xs = List.map (fun (x : expr) -> match x.e with Int n -> Int64.to_int n | _ -> -1) xs
let show xs = "[" ^ String.concat "; " (List.map string_of_int xs) ^ "]"

let () =
  let failed = ref 0 in
  let fail fmt = Printf.ksprintf (fun s -> prerr_endline s; incr failed) fmt in
  let covered n tags what =
    for i = 0 to n - 1 do
      if not (List.mem i tags) then fail "no sample of the %s constructor %d" what i
    done in
  covered expr_count (List.map (fun (d, _) -> expr_tag d) expr_samples) "expression";
  List.iter (fun (d, want) ->
      let got = leaves (children (mk d TInt loc)) in
      if got <> want then fail "children of expression constructor %d: %s, not %s" (expr_tag d) (show got) (show want))
    expr_samples;
  covered stmt_count (List.map (fun (d, _, _) -> stmt_tag d) stmt_samples) "statement";
  List.iter (fun (d, want_x, want_b) ->
      let s = stmt 0 d in
      let got_x = leaves (stmt_exprs s) in
      let got_b = List.map (fun (b : stmt list) -> (List.hd b).id) (stmt_blocks s) in
      if got_x <> want_x then fail "expressions of statement constructor %d: %s, not %s" (stmt_tag d) (show got_x) (show want_x);
      if got_b <> want_b then fail "blocks of statement constructor %d: %s, not %s" (stmt_tag d) (show got_b) (show want_b))
    stmt_samples;
  (* a comprehension's statements are blocks of the statement holding it *)
  let comp = mk (Comp (block 20, var 3)) TInt loc in
  let s = stmt 0 (ExprStmt (mk (Not comp) TBool loc)) in
  if List.map (fun (b : stmt list) -> (List.hd b).id) (sub_blocks s) <> [ 20 ] then fail "sub_blocks misses a comprehension";
  if !failed > 0 then exit 1;
  print_endline "hir children: ok"
