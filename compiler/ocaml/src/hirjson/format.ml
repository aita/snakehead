(* SPDX-License-Identifier: MIT *)
(* What the writer and the reader of the HIR's JSON share: the format's name and version, the
   order of its tables, and the names of the constant constructors.

   The version is one number. Any change of what a file may hold (a node, a key, a name, a
   meaning) is a new version, and the reader takes its own version only: see "Versions" in
   docs/design/hir-json.md, which specifies the format and changes with it. *)

let name = "snakehead-hir"
let version = 17

(* The names of the constant constructors, each type's in one list the reader searches; the
   writer's functions below match every constructor, and compiler/ocaml/tests/hirjson reads each back. *)

module A = Syntax.Ast
open Hir

let binop : A.binop -> string = function
  | Add -> "add" | Sub -> "sub" | Mult -> "mult" | MatMult -> "matmult" | Div -> "div" | Mod -> "mod" | Pow -> "pow"
  | LShift -> "lshift" | RShift -> "rshift" | BitOr -> "bitor" | BitXor -> "bitxor" | BitAnd -> "bitand"
  | FloorDiv -> "floordiv"
let binops : A.binop list = [ Add; Sub; Mult; MatMult; Div; Mod; Pow; LShift; RShift; BitOr; BitXor; BitAnd; FloorDiv ]

let cmpop : A.cmpop -> string = function
  | Eq -> "eq" | NotEq -> "ne" | Lt -> "lt" | LtE -> "le" | Gt -> "gt" | GtE -> "ge" | Is -> "is" | IsNot -> "is_not"
  | In -> "in" | NotIn -> "not_in"
let cmpops : A.cmpop list = [ Eq; NotEq; Lt; LtE; Gt; GtE; Is; IsNot; In; NotIn ]

let unaryop : A.unaryop -> string = function
  | Invert -> "invert" | Not -> "not" | UAdd -> "uadd" | USub -> "usub"
let unaryops : A.unaryop list = [ Invert; Not; UAdd; USub ]

let boolop : A.boolop -> string = function And -> "and" | Or -> "or"
let boolops : A.boolop list = [ And; Or ]

let dview = function VKeys -> "keys" | VValues -> "values" | VItems -> "items"
let dviews = [ VKeys; VValues; VItems ]

let fixed = Hir.fixed_name
let fixeds = [ I8; I16; I32; I64; U8; U16; U32; U64; F32; F64 ]

let ekind = function
  | EPlain -> "enum" | EIntEnum -> "int_enum" | EStrEnum -> "str_enum" | EFlag -> "flag" | EIntFlag -> "int_flag"
let ekinds = [ EPlain; EIntEnum; EStrEnum; EFlag; EIntFlag ]

let pkind = function
  | Positional -> "positional" | PosOnly -> "positional_only" | KwOnly -> "keyword_only" | VarArgs -> "var_args" | KwArgs -> "var_keywords"
let pkinds = [ Positional; PosOnly; KwOnly; VarArgs; KwArgs ]

let level = function Pure -> "pure" | Ordered -> "ordered" | Heap -> "heap"
let levels = [ Pure; Ordered; Heap ]

(* The constructor [s] names, among [all]. *)
let named what to_string all s =
  match List.find_opt (fun x -> to_string x = s) all with
  | Some x -> x
  | None -> failwith (Printf.sprintf "%S is no %s" s what)

let lent : Hir.lent -> string = function LKeep -> "keep" | LRead -> "read" | LHold -> "hold" | LBack -> "back" | LRefuse -> "refuse" | LBytes -> "bytes" | LLoop -> "loop"
let lents : Hir.lent list = Hir.[ LKeep; LRead; LHold; LBack; LRefuse; LBytes; LLoop ]
