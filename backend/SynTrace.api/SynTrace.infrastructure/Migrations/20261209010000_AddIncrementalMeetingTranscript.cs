using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261209010000_AddIncrementalMeetingTranscript")]
public sealed class AddIncrementalMeetingTranscript : Migration
{
    protected override void Up(MigrationBuilder m) =>
        m.AddColumn<bool>("UseIncrementalAiTranscript", "MeetingRooms", "bit", nullable: false, defaultValue: false);

    protected override void Down(MigrationBuilder m) =>
        m.DropColumn("UseIncrementalAiTranscript", "MeetingRooms");
}
