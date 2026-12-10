namespace SynTrace.Infrastructure.Options;

public sealed class AiServiceOptions
{
    public const string SectionName = "AiService";

    public string BaseUrl { get; set; } = string.Empty;
    public string ApiKey { get; set; } = string.Empty;
    public bool EnableSynTraceProjectScope { get; set; }
    // Enable only after the AI service implements the new permissions/scope contract.
    public bool EnableMeetingContract { get; set; }
    // Opt in only after the AI implements the durable operation-status protocol.
    public bool EnableMeetingOperationRecovery { get; set; }
    // New rooms only; never silently change the transcript protocol of a session.
    public bool EnableIncrementalMeetingTranscript { get; set; }
    public int MeetingHistoryCount { get; set; } = 20;
    // Enable only after the internal AI SSE contract is deployed and verified.
    public bool EnableAssistantStreaming { get; set; }
    public int TimeoutSeconds { get; set; } = 90;
}
