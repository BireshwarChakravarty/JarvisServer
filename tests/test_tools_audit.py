"""Every tool accepts exactly what it tells the brain it takes: a mismatch only shows up as a failed action
on someone's Mac."""
import inspect

import jarvis.tools.builtin  # noqa: F401  (registers the tools)
from jarvis.tools.registry import registry


def test_every_tool_matches_its_schema():
    problems = []
    for t in registry._tools.values():
        params = list(inspect.signature(t.func).parameters.values())
        if not params or params[0].name != "ctx":
            problems.append(f"{t.name}: first parameter must be ctx")
            continue
        names = {p.name for p in params[1:]}
        accepts_any = any(p.kind is p.VAR_KEYWORD for p in params)
        props = set(t.input_schema.get("properties", {}))
        required = set(t.input_schema.get("required", []))
        if not accepts_any and props - names:
            problems.append(f"{t.name}: schema offers {sorted(props - names)} the function doesn't take")
        if required - props:
            problems.append(f"{t.name}: requires {sorted(required - props)} that aren't described")
        no_default = {p.name for p in params[1:] if p.default is p.empty and p.kind not in (p.VAR_KEYWORD, p.VAR_POSITIONAL)}
        if no_default - required:
            problems.append(f"{t.name}: {sorted(no_default - required)} have no default but aren't required")
        if not t.description.strip():
            problems.append(f"{t.name}: no description")
        for k, v in t.input_schema.get("properties", {}).items():
            if "type" not in v or not v.get("description"):
                problems.append(f"{t.name}.{k}: needs a type and a description")
    assert problems == [], "\n".join(problems)


def test_tool_names_are_unique_and_there_are_plenty():
    names = [t.name for t in registry._tools.values()]
    assert len(names) == len(set(names)) and len(names) >= 60
