"""
meetings/session.py
The live meeting helper. During the meeting the app sends the transcript so far, as often as it likes;
each call reads only the lines it has not seen, next to what the project already knows (the requirement
memory and the questions earlier meetings left open), and returns only help it has not given before:

  ask_client   a question to ask now, because what the client just said is unclear or incomplete
  missing      the client asked for something but a detail needed to build it was not said or asked
  conflict     what is said now contradicts a requirement from an earlier meeting (says which, when)
  reminder     the talk touches a question an earlier meeting left open: a good moment to ask it
  risk         something said now that will be hard to build as said (scope, time, cost), neutral wording
  unverified   the client relies on an agreement, a promise or a delivered state that nothing on record
               shows (no meeting, ticket or pull request): confirm it before building on it

Besides the meeting memory, the project's facts are read for what the new lines talk about: the Jira
tickets that match them (with their status) and the pull requests of those tickets. A conflict may then
point at a ticket or a pull request too ("the client says login is done; Jira shows In Progress").

A question typed by the team ("did they say which payment methods?") is answered from the transcript so
far and the project memory only. At the end, the questions not asked yet and the project's open
questions become the list for the next meeting. Before ending, wrap_up reads the whole meeting once and
lists everything still not covered, so the team asks it now instead of calling the client again. The
whole transcript can then go through the usual
after-meeting pipeline (extraction, review, approval).

Rules checked by code, not trusted to the model: a quote must be in the transcript, a reference must be
one we gave, blame about a person is refused, and the same help is never returned twice. The session is
read-only: nothing is written to Jira or to the project's memory until a meeting is reviewed and approved.

Nothing here imports the graph or the web: the store (run_query) and the model (llm) are passed in.
"""
import hashlib
import json
import logging
import os
import re
from datetime import datetime, timezone

from syntrace_ai.meetings import text as tx
from syntrace_ai.meetings.errors import MeetingError
from syntrace_ai.meetings.prompts import (LOCAL_LINES_PROMPT, LIVE_QUESTION_PROMPT, LOCAL_SESSION_PROMPT, LOCAL_WRAP_UP_PROMPT,
                                         SESSION_PROMPT,
                                         SPOKEN_NOTE, WRAP_UP_PROMPT)

from .live_state import Ledger, _CHOICE

log = logging.getLogger("syntrace.meetings.session")

KINDS = ("ask_client", "missing", "conflict", "reminder", "risk", "unverified")
FACT_TYPES = ("ticket", "pull_request")
ROOM_FACT_TYPES = FACT_TYPES + ("commit", "code", "Documentation", "Requirements", "MeetingNotes", "traceability")
LIVE, ENDED = "live", "ended"
NEW_CHARS = 6000           # the newest part read per call (Groq: about 8K tokens per request)
CONTEXT_LINES = 8          # earlier lines shown before the new part, so a reply makes sense
MAX_SUGGESTIONS = 5        # per call
MAX_KEPT = 200             # per session
MEMORY_REQUIREMENTS = 6
MEMORY_QUESTIONS = 8
MEMORY_FACTS = 8           # tickets and pull requests about what was just said
MAX_WRAP_UP = 8
WRAP_UP_CHARS = 400_000    # the whole meeting: the wrap-up runs on the long-context model


def _now():
    return datetime.now(timezone.utc).isoformat()


def session_uid(tenant, session_id):
    return f"{tenant}:live:{session_id}"


def _key(kind, text):
    return hashlib.sha256(f"{kind}:{tx.normalize(text)}".encode()).hexdigest()[:16]


# ---------- pure parts ----------

def new_part(transcript, seen):
    """-> (first new line number (1-based), the new lines, earlier context lines, all lines). A transcript
    shorter than what was seen means the app restarted it: read it from the start."""
    lines = (transcript or "").split("\n")
    if seen > len(lines):
        seen = 0
    # The last line may still be being spoken (the speech-to-text adds to it): it is read now, but not
    # counted as seen, so the next call reads it again whole instead of skipping its end.
    ready = len(lines) - 1 if lines[-1].strip() else len(lines)
    new = lines[seen:]
    while new and sum(len(line) + 1 for line in new) > NEW_CHARS:   # keep the newest part
        new.pop(0)
        seen += 1
    return seen + 1, new, lines[max(0, seen - CONTEXT_LINES):seen], lines[:ready]


def numbered(lines, first):
    return "\n".join(f"{first + n}: {line}" for n, line in enumerate(lines))


_QUESTION_WORDS = tx.content_words(
    "who what which how when where why would could need want ask discuss previous question meeting "
    "client team our that this please know now already about")


def relevant_questions(questions, new):
    """Keep unrelated English questions out of the small model's automatic prompts.

    Speaker names are not topics. Leave cross-language matches and vague callbacks to
    the model, and keep all permitted history for explicit questions and wrap-up.
    """
    spoken = tx.normalize(" ".join(line.partition(": ")[2] or line for line in new))
    topics = tx.content_words(spoken) - _QUESTION_WORDS
    if (not spoken.isascii() and len([t for t in topics if t.isascii()]) < 4) or not topics or ("open question" in spoken and len(topics) <= 2):
        return questions
    relevant = []
    for question in questions:
        text = tx.normalize(question["text"])
        terms = tx.content_words(text) - _QUESTION_WORDS
        if not text.isascii() or not terms or terms & topics:
            relevant.append(question)
    return relevant


def memory_block(requirements, questions, facts=(), *, scoped=False):
    """The project's memory as references the model may cite: R1.. requirements, Q1.. open questions,
    T1.. Jira tickets and pull requests about what was just said."""
    refs, lines = {}, []
    for n, r in enumerate(requirements[:MEMORY_REQUIREMENTS], 1):
        label = f"R{n}"
        first = next((c for c in r.get("changes") or [] if c.get("meeting")), None)
        where = f'{first["meeting"]} ({first["meeting_date"]})' if first else "an earlier meeting"
        refs[label] = {"type": "requirement", "uid": r["uid"], "text": r["text"], "status": r.get("status"),
                       "where": where}
        lines.append(f'{label}: [{r.get("status", "active")}] "{r["text"]}" (first asked in {where})')
    for n, q in enumerate(questions[:MEMORY_QUESTIONS], 1):
        label = f"Q{n}"
        where = f'{q.get("meeting") or "untitled meeting"} ({q.get("date")})'
        refs[label] = {"type": "open_question", "uid": q["uid"], "text": q["text"], "where": where}
        lines.append(f'{label}: open question from {where}: "{q["text"]}"')
    allowed = ROOM_FACT_TYPES if scoped else FACT_TYPES
    for n, f in enumerate([f for f in facts or () if f.get("type") in allowed][:MEMORY_FACTS], 1):
        label = f"T{n}"
        what = f'Jira ticket {f["key"]}' if f["type"] == "ticket" else \
            f'pull request {f["key"]}' + (f' for {f["ticket"]}' if f.get("ticket") else "")
        what = f.get("where") or what
        refs[label] = {"type": f["type"], "uid": f["key"], "text": f.get("text") or "", "where": what,
                       "status": f.get("status")}
        lines.append(f'{label}: {what} [{f.get("status") or "unknown"}] "{f.get("text") or ""}"')
    return refs, "\n".join(lines) or "none"


def cited_text(line):
    # Only strip a short display name, never a URL or a full sentence.
    return re.sub(r"^[^:!?،.\n]{1,60}: +", "", line, count=1).strip()


# Only discard whole social utterances. A greeting followed by a requirement,
# risk, decision or project question is still a substantive turn.
_HOUSEKEEPING = re.compile(
    r"(?:(?:hi|hello|thanks|thank you|good morning|goodbye)(?: all| everyone| team)?|"
    r"(?:تمام )?(?:شكرا|متشكرين|صباح الخير|السلام عليكم)(?: يا جماعه| لكم)?|"
    r"(?:(?:ناخد|نخد) (?:بريك|استراحه) )?(?:let s |lets |can we )?(?:pause for (?:coffee|lunch)|"
    r"take a (?:short |coffee )?break)|(?:ناخد|نخد) (?:بريك|استراحه)|"
    r"(?:next (?:on the agenda|up) is|moving on to) (?:the )?(?:demo|presentation|break|next slide|next topic))")


def housekeeping(line):
    parts = [tx.normalize(part) for part in re.split(r"[.!؟?]+", cited_text(line)) if part.strip()]
    return bool(parts) and all(_HOUSEKEEPING.fullmatch(part) for part in parts)


def _fixed_ui_text(quote):
    """A short, explicit UI string is already specified. Preserve questions,
    alternatives, uncertain wording and contradictions with prior records."""
    if any(c in quote for c in "?؟,،;:"):
        return False
    value = tx.normalize(quote)
    if any(_ambiguity(value)) or re.search(
            r"\b(?:maybe|unknown|uncertain|pending|tbd|unset|missing|empty|blank|not|if|but|and|unless|"
            r"change|depends|possibly|probably|ممكن|لو|بس|لسه|مش|غير|حسب)\b", value):
        return False
    return bool(re.fullmatch(
        r"(?:(?:the )?(?:(?:button|page|screen|menu|tab|field|dialog|form|link) )?"
        r"(?:label|title|caption|placeholder|tooltip|heading) (?:is|reads) |"
        r"(?:عنوان|نص|اسم) (?:الصفحه|الزر|الشاشه|القائمه|الحقل) (?:هو )?)[\w-]+(?: [\w-]+){0,3}", value))


def _guidance(batch, memory):
    """Clarify the available evidence for small local models. Never supply an
    inferred fact, speaker name, label per line or proposed answer."""
    if any(housekeeping(line) for line in batch):
        return "Ignore meeting logistics. A complete, unambiguous statement with no missing requirement needs no action.\n"
    if memory == "none" and any(re.search(
            r"\b(?:already|previously|last week|prior agreement|as agreed|اتفقنا|قبل كده|الاسبوع الماضي)\b",
            tx.normalize(cited_text(line))) for line in batch):
        return ("No earlier project records are available. Check every NEW line separately. "
                "A claim of prior approval, delivery or deployment without evidence is unverified. "
                "A delivery constraint can independently be a risk.\n")
    return ""


def _ambiguity(statement):
    alternatives = re.search(r"\b(?:or|versus|vs|او|ولا|ام)\b", statement)
    unclear = re.search(r"\b(?:not sure|unsure|unclear|whether|decide between|do you mean|"
                        r"مش متاكد|مش عارف|محتار|نختار|المقصود)\b", statement)
    return bool(alternatives), bool(unclear)


def clarification_kind(kind, quote, question):
    """Only disambiguate the two question labels. Never generate a question or evidence."""
    if kind not in ("ask_client", "missing"):
        return kind
    statement, detail = tx.normalize(quote), tx.normalize(question)
    alternatives, unclear = _ambiguity(statement)
    if alternatives and unclear:
        return "ask_client"
    definite = re.search(r"\b(?:must|should|need|needs|require|want|wants|لازم|نحتاج|محتاجين|عايزين|مطلوب)\b", statement)
    parameter = re.search(r"\b(?:who|when|where|how often|how many|how much|how long|"
                          r"recipients?|frequency|format|schedule|deadline|thresholds?|channels?|triggers?|conditions?|"
                          r"what time|which users|مين|امتي|كام|كم مره|الحد الاقصي|كل قد ايه)\b", detail)
    if definite and not (unclear or alternatives) and (parameter or re.search(
            r"\b(?:what|which) (?:specific |additional )?(?:details?|types?|parameters?|criteria|rules?|events?|"
            r"failures?|information|data|fields?|methods?|users?|teams?|groups?|errors?|alerts?)\b", detail)):
        return "missing"
    return kind


def line_rows(rows, new, first, before):
    """Resolve short-form citations only within the supplied window. A reference
    cannot select another turn, and earlier evidence must precede the claim."""
    out = []
    for row in rows:
        if not isinstance(row, dict):
            raise MeetingError("incomplete live analysis", 503)
        if "line" not in row:
            out.append(row)  # regular verbatim response from a fallback
            continue
        line, kind, text, ref = (row.get(k) for k in ("line", "kind", "text", "ref"))
        if type(line) is not int or not isinstance(kind, str) or not isinstance(text, str):
            raise MeetingError("incomplete live analysis", 503)
        if line == 0 and kind == "reminder" and isinstance(ref, str) and ref.startswith("Q"):
            out.append(dict(kind=kind, text=text, ref=ref))
            continue
        if not first <= line < first + len(new):
            continue
        quote = cited_text(new[line - first])
        if not quote or len(quote) > tx.MAX_EVIDENCE_CHARS or housekeeping(new[line - first]):
            continue
        if kind in ("ask_client", "missing") and _fixed_ui_text(quote):
            continue
        kind = clarification_kind(kind, quote, text)
        item = dict(kind=kind, text=text, quote=quote, ref=ref, _line=line)
        if kind == "conflict" and isinstance(ref, str) and re.fullmatch(r"L[0-9]{1,8}", ref):
            earlier = int(ref[1:])
            if not first - len(before) <= earlier < line:
                continue
            old = [*before, *new][earlier - first + len(before)]
            item.update(earlier_quote=cited_text(old), ref=None)
        out.append(item)
    return out


def parse(reply, *, window=None):
    """Only an explicit suggestions array acknowledges a completed analysis."""
    body = reply.rsplit("</think>", 1)[-1].strip() if isinstance(reply, str) else ""
    if body.startswith("```") and body.endswith("```"):
        body = body[3:-3].strip()
        if body[:4].lower() == "json":
            body = body[4:].strip()
    try:
        data = json.loads(body)
    except ValueError:
        raise MeetingError("incomplete live analysis", 503) from None
    if window and isinstance(data, dict) and "suggestions" not in data:
        new, first, _ = window
        expected = {f"L{n}" for n in range(first, first + len(new))}
        if set(data) != expected or not all(isinstance(v, dict) for v in data.values()):
            raise MeetingError("incomplete live analysis", 503)
        data = {"suggestions": [dict(row, line=int(key[1:])) for key, row in data.items()
                                if row.get("kind") != "none"]}
    rows = data.get("suggestions") if isinstance(data, dict) else None
    if window and isinstance(rows, list):
        rows = data["suggestions"] = line_rows(rows, *window)
    if not isinstance(rows, list) or any(
            not isinstance(row, dict) or not tx.clean_text(row.get("kind"), 50)
            or not tx.clean_text(row.get("text"), 300) for row in rows):
        raise MeetingError("incomplete live analysis", 503)
    return data


def _contrast(row, quote, prior, new, first):
    """Resolve both quotes from the model window, never model line numbers."""
    earlier = tx.clean_text(row.get("earlier_quote"), tx.MAX_EVIDENCE_CHARS)
    if not earlier or tx.blames_a_person(earlier) or tx.normalize(earlier) == tx.normalize(quote):
        return None
    new_text = "\n".join(new)
    current = tx.evidence_lines(quote, new_text)
    if not current or not tx.evidence_found(quote, tx.evidence_index(new_text)):
        return None
    prefix = "\n".join([*prior, *new[:current[0] - 1]])
    old = tx.evidence_lines(earlier, prefix)
    if not old or not tx.evidence_found(earlier, tx.evidence_index(prefix)):
        return None
    line = first - len(prior) + old[0] - 1
    return (dict(type="transcript", uid=f"L{line}", label=f"L{line}",
                 text=earlier, where=f"Meeting line {line}"),
            [first + n - 1 for n in current])


def check(rows, transcript, refs, known, limit=MAX_SUGGESTIONS, *, prior=(), new=None, first=1, offset=0):
    """Keep the suggestions whose quote is in the transcript and whose reference we gave, without blame,
    and not given before. -> list of clean suggestions."""
    index = tx.evidence_index(transcript)
    kept = []
    for row in rows if isinstance(rows, list) else []:
        if not isinstance(row, dict) or row.get("kind") not in KINDS:
            continue
        kind, text = row["kind"], tx.clean_text(row.get("text"), 300)
        if not text or tx.blames_a_person(text):
            continue
        quote = tx.clean_text(row.get("quote"), tx.MAX_EVIDENCE_CHARS)
        if quote and not tx.evidence_found(quote, index):
            fixed = tx.repair_evidence(quote, transcript)
            quote = fixed if (fixed and tx.numbers_in(fixed) == tx.numbers_in(quote)
                              and tx.evidence_found(fixed, index)) else None
        if quote and tx.blames_a_person(quote):
            continue
        label = row.get("ref")
        ref = label if isinstance(label, str) and label in refs else None
        if kind in ("ask_client", "missing", "risk", "conflict", "unverified") and not quote:
            continue   # help about what was said must point at what was said
        contrast = None
        if kind == "conflict":
            if label in (None, "", "null"):
                contrast = _contrast(row, quote, prior, new if new is not None else transcript.split("\n"), first)
                if not contrast:
                    continue
            elif not ref or refs[ref]["type"] not in ("requirement",) + ROOM_FACT_TYPES:
                continue
            elif refs[ref]["type"] == "requirement" and refs[ref].get("status") == "active":
                # A model may say just "the limits conflict" or misquote a number.
                # Keep both short, verified statements intact for the host to resolve.
                recorded = refs[ref].get("text") or ""
                old, current = tx.numbers_in(recorded), tx.numbers_in(quote)
                if old and current and old != current and not tx.blames_a_person(recorded):
                    detail = f'Approved requirement “{recorded}” This meeting “{quote}” Which applies?'
                    if len(detail) <= 300 and tx.mask_sensitive(recorded) == recorded:
                        text = detail
        if kind == "unverified" and ref and refs[ref]["type"] != "open_question":
            ref = None   # "not on record" points at nothing on record
        if kind == "reminder" and (not ref or refs[ref]["type"] != "open_question"):
            continue
        if type(row.get("_line")) is int and quote:
            # Never relabel an ambiguous or coincidentally matching earlier utterance.
            if [i + offset for i in tx.evidence_lines(quote, transcript)] != [row["_line"]]:
                continue
        if kind == "missing" and _CHOICE.search(quote or ""):
            kind = "ask_client"
        key = _key(kind, text)
        if key in known:
            continue
        known.add(key)
        if contrast:
            reference, lines = contrast
        else:
            reference = dict(refs[ref], label=ref) if ref else None
            lines = [n + offset for n in tx.evidence_lines(quote, transcript)] if quote else []
        kept.append({"id": key, "kind": kind, "text": text, "quote": quote,
                     "lines": lines, "ref": reference})
        if len(kept) >= limit:
            break
    return kept


def answer_text(data, transcript):
    """The answer to the team's question, with its quote checked; a quote not in the transcript is dropped."""
    answer = tx.clean_text(data.get("answer"), 800)
    if not answer:
        return None
    quote = tx.clean_text(data.get("answer_quote"), tx.MAX_EVIDENCE_CHARS)
    if quote and not tx.evidence_found(quote, tx.evidence_index(transcript)):
        quote = None
    return {"text": answer, "quote": quote, "lines": tx.evidence_lines(quote, transcript) if quote else []}


# ---------- the service ----------

class LiveSessions:
    """Start, assist and end live sessions. `run_query` is the graph port, `llm` a prompt -> reply
    function, `history` and `open_questions` read the project's memory, `submit` starts the usual
    after-meeting pipeline."""

    def __init__(self, run_query, llm, history, open_questions, submit=None, wrap_llm=None, facts=None, driver=None):
        self.driver = driver
        self.run_query, self.llm, self.wrap_llm = run_query, llm, wrap_llm or llm
        self.history, self.open_questions, self.submit = history, open_questions, submit
        self.facts = facts   # (ctx, text, project) -> tickets and pull requests about the text

    def _facts(self, ctx, text, project):
        if not self.facts or not text.strip():
            return []
        try:
            return self.facts(ctx, text, project) or []
        except Exception as exc:   # no facts is no reason to stop helping
            log.warning("live project facts unavailable: %s", type(exc).__name__)
            return []

    def _load(self, ctx, session_id):
        rows = self.run_query(
            "MATCH (l:LiveSession {uid: $uid, tenant_id: $tenant}) WHERE l.project_key IN $allowed "
            "RETURN l {.*} AS l", uid=session_uid(ctx.tenant_id, session_id), tenant=ctx.tenant_id,
            allowed=list(ctx.allowed_projects))
        if not rows:
            raise MeetingError("live session not found", 404)
        return dict(rows[0]["l"])

    def start(self, ctx, session_id, project, title=None, started_by=None, mode=None):
        wire_project = project.strip() if project else None
        project = (project or "").strip().upper()
        if project not in ctx.allowed_projects:
            raise MeetingError("project is not in the allowed projects", 403)
        self.run_query(
            "MERGE (l:LiveSession {uid: $uid}) "
            "ON CREATE SET l.tenant_id = $tenant, l.project_key = $project, l.session_id = $sid, l.title = $title, "
            "l.started_by = $by, l.started_at = $at, l.status = $live, l.lines_seen = 0, l.suggestions = [], "
            "l.keys = [], l.dismissed = [], l.transcript_mode = $mode, l.wire_project = $wire",
            mode=mode, wire=wire_project,
            uid=session_uid(ctx.tenant_id, session_id), tenant=ctx.tenant_id, project=project, sid=session_id,
            title=(title or "").strip()[:300] or None, by=started_by, at=_now(), live=LIVE)
        return self.view(ctx, session_id)

    def view(self, ctx, session_id):
        s = self._load(ctx, session_id)
        given = [json.loads(x) for x in s.get("suggestions") or []]
        dismissed = set(s.get("dismissed") or [])
        return {"session_id": s["session_id"], "project": s["project_key"], "title": s.get("title"),
                "status": s["status"], "lines_seen": s.get("lines_seen") or 0, "started_at": s.get("started_at"),
                "suggestions": [dict(g, done=g["id"] in dismissed) for g in given],
                "source_id": s.get("source_id"), "wire_project": s.get("wire_project"),
                "evidence_scope_id": s.get("evidence_scope_id"),
                "mode": s.get("transcript_mode"), "processed": s.get("processed", 0),
                "through": s.get("transcript_through")}

    def assist(self, ctx, session_id, transcript, question=None, dismiss=(), *, offset=None, context=()):
        """Read the new lines and return only new help (and the answer to `question`, when asked)."""
        s = self._load(ctx, session_id)
        if s["status"] != LIVE:
            raise MeetingError("this live session has ended", 409)
        transcript = tx.mask_sensitive(transcript or "")
        if dismiss:   # the team asked it or does not need it
            self.run_query("MATCH (l:LiveSession {uid: $uid}) SET l.dismissed = l.dismissed + "
                           "[d IN $ids WHERE NOT d IN l.dismissed]", uid=s["uid"], ids=list(dismiss)[:100])
        if offset is None:
            first, new, before, lines = new_part(transcript, s.get("lines_seen") or 0)
        else:
            # Each final segment is one immutable line, including the last one.
            lines = new = transcript.splitlines() if transcript else []
            first, before = offset + 1, context
        question = tx.clean_text(question, 400)
        # An unchanged tail is context once another segment arrives. A growing
        # partial must still be analyzed, even when its line number is unchanged.
        last = transcript.split("\n")[-1]
        partial = last if last.strip() else None
        if offset is None and new and first == (s.get("lines_seen") or 0) + 1 and new[0] == s.get("partial"):
            before = [*before, new[0]][-CONTEXT_LINES:]
            first, new = first + 1, new[1:]
        fresh = any(line.strip() for line in new)
        if not question and not fresh:
            return {"suggestions": [], "answer": None, "lines_seen": len(lines)}
        new_text = "\n".join(new)
        try:
            requirements = self.history(ctx, (question or "") + " " + new_text, s["project_key"])
            questions = self.open_questions(ctx, s["project_key"])
        except Exception as exc:   # no memory is no reason to stop helping
            log.warning("live memory unavailable: %s", type(exc).__name__)
            requirements, questions = [], []
        ledger = Ledger(s)
        questions = ledger.questions(questions, new)
        local = os.getenv("MEETING_SESSION_PROVIDER", "").strip().lower() == "ollama"
        if local and question and (not fresh or offset is not None) and os.getenv("MEETING_LOCAL_CUES") == "1":
            from syntrace_ai.meetings.live_cues import duration_answer
            direct_answer = duration_answer(question, [cited_text(line) for line in lines])
            if direct_answer:
                answer = answer_text(direct_answer, transcript)
                if answer and answer["quote"] and len(answer["lines"]) == 1:
                    answer["lines"] = [n + (offset or 0) for n in answer["lines"]]
                    return {"suggestions": [], "answer": answer, "lines_seen": len(lines)}
        if local and not question:
            questions = relevant_questions(questions, new)
        refs, memory = memory_block(requirements, questions,
                                    self._facts(ctx, (question or "") + "\n" + new_text, s["project_key"]),
                                    scoped=bool(s.get("evidence_scope_id")))
        template = SESSION_PROMPT
        window = None
        if question and not fresh:
            template = LIVE_QUESTION_PROMPT
        elif local and not question:
            template = LOCAL_SESSION_PROMPT
            if len(new) <= MAX_SUGGESTIONS and all(0 < len(x) <= 240 and not tx.blames_a_person(x) for x in new):
                template = LOCAL_LINES_PROMPT
                window = (new, first, before)
        # Keep an uncertain choice independent from a second speaker's request:
        # a small model can swap the two questions. Other turns share one pass
        # with a required, distinct decision and checked evidence per line.
        speakers = {line.partition(": ")[0] for line in new if ": " in line}
        split = (window and len(new) == len(speakers) == 2 and
                 any(all(_ambiguity(tx.normalize(cited_text(line)))) for line in new))
        # A mixed window is handled by the model as a whole. This avoids losing
        # cross-speaker context or emitting a second classification for a line.
        direct = []
        if window and os.getenv("MEETING_LOCAL_CUES") == "1":
            from syntrace_ai.meetings.live_cues import suggest
            for n, line in enumerate(new):
                cue = suggest(cited_text(line), refs, [*before, *new[:n]])
                if not cue:
                    direct = []
                    break
                direct.append(dict(cue, line=first+n))
        batches = [[line] for line in new] if split and not direct else [new]
        prior, start, decisions = list(before), first, []
        for batch in batches:
            latest = numbered(batch, start)
            if window:
                latest = "\n".join(f"L{start+n}: {line}" for n, line in enumerate(batch))
            prompt = template.format(first=start, last=start + len(batch) - 1, project=s["project_key"],
                                     memory=memory, spoken=SPOKEN_NOTE,
                                     before=numbered(prior, start - len(prior)) or "none",
                                     new=latest or "none", question=question or "none",
                                     limit=min(MAX_SUGGESTIONS, max(1, len(batch))), max=MAX_SUGGESTIONS)
            if window:
                guidance = _guidance(batch, memory)
                if guidance:
                    prompt = prompt.replace("<<<MEMORY", guidance + "<<<MEMORY", 1)
            if direct:
                data = {"suggestions": line_rows(direct, batch, start, prior)}
            elif window and all(housekeeping(line) for line in batch):
                data = {"suggestions": []}
            else:
                data = parse(self.llm(prompt), window=(batch, start, prior) if window else None)
            if fresh:
                ledger.observe(refs, batch, start, data.get("resolved"))
            decisions.extend(data["suggestions"])
            start += len(batch)
            prior = [*prior, *batch][-CONTEXT_LINES:]
        answer = answer_text(data, transcript) if question else None
        if question and not answer:
            raise MeetingError("incomplete live analysis", 503)
        known = set(s.get("keys") or [])
        # Resolve evidence in the current window only. A different paraphrase
        # should not resurrect an earlier turn or resolve to its speaker.
        candidates = decisions if fresh else []
        if local:
            candidates = [r for r in candidates if r["kind"] != "reminder" or r.get("quote") or
                          (isinstance(r.get("ref"), str) and tx.content_words(new_text) &
                           tx.content_words(refs.get(r["ref"], {}).get("text", "")))]
        if fresh and not local and not question:
            from .live_cues import evidence_checks
            candidates = evidence_checks([cited_text(line) for line in new], refs, candidates) + candidates
        found = check(candidates, new_text, refs, known.copy(), prior=before, new=new,
                      first=first, offset=first - 1)
        found = ledger.filter(found, new, first)
        known.update(card["id"] for card in found)
        if offset is not None and answer:
            answer["lines"] = [n + offset for n in answer["lines"]]
        previous = [json.loads(item) for item in s.get("suggestions") or []]
        # Retire completed reminders without hiding the question in other rooms.
        previous = [item for item in previous if item["kind"] != "reminder" or
                    (item.get("ref") or {}).get("uid") not in ledger.closed]
        given = [json.dumps(f, ensure_ascii=False) for f in (previous + found)[-MAX_KEPT:]]
        self.run_query("MATCH (l:LiveSession {uid: $uid}) SET l.lines_seen = $seen, l.suggestions = $given, "
                       "l.keys = $keys, l.updated_at = $at, l.partial = $partial, l.resolutions = $resolutions",
                       uid=s["uid"], seen=len(lines), given=given, keys=sorted(known)[-MAX_KEPT * 2:], at=_now(),
                       partial=partial, resolutions=ledger.dump())
        return {"suggestions": found, "answer": answer, "lines_seen": len(lines)}

    def wrap_up(self, ctx, session_id, transcript, *, offset=None):
        """Before the meeting ends: read it all once and return what is still not covered (only points
        not given before), so the team can ask now."""
        s = self._load(ctx, session_id)
        if s["status"] != LIVE:
            raise MeetingError("this live session has ended", 409)
        transcript = tx.mask_sensitive(transcript or "")
        if not transcript.strip():
            return {"suggestions": []}
        lines = transcript.split("\n")
        try:
            questions = self.open_questions(ctx, s["project_key"])
            requirements = self.history(ctx, transcript[-4000:], s["project_key"])
        except Exception as exc:
            log.warning("live memory unavailable: %s", type(exc).__name__)
            requirements, questions = [], []
        ledger = Ledger(s)
        questions = ledger.questions(questions, [])
        facts = self._facts(ctx, transcript[-4000:], s["project_key"]) if s.get("evidence_scope_id") else ()
        refs, memory = memory_block(requirements, questions, facts, scoped=bool(s.get("evidence_scope_id")))
        given = [json.loads(x) for x in s.get("suggestions") or []]
        if (offset == 0 and os.getenv("MEETING_LOCAL_CUES") == "1"
                and os.getenv("MEETING_SESSION_PROVIDER", "").lower() == "ollama"):
            from syntrace_ai.meetings.live_review import covered
            covered_rows = covered(transcript, given, s.get("dismissed"))
            mentioned = {(g.get("ref") or {}).get("uid") for g in covered_rows or ()}
            if covered_rows and all(r["uid"] in mentioned for r in refs.values()):
                return {"suggestions": []}
        fields = dict(project=s["project_key"], memory=memory, max=MAX_WRAP_UP, spoken=SPOKEN_NOTE,
                      given="\n".join(f"- {g['text']}" for g in given) or "none",
                      transcript=numbered(lines, (offset or 0) + 1)[-WRAP_UP_CHARS:])
        # Route only small local calls through the structured session path. A long
        # call or different model keeps its configured extraction context and quota.
        same_local = all(os.getenv(f"MEETING_{step}_PROVIDER", "").strip().lower() == "ollama"
                         for step in ("SESSION", "EXTRACT")) and (
            (os.getenv("MEETING_SESSION_MODEL") or os.getenv("OLLAMA_CHAT_MODEL")) ==
            (os.getenv("MEETING_EXTRACT_MODEL") or os.getenv("OLLAMA_CHAT_MODEL")))
        compact = LOCAL_WRAP_UP_PROMPT.format(**fields) if same_local else None
        window = None
        if compact and len(compact.encode()) <= 4800 and all(len(x) <= tx.MAX_EVIDENCE_CHARS for x in lines):
            window = (lines, (offset or 0) + 1, [])
            reply = self.llm(compact)
        else:
            reply = self.wrap_llm(WRAP_UP_PROMPT.format(**fields))
        known = set(s.get("keys") or [])
        found = check(parse(reply, window=window)["suggestions"], transcript, refs, known.copy(),
                      limit=MAX_WRAP_UP, first=(offset or 0) + 1, offset=offset or 0)
        found = ledger.filter(found, lines, (offset or 0) + 1)
        known.update(card["id"] for card in found)
        kept = (list(s.get("suggestions") or []) + [json.dumps(f, ensure_ascii=False) for f in found])[-MAX_KEPT:]
        self.run_query("MATCH (l:LiveSession {uid: $uid}) SET l.lines_seen = $seen, l.suggestions = $given, "
                       "l.keys = $keys, l.updated_at = $at",
                       uid=s["uid"], seen=len(lines), given=kept, keys=sorted(known)[-MAX_KEPT * 2:], at=_now())
        return {"suggestions": found}

    def end(self, ctx, session_id, transcript=None, meeting_date=None, created_by=None, *,
            segment_ids=None, capture_incomplete=False):
        """End the session: the questions for the next meeting, and the transcript (when sent) goes to the
        after-meeting pipeline as an online meeting source."""
        s = self._load(ctx, session_id)
        view = self.view(ctx, session_id)
        not_asked = [g for g in view["suggestions"] if g["kind"] in ("ask_client", "missing", "reminder")
                     and not g["done"]]
        try:
            still_open = Ledger(s).questions(self.open_questions(ctx, s["project_key"]), [])
        except Exception as exc:
            log.warning("open questions unavailable: %s", type(exc).__name__)
            still_open = []
        source_id = s.get("source_id")
        if transcript and transcript.strip() and self.submit and not source_id:
            source_id = f"live-{s['session_id']}"[:200]
            metadata = {} if segment_ids is None else dict(segment_ids=segment_ids,
                                                            capture_incomplete=capture_incomplete)
            self.submit(ctx, source_id, s["project_key"], "online", s.get("title"), meeting_date, transcript,
                        created_by=created_by, live_session=True, **metadata)
        self.run_query("MATCH (l:LiveSession {uid: $uid}) SET l.status = $ended, l.ended_at = $at, "
                       "l.source_id = $source", uid=s["uid"], ended=ENDED, at=_now(), source=source_id)
        return {"session_id": s["session_id"], "status": ENDED, "source_id": source_id,
                "next_meeting": {"not_asked": [{"text": g["text"], "quote": g.get("quote"), "kind": g["kind"]}
                                               for g in not_asked],
                                 "open_questions": still_open}}

    def delete(self, ctx, session_id):
        s = self._load(ctx, session_id)
        self.run_query("MATCH (l:LiveSession {uid: $uid, tenant_id:$tenant}) "
                       "OPTIONAL MATCH (l)-[:HAS_OPERATION]->(o:LiveOperation {tenant_id:$tenant}) "
                       "DETACH DELETE o,l", uid=s["uid"], tenant=ctx.tenant_id)
