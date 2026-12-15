using System.Net.Http.Json;
using System.Data;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Infrastructure.Persistence.Context;
using System.Security.Cryptography;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Integrations.Jira;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Application.Integrations.Jira;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Integrations.Jira;
using SynTrace.Infrastructure.Options;
using static Microsoft.EntityFrameworkCore.DbLoggerCategory.Database;

namespace SynTrace.Infrastructure.Services.Integrations.Jira
{
    public class JiraOAuthService : IJiraOAuthService
    {
        private readonly IOptions<JiraOAuthOptions> _options;
        private readonly IHttpClientFactory _httpClientFactory;
        private readonly IJiraOAuthConnectionRepository _jiraOAuthConnectionRepository;
        private readonly IOAuthStateRepository _oauthStateRepository;
        private readonly ICurrentTenant _currentTenant;
        private readonly ICurrentEmployee _currentEmployee;
        private readonly IDataProtector _tokenProtector;
        private readonly IMemoryCache _memoryCache;
        private readonly IJiraWebhookRegistrationService _jiraWebhookRegistrationService;
        private readonly IJiraBackfillQueue _backfillQueue;
        private readonly ILogger<JiraOAuthService> _logger;
        private readonly EmployeePermissionReader _permissionReader;
        private readonly SynTraceDbContext _db;

        private const int PendingConnectionMinutes = 5;

        public JiraOAuthService(
            IOptions<JiraOAuthOptions> options,
            IHttpClientFactory httpClientFactory,
            ICurrentTenant currentTenant,
            ICurrentEmployee currentEmployee,
            IJiraOAuthConnectionRepository jiraOAuthConnectionRepository,
            IOAuthStateRepository oauthStateRepository,
            IDataProtectionProvider dataProtectionProvider,
            IMemoryCache memoryCache,
            IJiraWebhookRegistrationService jiraWebhookRegistrationService,
            IJiraBackfillQueue backfillQueue,
            ILogger<JiraOAuthService> logger,
            EmployeePermissionReader permissionReader,
            SynTraceDbContext db
            )
        {
            _options = options;
            _httpClientFactory = httpClientFactory;
            _currentTenant = currentTenant;
            _currentEmployee = currentEmployee;
            _jiraOAuthConnectionRepository = jiraOAuthConnectionRepository;
            _oauthStateRepository = oauthStateRepository;
            _tokenProtector = dataProtectionProvider.CreateProtector("SynTrace.Integrations.Jira.Tokens.v1");
            _memoryCache = memoryCache;
            _jiraWebhookRegistrationService = jiraWebhookRegistrationService;
            _backfillQueue = backfillQueue;
            _logger = logger;
            _permissionReader = permissionReader;
            _db = db;
        }

        public async Task<string> ConnectJira(ClientPlatform platform = ClientPlatform.Flutter)
        {
            var companyId = _currentTenant.CompanyId;
            await RequireLinkGrantAsync(companyId, _currentEmployee.EmployeeId, OAuthStatePurpose.Company, CancellationToken.None);
            var checkExistingConnection = await _jiraOAuthConnectionRepository.CheckConnection(companyId);
            if(checkExistingConnection)
            {
                throw new CompanyJiraConnectionAlreadyExistsException("A Jira connection already exists for this company.");
            }

            var state = await _oauthStateRepository.CreateAsync(
                IntegrationProvider.Jira, OAuthStatePurpose.Company, companyId, _currentEmployee.EmployeeId, platform: platform);

            return CreateAuthorizationUrl(state);
        }

        public async Task<JiraOAuthCallbackResponse> CallBack(
    string code,
    string state,
    CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(state))
                throw new ArgumentException("OAuth state is required.", nameof(state));

            var oauthState = await _oauthStateRepository.TryConsumeAsync(
                state, IntegrationProvider.Jira, cancellationToken: cancellationToken);

            if (oauthState is null)
            {
                throw new InvalidOperationException(
                    "Invalid, expired, or already-used OAuth state.");
            }

            try
            {
                if (string.IsNullOrWhiteSpace(code) || code.Length > 4096)
                    throw new OAuthCallbackFailureException(oauthState.Platform, "missingCode");
                await RequireLinkGrantAsync(oauthState.CompanyId, oauthState.EmployeeId,
                    oauthState.Purpose, cancellationToken);

                var token = await ExchangeCodeForTokenAsync(
                    code, cancellationToken);

                var resources = await GetAccessibleResourcesAsync(
                    token.AccessToken, cancellationToken);

                if (resources.Count == 0)
                {
                    throw new InvalidOperationException(
                        "No accessible Jira sites were found for this account.");
                }

                var encryptedAccessToken =
                    _tokenProtector.Protect(token.AccessToken);

                var encryptedRefreshToken =
                    string.IsNullOrWhiteSpace(token.RefreshToken)
                        ? null
                        : _tokenProtector.Protect(token.RefreshToken);

                // Company: wait for the Admin to choose a Site.
                if (oauthState.Purpose == OAuthStatePurpose.Company)
                {
                    await RequireLinkGrantAsync(oauthState.CompanyId, oauthState.EmployeeId,
                        OAuthStatePurpose.Company, cancellationToken);
                    var pendingId =
                        Convert.ToHexString(RandomNumberGenerator.GetBytes(32));

                    var pendingData = new PendingCompanyConnection(
                        oauthState.CompanyId,
                        oauthState.EmployeeId,
                        JiraConnectionType.Company,
                        encryptedAccessToken,
                        encryptedRefreshToken,
                        resources
                    );

                    _memoryCache.Set(
                        GetPendingCacheKey(pendingId),
                        pendingData,
                        TimeSpan.FromMinutes(PendingConnectionMinutes));

                    return new JiraOAuthCallbackResponse(
                        true,
                        pendingId,
                        "Choose the Jira site for your company.",
                        oauthState.Platform
                    );
                }

                // Employee: must use the exact CloudId selected by the Admin.
                if (oauthState.Purpose == OAuthStatePurpose.Employee)
                {
                    var companyConnection =
                        await _jiraOAuthConnectionRepository.GetActiveCompanyConnection(
                            oauthState.CompanyId);

                    if (companyConnection is null)
                    {
                        throw new InvalidOperationException(
                            "The company administrator must connect Jira first.");
                    }

                    var selectedResource = resources.FirstOrDefault(
                        r => r.Id == companyConnection.CloudId);

                    if (selectedResource is null)
                    {
                        throw new InvalidOperationException(
                            "Your Jira account does not have access to the Jira site selected by your company.");
                    }

                    var jiraAccountId = await GetJiraAccountIdAsync(
                        selectedResource.Id,
                        token.AccessToken,
                        cancellationToken);

                    var employeeConnection = new JiraConnection
                    {
                        Id = Guid.NewGuid().ToString(),
                        JiraAccountId = jiraAccountId,
                        CloudId = selectedResource.Id,
                        SiteUrl = selectedResource.Url,
                        EncryptedAccessToken = encryptedAccessToken,
                        EncryptedRefreshToken = encryptedRefreshToken,
                        JiraConnectionType = JiraConnectionType.Employee,
                        ConnectedByEmployeeId = oauthState.EmployeeId,
                        CompanyId = oauthState.CompanyId,
                        status = true,
                        CreatedAt = DateTime.UtcNow,
                        UpdatedAt = DateTime.UtcNow
                    };

                    await SaveAuthorizedConnectionAsync(employeeConnection, OAuthStatePurpose.Employee, cancellationToken);

                    return new JiraOAuthCallbackResponse(
                        false,
                        null,
                        "Employee Jira connection completed.",
                        oauthState.Platform
                    );
                }

                throw new InvalidOperationException(
                    "Unsupported Jira connection type.");
            }
            catch (RequestFailureException ex)
            {
                throw new OAuthCallbackFailureException(oauthState.Platform, ex.StatusCode == 403
                    ? "accessRestricted" : ex.StatusCode == 409 ? "connectionConflict" : "connectionFailed");
            }
            catch (CompanyJiraConnectionAlreadyExistsException)
            {
                throw new OAuthCallbackFailureException(oauthState.Platform, "connectionConflict");
            }
            catch (EmployeeJiraConnectionAlreadyExistsException)
            {
                throw new OAuthCallbackFailureException(oauthState.Platform, "connectionConflict");
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new OAuthCallbackFailureException(oauthState.Platform, "providerTimeout");
            }
            catch (Exception ex) when (ex is HttpRequestException or UnauthorizedAccessException or
                InvalidOperationException or ArgumentException or System.Text.Json.JsonException or DbUpdateException or SqlException)
            {
                // Log only the failure type; provider responses may contain credentials.
                _logger.LogWarning("Jira OAuth callback failed ({ErrorType}).", ex.GetType().Name);
                throw new OAuthCallbackFailureException(oauthState.Platform, "connectionFailed");
            }
        }

        public Task DisconnectEmployeeJiraAsync(CancellationToken cancellationToken) =>
            _jiraOAuthConnectionRepository.DisconnectEmployeeAsync(
                _currentTenant.CompanyId, _currentEmployee.EmployeeId, cancellationToken);

        public async Task<string> ConnectEmployeeJira(ClientPlatform platform = ClientPlatform.Flutter)
        {
            var companyId = _currentTenant.CompanyId;
            var employeeId = _currentEmployee.EmployeeId;
            await RequireLinkGrantAsync(companyId, employeeId, OAuthStatePurpose.Employee, CancellationToken.None);

            var companyConnection =
                await _jiraOAuthConnectionRepository.GetActiveCompanyConnection(companyId);

            if (companyConnection is null)
            {
                throw new RequestFailureException(409,
                    "The company administrator must connect Jira first.");
            }

            // 1. Check whether this employee already has an active Jira connection.
            var checkExistingConnection =
                await _jiraOAuthConnectionRepository.CheckEmployeeConnection(
                    companyId,
                    employeeId);

            if (checkExistingConnection)
            {
                throw new EmployeeJiraConnectionAlreadyExistsException(
                    "A Jira connection already exists for this employee.");
            }

            var state = await _oauthStateRepository.CreateAsync(
                IntegrationProvider.Jira, OAuthStatePurpose.Employee, companyId, employeeId, platform: platform);

            return CreateAuthorizationUrl(state);
        }

        private async Task<JiraOAuthTokenResponse> ExchangeCodeForTokenAsync(
        string code,
        CancellationToken cancellationToken)
        {
            var client = _httpClientFactory.CreateClient();

            var request = new JiraOAuthTokenRequest
            {
                GrantType = "authorization_code",
                ClientId = _options.Value.ClientId,
                ClientSecret = _options.Value.ClientSecret,
                Code = code,
                RedirectUri = _options.Value.RedirectUri
            };

            using var response = await client.PostAsJsonAsync(
                _options.Value.TokenUrl,
                request,
                cancellationToken
            );

            var responseBody = await response.Content.ReadAsStringAsync(
                cancellationToken
            );

            if (!response.IsSuccessStatusCode)
            {
                throw new HttpRequestException("Jira token exchange failed.", null, response.StatusCode);
            }

            var token = System.Text.Json.JsonSerializer.Deserialize<JiraOAuthTokenResponse>(
                responseBody,
                new System.Text.Json.JsonSerializerOptions(
                    System.Text.Json.JsonSerializerDefaults.Web
                )
            );

            if (token is null || string.IsNullOrWhiteSpace(token.AccessToken))
            {
                throw new InvalidOperationException(
                    "The OAuth provider returned an invalid token response."
                );
            }

            return token;
        }

        public Task<IReadOnlyList<JiraSiteOptionResponse>>
    GetPendingCompanyJiraSites(string pendingId)
        {
            var pending = GetOwnedPendingCompanyConnection(pendingId);

            IReadOnlyList<JiraSiteOptionResponse> sites = pending.Resources
                .GroupBy(r => r.Id)
                .Select(g => g.First())
                .Select(r => new JiraSiteOptionResponse(
                    r.Id,
                    r.Url))
                .ToArray();

            return Task.FromResult(sites);
        }

        public async Task<PersonalLinkOutcome> CompleteCompanyJiraConnection(
    string pendingId,
    string cloudId,
    CancellationToken cancellationToken,
    bool linkPersonalAccount = false)
        {
            if (string.IsNullOrWhiteSpace(cloudId))
                throw new ArgumentException("CloudId is required.", nameof(cloudId));

            var pending = GetOwnedPendingCompanyConnection(pendingId);

            var selectedResource = pending.Resources.FirstOrDefault(
                r => r.Id == cloudId);

            if (selectedResource is null)
            {
                throw new ArgumentException(
                    "The selected Jira site is not part of the available resources.");
            }

            if (await _jiraOAuthConnectionRepository.CheckConnection(
                pending.CompanyId))
            {
                throw new CompanyJiraConnectionAlreadyExistsException(
                    "A Jira connection already exists for this company.");
            }

            var accessToken =
                _tokenProtector.Unprotect(pending.EncryptedAccessToken);

            var jiraAccountId = await GetJiraAccountIdAsync(
                selectedResource.Id,
                accessToken,
                cancellationToken);

            var companyConnection = new JiraConnection
            {
                Id = Guid.NewGuid().ToString(),
                JiraAccountId = jiraAccountId,
                CloudId = selectedResource.Id,
                SiteUrl = selectedResource.Url,
                EncryptedAccessToken = pending.EncryptedAccessToken,
                EncryptedRefreshToken = pending.EncryptedRefreshToken,
                JiraConnectionType = JiraConnectionType.Company,
                ConnectedByEmployeeId = pending.EmployeeId,
                CompanyId = pending.CompanyId,
                status = true,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };

            var personal = await SaveCompanyWithOptionalIdentityAsync(companyConnection,
                linkPersonalAccount, cancellationToken);

            _memoryCache.Remove(GetPendingCacheKey(pendingId));

            try
            {
                await _jiraWebhookRegistrationService.RegisterAsync(connectionId: companyConnection.Id);
            }
            catch (Exception ex)
            {
                // The connection itself is valid; the admin can retry with POST /api/integrations/jira/sync?reregisterWebhook=true
                _logger.LogError(ex, "Jira webhook registration failed for connection {ConnectionId}.", companyConnection.Id);
            }

            await _backfillQueue.EnqueueAsync(companyConnection.Id, cancellationToken);
            return personal;
        }

        private async Task<PersonalLinkOutcome> SaveCompanyWithOptionalIdentityAsync(
            JiraConnection companyConnection, bool linkPersonalAccount, CancellationToken ct)
        {
            try
            {
                await using var tx = await _db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
                var company = companyConnection.CompanyId;
                var actor = companyConnection.ConnectedByEmployeeId;
                await RequireLinkGrantAsync(company, actor, OAuthStatePurpose.Company, ct);
                if (await _jiraOAuthConnectionRepository.CheckConnection(company))
                    throw new CompanyJiraConnectionAlreadyExistsException("A Jira connection already exists for this company.");

                var outcome = PersonalLinkOutcome.Skipped;
                if (linkPersonalAccount)
                {
                    var authority = await _permissionReader.LoadAsync(company, actor, ct);
                    if (authority is null || !authority.Allows(PermissionKeys.Jira.ConnectPersonal))
                        outcome = PersonalLinkOutcome.Forbidden;
                    else if (await _jiraOAuthConnectionRepository.CheckEmployeeConnection(company, actor))
                        outcome = PersonalLinkOutcome.AlreadyLinked;
                    else if (await IsJiraIdentityOwnedByAnotherAsync(companyConnection, ct))
                        outcome = PersonalLinkOutcome.Conflict;
                    else
                    {
                        // The same OAuth grant must never create two rotating refresh-token
                        // copies. The employee row is identity-only; only the company row
                        // owns provider credentials. Personal disconnect cannot revoke them.
                        _db.JiraConnections.Add(new JiraConnection
                        {
                            Id = Guid.NewGuid().ToString(),
                            JiraAccountId = companyConnection.JiraAccountId,
                            CloudId = companyConnection.CloudId,
                            SiteUrl = companyConnection.SiteUrl,
                            CompanyId = company,
                            ConnectedByEmployeeId = actor,
                            JiraConnectionType = JiraConnectionType.Employee,
                            EncryptedAccessToken = string.Empty,
                            EncryptedRefreshToken = null,
                            status = true,
                            CreatedAt = DateTime.UtcNow,
                            UpdatedAt = DateTime.UtcNow
                        });
                        outcome = PersonalLinkOutcome.Linked;
                    }
                }
                await SaveConnectionAsync(companyConnection);
                await tx.CommitAsync(ct);
                return outcome;
            }
            catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 or 2601 or 2627 })
            {
                throw new RequestFailureException(409, "Jira connection changed. Start the connection again.");
            }
            catch (SqlException ex) when (ex.Number is 1205 or 2601 or 2627)
            {
                throw new RequestFailureException(409, "Jira connection changed. Start the connection again.");
            }
        }

        private Task<bool> IsJiraIdentityOwnedByAnotherAsync(JiraConnection connection, CancellationToken ct) =>
            _db.JiraConnections.AsNoTracking().AnyAsync(c =>
                c.CompanyId == connection.CompanyId && c.CloudId == connection.CloudId &&
                c.JiraConnectionType == JiraConnectionType.Employee && c.status &&
                c.ConnectedByEmployeeId != connection.ConnectedByEmployeeId &&
                EF.Functions.Collate(c.JiraAccountId, "Latin1_General_100_BIN2") == connection.JiraAccountId, ct);

        private async Task RequireLinkGrantAsync(string companyId, string employeeId,
            OAuthStatePurpose purpose, CancellationToken ct)
        {
            var snapshot = await _permissionReader.LoadAsync(companyId, employeeId, ct);
            var key = purpose == OAuthStatePurpose.Company
                ? PermissionKeys.Jira.ManageCompanyConnection : PermissionKeys.Jira.ConnectPersonal;
            if (snapshot is null || !snapshot.Allows(key))
                throw new RequestFailureException(403, "You do not have permission to make this Jira connection.");
        }

        private async Task SaveAuthorizedConnectionAsync(JiraConnection connection,
            OAuthStatePurpose purpose, CancellationToken ct)
        {
            try
            {
                await using var tx = await _db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
                await RequireLinkGrantAsync(connection.CompanyId, connection.ConnectedByEmployeeId, purpose, ct);
                if (purpose == OAuthStatePurpose.Employee)
                {
                    var current = await _jiraOAuthConnectionRepository.GetActiveCompanyConnection(connection.CompanyId);
                    if (current is null || current.CloudId != connection.CloudId)
                        throw new RequestFailureException(409, "The company Jira connection changed. Start the connection again.");
                    if (await IsJiraIdentityOwnedByAnotherAsync(connection, ct))
                        throw new RequestFailureException(409, "That Jira identity is unavailable for personal linking.");
                }
                await SaveConnectionAsync(connection);
                await tx.CommitAsync(ct);
            }
            catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
            {
                throw new RequestFailureException(409, "Jira connection changed. Start the connection again.");
            }
            catch (SqlException ex) when (ex.Number == 1205)
            {
                throw new RequestFailureException(409, "Jira connection changed. Start the connection again.");
            }
        }

        private async Task SaveConnectionAsync(JiraConnection connection)
        {
            try
            {
                await _jiraOAuthConnectionRepository.CreateConnection(connection);
            }
            catch (DbUpdateException ex)
            {
                var sqlException = ex.GetBaseException() as SqlException;

                var isUniqueViolation =
                    sqlException is not null &&
                    (sqlException.Number == 2601 ||
                     sqlException.Number == 2627);

                if (isUniqueViolation && connection.status)
                {
                    if (connection.JiraConnectionType == JiraConnectionType.Company &&
                        await _jiraOAuthConnectionRepository.CheckConnection(
                            connection.CompanyId))
                    {
                        throw new CompanyJiraConnectionAlreadyExistsException(
                            "A Jira connection already exists for this company.");
                    }

                    if (connection.JiraConnectionType == JiraConnectionType.Employee &&
                        await _jiraOAuthConnectionRepository.CheckEmployeeConnection(
                            connection.CompanyId,
                            connection.ConnectedByEmployeeId))
                    {
                        throw new EmployeeJiraConnectionAlreadyExistsException(
                            "A Jira connection already exists for this employee.");
                    }
                }

                // Preserve database errors unrelated to the expected conflict.
                throw;
            }
        }
        private PendingCompanyConnection GetOwnedPendingCompanyConnection(
    string pendingId)
        {
            if (string.IsNullOrWhiteSpace(pendingId))
                throw new ArgumentException("PendingId is required.", nameof(pendingId));

            if (!_memoryCache.TryGetValue(
                GetPendingCacheKey(pendingId),
                out PendingCompanyConnection? pending) ||
                pending is null)
            {
                throw new InvalidOperationException(
                    "The pending Jira selection has expired or was already completed.");
            }

            if (pending.ConnectionType != JiraConnectionType.Company ||
                pending.CompanyId != _currentTenant.CompanyId ||
                pending.EmployeeId != _currentEmployee.EmployeeId)
            {
                throw new UnauthorizedAccessException(
                    "You are not allowed to complete this Jira connection.");
            }

            return pending;
        }

        private async Task<List<JiraAccessibleResourceResponse>>
    GetAccessibleResourcesAsync(
        string accessToken,
        CancellationToken cancellationToken)
        {
            var client = _httpClientFactory.CreateClient();

            using var request = new HttpRequestMessage(
                HttpMethod.Get,
                "https://api.atlassian.com/oauth/token/accessible-resources");

            request.Headers.Authorization =
                new System.Net.Http.Headers.AuthenticationHeaderValue(
                    "Bearer", accessToken);

            using var response = await client.SendAsync(
                request, cancellationToken);

            response.EnsureSuccessStatusCode();

            var resources =
                await response.Content.ReadFromJsonAsync<
                    List<JiraAccessibleResourceResponse>>(
                        cancellationToken: cancellationToken);

            return resources ?? [];
        }

        private async Task<string> GetJiraAccountIdAsync(string cloudId, string accessToken, CancellationToken cancellationToken)
        {
            var client = _httpClientFactory.CreateClient();

            var requestUrl =
                $"https://api.atlassian.com/ex/jira/{Uri.EscapeDataString(cloudId)}/rest/api/3/myself";

            using var request = new HttpRequestMessage(
                HttpMethod.Get,
                requestUrl);

            request.Headers.Authorization =
                new System.Net.Http.Headers.AuthenticationHeaderValue(
                    "Bearer",
                    accessToken);

            using var response = await client.SendAsync(
                request,
                cancellationToken);

            response.EnsureSuccessStatusCode();

            var user = await response.Content
                .ReadFromJsonAsync<JiraMyselfResponse>(
                    cancellationToken: cancellationToken);

            if (user is null || string.IsNullOrWhiteSpace(user.AccountId))
            {
                throw new InvalidOperationException(
                    "Could not retrieve the Jira account ID.");
            }

            return user.AccountId;
        }

        private sealed record PendingCompanyConnection(
            string CompanyId,
            string EmployeeId,
            JiraConnectionType ConnectionType,
            string EncryptedAccessToken,
            string? EncryptedRefreshToken,
            List<JiraAccessibleResourceResponse> Resources
        );

        private static string GetPendingCacheKey(string pendingId) =>
            $"SynTrace:Jira:PendingCompany:{pendingId}";

        private string CreateAuthorizationUrl(string state)
        {
            var encodedState = Uri.EscapeDataString(state);

            return $"{_options.Value.AuthorizationUrl}?"
                                    + $"audience={Uri.EscapeDataString(_options.Value.Audience)}&"
                                    + $"client_id={Uri.EscapeDataString(_options.Value.ClientId)}&"
                                    + $"scope={Uri.EscapeDataString(string.Join(" ", _options.Value.Scopes))}&"
                                    + $"redirect_uri={Uri.EscapeDataString(_options.Value.RedirectUri)}&"
                                    + $"state={encodedState}&"
                                    + "response_type=code&"
                                    + "prompt=consent";

        }
    } 
}

