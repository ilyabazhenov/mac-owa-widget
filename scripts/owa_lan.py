"""Codex stdio transport for an already paired OWA Widget on trusted networks."""
import hashlib
import hmac
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor, as_completed
from ipaddress import ip_address, ip_network

PORT = 8805
HOME = Path(os.environ.get("CODEX_HOME") or "~/.codex").expanduser()
KEY = "OWA_LAN_TOKEN"
NETWORKS = [ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]


def credential():
    value = os.getenv(KEY, "")
    if os.name == "nt":
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as env:
                value = winreg.QueryValueEx(env, KEY)[0]
        except FileNotFoundError:
            pass
    elif (HOME / ".env").is_file():
        for line in (HOME / ".env").read_text().splitlines():
            if line.startswith(KEY + "="):
                value = line.split("=", 1)[1]
    if not re.fullmatch("[a-f0-9]{64}", value):
        raise SystemExit("Pair owa-lan first")
    return value


def post(host, path, body, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    conn = http.client.HTTPConnection(host, PORT, timeout=180 if token else 3)
    try:
        conn.request("POST", path, body, headers)
        response = conn.getresponse()
        if response.status not in (200, 202):
            raise OSError("HTTP %d" % response.status)
        return response.read() if token else response.read(256)
    finally:
        conn.close()


def probe(host, token):
    nonce = secrets.token_hex(32)
    key = hashlib.sha256(token.encode()).digest()
    proof = hmac.new(key, ("owa-lan-v1:" + nonce).encode(), "sha256").hexdigest()
    data = post(host, "/probe", json.dumps({"nonce": nonce}))
    return hmac.compare_digest(data, proof.encode())


def select_host(hosts, token, pool):
    checks = {pool.submit(probe, host, token): host for host in hosts}
    for future in as_completed(checks):
        try:
            if future.result():
                return checks[future]
        except (OSError, http.client.HTTPException):
            pass
    raise OSError("No paired server available")


def serve(hosts, token):
    with ThreadPoolExecutor(max_workers=len(hosts) * 2) as pool:
        for line in sys.stdin.buffer:
            message = json.loads(line)
            try:
                host = select_host(hosts, token, pool)
                # Never replay an MCP call, even if its response was lost.
                result = post(host, "/mcp", line.strip(), token)
                if not result and "id" not in message:
                    continue
                reply = json.loads(result)
            except (OSError, ValueError, http.client.HTTPException):
                if "id" not in message:
                    continue
                reply = {"jsonrpc": "2.0", "id": message["id"], "error": {
                    "code": -32000, "message": "OWA unavailable. Check the result before retrying."}}
            print(json.dumps(reply, separators=(",", ":")), flush=True)


def install(hosts, token):
    with ThreadPoolExecutor(max_workers=len(hosts)) as pool:
        select_host(hosts, token, pool)
    HOME.mkdir(mode=0o700, parents=True, exist_ok=True)
    target = HOME / "owa-lan-transport.py"
    source = Path(__file__).read_bytes()
    with tempfile.NamedTemporaryFile(dir=HOME, delete=False) as out:
        out.write(source)
    os.replace(out.name, target)
    subprocess.run(["codex", "mcp", "add", "owa-lan", "--", sys.executable,
                    "-I", str(target), *hosts], check=True)


if __name__ == "__main__":
    args = sys.argv[1:]
    setup = args[:1] == ["--install"]
    hosts = args[1:] if setup else args
    if not 1 <= len(hosts) <= 8 or not all(
            any(ip_address(h) in network for network in NETWORKS) for h in hosts):
        raise SystemExit("Expected private IPv4 addresses")
    (install if setup else serve)(hosts, credential())
