using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class RecoverMeetingOriginalPdf : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTime>(
                name: "CheckAfterUtc",
                table: "MeetingOriginalPdfs",
                type: "datetime2",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "MissingOnce",
                table: "MeetingOriginalPdfs",
                type: "bit",
                nullable: false,
                defaultValue: false);

            migrationBuilder.CreateIndex(
                name: "IX_MeetingOriginalPdfs_CheckAfterUtc",
                table: "MeetingOriginalPdfs",
                column: "CheckAfterUtc",
                filter: "[CheckAfterUtc] IS NOT NULL");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_MeetingOriginalPdfs_CheckAfterUtc",
                table: "MeetingOriginalPdfs");

            migrationBuilder.DropColumn(
                name: "CheckAfterUtc",
                table: "MeetingOriginalPdfs");

            migrationBuilder.DropColumn(
                name: "MissingOnce",
                table: "MeetingOriginalPdfs");
        }
    }
}
