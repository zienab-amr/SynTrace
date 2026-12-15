using System.Data;
using Microsoft.AspNetCore.Http;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Knowledge;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Knowledge;

public static class KnowledgeSourceRegistration
{
    public static IServiceCollection AddKnowledgeSources(this IServiceCollection services) =>
        services.AddScoped<KnowledgeSourceService>();
}

public sealed class KnowledgeSourceService(
    SynTraceDbContext db,
    ICurrentTenant tenant,
    ICurrentEmployee employee,
    ProjectIntegrationAccess projects,
    IEffectivePermissionService permissions)
{
    public const int MaxPdfBytes = 5 * 1024 * 1024;
    public const int MaxTextLength = 256_000;
    private static readonly TimeSpan ExtractionLease = TimeSpan.FromMinutes(20);
    private DbSet<KnowledgeSource> Sources => db.Set<KnowledgeSource>();
    private DbSet<KnowledgeSourceVersion> Versions => db.Set<KnowledgeSourceVersion>();
    private DbSet<KnowledgePublicationChange> Changes => db.Set<KnowledgePublicationChange>();

    private sealed record KindGrants(bool Create, bool ReadPending, bool ReadApproved, bool Edit, bool Approve, bool Delete);

    private sealed record Actor(string Company, string Employee, bool AllProjects, bool CanAccessUnlinkedKnowledge,
        EffectivePermissionSnapshot Permissions)
    {
        public KindGrants Grants(KnowledgeSourceKind kind) => kind switch
        {
            KnowledgeSourceKind.MeetingNotes => new(
                Permissions.Allows(MeetingPermission.Create), Permissions.Allows(MeetingPermission.ReadPending),
                Permissions.Allows(MeetingPermission.ReadApproved), Permissions.Allows(MeetingPermission.Edit),
                Permissions.Allows(MeetingPermission.Approve), Permissions.Allows(MeetingPermission.Delete)),
            KnowledgeSourceKind.Documentation => new(
                Permissions.Allows(PermissionKeys.Documentation.Create), Permissions.Allows(PermissionKeys.Documentation.ReadPending),
                Permissions.Allows(PermissionKeys.Documentation.ReadApproved), Permissions.Allows(PermissionKeys.Documentation.Edit),
                Permissions.Allows(PermissionKeys.Documentation.Approve), Permissions.Allows(PermissionKeys.Documentation.Delete)),
            KnowledgeSourceKind.Requirements => new(
                Permissions.Allows(PermissionKeys.Requirements.Create), Permissions.Allows(PermissionKeys.Requirements.ReadPending),
                Permissions.Allows(PermissionKeys.Requirements.ReadApproved), Permissions.Allows(PermissionKeys.Requirements.Edit),
                Permissions.Allows(PermissionKeys.Requirements.Approve), Permissions.Allows(PermissionKeys.Requirements.Delete)),
            _ => new(false, false, false, false, false, false)
        };
    }

    private sealed record SourceAccess(KnowledgeSource Source, Actor Actor)
    {
        public KindGrants Grants => Actor.Grants(Source.Kind);
    }

    private static void Require(bool allowed)
    {
        if (!allowed)
            throw Forbidden();
    }

    private static void RequireCurrentWrite(SourceAccess access, bool allowed, bool readsPublished = false)
    {
        // Write access never substitutes for the appropriate read grants.
        Require(allowed && access.Grants.ReadPending);
        if (access.Source.PublishedVersion == access.Source.CurrentVersion ||
            (readsPublished && access.Source.PublishedVersion.HasValue))
            Require(access.Grants.ReadApproved);
    }

    public Task<KnowledgeSourceSummary> CreateAsync(CreateKnowledgeSourceRequest request,
        KnowledgeContent content, CancellationToken ct) =>
        RunAuthorizedAsync<KnowledgeSourceSummary>(() => CreateCoreAsync(request, content, ct), ct);

    private async Task<KnowledgeSourceSummary> CreateCoreAsync(CreateKnowledgeSourceRequest request,
        KnowledgeContent content, CancellationToken ct)
    {
        var actor = await GetActorAsync(ct);
        if (!Enum.IsDefined(request.Kind))
            throw Invalid("Choose Documentation, Requirements or MeetingNotes.");
        if (request.Kind == KnowledgeSourceKind.MeetingNotes)
            Require(MeetingOperationPolicy.CanCreate(actor.Permissions.Permissions));
        else
        {
            var grants = actor.Grants(request.Kind);
            // Creation returns a pending version; a create grant alone must not expose it.
            Require(grants.Create && grants.ReadPending);
        }
        await EnsureScopeAsync(actor, request.ClientId, request.ProjectId, ct);

        var now = DateTime.UtcNow;
        var source = new KnowledgeSource
        {
            Id = Guid.NewGuid(), CompanyId = actor.Company, ClientId = request.ClientId,
            ProjectId = request.ProjectId, Kind = request.Kind, CreatedByEmployeeId = actor.Employee,
            CreatedAtUtc = now, UpdatedAtUtc = now, CurrentVersion = 1, Revision = 1
        };
        var version = BuildVersion(source, 1, actor.Employee, request.Title, content, request.MeetingMode, request.MeetingAt, request.MeetingSourceType);
        Sources.Add(source);
        Versions.Add(version);
        await SaveAsync(ct);
        return Summary(source, version);
    }

    public Task<KnowledgeSourceSummary> AddVersionAsync(Guid id, AddKnowledgeVersionRequest request,
        KnowledgeContent content, CancellationToken ct) =>
        RunAuthorizedAsync<KnowledgeSourceSummary>(() => AddVersionCoreAsync(id, request, content, ct), ct);

    private async Task<KnowledgeSourceSummary> AddVersionCoreAsync(Guid id, AddKnowledgeVersionRequest request,
        KnowledgeContent content, CancellationToken ct)
    {
        var access = await AccessAsync(id, ct);
        RequireCurrentWrite(access, access.Grants.Edit);
        var source = access.Source;
        if (source.CurrentVersion != request.ExpectedVersion)
            throw Conflict();
        var number = source.CurrentVersion + 1;
        var version = BuildVersion(source, number, access.Actor.Employee, request.Title, content, request.MeetingMode, request.MeetingAt, request.MeetingSourceType);
        source.CurrentVersion = number;
        Touch(source);
        Versions.Add(version);
        await SaveAsync(ct);
        return Summary(source, version, access.Grants.ReadApproved);
    }

    public Task<IReadOnlyList<KnowledgeSourceSummary>> ListAsync(string? clientId, string? projectId,
        int skip, int take, CancellationToken ct, KnowledgeSourceKind? kind = null,
        KnowledgeSourceStatus? status = null, DateTimeOffset? meetingFrom = null, DateTimeOffset? meetingTo = null,
        KnowledgeMeetingMode? meetingMode = null, KnowledgeMeetingSourceType? meetingSourceType = null) =>
        RunAuthorizedAsync<IReadOnlyList<KnowledgeSourceSummary>>(() => ListCoreAsync(clientId, projectId, skip, take, ct, kind, status, meetingFrom, meetingTo, meetingMode, meetingSourceType), ct);

    private async Task<IReadOnlyList<KnowledgeSourceSummary>> ListCoreAsync(string? clientId, string? projectId,
        int skip, int take, CancellationToken ct, KnowledgeSourceKind? kind,
        KnowledgeSourceStatus? status, DateTimeOffset? meetingFrom, DateTimeOffset? meetingTo,
        KnowledgeMeetingMode? meetingMode, KnowledgeMeetingSourceType? meetingSourceType)
    {
        var actor = await GetActorAsync(ct);
        if ((kind.HasValue && !Enum.IsDefined(kind.Value)) || (status.HasValue && !Enum.IsDefined(status.Value)) ||
            (meetingMode.HasValue && !Enum.IsDefined(meetingMode.Value)) ||
            (meetingSourceType.HasValue && !Enum.IsDefined(meetingSourceType.Value)))
            throw Invalid("Invalid knowledge source kind, status, meeting mode or meeting source type.");
        var fromUtc = meetingFrom?.ToUniversalTime();
        var toUtc = meetingTo?.ToUniversalTime();
        if (fromUtc.HasValue && toUtc.HasValue && fromUtc.Value >= toUtc.Value)
            throw Invalid("meetingFrom must be earlier than meetingTo.");
        var meeting = actor.Grants(KnowledgeSourceKind.MeetingNotes);
        var documentation = actor.Grants(KnowledgeSourceKind.Documentation);
        var requirements = actor.Grants(KnowledgeSourceKind.Requirements);

        bool CanList(KindGrants grants) => status switch
        {
            KnowledgeSourceStatus.Published => grants.ReadApproved,
            null => grants.ReadPending || grants.ReadApproved,
            _ => grants.ReadPending
        };
        if (kind is { } requestedKind)
            Require(CanList(actor.Grants(requestedKind)));
        else
            Require(CanList(meeting) || CanList(documentation) || CanList(requirements));

        var memberships = db.EmployeeProjects.AsNoTracking()
            .Where(x => x.CompanyId == actor.Company && x.EmployeeId == actor.Employee);
        var clients = db.Clients.AsNoTracking().Where(c => c.CompanyId == actor.Company);
        var scopedProjects = db.Projects.AsNoTracking().Where(p => p.CompanyId == actor.Company &&
            (actor.AllProjects || memberships.Any(m => m.ProjectId == p.ProjectId)));

        // Choose exactly one visible version per source before pagination. An explicit
        // Published filter selects the approved version even when a newer draft exists.
        // Without a status filter, prefer the current draft when its read grant is present.
        // Pending-only readers never see a published version or its publication pointer.
        return await (from s in Sources.AsNoTracking()
                  join v in Versions.AsNoTracking() on s.Id equals v.SourceId
                  let readPending = s.Kind == KnowledgeSourceKind.MeetingNotes ? meeting.ReadPending
                    : s.Kind == KnowledgeSourceKind.Documentation ? documentation.ReadPending
                    : s.Kind == KnowledgeSourceKind.Requirements && requirements.ReadPending
                  let readApproved = s.Kind == KnowledgeSourceKind.MeetingNotes ? meeting.ReadApproved
                    : s.Kind == KnowledgeSourceKind.Documentation ? documentation.ReadApproved
                    : s.Kind == KnowledgeSourceKind.Requirements && requirements.ReadApproved
                  where s.CompanyId == actor.Company && !s.Withdrawn
                    && clients.Any(c => c.ClientId == s.ClientId)
                    && (s.ProjectId == null ? actor.CanAccessUnlinkedKnowledge :
                        scopedProjects.Any(p => p.ProjectId == s.ProjectId && p.ClientId == s.ClientId))
                    && (clientId == null || s.ClientId == clientId)
                    && (projectId == null || s.ProjectId == projectId)
                    && (!kind.HasValue || s.Kind == kind.Value)
                    && (!status.HasValue || v.Status == status.Value)
                    && (!meetingMode.HasValue || v.MeetingMode == meetingMode.Value)
                    && (!meetingSourceType.HasValue || v.MeetingSourceType == meetingSourceType.Value)
                    && (!fromUtc.HasValue || v.MeetingAtUtc >= fromUtc.Value)
                    && (!toUtc.HasValue || v.MeetingAtUtc < toUtc.Value)
                    && ((readPending && v.Number == s.CurrentVersion &&
                            (s.PublishedVersion == null || v.Number != s.PublishedVersion) &&
                            v.Status != KnowledgeSourceStatus.Published)
                        || (readApproved && v.Number == s.PublishedVersion &&
                            v.Status == KnowledgeSourceStatus.Published &&
                            (!readPending || s.CurrentVersion == s.PublishedVersion ||
                                status == KnowledgeSourceStatus.Published)))
                  orderby (v.Status == KnowledgeSourceStatus.Published
                      ? (v.ReviewedAtUtc ?? v.CreatedAtUtc) : s.UpdatedAtUtc) descending, s.Id
                  select new KnowledgeSourceSummary(s.Id, s.ClientId, s.ProjectId, s.Kind, v.Title, v.Number,
                      readApproved ? s.PublishedVersion : null, v.Status,
                      v.MeetingMode, v.MeetingAtUtc, v.MeetingSourceType))
                  .Skip(skip).Take(take).ToListAsync(ct);
    }

    public Task<KnowledgeSourceView> ReadAsync(Guid id, int? version, CancellationToken ct) =>
        RunAuthorizedAsync<KnowledgeSourceView>(() => ReadCoreAsync(id, version, ct), ct);

    private async Task<KnowledgeSourceView> ReadCoreAsync(Guid id, int? version, CancellationToken ct)
    {
        var access = await AccessAsync(id, ct);
        var source = access.Source;
        var grants = access.Grants;
        Require(grants.ReadPending || grants.ReadApproved);

        var number = version ?? (grants.ReadPending && source.CurrentVersion != source.PublishedVersion
            ? source.CurrentVersion : source.PublishedVersion);
        if (number is null)
            throw Missing();

        // Only the current unpublished version and the currently published version are user-readable.
        // Historic versions cannot be fetched by guessing a version number.
        var published = number == source.PublishedVersion;
        if (published)
            Require(grants.ReadApproved);
        else if (number == source.CurrentVersion)
            Require(grants.ReadPending);
        else
            throw Missing();

        var entity = await VersionAsync(source.Id, number.Value, ct);
        if (published != (entity.Status == KnowledgeSourceStatus.Published))
            throw Missing();
        return View(source, entity, canEdit: !published, canReadApproved: grants.ReadApproved);
    }

    public Task SubmitManualExtractionAsync(Guid id, int version, KnowledgeExtractionRequest request, CancellationToken ct) =>
        RunAuthorizedAsync(() => SubmitManualExtractionCoreAsync(id, version, request, ct), ct);

    private async Task SubmitManualExtractionCoreAsync(Guid id, int version, KnowledgeExtractionRequest request, CancellationToken ct)
    {
        var access = await AccessAsync(id, ct);
        RequireCurrentWrite(access, access.Grants.Edit);
        await SubmitExtractionAsync(access.Source, version, request, ct, isInternal: false);
    }

    public async Task SubmitInternalExtractionAsync(string companyId, Guid id, int version,
        KnowledgeExtractionRequest request, CancellationToken ct)
    {
        // After a lifecycle transition, do not accept legacy unclaimed results.
        if (!request.AttemptId.HasValue && await db.Companies.IgnoreQueryFilters().AnyAsync(c =>
            c.CompanyId == companyId && c.LifecycleRevision != null, ct))
            throw Conflict();
        var source = await Sources.SingleOrDefaultAsync(x => x.CompanyId == companyId && x.Id == id && !x.Withdrawn, ct)
            ?? throw Missing();
        await SubmitExtractionAsync(source, version, request, ct, isInternal: true);
    }

    public Task ReviewAsync(Guid id, int version, KnowledgeReviewRequest request, CancellationToken ct) =>
        RunAuthorizedAsync(() => ReviewCoreAsync(id, version, request, ct), ct);

    private async Task ReviewCoreAsync(Guid id, int version, KnowledgeReviewRequest request, CancellationToken ct)
    {
        var access = await AccessAsync(id, ct);
        if (access.Source.Kind == KnowledgeSourceKind.MeetingNotes)
            Require(MeetingOperationPolicy.CanReview(access.Actor.Permissions.Permissions));
        RequireCurrentWrite(access, access.Grants.Approve);
        var source = access.Source;
        var entity = await VersionAsync(id, version, ct);
        if (version != source.CurrentVersion || entity.Status != KnowledgeSourceStatus.AwaitingReview)
            throw Conflict();
        var decisions = request.Decisions ?? throw Invalid("An evidence decision list is required.");
        var valid = decisions.Count == entity.Evidence.Count && decisions.All(d => d is not null)
            && decisions.Select(d => d.Id).Distinct().Count() == decisions.Count
            && decisions.All(d => entity.Evidence.Any(e => e.Id == d.Id));
        if (!valid)
            throw Invalid("Send exactly one decision for each item of this version.");
        if (request.Publish && (decisions.Count == 0 || decisions.All(d => !d.Approve)))
            throw Invalid("Approve at least one item before publishing.");

        // Assign lineage only during an authorized publication. Similar wording
        // is not proof of identity; reviewers must explicitly confirm continuity.
        var continuations = decisions.Where(d => d.PreviousEvidenceId.HasValue).ToArray();
        if (continuations.Length > 0)
        {
            if (!request.Publish || source.ProjectId is null ||
                source.Kind is not (KnowledgeSourceKind.Requirements or KnowledgeSourceKind.MeetingNotes) ||
                continuations.Any(d => !d.Approve || d.PreviousEvidenceId == Guid.Empty ||
                    entity.Evidence.Single(e => e.Id == d.Id).Kind != KnowledgeEvidenceKind.Requirement) ||
                continuations.Select(d => d.PreviousEvidenceId).Distinct().Count() != continuations.Length)
                throw Invalid("Only approved requirement items may continue a distinct published requirement.");

            Require(access.Grants.ReadApproved);
            if (source.PublishedVersion is not int previousVersion || previousVersion >= version)
                throw Conflict();
            var previous = await VersionAsync(id, previousVersion, ct);
            if (previous.Status != KnowledgeSourceStatus.Published)
                throw Conflict();

            var previousRequirements = previous.Evidence.Where(e =>
                e.Kind == KnowledgeEvidenceKind.Requirement && e.Decision == KnowledgeEvidenceDecision.Approved)
                .ToDictionary(e => e.Id);
            foreach (var link in continuations)
            {
                if (!previousRequirements.TryGetValue(link.PreviousEvidenceId!.Value, out var prior))
                    throw Invalid("The previous evidence must belong to this source's current approved version.");
                entity.Evidence.Single(e => e.Id == link.Id).RequirementIdentityId =
                    prior.RequirementIdentityId ?? prior.Id;
            }
        }

        var byId = decisions.ToDictionary(d => d.Id, d => d.Approve);
        foreach (var evidence in entity.Evidence)
        {
            evidence.Decision = request.Publish && byId[evidence.Id]
                ? KnowledgeEvidenceDecision.Approved : KnowledgeEvidenceDecision.Rejected;
            if (source.ProjectId is not null &&
                (source.Kind is KnowledgeSourceKind.Requirements or KnowledgeSourceKind.MeetingNotes) &&
                evidence.Kind == KnowledgeEvidenceKind.Requirement &&
                evidence.Decision == KnowledgeEvidenceDecision.Approved)
                evidence.RequirementIdentityId ??= evidence.Id;
            else
                evidence.RequirementIdentityId = null;
        }

        entity.Status = request.Publish ? KnowledgeSourceStatus.Published : KnowledgeSourceStatus.Rejected;
        entity.ReviewedAtUtc = DateTime.UtcNow;
        entity.ReviewedByEmployeeId = access.Actor.Employee;
        if (request.Publish)
        {
            source.PublishedVersion = version;
            RecordPublication(source, version, removed: false);
        }
        Touch(source);
        await SaveAsync(ct);
    }

    public Task RetryAsync(Guid id, int version, CancellationToken ct) =>
        RunAuthorizedAsync(() => RetryCoreAsync(id, version, ct), ct);

    private async Task RetryCoreAsync(Guid id, int version, CancellationToken ct)
    {
        var access = await AccessAsync(id, ct);
        RequireCurrentWrite(access, access.Grants.Edit);
        var entity = await VersionAsync(id, version, ct);
        if (version != access.Source.CurrentVersion || entity.Status != KnowledgeSourceStatus.ExtractionFailed)
            throw Conflict();
        entity.Status = KnowledgeSourceStatus.PendingExtraction;
        entity.FailureCode = null;
        entity.ExtractionLeaseUntilUtc = null;
        entity.ExtractionNotBeforeUtc = null;
        Touch(access.Source);
        await SaveAsync(ct);
    }

    public async Task LinkProjectAsync(Guid id, string projectId, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(projectId) || projectId.Length > 450)
            throw Invalid("A target project is required.");

        try
        {
            // Keep the scope checks, source revision change and review invalidation in
            // one transaction. Concurrent membership changes or approval cannot silently
            // race the link. No AI/network calls run in this transaction.
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var access = await AccessAsync(id, ct);
            RequireCurrentWrite(access, access.Grants.Edit, readsPublished: true);
            var source = access.Source;
            if (string.Equals(source.ProjectId, projectId, StringComparison.Ordinal))
            {
                await transaction.CommitAsync(ct);
                return;
            }
            if (source.ProjectId is not null)
                throw Invalid("This source already belongs to a project.");

            // An editor must also be allowed to withdraw a prior approval before
            // changing its visibility boundary. The new project must be accessible,
            // belong to the same tenant and be associated with the source's client.
            if (source.PublishedVersion.HasValue)
                Require(access.Grants.Approve);
            await EnsureScopeAsync(access.Actor, source.ClientId, projectId, ct);

            var current = await VersionAsync(id, source.CurrentVersion, ct);

            // A client-level publication is never a project-level approval.
            // Keep the old historical version if a newer revision exists, but clear the
            // published pointer so neither old evidence nor an older approval can be served.
            if (current.Status == KnowledgeSourceStatus.Published)
            {
                current.Status = KnowledgeSourceStatus.AwaitingReview;
                current.ReviewedAtUtc = null;
                current.ReviewedByEmployeeId = null;
                foreach (var evidence in current.Evidence)
                    evidence.Decision = KnowledgeEvidenceDecision.Pending;
            }

            // A claimed extraction used the previous scope. Fence that result and let
            // the worker claim the source again with the target project context.
            if (current.Status == KnowledgeSourceStatus.Processing)
            {
                current.Status = KnowledgeSourceStatus.PendingExtraction;
                current.ExtractionLeaseUntilUtc = null;
                current.ExtractionNotBeforeUtc = null;
            }

            source.PublishedVersion = null;
            source.ProjectId = projectId;
            Touch(source);
            await SaveAsync(ct);
            await transaction.CommitAsync(ct);
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
        {
            throw Conflict();
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw Conflict();
        }
    }

    public Task WithdrawAsync(Guid id, CancellationToken ct) =>
        RunAuthorizedAsync(() => WithdrawCoreAsync(id, ct), ct);

    private async Task WithdrawCoreAsync(Guid id, CancellationToken ct)
    {
        var access = await AccessAsync(id, ct);
        var source = access.Source;
        Require(access.Grants.Delete);
        if (source.CurrentVersion != source.PublishedVersion)
            Require(access.Grants.ReadPending);
        if (source.PublishedVersion.HasValue)
            Require(access.Grants.ReadApproved && access.Grants.Approve);
        if (source.PublishedVersion is int published)
            RecordPublication(source, published, removed: true);
        source.Withdrawn = true;
        source.PublishedVersion = null;
        Touch(source);
        await SaveAsync(ct);
    }

    public async Task<IReadOnlyList<KnowledgeExtractionJob>> PendingAsync(string companyId, int take, CancellationToken ct) =>
        await (from s in Sources.AsNoTracking()
               join v in Versions.AsNoTracking() on s.Id equals v.SourceId
               where s.CompanyId == companyId && !s.Withdrawn && s.CurrentVersion == v.Number
                   && v.Status == KnowledgeSourceStatus.PendingExtraction && v.ExtractionAttemptId == null
               orderby v.CreatedAtUtc, s.Id
               select new KnowledgeExtractionJob(s.Id, v.Number, s.ClientId, s.ProjectId, s.Kind,
                   v.Title, v.MediaType, v.Text, v.FileName, v.MeetingMode, v.MeetingAtUtc,
                    v.MeetingSourceType)).Take(take).ToListAsync(ct);

    public async Task<KnowledgeExtractionJob?> ClaimAsync(string companyId, CancellationToken ct)
    {
        var now = DateTime.UtcNow;
        var candidate = await (from s in Sources
                               join v in Versions on s.Id equals v.SourceId
                               where s.CompanyId == companyId && !s.Withdrawn && s.CurrentVersion == v.Number
                                 && ((v.Status == KnowledgeSourceStatus.PendingExtraction &&
                                      (v.ExtractionNotBeforeUtc == null || v.ExtractionNotBeforeUtc <= now)) ||
                                     (v.Status == KnowledgeSourceStatus.Processing &&
                                      (v.ExtractionLeaseUntilUtc == null || v.ExtractionLeaseUntilUtc <= now)))
                               orderby v.CreatedAtUtc, s.Id
                               select new { Source = s, Version = v }).FirstOrDefaultAsync(ct);
        if (candidate is null)
            return null;

        var source = candidate.Source;
        var version = candidate.Version;
        var attempt = Guid.NewGuid();
        var until = now.Add(ExtractionLease);
        version.Status = KnowledgeSourceStatus.Processing;
        version.ExtractionAttemptId = attempt;
        version.ExtractionLeaseUntilUtc = until;
        version.ExtractionNotBeforeUtc = null;
        version.FailureCode = null;
        Touch(source); // shared optimistic concurrency token: only one claimant can commit
        await SaveAsync(ct);
        return new KnowledgeExtractionJob(source.Id, version.Number, source.ClientId, source.ProjectId,
            source.Kind, version.Title, version.MediaType, version.Text, version.FileName, version.MeetingMode,
            version.MeetingAtUtc, version.MeetingSourceType, attempt, until);
    }

    public async Task<byte[]> ReadPendingPdfAsync(string companyId, Guid id, int version, CancellationToken ct,
        Guid? attemptId = null) =>

        await (from s in Sources.AsNoTracking()
               join v in Versions.AsNoTracking() on s.Id equals v.SourceId
               where s.CompanyId == companyId && !s.Withdrawn && s.Id == id && s.CurrentVersion == version
                   && v.Number == version && ((!attemptId.HasValue && v.ExtractionAttemptId == null &&
                       v.Status == KnowledgeSourceStatus.PendingExtraction) ||
                       (attemptId.HasValue && v.ExtractionAttemptId == attemptId &&
                        v.Status == KnowledgeSourceStatus.Processing && v.ExtractionLeaseUntilUtc > DateTime.UtcNow))
               select v.Pdf).SingleOrDefaultAsync(ct) ?? throw Missing();

    public async Task<IReadOnlyList<KnowledgeChange>> ReadChangesAsync(string companyId, long after, int take,
        CancellationToken ct) =>
        await Changes.AsNoTracking().Where(x => x.CompanyId == companyId && x.Id > after)
            .OrderBy(x => x.Id).Take(take)
            .Select(x => new KnowledgeChange(x.Id, x.SourceId, x.Version, x.ProjectId, x.Removed)).ToListAsync(ct);

    public async Task<KnowledgeSourceView> ReadPublishedAsync(string companyId, string projectId, Guid id, int version,
        CancellationToken ct)
    {
        var source = await Sources.AsNoTracking().SingleOrDefaultAsync(x => x.CompanyId == companyId
            && x.ProjectId == projectId && x.Id == id && !x.Withdrawn && x.PublishedVersion == version, ct)
            ?? throw Missing();
        var entity = await VersionAsync(id, version, ct);
        if (entity.Status != KnowledgeSourceStatus.Published)
            throw Missing();
        return View(source, entity, canEdit: false);
    }

    private async Task SubmitExtractionAsync(KnowledgeSource source, int version, KnowledgeExtractionRequest request,
        CancellationToken ct, bool isInternal)
    {
        var entity = await VersionAsync(source.Id, version, ct);
        if (version != source.CurrentVersion)
            throw Conflict();
        if (isInternal && request.AttemptId.HasValue)
        {
            if (entity.Status != KnowledgeSourceStatus.Processing ||
                entity.ExtractionAttemptId != request.AttemptId ||
                entity.ExtractionLeaseUntilUtc is not DateTime expiry || expiry <= DateTime.UtcNow)
                throw Conflict();
        }
        else if (isInternal)
        {
            // Legacy workers can only submit unclaimed pending versions.
            if (entity.Status != KnowledgeSourceStatus.PendingExtraction || entity.ExtractionAttemptId.HasValue)
                throw Conflict();
        }
        else
        {
            if (request.AttemptId.HasValue || request.RetryAfterSeconds.HasValue)
                throw Invalid("Attempt metadata is reserved for internal extraction.");
            if (entity.Status is not (KnowledgeSourceStatus.PendingExtraction or KnowledgeSourceStatus.ExtractionFailed))
                throw Conflict();
        }

        if (request.RetryAfterSeconds.HasValue)
        {
            if (!isInternal || !request.AttemptId.HasValue || request.FailureCode != "RateLimited" ||
                request.RetryAfterSeconds.Value is < 1 or > 3600 ||
                (request.Items?.Count ?? 0) != 0 || request.ExtractedText is not null)
                throw Invalid("A deferred attempt requires RateLimited and a retry delay of 1 to 3600 seconds.");
            entity.Status = KnowledgeSourceStatus.PendingExtraction;
            entity.FailureCode = null;
            entity.ExtractionLeaseUntilUtc = null;
            entity.ExtractionNotBeforeUtc = DateTime.UtcNow.AddSeconds(request.RetryAfterSeconds.Value);
            Touch(source);
            await SaveAsync(ct);
            return;
        }

        if (request.FailureCode is string code)
        {
            if (code is not ("Unreadable" or "ExtractionUnavailable" or "TimedOut" or "RateLimited") ||
                (request.Items?.Count ?? 0) > 0 || request.ExtractedText is not null)
                throw Invalid("Use a documented failure code without extracted text or evidence.");
            entity.FailureCode = code;
            entity.Status = KnowledgeSourceStatus.ExtractionFailed;
        }
        else
        {
            var sourceText = entity.MediaType == "application/pdf" ? request.ExtractedText ?? entity.Text : entity.Text;
            if (string.IsNullOrWhiteSpace(sourceText) || sourceText.Length > MaxTextLength)
                throw Invalid("Supply the PDF transcript, up to 256,000 characters. Text files use the saved text.");
            var inputs = request.Items ?? throw Invalid("An evidence list is required.");
            if (inputs.Count > 100)
                throw Invalid("Submit up to 100 evidence items.");
            var next = new List<KnowledgeEvidence>();
            foreach (var input in inputs)
            {
                if (input is null || !Enum.IsDefined(input.Kind) || string.IsNullOrWhiteSpace(input.Text) || input.Text.Length > 2000 ||
                    string.IsNullOrWhiteSpace(input.Quote) || input.Quote.Length > 4000)
                    throw Invalid("Each item needs a valid kind, summary and verbatim source quote.");
                var index = sourceText.IndexOf(input.Quote, StringComparison.Ordinal);
                if (index < 0)
                    throw Invalid("An evidence quote must occur verbatim in the saved source transcript.");
                if (next.Any(x => x.Kind == input.Kind && x.Quote == input.Quote && x.Text == input.Text.Trim()))
                    continue;
                next.Add(new KnowledgeEvidence
                {
                    Id = Guid.NewGuid(), SourceId = source.Id, Version = version, Kind = input.Kind,
                    Text = input.Text.Trim(), Quote = input.Quote, QuoteOffset = index
                });
            }
            entity.Text = sourceText;
            entity.Evidence.AddRange(next);
            entity.FailureCode = null;
            entity.Status = KnowledgeSourceStatus.AwaitingReview;
        }

        entity.ExtractionLeaseUntilUtc = null;
        entity.ExtractionNotBeforeUtc = null;
        Touch(source);
        await SaveAsync(ct);
    }

    private async Task<Actor> GetActorAsync(CancellationToken ct)
    {
        var company = tenant.CompanyId;
        var actor = employee.EmployeeId;
        var snapshot = await permissions.ResolveCurrentAsync(ct);
        if (snapshot is null ||
            !string.Equals(snapshot.CompanyId, company, StringComparison.Ordinal) ||
            !string.Equals(snapshot.EmployeeId, actor, StringComparison.Ordinal))
            throw Forbidden();

        // The client model has company ownership, not per-employee client assignments.
        // This explicit tenant-wide scope grant replaces the former PO/PM-name rule.
        // Scope alone grants no ability to create, read, edit, approve or withdraw a source.
        var canAccessUnlinkedKnowledge = snapshot.Allows(PermissionKeys.Clients.AccessUnlinkedKnowledge);
        return new Actor(company, actor, snapshot.Allows(PermissionKeys.Projects.AccessAll),
            canAccessUnlinkedKnowledge, snapshot);
    }

    private async Task EnsureScopeAsync(Actor actor, string clientId, string? projectId, CancellationToken ct)
    {
        if (!await db.Clients.AnyAsync(c => c.ClientId == clientId && c.CompanyId == actor.Company, ct))
            throw Missing();
        if (projectId is null)
        {
            if (!actor.CanAccessUnlinkedKnowledge)
                throw Forbidden();
            return;
        }

        var project = await projects.ReadProjectAsync(actor.Company, actor.Employee, projectId, ct);
        if (project is null ||
            !string.Equals(project.ProjectId, projectId, StringComparison.Ordinal) ||
            !string.Equals(project.ClientId, clientId, StringComparison.Ordinal))
            throw Missing();
    }

    private async Task<SourceAccess> AccessAsync(Guid id, CancellationToken ct)
    {
        var actor = await GetActorAsync(ct);
        var source = await Sources.SingleOrDefaultAsync(s => s.Id == id && s.CompanyId == actor.Company && !s.Withdrawn, ct)
            ?? throw Missing();
        // A feature grant alone is not resource access. Check the actual company/client/project
        // relation, even for the creator and current administrator.
        if (!await db.Clients.AnyAsync(c => c.ClientId == source.ClientId && c.CompanyId == actor.Company, ct))
            throw Missing();
        if (source.ProjectId is null)
        {
            if (!actor.CanAccessUnlinkedKnowledge)
                throw Missing();
        }
        else
        {
            var project = await projects.ReadProjectAsync(actor.Company, actor.Employee, source.ProjectId, ct);
            if (project is null || project.ClientId != source.ClientId)
                throw Missing();
        }
        return new SourceAccess(source, actor);
    }

    private async Task<KnowledgeSourceVersion> VersionAsync(Guid id, int number, CancellationToken ct) =>
        await Versions.Include(x => x.Evidence).SingleOrDefaultAsync(x => x.SourceId == id && x.Number == number, ct)
        ?? throw Missing();

    private static KnowledgeSourceVersion BuildVersion(KnowledgeSource source, int number, string actor, string title,
        KnowledgeContent content, KnowledgeMeetingMode? meetingMode, DateTimeOffset? meetingAt,
        KnowledgeMeetingSourceType? meetingSourceType)
    {
        if (string.IsNullOrWhiteSpace(title) || title.Length > 200)
            throw Invalid("A title of at most 200 characters is required.");
        if (source.Kind == KnowledgeSourceKind.MeetingNotes)
        {
            if (meetingMode is null || !Enum.IsDefined(meetingMode.Value) || meetingAt is null)
                throw Invalid("Choose Online or InPerson and supply the meeting date.");
            if (meetingSourceType.HasValue && !Enum.IsDefined(meetingSourceType.Value))
                throw Invalid("Choose ManualNotes, Transcript or LiveTranscript.");
        }
        else if (meetingMode is not null || meetingAt is not null || meetingSourceType is not null)
        {
            throw Invalid("Meeting metadata is only valid for meeting notes.");
        }
        if (content.MediaType == "application/pdf" &&
            (content.Pdf is null || content.Pdf.Length > MaxPdfBytes || !content.Pdf.AsSpan().StartsWith("%PDF-"u8)))
            throw Invalid("A PDF upload must have a PDF signature and be at most 5 MiB.");
        if (content.MediaType != "application/pdf" &&
            (string.IsNullOrWhiteSpace(content.Text) || content.Text.Length > MaxTextLength))
            throw Invalid("Text is required and must be at most 256,000 characters.");

        return new KnowledgeSourceVersion
        {
            SourceId = source.Id, Number = number, Title = title.Trim(), CreatedByEmployeeId = actor,
            CreatedAtUtc = DateTime.UtcNow, Status = KnowledgeSourceStatus.PendingExtraction,
            MediaType = content.MediaType, Text = content.Text, Pdf = content.Pdf, FileName = content.FileName,
            MeetingMode = meetingMode, MeetingAtUtc = meetingAt?.ToUniversalTime(),
            MeetingSourceType = meetingSourceType
        };
    }

    private void RecordPublication(KnowledgeSource source, int version, bool removed)
    {
        if (source.ProjectId is not string project)
            return;
        Changes.Add(new KnowledgePublicationChange
        {
            CompanyId = source.CompanyId, ProjectId = project, SourceId = source.Id, Version = version,
            Removed = removed, CreatedAtUtc = DateTime.UtcNow
        });
    }

    private static void Touch(KnowledgeSource source)
    {
        source.Revision++;
        source.UpdatedAtUtc = DateTime.UtcNow;
    }

    private async Task RunAuthorizedAsync(Func<Task> operation, CancellationToken ct) =>
        await RunAuthorizedAsync(async () =>
        {
            await operation();
            return true;
        }, ct);

    private async Task<T> RunAuthorizedAsync<T>(Func<Task<T>> operation, CancellationToken ct)
    {
        try
        {
            // The user controller is authenticated without a cached permission policy.
            // ResolveCurrentAsync is first called inside this transaction. No network
            // or AI calls occur here, and the request-scoped snapshot is not reused
            // across requests. This orders local reads/writes against permission and
            // project membership changes instead of authorizing against a stale row.
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var result = await operation();
            await transaction.CommitAsync(ct);
            return result;
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
        {
            throw Conflict();
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw Conflict();
        }
    }

    private async Task SaveAsync(CancellationToken ct)
    {
        try
        {
            if (db.Database.IsSqlServer() && db.ChangeTracker.Entries<KnowledgePublicationChange>()
                .Any(change => change.State == EntityState.Added))
            {
                // A cursor may advance only past committed changes. Hold the lock before the ID is allocated.
                // User operations already own a serializable transaction. Internal callers
                // keep the previous local transaction behavior when no outer transaction exists.
                await using var transaction = db.Database.CurrentTransaction is null
                    ? await db.Database.BeginTransactionAsync(ct) : null;
                await db.Database.ExecuteSqlRawAsync("""
                    DECLARE @result int;
                    EXEC @result = sp_getapplock @Resource = 'SynTrace.KnowledgePublication',
                        @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
                    IF @result < 0 THROW 51000, 'Knowledge publication is busy.', 1;
                    """, ct);
                await db.SaveChangesAsync(ct);
                if (transaction is not null)
                    await transaction.CommitAsync(ct);
                return;
            }
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException) { throw Conflict(); }
        catch (DbUpdateException ex) when (ex.GetBaseException() is Microsoft.Data.SqlClient.SqlException { Number: 2601 or 2627 })
        {
            throw Conflict();
        }
        catch (Microsoft.Data.SqlClient.SqlException ex) when (ex.Number == 51000) { throw Conflict(); }
    }

    private static KnowledgeSourceSummary Summary(KnowledgeSource s, KnowledgeSourceVersion v,
        bool canReadApproved = true) =>
        new(s.Id, s.ClientId, s.ProjectId, s.Kind, v.Title, v.Number,
            canReadApproved ? s.PublishedVersion : null, v.Status,
            v.MeetingMode, v.MeetingAtUtc, v.MeetingSourceType);

    private static KnowledgeSourceView View(KnowledgeSource s, KnowledgeSourceVersion v, bool canEdit,
        bool canReadApproved = true) =>
        new(Summary(s, v, canReadApproved), v.MeetingMode, v.MeetingAtUtc, v.FileName, canEdit ? v.Text : null,
            v.Evidence.Where(e => canEdit || e.Decision == KnowledgeEvidenceDecision.Approved)
                .OrderBy(e => e.QuoteOffset).ThenBy(e => e.Id)
                .Select(e => new KnowledgeEvidenceView(e.Id, e.Kind, e.Text, e.Quote, e.QuoteOffset, e.Decision,
                    e.Kind == KnowledgeEvidenceKind.Requirement && e.Decision == KnowledgeEvidenceDecision.Approved &&
                        s.ProjectId is not null ? e.RequirementIdentityId ?? e.Id : null)).ToArray(),
            canEdit ? v.FailureCode : null, v.MeetingSourceType);

    private static KnowledgeSourceException Conflict() => new(StatusCodes.Status409Conflict,
        "This source version or status changed. Refresh and retry.");
    private static KnowledgeSourceException Invalid(string message) => new(StatusCodes.Status400BadRequest, message);
    private static KnowledgeSourceException Missing() => new(StatusCodes.Status404NotFound,
        "The source, client, or project was not found.");
    private static KnowledgeSourceException Forbidden() => new(StatusCodes.Status403Forbidden,
        "Your current permissions do not allow this operation.");
}
