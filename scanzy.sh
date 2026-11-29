#!/usr/bin/env bash

set -u

# Scanzy - TCP port scanner for authorized testing.
DEFAULT_PORT_RANGE="1-9999"
DEFAULT_TIMEOUT_SECONDS=1
DEFAULT_PARALLEL_JOBS=12
DEFAULT_DELAY_MS=50

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_JSON=false
FORCE_USE_NETCAT=false
BANNER_FLAG=false
ORIGINAL_TARGET_HOST=""
PORT_RANGE_RAW=""
TIMEOUT_SECONDS=$DEFAULT_TIMEOUT_SECONDS
PARALLEL_JOBS=$DEFAULT_PARALLEL_JOBS
DELAY_MS=$DEFAULT_DELAY_MS
PROXY=""
PROXYCHAINS_BIN=""
PROXY_CONFIG=""
ACTUAL_SCAN_METHOD="devtcp"
TMP_DIR=""
TMP_OPEN_PORTS_FILE=""
SCAN_FINISHED=false
declare -a PORTS_TO_SCAN=()
declare -a CHILD_PIDS=()

show_help() {
    cat <<HELP
Uso: $0 <host> [portas/faixa] [opções]

Exemplos:
  $0 192.168.1.1
  $0 example.com 20-80 --timeout 2 --parallel 20
  $0 example.com 80,443,8080 --json --banner

Opções:
  --timeout <seg>      Timeout por conexão (1-60; padrão: $DEFAULT_TIMEOUT_SECONDS)
  --parallel <N>       Conexões simultâneas (1-128; padrão: $DEFAULT_PARALLEL_JOBS)
  --delay <ms>         Atraso aleatório por conexão (0-30000; padrão: $DEFAULT_DELAY_MS)
  --proxy <URL>        Proxy SOCKS4/SOCKS5/HTTP (ex.: socks5://127.0.0.1:9050)
  --json               Saída JSON válida
  --force-netcat       Usa netcat em vez de /dev/tcp
  --banner             Tenta obter as duas primeiras linhas do banner
  -h, --help           Exibe esta ajuda

Use somente contra sistemas próprios ou com autorização explícita.
HELP
}

die() {
    printf '[!] %s\n' "$*" >&2
    exit 2
}

validate_uint() {
    local value="$1" minimum="$2" maximum="$3" label="$4" normalized
    [[ "$value" =~ ^[0-9]+$ ]] || die "$label deve ser um número inteiro."
    ((${#value} <= 6)) || die "$label fora do intervalo permitido."
    normalized=$((10#$value))
    ((normalized >= minimum && normalized <= maximum)) || die "$label deve estar entre $minimum e $maximum."
    printf -v "$5" '%d' "$normalized"
}

parse_ports() {
    local input="$1" token start_text end_text start end port
    local -a tokens=()
    local -A seen=()
    PORTS_TO_SCAN=()

    [[ -n "$input" ]] || die "A lista de portas não pode estar vazia."
    IFS=',' read -r -a tokens <<< "$input"
    ((${#tokens[@]} > 0)) || die "Lista de portas inválida."

    for token in "${tokens[@]}"; do
        [[ -n "$token" ]] || die "Lista de portas contém um item vazio."
        if [[ "$token" =~ ^([0-9]+)-([0-9]+)$ ]]; then
            start_text="${BASH_REMATCH[1]}"
            end_text="${BASH_REMATCH[2]}"
            ((${#start_text} <= 5 && ${#end_text} <= 5)) || die "Faixa de portas fora do intervalo permitido: $token"
            start=$((10#$start_text))
            end=$((10#$end_text))
            ((start >= 1 && end <= 65535 && start <= end)) || die "Faixa de portas inválida: $token"
            for ((port = start; port <= end; port++)); do
                if [[ -z "${seen[$port]+x}" ]]; then
                    PORTS_TO_SCAN+=("$port")
                    seen[$port]=1
                fi
            done
        elif [[ "$token" =~ ^[0-9]+$ ]]; then
            ((${#token} <= 5)) || die "Porta fora do intervalo permitido: $token"
            port=$((10#$token))
            ((port >= 1 && port <= 65535)) || die "Porta deve estar entre 1 e 65535: $token"
            if [[ -z "${seen[$port]+x}" ]]; then
                PORTS_TO_SCAN+=("$port")
                seen[$port]=1
            fi
        else
            die "Item de porta inválido: $token (use portas separadas por vírgula ou intervalos como 80-90)."
        fi
    done
}

validate_host() {
    local host="$1"
    [[ -n "$host" ]] || die "Host obrigatório."
    [[ "$host" != *".."* ]] || die "Nome de host inválido."
    [[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ || "$host" =~ ^[0-9A-Fa-f:]+$ ]] || die "Host contém caracteres não permitidos."
}

get_service_name() {
    case "$1" in
        21) printf 'ftp' ;; 22) printf 'ssh' ;; 23) printf 'telnet' ;;
        25) printf 'smtp' ;; 53) printf 'dns' ;; 80) printf 'http' ;;
        110) printf 'pop3' ;; 143) printf 'imap' ;; 443) printf 'https' ;;
        3306) printf 'mysql' ;; 3389) printf 'rdp' ;; 5432) printf 'postgresql' ;;
        5900) printf 'vnc' ;; 8080) printf 'http-proxy' ;; *) printf '' ;;
    esac
}

run_nc() {
    if [[ -n "$PROXY_CONFIG" ]]; then
        "$PROXYCHAINS_BIN" -q -f "$PROXY_CONFIG" nc "$@"
    else
        nc "$@"
    fi
}

banner_grab() {
    local host="$1" port="$2"
    printf 'GET / HTTP/1.0\r\n\r\n' | run_nc -w 2 "$host" "$port" 2>/dev/null | head -n 2 | tr -d '\r' | tr '\n' ' '
}

scan_port_job() {
    local host="$1" port="$2" timeout_seconds="$3" output_file="$4" banner_flag="$5"
    local open=false service="" banner="" delay_ms=0 delay_seconds

    if ((DELAY_MS > 0)); then
        delay_ms=$((RANDOM % (DELAY_MS + 1)))
        if ((delay_ms > 0)); then
            printf -v delay_seconds '%d.%03d' "$((delay_ms / 1000))" "$((delay_ms % 1000))"
            sleep "$delay_seconds"
        fi
    fi

    if [[ -n "$PROXY_CONFIG" ]]; then
        run_nc -z -w "$timeout_seconds" "$host" "$port" >/dev/null 2>&1 && open=true
    elif [[ "$ACTUAL_SCAN_METHOD" == "devtcp" ]]; then
        timeout "${timeout_seconds}s" bash -c 'exec 3<>/dev/tcp/$1/$2' _ "$host" "$port" >/dev/null 2>&1 && open=true
    else
        nc -z -w "$timeout_seconds" "$host" "$port" >/dev/null 2>&1 && open=true
    fi

    if [[ "$open" == true ]]; then
        service="$(get_service_name "$port")"
        if [[ "$banner_flag" == true ]]; then
            banner="$(banner_grab "$host" "$port" | tr '\r\n\t|' ' ' | cut -c1-512)"
        fi
        printf '%s|%s|%s\n' "$port" "$service" "$banner" >> "$output_file"
    fi
}

cleanup() {
    local pid
    if [[ "$SCAN_FINISHED" != true ]]; then
        for pid in "${CHILD_PIDS[@]}"; do
            if kill -0 "$pid" 2>/dev/null; then
                kill "$pid" 2>/dev/null || true
            fi
        done
    fi
    for pid in "${CHILD_PIDS[@]}"; do
        wait "$pid" 2>/dev/null || true
    done
    [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf -- "$TMP_DIR"
}

if [[ "${1:-}" == "--gui" ]]; then
    shift
    (($# == 0)) || die "--gui não aceita argumentos adicionais."
    command -v python3 >/dev/null 2>&1 || die "A interface gráfica requer Python 3."
    exec python3 "$SCRIPT_DIR/gui/interfacekivymd.py"
fi

if ((BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 3))); then
    die "Scanzy requer Bash 4.3 ou superior."
fi

args=()
while (($#)); do
    case "$1" in
        --timeout|--parallel|--delay|--proxy)
            (($# >= 2)) || die "Falta o valor para $1."
            option="$1"
            value="$2"
            shift 2
            case "$option" in
                --timeout) TIMEOUT_SECONDS="$value" ;;
                --parallel) PARALLEL_JOBS="$value" ;;
                --delay) DELAY_MS="$value" ;;
                --proxy) PROXY="$value" ;;
            esac
            ;;
        --json) OUTPUT_JSON=true; shift ;;
        --force-netcat) FORCE_USE_NETCAT=true; shift ;;
        --banner) BANNER_FLAG=true; shift ;;
        -h|--help) show_help; exit 0 ;;
        --) shift; args+=("$@"); break ;;
        -*) die "Opção desconhecida: $1" ;;
        *) args+=("$1"); shift ;;
    esac
done

((${#args[@]} >= 1 && ${#args[@]} <= 2)) || die "Informe um host e, opcionalmente, uma lista/faixa de portas."
ORIGINAL_TARGET_HOST="${args[0]}"
PORT_RANGE_RAW="${args[1]:-}"
validate_host "$ORIGINAL_TARGET_HOST"
validate_uint "$TIMEOUT_SECONDS" 1 60 "Timeout" TIMEOUT_SECONDS
validate_uint "$PARALLEL_JOBS" 1 128 "Paralelismo" PARALLEL_JOBS
validate_uint "$DELAY_MS" 0 30000 "Delay" DELAY_MS
PORT_RANGE_INPUT="${PORT_RANGE_RAW:-$DEFAULT_PORT_RANGE}"
parse_ports "$PORT_RANGE_INPUT"

TMP_DIR="$(mktemp -d)"
TMP_OPEN_PORTS_FILE="$TMP_DIR/open-ports.txt"
: > "$TMP_OPEN_PORTS_FILE"
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -n "$PROXY" ]]; then
    if command -v proxychains4 >/dev/null 2>&1; then
        PROXYCHAINS_BIN="$(command -v proxychains4)"
    elif command -v proxychains >/dev/null 2>&1; then
        PROXYCHAINS_BIN="$(command -v proxychains)"
    else
        die "--proxy requer proxychains4 ou proxychains instalado."
    fi
    command -v python3 >/dev/null 2>&1 || die "--proxy requer Python 3 para validar a URL."
    PROXY_ENTRY="$(python3 - "$PROXY" <<'PY'
import sys
from urllib.parse import urlsplit

raw = sys.argv[1]
try:
    parsed = urlsplit(raw)
    scheme = parsed.scheme.lower()
    if scheme not in {"socks4", "socks5", "http"}:
        raise ValueError("esquema não suportado")
    if parsed.username is not None or parsed.password is not None:
        raise ValueError("credenciais embutidas não são aceitas")
    if parsed.path not in ("", "/") or parsed.query or parsed.fragment:
        raise ValueError("caminho, query e fragmento não são aceitos")
    host = parsed.hostname
    if not host or ":" in host or not all(c.isascii() and (c.isalnum() or c in ".-") for c in host):
        raise ValueError("host do proxy inválido")
    default_port = {"socks4": 9050, "socks5": 1080, "http": 8080}[scheme]
    port = parsed.port or default_port
    if not 1 <= port <= 65535:
        raise ValueError("porta do proxy fora do intervalo")
    print(f"{scheme} {host} {port}")
except (ValueError, TypeError) as exc:
    print(f"URL de proxy inválida: {exc}", file=sys.stderr)
    raise SystemExit(2)
PY
    )" || die "Não foi possível validar a URL do proxy."
    PROXY_CONFIG="$TMP_DIR/proxychains.conf"
    printf 'strict_chain\nproxy_dns\n[ProxyList]\n%s\n' "$PROXY_ENTRY" > "$PROXY_CONFIG"
fi

if [[ "$FORCE_USE_NETCAT" == true || -n "$PROXY_CONFIG" ]] || ! command -v timeout >/dev/null 2>&1; then
    ACTUAL_SCAN_METHOD="netcat"
else
    ACTUAL_SCAN_METHOD="devtcp"
fi
if [[ "$ACTUAL_SCAN_METHOD" == "netcat" || "$BANNER_FLAG" == true || -n "$PROXY_CONFIG" ]]; then
    command -v nc >/dev/null 2>&1 || die "Netcat (nc) é necessário para esta opção."
fi

TARGET_IP="$ORIGINAL_TARGET_HOST"
if [[ -z "$PROXY_CONFIG" ]] && command -v getent >/dev/null 2>&1; then
    resolved="$(getent ahosts "$ORIGINAL_TARGET_HOST" 2>/dev/null | awk 'NR == 1 { print $1; exit }')"
    [[ -n "$resolved" ]] && TARGET_IP="$resolved"
fi

STATUS_LINE="[*] Scan: $TARGET_IP, portas: $PORT_RANGE_INPUT, paralelismo: $PARALLEL_JOBS, timeout: ${TIMEOUT_SECONDS}s, método: $ACTUAL_SCAN_METHOD, proxy: $([[ -n "$PROXY_CONFIG" ]] && printf 'configurado' || printf 'nenhum'), banner: $BANNER_FLAG"
if [[ "$OUTPUT_JSON" == true ]]; then
    printf '%s\n' "$STATUS_LINE" >&2
else
    printf '%s\n' "$STATUS_LINE"
fi

SCAN_START_TIME=$SECONDS
RUNNING_JOBS=0
for port in "${PORTS_TO_SCAN[@]}"; do
    if ((RUNNING_JOBS >= PARALLEL_JOBS)); then
        wait -n || true
        RUNNING_JOBS=$((RUNNING_JOBS - 1))
    fi
    scan_port_job "$TARGET_IP" "$port" "$TIMEOUT_SECONDS" "$TMP_OPEN_PORTS_FILE" "$BANNER_FLAG" &
    CHILD_PIDS+=("$!")
    RUNNING_JOBS=$((RUNNING_JOBS + 1))
done
wait
SCAN_FINISHED=true

DURATION=$((SECONDS - SCAN_START_TIME))
mapfile -t OPEN_RAW < <(sort -t'|' -k1,1n "$TMP_OPEN_PORTS_FILE" | awk -F'|' '!seen[$1]++')

if [[ "$OUTPUT_JSON" == true ]]; then
    command -v python3 >/dev/null 2>&1 || die "A saída JSON requer Python 3."
    python3 - "$ORIGINAL_TARGET_HOST" "$TARGET_IP" "$DURATION" "$TMP_OPEN_PORTS_FILE" <<'PY'
import json
import sys

host, address, duration, result_path = sys.argv[1:]
ports = []
seen = set()
with open(result_path, encoding="utf-8", errors="replace") as result_file:
    for line in result_file:
        fields = line.rstrip("\n").split("|", 2)
        if len(fields) != 3:
            continue
        port_text, service, banner = fields
        try:
            port = int(port_text)
        except ValueError:
            continue
        if port in seen:
            continue
        seen.add(port)
        item = {"port": port}
        if service:
            item["service"] = service
        if banner:
            item["banner"] = banner
        ports.append(item)

ports.sort(key=lambda item: item["port"])
print(json.dumps({
    "target": host,
    "ip": address,
    "duration": int(duration),
    "ports": ports,
}, ensure_ascii=False, indent=2))
PY
else
    printf '[*] Scan concluído em %ss. Portas abertas: %s\n' "$DURATION" "${#OPEN_RAW[@]}"
    for raw in "${OPEN_RAW[@]}"; do
        IFS='|' read -r port service banner <<< "$raw"
        printf '[+] %s/tcp%s%s\n' "$port" "${service:+ ($service)}" "${banner:+ - $banner}"
    done
fi

exit 0
