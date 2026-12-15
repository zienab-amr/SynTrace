using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261204013000_AddJiraIssueHierarchy")]
public sealed class AddJiraIssueHierarchy : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<bool>(name: "ParentKnown", table: "JiraIssues",
            type: "bit", nullable: false, defaultValue: false);
        migrationBuilder.AddColumn<string>(name: "ParentExternalId", table: "JiraIssues",
            type: "nvarchar(64)", maxLength: 64, nullable: true);
        migrationBuilder.CreateIndex(name: "IX_JiraIssues_CompanyId_ProjectExternalId_ParentExternalId",
            table: "JiraIssues", columns: new[] { "CompanyId", "ProjectExternalId", "ParentExternalId" });
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex(name: "IX_JiraIssues_CompanyId_ProjectExternalId_ParentExternalId", table: "JiraIssues");
        migrationBuilder.DropColumn(name: "ParentExternalId", table: "JiraIssues");
        migrationBuilder.DropColumn(name: "ParentKnown", table: "JiraIssues");
    }
}
