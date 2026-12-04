"""Build a player ZIP or public source ZIP from an explicit file list."""

from __future__ import annotations

import argparse
from pathlib import Path
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
PLAYER_FILES = (
    "Play Vegas Dream.cmd",
    "README.md",
    "docs/how-we-made-vegas-dream-speak.html",
    "setup.ps1",
    "tools/install-runtime.ps1",
    "play.py",
    "reader.lua",
    "reader/menus.lua",
    "reader/roulette.lua",
    "reader/blackjack.lua",
    "reader/slots.lua",
    "reader/keno.lua",
    "reader/endings.lua",
    "reader/story_scenes.lua",
    "reader/story_games.lua",
)
SOURCE_FILES = PLAYER_FILES + (
    ".gitignore",
    "AGENTS.md",
    "requirements.txt",
    "tests/test_launcher.py",
    "tools/package_playtest.py",
)


def build_archive(output: Path, files: tuple[str, ...]) -> None:
    missing = [name for name in files if not (ROOT / name).is_file()]
    if missing:
        raise FileNotFoundError(f"Missing project files: {', '.join(missing)}")

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, suffix=".zip.tmp", delete=False) as temp:
        temporary_output = Path(temp.name)
    try:
        with zipfile.ZipFile(temporary_output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for name in files:
                archive.write(ROOT / name, arcname=name)
        temporary_output.replace(output)
    finally:
        temporary_output.unlink(missing_ok=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", action="store_true", help="Include the launcher tests and build files for a public source checkout.")
    args = parser.parse_args()
    files = SOURCE_FILES if args.source else PLAYER_FILES
    filename = "vegas-dreams-source.zip" if args.source else "vegas-dreams-playtest.zip"
    output = ROOT / ".playtest" / filename
    build_archive(output, files)
    print(f"Created {output} ({len(files)} files)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
