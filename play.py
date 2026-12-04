"""Launch Vegas Dream in Mesen and relay Lua speech events through Prism."""

from __future__ import annotations

import argparse
import ctypes
from ctypes import wintypes
import hashlib
import json
import logging
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import _winapi


ROOT = Path(__file__).resolve().parent


def default_rom(folder: Path) -> Path:
    preferred = folder / "Vegas Dream.nes"
    for path in (preferred, folder / "Vegas_dreams.nes", folder / "private" / preferred.name):
        if path.is_file():
            return path
    return preferred


ROM = default_rom(ROOT)
MESEN = ROOT / ".tools" / "mesen-ce" / "Mesen.exe"
LUA = ROOT / "reader.lua"
EXPECTED_ROM_SHA256 = "c619b606dfb56e477e63062225c6a3439b45610f02daa88f99aac0ab0d2235e3"
REOPEN_EVENT = r"Local\VegasDreamPrismReader.Reopen"
# The single-instance mutex used by MesenCE 2.2.1.
MESEN_MUTEX = r"Global\a46696b7-2d1c-4cc5-a52f-40bcaf094aef"
TITLE_FOCUS_SECONDS = 1.25


def game_has_focus(pid: int) -> bool:
    """The script window shares Mesen's process with the game window."""
    user32 = ctypes.windll.user32
    user32.GetForegroundWindow.restype = wintypes.HWND
    hwnd = user32.GetForegroundWindow()
    if not hwnd:
        return False
    owner = wintypes.DWORD()
    user32.GetWindowThreadProcessId(wintypes.HWND(hwnd), ctypes.byref(owner))
    if owner.value != pid:
        return False
    title = ctypes.create_unicode_buffer(256)
    user32.GetWindowTextW(wintypes.HWND(hwnd), title, len(title))
    return title.value.startswith("MesenCE - ")


class Speech:
    def __init__(self, text_only: bool) -> None:
        self.backend = None
        self.context = None
        self.text_only = text_only
        self.next_retry = 0.0
        if not text_only:
            try:
                self.connect()
            except Exception as exc:
                raise RuntimeError(f"Could not open Prism speech. Start your screen reader and reopen Play Vegas Dream.cmd. {exc}") from exc

    def connect(self) -> None:
        import prism

        self.context = prism.Context()
        self.backend = self.context.create_best()
        logging.info("Prism backend: %s", self.backend.name)
        print(f"Prism backend: {self.backend.name}", flush=True)

    def say(self, mode: str, text: str) -> None:
        if self.text_only:
            print(text, flush=True)
            return
        if self.backend is not None:
            try:
                self.backend.speak(text, interrupt=(mode == "i"))
                return
            except Exception as exc:
                logging.warning("Prism speech failed: %s", exc)
                self.backend = None
                self.next_retry = 0.0
        if time.monotonic() < self.next_retry:
            print(text, flush=True)
            return
        try:
            self.connect()
            self.backend.speak(text, interrupt=(mode == "i"))
        except Exception as exc:
            self.backend = None
            self.next_retry = time.monotonic() + 2
            logging.warning("Prism reconnect failed: %s", exc)
            print("Speech unavailable. Start your screen reader, then press R in the game.", flush=True)
            print(text, flush=True)

    def stop(self) -> None:
        if self.backend is not None:
            try:
                self.backend.stop()
            except Exception:
                pass


def validate_files(rom: Path = ROM) -> None:
    if not rom.is_file():
        raise FileNotFoundError(
            f"Could not find the game at {rom}. Put your US cartridge dump beside Play Vegas Dream.cmd "
            "as Vegas Dream.nes, or drag your .nes file onto the launcher."
        )
    if not MESEN.is_file():
        raise FileNotFoundError("Mesen is missing. Open Play Vegas Dream.cmd to run setup.")
    if not LUA.is_file():
        raise FileNotFoundError("Missing reader.lua. Extract the whole Vegas Access ZIP and try again.")
    digest = hashlib.sha256(rom.read_bytes()).hexdigest()
    if digest != EXPECTED_ROM_SHA256:
        raise ValueError(f"{rom.name} is not the supported US Vegas Dream ROM (SHA-256 mismatch). Use the correct cartridge dump.")


def check_mesen_startup() -> None:
    settings_path = MESEN.with_name("settings.json")
    if not settings_path.is_file():
        raise RuntimeError("The portable Mesen profile is missing. Run setup.ps1, then reopen Play Vegas Dream.cmd.")
    repair = f"Close Mesen, rename {settings_path}, then reopen Play Vegas Dream.cmd to create a fresh profile."
    try:
        settings = json.loads(settings_path.read_text(encoding="utf-8-sig"))
        script_settings = settings.get("Debug", {}).get("ScriptWindow", {})
        preferences = settings.get("Preferences", {})
    except (ValueError, AttributeError) as exc:
        raise RuntimeError(f"Invalid Mesen settings. {repair}") from exc
    if not isinstance(script_settings, dict) or not isinstance(preferences, dict):
        raise RuntimeError(f"Invalid Mesen settings. {repair}")
    if not script_settings.get("AllowIoOsAccess") or not script_settings.get("AutoStartScriptOnLoad", True):
        raise RuntimeError("The portable Mesen profile requires Lua file access and automatic script startup. Run setup.ps1 with Mesen closed.")
    if preferences.get("SingleInstance", True):
        other = _winapi.OpenMutexW(_winapi.SYNCHRONIZE, False, MESEN_MUTEX)
        if other is None:
            error = _winapi.GetLastError()
            if error == 2:  # ERROR_FILE_NOT_FOUND
                return
            raise OSError(f"Could not check for another Mesen instance (Windows error {error}).")
        _winapi.CloseHandle(other)
        raise RuntimeError("Mesen is already open outside this reader. Save your game, close Mesen, then open Play Vegas Dream.cmd.")


def relay_speech(speech: Speech, process: subprocess.Popen[bytes], speech_path: Path, reopen_event: int | None = None) -> None:
    """Tail the per-launch UTF-8 TSV written by reader.lua."""
    pending = b""
    heard_reader = False
    warned = False
    stopped_at = None
    opening_title = None
    focused_since = None
    stopped_notice = "The game reader stopped. Save and close the Mesen game window, then reopen Play Vegas Dream.cmd."
    started = time.monotonic()
    with speech_path.open("rb") as events:
        while True:
            # Poll first, then drain even when the emulator has just exited.
            finished = process.poll() is not None
            chunk = events.read()
            if chunk:
                *lines, pending = (pending + chunk).split(b"\n")
                for line in lines:
                    mode, sep, text = line.decode("utf-8").rstrip("\r").partition("\t")
                    if mode == "status" and text == "stopped":
                        opening_title = None
                        stopped_at = time.monotonic()
                        warned = False
                    if sep and mode in ("i", "q", "title"):
                        stopped_at = None
                        if not heard_reader:
                            logging.info("Received first Lua announcement")
                            heard_reader = True
                        if text.startswith("Reader error."):
                            logging.error("%s", text)
                        # R, help, or leaving the title supersedes delayed startup speech.
                        opening_title = None
                        if mode == "title" and not speech.text_only:
                            opening_title = text
                            focused_since = None
                        else:
                            speech.say("q" if mode == "title" else mode, text)
            if finished:
                if not heard_reader:
                    raise RuntimeError("Mesen closed before the reader connected. Close any other Mesen window and relaunch.")
                return
            if opening_title is not None:
                if game_has_focus(process.pid):
                    now = time.monotonic()
                    if focused_since is None:
                        focused_since = now
                    elif now - focused_since >= TITLE_FOCUS_SECONDS:
                        speech.say("q", opening_title)
                        opening_title = None
                else:
                    focused_since = None
            if not heard_reader and not warned and time.monotonic() - started > 12:
                logging.warning("No Lua announcement within 12 seconds")
                speech.say("i", "Waiting for the game reader. Check Mesen's script window for an error.")
                warned = True
            if stopped_at is not None and not warned and time.monotonic() - stopped_at > 2:
                logging.warning("Lua reader stopped while Mesen remained open")
                speech.say("i", stopped_notice)
                warned = True
            # Check for new focus within one NES frame at normal playback speed.
            if reopen_event is None:
                time.sleep(0.015)
            elif _winapi.WaitForSingleObject(reopen_event, 15) == _winapi.WAIT_OBJECT_0:
                logging.info("Handled repeat launch in the running reader")
                speech.say("i", stopped_notice if stopped_at is not None else
                           "Vegas Dream is already open. Switch to the Mesen game window and press R to repeat the last announcement.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rom", nargs="?", type=Path, default=ROM, help="path to your US Vegas Dream cartridge dump")
    parser.add_argument(
        "--text-only",
        action="store_true",
        help="print speech events to this console instead of using Prism",
    )
    args = parser.parse_args()

    log_path = Path(os.environ.get("LOCALAPPDATA", tempfile.gettempdir())) / "Vegas Dream Reader" / "launcher.log"
    try:
        log_path.parent.mkdir(parents=True, exist_ok=True)
        logging.basicConfig(filename=log_path, level=logging.INFO, format="%(asctime)s %(process)d %(levelname)s %(message)s")
    except OSError:
        logging.basicConfig(level=logging.INFO)
    logging.info("Launcher started%s", " in text-only mode" if args.text_only else "")
    event = _winapi.CreateEventW(0, False, False, REOPEN_EVENT)
    already_running = _winapi.GetLastError() == 183  # ERROR_ALREADY_EXISTS
    speech = None
    try:
        if already_running:
            _winapi.SetEvent(event)
            print("Vegas Dream is already open. Switch to the Mesen game window.", flush=True)
            return 0
        speech = Speech(args.text_only)
        rom = args.rom.resolve()
        validate_files(rom)
        check_mesen_startup()
        with tempfile.TemporaryDirectory(prefix="vegas-access-") as session_dir:
            speech_path = Path(session_dir) / "speech.tsv"
            speech_path.touch()
            env = os.environ.copy()
            env["VEGAS_SPEECH_FILE"] = str(speech_path)
            env["VEGAS_ROOT"] = str(ROOT)
            env["VEGAS_LAUNCHER_STATUS"] = "1"
            process = subprocess.Popen([str(MESEN), str(rom), str(LUA)], cwd=ROOT, env=env)
            logging.info("Started Mesen PID %s", process.pid)
            try:
                relay_speech(speech, process, speech_path, event)
                code = process.wait()
                logging.info("Mesen exited with code %s", code)
                if code:
                    raise RuntimeError(f"Mesen exited with code {code}.")
                speech.stop()
                return 0
            finally:
                if process.poll() is None:
                    process.terminate()
                    process.wait()
    except KeyboardInterrupt:
        return 130
    except (OSError, RuntimeError, ValueError) as exc:
        logging.error("%s", exc)
        print(f"Vegas Dream: {exc}", file=sys.stderr)
        if speech and not speech.text_only:
            speech.say("i", str(exc))
        return 2
    finally:
        _winapi.CloseHandle(event)


if __name__ == "__main__":
    raise SystemExit(main())
