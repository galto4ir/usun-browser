# FedCM identity provider and relying-party page for the "fedcm" smoke run (scripts/smoke.sh).
# The page (http://localhost:PORT/rp.html) asks for a FedCM sign-in from the provider at
# http://127.0.0.1:PORT, which always has one account: Chromium then shows its account dialog,
# which crashed the app (2026-12-15). Usage: python3 -I scripts/fedcm-idp.py PORT
import http.server, json, sys
PORT = int(sys.argv[1])
IDP = f"http://127.0.0.1:{PORT}"
RP_PAGE = f"""<!doctype html><title>FEDCM-START</title><body>fedcm<script>
(async () => {{
  try {{
    await navigator.credentials.get({{identity: {{providers: [{{configURL: '{IDP}/config.json', clientId: 'usun-smoke'}}]}}}});
    document.title = 'FEDCM-GOT';
  }} catch (e) {{ document.title = 'FEDCM-REJECTED'; console.log('fedcm: ' + e.name + ' ' + e.message); }}
}})();
</script></body>"""
ROUTES = {
  "/.well-known/web-identity": {"provider_urls": [f"{IDP}/config.json"]},
  "/config.json": {"accounts_endpoint": "/accounts", "client_metadata_endpoint": "/client_metadata",
                   "id_assertion_endpoint": "/assertion", "login_url": "/login"},
  "/accounts": {"accounts": [{"id": "1", "given_name": "Test", "name": "Test User",
                              "email": "test@example.com", "approved_clients": []}]},
  "/client_metadata": {"privacy_policy_url": f"{IDP}/pp", "terms_of_service_url": f"{IDP}/tos"},
}
class H(http.server.BaseHTTPRequestHandler):
  def do_GET(self):
    path = self.path.split("?")[0]
    sys.stderr.write(f"GET {self.headers.get('Host')} {self.path} dest={self.headers.get('Sec-Fetch-Dest')}\n")
    if path == "/rp.html":
      body, ctype = RP_PAGE.encode(), "text/html"
    elif path in ROUTES:
      body, ctype = json.dumps(ROUTES[path]).encode(), "application/json"
    else:
      self.send_response(404); self.end_headers(); return
    self.send_response(200); self.send_header("Content-Type", ctype)
    self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
  def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("", PORT), H).serve_forever()
