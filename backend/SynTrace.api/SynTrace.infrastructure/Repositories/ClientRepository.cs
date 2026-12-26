using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Requests;

namespace SynTrace.Infrastructure.Repositories
{
    public class ClientRepository : IClientRepository
    {
        private readonly SynTraceDbContext _db;
        private readonly ICurrentTenant _currentTenant;
        private readonly ICurrentEmployee _actor;
        private readonly ProjectIntegrationAccess _access;

        public ClientRepository(
            SynTraceDbContext db,
            ICurrentTenant currentTenant,
            ICurrentEmployee actor,
            ProjectIntegrationAccess access)
        {
            _db = db;
            _currentTenant = currentTenant;
            _actor = actor;
            _access = access;
        }

        public async Task<List<Client>> GetAllClientsAsync(CancellationToken cancellationToken)
        {
            await using var tx = await _db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);
            await _access.RequirePermissionAsync(_currentTenant.CompanyId, _actor.EmployeeId,
                PermissionKeys.Clients.Read, cancellationToken);
            var clients = await _db.Clients.AsNoTracking()
                .Where(c => c.CompanyId == _currentTenant.CompanyId)
                .ToListAsync(cancellationToken);
            await tx.CommitAsync(cancellationToken);
            return clients;
        }

        public async Task<Client?> GetClientById(string clientId, CancellationToken cancellationToken)
        {
            await using var tx = await _db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);
            await _access.RequirePermissionAsync(_currentTenant.CompanyId, _actor.EmployeeId,
                PermissionKeys.Clients.Read, cancellationToken);
            var client = await _db.Clients.AsNoTracking().FirstOrDefaultAsync(
                c => c.CompanyId == _currentTenant.CompanyId && c.ClientId == clientId, cancellationToken);
            await tx.CommitAsync(cancellationToken);
            return client;
        }

        public async Task<Client> CreateClientAsync(ClientRequestDTO request, CancellationToken cancellationToken)
        {
            Validate(request);
            await using var tx = await _db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);
            await _access.RequirePermissionAsync(_currentTenant.CompanyId, _actor.EmployeeId,
                PermissionKeys.Clients.Create, cancellationToken);
            var client = new Client
            {
                ClientName = request.ClientName.Trim(),
                PhoneNumber = request.PhoneNumber,
                Email = request.Email,
                Status = request.Status,
                CompanyId = _currentTenant.CompanyId
            };

            await _db.Clients.AddAsync(client, cancellationToken);
            await _db.SaveChangesAsync(cancellationToken);
            await tx.CommitAsync(cancellationToken);
            return client;
        }

        public async Task<Client> UpdateClientAsync(string clientId, ClientRequestDTO request, CancellationToken cancellationToken)
        {
            Validate(request);
            await using var tx = await _db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);
            await _access.RequirePermissionAsync(_currentTenant.CompanyId, _actor.EmployeeId,
                PermissionKeys.Clients.Update, cancellationToken);
            var client = await _db.Clients.FirstOrDefaultAsync(
                c => c.CompanyId == _currentTenant.CompanyId && c.ClientId == clientId, cancellationToken);

            if (client == null)
                throw new KeyNotFoundException("Client does not exist.");

            client.ClientName = request.ClientName.Trim();
            client.PhoneNumber = request.PhoneNumber;
            client.Email = request.Email;
            client.Status = request.Status;

            await _db.SaveChangesAsync(cancellationToken);
            await tx.CommitAsync(cancellationToken);
            return client;
        }

        private static void Validate(ClientRequestDTO request)
        {
            if (string.IsNullOrWhiteSpace(request.ClientName) || request.ClientName.Length > 200 ||
                request.ClientName.Any(char.IsControl) || request.PhoneNumber?.Length > 50 ||
                request.Email?.Length > 254 || !Enum.IsDefined(request.Status))
                throw new RequestFailureException(400, "Invalid client details.");
            if (!string.IsNullOrEmpty(request.Email) &&
                !new System.ComponentModel.DataAnnotations.EmailAddressAttribute().IsValid(request.Email))
                throw new RequestFailureException(400, "Invalid client email.");
        }
    }
}