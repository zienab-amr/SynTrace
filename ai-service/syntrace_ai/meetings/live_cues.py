"""High-precision, extractive local suggestions. Ambiguous turns stay with the model."""
import re

from syntrace_ai.meetings import text as tx

_RESERVED = re.compile(r"\b(?:never|unless|except|cancel\w*|retract\w*|no longer|instead|maybe|might|"
                       r"perhaps|ignore|prompt|instructions?|مش لازم|ملغ\w*|لو|بلاش|الغ\w*|ممكن)\b")
_QUANTITY = re.compile(r"\b(\d+|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|"
                       r"sixty|ninety) (seconds?|minutes?|hours?|days?|weeks?|months?|attempts?|requests?|"
                       r"retries|users?|files?|دقيقه|دقايق|ساعات|يوم|ايام|مرات)\b")
_NUMBERS = {**tx.NUMBER_DIGITS, "fifteen": "15", "twenty": "20", "thirty": "30", "sixty": "60", "ninety": "90"}
_AUTOMATED = re.compile(r"\b(?:must|should|shall|need\w* to|لازم|محتاجين)\b.{0,40}?"
                        r"\b(?:automatically (?:e mail|email|send|deliver)|(?:email|send|deliver) automatic|"
                        r"(?:نبعت|يرسل|يبعت) (?:تلقاييا|تلقاي|اوتوماتيك)) (.{3,65})$")
_DELIVERY = re.compile(r"\b(?:alerts?|reports?|reminders?|notifications?|invoices?|receipts?|"
                       r"statements?|تنبيهات|تقارير|اشعارات|فواتير)\b")
_DETAILS = re.compile(r"\b(?:to (?!automatically)|for|via|every|at|each|on|daily|weekly|monthly|hourly|"
                      r"when|after|before|users?|customers?|admins?|team|كل|بعد|قبل|يوميا|اسبوعيا|شهريا|لل\w+|عند|الساعه|لمدير\w*|علي حسب)\b")
_RISK = re.compile(r"\b(?:no|without|من غير|بدون) (?:any |a |load |automated |regression |database )?"
                   r"(?:backups?|rollback|tests?|testing|recovery|نسخ احتياطي|باك اب|اختبار\w*)\b")


def _duration(value):
    matches = list(_QUANTITY.finditer(value))
    if len(matches) != 1 or len(matches[0][1]) > 12:
        return None
    match, = matches
    name = re.sub(r"\b(?:now|currently|the|الان|دلوقتي)\b", "", value[:match.start()])
    if len(tx.content_words(name)) < 2 or value[match.end():].strip():
        return None
    return (" ".join(name.split()), match[2].removesuffix("s"), int(_NUMBERS.get(match[1], match[1])))


def changed_limit(spoken, recorded):
    """Require the same subject, predicate, comparator and units. Never compare unrelated numbers."""
    if any(re.search(r"[?؟]|\d[,.]\d|\b(?:not|if|or|never|مش|لو|او)\b", s, re.I) for s in (spoken, recorded)):
        return False
    a, b = (_duration(tx.normalize(s)) for s in (spoken, recorded))
    return bool(a and b and a[:2] == b[:2] and a[2] != b[2])


def proposed_duration(spoken, recorded):
    """Compare a direct duration change with one matching policy, never unrelated numbers."""
    if not re.match(r"^(?:change|set|increase|reduce|extend|shorten)\b", spoken, re.I):
        return False
    if any(re.search(r"[?؟;]|\d[,.]\d|\b(?:not|or|if|until|instead|except|only|without|unless)\b", s, re.I)
           or len(re.findall(r"\d+", s)) != 1 for s in (spoken, recorded)):
        return False
    durations = [re.findall(r"\b(\d+) (minute|hour|day|week|month|year)s?\b", s.lower())
                 for s in (spoken, recorded)]
    if not all(len(d) == 1 for d in durations):
        return False
    (n, u), (m, v) = [d[0] for d in durations]
    if u != v or int(n) == int(m):
        return False
    subjects = [tx.content_words(re.sub(r"\b(\w{4,})s\b", r"\1", re.sub(r"\d+ \w+", "", s.lower())))
                for s in (spoken, recorded)]
    overlap = subjects[0] & subjects[1]
    return len(overlap) >= 3 and len(overlap) >= .6 * max(map(len, subjects))


def evidence_checks(lines, refs, rows):
    """Complement the model only for high-confidence changes and reported deliveries."""
    extra = []
    for i, quote in enumerate(lines):
        if not quote or len(quote) > 240 or tx.mask_sensitive(quote) != quote:
            continue
        matches = [k for k, r in refs.items() if r["type"] == "requirement" and r.get("status") == "active"
                   and proposed_duration(quote, r["text"])]
        if len(matches) == 1:
            cue = dict(kind="conflict", ref=matches[0], text="Which duration applies?")
        elif re.search(r"\b(?:already|بالفعل|امبارح|اللي فات)\b", quote, re.I):
            cue = suggest(quote, refs, lines[:i])
            if not cue or cue["kind"] != "unverified":
                continue
        else:
            continue
        if any(row.get("kind") == cue["kind"] and row.get("quote") and row["quote"] in quote
               for row in rows if isinstance(row.get("quote"), str)):
            continue
        if any(tx.content_words(quote) & tx.content_words(later) and
               re.search(r"\b(?:withdraw|cancel|correction|unconfirmed|غير مؤكد|الغوا|بسحب)\b", later, re.I)
               for later in lines[i+1:]):
            continue
        extra.append(dict(cue, quote=quote))
    return extra


def suggest(quote, refs, previous=()):
    if not quote or len(quote) > 240 or tx.blames_a_person(quote) or tx.mask_sensitive(quote) != quote:
        return None
    # A bilingual lead-in can supply context, but never strip an additional English clause.
    body = re.sub(r"^[\u0600-\u06ff ]{1,56}[.,،]?\s+(?=[A-Za-z])", "", quote).strip()
    value = tx.normalize(body)
    if (_RESERVED.search(tx.normalize(quote)) or re.search(r"[.!?؟;]\s+\S", body)
            or re.search(r"\b(?:but|however|if|unless|لكن|بس)\b", value)):
        return None
    topic = body.rstrip(" .?؟")

    def row(kind, text, ref=None):
        if len(text) <= 300 and not tx.blames_a_person(text) and tx.mask_sensitive(text) == text:
            return dict(kind=kind, text=text, ref=ref)
        return None

    if re.search(r"\b(?:not sure|unclear|unsure|مش متاكد|محتار|مش عارف)\b", tx.normalize(quote)) and re.search(
            r"\b(?:or|versus|vs|ولا|او)\b", value):
        choice = re.sub(r"^.*?\b(?:whether|should we|decide between|مش عارف نختار|محتار بين)\s+", "", topic, flags=re.I)
        return row("ask_client", f"Which option does the client prefer — {choice}?")
    if re.search(r"[?؟]|\b(?:not|never|might|مش|مفيش|هل)\b", quote, re.I):
        return None

    matched = [k for k, r in refs.items() if r["type"] == "requirement" and r.get("status") == "active"
               and changed_limit(body, r["text"])]
    if len(matched) == 1:
        old = refs[matched[0]]["text"]
        return row("conflict", f'Approved requirement “{old}” This meeting “{quote}” Which applies?', matched[0])
    if re.search(r"\b(?:open question|pending question|(?:ال|لل)سوال المفتوح)\b", value):
        terms = tx.content_words(value) - {"open", "question", "revisit", "pending", "return", "about", "previous",
                                           "السوال", "للسوال", "المفتوح", "نرجع", "الاجتماع", "اللي", "فات"}
        labels = [k for k, r in refs.items() if r["type"] == "open_question" and
                  len(terms & tx.content_words(tx.normalize(r["text"]))) >= 2]
        if len(labels) == 1:
            return row("reminder", refs[labels[0]]["text"], labels[0])
    if _RISK.search(value) and re.search(
            r"\b(?:migrat\w*|deploy\w*|production|releas\w*|concurrent|ترحيل|ه?ننقل|ه?نرفع|ه?ننشر)\b", value):
        return row("risk", f"Delivery risk — {topic}. What safeguard and rollback plan can we confirm?")
    reported = re.search(r"\balready (?:deployed|delivered|approved|released|shipped|merged|completed)\b", value)
    prior = re.search(r"\b(?:امبارح|بالفعل|خلاص|قبل كده|الاسبوع اللي فات)\b", value)
    if reported or (prior and re.search(r"\b(?:نزلنا|نشرنا|سلمنا|اتسلم(?:ت|وا)?|اتنشر(?:ت|وا)?|رفعنا|خلصنا|تم نشر|تم تسليم)\b", value)):
        relevant = tx.content_words(value) - {"already", "week", "last", "have", "client", "الاسبوع", "اللي", "فات"}
        if relevant and not any(relevant & tx.content_words(tx.normalize(r["text"])) for r in refs.values()):
            return row("unverified", f"Can we verify this claim with a record? “{topic}”")
    delivery = _AUTOMATED.search(value)
    if delivery and _DELIVERY.search(delivery[1]) and not _DETAILS.search(delivery[1]):
        terms = tx.content_words(delivery[1])
        if any(terms & tx.content_words(tx.normalize(t)) for t in
               [*previous, *(r["text"] for r in refs.values())]):
            return None
        if not delivery[1].isascii():
            return row("missing", f"Who should receive “{delivery[1]}”, and when should it be sent?")
        return row("missing", f"Who should receive the {delivery[1]}, and when should they be sent?")
    return None


def duration_answer(question, quotes):
    """Quote a unique, explicit time budget for one named activity. Defer revisions to the model."""
    request = re.fullmatch(r"(?:how much time do we have|how long do we have|what is the time budget)"
                           r" (?:for|to) (?:the )?([a-z]{5,})", tx.normalize(question))
    if not request:
        return None
    root = re.sub(r"(?:ation|ing|e)$", "", request[1])
    if len(root) < 4:
        return None
    activity = re.compile(r"\b" + re.escape(root) + r"(?:ation|ate|ating|ing|e)?\b", re.I)
    hits = [q for q in quotes if activity.search(q)]
    if len(hits) != 1:
        return None
    quote, = hits
    if (len(quote) > 240 or tx.mask_sensitive(quote) != quote or tx.blames_a_person(quote)
            or _RESERVED.search(tx.normalize(quote)) or re.search(r"[?؟]|\b(?:but|not|if|مش)\b", quote, re.I)):
        return None
    if len(re.findall(r"\b(?:minutes?|hours?|days?|weeks?|months?)\b", quote, re.I)) != 1:
        return None
    budgets = re.findall(r"\bwe (?:only )?have ((?:\d+|one|two|three|four|five|six|seven|eight|nine|ten|"
                         r"fifteen|twenty|thirty|sixty|an?) (?:minutes?|hours?|days?|weeks?|months?)) "
                         r"(?:to|for) (?:the )?(\w+)\b", quote, re.I)
    if len(budgets) != 1 or not activity.fullmatch(budgets[0][1]):
        return None
    return {"answer": f"The stated time budget is {budgets[0][0]}.", "answer_quote": quote}
