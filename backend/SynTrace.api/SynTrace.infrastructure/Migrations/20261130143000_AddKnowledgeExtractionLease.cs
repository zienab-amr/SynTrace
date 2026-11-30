using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddKnowledgeExtractionLease : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<Guid>("ExtractionAttemptId", "KnowledgeSourceVersions", "uniqueidentifier", nullable: true);
            migrationBuilder.AddColumn<DateTime>("ExtractionLeaseUntilUtc", "KnowledgeSourceVersions", "datetime2", nullable: true);
            migrationBuilder.AddColumn<DateTime>("ExtractionNotBeforeUtc", "KnowledgeSourceVersions", "datetime2", nullable: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("UPDATE KnowledgeSourceVersions SET Status = 0 WHERE Status = 5");
            migrationBuilder.DropColumn("ExtractionAttemptId", "KnowledgeSourceVersions");
            migrationBuilder.DropColumn("ExtractionLeaseUntilUtc", "KnowledgeSourceVersions");
            migrationBuilder.DropColumn("ExtractionNotBeforeUtc", "KnowledgeSourceVersions");
        }
    }
}
