#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/bin"

cat > "$TMP_DIR/bin/nc" <<'NC'
#!/usr/bin/env bash
last="${!#}"
if [[ "${1:-}" == "-z" ]]; then
    case "$last" in
        80|443) exit 0 ;;
        *) exit 1 ;;
    esac
fi
printf 'HTTP/1.0 200 OK\r\nX-Quote: "scanzy-test"\r\n'
NC
chmod +x "$TMP_DIR/bin/nc"

cat > "$TMP_DIR/bin/proxychains4" <<'PROXY'
#!/usr/bin/env bash
[[ "${1:-}" == "-q" && "${2:-}" == "-f" && -f "${3:-}" ]] || exit 90
grep -q '^socks5 127.0.0.1 9050$' "$3" || exit 91
shift 3
exec "$@"
PROXY
chmod +x "$TMP_DIR/bin/proxychains4"

export PATH="$TMP_DIR/bin:$PATH"

output="$(bash "$ROOT_DIR/scanzy.sh" example.invalid '80,443,80' --force-netcat --delay 0 --parallel 2 --banner --json)"
python3 - "$output" <<'PY'
import json
import sys
raw = sys.argv[1]
data = json.loads(raw)
assert data["target"] == "example.invalid"
assert [item["port"] for item in data["ports"]] == [80, 443]
assert data["ports"][0]["banner"].startswith("HTTP/1.0 200 OK")
assert '"scanzy-test"' in data["ports"][0]["banner"]
PY

if bash "$ROOT_DIR/scanzy.sh" example.invalid '80,70000' --force-netcat >/dev/null 2>&1; then
    echo "Expected invalid port to be rejected" >&2
    exit 1
fi

if bash "$ROOT_DIR/scanzy.sh" example.invalid --timeout >/dev/null 2>&1; then
    echo "Expected missing option value to be rejected" >&2
    exit 1
fi

if bash "$ROOT_DIR/scanzy.sh" example.invalid '80,,443' --force-netcat >/dev/null 2>&1; then
    echo "Expected empty port-list item to be rejected" >&2
    exit 1
fi

proxy_output="$(bash "$ROOT_DIR/scanzy.sh" example.invalid 80 --proxy socks5://127.0.0.1:9050 --delay 0 --json)"
python3 - "$proxy_output" <<'PY'
import json
import sys
assert json.loads(sys.argv[1])["ports"][0]["port"] == 80
PY

if bash "$ROOT_DIR/scanzy.sh" example.invalid 80 --proxy socks5://user:pass@127.0.0.1:9050 >/dev/null 2>&1; then
    echo "Expected embedded proxy credentials to be rejected" >&2
    exit 1
fi

echo "Scanzy regression tests passed."

# The GUI launcher must resolve the Python entry point from the repository root.
mkdir -p "$TMP_DIR/gui-bin"
cat > "$TMP_DIR/gui-bin/python3" <<'PYTHON'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$SCANZY_GUI_CAPTURE"
PYTHON
chmod +x "$TMP_DIR/gui-bin/python3"
export SCANZY_GUI_CAPTURE="$TMP_DIR/gui-args"
PATH="$TMP_DIR/gui-bin:$PATH" bash "$ROOT_DIR/scanzy.sh" --gui
grep -Fxq "$ROOT_DIR/gui/interfacekivymd.py" "$SCANZY_GUI_CAPTURE"

echo "Scanzy GUI launcher test passed."
