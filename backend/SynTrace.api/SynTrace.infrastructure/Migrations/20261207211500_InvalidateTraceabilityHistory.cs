using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261207211500_InvalidateTraceabilityHistory")]
public sealed class InvalidateTraceabilityHistory : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        Install(migrationBuilder, """
            ALTER TRIGGER [dbo].[TR_Traceability_KnowledgeSourceVersions] ON [dbo].[KnowledgeSourceVersions]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM inserted AS i INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = i.[SourceId] AND s.[PublishedVersion] >= i.[Number] WHERE s.[ProjectId] IS NOT NULL
                UNION
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM deleted AS d INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = d.[SourceId] AND s.[PublishedVersion] >= d.[Number] WHERE s.[ProjectId] IS NOT NULL;
                IF NOT EXISTS (SELECT 1 FROM @scopes) RETURN;
            
                -- Serialize before allocating identity values, not after. The lock is
                -- transaction-owned and is held through the originating write's commit.
                DECLARE @result int;
                EXEC @result = sys.sp_getapplock @Resource = N'SynTrace.TraceabilityPublication',
                    @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
                IF @result < 0 THROW 51001, 'Traceability publication is busy.', 1;
            
                INSERT INTO [dbo].[TraceabilityChanges]
                    ([CompanyId], [ProjectId], [SourceId], [RequirementId], [CreatedAtUtc])
                SELECT CompanyId, ProjectId, SourceId, RequirementId, SYSUTCDATETIME() FROM @scopes;
            END;
            """);

        Install(migrationBuilder, """
            ALTER TRIGGER [dbo].[TR_Traceability_KnowledgeEvidence] ON [dbo].[KnowledgeEvidence]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM inserted AS i INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = i.[SourceId] AND s.[PublishedVersion] >= i.[Version] WHERE s.[ProjectId] IS NOT NULL
                UNION
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM deleted AS d INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = d.[SourceId] AND s.[PublishedVersion] >= d.[Version] WHERE s.[ProjectId] IS NOT NULL;
                IF NOT EXISTS (SELECT 1 FROM @scopes) RETURN;
            
                -- Serialize before allocating identity values, not after. The lock is
                -- transaction-owned and is held through the originating write's commit.
                DECLARE @result int;
                EXEC @result = sys.sp_getapplock @Resource = N'SynTrace.TraceabilityPublication',
                    @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
                IF @result < 0 THROW 51001, 'Traceability publication is busy.', 1;
            
                INSERT INTO [dbo].[TraceabilityChanges]
                    ([CompanyId], [ProjectId], [SourceId], [RequirementId], [CreatedAtUtc])
                SELECT CompanyId, ProjectId, SourceId, RequirementId, SYSUTCDATETIME() FROM @scopes;
            END;
            """);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        Install(migrationBuilder, """
            ALTER TRIGGER [dbo].[TR_Traceability_KnowledgeSourceVersions] ON [dbo].[KnowledgeSourceVersions]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM inserted AS i INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = i.[SourceId] AND s.[PublishedVersion] = i.[Number] WHERE s.[ProjectId] IS NOT NULL
                UNION
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM deleted AS d INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = d.[SourceId] AND s.[PublishedVersion] = d.[Number] WHERE s.[ProjectId] IS NOT NULL;
                IF NOT EXISTS (SELECT 1 FROM @scopes) RETURN;
            
                -- Serialize before allocating identity values, not after. The lock is
                -- transaction-owned and is held through the originating write's commit.
                DECLARE @result int;
                EXEC @result = sys.sp_getapplock @Resource = N'SynTrace.TraceabilityPublication',
                    @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
                IF @result < 0 THROW 51001, 'Traceability publication is busy.', 1;
            
                INSERT INTO [dbo].[TraceabilityChanges]
                    ([CompanyId], [ProjectId], [SourceId], [RequirementId], [CreatedAtUtc])
                SELECT CompanyId, ProjectId, SourceId, RequirementId, SYSUTCDATETIME() FROM @scopes;
            END;
            """);

        Install(migrationBuilder, """
            ALTER TRIGGER [dbo].[TR_Traceability_KnowledgeEvidence] ON [dbo].[KnowledgeEvidence]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM inserted AS i INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = i.[SourceId] AND s.[PublishedVersion] = i.[Version] WHERE s.[ProjectId] IS NOT NULL
                UNION
                SELECT s.[CompanyId], s.[ProjectId], s.[Id], CAST(NULL AS uniqueidentifier) FROM deleted AS d INNER JOIN [dbo].[KnowledgeSources] s ON s.[Id] = d.[SourceId] AND s.[PublishedVersion] = d.[Version] WHERE s.[ProjectId] IS NOT NULL;
                IF NOT EXISTS (SELECT 1 FROM @scopes) RETURN;
            
                -- Serialize before allocating identity values, not after. The lock is
                -- transaction-owned and is held through the originating write's commit.
                DECLARE @result int;
                EXEC @result = sys.sp_getapplock @Resource = N'SynTrace.TraceabilityPublication',
                    @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
                IF @result < 0 THROW 51001, 'Traceability publication is busy.', 1;
            
                INSERT INTO [dbo].[TraceabilityChanges]
                    ([CompanyId], [ProjectId], [SourceId], [RequirementId], [CreatedAtUtc])
                SELECT CompanyId, ProjectId, SourceId, RequirementId, SYSUTCDATETIME() FROM @scopes;
            END;
            """);
    }

    private static void Install(MigrationBuilder builder, string sql) =>
        builder.Sql("EXEC(N'" + sql.Replace("'", "''") + "');");
}
