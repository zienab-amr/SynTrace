import unittest

import technical


class TechnicalCaptionTests(unittest.TestCase):
    def test_english_and_arabic_diacritics(self):
        for i, (intro, detail) in enumerate(technical.SPEECH):
            result = technical.arabic_fidelity(i, intro + "، " + detail)
            self.assertTrue(result["exact"])
            self.assertEqual(result["errors"], 0)
            self.assertGreater(result["words"], 0)
        self.assertTrue(technical.arabic_fidelity(5, "الوقت ضيق جدًا.")["exact"])

    def test_topic_can_survive_an_incorrect_verb(self):
        caption = "هنهي مدة الجلسة. Access tokens must now expire after 60 minutes."
        self.assertRegex(caption, technical.ARABIC[2])
        self.assertEqual(technical.arabic_fidelity(2, caption),
                         {"exact": False, "errors": 1, "words": 3})

    def test_missing_arabic_and_added_negation(self):
        lost = technical.arabic_fidelity(0, technical.SPEECH[0][1] + "ِ")
        self.assertEqual(lost, {"exact": False, "errors": 2, "words": 2})
        self.assertEqual(technical.arabic_fidelity(1, "مش محتاجين تقارير المخزون")["errors"], 1)
