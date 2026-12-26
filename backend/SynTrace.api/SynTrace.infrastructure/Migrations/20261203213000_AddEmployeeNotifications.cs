using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable
namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddEmployeeNotifications : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(name: "EmployeeNotifications", columns: table => new
                {
                    Id = table.Column<string>(type: "varchar(64)", maxLength: 64, unicode: false, nullable: false),
                    CompanyId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    EmployeeId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    Source = table.Column<string>(type: "nvarchar(16)", maxLength: 16, nullable: false),
                    EventType = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                    Title = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                    Description = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: false),
                    ProjectId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: true),
                    ResourceId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: true),
                    JiraConnectionId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: true),
                    JiraProjectExternalId = table.Column<string>(type: "nvarchar(128)", maxLength: 128, nullable: true),
                    GitHubBindingId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: true),
                    CreatedAtUtc = table.Column<DateTime>(type: "datetime2", nullable: false),
                    ReadAtUtc = table.Column<DateTime>(type: "datetime2", nullable: true)
                }, constraints: table => table.PrimaryKey("PK_EmployeeNotifications", x => x.Id));
            migrationBuilder.CreateIndex(name: "IX_EmployeeNotifications_EmployeeId_CreatedAtUtc",
                table: "EmployeeNotifications", columns: new[] { "EmployeeId", "CreatedAtUtc" });
            migrationBuilder.CreateTable(name: "NotificationPreferences", columns: table => new
                {
                    EmployeeId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    CompanyId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    JiraEnabled = table.Column<bool>(type: "bit", nullable: false),
                    GitHubEnabled = table.Column<bool>(type: "bit", nullable: false),
                    InternalEnabled = table.Column<bool>(type: "bit", nullable: false)
                }, constraints: table => table.PrimaryKey("PK_NotificationPreferences", x => x.EmployeeId));
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims] WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'Notifications.Read';
                INSERT INTO [AspNetRoleClaims] ([RoleId], [ClaimType], [ClaimValue])
                SELECT [Id], N'syntrace:permission', N'Notifications.Read' FROM [AspNetRoles]
                WHERE [NormalizedName] COLLATE Latin1_General_100_BIN2 = N'ADMIN';
                """);
        }
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims] WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'Notifications.Read';
                """);
            migrationBuilder.DropTable("EmployeeNotifications");
            migrationBuilder.DropTable("NotificationPreferences");
        }
    }
}
