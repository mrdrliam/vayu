#!/usr/bin/env python3
"""Build the bundled IR-only Xray databases from two verified snapshots.

Run with an optional directory of previously downloaded inputs. Normal app
builds use the committed data, never a network download.
"""
from hashlib import sha256
from ipaddress import ip_network
from pathlib import Path
import sys
from urllib.request import urlopen

OUTPUT = Path(__file__).resolve().parents[1] / 'assets' / 'geo'
IP = 'https://raw.githubusercontent.com/ipverse/country-ip-blocks/d1d22c2706a0a20c48e5c62f9309f3d7128682a8/country/ir/'
SITES = 'https://github.com/v2fly/domain-list-community/releases/download/20261223125516/'
SOURCES = {
    'ipv4-aggregated.txt': (IP, '834ffc0db0ce92dd5f848c34ebcaaa52cce06a525a7a6c22bf172c972c92924c'),
    'ipv6-aggregated.txt': (IP, '9f169879eb69485f4388c9959b2e93330fff0533befedb75167f0f6e9fba1b6b'),
    'dlc.dat': (SITES, '21440585e591eab81251bbe5677842c3c01582cf3472d882c1c5f93e23b19db6'),
}


def verified(name):
    prefix, digest = SOURCES[name]
    if len(sys.argv) > 1:
        data = (Path(sys.argv[1]) / name).read_bytes()
    else:
        with urlopen(prefix + name, timeout=40) as response:
            data = response.read(8 * 1024 * 1024)
    if sha256(data).hexdigest() != digest:
        raise ValueError(f'Unexpected SHA-256 for {name}')
    return data


# geodat.proto only needs unsigned varints and length-delimited fields here.
def varint(number):
    if number < 128:
        return bytes([number])
    return bytes([128 | (number & 127)]) + varint(number >> 7)


def field(tag, data):
    return varint(tag * 8 + 2) + varint(len(data)) + data


def fields(data):
    pos = 0

    def read():
        nonlocal pos
        value = 0
        for bit in range(0, 70, 7):
            byte = data[pos]
            pos += 1
            value |= (byte & 127) << bit
            if byte < 128:
                return value
        raise ValueError('Invalid protobuf integer')

    while pos < len(data):
        tag, wire = divmod(read(), 8)
        size = read()
        if wire == 0:
            yield tag, size
        elif wire == 2 and pos + size <= len(data):
            yield tag, data[pos:pos + size]
            pos += size
        else:
            raise ValueError('Invalid protobuf field')


def networks(version):
    lines = verified(f'ipv{version}-aggregated.txt').decode().splitlines()
    nets = [ip_network(x) for x in lines if x and not x.startswith('#')]
    if not nets or any(n.version != version or not n.is_global or n.prefixlen < 12 for n in nets):
        raise ValueError('Invalid country network')
    return [field(1, n.network_address.packed) + varint(16) + varint(n.prefixlen) for n in nets]


def domains():
    for tag, entry in fields(verified('dlc.dat')):
        attrs = fields(entry)
        if tag != 1 or next(attrs) != (1, b'CATEGORY-IR'):
            continue
        names = set()
        for key, row in attrs:
            item = dict(fields(row))
            if key != 2 or item.get(1) != 2:
                raise ValueError('Only domain suffix rules are allowed')
            names.add(item[2])
        if not {b'ir', b'xn--mgba3a4f16a', b'digikala.com', b'aparat.com'} <= names:
            raise ValueError('Incomplete IR rules')
        if any(b'.' not in n and n not in (b'ir', b'xn--mgba3a4f16a') for n in names):
            raise ValueError('Unexpected top-level domain')
        return [varint(8) + varint(2) + field(2, n) for n in sorted(names)]
    raise ValueError('Missing CATEGORY-IR')


def dataset(rows):
    return field(1, field(1, b'IR') + b''.join(field(2, item) for item in rows))


if __name__ == '__main__':
    v4, v6, sites = networks(4), networks(6), domains()
    OUTPUT.mkdir(exist_ok=True)
    (OUTPUT / 'geoip.dat').write_bytes(dataset(v4 + v6))
    (OUTPUT / 'geosite.dat').write_bytes(dataset(sites))
    print(f'IR: {len(v4)} IPv4, {len(v6)} IPv6, {len(sites)} domain suffixes')
