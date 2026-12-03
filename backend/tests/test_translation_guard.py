import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from translation_guard import (  # noqa: E402
    UNTRANSLATABLE_MARKER,
    model_could_not_translate,
    obviously_unreadable,
)


class TranslationGuardTests(unittest.TestCase):
    def test_rejects_only_obvious_junk_without_a_model_call(self):
        for value in ("!!!", "12345", "--- / ???", "aaaaaaaa", "Z Z Z Z Z Z"):
            with self.subTest(value=value):
                self.assertTrue(obviously_unreadable(value))

    def test_keeps_short_signs_names_and_imperfect_text(self):
        for value in (
            "STOP", "Room 101", "AYAW PAGLABAY UG BASURA", "Dr. X",
            "Palihug hugasi ang inyong kamot", "A", "QWERTY",
        ):
            with self.subTest(value=value):
                self.assertFalse(obviously_unreadable(value))

    def test_model_rejection_marker_is_exact(self):
        self.assertTrue(model_could_not_translate(f"  {UNTRANSLATABLE_MARKER}\n"))
        self.assertFalse(model_could_not_translate("Do not litter."))
        self.assertFalse(model_could_not_translate("Translation: " + UNTRANSLATABLE_MARKER))


if __name__ == "__main__":
    unittest.main()
