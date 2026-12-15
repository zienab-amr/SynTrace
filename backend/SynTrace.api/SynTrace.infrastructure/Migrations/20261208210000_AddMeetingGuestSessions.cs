using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261208210000_AddMeetingGuestSessions")]
public sealed class AddMeetingGuestSessions : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<string>("GuestSessionTokenHash", "MeetingParticipants", "nvarchar(64)", maxLength: 64, nullable: true);
        migrationBuilder.AddColumn<DateTime>("GuestSessionExpiresAtUtc", "MeetingParticipants", "datetime2", nullable: true);
        migrationBuilder.CreateIndex("IX_MeetingParticipants_GuestSessionTokenHash", "MeetingParticipants",
            "GuestSessionTokenHash", unique: true, filter: "[GuestSessionTokenHash] IS NOT NULL");
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex("IX_MeetingParticipants_GuestSessionTokenHash", "MeetingParticipants");
        migrationBuilder.DropColumn("GuestSessionTokenHash", "MeetingParticipants");
        migrationBuilder.DropColumn("GuestSessionExpiresAtUtc", "MeetingParticipants");
    }
}
