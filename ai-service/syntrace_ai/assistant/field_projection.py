"""Scoped Jira field projections and explicit, directed issue links."""
import re

from . import cancel
from syntrace_ai.graph import query_engine as graph

_FIELDS = {
    "status": r"status|وحالتها|حالتها|حالة",
    "owner": r"assignee|owner|assigned to|owns|ماسك|المسؤول",
    "created": r"creation|created|opened|open|اتفتحت",
    "resolved": r"resolution|resolved|اتحلت",
}
_FIELD = re.compile(r"\b(?:" + "|".join(f"(?P<{k}>{v})" for k,v in _FIELDS.items()) + r")\b")
_FILLER = re.compile(r"\b(?:please|give|tell|show|list|me|the|current|of|for|when|was|is|are|and|"
                     r"on|did|what|who|dates?|times?|it|ticket|issue|مين|ايه|إيه|و)\b")
_LINK = re.compile(
    r"(?:(?:which|what) (?:issues?|tickets?|tasks?)? ?(?:(?P<aux>does|do|is|are) )?"
    r"(?P<first>@ )?(?P<verb>duplicates?|duplicated by|depends? on|dependent on)"
    r"(?P<last> @)?)")


def _links(match, key, ctx, root):
    if bool(match["first"]) == bool(match["last"]):
        return None
    duplicate = match["verb"].startswith("duplicat")
    types = {"DUPLICATES"} if duplicate else {"DEPENDS", "DEPENDS_ON"}
    outgoing = bool(match["first"]) != (match["verb"] == "duplicated by")
    if match["last"] and match["aux"] == "does":
        return None
    rows = graph.get_all_relations(key, ctx)
    lines, links = [], [dict(key=key,url=root["url"])]
    incomplete = dict(status="ok",source="partial",links=[],
                      answer="I can't verify the complete set of requested links in your scope.")
    if rows is None or len(rows) >= graph.MAX_RESULTS:
        return incomplete
    for row in rows:
        cancel.check()
        if row.get("relation") not in types:
            continue
        if type(row.get("outgoing")) is not bool:
            return incomplete
        if row["outgoing"] != outgoing:
            continue
        other = row.get("key")
        if (row.get("restricted") or row.get("incomplete") or not other or other == key or
                not row.get("url") or other.rsplit("-",1)[0] not in ctx.allowed_projects):
            return incomplete
        a,b = (key,other) if outgoing else (other,key)
        line = f"{a} duplicates {b}." if duplicate else f"{a} depends on {b}."
        if line not in lines:
            lines.append(line)
            links.append(dict(key=other,url=row["url"]))
    if not lines:
        lines.append(f"No matching links in that direction were recorded for {key} in your scope.")
    return dict(status="ok",source="graph_query",links=links,answer="\n".join(lines))


def answer(text,key,ctx,ar):
    relation = _LINK.fullmatch(text)
    fields = {m.lastgroup for m in _FIELD.finditer(text)}
    from . import temporal_plan
    temporal = temporal_plan.plan(text) if not relation else None
    if not relation and not temporal:
        if fields not in ({"created","resolved"},{"owner","status"}):
            return None
        if _FILLER.sub(" ",_FIELD.sub(" ",text)).strip(" ,@?؟.،!"):
            return None
        if "created" in fields and not re.search(r"\b(?:dates?|when|times?|created)\b",text):
            return None
    cancel.check()
    card = graph.get_workitem_card(key,ctx)
    if not card or card.get("key") != key or not card.get("url") or card.get("project") not in ctx.allowed_projects:
        return None
    if relation:
        return _links(relation,key,ctx,card)
    if temporal:
        return dict(status="ok", source="graph_query", links=[dict(key=key, url=card["url"])],
                    answer=temporal_plan.render(temporal, card, ar))
    missing = "غير مسجل" if ar else "not recorded"
    if "created" in fields:
        values = [("تاريخ الإنشاء" if ar else "Created",card.get("created")),
                  ("تاريخ الحل" if ar else "Resolved",card.get("resolved"))]
    else:
        values = [("الحالة" if ar else "Status",card.get("status")),
                  ("المسؤول" if ar else "Assignee",card.get("assignee"))]
    return dict(status="ok",source="graph_query",links=[dict(key=key,url=card["url"])],
                answer=key+" · "+" · ".join(f"{label}: {value or missing}" for label,value in values))
