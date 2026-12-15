using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class AddJiraIssueMetadata : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(name: "Description", table: "JiraIssues", type: "nvarchar(max)", nullable: true);
            migrationBuilder.AddColumn<string>(name: "IssueTypeId", table: "JiraIssues", type: "nvarchar(64)", maxLength: 64, nullable: true);
            migrationBuilder.AddColumn<string>(name: "IssueType", table: "JiraIssues", type: "nvarchar(256)", maxLength: 256, nullable: true);
            migrationBuilder.AddColumn<string>(name: "PriorityId", table: "JiraIssues", type: "nvarchar(64)", maxLength: 64, nullable: true);
            migrationBuilder.AddColumn<string>(name: "Priority", table: "JiraIssues", type: "nvarchar(256)", maxLength: 256, nullable: true);
            migrationBuilder.AddColumn<DateOnly>(name: "DueDate", table: "JiraIssues", type: "date", nullable: true);
            migrationBuilder.AddColumn<string>(name: "SprintIdsJson", table: "JiraIssues", type: "nvarchar(max)", nullable: true);
            migrationBuilder.AddColumn<string>(name: "SprintFieldIdsJson", table: "JiraConnections", type: "nvarchar(max)", nullable: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            foreach (var column in new[] { "Description", "IssueTypeId", "IssueType", "PriorityId", "Priority", "DueDate", "SprintIdsJson" })
                migrationBuilder.DropColumn(name: column, table: "JiraIssues");
            migrationBuilder.DropColumn(name: "SprintFieldIdsJson", table: "JiraConnections");
        }
    }
}
