"""Build the RAYN city map, or check the two application copies offline."""

import argparse
import base64
import hashlib
import math
from pathlib import Path
import struct
import tempfile
import urllib.request


ROOT = Path(__file__).resolve().parents[2]
WEB = ROOT / 'Web/src/atlas-data.js'
TV = ROOT / 'RAYN/Resources/Assets.xcassets/WeatherAtlas.dataset/WeatherAtlas.bin'
MAGIC = b'RAYNATL1'
COLUMNS, ROWS, STEP = 90, 45, 4
UNITS = 1024
SOURCES = {
    'land': ('physical', 'e547d749445eaa0964aba76738090ec88f5e63c4585122170f98c67a7ea922dc'),
    'urban_areas': ('cultural', '2c593114e954ce1adb297ddee5465f05d9e81fa0a26deb13f8500d58a00d7051'),
    'lakes': ('physical', '0803a06f9c3cb4671d89b68c48b142aad9366ba40f665245e12a913fbc61722a'),
    'rivers_lake_centerlines': ('physical', 'ded71b01870855ccfe19b51f2ec14c9bb48fae23c0e9f3c11974d426433b5c38'),
    'roads': ('cultural', '880b235383a1e1ccf33f4ea6f82b6755a2ffbce07e3974e412b43e88fe954ae9'),
    'populated_places': ('cultural', 'cd149186f03d2603e0410da399b980a4357d0ac32d3a2305a49ed3dffcc41d7b'),
}


def source(name, cache):
    import shapefile
    group, digest = SOURCES[name]
    path = cache / f'ne_10m_{name}.zip'
    if not path.exists():
        url = f'https://naturalearth.s3.amazonaws.com/10m_{group}/{path.name}'
        with urllib.request.urlopen(url, timeout=90) as response:
            path.write_bytes(response.read())
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f'{path.name} changed. Review the source before updating the digest.')
    return shapefile.Reader(str(path), encoding='utf-8')


def write_uint(buffer, value):
    while value >= 128:
        buffer.append(128 | (value & 127))
        value >>= 7
    buffer.append(value)


def coordinate(lon, lat, col, row):
    x = round((lon + 180 - STEP * col) * UNITS)
    y = round((lat + 90 - STEP * row) * UNITS)
    assert 0 <= x <= STEP * UNITS and 0 <= y <= STEP * UNITS
    return x, y


def column(lon):
    return min(COLUMNS - 1, max(0, math.floor((lon + 180) / STEP)))


def row_at(lat):
    return min(ROWS - 1, max(0, math.floor((lat + 90) / STEP)))


def write_path(tile, points, col, row, kind):
    coords = []
    for point in points:
        p = coordinate(*point, col, row)
        if not coords or coords[-1] != p:
            coords.append(p)
    if kind <= 3 and coords and coords[-1] == coords[0]:
        coords.pop()
    if len(coords) < (3 if kind <= 3 else 2):
        return
    tile.append(kind)
    write_uint(tile, len(coords))
    a = b = 0
    for x, y in coords:
        dx, dy = x - a, y - b
        write_uint(tile, (dx << 1) ^ (dx >> 31))
        write_uint(tile, (dy << 1) ^ (dy >> 31))
        a, b = x, y


def components(geometry):
    if geometry.is_empty:
        return
    if geometry.geom_type == 'Polygon':
        yield geometry.exterior.coords
        for hole in geometry.interiors:
            yield hole.coords
    elif geometry.geom_type == 'LineString':
        yield geometry.coords
    elif hasattr(geometry, 'geoms'):
        for part in geometry.geoms:
            yield from components(part)


def add_shape(tiles, kind, geom, tolerance):
    from shapely import clip_by_rect
    # Simplify before clipping. Adjacent tiles then share exact edge points.
    shape = geom.simplify(tolerance, preserve_topology=False)
    if shape.is_empty:
        return
    x0, y0, x1, y1 = shape.bounds
    for col in range(column(x0), column(x1) + 1):
        for row in range(row_at(y0), row_at(y1) + 1):
            left, bottom = col * STEP - 180, row * STEP - 90
            part = clip_by_rect(shape, left, bottom, left + STEP, bottom + STEP)
            for path in components(part):
                write_path(tiles[row * COLUMNS + col], path, col, row, kind)


def add_layer(tiles, data, layer):
    from shapely import LineString, Polygon
    params = {
        'land': (1, 0.008, ['scalerank']),
        'urban_areas': (2, 0.014, ['area_sqkm']),
        'lakes': (3, 0.008, ['scalerank']),
        'rivers_lake_centerlines': (4, 0.010, ['featurecla', 'scalerank']),
        'roads': (5, 0.013, ['featurecla', 'scalerank', 'type', 'expressway']),
    }
    default, tolerance, fields = params[layer]
    for record in data.iterShapeRecords(fields=fields):
        p, shape = record.record, record.shape
        kind = default
        if layer == 'urban_areas' and p.area_sqkm < 65:
            continue
        if layer == 'rivers_lake_centerlines':
            if p.featurecla != 'River':
                continue
            if p.scalerank < 5:
                kind = 7
        if layer == 'roads':
            if p.featurecla != 'Road' or p.type.startswith('Ferry') or p.scalerank > 6:
                continue
            if p.scalerank <= 4 or p.expressway:
                kind = 6
        for start, end in zip(shape.parts, [*shape.parts[1:], len(shape.points)]):
            ring = shape.points[start:end]
            if kind <= 3 and len(ring) >= 4:
                add_shape(tiles, kind, Polygon(ring), tolerance)
            elif kind > 3 and len(ring) >= 2:
                add_shape(tiles, kind, LineString(ring), tolerance)


def add_places(tiles, data):
    from opencc import OpenCC
    simplified = OpenCC('t2s')
    fields = ['LATITUDE', 'LONGITUDE', 'NAME', 'NAME_EN', 'NAME_ZH', 'NAME_ZHT',
              'NAME_JA', 'NAME_KO', 'SCALERANK', 'POP_MAX']
    for p in data.iterRecords(fields=fields):
        lon, lat = p.LONGITUDE, p.LATITUDE
        col, row = column(lon), row_at(lat)
        x, y = coordinate(lon, lat, col, row)
        rank = 8 * p.SCALERANK + max(0, 22 - int(p.POP_MAX).bit_length())
        en = p.NAME_EN or p.NAME
        zh = simplified.convert(p.NAME_ZH)
        h, ja, ko = p.NAME_ZHT, p.NAME_JA, p.NAME_KO
        # The upstream Chinese label on Beijing's Changping point is the
        # homonymous town in Guangdong.
        if p.NAME == 'Changping' and 40 < lat < 41 and 116 < lon < 117:
            zh, h, ja = '昌平', '昌平', '昌平区'
        values = [en, zh if zh != en else '', h if h != zh else '',
                  ja if ja != en else '', ko if ko != en else '']
        while len('\0'.join(values).encode('utf-8')) > 255:
            values.pop()
        names = '\0'.join(values).rstrip('\0').encode('utf-8')
        tile = tiles[row * COLUMNS + col]
        tile.extend(struct.pack('<BHHBB', 8, x, y, rank, len(names)))
        tile.extend(names)


def generate(cache):
    tiles = [bytearray() for _ in range(COLUMNS * ROWS)]
    for layer in SOURCES:
        size = sum(map(len, tiles))
        with source(layer, cache) as data:
            if layer == 'populated_places':
                add_places(tiles, data)
            else:
                add_layer(tiles, data, layer)
        print(layer, sum(map(len, tiles)) - size, flush=True)
    offsets = [len(MAGIC) + 4 * (len(tiles) + 1)]
    for tile in tiles:
        offsets.append(offsets[-1] + len(tile))
    return MAGIC + struct.pack(f'<{len(offsets)}I', *offsets) + b''.join(tiles)


def module(binary):
    payload = base64.b64encode(binary).decode('ascii')
    # Keep chunks short enough for git and plain text editors to handle.
    code = ["// Generated by Scripts/Atlas/generate.py from public-domain Natural Earth data.",
            "// Each line is a multiple of four so a map can decode individual regions.",
            "// prettier-ignore",
            "export const data = ["]
    code.extend(f"    '{payload[i:i + 4096]}'," for i in range(0, len(payload), 4096))
    return '\n'.join([*code, "].join('');", ''])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cache', type=Path, help='reuse verified Natural Earth archives')
    parser.add_argument('--binary', type=Path, default=TV)
    parser.add_argument('--web', type=Path, default=WEB)
    parser.add_argument('--check', action='store_true', help='compare installed copies without downloading')
    args = parser.parse_args()
    if args.check:
        binary = args.binary.read_bytes()
        if not binary.startswith(MAGIC) or module(binary) != args.web.read_text(encoding='utf-8'):
            raise SystemExit('Web and tvOS atlas files differ.')
    else:
        with tempfile.TemporaryDirectory() as temp:
            directory = args.cache or Path(temp)
            directory.mkdir(exist_ok=True, parents=True)
            binary = generate(directory)
        args.binary.write_bytes(binary)
        args.web.write_text(module(binary), encoding='utf-8', newline='\n')
    print(len(binary), 'bytes', hashlib.sha256(binary).hexdigest())


if __name__ == '__main__':
    main()
