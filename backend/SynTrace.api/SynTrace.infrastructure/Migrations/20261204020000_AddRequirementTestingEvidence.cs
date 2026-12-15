using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261204020000_AddRequirementTestingEvidence")]
public sealed class AddRequirementTestingEvidence : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "RequirementTestCases",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                SourceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                RequirementId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                EvidenceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                SourceVersion = t.Column<int>(type: "int", nullable: false),
                Title = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                Steps = t.Column<string>(type: "nvarchar(4000)", maxLength: 4000, nullable: false),
                ExpectedResult = t.Column<string>(type: "nvarchar(2000)", maxLength: 2000, nullable: false),
                CreatedByEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_RequirementTestCases", x => x.Id));
        migrationBuilder.CreateIndex(name: "IX_RequirementTestCases_SourceId_RequirementId",
            table: "RequirementTestCases", columns: new[] { "SourceId", "RequirementId" });
        migrationBuilder.CreateTable(
            name: "RequirementTestExecutions",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                TestCaseId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                Sequence = t.Column<int>(type: "int", nullable: false),
                Outcome = t.Column<string>(type: "nvarchar(16)", maxLength: 16, nullable: false),
                ObservedResult = t.Column<string>(type: "nvarchar(2000)", maxLength: 2000, nullable: false),
                EvidenceNote = t.Column<string>(type: "nvarchar(4000)", maxLength: 4000, nullable: false),
                RecordedByEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                RecordedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_RequirementTestExecutions", x => x.Id));
        migrationBuilder.CreateIndex(name: "IX_RequirementTestExecutions_TestCaseId_Sequence",
            table: "RequirementTestExecutions", columns: new[] { "TestCaseId", "Sequence" }, unique: true);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropTable(name: "RequirementTestExecutions");
        migrationBuilder.DropTable(name: "RequirementTestCases");
    }
}
