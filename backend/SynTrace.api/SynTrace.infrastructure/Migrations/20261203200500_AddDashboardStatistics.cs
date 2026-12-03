using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddDashboardStatistics : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(name: "StatusCategory", table: "JiraIssues",
                type: "nvarchar(32)", maxLength: 32, nullable: true);

            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'Dashboard.Read';

                INSERT INTO [AspNetRoleClaims] ([RoleId], [ClaimType], [ClaimValue])
                SELECT r.[Id], N'syntrace:permission', N'Dashboard.Read'
                FROM [AspNetRoles] r
                WHERE r.[NormalizedName] COLLATE Latin1_General_100_BIN2 = N'ADMIN';
                """);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'Dashboard.Read';
                """);
            migrationBuilder.DropColumn(name: "StatusCategory", table: "JiraIssues");
        }
    }
}
