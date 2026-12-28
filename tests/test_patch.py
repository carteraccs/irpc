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
            self.assertIn("effectiveListening ? Discord_ActivityTypes_Listening : Discord_ActivityTypes_Playing", source)
            self.assertIn("Discord_ClientResult_Type", source)
            self.assertIn("Discord_ClientResult_ErrorCode", source)
            self.assertIn("Discord_Free(ptr)", source)
            self.assertIn("context.diagnosticID", source)
            self.assertIn("IRPCRedaction.sanitize", source)
            self.assertIn("Discord_ClientResult_Retryable", source)
            self.assertIn("!blockedAfterFailure", source)
            self.assertIn("blockedAfterFailure = true", source)
            self.assertIn("setArtistArtworkURL", source)
            self.assertIn("Discord_ActivityAssets_SetSmallImage", source)
            self.assertIn("Discord_Activity_AddButton", source)
            self.assertIn("IRPCPresencePolicy.timestampBounds", source)
            self.assertIn("presentationPaused", source)
            self.assertNotIn('makeDiscordString(from: "apple_music")', source)
            self.assertIn("IRPCPresencePolicy.imageRecovery", source)
            self.assertIn("rejectedSmallImages", source)
            self.assertIn("configuredFallbackImage", source)
            self.assertIn("IRPCPresencePolicy.imageCandidate", source)
            self.assertIn("IRPCPresencePolicy.tokenBelongs", source)
            self.assertIn("Discord_Client_Disconnect(client)", source)
            self.assertIn("DiscordManager.tokenUpdateCallback", source)
            self.assertIn("IRPCPresencePolicy.shouldFallbackListening", source)
            self.assertIn("reconnectNotBefore", source)
            self.assertIn("Discord_Client_SetStatusChangedCallback(client, nil, nil, nil)", source)
            self.assertIn(r"app:\(applicationId):\(UUID().uuidString)", source)
            self.assertIn("requiresReauthorization", source)
            self.assertIn("clearRejectedImages", source)
            self.assertIn("configuredInterval", source)
            self.assertIn("for ptr in context.buttonBuffers { ptr.deallocate() }", source)
            self.assertIn("IRPCPresencePolicy.estimatedPosition", source)
            self.assertIn("throttleWork", source)
            self.assertNotIn("Timer.scheduledTimer(withTimeInterval: presenceUpdateInterval", source)

    def test_old_patch_marker_fails_without_modifying_it(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "source.swift"
            path.write_text("// IRPC_PATCH_VERSION: old-version\ncontents\n")
            before = path.read_bytes()
            result = self.run_patch(path)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("different iRPC patch", result.stderr)
            self.assertEqual(path.read_bytes(), before)

    def test_unknown_source_fails_without_modifying_it(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "source.swift"
            path.write_text("unexpected SDK version")
            result = self.run_patch(path)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(path.read_text(), "unexpected SDK version")

if __name__ == "__main__":
    unittest.main()
