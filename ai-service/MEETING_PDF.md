# Meeting PDF intake

Choose Online meeting or Offline meeting, then Analyze a meeting and PDF. Select the project, date, title and document type. The online form defaults to Meeting transcript and the offline form to Client document. Either setting is available in both forms.

## Request and review

Flutter posts a single source to the existing meetings endpoint. The backend enforces project access and meeting permissions before forwarding the source. Use sourceType `pdf`, the raw Base64 in `pdfBase64`, and `pdfKind` set to `client_document` or `transcript`. Omit text. Old uploads without a kind retain the client document behavior.

The service extracts and masks text before saving it. Neo4j holds masked text and page references. SQL Server holds the unmodified original, including sensitive data. The worker reads the saved text with the corresponding transcript or document instructions. Review responses include `pdfKind`, `pageCount`, `ocrPages`, `unreadablePages` and, where located, `items[].evidencePages`. Pages are counted from 1, including blank pages. Page references come from matched text and can point to the first occurrence of repeated wording. Check the original before approval. A PDF upload grants no new rights to approve or publish to Jira. Export after approval is separate.

## Original and evidence

The SQL row uses the generated source ID, company and project. A validation rejection removes the staged bytes. On an uncertain outcome the backend checks the scoped graph source after ten minutes and requires two successful absence confirmations at least ten minutes apart before deleting an original. Deleting the meeting removes its original. Company deletion cascades. Avoid direct source deletion in Neo4j. SQL and Neo4j do not share a transaction. Reconcile by source ID if a connection fails between writes. Apply sensitive file retention and backup controls.

Meeting detail returns hasOriginalPdf for PDFs. Access requires project membership or equivalent scope, Meetings.ExportPdf and Meetings.ReadPending or Meetings.ReadApproved according to status. Older uploads without bytes retain page numbers only. GET /api/meetings/{id}/original.pdf returns the original. GET /api/meetings/{id}/original/pages/{number} returns a no-store PNG rendered by the private AI service without OCR or model calls. Both are separate from the approved requirements PDF.

## Limits and deployment

- Each PDF can contain up to 10 MiB, 100 pages and 12 pages needing OCR. The existing default text ceiling is 150,000 characters. Reading has a 65-second wall timeout. Preview rendering has 25 seconds. Each process permits one active reader and up to two callers waiting at most four seconds. Large scans may need splitting.
- PDFium reads embedded text. Pages with an image and fewer than 20 extracted characters use Tesseract with Arabic and English data. Images on pages with a substantial text layer are not separately interpreted. Tables, multi-column ordering, handwriting and diagrams require manual checking. Encrypted files must be unlocked before upload.
- Rebuild and deploy the AI image, backend and Flutter together. The AI Dockerfile installs both language packs. Outside Docker install the Python requirements and point TESSDATA_PREFIX at the directory containing ara.traineddata and eng.traineddata. No paid OCR key is required. Keep the existing meeting feature flag and permission checks. Apply the MeetingOriginalPdfs migration before enabling uploads and redeploy the web client.
- Keep knowledge library uploads separate. These changes apply to meeting analysis only.
- Run `python -m pytest -q tests/test_meeting_pdf_input.py` from ai-service. Enable Neo4j integration only on a disposable test database. From mobile run `flutter test test/features/meetings`.

## Staging check

Use a synthetic PDF with a text page and a scanned page. Confirm both form variants, reviewer access, correct page references, OCR warning and masking. Try an unauthorized project, a damaged PDF, a replacement and a file over the size limit. Verify review, approval and export with permitted accounts. Do not use a real client document for the smoke test.

## Recovery

Apply the RecoverMeetingOriginalPdf migration before starting the new API. SQL stores the original before submission. If an upload or deletion loses its acknowledgement, the API checks up to 20 pending records each minute. It waits ten minutes before the first check and between retries. Only two explicit absence results matching company, project and source allow background deletion. A successful presence check clears the pending marker. HTTP errors, timeouts and mismatched replies retain the file. Reconciliation needs the meeting contract and internal API key. Existing unmarked rows are never swept.

From the repository root, run `dotnet run --project backend/tests/MeetingPdfChecks` for the local recovery checks. Use a disposable graph for integration. The trace-integration CI job initializes constraints and runs a temporary SQL Server with the real migrations and the internal traceability controllers. It verifies publication, replay and withdrawal. GitHub retrieval quality is a separate benchmark. Set GITHUB_LAB_DIR only when the corresponding repositories have been indexed in that lab with the same embedding model.
