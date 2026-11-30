import os, json, urllib.request, urllib.error
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

WEB_DIR = os.path.join("src", "mobile", "build", "web")
BACKEND = "http://127.0.0.1:8000"

class SmartFarmGateway(SimpleHTTPRequestHandler):
    def _is_api(self):
        return self.path.startswith("/api/") or self.path.startswith("/docs") or self.path.startswith("/openapi.json")

    def _proxy(self):
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length) if length > 0 else None
        headers = {
            k: v for k, v in self.headers.items()
            if k.lower() not in ("host", "content-length", "accept-encoding", "connection", "transfer-encoding")
        }
        req = urllib.request.Request(f"{BACKEND}{self.path}", data=body, headers=headers, method=self.command)
        try:
            with urllib.request.urlopen(req, timeout=25) as resp:
                status = resp.status
                resp_headers = resp.getheaders()
                resp_body = resp.read()
        except urllib.error.HTTPError as e:
            status = e.code
            resp_headers = e.headers.items()
            resp_body = e.read()
        except Exception as e:
            status = 502
            resp_headers = [("Content-Type", "application/json")]
            resp_body = json.dumps({"detail": f"Backend offline: {e}"}).encode("utf-8")

        self.send_response(status)
        for k, v in resp_headers:
            if k.lower() not in ("transfer-encoding", "connection", "content-length", "server", "date"):
                self.send_header(k, v)
        self.send_header("Content-Length", str(len(resp_body)))
        self.end_headers()
        self.wfile.write(resp_body)

    def do_GET(self):
        if self._is_api():
            self._proxy()
        else:
            super().do_GET()

    def do_POST(self):
        if self._is_api():
            self._proxy()

    def do_PUT(self):
        if self._is_api():
            self._proxy()

    def do_DELETE(self):
        if self._is_api():
            self._proxy()

    def do_OPTIONS(self):
        if self._is_api():
            self._proxy()
        else:
            self.send_response(204)
            self.end_headers()

if __name__ == "__main__":
    handler = partial(SmartFarmGateway, directory=WEB_DIR)
    server = ThreadingHTTPServer(("0.0.0.0", 59892), handler)
    print("SmartFarm Web + API Gateway dang chay tai http://localhost:59892 ...")
    server.serve_forever()
