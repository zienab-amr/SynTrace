using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261208001000_AddJiraExecutionLedger")]
public sealed class AddJiraExecutionLedger : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "JiraExecutionSteps",
            columns: t => new
            {
                PreviewId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                Revision = t.Column<int>(type: "int", nullable: false),
                StepIndex = t.Column<int>(type: "int", nullable: false),
                ActionIndex = t.Column<int>(type: "int", nullable: false),
                ParentStepIndex = t.Column<int>(type: "int", nullable: true),
                Operation = t.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                PlanFingerprint = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                StepFingerprint = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                TargetIssueId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true),
                TargetIssueKey = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true),
                State = t.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                AttemptId = t.Column<Guid>(type: "uniqueidentifier", nullable: true),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                AttemptStartedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                CompletedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                HttpStatus = t.Column<int>(type: "int", nullable: true),
                ResultIssueId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true),
                ResultIssueKey = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true),
                ResultCommentId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_JiraExecutionSteps", x => new { x.PreviewId, x.Revision, x.StepIndex });
                t.ForeignKey("FK_JiraExecutionSteps_JiraWritePreviewRevisions_PreviewId_Revision",
                    x => new { x.PreviewId, x.Revision }, "JiraWritePreviewRevisions",
                    new[] { "PreviewId", "Revision" }, onDelete: ReferentialAction.Cascade);
            });
    }

    protected override void Down(MigrationBuilder migrationBuilder) =>
        migrationBuilder.DropTable("JiraExecutionSteps");
}
