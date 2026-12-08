namespace SynTrace.Infrastructure.Options;

public sealed class LiveKitOptions
{
    public const string SectionName = "LiveKit";

    public bool Enabled { get; set; }
    public string Url { get; set; } = string.Empty;
    public string ApiKey { get; set; } = string.Empty;
    public string ApiSecret { get; set; } = string.Empty;
    public int TokenLifetimeSeconds { get; set; } = 300;
}
