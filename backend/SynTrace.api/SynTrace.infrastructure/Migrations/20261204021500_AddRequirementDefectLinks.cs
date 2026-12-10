using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261204021500_AddRequirementDefectLinks")]
public sealed class AddRequirementDefectLinks : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "RequirementDefectLinks",
            columns: t => new
            {
                Id = t.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                SourceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                RequirementId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                EvidenceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                SourceVersion = t.Column<int>(type: "int", nullable: false),
                ConnectionId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                JiraIssueId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                IssueExternalId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                TestExecutionId = t.Column<Guid>(type: "uniqueidentifier", nullable: true),
                CreatedByEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_RequirementDefectLinks", x => x.Id));
        migrationBuilder.CreateIndex(name: "IX_RequirementDefectLinks_SourceId_RequirementId",
            table: "RequirementDefectLinks", columns: new[] { "SourceId", "RequirementId" });
    }

    protected override void Down(MigrationBuilder migrationBuilder) =>
        migrationBuilder.DropTable(name: "RequirementDefectLinks");
}
