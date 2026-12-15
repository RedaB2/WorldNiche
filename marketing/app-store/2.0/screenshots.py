"""Check the en-US screenshot sets or update their manifest after visual review."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import struct

folder = Path(__file__).resolve().parent
manifest = folder / "manifest.json"
sequence = [
    "01-passport.png", "02-journal.png", "03-explore.png", "04-rank.png",
    "05-picks.png", "06-postcard.png", "07-friends.png", "08-quiz.png",
]
# Store display type, poster dimensions and native display dimensions.
displays = {
    "iphone": ("APP_IPHONE_67", (1320, 2868), (1320, 2868)),
    "duo": ("APP_IPHONE_DUO", (2034, 1398), (2853, 2007)),
    "ipad": ("APP_IPAD_PRO_3GEN_129", (2064, 2752), (2064, 2752)),
}


def inspect(path, size, poster=False):
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", data[16:24]) != size:
        raise ValueError(f"Expected {size} PNG at {path}")
    if poster and data[24:26] != bytes((8, 2)):
        raise ValueError(f"Expected opaque 8-bit RGB at {path}")
    return sha256(data).hexdigest()


def screenshots():
    old = [folder.parent / name for name in ("source", "1.0/en-US", "1.1")]
    seen = {sha256(path.read_bytes()).hexdigest() for directory in old for path in directory.rglob("*.png")}
    for device, (display, size, native) in displays.items():
        sources = folder / "source" / device
        posters = folder / "en-US" / device / "screenshots"
        for directory in (sources, posters):
            if sorted(p.name for p in directory.glob("*.png")) != sequence:
                raise ValueError(f"Inconsistent screenshots in {directory}")
        for order, filename in enumerate(sequence, 1):
            poster = posters / filename
            raw = inspect(sources / filename, native)
            rendered = inspect(poster, size, poster=True)
            for digest in (raw, rendered):
                if digest in seen:
                    raise ValueError(f"Duplicate or carried-over image at {poster}")
                seen.add(digest)
            yield {
                "file": poster.relative_to(folder.parent).as_posix(),
                "displayType": display, "order": order,
                "width": size[0], "height": size[1],
                "sha256": rendered, "sourceSha256": raw,
            }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true", help="Refresh the local screenshot entries")
    args = parser.parse_args()
    listing = json.loads(manifest.read_text())
    if listing["version"] != "2.0" or listing["locale"] != "en-US":
        raise ValueError("Unexpected listing")
    expected = list(screenshots())
    actual = [a for a in listing["assets"] if "/screenshots/" in a["file"]]
    if args.update:
        listing["assets"] = expected + [a for a in listing["assets"] if a not in actual]
        manifest.write_text(json.dumps(listing, indent=2) + "\n")
    elif expected != [{k: a.get(k) for k in expected[0]} for a in actual]:
        raise ValueError("Screenshot order, dimensions or checksums differ from manifest")
    print(f"Verified {len(expected)} en-US screenshots and their native captures.")
