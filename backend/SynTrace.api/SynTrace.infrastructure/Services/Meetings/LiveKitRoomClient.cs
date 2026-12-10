using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Options;
using Microsoft.IdentityModel.Tokens;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Options;

namespace SynTrace.Infrastructure.Services.Meetings;

public sealed class LiveKitRoomClient(HttpClient http, IOptions<LiveKitOptions> options) : ILiveKitRoomClient
{
    public async Task<LiveKitMediaRoom> CreateAsync(string roomName, CancellationToken ct)
    {
        ValidateName(roomName);
        // CreateRoom is safe to repeat with the same room name; no recording
        // or dispatch is requested. Empty rooms eventually expire on LiveKit.
        using var response = await SendAsync("CreateRoom",
            new { name = roomName, empty_timeout = 600, departure_timeout = 60 },
            "roomCreate", ct);
        EnsureSuccess(response);
        using var json = await ReadJsonAsync(response, ct);
        return ReadRoom(json.RootElement, roomName);
    }

    public async Task<LiveKitMediaRoom?> FindAsync(string roomName, CancellationToken ct)
    {
        ValidateName(roomName);
        using var response = await SendAsync("ListRooms", new { names = new[] { roomName } },
            "roomList", ct);
        EnsureSuccess(response);
        using var json = await ReadJsonAsync(response, ct);
        if (!json.RootElement.TryGetProperty("rooms", out var rooms))
            return null; // protobuf JSON can omit an empty repeated field.
        if (rooms.ValueKind != JsonValueKind.Array)
            throw new RequestFailureException(502, "Invalid media room response.");
        foreach (var room in rooms.EnumerateArray())
        {
            if (room.TryGetProperty("name", out var name) && name.GetString() == roomName)
                return ReadRoom(room, roomName);
        }
        return null;
    }

    public async Task DeleteAsync(string roomName, CancellationToken ct)
    {
        ValidateName(roomName);
        using var response = await SendAsync("DeleteRoom", new { room = roomName },
            "roomCreate", ct);
        if (response.StatusCode != HttpStatusCode.NotFound)
            EnsureSuccess(response);
    }

    public async Task<IReadOnlyList<string>> ListParticipantIdentitiesAsync(string roomName, CancellationToken ct)
    {
        ValidateName(roomName);
        using var response = await SendAsync("ListParticipants", new { room = roomName }, "roomAdmin", ct, roomName);
        EnsureSuccess(response);
        using var json = await ReadJsonAsync(response, ct);
        if (json.RootElement.ValueKind != JsonValueKind.Object)
            throw new RequestFailureException(502, "Invalid media participant response.");
        if (!json.RootElement.TryGetProperty("participants", out var rows)) return [];
        if (rows.ValueKind != JsonValueKind.Array || rows.GetArrayLength() > 10000)
            throw new RequestFailureException(502, "Invalid media participant response.");
        var identities = new HashSet<string>(StringComparer.Ordinal);
        foreach (var row in rows.EnumerateArray())
        {
            if (row.ValueKind != JsonValueKind.Object || !row.TryGetProperty("identity", out var identity) ||
                identity.ValueKind != JsonValueKind.String || string.IsNullOrWhiteSpace(identity.GetString()) ||
                identity.GetString()!.Length > 200)
                throw new RequestFailureException(502, "Invalid media participant identity.");
            identities.Add(identity.GetString()!);
        }
        return identities.ToArray();
    }

    public async Task RemoveParticipantAsync(string roomName, string participantIdentity, CancellationToken ct)
    {
        ValidateName(roomName);
        if (string.IsNullOrWhiteSpace(participantIdentity) || participantIdentity.Length > 200 ||
            participantIdentity.Any(char.IsControl))
            throw new RequestFailureException(400, "Invalid meeting participant identity.");

        // Explicit Cloud revocation cutoff also works for a participant who
        // already disconnected locally. A new authorized Join can issue a token.
        using var response = await SendAsync("RemoveParticipant",
            new { room = roomName, identity = participantIdentity,
                revoke_token_ts = DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(System.Globalization.CultureInfo.InvariantCulture) },
            "roomAdmin", ct, roomName);
        if (response.StatusCode != HttpStatusCode.NotFound)
            EnsureSuccess(response);
    }

    private async Task<HttpResponseMessage> SendAsync(string method, object body, string grant, CancellationToken ct,
        string? roomName = null)
    {
        var config = options.Value;
        if (!config.Enabled ||
            !Uri.TryCreate(config.Url, UriKind.Absolute, out var server) ||
            server.Scheme != "wss" || string.IsNullOrWhiteSpace(server.Host) ||
            !string.IsNullOrEmpty(server.UserInfo) || !string.IsNullOrEmpty(server.Query) ||
            !string.IsNullOrEmpty(server.Fragment) || server.AbsolutePath != "/" ||
            string.IsNullOrWhiteSpace(config.ApiKey) || string.IsNullOrWhiteSpace(config.ApiSecret) ||
            Encoding.UTF8.GetByteCount(config.ApiSecret) < 32)
            throw new RequestFailureException(503, "Live meeting media is not configured.");

        var endpoint = new UriBuilder(server)
        {
            Scheme = "https",
            Port = server.IsDefaultPort ? -1 : server.Port,
            Path = $"/twirp/livekit.RoomService/{method}"
        }.Uri;
        var now = DateTimeOffset.UtcNow;
        var video = new Dictionary<string, object> { [grant] = true };
        if (roomName is not null) video["room"] = roomName;
        var payload = new JwtPayload
        {
            ["iss"] = config.ApiKey,
            ["nbf"] = now.AddSeconds(-5).ToUnixTimeSeconds(),
            ["iat"] = now.ToUnixTimeSeconds(),
            ["exp"] = now.AddSeconds(60).ToUnixTimeSeconds(),
            ["video"] = video
        };
        var credentials = new SigningCredentials(
            new SymmetricSecurityKey(Encoding.UTF8.GetBytes(config.ApiSecret)),
            SecurityAlgorithms.HmacSha256);
        var token = new JwtSecurityTokenHandler().WriteToken(new JwtSecurityToken(new JwtHeader(credentials), payload));

        using var request = new HttpRequestMessage(HttpMethod.Post, endpoint)
        {
            Content = JsonContent.Create(body)
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        try
        {
            return await http.SendAsync(request, ct);
        }
        catch (HttpRequestException)
        {
            throw new RequestFailureException(503, "Live meeting media service is unavailable.");
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new RequestFailureException(504, "Live meeting media service timed out.");
        }
    }

    private static async Task<JsonDocument> ReadJsonAsync(HttpResponseMessage response, CancellationToken ct)
    {
        try
        {
            await using var stream = await response.Content.ReadAsStreamAsync(ct);
            return await JsonDocument.ParseAsync(stream, cancellationToken: ct);
        }
        catch (JsonException)
        {
            throw new RequestFailureException(502, "Invalid media room response.");
        }
    }

    private static LiveKitMediaRoom ReadRoom(JsonElement room, string expectedName)
    {
        if (room.ValueKind != JsonValueKind.Object ||
            !room.TryGetProperty("name", out var name) || name.ValueKind != JsonValueKind.String ||
            name.GetString() != expectedName ||
            !room.TryGetProperty("sid", out var sid) || sid.ValueKind != JsonValueKind.String ||
            string.IsNullOrWhiteSpace(sid.GetString()) || sid.GetString()!.Length > 200)
            throw new RequestFailureException(502, "Invalid media room response.");
        return new(sid.GetString()!, expectedName);
    }

    private static void EnsureSuccess(HttpResponseMessage response)
    {
        if (!response.IsSuccessStatusCode)
            throw new RequestFailureException(
                response.StatusCode == HttpStatusCode.TooManyRequests ? 503 : 502,
                "Live meeting media operation failed.");
    }

    private static void ValidateName(string name)
    {
        if (name is null || !name.StartsWith("syntrace-", StringComparison.Ordinal) ||
            !Guid.TryParseExact(name[9..], "N", out _))
            throw new RequestFailureException(400, "Invalid media room name.");
    }
}
