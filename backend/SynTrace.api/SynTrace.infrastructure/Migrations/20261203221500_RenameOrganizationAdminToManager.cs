using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using SynTrace.Infrastructure.Persistence.Context;

#nullable disable

namespace SynTrace.Infrastructure.Migrations;

[DbContext(typeof(SynTraceDbContext))]
[Migration("20261203221500_RenameOrganizationAdminToManager")]
public sealed class RenameOrganizationAdminToManager : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.Sql("""
            IF EXISTS (
                SELECT 1 FROM [AspNetRoles] a
                JOIN [AspNetRoles] m ON a.[CompanyId] = m.[CompanyId] AND a.[Id] <> m.[Id]
                WHERE a.[NormalizedName] = N'ADMIN' AND m.[NormalizedName] = N'MANAGER'
            )
                THROW 51000, 'Resolve existing organization Manager role conflicts before migration.', 1;

            UPDATE [AspNetRoles]
            SET [Name] = N'Manager', [NormalizedName] = N'MANAGER',
                [ConcurrencyStamp] = CONVERT(nvarchar(36), NEWID())
            WHERE [NormalizedName] = N'ADMIN';
            """);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        throw new System.NotSupportedException("Restore the pre-migration backup to downgrade organization roles.");
    }
}
