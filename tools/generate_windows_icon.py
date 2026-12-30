#!/usr/bin/env python3
"""Generate the multi-resolution Windows application icon from the single
brand source logo.

Source (single brand asset):  assets/logo/logo-main.png
Output:                       app/windows/runner/resources/app_icon.ico

Icon sizes: 16, 24, 32, 48, 64, 128, 256 px. The 256 px entry is stored
PNG-compressed inside the .ico container, as required by Windows Explorer and
the taskbar.

This script is intended to run on the Windows CI runner (or a local desktop
machine with Pillow installed). The Linux sandbox in this repository does not
render icons and must not overwrite the committed ``app_icon.ico``; any icon
regeneration happens on the Windows build side.

Usage:
    pip install pillow
    python3 tools/generate_windows_icon.py
"""

from pathlib import Path

SIZES = [16, 24, 32, 48, 64, 128, 256]

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets" / "logo" / "logo-main.png"
TARGET = ROOT / "app" / "windows" / "runner" / "resources" / "app_icon.ico"


def main() -> None:
    try:
        from PIL import Image
    except ImportError:
        raise SystemExit(
            "Pillow is required to generate the icon: pip install pillow"
        )

    if not SOURCE.exists():
        raise SystemExit(f"Source logo not found: {SOURCE}")

    source = Image.open(SOURCE).convert("RGBA")
    icons = [
        source.resize((size, size), Image.Resampling.LANCZOS) for size in SIZES
    ]

    TARGET.parent.mkdir(parents=True, exist_ok=True)
    icons[0].save(
        TARGET,
        format="ICO",
        sizes=[(size, size) for size in SIZES],
        append_images=icons[1:],
    )
    print(f"Wrote {TARGET} with sizes={SIZES}")


if __name__ == "__main__":
    main()
