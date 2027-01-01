"""Lay out real Finder drag targets and verify the finished read-only volume."""
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "build" / "installer-tools"))
try:
    import dmgbuild
    from ds_store import DSStore
    from mac_alias import Alias
except ImportError as error:
    sys.exit(f"{error}\nRun python3 -m pip install --target build/installer-tools -r scripts/dmg-requirements.txt")

width, height = 540, 320
icon_y = 134
icon_size = 96
name = "BloodDrive"
app = root / "build" / "products.noindex" / f"{name}.app"
positions = {app.name: (128, icon_y), "Applications": (width - 128, icon_y)}


def package(output):
    work = output.parent
    background = work / "installer.tiff"
    subprocess.run([work / "paint", str(width), str(height), str(icon_y), work], check=True)
    subprocess.run(["tiffutil", "-cathidpicheck", work / "1x.tiff", work / "2x.tiff",
                    "-out", background], check=True)
    dmgbuild.build_dmg(str(output), name, lookForHiDPI=False, settings={
        "format": "UDZO",
        "files": [str(app)],
        "symlinks": {"Applications": "/Applications"},
        "icon": str(app / "Contents/Resources/AppIcon.icns"),
        "background": str(background),
        "default_view": "icon-view",
        "window_rect": ((240, 160), (width, height)),
        "icon_size": icon_size,
        "text_size": 13,
        "icon_locations": positions,
        "arrange_by": None,
        "show_toolbar": False,
        "show_sidebar": False,
        "show_status_bar": False,
        "show_pathbar": False,
    })


def verify(volume):
    with DSStore.open(str(volume / ".DS_Store"), "r") as store:
        window = store["."]["bwsp"]
        view = store["."]["icvp"]
        if (window["ShowToolbar"] or window["ShowSidebar"] or window["ShowStatusBar"] or
                not window["WindowBounds"].endswith("{%d, %d}}" % (width, height)) or
                view["iconSize"] != icon_size or view["arrangeBy"] != "none"):
            sys.exit("Unexpected Finder layout")
        for item, position in positions.items():
            if tuple(store[item]["Iloc"]) != position:
                sys.exit(f"Unexpected icon position for {item}")
        alias = Alias.from_bytes(view["backgroundImageAlias"])
        if (view["backgroundType"] != 2 or alias.target.filename != ".background.tiff"
                or alias.target.cnid != (volume / ".background.tiff").stat().st_ino
                or (volume / ".background.tiff").read_bytes() != (volume.parent / "installer.tiff").read_bytes()):
            sys.exit("Missing or incorrect installer background")
    print("Verified Finder window, icon positions and Retina artwork")


if __name__ == "__main__":
    {"build": package, "verify": verify}[sys.argv[1]](Path(sys.argv[2]))
