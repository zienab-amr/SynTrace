using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class SeedJiraTasksPermissions : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            // Previously unknown keys could not confer authority. Remove dormant
            // claims before enabling them, then seed the existing recovery role.
            // Other roles remain unchanged until explicitly granted these permissions.
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 IN (N'Tasks.Read', N'Tasks.ReadOwn');

                INSERT INTO [AspNetRoleClaims] ([RoleId], [ClaimType], [ClaimValue])
                SELECT r.[Id], N'syntrace:permission', p.[Permission]
                FROM [AspNetRoles] r
                CROSS JOIN (VALUES (N'Tasks.Read'), (N'Tasks.ReadOwn')) p([Permission])
                WHERE r.[NormalizedName] COLLATE Latin1_General_100_BIN2 = N'ADMIN';
                """);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 IN (N'Tasks.Read', N'Tasks.ReadOwn');
                """);
        }
    }
}
