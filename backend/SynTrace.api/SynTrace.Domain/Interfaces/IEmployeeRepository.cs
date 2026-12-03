using Microsoft.AspNetCore.Identity;
using SynTrace.Domain.Entities;

namespace SynTrace.Domain.Interfaces;

public interface IEmployeeRepository
{
    Task<IdentityResult> CreateEmployeeAsync(Employee employee, string password, IReadOnlyList<string> roleIds,
        CancellationToken ct);
    Task<IdentityResult> UpdateEmployeeAsync(Employee employee);
    Task<IdentityResult> DeleteEmployeeAsync(Employee employee);
    Task ChangeEmployeeRole(Employee employee, string role, string? previousRoleId = null);
    Task<List<Employee>> GetAllEmployeesAsync();
    Task<Employee?> GetEmployeeByIdAsync(string employeeId);
    Task<string?> GetCurrentCompanyNameAsync(CancellationToken ct);
    Task<List<Employee>> GetEmployeesByNameAsync(string name);
    Task<IList<Employee>> GetEmployeesByRoleAsync(string role);
    Task<ILookup<string, Role>> GetRolesForEmployeesAsync(string[] employeeIds);
    Task<EmployeeRoleSet> GetAssignedRoleSetAsync(string employeeId, CancellationToken ct);
    Task<EmployeeRoleSet> ReplaceAssignedRoleSetAsync(string employeeId, IReadOnlyList<string> roleIds,
        string revision, CancellationToken ct);
}

public sealed record AssignedEmployeeRole(string Id, string? Name);

public sealed record EmployeeRoleSet(
    string EmployeeId, IReadOnlyList<AssignedEmployeeRole> Roles, string Revision);
