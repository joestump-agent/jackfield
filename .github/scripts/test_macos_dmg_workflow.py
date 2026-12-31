import os
import plistlib
import re
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

WORKFLOW = Path(__file__).parents[1] / "workflows" / "macos-dmg.yml"
APP = "wtf_stump_jackfield"
WIDGETS = "wtf_stump_jackfield_macos_widgets"


class MacOSDMGWorkflowTests(unittest.TestCase):
    """Runs the workflow's own signing script, which otherwise first runs during a release."""

    def setUp(self):
        script = re.search(r"<< 'PYEOF'\n(.*?)\n *PYEOF\n", WORKFLOW.read_text(), re.DOTALL)
        self.assertIsNotNone(script, "the signing script was not found in macos-dmg.yml")
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.output = Path(directory.name)
        environment = {
            **os.environ,
            "RUNNER_TEMP": directory.name,
            "APPLE_TEAM_ID": "TEAM",
            "MACOS_APP_PROFILE_NAME": "App Profile",
            "MACOS_WIDGETS_PROFILE_NAME": "Widgets Profile",
        }
        result = subprocess.run(
            [sys.executable, "-"],
            input=textwrap.dedent(script[1]),
            env=environment,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_signing_config_covers_the_app_and_its_widgets(self):
        lines = (self.output / "Signing.xcconfig").read_text().splitlines()
        settings = dict(line.split(" = ", 1) for line in lines if line)
        by_bundle_id = "$(PRODUCT_BUNDLE_IDENTIFIER:identifier)"

        self.assertEqual(settings["PROVISIONING_PROFILE_SPECIFIER"], f"$(PROFILE_SPECIFIER_{by_bundle_id})")
        self.assertEqual(settings[f"PROFILE_SPECIFIER_{APP}"], "App Profile")
        self.assertEqual(settings[f"PROFILE_SPECIFIER_{WIDGETS}"], "Widgets Profile")
        self.assertEqual(settings["ENABLE_APP_SANDBOX"], f"$(APP_SANDBOX_{by_bundle_id})")
        self.assertEqual(settings[f"APP_SANDBOX_{APP}"], "NO")
        self.assertEqual(settings[f"APP_SANDBOX_{WIDGETS}"], "YES")

    def test_export_options_name_both_profiles(self):
        options = plistlib.loads((self.output / "ExportOptions.plist").read_bytes())

        self.assertEqual(options["method"], "developer-id")
        self.assertEqual(
            options["provisioningProfiles"],
            {"wtf.stump.jackfield": "App Profile", "wtf.stump.jackfield.macos-widgets": "Widgets Profile"},
        )


if __name__ == "__main__":
    unittest.main()
