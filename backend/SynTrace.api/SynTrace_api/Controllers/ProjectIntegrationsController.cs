using System.ComponentModel.DataAnnotations;
using System.Data;
using Microsoft.Data.SqlClient;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Api.Authorization;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/projects")]
public sealed class ProjectIntegrationsController(
    SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee employee,
    ProjectIntegrationAccess access, NotificationPublisher notifications) : ControllerBase
{
    [HasPermission(PermissionKeys.Projects.Read)]
    [HttpGet]
    public async Task<IActionResult> List([FromQuery, Range(0, int.MaxValue)] int offset = 0, CancellationToken ct = default)
    {
        var companyId = tenant.CompanyId;
        var employeeId = employee.EmployeeId;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var authority = await access.RequirePermissionAsync(companyId, employeeId, PermissionKeys.Projects.Read, ct);
        var allProjects = authority.Allows(PermissionKeys.Projects.AccessAll);
        var projects = await db.Projects.AsNoTracking().Where(x => x.CompanyId == companyId &&
                (allProjects || x.EmployeeProjects.Any(p => p.CompanyId == companyId && p.EmployeeId == employeeId)))
            .OrderBy(x => x.ProjectName).ThenBy(x => x.ProjectId).Skip(offset).Take(100)
            .Select(x => new { x.ProjectId, x.ProjectName, x.ClientId, x.Description, x.JiraProjectId,
                status = x.ProjectStatus }).ToListAsync(ct);
        await tx.CommitAsync(ct);
        return Ok(projects);
    }

    [HttpPost]
    [HasPermission(PermissionKeys.Projects.Create)]
    public async Task<IActionResult> Create(CreateProjectRequest request, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        var name = request.Name.Trim();
        if (name.Length == 0)
            return BadRequest(new { message = "A project name is required." });
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var authority = await access.RequirePermissionAsync(companyId, employee.EmployeeId, PermissionKeys.Projects.Create, ct);
        if (!await db.Clients.AnyAsync(x => x.CompanyId == companyId && x.ClientId == request.ClientId, ct))
            return NotFound(new { message = "Client not found." });
        var project = new Project
        {
            CompanyId = companyId, ClientId = request.ClientId, ProjectName = name,
            Description = request.Description?.Trim()
        };
        db.Projects.Add(project);

        // A delegated creator must not create a project that they cannot access.
        // Keep existing admin behavior and create the membership atomically with the project.
        if (!authority.Allows(PermissionKeys.Projects.AccessAll))
        {
            db.EmployeeProjects.Add(new EmployeeProject
            {
                CompanyId = companyId, ProjectId = project.ProjectId,
                EmployeeId = employee.EmployeeId, Role = "Member"
            });
        }
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return StatusCode(StatusCodes.Status201Created, new { project.ProjectId, project.ProjectName, project.ClientId });
    }

    [HasPermission(PermissionKeys.Projects.Read)]
    [HttpGet("{projectId}")]
    public async Task<IActionResult> Get(string projectId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await access.RequirePermissionAsync(tenant.CompanyId, employee.EmployeeId, PermissionKeys.Projects.Read, ct);
        var project = await access.ReadProjectAsync(tenant.CompanyId, employee.EmployeeId, projectId, ct);
        await tx.CommitAsync(ct);
        return project is null ? NotFound() : Ok(new
        {
            project.ProjectId, project.ProjectName, project.Description, project.ClientId, project.JiraProjectId,
            status = project.ProjectStatus
        });
    }

    [HttpPut("{projectId}")]
    [HasPermission(PermissionKeys.Projects.Update)]
    public async Task<IActionResult> Update(string projectId, UpdateProjectRequest request, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        var name = request.Name.Trim();
        if (name.Length == 0)
            return BadRequest(new { message = "A project name is required." });
        var employeeId = employee.EmployeeId;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var authority = await access.RequirePermissionAsync(companyId, employeeId, PermissionKeys.Projects.Update, ct);
        var allProjects = authority.Allows(PermissionKeys.Projects.AccessAll);
        var updated = await db.Projects.Where(x => x.CompanyId == companyId && x.ProjectId == projectId &&
                (allProjects || x.EmployeeProjects.Any(m => m.CompanyId == companyId && m.EmployeeId == employeeId)))
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.ProjectName, name)
                .SetProperty(x => x.Description, request.Description)
                .SetProperty(x => x.ProjectStatus, request.Status), ct);
        await tx.CommitAsync(ct);
        return updated == 0 ? NotFound() : NoContent();
    }

    [HttpGet("jira-options")]
    [HasPermission(PermissionKeys.Jira.ManageProjectMapping)]
    public async Task<IActionResult> JiraOptions([FromQuery, Range(0, int.MaxValue)] int offset = 0, CancellationToken ct = default)
    {
        var companyId = tenant.CompanyId;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await access.RequirePermissionAsync(companyId, employee.EmployeeId, PermissionKeys.Jira.ManageProjectMapping, ct);
        if (!await HasJiraConnectionAsync(companyId, ct))
            return Conflict(new { message = "Connect the company to Jira first." });
        var options = await db.JiraProjects.AsNoTracking().Where(x => x.CompanyId == companyId)
            .OrderBy(x => x.Key).ThenBy(x => x.Id).Skip(offset).Take(100)
            .Select(x => new { jiraProjectId = x.Id, x.Key, x.Name }).ToListAsync(ct);
        await tx.CommitAsync(ct);
        return Ok(options);
    }

    [HttpPut("{projectId}/jira")]
    [HasPermission(PermissionKeys.Jira.ManageProjectMapping)]
    public async Task<IActionResult> MapJira(string projectId, MapJiraRequest request, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var authority = await access.RequirePermissionAsync(companyId, employee.EmployeeId, PermissionKeys.Jira.ManageProjectMapping, ct);
        if (request.JiraProjectId is not null && !await db.JiraProjects.AsNoTracking()
                .AnyAsync(x => x.Id == request.JiraProjectId && x.CompanyId == companyId, ct))
            return NotFound(new { message = "Jira project not found." });
        if (request.JiraProjectId is not null && !await HasJiraConnectionAsync(companyId, ct))
            return Conflict(new { message = "Connect the company to Jira first." });

        var allProjects = authority.Allows(PermissionKeys.Projects.AccessAll);
        var employeeId = employee.EmployeeId;
        var updated = await db.Projects.Where(x => x.ProjectId == projectId && x.CompanyId == companyId &&
                (allProjects || x.EmployeeProjects.Any(m => m.CompanyId == companyId && m.EmployeeId == employeeId)))
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.JiraProjectId, request.JiraProjectId), ct);
        await tx.CommitAsync(ct);
        return updated == 0 ? NotFound() : NoContent();
    }

    [HasPermission(PermissionKeys.Projects.Read)]
    [HttpGet("{projectId}/members")]
    public async Task<IActionResult> GetMembers(string projectId, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        var employeeId = employee.EmployeeId;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        await access.RequirePermissionAsync(companyId, employeeId, PermissionKeys.Projects.Read, ct);
        var project = await access.ReadProjectAsync(companyId, employeeId, projectId, ct);
        if (project is null)
            return NotFound();

        var members = await (from membership in db.EmployeeProjects.AsNoTracking()
                             join member in db.Employees.AsNoTracking()
                                 on membership.EmployeeId equals member.Id
                             where membership.CompanyId == companyId
                                 && membership.ProjectId == projectId
                                 && member.CompanyId == companyId
                             orderby member.FirstName, member.LastName, member.Id
                             select new
                             {
                                 membership.EmployeeId,
                                 member.FirstName,
                                 member.LastName,
                                 member.Email,
                                 membership.Role
                             }).ToListAsync(ct);
        await tx.CommitAsync(ct);
        return Ok(members);
    }

    [HttpPut("{projectId}/members/{employeeId}")]
    [HasPermission(PermissionKeys.Projects.ManageMembers)]
    public async Task<IActionResult> AddMember(string projectId, string employeeId,
        [FromQuery] string role = "Member", CancellationToken ct = default)
    {
        if (role is not ("Member" or "ProductOwner" or "ProjectManager"))
            return BadRequest(new { message = "Use Member, ProductOwner or ProjectManager." });
        return await MutateMemberAsync(projectId, employeeId, role, ct);
    }

    [HttpDelete("{projectId}/members/{employeeId}")]
    [HasPermission(PermissionKeys.Projects.ManageMembers)]
    public Task<IActionResult> RemoveMember(string projectId, string employeeId, CancellationToken ct) =>
        MutateMemberAsync(projectId, employeeId, null, ct);

    private async Task<IActionResult> MutateMemberAsync(string projectId, string employeeId,
        string? role, CancellationToken ct)
    {
        var companyId = tenant.CompanyId;
        try
        {
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            await access.RequirePermissionAsync(companyId, employee.EmployeeId, PermissionKeys.Projects.ManageMembers, ct);
            if (await access.ReadProjectAsync(companyId, employee.EmployeeId, projectId, ct) is null)
                return NotFound();

            if (!await db.Projects.AnyAsync(x => x.ProjectId == projectId && x.CompanyId == companyId, ct)
                || !await db.Employees.AnyAsync(x => x.Id == employeeId && x.CompanyId == companyId, ct))
                return NotFound();

            var membership = db.EmployeeProjects.Where(x => x.ProjectId == projectId &&
                x.CompanyId == companyId && x.EmployeeId == employeeId);

            var previous = await membership.Select(m => m.Role).SingleOrDefaultAsync(ct);
            if (previous != role)
            {
                if (role is null)
                    await membership.ExecuteDeleteAsync(ct);
                else if (await membership.ExecuteUpdateAsync(s => s.SetProperty(x => x.Role, role), ct) == 0)
                    db.EmployeeProjects.Add(new EmployeeProject
                    {
                        CompanyId = companyId, ProjectId = projectId, EmployeeId = employeeId, Role = role
                    });

                await notifications.MembershipAsync(companyId, employeeId, projectId, role is null, ct);
                await db.SaveChangesAsync(ct);
            }

            await transaction.CommitAsync(ct);
            return NoContent();
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 or 2601 or 2627 })
        {
            return Conflict(new { message = "Project membership changed. Refresh and retry." });
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            return Conflict(new { message = "Project membership changed. Refresh and retry." });
        }
    }

    private Task<bool> HasJiraConnectionAsync(string companyId, CancellationToken ct) =>
        db.JiraConnections.AnyAsync(x => x.CompanyId == companyId && x.status &&
            x.JiraConnectionType == JiraConnectionType.Company, ct);

    public sealed record CreateProjectRequest(
        [Required, StringLength(450)] string ClientId,
        [Required, StringLength(200)] string Name,
        [StringLength(4000)] string? Description);
    public sealed record UpdateProjectRequest(
        [Required, StringLength(200)] string Name,
        [StringLength(4000)] string? Description,
        [EnumDataType(typeof(ProjectStatus))] ProjectStatus Status);
    public sealed record MapJiraRequest([StringLength(450)] string? JiraProjectId);
}
