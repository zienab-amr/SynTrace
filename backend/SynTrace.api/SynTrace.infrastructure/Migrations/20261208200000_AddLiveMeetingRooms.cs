using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261208200000_AddLiveMeetingRooms")]
public sealed class AddLiveMeetingRooms : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "MeetingRooms",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                ProjectId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                HostEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                Title = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                MediaRoomName = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                MediaRoomSid = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: true),
                Status = t.Column<int>(type: "int", nullable: false),
                ProcessingStatus = t.Column<int>(type: "int", nullable: false),
                AiSessionId = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: true),
                AnalysisSourceId = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: true),
                NextTranscriptSequence = t.Column<long>(type: "bigint", nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                StartedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                EndedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                RowVersion = t.Column<byte[]>(type: "rowversion", rowVersion: true, nullable: false)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_MeetingRooms", x => x.Id);
                t.UniqueConstraint("AK_MeetingRooms_CompanyId_Id", x => new { x.CompanyId, x.Id });
                t.ForeignKey(name: "FK_MeetingRooms_Projects_ProjectId", column: x => x.ProjectId, principalTable: "Projects", principalColumn: "ProjectId", onDelete: ReferentialAction.NoAction);
                t.ForeignKey(name: "FK_MeetingRooms_Companies_CompanyId", column: x => x.CompanyId, principalTable: "Companies", principalColumn: "CompanyId", onDelete: ReferentialAction.NoAction);
                t.CheckConstraint("CK_MeetingRooms_Sequence", "[NextTranscriptSequence] >= 1");
                t.CheckConstraint("CK_MeetingRooms_Status", "[Status] BETWEEN 0 AND 6 AND [ProcessingStatus] BETWEEN 0 AND 4");
            });
        migrationBuilder.CreateIndex(name: "IX_MeetingRooms_ProjectId", table: "MeetingRooms", column: "ProjectId");
        migrationBuilder.CreateIndex(name: "IX_MeetingRooms_MediaRoomName", table: "MeetingRooms", column: "MediaRoomName", unique: true);
        migrationBuilder.CreateIndex(name: "IX_MeetingRooms_CompanyId_CreatedAtUtc", table: "MeetingRooms", columns: new[] { "CompanyId", "CreatedAtUtc" });

        migrationBuilder.CreateTable(
            name: "MeetingInvitations",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                MeetingRoomId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CreatedByEmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                TokenHash = t.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                ExpiresAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                RevokedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                MaxUses = t.Column<int>(type: "int", nullable: false),
                UseCount = t.Column<int>(type: "int", nullable: false),
                RowVersion = t.Column<byte[]>(type: "rowversion", rowVersion: true, nullable: false)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_MeetingInvitations", x => x.Id);
                t.UniqueConstraint("AK_MeetingInvitations_CompanyId_MeetingRoomId_Id", x => new { x.CompanyId, x.MeetingRoomId, x.Id });
                t.ForeignKey(name: "FK_MeetingInvitations_MeetingRooms_CompanyId_MeetingRoomId", columns: x => new { x.CompanyId, x.MeetingRoomId }, principalTable: "MeetingRooms", principalColumns: new[] { "CompanyId", "Id" }, onDelete: ReferentialAction.Cascade);
                t.CheckConstraint("CK_MeetingInvitations_Usage", "[MaxUses] > 0 AND [UseCount] >= 0 AND [UseCount] <= [MaxUses]");
                t.CheckConstraint("CK_MeetingInvitations_Expiry", "[ExpiresAtUtc] > [CreatedAtUtc]");
            });
        migrationBuilder.CreateIndex(name: "IX_MeetingInvitations_TokenHash", table: "MeetingInvitations", column: "TokenHash", unique: true);

        migrationBuilder.CreateTable(
            name: "MeetingParticipants",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                MeetingRoomId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                Kind = t.Column<int>(type: "int", nullable: false),
                EmployeeId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: true),
                InvitationId = t.Column<Guid>(type: "uniqueidentifier", nullable: true),
                MediaIdentity = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                DisplayName = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                CreatedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false),
                FirstJoinedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                LastLeftAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                RemovedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                TranscriptionConsentAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                TranscriptionConsentWithdrawnAtUtc = t.Column<DateTime>(type: "datetime2", nullable: true),
                RowVersion = t.Column<byte[]>(type: "rowversion", rowVersion: true, nullable: false)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_MeetingParticipants", x => x.Id);
                t.UniqueConstraint("AK_MeetingParticipants_CompanyId_MeetingRoomId_Id", x => new { x.CompanyId, x.MeetingRoomId, x.Id });
                t.ForeignKey(name: "FK_MeetingParticipants_MeetingRooms_CompanyId_MeetingRoomId", columns: x => new { x.CompanyId, x.MeetingRoomId }, principalTable: "MeetingRooms", principalColumns: new[] { "CompanyId", "Id" }, onDelete: ReferentialAction.Cascade);
                t.ForeignKey(name: "FK_MeetingParticipants_MeetingInvitations_CompanyId_MeetingRoomId_InvitationId", columns: x => new { x.CompanyId, x.MeetingRoomId, x.InvitationId }, principalTable: "MeetingInvitations", principalColumns: new[] { "CompanyId", "MeetingRoomId", "Id" }, onDelete: ReferentialAction.NoAction);
                t.CheckConstraint("CK_MeetingParticipants_Kind", "([Kind] = 0 AND [EmployeeId] IS NOT NULL AND [InvitationId] IS NULL) OR ([Kind] = 1 AND [EmployeeId] IS NULL AND [InvitationId] IS NOT NULL) OR ([Kind] = 2 AND [EmployeeId] IS NULL AND [InvitationId] IS NULL)");
            });
        migrationBuilder.CreateIndex(name: "IX_MeetingParticipants_MeetingRoomId_MediaIdentity", table: "MeetingParticipants", columns: new[] { "MeetingRoomId", "MediaIdentity" }, unique: true);
        migrationBuilder.CreateIndex(name: "IX_MeetingParticipants_MeetingRoomId_EmployeeId", table: "MeetingParticipants", columns: new[] { "MeetingRoomId", "EmployeeId" }, unique: true, filter: "[EmployeeId] IS NOT NULL");
        migrationBuilder.CreateIndex(name: "IX_MeetingParticipants_CompanyId_MeetingRoomId_InvitationId", table: "MeetingParticipants", columns: new[] { "CompanyId", "MeetingRoomId", "InvitationId" });

        migrationBuilder.CreateTable(
            name: "MeetingTranscriptSegments",
            columns: t => new
            {
                Id = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = t.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                MeetingRoomId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                ParticipantId = t.Column<Guid>(type: "uniqueidentifier", nullable: false),
                SourceSegmentId = t.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                SequenceNumber = t.Column<long>(type: "bigint", nullable: false),
                StartOffsetMs = t.Column<long>(type: "bigint", nullable: false),
                EndOffsetMs = t.Column<long>(type: "bigint", nullable: false),
                Text = t.Column<string>(type: "nvarchar(4000)", maxLength: 4000, nullable: false),
                Language = t.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: true),
                ReceivedAtUtc = t.Column<DateTime>(type: "datetime2", nullable: false)
            },
            constraints: t =>
            {
                t.PrimaryKey("PK_MeetingTranscriptSegments", x => x.Id);
                t.ForeignKey(name: "FK_MeetingTranscriptSegments_MeetingParticipants_CompanyId_MeetingRoomId_ParticipantId", columns: x => new { x.CompanyId, x.MeetingRoomId, x.ParticipantId }, principalTable: "MeetingParticipants", principalColumns: new[] { "CompanyId", "MeetingRoomId", "Id" }, onDelete: ReferentialAction.Cascade);
                t.CheckConstraint("CK_MeetingTranscriptSegments_Sequence", "[SequenceNumber] >= 1");
                t.CheckConstraint("CK_MeetingTranscriptSegments_Offsets", "[StartOffsetMs] >= 0 AND [EndOffsetMs] >= [StartOffsetMs]");
            });
        migrationBuilder.CreateIndex(name: "IX_MeetingTranscriptSegments_MeetingRoomId_SequenceNumber", table: "MeetingTranscriptSegments", columns: new[] { "MeetingRoomId", "SequenceNumber" }, unique: true);
        migrationBuilder.CreateIndex(name: "IX_MeetingTranscriptSegments_MeetingRoomId_ParticipantId_SourceSegmentId", table: "MeetingTranscriptSegments", columns: new[] { "MeetingRoomId", "ParticipantId", "SourceSegmentId" }, unique: true);
        migrationBuilder.CreateIndex(name: "IX_MeetingTranscriptSegments_CompanyId_MeetingRoomId_ParticipantId", table: "MeetingTranscriptSegments", columns: new[] { "CompanyId", "MeetingRoomId", "ParticipantId" });

    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropTable("MeetingTranscriptSegments");
        migrationBuilder.DropTable("MeetingParticipants");
        migrationBuilder.DropTable("MeetingInvitations");
        migrationBuilder.DropTable("MeetingRooms");
    }
}
