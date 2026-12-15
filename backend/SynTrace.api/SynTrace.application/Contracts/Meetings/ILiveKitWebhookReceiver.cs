namespace SynTrace.Application.Contracts.Meetings;

public interface ILiveKitWebhookReceiver
{
    Task ReceiveAsync(byte[] body, string? authorization, CancellationToken ct);
}
