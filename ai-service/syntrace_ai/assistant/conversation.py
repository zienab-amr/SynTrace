"""
conversation.py
Short memory of each user's last questions, so a follow-up such as "and its subtasks?" is
answered about the ticket the user just asked about.

Before the normal pipeline runs, a follow-up is rewritten into a question that stands on its own
("What are the subtasks of SYNTECH-1?"). The rest of the service is unchanged, and a question that
already stands on its own is passed through as it is.

The memory is kept in this process only, per company, user and chat, for CONVERSATION_SECONDS.
It is lost on restart, which is fine for a chat. Question text is never logged.
"""
import logging
import os
import re
import threading
import time
from collections import deque

from syntrace_ai.assistant import answer_generator as ag

log = logging.getLogger(__name__)

MAX_TURNS = int(os.getenv("CONVERSATION_TURNS", "3"))
# SYNT-912: CHAT_MEMORY=smart keeps the whole chat (KEPT_TURNS): the recent turns in full, older turns
# that the question is about found by meaning, one digest line for each other old turn. Off by default
# the default since the lab comparison (smart 3/3, recent 1/3); CHAT_MEMORY=recent goes back.
KEPT_TURNS = int(os.getenv("CONVERSATION_KEPT_TURNS", "30"))
FULL_ANSWER_CHARS = 1500
RELATED_TURNS = 2
RELATED_MIN = float(os.getenv("CHAT_MEMORY_RELATED_MIN", "0.5"))
DIGEST_CHARS = 1500


def smart():
    return os.getenv("CHAT_MEMORY", "smart").lower() == "smart"   # chosen in the lab: 3/3 against 1/3


def _kept():
    return KEPT_TURNS if smart() else MAX_TURNS


def _answer_chars():
    return FULL_ANSWER_CHARS if smart() else ANSWER_CHARS
TTL_SECONDS = int(os.getenv("CONVERSATION_SECONDS", "1800"))
MAX_USERS = 2000
ANSWER_CHARS = 400
MAX_REWRITE_CHARS = 600

_lock = threading.Lock()
_memory = {}   # (company, user, chat) -> deque of (time, question, answer, keys)

REWRITE = """You turn a follow-up question from a chat about Jira tickets into one that stands on its own.
Earlier in this chat (oldest first):
{history}

Follow-up question: {question}

Rules:
- If the follow-up already stands on its own, return it unchanged.
- Otherwise replace words such as "it", "its", "this ticket", "them", "the same", "بتاعتها", "دي", "ده",
  "هو", "هي" with the ticket keys, people or sprints they refer to in the earlier questions and answers.
- When the user quoted parts of earlier answers ("QUOTED" below), words such as "this", "these", "ده",
  "دي", "the second one" refer to the quoted text first.
- Keep the language and wording of the follow-up. Copy ticket keys and names exactly.
- If the follow-up is a short reply (yes, ok, تمام, a choice) to a question the assistant asked at the end
  of its last answer, return the request the user agreed to or chose, as one question. Keep the project,
  sprint or ticket of the earlier question it follows ("summarize APIKIT", then "the open tickets of Ethan
  Kim only?", "yes" -> "Show the open tickets of Ethan Kim in APIKIT").
- Do not answer the question and do not add anything it does not ask.
Return only the rewritten question."""


def _key(company, user, chat):
    from syntrace_ai import lifecycle
    return (company, user, chat or "", lifecycle.current_revision())


def recent(company, user, chat=None):
    now = time.monotonic()
    with _lock:
        turns = _memory.get(_key(company, user, chat))
        if not turns:
            return []
        return [t for t in turns if now - t[0] < TTL_SECONDS]


def remember(company, user, chat, question, answer, links):
    keys = [link["key"] if isinstance(link, dict) else getattr(link, "key", None) for link in links or []]
    keys = [k for k in keys if k][:5]
    with _lock:
        if len(_memory) >= MAX_USERS and _key(company, user, chat) not in _memory:
            _memory.pop(next(iter(_memory)))
        turns = _memory.get(_key(company, user, chat))
        if turns is None or turns.maxlen != _kept():
            turns = _memory[_key(company, user, chat)] = deque(turns or (), maxlen=_kept())
        turns.append((time.monotonic(), question, (answer or "")[:_answer_chars()], keys))


MERGE = """A user sent several messages one after another before getting an answer. Turn them into one
question that stands on its own.
{history}Messages, in the order sent:
{messages}

Rules:
- A later message that corrects an earlier one wins, for example "I meant SYNDATA-1" replaces the
  ticket asked about.
- A later message that asks something more is added, for example "and who is assigned?" after a
  question about SYNTECH-1 becomes "What is the status of SYNTECH-1 and who is assigned to it?".
- Replace words such as "it", "its", "بتاعتها", "دي" with what they refer to.
- Keep the language of the messages. Copy ticket keys and names exactly.
- Do not answer and do not add anything the messages do not ask.
Return only the question."""


def merge(messages, turns, complete=None):
    """Messages sent before an answer came back, as one question. Without the model, they are
    joined, which the planner can still split into parts."""
    messages = [m.strip() for m in messages if m and m.strip()]
    from .meeting_only import sources
    if len(messages) > 1 and any(sources(m) for m in messages):
        return " ".join(messages)
    if len(messages) <= 1:
        return standalone(messages[0] if messages else "", turns, complete)
    history = "".join(f"Earlier in this chat (oldest first):\n" +
                      history_text(" ".join(messages), turns) + "\n\n" if turns else "")
    joined = "\n".join(f"{n}. {m}" for n, m in enumerate(messages, 1))
    fallback = " ".join(m if m.endswith(("?", "؟", ".")) else m + ("؟" if has_arabic(m) else "?") for m in messages)
    try:
        merged = (complete or ag._complete)(MERGE.format(history=history, messages=joined))
    except Exception as error:
        log.warning("message merge failed: %s", type(error).__name__)
        merged = None
    merged = re.sub(r"\s+", " ", (merged or "")).strip().strip('"')
    if not merged or len(merged) > MAX_REWRITE_CHARS * 2:
        return fallback
    known = set()
    for m in messages:
        known |= set(ag.KEY_RE.findall(m.upper()))
    for _, q, a, keys in turns:
        known |= set(keys) | set(ag.KEY_RE.findall(q.upper())) | set(ag.KEY_RE.findall(a.upper()))
    if not set(ag.KEY_RE.findall(merged.upper())) <= known:
        return fallback
    return merged


def has_arabic(text):
    return bool(re.search("[\u0600-\u06FF]", text or ""))


def drop_last(company, user, chat, count):
    """The user edited a question: forget it and every turn after it."""
    if count <= 0:
        return
    with _lock:
        turns = _memory.get(_key(company, user, chat))
        for _ in range(min(count, len(turns or []))):
            turns.pop()


QUOTED_LABEL = "QUOTED (parts of earlier answers the user selected and replied to)"
MAX_QUOTE_CHARS = 1000


def quoted(excerpts):
    """The parts the user selected and replied to, as one more turn: the newest context, so "this" in
    the question points at them. They only help understanding the question; access is checked as usual."""
    excerpts = [" ".join(e.split())[:MAX_QUOTE_CHARS] for e in excerpts or [] if e and e.strip()]
    if not excerpts:
        return []
    text = "\n".join(f'"{e}"' for e in excerpts)
    keys = list(dict.fromkeys(ag.KEY_RE.findall(text.upper())))[:5]
    return [(time.monotonic(), QUOTED_LABEL, text, keys)]


def from_history(pairs):
    """The backend's (question, answer) pairs, oldest first, as turns. Only the last MAX_TURNS count."""
    turns = []
    for question, answer in list(pairs)[-_kept():]:
        keys = list(dict.fromkeys(ag.KEY_RE.findall(f"{question} {answer}".upper())))[:5]
        turns.append((time.monotonic(), question or "", (answer or "")[:_answer_chars()], keys))
    return turns


ASKED_CHARS = 300


def _asked(answer, redact):
    """The question the assistant ended its answer with ("Want me to list them?", "تقصد SYNT-2635؟"), keys
    the asker may not see hidden; "" when it asked nothing. Without it a "yes" or "no" has nothing to answer."""
    lines = [line.strip() for line in (answer or "").strip().splitlines() if line.strip()]
    if not lines or not lines[-1].rstrip(" *_)").endswith(("?", "؟")):
        return ""
    last = re.split(r"(?<=[.!؟?])\s+(?=\S)", lines[-1])[-1]   # its last sentence only
    return re.sub(ag.KEY_RE.pattern, redact, last, flags=re.IGNORECASE)[:ASKED_CHARS]


class UnresolvedReference(str):
    """Keep the original question while preventing a guess in the answer router."""


class _References(list):
    """Backward-compatible key list with a separate filtered result set."""
    selected = None


def _selection(question, answer, projects):
    # Backend history carries only text. Decode the ordered edge section of
    # our structured renderer, never names, card descriptions or all citations.
    from . import dependency_constraints as dc
    keys = ag.KEY_RE.findall(question.upper())
    text = dc.normalize(ag.KEY_RE.sub("@", question.upper()))
    chain = dc.relation_language.nested(text)
    if chain is not None:
        if not chain or len(keys) != 1 or keys[0].rsplit("-", 1)[0] not in projects:
            return ()
        return dc.relation_language.endpoints(
            (answer or "").splitlines(), keys[0], chain.depth, projects, ag.KEY_RE)
    relation = dc._INCOMING.search(text) or dc.implicit_direction(text) is not None or dc._OBSTACLE.search(text)
    if len(keys) != 1 or not relation or not (
            dc._OPEN.search(text) or dc._DONE.search(text) or dc._EXCLUDE.search(text)):
        return None
    root = keys[0]
    if root.rsplit("-", 1)[0] not in projects:
        return ()
    lines = (answer or "").splitlines()
    state = dc._state(text)
    if not lines or state not in (dc.State.OPEN, dc.State.DONE) or dc._SOURCE.search(text):
        return ()
    outgoing = dc.is_outgoing(text)
    arabic = has_arabic(question)
    if lines[0] != dc.structured_read.selection_title(root, arabic, outgoing, state == dc.State.DONE):
        return ()
    selected = []
    separator = "الحالة والمسؤول:" if arabic else "Status and assignee:"
    for line in lines[1:]:
        if line == separator:
            break
        edge = re.fullmatch(r"(\S+) (?:blocks|يعطل) (\S+)", line)
        if not edge:
            return ()
        subject, other = edge.groups() if outgoing else edge.groups()[::-1]
        if subject != root or other == root or not ag.KEY_RE.fullmatch(other):
            return ()
        if other.rsplit("-", 1)[0] not in projects:
            return ()
        selected.append(other)
    else:
        return ()  # truncated history
    return tuple(selected)


def authorized_references(turns, ctx):
    """Retain permitted references, not previous answer bodies: only the answer's ticket keys the asker
    may still see, and the question it ended with, if any (SYNT-1232)."""
    projects = {
        str(p).upper() for p in ctx.allowed_projects
    }

    safe = []

    for timestamp, question, answer, keys in turns:
        subjects = ag.KEY_RE.findall((question or "").upper())
        # Preserve citation order for ordinary follow-ups. When capped,
        # prioritize the user's explicit subjects over intermediate nodes.
        cited = [k for k in keys or [] if isinstance(k, str)]
        candidates = (subjects + cited if len(set(cited + subjects)) > 5
                      else cited + subjects)
        candidates.extend(ag.KEY_RE.findall((answer or "").upper()))

        visible = list(dict.fromkeys(
            key.upper()
            for key in candidates
            if isinstance(key, str)
            and ag.KEY_RE.fullmatch(key.upper())
            and key.upper().rsplit("-", 1)[0] in projects
        ))[:5]

        def redact(match):
            key = match.group(0).upper()
            if key.rsplit("-", 1)[0] in projects:
                return match.group(0)
            return "[unavailable ticket]"

        safe_question = re.sub(
            ag.KEY_RE.pattern,
            redact,
            question or "",
            flags=re.IGNORECASE,
        )

        visible = _References(visible)
        visible.selected = _selection(question or "", answer, projects)
        asked = _asked(answer, redact)
        safe.append((
            timestamp,
            safe_question,
            "\n".join(part for part in (", ".join(visible), asked) if part),
            visible,
        ))

    return safe


def forget(company, user, chat=None):
    with _lock:
        _memory.pop(_key(company, user, chat), None)


def _fallback(question, turns):
    """Without the model: a short question with no ticket key is about the last tickets named."""
    if ag.KEY_RE.search(question.upper()) or len(question.split()) > 12:
        return question
    keys = turns[-1][3] or ag.KEY_RE.findall(turns[-1][1].upper())
    return f"{question} ({', '.join(dict.fromkeys(keys))})" if keys else question


_COMMIT_FOLLOWUP = re.compile(
    r"(?:commits?|(?:show me|send me) (?:their|the) commits|"
    r"any commits(?: for (?:those|them|it))?|"
    r"(?:ابعت\s*لي|هات|وريني) (?:ال)?كوميت(?:ات|س)(?: بتاعتهم| بتاعتها)?)",
    re.IGNORECASE,
)


def commit_followup_keys(question, turns):
    """Use the most recent turn that names tickets for a short commit follow-up."""
    if not _COMMIT_FOLLOWUP.fullmatch(question.strip().rstrip("?؟.! ")):
        return []
    for _, previous_question, answer, keys in reversed(turns):
        named = ag.KEY_RE.findall(f"{previous_question} {answer}".upper())
        if named or keys:
            return list(dict.fromkeys([*named, *keys]))
    return []


_CAPS = re.compile(r"\b[A-Z][A-Z0-9]{2,}\b")

# Words that point back at the chat ("it", "them", "ده", "بتاعتها"...). "this sprint", "this week" and the
# like name a time, not an earlier answer, so they are taken out first.
_TIME = re.compile(r"\b(?:this|that|next|last|previous) (?:sprint|week|month|year|quarter)\b|"
                   r"(?:ال)?(?:sprint|سبرنت|أسبوع|اسبوع|شهر|سنة)\s+(?:ده|دي|الجاي|اللي فات)", re.I)
_REFERS = re.compile(
    r"\b(?:it|its|it'?s|this|that|these|those|them|they|their|he|she|him|her|his|same|above|previous|"
    r"former|latter|again|also|too|instead|else|one|ones|then|there)\b|"
    r"\bthe (?:ticket|issue|task|story|bug|card)\b|"   # "status of the ticket?": the one in the chat
    r"(?<![\w])(?:ده|دي|دا|دول|هو|هي|هما|هم|بتاع\w*|علي(?:ها|ه|هم)|في(?:ها|ه|هم)|من(?:ها|ه|هم)|"
    r"كمان|برضه|برضو|تاني|نفس|السابق\w*|فات)(?![\w])", re.I)
_CONTINUES = re.compile(r"^\s*(?:and|but|what about|how about|so|و|طب|طيب|بس)\b|^\s*و(?=\S)", re.I)
STANDALONE_MIN_WORDS = 4


def stands_alone(question):
    """A question that says everything itself: no ticket, person or answer of the chat is pointed at.
    It is answered as asked, without the rewrite: one model call less in a long chat, and an earlier
    topic cannot leak into it ("Break down the open tickets by assignee" was answered with the bugs of
    the previous question)."""
    words = question.split()
    if len(words) < STANDALONE_MIN_WORDS or _CONTINUES.search(question):
        return False
    if len(words) <= 6 and re.search(r"\bnot\b|(?<![\w])(?:مش|بدل)(?![\w])", question, re.I):
        return False   # a short correction: "estimation not story point", "syntrace not syndata"
    return not _REFERS.search(_TIME.sub(" ", question))


_YES = re.compile(r"(?:yes|yeah|yep|yup|sure|ok|okay|correct|right|exactly|of course|go ahead|please do|do it|"
                  r"أيوه|ايوه|أيوة|ايوة|اه|آه|ايوا|أيوا|تمام|صح|بالظبط|بالضبط|ماشي|طبعا|طبعًا|يلا|اكيد|أكيد|"
                  r"aywa|aiwa|ah|ahh|tamam|mashy|mashi|akid|ok tamam)"
                  r"(?:[ ,]+(?:please|thanks|it is|that'?s it|that one|that'?s right|exactly|do it|"
                  r"هي دي|هو ده|قصدي كده|قصدي|بالظبط|من فضلك|لو سمحت|اعمل كده|يلا|hya di|howa da))?[ .!؟?]*", re.I)
_NO = re.compile(r"(?:no|nope|nah|not really|no thanks|no thank you|not that one|wrong one|"
                 r"لا|لأ|لاء|لا شكرا|لا شكرًا|لا مش دي|مش دي|مش ده|لا مش ده|مش عايز|مش محتاج|"
                 r"la|la2|la2a|msh di|msh da)[ .!؟?]*", re.I)
_SUGGESTED = re.compile(r"did you mean|do you mean|تقصد|قصدك", re.I)
_UNAVAILABLE = "[unavailable ticket]"


def accepted_suggestion(question, turns):
    if not turns or not _YES.fullmatch(question.strip()) or not asked_back(turns):
        return None
    _, previous, answer, keys = turns[-1]
    if len(keys) != 1:
        return None
    closing = [line.strip() for line in answer.splitlines() if line.strip()][-1]
    suggestions = list(_SUGGESTED.finditer(closing))
    if not suggestions:
        return None
    named = set(ag.KEY_RE.findall(closing[suggestions[-1].end():].upper()))
    if named != {keys[0].upper()}:
        return None
    if _UNAVAILABLE in previous:
        return previous.replace(_UNAVAILABLE, keys[0], 1)
    typed = [k for k in ag.KEY_RE.findall(previous.upper()) if k != keys[0]]
    if len(typed) == 1:
        return re.sub(re.escape(typed[0]), keys[0], previous, count=1, flags=re.I)
    return None


def asked_back(turns):
    """The assistant's last answer ended with a question to the user ("Did you mean SYNT-2635?",
    "Want me to list them?", "Which project, SYNT or SYNDATA?")."""
    if not turns:
        return False
    lines = [line.strip() for line in (turns[-1][2] or "").strip().splitlines() if line.strip()]
    return bool(lines) and lines[-1].rstrip(" *_)").endswith(("?", "؟"))


def answers_last(question, turns):
    """A short yes or no to the question the assistant asked last: a reply to it, never a new message
    (the server answered "yes" after "تقصد SYNT-2635؟" with "Great! What do you need help with today?")."""
    text = question.strip()
    return asked_back(turns) and bool(_YES.fullmatch(text) or _NO.fullmatch(text))


def declined(question, turns):
    """The reply to a "no" to the assistant's last question, said by code; None for anything else."""
    if not asked_back(turns) or not _NO.fullmatch(question.strip()):
        return None
    arabic = ag._is_arabic(question) or ag._is_arabic(turns[-1][2])
    if _SUGGESTED.search(turns[-1][2]):
        return ("تمام، اكتبلي رقم التذكرة اللي تقصدها." if arabic
                else "OK. Which ticket do you mean? Send me its key.")
    return "تمام." if arabic else "OK."


# A short follow-up about one field of the ticket the chat is on (the doctor's chat on the server: "the logs?",
# "original time?", "list the subtasks", "any blockers?", "status of the ticket?"). With that ticket added, the
# answer is read from the graph by code (answer_generator._ticket_field_answer) instead of the agent.
_FIELD = re.compile(
    r"\b(?:status|priority|assignee|assigned|logs?|work ?logs?|working logs?|time logged|logged time|hours|"
    r"estimat\w*|original time|original estimate|remaining time|story points?|sub-?tasks?|children|child tickets|"
    r"blockers?|blocked|blocking|depend\w*|links?|comments?|commits?)\b|"
    r"(?<![\w])(?:حالت\w*|الحالة|اللوج\w*|لوجز|الساعات|التقدير|استيميت|السب ?تاسك\w*|بلوك\w*|الكومنت\w*)(?![\w])", re.I)
_FILLER = re.compile(r"\b(?:and|so|what|what's|is|are|the|a|any|of|on|for|in|it|its|now|list|show|me|does|do|has|have|"
                     r"there|ticket|this|that|current|currently|again|please|tell|give)\b|[?؟.!,]", re.I)
_DOUBLE_CHECK = re.compile(r"(?:can you |please )?(?:double[- ]check|check again|re-?check|are you sure|"
                           r"اتأكد تاني|تأكد تاني|اتأكد|متأكد)[?؟.! ]*", re.I)


def chat_ticket(turns, back=3):
    """Keep an explicit parent through child-list replies, not a new comparison."""
    if not turns or back <= 0:
        return None
    for _, q, _, keys in reversed(list(turns)[-back:]):
        named = list(dict.fromkeys(ag.KEY_RE.findall((q or '').upper())))
        current = list(dict.fromkeys(keys or ()))
        # Explicit singular question names its parent, even if the answer lists children.
        if len(named) > 1:
            return None
        if len(named) == 1:
            return named[0] if not current or named[0] in current else None
        # The doctor-chat case: an implicit request to list children refers to the
        # prior parent, not to a random child. Only this narrow continuation may
        # cross a multi-key answer. Do not cross a general multi-ticket query.
        child_list = re.fullmatch(
            r"\s*(?:(?:and )?(?:(?:list|show(?: me)?|give me|what are) )?(?:the |its )?"
            r"(?:sub-?tasks|children|child tickets)|(?:السب ?تاسك[سز]?|السب ?تاسكس))\s*[?؟.!]*\s*",
            q or '', re.I)
        if child_list:
            continue
        if len(current) == 1:
            return current[0]
        if len(current) > 1:
            return None
    return None


def field_followup(question):
    """A short question about one field, naming no ticket: "the logs?", "original time?", "list the subtasks"."""
    text = " ".join(question.split())
    if ag.KEY_RE.search(text.upper()) or not _FIELD.search(text):
        return False
    if re.search(r"\b(?:it|its|them|they|their|this|that|these|those)\b", text, re.I):
        return False   # "who is assigned to it?": the rewrite puts the ticket in its place, as before
    return len(_FILLER.sub(" ", text).split()) <= 4


def _ticket_continuation(question, turns):
    """Reuse a single authorized reference, never copy a previous answer as evidence."""
    if not turns:
        return None
    from . import ticket_context as tc, structured_read, meeting_only
    _, previous, _, keys = turns[-1]
    if "[unavailable ticket]" in previous:
        return None
    named = ag.KEY_RE.findall(previous.upper())
    # A single explicitly selected subject can have several incidental links.
    # Never infer the subject of a relational question from link order.
    if len(keys) == 1:
        key = keys[0]
    elif (len(named) == 1 and named[0] in keys and
          re.match(r"^(?:now |please )?(?:switch to|focus on|back to|let.s discuss|طب نغير)", previous, re.I)):
        key = named[0]
    else:
        return None
    if not ag.KEY_RE.fullmatch(key):
        return None
    current = " ".join(question.casefold().split()).strip(" ?!؟.")
    previous_text = structured_read.shape(previous, ag.KEY_RE)
    if tc._FOLLOW.fullmatch(current) and tc.handoff_event(tc._normalize(previous_text)):
        # Named-event reads include the timestamp even if the earlier turn did not ask for it.
        return previous
    if ag.KEY_RE.search(question.upper()):
        return None
    if meeting_only._ONLY.search(previous):
        return None
    current = re.sub(r"^(?:and |طب |what about |و(?=مين|من|إيه|ايه)|و )", "", current)
    if re.fullmatch(r"who (?:owns|has) (?:it|that ticket)(?: now| today)?|who is (?:its|the) (?:current )?(?:owner|assignee)", current):
        return f"Who owns {key}?"
    if re.fullmatch(r"مين (?:ماسكها|مسؤول عنها)(?: دلوقتي)?", current):
        return f"مين ماسك {key}؟"
    if re.fullmatch(r"(?:(?:what is|what was|show|read) )?(?:the |its )?(?:latest|last|most recent|newest) (?:comment|reply|note)", current):
        return f"Show the latest comment on {key}?"
    if re.fullmatch(r"(?:what is )?(?:its |the )?status(?: now)?", current):
        return f"What is the status of {key}?"
    normalized = tc._normalize(re.sub(r"\b(?:it|(?:this|that|the) (?:ticket|issue|task))\b", "@", current))
    normalized = re.sub(r"ماسكها\b", "ماسك @", normalized)
    # A field plus a time can omit the subject when focus is unambiguous.
    # Only inherit the ticket; the field and time come from this turn.
    fragment = re.fullmatch(
        rf"(?:the )?(?:person in charge|owner|assignee|who was (?:responsible|assigned|in charge)|"
        rf"مين كان (?:ماسكها|مسؤول عنها)) ({tc._TIME}) ({tc._ISO})", tc._normalize(current))
    if fragment:
        role = "مين كان ماسك" if has_arabic(question) else "who owned"
        normalized = f"{role} @ {fragment[1]} {fragment[2]}"
    if normalized.count("@") == 1 and tc._points(normalized):
        return normalized.replace("@", key) + "?"
    from . import semantic_plan
    plan = semantic_plan.propose(semantic_plan.normalized(current), ())
    if plan and plan.op == semantic_plan.Read.COMMENT:
        return f"What was the latest comment on {key}?"
    return None


def _explicit_subject(question):
    """Normalize a topic change only if the rest is a single supported field request."""
    match = re.fullmatch(
        r"(?:(?:now|please) )?(?:switch to|focus on|back to|let.s discuss|(?:طب )?نغير (?:لـ?|إلى) *)"
        r"\s*([A-Z][A-Z0-9_]*-\d+)[,.?!،؟: ]+(.+)", question.strip(), re.I)
    if not match:
        return None
    key, clause = match[1].upper(), match[2].strip()
    if ag.KEY_RE.search(clause.upper()):
        return None
    clause = re.sub(r"\b(?:that|this)(?: ticket| issue)?\b", "it", clause, flags=re.I)
    if re.fullmatch(r"who (?:is assigned to|owns|has) it(?: now)?[.!? ]*", clause, re.I):
        return f"Who owns {key}?"
    return _ticket_continuation(clause, [(0, key, "", [key])])


def standalone(question, turns, complete=None):
    """The question to answer: the follow-up rewritten with what it refers to, or the question itself."""
    from . import comparison_read
    from .meeting_only import sources
    if sources(question):
        return question
    selected = getattr(turns[-1][3], "selected", None) if turns else None
    if selected is not None and not ag.KEY_RE.search(question.upper()):
        from . import structured_read as sr
        text = " ".join(question.casefold().split()).rstrip("?.!؟ ")
        text = re.sub(r"^(?:طب|طيب|and|then|so) ", "", text)
        owner = re.fullmatch(
            rf"{sr._OWNER} ?(?:it|that|this|that one|this one|that issue|that ticket|ها|ه)", text)
        status = re.fullmatch(r"(?:what(?:'s| is) (?:its|that ticket's) status|حالتها(?: ايه| إيه)?)", text)
        if not owner and not status:
            from . import dependency_constraints as dc
            slot = dc.relation_language.owner_slot(dc.normalize(text))
            if slot == "upstream":
                prior = dc.normalize(ag.KEY_RE.sub("@", turns[-1][1].upper()))
                if not dc.relation_language.nested(prior):
                    return UnresolvedReference(question)
            owner = slot is not None
        if not owner and not status:
            from . import semantic_plan
            owner = semantic_plan.owner_reference(text)
        if owner or status:
            if len(selected) != 1:
                return UnresolvedReference(question)
            key = selected[0]
            if has_arabic(question):
                return f"مين ماسك {key}؟" if owner else f"حالة {key}؟"
            return f"Who owns {key}?" if owner else f"What is the status of {key}?"
    comparison = comparison_read.followup(question, turns, ag.KEY_RE)
    if comparison:
        return comparison
    if turns and re.fullmatch(r"[\w-]+", question.strip()):
        from syntrace_ai.assistant.cross_source import meeting_intent, project_prompt
        previous, prompt = turns[-1][1:3]
        if prompt == project_prompt(previous) and meeting_intent(previous) in (("actions", None), ("implementation", None), ("delivery", None)):
            return f"For project {question.strip()}, {previous}"
    anchored = _explicit_subject(question) or _ticket_continuation(question, turns)
    if anchored:
        return anchored
    suggested = accepted_suggestion(question, turns)
    if suggested:
        return suggested
    # "What about B-2?" changes the ticket but retains the preceding question's field.
    topic = re.fullmatch(r"(?:what about |طب و\s*)([A-Z][A-Z0-9_]*-\d+)[?؟.! ]*", question.strip(), re.I)
    if turns and topic:
        previous, new_key = turns[-1][1], topic.group(1).upper()
        if len(turns) >= 2 and not ag.KEY_RE.search(previous.upper()):
            # A new subject after an event-date follow-up inherits the event,
            # not a bare request for a date or a prior answer body.
            event = _ticket_continuation(previous, turns[-2:-1])
            if (event and event == turns[-2][1] and len(turns[-1][3]) == 1
                    and list(turns[-1][3]) == list(turns[-2][3])):
                previous = event
        if len(ag.KEY_RE.findall(previous.upper())) == 1:
            return re.sub(ag.KEY_RE.pattern, new_key, previous, flags=re.I)
        # The previous question was itself a follow-up ("who is assigned to it?") about one ticket:
        # ask it again about the new ticket instead of sending a bare key to the agent.
        if len(turns[-1][3]) == 1 and not ag.KEY_RE.search(previous.upper()) and not stands_alone(previous):
            if re.search(r"\bit\b", previous, re.I):
                return re.sub(r"\bit\b", new_key, previous, count=1, flags=re.I)
            return f"{previous.strip()} ({new_key})"
    # A question that names a ticket already says what it is about, and needs no model call.
    if not turns or ag.KEY_RE.search(question.upper()):
        return question
    correction = re.fullmatch(
        r"(?:(?:i meant|قصدي)\s+)?([\w-]+)(?:,\s*|\s+)(?:not|مش)\s+([\w-]+)",
        question.strip().rstrip("?؟.! "),
        re.IGNORECASE,
    )
    previous_question = turns[-1][1]
    if correction and re.search(r"\bsprint\b|سبرنت", previous_question, re.IGNORECASE):
        project, rejected = correction.groups()
        corrected = re.sub(rf"(?<![\w.-]){re.escape(rejected)}(?![\w.-])",
                           lambda match: project, previous_question, flags=re.IGNORECASE)
        if corrected != previous_question or re.search(
            rf"(?<![\w.-]){re.escape(project)}(?![\w.-])", previous_question, re.IGNORECASE
        ):
            return corrected
    # Resolve singular follow-ups only when their immediate referent is unambiguous.
    current = question.casefold().strip().rstrip("?؟.! ")
    if re.fullmatch(r"(?:(?:tab|tayeb) )?m(?:ee|i)n (?:el )?mas(?:2|o)?(?:oo|ou|u)l (?:3an|an)h[ao]", current):
        keys = turns[-1][3]
        return f"Who is assigned to {keys[0]}?" if len(keys) == 1 else question
    if re.fullmatch(r"(?:and )?(?:what(?: is|'s) its (?:status|priority)(?: now)?|who worked on it before|"
                    r"the comments|the commits)|ومين اشتغل عليها قبله|والـ? ?status بتاعتها إيه دلوقتي|"
                    r"والكومنتس|والـ? ?commits", current):
        keys = turns[-1][3]
        if len(keys) == 1:
            return f"{question} ({keys[0]})"
    if turns and _DOUBLE_CHECK.fullmatch(question.strip()):
        # "double check": the user's last question again, read fresh, about the same ticket
        previous, ticket = turns[-1][1], chat_ticket(turns)
        if ticket and not ag.KEY_RE.search(previous.upper()):
            return f"{previous.strip()} ({ticket})"
        return previous
    commit_keys = commit_followup_keys(question, turns)
    if len(commit_keys) == 1:
        return f"{question} ({commit_keys[0]})"
    if field_followup(question):
        ticket = chat_ticket(turns)
        if ticket:
            return f"{question.strip()} ({ticket})"
    reply = answers_last(question, turns)   # "yes" to the assistant's own question: never small talk
    if not reply and stands_alone(question):   # before the intent check: no Ollama call either
        return question
    from syntrace_ai.assistant import intent
    if not reply and intent.route(question) in ("chat", "thanks"):   # "شكرا" after a ticket question stays a thank-you
        return question
    history = history_text(question, turns)
    try:
        rewritten = (complete or ag._complete)(REWRITE.format(history=history, question=question))
    except Exception as error:
        log.warning("follow-up rewrite failed: %s", type(error).__name__)
        rewritten = None
    rewritten = re.sub(r"\s+", " ", (rewritten or "")).strip().strip('"')
    if not rewritten or len(rewritten) > MAX_REWRITE_CHARS:
        return _fallback(question, turns)
    # A project or name written in capitals stays exactly as the user wrote it (the lab saw DURACLOUD
    # rewritten as DURANLOUD): a rewrite that drops one is not trusted.
    if not reply and any(word not in rewritten for word in _CAPS.findall(question)):
        return question
    # The model must not invent tickets: every key it writes was in the chat or the question.
    known = set(ag.KEY_RE.findall(question.upper()))
    for _, q, a, keys in turns:
        known |= set(keys) | set(ag.KEY_RE.findall(q.upper())) | set(ag.KEY_RE.findall(a.upper()))
    if not set(ag.KEY_RE.findall(rewritten.upper())) <= known:
        return _fallback(question, turns)
    return rewritten


_NUMBER = re.compile(r"\b\d[\d,.]*\b")


def _digest(turn):
    """One line for an old turn: the question, the tickets and the numbers its answer gave."""
    _, q, a, keys = turn
    keys = list(dict.fromkeys(list(keys) + ag.KEY_RE.findall(a.upper())))[:6]
    numbers = [n for n in dict.fromkeys(_NUMBER.findall(a)) if not any(n in k for k in keys)][:4]
    line = f"- Q: {' '.join(q.split())[:140]}"
    if keys:
        line += f" | tickets: {', '.join(keys)}"
    if numbers:
        line += f" | numbers: {', '.join(numbers)}"
    return line


def _related(question, older):
    """The old turns the question is about, by meaning (bge-m3 on the local Ollama, no model tokens).
    Any failure: none, and the digest lines still name every old question."""
    if not older:
        return []
    try:
        vectors = _embed([question] + [f"{q}\n{a[:500]}" for _, q, a, _ in older])
    except Exception as error:
        log.warning("chat memory search failed: %s", type(error).__name__)
        return []

    def cos(a, b):
        dot = sum(x * y for x, y in zip(a, b))
        size = (sum(x * x for x in a) ** 0.5) * (sum(y * y for y in b) ** 0.5)
        return dot / size if size else 0.0
    scored = sorted(((cos(vectors[0], v), n) for n, v in enumerate(vectors[1:])), reverse=True)
    return sorted(n for score, n in scored[:RELATED_TURNS] if score >= RELATED_MIN)


_VECTORS = {}          # text -> vector: a long chat sends the same old turns with every question
VECTOR_CACHE_SIZE = 4000


def _embed(texts):
    from syntrace_ai.graph.embeddings import embed_texts
    texts = list(texts)
    # Hold local copies so evictions cannot remove values needed by this call.
    with _VECTOR_LOCK:
        values = {t: _VECTORS[t] for t in dict.fromkeys(texts) if t in _VECTORS}
    missing = [t for t in dict.fromkeys(texts) if t not in values]
    if missing:
        vectors = list(embed_texts(missing))
        if len(vectors) != len(missing):
            raise ValueError('embedding batch count mismatch')
        values.update(zip(missing, vectors))
        with _VECTOR_LOCK:
            for text in missing:
                if VECTOR_CACHE_SIZE <= 0:
                    continue
                if text not in _VECTORS:
                    while len(_VECTORS) >= VECTOR_CACHE_SIZE:
                        _VECTORS.pop(next(iter(_VECTORS)))
                _VECTORS[text] = values[text]
    return [values[t] for t in texts]


def history_text(question, turns):
    """What the rewrite sees of the chat. Default: every turn given (the last MAX_TURNS). Smart: the
    last MAX_TURNS in full, the older turns the question is about in full, a digest line for the rest,
    oldest first, so a long chat never grows the prompt past a few thousand characters."""
    turns = list(turns)
    if not smart() or len(turns) <= MAX_TURNS:
        return "\n".join(f"Q: {q}\nA: {a}" for _, q, a, _ in turns)
    older, recent_turns = turns[:-MAX_TURNS], turns[-MAX_TURNS:]
    related = set(_related(question, older))
    parts, digest, size = [], [], 0
    for n, turn in enumerate(older):
        if n in related:
            parts.append(f"(earlier, about this question) Q: {turn[1]}\nA: {turn[2]}")
    for n in range(len(older) - 1, -1, -1):   # newest first, until the digest is full
        if n in related:
            continue
        line = _digest(older[n])
        if size + len(line) > DIGEST_CHARS:
            break
        digest.insert(0, line)
        size += len(line) + 1
    text = ""
    if digest:
        text += "Older questions in this chat, one line each (oldest first):\n" + "\n".join(digest) + "\n"
    if parts:
        text += "\n".join(parts) + "\n"
    return text + "Latest turns:\n" + "\n".join(f"Q: {q}\nA: {a}" for _, q, a, _ in recent_turns)

# Candidate cache synchronization (threading already imported).
_VECTOR_LOCK = threading.Lock()
