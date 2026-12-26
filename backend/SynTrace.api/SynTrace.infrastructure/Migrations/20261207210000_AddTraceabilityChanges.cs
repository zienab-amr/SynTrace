using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261207210000_AddTraceabilityChanges")]
public sealed class AddTraceabilityChanges : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "TraceabilityChanges",
            columns: t => new
            {
                Id = t.Column<long>(type: "bigint", nullable: false).Annotation("SqlServer:Identity", "1, 1"),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: true),
                SourceId = t.Column<Guid>(type: "uniqueidentifier", nullable: true),
                RequirementId = t.Column<Guid>(type: "uniqueidentifier", nullable: true),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_TraceabilityChanges", x => x.Id));
        migrationBuilder.CreateIndex(name: "IX_TraceabilityChanges_CompanyId_Id",
            table: "TraceabilityChanges", columns: new[] { "CompanyId", "Id" });

        Install(migrationBuilder, """
            CREATE TRIGGER [dbo].[TR_Traceability_RequirementJiraLinks] ON [dbo].[RequirementJiraLinks]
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
                SELECT i.[CompanyId], i.[ProjectId], i.[SourceId], i.[RequirementId] FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], d.[SourceId], d.[RequirementId] FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_RequirementGitHubLinks] ON [dbo].[RequirementGitHubLinks]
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
                SELECT i.[CompanyId], i.[ProjectId], i.[SourceId], i.[RequirementId] FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], d.[SourceId], d.[RequirementId] FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_RequirementTestCases] ON [dbo].[RequirementTestCases]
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
                SELECT i.[CompanyId], i.[ProjectId], i.[SourceId], i.[RequirementId] FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], d.[SourceId], d.[RequirementId] FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_RequirementDefectLinks] ON [dbo].[RequirementDefectLinks]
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
                SELECT i.[CompanyId], i.[ProjectId], i.[SourceId], i.[RequirementId] FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], d.[SourceId], d.[RequirementId] FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_RequirementDeliveryDecisions] ON [dbo].[RequirementDeliveryDecisions]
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
                SELECT i.[CompanyId], i.[ProjectId], i.[SourceId], i.[RequirementId] FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], d.[SourceId], d.[RequirementId] FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_RequirementTestExecutions] ON [dbo].[RequirementTestExecutions]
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
                SELECT t.[CompanyId], t.[ProjectId], t.[SourceId], t.[RequirementId] FROM inserted AS i INNER JOIN [dbo].[RequirementTestCases] t ON t.[Id] = i.[TestCaseId]
                UNION
                SELECT t.[CompanyId], t.[ProjectId], t.[SourceId], t.[RequirementId] FROM deleted AS d INNER JOIN [dbo].[RequirementTestCases] t ON t.[Id] = d.[TestCaseId];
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
            CREATE TRIGGER [dbo].[TR_Traceability_KnowledgeSources] ON [dbo].[KnowledgeSources]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                IF NOT EXISTS (SELECT [Id], [CompanyId], [ProjectId], [ClientId], [Kind], [PublishedVersion], [Withdrawn] FROM inserted EXCEPT SELECT [Id], [CompanyId], [ProjectId], [ClientId], [Kind], [PublishedVersion], [Withdrawn] FROM deleted)
                   AND NOT EXISTS (SELECT [Id], [CompanyId], [ProjectId], [ClientId], [Kind], [PublishedVersion], [Withdrawn] FROM deleted EXCEPT SELECT [Id], [CompanyId], [ProjectId], [ClientId], [Kind], [PublishedVersion], [Withdrawn] FROM inserted)
                    RETURN;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT i.[CompanyId], i.[ProjectId], i.[Id], CAST(NULL AS uniqueidentifier) FROM inserted AS i WHERE i.[ProjectId] IS NOT NULL AND i.[PublishedVersion] IS NOT NULL
                UNION
                SELECT d.[CompanyId], d.[ProjectId], d.[Id], CAST(NULL AS uniqueidentifier) FROM deleted AS d WHERE d.[ProjectId] IS NOT NULL AND d.[PublishedVersion] IS NOT NULL;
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
            CREATE TRIGGER [dbo].[TR_Traceability_KnowledgeSourceVersions] ON [dbo].[KnowledgeSourceVersions]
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
            CREATE TRIGGER [dbo].[TR_Traceability_KnowledgeEvidence] ON [dbo].[KnowledgeEvidence]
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

        Install(migrationBuilder, """
            CREATE TRIGGER [dbo].[TR_Traceability_Projects] ON [dbo].[Projects]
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
                SELECT i.[CompanyId], i.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_Clients] ON [dbo].[Clients]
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
                SELECT i.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_Companies] ON [dbo].[Companies]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                IF NOT EXISTS (SELECT [CompanyId], [LifecycleRevision], [SuspendedAtUtc] FROM inserted EXCEPT SELECT [CompanyId], [LifecycleRevision], [SuspendedAtUtc] FROM deleted)
                   AND NOT EXISTS (SELECT [CompanyId], [LifecycleRevision], [SuspendedAtUtc] FROM deleted EXCEPT SELECT [CompanyId], [LifecycleRevision], [SuspendedAtUtc] FROM inserted)
                    RETURN;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT i.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_JiraIssues] ON [dbo].[JiraIssues]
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
                SELECT i.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_JiraProjects] ON [dbo].[JiraProjects]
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
                SELECT i.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_JiraConnections] ON [dbo].[JiraConnections]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                IF NOT EXISTS (SELECT [Id], [CompanyId], [CloudId], [JiraConnectionType], [status], [LastSyncedAt], [SyncStatus] FROM inserted EXCEPT SELECT [Id], [CompanyId], [CloudId], [JiraConnectionType], [status], [LastSyncedAt], [SyncStatus] FROM deleted)
                   AND NOT EXISTS (SELECT [Id], [CompanyId], [CloudId], [JiraConnectionType], [status], [LastSyncedAt], [SyncStatus] FROM deleted EXCEPT SELECT [Id], [CompanyId], [CloudId], [JiraConnectionType], [status], [LastSyncedAt], [SyncStatus] FROM inserted)
                    RETURN;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT i.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i WHERE i.[JiraConnectionType] = 0
                UNION
                SELECT d.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d WHERE d.[JiraConnectionType] = 0;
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
            CREATE TRIGGER [dbo].[TR_Traceability_GitHubConnections] ON [dbo].[GitHubConnections]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                IF NOT EXISTS (SELECT [CompanyId], [InstallationId], [IsActive], [IsSuspended] FROM inserted EXCEPT SELECT [CompanyId], [InstallationId], [IsActive], [IsSuspended] FROM deleted)
                   AND NOT EXISTS (SELECT [CompanyId], [InstallationId], [IsActive], [IsSuspended] FROM deleted EXCEPT SELECT [CompanyId], [InstallationId], [IsActive], [IsSuspended] FROM inserted)
                    RETURN;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT i.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], CAST(NULL AS nvarchar(450)), CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_GitHubRepositoryBindings] ON [dbo].[GitHubRepositoryBindings]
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
                SELECT i.[CompanyId], i.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i
                UNION
                SELECT d.[CompanyId], d.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d;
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
            CREATE TRIGGER [dbo].[TR_Traceability_GitHubRepositorySync] ON [dbo].[GitHubRepositorySync]
            AFTER INSERT, UPDATE, DELETE
            AS
            BEGIN
                IF ROWCOUNT_BIG() = 0 RETURN;
                SET NOCOUNT ON;
                IF NOT EXISTS (SELECT [BindingId], [RequestedVersion], [CompletedVersion], [LastSuccessAtUtc], [LastFailure], [Revoked] FROM inserted EXCEPT SELECT [BindingId], [RequestedVersion], [CompletedVersion], [LastSuccessAtUtc], [LastFailure], [Revoked] FROM deleted)
                   AND NOT EXISTS (SELECT [BindingId], [RequestedVersion], [CompletedVersion], [LastSuccessAtUtc], [LastFailure], [Revoked] FROM deleted EXCEPT SELECT [BindingId], [RequestedVersion], [CompletedVersion], [LastSuccessAtUtc], [LastFailure], [Revoked] FROM inserted)
                    RETURN;
                DECLARE @scopes TABLE (
                    CompanyId nvarchar(450) NOT NULL, ProjectId nvarchar(450) NULL,
                    SourceId uniqueidentifier NULL, RequirementId uniqueidentifier NULL
                );
                INSERT INTO @scopes (CompanyId, ProjectId, SourceId, RequirementId)
                SELECT b.[CompanyId], b.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i INNER JOIN [dbo].[GitHubRepositoryBindings] b ON b.[Id] = i.[BindingId]
                UNION
                SELECT b.[CompanyId], b.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d INNER JOIN [dbo].[GitHubRepositoryBindings] b ON b.[Id] = d.[BindingId];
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
            CREATE TRIGGER [dbo].[TR_Traceability_GitHubSyncedItems] ON [dbo].[GitHubSyncedItems]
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
                SELECT b.[CompanyId], b.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM inserted AS i INNER JOIN [dbo].[GitHubRepositoryBindings] b ON b.[Id] = i.[BindingId]
                UNION
                SELECT b.[CompanyId], b.[ProjectId], CAST(NULL AS uniqueidentifier), CAST(NULL AS uniqueidentifier) FROM deleted AS d INNER JOIN [dbo].[GitHubRepositoryBindings] b ON b.[Id] = d.[BindingId];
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

        // Existing tenants need an authoritative rebuild even if no new
        // traceability mutation occurs after migration. No FK: a deletion
        // invalidation must survive the deleted organization.
        migrationBuilder.Sql("""
            DECLARE @result int;
            EXEC @result = sys.sp_getapplock @Resource = N'SynTrace.TraceabilityPublication',
                @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
            IF @result < 0 THROW 51001, 'Traceability publication is busy.', 1;
            INSERT INTO [dbo].[TraceabilityChanges] ([CompanyId], [CreatedAtUtc])
            SELECT [CompanyId], SYSUTCDATETIME() FROM [dbo].[Companies];
            """);
    }

    // CREATE TRIGGER must start its own batch, including when EF generates
    // an idempotent migration script.
    private static void Install(MigrationBuilder builder, string sql) =>
        builder.Sql("EXEC(N'" + sql.Replace("'", "''") + "');");

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_RequirementJiraLinks];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_RequirementGitHubLinks];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_RequirementTestCases];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_RequirementDefectLinks];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_RequirementDeliveryDecisions];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_RequirementTestExecutions];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_KnowledgeSources];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_KnowledgeSourceVersions];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_KnowledgeEvidence];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_Projects];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_Clients];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_Companies];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_JiraIssues];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_JiraProjects];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_JiraConnections];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_GitHubConnections];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_GitHubRepositoryBindings];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_GitHubRepositorySync];");
        migrationBuilder.Sql("DROP TRIGGER IF EXISTS [dbo].[TR_Traceability_GitHubSyncedItems];");
        migrationBuilder.DropTable("TraceabilityChanges");
    }
}
