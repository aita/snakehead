(* SPDX-License-Identifier: MIT *)
(* TRIAL (docs/design/hir-check.md): a part of the checker of bodies (Check) that reads the HIR before its types (Uhir) in
   place of the syntax tree. It takes the questions that Check's parts ask one another (Crossing), and asks Check what is not
   ported, whose arguments go back to the syntax tree in the shims below. Lines marked (*T*) are of the trial alone. *)

[@@@warning "-9"]   (*T*)

module A = Syntax.Ast
module U = Uhir
module Semantic_narrow = Narrow
module Semantic_crossing = Crossing
open Hir
open Context
open Types
open Narrow
open Builtins
open Decl
open Check


module Anys = struct
  include Anys
  let holds a0 a1 = Anys.holds a0 (Uhir.to_stmt a1)
  let attribute a0 a1 a2 a3 = Anys.attribute a0 a1 (Uhir.to_ast a2) a3
  let targets a0 a1 a2 = Anys.targets a0 a1 (Uhir.to_ast a2)
  let sub a0 = List.map Uhir.of_ast (Anys.sub (Uhir.to_ast a0))
  let yields a0 = Anys.yields (List.map Uhir.to_stmt a0)
  let reads ?within a1 a2 a3 a4 = Anys.reads ?within:(Option.map (List.map Uhir.to_ast) within) a1 a2 a3 (List.map Uhir.to_ast a4)
  let callees ?only_results a1 a2 = Anys.callees ?only_results a1 (List.map Uhir.to_ast a2)
  let displays ?inner a1 a2 = Anys.displays ?inner a1 (List.map Uhir.to_ast a2)
end
module Dunders = struct
  include Dunders
  let operand_test a0 a1 a2 a3 = Dunders.operand_test a0 a1 a2 (Uhir.to_ast a3)
  let is_path a0 = Dunders.is_path (Uhir.to_ast a0)
  let assigns_name a0 = Dunders.assigns_name (Uhir.to_ast a0)
  let is_constant a0 = Dunders.is_constant (Uhir.to_ast a0)
  let may_iterate ~builtin a1 = Dunders.may_iterate ~builtin (Uhir.to_ast a1)
end
module Dynamic = struct
  include Dynamic
  let lacks_hints a0 = Dynamic.lacks_hints (List.map Uhir.to_stmt a0)
  let any_ann a0 = Uhir.of_ast (Dynamic.any_ann a0)
  let none a0 = Uhir.of_ast (Dynamic.none a0)
  let target_names a0 = Dynamic.target_names (Uhir.to_ast a0)
  let walrus_names a0 = Dynamic.walrus_names (Uhir.to_ast a0)
  let scan_block a0 a1 = Dynamic.scan_block a0 (List.map Uhir.to_stmt a1)
  let scan_stmt a0 a1 = Dynamic.scan_stmt a0 (Uhir.to_stmt a1)
  let to_declare ~params a1 = Dynamic.to_declare ~params (List.map Uhir.to_stmt a1)
  let declaration a0 a1 = Uhir.of_stmt (Dynamic.declaration a0 a1)
  let local_declaration a0 a1 = Uhir.of_stmt (Dynamic.local_declaration a0 a1)
  let loops a0 a1 = List.map Uhir.of_stmt (Dynamic.loops a0 (List.map Uhir.to_stmt a1))
  let loop_stmt a0 a1 = Uhir.of_stmt (Dynamic.loop_stmt a0 (Uhir.to_stmt a1))
  let self_targets a0 = Dynamic.self_targets (Uhir.to_ast a0)
  let assigned_fields ~surely a1 = Dynamic.assigned_fields ~surely (List.map Uhir.to_stmt a1)
  let field_orders a0 = Dynamic.field_orders (List.map Uhir.to_stmt a0)
  let fields ~cname ~may_lack ~methods a3 a4 = List.map Uhir.of_stmt (Dynamic.fields ~cname ~may_lack ~methods a3 (List.map Uhir.to_stmt a4))
  let returns_value ?only_yield a1 = Dynamic.returns_value ?only_yield (List.map Uhir.to_stmt a1)
  let stmt_returns ~only_yield a1 = Dynamic.stmt_returns ~only_yield (Uhir.to_stmt a1)
  let typed_fields a0 = Dynamic.typed_fields (List.map Uhir.to_stmt a0)
  let nested a0 = List.map Uhir.of_stmt (Dynamic.nested (List.map Uhir.to_stmt a0))
  let nested_stmt a0 = Uhir.of_stmt (Dynamic.nested_stmt (Uhir.to_stmt a0))
  let imports ~modname a1 a2 = Dynamic.imports ~modname a1 (List.map Uhir.to_stmt a2)
  let has_generator a0 = Dynamic.has_generator (List.map Uhir.to_stmt a0)
  let class_scope a0 = Dynamic.class_scope (Uhir.to_ast a0)
  let mixed_values a0 a1 = List.map Uhir.of_stmt (Dynamic.mixed_values a0 (List.map Uhir.to_stmt a1))
  let flags_by_name a0 = List.map Uhir.of_stmt (Dynamic.flags_by_name (List.map Uhir.to_stmt a0))
  let is_namedtuple_call ?names a1 = Dynamic.is_namedtuple_call ?names (Uhir.to_ast a1)
  let enums a0 = List.map Uhir.of_stmt (Dynamic.enums (List.map Uhir.to_stmt a0))
  let own_built_ins a0 = List.map Uhir.of_stmt (Dynamic.own_built_ins (List.map Uhir.to_stmt a0))
  let special_def a0 a1 = Option.map Uhir.of_stmt (Dynamic.special_def a0 a1)
  let cached_properties a0 = List.map Uhir.of_stmt (Dynamic.cached_properties (List.map Uhir.to_stmt a0))
  let subclass_hooks ~std a1 = List.map Uhir.of_stmt (Dynamic.subclass_hooks ~std (List.map Uhir.to_stmt a1))
  let decorated_methods a0 = List.map Uhir.of_stmt (Dynamic.decorated_methods (List.map Uhir.to_stmt a0))
  let slots_of a0 = List.map Uhir.of_stmt (Dynamic.slots_of a0)
  let note_given a0 = Dynamic.note_given (List.map Uhir.to_stmt a0)
  let note_meanings ~md ~package a2 = Dynamic.note_meanings ~md ~package (List.map Uhir.to_stmt a2)
  let builtin_bases ~md a1 = List.map Uhir.of_stmt (Dynamic.builtin_bases ~md (List.map Uhir.to_stmt a1))
  let own_match_args a0 = List.map Uhir.of_stmt (Dynamic.own_match_args (List.map Uhir.to_stmt a0))
  let clause_name ~top a1 a2 a3 a4 = List.map Uhir.of_stmt (Dynamic.clause_name ~top a1 a2 a3 (List.map Uhir.to_stmt a4))
  let bound_names a0 = Dynamic.bound_names (List.map Uhir.to_stmt a0)
  let computed_handlers a0 = List.map Uhir.of_stmt (Dynamic.computed_handlers (List.map Uhir.to_stmt a0))
  let except_names a0 = List.map Uhir.of_stmt (Dynamic.except_names (List.map Uhir.to_stmt a0))
  let starred_lambdas a0 = List.map Uhir.of_stmt (Dynamic.starred_lambdas (List.map Uhir.to_stmt a0))
  let named_factories a0 = List.map Uhir.of_stmt (Dynamic.named_factories (List.map Uhir.to_stmt a0))
  let class_attrs a0 = List.map Uhir.of_stmt (Dynamic.class_attrs (List.map Uhir.to_stmt a0))
  let note_bases ~dynamic a1 = Dynamic.note_bases ~dynamic (List.map Uhir.to_stmt a1)
  let note_stores ~std a1 = Dynamic.note_stores ~std (List.map Uhir.to_stmt a1)
  let constant_default a0 = Dynamic.constant_default (Uhir.to_ast a0)
  let defaults ?path ~loop a2 = List.map Uhir.of_stmt (Dynamic.defaults ?path ~loop (List.map Uhir.to_stmt a2))
  let kept_hint ~vars a1 a2 = Option.map Uhir.of_ast (Dynamic.kept_hint ~vars a1 (Uhir.to_ast a2))
  let erase_hints ~vars a1 = List.map Uhir.of_stmt (Dynamic.erase_hints ~vars (List.map Uhir.to_stmt a1))
  let base_init a0 a1 = List.map Uhir.of_stmt (Dynamic.base_init a0 (List.map Uhir.to_stmt a1))
  let base_inits a0 = List.map Uhir.of_stmt (Dynamic.base_inits (List.map Uhir.to_stmt a0))
  let first_value a0 a1 = Uhir.of_ast (Dynamic.first_value a0 a1)
  let vars_to_sort a0 = Option.map Uhir.of_ast (Dynamic.vars_to_sort (Uhir.to_ast a0))
  let library_names a0 = List.map Uhir.of_stmt (Dynamic.library_names (List.map Uhir.to_stmt a0))
  let union_aliases a0 = List.map Uhir.of_stmt (Dynamic.union_aliases (List.map Uhir.to_stmt a0))
  let of_sequence a0 = Uhir.of_ast (Dynamic.of_sequence (Uhir.to_ast a0))
end
module Typed_loops = struct
  include Typed_loops
  let is_refused a0 = Typed_loops.is_refused (Uhir.to_stmt a0)
  let choice a0 = Option.map Uhir.of_stmt (Typed_loops.choice (Uhir.to_stmt a0))
  let kind_of ~plain a1 a2 = Typed_loops.kind_of ~plain a1 (Uhir.to_ast a2)
  let bound_names a0 a1 = Typed_loops.bound_names a0 (Uhir.to_stmt a1)
  let literal a0 = Typed_loops.literal (Uhir.to_ast a0)
  let check_stmt a0 = Typed_loops.check_stmt (Uhir.to_stmt a0)
  let check_expr a0 = Typed_loops.check_expr (Uhir.to_ast a0)
  let stmt_exprs a0 = List.map Uhir.of_ast (Typed_loops.stmt_exprs (Uhir.to_stmt a0))
  let all_exprs a0 = List.map Uhir.of_ast (Typed_loops.all_exprs (Uhir.to_ast a0))
  let names_of a0 = Typed_loops.names_of (List.map Uhir.to_ast a0)
  let all_names a0 a1 = Typed_loops.all_names a0 (Uhir.to_stmt a1)
  let targets a0 = Typed_loops.targets (Uhir.to_ast a0)
  let live_in ~target a1 a2 a3 = Typed_loops.live_in ~target (Option.map Uhir.to_ast a1) (List.map Uhir.to_stmt a2) (List.map Uhir.to_stmt a3)
  let copy a0 ~sure ~nested a3 = Option.map Uhir.of_stmt (Typed_loops.copy a0 ~sure ~nested (Uhir.to_stmt a3))
  let has_loop a0 = Typed_loops.has_loop (List.map Uhir.to_stmt a0)
  let body ~path ~any ~module_binds ~bytes ~params a5 = List.map Uhir.of_stmt (Typed_loops.body ~path ~any ~module_binds ~bytes ~params (List.map Uhir.to_stmt a5))
end
module Decl = struct
  include Decl
  let const_shape a0 = Decl.const_shape (Uhir.to_ast a0)
  let check_builtin_default a0 = Decl.check_builtin_default (Uhir.to_ast a0)
  let check_default a0 = Decl.check_default (Uhir.to_ast a0)
  let type_self a0 = Decl.type_self (Uhir.to_ast a0)
  let init_shape a0 a1 = Decl.init_shape a0 (List.map Uhir.to_stmt a1)
  let type_is_result a0 ~is_method a2 a3 a4 = Decl.type_is_result a0 ~is_method a2 a3 (Uhir.to_ast a4)
  let is_claim a0 = Decl.is_claim (Uhir.to_ast a0)
  let claims_of a0 a1 a2 = Decl.claims_of a0 a1 (List.map Uhir.to_ast a2)
  let declare_aliases a0 ~ordered a2 = Decl.declare_aliases a0 ~ordered:(List.map Uhir.to_stmt ordered) (List.map Uhir.to_stmt a2)
  let is_overload_dec a0 = Decl.is_overload_dec (Uhir.to_ast a0)
  let module_shape ?type_checking a1 = Decl.module_shape ?type_checking (List.map Uhir.to_stmt a1)
  let slots_value a0 = Option.map Uhir.of_ast (Decl.slots_value (Uhir.to_stmt a0))
  let generic_base a0 a1 a2 a3 = Decl.generic_base a0 a1 a2 (Uhir.to_ast a3)
  let named_protocol a0 a1 = Decl.named_protocol a0 (Uhir.to_ast a1)
  let check_special_method a0 a1 a2 a3 = Decl.check_special_method a0 (Uhir.to_stmt a1) a2 a3
  let assigned_first ~has a1 = Decl.assigned_first ~has (List.map Uhir.to_stmt a1)
  let wrapped_ann a0 a1 a2 = Option.map Uhir.of_ast (Decl.wrapped_ann a0 a1 (Uhir.to_ast a2))
  let literal_value a0 = Decl.literal_value (Uhir.to_ast a0)
  let factory_expr a0 = Uhir.of_ast (Decl.factory_expr (Uhir.to_ast a0))
  let extern_shape a0 a1 a2 a3 = Decl.extern_shape a0 a1 a2 (Uhir.to_ast a3)
end
module Types = struct
  include Types
  let protocol_instance ?written a1 a2 a3 = Types.protocol_instance ?written:(Option.map (List.map Uhir.to_ast) written) a1 a2 a3
  let traits_of a0 a1 = Types.traits_of a0 (Uhir.to_ast a1)
  let is_array_type a0 a1 = Types.is_array_type a0 (Uhir.to_ast a1)
  let is_never a0 a1 = Types.is_never a0 (Uhir.to_ast a1)
  let type_is_of a0 a1 = Option.map Uhir.of_ast (Types.type_is_of a0 (Uhir.to_ast a1))
  let literal_ann a0 a1 a2 = Types.literal_ann a0 a1 (List.map Uhir.to_ast a2)
  let to_c_double a0 a1 = Types.to_c_double (Uhir.to_ast a0) a1
end
module Narrow = struct
  include Narrow
  let path_ty a0 a1 = Narrow.path_ty a0 (Uhir.to_ast a1)
  let builtin_call a0 a1 = Narrow.builtin_call a0 (Uhir.to_ast a1)
  let call_args a0 = List.map Uhir.of_ast (Narrow.call_args (Uhir.to_ast a0))
  let plain_value a0 a1 = Narrow.plain_value a0 (Uhir.to_ast a1)
  let ast_runs_code a0 a1 = Narrow.ast_runs_code a0 (Uhir.to_ast a1)
  let runs_after_operands a0 a1 = Narrow.runs_after_operands a0 (Uhir.to_ast a1)
  let drop_rebound a0 a1 = Narrow.drop_rebound a0 (List.map Uhir.to_ast a1)
  let place_ty a0 a1 = Narrow.place_ty a0 (Uhir.to_ast a1)
  let quiet a0 a1 = Narrow.quiet a0 (Uhir.to_ast a1)
  let basic a0 a1 = Narrow.basic a0 (Uhir.to_ast a1)
  let quiet_test a0 a1 = Narrow.quiet_test a0 (Uhir.to_ast a1)
  let quiet_stmt a0 a1 = Narrow.quiet_stmt a0 (Uhir.to_stmt a1)
  let quiet_loop a0 a1 = Narrow.quiet_loop a0 (Uhir.to_stmt a1)
  let kill_assigned a0 a1 a2 = Narrow.kill_assigned a0 a1 (List.map Uhir.to_stmt a2)
end
open Types
open Narrow
open Decl
open Check
module W = struct
  include Syntax.Ast_walk
  let children a0 = List.map Uhir.of_ast (Syntax.Ast_walk.children (Uhir.to_ast a0))
  let walrus_in a0 = Syntax.Ast_walk.walrus_in (Uhir.to_ast a0)
  let pattern_exprs a0 = List.map Uhir.of_ast (Syntax.Ast_walk.pattern_exprs a0)
  let breaks a0 = Syntax.Ast_walk.breaks (List.map Uhir.to_stmt a0)
  let own_exprs a0 = List.map Uhir.of_ast (Syntax.Ast_walk.own_exprs (Uhir.to_stmt a0))
  let stmt_exprs a0 = List.map Uhir.of_ast (Syntax.Ast_walk.stmt_exprs (Uhir.to_stmt a0))
  let dotted_parts a0 = Syntax.Ast_walk.dotted_parts (Uhir.to_ast a0)
  let dotted_name a0 = Syntax.Ast_walk.dotted_name (Uhir.to_ast a0)
  let target_names a0 = Syntax.Ast_walk.target_names (Uhir.to_ast a0)
  let parse_string_annotation a0 a1 = Uhir.of_ast (Syntax.Ast_walk.parse_string_annotation a0 a1)
  let def_name a0 = Syntax.Ast_walk.def_name (Uhir.to_stmt a0)
  let expr_names a0 a1 = Syntax.Ast_walk.expr_names a0 (Uhir.to_ast a1)
  let always_raises ?shadowed a1 = Syntax.Ast_walk.always_raises ?shadowed (Uhir.to_ast a1)
  let final_value a0 = Option.map Uhir.of_ast (Syntax.Ast_walk.final_value a0)
  let with_module_body ?foreign a1 a2 = Syntax.Ast_walk.with_module_body ?foreign (List.map Uhir.to_stmt a1) a2
  let is_module_constant a0 = Syntax.Ast_walk.is_module_constant (Uhir.to_stmt a0)
  let is_module_var a0 = Syntax.Ast_walk.is_module_var (Uhir.to_stmt a0)
  let is_module_statement ~first a1 = Syntax.Ast_walk.is_module_statement ~first (Uhir.to_stmt a1)
  let marker_module a0 = Syntax.Ast_walk.marker_module (Uhir.to_stmt a0)
  let is_main_guard a0 = Syntax.Ast_walk.is_main_guard (Uhir.to_stmt a0)
  let main_guard a0 = Syntax.Ast_walk.main_guard (List.map Uhir.to_stmt a0)
  let const_value a0 = Syntax.Ast_walk.const_value (Uhir.to_ast a0)
  let docstring a0 = Syntax.Ast_walk.docstring (List.map Uhir.to_stmt a0)
  let is_super_init a0 = Syntax.Ast_walk.is_super_init (Uhir.to_stmt a0)
  let float_special a0 = Syntax.Ast_walk.float_special (Uhir.to_ast a0)
  let pure_expr ~cast a1 = Syntax.Ast_walk.pure_expr ~cast (Uhir.to_ast a1)
  let contains_yield a0 = Syntax.Ast_walk.contains_yield (List.map Uhir.to_stmt a0)
  let yield_in_cleanup a0 = Syntax.Ast_walk.yield_in_cleanup (List.map Uhir.to_stmt a0)
  let walrus_value a0 a1 = Option.map Uhir.of_ast (Syntax.Ast_walk.walrus_value a0 (List.map Uhir.to_ast a1))
  let reads_before_walrus a0 a1 = Syntax.Ast_walk.reads_before_walrus a0 (List.map Uhir.to_ast a1)
  let overtaken a0 = Syntax.Ast_walk.overtaken (List.map Uhir.to_ast a0)
  let assigned_names a0 = Syntax.Ast_walk.assigned_names (List.map Uhir.to_stmt a0)
  let deleted_names a0 = Syntax.Ast_walk.deleted_names (List.map Uhir.to_stmt a0)
  let without_plain_assignments a0 = List.map Uhir.of_stmt (Syntax.Ast_walk.without_plain_assignments (List.map Uhir.to_stmt a0))
  let handler_names a0 = Syntax.Ast_walk.handler_names (List.map Uhir.to_stmt a0)
  let assigned_fields a0 = Syntax.Ast_walk.assigned_fields (List.map Uhir.to_stmt a0)
  let walrus_count a0 a1 = Syntax.Ast_walk.walrus_count a0 (Uhir.to_ast a1)
  let assignments a0 a1 = Syntax.Ast_walk.assignments (List.map Uhir.to_stmt a0) a1
  let binding_sites a0 a1 = Syntax.Ast_walk.binding_sites (List.map Uhir.to_stmt a0) a1
  let global_decls a0 = Syntax.Ast_walk.global_decls (List.map Uhir.to_stmt a0)
  let global_misuse a0 a1 a2 = Syntax.Ast_walk.global_misuse (List.map Uhir.to_stmt a0) a1 a2
  let nonlocal_names a0 = Syntax.Ast_walk.nonlocal_names (List.map Uhir.to_stmt a0)
  let nested_nonlocals a0 = Syntax.Ast_walk.nested_nonlocals (List.map Uhir.to_stmt a0)
  let names_in_expr a0 a1 = Syntax.Ast_walk.names_in_expr a0 (Uhir.to_ast a1)
  let names_in_stmt a0 a1 = Syntax.Ast_walk.names_in_stmt a0 (Uhir.to_stmt a1)
  let exit_call_module a0 = Syntax.Ast_walk.exit_call_module (Uhir.to_stmt a0)
  let import_names a0 = Syntax.Ast_walk.import_names (Uhir.to_stmt a0)
  let import_class_names a0 = Syntax.Ast_walk.import_class_names (List.map Uhir.to_stmt a0)
  let other_bindings a0 = Syntax.Ast_walk.other_bindings (List.map Uhir.to_stmt a0)
  let inner_names ~functions a1 = Syntax.Ast_walk.inner_names ~functions (List.map Uhir.to_stmt a1)
  let type_only_names a0 = Syntax.Ast_walk.type_only_names (List.map Uhir.to_stmt a0)
  let runtime_reads a0 a1 = Syntax.Ast_walk.runtime_reads a0 (List.map Uhir.to_stmt a1)
  let rec exists_expr p e = p e || List.exists (exists_expr p) (children e)
  let blocks s = List.map (List.map Uhir.of_stmt) (Syntax.Ast_walk.blocks (Uhir.to_stmt s))
end

let mypy_reads_as_any a0 = Check.mypy_reads_as_any (Uhir.to_ast a0)
let a_name a0 a1 = Uhir.of_ast (Check.a_name a0 a1)
let a_call a0 a1 a2 = Uhir.of_ast (Check.a_call a0 (List.map Uhir.to_ast a1) a2)
let a_cmp a0 a1 a2 a3 = Uhir.of_ast (Check.a_cmp (Uhir.to_ast a0) a1 (Uhir.to_ast a2) a3)
let a_int a0 a1 = Uhir.of_ast (Check.a_int a0 a1)
let a_assign a0 a1 a2 = Uhir.of_stmt (Check.a_assign a0 (Uhir.to_ast a1) a2)
let a_if a0 a1 a2 a3 = Uhir.of_stmt (Check.a_if (Uhir.to_ast a0) (List.map Uhir.to_stmt a1) (List.map Uhir.to_stmt a2) a3)
let a_and a0 a1 = Uhir.of_ast (Check.a_and (List.map Uhir.to_ast a0) a1)
let a_or a0 a1 = Uhir.of_ast (Check.a_or (List.map Uhir.to_ast a0) a1)
let nest_steps a0 a1 a2 = List.map Uhir.of_stmt (Check.nest_steps a0 (List.map Uhir.to_stmt a1) a2)
let enum_named a0 a1 = Check.enum_named a0 (Uhir.to_ast a1)
let enum_as_list a0 a1 = Uhir.of_ast (Check.enum_as_list a0 (Uhir.to_ast a1))
let value_key a0 = Uhir.of_keyword (Check.value_key a0)
let traceback_call a0 a1 a2 a3 = Check.traceback_call a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let forget_met a0 = Check.forget_met (List.map Uhir.to_ast a0)
let not_starred a0 = Check.not_starred (Uhir.to_ast a0)
let enum_subscript a0 a1 a2 a3 = Check.enum_subscript a0 a1 a2 (Uhir.to_ast a3)
let dyn_slice_bounds a0 a1 a2 a3 a4 = Check.dyn_slice_bounds a0 a1 (Option.map Uhir.to_ast a2) (Option.map Uhir.to_ast a3) (Option.map Uhir.to_ast a4)
let sliced_by_any a0 a1 a2 a3 = Check.sliced_by_any a0 a1 a2 (List.map (Option.map Uhir.to_ast) a3)
let sliced_by_ints a0 a1 a2 a3 a4 a5 = Check.sliced_by_ints a0 a1 (Option.map Uhir.to_ast a2) (Option.map Uhir.to_ast a3) (Option.map Uhir.to_ast a4) a5
let is_quiet a0 a1 = Check.is_quiet a0 (Uhir.to_ast a1)
let none_probe a0 a1 = Check.none_probe a0 (Uhir.to_ast a1)
let check_subscript a0 a1 a2 a3 = Check.check_subscript a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let check_subscript_of a0 a1 a2 a3 = Check.check_subscript_of a0 a1 a2 (Uhir.to_ast a3)
let check_subscript_ a0 a1 a2 a3 = Check.check_subscript_ a0 a1 a2 (Uhir.to_ast a3)
let check_index a0 a1 = Check.check_index a0 (Uhir.to_ast a1)
let is_slice_object a0 a1 = Check.is_slice_object a0 (Uhir.to_ast a1)
let dynamic_slice a0 a1 a2 a3 a4 = Check.dynamic_slice a0 a1 (Option.map Uhir.to_ast a2) (Option.map Uhir.to_ast a3) (Option.map Uhir.to_ast a4)
let slice_object a0 a1 a2 a3 = Check.slice_object a0 (Uhir.to_ast a1) a2 a3
let view_bounds a0 a1 a2 a3 = List.map Uhir.of_ast (Check.view_bounds (Option.map Uhir.to_ast a0) (Option.map Uhir.to_ast a1) (Option.map Uhir.to_ast a2) a3)
let list_lit a0 ?expected a2 a3 = Check.list_lit a0 ?expected a2 (List.map Uhir.to_ast a3)
let optional_items a0 a1 = Check.optional_items a0 (List.map Uhir.to_ast a1)
let first_item a0 a1 a2 = Check.first_item a0 a1 (List.map Uhir.to_ast a2)
let starred_list a0 ?expected a2 a3 = Check.starred_list a0 ?expected a2 (List.map Uhir.to_ast a3)
let joined_items a0 a1 a2 a3 = Check.joined_items a0 (Uhir.to_ast a1) a2 (List.map Uhir.to_ast a3)
let fstring a0 a1 a2 = Check.fstring a0 a1 (List.map Uhir.to_ast a2)
let dict_expr a0 ?expected a2 a3 a4 = Check.dict_expr a0 ?expected a2 (List.map (Option.map Uhir.to_ast) a3) (List.map Uhir.to_ast a4)
let dict_unpack_lit a0 ?expected a2 a3 a4 = Check.dict_unpack_lit a0 ?expected a2 (List.map (Option.map Uhir.to_ast) a3) (List.map Uhir.to_ast a4)
let set_lit a0 ?expected a2 a3 = Check.set_lit a0 ?expected a2 (List.map Uhir.to_ast a3)
let class_level_receiver a0 a1 a2 = Check.class_level_receiver a0 (Uhir.to_ast a1) a2
let cls_call ?recv a1 a2 a3 a4 = Check.cls_call ?recv a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let check_attribute a0 a1 a2 a3 = Check.check_attribute a0 a1 (Uhir.to_ast a2) a3
let union_method a0 a1 a2 a3 a4 a5 a6 a7 a8 = Check.union_method a0 a1 (Uhir.to_ast a2) a3 a4 a5 a6 (List.map Uhir.to_ast a7) (List.map Uhir.to_keyword a8)
let is_union_object a0 a1 = Check.is_union_object a0 (Uhir.to_ast a1)
let exception_method a0 a1 a2 a3 a4 a5 a6 = Check.exception_method a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let check_in_ a0 a1 a2 a3 a4 a5 a6 = Check.check_in_ a0 a1 a2 (Uhir.to_ast a3) (Uhir.to_ast a4) a5 a6
let walrus_name a0 = Uhir.of_ast (Check.walrus_name (Uhir.to_ast a0))
let shown_class a0 a1 a2 a3 = Check.shown_class a0 a1 (List.map Uhir.to_ast a2) a3
let iterable_arg a0 ~whole ?open_ ?recv a4 a5 = Check.iterable_arg a0 ~whole ?open_ ?recv a4 (Uhir.to_ast a5)
let struct_packs a0 a1 a2 a3 = Check.struct_packs a0 (Uhir.to_ast a1) (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let dyn_spreadable a0 a1 = Check.dyn_spreadable a0 (Uhir.to_ast a1)
let dyn_items a0 a1 a2 a3 = Check.dyn_items a0 a1 a2 (List.map Uhir.to_ast a3)
let dyn_spread_call a0 a1 a2 a3 a4 = Check.dyn_spread_call a0 a1 (Uhir.to_ast a2) (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let simple_args a0 a1 a2 a3 a4 a5 = Check.simple_args a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4) a5
let re_function a0 a1 = Check.re_function a0 (Uhir.to_ast a1)
let ordered_pop a0 a1 a2 a3 = Option.map Uhir.of_ast (Check.ordered_pop a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3))
let name_value a0 a1 = Option.map Uhir.of_ast (Check.name_value a0 a1)
let pattern_groups a0 ~flags a2 = Check.pattern_groups a0 ~flags (Uhir.to_ast a2)
let star_before_keywords a0 ?expected a2 a3 a4 a5 = Check.star_before_keywords a0 ?expected a2 (Uhir.to_ast a3) (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let bound_method a0 a1 = Option.map Uhir.of_stmt (Check.bound_method a0 (Uhir.to_stmt a1))
let method_of_bound a0 a1 a2 = Uhir.of_ast (Check.method_of_bound a0 (Uhir.to_ast a1) a2)
let called_only a0 a1 a2 = Check.called_only a0 (Uhir.to_stmt a1) (List.map Uhir.to_stmt a2)
let compiled_groups a0 a1 = Check.compiled_groups a0 (Uhir.to_ast a1)
let call_of_any a0 a1 a2 a3 a4 = Check.call_of_any a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let typing_cast a0 a1 a2 a3 = Check.typing_cast a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let snakehead_narrow a0 a1 a2 a3 = Check.snakehead_narrow a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let assert_never a0 a1 a2 a3 = Check.assert_never a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let dataclass_fn a0 a1 a2 a3 a4 = Check.dataclass_fn a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let call_builtin_fn a0 a1 a2 a3 a4 = Check.call_builtin_fn a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let gen_before_others a0 a1 a2 a3 a4 = Check.gen_before_others a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let call_builtin_fn_ a0 a1 a2 a3 a4 = Check.call_builtin_fn_ a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let call_builtin_values a0 a1 a2 a3 a4 = Check.call_builtin_values a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let builtin_fn a0 a1 ~typed a3 a4 a5 = Check.builtin_fn a0 a1 ~typed a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let int_base_call a0 a1 a2 a3 = Check.int_base_call a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let print_to_file a0 a1 a2 a3 a4 = Check.print_to_file a0 a1 (Uhir.to_ast a2) (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let print_starred a0 a1 a2 a3 = Check.print_starred a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_print a0 a1 a2 a3 = Check.builtin_print a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_next a0 ?float a2 a3 a4 = Check.builtin_next a0 ?float a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let next_of_genexp a0 ~float a2 a3 a4 a5 a6 = Check.next_of_genexp a0 ~float a2 (Uhir.to_ast a3) (Uhir.to_ast a4) a5 (Option.map Uhir.to_ast a6)
let builtin_len a0 a1 a2 a3 = Check.builtin_len a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_round a0 a1 a2 a3 = Check.builtin_round a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_divmod a0 a1 a2 a3 = Check.builtin_divmod a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_pow a0 a1 a2 a3 = Check.builtin_pow a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_id a0 a1 a2 a3 = Check.builtin_id a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_hash a0 a1 a2 a3 = Check.builtin_hash a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_radix a0 a1 a2 a3 a4 = Check.builtin_radix a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let builtin_format a0 a1 a2 a3 = Check.builtin_format a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_issubclass a0 a1 a2 a3 = Check.builtin_issubclass a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_iter a0 a1 a2 a3 = Check.builtin_iter a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_reversed a0 a1 a2 a3 = Check.builtin_reversed a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let iter_fn a0 a1 a2 a3 = Check.iter_fn a0 a1 a2 (Uhir.to_ast a3)
let builtin_map a0 a1 a2 a3 = Check.builtin_map a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_zip a0 a1 a2 a3 = Check.builtin_zip a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_enumerate a0 a1 a2 a3 = Check.builtin_enumerate a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_filter a0 a1 a2 a3 = Check.builtin_filter a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_frozenset a0 ?expected a2 a3 a4 = Check.builtin_frozenset a0 ?expected a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let frozenset_method a0 a1 a2 a3 a4 a5 a6 = Check.frozenset_method a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let own_sort_key a0 a1 a2 = List.map Uhir.of_keyword (Check.own_sort_key a0 a1 (List.map Uhir.to_keyword a2))
let order_lambda a0 a1 = Uhir.of_ast (Check.order_lambda a0 a1)
let builtin_sorted a0 a1 a2 a3 = Check.builtin_sorted a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let sized a0 a1 = Uhir.of_ast (Check.sized a0 (Uhir.to_ast a1))
let sorted_of a0 a1 a2 a3 = Check.sorted_of a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let builtin_min_max a0 a1 a2 a3 = Check.builtin_min_max a0 a1 a2 (List.map Uhir.to_ast a3)
let builtin_sum a0 a1 a2 a3 = Check.builtin_sum a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let sum_of a0 a1 a2 = Check.sum_of a0 a1 (List.map Uhir.to_ast a2)
let builtin_isinstance a0 a1 a2 a3 = Check.builtin_isinstance a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let isinstance_one a0 a1 a2 a3 = Check.isinstance_one a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let type_of a0 a1 a2 = Check.type_of a0 a1 (Uhir.to_ast a2)
let attr_builtin a0 a1 a2 a3 a4 = Check.attr_builtin a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let attr_builtin_const a0 a1 a2 a3 = Check.attr_builtin_const a0 a1 a2 (List.map Uhir.to_ast a3)
let setattr_stmt a0 a1 a2 a3 a4 = Check.setattr_stmt a0 a1 (Uhir.to_ast a2) a3 (Uhir.to_ast a4)
let executor_new a0 a1 a2 a3 = Check.executor_new a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let executor_method a0 a1 a2 a3 a4 a5 = Check.executor_method a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let executor_submit a0 a1 a2 a3 a4 = Check.executor_submit a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let reflect_object a0 a1 a2 = Check.reflect_object a0 a1 (Uhir.to_ast a2)
let reflect_name a0 a1 = Check.reflect_name a0 (Uhir.to_ast a1)
let reflect_attr a0 a1 a2 a3 a4 a5 = Check.reflect_attr a0 a1 a2 (Uhir.to_ast a3) (Uhir.to_ast a4) (Option.map Uhir.to_ast a5)
let reflect_setattr a0 a1 a2 a3 a4 = Check.reflect_setattr a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3) (Uhir.to_ast a4)
let reflect_class_arg a0 a1 = Check.reflect_class_arg a0 (Uhir.to_ast a1)
let fields_arg a0 a1 a2 = Check.fields_arg a0 a1 (Uhir.to_ast a2)
let dc_fields_call a0 a1 a2 a3 = Check.dc_fields_call a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let reflect_type a0 a1 a2 = Check.reflect_type a0 a1 (Uhir.to_ast a2)
let reflect_elem a0 a1 a2 = Check.reflect_elem a0 a1 (Uhir.to_ast a2)
let reflect_fn a0 a1 a2 a3 a4 = Check.reflect_fn a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let builtin_vars a0 a1 a2 a3 = Check.builtin_vars a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let type_value a0 a1 = Check.type_value a0 (Uhir.to_ast a1)
let is_type_operand a0 a1 = Check.is_type_operand a0 (Uhir.to_ast a1)
let instance_of a0 a1 a2 a3 a4 = Check.instance_of a0 a1 a2 a3 (Uhir.to_ast a4)
let cached_method a0 a1 a2 a3 = Check.cached_method a0 a1 (Uhir.to_ast a2) a3
let memo_call a0 a1 a2 a3 a4 a5 a6 = Check.memo_call a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4) a5 a6
let written_text a0 a1 = Check.written_text a0 (Uhir.to_ast a1)
let struct_texts a0 ?depth a2 = Check.struct_texts a0 ?depth (Uhir.to_ast a2)
let struct_unpack a0 a1 a2 a3 ~texts a5 a6 a7 = Check.struct_unpack a0 a1 a2 a3 ~texts (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6) a7
let struct_call a0 a1 a2 a3 a4 a5 a6 = Check.struct_call a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let builtin_exception a0 a1 a2 a3 a4 = Check.builtin_exception a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let none_call a0 a1 a2 a3 a4 = Check.none_call a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let call_attribute a0 a1 a2 a3 a4 a5 a6 = Check.call_attribute a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3) a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let ints_source a0 a1 = Uhir.of_ast (Check.ints_source a0 (Uhir.to_ast a1))
let str_maketrans a0 a1 a2 a3 = Check.str_maketrans a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let is_sys_exit a0 a1 = Check.is_sys_exit a0 (Uhir.to_stmt a1)
let calls_never a0 a1 = Check.calls_never a0 (Uhir.to_stmt a1)
let sys_exit a0 a1 a2 a3 = Check.sys_exit a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let array_new a0 a1 a2 a3 = Check.array_new a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let call_module_fn a0 a1 a2 a3 a4 a5 = Check.call_module_fn a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let cdata_call a0 a1 a2 a3 a4 = Check.cdata_call a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let method_call a0 a1 a2 a3 a4 a5 a6 = Check.method_call a0 a1 (Uhir.to_ast a2) a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let method_call_of a0 a1 a2 a3 a4 a5 a6 a7 = Check.method_call_of a0 a1 (Uhir.to_ast a2) a3 a4 a5 (List.map Uhir.to_ast a6) (List.map Uhir.to_keyword a7)
let typed_stored_call a0 a1 a2 a3 a4 a5 a6 a7 = Check.typed_stored_call a0 a1 (Uhir.to_ast a2) a3 a4 a5 (List.map Uhir.to_ast a6) (List.map Uhir.to_keyword a7)
let quiet_args a0 a1 = Check.quiet_args (List.map Uhir.to_ast a0) (List.map Uhir.to_keyword a1)
let having_method a0 a1 a2 a3 a4 = Check.having_method a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let stored_call a0 a1 a2 a3 a4 a5 = Check.stored_call a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let class_number a0 a1 a2 = Option.map Uhir.of_ast (Check.class_number a0 a1 a2)
let store_by_name a0 a1 a2 a3 a4 = Check.store_by_name a0 a1 a2 a3 (Uhir.to_ast a4)
let method_of_name a0 a1 a2 a3 a4 a5 a6 = Check.method_of_name a0 a1 (Uhir.to_ast a2) a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let method_by_name ?noted a1 a2 a3 a4 a5 a6 = Check.method_by_name ?noted a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let dyn_method_call a0 a1 a2 a3 a4 a5 = Check.dyn_method_call a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let super_call ?read a1 a2 a3 a4 a5 = Check.super_call ?read a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let base_method_call a0 a1 a2 a3 a4 a5 a6 = Check.base_method_call a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let pool_call a0 a1 a2 a3 a4 a5 a6 = Check.pool_call a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let pool_function_call a0 a1 a2 a3 a4 a5 a6 = Check.pool_function_call a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let object_method_call a0 a1 a2 a3 a4 a5 a6 a7 = Check.object_method_call a0 a1 (Uhir.to_ast a2) a3 a4 a5 (List.map Uhir.to_ast a6) (List.map Uhir.to_keyword a7)
let log_call a0 a1 a2 a3 a4 a5 a6 = Check.log_call a0 a1 (Uhir.to_ast a2) a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let own_method_call a0 a1 a2 a3 a4 a5 a6 a7 a8 = Check.own_method_call a0 a1 (Uhir.to_ast a2) a3 a4 a5 a6 (List.map Uhir.to_ast a7) (List.map Uhir.to_keyword a8)
let constant_call a0 a1 a2 a3 a4 a5 a6 = Check.constant_call a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let dunder a0 a1 a2 a3 a4 a5 ~order = Check.dunder a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) ~order
let td_key a0 a1 = Check.td_key a0 (Uhir.to_ast a1)
let td_written a0 a1 = Check.td_written a0 (Uhir.to_ast a1)
let td_get a0 a1 a2 a3 a4 a5 = Check.td_get a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let nt_replace a0 a1 a2 a3 a4 a5 = Check.nt_replace a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let container_method_call a0 a1 a2 a3 a4 a5 a6 = Check.container_method_call a0 a1 a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let generator_method_call a0 a1 a2 a3 a4 a5 a6 a7 = Check.generator_method_call a0 a1 a2 a3 a4 a5 (List.map Uhir.to_ast a6) (List.map Uhir.to_keyword a7)
let overload_by_kind a0 a1 a2 a3 a4 = Check.overload_by_kind a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let overload_call ?self ?name a2 a3 a4 a5 a6 = Check.overload_call ?self ?name a2 a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_keyword a6)
let overload_args a0 a1 a2 = Check.overload_args a0 (List.map Uhir.to_ast a1) (List.map Uhir.to_keyword a2)
let objects_path a0 = Check.objects_path (Uhir.to_ast a0)
let objects_function a0 a1 a2 = Check.objects_function a0 a1 (List.map Uhir.to_ast a2)
let no_none_key a0 = List.map Uhir.of_keyword (Check.no_none_key (List.map Uhir.to_keyword a0))
let sort_reverse a0 a1 a2 = Check.sort_reverse a0 a1 (List.map Uhir.to_keyword a2)
let str_kw_args a0 a1 a2 a3 = List.map Uhir.of_ast (Check.str_kw_args a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3))
let str_format a0 a1 a2 a3 a4 = Check.str_format a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let str_format_map a0 a1 a2 a3 a4 = Check.str_format_map a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let array_bounds a0 a1 a2 a3 = Check.array_bounds a0 (Option.map Uhir.to_ast a1) (Option.map Uhir.to_ast a2) (Option.map Uhir.to_ast a3)
let array_source a0 a1 = Uhir.of_ast (Check.array_source a0 (Uhir.to_ast a1))
let slice_bound a0 a1 = Check.slice_bound a0 (Option.map Uhir.to_ast a1)
let key_fn a0 a1 a2 = Check.key_fn a0 a1 (Uhir.to_ast a2)
let sort_kws a0 a1 a2 a3 = Check.sort_kws a0 a1 a2 (List.map Uhir.to_keyword a3)
let min_max_kws a0 a1 a2 a3 a4 = Check.min_max_kws a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let call_value a0 a1 a2 a3 a4 = Check.call_value a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let closure_scope ?gen_elt a1 ~ret a3 a4 = Check.closure_scope ?gen_elt a1 ~ret a3 (List.map Uhir.to_stmt a4)
let dict_lit a0 a1 ?first a3 a4 a5 a6 = Check.dict_lit a0 a1 ?first a3 a4 (List.map Uhir.to_ast a5) (List.map Uhir.to_ast a6)
let get_type_hints a0 a1 a2 a3 = Check.get_type_hints a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let reflect_method ?as_method a1 a2 a3 a4 a5 a6 = Check.reflect_method ?as_method a1 a2 (Uhir.to_ast a3) (Uhir.to_ast a4) (Uhir.to_ast a5) (List.map Uhir.to_ast a6)
let reflect_find_type a0 a1 a2 a3 = Check.reflect_find_type a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let type_call a0 a1 a2 a3 a4 a5 = Check.type_call a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let construct a0 a1 a2 a3 a4 = Check.construct a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let check_positional a0 a1 a2 = Check.check_positional a0 a1 (List.map Uhir.to_ast a2)
let factory_value a0 a1 a2 = Check.factory_value a0 a1 (Uhir.to_ast a2)
let is_self a0 a1 = Check.is_self a0 (Uhir.to_ast a1)
let appended_part a0 a1 a2 = Check.appended_part a0 (Uhir.to_ast a1) (Uhir.to_ast a2)
let implicit_method_call a0 a1 a2 a3 a4 a5 = Check.implicit_method_call a0 a1 a2 a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let placeholder_call a0 a1 a2 a3 a4 = Check.placeholder_call a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let nones a0 = Check.nones (Uhir.to_ast a0)
let empty_container a0 = Check.empty_container (Uhir.to_ast a0)
let partial_value ?none_first a1 a2 ~key ~stmt ~target = Check.partial_value ?none_first a1 (Uhir.to_ast a2) ~key ~stmt ~target
let mixed_literal a0 a1 ~stmt ~target = Check.mixed_literal a0 (Uhir.to_ast a1) ~stmt ~target
let seen_name a0 a1 a2 = Check.seen_name a0 (Uhir.to_ast a1) a2
let seen_targets a0 a1 = Uhir.of_stmt (Check.seen_targets a0 (Uhir.to_stmt a1))
let decorated_class a0 a1 a2 a3 = Check.decorated_class a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let comp_statement a0 a1 = Check.comp_statement a0 (Uhir.to_stmt a1)
let takes_any a0 a1 = Check.takes_any a0 (Uhir.to_ast a1)
let comp_answer a0 a1 a2 a3 = Check.comp_answer a0 a1 a2 (Uhir.to_ast a3)
let super_init a0 a1 a2 = Check.super_init a0 a1 (Uhir.to_stmt a2)
let exception_init a0 a1 a2 a3 = Check.exception_init a0 a1 (List.map Uhir.to_ast a2) (List.map Uhir.to_keyword a3)
let return_suspend a0 a1 a2 = Check.return_suspend a0 (Uhir.to_stmt a1) (Uhir.to_ast a2)
let check_ann_assign a0 a1 a2 a3 a4 = Check.check_ann_assign a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3) (Option.map Uhir.to_ast a4)
let dyn_class_target a0 a1 = Check.dyn_class_target a0 (Uhir.to_ast a1)
let enum_member_set a0 a1 a2 a3 = Check.enum_member_set a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let no_const_target a0 a1 a2 = Check.no_const_target a0 a1 (Uhir.to_ast a2)
let class_attr_target a0 a1 = Option.map Uhir.of_ast (Check.class_attr_target a0 (Uhir.to_ast a1))
let narrowed_container a0 a1 = Check.narrowed_container a0 (Uhir.to_ast a1)
let none_target a0 a1 a2 a3 a4 = Check.none_target a0 a1 (Uhir.to_ast a2) a3 (Uhir.to_ast a4)
let cdata_aug_assign a0 a1 a2 a3 a4 = Check.cdata_aug_assign a0 a1 (Uhir.to_ast a2) a3 (Uhir.to_ast a4)
let flushed_print a0 a1 a2 a3 a4 a5 = Check.flushed_print a0 a1 (Uhir.to_ast a2) a3 (List.map Uhir.to_ast a4) (List.map Uhir.to_keyword a5)
let check_return a0 a1 a2 = Check.check_return a0 a1 (Option.map Uhir.to_ast a2)
let check_raise a0 a1 a2 a3 = Check.check_raise a0 a1 (Uhir.to_ast a2) (Option.map Uhir.to_ast a3)
let deleted_assign a0 a1 = Check.deleted_assign a0 (Uhir.to_stmt a1)
let check_try a0 a1 a2 a3 a4 a5 = Check.check_try a0 a1 (List.map Uhir.to_stmt a2) a3 (List.map Uhir.to_stmt a4) (List.map Uhir.to_stmt a5)
let check_with a0 a1 a2 a3 = Check.check_with a0 a1 a2 (List.map Uhir.to_stmt a3)
let dyn_with a0 a1 a2 a3 a4 a5 = Check.dyn_with a0 a1 a2 a3 (List.map Uhir.to_stmt a4) a5
let covering_match a0 a1 a2 = Check.covering_match a0 (Uhir.to_ast a1) a2
let check_match a0 a1 a2 a3 = Check.check_match a0 a1 (Uhir.to_ast a2) a3
let check_match_ a0 a1 a2 a3 = Check.check_match_ a0 a1 (Uhir.to_ast a2) a3
let check_assert a0 a1 a2 a3 = Check.check_assert a0 a1 (Uhir.to_ast a2) (Option.map Uhir.to_ast a3)
let del_slice a0 a1 a2 a3 a4 a5 = Check.del_slice a0 a1 (Uhir.to_ast a2) (Option.map Uhir.to_ast a3) (Option.map Uhir.to_ast a4) (Option.map Uhir.to_ast a5)
let del_item a0 a1 a2 = Check.del_item a0 a1 (Uhir.to_ast a2)
let delegate_any a0 a1 a2 a3 a4 = Check.delegate_any a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3) a4
let check_suspend a0 a1 a2 a3 = Check.check_suspend a0 a1 (Uhir.to_ast a2) a3
let comp_expr a0 ?expected a2 = Check.comp_expr a0 ?expected (Uhir.to_ast a2)
let comp_of a0 ?expected a2 a3 a4 a5 = Check.comp_of a0 ?expected a2 a3 (List.map Uhir.to_ast a4) a5
let mark_used_up a0 a1 = Check.mark_used_up (Uhir.to_ast a0) (List.map Uhir.to_ast a1)
let dyn_genexp a0 a1 a2 a3 = Check.dyn_genexp a0 a1 (Uhir.to_ast a2) a3
let genexp_as_list a0 = Uhir.of_ast (Check.genexp_as_list (Uhir.to_ast a0))
let no_super_in_genexp a0 = Check.no_super_in_genexp (Uhir.to_ast a0)
let as_list_arg a0 a1 = Uhir.of_ast (Check.as_list_arg a0 (Uhir.to_ast a1))
let display_as_list a0 = Uhir.of_ast (Check.display_as_list (Uhir.to_ast a0))
let iterator_arg a0 a1 = Check.iterator_arg a0 (Uhir.to_ast a1)
let any_all a0 a1 a2 a3 a4 = Check.any_all a0 a1 a2 (List.map Uhir.to_ast a3) (List.map Uhir.to_keyword a4)
let desugar_comp a0 ~expected a2 a3 a4 a5 = Check.desugar_comp a0 ~expected a2 a3 (List.map Uhir.to_ast a4) a5
let a_runs_nothing a0 = Check.a_runs_nothing (Uhir.to_ast a0)
let assign_field a0 a1 a2 a3 a4 = Check.assign_field a0 a1 (Uhir.to_ast a2) a3 (Uhir.to_ast a4)
let given_to_dynamic a0 a1 = Check.given_to_dynamic a0 (Uhir.to_ast a1)
let assign_field_ a0 a1 a2 a3 a4 = Check.assign_field_ a0 a1 (Uhir.to_ast a2) a3 (Uhir.to_ast a4)
let bytes_source a0 a1 = Check.bytes_source a0 (Uhir.to_ast a1)
let assign_slice a0 a1 a2 a3 a4 a5 a6 = Check.assign_slice a0 a1 (Uhir.to_ast a2) (Option.map Uhir.to_ast a3) (Option.map Uhir.to_ast a4) (Option.map Uhir.to_ast a5) (Uhir.to_ast a6)
let assign_item a0 a1 a2 a3 = Check.assign_item a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let assign_item_ a0 a1 a2 a3 = Check.assign_item_ a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let assign_unpack a0 a1 a2 a3 = Check.assign_unpack a0 a1 (List.map Uhir.to_ast a2) (Uhir.to_ast a3)
let assign_part a0 a1 a2 a3 = Check.assign_part a0 a1 (Uhir.to_ast a2) (Uhir.to_ast a3)
let assign_starred a0 a1 a2 a3 = Check.assign_starred a0 a1 (List.map Uhir.to_ast a2) (Uhir.to_ast a3)
let assign_chained a0 a1 a2 a3 = Check.assign_chained a0 a1 (List.map Uhir.to_ast a2) (Uhir.to_ast a3)
let assign_unpack_names a0 a1 a2 a3 = Check.assign_unpack_names a0 a1 (List.map Uhir.to_ast a2) (Uhir.to_ast a3)
let make_scope ?function_scope a1 ~self_cls ~ret ~in_init ~gen_elt a6 a7 = Check.make_scope ?function_scope a1 ~self_cls ~ret ~in_init ~gen_elt a6 (List.map Uhir.to_stmt a7)
let const_expr a0 a1 = Check.const_expr a0 (Uhir.to_ast a1)
let def_time_raises a0 = List.map Uhir.of_stmt (Check.def_time_raises (Uhir.to_stmt a0))
let init_statements ?type_checking ~root a2 = List.map Uhir.of_stmt (Check.init_statements ?type_checking ~root (List.map Uhir.to_stmt a2))
let declare_module_vars a0 a1 a2 = Check.declare_module_vars a0 a1 (List.map Uhir.to_stmt a2)
let init_loc a0 = Check.init_loc (List.map Uhir.to_stmt a0)
let module_init_once ?keep a1 a2 ~loc a4 = Check.module_init_once ?keep a1 a2 ~loc (List.map Uhir.to_stmt a4)
let module_init ?keep a1 a2 ~loc a4 = Check.module_init ?keep a1 a2 ~loc (List.map Uhir.to_stmt a4)
let check_def_time ~mod_name a1 = Check.check_def_time ~mod_name (List.map Uhir.to_stmt a1)
let module_items a0 a1 a2 a3 = Check.module_items a0 (List.map Uhir.to_stmt a1) a2 a3
let check_lambda fs ?expected loc args body = Check.check_lambda fs ?expected loc (Uhir.to_arguments args) (Uhir.to_ast body)
let of_exprs k = fun args -> Uhir.to_ast (k (List.map Uhir.of_ast args))
let host_value_lambda fs loc pts r call = Check.host_value_lambda fs loc pts r (of_exprs call)
let same_stmt (u : U.stmt) (a : A.stmt) = U.to_stmt u == a
let same_expr (u : U.expr) (a : A.expr) = U.to_ast u == a
(* the state of a body, and a function's record, which hold the syntax tree still *)
let body_of (f : A.funcdef) = List.map U.of_stmt f.body
let body_ast fs = List.map U.of_stmt fs.body_ast
(* the questions of the ported part to itself: nothing listens *)
module Crossing = struct
  type asked =
    | Expr of U.expr * ty option
    | Cond of U.expr
    | Call of A.loc * U.expr * U.expr list * U.keyword list * ty option
    | Block of U.stmt list
    | Stmt of U.stmt
  let ask (_ : fscope) (_ : asked) k = k ()
end
let default_value loc n = (U.of_ast (A.mk (Check.default_value loc n) loc)).desc
let es = List.map U.to_ast and us = List.map U.of_ast and ks = List.map U.to_keyword and uks = List.map U.of_keyword
let set_display l = let l, c = Check.set_display (es l) in (us l, c)
let union_store fs loc b f k = Check.union_store fs loc (U.to_ast b) f (fun o -> U.to_stmt (k (U.of_ast o)))
let mapping_args fs loc ps args kws = let a, k = Check.mapping_args fs loc ps (es args) (ks kws) in (us a, uks k)
let dyn_dict_items fs n loc items = Check.dyn_dict_items fs n loc (List.map (fun (k, v) -> (Option.map U.to_ast k, U.to_ast v)) items)
let re_find fs n args kws = Option.map (fun (f, a, k) -> (U.of_ast f, us a, uks k)) (Check.re_find fs n (es args) (ks kws))
let star_held fs loc f args kws = Option.map (fun (pre, a, k) -> (pre, us a, uks k)) (Check.star_held fs loc (U.to_ast f) (es args) (ks kws))
let log_std fs args = Option.map us (Check.log_std fs (es args))
let td_make fs loc c items = Check.td_make fs loc c (List.map (fun (n, l, v) -> (n, l, U.to_ast v)) items)
let read_call fs loc n keys defs ~names args kws k = Check.read_call fs loc n keys defs ~names (es args) (ks kws) (fun d a kw -> k d (us a) (uks kw))
let range_parts fs args = Option.map us (Check.range_parts fs (es args))
let none_place fs loc t text = Option.map (fun (pre, e) -> (pre, U.of_ast e)) (Check.none_place fs loc (U.to_ast t) text)
let into_none_place fs loc t v k =
  Check.into_none_place fs loc (U.to_ast t) (U.to_ast v) (fun fs loc t v -> k fs loc (U.of_ast t) (U.of_ast v))
let exits ?is_exit body = Semantic_narrow.exits ?is_exit:(Option.map (fun f s -> f (U.of_stmt s)) is_exit) (List.map U.to_stmt body)
let nested_def fs loc (st : A.stmt) = match st.s with A.FunctionDef f -> Check.nested_def fs loc f | _ -> assert false
let ugens = List.map (fun (g : U.comprehension) -> { A.target = U.to_ast g.target; iter = U.to_ast g.iter; ifs = es g.ifs })
let dyn_genexp fs loc x gens = Check.dyn_genexp fs loc (U.to_ast x) (ugens gens)
let check_with fs loc (items : U.withitem list) body =
  Check.check_with fs loc (List.map (fun (i : U.withitem) -> { A.context_expr = U.to_ast i.context_expr; optional_vars = Option.map U.to_ast i.optional_vars }) items)
    (List.map U.to_stmt body)
let check_ann_assign fs loc t (ann : A.expr) v = Check.check_ann_assign fs loc (U.to_ast t) ann (Option.map U.to_ast v)
(* What each name read is, by the scopes alone (Uhir.where) and as the checker found it when it read it *)
let agreed = ref 0 and made = ref 0
let differs : (string, int) Hashtbl.t = Hashtbl.create 16

let compare_name fs n (w : U.where) =
  let found = match Semantic_narrow.peek_local fs n with
    | Some { vglobal = Some _; _ } -> U.Module
    | Some v ->
      let rec owner f = if List.exists (fun (_, x) -> x == v) f.scoped || (match Hashtbl.find_opt f.vars n with Some x -> x == v | None -> false) then f else match f.outer with Some o -> owner o | None -> f in
      let o = owner fs in
      if List.exists (fun (_, x) -> x == v) o.scoped then (if o == fs then U.Local else U.Outer)
      else if not o.function_scope then U.Module else if o == fs then U.Local else U.Outer
    | None ->
      if n = "self" && fs.self_cls <> None then U.Local
      else if Hashtbl.mem fs.local_names n then (if fs.function_scope then U.Local else U.Module) else if hidden_global fs n then U.Outer
      else if Hashtbl.mem fs.menv.globals n then U.Module else U.Builtin in
  if w = U.Made then incr made
  else if w = found then incr agreed
  else
    let word = function U.Local -> "local" | Outer -> "outer" | Module -> "module" | Builtin -> "builtin" | Made -> "made" in
    let k = Printf.sprintf "%s, found %s: %s" (word w) (word found) n in
    Hashtbl.replace differs k (1 + Option.value (Hashtbl.find_opt differs k) ~default:0)



(* -- end of the shims *)

let rec check_expr fs ?expected (e : U.expr) : expr =
  (match e.desc with U.Name (n, w) -> compare_name fs n w | _ -> ());   (*T*)
  Crossing.ask fs (Expr (e, expected)) (fun () ->
      let x = checked fs ?expected e in
      (match x.e with Call (Func f, _, _) when gc_function "collect" f -> collected_count x.loc | _ -> ());
      none_of_call ?expected x)

and check_statement fs ?expected (e : U.expr) : expr = Crossing.ask fs (Expr (e, expected)) (fun () -> checked fs ?expected e)

and checked fs ?expected (e : U.expr) : expr =
  let outer = !Types.scope in
  Types.scope := Some fs;
  let x = widen (check_expr_ fs ?expected e) in
  if outer <> None then Types.scope := outer;
  let x = callable_wanted fs ?expected x in
  match !settles with
  | [] -> x
  | l ->
    match x.e, List.assq_opt (U.to_ast e) l with   (*T*)
    | Widen { ty = TMaybe t; _ }, Some (Raises text) -> settle (Raises (String.concat (type_word t) (split_on_type text))) x
    | _, Some (Raises text) when may_be_none x -> settle (Raises (String.concat (type_word (Option.get (but_none x.ty))) (split_on_type text))) x
    | _, Some use -> settle use x
    | _, None -> x

and check_any fs (e : U.expr) : expr = match e.desc with
  | U.List _ | U.Tuple _ | U.Set _ | U.Dict _ | U.Comp ((`List | `Set | `Dict), _, _) when mixed_now () -> check_expr fs ~expected:TAny e
  | _ -> check_expr fs e

and check_expr_ fs ?expected (e : U.expr) : expr =
  let x = check_expr_into fs ?expected e in
  match (x.e, x.ty) with
  | Call ((Func _ | Method _), _, _), TNone when mixed_now () && (match !stmt_call with Some s -> not (same_expr e s) | None -> true) ->   (*T*)
    (* the None that a call gives, as a value of dynamic code: the call, then the value *)
    let v = new_var (Hidden.shorter_value e.loc) TAny in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (ExprStmt x) e.loc in
    let second = mk_stmt (Assign (v, to_any e.loc (mk None_ TNone e.loc))) e.loc in
    mk (Comp ([ first; second ], v)) TAny e.loc
  | _ -> x

and check_expr_into fs ?expected (e : U.expr) : expr =
  (match e.desc with
   | U.Attribute (_, x) when Anys.lost ("field:" ^ x) -> error e.loc "%s" Anys.cascade
   | _ -> ());
  (* what a hint gives the whole value is its parts' too, not the operands' or arguments' *)
  match e.desc with
  | _ when !into_hinted = Unknown -> check_expr_at fs ?expected e
  | U.Call ({ desc = U.Name ("next", _); _ }, [ _; _ ], []) -> check_expr_at fs ?expected e   (* (its default) *)
  | U.Constant _ | U.Name _ | U.List _ | U.Tuple _ | U.Set _ | U.Dict _ | U.IfExp _ | U.BoolOp _ | U.Lambda _ | U.Starred _
  | U.Comp _ -> check_expr_at fs ?expected e
  | _ -> into_ Unknown (fun () -> check_expr_at fs ?expected e)

and check_expr_at fs ?expected (e : U.expr) : expr =
  match e.desc with
  | U.List _ | U.Tuple _ | U.Set _ | U.Dict _ | U.Comp ((`List | `Set | `Dict), _, _)
    when expected = None && mixed_now () && Anys.is_display !Syntax.Diag.file (A.written_there e.loc) -> check_display fs ~expected:TAny e
  (* (another expression, with what it makes of no one type) *)
  | _ when expected = None && not !any_display && mixed_now () && Anys.is_display !Syntax.Diag.file (A.written_there e.loc) ->
    any_display := true;
    Fun.protect ~finally:(fun () -> any_display := false) (fun () -> check_display fs e)
  | U.List _ | U.Tuple _ | U.Set _ | U.Dict _ | U.Comp ((`List | `Set | `Dict), _, _) | U.Call _
    when expected = None && mixed_now () && not !any_display && (match e.desc with U.Call (f, args, kws) -> comprehension_call fs f args kws | _ -> true) -> (
    (* a display whose parts have no one type holds Anys *)
    let rec functions = function
      | TFunc _ -> true
      | TList t | TDict (_, t) | TSet t -> functions t
      | TTuple ts -> List.exists functions ts
      | _ -> false in
    (* (or functions: one taken out of it could not become an Any, Types.to_any) *)
    try let x = into_ (Inferred None) (fun () -> check_display fs e) in
      if functions x.ty then error e.loc "a display of functions" else x
    with Syntax.Diag.Error _ when settled_types () ->
      Anys.suspect := None;
      any_display := true;
      Fun.protect ~finally:(fun () -> any_display := false) (fun () -> check_display fs e))
  | _ -> check_display fs ?expected e

and comprehension_call fs (f : U.expr) (args : U.expr list) kws =
  match f.desc, args with
  | U.Name ((("set" | "dict") as n), _), [ { desc = U.Comp (`Gen, [ x ], _); _ } ] when kws = [] && builtin_name fs n ->
    n = "set" || (match x.desc with U.Tuple [ k; v ] -> not_starred k && not_starred v | _ -> false)
  | _ -> false

and check_display fs ?expected (e : U.expr) : expr =
  let loc = e.loc in
  let expected = match expected with Some (TMaybe t) -> Some (or_none t) | e -> e in
  (* a lambda or a function's name where `str | Callable[...]` is expected: as the Callable *)
  let expected = match expected, e.desc with
    | Some (TUnion ts), (U.Lambda _ | U.Name _) -> (match List.find_opt (function TFunc _ -> true | _ -> false) ts with Some f -> Some f | None -> expected)
    | _ -> expected in
  match e.desc with
  | U.Constant c -> literal loc c
  | U.Name (n, _) when (match (expected, Hashtbl.find_opt fs.menv.globals n) with
      | Some (TFunc _ | TOptional (TFunc _)), Some (GFunc f) -> f.fast.type_params <> [] && global_of fs n <> None
      | _ -> false) -> (
    (* a generic function as a value: its type arguments from the function type expected *)
    match (expected, global_of fs n) with
    | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), Some (GFunc fn) -> generic_ref fs loc fn pts r
    | _ -> assert false)
  | U.Name (n, _) when (match expected with Some (TFunc (pts, _) | TOptional (TFunc (pts, _))) -> with_defaults fs n pts | _ -> false) ->
    (* a function with default values where a Callable of fewer parameters is expected, as mypy
       accepts it: the lambda that calls it with the parameters given, its defaults the others *)
    let pts = match expected with Some (TFunc (pts, _) | TOptional (TFunc (pts, _))) -> pts | _ -> [] in
    (* the function read now, into a local of its own that the lambda captures by value: the
       variable may be assigned another def later (a loop's), which CPython's function object
       passed here does not follow *)
    let params = Option.get (with_defaults_params fs n) in
    let f = check_name fs loc n in
    let fv = new_var (Hidden.shorter_fn loc) f.ty in
    Hashtbl.replace fs.vars fv.vname fv;
    fs.local_funcs <- (fv.vid, params) :: fs.local_funcs;
    let xs = List.mapi (fun k _ -> Hidden.shorter_arg k) pts in
    let args = U.params loc xs in
    let call = U.mk (U.Call (U.mk (U.Name (fv.vname, Made)) loc, List.map (fun x -> a_name x loc) xs, [])) loc in
    let c = check_lambda fs ?expected loc args call in
    let cv = new_var (Hidden.shorter_value loc) c.ty in
    Hashtbl.replace fs.vars cv.vname cv;
    (* ids in order (Cpp_shape.place declares a local at the first statement by id) *)
    let first = mk_stmt (Assign (fv, f)) loc in
    let second = mk_stmt (Assign (cv, c)) loc in
    mk (Comp ([ first; second ], cv)) c.ty loc
  | U.Name (n, _) when (match expected with Some (TFunc _ | TOptional (TFunc _)) -> true | _ -> false) && class_as_callable fs n ->
    (* a class where a Callable is expected (defaultdict(list), key=str): the lambda calling it *)
    let pts, r = match expected with Some (TFunc (pts, r) | TOptional (TFunc (pts, r))) -> (pts, r) | _ -> assert false in
    let xs = List.mapi (fun k _ -> Hidden.shorter_arg k) pts in
    let args = U.params loc xs in
    let body = match (n, r) with
      | ("list" | "dict" | "set" | "int" | "float" | "str" | "bool"), _ when pts = [] && builtin_name fs n -> U.mk (default_value loc n) loc
      | _ -> U.mk (U.Call (e, List.map (fun x -> a_name x loc) xs, [])) loc in
    check_lambda fs ?expected loc args body
  | U.Name (n, _) when n = Dynamic.stub_name -> dyn "builtin:unbound" (Option.value expected ~default:TAny) loc []
  | U.Call ({ desc = U.Name (n, _); _ }, { desc = U.Name (c, _); _ } :: args, []) when n = Dynamic.member_call -> (   (* a member made (Dynamic.enums) *)
    match global_of fs c with
    | Some (GClass c) -> construct fs loc c args []
    | _ -> error loc "%s is not a class" c)
  | U.Name (n, _) when n = Dynamic.unbound_name -> dyn "builtin:unbound" TAny loc []
  (* a built-in type as a value of dynamic code: its type object, which a call makes a value of *)
  | U.Name ((("int" | "float" | "str" | "bool" | "list" | "dict" | "tuple" | "set" | "frozenset" | "object" | "range" | "type" | "bytes" | "bytearray") as n), _)
    when dynamic_now () && builtin_name fs n && (match expected with Some (TFunc _) -> false | _ -> true) ->
    dyn "builtin:typeobj" TAny loc [ mk (Str n) TStr loc ]
  (* (`r is NotImplemented` in a method that gives a bool: the value; only what it returns is the mark) *)
  | U.Name ("NotImplemented", _) when dynamic_now () && expected <> Some TBool && builtin_name fs "NotImplemented" ->
    dyn "builtin:notimplemented" TAny loc []
  | U.Name (n, _) -> check_name fs loc n
  | U.Call ({ desc = U.Name (n, _); _ }, [ a; b ], []) when Dynamic.inplace_op n <> None ->
    let x = as_bound (check_any fs a) in
    dyn (Option.get (Dynamic.inplace_op n)) TAny loc [ x; as_bound (check_any fs b) ]
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n = Dynamic.members_name || (n = "dir" && late_name () && builtin_name fs "dir") ->
    dyn (if n = "dir" then "builtin:dir" else "builtin:members") TAny loc [ to_any a.loc (check_expr fs a) ]
  | U.Call ({ desc = U.Name (n, _); _ }, [ x ], []) when n = Cdata_check.release_name -> Cdata_check.released loc (check_expr fs x)
  | U.Call ({ desc = U.Name (n, _); _ }, args, []) when n = Enum_twins.twin_call ->
    dyn "builtin:enum_twin" TNone loc (List.map (fun (a : U.expr) -> to_any a.loc (check_expr fs a)) args)
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n = Dynamic.iterator_name ->
    dyn "builtin:iter" TAny loc [ to_any a.loc (check_expr fs a) ]
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n = Dynamic.delegates_name ->
    dyn "builtin:delegates" TBool loc [ check_expr fs a ]
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n = Dynamic.as_generator_name ->
    dyn_to loc ~target:(TGen (TAny, TAny, TAny)) (check_expr fs a)
  | U.Call ({ desc = U.Name (n, _); _ }, args, []) when n = Dynamic.answer_name || n = Dynamic.peek_name ->
    dyn (if n = Dynamic.peek_name then "builtin:peek" else "builtin:answer") TAny loc (List.map (fun (a : U.expr) -> to_any a.loc (check_expr fs a)) args)
  (* what random.choice() is given in typed code (Dynamic.of_sequence): a list, or a list of the items of a str or a tuple *)
  | U.Call ({ desc = U.Name ("_vars_in_any_order", _); _ }, [ a ], []) when dynamic_now () && Stdmods.in_std_module () ->   (* (stdlib/_dyn_vars.py) *)
    program_reflects := true;
    dyn_vars ~any_order:true loc (to_any a.loc (check_expr fs a))
  | U.Call ({ desc = U.Name ("<sequence>", _); _ }, [ a ], []) ->
    let x = check_expr fs a in
    (match x.ty with
     | TStr | TTuple _ | TTupleOf _ | TBytes -> check_expr fs (a_call (own_builtin fs "list") [ a ] loc)
     | _ -> x)
  (* len(x) and x[i] of an Any in a method that the compiler makes for dynamic code (Decl.dynamic_instances) *)
  (* functools.wraps (stdlib/_dyn_functools.py) *)
  | U.Call ({ desc = U.Name ("_function_wraps", _); _ }, [ f; of_ ], []) when dynamic_now () && Stdmods.in_std_module () ->
    dyn "builtin:wraps" TAny loc [ as_bound (check_any fs f); as_bound (check_any fs of_) ]
  | U.Call ({ desc = U.Name ("<len>", _); _ }, [ a ], []) -> dyn "len" TInt loc [ check_expr fs a ]
  | U.Call ({ desc = U.Name ("<at>", _); _ }, [ a; i ], []) -> dyn "getitem" TAny loc [ check_expr fs a; to_any loc (check_expr fs i) ]
  | U.Call ({ desc = U.Name ("_dataclass_fields", _); _ }, [ a ], []) when dynamic_now () && Stdmods.in_std_module () ->   (* (stdlib/_dyn_dataclasses.py) *)
    dyn "builtin:dataclass_fields" TAny loc [ to_any a.loc (check_expr fs a) ]
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n = Dynamic.bound_name || (n = "vars" && (late_name () || (dynamic_now () && Stdmods.in_std_module ())) && builtin_name fs "vars") ->
    let x = to_any a.loc (check_expr fs a) in
    if n = "vars" then begin
      if not (late_name ()) then program_reflects := true;
      dyn_vars loc x
    end else dyn "builtin:bound?" TAny loc [ x ]
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when List.exists (fun (_, i) -> i = n) Dynamic.items_names ->
    let t = fst (List.find (fun (_, i) -> i = n) Dynamic.items_names) in
    dyn_to loc ~target:(TList t) (dyn "builtin:list" TAny loc [ check_expr fs a ])
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n <> "" && n.[0] = '<' && List.mem_assoc n Typed_loops.tests ->
    let t = List.assoc n Typed_loops.tests and x = check_expr fs a in
    let is t = call_builtin (AnyIs t) TBool loc [ x ] in
    if x.ty <> TAny then mk (Bool (equal_ty x.ty t || (n = Typed_loops.is_bytes && x.ty = TByteArray))) TBool loc
    else if t = TInt then is Typed_loops.just_int
    else if n = Typed_loops.is_bytes then mk (Or [ is TBytes; is TByteArray ]) TBool loc
    else is t
  | U.Call ({ desc = U.Name (n, _); _ }, [ a; i ], []) when n = Typed_loops.byte_at ->
    (* (the head of the loop asked for a bytes or a bytearray) *)
    let x = check_expr fs a in
    let i = expect_ty i.loc ~target:TInt (check_expr fs i) in
    let at x i = mk (Index (x, i)) TInt loc in
    let of_any i = mk (IfExp (call_builtin (AnyIs TBytes) TBool loc [ x ], at (any_get x TBytes) i, at (any_get x TByteArray) i)) TInt loc in
    let rec small (e : expr) = match e.e with
      | Local _ | Int _ -> true
      | Arith (_, a, b) -> small a && small b
      | _ -> false in
    if x.ty <> TAny then at x i
    else if small i then of_any i
    else
      let place = new_var (Hidden.part "place" loc) TInt and byte = new_var (Hidden.part "byte" loc) TInt in
      let put t = [ mk_stmt (Assign (byte, at (any_get x t) (mk (Local place) TInt loc))) loc ] in
      let first = mk_stmt (Assign (place, i)) loc in
      let test = call_builtin (AnyIs TBytes) TBool loc [ x ] in
      let one = put TBytes in
      let other = put TByteArray in
      let second = mk_stmt (If (test, one, other)) loc in
      mk (Comp ([ first; second ], byte)) TInt loc
  | U.Call ({ desc = U.Name (n, _); _ }, [ a ], []) when n = Dynamic.to_float_name || n = Dynamic.to_int_name ->
    dyn_to loc ~target:(if n = Dynamic.to_int_name then TInt else TFloat) (check_expr fs a)
  | U.Attribute ({ desc = U.Call ({ desc = U.Name ("type", _); _ }, [ a ], []); _ }, "__qualname__")
    when dynamic_now () && builtin_name fs "type" && inner_classes () && (check_expr fs a).ty = TAny ->
    dyn_to loc ~target:TStr (dyn "getattr:__qualname__" TAny loc [ dyn "builtin:type" TAny loc [ as_bound (check_any fs a) ] ])
  | U.Attribute ({ desc = U.Call ({ desc = U.Name ("type", _); _ }, [ a ], []); _ }, ("__name__" | "__qualname__"))
    when dynamic_now () && builtin_name fs "type" && (check_expr fs a).ty = TAny ->
    dyn "builtin:typename" TStr loc [ as_bound (check_any fs a) ]
  | U.Attribute ({ desc = U.Call ({ desc = U.Name ("type", _); _ }, [ a ], []); _ }, ("__name__" | "__qualname__" as attr))
    when (not (dynamic_now ())) && builtin_name fs "type" && W.walrus_in a = [] && not (attr = "__qualname__" && inner_classes ())
         && (match (check_expr fs a).ty with TUnion _ -> true | TOptional t -> (match t with TClass _ -> false | _ -> true) | _ -> false) ->
    union_type_name fs loc (as_bound (check_any fs a))
  | U.Attribute (base, attr) -> check_attribute fs loc base (seen_name fs base attr)
  | U.Call ({ desc = U.Name ("set", _); _ }, [], []) when (match expected with Some (TSet _) -> builtin_name fs "set" | _ -> false) ->
    call_builtin_ SetLit (Option.get expected) loc [] []
  | U.Call ({ desc = U.Name ("dict", _); _ }, [], []) when (match expected with Some (TDict _) -> builtin_name fs "dict" | _ -> false) ->
    call_builtin_ DictLit (Option.get expected) loc [] []
  | U.Call ({ desc = U.Name ("frozenset", _); _ }, args, kws) when builtin_name fs "frozenset" && not (dynamic_now ()) ->
    builtin_frozenset fs ?expected loc args kws
  | U.Call ({ desc = U.Name (("set" | "dict"), _); _ }, [], []) when expected = None && not (displays_any None) ->
    error loc "an empty set or dict needs a type: annotate the variable (s: set[int] = set())"
  | U.Call ({ desc = U.Name ("next", _); _ }, [ g; d ], []) when (match expected with Some (TFloat | TOptional TFloat) -> true | Some (TUnion ts) -> List.mem TFloat ts && not (List.mem TInt ts) | _ -> false)
         && builtin_name fs "next" && not (dynamic_now ()) ->
    builtin_next fs ~float:true loc [ g; d ] []
  (* a type called with nothing: its empty value *)
  | U.Call ({ desc = U.Name (("str" | "int" | "float" | "bool" | "list" as n), _); _ }, [], []) when builtin_name fs n && not (n = "list" && dynamic_now ()) ->
    check_expr fs ?expected (U.mk (match n with
        | "str" -> U.Constant (A.Str "")
        | "int" -> U.Constant (A.Int "0")
        | "float" -> U.Constant (A.Float (0.0, "0.0"))
        | "bool" -> U.Constant (A.Bool false)
        | _ -> U.List []) loc)
  | U.Call ({ desc = U.Subscript (({ desc = U.Name (("list" | "dict" | "set" | "frozenset" | "tuple" as n), _); _ } as t), _); _ } as f, [], [])
    when builtin_name fs n && not (dynamic_now ()) ->
    let ty = ann_ty fs.menv (U.to_ast f) in
    expect_ty loc ~target:ty (check_expr fs ~expected:ty (U.mk (U.Call (t, [], [])) loc))
  | U.Call (f, args, kws) -> check_call fs ?expected loc f args kws
  (* dynamic code's "%s: %r" % (a, b), an f-string for CPython (of typed values: percent_format; %a is the
     runtime's, which reads every value first) *)
  | U.BinOp ({ desc = U.Constant (A.Str s); _ } as f, A.Mod, { desc = U.Tuple xs; _ })
    when dynamic_now () && Format_parse.as_fstring ~ascii:false s = Some (List.length xs)
         && not (List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) xs) ->
    let rest = ref xs and text t = U.mk (U.Constant (A.Str t)) f.loc in
    let conversion (cv : Format_parse.conversion) =
      let x = List.hd !rest in
      rest := List.tl !rest;
      U.mk (U.FormattedValue (x, Char.code cv.conv, if cv.spec = "" then None else Some (U.mk (U.JoinedStr [ text cv.spec ]) f.loc))) x.loc in
    fstring fs loc (Format_parse.percent loc s ~lit:text ~conversion)
  | U.BinOp (a, op, b) -> check_binop_expr fs ?expected loc a op b
  | U.UnaryOp (A.USub, { desc = U.Constant (A.Int s); _ }) when least_literal s -> mk (Int (Syntax.Int_mode.min_value ())) TInt loc
  | U.UnaryOp (op, a) -> check_unary fs loc op a
  | U.BoolOp (op, vs) ->
    let dyn_vs = if dynamic_now () then Some (List.map (fun v -> as_bound (check_any fs v)) vs) else None in
    (match dyn_vs with
    | Some cs when not (List.for_all (fun (c : expr) -> c.ty = TBool) cs) ->
      (* a and b of dynamic code: the first operand that decides, as CPython gives it (each
         later operand evaluated only while the earlier ones have not decided) *)
      let res = new_var Hidden.boolop TAny in
      let inner = match vs with { U.desc = U.BoolOp _; loc = first; _ } :: _ -> first.line = loc.line && first.col = loc.col | _ -> false in
      res.cname_ <- Hidden.boolop_cpp ~inner loc;
      let cur = mk (Local res) TAny loc in
      let rec chain = function
        | [] -> []
        | (c : expr) :: rest ->
          let set = mk_stmt (Assign (res, to_any c.loc c)) c.loc in
          if rest = [] then [ set ]
          else
            let t = dyn "truth" TBool loc [ cur ] in
            let go_on = if op = A.And then t else mk (Not t) TBool loc in
            [ set; mk_stmt (If (go_on, chain rest, [])) loc ] in
      mk (Comp (chain cs, res)) TAny loc
    | Some cs -> mk (if op = A.And then And cs else Or cs) TBool loc
    | None ->
    let first, rest = List.hd vs, List.tl vs in
    let entry = fs.narrowed in
    drop_rebound fs [ first ];
    let x = told fs first (check_expr fs ?expected first) in
    if x.ty <> TBool then begin
      restore fs entry;
      operand_value fs ?expected loc op first x (match rest with [ b ] -> b | _ -> { e with desc = U.BoolOp (op, rest) })
    end else
    (* a later operand sees what the earlier ones narrow, as in a condition (check_cond):
       `x is not None and x.v > 0` as a value too *)
    let saved = entry in
    let vs = List.map (fun (v : U.expr) ->
        if v != first then drop_rebound fs [ v ];
        let c = if v == first then x else told fs v (check_expr fs v) in
        if c.ty = TBool then fs.narrowed <- (if op = A.And then fst else snd) (narrowings fs c) @ fs.narrowed;
        c) vs in
    restore fs saved;
    List.iter (fun (v : expr) -> if v.ty <> TBool then error v.loc "`and`/`or` on a %s is not supported outside a condition" (ty_name v.ty)) vs;
    mk (if op = A.And then And vs else Or vs) TBool loc)
  (* type(x) is T of an Any of dynamic code, T a built-in type (one of the program's, or a
     variable, is compared as any two type objects: another class may have its name) *)
  | U.Compare ({ desc = U.Call ({ desc = U.Name ("type", _); _ }, [ a ], []); _ }, [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ { desc = U.Name (t, _); _ } ])
    when dynamic_now () && builtin_name fs "type" && builtin_name fs t && (check_expr fs a).ty = TAny ->
    let r = dyn "builtin:typeis" TBool loc [ as_bound (check_any fs a); mk (Str t) TStr loc ] in
    if op = A.IsNot || op = A.NotEq then mk (Not r) TBool loc else r
  | U.Compare (a, ops, cs) -> check_compare fs loc a ops cs
  | U.IfExp (t, b, o) -> check_ifexp fs ?expected loc t b o
  | U.Subscript (v, i) when enum_named fs v <> None -> enum_subscript fs loc (Option.get (enum_named fs v)) i
  | U.Subscript (v, i) -> check_subscript fs loc v i
  (* a display of dynamic code with nothing expected: of Anys, as dynamic code holds it *)
  | (U.List elts | U.Tuple elts | U.Set elts)
    when dynamic_now () && (expected = None || expected = Some TAny || expected = Some (TList TAny))
         && List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) elts ->
    let name = match e.desc with U.List _ -> "list" | U.Tuple _ -> "tuple" | _ -> "set" in
    let r = dyn_items fs name loc elts in
    if expected = Some (TList TAny) then expect_ty loc ~target:(TList TAny) r else r
  | U.List elts when List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) elts ->
    starred_list fs ?expected:(if displays_any expected && expected = None then Some (TList TAny) else expected) loc elts
  | U.List elts when expected = None && displays_any expected -> list_lit fs ~expected:(TList TAny) loc elts
  | U.List elts -> list_lit fs ?expected loc elts
  | U.Tuple elts ->
    (* where a tuple is expected: its Any items boxed, an item of a union or a `T | None` (None
       itself), or of a base class, as that type *)
    let expected = match expected with
      | Some (TUnion us) -> List.find_opt (function TTuple ts -> List.length ts = List.length elts | _ -> false) us
      | e -> e in
    let rec takes = function
      | TAny | TUnion _ | TOptional _ | TTupleOf _ -> true
      | TClass c -> generic_of c == c && c.subclasses <> []
      | TTuple ts -> List.exists takes ts
      | TList t | TSet t | TFrozenSet t | TDict (_, t) -> takes t
      | _ -> false in
    let slots = match expected with
      | Some (TTuple ts) when List.length ts = List.length elts ->
        (* (a lambda's parameters have the types expected of it) *)
        let lambda t (x : U.expr) = match t, x.desc with TFunc _, U.Lambda _ -> true | _ -> false in
        List.map2 (fun t x -> if takes t || lambda t x || dynamic_now () then Some t else None) ts elts
      | Some (TTupleOf t) when takes t -> List.map (fun _ -> Some t) elts   (* (None among them too) *)
      (* a display of dynamic code with nothing expected: a tuple of Anys *)
      | (None | Some TAny) when displays_any expected -> List.map (fun _ -> Some TAny) elts
      | _ -> List.map (fun _ -> None) elts in
    let es = List.map2 (fun x slot ->
        match slot with
        | Some t ->
          let y = expect_ty x.U.loc ~target:t (check_expr fs ~expected:t x) in
          (* (an object of a subclass, or None, is that pointer) *)
          (match t with TClass _ | TOptional _ when not (equal_ty y.ty t) -> { y with ty = t } | _ -> y)
        | None -> unwiden (check_expr fs x)) elts slots in   (* (u8(1), u8(2)): a tuple[u8, u8], as mypy infers *)
    (* a `T | Any` (Hir.TMaybe) where a T is expected *)
    let es = match expected with
      | Some (TTuple ts) when List.length ts = List.length es ->
        List.map2 (fun t (x : expr) -> match x.ty with
            | TMaybe u when equal_ty t u -> expect_ty x.loc ~target:t (widen x)
            | _ -> x) ts es
      | _ -> es in
    List.iter (fun (x : expr) -> if x.ty = TNone then error x.loc "None in this tuple needs a type: annotate the variable, with T | None in its place (x: tuple[str, int | None] = ...)") es;
    mk (TupleLit es) (TTuple (List.map (fun (x : expr) -> x.ty) es)) loc
  | U.JoinedStr parts -> fstring fs loc parts
  (* a dict or set comprehension of dynamic code: an Any that each value is put in as it comes (comp_append) *)
  | U.Comp ((`Dict | `Set), _, _) when (expected = None || expected = Some TAny) && displays_any expected -> comp_expr fs ~expected:TAny e
  (* a set display of dynamic code: the VM's set of Anys, CPython's table *)
  | U.Set elts when (expected = None || expected = Some TAny) && displays_any expected
                    && not (List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) elts) ->
    (* of constants only, CPython merges a frozenset constant into set(): its own order *)
    let elts, constant = set_display elts in
    let spec = if constant then "builtin:set_ofc" else "builtin:set_of" in
    dyn spec TAny loc (List.map (fun x -> as_bound (check_expr fs ~expected:TAny x)) elts)
  | U.Comp (`List, _, _) when displays_any expected && (expected = None || expected = Some TAny) -> comp_expr fs ~expected:(TList TAny) e
  | U.Comp ((`List | `Set | `Dict), _, _) -> comp_expr fs ?expected e
  (* a dict display of dynamic code with nothing expected: the VM's dict of any keys, each key
     and then its value evaluated in order *)
  | U.Dict (ks, vs) when (expected = None || expected = Some TAny) && displays_any expected && List.for_all Option.is_some ks ->
    let kvs = List.concat (List.map2 (fun k v -> [ as_bound (check_any fs (Option.get k)); as_bound (check_any fs v) ]) ks vs) in
    dyn "builtin:dict_of" TAny loc kvs
  | U.Dict (ks, vs) when (expected = None || expected = Some TAny) && displays_any expected -> dyn_dict_items fs "dict" loc (List.combine ks vs)
  | U.Dict (ks, vs) -> dict_expr fs ?expected loc ks vs
  | U.Set elts -> set_lit fs ?expected loc elts
  | U.Lambda (args, body) -> check_lambda fs ?expected loc args body
  | U.Comp (`Gen, [ x ], gens) when dynamic_now () -> dyn_genexp fs loc x gens
  | U.Comp (`Gen, _, _) ->
    error loc "a generator expression is supported only as the argument of sum, min, max, any, all, sorted, list, set or str.join yet"
  | U.Yield _ | U.YieldFrom _ ->
    error loc "yield is supported only as a statement or as the whole value of an assignment to a name"
  | U.Await _ ->
    error loc "await is supported only as a statement, or as the whole value of an assignment to a name or of a return"
  | U.NamedExpr ({ desc = U.Name (n, _); _ }, value) -> check_walrus fs loc n value
  | U.NamedExpr _ -> error loc "cannot use assignment expressions with this target"
  | U.Starred _ -> error loc "* is not supported here (only in a list display, [a, *xs], and in a call's arguments)"
  | U.Slice (lo, hi, st) when dynamic_now () -> dynamic_slice fs loc lo hi st   (* (m[1:, 2]) *)
  | U.Slice _ -> error loc "slices are not supported yet"
  | U.FormattedValue _ -> error loc "unexpected f-string part"

and list_display (e : U.expr) =
  match e.desc with
  | U.List _ -> true
  | U.IfExp (_, a, b) -> list_display a && list_display b
  | _ -> false

and check_binop_expr fs ?expected loc (a : U.expr) op (b : U.expr) =
  if op = A.Add && not (dynamic_now ()) && (list_display a || list_display b) then begin
    (* xs + [x]: the display is a list of xs's type (its items, or none, as that type's), as mypy
       types it from the context; of two displays, a list of the type expected *)
    let list_of (x : expr) = match x.ty with TList _ -> Some x.ty | _ -> None in
    let expected = match expected with Some (TList _) -> expected | _ -> None in
    let x, y =
      if list_display a && list_display b then (let y = check_expr fs ?expected b in (check_expr fs ?expected a, y))
      else if list_display b then (let x = check_expr fs a in (x, check_expr fs ?expected:(list_of x) b))
      else (let y = check_expr fs b in (check_expr fs ?expected:(list_of y) a, y)) in
    check_binop fs loc op (as_bound x) (as_bound y)
  end
  else
  (* each operand checked once (checking makes closures, and a chain of | would take
     exponential time), then the operator chosen by their types; the right one first, as
     before (the order a closure lists its captures in) *)
  (* ([0] * n where a list[int] is expected: dynamic code's display is else one of Anys; [None] * n where a list[T | None] is) *)
  let held e = match expected with Some (TList t) when op = A.Mult && t <> TAny && list_display e && (dynamic_now () || takes_none t) -> expected | _ -> None in
  let y = check_expr fs ?expected:(held b) b in
  let x = check_expr fs ?expected:(held a) a in
  let y = beside_any fs x b y in
  let x = beside_any fs y a x in
  let flag = match (x.ty, y.ty) with TEnum en, _ | _, TEnum en -> is_flag en | _ -> false in
  match op with
  | A.BitOr | A.BitAnd | A.BitXor when flag -> flag_binop loc op x y
  | _ -> check_binop fs loc op (enum_as_value (as_bound x)) (enum_as_value (as_bound y))

and beside_any fs (other : expr) (e : U.expr) (x : expr) =
  match e.desc with
  | (U.List _ | U.Tuple _ | U.Set _ | U.Dict _ | U.Comp ((`List | `Set | `Dict), _, _)) when mixed_now () && other.ty = TAny && x.ty <> TAny -> as_bound (check_any fs e)
  | _ -> x

and check_unary fs loc op (a : U.expr) =
  match op with
  | A.USub | A.UAdd | A.Invert when Dunders.find (check_expr fs a).ty (Option.get (Dunders.unop op)) <> None ->
    let x = check_expr fs a in
    dunder_of fs loc x (match x.ty with TClass c -> c | _ -> assert false) (Option.get (Dunders.unop op)) [] ~order:[ 0 ]
  | A.USub -> (
    let a = enum_as_value (as_bound (settle (Raises "bad operand type for unary -: 'NoneType'") (check_any fs a))) in
    if of_dynamic_class a then for_dynamic (fun () -> dyn "neg" TAny loc [ a ]) else
    if dyn_any [ a ] || dyn_object a then dyn "neg" TAny loc [ a ] else
    match a.ty with
    | _ when fixed_int_of a <> None -> mk (Neg (unwiden a)) (unwiden a).ty loc   (* wraps *)
    | TInt ->
      let e = mk (Neg a) TInt loc in
      warn_wrapped e [ a ];   (* -(-2**63) wraps *)
      e
    | TFloat -> mk (Neg a) a.ty loc
    | TBool -> mk (Neg (bool_int a)) TInt loc   (* -True is the int -1 *)
    | TVar n when (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) ->
      mk (Neg a) a.ty loc   (* a constrained type parameter of int and float *)
    | _ -> error loc "unary - on %s is not supported" (ty_name a.ty))
  | A.UAdd ->
    let a = enum_as_value (as_bound (settle (Raises "bad operand type for unary +: 'NoneType'") (check_any fs a))) in
    if dyn_any [ a ] || dyn_object a then dyn "pos" TAny loc [ a ] else
    if fixed_int_of a <> None then unwiden a   (* +x keeps the type *)
    else if a.ty = TFloat then a
    else if a.ty = TInt || a.ty = TBool then int_of loc a   (* +True is the int 1 *)
    else error loc "unary + on %s is not supported" (ty_name a.ty)
  | A.Not -> mk (Not (check_cond fs a)) TBool loc
  | A.Invert -> (
    let x = settle (Raises "bad operand type for unary ~: 'NoneType'") (check_expr fs a) in
    match x.ty with
    | TEnum en when is_flag en -> flag_invert loc x
    | _ when dyn_any [ x ] -> dyn "invert" TAny loc [ x ]
    | _ ->
    let a = enum_as_value (as_bound x) in
    match a.ty with
    | _ when fixed_int_of a <> None ->
      (* ~x of a fixed width: its bits inverted, the same type (~u64(0) is 2**64 - 1) *)
      let a = unwiden a in
      mk (Arith (A.BitXor, a, call_builtin (WrapFixed (Option.get (fixed_int_of a))) a.ty loc [ mk (Int (-1L)) TInt loc ])) a.ty loc
    | TInt -> mk (Arith (A.BitXor, a, mk (Int (-1L)) TInt loc)) TInt loc   (* ~a is a ^ -1 *)
    | TBool ->
      (* ~True is the int -2, as in CPython, which also warns at run time *)
      Syntax.Diag.warn Syntax.Diag.Diff loc ~hint:"write `not x` for the negation, or ~int(x) for the int's bits"
        "~ on a bool gives the int's inverted bits (-2 or -1) as in CPython, where CPython 3.14 also prints a DeprecationWarning (~ on a bool is removed in 3.16); compiled code prints none";
      mk (Arith (A.BitXor, bool_int a, mk (Int (-1L)) TInt loc)) TInt loc
    | t -> error loc "~ on %s is not supported" (ty_name t))

and operand_value fs ?expected loc op (a : U.expr) (x : expr) (b : U.expr) =
  let choice (a : U.expr) =
    let may_be_none = match x.ty with TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false in
    let test = if may_be_none then a_and [ a_cmp a A.IsNot (U.mk (U.Constant A.None_) a.loc) a.loc; a ] a.loc else a in
    let a, b = if op = A.Or then (a, b) else (b, a) in
    check_ifexp fs ?expected loc test a b in
  (* what nothing else may assign between the reads: a constant, or a local no other function and
     no thread has *)
  let rec settled (y : expr) = match y.e with
    | Local v -> own_local fs v
    | Field _ -> false
    | Widen z | UnionGet (z, _) | NotNone (z, _) | NarrowedAs (z, _, None, _) -> settled z
    | _ -> plain_read y in
  if settled x then choice a
  else begin
    let v, held = hold_hidden fs loc "operand" a.loc x in
    let value = choice (a_name v.vname a.loc) in
    let r, set = hold_hidden fs loc "chosen" loc value in
    mk (Comp ([ held; set ], r)) value.ty loc
  end

and check_ifexp fs ?expected loc (t : U.expr) (b : U.expr) (o : U.expr) =
  let t = check_cond fs t in
  (* each branch sees what the condition narrows, as an if statement's do:
     `x.n if x is not None else 0` *)
  let then_n, else_n = narrowings fs t in
  let saved = fs.narrowed in
  let branch narrowed ?expected x = fs.narrowed <- narrowed @ saved; drop_rebound fs [ x ]; check_expr fs ?expected x in
  (* `[n] if n else []`: an empty literal takes the other branch's type, as mypy gives it *)
  let empty (x : U.expr) = match x.desc with
    | U.List [] | U.Dict ([], []) -> true
    | U.Call ({ desc = U.Name (("set" | "dict"), _); _ }, [], []) -> true
    | _ -> false in
  let b, o =
    match expected with
    | None when empty b && not (empty o) ->
      let o = branch else_n o in
      (branch then_n ~expected:o.ty b, o)
    | None when empty o && not (empty b) ->
      let b = branch then_n b in
      (b, branch else_n ~expected:b.ty o)
    | _ ->
      let b = branch then_n ?expected b in
      (b, branch else_n ?expected o) in
  restore fs saved;
  (match expected with
  | _ when (match expected with Some (TAny | TUnion _ | TOptional _) -> false | _ -> true) && maybe_joined b o <> None ->
    (* `m.group(1) if m else ""`: a `T | Any` (Hir.TMaybe) as one of the branches is *)
    let j = Option.get (maybe_joined b o) in
    mk (IfExp (t, expect_ty b.loc ~target:j b, expect_ty o.loc ~target:j o)) j loc
  | Some TAny when not (equal_ty b.ty o.ty) ->
    (* `x if c else None` where an Any is expected: each branch boxed *)
    mk (IfExp (t, to_any b.loc b, to_any o.loc o)) TAny loc
  | Some (TUnion _ as u) when not (equal_ty b.ty o.ty) ->
    (* `x - 1 if x > 0 else None` where an int | None is expected: each branch as a member *)
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | Some (TClass _ | TOptional _ as e) when not (equal_ty b.ty o.ty) && assignable ~target:e b.ty && assignable ~target:e o.ty ->
    (* `Sub() if c else Base()` where a Base is expected: both as the class expected *)
    mk (IfExp (t, expect_ty b.loc ~target:e b, expect_ty o.loc ~target:e o)) e loc
  | Some (TClass p as e) when is_protocol p && not (equal_ty b.ty o.ty) ->
    (* `A() if c else B()` where a Protocol is expected: each a value of it *)
    mk (IfExp (t, expect_ty b.loc ~target:e b, expect_ty o.loc ~target:e o)) e loc
  | _ when fixed_int_of b <> None || fixed_int_of o <> None ->
    (* `u8(250) if c else u8(1)` is a u8, as CPython keeps either object; a fixed-width branch
       beside another type would be read as an int where CPython keeps the object *)
    let b' = unwiden b and o' = unwiden o in
    if not (equal_ty b'.ty o'.ty) then begin
      let a_ t = let n = ty_name t in (if String.length n > 0 && String.contains "aeio" n.[0] then "an " else "a ") ^ n in
      error loc "the branches are %s and %s: CPython keeps either object, so convert one (%s)"
        (a_ b'.ty) (a_ o'.ty)
        (match fixed_int_of b, fixed_int_of o with
         | Some k, _ when o'.ty = TInt -> Printf.sprintf "%s(x) of the other, or int(x) of this one" (fixed_name k)
         | _, Some k when b'.ty = TInt -> Printf.sprintf "%s(x) of the other, or int(x) of this one" (fixed_name k)
         | _ -> "int(x), or the type of one of them")
    end;
    mk (IfExp (t, b', o')) b'.ty loc
  | _ when not (dynamic_now ()) && ((b.ty = TFloat && o.ty = TInt) || (b.ty = TInt && o.ty = TFloat)) ->
    (* `1.5 if c else 2`: a float, as mypy joins them; the int converted (SPEC.md 8.1 item 14) *)
    mk (IfExp (t, expect_ty b.loc ~target:TFloat b, expect_ty o.loc ~target:TFloat o)) TFloat loc
  | _ when (b.ty = TNone) <> (o.ty = TNone) && not (is_reference b.ty || is_reference o.ty)
           && (match (if b.ty = TNone then o.ty else b.ty) with TUnion _ | TOptional _ | TAny -> false | _ -> true) ->
    (* `"b" if c else None`: a str | None, as mypy infers it; each branch as a member *)
    let u = Types.union_ty loc [ (b.loc, b.ty); (o.loc, o.ty) ] in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | _ when b.ty <> TNone && o.ty <> TNone && not (equal_ty b.ty o.ty) && (member_of_union ~target:b.ty o.ty || member_of_union ~target:o.ty b.ty) ->
    (* `x if c else "none"` with x a str | None: a str | None, as mypy joins them *)
    let u = if member_of_union ~target:b.ty o.ty then b.ty else o.ty in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | _ when (b.ty = TNone) <> (o.ty = TNone) && (match (if b.ty = TNone then o.ty else b.ty) with TUnion _ | TOptional _ -> true | _ -> false) ->
    (* `None if c else x` of an x that may be None already, or of a union *)
    let u = match (if b.ty = TNone then o.ty else b.ty) with
      | TUnion ts when not (List.mem TNone ts) -> Types.union_ty loc (List.map (fun t -> (loc, t)) (ts @ [ TNone ]))
      | t -> t in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | _ when dynamic_now () && not (equal_ty b.ty o.ty) && dyn_boxable [ b; o ] ->
    (* dynamic code: `x if c else 0` with branches of different types is an Any *)
    mk (IfExp (t, to_any b.loc b, to_any o.loc o)) TAny loc
  | _ when not (equal_ty b.ty o.ty) && (match protocol_of b.ty, protocol_of o.ty with Some p, Some q -> p == q | _ -> false) ->
    (* two parameters of one Protocol, each an object of a class of its own: a value of the Protocol *)
    let p = TClass (Option.get (protocol_of b.ty)) in
    mk (IfExp (t, expect_ty b.loc ~target:p b, expect_ty o.loc ~target:p o)) p loc
  | _ ->
    let ty =
      if equal_ty b.ty o.ty then b.ty
      else if b.ty = TNone && is_reference o.ty then TOptional o.ty
      else if o.ty = TNone && is_reference b.ty then TOptional b.ty
      (* `x if c else y` with x: T and y: T | None: a T | None, as mypy joins them *)
      else if (match o.ty with TOptional t -> equal_ty t b.ty | _ -> false) then o.ty
      else if (match b.ty with TOptional t -> equal_ty t o.ty | _ -> false) then b.ty
      else error loc "the branches have different types: %s and %s" (ty_name b.ty) (ty_name o.ty)
    in
    mk (IfExp (t, b, o)) ty loc)

and check_compare fs loc (a : U.expr) ops cs =
  let x = try check_compare_ fs loc a ops cs with Flag_in x -> x in
  match x.e with
  | Compare ((A.Eq | A.NotEq | A.Is | A.IsNot) as op, { e = EnumMember (en, k); _ }, { e = EnumMember (en', k'); _ }) when en == en' ->
    (* two members of one Enum (Color.RED == Color.RED): a constant, where the C++ comparison of
       two enumerators is a tautology the C++ compiler warns of (-Wtautological-compare) *)
    mk (Bool ((k = k') = (op = A.Eq || op = A.Is))) TBool loc
  | Compare ((A.Eq | A.NotEq | A.Is | A.IsNot) as op, a, b)
    when (match a.ty with
        | TEnum _ -> true
        (* an object compared by identity (no __eq__ of its own, a dataclass(eq=False)) *)
        | TClass c -> find_method c "__eq__" = None && not (has_gen_eq c)
        | _ -> false) && same_place a b ->
    (* c == c, self.c == self.c of an Enum value or an object compared by identity: the same (a
       C++ self-comparison, -Wtautological-compare); reading a local or a field runs no code *)
    mk (Bool (op = A.Eq || op = A.Is)) TBool loc
  | _ -> x

and check_compare_ fs loc (a : U.expr) ops cs =
  match (ops, cs) with
  | [ ((A.Is | A.IsNot) as op) ], [ { desc = U.Constant A.None_; _ } ] ->
    let x = check_expr fs a in
    (* a value narrowed already (`a.next = b`, then `if a.next is not None`) is tested as itself,
       as mypy does *)
    let x = match x.e with
      | NotNone (({ e = Field _ | Local _; _ } as y), _) | UnionGet (({ e = Field _ | Local _; _ } as y), _) -> y
      | Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y   (* an Any narrowed already: the box *)
      | NarrowedAs (({ e = Field _ | Local _; _ } as y), _, None, _) -> y
      | Local ({ vty = TMaybe t; _ }) -> { x with ty = or_none t }
      | Local v when (match v.vty with TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false) ->
        { x with ty = v.vty }
      (* (x := e) of an e narrowed already (`(node := node.next) is not None` after such a test of
         node.next): x itself *)
      | Comp (({ s = Assign (_, given); _ } :: _) as b, _)
        when (let none = function TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false in
              (match walrus_var x with Some v -> none v.vty | None -> false)
              && (match given.e with NotNone _ | UnionGet _ | NarrowedAs _ -> true | Local v -> none v.vty | _ -> false)) ->
        let v = Option.get (walrus_var x) in
        { x with e = Comp (b, v); ty = v.vty }
      | _ -> x in
    (match x.ty with
     | TOptional _ | TNone | TAny -> ()
     | TUnion ts when List.mem TNone ts -> ()
     (* an inference run types a call by the instance's own result (`b = to_base(Sub())` is a
        Sub) where the written signature joins every call's (Sub | None, with to_base(None)):
        the final check, on the written hints, says whether it is never None *)
     | _ when !Implicit.active -> ()
     | _ when dynamic_now () -> ()
     | _ -> error loc "this value is never None");
    mk (IsNone ((match x.ty with TUnion ts when dynamic_now () && not (List.mem TNone ts) -> to_any loc x | TOptional _ | TNone | TAny | TUnion _ -> x | _ when dynamic_now () -> to_any loc x | _ -> x), op = A.Is)) TBool loc
  | [ ((A.In | A.NotIn) as op) ], [ c ] -> check_in fs loc op a c
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ c ] when is_type_operand fs a || is_type_operand fs c ->
    (* type(x) is C: descriptors compared (a class has no metaclass: == is `is`) *)
    let x = type_value fs a and y = type_value fs c in
    if x.ty = TAny || y.ty = TAny then
      (* dynamic code: a type object as an Any, compared as CPython compares them *)
      dyn (dyn_cmpop op) TBool loc [ to_any x.loc x; to_any y.loc y ]
    else
    (* each instance of a generic class is a class of its own when compiled (a C++ class
       template's instance, or a constrained class's combination): CPython has one class (
       owner; SPEC.md 8.1) *)
    let generic = function
      | TType (TClass k | TOptional (TClass k)) -> if (generic_of k).tparams <> [] then Some (generic_of k) else None
      | _ -> None in
    (match (generic x.ty, generic y.ty) with
     | Some k, _ | None, Some k ->
       Syntax.Diag.warn Syntax.Diag.May_diff loc
         ~hint:"compare type(x).__name__, the same for every instance, where only the class matters"
         "type() of an object of the generic class %s is the class of its type arguments (%s[int] and %s[float] are two classes when compiled), so objects made with different type arguments do not have the same type() as they do in CPython"
         k.cname k.cname k.cname
     | None, None -> ());
    mk (Compare ((match op with A.Is | A.Eq -> A.Eq | _ -> A.NotEq), x, y)) TBool loc
  | _ -> check_chain fs loc a ops cs

and check_in fs loc op (a : U.expr) (c : U.expr) =
  match c.desc with
  | U.Tuple (_ :: _ as elts) when (not (dynamic_now ()) || (match a.desc with U.Name _ | U.Attribute _ -> true | _ -> false)) && not (List.exists (same_before_equal fs) elts) ->
    in_tuple fs loc op a elts
  | _ when (match a.desc with U.Constant (A.Str _) -> true | _ -> false)
           && (match (check_expr fs c).ty with TClass k -> is_typeddict k | _ -> false) ->
    (* "k" in d of a TypedDict: always true for a required key *)
    let d = check_expr fs c in
    let k = match d.ty with TClass k -> k | _ -> assert false in
    let f, i = td_key k a in
    let has =
      if td_required k f.fname then begin
        td_simple d "`in`";
        mk (Bool true) TBool loc
      end
      else call_rt (td_fact ~level:Pure "snakehead::has_key") TBool loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    if op = A.NotIn then mk (Not has) TBool loc else has
  | _ ->
  let x = check_expr fs a in
  let c' = enum_class_value fs (settle (Raises "argument of type 'NoneType' is not a container or iterable") (check_expr fs c)) in
  let c' = beside_any fs x c c' in
  let holds_none = match c'.ty with
    | TDict (t, _) | TDictView (VKeys, t, _) | TDictView (VValues, _, t) | TSet t | TFrozenSet t | TList t | TTupleOf t | TTuple (t :: _) -> takes_none t
    | TDictView _ -> false
    | _ -> true in
  if maybe_none x && c'.ty = TStr then
    raise (Flag_in (check_in_ fs loc op a c (settle (Raises "'in <string>' requires string as left operand, not NoneType") x) c'));
  if maybe_none x && not holds_none then begin
    (* None is in no container of Ts: `x is not None and x in c` *)
    let none is l = a_cmp l (if is then A.Is else A.IsNot) (U.mk (U.Constant A.None_) loc) loc in
    let test (l : U.expr) =
      let has = U.mk (U.Compare (l, [ op ], [ c ])) loc in
      check_expr fs (U.mk (if op = A.NotIn then U.BoolOp (A.Or, [ none true l; has ]) else U.BoolOp (A.And, [ none false l; has ])) loc) in
    raise (Flag_in (match a.desc with
        | U.Name (n, _) when lookup_local fs n <> None -> test a
        | _ ->
          let v = new_var (Hidden.part "member" a.loc) x.ty in
          Hashtbl.replace fs.vars v.vname v;
          let first = mk_stmt (Assign (v, x)) a.loc in
          let has = test (U.mk (U.Name (v.vname, Made)) a.loc) in
          let r = new_var (Hidden.part "member_result" a.loc) TBool in
          mk (Comp ([ first; mk_stmt (Assign (r, has)) loc ], r)) TBool loc))
  end;
  check_in_ fs loc op a c x c'

and in_tuple fs loc op (a : U.expr) (elts : U.expr list) =
  let rec path (e : U.expr) = match e.desc with U.Name _ -> true | U.Attribute (b, _) -> path b | _ -> false in
  if not (path (walrus_name a)) then error a.loc "`in` on a tuple is supported with a name or a field (x in (1, 2)) yet";
  List.iter (fun (x : U.expr) ->
      match x.desc with
      | U.Constant (A.Int _ | A.Str _ | A.Bytes _ | A.Bool _) | U.UnaryOp (A.USub, { desc = U.Constant (A.Int _); _ }) | U.Attribute ({ desc = U.Name _; _ }, _) -> ()
      | _ -> error x.loc "`in` on a tuple is supported with constants (x in (1, 2), x in (Color.RED,)) yet") elts;
  let cmp = if op = A.In then A.Eq else A.NotEq in
  let tests = List.mapi (fun i (x : U.expr) -> U.mk (U.Compare ((if i = 0 then a else walrus_name a), [ cmp ], [ x ])) x.loc) elts in
  check_expr fs (U.mk (U.BoolOp ((if op = A.In then A.Or else A.And), tests)) loc)

and same_before_equal fs (e : U.expr) =
  let rec may t = match t with
    | TFloat | TFixed F32 | TAny -> true
    | TOptional t | TMaybe t -> may t
    | TUnion ts -> List.exists may ts
    | t -> own_eq t in
  match e.desc with
  | U.Attribute _ -> may (check_expr fs e).ty
  | U.Constant _ | U.UnaryOp (_, { desc = U.Constant _; _ }) -> false
  | _ -> dynamic_now ()

and check_chain fs loc (a : U.expr) ops (cs : U.expr list) =
  let one s = [ mk_stmt s loc ] in
  List.iter (fun op -> match op with
      | A.In | A.NotIn -> error loc "`in` in a comparison chain is not supported yet"
      | _ -> ()) ops;
  let first = as_bound (check_any fs a) in
  (* d == {"k": v} of a TypedDict d: the literal is one too *)
  let expected = match first.ty with TClass c when is_typeddict c -> Some first.ty | _ -> None in
  (* xs == [b] of a list[A] xs: the display is a list[A] too, as mypy types it from the context;
     so is a tuple's, t == ("a", None) *)
  let list_expected = match first.ty with TList (TClass _ | TUnion _ | TTuple _) | TTuple _ when not (dynamic_now ()) -> Some first.ty | _ -> None in
  let xs = first :: List.map (fun (x : U.expr) ->
      match (x.desc, expected, list_expected) with
      | U.Dict _, Some _, _ -> as_bound (check_expr fs ?expected x)
      | U.List _, _, Some (TList _) | U.Tuple _, _, Some (TTuple _) -> as_bound (check_expr fs ?expected:list_expected x)
      | _ -> as_bound (check_any fs x)) cs in
  if List.length ops > 1 && List.exists may_be_none xs && List.for_all (is_quiet fs) (List.tl (List.rev cs)) then
    (* a < b < c of dynamic code's that may be None, b read twice: a < b and b < c *)
    let pairs = List.mapi (fun i (op, c) -> U.mk (U.Compare ((if i = 0 then a else List.nth cs (i - 1)), [ op ], [ c ])) loc) (List.combine ops cs) in
    check_expr fs (U.mk (U.BoolOp (A.And, pairs)) loc)
  else
  let xs = none_ordered ops xs in
  let text = match ops with [ A.Lt ] -> Some "<" | [ A.LtE ] -> Some "<=" | [ A.Gt ] -> Some ">" | [ A.GtE ] -> Some ">=" | _ -> None in
  (match text, xs with
   | Some s, [ a; b ] ->
     let text = Printf.sprintf "'%s' not supported between instances of '%s' and '%s'" s in
     none_checked fs loc ~texts:(fun wa wb -> (text "NoneType" wb, text wa "NoneType", text "NoneType" "NoneType")) a b
   | _ -> fun k -> match xs with a :: b :: _ -> k a b | _ -> assert false) @@ fun a b ->
  let xs = a :: b :: List.tl (List.tl xs) in
  (* a tuple[T, ...] compared with a fixed tuple of Ts: both tuple[T, ...]s, as mypy compares them *)
  let xs = match (ops, xs) with
    | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) ], [ ({ ty = TTupleOf _; _ } as x); ({ ty = TTuple _; _ } as y) ] ->
      [ x; tuple_of_operand loc x.ty y ]
    | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) ], [ ({ ty = TTuple _; _ } as x); ({ ty = TTupleOf _; _ } as y) ] ->
      [ tuple_of_operand loc y.ty x; y ]
    | _ -> xs in
  (* `p = P()`, then p == None: the optional asked *)
  let xs = match (ops, xs) with
    | [ (A.Eq | A.NotEq) ], [ x; y ] when y.ty = TNone && assigned_read fs x <> None -> [ whole x; y ]
    | [ (A.Eq | A.NotEq) ], [ x; y ] when x.ty = TNone && assigned_read fs y <> None -> [ x; whole y ]
    | _ -> xs in
  compare_checked fs loc ops xs

and check_cond fs (e : U.expr) : expr = Crossing.ask fs (Cond e) (fun () -> check_cond_ fs e)

and told fs (e : U.expr) (x : expr) : expr =
  let rec place (a : U.expr) = match a.desc with U.Name _ -> true | U.Attribute (o, _) -> place o | _ -> false in
  if Hashtbl.length Decl.type_is = 0 || x.ty <> TBool then x else
  (* (a marked module is told where its program compiles as typed code alone: Types.as_typed) *)
  let dynamic () = dynamic_now () || (Hashtbl.mem marked_mods !cur_mod && not (as_typed ())) in
  match e.desc, x.e with
  | U.Call (callee, a :: rest, kws), Call ((Func _ | Method _) as f, _, _) when place a ->
    let key, name, of_object = match f with
      | Func f -> ((f.fmod, f.name, f.floc_), f.name, true)
      | Method m ->
        let class_named = match callee.desc with
          | U.Attribute ({ desc = U.Name (n, _); _ }, _) -> lookup_local fs n = None && (match global_of fs n with Some (GClass _) -> true | _ -> false)
          | _ -> false in
        ((m.mcls.cmod, m.mname, m.mloc), m.mcls.cname ^ "." ^ m.mname, is_static_method m || is_class_method m || not class_named)
      | _ -> assert false in
    (match Hashtbl.find_opt Decl.type_is key with
     | Some (ts, bare) when of_object && (bare || not (dynamic ())) && builtin_name fs "isinstance"
                             && lookup_local fs "TypeError" = None && (match global_of fs "TypeError" with Some (GClass c) -> c == Exceptions.find "TypeError" | _ -> false) ->
       let v = check_expr fs a in
       (match type_is_tests fs e.loc (whole v).ty ts with
        | [] -> x
        | names ->
          let test = check_expr fs (U.mk (U.Call (a_name "isinstance" e.loc, [ a; (match names with [ n ] -> n | ns -> U.mk (U.Tuple ns) e.loc) ], [])) e.loc) in
          let tested () = Narrow.told_of := whole v :: !Narrow.told_of in
          if (match narrowings_of fs test with [], [] -> true | _ -> false) then x
          else if bare && rest = [] && kws = [] then (tested (); test)
          else if dynamic () then x
          else begin
            tested ();
            let loc = e.loc in
            let hidden n (value : expr) =
              let v = new_var (Hidden.part n loc) TBool in
              Hashtbl.replace fs.vars v.vname v;
              (mk (Local v) TBool loc, mk_stmt (Assign (v, value)) loc, v) in
            let said, call, _ = hidden "said" x and is, asked, answer = hidden "is" test in
            let t = match ts with [ t ] -> t | ts -> TUnion ts in
            let wrong text =
              mk_stmt (Raise (Some (check_expr fs (U.mk (U.Call (a_name "TypeError" loc, [ U.mk (U.Constant (A.Str (Printf.sprintf text name (ty_name t)))) loc ], [])) loc)), None)) loc in
            let c = mk (Comp ([ call; asked;
                                mk_stmt (If (mk (And [ said; mk (Not is) TBool loc ]) TBool loc, [ wrong "%s() gave True for a value that is not of its TypeIs[%s]" ], [])) loc;
                                mk_stmt (If (mk (And [ is; mk (Not said) TBool loc ]) TBool loc, [ wrong "%s() gave False for a value of its TypeIs[%s]" ], [])) loc ],
                              answer)) TBool loc in
            Narrow.told_by := (c, test) :: !Narrow.told_by;
            c
          end)
     | _ -> x)
  | _ -> x

and type_is_tests fs loc ty ts =
  let name n = Some (a_name n loc) in
  let of_class n global =
    if lookup_local fs n = None && (match global_of fs n, global with Some (GClass c), GClass d -> c == d | Some (GEnum a), GEnum b -> a == b | _ -> false) then name n
    else begin
      let n = Hidden.part ("is_" ^ n) loc in
      Hashtbl.replace fs.menv.globals n global;
      name n
    end in
  let test t = match t with
    | TInt -> name "int" | TFloat -> name "float" | TBool -> name "bool" | TStr -> name "str" | TBytes -> name "bytes"
    | TByteArray -> name "bytearray" | TList _ -> name "list" | TDict _ -> name "dict"
    | TNone -> Some (U.mk (U.Constant A.None_) loc)
    | TClass c -> of_class c.cname (GClass c)
    | TEnum en -> of_class en.ename (GEnum en)
    | _ -> None in
  let related (c : cls) (d : cls) = subclass (generic_of c) (generic_of d) || subclass (generic_of d) (generic_of c) in
  let plain (c : cls) = not (is_protocol c || is_typeddict c || c.value) in
  let may_be t m = match t, m with
    | TList _, TList _ | TDict _, TDict _ -> true
    | TClass c, TClass d -> related c d
    | _ -> equal_ty t m in
  let built_in = function TClass _ | TEnum _ | TNone -> false | _ -> true in
  let possible = match ty with
    | TAny -> if List.exists (function TEnum _ -> true | TClass _ as t -> unboxable t <> None | _ -> false) ts then [] else ts
    | TUnion ms ->
      (* (an Enum's member may be an int, a Literal is a str: isinstance() asks the union which member it has) *)
      if List.for_all (function
          | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ -> true
          | TClass c -> (plain c || c.value) && not (c.cbuiltin && List.exists built_in ts)
          | TEnum _ -> not (List.exists built_in ts)
          | _ -> false) ms
      then List.filter (fun t -> List.exists (may_be t) ms) ts else []
    | TClass c when plain c -> List.filter (function TClass d -> related c d | _ -> false) ts
    | TOptional (TClass c) when plain c -> List.filter (function TClass d -> related c d | TNone -> true | _ -> false) ts
    | _ -> [] in
  let names = List.map (fun t -> if built_in t && not (match test t with Some { U.desc = U.Name (n, _); _ } -> builtin_name fs n | _ -> false) then None else test t) possible in
  if List.exists Option.is_none names then [] else List.filter_map Fun.id names

and check_cond_ fs (e : U.expr) : expr =
  match e.desc with
  | U.BoolOp (A.And, vs) ->
    (* a later operand sees what the earlier ones narrow: isinstance(x, int) and x > 0 *)
    let saved = fs.narrowed in
    let vs = List.map (fun v -> drop_rebound fs [ v ]; let c = check_cond fs v in fs.narrowed <- fst (narrowings fs c) @ fs.narrowed; c) vs in
    restore fs saved;
    mk (And vs) TBool e.loc
  | U.BoolOp (_, vs) ->
    (* a later operand runs where the earlier ones were false: x is None or x.n > 0 *)
    let saved = fs.narrowed in
    let vs = List.map (fun v -> drop_rebound fs [ v ]; let c = check_cond fs v in fs.narrowed <- snd (narrowings fs c) @ fs.narrowed; c) vs in
    restore fs saved;
    mk (Or vs) TBool e.loc
  | U.UnaryOp (A.Not, a) -> mk (Not (check_cond fs a)) TBool e.loc
  | _ -> (
    let x = told fs e (as_bound (check_any fs e)) in
    (* an optional known to hold an object now (`p = P(1)`, then `if p:`), of a class without a truth
       of its own: tested as the optional it is *)
    let x = match x.ty with
      | TClass c when Dunders.truth x.ty = None && not (Cdata_check.is_cdata (TClass c)) -> (
        match whole x with { ty = TOptional _; _ } as y -> y | _ -> x)
      | _ -> x in
    (* the test's code runs before what it guards (Narrow.code_ran) *)
    count_expr x;
    if not (silent x && (basic_ty x.ty || container x.ty)) then incr loud;   (* its own truth too *)
    Dunders.check_truth e.loc x.ty;
    match x.ty with
    | TClass c when Dunders.truth x.ty <> None -> dunder_truth fs e.loc x c
    | (TUnion [ t; TNone ] | TOptional (TClass _ as t))
      when (match x.ty, t with
          | TUnion _, (TBool | TInt | TFloat | TStr | TBytes | TByteArray | TList _ | TDict _ | TSet _ | TFrozenSet _) -> true
          | TUnion _, TEnum en -> is_flag en
          | _ -> Dunders.truth t <> None) ->
      (* `if d:` of a T | None: not None, and then the object's own truth *)
      (* `if x := f():`: f() once, then x *)
      let name = match e.desc with U.NamedExpr (t, _) -> t | _ -> e in
      let both e name = check_cond fs (U.mk (U.BoolOp (A.And, [ a_cmp e A.IsNot (U.mk (U.Constant A.None_) e.loc) e.loc; name ])) e.loc) in
      let narrows =
        (name != e || W.walrus_in e = [])
        && begin
          let saved = fs.narrowed in
          let is_some = check_cond fs (a_cmp e A.IsNot (U.mk (U.Constant A.None_) e.loc) e.loc) in
          fs.narrowed <- fst (narrowings fs is_some) @ saved;
          let again = check_expr fs name in
          restore fs saved;
          match again.ty with TOptional _ | TUnion _ -> false | _ -> true
        end in
      if narrows then both e name
      else begin
        (* what no test narrows (a global a function assigns, a property, a call): read once, into
           a local *)
        let v = new_var (Hidden.tested e.loc) x.ty in
        Hashtbl.replace fs.vars v.vname v;
        let first = mk_stmt (Assign (v, x)) e.loc in
        let c = let n = a_name v.vname e.loc in both n n in
        let r = new_var (Hidden.test_answer e.loc) TBool in
        Hashtbl.replace fs.vars r.vname r;
        mk (Comp ([ first; mk_stmt (Assign (r, c)) e.loc ], r)) TBool e.loc
      end
    | TBool -> x
    | TEnum en when is_flag en ->
      (* a Flag value is false when no bit is set *)
      mk (Compare (A.NotEq, call_builtin EnumValue TInt e.loc [ x ], mk (Int 0L) TInt e.loc)) TBool e.loc
    | TInt when fixed_int_of x <> None ->
      (* a fixed-width value: x != 0, which compares a u64 over its whole range *)
      mk (Compare (A.NotEq, x, mk (Int 0L) TInt e.loc)) TBool e.loc
    | TInt | TFloat | TOptional _ | TList _ | TTupleOf _ | TStr | TBytes | TByteArray | TArray _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> mk (Truth x) TBool e.loc
    | TClass _ when Cdata_check.is_cdata x.ty -> Cdata_check.truth e.loc x
    | TUnion _ as t ->
      error e.loc "a union (%s) as a condition is not supported yet: test isinstance() or `is None` first" (ty_name t)
    | TAny when dynamic_now () -> dyn "truth" TBool e.loc [ x ]
    | TAny -> any_use e.loc "using it as a condition (or test `x is not None`)"
    | _ when dyn_boxable [ x ] -> dyn "truth" TBool e.loc [ x ]
    | t -> error e.loc "a %s as a condition is not supported yet" (ty_name t))

and check_walrus fs loc n (value : U.expr) =
  if List.mem n fs.unbound then
    error loc "Assignment to variable \"%s\" outside except: block (the except clause deleted it at its end, as CPython does; use another name in the clause)" n;
  let expected = Option.map (fun (v : var) -> v.vty) (lookup_local fs n) in
  let x = match Hashtbl.find_opt first_met loc with
    | None -> Hashtbl.replace first_met loc fs.narrowed; check_expr fs ?expected value
    | Some narrowed ->
      let now = fs.narrowed in
      fs.narrowed <- narrowed;
      let x = check_expr fs ?expected value in
      fs.narrowed <- now;
      x in
  let x = if lookup_local fs n = None then unwiden x else x in
  let hold v pre ty result =
    let last = List.nth pre (List.length pre - 1) in
    Hashtbl.replace walrus_ends last.id (last, v);
    rebound := v.vid :: !rebound;
    mk (Comp (pre, result)) ty loc in
  (* where a closure made before it reads x (forward_ref): x is bound now *)
  let flag = match lookup_local fs n with
    | Some { vforward = Some f; _ } when f <> "" -> Hashtbl.find_opt fs.vars f
    | _ -> None in
  let bind x =
    let v, x = assign_var fs loc n x in
    (* (the statement's operands are not checked in the order they run: nothing is told of x) *)
    fs.narrowed <- drop_var v.vid fs.narrowed;
    (v, x) in
  match lookup_local fs n with
  | known when (match known with Some v -> x.ty <> TNone && (flag <> None || not (equal_ty x.ty v.vty)) | None -> false)
               || (is_overtaken loc n && (known <> None || x.ty <> TNone)) ->
    let x = match known with Some v when x.ty = TNone -> expect_ty loc ~target:v.vty x | _ -> x in
    let t = new_var (Hidden.walrus loc) x.ty in
    Hashtbl.replace fs.vars t.vname t;
    let first = mk_stmt (Assign (t, x)) loc in
    let set = match flag with Some f -> [ mk_stmt (Assign (f, mk (Bool true) TBool loc)) loc ] | None -> [] in
    let v, x = bind (mk (Local t) t.vty loc) in
    hold v ((first :: set) @ [ mk_stmt (Assign (v, x)) loc ]) t.vty t
  | _ ->
    let v, x = bind x in
    hold v [ mk_stmt (Assign (v, x)) loc ] v.vty v

and check_name fs loc n =
  match lookup_local fs n with
  | Some v when Hashtbl.length Anys.lost_vars > 0 && Hashtbl.mem Anys.lost_vars v.vid -> error loc "%s" Anys.cascade
  | None when Anys.lost ("global:" ^ n) -> error loc "%s" Anys.cascade
  | None when bound_in_unit fs loc n -> check_name fs loc n
  | Some v ->
    Option.iter (plain_params loc n) (local_func fs v);
    let x = local_expr fs v loc in
    let in_closure = (match Hashtbl.find_opt fs.vars v.vname with Some w -> w != v | None -> true)
                     && not (List.exists (fun (_, w) -> w == v) fs.scoped) in
    if in_closure && v.vforward = None then clause_name_read fs loc v;
    (* a local assigned only after the closure was made (forward_ref), or an except clause's `as`
       name after the clause (clause_name_read): a closure's read of it is CPython's NameError
       where the assignment has not run yet, or the clause has ended *)
    (match v.vforward with
     | Some flag_name when flag_name <> "" && in_closure -> (
       match lookup_local fs flag_name with
       | Some flag ->
         let global = flag_name = Names.hidden ("clause_global_" ^ v.vname) in
         call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::free_var")) x.ty loc
           ([ x; mk (Local flag) TBool loc; mk (Str v.vname) TStr loc ] @ if global then [ mk (Bool true) TBool loc ] else [])
       | None -> x)
     | _ -> x)
  | None ->
    if Hashtbl.mem fs.local_names n && Hashtbl.mem pending_vars n && List.mem n (W.rebound_globals !W.module_body) then
      (* a function may have assigned it through `global` before this line: CPython reads that *)
      error loc "module variable %s is read here before the top's own assignment of it; a function that assigns it through `global` may have run first, which this check does not follow: not supported (a compile-time difference; assign %s at the top before this line)" n n
    else if Hashtbl.mem fs.local_names n && Hashtbl.mem pending_vars n then
      error loc "module variable %s is used before it is assigned: CPython raises NameError here" n
    else if Hashtbl.mem fs.local_names n && not (List.mem n fs.unbound) then error loc "local variable %s is used before it is assigned" n
    else if Hashtbl.mem fs.local_names n && fs.function_scope then clause_ended loc n
    else if class_name fs n then type_of_object loc (class_receiver fs loc)
    else if n = Hidden.class_object && fctx.binding = Class None then class_receiver fs loc
    else if n = "self" && fs.self_cls <> None && fctx.binding = Instance then begin
      (* (what an inner function reads is the variable, which the method may bind again before the call) *)
      (match fctx.meth with
       | Some m when fs.outer <> None && Hashtbl.mem (Syntax.Ast_walk.assigned_names m.mast.body) "self" ->
         error loc "self read in a function inside a method that assigns self is not supported yet: give the variable another name"
       | _ -> ());
      (* in a closure: captured, by it and by the closures it is in *)
      let rec mark s = match s.outer with Some o -> s.uses_self <- true; mark o | None -> () in
      mark fs;
      mk Self (TClass (self_type_of (Option.get fs.self_cls))) loc
    end
    else begin
      match if hidden_global fs n then None else Hashtbl.find_opt fs.menv.globals n with
      | Some (GConst { kty = TStr; kvalue = { e = Str _; _ } as v; _ }) -> { v with loc }   (* a str constant: its literal *)
      | Some (GConst k) -> mk (Const k) k.kty loc
      | Some (GVar v) when !Decl.in_def_time && v.vglobal = Some !cur_mod && Hashtbl.mem (W.module_var_names ()) n ->
        def_time_var_read loc n
      | Some (GVar v) when dynamic_now () -> mk (Local v) v.vty loc
      | Some (GVar v) -> local_expr fs v loc   (* a module variable, which a test narrows as it does a local that functions share *)
      | Some (GFunc f) when implicit_func f ->
        let call loc tys =
          if List.length tys <> List.length f.fsig.params then
            error loc "%s, whose types are inferred, is used as a function value of %d parameter(s) but has %d: not supported yet (a compile-time difference: mypy accepts it); add hints to %s"
              f.name (List.length tys) (List.length f.fsig.params) f.name;
          template_instance loc ~fkey:(f.fmod ^ "." ^ f.name) ~name:f.name ~menv:(module_menv fs f.fmod) ~mod_name:f.fmod ~self_cls:None
            ~in_init:false ~body:(body_of f.fast)   (*T*)
            ~params:f.fsig.params ~is_gen:(f.generator <> None) tys in
        mk (FuncRef f) (function_value (f.fmod ^ "." ^ f.name) f.name call) loc
      | Some (GFunc f) when gc_function "collect" f -> collected_count loc
      | Some (GFunc f) when dynamic_now () && Stdmods.is_std_module f.fmod && f.fmod <> !cur_mod && called_as_value fs loc n f <> None ->
        let w = Option.get (called_as_value fs loc n f) in
        mk (FuncRef w) (TFunc (List.map (fun p -> p.pty) w.fsig.params, w.fsig.ret)) loc
      | Some (GFunc f) when f.fast.type_params <> [] ->
        error loc "the generic function %s needs a function type here: assign it where one is annotated (f: Callable[[int], int] = %s)" n n
      | Some (GFunc f) when Hashtbl.mem overloads (func_key f) && f.fmod = "math" && List.mem f.name [ "log2"; "log10" ] ->
        (* a lambda calling its float form, as for the others of math *)
        host_value_lambda fs loc [ TFloat ] TFloat (fun args -> U.mk (U.Call (U.mk (U.Name (n, Made)) loc, args, [])) loc)
      | Some (GFunc f) when Hashtbl.mem overloads (func_key f) ->
        error loc "the overloaded function %s as a value is not supported yet: call it" n
      | Some (GFunc f) when f.generator = None && f.extern <> None ->
        (* a host function as a value: a lambda calling it, so that the call checks what any
           call of it checks (its exceptions, its allocations) *)
        plain_params loc n f.fsig.params;
        host_value_lambda fs loc (List.map (fun p -> p.pty) f.fsig.params) f.fsig.ret
          (fun args -> U.mk (U.Call (U.mk (U.Name (n, Made)) loc, args, [])) loc)
      | Some (GFunc f) when Log_calls.is_function f -> Log_calls.no_value loc ("log." ^ f.name)
      | Some (GFunc f) when (f.generator = None || dynamic_now ()) && f.extern = None ->
        if gc_function "disable" f then collections_held loc;
        plain_params loc n f.fsig.params;
        let f = Option.value (memo_part fs f Syntax.Memo.value) ~default:f in
        result_by_values loc f;
        mk (FuncRef f) (TFunc (List.map (fun p -> p.pty) f.fsig.params, f.fsig.ret)) loc   (* a function value *)
      | Some (GClass c) when c.tparams = [] && subclass c Exceptions.base_exc ->
        (* an exception class as a value, a type[BaseException] (suppress(KeyError)): its type
           object, as type(e) gives it *)
        mk (TypeRef (TClass c)) (TType (TClass c)) loc
      | Some (GClass c) when c.tparams = [] && not (is_protocol c) && not (is_typeddict c) ->
        (* a class as a value: its type object (reflection's step 2, SPEC.md 3.6) *)
        mk (TypeRef (TClass c)) (TType (TClass c)) loc
      | Some (GClass _) | Some (GFunc _) -> error loc "%s can only be called here" n
      | Some (GModule _) -> error loc "module %s can only be used as module.name" n
      | Some (GTyping "TYPE_CHECKING") -> mk (Bool false) TBool loc   (* typing.TYPE_CHECKING is False at run time *)
      | Some (GTyping ("InterpreterPoolExecutor" | "Future")) -> error loc "concurrent.futures.%s is not supported as a value (call InterpreterPoolExecutor; Future is a type)" n
      | Some (GTyping "array") -> error loc "array.array is not supported as a value (call it: array(\"I\", xs))"
      | Some (GTyping _) -> error loc "%s is a typing name" n
      | Some (GAlias _) -> error loc "%s is a type alias: it can only be used in annotations" n
      | Some (GEnum en) -> mk (TypeRef (TEnum en)) (TType (TEnum en)) loc   (* its type object (step 2) *)
      | None -> (
        match n with
        | _ when hidden_global fs n && not (Hashtbl.mem fs.local_names n) ->
          if forward_ref fs loc n then check_name fs loc n
          else error loc "%s is read here by a closure before the enclosing function assigns it, as CPython allows (it reads %s when the closure runs); in a comprehension: not supported (assign %s before the closure is made)" n n n
        | n when n = Dynamic.omitted -> dyn "builtin:omitted" TAny loc []
        | "NotImplemented" when dynamic_now () ->
          (* the operators' dispatch goes on to the other operand's method *)
          if fs.ret = TBool then (Dunders.any_decline := true; dyn "builtin:declined" TBool loc []) else dyn "builtin:notimplemented" TAny loc []
        | "NotImplemented" when fs.ret = TBool ->
          (* __eq__'s answer for another type: never reached, `other` is of this class; or for one of its
             family (an override's `isinstance(other, Dog)` where the base's takes any Animal): the == that
             called it then asks the other operand, and compares by identity where that declines too *)
          (match Context.fctx.meth with
           | Some m when Dunders.may_decline_eq m ->
             Dunders.any_decline := true;
             call_rt (runtime ~allocates:nothing ~level:Pure (CFunc Dunders.decline)) TBool loc []
           | _ -> mk (Bool false) TBool loc)
        | "NotImplemented" ->
          error loc "NotImplemented is supported only as `return NotImplemented` in the methods of the binary operators (__add__, __radd__...), of < <= > >= and in __eq__"
        (* a built-in as a value in dynamic code (key=len): a lambda calling it *)
        | "len" | "int" | "float" | "str" | "repr" | "abs" | "bool" | "sorted" | "list" | "tuple" | "sum"
          | "min" | "max" | "ord" | "chr" | "reversed" | "iter" | "next" | "any" | "all" | "hash" | "id" when dynamic_now () ->
          let body = U.mk (U.Call (U.mk (U.Name (n, Made)) loc, [ U.mk (U.Name ("_value", Made)) loc ], [])) loc in
          check_lambda fs loc (U.params loc [ "_value" ]) body
        | ("int" | "float" | "str" | "bool") when builtin_name fs n ->
          (* a built-in scalar type as a value: its type object (step 2) *)
          let t = match n with "int" -> TInt | "float" -> TFloat | "str" -> TStr | _ -> TBool in
          mk (TypeRef t) (TType t) loc
        | "print" | "len" | "int" | "float" | "range" | "abs" | "super" ->
          error loc "%s can only be called here" n
        | "str" | "bool" | "list" | "dict" | "set" | "tuple" ->
          error loc "the built-in %s as a value (or its methods, %s.name) is not supported here: write a lambda" n n
        | _ when Hashtbl.mem (W.module_var_names ()) n && not (Hashtbl.mem pending_vars n) ->
          (* read where CPython runs it when the def or class statement runs: a parameter's default,
             a field's default, a decorator *)
          def_time_var_read loc n
        | _ when typed_by_top fs n <> None -> mk (Local (Option.get (typed_by_top fs n))) (Option.get (typed_by_top fs n)).vty loc
        | _ when Hashtbl.mem pending_vars n ->
          error loc "module variable %s is read here before its type is known (it is inferred from the module's initialisation): annotate it (%s: T = ...)" n n
        | _ when List.mem n fs.unbound ->
          (* SPEC.md 4.2: the `as` name is unbound at the end of its clause, as in CPython, where a
             use after it is a NameError (UnboundLocalError in a function) when it runs *)
          clause_ended loc n
        | _ when forward_ref fs loc n -> check_name fs loc n
        | _ when late_name () -> undefined_name loc n
        | _ -> cycle_not_ready loc n; error loc "unknown name %s" n)
    end

and check_call fs ?expected loc (f : U.expr) args kws : expr =
  Crossing.ask fs (Call (loc, f, args, kws, expected)) (fun () -> check_any_call fs ?expected loc f args kws)

and check_any_call fs ?expected loc (f : U.expr) args kws : expr =
  match star_before_keywords fs ?expected loc f args kws with
  | Some r -> r
  | None ->
  if dynamic_now () then mark_used_up f args;
  match f.desc with
  | U.Name (n, _) when List.mem_assoc n fs.bound_methods -> check_any_call fs ?expected loc (method_of_bound fs f n) args kws
  (* a Thread's target and args= (Syntax.Threads) *)
  | U.Name (n, _) when String.starts_with ~prefix:"$thread_call" n ->
    (try check_call_ fs ?expected loc f args kws
     with Syntax.Diag.Error (l, m) when String.starts_with ~prefix:"expected Callable[" m ->
       error l "%s (the arguments in args= are those of target=, each with its type; for one that is left to its default, target=lambda: f(...))" m)
  | _ when expected = Some (TList TAny) -> check_call_ fs ?expected loc f args kws   (* xs: list[Any] = re.findall(...) *)
  | U.Name _ when (match re_function fs f with Some (("findall" | "split") as n) -> re_find fs n args kws <> None | _ -> false) ->
    let f, args, kws = Option.get (re_find fs (Option.get (re_function fs f)) args kws) in
    check_call_ fs ?expected loc f args kws
  | U.Attribute (p, (("findall" | "split") as n))
    when (match p.desc with U.Name _ | U.Call _ -> true | _ -> false)
         && Hashtbl.mem pctx.module_globals "re" && typed_find n (compiled_groups fs p) <> None ->
    check_call_ fs ?expected loc { f with desc = U.Attribute (p, Option.get (typed_find n (compiled_groups fs p))) } args kws
  | _ -> check_call_ fs ?expected loc f args kws

and check_call_ fs ?expected loc (f : U.expr) args kws : expr =
  match f.desc with
  | U.Name (n, _) when class_name fs n -> cls_call fs loc args kws
  (* a built-in the checker calls itself, whatever the program's names are *)
  | U.Name (n, _) when Hidden.builtin_named n <> None ->
    let n = Option.get (Hidden.builtin_named n) in
    (match List.assoc_opt n Exceptions.classes with
     | Some c -> builtin_exception fs loc c args kws
     | None -> call_builtin_fn fs loc n args kws)
  | _ when dynamic_now () && spreads_args (spread_literals args) kws && dyn_spreadable fs f && not (struct_packs fs f args kws) -> dyn_spread_call fs loc f (spread_literals args) kws
  | _ when dynamic_now () && spreads_args args [] && not (spreads_args (spread_literals args) []) -> check_call fs ?expected loc f (spread_literals args) kws
  | U.Name (n, _) when (match lookup_local fs n with Some v -> local_func fs v <> None | None -> false) ->
    call_local_func fs loc f (Option.get (lookup_local fs n)) args kws
  | U.Subscript ({ desc = U.Name (n, _); _ }, _)
    when (match global_of fs n with Some (GClass c) -> maker c <> None | _ -> false) ->
    let g = match global_of fs n with Some (GClass c) -> c | _ -> assert false in
    let t = ann_ty fs.menv (U.to_ast f) in
    let x = overload_call ~name:n fs loc (Option.get (maker g)) args kws in
    if not (equal_ty x.ty t) then error loc "a call with these arguments does not make the type written: another %s" n;
    x
  | U.Subscript ({ desc = U.Name (n, _); _ }, _)
    when (match global_of fs n with Some (GClass c) -> c.tparams <> [] | _ -> false) -> (
    (* Box[int](x): the instance named *)
    match ann_ty fs.menv (U.to_ast f) with
    | TClass i -> construct fs loc i args kws
    | _ -> assert false)
  | U.Name (n, _) when (match lookup_local fs n with Some { vty = TFunc _; _ } -> true | _ -> false) ->
    call_value fs loc (check_expr fs f) args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping n) && (fixed_of_name n <> None || wrap_of_name n <> None) -> (
    match (args, kws) with
    | [ { desc = U.Constant (A.Int s); _ } ], [] when (fixed_of_name n = Some U64 || wrap_of_name n = Some U64)
                                                    && Int64.of_string_opt s = None
                                                    && (Int64.of_string_opt ("0u" ^ s) <> None || not !Syntax.Int_mode.bigint) ->
      (* u64(0xFFFF_FFFF_FFFF_FFFF): a literal above 2**63 - 1, up to 2**64 - 1, held in its bits *)
      (match Int64.of_string_opt ("0u" ^ s) with
       | Some v -> mk (Int v) (TFixed U64) loc
       | None -> error loc "integer literal beyond 64 bits")
    | [ { desc = U.Constant (A.Int s); _ } ], [] when wide_literal s && fixed_name_is_int n -> fixed_literal loc n (Int64.of_string s)
    | [ { desc = U.UnaryOp (A.USub, { desc = U.Constant (A.Int s); _ }); _ } ], [] when wide_literal s && fixed_name_is_int n ->
      fixed_literal loc n (Int64.neg (Int64.of_string s))
    | _ ->
      let x = match simple_args fs loc n args kws 1 with [ x ] -> x | _ -> assert false in
      fixed_cast loc n x)
  | U.Name (n, _) when (match global_of fs n with
      | Some (GTyping ("replace" | "astuple" | "asdict" | "fields" | "field" | "InitVar" | "KW_ONLY" | "ClassVar")) -> true
      | _ -> false) -> dataclass_fn fs loc n args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping "assert_never") -> assert_never fs loc args kws
  (* assert_type(x, T): x, whose type is T and no other, as a type checker has it *)
  | U.Name (n, _) when global_of fs n = Some (GTyping "assert_type") ->
    (match args, kws with
     | [ x; t ], [] ->
       let x = check_expr fs x in
       if not (dynamic_now () || !Implicit.active || never_runs fs.narrowed) then begin
         let u = ann_ty fs.menv (U.to_ast t) in
         let found = Option.value (List.assq_opt x fctx.narrowed_reads) ~default:(unwiden x).ty in
         if not (is_exhausted fs x || same_to_a_checker found u) then
           error loc "Expression is of type \"%s\", not \"%s\"" (ty_name found) (ty_name u)
       end;
       x
     | _ -> error loc "assert_type() takes a value and a type")
  | U.Name (n, _) when global_of fs n = Some (GTyping "cast") -> typing_cast fs loc args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping "get_type_hints") -> get_type_hints fs loc args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping "InterpreterPoolExecutor") -> executor_new fs loc args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping "array") -> array_new fs loc args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping "Future") ->
    error loc "Future() is not supported: a Future comes from InterpreterPoolExecutor.submit()"
  | U.Name (n, _) when global_of fs n = Some (GTyping "narrow") -> snakehead_narrow fs loc args kws
  | U.Name (n, _) when global_of fs n = Some (GTyping "third_party_notices") ->
    (* the text of THIRD-PARTY-NOTICES.txt, with what the hosts added (runtime/src/notices.cpp) *)
    call_builtin ThirdPartyNotices TStr loc (simple_args fs loc n args kws 0)
  | U.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) && forward_ref fs loc n ->
    (* a local function of an enclosing function, defined after this closure (Check.forward_ref) *)
    check_call fs ?expected loc f args kws
  | U.Name (n, _) when builtin_name fs n -> call_builtin_fn fs loc n args kws
  | U.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                 && (match global_of fs n with Some (GVar { vty = TFunc _; _ }) -> true | _ -> false) ->
    (* a module variable holding a function *)
    call_value fs loc (check_expr fs f) args kws
  | U.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                 && (match global_of fs n with Some (GVar { vty = TAny | TClass _ | TOptional (TClass _) | TUnion _; _ }) -> false | _ -> true) -> call_global fs ?expected loc n args kws
  | U.Attribute (base, attr) -> call_attribute fs loc f base (seen_name fs base attr) args kws
  | _ -> (
    let c = check_expr fs f in
    let c = if may_be_none c then c else settle (Raises "'NoneType' object is not callable") c in
    match c.ty with
    | _ when may_be_none c && (match but_none c.ty with Some (TFunc _) -> true | _ -> false) && not (spreads_args args kws) -> none_call fs loc c args kws
    | TFunc _ -> call_value fs loc c args kws
    | TAny when dynamic_now () -> call_of_any fs loc c args kws
    | TClass k when dynamic_now () && find_method k "__call__" <> None -> call_of_any fs loc (to_any loc c) args kws   (* itemgetter(1)(xs) *)
    | TAny -> any_use loc "calling it"
    | TClass _ when Cdata_check.is_cdata c.ty -> cdata_call fs loc c args kws
    | TClass k when find_method k "__call__" <> None -> object_method_call fs loc f c k "__call__" args kws
    | TUnion ts when List.for_all (function TFunc _ -> true | TClass k -> find_method k "__call__" <> None | _ -> false) (union_left c ts) ->
      of_each_member fs loc c ts (union_left c ts) (fun x ->
          match x.ty with
          | TClass k -> object_method_call fs loc f x k "__call__" args kws
          | _ -> call_value fs loc x args kws)
    | TOptional (TClass _ | TFunc _) -> error loc "this value may be None: test `is not None` first"
    (* type(self)(...) in a method that names Self: as cls(...), so that a class of a module checked
       later is made too *)
    | TType (TClass k) when Decl.type_self f && fctx.self_type && fctx.binding = Instance && fs.outer = None
                            && List.for_all (fun (k : U.keyword) -> k.arg <> None) kws
                            && (Decl.makes_itself k || find_method k (Decl.maker_name k (List.length args) (List.filter_map (fun (k : U.keyword) -> k.arg) kws)) <> None) ->
      cls_call ~recv:(check_expr fs (U.mk (U.Name ("self", Made)) loc)) fs loc args kws
    | TType (TClass k) -> type_call fs loc c k args kws
    | TType t -> error loc "calling a type[%s] is not supported yet (a type[C] of a class C is)" (ty_name t)
    | t when !Implicit.active && Implicit.is_placeholder t -> placeholder_call fs loc c args kws
    | _ -> error loc "this call is not supported")

and call_local_func fs loc (f : U.expr) (v : var) args kws =
  (* a default computed when the def ran is read from the local holding it (captured by a
     closure making the call, as any outer local) *)
  let params = List.map (fun p ->
      match p.pdefault with
      | Some { e = Local hv; _ } when Hashtbl.mem default_locals hv.vid ->
        ignore (lookup_local fs hv.vname);
        { p with pdefault = Some (mk (Local hv) hv.vty loc) }
      | _ -> p) (Option.get (local_func fs v)) in
  let xs, order = bind_args fs loc params args kws in
  (* the arguments given, in the order they are written (the defaults are filled in after) *)
  let given = List.filter (fun i -> match (List.nth params i).pdefault with Some d -> List.nth xs i != d | None -> true) order in
  mk (CallValue (local_expr fs v f.loc, xs, given)) (match v.vty with TFunc (_, r) -> r | _ -> assert false) loc

and spread_literals (args : U.expr list) =
  List.concat_map (fun (a : U.expr) ->
      match a.desc with
      | U.Starred { desc = U.Tuple xs | U.List xs; _ } when not (List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) xs) -> xs
      | _ -> [ a ]) args

and spreads_args (args : U.expr list) (kws : U.keyword list) =
  List.exists (fun (a : U.expr) -> match a.desc with U.Starred _ -> true | _ -> false) args
  || List.exists (fun (k : U.keyword) -> k.arg = None) kws

and bind_args ?(floats = false) ?(iters = `No) ?recv fs loc (params : param list) (args : U.expr list) (kws : U.keyword list) =
  let args = spread_literals args in
  (* a standard module's float parameter takes an int ([floats]: std_float) *)
  let conv target (x : expr) = if floats then std_float fs target x else x in
  (* what an argument is checked against: for an Iterable[T] parameter of a standard module a
     list[T], so that a literal ([], [1.0, 2.0]) or an inferred local is typed by it *)
  let guide ty = match ty with TIter t when floats -> TList t | ty -> ty in
  (* an argument of a standard module's function: a list literal for an Iterable[int] or
     Iterable[float] parameter has each item converted as an argument is ([1, 2.5], [True, 2]),
     where checked as a list[float] its ints would be warned about, its bools errors *)
  let rec std_arg ty (a : U.expr) =
    let a = match ty with TIter _ when floats -> enum_as_list fs a | _ -> a in
    match (floats, ty, a.desc) with
    (* (random.choices' weights, which may be None) *)
    | true, TOptional (TIter TFloat as t), _ when (match (check_expr fs a).ty with TList _ | TTuple _ | TTupleOf _ -> true | _ -> false) -> std_arg t a
    | _ when iters <> `No && Dunders.iterable_param ty <> None -> iterable_arg fs ~whole:(iters = `Whole) ?recv (Option.get (Dunders.iterable_param ty)) a
    | true, TIter ((TFloat | TInt) as t), U.List ((_ :: _) as elts)
      when not (List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) elts) ->
      let items = List.map (fun (x : U.expr) -> expect_ty x.loc ~target:t (std_float fs t (check_expr fs ~expected:t x))) elts in
      fst (iter_source fs (mk (ListLit items) (TList t) a.loc))
    | true, TIter t, _ when dynamic_now () && dyn_reads_as (TList t) ->
      (* dynamic code's Any: its values, taken here, each of the type *)
      let x = check_expr fs ~expected:(guide ty) a in
      if x.ty <> TAny && not (dyn_boxable [ x ] && (match x.ty with TList u | TIter u -> not (equal_ty u t) | _ -> true)) then conv ty x
      else fst (iter_source fs (dyn_to a.loc ~target:(TList t) (dyn "builtin:list" TAny a.loc [ to_any a.loc x ])))
    | _ -> conv ty (check_expr fs ~expected:(guide ty) a) in
  (* the argument of parameter p *)
  let arg (p : param) (a : U.expr) = into ?who:(param p.pvar) (floats || hinted_var p.pvar) @@ fun () ->
    if is_dynamic_any p && not (dynamic_now ()) then given_to_dynamic fs a
    else
      let x = std_arg p.pty a in
      (* (every parameter `data` of a standard module takes what holds bytes: what they are at the call) *)
      let x = if not (floats && p.pty = TBytes && p.pname = "data") then x
        else if x.ty = TAny && dynamic_now () && not (Stdmods.in_std_module ()) then dyn_to a.loc ~target:TBytes (dyn "builtin:bytes_like" TAny a.loc [ x ])
        else Bytes_check.as_bytes x in
      expect_ty a.loc ~target:p.pty x in
  let n = List.length params in
  let positional = List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params in
  let npos = List.length positional in
  let vararg = List.find_index (fun p -> p.pkind = VarArgs) params in
  let kwarg = List.find_index (fun p -> p.pkind = KwArgs) params in
  let extra = ref [] in   (* the keyword arguments of **kwargs, last first *)
  let slots = Array.make n None in
  let order = ref [] in
  let next = ref 0 in   (* the next parameter taken by position *)
  let pack = ref [] in   (* the extra arguments, last first *)
  let too_many () =
    let given = List.length (List.filter (fun (a : U.expr) -> match a.desc with U.Starred _ -> false | _ -> true) args) in
    error loc "too many arguments (%d given, %d expected)%s" given npos
      (if List.exists (fun p -> p.pkind = KwOnly) params then ": the parameters after * are passed only by keyword" else "") in
  let to_pack (a : U.expr) x spread =
    match vararg with
    | None -> too_many ()
    | Some vi ->
      if !pack = [] then order := vi :: !order;   (* evaluated where the first one is *)
      pack := (x, spread, a.loc) :: !pack in
  let bind_positional i x =
    slots.(i) <- Some x;
    order := i :: !order in
  List.iter (fun (a : U.expr) ->
      match a.desc with
      | U.Starred s -> (
        let elt = match vararg with Some vi -> (match (List.nth params vi).pty with TTupleOf t -> Some t | _ -> None) | None -> None in
        let looked_for = dynamic_now () || types_looked_for () in
        let x = check_expr fs ?expected:(match elt with Some TAny when looked_for -> None | _ -> Option.map (fun t -> TList t) elt) s in
        (* dynamic code's Any, all of it for *args: its values *)
        let x = if x.ty = TAny && dynamic_now () && elt = Some TAny && !next >= npos then dyn_to s.loc ~target:(TList TAny) (dyn "builtin:list*1" TAny s.loc [ x ]) else x in
        (* ... and a typed tuple's or list's, each made an Any: nothing keeps the tuple *)
        let boxed ts = List.exists (fun t -> t <> TAny) ts && List.for_all (fun t -> unboxable t = None && not (copied t)) ts in
        let x = match x.ty with
          | (TTuple _ | TTupleOf _ | TList _) when looked_for && elt = Some TAny && !next >= npos
                                                   && boxed (match x.ty with TTuple ts -> ts | TTupleOf t | TList t -> [ t ] | _ -> []) -> (
            for_dynamic @@ fun () -> match x.ty with
            | TList _ -> dyn_to s.loc ~target:(TList TAny) (Builtin_facts.call (Dyn "boxlist") TAny s.loc [ x ])
            | _ -> dyn_to s.loc ~target:(TTupleOf TAny) (Builtin_facts.call AnyBox TAny s.loc [ x ]))
          | _ -> x in
        let item_tys = match x.ty with
          | TTuple ts -> ts
          | TList _ | TTupleOf _ -> []
          | t -> error s.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t) in
        if !next >= npos then begin
          (* all of it goes to *args *)
          (match (elt, x.ty) with
           | None, _ -> too_many ()
           | Some t, (TList u | TTupleOf u) when spreads_as t u -> ()
           | Some t, TTuple us when List.for_all (spreads_as t) us -> ()
           | Some t, _ -> error s.loc "a %s spread into *args, whose items are of type %s" (ty_name x.ty) (ty_name t));
          to_pack a x true
        end else begin
          match (x.e, item_tys) with
          | Local _, (_ :: _ as ts) ->
            (* a tuple local of known length: its items one by one, read where they go *)
            List.iteri (fun k t ->
                let item = call_rt (runtime ~allocates:nothing (CFunc (Printf.sprintf "std::get<%d>" k))) t s.loc [ x ] in
                if !next < npos then begin
                  let i = !next in
                  let p = List.nth params i in
                  bind_positional i (into ?who:(param p.pvar) (floats || hinted_var p.pvar) (fun () -> expect_ty s.loc ~target:p.pty item));
                  incr next
                end else (
                  match elt with
                  | Some et -> to_pack a (expect_ty s.loc ~target:et item) false
                  | None -> too_many ())) ts
          | _, _ :: _ ->
            error s.loc "a tuple spread into parameters taken by position must be a variable here: assign it to one first"
          | _, [] ->
            error s.loc "a %s spread into parameters taken by position: its length is known only when the program runs (only *args may take it)"
              (ty_name x.ty)
        end)
      | _ ->
        if !next < npos then begin
          let i = !next in
          let p = List.nth params i in
          bind_positional i (arg p a);
          incr next
        end else (
          match vararg with
          | Some vi -> (
            match (List.nth params vi).pty with
            | TTupleOf t -> to_pack a (into ?who:(param (List.nth params vi).pvar) (floats || hinted_var (List.nth params vi).pvar) (fun () -> expect_ty a.loc ~target:t (conv t (check_expr fs ~expected:t a)))) false
            | _ -> assert false)
          | None -> too_many ())) args;
  (match vararg with
   | Some vi ->
     let p = List.nth params vi in
     slots.(vi) <- Some (pack_args p.pty loc (List.rev_map (fun (x, spread, _) -> (x, spread)) !pack))
   | None -> ());
  List.iter (fun (k : U.keyword) ->
      match k.arg with
      (* (bound_super's: the whole dict of **kwargs) *)
      | None when dynamic_now () && (match kwarg with Some ki -> slots.(ki) = None && !extra = [] && (List.nth params ki).pty = TDict (TStr, TAny) | None -> false) ->
        let ki = Option.get kwarg in
        slots.(ki) <- Some (dyn_to k.kloc ~target:(TDict (TStr, TAny)) (to_any k.kloc (check_expr fs k.value)));
        order := ki :: !order
      | None -> error k.kloc "** arguments are not supported"
      | Some name when kwarg <> None
                       && not (List.exists (fun p -> p.pname = name && (p.pkind = Positional || p.pkind = KwOnly)) params) ->
        (* a name no parameter has: an item of **kwargs *)
        let ki = Option.get kwarg in
        if List.mem_assoc name !extra then error k.kloc "argument %s given twice" name;
        (match (List.nth params ki).pdefault with
         | Some { e = Str own; _ } when own = name -> error k.kloc "got multiple values for argument '%s' (CPython raises TypeError)" name
         | _ -> ());
        let t = match (List.nth params ki).pty with TDict (_, t) -> t | _ -> assert false in
        if !extra = [] then order := ki :: !order;
        extra := (name, expect_ty k.value.loc ~target:t (std_arg t k.value)) :: !extra
      | Some name -> (
        let rec find i = function
          | [] when name = "args" && List.exists (fun p -> p.pname = "_target_name") params ->
            error k.kloc "Thread's args= is taken where Thread is called by its name (or as threading.Thread): elsewhere give target= a lambda that passes the arguments"
          | [] -> error k.kloc "unexpected keyword argument %s" name
          | p :: rest -> if p.pname = name && p.pkind <> VarArgs && p.pkind <> KwArgs then i else find (i + 1) rest
        in
        let i = find 0 params in
        let p = List.nth params i in
        if p.pkind = PosOnly then error k.kloc "%s is a positional-only parameter: pass it by position" name;
        if slots.(i) <> None then error k.kloc "argument %s given twice" name;
        let x = arg p k.value in
        slots.(i) <- Some x;
        order := i :: !order)) kws;
  (* **kwargs: a dict of the keyword arguments no parameter names *)
  Option.iter (fun ki ->
      if slots.(ki) = None then
      let p = List.nth params ki in
      if !extra = [] then order := ki :: !order;
      let items = List.concat_map (fun (n, (x : expr)) -> [ mk (Str n) TStr x.loc; x ]) (List.rev !extra) in
      slots.(ki) <- Some (call_builtin_ DictLit p.pty loc items (List.mapi (fun i _ -> i) items))) kwarg;
  let exprs =
    List.mapi (fun i p ->
        match slots.(i) with
        | Some x ->
          (* an empty *args is made after the arguments, like a default *)
          if p.pkind = VarArgs && !pack = [] then order := i :: !order;
          x
        | None -> (
          match p.pdefault with
          | Some ({ e = (None_ | ToUnion (_, { e = None_; _ })); _ } as d) when has_type_var d.ty && not (equal_ty d.ty p.pty) ->
            (* None of a generic class's parameter, of the instance's type *)
            order := i :: !order;
            expect_ty loc ~target:p.pty (mk None_ TNone d.loc)
          | Some d -> order := i :: !order; d
          | None ->
            error loc "missing %sargument %s" (if p.pkind = KwOnly then "keyword-only " else "") p.pname)) params
  in
  (exprs, List.rev !order)

and call_global fs ?expected loc n args kws =
  match global_of fs n with
  | Some (GFunc fn) when Log_calls.is_log_module fn.fmod && List.mem fn.name [ "Text"; "Json" ] && log_std fs args <> None ->
    (* Text(sys.stdout): the stream as stdlib/_snakehead_log.py knows it *)
    call_global fs ?expected loc n (Option.get (log_std fs args)) kws
  | Some (GFunc fn) when Log_calls.is_function fn -> log_call fs loc (a_name n loc) fn.name None args kws
  | Some (GFunc { fmod = "itertools"; name = "_copied"; _ }) when !cur_mod = "itertools" -> (
    (* the runtime's: its body in stdlib/itertools.py only says what it takes and gives *)
    match List.map (check_expr fs) args with
    | [ { ty = TIter y; _ } as g; { ty = TIter _; _ } as like ] -> call_builtin (GenOp "copy") (TOptional (TIter y)) loc [ g; like ]
    | _ -> error loc "internal error: _copied() takes two iterators")
  | Some (GClass { cname = "Enum"; cmod; _ }) when cmod = Dynamic.enum_module && !cur_mod <> cmod ->
    error loc "Enum(...) is supported as NAME = Enum(\"NAME\", names) at a module's top: write a class statement"
  | Some (GClass c) when Dynamic.is_enum_class c ->
    if List.length args <> 1 || kws <> [] then error loc "%s(...) of an Enum takes a member's value" n;
    let member () = dyn "call" TAny loc [ to_any loc (check_expr fs (U.mk (U.Name (n, Made)) loc)); to_any loc (as_bound (check_expr fs (List.hd args))) ] in
    if dynamic_now () then member () else for_dynamic (fun () -> dyn_to loc ~target:(TClass c) (member ()))   (* typed code: an object of the class *)
  | Some (GEnum en) -> (
    match simple_args fs loc n args kws 1 with
    | [ x ] -> call_builtin (EnumOf en) (TEnum en) loc [ expect_ty x.loc ~target:(enum_value_ty en) (enum_as_value x) ]
    | _ -> assert false)
  | Some (GFunc fn) when func_variants fs fn <> [] && Hashtbl.mem Syntax.Read_params.of_def (fn.fmod, fn.floc_) ->
    let defs = fn :: func_variants fs fn in
    read_call fs loc fn.name (List.map (fun (g : func) -> (g.fmod, g.floc_)) defs) defs
      ~names:(List.map (fun p -> p.pname) fn.fsig.params) args kws (fun g args kws ->
          if g.fast.type_params <> [] then generic_call fs loc g args kws
          else
            let xs, order = bind_args fs loc g.fsig.params args kws in
            mk (Call (Func g, xs, order)) g.fsig.ret loc)
  | Some (GFunc fn) when types_looked_for () && List.mem fn.name [ "unpack"; "unpack_from"; "iter_unpack" ] && struct_module fn.fmod && !cur_mod <> fn.fmod
                         && (match args with { desc = U.Starred _; _ } :: _ | [] -> false | _ -> true) ->
    let f = List.hd args in
    let texts = match constant_text (check_expr fs f) with Some f -> Some [ (f, true) ] | None -> struct_texts fs f in
    struct_unpack fs loc fn.fmod fn.name ~texts (List.tl args) kws (fun () ->
        let xs, order = bind_args fs loc fn.fsig.params args kws in
        mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc fn) when List.mem fn.name [ "pack"; "pack_into" ] && struct_typed fn.fmod && Hashtbl.mem marked_mods !cur_mod
                         && (match args with
                             | f :: rest -> List.exists (fun (a : U.expr) -> match a.desc with U.Starred _ -> true | _ -> false) rest || constant_text (check_expr fs f) = None
                             | [] -> false) ->
    (* (dynamic code's *values, or its computed format: the module's own function, as when it runs) *)
    for_dynamic (fun () ->
        let xs, order = bind_args fs loc fn.fsig.params args kws in
        mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc { fmod; name; _ }) when List.mem name Struct_expand.functions && struct_typed fmod ->
    (match args with
     | f :: args -> struct_call fs loc fmod name (struct_layout f.loc (constant_text (check_expr fs f))) args kws
     | [] -> error loc "struct.%s() takes a format" name)
  | Some (GFunc ({ fsig = { ret = TTupleOf TAny; _ }; _ } as fn)) when struct_module fn.fmod && dynamic_now () ->
    (* what unpack() gives dynamic code: an Any, as its other tuples *)
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    to_any loc (mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc fn) when func_variants fs fn <> [] ->
    variant_call loc fn.name (fn :: func_variants fs fn) (fun (g : func) ->
        if g.fast.type_params <> [] then generic_call fs loc g args kws
        else
          let xs, order = bind_args ~floats:(Stdmods.is_std_module g.fmod) fs loc g.fsig.params args kws in
          mk (Call (Func g, xs, order)) g.fsig.ret loc)
  | Some (GFunc fn) when implicit_func fn -> implicit_call fs loc fn args kws
  | Some (GFunc { fmod = "math"; name = "hypot"; _ })
    when not (dynamic_now ()) && Stdmods.is_std_module "math" && kws = [] && (match args with [ _; _ ] | [ _; _; _ ] -> true | _ -> false)
         && not (List.exists (fun (a : U.expr) -> match a.desc with U.Starred _ -> true | _ -> false) args) ->
    (* hypot of two or three coordinates: the runtime's, with no tuple of *coordinates made *)
    let xs = List.map (fun (a : U.expr) -> expect_ty a.loc ~target:TFloat (std_float fs TFloat (check_expr fs ~expected:TFloat a))) args in
    call_rt (runtime ~allocates:None ~fails:false (CFunc (Printf.sprintf "snakehead::math::hypot%d" (List.length xs)))) TFloat loc xs
  | Some (GFunc fn) when fn.fast.type_params <> [] -> generic_call fs loc fn args kws
  | Some (GFunc { fmod = "math"; name = ("floor" | "ceil" | "trunc") as name; _ })
    when dynamic_now () && Stdmods.is_std_module "math" && kws = []
         && (match args with [ { desc = U.Starred _; _ } ] -> false | [ a ] -> dyn_any [ check_expr fs a ] | _ -> false) ->
    (* of an Any: its __floor__, __ceil__ or __trunc__, or the number's *)
    dyn ("builtin:" ^ name) TAny loc [ check_expr fs (List.hd args) ]
  | Some (GFunc fn) when Hashtbl.mem overloads (func_key fn) -> (
    match overload_by_kind fs loc fn args kws with
    | Some r -> r
    | None -> overload_call fs loc fn args kws)
  | Some (GFunc fn) -> (
    if Syntax.Int_mode.narrow () && fn.fmod = "time" && String.ends_with ~suffix:"_ns" fn.name && Stdmods.is_std_module "time" then
      error loc "time.%s() passes 32 bits within seconds, and int has 32 bits (--int 32): use time.%s()" fn.name
        (String.sub fn.name 0 (String.length fn.name - 3));
    traceback_call loc fn args kws;
    if gc_function "disable" fn then collections_held loc;
    result_by_values loc fn;
    let xs, order = bind_args ~floats:(Stdmods.is_std_module fn.fmod) fs loc fn.fsig.params args kws in
    match Stdmods.extern_of fn with
    | Some info -> call_rt_ info fn.fsig.ret loc xs order   (* the runtime's function itself *)
    | None ->
      let call = mk (Call (Func fn, xs, order)) fn.fsig.ret loc in
      match (fn.fmod, fn.name, xs) with
      | "copy", ("copy" | "deepcopy" | "replace"), x :: _ when Stdmods.is_std_module "copy" && not (dynamic_now ()) ->
        (* typeshed's `def copy(x: T) -> T`, which a dynamic module cannot say: a value of the argument's type *)
        let rec given (x : expr) = match x.e with Call (Builtin _, [ y ], _) when x.ty = TAny -> given y | _ -> x.ty in
        if fn.name = "deepcopy" then deep_fields fs loc (given x);
        (match given x with TAny -> call | t -> for_dynamic (fun () -> dyn_to loc ~target:t call))
      | _ -> memo_call fs loc fn args kws xs order)
  | Some (GClass c) when maker c <> None -> overload_call ~name:n fs loc (Option.get (maker c)) args kws
  | Some (GClass c) when c.tparams <> [] -> (
    ensure_fields fs.menv c ~reader:fs;
    match expected with
    | Some (TClass i | TOptional (TClass i)) when generic_of i == c -> construct fs loc i args kws   (* b: Box[float] = Box(1.5) *)
    | _ ->
      (* the type arguments from the constructor's arguments, as a generic function's *)
      let std = Dunders.trusted c in
      let args0 = args in
      let args, kws = if std then mapping_args fs loc (ctor_params c) args kws else (args, kws) in
      check_positional loc c args;
      Stdmods.check_instantiable loc c;
      note_made loc c;
      let tys, xs, order, _ = infer_generic fs ~home:c.cmod ~ctor:true loc c.cname c.tparams (ctor_params c) TNone args kws in
      let i = instantiate c tys in
      let xs = fill_factories i (ctor_params i) xs in
      let xs = if std then shown_class fs (ctor_params i) args0 xs else xs in
      List.iter (fun (f : field) -> check_keys loc (member_ty i f.fty)) c.fields;
      mk (Call (Ctor (i, fresh_site ()), xs, order)) (TClass i) loc)
  | Some (GClass c) when is_typeddict c ->
    (* Movie(title="x", year=1) *)
    if args <> [] then error loc "a TypedDict is made from keyword arguments or a dict literal";
    td_make fs loc c (List.map (fun (k : U.keyword) ->
        match k.arg with Some n -> (n, k.kloc, k.value) | None -> error k.kloc "** arguments are not supported") kws)
  | Some (GClass c) when is_protocol c || Hashtbl.mem Syntax.Dyn_protocols.names (c.cmod, c.cname) -> error loc "%s is a Protocol: it cannot be made" c.cname
  | Some (GClass c) when c.cbuiltin && subclass c (base_exception fs.menv) ->
    builtin_exception fs loc c args kws
  | Some (GClass c) when subclass c (base_exception fs.menv) && init_source c = `None ->
    (* an exception class of the program's with no __init__: BaseException's takes any positional
       arguments, its args (SPEC.md 4.2) *)
    Stdmods.check_instantiable loc c;
    note_made loc c;
    if kws <> [] then error loc "%s() takes no keyword arguments (CPython raises TypeError)" c.cname;
    let xs = List.map (fun (a : U.expr) -> exception_arg (check_expr fs ~expected:TAny a)) args in
    let site = fresh_site () in
    Hashtbl.replace exception_sites site Boxed;
    mk (Call (Ctor (c, site), xs, List.init (List.length xs) Fun.id)) (TClass c) loc
  | Some (GClass c) ->
    if c.cbuiltin then error loc "creating a built-in exception is not supported yet: define a subclass";
    construct fs loc c args kws
  | Some (GAlias (TLiteral (base, [ l ]) as t)) when is_new_type l ->
    (* typing.NewType's: its argument, of the new type; a constant as it is, else a local's value *)
    let x = match args, kws with
      | [ a ], [] -> expect_ty a.U.loc ~target:base (check_expr fs ~expected:base a)
      | _ -> error loc "%s() takes one argument" n in
    (match x.e with
     | Int _ | Float _ | Local _ -> { x with ty = t }
     | _ ->
       let held = new_var (Hidden.taken loc) t in
       Hashtbl.replace fs.local_names held.vname (); Hashtbl.replace fs.vars held.vname held;
       mk (Comp ([ mk_stmt (Assign (held, x)) loc ], held)) t loc)
  | Some (GAlias t) -> error loc "%s is a type alias: it can only be used in annotations (call %s itself)" n (ty_name t)
  | None -> cycle_not_ready loc n; error loc "%s is not callable" n
  | _ -> error loc "%s is not callable" n

and generic_call fs loc (fn : func) (args : U.expr list) kws =
  result_by_values loc fn;
  let whole = Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g ("_snk_" ^ fn.name ^ "_of_range")) in
  match (if Dynamic.chooses fn.fmod fn.name then range_parts fs args else None), whole with
  | Some args, Some (GFunc g) ->
    (* random.choice(range(n)): no list of its items *)
    let xs, order = bind_args ~floats:true fs loc g.fsig.params args kws in
    mk (Call (Func g, xs, order)) g.fsig.ret loc
  | _ ->
  match args with
  | ({ desc = U.Call _ | U.Subscript _ | U.Attribute _; _ } as a) :: rest
    when (fn.fmod = "bisect" || fn.fmod = "heapq") && !cur_mod <> fn.fmod && not (objects_path a)
         && Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g (objects_variant fn.name)) <> None ->
    (* the list first, once, then by its name *)
    bind_first ~always:true fs "heap" loc (check_expr fs a) (fun x ->
        match x.e with
        | Local v -> Hashtbl.replace fs.local_names v.vname (); generic_call fs loc fn (a_name v.vname a.loc :: rest) kws
        | _ -> assert false)
  | _ ->
  match objects_function fs fn args with
  | Some by ->
    let less = { U.arg = Some "less"; value = order_lambda loc A.Lt; kloc = loc } in
    generic_call fs loc by args (kws @ [ less ])
  | None ->
  let args, kws = std_counted_args loc fn args kws in
  let tys, xs, order, ret = infer_generic fs ~home:fn.fmod loc fn.name fn.fast.type_params fn.fsig.params fn.fsig.ret args kws in
  mk (Call (Generic (fn, tys), xs, order)) ret loc

and std_counted_args loc (fn : func) (args : U.expr list) kws =
  let spread = List.exists (fun (a : U.expr) -> match a.desc with U.Starred _ -> true | _ -> false) args in
  match (Stdmods.is_std_module fn.fmod, fn.fmod, fn.name) with
  | true, "functools", "reduce" ->
    let initial, kws = List.partition (fun (k : U.keyword) -> k.arg = Some "initial") kws in
    let args = args @ List.map (fun (k : U.keyword) -> k.value) initial in
    let n = List.length args in
    if not spread && n > 3 then
      error loc "reduce() takes at most 3 arguments (%d given): CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"reduce\" matches)" n;
    (args, kws)
  | true, "itertools", "islice" ->
    let n = List.length args in
    if not spread && kws = [] && n < 2 then
      error loc "islice expected at least 2 arguments, got %d: CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"islice\" matches)" n;
    if not spread && kws = [] && n > 4 then
      error loc "islice expected at most 4 arguments, got %d: CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"islice\" matches)" n;
    (args, kws)
  | _ -> (args, kws)

and infer_generic fs ?home ?(method_ = false) ?(ctor = false) loc name (tps : A.type_param list) (params : param list) (fret : ty) (args : U.expr list) kws =
  let args = spread_literals args in
  let n = List.length params in
  let npos = List.length (List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params) in
  let vararg = List.find_index (fun p -> p.pkind = VarArgs) params in
  if vararg = None && List.length args > npos then error loc "%s takes %d argument(s), not %d" name npos (List.length args);
  (* each argument with its parameter, in source order: a value for it, one item of *args
     (`Item) or a list or tuple spread into *args (`Spread) *)
  let positional = List.mapi (fun j (a : U.expr) ->
      match a.desc with
      | U.Starred s when j >= npos && vararg <> None -> (Option.get vararg, s, `Spread)
      | U.Starred s -> error s.loc "a * argument filling parameters by position in a call of the generic function %s is not supported yet" name
      | _ when j < npos -> (j, a, `One)
      | _ -> (Option.get vararg, a, `Item)) args in
  let given = positional @ List.map (fun (k : U.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some kn -> (
        match List.find_index (fun p -> p.pname = kn && p.pkind <> VarArgs) params with
        | Some i ->
          if (List.nth params i).pkind = PosOnly then error k.kloc "%s is a positional-only parameter: pass it by position" kn;
          (i, k.value, `One)
        | None -> error k.kloc "unexpected keyword argument %s" kn)) kws in
  List.iteri (fun j (i, (a : U.expr), how) ->
      if how = `One && List.exists (fun (i', _, _) -> i' = i) (List.filteri (fun j' _ -> j' < j) given) then
        error a.loc "argument %s given twice" (List.nth params i).pname) given;
  pctx.generic_count <- pctx.generic_count + 1;
  (* fresh names, which cannot meet the caller's own type parameters *)
  let names = List.map (fun (t : A.type_param) -> t.tname) tps in
  let fresh = List.map (fun n -> (n, n ^ "'" ^ string_of_int pctx.generic_count)) names in
  let rec rename = function
    | TVar n -> TVar (match List.assoc_opt n fresh with Some m -> m | None -> n)
    (* a generic class's constructor: the class itself in its parameters (Node[T] | None in
       Node's own __init__) is its instance at the fresh names, which the arguments bind *)
    | TClass g when g.origin = None && g.tparams == tps -> TClass (instantiate g (List.map (fun (_, m) -> TVar m) fresh))
    | t -> map_ty rename t in
  let bound : (string * ty) list ref = ref [] in
  let bounds = type_param_bounds ?home (home_env fs home) tps in
  (* a constrained type parameter given a bool and an int (or an int and a float) takes their
     join where it meets the constraints, as mypy solves it: and_(True, 1) is an int *)
  let tower = function TBool -> Some 0 | TInt -> Some 1 | TFloat -> Some 2 | _ -> None in
  let tower_param m = match List.find_opt (fun (_, m') -> m' = m) fresh with
    | Some (orig, _) -> (match List.assoc_opt orig bounds with Some (TConstraints _) -> true | _ -> false)
    | None -> false in
  let open_ t = List.exists (fun (_, m) -> mentions_var m t) fresh in
  let rec subst = function
    | TVar n as t when List.exists (fun (_, m) -> m = n) fresh -> (match List.assoc_opt n !bound with Some b -> b | None -> t)
    (* T | None with T bound to a union (int | str, int | None): one union of all the members,
       as Python's union is flat (a nested one would be a variant of a variant) *)
    | TUnion ts ->
      let ts' = List.map subst ts in
      (* a member substituted: the union written anew (Node | None is a null pointer) *)
      if not (List.for_all2 (==) ts ts') && not (List.exists open_ ts') then Types.union_ty loc (List.map (fun t -> (loc, t)) ts')
      else TUnion ts'
    | t -> map_ty subst t in
  (* C[T] | None given a C[int] (not an optional or None): T from the C[int] *)
  let rec unify (a : U.expr) p t =
    let p = match p with TMaybe p when open_ p -> or_none p | p -> p in
    match (p, t) with
    | TOptional p, t when open_ p && (match t with TOptional _ | TNone -> false | _ -> true) -> unify a p t
    | TOptional p, TNone when open_ p -> ()   (* None: tells nothing of T *)
    (* the same through a union with None (T | None, list[T] | None): the argument binds the
       member that is not None; None binds nothing; a union with None, its other members *)
    | TUnion ps, t when open_ p && List.mem TNone ps -> (
      match List.filter (fun q -> q <> TNone) ps, t with
      | [ _ ], TNone -> ()
      | [ q ], TUnion us when List.mem TNone us -> (
        match List.filter (fun u -> u <> TNone) us with
        | [ u ] -> unify a q u
        | [] -> unify_ a p t
        | us -> unify a q (Types.union_ty a.loc (List.map (fun u -> (a.loc, u)) us)))   (* int | str | None: T = int | str *)
      | [ q ], (TOptional u) -> unify a q u
      | [ q ], t -> unify a q t
      | qs, t -> unify_members a p qs t)
    | TTupleOf p, TTuple (_ :: _ as us) when open_ p -> List.iter (unify a p) us   (* (1, 2) for a tuple[T, ...] *)
    | TUnion ps, t when open_ p -> unify_members a p ps t
    | _ -> unify_ a p t
  (* `S | Pattern[S]`: each member of the argument's type against the member of its shape, else
     against the type parameter *)
  and unify_members (a : U.expr) p ps t =
    let us = match t with TUnion us -> us | TOptional u -> [ u; TNone ] | t -> [ t ] in
    let shaped q u = match (q, u) with
      | TClass { origin = Some g; _ }, TClass j -> generic_of j == g
      | TFunc (qs, _), TFunc (us, _) -> List.length qs = List.length us
      | (TList _, TList _ | TDict _, TDict _ | TSet _, TSet _ | TTuple _, TTuple _) -> true
      | TVar _, _ -> false
      | q, u -> not (open_ q) && assignable ~target:q u in
    List.iter (fun u ->
        if u <> TNone then
          match List.find_opt (fun q -> shaped q u) ps, List.find_opt (function TVar _ as q -> open_ q | _ -> false) ps with
          | Some q, _ -> unify a q u
          | None, Some q -> unify a q u
          | None, None -> unify_ a p t) us
  and unify_ (a : U.expr) =
    Types.unify ~unknown:(fun n -> List.exists (fun (_, m) -> m = n) fresh)
      ~bind:(fun n t ->
          match List.assoc_opt n !bound with
          | None -> if t = TNone then error a.loc "None cannot tell the type of %s" (ty_name (TVar n)); bound := (n, t) :: !bound
          | Some b when equal_ty b t -> ()
          | Some b when tower_param n && tower b <> None && tower t <> None ->
            if compare (tower t) (tower b) > 0 then bound := (n, t) :: List.remove_assoc n !bound
          | Some b -> error a.loc "expected %s, got %s" (ty_name b) (ty_name t))
      ~leaf:(fun p t ->
          (* a list or a dict of no known type in dynamic code: its items are Anys *)
          let items = match p with TList (TVar n) | TDict (TStr, TVar n) when t = TAny && dynamic_now () && not (tower_param n) && open_ p -> Some n | _ -> None in
          if Option.is_some items then
            let n = Option.get items in
            (if not (List.mem_assoc n !bound) then bound := (n, TAny) :: !bound)
          else if not (open_ p) && not (assignable ~target:p t) then error a.loc "expected %s, got %s" (ty_name p) (ty_name t)
          else if open_ p then error a.loc "expected %s, got %s" (ty_name (subst p)) (ty_name t)) in
  let item_ty = function TTupleOf t -> t | t -> t in
  (* a value of dynamic code for an Iterable parameter of a standard module: iter() of it, as CPython's function calls it. (Not a list
     of its items: something else may hold the iterator, and go on where the function stopped; or it has no end.) *)
  let any_items loc x = dyn "iter" (TIter TAny) loc [ x ] in
  (* a lambda whose parameter types are still open, or a generic function given as a value, is
     checked after the other arguments, which may fix them (takewhile(lambda x: x < 5, xs)); the
     arguments keep their order otherwise *)
  let pt_of i how =
    let p = List.nth params i in
    match rename (if how = `One then p.pty else item_ty p.pty) with
    | TVar m when tower_param m -> TVar m   (* stays open: a later argument may widen it *)
    | t -> subst t in
  let generic_fn n = match lookup_local fs n, global_of fs n with
    | None, Some (GFunc { fast = { type_params = _ :: _; _ }; _ }) -> true | _ -> false in
  (* a class for a Callable parameter (defaultdict(int, ...)): what it makes, where that is known *)
  let class_fn n pt = match pt with
    | (TFunc (ps, r) | TOptional (TFunc (ps, r))) when class_as_callable fs n ->
      let made = match n with
        | "int" -> Some TInt | "float" -> Some TFloat | "str" -> Some TStr | "bool" -> Some TBool
        | _ -> (match global_of fs n with Some (GClass c) when c.tparams = [] -> Some (TClass c) | _ -> None) in
      (match made with Some t when open_ r && not (List.exists open_ ps) -> Some (TFunc (ps, t)) | _ -> Some pt)
    | _ -> None in
  let later (_, (i, (a : U.expr), how)) = (match a.desc with
      | U.Name (n, _) when class_fn n (pt_of i how) <> None -> open_ (pt_of i how)
      | U.Lambda _ -> open_ (pt_of i how)
      | U.Name (n, _) -> generic_fn n && open_ (pt_of i how)   (* a generic function as a value: reduce(operator.add, xs) *)
      | _ -> false) in
  let numbered = List.mapi (fun j g -> (j, g)) given in
  let first, rest = List.partition (fun g -> not (later g)) numbered in
  let checked = List.map (fun (j, (i, (a : U.expr), how)) -> (j, (
      let pt = pt_of i how in
      let a = match pt with
        | (TIter _ | TOptional (TIter _)) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home -> enum_as_list fs a
        | TList _ when how = `One && Option.fold ~none:false ~some:(fun m -> Dynamic.chooses m name) home -> Dynamic.of_sequence a
        | _ -> a in
      (* an open type guides only a lambda (its parameter types); other values give theirs *)
      let x = match (a.desc, how) with
        (* (and a standard module's function given a range or a tuple display: random.sample(range(100), 5)) *)
        | _ when (ctor || method_ || (match a.desc with U.Call ({ desc = U.Name ("range", _); _ }, _, []) -> builtin_name fs "range" | U.Tuple _ -> true | _ -> false))
                 && how = `One && Dunders.iterable_param pt <> None && Option.fold ~none:false ~some:Stdmods.is_std_module home
                 (* (a list of ints for an Iterable[float]: converted below) *)
                 && not (Dunders.iterable_param pt = Some TFloat && match a.desc with U.List _ -> not ctor | _ -> false) ->
          let t = Option.get (Dunders.iterable_param pt) in
          iterable_arg fs ~whole:ctor ~open_:(open_ t) t a
        | U.Lambda _, _ -> check_expr fs ~expected:pt a
        | U.Name (n, _), `One when class_fn n pt <> None -> check_expr fs ?expected:(class_fn n pt) a
        | U.Name (n, _), `One when generic_fn n && not (open_ pt) -> check_expr fs ~expected:pt a
        | _, `Spread -> check_expr fs a
        | _ -> if open_ pt then callable_wanted fs ~expected:pt (check_expr fs a) else check_expr fs ~expected:pt a in
      (* a `T | Any` (Hir.TMaybe): that type for a type parameter that may be any; a T where the
         parameter's bound or constraints, or its form, have no place for None *)
      let x = match pt with
        | TVar m when maybe_none x && open_ pt
                      && not (List.exists (fun (orig, fresh) -> fresh = m && List.mem_assoc orig bounds) fresh) -> unwiden x
        | _ when maybe_none x && open_ pt && not (takes_none pt) ->
          settle (Raises (Printf.sprintf "expected %s, got NoneType" (match x.e with Widen { ty = TMaybe t; _ } -> ty_name t | _ -> ty_name pt))) x
        | _ -> x in
      (* an Iterable[T] parameter of a standard module: a list's, a tuple's or a str's iterator *)
      let x = match (pt, x.ty) with
        | TIter TAny, (TList t | TTupleOf t) when dynamic_now () && how <> `Spread && t <> TAny -> any_items a.loc (to_any a.loc x)
        | TIter TAny, (TTuple _ | TStr) when dynamic_now () && how <> `Spread -> any_items a.loc (to_any a.loc x)
        | TOptional (TIter TFloat), TList (TInt | TBool) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          (* (random.choices' weights given as ints: a copy of them as floats) *)
          fst (iter_source fs (call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "snakehead::list_as_floats")) (TList TFloat) x.loc [ x ]))
        | (TIter _ | TOptional (TIter _)), (TList _ | TTupleOf _ | TStr) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          fst (iter_source fs x)
        (* (wait() and as_completed() of a dict's keys or a set: CPython makes a set of them itself) *)
        | TIter _, (TDict _ | TSet _) when how <> `Spread && Option.bind home (Hashtbl.find_opt mod_pynames) = Some "concurrent.futures._base" ->
          fst (iter_source fs (dict_keys_list x))
        | TIter _, TClass _ when how <> `Spread && Dunders.find x.ty "__iter__" <> None && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          fst (iter_source fs x)
        | TIter _, TAny when dynamic_now () && how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          any_items a.loc x
        | _ -> x in
      (* an i32 for a T: T is i32, where T may be one (not of a list of types without it, such as (int, float)) *)
      let x = match rename (List.nth params i).pty, x.e with
        | TVar m, Widen { ty = TFixed _ as t; _ } when how = `One
            && (match Option.bind (List.find_opt (fun (_, m') -> m' = m) fresh) (fun (orig, _) -> List.assoc_opt orig bounds) with
                | None | Some TOrdered -> true
                | Some (TConstraints cs) -> List.exists (equal_ty t) cs
                | Some (TBound _) -> false) -> unwiden x
        | _ -> x in
      (* a Thread's target (stdlib/threading.py's _call1 and the others, Syntax.Threads): what it
         returns is dropped, as CPython drops it *)
      let x = match x.ty with
        | TFunc (ps, _) when i = 0 && home = Some "threading" && String.starts_with ~prefix:"_call" name -> { x with ty = TFunc (ps, TNone) }
        (* a thread pool's, whose Future is then a Future[Any] that gives None (None is no type argument yet) *)
        | TFunc (ps, TNone) when i = 1 && !cur_mod <> Option.value home ~default:!cur_mod && Option.bind home (Hashtbl.find_opt mod_pynames) = Some pool_module ->
          Type_args.note ps;   (* as a call of the program's does *)
          let given = mk (Call ((match pool_function a.loc (Option.get home) "_none" (List.length ps) with
              | { fast = { type_params = []; _ }; _ } as f -> Func f | f -> Generic (f, ps)), [ x ], [ 0 ])) (TFunc (ps, TAny)) a.loc in
          given
        | _ -> x in
      (match how with
       | `Spread -> (
         match x.ty with
         | TList u | TTupleOf u -> if open_ pt then unify a pt u
         | TTuple us -> if open_ pt then List.iter (unify a pt) us
         | t -> error a.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t))
       | _ -> if open_ pt then unify a pt x.ty);
      (i, (a, x, how))))) (first @ rest) in
  let checked = List.map snd (List.sort (fun (j, _) (k, _) -> compare j k) checked) in
  let tys = List.map (fun (_, m) ->
      match List.assoc_opt m !bound with
      | Some t -> t
      | None when dynamic_now () -> TAny   (* (queue.Queue()) *)
      | None -> error loc "the type of %s could not be inferred from the arguments" (List.assoc m (List.map (fun (a, b) -> (b, a)) fresh))) fresh in
  (* bounds and constraints: what a call binds a type parameter to must meet them *)
  List.iter2 (fun (orig, _) t ->
      match List.assoc_opt orig bounds with
      | Some (TBound (TClass p)) when is_protocol p && t = TAny ->
        error loc "an Any value where %s is expected: an Any cannot become a Protocol (isinstance() with one is not supported); narrow it to a class first" p.cname
      | Some (TBound (TClass p)) when is_protocol p && not (satisfies t (TBound (TClass p))) ->
        error loc "%s does not conform to the Protocol %s: %s" (ty_name t) p.cname
          (match class_of_value t with
           | Some c -> Option.value (conform_error c p) ~default:"its members differ"
           | None -> "it is not a class")
      | Some b when not (satisfies t b) ->
        error loc "%s would be %s, which does not meet its %s" orig (ty_name t)
          (match b with
           | TBound b -> "bound " ^ ty_name b
           | TConstraints cs when Types.is_numeric cs -> "bound Numeric (int, float, the fixed-width ints i8 ... u64, decimal.Decimal and fractions.Fraction)"
           | TConstraints cs -> "constraints (" ^ String.concat ", " (List.map ty_name cs) ^ ")"
           | TOrdered -> "bound Ordered (int, float, str, bool, fixed-width numbers, tuples of int, float, str and bool, and classes with __lt__, __le__, __gt__ and __ge__)")
      | _ -> ()) fresh tys;
  Type_args.note tys;
  let slots = Array.make n None in
  let pack = ref [] in
  List.iter (fun (i, ((a : U.expr), (x : expr), how)) ->
      let pt = subst (rename (List.nth params i).pty) in
      match how with
      | `One ->
        (* a standard function's constrained parameter joined to int or float: a bool or an int
           argument is converted as a standard module's argument is (std_float) *)
        let x = match (rename (List.nth params i).pty, pt) with
          | TVar m, (TInt | TFloat) when tower_param m && Option.fold ~none:false ~some:Stdmods.is_std_module home -> std_float fs pt x
          (* a user function's: the bool is converted too (an int is, for a float, by expect_ty),
             with the warning of an int where a float is expected (SPEC.md 8.1 item 14): CPython keeps the bool *)
          | TVar m, (TInt | TFloat) when tower_param m && x.ty = TBool ->
            Syntax.Diag.warn Syntax.Diag.Diff x.loc ~hint:"write int(x) where the bool becomes a number"
              "a bool given to a constrained type parameter that also takes a number is converted to one, which prints as 1 or 0 (CPython keeps the bool)";
            std_float fs pt x
          | _ -> x in
        let p = List.nth params i in
        slots.(i) <- Some (into ?who:(param p.pvar) (hinted_var p.pvar && not (has_type_var p.pty)) (fun () -> expect_ty a.loc ~target:pt x))
      | `Item -> pack := (expect_ty a.loc ~target:(item_ty pt) x, false) :: !pack
      | `Spread ->
        let t = item_ty pt in
        (match x.ty with
         | TList u | TTupleOf u when spreads_as t u -> ()
         | TTuple us when List.for_all (spreads_as t) us -> ()
         | _ -> error a.loc "a %s spread into *args, whose items are of type %s" (ty_name x.ty) (ty_name t));
        pack := (x, true) :: !pack) checked;
  (* the order of evaluation: *args where its first item is *)
  let order = ref [] in
  List.iter (fun (i, (_, _, how)) -> if how = `One || not (List.mem i !order) then order := i :: !order) checked;
  (match vararg with
   | Some vi -> slots.(vi) <- Some (pack_args (subst (rename (List.nth params vi).pty)) loc (List.rev !pack))
   | None -> ());
  let xs = List.mapi (fun i p ->
      match slots.(i) with
      | Some x -> (if not (List.mem i !order) then order := i :: !order); x
      | None -> (
        match p.pdefault with
        | Some ({ e = (None_ | ToUnion (_, { e = None_; _ })); _ } as d) when has_type_var p.pty ->
          (* None for a `T | None` parameter: of the type this call gives it *)
          order := i :: !order;
          expect_ty loc ~target:(subst (rename p.pty)) (mk None_ TNone d.loc)
        | Some d ->
          order := i :: !order;
          (* a constrained parameter's default, of the type this call gives it (Decl.signature) *)
          let t = subst (rename p.pty) in
          if has_type_var p.pty && not (has_type_var t) && not (equal_ty d.ty t) then
            (* (of a standard module, whose text says so: no warning at the caller's file) *)
            if t = TFloat && d.ty = TInt && Option.fold ~none:false ~some:Stdmods.is_std_module home then mk (ToFloat d) TFloat d.loc
            else expect_ty loc ~target:t d
          else d
        | None -> error loc "missing %sargument %s" (if p.pkind = KwOnly then "keyword-only " else "") p.pname)) params in
  let ret = subst (rename fret) in
  (* a type parameter used as a dict key or set element must be hashable where it is called *)
  List.iter (fun (p : param) -> check_keys loc (subst (rename p.pty))) params;
  (tys, xs, List.rev !order, ret)

and implicit_args ?(fkey = "") ?(body = []) fs loc name (params : param list) (args : U.expr list) (kws : U.keyword list) : ty list =
  (* *args and **kwargs: a tuple and a dict of the type a hint gives their items, which are checked here *)
  let is k p = p.pkind = k in
  List.iter (fun p ->
      if (is VarArgs p || is KwArgs p) && Implicit.is_placeholder (match p.pty with TTupleOf t | TDict (_, t) -> t | t -> t) then begin
        into ?who:(param p.pvar) false suspect;
        error loc "the types of the arguments in %s of %s are not inferred: add a hint to it" p.pname name
      end) params;
  let positional = List.filter (fun p -> not (is VarArgs p || is KwArgs p || is KwOnly p)) params in
  let n = List.length positional in
  let vararg = List.find_opt (is VarArgs) params and kwarg = List.find_opt (is KwArgs) params in
  let item p (a : U.expr) = match p.pty with
    | TTupleOf t | TDict (_, t) -> ignore (expect_ty a.loc ~target:t (check_expr fs ~expected:t a))
    | _ -> () in
  (match vararg with
   | Some p -> List.iteri (fun i (a : U.expr) -> if i >= n then match a.desc with U.Starred _ -> () | _ -> item p a) args
   | None -> if List.length args > n then error loc "%s takes %d argument(s), not %d" name n (List.length args));
  List.iter (fun (a : U.expr) -> match a.desc with
      | U.Starred _ -> error a.loc "a * argument in a call of %s, whose types are inferred, is not supported: add hints to %s" name name
      | _ -> ()) args;
  List.iter (fun (k : U.keyword) -> match k.arg with
      | Some kn when not (List.exists (fun p -> p.pname = kn && not (is VarArgs p || is KwArgs p)) params) ->
        (match kwarg with Some p -> item p k.value | None -> error k.kloc "unexpected keyword argument %s" kn)
      | _ -> ()) kws;
  List.mapi (fun i p ->
      if is VarArgs p || is KwArgs p then p.pty else
      let given = match if i < n then List.nth_opt args i else None with
        | Some a -> Some a
        | None -> Option.map (fun (k : U.keyword) -> k.value) (List.find_opt (fun (k : U.keyword) -> k.arg = Some p.pname) kws) in
      match given with
      | Some a when Implicit.is_placeholder p.pty && fkey <> "" && empty_container a && not (nones a)
                    && (match a.desc with U.Call ({ desc = U.Name (n, _); _ }, _, _) -> builtin_name fs n | _ -> true) -> (
        (* an empty container: its type from another call of the function *)
        let k = "arg@" ^ fkey ^ "#" ^ string_of_int i in
        match Implicit.find_partial k with
        | Some text -> let t = parse_ty ~at:a.loc fs.menv text in ignore (check_expr fs ~expected:t a); t
        | None ->
          let other = List.find_map (fun (inst : Implicit.inst) ->
              if inst.done_ then
                match List.nth_opt inst.args i with Some (_, (TList _ | TDict _ | TSet _ as t)) -> Some t | _ -> None
              else None) (Option.value (Hashtbl.find_opt Implicit.done_of fkey) ~default:[]) in
          match other with
          (* (a type that names one not known yet: its number is of this run alone, so what follows is that of starting over) *)
          | Some t when !Implicit.local && Implicit.mentions_placeholder t -> raise Implicit.Endless
          | Some t -> Implicit.set_partial k (ty_name t); ignore (check_expr fs ~expected:t a); t
          (* (one that calls itself: what its body puts into it, as with a name's `xs = []`; no name here for a hint) *)
          | None when calls_itself name body ->
            (match partial_value fs a ~key:k ~stmt:a.loc ~target:"" with
             | Some x -> x.ty
             | None -> error a.loc "cannot infer the type of the empty container passed to %s" name)
          | None ->
            Hashtbl.replace Implicit.wanted (fkey, i) k;
            Implicit.wait k;
            error a.loc "an empty container passed to %s: its type comes from another call of %s with a value" name name)
      | _ when Implicit.is_placeholder p.pty && fkey <> "" && (match p.pdefault with Some d -> (unwiden d).ty = TNone | None -> false) -> (
        (* a parameter whose default is None: T | None, T from the calls that pass a value (a
           partial type, as `x = None` is) *)
        let k = "param@" ^ fkey ^ "#" ^ string_of_int i ^ ":" ^ p.pname in
        let given_ty = Option.map (fun a -> (unwiden (check_expr fs a)).ty) given in
        let recorded = Option.map (parse_ty ~at:loc fs.menv) (Implicit.find_partial k) in
        (match given_ty with
         | Some t when t <> TNone && not (Implicit.mentions_placeholder t) -> (
           let j = match recorded with Some r -> Implicit.join r t | None -> Implicit.join TNone t in
           match j with
           | Some j when (match recorded with Some r -> not (equal_ty r j) | None -> true) ->
             Implicit.set_partial k (ty_name j);
             (* (with a dynamic module the run goes on, to settle others too) *)
             if mixed_now () then (Implicit.settled_some := true; raise Implicit.Settled);
             Implicit.settled_fields k j;
             Implicit.changed k
           | Some _ -> ()
           | None -> error loc "cannot infer one type for parameter %s of %s: %s and %s; add a hint" p.pname name
                       (ty_name (Option.value recorded ~default:TNone)) (ty_name t))
         | _ -> ());
        match recorded with
        | Some r -> r
        | None -> Implicit.wait k; Implicit.partial_var k "none")
      | Some a when Implicit.is_placeholder p.pty -> (unwiden (check_expr fs a)).ty
      | Some a -> ignore (expect_ty a.loc ~target:p.pty (check_expr fs ~expected:p.pty a)); p.pty
      | None -> (
        match p.pdefault with
        (* (computed where the def runs: the type of the variable that holds it, Def_defaults) *)
        | Some { e = Local { vglobal = Some m; vname; _ }; _ } when Implicit.is_placeholder p.pty && Def_defaults.is_hidden vname -> (
          let globals = Hashtbl.find_opt pctx.module_globals m in
          (* (while the module's statements are checked, their variables are its scope's) *)
          let var = match !top_scope, globals with
            | Some t, Some g when t.menv.globals == g && Hashtbl.mem t.vars vname -> Hashtbl.find_opt t.vars vname
            | _ -> (match Option.bind globals (fun g -> Hashtbl.find_opt g vname) with Some (GVar v) -> Some v | _ -> None) in
          match var with
          | Some v when not (Implicit.is_placeholder v.vty) -> v.vty
          | _ -> error loc "the type of the default value of %s of %s is not known yet here" p.pname name)
        | Some d -> if Implicit.is_placeholder p.pty then (unwiden d).ty else p.pty
        | None -> error loc "%s() is missing an argument for %s" name p.pname)) params

and template_instance loc ~fkey ~name ~menv ~mod_name ~(self_cls : cls option) ~in_init ~(body : U.stmt list) ~(params : param list) ~is_gen ?declared ?no_vote (tys : ty list) : ty =
  let key = fkey ^ "(" ^ String.concat ", " (List.map ty_name tys) ^ ")" in
  Implicit.note_called fkey;
  if Anys.lost ("result:" ^ key) then error loc "%s" Anys.cascade;
  match Hashtbl.find_opt Implicit.instances key with
  | Some ({ done_ = true; ret = Some r; _ } as i) -> Implicit.note_caller i; r
  | Some _ -> (
    match Implicit.find_guess key with
    | Some text -> parse_ty ~at:loc menv text
    (* (a procedure on a cycle of calls: no `return x` in it, whatever the calls give) *)
    | None when not is_gen && not (gives_value body) -> TNone
    | None -> raise (Implicit.Pending key))
  | None -> (
    match reuse_instance key with
    | Some r -> r
    | None when not !Implicit.recording -> fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~self_cls ~in_init ~body ~params ~is_gen ?declared ?no_vote tys
    | None ->
      let rec attempt () =
      let fr = Implicit.push_frame () in
      let mark = reuse_mark () and order0 = !Implicit.order in
      let r = (try fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~self_cls ~in_init ~body ~params ~is_gen ?declared ?no_vote tys
               with ex -> Implicit.pop_frame fr; raise ex) in
      Implicit.pop_frame fr;
      record_instance key fr ~mark ~order0 r;
      r in
      (* (a record that its check read is settled: checked again with it) *)
      let from = Implicit.start () in
      let rec settled () = try attempt () with Implicit.Again i when i.key = key ->
        i.given_up <- true;
        Hashtbl.remove Implicit.instances key; Implicit.start_again from; settled () in
      settled ())

and calls_itself name (body : U.stmt list) =
  let rec expr (e : U.expr) = (match e.desc with
      | U.Call ({ desc = U.Name (n, _) | U.Attribute (_, n); _ }, _, _) -> n = name
      | _ -> false) || List.exists expr (W.children e) in
  let rec stmt (s : U.stmt) = List.exists expr (W.own_exprs s) || List.exists (List.exists stmt) (W.blocks s) in
  List.exists stmt body

and gives_value (body : U.stmt list) =
  let rec returns (s : U.stmt) = match s.s with
    | U.Return (Some { desc = U.Constant A.None_; _ }) -> false
    | U.Return (Some _) -> true
    | U.FunctionDef _ | U.ClassDef _ -> false
    | _ -> List.exists (List.exists returns) (W.blocks s) in
  List.exists returns body || (match List.rev body with { U.s = U.Raise _; _ } :: _ -> true | _ -> false)

and known_part fs (e : U.expr) : ty option =
  let some_of xs = List.find_map (known_part fs) xs in
  match (unwiden (check_expr fs e)).ty with
  | t -> if Implicit.mentions_placeholder t || t = TNone then None else Some t
  | exception (Implicit.Pending _ | Syntax.Diag.Error _ | Implicit.Unfilled _) -> (
    match e.desc with
    | U.IfExp (_, a, b) -> some_of [ a; b ]
    | U.BoolOp (_, xs) -> some_of xs
    | U.BinOp (a, (A.Add | A.Sub | A.Mult | A.BitOr | A.BitAnd | A.BitXor), b) -> some_of [ a; b ]
    | U.UnaryOp ((A.USub | A.UAdd | A.Invert), a) -> known_part fs a
    | U.Call ({ desc = U.Name (("max" | "min" | "abs"), _); _ }, xs, []) -> some_of xs
    | _ -> None)

and fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~(self_cls : cls option) ~in_init ~(body : U.stmt list) ~(params : param list) ~is_gen ?declared ?(no_vote = fun () -> None) (tys : ty list) : ty =
    if endless ~key fkey tys then no_end loc name;
    let i = { Implicit.key; serial = Implicit.serial (); shape = lazy (Implicit.unnumbered key); fkey; args = List.map2 (fun p t -> (p.pname, t)) params tys; call_line = loc.A.line; binding = (if mixed_now () && declared = Some TAny then declared else None);
              ret = None; done_ = false; skipped = false; yields = None; partials = Hashtbl.create 2; before = !Implicit.left_out; left = false; given_up = false; callers = [] } in
    Implicit.note_caller i;
    Implicit.checks_one i.key;
    if List.exists Implicit.mentions_placeholder tys then Implicit.passing := i :: !Implicit.passing;
    Hashtbl.replace Implicit.instances key i;
    Implicit.order := i :: !Implicit.order;
    let ps = List.map2 (fun p t -> { p with pty = t; pvar = new_var p.pname t; pdefault = None }) params tys in
    let retv = Implicit.fresh_var "r" (Implicit.PRet i) in
    let gen = if is_gen then Some (Implicit.fresh_var "y" (Implicit.PYield i)) else None in
    let ret = match gen with Some y -> TIter y | None -> retv in
    let saved_stack = !Implicit.stack and saved_cls = fctx.cls and saved_mod = !cur_mod in
    Implicit.stack := i :: saved_stack;
    let restore () = Implicit.stack := saved_stack; fctx.cls <- saved_cls; enter_mod saved_mod in
    (try
       enter_mod mod_name;
       if self_cls <> None then fctx.cls <- self_cls;
       (* (a method's binding is set by its caller, instantiate_method) *)
       with_binding (if self_cls = None then function_binding params else fctx.binding) @@ fun () ->
       let fs' = make_scope ~function_scope:true menv ~self_cls ~ret ~in_init ~gen_elt:gen ps body in
       (match self_cls with Some c when in_init -> init_shape c body | _ -> ());
       ignore (with_body_context menv [] (fun () -> share_targets (check_block fs' body)));
       if i.binding = None && not i.skipped then i.binding <- no_vote ()
     with ex ->
       (* (an error in the body is one of its module's file) *)
       let file = !Syntax.Diag.file in
       restore (); Hashtbl.remove Implicit.instances key;
       (match ex with Implicit.Again _ -> i.given_up <- true | _ -> ());
       (match ex with Syntax.Diag.Error _ -> Syntax.Diag.file := file | _ -> ());
       raise ex);
    restore ();
    if Anys.lost ("result:" ^ key) then error loc "%s" Anys.cascade;
    let result = match gen with
      | Some _ -> (match i.yields with Some y -> TIter y | None -> error loc "cannot infer what %s yields: add a hint, e.g. `-> Iterator[int]`" name)
      | None -> (match i.binding with Some t -> t | None -> TNone) in
    (* (it is checked again with the guess, and so is what read it. One that names a type which waits for a record has that one's
       number in this run, which only a run from the start gives again) *)
    let guessed t =
      Implicit.set_guess key (ty_name t);
      if Implicit.mentions_placeholder t then raise Implicit.Restart else Implicit.changed ~stack:(i :: !Implicit.stack) key in
    if i.skipped then begin
      match i.binding with
      | Some t when Implicit.find_guess ~by:i key <> Some (ty_name t) -> guessed t
      | Some _ -> error loc "cannot infer the result of %s: its recursive calls do not settle; add a hint" name
      | None when Implicit.find_guess ~by:i key = None && Hashtbl.mem Implicit.parts key -> guessed (Hashtbl.find Implicit.parts key)
      | None -> error loc "cannot infer the result of %s: every return waits on a recursive call; add a hint, e.g. `-> int`" name
    end;
    (match Implicit.find_guess ~by:i key with
     (* (a result that holds the last guess gains a level each run, without end: each run slower than the last) *)
     | Some text when text <> ty_name result && type_depth result > 32 ->
       error loc "cannot infer the result of %s: its recursive calls do not settle; add a hint" name
     | Some text when text <> ty_name result -> guessed result
     | _ -> ());
    i.ret <- Some result;
    i.done_ <- true;
    Implicit.note_done_of i;
    Implicit.finished i;
    (* an empty container waiting for this function's parameter type *)
    List.iteri (fun k t ->
        match (Hashtbl.find_opt Implicit.wanted (fkey, k), t) with
        | Some rk, (TList _ | TDict _ | TSet _) when not (Implicit.mem_partial rk) ->
          Implicit.set_partial rk (ty_name t); Implicit.changed ~use:false rk
        | _ -> ()) tys;
    result

and implicit_call fs loc (fn : func) args kws =
  let tys = implicit_args ~fkey:(fn.fmod ^ "." ^ fn.name) ~body:(body_of fn.fast) fs loc fn.name fn.fsig.params args kws in
  let r = template_instance loc ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv:(module_menv fs fn.fmod) ~mod_name:fn.fmod ~self_cls:None
      ~in_init:false ~body:(body_of fn.fast) ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret tys in
  mk (Call (Func fn, [], [])) r loc

and instantiate_method fs loc (m : meth) tys =
  let c = m.mcls in
  let md = (generic_of c).cmod in
  with_method m @@ fun () -> with_binding (method_binding m) @@ fun () ->
  with_self_type (m.mname <> "__init__" && signature_names_self m.msig) @@ fun () ->
  template_instance loc ~fkey:(md ^ "." ^ c.cname ^ "." ^ m.mname) ~name:(c.cname ^ "." ^ m.mname)
    ~menv:(module_menv fs md) ~mod_name:md ~self_cls:(Some c) ~in_init:(m.mname = "__init__") ~body:(body_of m.mast)   (*T*)
   
    ~params:m.msig.params ~is_gen:false ~declared:m.msig.ret ~no_vote:(fun () -> given_by_family fs loc m tys) tys

and check_function menv (f : func) : stmt list =
  with_binding (function_binding f.fsig.params) @@ fun () ->
  (* (a generator method's function: Decl gave its self the type) *)
  let of_class = match f.fsig.params with
    | { pname; pty = TClass ({ cself = true; _ } as s); _ } :: _ when pname = "self" || pname = Hidden.class_object -> Some (generic_of s)
    | _ -> None in
  let saved_cls = fctx.self_of in
  if of_class <> None then fctx.self_of <- of_class;
  Fun.protect ~finally:(fun () -> fctx.self_of <- saved_cls) @@ fun () ->
  with_self_type (of_class <> None) @@ fun () ->
  match Stdmods.extern_of f with
  | Some info ->
    (* a function of the runtime's (Stdmods.externs): as a value, a function that calls it *)
    let loc = f.floc_ in
    let call = call_rt info f.fsig.ret loc (List.map (fun p -> mk (Local p.pvar) p.pty loc) f.fsig.params) in
    [ mk_stmt (if f.fsig.ret = TNone then ExprStmt call else Return (Some call)) loc ]
  | None ->
  let template () =
    let fs = make_scope ~function_scope:true menv ~self_cls:None ~ret:f.fsig.ret ~in_init:false ~gen_elt:f.generator
        f.fsig.params (body_of f.fast) in   (*T*)
    with_body_context menv f.fast.type_params (fun () -> share_targets (check_block fs (body_of f.fast))) in
  let bounds = type_param_bounds menv f.fast.type_params in
  let constrained = List.filter_map (fun (t : A.type_param) ->
      match List.assoc_opt t.tname bounds with Some (TConstraints ts) -> Some (t.tname, ts) | _ -> None) f.fast.type_params in
  (* the type parameters that are not constrained stay template parameters of every combination:
     C++ has no partial specialisation of a function template, so such a function is
     written as overloads (one per combination of the constrained ones) with these as template
     parameters, and the function template forwards to them (Lower.decls) *)
  let keep = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname constrained)) f.fast.type_params in
  let inside (l : A.loc) = l.line >= f.floc_.line && l.line <= f.floc_.end_line in
  if constrained = [] then template ()
  (* (the text of a body for a fixed width is C++'s own arithmetic, which is not that of its type) *)
  else if List.exists (fun (_, ts) -> Types.is_numeric ts) constrained then monomorphise menv f constrained keep
  else begin
    let saved = (mctx.closures, pctx.instances) in
    try Anys.tried template
    with Syntax.Diag.Error (l, _) when inside l ->
      mctx.closures <- fst saved; pctx.instances <- snd saved;
      monomorphise menv f constrained keep
  end

and monomorphise menv (f : func) (cs : (string * ty list) list) (keep : A.type_param list) : stmt list =
  check_combinations f.floc_ f.name cs;
  let instances = Numeric_args.each cs (OFunc f) (fun binding ->
      let rec subst = function TVar n when List.mem_assoc n binding -> List.assoc n binding | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) f.fsig.params in
      let fsig = { params; ret = subst f.fsig.ret } in
      (* a generator's element type (and an async def's awaitable) is per combination too *)
      let generator = Option.map subst f.generator in
      (* the type parameters' names read as their types in the body's annotations *)
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      let body = Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
          (fun () ->
             let fs = make_scope ~function_scope:true menv ~self_cls:None ~ret:fsig.ret ~in_init:false ~gen_elt:generator params (body_of f.fast) in   (*T*)
             with_body_context menv keep (fun () -> for_combination (fun () -> share_targets (check_block fs (body_of f.fast))))) in
      (* an unconstrained type parameter stays a template parameter of the combination *)
      let g = make_func ?fdoc:f.fdoc ?fcname:f.fcname ?generator ~fmod:f.fmod ~name:f.name ~fsig ~floc:f.floc_ ~body { f.fast with type_params = keep } in
      (List.map snd binding, g)) in
  Implicit.touch ();
  f.mono <- instances;
  Numeric_args.func_body f

and check_block fs (body : U.stmt list) = Crossing.ask fs (Block body) (fun () -> check_block_ fs body)

and check_block_ fs (body : U.stmt list) =
  match body with
  | [] -> []
  (* `if isinstance(x, str): return ...` in the body for T = str: what follows never runs *)
  | ({ s = U.If (test, b, _); _ } as s) :: _ :: _ when static_test fs test = Some true && exits ~is_exit:(is_sys_exit fs) b -> check_stmt_flagged fs s
  (* `del a[0], b[1:]` (or with parentheses): each in turn *)
  | ({ s = U.Delete ((_ :: _ :: _ | [ { desc = U.Tuple _; _ } ]) as ts); _ } as s) :: rest ->
    let rec flat (t : U.expr) = match t.desc with U.Tuple ts | U.List ts -> List.concat_map flat ts | _ -> [ t ] in
    check_block_ fs (List.map (fun t -> { s with s = U.Delete [ t ] }) (List.concat_map flat ts) @ rest)
  | s :: rest -> let first = check_stmt_flagged fs s in first @ check_block_ fs rest

and check_stmt_flagged fs (s : U.stmt) =
  (* (a compound statement's parts may start with narrowings of its own, and names it binds) *)
  let see () = Option.iter (fun seen -> fs.seen <- Some (fs.narrowed :: seen)) fs.seen in
  see ();
  let out = check_stmt fs s in
  see ();
  let bound = match s.s with
    | U.Assign ([ { desc = U.Name (n, _); _ } ], _) | U.AnnAssign ({ desc = U.Name (n, _); _ }, _, Some _, _) -> Some n
    | U.FunctionDef { s = A.FunctionDef f; _ } -> Some f.fname   (*T*)
    | _ -> None in
  match bound with
  | None -> out
  | Some n -> (
    match Hashtbl.find_opt fs.vars n with
    | Some { vforward = Some fname; _ } when fname <> "" -> (
      match Hashtbl.find_opt fs.vars fname with
      | Some flag -> out @ [ mk_stmt (Assign (flag, mk (Bool true) TBool s.sloc)) s.sloc ]
      | None -> out)
    | _ -> out)

and static_test fs (test : U.expr) : bool option =
  match test.desc with
  | U.UnaryOp (A.Not, t) -> Option.map not (static_test fs t)
  | U.Call ({ desc = U.Name ("isinstance", _); _ }, [ { desc = U.Name (n, _); _ }; t ], []) when !in_combination && builtin_name fs "isinstance" -> (
    let named (t : U.expr) = match t.desc with
      | U.Name ((("str" | "bytes" | "bytearray") as b), _) when builtin_name fs b -> Some (match b with "str" -> TStr | "bytes" -> TBytes | _ -> TByteArray)
      | _ -> None in
    let types = List.map named (match t.desc with U.Tuple ts -> ts | _ -> [ t ]) in
    match lookup_local fs n with
    | Some { vty = (TStr | TBytes | TByteArray | TInt | TFloat | TBool) as ty; _ } when types <> [] && List.for_all Option.is_some types -> Some (List.exists (function Some t -> equal_ty t ty | None -> false) types)
    | _ -> None)
  | _ -> None

and check_stmt fs (st : U.stmt) : stmt list =
  match Typed_loops.choice st with
  | Some loop when Typed_loops.is_refused loop -> check_stmt fs loop
  | Some loop ->
    (try Crossing.ask fs (Stmt st) (fun () -> check_unit fs st)
     with Syntax.Diag.Error (l, m) when A.in_loop_copy l ->
       if Typed_loops.refuse l && !Dynamic.why then prerr_endline (Printf.sprintf "line %d: this loop is written once, for: %s" l.line m);
       Typed_loops.dropped := true;
       check_stmt fs loop)
  | None ->
    if Lazy.force Syntax.Check_counts.enabled then Syntax.Check_counts.statement ~std:(Stdmods.in_std_module ()) !cur_mod st.sloc.line st.sloc.col;
    Crossing.ask fs (Stmt st) (fun () -> check_unit fs st)

and surely_read (e : U.expr) : (string * string) list =
  let all = List.concat_map surely_read in
  match e.desc with
  | U.Attribute ({ desc = U.Name (d, _); _ }, n) -> [ (d, n) ]
  | U.BoolOp (_, x :: _) | U.IfExp (x, _, _) -> surely_read x
  | U.Compare (a, _, b :: _) -> all [ a; b ]
  | U.BinOp (a, _, b) | U.Subscript (a, b) -> all [ a; b ]
  | U.Attribute (a, _) | U.UnaryOp (_, a) -> surely_read a
  | U.Call (f, args, kws) -> all ((f :: args) @ List.map (fun (k : U.keyword) -> k.value) kws)
  | U.Tuple xs | U.List xs -> all xs
  | _ -> []

and prove fs reads (e : U.expr) =
  if reads <> [] && mixed_now () && W.walrus_in e = [] then
    List.iter (fun (d, n) -> match lookup_local fs d with
        | Some v when not (v.boxed || is_rebound v || !top_rebound v) && v.vglobal = None -> (
          let ty = Option.value (List.assoc_opt v.vid fs.narrowed) ~default:v.vty in
          match proof_of (mk (Local v) ty e.loc) n with
          | Some c ->
            if not !Implicit.active then Hashtbl.replace Whose.proofs n ();
            fs.narrowed <- (v.vid, TClass c) :: List.remove_assoc v.vid fs.narrowed
          | None -> ())
        | _ -> ()) reads

and check_unit fs (st : U.stmt) : stmt list =
  let known fs d n = match lookup_local fs d with
    | Some v -> proof_of (mk (Local v) (Option.value (List.assoc_opt v.vid fs.narrowed) ~default:v.vty) st.sloc) n <> None
    | None -> false in
  match st.s with
  | _ when not (mixed_now ()) || fs.comp_state <> None -> check_unit_ fs st
  | U.Assign ([ ({ desc = U.Attribute ({ desc = U.Name (d, _); _ }, _); _ } as target) ], ({ desc = U.BinOp _ | U.UnaryOp _ | U.IfExp _ | U.Compare _ | U.Subscript _ | U.Attribute _ | U.Call _; _ } as value))
    when List.exists (fun (d', n) -> d' = d && known fs d n) (surely_read value) && W.walrus_in value = [] ->
    let held = Hidden.prop_value value.loc in
    let first = check_unit fs { st with s = U.Assign ([ a_name held value.loc ], value) } in
    first @ check_unit_ fs { st with s = U.Assign ([ target ], a_name held value.loc) }
  | U.AugAssign (({ desc = U.Attribute ({ desc = U.Name (d, _); _ }, n); _ } as target), _, value) when known fs d n && W.walrus_in value = [] ->
    let first = check_unit_ fs { st with s = U.Expr target } in
    prove fs [ (d, n) ] target;
    first @ check_unit_ fs st
  | _ ->
    let ss = check_unit_ fs st in
    (match st.s with
     | U.Expr e -> prove fs (surely_read e) e
     | U.Assign (ts, e) when not (List.exists (fun t -> W.walrus_in t <> []) ts) ->
       let bound = List.concat_map W.target_names ts in
       prove fs (List.filter (fun (d, _) -> not (List.mem d bound)) (surely_read e)) e
     | _ -> ());
    ss

and check_unit_ fs (st : U.stmt) : stmt list =
  (* a unit for Literal fields' narrowings (Narrow.code_ran): a simple statement, or a compound
     one's head (its blocks are units of their own, counted as they are checked) *)
  let head = match st.s with
    | U.Pass when (match fs.comp_state with Some cs -> same_stmt st cs.cs_append | None -> false) -> Some (List.map U.of_ast (Option.get fs.comp_state).cs_elts)   (*T*)
    | U.If (c, _, _) | U.While (c, _, _) -> Some [ c ]
    | U.For (_, it, _, _) -> Some [ it ]
    | U.With (items, _) -> Some (List.map (fun (it : U.withitem) -> it.context_expr) items)
    | U.Match { s = A.Match (x, _); _ } -> Some [ U.of_ast x ]   (*T*)
    | U.Try _ | U.FunctionDef _ | U.ClassDef _ -> Some []
    | _ -> None in
  (match st.s with
   | U.For _ | U.While _ ->
     loop_is_quiet := quiet_loop fs st;
     if not !loop_is_quiet then incr loud
   | U.Assign _ | U.AnnAssign _ | U.AugAssign _ | U.Expr _ | U.Return _ | U.If _ | U.Pass | U.Break | U.Continue | U.Scope _ -> ()
   | _ -> incr loud);
  (match st.s with U.Expr e -> stmt_call := Some (U.to_ast e) | _ -> ());
  let any_around = !any_display in
  any_display := false;
  Fun.protect ~finally:(fun () -> any_display := any_around) @@ fun () ->
  let saved = !current_unit in
  let unit = (match head with Some h -> h | None -> W.stmt_exprs st) in
  current_unit := List.map U.to_ast unit;   (*T*)
  ended := [];
  drop_rebound fs unit   (*T*);
  forget_met unit   (*T*);
  let overtaken_before = !overtaken in
  overtaken := W.overtaken unit @ overtaken_before;
  let bound_before = !rebound in
  rebound := [];
  let ss = Fun.protect ~finally:(fun () -> current_unit := saved; overtaken := overtaken_before; rebound := !rebound @ bound_before) (fun () ->
      try check_stmt_counted fs st with
      | Syntax.Diag.Error (l, msg) when !ended <> [] && String.starts_with ~prefix:"this value may be None" msg && not (String.ends_with ~suffix:")" msg) ->
        error l "%s (the assignment expression of %s in this statement ends what a test before it told of %s)" msg (List.hd !ended) (List.hd !ended)) in
  if saved = [] then rebound := [];
  if !W.any_walrus && not !Implicit.active then all_bound unit ss;
  if head = None then count_stmts ss;
  if not (List.for_all silent_stmt ss) then incr loud;
  (* an exit: the count goes to its targets (Narrow.frames) *)
  (match st.s with
   | U.Raise _ -> exit_raise ()
   | _ when is_sys_exit fs st -> exit_raise ()
   | U.Return _ -> exit_return ()
   | U.Break -> exit_loop true
   | U.Continue -> exit_loop false
   | _ -> ());
  ss

and all_bound (es : U.expr list) (ss : stmt list) =
  let rec find (e : U.expr) =
    match e.desc with
    | U.Lambda _ -> []
    | U.NamedExpr (_, v) -> e.loc :: find v
    | _ -> List.concat_map find (W.children e) in
  List.iter (fun (loc : A.loc) ->
      let there = exists_stmt (fun (s : stmt) -> s.sloc = loc && match s.s with Assign _ -> true | _ -> false) in
      if not (List.exists there ss) then
        error loc "an assignment expression (:=) is not supported here yet: what is around it is decided when compiling; assign the name in a statement before it")
    (List.concat_map find es)

and check_stmt_counted fs (st : U.stmt) : stmt list =
  if not (mixed_now () && fs.comp_state = None) || !Anys.trying then check_stmt_settled fs st
  else
    (* a dynamic module with types inferred: the error makes one of the names Anys in the next run (Anys),
       and this one goes on without the statement, to find others *)
    let file = !Syntax.Diag.file in
    let waits_for_none = function
      | Implicit.Pending k -> not (List.exists (fun (i : Implicit.inst) -> i.key = k) !Implicit.stack)   (* (it failed) *)
      | _ -> false in
    let rec attempt ?before k =
    try check_stmt_settled fs st with (Syntax.Diag.Error _ | Implicit.Pending _ | Implicit.Settled | Implicit.Unfilled _) as ex
      when (match ex with Implicit.Pending _ -> waits_for_none ex | Implicit.Unfilled _ -> !Implicit.last_chance | _ -> true) ->
      (match ex with Implicit.Unfilled (_, _, f) -> Syntax.Diag.file := f | _ -> ());
      incr Implicit.impure;   (* (an instance used again would not tell what failed in it) *)
      let l, msg = match ex with Syntax.Diag.Error (l, m) | Implicit.Unfilled (l, m, _) -> (l, m) | _ -> (st.sloc, Anys.cascade) in
      let where, at = if !Anys.suspect <> None || Anys.ours !Syntax.Diag.file then (!Syntax.Diag.file, l) else (file, st.sloc) in
      if not !Implicit.active && !Anys.next_form ~file:where (A.written at) then Anys.forms_moved := true;
      (* (the same once more, of names that this run cannot know as Anys yet, another function's result: the next
         run tells whether they were enough) *)
      let same = before = Some (where, at, msg) in
      let msg' = if same then Anys.cascade else msg in
      match if k < 8 && not same then Anys.in_run ~again:(k > 0) where at msg else None with
      | Some keys -> Syntax.Diag.file := file; List.iter (take_any fs st.sloc) keys; attempt ~before:(where, at, msg) (k + 1)
      | None ->
      if !Anys.suspect <> None || Anys.ours !Syntax.Diag.file then Anys.fail !Syntax.Diag.file l msg'
      else Anys.fail file st.sloc msg';
      Syntax.Diag.file := file;
      let at_top = match !top_scope with Some t -> t == fs | None -> false in
      List.iter (fun n -> if lookup_local fs n = None then begin
          Hashtbl.replace Anys.lost_vars (declare_var fs st.sloc n TAny).vid ();
          if at_top then Hashtbl.replace Anys.lost_names ("global:" ^ n) ()
        end) (Dynamic.to_declare ~params:[] [ st ] @ (match st.s with U.AnnAssign (t, _, _, _) -> W.target_names t | _ -> []));
      (match fs.self_cls with
       | Some c when fs.in_init ->
         List.iter (fun f -> if find_field c f = None then Hashtbl.replace Anys.lost_names ("field:" ^ f) ()) (W.assigned_fields [ st ])
       | _ -> ());
      let rec returns (s : U.stmt) = match s.s with U.Return _ -> true | _ -> List.exists (List.exists returns) (W.blocks s) in
      (match Implicit.current () with
       | Some i when !Implicit.active && returns st -> Hashtbl.replace Anys.lost_names ("result:" ^ i.key) ()
       | _ -> ());
      [] in
    attempt 0

and check_stmt_settled fs (st : U.stmt) : stmt list =
  if not !Implicit.active then check_stmt_ fs st
  else
    (* (an instance's body may be of another module than the statement that called it) *)
    let file = !Syntax.Diag.file in
    try check_stmt_ fs st with
    | Implicit.Pending k when (match Implicit.current () with Some i -> i.key = k | None -> false) ->
      let i = Option.get (Implicit.current ()) in
      i.skipped <- true;
      (match st.s with
       | U.Return (Some e) when i.binding = None && not (Hashtbl.mem Implicit.parts k) && Implicit.find_guess k = None ->
         Option.iter (Hashtbl.replace Implicit.parts k) (known_part fs e)
       | _ -> ());
      []
    | (Syntax.Diag.Error _ | Implicit.Unfilled _) as ex
      when !Implicit.unresolved > 0 && (match ex with Implicit.Unfilled _ -> not !Implicit.in_root | _ -> true) ->
      (* a partial type not settled yet may be why: left out until it is, and what it is in is checked again *)
      Implicit.touch (); incr Implicit.left_out;
      if !Implicit.swallowed = None then
        Implicit.swallowed := (match ex with
            | Syntax.Diag.Error (l, msg) -> Some (l, msg, !Syntax.Diag.file)
            | Implicit.Unfilled (l, msg, f) -> Some (l, msg, f)
            | _ -> None);
      Syntax.Diag.file := file;
      (match st.s with
       | U.Expr { desc = U.Call ({ desc = U.Attribute (into, ("append" | "add")); _ }, [ e ], []); _ } -> appended_part fs into e
       | _ -> ());
      (* its blocks still run: a use there may settle the partial type (`if x is None: x = v`) *)
      (match st.s with
       | U.If (_, b, o) | U.While (_, b, o) | U.For (_, _, b, o) ->
         (try ignore (check_block fs b); ignore (check_block fs o) with Syntax.Diag.Error _ -> ())
       | U.With (_, b) -> (try ignore (check_block fs b) with Syntax.Diag.Error _ -> ())
       | _ -> ());
      []

and check_stmt_ fs (st : U.stmt) : stmt list =
  let st = seen_targets fs st in
  Types.scope := Some fs;
  let loc = st.sloc in
  let one s = [ mk_stmt s loc ] in
  match W.marker_module st with
  | Some c -> (
    (* an import of one of the program's modules (the loader's marker): its initialisation runs
       here, once in the program, where the module has one (Check.module_init) *)
    match Hashtbl.find_opt mod_inits c with
    | Some f -> one (ExprStmt (mk (Call (Func f, [], [])) TNone loc))
    | None -> [])
  | None ->
  match (comp_statement fs st, fs.comp_state) with
  | Some stmts, _ -> stmts
  | None, Some ({ cs_kind = `Any | `All; cs_elts = [ elt ]; _ } as cs) when same_stmt st cs.cs_append -> Check.comp_answer fs cs loc elt
  | None, Some cs when same_stmt st cs.cs_done -> comp_done cs loc
  | None, Some cs when same_stmt st cs.cs_append -> if cs.cs_hinted then into_ Hinted (fun () -> comp_append fs cs loc) else comp_append fs cs loc
  | None, _ ->
  deleted_assign fs st;
  match bound_method fs st with
  | Some held -> check_stmt fs held
  | None ->
  match st.s with
  | U.Expr ({ desc = U.Call ({ desc = U.Name (n, _); _ } as f, args, kws); _ } as e) when List.mem_assoc n fs.bound_methods ->
    check_stmt_ fs { st with s = U.Expr { e with desc = U.Call (method_of_bound fs f n, args, kws) } }
  | U.Expr { desc = U.Constant (A.Str _); _ } -> []   (* a docstring or a string as a comment *)
  | U.Expr { desc = U.Constant A.Ellipsis; _ } -> one Pass   (* (`def f(self): ...` gives None, as one of pass) *)
  | U.Expr ({ desc = U.Call (f, args, kws); _ } as e) when W.is_super_init st -> (
    match star_held fs loc f args kws with
    | Some (pre, args, kws) -> pre @ super_init fs loc { st with s = U.Expr { e with desc = U.Call (f, args, kws) } }
    | None -> super_init fs loc st)
  | U.Expr { desc = U.Call ({ desc = U.Name (n, _); _ }, [ e ], []); _ } when n = Syntax.Decorate.checked_name ->
    ignore (check_expr fs e); []   (* a decorator written into its function: its application, for its types *)
  | U.Expr { desc = U.Call ({ desc = U.Name (n, _); _ }, [ e; c ], []); _ } when n = Syntax.Decorate.class_name ->
    decorated_class fs loc e c
  | U.Expr ({ desc = U.Call ({ desc = U.Name ("setattr", _); _ }, _, _); _ } as e) when builtin_name fs "setattr" && dynamic_now () ->
    [ mk_stmt (ExprStmt (check_statement fs e)) loc ]   (* dynamic code: the VM's setattr *)
  | U.Expr { desc = U.Call ({ desc = U.Name ("setattr", _); _ }, args, kws); _ } when builtin_name fs "setattr" -> (
    match (args, kws) with
    | [ o; { desc = U.Constant (A.Str a); _ }; v ], [] -> setattr_stmt fs loc o a v
    | [ o; name; v ], [] -> reflect_setattr fs loc o name v
    | _ -> error loc "setattr() takes an object, an attribute name and a value")
  | U.Expr ({ desc = U.Yield _ | U.YieldFrom _ | U.Await _; _ } as v) -> check_suspend fs loc v None
  | U.Assign ([ { desc = U.Name (n, _); loc = tloc } ], ({ desc = U.Yield _ | U.YieldFrom _ | U.Await _; _ } as v)) ->
    check_suspend fs loc v (Some (tloc, n, None))
  | U.AnnAssign ({ desc = U.Name (n, _); loc = tloc }, ann, Some ({ desc = U.Yield _ | U.YieldFrom _ | U.Await _; _ } as v), _) ->
    check_suspend fs loc v (Some (tloc, n, Some (ann_ty fs.menv ann)))
  | U.Return (Some ({ desc = U.Await _ | U.YieldFrom _; _ } as v)) -> return_suspend fs st v
  | U.Expr { desc = U.Call ({ desc = U.Attribute ({ desc = U.Name (m, _); _ }, "exit"); _ }, args, kws); _ }
    when global_of fs m = Some (GModule MSys) ->
    one (Raise (Some (sys_exit fs loc args kws), None))
  | U.Expr { desc = U.Call (({ desc = U.Name ("print", _); _ } as f), args, kws); loc = ploc }
    when builtin_name fs "print" && List.exists (fun (k : U.keyword) -> k.arg = Some "flush") kws ->
    flushed_print fs loc f ploc args kws
  (* open(p, "w").write(f(x)) of a file without a name: an argument that raises closes it too *)
  | U.Expr ({ desc = U.Call (({ desc = U.Attribute (({ desc = U.Call ({ desc = U.Name (o, _); _ }, _, _); _ } as file), m); _ } as f), args, kws); _ } as e)
    when (match Hashtbl.find_opt fs.menv.globals o with
        | Some (GFunc g) -> g.name = "open" && Stdmods.is_std_module g.fmod | _ -> false)
      && not (dynamic_now ())
      && List.exists (W.exists_expr (fun (x : U.expr) -> match x.desc with U.Call _ | U.Subscript _ | U.BinOp _ | U.Await _ -> true | _ -> false))
        (args @ List.map (fun (k : U.keyword) -> k.value) kws) ->
    let name = U.mk (U.Name ((Hidden.file file.loc), Made)) file.loc in
    let call = { e with desc = U.Call ({ f with desc = U.Attribute (name, m) }, args, kws) } in
    check_stmt fs { st with s = U.With ([ { U.context_expr = file; optional_vars = Some name } ], [ { st with s = U.Expr call } ]) }
  | U.Expr _ when calls_never fs st && not (List.memq (U.to_stmt st) !never_checked) ->
    never_checked := U.to_stmt st :: !never_checked;
    let call = Fun.protect ~finally:(fun () -> never_checked := List.filter (fun s -> s != U.to_stmt st) !never_checked) (fun () -> check_stmt_ fs st) in
    call @ [ mk_stmt (ExprStmt (call_builtin AssertFail TNone loc [ mk (Str "a function that never returns came back") TStr loc ])) loc ]
  | U.Expr e ->
    let x = check_statement fs e in
    (match x.ty with
     | TClass c when unnamed_file x && find_method c "close" <> None ->
       let m = Option.get (find_method c "close") in
       one (ExprStmt (mk (Call (Method m, [ x ], [ 0 ])) TNone x.loc))   (* open(p, "w") alone *)
     | _ -> expr_stmt x loc)
  | U.Assign ([ ({ desc = U.Attribute _ | U.Subscript _; _ } as target) ], value) when mentions (bound_by [ target; value ]) target && not (match value.desc with U.Name (n, _) -> n = Hidden.stored value.loc | _ -> false) ->
    (* `o.x = v` where a := of the statement binds a name the target reads: v first, on its own *)
    let v = Hidden.stored value.loc in
    List.concat_map (check_stmt fs) [ a_assign v value loc; { st with s = U.Assign ([ target ], a_name v value.loc) } ]
  | U.Assign ([ ({ desc = U.Attribute (b, f); _ } as target) ], value) when is_union_object fs b ->
    (* the value first, of the type every member's f has if there is one *)
    let each = List.map (fun (t : ty) -> (match t with TClass c -> ensure_fields fs.menv c ~reader:fs; Option.map (fun (x : field) -> member_ty c x.fty) (find_field c f) | _ -> None))
        (match (check_expr fs b) with bx -> union_left bx (match (as_bound bx).ty with TUnion ts -> ts | _ -> [])) in
    let expected = match each with Some t :: rest when List.for_all (function Some u -> equal_ty t u | None -> false) rest -> Some t | _ -> None in
    let x = check_expr fs ?expected value in
    let x = match expected with Some t -> expect_ty value.loc ~target:t x | None -> unwiden x in
    let v = new_var (Hidden.stored value.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    first :: union_store fs loc b f (fun o -> { st with s = U.Assign ([ { target with desc = U.Attribute (o, f) } ], a_name v.vname value.loc) })
  | U.AugAssign (({ desc = U.Attribute (b, f); _ } as target), op, value) when is_union_object fs b ->
    union_store fs loc b f (fun o -> { st with s = U.AugAssign ({ target with desc = U.Attribute (o, f) }, op, value) })
  | U.Assign ([ target ], value) -> check_assign fs loc target value
  | U.Assign (targets, value) -> assign_chained fs loc targets value   (* a = b = v *)
  | U.AnnAssign (target, ann, value, _) -> check_ann_assign fs loc target ann value
  | U.AugAssign (target, op, value) -> check_aug_assign fs loc target op value
  | U.If (test, body, orelse) -> check_if fs loc test body orelse
  | U.While (test, body, orelse) when orelse <> [] ->
    loop_else fs loc body orelse (fun b -> U.While (test, b, []))
  | U.For (target, iter, body, orelse) when orelse <> [] ->
    loop_else fs loc body orelse (fun b -> U.For (target, iter, b, []))
  | U.While (test, body, orelse) -> check_while fs loc test body orelse
  | U.For (target, iter, body, orelse) -> check_for fs loc target iter body orelse
  | U.Return v -> check_return fs loc v
  | U.Pass -> one Pass
  | U.Break | U.Continue ->
    if fs.loops = 0 then error loc "break/continue outside a loop";
    (* one that leaves a finally clause; a loop inside the clause may be left (SPEC.md 4.2) *)
    if fs.in_finally = Some fs.loops then
      error loc "break/continue that leaves a finally clause is not allowed (it would swallow the exception in flight; PEP 765)";
    one (if st.s = U.Break then Break else Continue)
  | U.Raise (None, None) -> (
    (* a bare raise: the clause's exception where it is named; anywhere else (a clause without
       a name, a function a handler calls) the exception being handled, or RuntimeError when none
       is (snakehead::reraise) *)
    match fs.handler with
    | Some v :: _ -> one (Raise (None, Some v))
    | _ -> one (Raise (None, None)))
  | U.Raise (Some e, None) -> check_raise fs loc e None
  | U.Raise (None, Some _) -> error loc "raise ... from needs the exception to raise"
  | U.Raise (Some e, Some c) -> check_raise fs loc e (Some c)
  | U.Try { s = A.Try (body, handlers, orelse, final); _ } -> Check.check_try fs loc body handlers orelse final
  | U.With (items, body) -> check_with fs loc items body
  | U.Assert (test, msg) -> check_assert fs loc test msg
  | U.Match { s = A.Match (subject, cases); _ } -> Check.check_match fs loc subject cases
  | U.Scope { s = A.Global _; _ } -> []   (* taken when the function's scope was made *)
  | U.Scope { s = A.Nonlocal names; _ } ->
    (* taken when the nested function's scope was made *)
    List.iter (fun n -> if not (List.mem n fs.nonlocals) then error loc "nonlocal %s outside a nested function" n) names;
    []
  | U.Delete [ { desc = U.Subscript (v, { desc = U.Slice (lo, hi, st); _ }); _ } as t ] ->
    none_or_plain (fun () ->
        Option.map (fun (pre, place) -> pre @ check_stmt fs { U.s = U.Delete [ place ]; sloc = loc })
          (none_place fs loc t "'NoneType' object does not support item deletion"))
      (fun () -> del_slice fs loc v lo hi st)
  | U.Delete [ ({ desc = U.Subscript _; _ } as t) ] -> del_item fs loc t
  | U.Delete [ ({ desc = U.Attribute (_, f); _ } as t) ]
    when (match (check_expr_ fs t).e with Call (Method m, [ _ ], _) -> is_property m | _ -> false) ->
    (match (check_expr_ fs t).e with
     | Call (Method m, _, _) when host_setter m <> None ->
       error loc "%s is a property of a host class: it cannot be deleted (Python: AttributeError)" f
     | Call (Method m, _, _) -> error loc "%s is a read-only property of %s: it cannot be deleted (Python: AttributeError)" f (property_owner m)
     | _ -> assert false)
  (* `del n` of a local of dynamic code: n is read, so an unbound one raises CPython's UnboundLocalError, and is unbound
     from there on, as an `as` name is where its clause ends (check_try) *)
  | U.Delete [ ({ desc = U.Name (n, _); _ } as t) ] when dynamic_now () && not (List.mem n fs.nonlocals) ->
    (match lookup_local fs n with
     | Some { vglobal = None; vty = TAny; vforward = None; _ } ->
       let read = mk_stmt (ExprStmt (check_expr fs t)) loc in
       read :: check_stmt fs { U.s = U.Assign ([ t ], a_name Dynamic.unbound_name t.loc); sloc = loc }
     | Some { vglobal = None; vforward = None; _ } -> error t.loc "del %s: only a name without a hint can be unbound" n
     | _ -> error t.loc "del %s: only a function's local can be unbound yet" n)
  | U.Delete _ -> error loc "del is supported only as del d[k] or del xs[i] yet (in dynamic code of a local too)"
  | U.Import _ -> error loc "an import inside an if, loop, try or with is not supported: import at the top level of the module or the function (a standard module is always there; `try: import m except ImportError` has nothing to catch)"
  | U.FunctionDef f -> nested_def fs loc f
  | U.ClassDef _ -> error loc "nested classes are not supported"
  | U.Try _ | U.Match _ | U.Scope _ -> assert false   (*T*)

and check_assign fs loc (target : U.expr) (value : U.expr) =
  let target = Option.value (class_attr_target fs target) ~default:target in
  match enum_member_set fs loc target value with
  | Some raised -> raised
  | None ->
  match dyn_class_target fs target with
  | Some v -> [ mk_stmt (Assign (v, to_any loc (as_bound (check_any fs value)))) loc ]
  | None ->
  let one s = [ mk_stmt s loc ] in
  let partial = match target.desc with
    | U.Name (n, _) when lookup_local fs n = None && fs.comp_state = None ->
      let key = "local@" ^ (match Implicit.current () with Some i -> i.key | None -> "") ^ "@" ^ place_key loc ^ ":" ^ n in
      (match partial_value fs value ~key ~stmt:loc ~target:n with
       | Some x -> Some (n, x)
       | None -> (
         match value.desc with
         | U.Lambda _ when !Implicit.active ->
           (* a lambda bound to a name: its type, once its calls give it, is the name's hint *)
           let x = check_expr fs value in
           Implicit.hints := (!cur_mod, loc, n, x.ty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
           Some (n, x)
         | _ -> Option.map (fun x -> (n, x)) (mixed_literal fs value ~stmt:loc ~target:n)))
    | _ -> None in
  match partial with
  | Some (n, x) -> let v = declare_var fs loc n x.ty in one (Assign (v, x))
  | None ->
  match target.desc with
  | U.Name (n, _) when Hashtbl.mem Class_consts.constant_of n && lookup_local fs n = None && inherited_constant fs n <> None ->
    (* a class's constant that a base has too: of the base's type, or part of it *)
    let base, t = Option.get (inherited_constant fs n) in
    let x = check_expr fs ~expected:t value in
    let x = if x.ty = TNone then expect_ty value.loc ~target:t x else x in
    check_constant_type value.loc x.ty base t;
    let var, x = assign_var fs loc n x in
    one (Assign (var, x))
  | U.Name (n, _) ->
    let known = lookup_local fs n in
    let x = into (match known with Some v -> hinted_var v | None -> false) (fun () ->
        check_expr fs ?expected:(Option.map (fun (v : var) -> v.vty) known) value) in
    let var, x = assign_var fs loc n x in
    note_temp var x;
    one (Assign (var, x))
  | U.Attribute (b, f) when is_self fs b && fs.in_init && find_field (Option.get fs.self_cls) f = None
                            && const_owner (Option.get fs.self_cls) f = None
                            && not (settable_host_property (Option.get fs.self_cls) f || held_by_exception (Option.get fs.self_cls) f) ->
    let c = Option.get fs.self_cls in
    no_host_shadow loc c f;
    let key = "field@" ^ (generic_of c).cmod ^ "." ^ c.cname ^ "." ^ f in
    (* (self.xs = None, and self.xs = [] in another method: that list, or None) *)
    let filled = if value.desc <> U.Constant A.None_ || not !Implicit.active then None else
        let rec stored (s : U.stmt) = match s.s with
          | U.Assign ([ { desc = U.Attribute ({ desc = U.Name ("self", _); _ }, g); _ } ], v) when g = f && empty_container v -> Some v
          | U.FunctionDef _ | U.ClassDef _ -> None
          | _ -> List.find_map (List.find_map stored) (W.blocks s) in
        List.find_map (fun (m : meth) -> List.find_map stored (body_of m.mast)) c.methods in
    let x = match partial_value ~none_first:(filled <> None) fs (Option.value filled ~default:value) ~key ~stmt:loc ~target:("self." ^ f) with
      | Some x -> x
      | None -> unwiden (check_expr fs value) in
    (* the join of what the implicit __init__'s instances assign (mypy's join: T | None, the
       nearest common base), recorded by a later instance *)
    let x = match Implicit.find_partial (key ^ "#join") with
      | Some text -> let t = parse_ty ~at:value.loc fs.menv text in { (expect_ty value.loc ~target:t x) with ty = t }
      | None -> x in
    if x.ty = TNone then error loc "the type of self.%s is unknown: annotate it (self.%s: T | None = None)" f f;
    let fld = { fname = f; fty = x.ty; fdefault = None; floc = target.loc; fopts = plain_fopts () } in
    (* the class's own record (find_field reads it), also from a combination's instance *)
    let g = generic_of c in
    g.fields <- g.fields @ [ fld ];
    if !Implicit.active && g.tparams <> [] && not (List.exists (fun (k, n, _) -> k == g && n = f) !generic_field_sites) then
      generic_field_sites := (g, f, loc) :: !generic_field_sites;
    Implicit.note_field c fld;
    one (SetField (mk Self (TClass c) b.loc, c, fld, x))
  | U.Attribute (b, f) when !Implicit.active && is_self fs b && fs.in_init
                            && (generic_of (Option.get fs.self_cls)).tparams = []
                            && (match find_field (Option.get fs.self_cls) f with
                                | Some fld ->
                                  let x = unwiden (check_expr fs value) in
                                  not (Implicit.mentions_placeholder fld.fty || Implicit.mentions_placeholder x.ty)
                                  && fld.fty <> TAny && not (assignable ~target:fld.fty x.ty)
                                  && not (member_of_union ~target:fld.fty x.ty)
                                | None -> false) ->
    (* an implicit __init__'s second instance that assigns another type: the field is their join
       (T | None, a common base class), else the class would be generic *)
    let c = Option.get fs.self_cls in
    let fld = Option.get (find_field c f) in
    let t = (unwiden (check_expr fs value)).ty in
    (match Implicit.join fld.fty t with
     | Some j when not (equal_ty j fld.fty) ->
       (* (for the class that has the field, which is where the next run reads it; what is recorded already helped nothing) *)
       let owner = Option.value (field_owner c f) ~default:(generic_of c) in
       let key = "field@" ^ owner.cmod ^ "." ^ owner.cname ^ "." ^ f ^ "#join" in
       if Implicit.find_partial key <> Some (ty_name j) then begin
         Implicit.set_partial key (ty_name j);
         (* (the join put in place, and who read the field checked again) *)
         if not !Implicit.local || Implicit.mentions_placeholder j then raise Implicit.Restart;
         let g = generic_of owner in
         g.fields <- List.map (fun (x : field) -> if x == fld then { x with fty = j } else x) g.fields;
         Implicit.changed ~also:[ Implicit.field_key fld ] key
       end
     | _ -> ());
    let classy = function TClass k | TOptional (TClass k) -> not k.cbuiltin | _ -> false in
    if classy t && classy fld.fty then
      error loc "field %s of %s gets %s here, and %s from another call: their classes have no common base but object, which mypy would join them to and Snakehead does not infer (a compile-time difference); add a hint, e.g. `self.%s: %s | %s = ...`"
        f c.cname (ty_name t) (ty_name fld.fty) f (ty_name fld.fty) (ty_name t);
    error loc "field %s of %s gets %s here, and %s from another call: Snakehead infers one type for a field, and these have no join (a common base class or T | None); add a hint, e.g. `self.%s: %s | %s = ...`"
      f c.cname (ty_name t) (ty_name fld.fty) f (ty_name fld.fty) (ty_name t)
  | U.Attribute (_, f) -> assign_field fs loc target f value
  | U.Subscript (_, { desc = U.Slice _; _ }) ->
    into_none_place fs loc target value (fun fs loc (target : U.expr) value -> match target.desc with
        | U.Subscript (v, { desc = U.Slice (lo, hi, st); _ }) -> assign_slice fs loc v lo hi st value
        | _ -> assert false)
  | U.Subscript _ -> assign_item fs loc target value
  | U.Tuple names | U.List names -> assign_unpack fs loc names value
  | _ -> error loc "unsupported assignment target"

and assign_var fs (loc : A.loc) name (value : expr) : var * expr =
  match lookup_local fs name with
  | _ when fs.comp_state <> None && List.mem name !comp_pairs && not (List.mem_assoc name fs.scoped) ->
    (* a comprehension's own variable: not the function's of that name *)
    let value = unwiden value in
    (declare_var fs loc name value.ty, value)
  | Some v ->
    let given = value.ty in
    let value = into (hinted_var v) (fun () -> expect_ty loc ~target:v.vty value) in
    (* an assignment ends a narrowing (`is not None`) unless the value is narrow too (its type
       before it becomes the union's member) *)
    if not (equal_ty given (match List.assoc_opt v.vid fs.narrowed with Some t -> t | None -> v.vty)) then
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
    fs.narrowed <- drop_var v.vid fs.narrowed |> List.append (List.filter (fun (id, _) -> id = v.vid) fs.narrowed);
    (* `node = Node(1)` of a Node | None: a Node until the next assignment, as in mypy *)
    note_assigned fs v given;
    (v, value)
  | None ->
    let value = unwiden value in   (* x = i32(3): x is an i32, as mypy infers *)
    if value.ty = TNone then error loc "the type of %s is unknown: annotate it (x: T | None = None)" name;
    let v = new_var name value.ty in
    if iterable_only value then Hashtbl.replace iterable_vars v.vid ();
    Hashtbl.replace fs.vars name v;
    (* (buf = self.buf, the only thing buf is: its list is the one whose type the field's hint gives) *)
    if mixed_now () && (match value.ty with TList _ -> true | _ -> false) && hinted_value value
       && W.binding_sites (body_ast fs) name = 1 && not (Hashtbl.mem fs.cells name) then note_var v;
    if Hashtbl.mem fs.cells name then box fs loc v;
    (v, value)

and declare_var fs (loc : A.loc) name ty =
  match fs.comp_state with
  | Some cs ->
    (* a comprehension's variable: its own scope, as in Python 3 *)
    let v = new_var name ty in
    v.cname_ <- Hidden.scoped_cpp name cs.cs_loc;
    fs.scoped <- (name, v) :: fs.scoped;
    v
  | None ->
  match lookup_local fs name with
  | Some v ->
    if not (equal_ty v.vty ty) then error loc "%s already has the type %s" name (ty_name v.vty) else begin
      (* a binding here (an annotated assignment, a for target, an unpacking) ends a narrowing, as
         assign_var does: the variable may hold another member of its union now *)
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
      v
    end
  | None ->
    let v = new_var name ty in
    Hashtbl.replace fs.vars name v;
    if Hashtbl.mem fs.cells name then box fs loc v;
    v

and bound_by (es : U.expr list) = List.concat_map W.walrus_in es

and mentions names (e : U.expr) = names <> [] && W.exists_expr (fun (x : U.expr) -> match x.desc with U.Name (n, _) -> List.mem n names | _ -> false) e

and check_aug_assign fs loc (target : U.expr) op (value : U.expr) =
  let names = bound_by [ target; value ] in
  if not (mentions names target) then check_aug_assign_ fs loc target op value
  else begin
    let st d = { U.s = d; sloc = loc } in
    let pre = ref [] in
    let hold name (e : U.expr) =
      match e.desc with
      | U.Constant _ -> e
      | _ -> pre := a_assign name e loc :: !pre; a_name name e.loc in
    match target.desc with
    | U.Name (n, _) ->
      let h = Hidden.aug_object target.loc in
      List.concat_map (check_stmt fs)
        [ a_assign h (a_name n target.loc) loc; st (U.AugAssign (a_name h target.loc, op, value)); a_assign n (a_name h target.loc) loc ]
    | U.Attribute (b, f) ->
      let b = hold (Hidden.aug_object b.loc) b in
      List.concat_map (check_stmt fs) (List.rev !pre @ [ st (U.AugAssign ({ target with desc = U.Attribute (b, f) }, op, value)) ])
    | U.Subscript (_, { desc = U.Slice _; loc = l }) ->
      error l "an augmented assignment to a slice whose bounds an assignment expression (:=) of the statement binds is not supported yet"
    | U.Subscript (b, i) ->
      let b = hold (Hidden.aug_object b.loc) b in
      let i = hold (Hidden.aug_index i.loc) i in
      List.concat_map (check_stmt fs) (List.rev !pre @ [ st (U.AugAssign ({ target with desc = U.Subscript (b, i) }, op, value)) ])
    | _ -> check_aug_assign_ fs loc target op value
  end

and check_aug_assign_ fs loc (target : U.expr) op (value : U.expr) =
  let target = Option.value (class_attr_target fs target) ~default:target in
  no_const_target fs loc target;
  match enum_member_set fs loc target (inplace_call loc op target value) with
  | Some raised -> raised
  | None ->
  none_or_plain (fun () ->
      match none_place fs loc target "'NoneType' object is not subscriptable" with
      | Some (pre, place) -> Some (pre @ check_aug_assign fs loc place op value)
      | None -> none_target fs loc target op value) @@ fun () ->
  match dyn_class_target fs target with
  | Some var ->
    let v = as_bound (check_any fs value) in
    let cur = mk (Local var) TAny loc in
    let r = dyn ("i" ^ dyn_binop op) TAny loc [ cur; v ] in
    [ mk_stmt (Assign (var, r)) loc ]
  | None ->
  let one s = [ mk_stmt s loc ] in
  match target.desc with
  | (U.Attribute _ | U.Subscript _)
    when (match target.desc with
        | U.Subscript (b, { desc = U.Slice _; _ }) -> Dunders.find (check_expr fs b).ty "__getitem__" <> None
        | U.Subscript (b, _) when Dunders.find (check_expr fs b).ty "__getitem__" <> None -> true
        (* an Any of dynamic code: known when it runs whether += changes it in place (a list's) *)
        | U.Attribute (_, f) when dynamic_now () ->
          let t = unread_number f (check_expr_ fs target) in
          t.ty = TAny || (match t.e with Call (Builtin { bk = Dyn _ | DynTo _; _ }, _, _) -> true | _ -> false)
        | U.Subscript (b, { desc = d; _ }) when dynamic_now () && (match d with U.Slice _ -> false | _ -> true)
                                               && ((check_expr_ fs b).ty = TAny || (check_expr_ fs target).ty = TAny
                                                   || ((check_expr_ fs b).ty = TByteArray && dyn_any [ as_bound (check_expr fs value) ])) -> true
        | _ -> let t = (check_expr fs target).ty in Dunders.check_iop_below loc t op; Dunders.aug t op) -> aug_by_item fs loc target op value
  | U.Name _ | U.Attribute _ when narrowed_container fs target ->
    (* changed in place, then stored where it was, as CPython does: h = x, h op= v, x = h *)
    let h = Hidden.aug_object target.loc in
    let st d = { U.s = d; sloc = loc } in
    List.concat_map (check_stmt fs)
      [ a_assign h target loc; st (U.AugAssign (a_name h target.loc, op, value)); st (U.Assign ([ target ], a_name h target.loc)) ]
  | _ ->
  (* xs += [x]: the display is a list of xs's type *)
  let expected =
    if op <> A.Add || dynamic_now () || not (list_display value) then None
    else
      let t = match target.desc with
        | U.Name (n, _) -> Option.map (fun (v : var) -> v.vty) (lookup_local fs n)
        | U.Attribute _ | U.Subscript _ -> Some (check_expr_ fs target).ty
        | _ -> None in
      (match t with Some (TList _) -> t | _ -> None) in
  let v = as_bound (check_expr fs ?expected value) in
  let v = match target.desc with
    | U.Name (n, _) -> (match lookup_local fs n with Some var -> beside_any fs (mk (Local var) var.vty loc) value v | None -> v)
    | _ -> v in
  (* xs += o where o's class has the reflected method (__radd__), which CPython asks before a list
     extends itself: xs = xs + o *)
  let reflected (t : expr) = has_reflected t v op in
  let combine (t : expr) =
    (* a fixed-width float target would store a plain float; an integer one keeps its type *)
    (match t.ty with
     | TFixed k when fixed_is_float k ->
       error loc "this would store a plain %s in %s: assign %s(...) of the result"
         (ty_name (widened k)) (fixed_name k) (fixed_name k)
     | _ -> ());
    let flag = match (op, t.ty) with (A.BitOr | A.BitAnd | A.BitXor), TEnum en -> is_flag en | _ -> false in
    (* x |= F.A of a Flag value combines Flag values, as x | F.A does *)
    let r = if flag then flag_binop loc op t v else check_binop ~aug:true fs loc op t v in
    if not (equal_ty r.ty t.ty) then
      error loc "this would change the type of the target from %s to %s" (ty_name t.ty) (ty_name r.ty);
    match r.e with
    | Arith (_, _, v') -> v'
    | Operator (_, _, _, _, v') -> v'
    | Call ((Method _ | Super _), _, _) -> error loc "this augmented assignment through a class's method is not supported yet: write x = x %s ..." (Dunders.op_text op)
    | _ -> v
  in
  (* xs += v of a typed list with an Any (or a list of them): the list changed in place, as dynamic code does *)
  let by_reference = dynamic_now () && (match (op, v.ty) with (A.Add | A.Mult), TAny | A.Add, TList TAny -> true | _ -> false) in
  let typed_list (t : expr) = match t.ty with TList e -> e <> TAny && dyn_boxable [ t ] | _ -> false in
  match target.desc with
  | U.Name (n, _) when by_reference && (match lookup_local fs n with Some var -> typed_list (local_expr fs var target.loc) | None -> false) ->
    let t = local_expr fs (Option.get (lookup_local fs n)) target.loc in
    one (ExprStmt (dyn ("i" ^ dyn_binop op) TAny loc [ to_any loc t; to_any loc v ]))
  | U.Attribute _ when by_reference && (let t = check_expr_ fs target in typed_list t && (match t.e with Field _ -> true | _ -> false)) ->
    one (ExprStmt (dyn ("i" ^ dyn_binop op) TAny loc [ to_any loc (check_expr_ fs target); to_any loc v ]))
  | (U.Attribute _ | U.Subscript (_, { desc = U.Constant _ | U.Name _ | U.BinOp _ | U.UnaryOp _ | U.Attribute _ | U.Subscript _ | U.Call _; _ }))
    when (match v.ty with TClass _ -> reflected (check_expr_ fs target) | _ -> false) -> aug_by_item fs loc target op value
  | U.Name (n, _) when dynamic_now () && (match lookup_local fs n with Some var -> var.vty = TAny | None -> false) ->
    (* x += v of an Any: x = x op v, a list, a set or a dict changed in place as CPython's *)
    let var = Option.get (lookup_local fs n) in
    if List.mem n fs.nonlocals then box fs loc var;
    let t = local_expr fs var target.loc in
    let r = dyn ("i" ^ dyn_binop op) TAny loc [ t; v ] in
    one (Assign (var, r))
  | U.Subscript (b, k) when dynamic_now () && (check_expr_ fs b).ty = TAny ->
    (* v[a:b] += x of an Any: v[a:b] = v[a:b] op x, each part evaluated once (its other targets: aug_by_item) *)
    let b, first = once fs value b in
    let k, second = match k.desc with
      | U.Slice (lo, hi, st) ->
        let part = function
          | None -> (None, [])
          | Some e -> let e, s = once fs value e in (Some e, s) in
        let lo, s1 = part lo in
        let hi, s2 = part hi in
        let st, s3 = part st in
        ({ k with desc = U.Slice (lo, hi, st) }, s1 @ s2 @ s3)
      | _ -> once fs value k in
    let target = { target with desc = U.Subscript (b, k) } in
    let assign = check_stmt fs { U.s = U.Assign ([ target ], inplace_call loc op target value); sloc = loc } in
    first @ second @ assign
  | U.Name (n, _) ->
    let var = match lookup_local fs n with Some v -> v | None -> error loc "%s is used before it is assigned" n in
    if List.mem n fs.nonlocals then box fs loc var;
    let t = local_expr fs var target.loc in
    Dunders.check_iop_below loc t.ty op;
    if Dunders.iop t.ty op <> None then
      let _, x = assign_var fs loc n (Option.get (dunder_iop fs loc t op v)) in
      one (Assign (var, x))
    else if Dunders.aug t.ty op || reflected t then
      let _, x = assign_var fs loc n (check_binop ~aug:true fs loc op t v) in
      one (Assign (var, x))
    else
    let v' = combine t in
    (match t.e with
     | Call (Builtin { bk = AnyGet _; _ }, _, _) ->
       (* an Any narrowed by isinstance: var = var op v, boxed again *)
       let _, x = assign_var fs loc n (check_binop ~aug:true fs loc op t v) in
       one (Assign (var, x))
     | UnionGet _ ->
       (* a local narrowed to one member of its union: var = var op v, stored as that member *)
       let _, x = assign_var fs loc n (check_binop ~aug:true fs loc op t v) in
       one (Assign (var, x))
     | _ -> one (AugLocal (var, op, v')))
  | U.Attribute (b, f) when (match (check_expr_ fs b).ty with TClass c -> has_class_value c f | _ -> false) ->
    (* o.x += v reads the class's x where o has none, and gives o one *)
    let t = check_expr_ fs target in
    (match b.desc, t.ty with
     | U.Name _, (TList _ | TDict _ | TSet _ | TByteArray | TArray _ | TAny) ->
       error loc "an augmented assignment to %s, a %s of the class that an object is given one of too, is not supported yet: write o.%s = o.%s + ... for a new one" f (ty_name t.ty) f f
     | U.Name _, _ -> assign_field fs loc target f (U.mk (U.BinOp (target, op, value)) loc)
     | _ -> error loc "an augmented assignment to %s, an attribute of the class too, is supported on a name yet: name the object first" f)
  | U.Attribute (_, f) -> (
    let t = check_expr_ fs target in
    match t.e with
    | NotNone _ | UnionGet _ ->
      (* a field (of a local or self, read once either way) narrowed to a member: obj.f =
         obj.f op v, which narrows it to the result's member *)
      assign_field fs loc target f (U.mk (U.BinOp (target, op, value)) loc)
    | NarrowedAs _ | Call (Builtin { bk = AnyGet _; _ }, _, _) ->
      error loc "an augmented assignment to a narrowed field is not supported yet"
    | _ ->
    fs.narrowed <- drop_field f fs.narrowed;
    match t.e with
    | Field (_, c, _) when is_namedtuple c && dynamic_now () -> assign_field fs loc target f (U.mk (U.BinOp (target, op, value)) loc)
    | Field (obj, c, fld) ->
      if c.frozen then error loc "%s is frozen" c.cname;
      (* (a field of a generic class, on an instance: of the type it has there) *)
      let fty = member_ty c fld.fty in
      let fld = if equal_ty fty fld.fty then fld else { fld with fty } in
      one (AugField (obj, c, fld, op, combine t))
    | Call (Method m, [ obj ], _) when is_property m && property_setter m <> None ->
      (* a property with a setter: obj.f = obj.f op v, obj evaluated once and first, as
         CPython does (its getter, then v, then its setter) *)
      (match t.ty with
       | TInt | TFloat | TBool | TStr -> ()
       | TFixed _ when m.mhost = None -> ()
       | t when Dunders.aug t op -> ()
       | ty -> error loc "an augmented assignment to a %sproperty holding a %s is not supported yet" (if m.mhost <> None then "host " else "") (ty_name ty));
      let b = match target.desc with U.Attribute (b, _) -> b | _ -> assert false in
      (match obj.e with
       | Local _ | Self -> assign_field fs loc target f (U.mk (U.BinOp (target, op, value)) loc)
       | _ ->
         let tmp = Hidden.prop_object target.loc in
         let target' = U.mk (U.Attribute (a_name tmp b.loc, f)) target.loc in
         let held = check_stmt fs (a_assign tmp b loc) in
         held @ assign_field fs loc target' f (U.mk (U.BinOp (target', op, value)) loc))
    | Call (Method m, [ obj ], _) when is_property m ->
      error loc "%s is a read-only property of %s: it cannot be assigned (CPython: AttributeError: %s)" m.mname (property_owner m) (no_setter_text m obj)
    | _ when Cdata_check.is_place t -> cdata_aug_assign fs loc target op value
    | _ -> error loc "unsupported target")
  | U.Subscript _ -> (
    let t = check_expr_ fs target in
    match t.e with
    | Index ({ ty = TTupleOf _; _ }, _) -> error loc "a tuple cannot be changed"
    | Index ({ ty = TBytes; _ }, _) -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
    | Index (l, i) -> one (AugIndex (l, i, op, combine t))
    | _ when Cdata_check.is_place t -> cdata_aug_assign fs loc target op value
    | _ -> error loc "unsupported target")
  | _ -> error loc "unsupported target"

and aug_by_item fs loc (target : U.expr) op (value : U.expr) =
  (* what [value] may assign another object to while it runs is held: anything but a constant, and
     a local that only this function's statements assign (kept as it is, for its narrowing) *)
  let kept (e : U.expr) =
    Dunders.is_constant e
    || (match e.desc with
        | U.Name ("self", _) when fs.self_cls <> None && lookup_local fs "self" = None -> true
        | U.Name (n, _) -> (
          (not (Dunders.assigns_name value))
          && match lookup_local fs n with
          | Some v -> v.vglobal = None && not (Hashtbl.mem fs.cells v.vname) && not (List.mem n fs.nonlocals)
          | None -> false)
        | _ -> false) in
  let once name (e : U.expr) = if kept e then ([], e) else (check_stmt fs (a_assign name e loc), a_name name e.loc) in
  let pre, target = match target.desc with
    | U.Subscript (b, k) ->
      let pre_b, b = once (Hidden.prop_object b.loc) b in
      let pre_k, k = once (Hidden.item_key k.loc) k in
      (pre_b @ pre_k, { target with desc = U.Subscript (b, k) })
    | U.Attribute (b, f) ->
      let pre, b = once (Hidden.prop_object b.loc) b in
      (pre, { target with desc = U.Attribute (b, f) })
    | _ -> ([], target) in
  let item = Hidden.aug_item target.loc in
  let get = check_stmt fs (a_assign item target loc) in
  let is_byte = match target.desc with U.Subscript (b, _) -> dynamic_now () && (check_expr_ fs b).ty = TByteArray | _ -> false in
  if is_byte then
    (* (what the operator gives, an Any, is stored as a byte) *)
    pre @ get @ check_stmt fs { U.s = U.Assign ([ target ], inplace_call loc op (a_name item target.loc) value); sloc = loc }
  else
  let change = check_stmt fs { U.s = U.AugAssign (a_name item target.loc, op, value); sloc = loc } in
  let set = check_stmt fs { U.s = U.Assign ([ target ], a_name item target.loc); sloc = loc } in
  pre @ get @ change @ set

and once fs value (e : U.expr) : U.expr * stmt list =
  let kept = match e.desc with
    | U.Constant _ -> true
    | U.Name (n, _) -> (
      (not (Dunders.assigns_name value))
      && match lookup_local fs n with
      | Some v -> v.vglobal = None && not (Hashtbl.mem fs.cells v.vname) && not (List.mem n fs.nonlocals)
      | None -> n = "self" && fs.self_cls <> None)
    | _ -> false in
  if kept then (e, []) else
    let v = as_bound (check_any fs e) in
    let x = new_var (Hidden.aug_target e.loc) v.ty in
    Hashtbl.replace fs.vars x.vname x;
    (U.mk (U.Name (x.vname, Made)) e.loc, [ mk_stmt (Assign (x, v)) e.loc ])

and inplace_call loc op (x : U.expr) (v : U.expr) =
  U.mk (U.Call (U.mk (U.Name ((Dynamic.inplace_name (dyn_binop op)), Made)) loc, [ x; v ], [])) loc

and check_if fs loc (test : U.expr) (body : U.stmt list) (orelse : U.stmt list) =
  match static_test fs test with
  | Some b -> check_block fs (if b then body else orelse)
  | None ->
  let one s = [ mk_stmt s loc ] in
  let c = check_cond fs test in
  prove fs (surely_read test) test;
  let then_n, else_n = narrowings fs c in
  let then_n = match List.find_opt (fun (e, _) -> same_expr test e) !match_narrowing with Some (_, n) -> with_subjects fs n @ then_n | None -> then_n in
  let saved = fs.narrowed in
  fs.narrowed <- then_n @ saved;
  (* the else branch does not run after the body: it starts from the count of code run before
     (Narrow.code_ran), and after the if the count is the larger of the branches that run on *)
  let ran = !code_ran in
  let b = check_block fs body in
  let then_ran = !code_ran in
  code_ran := ran;
  let then_end = fs.narrowed in
  fs.narrowed <- else_n @ saved;
  let o = check_block fs orelse in
  let else_end = fs.narrowed in
  let else_ran = !code_ran in
  code_ran := (match (exits ~is_exit:(is_sys_exit fs) body, exits ~is_exit:(is_sys_exit fs) orelse) with
      | true, false -> else_ran
      | false, true -> then_ran
      | _ -> max then_ran else_ran);
  (* after `if x is None: return`, what the other branch narrows holds on *)
  let kept =
    match (exits ~is_exit:(is_sys_exit fs) body, exits ~is_exit:(is_sys_exit fs) orelse) with
    | true, false -> kill_assigned fs (else_n @ saved) orelse
    | false, true -> kill_assigned fs (then_n @ saved) body
    | _ -> kill_assigned fs saved (body @ orelse) in
  (* and what every branch that runs on ends with: after `if self.kids is None: self.kids = []`,
     the field holds a list on both ways *)
  let ends = (if exits ~is_exit:(is_sys_exit fs) body then [] else [ then_end ]) @ (if exits ~is_exit:(is_sys_exit fs) orelse then [] else [ else_end ]) in
  fs.narrowed <- add_missing kept (meet ends);
  let st = mk_stmt (If (c, b, o)) loc in
  if orelse = [] && not (dynamic_now ()) then
    Option.iter (fun (key, tested) ->
        let tested = ref tested and name = ref "the value" in
        let rec path (x : expr) = match x.e with
          | Local v -> v.vname
          | Self -> "self"
          | Field (o, _, f) -> path o ^ "." ^ Syntax.Own_member.unmarked f.fname
          | NotNone (y, _) | UnionGet (y, _) | NarrowedAs (y, _, _, _) | Widen y -> path y
          | _ -> "the value" in
        iter_expr (fun (x : expr) ->
            (match x.e with Local v when v.vid = key -> tested := Defassign.Own v | _ -> ());
            if base_key x = Some key then name := path x) c;
        Hashtbl.replace Defassign.covering st.id (!tested, !name)) (leaves_nothing else_n);
  [ st ]

and check_while fs loc (test : U.expr) (body : U.stmt list) (orelse : U.stmt list) =
  let one s = [ mk_stmt s loc ] in
  if orelse <> [] then error loc "while ... else is not supported yet";
  (* the condition and the body run again after the body: no narrowing the body may undo (nor
     a Literal field's, which a call in the body could) *)
  let start, counted = enter_loop (kill_assigned fs fs.narrowed body) in
  fs.narrowed <- start;
  (* the test runs again after any pass: anything may have run before it (Narrow.frames) *)
  bump ();
  counted ();
  let brk = ref !code_ran and cont = ref !code_ran and at_test = ref [] in
  let c, b = within (FLoop { brk; cont }) (fun () ->
      (* (what was told of its fields is of the first test's alone) *)
      List.iter (fun n -> match lookup_local fs n with
          | Some v -> fs.narrowed <- List.filter (fun (id, _) -> id >= 0 || key_root id <> v.vid) fs.narrowed
          | None -> ()) (W.walrus_in test);
      let before = fs.narrowed in
      let c = check_cond fs test in
      (* `while (node := node.next) is not None`: what narrowed node before the loop holds before
         the next test too only where this one gives it (the body does not assign node, or
         [start] would not have it) *)
      let holds = fst (narrowings fs c) in
      let lost = List.filter (fun vid -> match List.assoc_opt vid before with
          | Some t -> (match List.assoc_opt vid holds with Some u -> not (equal_ty t u) | None -> true)
          | None -> false) (walrus_ids c) in
      let c = if lost = [] then c else (fs.narrowed <- drop_vars lost before; forget_met [ test ]; check_cond fs test) in
      let saved = fs.narrowed in
      fs.narrowed <- fst (narrowings fs c) @ saved;
      fs.loops <- fs.loops + 1;
      let b = check_block fs body in
      fs.loops <- fs.loops - 1;
      at_test := saved;
      fs.narrowed <- kill_assigned fs saved body;
      (c, b)) in
  join [ !brk; !cont ];
  (* a loop that no `break` leaves ends where its test does not hold, and nothing runs between: what that narrows holds after it *)
  if not (W.breaks body) then begin
    let after = fs.narrowed in
    fs.narrowed <- !at_test;
    let ends = snd (narrowings fs c) in
    fs.narrowed <- ends @ after
  end;
  (* under a host that drives the program collect_for() gives False each time *)
  if exists_expr (fun x -> match x.e with Call (Builtin { info = { bcall = CFunc "snakehead::collect_for"; _ }; _ }, _, _) -> true | _ -> false) c then
    Syntax.Diag.warn Syntax.Diag.May_diff test.loc ~hint:"call it once a frame, or count the turns: for _ in range(100): if collect_for(us): break"
      "a loop until collect_for() is True never ends under a host that drives the program, where it does nothing and returns False";
  one (While (c, b))

and loop_else fs loc (body : U.stmt list) (orelse : U.stmt list) (make : U.stmt list -> U.stmt_desc) =
  let flag = Hidden.broke loc in
  let found = ref false in
  let rec block (b : U.stmt list) = List.concat_map stmt b
  and stmt (s : U.stmt) =
    let re d = [ { s with s = d } ] in
    match s.s with
    | U.Break ->
      found := true;
      [ { s with s = U.Assign ([ a_name flag s.sloc ], U.mk (U.Constant (A.Bool true)) s.sloc) }; s ]
    | U.If (c, b, o) -> re (U.If (c, block b, block o))
    | U.With (items, b) -> re (U.With (items, block b))
    | U.Try st | U.Match st -> [ U.of_stmt (Syntax.Ast_walk.map_blocks (fun b -> List.map U.to_stmt (block (List.map U.of_stmt b))) st) ]   (*T*)
    | U.For (t, it, b, o) -> re (U.For (t, it, b, block o))
    | U.While (c, b, o) -> re (U.While (c, b, block o))
    | _ -> [ s ] in
  let body' = block body in
  let loop = { U.s = make body'; sloc = loc } in
  if not !found then List.concat_map (check_stmt fs) (loop :: orelse)
  else begin
    Hashtbl.replace fs.local_names flag ();
    let init = { U.s = U.Assign ([ a_name flag loc ], U.mk (U.Constant (A.Bool false)) loc); sloc = loc } in
    let after = { U.s = U.If (U.mk (U.UnaryOp (A.Not, a_name flag loc)) loc, orelse, []); sloc = loc } in
    List.concat_map (check_stmt fs) [ init; loop; after ]
  end

and loop_body fs loc (body : U.stmt list) make =
  let start, counted = enter_loop (kill_assigned fs fs.narrowed body) in
  fs.narrowed <- start;
  let saved = fs.narrowed in
  (* each pass may follow another: anything may have run before it (Narrow.frames) *)
  bump ();
  counted ();
  let brk = ref !code_ran and cont = ref !code_ran in
  fs.loops <- fs.loops + 1;
  let b = within (FLoop { brk; cont }) (fun () -> check_block fs body) in
  join [ !brk; !cont ];
  fs.loops <- fs.loops - 1;
  fs.narrowed <- kill_assigned fs saved body;
  [ mk_stmt (make b) loc ]

and check_for fs loc (target : U.expr) (iter : U.expr) (body : U.stmt list) (orelse : U.stmt list) =
  if orelse <> [] then error loc "for ... else is not supported yet";
  (* vars(o) or vars(o).items() ...: iterated at once (R6), and the body may not change a field *)
  let vars_call = match iter.desc with
    | U.Call ({ desc = U.Name ("vars", _); _ }, _, _) when builtin_name fs "vars" -> Some iter.loc
    | U.Call ({ desc = U.Attribute ({ desc = U.Call ({ desc = U.Name ("vars", _); _ }, _, _); loc = vl }, ("keys" | "values" | "items")); _ }, [], [])
      when builtin_name fs "vars" -> Some vl
    | _ -> None in
  match vars_call, iter.desc with
  | None, U.Call (({ desc = U.Name ("range", _); _ } as f), [ { desc = U.Starred t; _ } ], []) when builtin_name fs "range" && not (dynamic_now ()) ->
    (* the range of a tuple of ints (what k.indices(n) gives), held first *)
    let x = check_expr fs t in
    let n = match x.ty with
      | TTuple ts when List.for_all (( = ) TInt) ts && List.length ts <= 3 -> List.length ts
      | ty -> error t.loc "range(*t) takes a tuple of one to three ints here, not a %s" (ty_name ty) in
    let v = new_var (Hidden.part "range" t.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    let args = List.init n (fun k -> U.mk (U.Subscript (a_name v.vname t.loc, a_int k t.loc)) t.loc) in
    first :: check_for fs loc target { iter with desc = U.Call (f, args, []) } body orelse
  | _ ->
  match vars_call with
  | Some vl ->
    vars_at := Some vl;
    let stmts = Fun.protect ~finally:(fun () -> vars_at := None) (fun () -> check_for_ fs loc target iter body) in
    vars_loop_body vl stmts;
    stmts
  | None -> check_for_ fs loc target iter body

and check_for_ fs loc (target : U.expr) (iter : U.expr) (source_body : U.stmt list) =
  (* whether range()'s step is known when compiling *)
  let known_step k = let k = check_expr fs k in const_int k <> None || (Types.const_exact k && const_value k <> None) in
  (* (in dynamic code of three ints alone, which are taken as they are; and not in a comprehension, whose list may be asked its size first: range_room) *)
  let counted ints = not (dynamic_now ()) || (fs.comp_state = None && List.for_all (fun (x : U.expr) ->
      (match x.desc with U.Starred _ -> false | _ -> true) && (check_expr fs x).ty = TInt) ints) in
  match iter.desc with
  | U.Call ({ desc = U.Name ("range", _); _ }, [ a; b; k ], []) when builtin_name fs "range" && counted [ a; b; k ] && not (known_step k) ->
    computed_range fs loc target iter.loc ~back:false a b k source_body
  | U.Call ({ desc = U.Name ("reversed", _); _ }, [ { desc = U.Call ({ desc = U.Name ("range", _); _ }, [ a; b; k ], []); loc = rloc } ], [])
    when builtin_name fs "reversed" && builtin_name fs "range" && counted [ a; b; k ] && not (known_step k) ->
    computed_range fs loc target rloc ~back:true a b k source_body
  | _ -> check_for_known fs loc target iter source_body

and check_for_known fs loc (target : U.expr) (iter : U.expr) (source_body : U.stmt list) =
  (* range(a, f(b)) in dynamic code: an a that is no int is found to be none after f has run *)
  let rec later_runs = function
    | (a : U.expr) :: rest ->
      ((match a.desc with U.Constant _ -> false | _ -> true) && List.exists (fun b -> not (a_runs_nothing b)) rest) || later_runs rest
    | [] -> false in
  let orelse = [] in
  let name, body = loop_target fs loc target source_body in
  loop_over := None;
  (* the loop variable, of the element type [ty]; then the loop ([make]) of it and the body *)
  let loop ty make =
    match target.desc, (if fs.comp_state = None then lookup_local fs name else None) with
    | U.Name _, Some v when fs.comp_state = None && not (equal_ty v.vty ty)
                              && (assignable ~target:v.vty ty || member_of_union ~target:v.vty ty || (v.vty = TAny && dynamic_now ())) ->
      (* a variable of a wider type (`for v in ["b"]` of a `v: str | None`, or an Any of dynamic code): assigned from
         a hidden one *)
      let item = Hidden.item target.loc in
      let first_line = { loc with end_line = loc.line; end_col = loc.col } in
      let var = declare_var fs target.loc item ty in
      Option.iter (note_temp var) !loop_over;
      loop_body fs loc ({ U.s = U.Assign ([ target ], U.mk (U.Name (item, Made)) target.loc); sloc = first_line } :: body) (make var)
    | _ ->
    let var = declare_var fs target.loc name ty in
    Option.iter (note_temp var) !loop_over;
    loop_body fs loc body (make var) in
  (* a range whose step dynamic code computes and whose arguments may be no ints: its object, iterated *)
  let computed_step = function
    | [ _; _; s ] -> dynamic_now () && const_int (check_expr fs s) = None
    | _ -> false in
  match iter.desc with
  | U.Call (({ desc = U.Name ("range", _); _ } as f), args, [])
    when builtin_name fs "range" && dynamic_now () && later_runs args && List.length args <= 3 && not (computed_step args)
         && List.for_all (fun (a : U.expr) -> match a.desc with U.Starred _ -> false | _ -> true) args ->
    (* each held first, and then asked for its int in turn *)
    let held, names = List.split (List.mapi (fun i (a : U.expr) -> match a.desc with
        | U.Constant _ -> ([], a)
        | _ when const_int (check_expr fs a) <> None -> ([], a)
        | _ ->
          let v, s = hold_hidden fs loc (Printf.sprintf "range%d" i) a.loc (as_bound (check_expr fs a)) in
          ([ s ], a_name v.vname a.loc)) args) in
    List.concat held @ check_for_known fs loc target { iter with desc = U.Call (f, names, []) } source_body
  | U.Call ({ desc = U.Name ("range", _); _ }, args, []) when builtin_name fs "range" && not (dynamic_now () && (later_runs args || computed_step args)) ->
    let start, stop, step = range_args fs iter.loc args in
    let pre, start, stop = range_room fs loc target source_body iter.loc start stop step in
    pre @ loop TInt (fun var b -> ForRange (var, start, stop, step, b))
  | U.Call ({ desc = U.Name ("reversed", _); _ }, [ { desc = U.Call ({ desc = U.Name ("range", _); _ }, args, []); loc = rloc } ], [])
    when builtin_name fs "reversed" && builtin_name fs "range" ->
    (* the range backwards: from its last value down to start, by -step *)
    let start, stop, step = range_args fs rloc args in
    let room, start, stop = range_room fs loc target source_body rloc start stop step in
    let pre, start = match start.e with
      | Int _ | Const _ | Local _ -> (room, start)
      | _ ->
        (* start is read twice: once into a temporary *)
        let v = declare_var fs rloc (Hidden.start rloc) TInt in
        ([ mk_stmt (Assign (v, start)) loc ], mk (Local v) TInt rloc) in
    let first = call_builtin RangeLast TInt rloc [ start; stop; mk (Int step) TInt rloc ] in
    let past = mk (Arith (A.Sub, start, mk (Int step) TInt rloc)) TInt rloc in
    pre @ loop TInt (fun var b -> ForRange (var, first, past, Int64.neg step, b))
  | U.Call ({ desc = U.Name ("iter", _); _ }, [ inner ], []) when builtin_name fs "iter" ->
    (* for x in iter(xs) is for x in xs *)
    check_for fs loc target inner body orelse
  | U.Call ({ desc = U.Name ("enumerate", _); _ }, src :: rest, kws) when builtin_name fs "enumerate"
      && (match (rest, kws) with
          | [], [] -> true
          | [ st ], [] | [], [ { U.arg = Some "start"; value = st; _ } ] ->
            (* the count is read first: a name only where xs runs no code that could change it
               (a cell a call assigns) *)
            (match st.desc with U.Name _ -> a_runs_nothing src | _ -> a_runs_nothing st)
          | _ -> false) ->
    (* for t in enumerate(xs, start): a loop over xs itself, with a count (no iterator):
         count = start
         for counted in xs:
             t = count, counted
             count += 1
             ...
       (a start that runs code, or a name read where xs runs code, stays an iterator, which
       evaluates it after xs) *)
    let l = iter.loc in
    let start = match (rest, kws) with [ st ], _ -> st | _, [ k ] -> k.value | _ -> U.mk (U.Constant (A.Int "0")) l in
    let count = Hidden.count l and counted = Hidden.counted l in
    List.iter (fun n -> Hashtbl.replace fs.local_names n ()) [ count; counted ];
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    let st s = { U.s; sloc = first_line } in
    let x = int_arg fs start "enumerate()'s start must be an int" in
    let var = declare_var fs l count TInt in
    let init = mk_stmt (Assign (var, x)) loc in
    let step = [ st (U.Assign ([ target ], U.mk (U.Tuple [ a_name count l; a_name counted l ]) l));
                 st (U.AugAssign (a_name count l, A.Add, U.mk (U.Constant (A.Int "1")) l)) ] in
    let saved = !comp_pairs in
    (match target.desc with U.Name (n, _) when fs.comp_state <> None -> comp_pairs := n :: saved | _ -> ());
    let loop = Fun.protect ~finally:(fun () -> comp_pairs := saved) (fun () ->
        check_for fs loc (a_name counted target.loc) src (step @ source_body) orelse) in
    init :: loop
  | _ when enum_named fs iter <> None ->
    let en = Option.get (enum_named fs iter) in
    let all = call_builtin (EnumAll en) (TList (TEnum en)) iter.loc [] in
    loop (TEnum en) (fun var b -> ForList (var, all, b))
  | U.Call ({ desc = U.Name (g, _); _ }, args, kws) when (match global_of fs g with
      | Some (GFunc ({ generator = Some _; fast = { type_params = []; _ }; _ } as f)) -> not (implicit_func f) && func_variants fs f = [] | _ -> false) ->
    let fn = match Hashtbl.find fs.menv.globals g with GFunc f -> f | _ -> assert false in
    let xs, order = bind_args fs iter.loc fn.fsig.params args kws in
    let call = mk (Call (Func fn, xs, order)) fn.fsig.ret iter.loc in
    loop (Option.get fn.generator) (fun var b -> ForIter (var, call, b))
  | U.Call (({ desc = U.Attribute (d, (("keys" | "values" | "items") as view)); _ } as callee), [], [])
    when (match d.desc with U.Call ({ desc = U.Name ("super", _); _ }, [], []) -> false | _ -> true) -> (
    (* d checked once: a dict's view, or another object's method (super().items() is a
       base method's call, checked as any other below) *)
    let d' = check_expr fs d in
    match d'.ty with
    | TDict (k, v) ->
      let elt = match view with "keys" -> k | "values" -> v | _ -> TTuple [ k; v ] in
      (* the view is an iterable of the loop only (as a list type here) *)
      let it = call_builtin_ (DictView view) (TList elt) iter.loc [ d' ] [ 0 ] in
      loop elt (fun var b -> ForList (var, it, b))
    | _ -> for_iterate fs iter loop (method_call fs iter.loc callee d' view [] []))
  | U.Tuple ((_ :: _) as elts) when not (List.exists (fun (x : U.expr) -> match x.desc with U.Starred _ -> true | _ -> false) elts) ->
    (* for x in (a, b, c): the items, checked once each, as the list [a, b, c] of the one type
       they share (or join to, as the branches of an if-expression do): the loop runs over it *)
    let xs = List.map (fun (x : U.expr) -> unwiden (check_expr fs x)) elts in
    let tys = List.map (fun (x : expr) -> x.ty) xs in
    let all_assign c = List.for_all (fun u -> assignable ~target:c u) tys in
    let t =
      match List.find_opt all_assign tys with
      (* functions of dynamic code: boxed where they are named, by which each stays the one object it is *)
      | Some (TFunc _) when dyn_boxable xs -> TAny
      | Some t -> t
      | None -> (
        (* `T` and None: a T | None *)
        let some = List.filter (fun u -> u <> TNone) tys in
        match List.find_opt (fun c -> List.for_all (fun u -> assignable ~target:c u) some) some with
        | Some c when List.mem TNone tys ->
          if is_reference c then TOptional c else union_ty iter.loc [ (iter.loc, c); (iter.loc, TNone) ]
        | _ when dyn_boxable xs || mixed_now () -> TAny
        | _ ->
          error iter.loc
            "iterating a tuple whose items have no one type (%s): the loop variable needs one; write the items as a list of a declared type (CPython would run it)"
            (String.concat ", " (List.map ty_name tys))) in
    if t = TNone then error iter.loc "iterating a tuple of None is not supported";
    let es = if t = TAny && not (dyn_boxable xs) then List.map (fun (x : U.expr) -> to_any x.loc (as_bound (check_expr fs ~expected:TAny x))) elts   (* (a display is an Any's object from the start) *)
      else List.map (fun (x : expr) -> expect_ty x.loc ~target:t x) xs in
    loop t (fun var b -> ForList (var, mk (ListLit es) (TList t) iter.loc, b))
  (* for a, b in zip(xs, ys) of dynamic code, all of them lists and arrays of types that are known: the pairs are the loop's alone,
     so they need be no objects *)
  | U.Call ({ desc = U.Name ("zip", _); _ }, (_ :: _ as args), [])
    when mixed_now () && builtin_name fs "zip"
         && (match target.desc with
             | U.Tuple ts -> List.compare_lengths ts args = 0 && List.for_all (fun (t : U.expr) -> match t.desc with U.Name _ -> true | _ -> false) ts
             | _ -> false)
         && List.for_all (fun (a : U.expr) -> match a.desc with
             | U.Name _ | U.Attribute _ -> (match (as_bound (check_expr fs a)).ty with TList t -> t <> TAny && not (Implicit.mentions_placeholder t) | TArray _ -> true | _ -> false)
             | _ -> false) args ->
    for_iterate fs iter loop (builtin_zip fs iter.loc args [])
  | _ when Cdata_check.any () && Cdata_check.is_array (check_expr fs iter).ty ->
    (* an array of C's: each item when the loop comes to it, as cffi's iterator reads them *)
    let n = Hidden.prop_object iter.loc and k = Hidden.count iter.loc in
    let l = iter.loc in
    let held = check_stmt fs (a_assign n iter loc) in
    let len = Option.get (Cdata_check.builtin l "len" (check_expr fs (a_name n l))) in
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    let item = { U.s = U.Assign ([ target ], U.mk (U.Subscript (a_name n l, a_name k l)) l); sloc = first_line } in
    let var = declare_var fs l k TInt in
    held @ loop_body fs loc (item :: source_body) (fun b -> ForRange (var, mk (Int 0L) TInt l, len, 1L, b))
  | _ -> for_iterate fs iter loop (check_expr fs iter)

and computed_range fs loc (target : U.expr) rloc ~back a b k body =
  List.iter (fun x -> ignore (int_arg fs x "range() takes ints")) [ a; b; k ];
  let at desc = U.mk desc rloc in
  let name part = at (U.Name ((Hidden.part part rloc), Made)) in
  let int n = at (U.Constant (A.Int (string_of_int n))) in
  let bin x op y = at (U.BinOp (x, op, y)) in
  let stmt s = { U.s; sloc = loc } in
  let set part x = stmt (U.Assign ([ name part ], x)) in
  let start = name "range_start" and step = name "range_step" and i = name "range_at" and n = name "range_count" in
  let positive = at (U.Compare (step, [ A.Gt ], [ int 0 ])) in
  let count = bin (bin (bin (bin (name "range_stop") A.Sub start) A.Add step) A.Sub (at (U.IfExp (positive, int 1, bin (int 0) A.Sub (int 1))))) A.FloorDiv step in
  let place = if back then bin (bin n A.Sub (int 1)) A.Sub i else i in
  let zero = at (U.Call (at (U.Name ((Hidden.builtin "ValueError"), Made)), [ at (U.Constant (A.Str "range() arg 3 must not be zero")) ], [])) in
  let bounds = check_block fs [
    set "range_start" a; set "range_stop" b; set "range_step" k;
    stmt (U.If (at (U.Compare (step, [ A.Eq ], [ int 0 ])), [ stmt (U.Raise (Some zero, None)) ], [])) ] in
  bounds @
  if not !Syntax.Int_mode.bigint then begin
    (* an int of a fixed size: the count, on 64 unsigned bits (range_count), counted down; what is added to
       the place after the last value wraps, and is not read *)
    let part p = check_expr fs (name p) in
    let count = call_rt (runtime ~allocates:nothing ~level:Pure (CFunc "snakehead::range_count")) (TFixed U64) rloc [ part "range_start"; part "range_stop"; part "range_step" ] in
    let left = declare_var fs rloc (Hidden.part "range_count" rloc) (TFixed U64) in
    let counted = mk_stmt (Assign (left, count)) loc in   (* (before the loop: their ids are their order) *)
    let n = name "range_count" in
    let last = if not back then [] else
        (match (part "range_start").e with
         | Local v -> [ mk_stmt (Assign (v, call_builtin RangeLast TInt rloc [ part "range_start"; part "range_stop"; part "range_step" ])) loc ]
         | _ -> assert false) in
    let loop = check_block fs [ stmt (U.While (at (U.Compare (n, [ A.NotEq ], [ int 0 ])),
                                      { U.s = U.Assign ([ target ], start); sloc = target.loc }
                                      :: stmt (U.AugAssign (start, (if back then A.Sub else A.Add), step))
                                      :: stmt (U.AugAssign (n, A.Sub, int 1)) :: body, [])) ] in
    (counted :: last) @ loop
  end
  else check_block fs [
    set "range_count" count;
    stmt (U.For (i, at (U.Call (at (U.Name ("range", Made)), [ n ], [])),
                 { U.s = U.Assign ([ target ], bin start A.Add (bin place A.Mult step)); sloc = target.loc } :: body, [])) ]

and loop_target fs loc (target : U.expr) (body : U.stmt list) =
  match target.desc with
  | U.Name (n, _) -> (n, body)
  | U.Tuple _ | U.List _ ->
    (* (a nested one, `for i, (a, b) in ...`, as its assignment unpacks it) *)
    let item = Hidden.item target.loc in
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    Hashtbl.replace fs.local_names item ();
    (item, { U.s = U.Assign ([ target ], U.mk (U.Name (item, Made)) target.loc); sloc = first_line } :: body)
  | _ -> error target.loc "only a name or a tuple is supported as a loop target yet"

and int_arg fs (a : U.expr) message =
  let x = settle (Raises "'NoneType' object cannot be interpreted as an integer") (check_expr fs a) in
  (* (its __index__; a TypeError where it has none) *)
  let x = if dyn_any [ x ] then dyn_to a.loc ~target:TInt (dyn "builtin:index_of" TAny a.loc [ x ]) else x in
  if x.ty <> TInt then error a.loc "%s" message;
  x

and range_room fs loc (target : U.expr) (body : U.stmt list) rloc (start : expr) (stop : expr) step =
  let whole = match fs.comp_state, body with
    | Some { cs_kind = `List; cs_append; _ }, [ s ] -> same_stmt s cs_append && (match target.desc with U.Name (n, _) -> n = Hidden.elt | _ -> false)
    | _ -> false in
  let small (e : expr) = match const_int e with Some n -> Int64.abs n < 0x100000000000000L && n <> Int64.min_int | None -> false in
  if not (whole && dynamic_now () && !Syntax.Int_mode.bigint) || (small start && small stop) then ([], start, stop)
  else begin
    let at desc = U.mk desc rloc in
    let int n = at (U.Constant (A.Int (Int64.to_string n))) in
    let name part = at (U.Name ((Hidden.part part rloc), Made)) in
    let hold part x =
      let v = declare_var fs rloc (Hidden.part part rloc) TInt in
      (mk_stmt (Assign (v, x)) loc, mk (Local v) TInt rloc) in
    let first, start = hold "range_start" start in
    let second, stop = hold "range_stop" stop in
    let span = at (U.BinOp (name "range_stop", A.Sub, name "range_start")) in
    let count =
      if step = 1L then span
      else if step > 0L then at (U.BinOp (at (U.BinOp (span, A.Add, int (Int64.pred step))), A.FloorDiv, int step))
      else
        (* (the same of the range the other way round: -step may be no int of 64 bits, so step stays below 0) *)
        at (U.BinOp (at (U.BinOp (span, A.Add, at (U.UnaryOp (A.USub, int (Int64.neg (Int64.succ step)))))), A.FloorDiv, at (U.BinOp (at (U.UnaryOp (A.USub, int (Int64.neg (Int64.succ step)))), A.Sub, int 1L)))) in
    let stmt s = { U.s; sloc = loc } in
    let raised exc args = stmt (U.Raise (Some (a_call (Hidden.builtin exc) args rloc), None)) in
    let above n b = stmt (U.If (at (U.Compare (count, [ A.Gt ], [ int n ])), b, [])) in
    let checked = check_block fs [
      above 0x200000000000000L   (* (2 ** 60 bytes, 8 an item) *)
        [ above Int64.max_int [ raised "OverflowError" [ at (U.Constant (A.Str "Python int too large to convert to C ssize_t")) ] ];
          raised "MemoryError" [] ] ] in
    ((first :: second :: checked), start, stop)
  end

and range_args fs loc (args : U.expr list) =
  let ints = List.map (fun a -> int_arg fs a "range() takes ints") args in
  match ints with
  | [ stop ] -> (mk (Int 0L) TInt loc, stop, 1L)
  | [ start; stop ] -> (start, stop, 1L)
  | [ start; stop; step ] -> (
    (* a literal, a constant, or a constant expression of 64 bits (2**62) *)
    let folded = match const_int step with
      | Some s -> Some s
      | None -> if Types.const_exact step then const_value step else None in
    match folded with
    | Some 0L -> error step.loc "range() step must not be zero"
    | Some s -> (start, stop, s)
    | None -> error step.loc "range() step must be a constant yet")
  | _ -> error loc "range() takes 1 to 3 arguments"

and for_iterate fs (iter : U.expr) loop (it : expr) =
  let it = enum_class_value fs (settle (Raises "'NoneType' object is not iterable") it) in
  let it = match it.ty with TSet _ -> as_seq it | _ -> it in
  loop_over := Some it;
  match it.ty with
  | TList t -> loop t (fun var b -> ForList (var, it, b))
  | TTupleOf t -> loop t (fun var b -> ForList (var, as_seq it, b))
  | TDict (k, _) -> loop k (fun var b -> ForList (var, it, b))   (* a dict iterates its keys *)
  | TDictView (w, k, v) -> loop (dview_elt w k v) (fun var b -> ForList (var, it, b))   (* live: the dict's iterator *)
  | TBytes | TByteArray -> loop TInt (fun var b -> ForList (var, it, b))   (* each byte as an int *)
  | TArray t -> loop t (fun var b -> ForList (var, it, b))
  | TStr ->   (* each code point as a str *)
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) iter.loc [ it ] [ 0 ] in
    loop TStr (fun var b -> ForList (var, chars, b))
  | TSet _ | TFrozenSet _ -> error iter.loc "a set is iterated through sorted(s): its own order is CPython's hash order"
  | TEnum en when is_flag en ->
    (* a Flag value: its members of one bit, in definition order, as CPython iterates it *)
    let ms = call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "enum_value_members_")) (TList it.ty) iter.loc [ it ] in
    loop it.ty (fun var b -> ForList (var, ms, b))
  | TAny | TClass _ when it.ty = TAny && dynamic_now () || dyn_boxable [ it ] ->
    (* walked one value at a time (a generator resumed for each), not closed when the loop is
       left: what holds it lets go of it *)
    let xs = call_builtin (IterOp "borrow") (TIter TAny) iter.loc [ dyn "iter" (TIter TAny) iter.loc [ it ] ] in
    loop TAny (fun var b -> ForIter (var, xs, b))
  | TAny -> any_use iter.loc "iterating it"
  | TIter t | TGen (t, _, _) -> loop t (fun var b -> ForIter (var, it, b))   (* a generator value, or a generator method's *)
  | TClass _ when Dunders.host_container it.ty <> None ->
    (* a host container: `for k in 0, 1, ...: if not k < len(o): break; x = o.at(k); body`, the length
       read again at each step, as CPython walks a class by its __getitem__ *)
    let l = iter.loc in
    let _, len, at = Option.get (Dunders.host_container it.ty) in
    let held = declare_var fs l (Hidden.host_container l) it.ty and k = declare_var fs l (Hidden.host_index l) TInt in
    Hashtbl.replace fs.local_names held.vname (); Hashtbl.replace fs.local_names k.vname ();
    let hold = mk_stmt (Assign (held, it)) l in
    let o = mk (Local held) it.ty l and i = mk (Local k) TInt l in
    let stop = mk (Not (mk (Compare (A.Lt, i, mk (Call (Method len, [ o ], [ 0 ])) TInt l)) TBool l)) TBool l in
    let left = mk_stmt (If (stop, [ mk_stmt Break l ], [])) l in
    let id = fresh_id () in   (* (before the body's: ids go up in the order statements run) *)
    Hashtbl.replace pctx.stmt_ids id l;
    let loops = loop at.msig.ret (fun var b ->
        let item = { (mk_stmt (Assign (var, mk (Call (Method at, [ o; i ], [ 0; 1 ])) at.msig.ret l)) l) with id } in
        ForRange (k, mk (Int 0L) TInt l, mk (Int (Syntax.Int_mode.max_value ())) TInt l, 1L, left :: item :: b)) in
    hold :: loops
  | TClass c when Dunders.find it.ty "__iter__" <> None -> for_iterate fs iter loop (dunder_iter fs iter.loc it c)
  (* a typed tuple: the list of its items, of one type, or of Anys in dynamic code *)
  | TTuple (t :: rest) when List.for_all (equal_ty t) rest || dyn_boxable [ it ] ->
    let xs = items_taken fs it in
    let t = match xs.ty with TList t -> t | t -> t in
    loop t (fun var b -> ForList (var, xs, b))
  | t -> error iter.loc "iterating a %s is not supported yet" (ty_name t)

(* -- the trial's switch ------------------------------------------------------------------------------------------ *)

let questions = ref 0

let scopes fs : U.scopes =
  let bound (f : fscope) =
    let t = Syntax.Ast_walk.assigned_names f.body_ast in
    Hashtbl.iter (fun n () -> Hashtbl.replace t n ()) (Syntax.Ast_walk.handler_names f.body_ast);
    List.iter (fun n -> Hashtbl.replace t n ()) f.param_names;
    List.iter (fun (n, _) -> Hashtbl.remove t n) (Syntax.Ast_walk.global_decls f.body_ast);
    List.iter (Hashtbl.remove t) (Syntax.Ast_walk.nonlocal_names f.body_ast);
    t in
  let rec around f = match f.outer with Some o when o.function_scope -> let t = bound o and more = around o in (fun n -> Hashtbl.mem t n || more n) | _ -> fun _ -> false in
  let own = if fs.function_scope then bound fs else Hashtbl.create 1 in
  let top = match Hashtbl.find_opt Check.module_bodies !cur_mod with Some b -> Syntax.Ast_walk.assigned_names b | None -> Hashtbl.create 1 in
  let globals = fs.menv.globals in
  { own = (fun n -> n = "self" && fs.self_cls <> None || Hashtbl.mem own n); outer = around fs; top = (fun n -> Hashtbl.mem top n || Hashtbl.mem globals n) }

(* a body is lowered whole, before anything of it is checked *)
let lowered : (A.loc, A.stmt list) Hashtbl.t = Hashtbl.create 64
let lower fs =
  if fs.body_ast <> [] && not (List.memq fs.body_ast (Hashtbl.find_all lowered (List.hd fs.body_ast).sloc)) then begin
    Hashtbl.add lowered (List.hd fs.body_ast).sloc fs.body_ast;
    let sc = Some (scopes fs) in
    List.iter (fun s -> ignore (U.stmt sc s)) fs.body_ast
  end

let hear : type a. fscope -> a Semantic_crossing.asked -> (unit -> a) -> a = fun fs asked k ->
  lower fs;
  incr questions;
  let exprs = List.map U.of_ast in
  match asked with
  | Semantic_crossing.Expr (e, expected) ->
    check_expr fs ?expected (U.of_ast e)
  | Semantic_crossing.Cond e -> check_cond fs (U.of_ast e)
  | Semantic_crossing.Call (loc, f, args, kws, expected) -> check_call fs ?expected loc (U.of_ast f) (exprs args) (List.map U.of_keyword kws)
  | Semantic_crossing.Block b -> check_block fs (List.map U.of_stmt b)
  | Semantic_crossing.Stmt s -> check_unit fs (U.of_stmt s)
  | Semantic_crossing.Match _ -> k ()
  | Semantic_crossing.Fields _ -> k ()

(* another program *)
let reset () = Hashtbl.reset lowered; U.reset ()

let install () =
  Semantic_crossing.listener := Some { hear };
  Semantic_crossing.function_ := Some check_function
