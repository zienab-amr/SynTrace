using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

// This is a replaceable wizard draft, not an employee-creation or integration request.
public sealed record SaveOrganizationOnboardingRequest(
    [property: Required, StringLength(32)] string Revision,
    [property: Required, Range(0, 4)] int? CurrentStep,
    [property: StringLength(120)] string? Industry,
    [property: StringLength(32)] string? TeamSize);

public sealed record FinishOrganizationOnboardingRequest(
    [property: Required, StringLength(32)] string Revision,
    [property: Required, StringLength(16)] string Status);
