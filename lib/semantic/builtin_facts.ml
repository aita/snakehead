(* What each built-in is and does (Hir.builtin_info): how C++ calls it, whether it can fault,
   what it allocates, its side effects, whether it writes its receiver and what it does with
   its arguments. The checker attaches the facts to every call of a built-in it makes (through
   [call] and [call_]), and every later pass reads them there: the effects, the escape
   analysis, the lowering's evaluation order and the C++ it writes. Builtins includes this
   module (Builtins.info_of); it is apart only because Types makes calls of built-ins too. *)

open Hir

type info = builtin_info

let fact ?(faults = false) ?allocates ?(level = Pure) ?(writes = false) ?(escape = ArgsPassed) cpp =
  { bcall = cpp; bfaults = faults; balloc = allocates; level; writes_receiver = writes; args_escape = escape }

(* What a method of a container stores its arguments in (escape analysis) *)
let in_container = ArgsStored "stored in a container"

(* A method of a str (or of a list, set or dict) that makes a new str or list allocates it *)
let str_or_list (ret : ty) =
  match ret with TStr | TTuple _ -> Some "allocates a str" | TList _ -> Some "allocates a list" | _ -> None

(* The facts of a built-in other than [Runtime] (whose facts its maker gives), by what it is,
   the type of its result and its arguments. *)
let info_of (bk : bkind) (ret : ty) : info =
  match bk with
  | Print _ -> fact ~level:Ordered ~escape:ArgsPrinted CForm
  | Len -> fact ~escape:ArgsPrinted (CFunc "snakehead::len")
  | ParseInt -> fact ~faults:true (CFunc "snakehead::parse_int")
  | FloatToInt -> fact ~faults:true (CFunc "snakehead::to_int")
  | Abs -> fact (CFunc "snakehead::abs")
  | MathSqrt -> fact ~faults:true (CFunc "snakehead::math::sqrt")
  | MathSin -> fact (CFunc "snakehead::math::sin")
  | MathCos -> fact (CFunc "snakehead::math::cos")
  | MathFabs -> fact (CFunc "snakehead::math::fabs")
  | RandomRandom -> fact ~level:Ordered (CFunc "snakehead::random::random")
  | RandomSeed -> fact ~level:Ordered (CFunc "snakehead::random::seed")
  | PerfCounter -> fact ~level:Ordered (CFunc "snakehead::time::perf_counter")
  | Append ->
    fact ~allocates:"appends to a list, which can allocate" ~level:Heap ~writes:true
      ~escape:(ArgsStored "stored in a list") (CMethod "append")
  | DictView view -> fact ~escape:in_container (CMethod view)   (* views: nothing allocated *)
  | Contains _ -> fact ~escape:ArgsPrinted CForm
  | DictLit -> fact ~allocates:"allocates a dict" CForm
  | SetLit -> fact ~allocates:"allocates a set" CForm
  | DictSet -> fact ~allocates:"stores into a dict, which can allocate" ~level:Heap ~writes:true (CMethod "set")
  | DelItem -> fact ~faults:true ~level:Heap ~writes:true (CMethod "erase")
  | Sorted -> fact ~allocates:"allocates a list" (CMethod "sorted")
  | StrOf | ReprOf -> fact ~allocates:"allocates a str" ~escape:ArgsPrinted CForm
  | Ord -> fact ~faults:true (CFunc "snakehead::ord")
  | Chr -> fact ~faults:true ~allocates:"allocates a str" (CFunc "snakehead::chr")
  | ParseFloat -> fact ~faults:true (CFunc "snakehead::parse_float")
  | StrSlice -> fact ~allocates:"allocates a str" (CMethod "slice")
  | EnumName -> fact ~allocates:"allocates a str" CForm
  | EnumValue -> fact ?allocates:(if ret = TStr then Some "allocates a str" else None) (CFunc "enum_value_")
  | EnumOf _ | EnumNamed _ -> fact ~faults:true CForm
  | EnumAll _ -> fact CForm
  | AssertFail -> fact ~faults:true CForm
  | StoreFixed k -> fact ~faults:(k <> I64 && k <> F64) CForm   (* out of range: OverflowError *)
  | WrapFixed _ -> fact CForm
  | GenOp op ->
    let name = match op with
      | "next" -> "snakehead::next_or_stop"
      | "next_or" -> "snakehead::next_or"
      | "send" -> "snakehead::send"
      | "throw" -> "snakehead::throw_into"
      | _ -> "snakehead::close_by_hand" in
    (* runs the generator, which may fault *)
    fact ~faults:true ~allocates:"resumes a generator, which may do anything" ~level:Heap (CFunc name)
  (* the box is a value: storing a number or an object pointer in it allocates nothing (the
     escape analysis follows the object through it, Escape.flows) *)
  | AnyBox | AnyIs _ -> fact ~escape:ArgsPrinted CForm
  | AnyGet _ -> fact ~faults:true ~escape:ArgsPrinted CForm   (* another type by now: TypeError *)
  | Runtime -> invalid_arg "Builtin_facts.info_of: a runtime call's facts come from its maker"

(* A runtime function or method: the facts its maker knows. *)
let runtime = fact

(* A runtime function calling a key function (min(xs, key=f)): it may fault, and realtime code
   cannot call it, since the key function may do anything. *)
let key_runtime name =
  runtime ~faults:true ~allocates:"calls its key function, a function value, which may do anything" (CFunc name)

(* A method of a list, dict, set or str: it writes its receiver or not, may fault, and stores
   its arguments in the receiver. *)
let method_fact ?allocates ~writes ~faults name =
  fact ~faults ?allocates ~level:(if writes then Heap else Pure) ~writes ~escape:in_container (CMethod name)

let call_ bk ty loc args order = mk (Call (Builtin { bk; info = info_of bk ty }, args, order)) ty loc

let call bk ty loc args = call_ bk ty loc args (List.init (List.length args) Fun.id)

(* A call of a runtime function or method with the facts [info]. *)
let call_rt_ info ty loc args order = mk (Call (Builtin { bk = Runtime; info }, args, order)) ty loc

let call_rt info ty loc args = call_rt_ info ty loc args (List.init (List.length args) Fun.id)
