"""Exercise the Darwin Xray FD path with synthetic IP packets in memory.

No interfaces, admin privileges, accounts or changes to the routing table.
The only real network destination is a loopback UDP echo fixture.
"""
import json
import socket
import struct
import subprocess
from pathlib import Path


def checksum(raw):
    raw += b'\0' * (len(raw) % 2)
    total = sum(struct.unpack('!%dH' % (len(raw) // 2), raw))
    while total >> 16:
        total = (total & 0xffff) + (total >> 16)
    return ~total & 0xffff


def packet(v6, data):
    family = socket.AF_INET6 if v6 else socket.AF_INET
    src = socket.inet_pton(family, 'fd76:6179:7500::2' if v6 else '198.18.77.2')
    dst = socket.inet_pton(family, '2001:db8::1' if v6 else '192.0.2.1')
    pseudo = src + dst + struct.pack('!HH', 17, len(data) + 8)
    udp = struct.pack('!HHHH', 43102, 4242, len(data) + 8, 0) + data
    udp = udp[:6] + struct.pack('!H', checksum(pseudo + udp) or 65535) + udp[8:]
    if v6:
        ip = struct.pack('!IHBB', 6 << 28, len(udp), 17, 64) + src + dst
    else:
        ip = struct.pack('!BBHHHBBH', 69, 0, 20 + len(udp), 8, 0, 64, 17, 0) + src + dst
        ip = ip[:10] + struct.pack('!H', checksum(ip)) + ip[12:]
    return struct.pack('!I', family) + ip + udp


def invoke(proc, method, **kwargs):
    proc.stdin.write(json.dumps(dict(apiVersion=3, method=method, payload=kwargs)) + '\n')
    proc.stdin.flush()
    for line in proc.stdout:
        if line.startswith('{'):
            response = json.loads(line)
            assert response['success'], response
            return response['data']
    raise RuntimeError('The test engine exited early')


def main():
    probe = Path(__file__).resolve().parents[1] / 'build/qa/probe'
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as echo:
        echo.bind(('127.0.0.1', 0))
        echo.settimeout(4)
        port = echo.getsockname()[1]
        sending, engine = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
        with sending, engine, subprocess.Popen([probe], text=True,
                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                pass_fds=(engine.fileno(),)) as proc:
            sending.settimeout(4)
            cfg = {
                'log': {'loglevel': 'none'},
                'env': {'xray.tun.fd': str(engine.fileno())},
                'inbounds': [{'protocol': 'tun', 'tag':'in',
                              'settings':{'name': 'vayu', 'mtu': 1500}}],
                'outbounds': [{
                    'protocol':'freedom', 'tag':'proxy',
                    'streamSettings':{'sockopt': {'interface':'lo0'}},
                    'settings':{'redirect':'127.0.0.1:' + str(port),
                        'firewall':[{'action':'allow', 'ip':['127.0.0.1'],
                                     'network':'udp', 'port': str(port)}]}
                }]
            }
            try:
                for v6 in [False, True]:
                    invoke(proc, 'runXray', xrayJson=json.dumps(cfg))
                    body = b'VAYU_LOOPBACK_V6' if v6 else b'VAYU_LOOPBACK_V4'
                    sending.send(packet(v6, body))
                    payload, remote = echo.recvfrom(4096)
                    assert payload == body and remote[0] == '127.0.0.1'
                    answer = b'OK_' + payload
                    echo.sendto(answer, remote)
                    reply = sending.recv(4096)
                    assert reply[:4] == struct.pack('!I', socket.AF_INET6 if v6 else socket.AF_INET)
                    assert reply[4] >> 4 == (6 if v6 else 4)
                    assert reply.endswith(answer)
                    invoke(proc, 'stopXray')
                    assert not invoke(proc, 'getXrayState')['running']
                print('PASS Darwin TUN frame I/O, IPv4, IPv6, loopback UDP and restart')
            finally:
                proc.terminate()


if __name__ == '__main__':
    main()
