using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddAuthorizationAuditDetails : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>("TargetType", "ApiAuditEntries", "nvarchar(32)", maxLength: 32, nullable: true);
            migrationBuilder.AddColumn<string>("TargetId", "ApiAuditEntries", "nvarchar(450)", maxLength: 450, nullable: true);
            migrationBuilder.AddColumn<string>("DetailsJson", "ApiAuditEntries", "nvarchar(max)", nullable: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn("DetailsJson", "ApiAuditEntries");
            migrationBuilder.DropColumn("TargetId", "ApiAuditEntries");
            migrationBuilder.DropColumn("TargetType", "ApiAuditEntries");
        }
    }
}
