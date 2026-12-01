#!/usr/bin/env python3
"""Connect the administrator's BO account when the application's HTTPS callback is not allowlisted."""
import argparse
import base64
import hashlib
import hmac
import json
import secrets
import subprocess
import tempfile
import time
import urllib.parse
import urllib.request
import urllib.error
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

ORIGIN = "https://www.sidecare.com"
RESOURCE = ORIGIN + "/mcp"


def oauth(path, body):
    registration = path == "/oauth/register"
    encoded = json.dumps(body) if registration else urllib.parse.urlencode(body)
    content_type = "application/json" if registration else "application/x-www-form-urlencoded"
    request = urllib.request.Request(ORIGIN + path, data=encoded.encode(),
                                     headers={"Content-Type": content_type, "Accept": "application/json",
                                              "User-Agent": "SideCare-Pilotage-AM/1.0"})
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.load(response)


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--app", default="ai-pilotage-am", choices=["ai-pilotage-am"])
    options = args.parse_args()
    verifier = secrets.token_urlsafe(32)
    state = secrets.token_urlsafe(32)
    callback = "http://127.0.0.1:8797/callback"
    result = {}

    class Callback(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass  # Never log the authorization code or callback query.

        def do_GET(self):
            parsed = urllib.parse.urlsplit(self.path)
            query = urllib.parse.parse_qs(parsed.query)
            if parsed.path != "/callback" or not hmac.compare_digest(query.get("state", [""])[0], state):
                self.send_error(400)
                return
            result["code"] = query.get("code", [None])[0]
            result["received"] = True
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write("Autorisation reçue. La connexion à Pilotage AM est en cours de vérification.".encode())

    with HTTPServer(("127.0.0.1", 8797), Callback) as server:
        server.timeout = 1
        registration = oauth("/oauth/register", {
            "client_name": "SideCare Pilotage AM - résiliations", "redirect_uris": [callback],
            "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"],
            "token_endpoint_auth_method": "none", "scope": "mcp:read",
        })
        client_id = registration["client_id"]
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
        query = urllib.parse.urlencode({"client_id": client_id, "redirect_uri": callback, "response_type": "code",
                                       "scope": "mcp:read", "resource": RESOURCE, "state": state,
                                       "code_challenge": challenge, "code_challenge_method": "S256"})
        print("1. Se connecter d'abord au BO administrateur :", ORIGIN + "/administration/dashboard", flush=True)
        print("2. Puis ouvrir dans le même navigateur et autoriser la lecture :", flush=True)
        print(ORIGIN + "/oauth/authorize?" + query, flush=True)
        deadline = time.monotonic() + 600
        while not result.get("received") and time.monotonic() < deadline:
            server.handle_request()
        if not result.get("code"):
            raise RuntimeError("Autorisation SideCare absente, refusée ou expirée.")

    token = oauth("/oauth/token", {"grant_type": "authorization_code", "client_id": client_id,
                                 "code": result["code"], "redirect_uri": callback,
                                 "code_verifier": verifier, "resource": RESOURCE})
    scopes = token.get("scope", "").split()
    if ("mcp:read" not in scopes or "mcp:write" in scopes or not token.get("access_token")
            or not token.get("refresh_token")):
        raise RuntimeError("Autorisation de lecture seule invalide.")

    # Private temporary files, uploaded only to the requested application's ephemeral one-off container.
    # Rails encrypts the grant using its own key; no production encryption key is downloaded locally.
    with tempfile.TemporaryDirectory(prefix="pilotage-mcp-") as directory:
        grant_path = Path(directory) / "sidecare-grant.json"
        grant_path.touch(mode=0o600)
        grant_path.write_text(json.dumps({"client_id": client_id, "token": token}))
        runner_path = Path(directory) / "store_sidecare_mcp.rb"
        runner_path.write_text('''data = JSON.parse(File.read("/tmp/uploads/sidecare-grant.json"))
connection = SidecareMcpConnection.current || SidecareMcpConnection.new(name: "sidecare")
connection.store_token!(data.fetch("token"), client_id: data.fetch("client_id"))
puts "Connexion MCP SideCare enregistrée et chiffrée dans Pilotage AM."
''')
        subprocess.run(["scalingo", "--app", options.app, "run", "--silent", "--file", str(grant_path),
                        "--file", str(runner_path), "bin/rails", "runner", "/tmp/uploads/store_sidecare_mcp.rb"], check=True)


if __name__ == "__main__":
    try:
        main()
    except urllib.error.HTTPError as error:
        raise SystemExit(f"Connexion SideCare refusée (HTTP {error.code}).") from None
    except Exception as error:
        # HTTP response bodies and subprocess arguments never expose tokens.
        raise SystemExit(f"Connexion SideCare interrompue ({type(error).__name__}).") from None
