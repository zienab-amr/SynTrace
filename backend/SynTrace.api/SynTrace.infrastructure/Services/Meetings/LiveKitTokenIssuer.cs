using System.IdentityModel.Tokens.Jwt;
using System.Text;
using Microsoft.Extensions.Options;
using Microsoft.IdentityModel.Tokens;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Options;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class LiveKitTokenIssuer(IOptions<LiveKitOptions> options) : ILiveKitTokenIssuer
{
    public LiveKitConnection IssueParticipant(string roomName, string participantIdentity, string displayName) =>
        Issue(roomName, participantIdentity, displayName, canPublish: true);

    public LiveKitConnection IssueTranscriptionWorker(string roomName, string participantIdentity) =>
        Issue(roomName, participantIdentity, "Transcription", canPublish: false);

    private LiveKitConnection Issue(string roomName, string identity, string displayName, bool canPublish)
    {
        var config = options.Value;
        if (!config.Enabled ||
            !Uri.TryCreate(config.Url, UriKind.Absolute, out var server) ||
            server.Scheme != "wss" || string.IsNullOrWhiteSpace(server.Host) ||
            !string.IsNullOrEmpty(server.UserInfo) || !string.IsNullOrEmpty(server.Query) ||
            !string.IsNullOrEmpty(server.Fragment) ||
            string.IsNullOrWhiteSpace(config.ApiKey) ||
            string.IsNullOrWhiteSpace(config.ApiSecret) ||
            Encoding.UTF8.GetByteCount(config.ApiSecret) < 32 ||
            config.TokenLifetimeSeconds is < 60 or > 600)
            throw new RequestFailureException(503, "Live meeting media is not configured.");

        if (!ValidIdentifier(roomName) || !ValidIdentifier(identity) ||
            string.IsNullOrWhiteSpace(displayName) || displayName.Length > 200 ||
            displayName.Any(char.IsControl))
            throw new RequestFailureException(400, "Invalid meeting participant or room.");

        var now = DateTimeOffset.UtcNow;
        var expiresAt = now.AddSeconds(config.TokenLifetimeSeconds);
        var payload = new JwtPayload
        {
            ["iss"] = config.ApiKey,
            ["sub"] = identity,
            ["nbf"] = now.AddSeconds(-5).ToUnixTimeSeconds(),
            ["iat"] = now.ToUnixTimeSeconds(),
            ["exp"] = expiresAt.ToUnixTimeSeconds(),
            ["name"] = displayName,
            ["video"] = new Dictionary<string, object>
            {
                ["room"] = roomName,
                ["roomJoin"] = true,
                ["canPublish"] = canPublish,
                ["canSubscribe"] = true,
                ["canPublishData"] = false,
                ["canUpdateOwnMetadata"] = false
            }
        };

        var credentials = new SigningCredentials(
            new SymmetricSecurityKey(Encoding.UTF8.GetBytes(config.ApiSecret)),
            SecurityAlgorithms.HmacSha256);
        var token = new JwtSecurityToken(new JwtHeader(credentials), payload);
        return new LiveKitConnection(config.Url, new JwtSecurityTokenHandler().WriteToken(token), expiresAt);
    }

    private static bool ValidIdentifier(string value) =>
        !string.IsNullOrWhiteSpace(value) && value.Length <= 200 &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.');
}
