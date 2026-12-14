"""Create XMP for the macOS time-based Dynamic Desktop edition.

Given our ordered 00.png … 23.png frames, output a newline-separated list
in HEIF image order and a sidecar to attach to the first image only.
"""
import base64
from pathlib import Path
import plistlib
import sys

HOURS = (0, 3, 4.5, 5, 5.33, 5.67, 6, 6.25, 7, 8.5, 10, 12,
         14, 15.5, 17, 17.5, 17.8, 18, 18.36, 18.67, 19, 19.5, 20.5, 22)


def listing(cover=18):
    # ImageIO indices are zero based and independent of HEIF item IDs.
    # The cover is the Finder thumbnail, not necessarily the midnight image.
    order = [cover] + [i for i in range(len(HOURS)) if i != cover]
    payload = {
        'ti': [{'t': hour / 24.0, 'i': order.index(i)} for i, hour in enumerate(HOURS)],
        'ap': {'l': order.index(HOURS.index(10)), 'd': order.index(0)}
    }
    data = plistlib.dumps(payload, fmt=plistlib.FMT_BINARY, sort_keys=False)
    encoded = base64.b64encode(data).decode('ascii')
    xml = (
        '<?xpacket begin="\ufeff" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
        '<x:xmpmeta xmlns:x="adobe:ns:meta/">'
        '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
        '<rdf:Description rdf:about="" xmlns:apple_desktop="http://ns.apple.com/namespace/1.0/" '
        f'apple_desktop:h24="{encoded}"/>'
        '</rdf:RDF></x:xmpmeta>\n'
        '<?xpacket end="w"?>'
    )
    return order, xml


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('Usage: python3 Wallpaper/Tools/times.py frame_directory output.xmp')
    indices, sidecar = listing()
    paths = [Path(sys.argv[1]).resolve() / f'{i:02d}.png' for i in indices]
    if not all(p.is_file() for p in paths):
        raise SystemExit('Expected a complete set of 24 PNGs.')
    Path(sys.argv[2]).write_bytes(sidecar.encode('utf-8'))
    print(*(str(p) for p in paths), sep='\n')
