using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class EnableDelegatableOrganizationPermissions : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            // Previously reserved keys were ignored even if a legacy row existed.
            // Remove those dormant claims before enabling delegation; do not silently grant them to custom roles.
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 IN (N'Employees.Create', N'Employees.Update', N'Employees.Delete', N'Employees.AssignRoles', N'Roles.Read', N'Roles.Create', N'Roles.Update', N'Roles.Delete', N'Roles.ManagePermissions', N'Projects.ManageMembers', N'Jira.ManageCompanyConnection', N'Jira.Sync', N'Jira.ManageWebhooks', N'Jira.ManageProjectMapping', N'GitHub.ManageCompanyConnection', N'GitHub.ManageBindings', N'GitHub.Sync', N'Audit.Read');

                -- Preserve the effective rights of existing organization administrators as explicit claims.
                INSERT INTO [AspNetRoleClaims] ([RoleId], [ClaimType], [ClaimValue])
                SELECT r.[Id], N'syntrace:permission', p.[Permission]
                FROM [AspNetRoles] r
                CROSS JOIN (VALUES
                    (N'Employees.Create'),
                    (N'Employees.Update'),
                    (N'Employees.Delete'),
                    (N'Employees.AssignRoles'),
                    (N'Roles.Read'),
                    (N'Roles.Create'),
                    (N'Roles.Update'),
                    (N'Roles.Delete'),
                    (N'Roles.ManagePermissions'),
                    (N'Projects.ManageMembers'),
                    (N'Jira.ManageCompanyConnection'),
                    (N'Jira.Sync'),
                    (N'Jira.ManageWebhooks'),
                    (N'Jira.ManageProjectMapping'),
                    (N'GitHub.ManageCompanyConnection'),
                    (N'GitHub.ManageBindings'),
                    (N'GitHub.Sync'),
                    (N'Audit.Read'),
                    (N'Projects.AccessAll'),
                    (N'Clients.AccessUnlinkedKnowledge'),
                    (N'Roles.DelegateAll')
                ) p([Permission])
                WHERE r.[NormalizedName] COLLATE Latin1_General_100_BIN2 = N'ADMIN'
                    AND NOT EXISTS (
                        SELECT 1 FROM [AspNetRoleClaims] c
                        WHERE c.[RoleId] = r.[Id]
                            AND c.[ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                            AND c.[ClaimValue] COLLATE Latin1_General_100_BIN2 = p.[Permission]
                    );
                """);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            // New delegated grants cannot be losslessly distinguished from migrated rights.
            // Recover the pre-migration database backup instead of silently discarding grants.
            throw new System.NotSupportedException("Restore the pre-delegation database backup to downgrade authorization.");
        }
    }
}
