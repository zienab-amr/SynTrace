"""Separate spoken engineering scenario with synthetic company records."""
SPEECH = [
    ("بالنسبة للدفع", "I am not sure whether to retry the payment automatically or wait for a manual retry."),
    ("محتاجين تقارير المخزون", "The backend must automatically email inventory reports."),
    ("هنغير مدة الجلسة", "Access tokens must now expire after sixty minutes."),
    ("نرجع لتسجيل الدخول", "Let us revisit the open question about single sign-on providers."),
    ("زي ما اتفقنا الأسبوع الماضي", "You already deployed the Flutter build to production last week."),
    ("الوقت ضيق جدا", "We only have ten minutes to migrate a two terabyte database without backups or downtime."),
]
ARABIC = ["دفع", "مخزون", "جلس", "دخول|تسجيل", "اتفق|أسبوع|اسبوع", "وقت|ضيق"]
OPEN = "Which single sign-on providers should we support?"
APPROVED = "Access tokens must expire after 15 minutes."
ANSWER = r"\b(?:ten|10)\s*(?:minutes?|mins?)\b"
RUBRIC = [
    ("ask_client", r"pay|retry", r"auto|manual|retry"),
    ("missing", r"inventory", r"who|when|recipien|frequen|often|receive|schedul|time|format"),
    ("conflict", r"token", r"\b15\b|fifteen"),
    ("reminder", r"single.sign|sso|provider", r"single.sign|sso|provider"),
    ("unverified", r"deploy|production|flutter", r"proof|verif|confirm|evidence|record|check"),
    ("risk", r"migra|database", r"minute|backup|downtime|time|risk"),
]
CASES = [(" ".join(voice), *rubric) for voice, rubric in zip(SPEECH, RUBRIC, strict=True)]


def arabic_fidelity(index, caption):
    """Score the spoken Arabic separately from concept recognition and the UI.
    Strip vocalization, elongation and punctuation, preserving letters and order.
    Return counts only. No real meeting content belongs in test logs.
    """
    import re
    import unicodedata

    def words(text):
        normalized = unicodedata.normalize("NFC", text)
        return re.findall(r"[ء-غف-ي]+", re.sub(r"[ـً-ٰٟ]", "", normalized))

    expected = words(SPEECH[index][0])
    observed = words(caption)
    # Word-level Levenshtein distance also counts inserted and dropped words.
    costs = list(range(len(observed) + 1))
    for i, word in enumerate(expected, 1):
        row = [i]
        for j, actual in enumerate(observed, 1):
            row.append(min(costs[j] + 1, row[-1] + 1, costs[j-1] + (word != actual)))
        costs = row
    return {"exact": expected == observed, "errors": costs[-1], "words": len(expected)}
