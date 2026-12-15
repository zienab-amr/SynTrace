using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddOrganizationOnboarding : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<int>(name: "OnboardingCurrentStep", table: "Companies", type: "int", nullable: true);
            migrationBuilder.AddColumn<string>(name: "OnboardingIndustry", table: "Companies", type: "nvarchar(120)", maxLength: 120, nullable: true);
            migrationBuilder.AddColumn<string>(name: "OnboardingTeamSize", table: "Companies", type: "nvarchar(32)", maxLength: 32, nullable: true);
            migrationBuilder.AddColumn<string>(name: "OnboardingOutcome", table: "Companies", type: "nvarchar(16)", maxLength: 16, nullable: true);
            migrationBuilder.AddColumn<DateTimeOffset>(name: "OnboardingFinishedAt", table: "Companies", type: "datetimeoffset", nullable: true);
            migrationBuilder.AddColumn<DateTimeOffset>(name: "OnboardingUpdatedAt", table: "Companies", type: "datetimeoffset", nullable: true);
            migrationBuilder.AddColumn<string>(name: "OnboardingRevision", table: "Companies", type: "nvarchar(32)", maxLength: 32, nullable: true);

            // Old device-local completion cannot be recovered from SQL. Leave it
            // unknown/not started rather than inventing completion for a company.
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'Onboarding.Manage';

                INSERT INTO [AspNetRoleClaims] ([RoleId], [ClaimType], [ClaimValue])
                SELECT r.[Id], N'syntrace:permission', N'Onboarding.Manage'
                FROM [AspNetRoles] r
                WHERE r.[NormalizedName] COLLATE Latin1_General_100_BIN2 = N'ADMIN';
                """);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'Onboarding.Manage';
                """);
            foreach (var column in new[] { "OnboardingCurrentStep", "OnboardingIndustry", "OnboardingTeamSize",
                "OnboardingOutcome", "OnboardingFinishedAt", "OnboardingUpdatedAt", "OnboardingRevision" })
                migrationBuilder.DropColumn(name: column, table: "Companies");
        }
    }
}
