using System;
using Microsoft.EntityFrameworkCore.Migrations;
#nullable disable
namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddPlatformAdministration : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTimeOffset>(name: "SuspendedAtUtc", table: "Companies", type: "datetimeoffset", nullable: true);
            migrationBuilder.AddColumn<Guid>(name: "LifecycleRevision", table: "Companies", type: "uniqueidentifier", nullable: true);
            migrationBuilder.CreateTable(name: "PlatformAuditEntries", columns: table => new
            {
                Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                CompanyId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                OperatorId = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                Operation = table.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                Reason = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: false),
                OccurredAtUtc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false)
            }, constraints: table => table.PrimaryKey("PK_PlatformAuditEntries", x => x.Id));
            migrationBuilder.CreateIndex(name: "IX_PlatformAuditEntries_OccurredAtUtc", table: "PlatformAuditEntries", column: "OccurredAtUtc");
        }
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            // Removing this column would reactivate every suspended tenant.
            throw new NotSupportedException("Restore a verified backup before removing platform lifecycle state.");
        }
    }
}
