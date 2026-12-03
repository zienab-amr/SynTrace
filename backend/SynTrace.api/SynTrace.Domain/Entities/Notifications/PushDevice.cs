namespace SynTrace.Domain.Entities.Notifications;

public sealed class PushDevice
{
    public string TokenHash { get; set; } = null!;
    public string CompanyId { get; set; } = null!;
    public string EmployeeId { get; set; } = null!;
    public string RefreshTokenId { get; set; } = null!;
    public string SessionVersion { get; set; } = null!;
    public string RegistrationId { get; set; } = null!;
    public string Platform { get; set; } = null!;
    public string ProtectedToken { get; set; } = null!;
    public DateTime UpdatedAtUtc { get; set; }
    public bool Enabled { get; set; }
}

public sealed class PushDelivery
{
    public string Id { get; set; } = null!;
    public string NotificationId { get; set; } = null!;
    public string TokenHash { get; set; } = null!;
    public string RegistrationId { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; }
    public DateTime NextAttemptAtUtc { get; set; }
    public int Attempts { get; set; }
    public string? LeaseId { get; set; }
    public DateTime? LeaseUntilUtc { get; set; }
    public string? Outcome { get; set; }
}
