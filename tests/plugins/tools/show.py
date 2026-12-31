"""Reports what a check is told of each expression that has a type or a callee, and of each function."""
from snakehead import plugin


@plugin.check(tag="show.types")
def types(module, report):
    for e in module.walk(plugin.Expression):
        if isinstance(e, plugin.Call):
            report(e, f"Call {e.callee} gives {e.type}")
        elif e.type is not None and not isinstance(e, plugin.Constant):
            report(e, f"{type(e).__name__} {e.type}")
    for f in module.walk(plugin.FunctionDef):
        ps = ", ".join([f"{p.name} {p.kind} {p.type}" for p in f.parameters])
        report(f, f"def {f.name}({ps}) gives {f.returns_type}")
    for c in module.walk(plugin.Constant):
        report(c, f"{c.kind} {c.value!r}")
