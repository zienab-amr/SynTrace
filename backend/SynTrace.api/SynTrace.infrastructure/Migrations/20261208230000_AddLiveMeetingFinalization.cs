using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261208230000_AddLiveMeetingFinalization")]
public sealed class AddLiveMeetingFinalization : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<DateTime>("CaptureStopAtUtc", "MeetingRooms", "datetime2", nullable: true);
        migrationBuilder.AddColumn<DateTime>("CaptureSealedAtUtc", "MeetingRooms", "datetime2", nullable: true);
        migrationBuilder.AddColumn<bool>("CaptureIncomplete", "MeetingRooms", "bit", nullable: false, defaultValue: false);
        migrationBuilder.AddColumn<DateTime>("FinalizationAttemptAtUtc", "MeetingRooms", "datetime2", nullable: true);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropColumn("CaptureStopAtUtc", "MeetingRooms");
        migrationBuilder.DropColumn("CaptureSealedAtUtc", "MeetingRooms");
        migrationBuilder.DropColumn("CaptureIncomplete", "MeetingRooms");
        migrationBuilder.DropColumn("FinalizationAttemptAtUtc", "MeetingRooms");
    }
}
