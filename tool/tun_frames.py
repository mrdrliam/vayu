"""Exercise the Darwin Xray FD path with synthetic IP packets in memory.

No interfaces, admin privileges, accounts or changes to the routing table.
The only real network destination is a loopback UDP echo fixture.
"""
import json
import socket
import struct
import subprocess
import sys
from pathlib import Path


def checksum(raw):
    raw += b'\0' * (len(raw) % 2)
    total = sum(struct.unpack('!%dH' % (len(raw) // 2), raw))
    while total >> 16:
        total = (total & 0xffff) + (total >> 16)
    return ~total & 0xffff


def packet(v6, data, port=4242, source_port=43102, destination=None):
    family = socket.AF_INET6 if v6 else socket.AF_INET
    src = socket.inet_pton(family, 'fd76:6179:7500::2' if v6 else '198.18.77.2')
    dst = socket.inet_pton(family, destination or ('2001:db8::1' if v6 else '192.0.2.1'))
    pseudo = src + dst + struct.pack('!HH', 17, len(data) + 8)
    udp = struct.pack('!HHHH', source_port, port, len(data) + 8, 0) + data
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


def check_dns(sending, v6):
    query = struct.pack('!6H', 0x7ab1, 0x100, 1, 0, 0, 0)
    query += b'\x03web\x04test\0' + struct.pack('!HH', 28 if v6 else 1, 1)
    # A separate source port gives the DNS client its own UDP session.
    sending.send(packet(v6, query, port=53, source_port=43103))
    reply = sending.recv(4096)
    udp = reply[4 + (40 if v6 else 20):]
    assert struct.unpack_from('!HH', udp) == (53, 43103)
    ident, flags, questions, answers = struct.unpack_from('!4H', udp, 8)
    assert ident == 0x7ab1 and flags & 0x8000 and flags & 15 == 0
    assert questions == answers == 1
    expected = socket.inet_pton(socket.AF_INET6, '2001:db8::44') if v6 else socket.inet_aton('192.0.2.44')
    assert reply.endswith(expected)


def main():
    probe = Path(__file__).resolve().parents[1] / 'build/qa/probe'
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as echo, \
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as direct:
        echo.bind(('127.0.0.1', 0))
        echo.settimeout(4)
        port = echo.getsockname()[1]
        direct.bind(('127.0.0.1', 0))
        direct.settimeout(4)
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
            if len(sys.argv) > 1:
                # Exercise the actual Swift rules and TUN inbound offline.
                # Static answers avoid external DNS and the only relay is loopback.
                native = json.loads(Path(sys.argv[1]).read_text())
                native['outbounds'][0] = cfg['outbounds'][0]
                native['dns']['hosts']['full:web.test'] = ['192.0.2.44', '2001:db8::44']
                cfg.update(native)
            split = any(o['tag'] == 'direct-ir' for o in cfg['outbounds'])
            if split:
                # Exercise the actual IR assets, but send both paths exclusively
                # to separate local listeners. The example IPs only occur in frames.
                cfg.pop('metrics', None)
                cfg['env']['xray.location.asset'] = str(probe.parents[2] / 'assets' / 'geo')
                out = cfg['outbounds'][1]
                local = str(direct.getsockname()[1])
                out['settings'] = {
                    'redirect': '127.0.0.1:' + local,
                    'firewall': [{'action': 'allow', 'network': 'udp',
                                  'ip': ['127.0.0.1'], 'port': local}],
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
                    if 'dns' in cfg:
                        check_dns(sending, v6)
                    if split:
                        target = '2001:678:b0::7' if v6 else '5.22.0.7'
                        sending.send(packet(v6, body, source_port=43104, destination=target))
                        data, peer = direct.recvfrom(4096)
                        assert peer[0] == '127.0.0.1' and data == body
                        direct.sendto(b'DIRECT_' + body, peer)
                        assert sending.recv(4096).endswith(b'DIRECT_' + body)
                    invoke(proc, 'stopXray')
                    assert not invoke(proc, 'getXrayState')['running']
                print('PASS Darwin TUN frame I/O, IPv4, IPv6, loopback UDP and restart')
                if 'dns' in cfg:
                    print('PASS DNS A and AAAA through the macOS tunnel without diverting other UDP')
                if split:
                    print('PASS TUN packets with Iran IPv4 and IPv6 destinations on the separate direct path')
            finally:
                proc.terminate()


if __name__ == '__main__':
    main()
