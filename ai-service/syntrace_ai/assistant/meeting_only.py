"""Restrict explicit meeting-only questions before routing, splitting or fallback."""
import re

_MEETING = (r"(?:the |approved |our |latest |last |project |client )*"
            r"(?:meetings?(?: (?:notes?|transcripts?|minutes|discussions?|records?))?|"
            r"(?:call )?transcripts?|minutes of (?:the )?meeting)")
_ONLY = re.compile(
    rf"\b(?:only|solely|exclusively|strictly|just) (?:use |using |based on |on |from |in |according to |what was said in )*{_MEETING}\b"
    rf"|\b{_MEETING} (?:only|alone|exclusively)\b"
    rf"|\b(?:use|from|based on|according to) {_MEETING}[, ]+(?:not|without|ignore|exclude) (?:the )?jira\b"
    r"|\b(?:from|using|use|based on|according to) (?:the )?(?:meetings?|transcripts?)[ -]only\b"
    r"|(?:اجتماع(?:ات)?|ميتنج|الميتينج|محضر الاجتماع|meeting(?: notes)?)\s+(?:بس|فقط|لوحده|لوحدها)"
    r"|(?:بس|فقط)\s+(?:من|على)\s+(?:محضر |ملاحظات )?(?:ال)?(?:اجتماع|ميتنج)"
    r"|\b(?:meeting|meetings|meeting notes) (?:bas|bs|fa2at)\b", re.I)


_QUALIFIED = re.compile(
    r"(?:محاضر|محضر|ملاحظات|ملخص|نص|تفريغ)?\s*(?:ال)?(?:اجتماع(?:ات)?|ميتنج)"
    r"(?:\s+(?:ال)?(?:معتمد[هة]?|اخير[هة]?|سابق[هة]?|رسمي[هة]?))*\s+(?:فقط|بس|لوحده[ا]?)\b|"
    r"(?:فقط|بس|حصريا)\s+(?:من|علي)\s+(?:محضر |ملاحظات )?(?:ال)?(?:اجتماع|ميتنج)|"
    r"\b(?:meeting|minutes|transcript)(?: notes)? (?:el )?(?:approved )?(?:bas|bs|fa2at|فقط|بس)\b", re.I)
_RESTRICTED = re.compile(
    r"\b(?:only|solely|exclusively|strictly)\s+(?:(?:use|from|in|using|on|based|the)\s+)*(jira|github)\b|"
    r"\b(jira|github)(?: (?:data|records|activity))? (?:alone|only|exclusively|بس|فقط)\b|"
    r"(?:بس|فقط)\s+من\s+(jira|github)\b", re.I)


def sources(question):
    from .semantic_plan import normalized
    text = normalized(question).translate(str.maketrans("أإآىـ", "اااي "))
    result = {next(v for v in m.groups() if v) for m in _RESTRICTED.finditer(text)}
    if _ONLY.search(text) or _QUALIFIED.search(text):
        result.add("meeting")
    return result


def restrict(ctx, source):
    """Apply the same access ceiling to tools, retrieval and recovery paths."""
    from dataclasses import replace
    jira = source == "jira"
    return replace(ctx, allowed_projects=ctx.allowed_projects if jira else (),
                   jira_projects=ctx.allowed_projects if jira else (),
                   can_read_meetings=False, meeting_projects=(), meeting_knowledge_projects=(),
                   requirements_projects=(), documentation_projects=(),
                   syntrace_projects=() if jira else ctx.syntrace_projects,
                   github_projects=() if jira else ctx.github_projects,
                   allowed_github_binding_ids=() if jira else ctx.allowed_github_binding_ids,
                   can_read_github_activity=not jira and ctx.can_read_github_activity,
                   can_read_github_code=not jira and ctx.can_read_github_code,
                   github_jira_project_bindings=() if jira else ctx.github_jira_project_bindings)


def answer(question, ctx, key_pattern, arabic):
    if "meeting" not in sources(question):
        return None
    from syntrace_ai.meetings import meeting_notes

    def result(en, ar, status="no_results"):
        return dict(status=status, answer=ar if arabic else en, source="meeting", links=[])

    if not getattr(ctx, "can_read_meetings", False):
        return result("I can't access meeting evidence in your scope.",
                      "مش متاح لي أقرأ الاجتماعات بالصلاحيات دي.")
    scope = meeting_notes.meeting_ctx(ctx)
    keys = set(key_pattern.findall(question.upper()))
    if not scope.allowed_projects:
        return result("No meeting projects are accessible.", "مفيش مشاريع اجتماعات متاحة.")
    kinds = ("online",) if re.search(r"transcript|تفريغ", question, re.I) else ("online", "offline")
    try:
        hits = meeting_notes.search_meetings(question, scope, meeting_types=kinds)
    except Exception:
        return result("Meeting search is unavailable. I couldn't verify this from meetings alone.",
                      "البحث في الاجتماعات مش متاح، فمقدرتش أتأكد منها.", "search_unavailable")
    from .evidence_relevance import relevant
    lines = []
    for hit in hits:
        if hit.get("project") not in scope.allowed_projects or hit.get("type") not in kinds:
            continue
        excerpt = " ".join((hit.get("excerpt") or "").split())
        if not excerpt or not keys <= set(key_pattern.findall(excerpt.upper())):
            continue
        # An approved source describes provenance, not the claim being sought.
        claim = re.sub(r"\bapproved (?=meeting|minutes|transcript)", "", question, flags=re.I)
        excerpt = relevant(claim, excerpt, key_pattern, keys)
        if not excerpt:
            continue
        title = hit.get("title") or hit["project"]
        lines.append(f'{title} ({hit.get("date") or hit["project"]}) — “{excerpt}”')
    if not lines:
        return result("I couldn't verify this from the approved meetings available to you.",
                      "مقدرتش أتأكد من الاجتماعات المعتمدة المتاحة ليك.")
    body = "\n".join(lines)
    return result("Approved meeting excerpts\n" + body, "مقتطفات من الاجتماعات المعتمدة\n" + body, "ok")
