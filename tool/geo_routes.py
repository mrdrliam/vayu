"""Offline Xray routing checks. Every outbound is redirected to a local fixture."""
from contextlib import ExitStack
from ipaddress import ip_address
import json
from pathlib import Path
import socket
import struct
import subprocess
from threading import Thread

from tun_frames import invoke

ROOT = Path(__file__).resolve().parents[1]
QA = ROOT / 'build' / 'qa'


def listen(stack):
    server = stack.enter_context(socket.socket())
    server.bind(('127.0.0.1', 0))
    server.listen()
    return server


def echo(server, tag):
    try:
        while True:
            conn, _ = server.accept()
            with conn:
                conn.settimeout(4)
                if conn.recv(4096):
                    conn.sendall(tag.encode())
    except OSError:
        return


def request(port, host, header=None):
    with socket.create_connection(('127.0.0.1', port), timeout=4) as client:
        client.sendall(b'\x05\x01\x00')
        assert client.recv(2) == b'\x05\x00'
        try:
            ip = ip_address(host)
            addr = (b'\1' if ip.version == 4 else b'\4') + ip.packed
        except ValueError:
            addr = b'\3' + bytes([len(host)]) + host.encode()
        client.sendall(b'\x05\x01\x00' + addr + struct.pack('!H', 80))
        assert client.recv(4, socket.MSG_WAITALL) == b'\x05\0\0\1'
        assert len(client.recv(6, socket.MSG_WAITALL)) == 6
        if header is None:
            client.sendall(b'GET / HTTP/1.0\r\n\r\n')
        else:
            client.sendall(f'GET / HTTP/1.1\r\nHost: {header}\r\n\r\n'.encode())
        return client.recv(32).decode()


def main():
    cfg = json.loads((QA / 'geo-proxy.json').read_text())
    cfg.pop('metrics')
    cfg['env'] = {'xray.location.asset': str(ROOT / 'assets' / 'geo')}
    with ExitStack() as stack:
        for out in cfg['outbounds']:
            listener = listen(stack)
            port = str(listener.getsockname()[1])
            tag = out['tag']
            Thread(target=echo, args=(listener, tag), daemon=True).start()
            out.clear()
            out.update(protocol='freedom', tag=tag, settings={
                'redirect': '127.0.0.1:' + port,
                'firewall': [{'action': 'allow', 'network': 'tcp', 'ip': ['127.0.0.1'], 'port': port}],
            })
        primary = cfg['inbounds'][0]
        with socket.socket() as a, socket.socket() as b:
            a.bind(('127.0.0.1', 0))
            b.bind(('127.0.0.1', 0))
            port, health = a.getsockname()[1], b.getsockname()[1]
        primary['port'] = port
        cfg['inbounds'].append(dict(primary, tag='health0', port=health))
        proc = stack.enter_context(subprocess.Popen(
            [QA / 'probe'], text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE))
        stack.callback(proc.terminate)
        invoke(proc, 'runXray', xrayJson=json.dumps(cfg))
        cases = [
            ('example.ir', None, 'direct-ir'),
            ('bank.example.ir', None, 'direct-ir'),
            ('test.xn--mgba3a4f16a', None, 'direct-ir'),
            ('www.digikala.com', None, 'direct-ir'),
            ('5.22.0.7', None, 'direct-ir'),
            ('5.22.0.7', 'example.org', 'direct-ir'),
            ('2001:678:b0::7', None, 'direct-ir'),
            ('192.0.2.1', 'www.aparat.com', 'direct-ir'),
            ('example.ir.invalid', None, 'proxy'),
            ('notdigikala.com', None, 'proxy'),
            ('example.org', None, 'proxy'),
            ('192.0.2.1', 'www.example.org', 'proxy'),
            ('8.8.8.8', None, 'proxy'),
            ('2001:db8::1', None, 'proxy'),
        ]
        for host, header, expected in cases:
            result = request(port, host, header)
            assert result == expected, (host, header, result, expected)
        assert request(health, 'example.ir') == 'proxy'
        invoke(proc, 'stopXray')
        print('PASS Xray GeoIP and GeoSite, IPv4/IPv6, host detection, suffix boundaries and probe isolation')


if __name__ == '__main__':
    main()
