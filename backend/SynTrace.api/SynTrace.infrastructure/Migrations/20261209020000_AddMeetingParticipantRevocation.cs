using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261209020000_AddMeetingParticipantRevocation")]
public sealed class AddMeetingParticipantRevocation : Migration
{
    protected override void Up(MigrationBuilder m) =>
        m.AddColumn<DateTime>("MediaRevocationConfirmedAtUtc", "MeetingParticipants", "datetime2", nullable: true);

    protected override void Down(MigrationBuilder m) =>
        m.DropColumn("MediaRevocationConfirmedAtUtc", "MeetingParticipants");
}
