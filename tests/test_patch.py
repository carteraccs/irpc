import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
PATCH = ROOT / "scripts/patch-discord-sdk.py"
FIXTURE = ROOT / "tests/fixtures/DiscordSocialKit.swift"

class SDKPatchTests(unittest.TestCase):
    def run_patch(self, path):
        return subprocess.run(["python3", str(PATCH), str(path)], capture_output=True, text=True)

    def test_pinned_source_is_patched_deterministically(self):
        with tempfile.TemporaryDirectory() as directory:
            one = pathlib.Path(directory) / "one.swift"
            two = pathlib.Path(directory) / "two.swift"
            for path in (one, two):
                path.write_bytes(FIXTURE.read_bytes())
                result = self.run_patch(path)
                self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(one.read_bytes(), two.read_bytes())
            before = one.read_bytes()
            self.assertEqual(self.run_patch(one).returncode, 0)
            self.assertEqual(one.read_bytes(), before)
            source = one.read_text()
            for required in ("Discord_ActivityTypes_Listening", "Discord_ClientResult_RetryAfter", "Discord_ClientResult_Successful", "presenceGeneration", "!inFlight", "IRPCPresencePolicy.shouldSend", "contextPtr.deinitialize(count: 1)"):
                self.assertIn(required, source)
            self.assertNotIn("Discord_ActivityTypes_Playing)", source)

    def test_unknown_source_fails_without_modifying_it(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "source.swift"
            path.write_text("unexpected SDK version")
            result = self.run_patch(path)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(path.read_text(), "unexpected SDK version")

if __name__ == "__main__":
    unittest.main()
