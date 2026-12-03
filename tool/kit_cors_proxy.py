#!/usr/bin/env python3
"""Local forwarder for the KIT KI-Toolbox API, for the web build only.

The KI-Toolbox refuses requests from browser pages (CORS), so the web app
cannot call it directly. This passes every request on http://localhost:8787
to https://ki-toolbox.scc.kit.edu and adds the CORS headers. Phone and
desktop builds do not need it.

Use: python3 tool/kit_cors_proxy.py   (or the "kit-proxy" entry in .claude/launch.json)
and set KIT_API_BASE=http://localhost:8787/api/v1 in .env.
Listens on 127.0.0.1 only. Uses only the Python standard library.
"""

import http.server
import urllib.error
import urllib.request

TARGET = "https://ki-toolbox.scc.kit.edu"
PORT = 8787
CORS = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    "Access-Control-Allow-Headers": "authorization, content-type",
    "Access-Control-Max-Age": "600",
}


class Forward(http.server.BaseHTTPRequestHandler):
    def _cors(self):
        for k, v in CORS.items():
            self.send_header(k, v)

    def do_OPTIONS(self):
        self.send_response(204)
        self._cors()
        self.end_headers()

    def _forward(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        headers = {k: v for k, v in self.headers.items() if k.lower() in ("authorization", "content-type", "accept")}
        req = urllib.request.Request(TARGET + self.path, data=body, headers=headers, method=self.command)
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                status, data, ctype = r.status, r.read(), r.headers.get("Content-Type", "application/json")
        except urllib.error.HTTPError as e:
            status, data, ctype = e.code, e.read(), e.headers.get("Content-Type", "application/json")
        except Exception as e:  # network error: report it to the app
            status, data, ctype = 502, f'{{"error": "proxy: {e}"}}'.encode(), "application/json"
        self.send_response(status)
        self._cors()
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = _forward
    do_POST = _forward

    def log_message(self, fmt, *args):  # one short line per request, no headers (the key stays out of logs)
        print(f"{self.command} {self.path} -> {args[1] if len(args) > 1 else ''}", flush=True)


if __name__ == "__main__":
    print(f"KIT proxy on http://localhost:{PORT} -> {TARGET}", flush=True)
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Forward).serve_forever()
