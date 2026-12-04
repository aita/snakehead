"""Imported after registry by tables.py: reads registry's variables while it is initialised."""
import registry

RULES = {"levels": len(registry.LEVELS), "players": len(registry.REGISTRY)}
DONE = registry.log("rules")


def rule_count() -> int:
    return len(RULES) + DONE
