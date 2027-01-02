using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Meetings;

internal static class MeetingRecoveryChecks
{
    public static async Task RunAsync(SynTraceDbContext db)
    {
        // Exercise the translated discovery query using the existing SQLite fixture.
        await db.Database.ExecuteSqlRawAsync("""
            CREATE TABLE MeetingRooms (
                Id TEXT PRIMARY KEY, Status INTEGER, ProcessingStatus INTEGER,
                AiAnalysisInFlight INTEGER, AiOperationId TEXT, AiOperationKind TEXT,
                AiOperationStage TEXT, AiLastAttemptAtUtc TEXT, AiOperationCheckedAtUtc TEXT,
                CaptureSealedAtUtc TEXT, FinalizationAttemptAtUtc TEXT, AnalysisSourceId TEXT
            )
            """);
        var configuration = new AiServiceOptions
        {
            BaseUrl = "http://localhost", ApiKey = "test", EnableMeetingContract = true,
            EnableMeetingOperationRecovery = true
        };
        var recovery = new MeetingOperationRecovery(db, null!, null!, null!, Options.Create(configuration));
        var expected = new HashSet<Guid>();
        var now = DateTime.UtcNow;
        async Task Seed(bool due, string kind = "ask", string stage = "apply", int age = 45,
            bool active = false, bool captureSealed = true, bool busy = true, bool keyed = true,
            bool finalAttempt = false, bool justChecked = false, bool completed = false)
        {
            var id = Guid.NewGuid();
            if (due) expected.Add(id);
            var room = active ? MeetingRoomStatus.Active : MeetingRoomStatus.Ended;
            var processing = completed ? MeetingProcessingStatus.Completed : MeetingProcessingStatus.Failed;
            Guid? operation = keyed ? Guid.NewGuid() : null;
            DateTime? seal = captureSealed ? now.AddSeconds(-15) : null;
            DateTime? attempt = finalAttempt ? now.AddSeconds(-age) : null;
            DateTime? lastCheck = justChecked ? now : null;
            await db.Database.ExecuteSqlInterpolatedAsync($"""
                INSERT INTO MeetingRooms VALUES (
                    {id}, {(int)room}, {(int)processing}, {busy}, {operation}, {kind}, {stage},
                    {now.AddSeconds(-age)}, {lastCheck}, {seal}, {attempt}, NULL)
                """);
        }
        await Seed(true);
        await Seed(true, "automatic");
        await Seed(true, "dismiss", "start");
        await Seed(true, "wrap-up");
        await Seed(false, "end");
        await Seed(false, "other");
        await Seed(false, stage: "unknown");
        await Seed(false, active: true);
        await Seed(false, captureSealed: false);
        await Seed(false, busy: false);
        await Seed(false, keyed: false);
        await Seed(false, finalAttempt: true);
        await Seed(false, justChecked: true);
        await Seed(false, completed: true);
        await Seed(false, age: 0);
        await Seed(true, age: 480, active: true, captureSealed: false);
        await Seed(true, "end", age: 480, finalAttempt: true);
        await Seed(false, "end", age: 480, finalAttempt: true, justChecked: true);

        if (!expected.SetEquals(await recovery.PendingAsync(default)))
            throw new Exception("Unexpected recovery schedule for a live or sealed room.");
        configuration.EnableMeetingOperationRecovery = false;
        if ((await recovery.PendingAsync(default)).Length != 0)
            throw new Exception("Disabled recovery returned work.");
        Console.WriteLine("PASS sealed Copilot recovery, legacy delay, cooldown and feature gate");
    }
}
