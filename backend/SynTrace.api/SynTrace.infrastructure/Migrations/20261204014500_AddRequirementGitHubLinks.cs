using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261204014500_AddRequirementGitHubLinks")]
public sealed class AddRequirementGitHubLinks : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "RequirementGitHubLinks",
            columns: t => new
            {
                Id = t.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                SourceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                RequirementId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                EvidenceId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                SourceVersion = t.Column<int>(type: "int", nullable: false),
                BindingId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                RepositoryId = t.Column<long>(type: "bigint", nullable: false),
                Kind = t.Column<string>(type: "nvarchar(24)", maxLength: 24, nullable: false),
                EntityId = t.Column<string>(type: "nvarchar(128)", maxLength: 128, nullable: false),
                GitHubSourceVersion = t.Column<long>(type: "bigint", nullable: false),
                CreatedByEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_RequirementGitHubLinks", x => x.Id));
        migrationBuilder.CreateIndex(name: "IX_RequirementGitHubLinks_SourceId_RequirementId",
            table: "RequirementGitHubLinks", columns: new[] { "SourceId", "RequirementId" });
    }

    protected override void Down(MigrationBuilder migrationBuilder) =>
        migrationBuilder.DropTable(name: "RequirementGitHubLinks");
}
