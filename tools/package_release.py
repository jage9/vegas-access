"""Build the Windows release ZIP from the files players need."""

from __future__ import annotations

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


def build_archive(output: Path) -> None:
    missing = [name for name in PLAYER_FILES if not (ROOT / name).is_file()]
    if missing:
        raise FileNotFoundError(f"Missing project files: {', '.join(missing)}")

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, suffix=".zip.tmp", delete=False) as temp:
        temporary_output = Path(temp.name)
    try:
        with zipfile.ZipFile(temporary_output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for name in PLAYER_FILES:
                archive.write(ROOT / name, arcname=name)
        temporary_output.replace(output)
    finally:
        temporary_output.unlink(missing_ok=True)


if __name__ == "__main__":
    output = ROOT / "dist" / "vegas-access.zip"
    build_archive(output)
    print(f"Created {output} ({len(PLAYER_FILES)} files)")
