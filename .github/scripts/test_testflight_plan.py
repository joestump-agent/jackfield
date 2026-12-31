import subprocess
import tempfile
import unittest

from testflight_plan import last_release, plan, raw_signature

RELEASED = "## [1.10.0-build-156] - 2026-12-30\n\n- New\n\n## [1.10.0-build-155] - 2026-12-26\n\n- Old\n"
PENDING = "## [Unreleased]\n\n- Next\n\n" + RELEASED


def never(platform, version):
    raise AssertionError("App Store Connect should not be asked")


class TestFlightPlanTests(unittest.TestCase):
    def test_a_new_release_goes_to_both_platforms(self):
        self.assertEqual(plan(RELEASED, lambda *_: ["155"]), ("1.10.0", "156", ["ios", "macos"]))

    def test_only_the_platform_that_lacks_the_release_is_uploaded(self):
        uploaded = {"IOS": ["155", "156"], "MAC_OS": ["155"]}
        self.assertEqual(plan(RELEASED, lambda platform, _: uploaded[platform])[2], ["macos"])

    def test_a_manual_build_does_not_cover_the_dated_release(self):
        self.assertEqual(plan(RELEASED, lambda *_: ["156.6"])[2], ["ios", "macos"])

    def test_a_push_with_unreleased_work_uploads_nothing(self):
        self.assertEqual(plan(PENDING, never)[2], [])

    def test_a_changelog_without_a_dated_build_fails(self):
        with self.assertRaises(ValueError):
            last_release("## [1.10.0-build-156] - Unreleased\n\n## [1.9.0] - 2026-12-01\n")

    def test_signatures_are_converted_to_the_form_jwt_verifies(self):
        with tempfile.NamedTemporaryFile() as key:
            subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key.name], check=True)
            for _ in range(20):
                der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key.name], input=b"message",
                                     capture_output=True, check=True).stdout
                raw = raw_signature(der)
                self.assertEqual(len(raw), 64)
                r_length = der[3]
                self.assertEqual(int.from_bytes(raw[:32], "big"), int.from_bytes(der[4:4 + r_length], "big"))
                self.assertEqual(int.from_bytes(raw[32:], "big"), int.from_bytes(der[6 + r_length:], "big"))


if __name__ == "__main__":
    unittest.main()
