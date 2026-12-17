"""Build a separate inherited cast identity; never edit the native Fire Blast row."""
import argparse
import hashlib
import struct
from pathlib import Path

SOURCE, CAST = 1102136, 9402136
BASE = "5eed964386f0d95bc590ad8ed062d218c2383971813e26a5174cfdf9b1eb871c"

def project(data):
    if hashlib.sha256(data).hexdigest() != BASE:
        raise ValueError("unreviewed Spell.dbc")
    magic, count, fields, stride, strings = struct.unpack_from("<4s4I", data)
    end = 20 + count * stride
    assert magic == b"WDBC" and end + strings == len(data)
    ids = [struct.unpack_from("<I", data, i)[0] for i in range(20, end, stride)]
    if CAST in ids or ids.count(SOURCE) != 1:
        raise ValueError("cast identity collision or missing source")
    offset = 20 + ids.index(SOURCE) * stride
    row = bytearray(data[offset:offset+stride])
    assert struct.unpack_from("<I", row, 4)[0] == 19
    assert struct.unpack_from("<2I", row, 29*4) == (0,8000)
    struct.pack_into("<2I", row, 0, CAST, 0)
    struct.pack_into("<2I", row, 29*4, 8000, 0)
    out = struct.pack("<4s4I", magic,count+1,fields,stride,strings) + data[20:end] + row + data[end:]
    assert out[20:end] == data[20:end] and out[end+stride:] == data[end:]
    return out

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    result = project(args.source.read_bytes())
    with args.destination.open("xb") as output:
        output.write(result)
