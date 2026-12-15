using System.ComponentModel.DataAnnotations;
using MediatR;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Application.Features.Employee.Commands.ChangeEmployee;
using SynTrace.Application.Features.Employee.Commands.CreateEmployee;
using SynTrace.Application.Features.Employee.Commands.DeleteEmployee;
using SynTrace.Application.Features.Employee.Commands.UpdateEmployee;
using SynTrace.Application.Features.Employee.Queries.GetAllEmployees;
using SynTrace.Application.Features.Employee.Queries.GetEmployeeById;
using SynTrace.Application.Features.Employee.Queries.GetEmployeesByName;
using SynTrace.Application.Features.Employee.Queries.GetEmployeesByRole;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Interfaces;

namespace SynTrace_api.Controllers;

[Authorize]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/[controller]")]
[ApiController]
public sealed class EmployeeController(IMediator mediator, IEmployeeRepository directory, ICurrentEmployee actor) : ControllerBase
{
    [HasPermission(PermissionKeys.Employees.Create)]
    [HttpPost("create-employee")]
    public async Task<ActionResult<EmployeeResponseDTO>> Create(CreateEmployeeCommand command, CancellationToken ct) =>
        Ok(await ResponseAsync(await mediator.Send(command, ct)));

    [HasPermission(PermissionKeys.Employees.Update)]
    [HttpPut("update-employee")]
    public async Task<ActionResult<EmployeeResponseDTO>> Update(UpdateEmployeeCommand command, CancellationToken ct) =>
        Ok(await ResponseAsync(await mediator.Send(command, ct)));

    [HasPermission(PermissionKeys.Employees.Delete)]
    [HttpDelete("delete-employee")]
    public async Task<IActionResult> Delete(DeleteEmployeeCommand command, CancellationToken ct) =>
        Ok(await mediator.Send(command, ct));

    [HasPermission(PermissionKeys.Employees.AssignRoles)]
    [HttpPut("change-role")]
    public async Task<IActionResult> ChangeRole(ChangeEmployeeRoleCommand command, CancellationToken ct)
    {
        await mediator.Send(command, ct);
        return Ok();
    }

    [HasPermission(PermissionKeys.Employees.AssignRoles)]
    [ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
    [HttpGet("~/api/employees/{employeeId}/roles")]
    public async Task<ActionResult<EmployeeRoleSetResponseDTO>> GetAssignedRoles(
        [FromRoute, Required, StringLength(100)] string employeeId, CancellationToken ct)
    {
        var result = await directory.GetAssignedRoleSetAsync(employeeId, ct);
        return Ok(new EmployeeRoleSetResponseDTO(result.EmployeeId,
            result.Roles.Select(role => new EmployeeRoleResponseDTO(role.Id, role.Name)).ToArray(),
            result.Revision));
    }

    [HasPermission(PermissionKeys.Employees.AssignRoles)]
    [ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
    [HttpPut("~/api/employees/{employeeId}/roles")]
    public async Task<ActionResult<EmployeeRoleSetResponseDTO>> ReplaceAssignedRoles(
        [FromRoute, Required, StringLength(100)] string employeeId,
        [FromBody] ReplaceEmployeeRoleSetRequest request, CancellationToken ct)
    {
        var result = await directory.ReplaceAssignedRoleSetAsync(employeeId, request.RoleIds, request.Revision, ct);
        return Ok(new EmployeeRoleSetResponseDTO(result.EmployeeId,
            result.Roles.Select(role => new EmployeeRoleResponseDTO(role.Id, role.Name)).ToArray(),
            result.Revision));
    }

    [HasPermission(PermissionKeys.Employees.Read)]
    [HttpGet("all-employee")]
    public async Task<ActionResult<EmployeeResponseDTO[]>> AllEmployee(CancellationToken ct) =>
        Ok(await ResponsesAsync(await mediator.Send(new GetAllEmployeesQuery(), ct)));

    [HasPermission(PermissionKeys.Employees.Read)]
    [HttpGet("employee-by-id")]
    public async Task<ActionResult<EmployeeResponseDTO>> GetById([FromQuery] GetEmployeeByIdQuery query, CancellationToken ct) =>
        Ok(await ResponseAsync(await mediator.Send(query, ct)));

    [HasPermission(PermissionKeys.Employees.Read)]
    [HttpGet("employees-by-name")]
    public async Task<ActionResult<EmployeeResponseDTO[]>> GetByName([FromQuery] GetEmployeesByNameQuery query, CancellationToken ct) =>
        Ok(await ResponsesAsync(await mediator.Send(query, ct)));

    [HasPermission(PermissionKeys.Employees.Read)]
    [HttpGet("employees-by-role")]
    public async Task<ActionResult<EmployeeResponseDTO[]>> GetByRole([FromQuery] GetEmployeesByRoleQuery query, CancellationToken ct) =>
        Ok(await ResponsesAsync(await mediator.Send(query, ct)));

    [HttpGet("me")]
    public async Task<ActionResult<EmployeeResponseDTO>> Me(CancellationToken ct) =>
        Ok(await ProfileResponseAsync(await mediator.Send(new GetEmployeeByIdQuery { EmployeeId = actor.EmployeeId }, ct), ct));

    [HttpPut("me")]
    public async Task<ActionResult<EmployeeResponseDTO>> UpdateMe(UpdateEmployeeProfileRequest request, CancellationToken ct) =>
        Ok(await ProfileResponseAsync(await mediator.Send(new UpdateEmployeeCommand
        {
            EmployeeId = actor.EmployeeId,
            FirstName = request.FirstName,
            LastName = request.LastName,
            PhoneNumber = request.PhoneNumber
        }, ct), ct));

    private async Task<EmployeeResponseDTO> ProfileResponseAsync(Employee employee, CancellationToken ct)
    {
        var companyName = await directory.GetCurrentCompanyNameAsync(ct)
            ?? throw new RequestFailureException(404, "Company was not found.");
        return (await ResponseAsync(employee)) with { CompanyName = companyName };
    }

    private async Task<EmployeeResponseDTO> ResponseAsync(Employee employee) =>
        (await ResponsesAsync([employee]))[0];

    private async Task<EmployeeResponseDTO[]> ResponsesAsync(ICollection<Employee> employees)
    {
        if (employees.Count == 0)
            return [];

        var roles = await directory.GetRolesForEmployeesAsync(employees.Select(x => x.Id).ToArray());
        return employees.Select(employee => new EmployeeResponseDTO(
            employee.Id, employee.FirstName, employee.LastName, employee.Email, employee.PhoneNumber,
            employee.CompanyId, roles[employee.Id].Select(role => new EmployeeRoleResponseDTO(role.Id, role.Name)).ToArray()))
            .ToArray();
    }
}
