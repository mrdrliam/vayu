"""Run the packaged worker through both proxy handshakes on loopback only."""
import http.server
import json
from pathlib import Path
import socket
import struct
import subprocess
import sys
import threading

BODY = b"vayu local transport test" * 400


class Response(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", str(len(BODY)))
        self.end_headers()
        self.wfile.write(BODY)


def receive(sock, size):
    data = bytearray()
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise EOFError("Proxy closed the connection during the handshake")
        data.extend(chunk)
    return bytes(data)


def exchange(proxy, port, socks):
    with socket.create_connection(("127.0.0.1", proxy), 6) as s:
        if socks:
            s.sendall(b"\x05\x01\x00")
            assert receive(s, 2) == b"\x05\x00"
            s.sendall(b"\x05\x01\x00\x01\x7f\x00\x00\x01" + struct.pack("!H", port))
            response = receive(s, 10)
            assert response[1] == 0, response
            path = "/"
        else:
            path = f"http://127.0.0.1:{port}/"
        s.sendall(f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n".encode())
        with s.makefile("rb") as reply:
            assert b" 200 " in reply.readline()
            while reply.readline() not in (b"\r\n", b""):
                pass
            assert reply.read(len(BODY)) == BODY


def send(worker, method, **args):
    worker.stdin.write(json.dumps({"method":method,"apiVersion":3,"payload":args}) + "\n")
    worker.stdin.flush()
    for line in worker.stdout:
        if line.startswith("VAYU/{"):
            response = json.loads(line[5:])
            assert response["success"], response
            return response.get("data")
    raise RuntimeError("Worker stopped before returning a response")


def check(folder):
    exe = folder / ("vayu-core.exe" if sys.platform == "win32" else "vayu-core")
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Response) as server:
        port = server.server_port
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with subprocess.Popen([str(exe.resolve())], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True, encoding="utf-8") as worker:
            try:
                assert worker.stdout.readline().strip() in ("VAYU/tun", "VAYU/proxy")
                proxy = send(worker, "getFreePorts", count=1)["ports"][0]
                geo = folder.resolve() / "data" / "flutter_assets" / "assets" / "geo"
                for name in ("geoip.dat", "geosite.dat"):
                    assert (geo / name).read_bytes() == (Path(__file__).resolve().parents[1] / "assets" / "geo" / name).read_bytes()
                cfg = {
                    "log":{"loglevel":"none"},
                    "env":{"xray.location.asset": str(geo)},
                    "routing":{"domainStrategy":"AsIs","rules":[
                        {"type":"field","ip":["geoip:ir"],"outboundTag":"local"},
                        {"type":"field","domain":["geosite:ir"],"outboundTag":"local"}]},
                    "inbounds":[{"protocol":"socks","listen":"127.0.0.1",
                                 "port":proxy,"settings":{"udp":True}}],
                    "outbounds":[{"tag":"local","protocol":"freedom","settings":{"firewall":[
                        {"action":"allow","ip":["127.0.0.1"],"port":str(port),"network":"tcp"}]}}]
                }
                send(worker, "runXray", xrayJson=json.dumps(cfg))
                exchange(proxy, port, False)
                exchange(proxy, port, True)
                send(worker, "stopXray")
                assert not send(worker, "getXrayState")["running"]
                print("PASS packaged GeoIP and GeoSite loading, worker, HTTP, SOCKS5 and shutdown")
            finally:
                worker.stdin.close()
                worker.wait(timeout=10)
                server.shutdown()


if __name__ == "__main__":
    check(Path(sys.argv[1]))
