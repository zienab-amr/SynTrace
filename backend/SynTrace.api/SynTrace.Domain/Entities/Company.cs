using System;
using System.Collections.Generic;
using System.Text;

namespace SynTrace.Domain.Entities
{
    public class Company
    {
        public string CompanyId { get; set; } = string.Empty;
        public string CompanyName { get; set; }

        public DateTimeOffset? SuspendedAtUtc { get; set; }
        public Guid? LifecycleRevision { get; set; }

        // Null progress identifies organizations that have not yet started onboarding.
        public int? OnboardingCurrentStep { get; set; }
        public string? OnboardingIndustry { get; set; }
        public string? OnboardingTeamSize { get; set; }
        public string? OnboardingOutcome { get; set; }
        public DateTimeOffset? OnboardingFinishedAt { get; set; }
        public DateTimeOffset? OnboardingUpdatedAt { get; set; }
        public string? OnboardingRevision { get; set; }

        public ICollection<Employee> Employees { get; set; } = new List<Employee>();
    }
}
