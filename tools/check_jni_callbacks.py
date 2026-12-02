"""Fail a release build whose dex no longer declares the callbacks liblumenjev.so looks up by name.

R8 renames methods that are only reached from native code, and a missing `GetMethodID` degrades
silently: the app keeps generating images but the live view of the run stays blank, in release
builds only. This re-derives the method names from the JNI sources and checks that a class of the
app itself still declares each one.

A plain string search over the dex is not enough - `onProgress` also exists in androidx's
WindowInsetsAnimation callback - so the dex method table is parsed and filtered by owning class.

Usage: python tools/check_jni_callbacks.py [apk ...]
"""
import re
import struct
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
JNI_SOURCES = sorted((ROOT / "native" / "lumenjev").glob("*.cpp"))

# The JevListener callbacks the engine looks up by name. Listed here too, so the check still guards
# them if the JNI source moves.
EXPECTED = {
    "onStage": ("(Ljava/lang/String;Ljava/lang/String;F)V", "JevListener contract"),
    "onLayer": ("(Ljava/lang/String;IIFII[F[F)V", "JevListener contract"),
    "onCodes": ("(II[F[F)V", "JevListener contract"),
    "onFrame": ("(IIFII[B)V", "JevListener contract"),
    "onConvert": ("(Ljava/lang/String;JJ)V", "JevListener contract"),
}
DEFAULT_APKS = [ROOT / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"]
LOOKUP = re.compile(r'Get(?:Static)?MethodID\s*\([^,]+,\s*"([A-Za-z_$][\w$]*)"\s*,\s*"([^"]+)"')
APP_PACKAGE = b"Lio/github/felipedpmedeiros/edgejevification/"


def required_names():
    names = dict(EXPECTED)
    for source in JNI_SOURCES:
        for name, signature in LOOKUP.findall(source.read_text(encoding="utf-8", errors="replace")):
            names.setdefault(name, (signature, source.name))
    return names


def uleb128(data, offset):
    result = shift = 0
    while True:
        byte = data[offset]
        offset += 1
        result |= (byte & 0x7F) << shift
        if byte < 0x80:
            return result, offset
        shift += 7


def app_methods(dex):
    """Method names declared by classes under APP_PACKAGE, as owner -> {names}."""
    string_ids_size, string_ids_off = struct.unpack_from("<II", dex, 56)
    type_ids_size, type_ids_off = struct.unpack_from("<II", dex, 64)
    method_ids_size, method_ids_off = struct.unpack_from("<II", dex, 88)

    def string(index):
        offset = struct.unpack_from("<I", dex, string_ids_off + 4 * index)[0]
        _, offset = uleb128(dex, offset)
        end = dex.index(b"\x00", offset)
        return dex[offset:end]

    types = [string(struct.unpack_from("<I", dex, type_ids_off + 4 * i)[0]) for i in range(type_ids_size)]
    owned = {}
    for i in range(method_ids_size):
        class_idx, _, name_idx = struct.unpack_from("<HHI", dex, method_ids_off + 8 * i)
        owner = types[class_idx]
        if owner.startswith(APP_PACKAGE):
            owned.setdefault(owner.decode(), set()).add(string(name_idx).decode())
    assert string_ids_size  # header sanity: a dex without strings would mean a bad offset table
    return owned


def apk_methods(apk):
    merged = {}
    with zipfile.ZipFile(apk) as archive:
        for entry in archive.namelist():
            if entry.endswith(".dex"):
                for owner, names in app_methods(archive.read(entry)).items():
                    merged.setdefault(owner, set()).update(names)
    return merged


def main(argv):
    apks = [Path(a) for a in argv[1:]] or DEFAULT_APKS
    names = required_names()
    if not names:
        print("no GetMethodID lookups found - did the JNI sources move?", file=sys.stderr)
        return 2
    failed = False
    for apk in apks:
        if not apk.is_file():
            print(f"missing apk: {apk}", file=sys.stderr)
            failed = True
            continue
        owners = apk_methods(apk)
        for name, (signature, source) in sorted(names.items()):
            hits = sorted(owner for owner, declared in owners.items() if name in declared)
            print(f"{apk.name}: {name}{signature} ({source}) -> "
                  f"{', '.join(hits) if hits else 'STRIPPED, no app class declares it'}")
            failed |= not hits
    if failed:
        print("\nA callback name is absent from the dex: add a -keep rule in "
              "android/app/proguard-rules.pro.", file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
