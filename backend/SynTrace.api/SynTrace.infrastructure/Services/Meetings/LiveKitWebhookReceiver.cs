using System.Data;
using System.IdentityModel.Tokens.Jwt;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Microsoft.IdentityModel.Tokens;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class LiveKitWebhookReceiver(
    SynTraceDbContext db, IOptions<LiveKitOptions> options) : ILiveKitWebhookReceiver
{
    public async Task ReceiveAsync(byte[] body, string? authorization, CancellationToken ct)
    {
        Verify(body, authorization);
        JsonDocument document;
        try { document = JsonDocument.Parse(body); }
        catch (JsonException) { throw Invalid(); }
        using (document)
        {
            var root = document.RootElement;
            var kind = RequiredString(root, "event", 100);
            _ = RequiredString(root, "id", 200);
            if (kind is not ("room_started" or "room_finished" or "participant_joined" or "participant_left"
                or "participant_connection_aborted"))
                return;

            var at = ReadTime(root);
            if (!root.TryGetProperty("room", out var remoteRoom))
                throw Invalid();
            var name = RequiredString(remoteRoom, "name", 200);
            var sid = RequiredString(remoteRoom, "sid", 200);

            // The authenticated provider has no employee JWT. Resolve the
            // globally unique server-generated room name AND exact stored SID,
            // then scope every other query to its persisted company and room.
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var room = await db.MeetingRooms.IgnoreQueryFilters()
                .SingleOrDefaultAsync(x => x.MediaRoomName == name && x.MediaRoomSid == sid, ct);
            if (room is null || at < room.CreatedAtUtc.AddMinutes(-2))
            {
                await tx.CommitAsync(ct);
                return;
            }

            if (kind == "room_finished")
            {
                if (room.Status is MeetingRoomStatus.Active or MeetingRoomStatus.Ending)
                {
                    var endedAt = room.StartedAtUtc is DateTime start && at < start ? start : at;
                    room.Status = MeetingRoomStatus.Ended;
                    room.EndedAtUtc = endedAt;
                    if (room.ProcessingStatus == MeetingProcessingStatus.Running)
                        room.ProcessingStatus = MeetingProcessingStatus.Finalizing;

                    var invitations = await db.MeetingInvitations.IgnoreQueryFilters()
                        .Where(x => x.CompanyId == room.CompanyId && x.MeetingRoomId == room.Id &&
                            x.RevokedAtUtc == null).ToListAsync(ct);
                    foreach (var invite in invitations) invite.RevokedAtUtc = endedAt;

                    var participants = await db.MeetingParticipants.IgnoreQueryFilters()
                        .Where(x => x.CompanyId == room.CompanyId && x.MeetingRoomId == room.Id &&
                            x.FirstJoinedAtUtc != null).ToListAsync(ct);
                    foreach (var participant in participants)
                        if (participant.LastLeftAtUtc is null || participant.LastLeftAtUtc < endedAt)
                            participant.LastLeftAtUtc = endedAt;
                }
            }
            else if (kind is "participant_joined" or "participant_left")
            {
                if (!root.TryGetProperty("participant", out var remoteParticipant))
                    throw Invalid();
                var identity = RequiredString(remoteParticipant, "identity", 200);
                var participant = await db.MeetingParticipants.IgnoreQueryFilters().SingleOrDefaultAsync(x =>
                    x.CompanyId == room.CompanyId && x.MeetingRoomId == room.Id && x.MediaIdentity == identity, ct);

                if (participant is not null &&
                    room.Status is (MeetingRoomStatus.Active or MeetingRoomStatus.Ending or MeetingRoomStatus.Ended) &&
                    (room.EndedAtUtc is null || at <= room.EndedAtUtc.Value.AddSeconds(1)))
                {
                    // These are historical first-join / last-leave timestamps,
                    // not a live-presence flag. Min/max updates are idempotent
                    // even when deliveries repeat or arrive out of order.
                    if (kind == "participant_joined")
                    {
                        if (participant.FirstJoinedAtUtc is null || at < participant.FirstJoinedAtUtc)
                            participant.FirstJoinedAtUtc = at;
                        if (room.EndedAtUtc is DateTime ended &&
                            (participant.LastLeftAtUtc is null || participant.LastLeftAtUtc < ended))
                            participant.LastLeftAtUtc = ended;
                    }
                    else if (participant.LastLeftAtUtc is null || at > participant.LastLeftAtUtc)
                        participant.LastLeftAtUtc = at;
                }
            }
            // room_started is observational (Start already records the
            // provider SID). An aborted connection is not proof that a
            // previously active participant disconnected.
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }
    }

    private void Verify(byte[] body, string? authorization)
    {
        var config = options.Value;
        if (!config.Enabled || string.IsNullOrWhiteSpace(config.ApiKey) ||
            string.IsNullOrWhiteSpace(config.ApiSecret) || Encoding.UTF8.GetByteCount(config.ApiSecret) < 32)
            throw new RequestFailureException(503, "Live meeting media is not configured.");
        if (string.IsNullOrWhiteSpace(authorization) || authorization.Length > 8192)
            throw Unauthorized();

        var token = authorization.Trim();
        if (token.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
            token = token[7..].Trim();

        try
        {
            var handler = new JwtSecurityTokenHandler { MapInboundClaims = false };
            handler.ValidateToken(token, new TokenValidationParameters
            {
                RequireSignedTokens = true,
                ValidateIssuerSigningKey = true,
                IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(config.ApiSecret)),
                ValidateIssuer = true,
                ValidIssuer = config.ApiKey,
                ValidateAudience = false,
                ValidateLifetime = true,
                RequireExpirationTime = true,
                ClockSkew = TimeSpan.FromSeconds(30),
                ValidAlgorithms = [SecurityAlgorithms.HmacSha256]
            }, out var validated);

            if (validated is not JwtSecurityToken jwt ||
                !jwt.Payload.TryGetValue("sha256", out var digest) || digest is not string expected)
                throw Unauthorized();
            var hash = Convert.FromBase64String(expected);
            if (!CryptographicOperations.FixedTimeEquals(hash, SHA256.HashData(body)))
                throw Unauthorized();
        }
        catch (Exception ex) when (ex is SecurityTokenException or ArgumentException or FormatException)
        {
            throw Unauthorized();
        }
    }

    private static string RequiredString(JsonElement value, string key, int max)
    {
        if (value.ValueKind != JsonValueKind.Object || !value.TryGetProperty(key, out var prop) ||
            prop.ValueKind != JsonValueKind.String)
            throw Invalid();
        var text = prop.GetString();
        if (string.IsNullOrWhiteSpace(text) || text.Length > max || text.Any(char.IsControl))
            throw Invalid();
        return text;
    }

    private static DateTime ReadTime(JsonElement value)
    {
        if (!value.TryGetProperty("createdAt", out var prop))
            throw Invalid();
        long seconds;
        if (prop.ValueKind == JsonValueKind.Number)
        {
            if (!prop.TryGetInt64(out seconds)) throw Invalid();
        }
        else if (prop.ValueKind != JsonValueKind.String ||
            !long.TryParse(prop.GetString(), System.Globalization.NumberStyles.None,
                System.Globalization.CultureInfo.InvariantCulture, out seconds))
            throw Invalid();

        if (seconds <= 0 || seconds > DateTimeOffset.UtcNow.AddMinutes(2).ToUnixTimeSeconds())
            throw Invalid();
        return DateTimeOffset.FromUnixTimeSeconds(seconds).UtcDateTime;
    }

    private static RequestFailureException Invalid() => new(400, "Invalid LiveKit webhook.");
    private static RequestFailureException Unauthorized() => new(401, "Invalid LiveKit webhook signature.");
}
