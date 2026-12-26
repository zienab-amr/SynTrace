using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Infrastructure.Persistence.Configurations;

internal sealed class TraceabilityChangeModel : IEntityTypeConfiguration<TraceabilityChange>
{
    public void Configure(EntityTypeBuilder<TraceabilityChange> b)
    {
        b.ToTable("TraceabilityChanges");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).UseIdentityColumn();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.HasIndex(x => new { x.CompanyId, x.Id });
    }

    // SQL Server disallows a bare OUTPUT clause on trigger-backed tables.
    // This is shared by API, worker and migration contexts.
    internal static void ConfigureTriggeredTables(ModelBuilder modelBuilder)
    {
        var tables = new HashSet<string>(StringComparer.Ordinal)
        {
            "RequirementJiraLinks",
            "RequirementGitHubLinks",
            "RequirementTestCases",
            "RequirementDefectLinks",
            "RequirementDeliveryDecisions",
            "RequirementTestExecutions",
            "KnowledgeSources",
            "KnowledgeSourceVersions",
            "KnowledgeEvidence",
            "Projects",
            "Clients",
            "Companies",
            "JiraIssues",
            "JiraProjects",
            "JiraConnections",
            "GitHubConnections",
            "GitHubRepositoryBindings",
            "GitHubRepositorySync",
            "GitHubSyncedItems",
        };
        foreach (var entity in modelBuilder.Model.GetEntityTypes().ToArray())
        {
            var table = entity.GetTableName();
            if (table is not null && tables.Contains(table))
                modelBuilder.Entity(entity.ClrType).ToTable(table, t => t.UseSqlOutputClause(false));
        }
    }
}
