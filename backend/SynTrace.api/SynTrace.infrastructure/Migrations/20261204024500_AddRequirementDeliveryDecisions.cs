using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261204024500_AddRequirementDeliveryDecisions")]
public sealed class AddRequirementDeliveryDecisions : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "RequirementDeliveryDecisions",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                SourceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                RequirementId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                EvidenceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                SourceVersion = t.Column<int>(type: "int", nullable: false),
                Sequence = t.Column<int>(type: "int", nullable: false),
                Decision = t.Column<string>(type: "nvarchar(16)", maxLength: 16, nullable: false),
                Fingerprint = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                Note = t.Column<string>(type: "nvarchar(2000)", maxLength: 2000, nullable: false),
                ReviewedByEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ReviewedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_RequirementDeliveryDecisions", x => x.Id));
        migrationBuilder.CreateIndex(name: "IX_RequirementDeliveryDecisions_SourceId_RequirementId_Sequence",
            table: "RequirementDeliveryDecisions", columns: new[] { "SourceId", "RequirementId", "Sequence" }, unique: true);
    }

    protected override void Down(MigrationBuilder migrationBuilder) =>
        migrationBuilder.DropTable(name: "RequirementDeliveryDecisions");
}
