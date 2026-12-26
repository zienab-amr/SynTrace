using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable
namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261209000000_AddMeetingOperationRecovery")]
public sealed class AddMeetingOperationRecovery : Migration
{
    protected override void Up(MigrationBuilder m)
    {
        m.AddColumn<Guid>("AiOperationId", "MeetingRooms", "uniqueidentifier", nullable: true);
        m.AddColumn<string>("AiOperationKind", "MeetingRooms", "nvarchar(32)", maxLength: 32, nullable: true);
        m.AddColumn<string>("AiOperationStage", "MeetingRooms", "nvarchar(16)", maxLength: 16, nullable: true);
        m.AddColumn<long>("AiOperationThroughSequence", "MeetingRooms", "bigint", nullable: true);
        m.AddColumn<DateTime>("AiOperationCheckedAtUtc", "MeetingRooms", "datetime2", nullable: true);
        m.AddColumn<Guid>("AiRecoveredOperationId", "MeetingRooms", "uniqueidentifier", nullable: true);
    }

    protected override void Down(MigrationBuilder m)
    {
        foreach (var column in new[] { "AiOperationId", "AiOperationKind", "AiOperationStage",
            "AiOperationThroughSequence", "AiOperationCheckedAtUtc", "AiRecoveredOperationId" })
            m.DropColumn(column, "MeetingRooms");
    }
}
