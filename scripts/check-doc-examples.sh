#!/bin/sh
# Run the memtree examples in skills/memtree/SKILL.md and docs/cli-json.md.
# macOS only. Windows command blocks are fenced as bat and are not executed.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
BIN="${MEMTREE_BIN:-$ROOT/macos/.build/debug/memtree}"
if [ ! -x "$BIN" ]; then
  echo "missing executable: $BIN" >&2
  echo "build it with: cd macos && make build" >&2
  exit 1
fi
exec python3 - "$ROOT" "$BIN" <<'PY'
import json
import re
import subprocess
import sys

root, binary = sys.argv[1], sys.argv[2]
files = [
    root + "/skills/memtree/SKILL.md",
    root + "/docs/cli-json.md",
]
fence = re.compile(r"```sh\n(.*?)```", re.S)
commands = []
for path in files:
    text = open(path, encoding="utf-8").read()
    for block in fence.findall(text):
        for raw in block.splitlines():
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if not line.startswith("memtree "):
                print(f"not a memtree example: {line}", file=sys.stderr)
                sys.exit(1)
            commands.append(line)

if not commands:
    print("no sh examples found", file=sys.stderr)
    sys.exit(1)

skip_heads = {
    "start",
    "stop",
    "open",
    "install-autostart",
    "uninstall-autostart",
}
failed = 0
for line in commands:
    argv = line.split()
    argv[0] = binary
    head = argv[2] if len(argv) > 2 and argv[1] == "--json" else argv[1]
    if head in skip_heads or "--png" in argv:
        print(f"SKIP {line}")
        continue
    proc = subprocess.run(argv, capture_output=True, text=True)
    name = " ".join(argv[1:])
    payload = None
    if "--json" in argv:
        try:
            payload = json.loads(proc.stdout)
        except json.JSONDecodeError as error:
            print(f"FAIL {name}: stdout is not JSON ({error})")
            failed += 1
            continue
        if not isinstance(payload, dict) or "ok" not in payload:
            print(f"FAIL {name}: stdout is not an envelope")
            failed += 1
            continue
    update = "update-check" in argv
    if update:
        status = (payload or {}).get("data") or {}
        fine = (
            proc.returncode == 0
            and payload.get("ok") is True
            and status.get("status") in {"up_to_date", "no_release"}
        ) or (
            proc.returncode == 1
            and payload.get("ok") is True
            and status.get("status") == "update_available"
        )
        if not fine:
            print(
                f"FAIL {name}: exit {proc.returncode} ok={payload.get('ok')} "
                f"status={status.get('status')} stderr={proc.stderr.strip()!r}"
            )
            failed += 1
            continue
    else:
        if proc.returncode != 0 or (payload is not None and payload.get("ok") is not True):
            print(
                f"FAIL {name}: exit {proc.returncode} "
                f"ok={None if payload is None else payload.get('ok')} "
                f"stderr={proc.stderr.strip()!r}"
            )
            failed += 1
            continue
        if proc.stderr.strip():
            print(f"FAIL {name}: stderr {proc.stderr.strip()!r}")
            failed += 1
            continue
    print(f"ok {name}")

if failed:
    print(f"{failed} example(s) failed", file=sys.stderr)
    sys.exit(1)
print(f"{len(commands)} examples passed")
PY
