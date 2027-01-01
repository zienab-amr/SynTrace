import unittest

import technical


class PairTimingTests(unittest.TestCase):
    def test_all_42_turns_even_when_second_speaker_finishes_first(self):
        intervals = {}
        for i in range(0, 42, 2):
            start = i * 20_000
            intervals[i + 1] = (start + 12_500, start + 16_000)
            intervals[i] = (start, start + 17_000)
        self.assertEqual(technical.paired_overlaps_ms(intervals, 42), [3500] * 21)

    def test_touching_and_separated_turns_do_not_overlap(self):
        intervals = {0: (0, 4), 1: (4, 6), 2: (5, 8), 3: (9, 10)}
        self.assertEqual(technical.paired_overlaps_ms(intervals, 4), [0, 0])

    def test_missing_turns_are_not_reported_as_zero_overlap(self):
        for count, ids in [(42, range(41)), (3, range(3)), (4, (0, 1, 3, 4))]:
            with self.subTest(count=count), self.assertRaises(ValueError):
                technical.paired_overlaps_ms(dict.fromkeys(ids, (0, 1)), count)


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
