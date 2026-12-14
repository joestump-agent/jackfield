import unittest

from release_info import release_info

OLDER = "\n## [1.7.0-build-9] - 2026-12-12\n\n- Old\n"


class ReleaseInfoTests(unittest.TestCase):
    def test_dated_section_is_released(self):
        info = release_info("# Changelog\n\n## [1.8.0-build-10] - 2026-12-14\n\n### Added\n\n- New\n" + OLDER)
        self.assertEqual(info, ("1.8.0-build-10", True, "### Added\n\n- New"))

    def test_numbered_unreleased_section_is_not_released(self):
        info = release_info("## [1.8.0-build-10] - Unreleased\n\n- New\n" + OLDER)
        self.assertEqual(info, ("1.8.0-build-10", False, "- New"))

    def test_header_without_a_date_is_not_released(self):
        self.assertFalse(release_info("## [1.8.0]\n\n- New\n" + OLDER)[1])

    def test_pending_unreleased_work_is_not_released(self):
        self.assertEqual(release_info("## [Unreleased]\n\n- New\n" + OLDER), ("Unreleased", False, "- New"))

    def test_empty_unreleased_heading_is_skipped(self):
        self.assertEqual(release_info("## [Unreleased]\n" + OLDER), ("1.7.0-build-9", True, "- Old"))

    def test_changelog_without_a_version_fails(self):
        with self.assertRaises(ValueError):
            release_info("# Changelog\n")


if __name__ == "__main__":
    unittest.main()
