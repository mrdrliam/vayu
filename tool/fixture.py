"""Loopback-only endpoint. Serves one fixed response and never proxies to the Internet."""
import http.server
import json
import subprocess
import threading
from pathlib import Path


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b'VAYU_LOCAL_VERIFIED' * 500
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


cfg = {
    'inbounds': [{
        'protocol': 'vless', 'tag': 'local', 'listen': '127.0.0.1', 'port': 19890,
        'settings': {'decryption': 'none', 'clients': [{'id': '11111111-1111-4111-8111-111111111111'}]}
    }],
    'outbounds': [
        {'protocol': 'blackhole', 'tag': 'drop'},
        {'protocol': 'freedom', 'tag': 'localtest', 'settings': {
            'redirect': '127.0.0.1:19892',
            'firewall': [{'action': 'allow', 'ip': ['127.0.0.1'], 'network': 'tcp', 'port': '19892'}]
        }}
    ],
    'routing': {'rules': [
        {'type': 'field', 'ip': ['192.0.2.1'], 'port': '19892', 'outboundTag': 'localtest'},
        {'type': 'field', 'network': 'tcp,udp', 'outboundTag': 'drop'}
    ]}
}

with http.server.ThreadingHTTPServer(('127.0.0.1', 19892), Handler) as httpd:
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    executable = Path(__file__).resolve().parents[1] / 'build/qa/probe'
    with subprocess.Popen([executable], stdin=subprocess.PIPE, text=True) as p:
        request = dict(method='runXray', payload={'xrayJson': json.dumps(cfg)}, apiVersion=3)
        print(json.dumps(request), file=p.stdin, flush=True)
        try:
            p.wait()
        finally:
            p.terminate()
