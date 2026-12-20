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

LEGACY_ANSWERS="$(
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"check-tools","version":"1"}}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    echo '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    sleep 3
  } | "$BINARY" 2>/dev/null || true
)"

ANSWERS="$ANSWERS" LEGACY_ANSWERS="$LEGACY_ANSWERS" python3 - "$MANIFEST" <<'PYTHON'
import json
import os
import re
import sys

LONGEST_TOOL_DESCRIPTION = 160
LONGEST_ARGUMENT_DESCRIPTION = 120
EFFECTS = {"read", "create", "update", "delete", "send", "run"}
HINTS = ("readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint")
NAMED_VERBS = {"delete", "remove", "move", "rename", "send", "run", "close", "print", "terminate", "replace", "revert", "restore"}
NAME = re.compile(r"^[a-z]+(_[a-z]+)+$")

BANNED_EVERYWHERE = [
    (re.compile(r"\be\.g\.|\bi\.e\.|\bfor example\b|\bexamples?\b", re.I), "gives an example"),
    (re.compile(r"\brefus|\bfails? (when|if|unless)\b|\berror (when|if|unless)\b", re.I), "describes a refusal or an error"),
    (re.compile(r"\bconfirm\b|\bexpected_names?\b"), "states the confirm or expected_name rule"),
    (re.compile(r"\bpermission|System Settings|Full Disk Access|\bmacOS asks\b", re.I), "talks about permissions"),
    (re.compile(r"\bcannot\b|\bcan't\b|\bnever\b|\bdoes not\b", re.I), "says what the tool does not do"),
    (re.compile(r"\bper page\b|\bnext page\b|\bpage size\b|\bpaged\b|\bwindow of\b|\bnotice\b|\bclipped\b|\bPass [a-z_]+=", re.I), "explains paging or notices"),
    (re.compile(r"\b[A-Za-z]+Kit\b|Apple events|\.framework\b|\b[A-Z][A-Za-z]+\.[A-Za-z]+\(|\b[A-Za-z]+\([a-zA-Z:_]*\)"), "names the framework or interface used"),
]
BANNED_IN_TOOL = [
    (re.compile(r"\breturns?\b|\bresults?\b|\bsorted\b|\bin [a-z ]*order\b", re.I), "describes the result"),
    (re.compile(r"\b\d+\b"), "states a number or a limit"),
    (re.compile(r"\bcall\b|\bcalled\b|\buse this\b|\bwhen you\b", re.I), "says when or in what order to call it"),
]
BANNED_IN_ARGUMENT = [
    (re.compile(r"\bdefaults?\b|\bat (most|least)\b|\bmaximum\b|\bminimum\b|\bbetween \d", re.I), "states a default or a range"),
]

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

legacy = {}
for line in os.environ["LEGACY_ANSWERS"].splitlines():
    message = json.loads(line)
    legacy[message.get("id")] = message.get("result", {})
if legacy.get(1, {}).get("protocolVersion") != "2025-11-25":
    sys.exit("!! the server does not answer initialize with protocolVersion 2025-11-25, so the Claude app cannot start it: keep the legacy handshake in MCPServer.swift")
if [tool["name"] for tool in legacy.get(2, {}).get("tools", [])] != [tool["name"] for tool in answers[2]["tools"]]:
    sys.exit("!! tools/list after initialize differs from the 2026-07-28 tools/list: serve both eras from the same catalogue")

tools = answers[2]["tools"]
names = {tool["name"] for tool in tools}
problems = []


def report(tool, problem):
    problems.append(f"{tool}: {problem}")


def units(text):
    return len(text.encode("utf-16-le")) // 2


def members(schema, path):
    for name, member in (schema.get("properties") or {}).items():
        place = f"{path}{name}"
        yield place, member
        yield from members(member, place + ".")
        yield from members(member.get("items") or {}, place + "[].")


def has_examples(schema):
    if isinstance(schema, dict):
        return "examples" in schema or any(has_examples(value) for value in schema.values())
    if isinstance(schema, list):
        return any(has_examples(value) for value in schema)
    return False


def check_text(tool, what, text, rules):
    for pattern, problem in rules:
        found = pattern.search(text)
        if found:
            report(tool, f"{what} {problem} ({found.group(0)!r}). Say only what it is for; put the rest in the result or error of the call it concerns.")
    for other in names:
        if re.search(rf"\b{other}\b", text):
            report(tool, f"{what} names the tool {other}. Say which tool to call in the result or error where it is needed.")


if answers[1].get("instructions"):
    report("instructions", "the server sends instructions. Send none: move what they say into the results and errors of the calls they concern.")
listed = {tool["name"]: tool.get("description", "") for tool in manifest.get("tools", [])}
for name in sorted(set(listed) ^ names):
    report(name, "is in only one of manifest.json and tools/list. Make them equal.")
for tool in tools:
    if tool["name"] in listed and listed[tool["name"]] != tool.get("description", ""):
        report(tool["name"], "has a different description in manifest.json. Copy the one tools/list sends.")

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

    if not NAME.match(name):
        report(name, "is not a lowercase <app>_<verb>[_<object>] name.")
    if not tool.get("title"):
        report(name, "has no title.")
    if not description:
        report(name, "has no description. Say in one sentence what it does and what it acts on.")
    if "\n" in description or units(description) > LONGEST_TOOL_DESCRIPTION:
        report(name, f"has a description of {units(description)} characters. Say what it does and acts on in one sentence of at most {LONGEST_TOOL_DESCRIPTION}; put the rest in results and errors.")
    check_text(name, "Its description", description, BANNED_EVERYWHERE + BANNED_IN_TOOL)
    if has_examples(schema):
        report(name, "has examples in its input schema. Remove them: the schema is sent on every turn.")
    if schema.get("additionalProperties") is not False:
        report(name, "accepts arguments it does not know. Set additionalProperties to false.")
    for place, member in members(schema, ""):
        text = member.get("description", "")
        if "\n" in text or units(text) > LONGEST_ARGUMENT_DESCRIPTION:
            report(name, f"describes {place} in {units(text)} characters. Say what it means in at most {LONGEST_ARGUMENT_DESCRIPTION}; put defaults and ranges in the schema.")
        check_text(name, f"The description of {place}", text, BANNED_EVERYWHERE + BANNED_IN_ARGUMENT)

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
    if effect == "send" and "send" not in verbs:
        report(name, "sends and its name does not say send. Name the act so the client's switch for it is recognisable.")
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
    print(f"!! {len(problems)} problems in {len(tools)} tools", file=sys.stderr)
    sys.exit(1)
print(f"    {len(tools)} tools, each described, named and declared")
PYTHON
