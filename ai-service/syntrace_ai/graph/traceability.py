"""Requirement traceability vocabulary shared by graph schema setup and Jarvis.

The public graph gateway does not expose these SQL-owned projections. Their
worker uses a separate version label because KnowledgeEvidence is recreated
on publication. Both writers share the stable TraceRequirement root.
"""
# Stable entity identity is distinct from the approval of a particular version.
# Execution identity preserves history even when the latest outcome changes.
IDENTITIES = {
    "TraceRequirement": ("tenant_id", "requirement_id"),
    "TraceRequirementVersion": ("tenant_id", "requirement_id", "source_id", "source_version", "evidence_id"),
    "TraceSnapshotVersion": ("tenant_id", "requirement_id", "source_id", "source_version", "evidence_id"),
    "TraceabilityCheckpoint": ("tenant_id",),
    "RequirementJiraLink": ("tenant_id", "link_id"),
    "RequirementGitHubLink": ("tenant_id", "link_id"),
    "RequirementTestCase": ("tenant_id", "test_case_id"),
    "RequirementTestExecution": ("tenant_id", "execution_id"),
    "RequirementDefectLink": ("tenant_id", "link_id"),
    "RequirementImpactItem": ("tenant_id", "requirement_id", "evidence_id", "source_version",
                              "target_kind", "target_scope", "target_id", "reason"),
    "RequirementDeliveryDecision": ("tenant_id", "decision_id"),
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
Distinguish implementation evidence, reported testing, readiness for review, acceptance and deployment.
A test case is a plan. Report its latest execution for this evidence version (passed, failed or blocked);
identify older executions as history. Manual outcomes are reported; automated verification requires CI evidence.
For defects distinguish open, closed in Jira, pending retest, reported passed/failed retest and changed version.
Closing a bug or merging a PR establishes neither a fix verified by retest nor delivery.
A changed requirement version or GitHub version can require review. State whether the requirement, GitHub item,
both revisions, or the confirmation pair changed only if the backend supplies that reason. A review candidate
does not establish that code changes are necessary. Label model-suggested impact explicitly. With partial
synchronization or restricted visibility, describe what was visible and leave total impact unknown.
Only current authorized reviewer acceptance against the matching evidence fingerprint supports acceptedByReviewer.
Manual reviewer attestation is distinct from production deployment. If the tools have no synchronized SQL
traceability records, explain which evidence is missing; do not infer a requirement status from Jira or GitHub."""

# These questions require reviewer-owned SQL records. Until that feed exists,
# ordinary Jira and GitHub retrieval cannot settle them.
def verification_answer(question):
    import re
    text = question.casefold()
    if not re.search(r"\brequirements?\b|\bمتطلب|المتطلب|ريكوايرمنت", text):
        return None
    arabic = bool(re.search(r"[\u0600-\u06ff]", text))
    categories = (
        (r"impact analysis|change impact|impacted|affected by|تأثير|تأثر",
         "Change impact needs the backend comparison of the two published versions. I cannot verify the review candidates or the full impact from the visible evidence.",
         "تحديد التأثير محتاج مقارنة النسختين المنشورتين في الباك. الأدلة المتاحة هنا مش كفاية لتأكيد العناصر اللي محتاجة مراجعة أو حجم التأثير."),
        (r"retest|defect|إعادة اختبار|اعادة اختبار|عيوب",
         "Checking a defect requires its confirmed link and latest retest for this requirement version. A closed Jira bug alone cannot confirm a fix.",
         "تأكيد إصلاح العيب محتاج رابط معتمد وآخر إعادة اختبار لنفس نسخة المتطلب. إغلاق الـbug في Jira لوحده مش كفاية."),
        (r"deploy|production|deliver|reviewer accept|ready for review|اتسلم|تسليم|اتنشر|الإنتاج|الانتاج",
         "I cannot verify delivery from the available records. Reviewer acceptance needs a decision matching the current evidence fingerprint. Production deployment requires separate deployment evidence.",
         "مش قادر أؤكد التسليم من السجلات المتاحة. قبول المراجع لازم يطابق بصمة الأدلة الحالية، والنشر على الإنتاج محتاج دليل نشر مستقل."),
        (r"test execution|test case|tested|passed.*test|tests? pass|اختبار|اتجرب",
         "Verifying testing needs the latest execution of each test case for the current evidence version. A manually reported pass and a CI-verified pass are distinct. I cannot verify an outcome here.",
         "تأكيد الاختبار محتاج آخر تشغيل لكل حالة اختبار مرتبطة بنسخة المتطلب الحالية. النجاح المسجل يدويًا له مصدر مختلف عن تحقق الـCI، والنتيجة مش مؤكدة هنا."),
        (r"confirmed.*(?:commit|pull request|code file)|(?:commit|pull request|code file).*confirmed|رابط مؤكد|علاقة مؤكدة",
         "Confirming implementation requires a reviewed link for the current requirement, repository binding and GitHub item versions. A ticket key can suggest a candidate link only.",
         "تأكيد التنفيذ محتاج رابط راجعه شخص مخوّل لنفس نسخة المتطلب ونسخة عنصر GitHub والـbinding الحالي. مفتاح التذكرة لوحده بيدل على رابط محتمل."),
    )
    for pattern, english, translation in categories:
        if re.search(pattern, text):
            return {"status": "no_results", "answer": translation if arabic else english,
                    "links": [], "source": "traceability"}
    # Direct verification questions need SQL-owned records, not activity inference.
    direct_en = re.fullmatch(
        r"(?:is|are|was|were|has|have)\s+(?:the\s+)?requirements?(?:\s+[^?؟\r\n]+?)?\s+"
        r"(?:been\s+)?(?:fully\s+)?(?:implemented|verified|done|completed|finished)\s*[?.]?",
        text.strip())
    direct_ar = re.fullmatch(
        r"هل\s+(?:ال)?متطلب(?:ات)?(?:\s+[^?؟\r\n]+?)?\s+"
        r"(?:اتنفذ|اتنفّذ|تم تنفيذها?|خلص|اكتمل|اتأكد|تم التحقق منه)\s*[؟?]?", text.strip())
    if direct_en or direct_ar:
        return {"status": "no_results", "source": "traceability", "links": [],
                "answer": ("مش قادر أؤكد اكتمال التنفيذ أو التحقق من المتطلب من الأدلة المتاحة. "
                           "محتاج سجلات الباك المعتمدة لنفس نسخة المتطلب والأدلة الحالية."
                           if arabic else "I cannot verify requirement implementation or completion from the available evidence. "
                           "Current authorized backend confirmation and verification records for this requirement version are required.")}
    return None
