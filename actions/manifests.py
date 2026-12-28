"""Checks every action manifest: strict YAML (no duplicate key), every inputs.x declared, every fromJSON of a step output guarded.

python3 - <actions folder> < actions/manifests.py
"""
import pathlib
import re
import sys

import yaml


class Strict(yaml.SafeLoader):
    """PyYAML keeps the last of two equal keys; GitHub refuses the manifest."""


def mapping(loader, node):
    seen = set()
    for key, _ in node.value:
        name = loader.construct_object(key)
        if name in seen:
            raise yaml.constructor.ConstructorError(None, None, f"duplicate key '{name}'", key.start_mark)
        seen.add(name)
    return loader.construct_mapping(node)


Strict.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)

EXPRESSION = re.compile(r"\$\{\{(.*?)\}\}", re.S)
INPUT = re.compile(r"(?<![\w.-])inputs(?:\.([\w-]+)|\[\s*'([^']+)'\s*\])")
# a composite action with a nested post step has its expressions evaluated again in the post phase, where the step
# outputs are empty: fromJSON('') fails the job, write fromJSON(steps.x.outputs.json || '{}')
UNGUARDED = re.compile(r"fromJSON\(\s*steps\.[\w-]+\.outputs\.[\w-]+\s*\)")


def expressions(value, key=None):
    if isinstance(value, dict):
        for name, child in value.items():
            yield from expressions(child, name)
    elif isinstance(value, list):
        for child in value:
            yield from expressions(child, key)
    elif isinstance(value, str):
        found = EXPRESSION.findall(value)
        # an `if` (also pre-if, post-if) is an expression even without ${{ }}
        yield from found if found or not str(key).endswith("if") else [value]


def problems(path):
    try:
        manifest = yaml.load(path.read_text(encoding="utf-8"), Loader=Strict)
    except yaml.YAMLError as error:
        return [str(error)]
    # input names are case-insensitive for GitHub
    declared = {name.lower() for name in manifest.get("inputs") or {}}
    used = {
        dotted or quoted
        for part in (manifest.get("runs"), manifest.get("outputs"))
        for expression in expressions(part)
        for dotted, quoted in INPUT.findall(expression)
    }
    found = [f"inputs.{name} is used but not declared" for name in sorted(used) if name.lower() not in declared]
    unguarded = {match for expression in expressions(manifest) for match in UNGUARDED.findall(expression)}
    return found + [f"{match} without fallback (|| '{{}}')" for match in sorted(unguarded)]


root = pathlib.Path(sys.argv[1])
manifests = sorted([*root.rglob("action.yml"), *root.rglob("action.yaml")])
failed = 0
for path in manifests:
    for problem in problems(path):
        print(f"{path.relative_to(root).as_posix()}: {problem}")
        failed += 1
print(f"{len(manifests)} manifests, {failed} problems")
sys.exit(1 if failed or not manifests else 0)
