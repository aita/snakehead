(* SPDX-License-Identifier: MIT *)
(* The built-in exception classes: one record each for the whole program (Builtins includes
   them; the effects name the classes the runtime's operations raise). CPython 3.14's hierarchy
   without the groups (SPEC.md 4.2), as the runtime defines it (runtime/include/snakehead/
   exceptions.hpp): every module sees these names, and `raise` and `except` take any of them. *)

open Context

let base_exc = builtin_class "BaseException" None

let exc = builtin_class "Exception" (Some base_exc)

let generator_exit = builtin_class "GeneratorExit" (Some base_exc)

let stop_iteration = builtin_class "StopIteration" (Some exc)

(* The rest of the hierarchy, each after its base: (name, base). *)
let hierarchy =
  [ ("KeyboardInterrupt", "BaseException"); ("SystemExit", "BaseException");
    ("ArithmeticError", "Exception"); ("FloatingPointError", "ArithmeticError"); ("OverflowError", "ArithmeticError");
    ("ZeroDivisionError", "ArithmeticError"); ("AssertionError", "Exception"); ("AttributeError", "Exception");
    ("BufferError", "Exception"); ("EOFError", "Exception"); ("ImportError", "Exception");
    ("ModuleNotFoundError", "ImportError"); ("LookupError", "Exception"); ("IndexError", "LookupError");
    ("KeyError", "LookupError"); ("MemoryError", "Exception"); ("NameError", "Exception");
    ("UnboundLocalError", "NameError"); ("OSError", "Exception"); ("BlockingIOError", "OSError");
    ("ChildProcessError", "OSError"); ("ConnectionError", "OSError"); ("BrokenPipeError", "ConnectionError");
    ("ConnectionAbortedError", "ConnectionError"); ("ConnectionRefusedError", "ConnectionError");
    ("ConnectionResetError", "ConnectionError"); ("FileExistsError", "OSError"); ("FileNotFoundError", "OSError");
    ("InterruptedError", "OSError"); ("IsADirectoryError", "OSError"); ("NotADirectoryError", "OSError");
    ("PermissionError", "OSError"); ("ProcessLookupError", "OSError"); ("TimeoutError", "OSError");
    ("ReferenceError", "Exception"); ("RuntimeError", "Exception"); ("NotImplementedError", "RuntimeError");
    ("PythonFinalizationError", "RuntimeError"); ("RecursionError", "RuntimeError");
    ("StopAsyncIteration", "Exception"); ("SyntaxError", "Exception"); ("IndentationError", "SyntaxError");
    ("TabError", "IndentationError"); ("SystemError", "Exception"); ("TypeError", "Exception");
    ("ValueError", "Exception"); ("UnicodeError", "ValueError"); ("UnicodeDecodeError", "UnicodeError");
    ("UnicodeEncodeError", "UnicodeError"); ("UnicodeTranslateError", "UnicodeError"); ("Warning", "Exception");
    ("BytesWarning", "Warning"); ("DeprecationWarning", "Warning"); ("EncodingWarning", "Warning");
    ("FutureWarning", "Warning"); ("ImportWarning", "Warning"); ("PendingDeprecationWarning", "Warning");
    ("ResourceWarning", "Warning"); ("RuntimeWarning", "Warning"); ("SyntaxWarning", "Warning");
    ("UnicodeWarning", "Warning"); ("UserWarning", "Warning") ]

(* Every built-in exception class a module sees by name, by name. *)
let classes : (string * Hir.cls) list =
  let known = ref [ ("BaseException", base_exc); ("Exception", exc); ("GeneratorExit", generator_exit); ("StopIteration", stop_iteration) ] in
  List.iter (fun (n, b) ->
      if not (List.mem_assoc n !known) then known := !known @ [ (n, builtin_class n (Some (List.assoc b !known))) ]) hierarchy;
  !known

let find name = List.assoc name classes

(* The classes the runtime's own operations raise (SPEC.md 4.3), for the raise sets. *)
let index_error = find "IndexError"
let key_error = find "KeyError"
let zero_division = find "ZeroDivisionError"
let overflow = find "OverflowError"
let value_error = find "ValueError"
let type_error = find "TypeError"
let attribute_error = find "AttributeError"

(* dataclasses.FrozenInstanceError: setattr() of a frozen dataclass (SPEC.md 4.3 row 20). Not
   a name every module sees: `from dataclasses import FrozenInstanceError` binds it. *)
let frozen_instance_error = builtin_class "FrozenInstanceError" (Some attribute_error)
let runtime_error = find "RuntimeError"

(* cffi's ffi.error, by the name of the runtime's class: `ffi.error` of a generated module reads it
   (docs/hosts.md, "ffi.dlopen"). *)
let ffi_error = builtin_class "FfiError" (Some exc)

(* The classes the verified interpreter numbers (formal/theories/Syntax.v's builtin_bases):
   every one a module sees by name, then FrozenInstanceError. *)
let numbered = classes @ [ ("FrozenInstanceError", frozen_instance_error) ]
let recursion_error = find "RecursionError"
let keyboard_interrupt = find "KeyboardInterrupt"
let assertion_error = find "AssertionError"
let name_error = find "NameError"
let not_implemented = find "NotImplementedError"
