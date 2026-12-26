using System.Data;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services;

/// <summary>Organization-level wizard state, independent of employee devices and
/// actual resource creation. Only Onboarding.Manage delegates setup administration.</summary>
public sealed class OrganizationOnboardingService(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, EmployeePermissionReader permissions)
{
    private const string InitialRevision = "initial";
    private const int LastStep = 4;

    public Task<OrganizationOnboardingDTO> GetAsync(CancellationToken ct) =>
        WithCompanyAsync((_, _) => Task.CompletedTask, ct);

    public Task<OrganizationOnboardingDTO> SaveAsync(SaveOrganizationOnboardingRequest request,
        CancellationToken ct)
    {
        if (request.CurrentStep is not int step || step is < 0 or > LastStep)
            throw new RequestFailureException(400, "currentStep must be between 0 and 4.");
        var industry = Normalize(request.Industry, 120);
        var teamSize = Normalize(request.TeamSize, 32);
        ValidateRevision(request.Revision);

        return WithCompanyAsync(async (company, token) =>
        {
            // The terminal outcome is permanent; neither a stale device nor a new
            // draft is allowed to reopen a completed or dismissed company wizard.
            if (company.OnboardingOutcome is not null)
                throw new RequestFailureException(409, "Organization onboarding is already finished.");

            // A retry of an identical draft has no effect, even if its revision
            // predates the acknowledged write.
            if (company.OnboardingCurrentStep == step &&
                company.OnboardingIndustry == industry && company.OnboardingTeamSize == teamSize)
                return;

            RequireRevision(company, request.Revision);
            var now = DateTimeOffset.UtcNow;
            var revision = Guid.NewGuid().ToString("N");
            var changed = await CurrentCompany(company)
                .ExecuteUpdateAsync(u => u.SetProperty(c => c.OnboardingCurrentStep, (int?)step)
                    .SetProperty(c => c.OnboardingIndustry, industry)
                    .SetProperty(c => c.OnboardingTeamSize, teamSize)
                    .SetProperty(c => c.OnboardingUpdatedAt, (DateTimeOffset?)now)
                    .SetProperty(c => c.OnboardingRevision, revision), token);
            EnsureChanged(changed);
        }, ct);
    }

    public Task<OrganizationOnboardingDTO> FinishAsync(FinishOrganizationOnboardingRequest request,
        CancellationToken ct)
    {
        ValidateRevision(request.Revision);
        var outcome = request.Status?.Trim().ToLowerInvariant();
        if (outcome is not ("completed" or "dismissed"))
            throw new RequestFailureException(400, "status must be completed or dismissed.");

        return WithCompanyAsync(async (company, token) =>
        {
            if (company.OnboardingOutcome == outcome)
                return;
            if (company.OnboardingOutcome is not null)
                throw new RequestFailureException(409, "Organization onboarding is already finished.");
            RequireRevision(company, request.Revision);

            // Team creation, projects and integrations are optional setup actions.
            // Completion records the wizard choice, not a false assertion that
            // these resources exist. Actual readiness is always derived separately.
            var now = DateTimeOffset.UtcNow;
            var revision = Guid.NewGuid().ToString("N");
            var step = outcome == "completed" ? LastStep : company.OnboardingCurrentStep ?? 0;
            var changed = await CurrentCompany(company)
                .ExecuteUpdateAsync(u => u.SetProperty(c => c.OnboardingOutcome, outcome)
                    .SetProperty(c => c.OnboardingCurrentStep, (int?)step)
                    .SetProperty(c => c.OnboardingFinishedAt, (DateTimeOffset?)now)
                    .SetProperty(c => c.OnboardingUpdatedAt, (DateTimeOffset?)now)
                    .SetProperty(c => c.OnboardingRevision, revision), token);
            EnsureChanged(changed);
        }, ct);
    }

    private async Task<OrganizationOnboardingDTO> WithCompanyAsync(
        Func<Company, CancellationToken, Task> action, CancellationToken ct)
    {
        try
        {
            var companyId = tenant.CompanyId;
            var actor = employee.EmployeeId;
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var authority = await permissions.LoadAsync(companyId, actor, ct);
            if (authority is null || !authority.Allows(PermissionKeys.Onboarding.Manage))
                throw new RequestFailureException(403, "Organization onboarding access is restricted.");

            var query = db.Companies.AsNoTracking().Where(c => c.CompanyId == companyId);
            var company = await query.SingleOrDefaultAsync(ct)
                ?? throw new RequestFailureException(404, "Organization not found.");
            await action(company, ct);
            company = await query.SingleOrDefaultAsync(ct)
                ?? throw new RequestFailureException(404, "Organization not found.");

            // The onboarding grant explicitly permits these minimal readiness flags.
            // It does not expose names, account identities, counts or credentials.
            var hasTeam = await db.Employees.IgnoreQueryFilters().AsNoTracking()
                .Where(e => e.CompanyId == companyId).Select(e => e.Id).Take(2).CountAsync(ct) > 1;
            var hasProject = await db.Projects.IgnoreQueryFilters().AsNoTracking()
                .AnyAsync(p => p.CompanyId == companyId, ct);
            var jira = await db.JiraConnections.AsNoTracking().AnyAsync(c =>
                c.CompanyId == companyId && c.status && c.JiraConnectionType == JiraConnectionType.Company, ct);
            var github = await db.Set<GitHubConnection>().AsNoTracking().AnyAsync(c =>
                c.CompanyId == companyId && c.IsActive && !c.IsSuspended, ct);

            var status = company.OnboardingOutcome ??
                (company.OnboardingCurrentStep.HasValue ? "inProgress" : "notStarted");
            var result = new OrganizationOnboardingDTO(company.CompanyId, company.CompanyName,
                status, company.OnboardingOutcome is not null, company.OnboardingCurrentStep ?? 0,
                LastStep + 1, company.OnboardingIndustry, company.OnboardingTeamSize,
                company.OnboardingUpdatedAt, company.OnboardingFinishedAt,
                company.OnboardingRevision ?? InitialRevision,
                new(true, hasTeam, hasProject, jira, github));
            await tx.CommitAsync(ct);
            return result;
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw new RequestFailureException(409, "Onboarding changed. Refresh and retry.");
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
        {
            throw new RequestFailureException(409, "Onboarding changed. Refresh and retry.");
        }
    }

    private IQueryable<Company> CurrentCompany(Company company) =>
        db.Companies.Where(c => c.CompanyId == company.CompanyId &&
            c.OnboardingOutcome == null && c.OnboardingRevision == company.OnboardingRevision);

    private static void ValidateRevision(string? revision)
    {
        if (revision != InitialRevision &&
            (revision is not { Length: 32 } || !Guid.TryParseExact(revision, "N", out _)))
            throw new RequestFailureException(400, "A valid onboarding revision is required.");
    }

    private static void RequireRevision(Company company, string revision)
    {
        if (!string.Equals(company.OnboardingRevision ?? InitialRevision, revision, StringComparison.Ordinal))
            throw new RequestFailureException(409, "Onboarding changed. Refresh and retry.");
    }

    private static void EnsureChanged(int count)
    {
        if (count != 1)
            throw new RequestFailureException(409, "Onboarding changed. Refresh and retry.");
    }

    private static string? Normalize(string? value, int maxLength)
    {
        value = value?.Trim();
        if (string.IsNullOrEmpty(value)) return null;
        if (value.Length > maxLength || value.Any(char.IsControl))
            throw new RequestFailureException(400, "Invalid organization onboarding field.");
        return value;
    }
}
