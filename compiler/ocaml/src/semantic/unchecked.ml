(* SPDX-License-Identifier: MIT *)
(* The warnings of the tag `unchecked-any` (docs/design/pedantic.md, 2.8): in dynamic code, what is done with an Any
   before the program has said which type it is, which typed code refuses.

   There is no list of what is refused here. The checker makes each operation on an Any a node of its own (Dyn, looked
   up when the program runs; DynTo, an Any where a type is expected), and what typed code allows is none of these: a
   name bound, a value passed on as an Any or put in a container, `is None`, isinstance(), a class pattern, narrow(). So
   the program that was checked says where the operations are. This reads it once, when it is as it will be compiled, and
   changes nothing. An operand counts that is an Any, or a container that holds some: the operation looks at them
   (sorted(xs)). [text] says the operations as typed code's errors do (Types.any_use). *)
module A = Syntax.Ast
open Hir

(* What an operation asks of which of its operands, in the words after "before"; None: nothing, as typed code allows it
   (a test of the type), or no operation of the program's (what the compiler writes for a name that may be unbound, a
   class's name as a value, ...) *)
let text op (args : expr list) =
  let head, rest = match String.index_opt op ':' with
    | Some i -> (String.sub op 0 i, String.sub op (i + 1) (String.length op - i - 1))
    | None -> (op, "") in
  let name = List.hd (String.split_on_char '/' rest) in
  let first = match args with x :: _ -> [ x ] | [] -> [] in
  let some what xs = Some (what, xs) in
  match head, name with
  | "getattr", _ -> some ("reading its attribute " ^ name) first
  | "setattr", _ -> some ("setting its attribute " ^ name) first
  | "callmethod", ("__enter__" | "__exit__") -> some "using it in a with statement" first
  | "callmethod", _ -> some ("calling its method " ^ name) args
  | "call", _ -> some "calling it" first
  | ("getitem" | "delitem"), _ -> some "indexing it" args
  | "setitem", _ -> some "indexing it" (match args with v :: k :: _ -> [ v; k ] | _ -> first)
  | ("getslice" | "setslice" | "delslice"), _ -> some "indexing it" first
  | ("is" | "isnot" | "reflist" | "boxlist"), _ -> None
  | ("eq" | "ne" | "lt" | "le" | "gt" | "ge"), _ -> some "comparing it" args
  | ("contains" | "notcontains"), _ -> some "testing membership in it" (List.rev args)
  | "truth", _ -> some "using it as a condition (or test `x is not None`)" first
  | "iter", _ -> some "iterating it" first
  | "unpack", _ -> some "unpacking it" first
  | "format", _ -> some "formatting it" first
  | ("len" | "int" | "float" | "str" | "repr" | "abs" | "next"), _ -> some (Printf.sprintf "passing it to %s()" head) first
  | "builtin", ("isinstance" | "isinstance_builtin" | "union" | "unbound" | "defined" | "omitted" | "answer" | "peek" | "bound?" | "notimplemented"
               | "declined" | "typeobj" | "enum_twin" | "module_attribute" | "members" | "float_result") -> None
  | "builtin", ("type" | "typeis" | "typename") -> some "type() of it" first
  | "builtin", ("getattr" | "setattr" | "hasattr" | "delattr") -> some (name ^ "() of it") first
  | "builtin", ("seq_index" | "index_of" | "slice_bound") -> some "indexing with it" first
  | "builtin", "format" -> some "formatting it" args
  | "builtin", ("set_of" | "set_ofc") -> some "putting it in a set" args
  | "builtin", "dict_of" -> some "using it as a key" (List.filteri (fun i _ -> i mod 2 = 0) args)
  | "builtin", "bytes_like" -> some "passing it to bytes()" first
  | "builtin", _ ->
    (match String.index_opt name '*' with
     | Some i ->
       (* a display or a call with stars: only what is spread is looked at *)
       let starred = String.sub name (i + 1) (String.length name - i - 1) in
       some "unpacking it" (List.filteri (fun i _ -> i >= String.length starred || starred.[i] <> '0') args)
     | None -> some (Printf.sprintf "passing it to %s()" name) args)
  | _ -> some "arithmetic" args

(* Whether an operation looks at the items of a container it is given, and not at the container alone (its length, an
   item of it, a loop over it, which typed code has for a list[Any]) *)
let looks_inside op =
  match String.split_on_char ':' op with
  | "callmethod" :: n :: _ -> List.mem (List.hd (String.split_on_char '/' n)) [ "index"; "count"; "remove"; "sort"; "join" ]
  | "builtin" :: n :: _ -> List.mem (List.hd (String.split_on_char '/' n)) [ "sorted"; "min"; "max"; "sum"; "any"; "all"; "hash"; "set"; "frozenset"; "format"; "map"; "filter"; "set_of"; "set_ofc"; "dict_of" ]
  | [ op ] | op :: _ -> List.mem op [ "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "contains"; "notcontains"; "str"; "repr"; "format"; "mod" ]
  | [] -> false

(* The operations whose result the compiler knows, and converts itself *)
let known_result op = op = "builtin:format" || op = "builtin:index_of" || op = "builtin:bytes_like" || String.starts_with ~prefix:"builtin:list*" op

let rec holds_anys = function
  | TList t | TSet t | TFrozenSet t | TTupleOf t | TOptional t | TIter t -> t = TAny || holds_anys t
  | TDict (k, v) -> k = TAny || v = TAny || holds_anys k || holds_anys v
  | TTuple ts | TUnion ts -> List.exists (fun t -> t = TAny || holds_anys t) ts
  | _ -> false

(* What makes a set or a dict of the values of a display *)
let is_display op = List.mem op [ "builtin:set_of"; "builtin:set_ofc"; "builtin:dict_of" ]

(* An operand: an Any; a value that holds some, with its type's name; or one of which there is nothing to say: what is
   done with it is reported already, or allowed *)
type operand = Any of expr | Holds of expr * string | Settled

(* What the tree says: the names that isinstance() tested, by their places, and where patterns are (Tested) *)
type tree = { tested : (A.loc, string) Hashtbl.t; patterns : A.loc list }
let in_pattern tree (l : loc) =
  let l = A.written l in
  let at = (l.line, l.col) in
  List.exists (fun (p : A.loc) -> (p.line, p.col) <= at && at < (p.end_line, p.end_col)) tree.patterns

let rec operand tree (x : expr) =
  match x.e with
  | Call (Builtin { bk = AnyBox | Dyn ("reflist" | "boxlist"); _ }, [ y ], _) ->
    if not (holds_anys y.ty) then Settled
    else (match y.e with
        (* a display: by its items, which may be of known types that are not one *)
        | ListLit xs | TupleLit xs -> if List.exists (fun x -> operand tree x <> Settled) xs then Holds (y, ty_name y.ty) else Settled
        | Comp (ss, _) ->
          let added = List.concat_map (fun (x : expr) -> match x.e with Call (Builtin { bk = Append; _ }, [ _; v ], _) -> [ v ] | _ -> []) (block_exprs ss) in
          if added = [] || List.exists (fun x -> operand tree x <> Settled) added then Holds (y, ty_name y.ty) else Settled
        | _ -> Holds (y, ty_name y.ty))
  | Call (Builtin { bk = Dyn op; _ }, xs, _) when is_display op ->
    if List.exists (fun x -> operand tree x <> Settled) xs then Holds (x, List.hd (String.split_on_char '_' (String.sub op 8 (String.length op - 8)))) else Settled
  | Call (Builtin { bk = Dyn "builtin:union"; _ }, y :: _, _) -> operand tree y
  | _ when x.ty <> TAny -> Settled
  | _ when Hashtbl.mem tree.tested (A.written x.loc) ->
    (match Hashtbl.find tree.tested (A.written x.loc) with "" -> Settled | container -> Holds (x, container))
  | Call (Builtin { bk = Dyn op; _ }, args, _) -> (
    match text op args with
    | None -> Settled
    (* (what a pattern asks by itself gives an Any, and is not reported) *)
    | Some _ when in_pattern tree x.loc -> Any x
    | Some (_, xs) -> if List.exists (fun x -> match operand tree x with Any _ -> true | Holds _ -> looks_inside op | Settled -> false) xs then Settled else Any x)
  | _ -> Any x

(* [reported]: whether `untyped` says why the value at a place of a file is an Any *)
let add_warnings ~reported (p : program) =
  let file = !Syntax.Diag.file in
  List.iter (fun (m : module_) ->
      match Hashtbl.find_opt Log_calls.places m.mod_name, Hashtbl.find_opt mod_files m.mod_name with
      | Some (_, _, path), Some display when Anys_report.is_dynamic m.mod_name && Project.own_module path ->
        Syntax.Diag.file := display;
        let tree = match Syntax.Mangle.module_ (Syntax.Parse.module_ m.source) with
          | tree -> { tested = Tested.places tree; patterns = Tested.patterns tree }
          | exception Syntax.Diag.Error _ -> { tested = Hashtbl.create 1; patterns = [] } in
        (* one for each operand: an index is tested, then converted *)
        let seen : (int * int, bool * (unit -> unit)) Hashtbl.t = Hashtbl.create 32 and order = ref [] in
        let note ?(comparing = false) ~conversion (x : expr) warn =
          let l = A.written x.loc in
          let at = (l.line, l.col) in
          (* (what a pattern asks of its subject by itself: its length, its keys) *)
          if comparing || not (in_pattern tree l) then
          match Hashtbl.find_opt seen at with
          | Some (was_conversion, _) when conversion || not was_conversion -> ()
          | known ->
            if known = None then order := (at, l) :: !order;
            Hashtbl.replace seen at (conversion, fun () -> warn l) in
        let hint = "test isinstance(x, T) first, or read it as one: narrow(T, x) of snakehead.types" in
        let operand = operand tree in
        let used ?(inside = true) what x = match operand x with
          | Settled -> false
          | Any x -> note ~comparing:(what = "comparing it") ~conversion:false x (fun l -> Syntax.Diag.warn Syntax.Diag.Unchecked_any l ~hint "%s%s" Types.any_use_text what); true
          (* (a dict's keys are what `in` looks at) *)
          | Holds (x, name) when not inside || (what = "testing membership in it" && String.starts_with ~prefix:"dict" name) -> false
          | Holds (x, name) ->
            note ~conversion:false x (fun l ->
                Syntax.Diag.warn Syntax.Diag.Unchecked_any l ~hint:"test isinstance(x, T) of each of them first, or read it as one: narrow(T, x) of snakehead.types"
                  "the Any values in a %s must be narrowed before %s" name what); true in
        let rec expr (x : expr) =
          (match x.e with
           | Call (Builtin { bk = Dyn op; _ }, args, _) -> (
             match text op args with
             | None -> ()
             | Some (what, xs) ->
               (* the first of them, as an error of typed code names one: the object, else what it is given *)
               ignore (List.fold_left (fun (found, i) x ->
                   let what = if i = 0 then what else match String.split_on_char ':' op with
                     | [ "callmethod"; n ] -> Printf.sprintf "passing it to %s()" (List.hd (String.split_on_char '/' n))
                     | [ ("getitem" | "setitem" | "delitem") ] -> "indexing with it"
                     | [ ("contains" | "notcontains") ] -> "comparing it"
                     | _ -> what in
                   (found || used ~inside:(looks_inside op) what x, i + 1)) (false, 0) xs))
           | Call (Builtin { bk = DynTo (t, _); _ }, [ y ], _) -> (
             match y.e with
             | Call (Builtin { bk = Dyn op; _ }, _, _) when known_result op -> ()
             (* (its result is its argument's type) *)
             | Call (Func { name = "copy" | "deepcopy"; fmod = "copy"; _ }, _, _) -> ()
             | _ ->
               match operand y with
               | Any y ->
                 note ~conversion:true y (fun l ->
                     Syntax.Diag.warn Syntax.Diag.Unchecked_any l
                       ~hint:(Printf.sprintf "test %s first, or read it as one: narrow(T, x) of snakehead.types" (Types.any_test t)) "%s" (Types.any_place_text t))
               | Holds _ | Settled -> ())
           | Call (Builtin { bk = Print _; _ }, xs, _) -> List.iter (fun x -> ignore (used "printing it" x)) xs
           | Chain (xs, ops) ->
             List.iteri (fun i (op : A.cmpop) -> match op with
                 | Is | IsNot -> ()
                 | _ -> ignore (used "comparing it" (List.nth xs i) || used "comparing it" (List.nth xs (i + 1)))) ops
           | _ -> ());
          List.iter expr (children x) in
        let body b = List.iter (iter_stmt (fun s -> List.iter expr (stmt_exprs s))) b in
        List.iter (fun (f : func) -> if f.fmod = m.mod_name then body f.body) (program_funcs p);
        Option.iter (fun (f : func) -> body f.body) m.main;
        List.iter (function
            | IClass c -> List.iter (fun (x : meth) -> body x.mbody) c.methods
            | IEnum e -> List.iter (fun ((_, f) : string * func) -> body f.body) e.emethods
            | _ -> ()) m.items;
        List.iter (fun (at, l) -> if not (reported display l) then (snd (Hashtbl.find seen at)) ()) (List.rev !order)
      | _ -> ()) p.modules;
  Syntax.Diag.file := file

let warn ~reported p = if Syntax.Diag.mode_of Syntax.Diag.Unchecked_any <> Off then add_warnings ~reported p
