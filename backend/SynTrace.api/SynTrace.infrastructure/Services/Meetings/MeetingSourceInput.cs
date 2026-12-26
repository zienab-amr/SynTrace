using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;

namespace SynTrace.Infrastructure.Services.Meetings;

internal static class MeetingSourceInput
{
    private const int MaxPdfBytes = 10 * 1024 * 1024;
    private const int MaxPdfBase64 = ((MaxPdfBytes + 2) / 3) * 4;

    internal static void Validate(CreateMeetingRequest input)
    {
        if (input.PdfKind is not null &&
            (input.SourceType != "pdf" || input.PdfKind is not ("transcript" or "client_document")))
            throw new RequestFailureException(400, "Invalid PDF type.");
        if (input.SourceType == "pdf")
        {
            if (string.IsNullOrWhiteSpace(input.PdfBase64) || !string.IsNullOrWhiteSpace(input.Text))
                throw new RequestFailureException(400, "A PDF source requires pdfBase64 only.");
            if (input.PdfBase64.Length > MaxPdfBase64)
                throw new RequestFailureException(413, "Choose a PDF up to 10 MiB.");
            if (!System.Buffers.Text.Base64.IsValid(input.PdfBase64, out var size) ||
                !input.PdfBase64.StartsWith("JVBERi0", StringComparison.Ordinal))
                throw new RequestFailureException(400, "Choose a valid PDF file.");
            if (size > MaxPdfBytes)
                throw new RequestFailureException(413, "Choose a PDF up to 10 MiB.");
        }
        else if (string.IsNullOrWhiteSpace(input.Text) || !string.IsNullOrWhiteSpace(input.PdfBase64))
            throw new RequestFailureException(400, "A text source requires text only.");
    }
}
