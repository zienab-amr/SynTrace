using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;

namespace SynTrace.Infrastructure.Services.Meetings;

internal static class MeetingConsent
{
    internal static MeetingConsentResponse Apply(MeetingParticipant participant, bool consent)
    {
        var now = DateTime.UtcNow;
        if (consent && (participant.TranscriptionConsentAtUtc is null || participant.TranscriptionConsentWithdrawnAtUtc is not null))
        {
            participant.TranscriptionConsentAtUtc = now;
            participant.TranscriptionConsentWithdrawnAtUtc = null;
        }
        else if (!consent && participant.TranscriptionConsentWithdrawnAtUtc is null)
            participant.TranscriptionConsentWithdrawnAtUtc = now;
        return new(participant.Id,
            participant.TranscriptionConsentAtUtc is not null && participant.TranscriptionConsentWithdrawnAtUtc is null,
            participant.TranscriptionConsentAtUtc, participant.TranscriptionConsentWithdrawnAtUtc);
    }
}
