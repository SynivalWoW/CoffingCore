from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[3]


def main():
    header = (ROOT / "modules/mod-loom-dualclass/src/LoomPairNames.h").read_text(encoding="utf-8")
    first = int(re.search(r"FirstSpell = (\d+)", header).group(1))
    last = int(re.search(r"LastSpell = (\d+)", header).group(1))
    generator = (ROOT / "apps/coa-dbc/generate_loom_pair_buffs.py").read_text(encoding="utf-8")
    gen_first = int(re.search(r"FIRST_SPELL = (\d+)", generator).group(1))
    gen_count = int(re.search(r"MASK_COUNT = (\d+)", generator).group(1))
    builder = (ROOT / "modules/mod-loom/client/build_loom_patch.py").read_text(encoding="utf-8")
    assert "range(129247, 129278)" in builder
    assert (first, last) == (129247, 129277)
    assert (gen_first, gen_first + gen_count - 1) == (first, last)
    print("Loom pair id ranges agree: %d..%d" % (first, last))


if __name__ == "__main__":
    main()
