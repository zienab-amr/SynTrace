using System.ComponentModel.DataAnnotations;
namespace SynTrace.Application.DTOs.Requests;

public sealed record RegisterPushDeviceRequest(
    [param: Required, StringLength(4096, MinimumLength = 16)] string Token,
    [param: Required, StringLength(16)] string Platform,
    [param: Required, StringLength(128, MinimumLength = 64)] string RefreshToken);
public sealed record UnregisterPushDeviceRequest(
    [param: Required, StringLength(64)] string DeviceId);
