"""(run: python3 tests/test_vs_source_name.py) A source's name (setup/virtual-schemas/engine/sources.py): the rule,
a letter or a digit first; the one helper that makes a typed name a valid one (fixed_name), which the terminal
form and the line-by-line connect take silently; and the refusal a name given with --name or to the draft gets
(name_refusal), which names the fix instead of making it."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "setup" / "virtual-schemas" / "engine"
sys.path.insert(0, str(ENGINE))

import sources  # noqa: E402


class FixedNameTest(unittest.TestCase):
    TABLE = [
        ("SALES", "sales"),
        ("Sales", "sales"),
        (" sales ", "sales"),
        ("my-db", "my_db"),
        ("my db", "my_db"),
        ("my.db", "my_db"),
        ("My-DB", "my_db"),
        ("a--b", "a_b"),
        ("a  b", "a_b"),
        ("_sales_", "sales"),
        ("ventes-été", "ventes_ete"),
        ("2024-sales", "2024_sales"),
        ("sales", "sales"),
        ("!!!", ""),
        ("数据", ""),
        ("", ""),
        ("   ", ""),
    ]

    def test_table(self):
        for typed, want in self.TABLE:
            with self.subTest(typed=typed):
                self.assertEqual(sources.fixed_name(typed), want)

    def test_cut_to_forty(self):
        typed = "abcdefghij" * 5 + "kl"  # 52 characters
        self.assertEqual(len(typed), 52)
        self.assertEqual(sources.fixed_name(typed), typed[:40])

    def test_cut_leaves_no_trailing_underscore(self):
        # The 40th character is a run turned into _: cut, then cut the _ again.
        typed = "a" * 39 + "-b"
        self.assertEqual(sources.fixed_name(typed), "a" * 39)

    def test_every_fixed_name_is_valid(self):
        for typed, want in self.TABLE:
            if want:
                with self.subTest(typed=typed):
                    self.assertRegex(want, sources.NAME)


class RuleTest(unittest.TestCase):
    def test_a_digit_first_is_valid(self):
        for name in ("2024_sales", "1", "0abc", "sales", "a", "a" * 40):
            with self.subTest(name=name):
                self.assertTrue(sources.NAME.match(name))

    def test_still_refused(self):
        for name in ("", "_sales", "Sales", "my-db", "a" * 41, "sales ", "été"):
            with self.subTest(name=name):
                self.assertFalse(sources.NAME.match(name))


class RefusalTest(unittest.TestCase):
    def test_valid_is_none(self):
        self.assertIsNone(sources.name_refusal("2024_sales"))
        self.assertIsNone(sources.name_refusal("sales"))

    def test_names_the_fix(self):
        self.assertEqual(sources.name_refusal("My-DB"), "My-DB is not a valid name. Use my_db.")
        self.assertEqual(sources.name_refusal("2024-sales"), "2024-sales is not a valid name. Use 2024_sales.")

    def test_nothing_usable(self):
        for name in ("!!!", "数据"):
            with self.subTest(name=name):
                self.assertEqual(sources.name_refusal(name), "Use at least one letter or digit, for example sales.")

    def test_no_semicolon(self):
        for name in ("My-DB", "!!!"):
            self.assertNotIn(";", sources.name_refusal(name))


if __name__ == "__main__":
    unittest.main()
