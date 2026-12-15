using System.ComponentModel.DataAnnotations;
namespace SynTrace.Application.DTOs.Requests;

public sealed record RegisterPushDeviceRequest(
    [property: Required, StringLength(4096, MinimumLength = 16)] string Token,
    [property: Required, StringLength(16)] string Platform,
    [property: Required, StringLength(128, MinimumLength = 64)] string RefreshToken);
public sealed record UnregisterPushDeviceRequest(
    [property: Required, StringLength(64)] string DeviceId);
