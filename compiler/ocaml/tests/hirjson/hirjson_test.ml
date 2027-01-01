(* SPDX-License-Identifier: MIT *)
(* The HIR as JSON (Hirjson): a program holding every constructor of the HIR is written, read
   back and written again. The two texts are equal, and the program read back is the same graph.

   Which constructors there are comes from the sources themselves (hir.ml, and ast.ml for the
   syntax the HIR holds), read with the OCaml compiler's parser: a constructor added to Hir, or a
   whole new variant type, fails this test until it has a sample here, and its sample until the
   writer and the reader have it. (A new field of a record fails the build of Hirjson.Write.) *)

module A = Syntax.Ast
open Hir

let failed = ref 0
let fail fmt = Printf.ksprintf (fun s -> prerr_endline s; incr failed) fmt

(* -- the constructors -------------------------------------------------------------------- *)

(* The variant types a file declares: the constant constructors and the others, each in order,
   which is how a value says its own (an immediate integer, or a block's tag). *)
let variants file =
  let ic = open_in_bin file in
  let structure = Fun.protect ~finally:(fun () -> close_in ic) (fun () -> Parse.implementation (Lexing.from_channel ic)) in
  let open Parsetree in
  List.concat_map (fun item ->
      match item.pstr_desc with
      | Pstr_type (_, decls) ->
        List.filter_map (fun d ->
            match d.ptype_kind with
            | Ptype_variant cs ->
              let constant c = c.pcd_args = Pcstr_tuple [] in
              let names p = List.filter_map (fun c -> if p c then Some c.pcd_name.txt else None) cs in
              Some (d.ptype_name.txt, (names constant, names (fun c -> not (constant c))))
            | _ -> None) decls
      | _ -> []) structure

let seen : (string * bool * int, unit) Hashtbl.t = Hashtbl.create 256

(* Samples of the variant type [name]: each value's constructor noted as covered. *)
let all name xs =
  List.iter (fun x ->
      let x = Obj.repr x in
      Hashtbl.replace seen (if Obj.is_int x then (name, true, (Obj.obj x : int)) else (name, false, Obj.tag x)) ()) xs;
  xs

let check_covered prefix file ~without =
  let types = variants file in
  if List.length types < 5 then fail "%s: no types found" file;
  List.iter (fun (t, (constant, others)) ->
      if not (List.mem t without) then
        let check is_constant = List.iteri (fun i c ->
            if not (Hashtbl.mem seen (prefix ^ t, is_constant, i)) then
              fail "%s%s: the constructor %s has no sample in hirjson_test.ml (nor, maybe, a place in the HIR's JSON)" prefix t c) in
        check true constant; check false others) types

(* -- the samples ------------------------------------------------------------------------- *)

let places = ref 0
let loc () = incr places; { A.line = !places; col = 1; end_line = !places; end_col = 2 }

(* the syntax *)
let syntax : A.expr list =
  let x d : A.expr = { desc = d; loc = loc () } in
  let n s = x (A.Name s) in
  let a = n "a" and b = n "b" and c = n "c" in
  let constants = all "Ast.constant"
      [ A.Int "0x10"; Float (0.1, "1e-1"); Imag 2.5; Str "é\n\"\\\x00"; Bytes "\xff\x00"; Bool true; None_; Ellipsis ] in
  let gens = [ { A.target = a; iter = b; ifs = [ c ] } ] in
  let arg name annotation = { A.name; annotation; aloc = loc () } in
  let args = { A.posonlyargs = [ arg "p" None ]; args = [ arg "q" (Some a) ]; vararg = Some (arg "r" None);
               kwonlyargs = [ arg "s" None; arg "t" None ]; kw_defaults = [ None; Some b ]; kwarg = Some (arg "u" None); defaults = [ c ] } in
  List.map x (all "Ast.expr_desc"
    (List.map (fun op -> A.BoolOp (op, [ a; b ])) (all "Ast.boolop" [ A.And; Or ])
     @ List.map (fun op -> A.BinOp (a, op, b))
         (all "Ast.binop" [ A.Add; Sub; Mult; MatMult; Div; Mod; Pow; LShift; RShift; BitOr; BitXor; BitAnd; FloorDiv ])
     @ List.map (fun op -> A.UnaryOp (op, a)) (all "Ast.unaryop" [ A.Invert; Not; UAdd; USub ])
     @ List.map (fun c -> A.Constant c) constants
     @ [ A.Compare (a, all "Ast.cmpop" [ A.Eq; NotEq; Lt; LtE; Gt; GtE; Is; IsNot; In; NotIn ], [ b; c ]);
         NamedExpr (a, b); Lambda (args, c); IfExp (a, b, c); Dict ([ Some a; None ], [ b; c ]); Set [ a; b ]; ListComp (a, gens);
         SetComp (a, gens); DictComp (a, b, gens); GeneratorExp (a, gens); Yield None; Yield (Some a); YieldFrom a; Await a;
         Call (a, [ b ], [ { arg = Some "k"; value = c; kloc = loc () }; { arg = None; value = c; kloc = loc () } ]);
         FormattedValue (a, 114, Some b); FormattedValue (a, -1, None); JoinedStr [ a; b ]; Attribute (a, "x"); Subscript (a, b);
         Starred a; Name "z"; List [ a ]; Tuple []; Slice (Some a, None, Some b); Slice (None, Some b, None) ]))

(* as the records hold it *)
let held = List.map H1.Lower.of_syntax syntax

let definition : A.funcdef =
  (* the parts the format has (Write.definition) *)
  { fname = "sample"; body = []; decorators = syntax; returns = None; is_async = true;
    type_params = [ { tname = "T"; tbound = None; tloc = loc () }; { tname = "U"; tbound = Some (List.hd syntax); tloc = loc () } ];
    fargs = { posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } }

(* the declarations, whose cycles are closed below *)
let new_class name = { (Semantic.Context.builtin_class name None) with cloc = loc (); cbuiltin = false }
let cls = new_class "C" and generic = new_class "G"
let host_cls = { (new_class "H") with chost = Some "ns::H" }

let new_enum ekind members =
  { ename = "E"; eloc = loc (); members; edoc = Some "doc"; ekind; emod = "m"; emethods = []; ealiases = [ ("Z", 0) ];
    estatics = [ "s" ]; eprops = [ "p" ]; estr = None; erepr = None }
let enums = List.map (fun k -> new_enum k (List.mapi (fun i v -> ("M" ^ string_of_int i, v)) (all "evalue" [ EInt Int64.min_int; EStr "v" ])))
    (all "ekind" [ EPlain; EIntEnum; EStrEnum; EFlag; EIntFlag ])
let enum = List.hd enums

let fixed = all "fixed" [ I8; I16; I32; I64; U8; U16; U32; U64; F32; F64 ]

let tys = all "ty"
    ([ TInt; TFloat; TBool; TStr; TBytes; TByteArray; TArray TFloat; TNone; TList TInt; TTuple [ TInt; TStr ]; TTuple []; TTupleOf TInt; TClass cls;
       TOptional (TClass cls); TIter TInt; TGen (TInt, TStr, TBool); TCoro TInt; TJob TInt; TExecutor; TDict (TStr, TInt); TSet TInt;
       TFrozenSet TInt; TExcType; TTraceback; TEnum enum; TFunc ([ TInt; TStr ], TBool); TVar "T"; TUnion [ TInt; TStr; TNone ]; TAny;
       TType TAny; TMaybe TStr; TLiteral (TInt, all "lit" [ LInt 9007199254740993L; LStr "s"; LBool false; LEnum 1 ]) ]
     @ List.map (fun v -> TDictView (v, TStr, TInt)) (all "dview" [ VKeys; VValues; VItems ])
     @ List.map (fun f -> TFixed f) fixed)

let vars = ref 0
let var ?(ty = TInt) name =
  incr vars;
  { vname = name; vty = ty; vid = !vars; raw = true; boxed = true; cname_ = name ^ "_"; vglobal = Some "m"; vmaybe = true; vforward = Some "$f" }

let mk e = Hir.mk e TInt (loc ())
let int n = mk (Int (Int64.of_int n))

let params = List.map (fun k -> { pname = "p"; pty = TInt; pdefault = Some (int 7); pvar = var "p"; pkind = k })
    (all "pkind" [ Positional; PosOnly; KwOnly; VarArgs; KwArgs ])
let signature = { params; ret = TStr }
let unsafe () = { at = loc (); path = [ "f"; "g" ]; root_at = loc (); root = "allocates a list" }
let host = { cpp = "ns::f"; reenters = true; allocates = false }

let new_func name =
  { (Semantic.Context.make_func ~fdoc:"doc" ~generator:TInt ~fails:true ~extern:host ~noalloc:(loc ()) ~noraise:(loc ())
       ~captures:[ var "c" ] ~captures_self:cls ~fcname:"cpp" ~fmod:"m" ~name ~fsig:signature ~floc:(loc ())
       (H1.Lower.of_def { definition with fname = name }))
    with raises = [ cls ]; unsafe = Some (unsafe ()) }
let func = new_func "f" and instance = new_func "f"

let new_meth ?mhost name =
  { mname = name; mcls = cls; msig = signature; mbody = []; mloc = loc (); mdoc = Some "doc"; mast = H1.Lower.of_def { definition with fname = name };
    mraises = [ cls ]; mfails = true; mvirtual = true; moverrides = []; mnoalloc = Some (loc ()); mnoraise = Some (loc ());
    munsafe = Some (unsafe ()); mhost; mmono = [] }
let meth = new_meth "m" and other = new_meth "m2"
let getter = new_meth ~mhost:{ host with cpp = "ns::H::get" } "get" and setter = new_meth ~mhost:{ host with cpp = "ns::H::set" } "set"

let const ?kruntime name value =
  { kname = name; kty = TInt; kvalue = value; kint = Some Int64.max_int; kmod = "m"; kruntime; kcls = Some cls }
let runtime_consts = List.map (fun r -> const ~kruntime:r "R" (int 0)) (all "runtime_const" [ SysArgv; HostValue "ns::v" ])

let tags = all "tagv" [ TagInt (-1L); TagFloat (Float.neg_infinity, "-1e999"); TagBool true; TagStr "t"; TagNone; TagEnum (enum, 1);
                        TagValue (cls, [ TagNone; TagInt 2L ]) ]
let field =
  { fname = "x"; fty = TInt; fdefault = Some (int 1); floc = loc ();
    fopts = { finit = false; frepr = false; fcompare = false; fhash = Some false; fkw_only = true; ffactory = Some (List.hd held);
              ffactory_x = Some (int 2); finitvar = true; ftags_src = held; ftags = tags; fmeta_src = [ ("k", List.hd held) ];
              fmeta = [ ("k", TagInt 3L) ] } }

(* the statements and the expressions *)
let ids = ref 0
let stmt s = incr ids; { s; id = !ids; sloc = loc () }
let block () = [ stmt Pass; stmt Break ]

let bkinds = all "bkind"
    ([ Print (true, false); Print (false, true); Len; ParseInt; ParseIntBase; FloatToInt; Abs; RandomRandom; RandomSeed; ThirdPartyNotices;
       Append; DictView "keys"; Contains true; DictLit; DictMerge; SetLit; DictSet; DelItem; Sorted; StrOf; ReprOf; Ord; Chr; ParseFloat;
       StrSlice; EnumName; EnumValue; EnumOf enum; EnumNamed enum; EnumAll enum; Runtime; AssertFail; GenOp "next"; Round;
       RoundDigits TFloat; DivMod TInt; PowMod; Hash TStr; IterOp "zip"; FrozenSetOf; RangeLast; Dyn "getattr:x"; AnyBox;
       AnyIs TStr; AnyGet TBool; Narrow (TClass cls); JobSubmit; JobOp "done"; ExecutorNew; ClassObject cls; Reflect ("get", Some TInt); Reflect ("fields", None) ]
     @ List.map (fun l -> DynTo (TInt, l)) (all "lent" [ LKeep; LRead; LHold; LBack; LRefuse; LBytes; LLoop ])
     @ List.concat_map (fun f -> [ StoreFixed f; WrapFixed f ]) fixed)

let builtins =
  let info = { bcall = CForm; bfails = false; balloc = None; bwaits = false; level = Pure; writes_receiver = false; args_escape = ArgsPrinted } in
  List.map (fun bk -> { bk; info }) bkinds
  @ List.map (fun bcall -> { bk = Runtime; info = { info with bcall; bfails = true; balloc = Some "allocates"; writes_receiver = true } })
      (all "bcpp" [ CFunc "snakehead::f"; CMethod "f"; CForm ])
  @ List.map (fun level -> { bk = Len; info = { info with level } }) (all "level" [ Pure; Ordered; Heap ])
  @ List.map (fun args_escape -> { bk = Abs; info = { info with args_escape } })
      (all "args_escape" [ ArgsPrinted; ArgsStored "stored in a list"; ArgsPassed ])

let () = List.iteri (fun i a -> Hashtbl.replace exception_sites (i + 1) a) (all "exception_args" [ Boxed; Leading 2 ])
let callees = all "callee"
    ([ Func func; Generic (func, [ TInt; TStr ]); Method meth; GenericMethod (meth, [ TBool ]); Super meth; Ctor (cls, 1); Ctor (cls, 2);
       Ctor (cls, 3) ] @ List.map (fun b -> Builtin b) builtins)

let uses = all "none_use" [ Passed; Attr "a"; AttrStore "a"; KeyOf; Raises "t" ]

let exprs =
  let i = int in
  List.map mk (all "edesc"
    ([ Int Int64.min_int; BigInt (Syntax.Bigint.of_string "-123456789012345678901234567890"); Float (-0.0, "-0.0"); Float (Float.nan, "nan");
       Float (Float.infinity, "1e999"); Bool false; Str "\xed\xa0\x80 a lone surrogate"; Str "\u{1F40D}\x7f\t\"\\/"; Bytes "\x00\xff\"";
       None_; Local (var "v"); Const (const "K" (i 1)); Self; Field (i 1, cls, field);
       Arith (A.MatMult, i 1, i 2); Neg (i 1); Not (i 1); Compare (A.NotIn, i 1, i 2); Chain ([ i 1; i 2; i 3 ], [ A.Lt; A.GtE ]);
       And [ i 1; i 2 ]; Or [ i 1; i 2 ]; IfExp (i 1, i 2, i 3); Index (i 1, i 2); ListLit []; TupleLit [ i 1 ]; Pack [ (i 1, true); (i 2, false) ];
       Format (all "fpart" [ FLit "a"; FValue (i 1); FFixed (i 2, 3) ]); ToFloat (i 1); Widen (i 1); ToUnion (1, i 1); WidenUnion (i 1);
       UnionCast (i 1); UnionGet (i 1, 2); IsInstance (i 1, 2); InstanceOf (i 1, cls); TypeOf (i 1); Closure func; FuncRef func;
       GenericRef (func, [ TInt ]); BoundMethod (i 1, meth); HasField (i 1, field, true); CallValue (i 1, [ i 2; i 3 ], [ 1; 0 ]);
       Truth (i 1); IsNone (i 1, false); Operator ("__add__", cls, meth, i 1, i 2); EnumMember (enum, 1); Comp (block (), var "r");
       NarrowedAs (i 1, cls, None, Passed) ]
     @ List.map (fun e -> Const e) runtime_consts
     @ List.map (fun u -> NotNone (i 1, u)) uses @ List.map (fun u -> NarrowedAs (i 1, cls, Some "a", u)) uses
     @ List.map (fun t -> TypeRef t) tys @ List.map (fun e -> TypeRef (TEnum e)) enums
     @ List.map (fun c -> Call (c, [ i 1; i 2 ], [ 1; 0 ])) callees))

let stmts =
  let i = int and v = var and b = block in
  let handler hvar hunbind = { htype = cls; hclasses = [ cls; generic ]; hvar; hunbind; hbody = b (); hloc = loc () } in
  List.map stmt (all "sdesc"
    ([ Assign (v "a", i 1); SetField (i 1, cls, field, i 2); SetIndex (i 1, i 2, i 3); AugLocal (v "a", A.Add, i 1);
       AugField (i 1, cls, field, A.Pow, i 2); AugIndex (i 1, i 2, A.LShift, i 3); Unpack ([ v "a"; v "b" ], i 1); If (i 1, b (), b ());
       While (i 1, b ()); ForRange (v "a", i 1, i 2, Int64.min_int, b ()); ForList (v "a", i 1, b ()); ForIter (v "a", i 1, b ());
       Return None; Return (Some (i 1)); Break; Continue; Pass; Raise (Some (i 1), None); Raise (None, Some (v "e"));
       Try (b (), [ handler (Some (v "e")) None; handler None (Some (v "e")) ], b (), b ()); With (i 1, Some (v "a"), meth, other, b ());
       With (i 1, None, meth, other, b ()); Yield (i 1, Some (v "a")); Yield (i 1, None); YieldFrom (i 1, Some (v "a")); Await (i 1, None);
       SuperInit; BaseInit (meth, [ i 1; i 2 ], [ 1; 0 ]) ]
     @ List.map (fun x -> ExprStmt x) exprs))

let program =
  (* a class of each kind, and one with no field at what a new class has (Read starts from it) *)
  let kinds = List.map (fun k -> { (new_class "K") with ckind = k })
      (all "ckind" [ CKPlain; CKNamedTuple; CKTypedDict [ "k" ]; CKProtocol; CKErased generic ]) in
  func.body <- stmts;
  func.mono <- [ ([ TInt ], instance) ];
  meth.mbody <- block ();
  meth.moverrides <- [ other ];
  meth.mmono <- [ ([ TStr ], other) ];
  enum.emethods <- [ ("f", func) ];
  enum.estr <- Some func;
  enum.erepr <- Some instance;
  cls.base <- Some Semantic.Exceptions.base_exc; cls.dataclass <- true; cls.frozen <- true; cls.value <- true; cls.fields <- [ field ];
  cls.methods <- [ meth; other ]; cls.fields_done <- false; cls.decorators <- [ loc () ]; cls.doc <- Some "doc"; cls.printed <- true;
  cls.compared <- true; cls.host_export <- true; cls.cmod <- "m"; cls.two_phase <- true; cls.init_skipped <- true;
  cls.skips_base_init <- true; cls.maybe_unset <- [ "x" ]; cls.tparams <- definition.type_params; cls.targs <- [ TInt ];
  cls.origin <- Some generic; cls.deq <- false; cls.dorder <- true; cls.dhash <- true; cls.drepr <- false; cls.dfields <- [ field ];
  cls.classvars <- [ const "V" (int 1) ]; cls.subclasses <- [ generic ]; cls.dinit <- Some meth; cls.dnoinit <- true; cls.ordered <- true;
  cls.hashed <- true; cls.ckind <- CKNamedTuple; cls.dslots <- true; cls.dstr <- Some meth; cls.dstr_used <- true; cls.dfmt <- Some other;
  cls.dfmt_used <- true; cls.moved <- [ ("NAMES", "$class_C_NAMES") ]; cls.finals <- [ "NAMES" ];
  let self = { cls with cself = true; origin = Some cls; base = Some cls; fields = []; methods = [] } in
  cls.selfty <- Some self;
  Hashtbl.replace instance_attributes ("m", "C", field.fname) ();
  host_cls.methods <- [ getter ];
  (* the checker's tables *)
  Hashtbl.replace host_pymods "ns::H" "h";
  Hashtbl.replace host_properties "ns::H::get" ();
  Hashtbl.replace host_setters "ns::H::get" setter;
  Hashtbl.replace mod_files "m" "dir/m.py";
  Hashtbl.replace mod_pynames "m" "pkg.m";
  Hashtbl.replace rebound_vars ("m", "v") ();
  Hashtbl.replace nt_order_used ("m", "C", "lt_") ();
  Hashtbl.replace protocol_tvars "P_x" generic;
  Hashtbl.replace Semantic.Types.dynamic_mods "m" ();
  Hashtbl.replace Semantic.Context.mod_inits "m" instance;
  Hashtbl.replace Semantic.Check.flags 1 (var "$set_c");
  Syntax.Ctxmgr.name_source ~file:"dir/m.py" "f" func.floc_.line "source";
  all_classes := [ host_cls; cls ];
  ne_defaults := [ (cls, meth) ];
  program_reflects := true;
  Semantic.Type_args.classes := [ cls ];
  let m =
    { mod_name = "m"; file = "m.py"; source = "print('\u{e9}')\n"; doc = Some "doc"; main = Some func; private_names = [ "_p" ];
      items = all "item" ([ IClass cls; IFunc func; IConst (const "K" (int 1)); IEnum enum ] @ List.map (fun k -> IClass k) kinds);
      host_imports = all "host_import" [ HostHeader "h.hpp"; HostModule "h" ]; stmt_locs = Hashtbl.create 1;
      closures = [ (instance, func) ]; method_closures = [ (instance, cls) ]; imports = [ "n" ] } in
  let n = { m with mod_name = "n"; items = []; main = None; doc = None; host_imports = []; closures = []; method_closures = [] } in
  { name = "sample"; root = m; modules = [ n; m ] }

(* -- the comparison ---------------------------------------------------------------------- *)

(* Whether two values are the same graph, whatever they share: equal texts say what is one
   record and what is two (Write numbers them by identity), this that no value changed in both
   directions at once (two constructors written as one node). Cycles end at a pair met before. *)
let same_graph a b =
  let met : (int, (Obj.t * Obj.t) list) Hashtbl.t = Hashtbl.create 4096 in
  let rec go path a b =
    if a != b then
      if Obj.is_int a || Obj.is_int b || Obj.tag a <> Obj.tag b then fail "the program read back differs at %s" (String.concat "." (List.rev path))
      else if Obj.tag a >= Obj.no_scan_tag then
        (if compare a b <> 0 then fail "the program read back differs at %s" (String.concat "." (List.rev path)))
      else begin
        let h = Hashtbl.hash a in
        let pairs = Option.value (Hashtbl.find_opt met h) ~default:[] in
        if not (List.exists (fun (x, y) -> x == a && y == b) pairs) then begin
          Hashtbl.replace met h ((a, b) :: pairs);
          if Obj.size a <> Obj.size b then fail "the program read back differs at %s" (String.concat "." (List.rev path))
          else for i = 0 to Obj.size a - 1 do go (string_of_int i :: path) (Obj.field a i) (Obj.field b i) done
        end
      end in
  go [] (Obj.repr a) (Obj.repr b)

let () =
  check_covered "" "../../src/hir/hir.ml" ~without:[];
  (* the HIR holds expressions of the syntax only: a definition's body is checked, in the HIR *)
  check_covered "Ast." "../../src/syntax/ast.ml" ~without:[ "stmt_desc"; "pattern_desc" ];
  let text = Hirjson.Write.to_string ~source:"m.py" program in
  (match Hirjson.Read.of_string text with
   | exception Failure m -> fail "the reader refuses what the writer wrote: %s" m
   | source, read ->
     if source <> "m.py" then fail "the source's name: %s" source;
     let again = Hirjson.Write.to_string ~source read in
     if again <> text then begin
       let rec first n = function
         | a :: r, b :: s -> if a = b then first (n + 1) (r, s) else fail "line %d of the JSON differs:\n%s\n%s" n a b
         | _ -> fail "the JSON's lengths differ" in
       first 1 (String.split_on_char '\n' text, String.split_on_char '\n' again)
     end;
     (* the statements' places, which are not written: made again from the statements *)
     let places = read.root.stmt_locs in
     if List.exists (fun (s : stmt) -> Hashtbl.find_opt places s.id <> Some s.sloc) stmts then fail "the statements' places are not all there";
     let compared (p : program) = List.map (fun m -> { m with stmt_locs = program.root.stmt_locs }) p.modules in
     same_graph (compared program) (compared read));
  if !failed > 0 then exit 1;
  print_endline "hirjson: ok"
