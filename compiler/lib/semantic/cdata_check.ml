(* SPDX-License-Identifier: MIT *)
(* cdata, the C values of snakehead.ffi (docs/hosts.md, "snakehead.ffi"): the operations of a
   generated module's `ffi` (new, NULL, cast, string, buffer, sizeof) and of the values its `lib`
   gives, checked. cffi decides everything about a cdata when the program runs, from its C type;
   here the C type is known when compiling: each has a class record of the compiler's own, as a
   host class has ([class_of]), so that a cdata goes wherever an object does (a local, a field, a
   list). All of them are the runtime's one C++ class, snakehead::ffi::CData; what differs is the
   function each operation calls, by the C++ type of what it reads or writes.

   What cffi finds wrong with a cdata's type (indexing a number, a pointer of another type) is an
   error when compiling, in cffi's words where it has some; what it finds wrong with its value
   (an index, a null pointer, an integer's range) raises, as cffi does.

   The checker passes its own check of an expression ([chk]), as it does to Bytes_check. *)

module A = Syntax.Ast
open Hir
open Context
open Types
open Builtin_facts

let error = Syntax.Diag.error

type chk = ?expected:ty -> A.expr -> expr

(* -- the classes --------------------------------------------------------------------- *)

type data =
  | Data of Ffi.cmod * Cdef.ctype  (** a pointer, an array, a struct *)
  | Number of Cdef.ctype  (** what ffi.cast to a number type gives *)
  | Buffer  (** ffi.buffer(...) *)

(* The classes made so far, each with what it stands for: one per C type (a struct's name is its
   module's own). Lifetime: one program (Ffi.reset). *)
let classes : (string * cls * data) list ref = Ffi.on_reset (ref [])

let () = Types.cdata_class := (fun n -> Option.map (fun (_, c, _) -> c) (List.find_opt (fun (_, (c : cls), _) -> c.cname = n) !classes))

(* Whether the program has any cdata: what the checker's hooks ask first. *)
let any () = !classes <> []

let data_of (t : ty) =
  match t with
  | TClass c when any () -> Option.map (fun (_, _, d) -> d) (List.find_opt (fun (_, k, _) -> k == c) !classes)
  | _ -> None

let is_cdata t = data_of t <> None

let rec has_record (t : Cdef.ctype) = match t.d with
  | Cdef.Rec _ -> true
  | Cdef.Ptr b | Cdef.Arr (b, _) -> has_record b
  | Cdef.Fn (r, xs) -> List.exists has_record (r :: xs)
  | Cdef.Void | Cdef.Scalar _ -> false

let make_class key name cpp data =
  let c = { (builtin_class name None) with cbuiltin = false; chost = Some cpp; frozen = true; drepr = false; deq = false } in
  (* the members the runtime's class has under CPython's names: its text, ==, and its hash *)
  let mast name = { A.fname = name; fargs = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
                    body = []; decorators = []; returns = None; type_params = []; is_async = false } in
  let other = { pname = "other"; pty = TClass c; pdefault = None; pkind = Positional;
                pvar = new_var "other" (TClass c) } in
  let meth name ?(params = []) ret = { mname = name; mcls = c; msig = { params; ret }; mbody = []; mloc = A.no_loc; mdoc = None; mast = mast name;
                        mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None;
                        munsafe = None; mhost = None; mmono = [] } in
  c.methods <- [ meth "__repr__" TStr; meth "__eq__" ~params:[ other ] TBool; meth "__hash__" TInt ];
  classes := (key, c, data) :: !classes;
  c

let class_for key name cpp data =
  match List.find_opt (fun (k, _, _) -> k = key) !classes with
  | Some (_, c, _) -> c
  | None -> make_class key name cpp data

let class_of (m : Ffi.cmod) (t : Cdef.ctype) =
  let n = Cdef.show t in
  class_for ((if has_record t then m.mname ^ ":" else "") ^ n) ("cdata_" ^ Ffi.mangle_type n) "snakehead::ffi::CData" (Data (m, t))

let number_class (t : Cdef.ctype) =
  let n = Cdef.show t in
  class_for ("number:" ^ n) ("cdata_" ^ Ffi.mangle_type n) "snakehead::ffi::CData" (Number t)

let buffer_class () = class_for "buffer" "ffi_buffer" "snakehead::ffi::Buffer" Buffer

(* The type of the Python value cffi reads a C value of type [t] as. *)
let ty_of m (t : Cdef.ctype) =
  match t.d with
  | Cdef.Void -> TNone
  | Cdef.Scalar (_, _, Cdef.KInt) -> TInt
  | Cdef.Scalar (_, _, Cdef.KFloat) -> TFloat
  | Cdef.Scalar (_, _, Cdef.KBool) -> TBool
  | Cdef.Scalar (_, _, Cdef.KChar) -> TBytes
  | Cdef.Ptr _ | Cdef.Arr _ | Cdef.Rec _ | Cdef.Fn _ -> TClass (class_of m t)

(* What an error calls a value: cffi's words for a cdata. *)
let describe (t : ty) =
  match data_of t with
  | Some (Data (_, t) | Number t) -> "cdata '" ^ Cdef.show t ^ "'"
  | Some Buffer -> "ffi.buffer"
  | None -> (match t with TNone -> "NoneType" | t -> ty_name t)

(* -- calls of the runtime ------------------------------------------------------------- *)

(* A C type's constant (Lower.Ffi_cpp), as a template argument *)
let type_arg (t : Cdef.ctype) = Ffi.note_type !cur_mod t; Ffi.type_cpp t

let allocates = "makes a cdata, which allocates"

let rt ?(fails = false) ?allocates ?(writes = false) name targs ty loc args order =
  let name = "snakehead::ffi::" ^ name ^ (if targs = [] then "" else "<" ^ String.concat ", " targs ^ ">") in
  call_rt_ (runtime ~fails ?allocates ~level:(if writes then Heap else Pure) ~writes ~escape:in_container (CFunc name)) ty loc args order

let seq n = List.init n Fun.id
let int_lit loc n = mk (Int (Int64.of_int n)) TInt loc

(* -- pointers' types ------------------------------------------------------------------- *)

let pointer_to (t : Cdef.ctype) = Cdef.plain (Cdef.Ptr t)
let is_void (t : Cdef.ctype) = t.d = Cdef.Void
(* a char, a signed char or an unsigned char: what a bytes initializes *)
let is_byte (t : Cdef.ctype) = match t.d with Cdef.Scalar (("char" | "signed char" | "unsigned char" | "int8_t" | "uint8_t"), _, _) -> true | _ -> false

(* lib.NAME, an integer constant of the cdef: the value it gives, or the header's *)
let constant (m : Ffi.cmod) loc attr : expr option =
  Option.map (fun (c : Cdef.const) ->
      match c.value with
      | Some v -> mk (Int v) TInt loc
      | None -> rt ~fails:(not !Syntax.Int_mode.bigint) "constant" [ Ffi.const_c m c ] TInt loc [] [])
    (List.find_opt (fun (c : Cdef.const) -> c.cname = attr) m.consts)

(* A cdata where a C pointer of type [target] is wanted: one of the same type, an array of its
   items, or a `void *` either way, as cffi takes them ([bytes]: a C function's argument, which
   may be a bytes for a `char *` or a `void *`). *)
let to_pointer ?(bytes = false) (m : Ffi.cmod) (target : Cdef.ctype) (x : expr) : expr =
  let item = match target.d with Cdef.Ptr b -> b | _ -> target in
  let name = Cdef.show target in
  match (x.ty, data_of x.ty) with
  | TBytes, _ when bytes && (is_byte item || is_void item) ->
    rt ~allocates "of_bytes" [] (ty_of m (pointer_to Cdef.char_)) x.loc [ x ] [ 0 ]
  | _, Some (Data (_, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) ->
    if is_void item || is_void b || Cdef.show b = Cdef.show item then x
    else error x.loc "initializer for ctype '%s' must be a pointer to same type, not %s (write ffi.cast(\"%s\", x) if it is meant)" name (describe x.ty) name
  | TList _, _ -> error x.loc "a list for a '%s' argument is not supported: pass ffi.new(\"%s[]\", xs)" name (Cdef.show item)
  | t, _ -> error x.loc "initializer for ctype '%s' must be a cdata pointer, not %s" name (describe t)

(* -- calls of a C function ------------------------------------------------------------- *)

let is_plain (t : Cdef.ctype) = match t.d with Cdef.Scalar _ | Cdef.Void -> true | _ -> false

(* The signature the checker keeps for [f], from the one it read (Ffi.signature_text, where
   `object` stands for a cdata). *)
let signature (m : Ffi.cmod) (f : Cdef.fn) (s : Hir.signature) : Hir.signature =
  { params = List.map2 (fun p (t : Cdef.ctype) -> let pty = ty_of m t in { p with pty; pvar = { p.pvar with vty = pty } }) s.params f.args;
    ret = ty_of m f.ret }

(* A result cffi makes an object of: the wrapper allocates it *)
let result_allocates (f : Cdef.fn) = match f.ret.d with
  | Cdef.Void -> false
  | Cdef.Scalar (_, _, k) -> k = Cdef.KChar
  | _ -> true

(* The arguments of a call of [fn] ([n] of them, by position), each checked against its C type:
   the numbers by the checker ([scalars]), as any function's, the pointers here. *)
let arguments (chk : chk) (m : Ffi.cmod) (f : Cdef.fn) (fn : func) (args : A.expr list) (scalars : param list -> A.expr list -> expr list) : expr list =
  let all = List.combine (List.combine fn.fsig.params f.args) args in
  let plain, _ = List.partition (fun ((_, t), _) -> is_plain t) all in
  let plain = ref (scalars (List.map (fun ((p, _), _) -> p) plain) (List.map snd plain)) in
  List.map (fun ((_, (t : Cdef.ctype)), a) ->
      if is_plain t then (let x = List.hd !plain in plain := List.tl !plain; x)
      else to_pointer ~bytes:true m t (chk a)) all

(* -- reading and writing C memory ------------------------------------------------------- *)

let subscript_int (chk : chk) (i : A.expr) =
  let x = chk ~expected:TInt i in
  no_any x "indexing with it";
  expect_ty i.loc ~target:TInt x

(* What an item of [t] is read by: the runtime function, its template arguments, whether it
   allocates (a cdata, a bytes). *)
let reader (t : Cdef.ctype) =
  match t.d with
  | Cdef.Scalar (_, cpp, k) -> ("item", [ cpp ], k = Cdef.KChar)
  | _ -> ("item_cdata", [ type_arg t ], true)

let opaque (t : Cdef.ctype) = match t.d with Cdef.Rec _ | Cdef.Void | Cdef.Fn _ -> true | _ -> false

(* v[i] and v[a:b] *)
let index (chk : chk) loc (v : expr) (i : A.expr) : expr =
  let bound d = function None -> mk (Int d) TInt loc | Some b -> subscript_int chk b in
  match (data_of v.ty, i.desc) with
  | Some Buffer, A.Slice (lo, hi, None) ->
    (match (lo, hi) with
     | None, None -> rt ~allocates:"allocates a bytes" "buffer_bytes" [] TBytes loc [ v ] [ 0 ]
     | _ -> rt ~allocates:"allocates a bytes" "buffer_slice" [] TBytes loc [ v; bound 0L lo; bound Int64.max_int hi ] (seq 3))
  | Some Buffer, A.Slice _ -> error loc "an ffi.buffer's slice takes no step"
  | Some Buffer, _ -> rt ~fails:true ~allocates:"allocates a bytes" "buffer_item" [] TBytes loc [ v; subscript_int chk i ] (seq 2)
  | Some (Data (m, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })), _ ->
    (match i.desc with
     | A.Slice _ -> error loc "a slice of a cdata is not supported yet: ffi.buffer(p, n)[a:b] reads bytes, a loop the items"
     | _ -> ());
    if opaque b then error loc "%s cannot be indexed: its items' C type, '%s', has no size here" (describe v.ty) (Cdef.show b);
    let name, targs, alloc = reader b in
    rt ~fails:true ?allocates:(if alloc then Some allocates else None) name targs (ty_of m b) loc [ v; subscript_int chk i ] (seq 2)
  | _ -> error loc "cdata of type '%s' cannot be indexed" (match data_of v.ty with Some (Data (_, t) | Number t) -> Cdef.show t | _ -> "?")

(* v.name *)
let attribute loc (v : expr) name : expr = error loc "%s has no attribute '%s'" (describe v.ty) name

(* Whether [read], an assignment's target checked as a value, reads C memory (what [index]
   made of p[i]): [store] writes there. *)
let is_place (read : expr) =
  match read.e with
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc n; _ } }, v :: _, _) when any () ->
    String.starts_with ~prefix:"snakehead::ffi::" n && is_cdata v.ty
  | _ -> false

(* A value stored into C memory of type [t], checked as cffi's initializers are: the runtime
   function's name, its template arguments and the value. *)
let stored (chk : chk) (m : Ffi.cmod) (t : Cdef.ctype) (value : A.expr) =
  let number cpp ty =
    let x = chk ~expected:ty value in
    no_any x "storing it into C memory";
    ("set_item", [ cpp ], expect_ty value.loc ~target:ty x) in
  match t.d with
  | Cdef.Scalar (_, cpp, Cdef.KInt) -> number cpp TInt
  | Cdef.Scalar (_, cpp, Cdef.KFloat) -> number cpp TFloat
  | Cdef.Scalar (_, cpp, Cdef.KBool) -> number cpp TBool
  | Cdef.Scalar (_, cpp, Cdef.KChar) ->
    let x = chk value in
    if x.ty <> TBytes then error value.loc "initializer for ctype 'char' must be a bytes of length 1, not %s" (describe x.ty);
    ("set_item", [ cpp ], x)
  | Cdef.Ptr _ -> ("set_item_pointer", [], to_pointer m t (chk value))
  | _ -> error value.loc "assigning a whole '%s' is not supported yet: assign its items" (Cdef.show t)

(* p[i] = value, [read] being p[i] checked as a value: the value first, as CPython evaluates it *)
let store (chk : chk) loc (read : expr) (value : A.expr) : expr =
  match read.e with
  | Call (_, [ b; i ], _) -> (
    match data_of b.ty with
    | Some Buffer ->
      let x = chk value in
      if x.ty <> TBytes then error value.loc "must assign a bytes of length 1, not %s" (describe x.ty);
      rt ~fails:true ~writes:true "set_buffer_item" [] TNone loc [ b; i; x ] [ 2; 0; 1 ]
    | Some (Data (m, { d = Cdef.Ptr t | Cdef.Arr (t, _); _ })) ->
      let name, targs, x = stored chk m t value in
      rt ~fails:true ~writes:true name targs b.ty loc [ b; i; x ] [ 2; 0; 1 ]
    | _ -> error loc "%s cannot be assigned to" (describe b.ty))
  | _ -> error loc "this cannot be assigned to"

(* b[lo:hi] = value, of an ffi.buffer *)
let store_slice (chk : chk) loc (b : expr) lo hi st (value : A.expr) : expr =
  match data_of b.ty with
  | Some Buffer ->
    if st <> None then error loc "an ffi.buffer's slice takes no step";
    let x = chk value in
    if x.ty <> TBytes && x.ty <> TByteArray then error value.loc "a slice of an ffi.buffer takes a bytes or a bytearray, not %s" (describe x.ty);
    let bound d = function None -> mk (Int d) TInt loc | Some e -> subscript_int chk e in
    rt ~fails:true ~writes:true "set_buffer_slice" [] TNone loc [ b; bound 0L lo; bound Int64.max_int hi; x ] [ 3; 0; 1; 2 ]
  | _ -> error loc "assigning to a slice of a cdata is not supported yet: assign its items, or ffi.buffer(p, n)[a:b] = b\"...\""

(* The for loop's items: whether [t] is an array, which cffi iterates *)
let is_array t = match data_of t with Some (Data (_, { d = Cdef.Arr _; _ })) -> true | _ -> false

(* -- ffi.NAME ---------------------------------------------------------------------------- *)

let null (m : Ffi.cmod) loc = rt ~allocates "null" [] (TClass (class_of m (pointer_to Cdef.void))) loc [] []

let is_null (x : expr) = match x.e with
  | Call (Builtin { info = { bcall = CFunc "snakehead::ffi::null"; _ }; _ }, [], _) -> true
  | _ -> false

let later_names = [
  ("typeof", "a C type is written as a string where it is used");
  ("from_buffer", "copy with ffi.buffer(p, n)[:] = b, or pass a bytes to a `char *` parameter");
  ("gc", "free the memory by calling the library's function");
  ("new_handle", "it comes later"); ("from_handle", "it comes later");
  ("callback", "the ABI mode's callbacks are not supported");
  ("dlopen", "ABI mode is not supported: name the library in the build file's set_source");
  ("new_allocator", "it comes later"); ("getctype", "it comes later"); ("unpack", "ffi.buffer(p, n)[:] reads bytes, a loop the items");
]

let unknown loc ffi attr =
  match List.assoc_opt attr later_names with
  | Some why -> error loc "%s.%s is not supported yet: %s" ffi attr why
  | None -> error loc "%s has no attribute %s that Snakehead reads (new, NULL, cast, string, buffer, sizeof)" ffi attr

(* ffi.name as a value *)
let ffi_attribute (m : Ffi.cmod) loc ffi attr =
  match attr with
  | "NULL" -> null m loc
  | "new" | "cast" | "string" | "buffer" | "sizeof" -> error loc "%s.%s can only be called here" ffi attr
  | _ -> unknown loc ffi attr

(* The C type a call names in its first argument *)
let c_type (m : Ffi.cmod) what (a : A.expr) : Cdef.ctype =
  match a.desc with
  | A.Constant (A.Str text) -> Cdef.parse_type m.env ~at:a.loc text
  | _ -> error a.loc "%s takes the C type as a literal string (its type is known when compiling)" what

let unknown_size loc (t : Cdef.ctype) = error loc "cannot instantiate ctype '%s' of unknown size" (Cdef.show t)

(* What fills the array [c] of items [t] from [x], a bytes or a list: the runtime function and its
   template arguments, of "set_" (an array made already) or "new_of_" (one as long as x) *)
let array_fill (m : Ffi.cmod) (t : Cdef.ctype) ~whole (x : expr) =
  match (x.ty, t.d) with
  | TBytes, _ when is_byte t -> ("bytes", [], x)
  | TBytes, _ -> error x.loc "initializer for ctype '%s' must be a list, not bytes" whole
  | TList e, Cdef.Scalar (_, cpp, k) ->
    let want = match k with Cdef.KInt -> TInt | Cdef.KFloat -> TFloat | Cdef.KBool -> TBool | Cdef.KChar -> TBytes in
    if not (equal_ty e want) then error x.loc "initializer for ctype '%s' must be a list of %s, not %s" whole (ty_name want) (ty_name x.ty);
    ("list", [ cpp ], x)
  | TList e, Cdef.Ptr _ ->
    ignore (to_pointer m t { x with ty = e });
    ("pointers", [], x)
  | TList _, _ -> error x.loc "initializing '%s' from a list is not supported yet: assign its items" whole
  | ty, _ -> error x.loc "initializer for ctype '%s' must be a list or a bytes, not %s" whole (describe ty)

let array_value (chk : chk) (t : Cdef.ctype) (a : A.expr) =
  let expected = match t.d with
    | Cdef.Scalar (_, _, Cdef.KInt) -> Some (TList TInt) | Cdef.Scalar (_, _, Cdef.KFloat) -> Some (TList TFloat)
    | Cdef.Scalar (_, _, Cdef.KBool) -> Some (TList TBool) | _ -> None in
  (* cffi takes a tuple as a list *)
  let a = match a.desc with A.Tuple xs -> { a with desc = A.List xs } | _ -> a in
  match a.desc with A.List _ -> chk ?expected a | _ -> chk a

(* ffi.new("T *", init), ffi.new("T[n]", init), ffi.new("T[]", n or init) *)
let new_ (chk : chk) (m : Ffi.cmod) loc (a : A.expr) (init : A.expr option) : expr =
  let t = c_type m "ffi.new()" a in
  let ty = ty_of m t in
  let whole = Cdef.show t in
  let init = match init with Some { desc = A.Constant A.None_; _ } -> None | i -> i in
  match t.d with
  | Cdef.Ptr b ->
    if opaque b then unknown_size a.loc b;
    let c = rt ~fails:true ~allocates "new_item" [ type_arg t ] ty loc [] [] in
    (match init with
     | None -> c
     | Some v ->
       let name, targs, x = stored chk m b v in
       rt ~fails:true ~writes:true name targs ty loc [ c; int_lit loc 0; x ] [ 2; 0; 1 ])
  | Cdef.Arr (b, n) -> (
    if opaque b then unknown_size a.loc b;
    match (n, init) with
    | Some n, None -> rt ~fails:true ~allocates "new_array" [ type_arg t ] ty loc [ int_lit loc n ] [ 0 ]
    | Some n, Some v ->
      let c = rt ~fails:true ~allocates "new_array" [ type_arg t ] ty loc [ int_lit loc n ] [ 0 ] in
      let what, targs, x = array_fill m b ~whole (array_value chk b v) in
      rt ~fails:true ~writes:true ("set_" ^ what) targs ty loc [ c; x ] [ 1; 0 ]
    | None, None -> error loc "ffi.new(\"%s\") needs a length or an initializer (expected new array length or list/tuple/str, not NoneType)" whole
    | None, Some v -> (
      let x = widen (array_value chk b v) in
      match x.ty with
      | TInt -> rt ~fails:true ~allocates "new_array" [ type_arg t ] ty loc [ x ] [ 0 ]
      | _ ->
        let what, targs, x = array_fill m b ~whole x in
        rt ~fails:true ~allocates ("new_of_" ^ what) (type_arg t :: targs) ty loc [ x ] [ 0 ]))
  | _ -> error a.loc "expected a pointer or array ctype, got '%s'" whole

(* ffi.cast("T", x) *)
let cast (chk : chk) (m : Ffi.cmod) loc (a : A.expr) (v : A.expr) : expr =
  let t = c_type m "ffi.cast()" a in
  let x = widen (chk v) in
  no_any x "casting it";
  let number_of (n : Cdef.ctype) = match n.d with
    | Cdef.Scalar (_, _, Cdef.KFloat) -> rt "number_float" [] TFloat loc [ x ] [ 0 ]
    | Cdef.Scalar (_, cpp, _) -> rt ~fails:true "number_int" [ cpp ] TInt loc [ x ] [ 0 ]
    | _ -> assert false in
  let x = match data_of x.ty with Some (Number n) -> number_of n | _ -> if x.ty = TBool then expect_ty loc ~target:TInt (Builtins.bool_int x) else x in
  match t.d with
  | Cdef.Ptr _ -> (
    let targs = [ type_arg t ] in
    match (x.ty, data_of x.ty) with
    | TInt, _ -> rt ~allocates "cast_address" targs (ty_of m t) loc [ x ] [ 0 ]
    | _, Some (Data (_, { d = Cdef.Ptr _ | Cdef.Arr _; _ })) -> rt ~allocates "cast_pointer" targs (ty_of m t) loc [ x ] [ 0 ]
    | ty, _ -> error v.loc "cannot cast to ctype '%s' from %s" (Cdef.show t) (describe ty))
  | Cdef.Scalar (_, cpp, k) -> (
    let targs = [ type_arg t; cpp ] and ty = TClass (number_class t) in
    match (x.ty, data_of x.ty) with
    | TInt, _ -> rt ~allocates "cast_int" targs ty loc [ x ] [ 0 ]
    | TFloat, _ -> rt ~allocates "cast_float" targs ty loc [ x ] [ 0 ]
    | _, Some (Data (_, { d = Cdef.Ptr _ | Cdef.Arr _; _ })) when k = Cdef.KInt -> rt ~allocates "cast_from_pointer" targs ty loc [ x ] [ 0 ]
    | ty, _ -> error v.loc "cannot cast to ctype '%s' from %s" (Cdef.show t) (describe ty))
  | _ -> error a.loc "cannot cast to ctype '%s'" (Cdef.show t)

(* A call ffi.attr(args) *)
let ffi_call (chk : chk) (m : Ffi.cmod) loc ffi attr (args : A.expr list) (kws : A.keyword list) : expr =
  let what = ffi ^ "." ^ attr ^ "()" in
  let bind names = Bytes_check.bind loc what names args kws in
  let maxlen = function None -> mk (Int (-1L)) TInt loc | Some a -> expect_ty a.A.loc ~target:TInt (chk ~expected:TInt a) in
  match attr with
  | "new" -> (
    match bind [ "cdecl"; "init" ] with
    | [ Some a; init ] -> new_ chk m loc a init
    | _ -> error loc "%s takes a C type and an initializer" what)
  | "cast" -> (
    match bind [ "cdecl"; "ob" ] with
    | [ Some a; Some v ] -> cast chk m loc a v
    | _ -> error loc "%s takes a C type and a value" what)
  | "string" -> (
    match bind [ "cdata"; "maxlen" ] with
    | [ Some a; n ] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data (_, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) when is_byte b ->
        rt ~fails:true ~allocates:"allocates a bytes" "string" [] TBytes loc [ x; maxlen n ] (seq 2)
      | Some _ -> error a.loc "string(): unexpected %s argument" (describe x.ty)
      | None -> error a.loc "%s takes a cdata, not %s" what (describe x.ty))
    | _ -> error loc "%s takes a cdata" what)
  | "buffer" -> (
    match bind [ "cdata"; "size" ] with
    | [ Some a; n ] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data (_, ({ d = Cdef.Ptr _ | Cdef.Arr _; _ } as t))) ->
        (match t.d with
         | Cdef.Ptr b when opaque b && n = None -> error a.loc "don't know the size pointed to by '%s': give ffi.buffer() a size" (Cdef.show t)
         | _ -> ());
        rt ~allocates "buffer" [] (TClass (buffer_class ())) loc [ x; maxlen n ] (seq 2)
      | _ -> error a.loc "expected a pointer or array cdata, got %s" (describe x.ty))
    | _ -> error loc "%s takes a cdata" what)
  | "sizeof" -> (
    match bind [ "cdecl" ] with
    | [ Some ({ desc = A.Constant (A.Str _); _ } as a) ] ->
      let t = c_type m what a in
      (match t.d with
       | Cdef.Arr (_, None) | Cdef.Void | Cdef.Fn _ | Cdef.Rec _ -> error a.loc "ctype '%s' is of unknown size" (Cdef.show t)
       | _ -> ());
      rt "size_of_type" [ type_arg t ] TInt loc [] []
    | [ Some a ] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data _) -> rt "size_of" [] TInt loc [ x ] [ 0 ]
      | _ -> error a.loc "%s takes a C type as a literal string, or a cdata, not %s" what (describe x.ty))
    | _ -> error loc "%s takes a C type or a cdata" what)
  | _ -> unknown loc ffi attr

(* -- operators and built-ins --------------------------------------------------------------- *)

let pointer_item t = match data_of t with
  | Some (Data (m, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) -> Some (m, b)
  | _ -> None

(* p + n, n + p, p - n, p - q *)
let binop loc op (a : expr) (b : expr) : expr =
  let bad () = error loc "unsupported operand types %s and %s" (describe a.ty) (describe b.ty) in
  let sized (t : Cdef.ctype) =
    match t.d with
    | Cdef.Rec _ | Cdef.Fn _ -> error loc "ctype '%s' points to items of unknown size" (Cdef.show (pointer_to t))
    | _ -> () in
  match (op, pointer_item a.ty, pointer_item b.ty) with
  | (A.Add | A.Sub), Some (m, t), None when b.ty = TInt ->
    sized t;
    let p = pointer_to t in
    rt ~allocates (if op = A.Add then "add" else "subtract") [ type_arg p ] (ty_of m p) loc [ a; b ] (seq 2)
  | A.Add, None, Some (m, t) when a.ty = TInt ->
    sized t;
    let p = pointer_to t in
    rt ~allocates "add" [ type_arg p ] (ty_of m p) loc [ b; a ] [ 1; 0 ]
  | A.Sub, Some (_, t), Some (_, u) ->
    if is_array a.ty || Cdef.show t <> Cdef.show u then error loc "cannot subtract %s and %s" (describe a.ty) (describe b.ty);
    sized t;
    rt ~fails:true "distance" [] TInt loc [ a; b ] (seq 2)
  | _ -> bad ()

(* p == q, p < q ...: the addresses, of pointers of any types *)
let compare loc (op : A.cmpop) (a : expr) (b : expr) : expr =
  let not_ x = mk (Not x) TBool loc in
  match (data_of a.ty, data_of b.ty) with
  | Some (Data _), Some (Data _) -> (
    let call name x y order = rt name [] TBool loc [ x; y ] order in
    let same () =
      if is_null b then rt "is_null" [] TBool loc [ a ] [ 0 ]
      else if is_null a then rt "is_null" [] TBool loc [ b ] [ 0 ]
      else call "same" a b [ 0; 1 ] in
    match op with
    | A.Eq -> same ()
    | A.NotEq -> not_ (same ())
    | A.Lt -> call "less" a b [ 0; 1 ]
    | A.Gt -> call "less" b a [ 1; 0 ]
    | A.LtE -> not_ (call "less" b a [ 1; 0 ])
    | A.GtE -> not_ (call "less" a b [ 0; 1 ])
    | _ -> error loc "this comparison of %s and %s is not supported" (describe a.ty) (describe b.ty))
  | Some (Number _), _ | _, Some (Number _) -> error loc "a number cdata is compared as a number: write int(x) (or float(x)) first"
  | _ when a.ty = TNone || b.ty = TNone -> error loc "a cdata never equals None: a null pointer is ffi.NULL"
  | _ -> error loc "comparing %s and %s is not supported" (describe a.ty) (describe b.ty)

(* A cdata as a condition: a pointer that is not null; an array or a struct always is true *)
let truth loc (x : expr) : expr =
  match data_of x.ty with
  | Some (Data (_, { d = Cdef.Ptr _; _ })) -> mk (Not (rt "is_null" [] TBool loc [ x ] [ 0 ])) TBool loc
  | _ -> error loc "a %s as a condition is not supported (a pointer is, true when it is not null)" (describe x.ty)

(* The built-in [n] of one argument that is a cdata; None for one cdata have no meaning of
   their own for (str, print...: any object's) *)
let builtin loc n (x : expr) : expr option =
  match (n, data_of x.ty) with
  | "len", Some (Data (_, { d = Cdef.Arr _; _ })) -> Some (rt "length" [] TInt loc [ x ] [ 0 ])
  | "len", Some Buffer -> Some (rt "buffer_length" [] TInt loc [ x ] [ 0 ])
  | "len", Some _ -> error loc "%s has no len()" (describe x.ty)
  | "bytes", Some Buffer -> Some (rt ~allocates:"allocates a bytes" "buffer_bytes" [] TBytes loc [ x ] [ 0 ])
  | "bytes", Some _ -> error loc "bytes() of %s is not supported: write ffi.string(p) or ffi.buffer(p, n)[:]" (describe x.ty)
  | "list", Some (Data (m, { d = Cdef.Arr (b, _); _ })) ->
    let name, targs, _ = reader b in
    if opaque b then unknown_size loc b;
    Some (rt ~fails:true ~allocates:"allocates a list" (if name = "item" then "to_list" else "to_list_cdata") targs (TList (ty_of m b)) loc [ x ] [ 0 ])
  | "list", Some _ -> error loc "%s does not support iteration" (describe x.ty)
  | "int", Some (Number { d = Cdef.Scalar (_, _, Cdef.KFloat); _ }) ->
    Some (call FloatToInt TInt loc [ rt "number_float" [] TFloat loc [ x ] [ 0 ] ])
  | "int", Some (Number { d = Cdef.Scalar (_, cpp, _); _ }) -> Some (rt ~fails:true "number_int" [ cpp ] TInt loc [ x ] [ 0 ])
  | "float", Some (Number { d = Cdef.Scalar (_, _, Cdef.KFloat); _ }) -> Some (rt "number_float" [] TFloat loc [ x ] [ 0 ])
  | ("int" | "float"), Some _ -> error loc "%s() not supported on %s" n (describe x.ty)
  | "bool", Some _ -> Some (truth loc x)
  | _ -> None
