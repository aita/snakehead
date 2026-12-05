(* bytes and bytearray (COMPILER.md, "bytes and bytearray"): their constructors, methods and
   codecs, checked. The checker passes its own check of an expression ([chk]: Check.check_expr
   of the function's state), so that this module stays apart from its recursion. *)

module A = Syntax.Ast
open Hir
open Context
open Types
open Builtin_facts

let error = Syntax.Diag.error

type chk = ?expected:ty -> A.expr -> expr

let is_byte_seq = function TBytes | TByteArray -> true | _ -> false

let class_cpp = function TBytes -> "snakehead::bytes" | _ -> "snakehead::bytearray"

let alloc_of = function TBytes -> "allocates a bytes" | TByteArray -> "allocates a bytearray" | TStr -> "allocates a str" | TList _ -> "allocates a list" | _ -> "allocates"

(* -- codecs -------------------------------------------------------------------------- *)

type codec = Utf8 | Ascii | Latin1

(* An encoding's name as CPython's codec registry finds it (encodings.normalize_encoding and
   encodings.aliases): lower case, each run of other characters than letters, digits and '.'
   one '_'. The three codecs the runtime has, with their aliases; any other is CPython's
   LookupError, which the compiler reports (the name must be a constant). *)
let codec_of_name loc (name : string) =
  let b = Buffer.create (String.length name) in
  let gap = ref false in
  String.iter (fun c ->
      let c = Char.lowercase_ascii c in
      if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '.' then begin
        if !gap && Buffer.length b > 0 then Buffer.add_char b '_';
        gap := false;
        Buffer.add_char b c
      end else gap := true) name;
  match Buffer.contents b with
  | "utf_8" | "utf8" | "u8" | "utf" | "utf8_ucs2" | "utf8_ucs4" | "cp65001" -> Utf8
  | "ascii" | "646" | "ansi_x3.4_1968" | "ansi_x3_4_1968" | "ansi_x3.4_1986" | "cp367" | "csascii" | "ibm367"
  | "iso646_us" | "iso_646.irv_1991" | "iso_ir_6" | "us" | "us_ascii" -> Ascii
  | "latin_1" | "latin1" | "latin" | "l1" | "8859" | "cp819" | "csisolatin1" | "iso8859" | "iso8859_1" | "iso_8859_1"
  | "iso_8859_1_1987" | "iso_ir_100" -> Latin1
  | _ ->
    error loc "unknown encoding: %s (CPython raises LookupError; the encodings are utf-8, ascii and latin-1 yet)" name

let codec_suffix = function Utf8 -> "utf8" | Ascii -> "ascii" | Latin1 -> "latin1"

(* encoding= and errors=: literals (the codec is chosen when compiling), errors only 'strict' *)
let codec_arg loc (e : A.expr option) =
  match e with
  | None -> Utf8
  | Some { desc = A.Constant (A.Str s); loc } -> codec_of_name loc s
  | Some e -> error e.loc "the encoding must be a str literal here (the codec is chosen when compiling)"

let errors_arg (e : A.expr option) =
  match e with
  | None | Some { desc = A.Constant (A.Str "strict"); _ } -> ()
  | Some { desc = A.Constant (A.Str s); loc } ->
    error loc "errors='%s' is not supported yet (only 'strict', the default: an error is a fault)" s
  | Some e -> error e.loc "errors= must be a str literal here ('strict')"

(* Arguments to named parameters, by position then by keyword, as CPython binds them. *)
let bind loc what (names : string list) (args : A.expr list) (kws : A.keyword list) =
  let slots = Array.make (List.length names) None in
  if List.length args > Array.length slots then error loc "%s takes at most %d argument(s)" what (Array.length slots);
  List.iteri (fun i a -> slots.(i) <- Some a) args;
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some n -> (
        match List.find_index (( = ) n) names with
        | Some i when slots.(i) = None -> slots.(i) <- Some k.value
        | Some _ -> error k.kloc "%s got multiple values for argument '%s'" what n
        | None -> error k.kloc "%s got an unexpected keyword argument '%s'" what n)) kws;
  Array.to_list slots

(* s.encode(encoding, errors), bytes(s, encoding), bytearray(s, encoding): the encoder of the
   codec, a bytes (copied into a bytearray for one) *)
let encode loc (s : expr) codec (result : ty) =
  let b = call_rt (runtime ~faults:true ~allocates:"allocates a bytes" (CFunc ("snakehead::encode_" ^ codec_suffix codec))) TBytes loc [ s ] in
  if result = TBytes then b
  else call_rt (runtime ~allocates:"allocates a bytearray" (CFunc "snakehead::bytearray::of_view")) TByteArray loc [ b ]

let str_encode (chk : chk) loc (s : expr) (args : A.expr list) kws =
  match bind loc "str.encode()" [ "encoding"; "errors" ] args kws with
  | [ enc; errs ] ->
    ignore chk;
    errors_arg errs;
    encode loc s (codec_arg loc enc) TBytes
  | _ -> assert false

(* -- arguments ----------------------------------------------------------------------- *)

let int_arg (chk : chk) what (a : A.expr) =
  let x = chk ~expected:TInt a in
  no_any x ("passing it to " ^ what);
  expect_ty a.loc ~target:TInt x

(* a bytes-like argument: a bytes or a bytearray (the C++ takes either as a ByteView) *)
let byte_like (chk : chk) what (a : A.expr) =
  let x = chk a in
  no_any x ("passing it to " ^ what);
  if not (is_byte_seq x.ty) then error a.loc "%s takes a bytes-like object (bytes or bytearray), not %s" what (ty_name x.ty);
  x

(* an int (a byte) or a bytes-like object: find(), index(), count(), `in` *)
let int_or_bytes (chk : chk) what (a : A.expr) =
  let x = widen (chk a) in
  no_any x ("passing it to " ^ what);
  match x.ty with
  | TInt | TBool -> expect_ty a.loc ~target:TInt x
  | t when is_byte_seq t -> x
  | t -> error a.loc "%s takes an int or a bytes-like object (bytes or bytearray), not %s" what (ty_name t)

(* `x in b`: an int in range(256) (CPython's ValueError otherwise, a fault) or a bytes-like part *)
let contains loc ~negated (b : expr) (x : expr) =
  (match x.ty with
   | TInt | TBool -> ()
   | t when is_byte_seq t -> ()
   | t -> error x.loc "`in` on a %s takes an int or a bytes-like object, not %s" (ty_name b.ty) (ty_name t));
  let has = call_rt_ (method_fact ~writes:false ~faults:(not (is_byte_seq x.ty)) "contains") TBool loc [ b; x ] [ 1; 0 ] in
  if negated then mk (Not has) TBool loc else has

(* list[int] (or a tuple[int, ...]) where bytes(xs) and extend(xs) take ints *)
let int_list (x : expr) =
  match x.ty with
  | TList TInt -> Some x
  | TTupleOf TInt -> Some (as_seq x)
  | _ -> None

(* -- constructors -------------------------------------------------------------------- *)

(* bytes(), bytes(n), bytes(xs) of ints, bytes(b) of a bytes-like object, bytes(s, encoding[,
   errors]); bytearray(...) alike *)
let construct (chk : chk) loc (t : ty) (args : A.expr list) (kws : A.keyword list) =
  let name = ty_name t in
  let cls = class_cpp t in
  let rt ?(faults = false) fn xs = call_rt (runtime ~faults ~allocates:(alloc_of t) (CFunc (cls ^ fn))) t loc xs in
  match bind loc (name ^ "()") [ "source"; "encoding"; "errors" ] args kws with
  | [ None; None; None ] -> call_rt (runtime ~allocates:(alloc_of t) (CFunc cls)) t loc []
  | [ Some s; enc; errs ] when enc <> None || errs <> None ->
    let x = chk s in
    if x.ty <> TStr then error s.loc "%s() with an encoding takes a str, not %s" name (ty_name x.ty);
    errors_arg errs;
    if enc = None then error loc "string argument without an encoding (CPython raises TypeError)";
    encode loc x (codec_arg loc enc) t
  | [ Some s; None; None ] -> (
    let x = widen (chk s) in
    no_any x ("passing it to " ^ name ^ "()");
    match x.ty with
    | TInt -> rt ~faults:true "::of_count" [ x ]
    | TStr -> error s.loc "string argument without an encoding (CPython raises TypeError): write %s(s, \"utf-8\") or s.encode()" name
    | ty when is_byte_seq ty -> rt "::of_view" [ x ]
    | _ -> (
      match int_list x with
      | Some xs -> rt ~faults:true "::of_ints" [ xs ]
      | None -> error s.loc "%s() of a %s is not supported (an int, a list of ints, bytes, bytearray or a str with an encoding is)" name (ty_name x.ty)))
  | _ -> error loc "%s() takes a source, then an encoding and errors" name

(* bytes.fromhex(s), bytearray.fromhex(s) *)
let fromhex (chk : chk) loc (t : ty) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s.fromhex() takes no keyword arguments" (ty_name t);
  match args with
  | [ a ] ->
    let x = chk a in
    if x.ty <> TStr then error a.loc "%s.fromhex() takes a str here, not %s" (ty_name t) (ty_name x.ty);
    call_rt (runtime ~faults:true ~allocates:(alloc_of t) (CFunc (class_cpp t ^ "::fromhex"))) t loc [ x ]
  | _ -> error loc "%s.fromhex() takes exactly one argument" (ty_name t)

(* -- methods ------------------------------------------------------------------------- *)

let call_method loc (b : expr) ret name ~writes ~faults ?allocates (xs : expr list) =
  call_rt (method_fact ?allocates ~writes ~faults name) ret loc (b :: xs)

(* A method of a bytes or a bytearray [b] (of type [t]) *)
let method_call (chk : chk) loc (b : expr) (t : ty) attr (args : A.expr list) (kws : A.keyword list) =
  let what = Printf.sprintf "%s.%s()" (ty_name t) attr in
  let no_kws () = if kws <> [] then error loc "%s takes no keyword arguments" what in
  let alloc = alloc_of t in
  let bounds rest = List.map (int_arg chk what) rest in
  match (attr, t) with
  | "decode", _ -> (
    match bind loc what [ "encoding"; "errors" ] args kws with
    | [ enc; errs ] ->
      errors_arg errs;
      let c = codec_arg loc enc in
      call_method loc b TStr ("decode_" ^ codec_suffix c) ~writes:false ~faults:(c <> Latin1) ~allocates:"allocates a str" []
    | _ -> assert false)
  | "hex", _ ->
    no_kws ();
    if args <> [] then error loc "%s with a separator is not supported yet" what;
    call_method loc b TStr "hex" ~writes:false ~faults:false ~allocates:"allocates a str" []
  | ("find" | "index" | "count"), _ -> (
    no_kws ();
    match args with
    | part :: (([] | [ _ ] | [ _; _ ]) as rest) ->
      let p = int_or_bytes chk what part in
      call_method loc b TInt attr ~writes:false ~faults:(attr = "index" || not (is_byte_seq p.ty)) (p :: bounds rest)
    | _ -> error loc "%s takes one to three arguments" what)
  | ("startswith" | "endswith"), _ -> (
    no_kws ();
    match args with
    | { desc = A.Tuple _; loc = l } :: _ -> error l "%s of a tuple is not supported yet" what
    | part :: (([] | [ _ ] | [ _; _ ]) as rest) ->
      call_method loc b TBool attr ~writes:false ~faults:false (byte_like chk what part :: bounds rest)
    | _ -> error loc "%s takes one to three arguments" what)
  | "split", _ -> (
    match bind loc what [ "sep"; "maxsplit" ] args kws with
    | [ (None | Some { desc = A.Constant A.None_; _ }); None ] -> call_method loc b (TList t) "split" ~writes:false ~faults:false ~allocates:"allocates a list" []
    | [ (None | Some { desc = A.Constant A.None_; _ }); Some n ] ->
      call_method loc b (TList t) "split_whitespace" ~writes:false ~faults:false ~allocates:"allocates a list" [ int_arg chk what n ]
    | [ Some sep; n ] ->
      call_method loc b (TList t) "split" ~writes:false ~faults:true ~allocates:"allocates a list"
        (byte_like chk what sep :: Option.to_list (Option.map (int_arg chk what) n))
    | _ -> assert false)
  | "join", _ -> (
    no_kws ();
    match args with
    | [ a ] ->
      let x = as_seq (match a.desc with A.List [] -> chk ~expected:(TList TBytes) a | _ -> chk a) in
      (match x.ty with
       | TList e when is_byte_seq e -> ()
       | ty -> error a.loc "%s takes a list of bytes or of bytearrays here, not %s" what (ty_name ty));
      call_method loc b t "join" ~writes:false ~faults:false ~allocates:alloc [ x ]
    | _ -> error loc "%s takes exactly one argument" what)
  | "replace", _ -> (
    match bind loc what [ "old"; "new"; "count" ] args kws with
    | [ Some o; Some n; c ] ->
      call_method loc b t "replace" ~writes:false ~faults:false ~allocates:alloc
        ([ byte_like chk what o; byte_like chk what n ] @ Option.to_list (Option.map (int_arg chk what) c))
    | _ -> error loc "%s takes two or three arguments" what)
  | ("strip" | "lstrip" | "rstrip"), _ -> (
    no_kws ();
    match args with
    | [] | [ { desc = A.Constant A.None_; _ } ] -> call_method loc b t attr ~writes:false ~faults:false ~allocates:alloc []
    | [ a ] -> call_method loc b t attr ~writes:false ~faults:false ~allocates:alloc [ byte_like chk what a ]
    | _ -> error loc "%s takes at most one argument" what)
  | ("upper" | "lower"), _ ->
    no_kws ();
    if args <> [] then error loc "%s takes no arguments" what;
    call_method loc b t attr ~writes:false ~faults:false ~allocates:alloc []
  (* a bytearray's own *)
  | "append", TByteArray -> (
    no_kws ();
    match args with
    | [ a ] -> call_method loc b TNone "append" ~writes:true ~faults:true ~allocates:"grows a bytearray, which can allocate" [ int_arg chk what a ]
    | _ -> error loc "%s takes exactly one argument" what)
  | "extend", TByteArray -> (
    no_kws ();
    match args with
    | [ a ] ->
      let x = chk a in
      no_any x ("passing it to " ^ what);
      let x = if is_byte_seq x.ty then x
        else match int_list x with
          | Some xs -> xs
          | None -> error a.loc "%s takes bytes, a bytearray or a list of ints here, not %s" what (ty_name x.ty) in
      call_method loc b TNone "extend" ~writes:true ~faults:(not (is_byte_seq x.ty)) ~allocates:"grows a bytearray, which can allocate" [ x ]
    | _ -> error loc "%s takes exactly one argument" what)
  | "pop", TByteArray -> (
    no_kws ();
    match args with
    | [] -> call_method loc b TInt "pop" ~writes:true ~faults:true []
    | [ i ] -> call_method loc b TInt "pop" ~writes:true ~faults:true [ int_arg chk what i ]
    | _ -> error loc "%s takes at most one argument" what)
  | "insert", TByteArray -> (
    no_kws ();
    match args with
    | [ i; x ] ->
      call_method loc b TNone "insert" ~writes:true ~faults:true ~allocates:"grows a bytearray, which can allocate"
        [ int_arg chk what i; int_arg chk what x ]
    | _ -> error loc "%s takes exactly two arguments" what)
  | "remove", TByteArray -> (
    no_kws ();
    match args with
    | [ x ] -> call_method loc b TNone "remove" ~writes:true ~faults:true [ int_arg chk what x ]
    | _ -> error loc "%s takes exactly one argument" what)
  | ("clear" | "reverse"), TByteArray ->
    no_kws ();
    if args <> [] then error loc "%s takes no arguments" what;
    call_method loc b TNone attr ~writes:true ~faults:false []
  | "copy", TByteArray ->
    no_kws ();
    if args <> [] then error loc "%s takes no arguments" what;
    call_method loc b TByteArray "copy" ~writes:false ~faults:false ~allocates:alloc []
  | ("append" | "extend" | "pop" | "insert" | "remove" | "clear" | "reverse" | "copy"), _ ->
    error loc "bytes has no method %s (a bytes cannot be changed; a bytearray can)" attr
  | _ -> error loc "%s is not supported yet" what

(* -- operators ----------------------------------------------------------------------- *)

(* a + b (of the left operand's type), a * n, n * a; None for other operands *)
let binop loc op (a : expr) (b : expr) =
  match (op, a.ty, b.ty) with
  | A.Add, ta, tb when is_byte_seq ta && is_byte_seq tb -> Some (mk (Arith (A.Add, a, b)) ta loc)
  | A.Mult, ta, TInt when is_byte_seq ta -> Some (mk (Arith (A.Mult, a, b)) ta loc)
  | A.Mult, TInt, tb when is_byte_seq tb -> Some (mk (Arith (A.Mult, a, b)) tb loc)
  | _ -> None

(* b[i] (an int) and its slices (of its type) *)
let index loc (v : expr) (i : expr) =
  if i.ty <> TInt then error i.loc "a %s index must be an int" (ty_name v.ty);
  mk (Index (v, i)) TInt loc

let slice loc (v : expr) (lo : expr) (hi : expr) =
  call_rt_ (runtime ~allocates:(alloc_of v.ty) (CMethod "slice")) v.ty loc [ v; lo; hi ] [ 0; 1; 2 ]

let slice_step loc (v : expr) (lo : expr) (hi : expr) (st : expr) =
  call_rt_ (runtime ~faults:true ~allocates:(alloc_of v.ty) (CMethod "slice")) v.ty loc [ v; lo; hi; st ] [ 0; 1; 2; 3 ]

(* list(b): its bytes as ints *)
let to_list loc (x : expr) = call_rt (method_fact ~allocates:"allocates a list" ~writes:false ~faults:false "to_list") (TList TInt) loc [ x ]
