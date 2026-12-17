"""Build a new, verified Loom client MPQ without modifying existing patches."""

import argparse
import ctypes
import hashlib
import struct
from pathlib import Path


MEMBERS = (
    "DBFilesClient\\Spell.dbc",
    "Interface\\GlueXML\\CharacterSelect.xml",
    "Interface\\GlueXML\\CharacterSelect.lua",
    "Interface\\FrameXML\\Ascension_CharacterFrame\\Panels\\CharacterItemSlotButton.lua",
    "Interface\\AddOns\\LoomBridge\\LoomBridge.toc",
    "Interface\\AddOns\\LoomBridge\\LoomBridge.lua",
    "Interface\\AddOns\\LoomBridge\\LoomPerks.lua",
    "Interface\\AddOns\\LoomBridge\\LoomCheckpoints.lua",
    "Interface\\AddOns\\LoomBridge\\LoomPairNames.lua",
    "Interface\\AddOns\\LoomBridge\\LoomConstellationData.lua",
    "Interface\\AddOns\\LoomBridge\\LoomConstellationWire.lua",
    "Interface\\AddOns\\LoomBridge\\LoomBoardWire.lua",
    "Interface\\AddOns\\LoomBridge\\LoomHub.lua",
    "Interface\\AddOns\\LoomBridge\\LoomXPBar.lua",
)
CREATE_LISTFILE = 0x00100000
CREATE_ATTRIBUTES = 0x00200000
OPEN_READ_ONLY = 0x100
FILE_COMPRESS = 0x200
COMPRESSION_ZLIB = 0x02
HANDLE = ctypes.c_void_p


def stormlib(path):
    library = ctypes.CDLL(str(path))
    # This StormLib build is ANSI, so TCHAR filesystem paths are C strings.
    library.SFileCreateArchive.argtypes = [ctypes.c_char_p, ctypes.c_uint, ctypes.c_uint, ctypes.POINTER(HANDLE)]
    library.SFileCreateArchive.restype = ctypes.c_bool
    library.SFileOpenArchive.argtypes = [ctypes.c_char_p, ctypes.c_uint, ctypes.c_uint, ctypes.POINTER(HANDLE)]
    library.SFileOpenArchive.restype = ctypes.c_bool
    library.SFileAddFileEx.argtypes = [HANDLE, ctypes.c_char_p, ctypes.c_char_p,
                                       ctypes.c_uint, ctypes.c_uint, ctypes.c_uint]
    library.SFileAddFileEx.restype = ctypes.c_bool
    library.SFileOpenFileEx.argtypes = [HANDLE, ctypes.c_char_p, ctypes.c_uint, ctypes.POINTER(HANDLE)]
    library.SFileOpenFileEx.restype = ctypes.c_bool
    library.SFileGetFileSize.argtypes = [HANDLE, ctypes.POINTER(ctypes.c_uint)]
    library.SFileGetFileSize.restype = ctypes.c_uint
    library.SFileReadFile.argtypes = [HANDLE, ctypes.c_void_p, ctypes.c_uint,
                                      ctypes.POINTER(ctypes.c_uint), ctypes.c_void_p]
    library.SFileReadFile.restype = ctypes.c_bool
    library.SFileCloseFile.argtypes = [HANDLE]
    library.SFileCloseFile.restype = ctypes.c_bool
    library.SFileCloseArchive.argtypes = [HANDLE]
    library.SFileCloseArchive.restype = ctypes.c_bool
    return library


def read_member(library, archive, name):
    file_handle = HANDLE()
    if not library.SFileOpenFileEx(archive, name.encode("ascii"), 0, ctypes.byref(file_handle)):
        raise RuntimeError("Missing MPQ member: " + name)
    try:
        high = ctypes.c_uint()
        size = library.SFileGetFileSize(file_handle, ctypes.byref(high))
        if high.value or size == 0xFFFFFFFF:
            raise RuntimeError("Invalid MPQ member size: " + name)
        buffer = ctypes.create_string_buffer(size)
        received = ctypes.c_uint()
        if not library.SFileReadFile(file_handle, buffer, size, ctypes.byref(received), None) or received.value != size:
            raise RuntimeError("MPQ member read failed: " + name)
        return buffer.raw
    finally:
        library.SFileCloseFile(file_handle)


def build(library, source, output):
    if output.exists():
        raise FileExistsError("Refusing to replace existing patch: " + str(output))
    temporary = output.with_name(output.name + ".building")
    if temporary.exists():
        raise FileExistsError("Stale build file requires inspection: " + str(temporary))
    files = [(source.joinpath(*name.split("\\")), name) for name in MEMBERS]
    for path, _ in files:
        if not path.is_file():
            raise FileNotFoundError(path)

    spell = source / "DBFilesClient" / "Spell.dbc"
    data = spell.read_bytes()
    magic, rows, fields, record_size, _ = struct.unpack_from("<4sIIII", data)
    if magic != b"WDBC" or rows == 0 or fields != 234 or record_size != 936:
        raise RuntimeError("Spell.dbc header is not the expected 234-field table")
    ids = [struct.unpack_from("<I", data, 20 + row * record_size)[0] for row in range(rows)]
    if ids != sorted(ids):
        raise RuntimeError("Spell.dbc id column is not sorted; the server binary search would miss spells")
    present = set(ids)
    missing = [spell_id for spell_id in range(129247, 129278) if spell_id not in present]
    if missing:
        raise RuntimeError("Spell.dbc is missing pair buff ids: " + repr(missing))

    archive = HANDLE()
    if not library.SFileCreateArchive(str(temporary).encode(),
                                      CREATE_LISTFILE | CREATE_ATTRIBUTES, 16, ctypes.byref(archive)):
        raise RuntimeError("StormLib could not create " + str(temporary))
    try:
        for path, name in files:
            if not library.SFileAddFileEx(archive, str(path).encode(), name.encode("ascii"),
                                          FILE_COMPRESS, COMPRESSION_ZLIB, COMPRESSION_ZLIB):
                if not library.SFileAddFileEx(archive, str(path).encode(), name.encode("ascii"),
                                              0, 0, 0):
                    raise RuntimeError("StormLib could not add " + name)
    finally:
        library.SFileCloseArchive(archive)

    archive = HANDLE()
    if not library.SFileOpenArchive(str(temporary).encode(), 0, OPEN_READ_ONLY,
                                    ctypes.byref(archive)):
        raise RuntimeError("StormLib could not reopen " + str(temporary))
    try:
        for path, name in files:
            original = path.read_bytes()
            packed = read_member(library, archive, name)
            if hashlib.sha256(original).digest() != hashlib.sha256(packed).digest():
                raise RuntimeError("MPQ member digest mismatch: " + name)
            print(name + " SHA256 " + hashlib.sha256(packed).hexdigest())
        listed = set(read_member(library, archive, "(listfile)").decode("ascii").splitlines())
        if listed != set(MEMBERS):
            raise RuntimeError("Unexpected MPQ member inventory: " + repr(sorted(listed)))
    finally:
        library.SFileCloseArchive(archive)

    temporary.replace(output)
    print(str(output) + " SHA256 " + hashlib.sha256(output.read_bytes()).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stormlib", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.output.name.lower() != "patch-zzzzsyn1.mpq":
        parser.error("output filename must be Patch-ZZZZSyn1.mpq")
    if not args.stormlib.is_file() or not args.output.parent.is_dir():
        parser.error("StormLib DLL and existing output directory are required")
    build(stormlib(args.stormlib), Path(__file__).parent, args.output)


if __name__ == "__main__":
    main()
