"""Generate the client/server WDBC from the verified CoAC baseline; refuse unknown layouts."""
import hashlib
import struct
import sys
from pathlib import Path

def build(source, output):
    raw = source.read_bytes()
    if hashlib.sha256(raw).hexdigest() != "d3dd607291d2d6793f72c7b13537f94fd7748d40a79a326db6a8b4cb2ed41068":
        raise ValueError("Unknown Spell.dbc; revalidate before rebuilding")
    magic, count, fields, width, size = struct.unpack_from("<4s4I", raw)
    end = 20 + count * width
    assert (magic, fields, width, len(raw)-end) == (b"WDBC", 234, 936, size)
    records = range(20, end, width)
    spell_id = lambda off: struct.unpack_from("<I", raw, off)[0]
    assert not any(spell_id(off) == 7006673 for off in records)
    row = list(struct.unpack_from("<234I", raw, next(off for off in records if spell_id(off) == 6673)))
    assert row[39:40] == [1] and row[41:46] == [1,100,0,0,0] and row[204] == 0
    row[0], row[41], row[42], row[204] = 7006673, 0, 0, 10
    title = b"Loom Battle Shout\0"
    row[136:152] = [size if value else 0 for value in row[136:152]]
    pos = next((off for off in records if spell_id(off) > row[0]), end)
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("xb") as f:
        f.write(struct.pack("<4s4I", magic, count+1, fields, width, size+len(title)))
        f.write(raw[20:pos])
        f.write(struct.pack("<234I", *row))
        f.write(raw[pos:])
        f.write(title)

if __name__ == "__main__":
    build(*(Path(arg) for arg in sys.argv[1:]))
