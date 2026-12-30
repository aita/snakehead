(* SPDX-License-Identifier: MIT *)
(* struct.pack(), unpack(), unpack_from(), pack_into(), iter_unpack() and the methods of a
   struct.Struct with a constant format, written out: the type of what unpack() gives depends on
   the format, so the checker reads it (the layout of CPython's Modules/_struct.c) and makes the
   call a tuple of typed reads, the bounds tested once, or a write for each item, in the HIR's own
   calls and tuples. The reads, the writes and the checks are functions of stdlib/struct.py. *)

open Hir
open Context
open Types
open Builtin_facts

let error = Syntax.Diag.error
let mk_stmt = Guards.mk_stmt

(* An item of a format: its code, where it is, its size (an s's or a p's count); and the bytes
   that hold none (an x's, and those that align the next item), which pack() leaves zero. *)
type item = { code : char; at : int; size : int }
type layout = { items : item list; total : int; little : bool }

exception Bad of string

(* The layout of [format], or Bad with CPython's message. A size that is the target's (a C long's, a
   pointer's, in native mode) is none this compiler knows for every target. *)
let layout (format : string) : layout =
  if String.contains format '\000' then raise (Bad "embedded null character");
  let n = String.length format in
  let native, little, start =
    if n = 0 then (true, true, 0)
    else match format.[0] with
      | '@' -> (true, true, 1)
      | '=' | '<' -> (false, true, 1)
      | '>' | '!' -> (false, false, 1)
      | _ -> (true, true, 0) in
  let too_long () = raise (Bad "total struct size too long") in
  let most = 0x7fff_ffff in
  let item_size = function
    | 'x' | 'c' | 'b' | 'B' | '?' | 's' | 'p' -> 1
    | 'h' | 'H' | 'e' -> 2
    | 'i' | 'I' | 'f' -> 4
    | 'q' | 'Q' | 'd' -> 8
    | 'l' | 'L' when not native -> 4
    | 'l' | 'L' | 'n' | 'N' | 'P' as c when native ->
      raise (Bad (Printf.sprintf "the size of '%c' in native mode is the target's, which a constant format cannot say yet: start the format with '<', '>' or '=' and write i or q" c))
    | _ -> raise (Bad "bad char in struct format") in
  let digit c = c >= '0' && c <= '9' in
  let rec go i at items =
    if i >= n then { items = List.rev items; total = at; little }
    else match format.[i] with
      | ' ' | '\t' | '\n' | '\r' | '\012' | '\011' -> go (i + 1) at items
      | c ->
        let rec count j k = if j < n && digit format.[j] then (if k > most then too_long () else count (j + 1) ((k * 10) + Char.code format.[j] - 48)) else (j, k) in
        let i, k = if digit c then count i 0 else (i, 1) in
        if i >= n then raise (Bad "repeat count given without format specifier");
        let c = format.[i] in
        let size = item_size c in
        let at = if native && size > 1 then (at + size - 1) / size * size else at in
        if k > most || at + (k * size) > most then too_long ();
        let items = match c with
          | 'x' -> items
          | 's' | 'p' -> { code = c; at; size = k } :: items
          | _ ->
            if k > 255 then raise (Bad (Printf.sprintf "%d items of '%c': more than 255 of one code are not supported yet" k c));
            List.rev_append (List.init k (fun j -> { code = c; at = at + (j * size); size })) items in
        go (i + 1) (at + (k * size)) items in
  go start 0 []

let item_ty = function
  | '?' -> TBool
  | 'e' | 'f' | 'd' -> TFloat
  | 'c' | 's' | 'p' -> TBytes
  | _ -> TInt

let signed c = match c with 'b' | 'h' | 'i' | 'l' | 'q' | 'n' -> true | _ -> false

(* What the expansion asks of the checker: a function of stdlib/struct.py called with typed
   arguments, and a value held in a hidden local (which reads it, and the statement that sets it) *)
type host = {
  call : string -> expr list -> expr;
  hold : string -> expr -> expr * stmt;
  own : var -> bool;   (* a local that no other function and no thread assigns *)
}

let int loc n = mk (Int (Int64.of_int n)) TInt loc
let flag loc b = mk (Bool b) TBool loc
let len loc x = call Len TInt loc [ x ]
let plus loc (a : expr) n = if n = 0 then a else match a.e with
    | Int k -> { a with e = Int (Int64.add k (Int64.of_int n)) }
    | _ -> mk (Arith (Syntax.Ast.Add, a, int loc n)) TInt loc

(* -- operands read more than once ------------------------------------------------------------ *)

(* An expression that reads a local of the function's or computes on ints and constants: evaluated again it gives
   the same, and it changes nothing *)
let rec plain ~own (x : expr) =
  let plain = plain ~own in
  match x.e with
  | Int _ | Str _ | Bytes _ | Bool _ | Float _ -> true
  | Local v -> own v
  | Arith ((Syntax.Ast.Add | Sub | Mult), a, b) when x.ty = TInt && a.ty = TInt && b.ty = TInt -> plain a && plain b
  | _ -> false

(* ... made anew for each use: the analyses keep what they find by the node *)
let rec again (x : expr) =
  match x.e with
  | Arith (op, a, b) -> { x with e = Arith (op, again a, again b) }
  | _ -> { x with ty = x.ty }

let le loc a b = mk (Compare (Syntax.Ast.LtE, a, b)) TBool loc
let between loc lo x hi = mk (And [ le loc lo (again x); le loc (again x) hi ]) TBool loc

(* Whether [n] bytes from [at] lie in [length] bytes, a negative [at] never. All is asked of 0, so that the bounds
   relations give an expression answer them (Opt.Simplify). An int that wraps has the room asked too: below 0,
   less an [at] near the largest int, it would come out above 0. *)
let inside loc at length n =
  let minus a b = mk (Arith (Syntax.Ast.Sub, a, b)) TInt loc in
  let room = match length.e with Int k -> int loc (Int64.to_int k - n) | _ -> minus length (int loc n) in
  let zero () = int loc 0 in
  let fits = le loc (zero ()) (minus room (again at)) in
  mk (And (le loc (zero ()) (again at) :: (if !Syntax.Int_mode.bigint then [ fits ] else [ le loc (zero ()) (again room); fits ]))) TBool loc

(* A hidden local that is [yes] where [cond] holds, else [no]: the local, and the statements that set it. (Not an
   IfExp: a local keeps its range, and so is held in a register, where the lowering makes a conditional's an int.) *)
let choose hold what loc (cond : expr) (yes : expr) (no : expr) : expr * stmt list =
  match hold what yes with
  | ({ e = Local v; _ } as x), set -> (x, [ mk_stmt (If (cond, [ set ], [ mk_stmt (Assign (v, no)) loc ])) loc ])
  | _ -> assert false

(* Where the format starts: [off] itself where its bytes are all there. Otherwise [slow], which counts a negative
   offset from the end or raises: a place in the buffer, masked to say so to the range rules. *)
let start hold loc (off : expr) length total slow =
  let mask = Int64.of_int (if Syntax.Int_mode.narrow () then 0x7fff_ffff else Relations.len_max - 1) in
  choose hold "at" loc (inside loc off (length ()) total) (again off) (mk (Arith (Syntax.Ast.BitAnd, slow (), mk (Int mask) TInt loc)) TInt loc)

(* Whether [b] is the branch of a test made here for what the read or the write cannot do itself *)
let slow_path (b : stmt list) =
  let found = ref false in
  let visit = iter_expr (fun (x : expr) -> match x.e with
      | Call (Func { name = "_start" | "_into_start" | "_int"; fmod; _ }, _, _) when Stdmods.is_std_module fmod -> found := true
      | Call (Builtin { info = { bcall = CFunc "snakehead::int_from_bytes"; _ }; _ }, _, _) -> found := true
      | _ -> ()) in
  List.iter (iter_stmt (fun s -> List.iter visit (stmt_exprs s))) b;
  !found

(* The item read from [buf], the format starting at [from] *)
let read h loc (l : layout) buf from (i : item) =
  let at = plus loc from i.at in
  match i.code with
  | '?' -> h.call "_read_bool" [ buf; at ]
  | 'e' | 'f' | 'd' -> h.call "_read_float" [ buf; at; int loc i.size; flag loc l.little ]
  | 'c' | 's' -> h.call "_read_bytes" [ buf; at; int loc i.size ]
  | 'p' -> h.call "_read_pascal" [ buf; at; int loc i.size ]
  | c -> h.call (if signed c then "_read_int" else "_read_uint") [ buf; at; int loc i.size; flag loc l.little ]

let tuple h loc l buf from =
  if l.items = [] then error loc "a format that holds no item is not supported yet: unpacking it gives an empty tuple";
  mk (TupleLit (List.map (read h loc l buf from) l.items)) (TTuple (List.map (fun i -> item_ty i.code) l.items)) loc

(* [v][k] of what unpack() or unpack_from() gave: that item is read, and no tuple made. None: another value *)
let item hold loc (v : expr) k =
  match v.e with
  | Comp (stmts, r) -> (
    match List.rev stmts with
    | { s = Assign (r', { e = TupleLit xs; _ }); _ } :: before when r' == r && Names.is_hidden r.vname ->
      (match hold "item" (List.nth xs k) with
       | { e = Local x; ty; _ }, set -> Some (mk (Comp (List.rev (set :: before), x)) ty loc)
       | _ -> None)
    | _ -> None)
  | _ -> None

(* Whether [v] fits [i], so that writing it raises nothing: None where only the write can tell. (Of an int past
   what a constant holds: no.) *)
let fits loc (i : item) (v : expr) =
  match i.code with
  | '?' | 'd' | 's' -> Some []
  | 'b' | 'B' | 'h' | 'H' | 'i' | 'I' | 'l' | 'L' | 'q' | 'Q' ->
    let bits = (8 * i.size) - if signed i.code then 1 else 0 in
    let high = if bits >= 63 then Int64.max_int else Int64.sub (Int64.shift_left 1L bits) 1L in
    let low = if signed i.code then Int64.lognot high else 0L in
    let const n = mk (Int n) TInt loc in
    Some [ between loc (const (max low (Syntax.Int_mode.min_value ()))) v (const (min high (Syntax.Int_mode.max_value ()))) ]
  | _ -> None

(* The statement writing [v] into [out] *)
let write ?(fit = false) h loc (l : layout) out from (i : item) (v : expr) =
  let at = plus loc from i.at in
  let s x = mk_stmt (ExprStmt x) loc in
  match i.code with
  | '?' ->
    s (h.call "_write_int" [ out; at; int loc 1; flag loc l.little; Builtins.bool_int v ])
  | 'e' | 'f' | 'd' -> s (h.call "_write_float" [ out; at; int loc i.size; flag loc l.little; v ])
  | 'c' -> s (h.call "_write_bytes" [ out; at; int loc 1; h.call "_char" [ v ] ])
  | 's' -> s (h.call "_write_bytes" [ out; at; int loc i.size; v ])
  | 'p' -> s (h.call "_write_pascal" [ out; at; int loc i.size; v ])
  | c ->
    let value = if fit then again v else h.call "_int" [ v; mk (Str (String.make 1 c)) TStr loc; int loc i.size; flag loc (signed c) ] in
    s (h.call "_write_int" [ out; at; int loc i.size; flag loc l.little; value ])

(* The value given for an item, as its write takes it *)
let given (i : item) (v : expr) =
  let v = widen v in
  let wants what = error v.loc "struct: '%c' takes %s, not %s" i.code what (ty_name v.ty) in
  match item_ty i.code, v.ty with
  | TBool, _ -> Builtins.bool_of v.loc v   (* (any value, by its truth) *)
  | TFloat, TFloat -> v
  | TFloat, (TInt | TBool) -> mk (ToFloat (Builtins.bool_int v)) TFloat v.loc
  | TFloat, _ -> wants "a float"
  | TInt, (TInt | TBool) -> Builtins.bool_int v
  | TInt, _ -> wants "an int"
  | _, TBytes -> v
  | _, TByteArray when i.code <> 'c' -> v
  | _ -> wants (if i.code = 'c' then "a bytes of length 1" else "a bytes")

let buffer what (b : expr) =
  match b.ty with
  | TBytes | TByteArray | TArray _ -> b
  | _ when is_view b.ty -> b
  | t -> error b.loc "%s takes a bytes, a bytearray or an array, not %s" what (ty_name t)

(* A memoryview's method for struct (stdlib/snakehead_memoryview.py) *)
let of_view name (v : expr) args =
  match v.ty with
  | TClass c ->
    let m = Option.get (find_method c name) in
    mk (Call (Method m, v :: args, List.init (1 + List.length args) Fun.id)) m.msig.ret v.loc
  | _ -> assert false

(* The [total] bytes at [at] of a view: a bytes to read them from, and where they are in it. Those of a view of a
   bytes are read in place, those of a bytearray's as they are at this moment. *)
let window hold loc (v : expr) (at : expr) total =
  let b, s = hold "window" (of_view "_window" (again v) [ again at; int loc total ]) in
  let from, t = hold "from" (of_view "_window_from" (again v) [ again at ]) in
  (b, from, [ s; t ])

(* What the items are read from: a bytearray or an array as it is at one moment, other threads or not *)
let snapshot h loc (b : expr) =
  match b.ty with
  | TByteArray | TArray _ -> { (h.call "_snapshot" [ b ]) with ty = b.ty }
  | _ -> b

(* A buffer's length in bytes: an array's own items may be of several *)
let size_of loc (b : expr) =
  match b.ty with
  | TArray _ -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::structs::byte_length")) TInt loc [ b ]
  | TClass _ -> of_view "_byte_count" b []
  | _ -> len loc b

let index what (x : expr) =
  let x = Builtins.bool_int (widen x) in
  if x.ty <> TInt then error x.loc "%s takes an int as its offset, not %s" what (ty_name x.ty);
  x

(* The whole: the statements, then the value *)
let whole h loc pre (value : expr) =
  let v, set = h.hold "struct" value in
  match v.e with
  | Local r -> mk (Comp (pre @ [ set ], r)) value.ty loc
  | _ -> assert false

let arity loc what lo hi n =
  if n < lo || n > hi then
    error loc "%s() takes %s argument%s here, got %d" what
      (if lo = hi then string_of_int lo else Printf.sprintf "%d to %d" lo hi) (if hi = 1 then "" else "s") n

(* The call [name] of a format's layout, its arguments after the format checked, in order *)
let expand h loc name (l : layout) (args : expr list) =
  let n = List.length args in
  let hold what x = h.hold what x in
  match name, args with
  | "unpack", _ ->
    arity loc name 1 1 n;
    let b, s = hold "buffer" (snapshot h loc (buffer name (List.hd args))) in
    let at, t = hold "at" (h.call "_exact" [ size_of loc b; int loc l.total ]) in
    if is_view b.ty then
      let b, from, w = window hold loc b at l.total in
      whole h loc (s :: t :: w) (tuple h loc l b from)
    else whole h loc [ s; t ] (tuple h loc l b at)
  | "unpack_from", _ ->
    arity loc name 1 2 n;
    let given = buffer name (List.hd args) in
    let off = match args with [ _; o ] -> index name o | _ -> int loc 0 in
    let b, s = if given.ty = TBytes && plain ~own:h.own given && plain ~own:h.own off then (given, []) else let b, s = hold "buffer" (snapshot h loc given) in (b, [ s ]) in
    let off, more = if plain ~own:h.own off then (off, []) else let o, s = hold "offset" off in (o, [ s ]) in
    let at, t = start hold loc off (fun () -> size_of loc (again b)) l.total (fun () ->
        h.call "_start" [ size_of loc (again b); again off; int loc l.total ]) in
    if is_view b.ty then
      let b, from, w = window hold loc b at l.total in
      whole h loc (s @ more @ t @ w) (tuple h loc l b from)
    else whole h loc (s @ more @ t) (tuple h loc l b at)
  | "iter_unpack", _ ->
    arity loc name 1 1 n;
    let b = buffer name (List.hd args) in
    if b.ty <> TBytes then error b.loc "iter_unpack() of a bytearray or an array is not supported yet: the records are read at once, and CPython reads each as the loop comes to it (pass bytes(b))";
    let b, s = hold "buffer" b in
    let many, t = hold "records" (h.call "_multiple" [ size_of loc b; int loc l.total ]) in
    let k, first = hold "record" (int loc 0) in
    let at = mk (Arith (Syntax.Ast.Mult, k, int loc l.total)) TInt loc in
    let one = tuple h loc l b at in
    let xs, make = hold "all" (mk (ListLit []) (TList one.ty) loc) in
    let var = match k.e with Local v -> v | _ -> assert false in
    let add = mk_stmt (ExprStmt (call Append TNone loc [ xs; one ])) loc in
    ignore first;
    let loop = mk_stmt (ForRange (var, int loc 0, many, 1L, [ add ])) loc in
    whole h loc [ s; t; make; loop ] (call (IterOp "iter") (TIter one.ty) loc [ xs ])
  | ("pack" | "pack_into"), _ ->
    let skip = if name = "pack" then 0 else 2 in
    if n < skip then error loc "pack_into expected buffer and offset arguments";
    let values = List.filteri (fun i _ -> i >= skip) args in
    let want = List.length l.items in
    if List.length values <> want then
      error loc "%s expected %d items for packing (got %d): CPython raises struct.error" name want (List.length values);
    (* every argument is evaluated before anything is written *)
    let into = if skip = 0 then None else match args with
        | b :: o :: _ ->
          (match b.ty with TByteArray | TArray _ -> () | t when is_view t -> () | t -> error b.loc "pack_into() writes into a bytearray or an array, not %s" (ty_name t));
          let b, s = hold "buffer" b in
          let o, t = hold "offset" (index name o) in
          Some (b, o, [ s; t ])
        | _ -> assert false in
    let nth = ref 0 in
    let held = List.map2 (fun i v ->
        incr nth;
        let v = given i v in
        match v.e with
        | Int _ | Float _ | Bool _ | Bytes _ -> (v, [])
        | _ -> let x, s = hold ("value" ^ string_of_int !nth) v in (x, [ s ])) l.items values in
    let sets = List.concat_map snd held in
    let writes out at = List.map2 (fun i (v, _) -> write h loc l out at i v) l.items held in
    (match into with
     | None ->
       let out, make = hold "out" (call_rt (runtime ~fails:true ~allocates:(Some "allocates a bytearray") (CFunc "snakehead::bytearray::of_count")) TByteArray loc [ int loc l.total ]) in
       whole h loc (sets @ (make :: writes out (int loc 0)))
         (call_rt (runtime ~allocates:(Some "allocates a bytes") (CFunc "snakehead::bytes::of_view")) TBytes loc [ out ])
     | Some (b, o, first) ->
       (* (a view: the place is tested against its length, and the bytes are its bytearray's, from where it starts) *)
       let view = b in
       let b, open_ = if is_view b.ty then let b, s = hold "data" (of_view "_writable" (again b) [ int loc l.total ]) in (b, [ s ]) else (b, []) in
       let at, start = start hold loc o (fun () -> size_of loc (again view)) l.total (fun () ->
           h.call "_into_start" [ size_of loc (again view); again o; int loc l.total ]) in
       let at, start = if view == b then (at, start) else
           let from, s = hold "from" (of_view "_place" (again view) [ at ]) in (from, open_ @ start @ [ s ]) in
       let clear = mk_stmt (ExprStmt (h.call "_write_bytes" [ b; at; int loc l.total; mk (Bytes "") TBytes loc ])) loc in
       (* CPython clears the bytes, then writes the items up to one that raises. Where every value fits, that is
          each item's write, and the bytes that hold none. *)
       let filled = List.fold_left (fun n i -> n + i.size) 0 l.items = l.total in
       let fit = List.map2 (fun i (v, _) -> fits loc i v) l.items held in
       let slow = clear :: writes b at in
       let body = if (not filled) || List.exists Option.is_none fit || l.items = [] then slow
         else
           let fast = List.map2 (fun i (v, _) -> write ~fit:true h loc l (again b) (again at) i v) l.items held in
           match List.concat_map Option.get fit with
           | [] -> fast
           | c -> [ mk_stmt (If ((match c with [ c ] -> c | _ -> mk (And c) TBool loc), fast, slow)) loc ] in
       (* (of a mapped file: what was written before an item that raises goes there too) *)
       let body = if view == b then body else
           [ mk_stmt (Try (body, [], [], [ mk_stmt (ExprStmt (of_view "_packed" (again view) [ again o; again b ])) loc ])) loc ] in
       (* (a statement's: no value is read) *)
       { (whole h loc (first @ sets @ start @ body) (flag loc true)) with ty = TNone })
  | _ -> error loc "struct.%s() is not supported yet" name

(* What unpack() and unpack_from() of a format give, where its items' types are known: [texts], what it may be, each with
   whether it is that very text or has a 2 for each count computed ("<%dI" % n): of one tuple type, or with items all
   of one type *)
let unpacked texts =
  let items (f, _) = match layout f with l -> List.map (fun i -> item_ty i.code) l.items | exception Bad _ -> [] in
  match List.map items texts with
  | [] -> None
  | (first :: _) as all when List.mem [] all -> ignore first; None
  | (first :: _) as all ->
    if List.for_all snd texts && List.for_all (fun ts -> equal_ty (TTuple first) (TTuple ts)) all then Some (TTuple first)
    else
      let t = List.hd first in
      if List.for_all (List.for_all (equal_ty t)) all then Some (TTupleOf t) else None

let functions = [ "pack"; "unpack"; "unpack_from"; "pack_into"; "iter_unpack" ]
