"""Windows regression checks for speech recovery and repeat launches."""

import _winapi
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch
from uuid import uuid4

import play


class LauncherTests(unittest.TestCase):
    def test_default_rom_supports_updates_and_a_private_copy(self):
        with TemporaryDirectory() as temp:
            folder = Path(temp)
            current = folder / "Vegas Dream.nes"
            old = folder / "Vegas_dreams.nes"
            private = folder / "private" / current.name
            self.assertEqual(play.default_rom(folder), current)
            private.parent.mkdir()
            for path in (private, old, current):
                path.touch()
                self.assertEqual(play.default_rom(folder), path)

    def test_first_launch_checks_rom_before_running_setup(self):
        with TemporaryDirectory(prefix="Vegas Access test ") as temp:
            folder = Path(temp)
            for name in ("Play Vegas Dream.cmd", "play.py", "reader.lua"):
                shutil.copy2(play.ROOT / name, folder)
            shutil.copytree(play.ROOT / "reader", folder / "reader")
            result = subprocess.run('cmd.exe /d /s /c ""Play Vegas Dream.cmd" --text-only"',
                                    cwd=folder, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 2)
            self.assertIn("Vegas Dream.nes", result.stdout)
            self.assertIn("drag", result.stdout)
            self.assertNotIn("Preparing Vegas Access", result.stdout)

    def test_invalid_profile_message_explains_how_to_keep_old_settings(self):
        with TemporaryDirectory() as temp, patch.object(play, "MESEN", Path(temp) / "Mesen.exe"):
            settings = Path(temp) / "settings.json"
            for contents in ("{invalid", '{"Debug":null}', '{"Preferences":[]}'):
                settings.write_text(contents)
                with self.assertRaisesRegex(RuntimeError, "rename"):
                    play.check_mesen_startup()
                self.assertEqual(settings.read_text(), contents)

    def test_focus_recognizes_the_ce_game_window(self):
        def set_owner(_hwnd, owner):
            owner._obj.value = 42

        def set_title(_hwnd, buffer, _size):
            buffer.value = title

        with patch.object(play.ctypes.windll, "user32") as user32:
            user32.GetForegroundWindow.return_value = 123
            user32.GetWindowThreadProcessId.side_effect = set_owner
            user32.GetWindowTextW.side_effect = set_title
            title = "MesenCE - Vegas Dream"
            self.assertTrue(play.game_has_focus(42))
            self.assertFalse(play.game_has_focus(99))
            title = "Script - reader.lua"
            self.assertFalse(play.game_has_focus(42))

    def test_opening_waits_for_continuous_game_focus(self):
        with TemporaryDirectory() as folder:
            events = Path(folder) / "speech.tsv"
            events.write_text("title\tVegas Dream\n", encoding="utf8")
            process, speech = Mock(), Mock(text_only=False)
            process.poll.side_effect = [None] * 6 + [0]
            with patch.object(play, "game_has_focus", side_effect=[True, False, True, True, True]) as focus, \
                    patch.object(play.time, "monotonic", side_effect=[0, 0.1, 1.4, 1.5, 2.7]), \
                    patch.object(play.time, "sleep"):
                play.relay_speech(speech, process, events)
            self.assertEqual(focus.call_count, 5)
            speech.say.assert_called_once_with("q", "Vegas Dream")

    def test_repeat_or_next_screen_supersedes_pending_title(self):
        with TemporaryDirectory() as folder:
            events = Path(folder) / "speech.tsv"
            events.write_text("title\tVegas Dream\ni\tGame select\n", encoding="utf8")
            process, speech = Mock(), Mock(text_only=False)
            process.poll.return_value = 0
            with patch.object(play, "game_has_focus") as focus:
                play.relay_speech(speech, process, events)
            focus.assert_not_called()
            speech.say.assert_called_once_with("i", "Game select")

    def test_repeat_launch_signals_the_active_relay(self):
        event_name = rf"Local\VegasDreamReaderTest-{uuid4()}"
        event = _winapi.CreateEventW(0, False, False, event_name)
        try:
            with TemporaryDirectory() as folder, patch.dict("os.environ", LOCALAPPDATA=folder), \
                    patch.object(play, "REOPEN_EVENT", event_name), patch("sys.argv", ["play.py"]), \
                    patch("logging.basicConfig"), patch.object(play.subprocess, "Popen") as emulator:
                self.assertEqual(play.main(), 0)
                emulator.assert_not_called()
                self.assertEqual(_winapi.WaitForSingleObject(event, 0), _winapi.WAIT_OBJECT_0)
        finally:
            _winapi.CloseHandle(event)

    def test_prism_reconnects_after_a_transient_failure(self):
        disconnected, restored = Mock(), Mock()
        disconnected.speak.side_effect = RuntimeError("screen reader closed")
        with patch("prism.Context") as context, patch.object(play.time, "monotonic", side_effect=[0, 0, 3]):
            context.return_value.create_best.side_effect = [disconnected, ValueError("unavailable"), restored]
            speech = play.Speech(False)
            speech.say("q", "Initial screen")
            speech.say("i", "Repeated screen")
        restored.speak.assert_called_once_with("Repeated screen", interrupt=True)

    def test_script_stop_warns_only_if_the_game_remains_open(self):
        with TemporaryDirectory() as folder:
            events = Path(folder) / "speech.tsv"
            events.write_text("q\tReady\nstatus\tstopped\n", encoding="utf8")
            process, speech = Mock(), Mock()
            process.poll.side_effect = [None, None, 0]
            with patch.object(play.time, "monotonic", side_effect=[0, 0, 0, 3]), patch.object(play.time, "sleep"):
                play.relay_speech(speech, process, events)
            self.assertEqual(speech.say.call_count, 2)
            self.assertIn("game reader stopped", speech.say.call_args.args[1])
            process.poll.side_effect = [0]
            speech.reset_mock()
            play.relay_speech(speech, process, events)
            speech.say.assert_called_once_with("q", "Ready")
