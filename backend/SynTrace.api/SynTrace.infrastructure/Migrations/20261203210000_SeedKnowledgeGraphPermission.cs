using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SynTrace.Infrastructure.Migrations
{
    public partial class SeedKnowledgeGraphPermission : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'KnowledgeGraph.Read';

                INSERT INTO [AspNetRoleClaims] ([RoleId], [ClaimType], [ClaimValue])
                SELECT r.[Id], N'syntrace:permission', N'KnowledgeGraph.Read'
                FROM [AspNetRoles] r
                WHERE r.[NormalizedName] COLLATE Latin1_General_100_BIN2 = N'ADMIN';
                """);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DELETE FROM [AspNetRoleClaims]
                WHERE [ClaimType] COLLATE Latin1_General_100_BIN2 = N'syntrace:permission'
                    AND [ClaimValue] COLLATE Latin1_General_100_BIN2 = N'KnowledgeGraph.Read';
                """);
        }
    }
}
