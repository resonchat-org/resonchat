#!/usr/bin/env python3
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Render full-size screenshots and compose the documentation overview."""

import subprocess
from contextlib import ExitStack
from pathlib import Path

try:
    from PIL import Image
except ImportError:
    raise SystemExit("Install Pillow (python3-pil on Debian/Ubuntu).") from None


def compose_overview(directory: Path) -> None:
    names = ("desktop.png", "mobile-list.png", "mobile-chat.png")
    gap = 40
    with ExitStack() as stack:
        panels = [stack.enter_context(Image.open(directory / name)) for name in names]
        height = panels[0].height
        if any(panel.height != height for panel in panels):
            raise ValueError("All screenshots must have the same height.")

        width = sum(panel.width for panel in panels) + gap * (len(panels) - 1)
        overview = Image.new("RGBA", (width, height))
        x = 0
        for panel in panels:
            overview.paste(panel, (x, 0))
            x += panel.width + gap

    size = (round(width * 2 / 3), round(height * 2 / 3))
    reduced = overview.resize(size, Image.Resampling.LANCZOS)
    reduced.save(directory / "overview.png", optimize=True)


def main() -> None:
    app = Path(__file__).resolve().parents[1] / "app"
    subprocess.run(
        ["flutter", "test", "--no-pub", "tool/previews/screenshots_test.dart"],
        cwd=app,
        check=True,
    )
    compose_overview(app / "assets" / "screenshots")
    print("Screenshots saved in app/assets/screenshots/")


if __name__ == "__main__":
    main()
