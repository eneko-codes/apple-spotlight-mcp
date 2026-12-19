#!/bin/bash
set -euo pipefail

BINARY="$1"
MANIFEST="$2"

ANSWERS="$(
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"check-tools","version":"1"}}}}'
    echo '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"check-tools","version":"1"}}}}'
    sleep 3
  } | "$BINARY" 2>/dev/null || true
)"

ANSWERS="$ANSWERS" python3 - "$MANIFEST" <<'PYTHON'
import json
import os
import re
import sys

LONGEST_DESCRIPTION = 4000
EFFECTS = {"read", "create", "update", "delete", "send", "run"}
HINTS = ("readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint")
NAMED_VERBS = {"delete", "move", "send", "run", "close", "terminate", "replace", "revert", "restore"}
IDENTIFIER = re.compile(r"(^|_)ids?$|[iI]dentifiers?$")
BORROWED_RESULT = re.compile(r"\bas ([a-z]+_[a-z_]+) (does|lists|returns|reads|gives|describes|shows)\b")

manifest = json.load(open(sys.argv[1]))
answers = {}
for line in os.environ["ANSWERS"].splitlines():
    message = json.loads(line)
    answers[message.get("id")] = message.get("result", {})
for identifier, method in ((1, "server/discover"), (2, "tools/list")):
    if identifier not in answers:
        sys.exit(f"!! the server does not answer {method}")
    if answers[identifier].get("resultType") != "complete":
        sys.exit(f"!! the server answers {method} without resultType complete, so it does not speak MCP 2026-07-28")

tools = answers[2]["tools"]
names = {tool["name"] for tool in tools}
problems = []


def report(tool, problem):
    problems.append(f"{tool}: {problem}")


def units(text):
    return len(text.encode("utf-16-le")) // 2


def undescribed(schema, path):
    for name, member in (schema.get("properties") or {}).items():
        place = f"{path}{name}"
        if not member.get("description"):
            yield place
        yield from undescribed(member, place + ".")
        yield from undescribed(member.get("items") or {}, place + "[].")


if units(answers[1].get("instructions", "")) > LONGEST_DESCRIPTION:
    report("instructions", f"longer than {LONGEST_DESCRIPTION} characters. A client cuts the rest.")
listed = {tool["name"] for tool in manifest.get("tools", [])}
for name in sorted(listed ^ names):
    report(name, "is in only one of manifest.json and tools/list. Make them equal.")

for tool in tools:
    name = tool["name"]
    description = tool.get("description", "")
    schema = tool["inputSchema"]
    properties = schema.get("properties") or {}
    required = set(schema.get("required") or [])
    hints = tool.get("annotations") or {}
    declared = tool.get("_meta") or {}
    effect = declared.get("codes.eneko.mcp/effect")
    unconfirmed = declared.get("codes.eneko.mcp/unconfirmedBecause")
    paragraphs = [" ".join(part.split()) for part in description.split("\n\n")]
    returns = [part for part in paragraphs if part.startswith("Returns")]

    if not tool.get("title"):
        report(name, "has no title.")
    if units(description) > LONGEST_DESCRIPTION:
        report(name, f"has a description longer than {LONGEST_DESCRIPTION} characters. A client cuts the rest.")
    if not returns:
        report(name, "does not say what it returns. Add a paragraph that starts with Returns and lists every field.")
    for part in returns:
        borrowed = BORROWED_RESULT.search(part)
        if borrowed:
            report(name, f"explains its result by pointing at {borrowed.group(1)}. List the fields here.")
    for place in undescribed(schema, ""):
        report(name, f"does not describe the argument {place}.")
    if schema.get("additionalProperties") is not False:
        report(name, "accepts arguments it does not know. Set additionalProperties to false.")
    for argument, member in properties.items():
        text = member.get("description", "")
        if IDENTIFIER.search(argument) and "examples" not in member and not re.search(r"\b[a-z]+_[a-z_]+\b", text):
            report(name, f"does not say which tool gives {argument}. Name it in the argument's description, or give examples.")

    missing = [hint for hint in HINTS if not isinstance(hints.get(hint), bool)]
    if missing:
        report(name, f"does not declare {', '.join(missing)}.")
    if effect not in EFFECTS or not declared.get("codes.eneko.mcp/object"):
        report(name, "does not declare its effect and the kind of object it acts on.")
        continue
    if hints.get("readOnlyHint") is not (effect == "read"):
        report(name, f"has effect {effect} and readOnlyHint {hints.get('readOnlyHint')}. One of them is false.")
    if effect == "delete" and hints.get("destructiveHint") is not True:
        report(name, "deletes and does not declare destructiveHint.")
    verbs = set(name.split("_")[1:])
    if "delete" in verbs and effect != "delete":
        report(name, f"is called delete and declares effect {effect}.")
    if (effect in {"delete", "send", "run"} or verbs & NAMED_VERBS) and not required & {"expected_name", "expected_names"}:
        report(name, "acts on an object without requiring expected_name or expected_names, so nobody can see which.")
    risky = hints.get("destructiveHint") or (hints.get("openWorldHint") and effect != "read")
    if risky and "confirm" not in required and not unconfirmed:
        report(name, "is destructive or leaves the Mac without requiring confirm. Require it, or declare unconfirmedBecause.")
    if not risky and "confirm" in required:
        report(name, "requires confirm and declares itself harmless. One of them is false.")

if problems:
    for problem in problems:
        print(f"!! {problem}", file=sys.stderr)
    sys.exit(1)
print(f"    {len(tools)} tools, each described, named and declared")
PYTHON
