using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable

namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261204010000_AddRequirementIdentity")]
public sealed class AddRequirementIdentity : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<Guid>(
            name: "RequirementIdentityId", table: "KnowledgeEvidence",
            type: "uniqueidentifier", nullable: true);
        migrationBuilder.CreateIndex(
            name: "IX_KnowledgeEvidence_SourceId_Version_RequirementIdentityId",
            table: "KnowledgeEvidence",
            columns: new[] { "SourceId", "Version", "RequirementIdentityId" },
            unique: true, filter: "[RequirementIdentityId] IS NOT NULL");
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex(
            name: "IX_KnowledgeEvidence_SourceId_Version_RequirementIdentityId",
            table: "KnowledgeEvidence");
        migrationBuilder.DropColumn(name: "RequirementIdentityId", table: "KnowledgeEvidence");
    }
}
