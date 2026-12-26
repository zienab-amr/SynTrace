using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261208020000_AddMeetingPublicationLedger")]
public sealed class AddMeetingPublicationLedger : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "MeetingPublications",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                LogicalKey = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                RequestKey = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                EmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                MeetingId = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                DraftId = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                ItemId = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                MeetingProject = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                JiraProjectId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                JiraProjectKey = t.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false),
                ConnectionId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                CloudId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                JiraAccountId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ApprovedRevision = t.Column<int>(type: "int", nullable: false),
                RequestId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                PayloadFingerprint = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                PayloadJson = t.Column<string>(type: "nvarchar(max)", nullable: false),
                ParentIssueTypeId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                SubtaskIssueTypeId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true),
                State = t.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_MeetingPublications", x => x.Id);

            });
        migrationBuilder.CreateIndex("IX_MeetingPublications_LogicalKey", "MeetingPublications", "LogicalKey", unique: true);
        migrationBuilder.CreateIndex("IX_MeetingPublications_RequestKey", "MeetingPublications", "RequestKey", unique: true);
        migrationBuilder.CreateTable(
            name: "MeetingPublicationSteps",
            columns: t => new
            {
                PublicationId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                StepIndex = t.Column<int>(type: "int", nullable: false),
                ParentStepIndex = t.Column<int>(type: "int", nullable: true),
                Operation = t.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                PayloadJson = t.Column<string>(type: "nvarchar(max)", nullable: false),
                StepFingerprint = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                CorrelationMarker = t.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false),
                State = t.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                AttemptId = t.Column<Guid>(type: "uniqueidentifier", nullable: true),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                AttemptStartedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                CompletedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                HttpStatus = t.Column<int>(type: "int", nullable: true),
                ResultIssueId = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true),
                ResultIssueKey = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_MeetingPublicationSteps", x => new { x.PublicationId, x.StepIndex });
                t.ForeignKey("FK_MeetingPublicationSteps_MeetingPublications_PublicationId",
                    x => x.PublicationId, "MeetingPublications", "Id", onDelete: ReferentialAction.Cascade);
            });

    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropTable("MeetingPublicationSteps");
        migrationBuilder.DropTable("MeetingPublications");
    }
}
