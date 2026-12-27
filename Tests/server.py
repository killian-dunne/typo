"""A download server that misbehaves. Runs the test program given as the
argument and passes on its result."""
import http.server, random, subprocess, sys, threading

DATA = random.Random(4).randbytes(24_000_000)
seen = {}

class Server(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_GET(self):
        path = self.path.split("/")[1]
        tries = seen[path] = seen.get(path, 0) + 1
        if path == "missing": return self.send_error(404)
        if path == "busy" and tries < 3: return self.send_error(503)
        start = int(self.headers.get("Range", "bytes=0-")[6:-1])
        if path == "whole": start = 0  # ignores the range
        body = DATA if path != "damaged" else DATA[:-1] + bytes([DATA[-1] ^ 1])
        self.send_response(206 if start else 200)
        if start: self.send_header("Content-Range", f"bytes {start}-{len(body) - 1}/{len(body)}")
        self.send_header("Content-Length", str(len(body) - start))
        self.end_headers()
        # Cuts the connection twice.
        end = min(len(body), start + 7_000_000) if path in ("drops", "whole") and tries < 3 else len(body)
        try:
            for at in range(start, end, 65536):
                self.wfile.write(body[at:min(end, at + 65536)])
                if path == "slow": threading.Event().wait(0.02)
        except (BrokenPipeError, ConnectionResetError): pass
        self.close_connection = True

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
threading.Thread(target=server.serve_forever, daemon=True).start()
import hashlib
sys.exit(subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}", str(len(DATA)), hashlib.sha256(DATA).hexdigest()]).returncode)
