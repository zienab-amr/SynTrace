using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261208220000_AddLiveMeetingAnalysisState")]
public sealed class AddLiveMeetingAnalysisState : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<long>("AiAnalyzedSequence", "MeetingRooms", "bigint", nullable: false, defaultValue: 0L);
        migrationBuilder.AddColumn<bool>("AiAnalysisInFlight", "MeetingRooms", "bit", nullable: false, defaultValue: false);
        migrationBuilder.AddColumn<DateTime>("AiLastAttemptAtUtc", "MeetingRooms", "datetime2", nullable: true);
        migrationBuilder.AddColumn<string>("AiAnalysisError", "MeetingRooms", "nvarchar(200)", maxLength: 200, nullable: true);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropColumn("AiAnalyzedSequence", "MeetingRooms");
        migrationBuilder.DropColumn("AiAnalysisInFlight", "MeetingRooms");
        migrationBuilder.DropColumn("AiLastAttemptAtUtc", "MeetingRooms");
        migrationBuilder.DropColumn("AiAnalysisError", "MeetingRooms");
    }
}
