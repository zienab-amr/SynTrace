using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261207213000_AddJiraWritePreviewRevisions")]
public sealed class AddJiraWritePreviewRevisions : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "JiraWritePreviewRevisions",
            columns: t => new
            {
                PreviewId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                Revision = t.Column<int>(type: "int", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                EmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                Status = t.Column<string>(type: "nvarchar(16)", maxLength: 16, nullable: false),
                ScopeJson = t.Column<string>(type: "nvarchar(max)", nullable: false),
                ActionsJson = t.Column<string>(type: "nvarchar(max)", nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                ExpiresAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t => t.PrimaryKey("PK_JiraWritePreviewRevisions", x => new { x.PreviewId, x.Revision }));
        migrationBuilder.CreateIndex("IX_JiraWritePreviewRevisions_ExpiresAtUtc", "JiraWritePreviewRevisions", "ExpiresAtUtc");
    }
    protected override void Down(MigrationBuilder migrationBuilder) =>
        migrationBuilder.DropTable("JiraWritePreviewRevisions");
}
