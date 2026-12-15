using MediatR;
using SynTrace.Application.Contracts;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Interfaces;

namespace SynTrace.Application.Features.Employee.Commands.CreateEmployee;

public sealed class CreateEmployeeCommandHandler(IEmployeeRepository repository, ICurrentTenant tenant)
    : IRequestHandler<CreateEmployeeCommand, Domain.Entities.Employee>
{
    public async Task<Domain.Entities.Employee> Handle(CreateEmployeeCommand request, CancellationToken cancellationToken)
    {
        // The new array and the legacy single-ID contract are alternatives.
        // Reject ambiguous payloads rather than silently ignoring a requested role.
        if (request.RoleIds is not null && (request.RoleId is not null || request.Role is not null))
            throw new RequestFailureException(400, "Provide roleIds or a legacy roleId, not both.");

        if (request.RoleId is not null && request.Role is not null &&
            !string.Equals(request.RoleId, request.Role, StringComparison.Ordinal))
            throw new RequestFailureException(400, "Conflicting legacy role IDs.");

        var legacyRoleId = request.RoleId ?? request.Role;
        IReadOnlyList<string> roleIds = request.RoleIds ??
            (legacyRoleId is null ? Array.Empty<string>() : new[] { legacyRoleId });

        if (roleIds.Count is < 1 or > 500 ||
            roleIds.Any(id => string.IsNullOrWhiteSpace(id) || id.Length > 450 || id != id.Trim()) ||
            roleIds.Distinct(StringComparer.Ordinal).Count() != roleIds.Count)
            throw new RequestFailureException(400, "Provide between 1 and 500 distinct valid role IDs.");

        var employee = new Domain.Entities.Employee
        {
            FirstName = request.FirstName.Trim(),
            LastName = request.LastName.Trim(),
            Email = request.Email.Trim(),
            UserName = request.Email.Trim(),
            PhoneNumber = request.PhoneNumber,
            CompanyId = tenant.CompanyId,
            LockoutEnabled = true
        };
        var result = await repository.CreateEmployeeAsync(employee, request.Password, roleIds, cancellationToken);
        if (!result.Succeeded)
            throw new RequestFailureException(400, string.Join(" ", result.Errors.Select(e => e.Description)));

        return employee;
    }
}
