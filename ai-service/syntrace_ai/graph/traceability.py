"""Requirement traceability vocabulary shared by graph schema setup and Jarvis.

The public graph gateway does not expose these SQL-owned projections. Their
population requires a backend change feed with revocations and revision order.
"""
# Stable entity identity is distinct from the approval of a particular version.
# Execution identity preserves history even when the latest outcome changes.
IDENTITIES = {
    "TraceRequirement": ("tenant_id", "requirement_id"),
    "TraceRequirementVersion": ("tenant_id", "requirement_id", "source_id", "source_version", "evidence_id"),
    "RequirementGitHubLink": ("tenant_id", "link_id"),
}


def schema_statements():
    for label, fields in IDENTITIES.items():
        properties = ", ".join("n." + key for key in fields)
        yield (f"CREATE CONSTRAINT {label.lower()}_identity IF NOT EXISTS "
               f"FOR (n:{label}) REQUIRE ({properties}) IS UNIQUE")


EVIDENCE_RULES = """For questions about requirement traceability, use only evidence actually returned for the
authorized current project, published requirement evidence ID and source version.
A Jira key in a commit, text similarity or an epic's children can suggest a link. Call it confirmed only when
the backend explicitly confirmed the requirement/evidence, binding, entity and GitHub version together.
Revoked bindings cannot provide evidence. Code files need code scope and PRs/commits need activity scope.
If SQL traceability records are unavailable, explain which evidence is missing; do not infer a requirement status from Jira or GitHub."""

# These questions require reviewer-owned SQL records. Until that feed exists,
# ordinary Jira and GitHub retrieval cannot settle them.
def verification_answer(question):
    import re
    text = question.casefold()
    if not re.search(r"\brequirements?\b|\bمتطلب|المتطلب|ريكوايرمنت", text):
        return None
    arabic = bool(re.search(r"[\u0600-\u06ff]", text))
    categories = (
        (r"confirmed.*(?:commit|pull request|code file)|(?:commit|pull request|code file).*confirmed|رابط مؤكد|علاقة مؤكدة",
         "Confirming implementation requires a reviewed link for the current requirement, repository binding and GitHub item versions. A ticket key can suggest a candidate link only.",
         "تأكيد التنفيذ محتاج رابط راجعه شخص مخوّل لنفس نسخة المتطلب ونسخة عنصر GitHub والـbinding الحالي. مفتاح التذكرة لوحده بيدل على رابط محتمل."),
    )
    for pattern, english, translation in categories:
        if re.search(pattern, text):
            return {"status": "no_results", "answer": translation if arabic else english,
                    "links": [], "source": "traceability"}
    return None
