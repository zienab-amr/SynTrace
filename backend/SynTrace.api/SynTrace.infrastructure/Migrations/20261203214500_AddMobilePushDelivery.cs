using System;
using Microsoft.EntityFrameworkCore.Migrations;
#nullable disable
namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddMobilePushDelivery : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(name: "PushDevices", columns: table => new
                {
                    TokenHash = table.Column<string>(type: "varchar(64)", maxLength: 64, unicode: false, nullable: false),
                    CompanyId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    EmployeeId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    RefreshTokenId = table.Column<string>(type: "nvarchar(450)", maxLength: 450, nullable: false),
                    SessionVersion = table.Column<string>(type: "varchar(64)", maxLength: 64, unicode: false, nullable: false),
                    RegistrationId = table.Column<string>(type: "varchar(32)", maxLength: 32, unicode: false, nullable: false),
                    Platform = table.Column<string>(type: "nvarchar(16)", maxLength: 16, nullable: false),
                    ProtectedToken = table.Column<string>(type: "nvarchar(max)", nullable: false),
                    UpdatedAtUtc = table.Column<DateTime>(type: "datetime2", nullable: false),
                    Enabled = table.Column<bool>(type: "bit", nullable: false)
                }, constraints: table => table.PrimaryKey("PK_PushDevices", x => x.TokenHash));
            migrationBuilder.CreateIndex(name: "IX_PushDevices_RefreshTokenId", table: "PushDevices", column: "RefreshTokenId");
            migrationBuilder.CreateIndex(name: "IX_PushDevices_EmployeeId", table: "PushDevices", column: "EmployeeId");
            migrationBuilder.CreateTable(name: "PushDeliveries", columns: table => new
                {
                    Id = table.Column<string>(type: "varchar(64)", maxLength: 64, unicode: false, nullable: false),
                    NotificationId = table.Column<string>(type: "varchar(64)", maxLength: 64, unicode: false, nullable: false),
                    TokenHash = table.Column<string>(type: "varchar(64)", maxLength: 64, unicode: false, nullable: false),
                    RegistrationId = table.Column<string>(type: "varchar(32)", maxLength: 32, unicode: false, nullable: false),
                    CreatedAtUtc = table.Column<DateTime>(type: "datetime2", nullable: false),
                    NextAttemptAtUtc = table.Column<DateTime>(type: "datetime2", nullable: false),
                    Attempts = table.Column<int>(type: "int", nullable: false),
                    LeaseId = table.Column<string>(type: "varchar(32)", maxLength: 32, unicode: false, nullable: true),
                    LeaseUntilUtc = table.Column<DateTime>(type: "datetime2", nullable: true),
                    Outcome = table.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: true)
                }, constraints: table => table.PrimaryKey("PK_PushDeliveries", x => x.Id));
            migrationBuilder.CreateIndex(name: "IX_PushDeliveries_Outcome_NextAttemptAtUtc", table: "PushDeliveries",
                columns: new[] { "Outcome", "NextAttemptAtUtc" });
        }
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable("PushDeliveries");
            migrationBuilder.DropTable("PushDevices");
        }
    }
}
