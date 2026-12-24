"""Exercise the real Xray balancer using local-only, interruptible relays."""
import json
import socket
import subprocess
import time
from contextlib import ExitStack
from http.client import HTTPConnection
from threading import Thread

from geo_routes import QA, ROOT, listen, request
from tun_frames import invoke


def serve(listener, tag, failed):
    while True:
        try:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(3)
                message = conn.recv(4096)
                if tag in failed:
                    continue
                if b'/generate_204' in message:
                    time.sleep(.025)
                    conn.sendall(b'HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n')
                else:
                    conn.sendall(tag.encode())
        except OSError:
            return


def main():
    cfg = json.loads((QA / 'failover.json').read_text())
    cfg['env'] = {'xray.location.asset': str(ROOT / 'assets' / 'geo')}
    cfg['observatory'].update(probeURL='http://192.0.2.1/generate_204', probeInterval='1s')
    failed = set()
    with ExitStack() as stack:
        for out in cfg['outbounds']:
            listener = listen(stack)
            port = str(listener.getsockname()[1])
            tag = out['tag']
            Thread(target=serve, args=(listener, tag, failed), daemon=True).start()
            out.clear()
            out.update(protocol='freedom', tag=tag, settings={
                'redirect': '127.0.0.1:' + port,
                'firewall': [{'action': 'allow', 'network': 'tcp', 'ip': ['127.0.0.1'], 'port': port}],
            })
        with socket.socket() as a, socket.socket() as b:
            a.bind(('127.0.0.1', 0))
            b.bind(('127.0.0.1', 0))
            port, metrics = a.getsockname()[1], b.getsockname()[1]
        cfg['inbounds'][0]['port'] = port
        cfg['metrics']['listen'] = '127.0.0.1:' + str(metrics)
        proc = stack.enter_context(subprocess.Popen(
            [QA / 'probe'], text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE))
        stack.callback(proc.terminate)
        invoke(proc, 'runXray', xrayJson=json.dumps(cfg))

        def expect(tag):
            for _ in range(50):
                time.sleep(.12)
                http = HTTPConnection('127.0.0.1', metrics, timeout=2)
                http.request('GET', '/debug/vars')
                status = json.loads(http.getresponse().read())['observatory'] or {}
                http.close()
                if len(status) == 3 and all(bool(v.get('alive')) == (k not in failed)
                                             for k, v in status.items()):
                    break
            else:
                raise AssertionError((tag, status))
            assert request(port, 'example.ir') == 'direct-ir'
            result = request(port, '192.0.2.11')
            assert result == tag, (tag, result, status)

        expect('proxy')
        failed.add('proxy')
        expect('spare1')
        failed.add('spare1')
        expect('spare2')
        failed.add('spare2')
        expect('')
        failed.clear()
        expect('proxy')
        invoke(proc, 'stopXray')
    print('PASS primary, two failovers, no direct fallback, recovery and Iran routing')


if __name__ == '__main__':
    main()
