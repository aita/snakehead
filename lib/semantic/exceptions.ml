(* The built-in exception classes: one record each for the whole program (Builtins includes
   them; the effects name StopIteration and the tasks' exceptions). *)

open Context

let base_exc = builtin_class "BaseException" None

let exc = builtin_class "Exception" (Some base_exc)

let generator_exit = builtin_class "GeneratorExit" (Some base_exc)

let stop_iteration = builtin_class "StopIteration" (Some exc)

(* the tasks' exceptions (SPEC.md 9.4 C6, D6), from the support package: `from snakehead import TaskFailed` *)
let task_failed = builtin_class "TaskFailed" (Some exc)

let task_cancelled = builtin_class "TaskCancelled" (Some exc)
