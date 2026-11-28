"""Check minimisation over the installed MCP server's standard input and output."""
import json
import subprocess
import sys

def send(server, message):
    server.stdin.write(json.dumps({"jsonrpc": "2.0", **message}) + "\n")
    server.stdin.flush()

def response(server, request_id):
    for line in server.stdout:
        payload = json.loads(line)
        if payload.get("id") == request_id:
            if "error" in payload:
                raise RuntimeError(f"MCP response error: {payload['error']['code']}")
            return payload["result"]
    raise RuntimeError("MCP exited without a response")

server = subprocess.Popen([sys.argv[1], "mcp"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True, encoding="utf-8")
try:
    send(server, {"id": 1, "method": "initialize", "params": {
        "protocolVersion": "2025-11-25", "capabilities": {},
        "clientInfo": {"name": "Release verification", "version": "1"}}})
    negotiated = response(server, 1)["protocolVersion"]
    send(server, {"method": "notifications/initialized"})
    send(server, {"id": 2, "method": "tools/call",
                  "params": {"name": "minimize_all", "arguments": {}}})
    result = response(server, 2)
    status = result.get("structuredContent", {}).get("status")
    if result.get("isError") or status != "minimized":
        raise RuntimeError(f"Unexpected tool result: {status!r}")
    print(f"PASS MCP {negotiated} initialise and minimize_all structured response")
finally:
    server.stdin.close()
    try:
        server.wait(timeout=5)
    except subprocess.TimeoutExpired:
        server.kill()
        server.wait()

