using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

// This is a replaceable wizard draft, not an employee-creation or integration request.
public sealed record SaveOrganizationOnboardingRequest(
    [param: Required, StringLength(32)] string Revision,
    [param: Required, Range(0, 4)] int? CurrentStep,
    [param: StringLength(120)] string? Industry,
    [param: StringLength(32)] string? TeamSize);

public sealed record FinishOrganizationOnboardingRequest(
    [param: Required, StringLength(32)] string Revision,
    [param: Required, StringLength(16)] string Status);
