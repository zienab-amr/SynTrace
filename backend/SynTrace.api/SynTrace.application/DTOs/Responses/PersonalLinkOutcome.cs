namespace SynTrace.Application.DTOs.Responses;

// Outcomes refer only to the consenting employee. Never return another employee's identity.
public sealed record PersonalLinkOutcome(string Status)
{
    public static PersonalLinkOutcome Skipped { get; } = new("skipped");
    public static PersonalLinkOutcome Linked { get; } = new("linked");
    public static PersonalLinkOutcome AlreadyLinked { get; } = new("alreadyLinked");
    public static PersonalLinkOutcome Conflict { get; } = new("conflict");
    public static PersonalLinkOutcome Forbidden { get; } = new("forbidden");
}
