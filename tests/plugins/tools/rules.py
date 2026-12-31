import names  # (a file of the plugin's own beside it)
from snakehead import plugin


@plugin.check(tag="game.float-equal")
def float_equal(module: plugin.Module, report: plugin.Report) -> None:
    for e in module.walk(plugin.Compare):
        if e.op == "==" and e.left.type == "float":
            report(e, "compare floats with math.isclose()")


@plugin.check(tag="game.blocking")
def blocking(module: plugin.Module, report: plugin.Report) -> None:
    for f in module.walk(plugin.FunctionDef):
        for call in f.walk(plugin.Call):
            if f.is_async and call.callee in names.BLOCKING:
                report(call, f"{call.callee}() stops every task", error=True, hint="await a coroutine's sleep()")


@plugin.check(tag="game.title")
def title(module: plugin.Module, report: plugin.Report) -> None:
    if module.name != "__main__" and not module.source.startswith('"""'):
        report(module, "a module starts with its title")


@plugin.check(tag="game.words")
def words(module: plugin.Module, report: plugin.Report) -> None:
    refused = plugin.read("words.txt").split()
    for n in module.walk(plugin.Name):
        if n.id in refused:
            report(plugin.Place(n.line), f"the name {n.id} is not to be used")
