(* SPDX-License-Identifier: MIT *)
(* The C++-shaped tree the lowering produces and the emitter prints. Statements
   carry the HIR node id they come from, for the source map. *)

type expr =
  | Id of string  (** a name or a literal *)
  | Line of int
      (** a Python source line the generated code passes only so that an error is reported
          there (a traceback entry, an assertion's or an overflow's line). Printed as the
          number; the function digests of `--timings` print 0 instead, so that moving a line
          above a function changes no digest of it (B6). *)
  | Call of expr * expr list
  | Bin of string * expr * expr
  | Un of string * expr
  | Dot of expr * string
  | Arrow of expr * string
  | Index of expr * expr
  | Cond of expr * expr * expr
  | Braced of string option * expr list  (** T{a, b} or {a, b} *)
  | Rows of string * string * expr list
      (** a container of literals, made from a constant table in a loop: the function of the
          runtime's that makes it, the C++ type of a row, the rows. Printed as a lambda that holds the table
          and is called at once, so that a large display has no temporaries in its function's frame. A
          leaf to every pass: the rows are constants *)
  | Post of string * expr  (** i++ *)
  | Lined of int * expr
      (** an operand on a later Python line of its statement (a continuation line), with the
          id the source map gives that line: printed from a C++ line of its own. A negative id is
          no line but a mark of the lowering's own on the target of a call (below), printed as
          nothing *)

(* The marks on the target of a call of the program's functions and methods, which the shadow stack's
   pass reads (Shadow): it allocates nothing; no collection can run in it, but it may make big ints; one may run
   (Effects.func_steps). *)
let mark_pure = -1
let mark_quiet = -2
let mark_steps = -3
(* On the first operand of an operator that may allocate any amount (a list repeated, two strs
   joined, a value class's __add__), which is no call in the tree. *)
let mark_bulk = -4
(* Inside it, where the operator copies a sequence and so runs no code of the program's (no dunder, no hash). *)
let mark_copies = -7
(* On an operand of an int operator whose result may be a big int, no call in the tree either. *)
let mark_int = -5
(* On the manager of a with statement whose __enter__ a collection may run in (a program with threads,
   where it may wait: Lock.__enter__): with_ calls it. *)
let mark_enter = -6
(* On a str whose element is read as a str: one past ASCII is made anew, where a list's element is there. *)
let mark_text = -8
(* What the types say and the C++ does not, for the printer (Emit), which is not told the types; no pass reads them. On a
   None (a null pointer, or the number of the member in a test of a union's index()): *)
let mark_none = -9
(* and on the read of the value of an Optional (T | None as a union of two) that is known to hold one. *)
let mark_optional = -10

type init = NoInit | Eq of expr | Brace of expr list

type stmt = { st : sdesc; src : int option }

and sdesc =
  | Comment of string list
  | Decl of string * string * init  (** type, name, initialiser *)
  | ExprS of expr
  | Return of expr option
  | If of expr * stmt list * stmt list
  | Check of expr * stmt  (** if (c) one statement, without braces *)
  | Test of test
      (** a test of the pending exception, one macro line of snakehead/check.hpp (COMPILER.md
          "Exceptions", question 7): the frame's SNK_FRAME says what a failed test returns *)
  | While of expr * stmt list
  | For of for_head * stmt list
  | ForEach of string * string * expr * stmt list
  | Block of stmt list
  | Break
  | Continue
  | Switch of expr * stmt list
  | Case of string  (** a case label, `case 1:;` *)
  | TryGuard of stmt list * (string list * string option * stmt list) list * stmt list option * stmt list option
      (** body, except clauses (the classes: [T], or the `as` name's class then a tuple's, [C; A; B]; the name;
          the body), else, finally *)
  | WithGuard of expr * string * string option * stmt list * stmt list * int
      (** manager, value type, value name, body, what to do when __exit__ suppressed an exception *)
  | Blank

(* The tests (snakehead/check.hpp), each with the Python line of its traceback entry. *)
and test =
  | TCheck of int  (** SNK_CHECK(line): after a call, or an operation only the flag reports *)
  | TRequire of expr * int  (** SNK_REQUIRE(ok, line): after an operation whose result says it failed *)
  | TMissed of expr * string
      (** SNK_MISSED(ok, flag): the same, in a try's body whose clause cannot tell: its flag, and no exception *)
  | TPass  (** SNK_PASS: after a guard, or a bare raise; no entry *)
  | TSafepoint of int  (** SNK_SAFEPOINT(line): a loop's back edge, where KeyboardInterrupt is raised (SPEC.md 4.6) *)
  | TRaise of expr * int  (** SNK_RAISE(object, line): raise X *)

(* for (type var = start; cond; step): the type is absent when the variable exists already. *)
and for_head = { ftype : string option; fvar : string; fstart : expr; fcond : expr; fstep : expr }

let s ?src st = { st; src }

type func = {
  comment : string list;
  ret : string;  (** empty for a constructor *)
  name : string;
  params : string list;  (** "type name" *)
  qual : string;  (** " const" *)
  inits : (string * expr) list;  (** a constructor's member initialisers *)
  body : stmt list;
  fsrc : int option;
  prefix : string;  (** "explicit " *)
  fields : string list;
      (** a method's: the fields of its object that the body names alone (no local has their name), which the printer
          writes this->x *)
}

type member =
  | MField of string * string * init
  | MText of string
  | MFunc of func
  | MBlank

type decl =
  | DComment of string list
  | DText of string
  | DStruct of string list * string * string option * member list * int option  (** comment, name, base, members *)
  | DFunc of func
  | DNamespace of string * bool * decl list  (** name, exported *)
  | DBlank

module Name_set = Set.Make (String)

(* The short names a file may use in a namespace (Spelling). *)
type names = {
  ns : string;
  alias : bool;  (** py for snakehead *)
  bare : Name_set.t;  (** the runtime's types that stand alone *)
  own : bool;  (** a name of the module's own with the last part of its namespace alone *)
}

type file = {
  header : string list;  (** comment lines at the top *)
  pragma_once : bool;  (** a header (the header form: Split) *)
  includes : string list;
  local_includes : string list;  (** #include "..." (host headers) *)
  module_name : string option;
  imports : string list;
  decls : decl list;
  names : names list;
}
