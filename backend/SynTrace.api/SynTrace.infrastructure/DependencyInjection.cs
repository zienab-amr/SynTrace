using Microsoft.AspNetCore.DataProtection;
using System.Text;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.IdentityModel.Tokens;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Auth;
using SynTrace.Application.Contracts.Integrations.Jira;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.Integrations.Jira;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.ExternalServices;
using SynTrace.Infrastructure.Identity;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Integrations.Jira;
using SynTrace.Infrastructure.Messaging.RabbitMQ;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Configuration;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Connections;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Publishing;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Topology;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Repositories;
using SynTrace.Infrastructure.Services;
using SynTrace.Infrastructure.Services.Assistant;
using SynTrace.Infrastructure.Services.Integrations.Jira;

namespace SynTrace.Infrastructure
{
    public static class DependencyInjection
    {
        public static IServiceCollection AddInfrastructureDI(this IServiceCollection services, IConfiguration configuration)
        {
            // Connection DataBase
            services.AddScoped<CompanyLifecycleEvents>();
            services.AddScoped<CompanyDeletionEventInterceptor>();
            services.AddDbContext<SynTraceDbContext>((sp, options) =>
                options.UseSqlServer(configuration.GetConnectionString("ConnectionDB"))
                    .AddInterceptors(sp.GetRequiredService<CompanyDeletionEventInterceptor>()));

            // Identity
            services.AddIdentity<Employee, Role>()
                .AddEntityFrameworkStores<SynTraceDbContext>()
                .AddDefaultTokenProviders();

            // JWT Bearer Authentication
            services.AddAuthentication(options =>
            {
                options.DefaultAuthenticateScheme =
                    JwtBearerDefaults.AuthenticationScheme;

                options.DefaultChallengeScheme =
                    JwtBearerDefaults.AuthenticationScheme;
            })
            .AddJwtBearer(options =>
            {
                options.Events.OnTokenValidated = JwtSessionValidator.ValidateAsync;
                options.Events.OnMessageReceived = context =>
                {
                    var request = context.HttpContext.Request;
                    if ((request.Path == "/hubs/project-status" || request.Path == "/hubs/notifications") &&
                        string.IsNullOrWhiteSpace(request.Headers.Authorization) &&
                        request.Query.TryGetValue("access_token", out var token) && token.Count == 1)
                        context.Token = token[0];
                    return Task.CompletedTask;
                };
                options.TokenValidationParameters = new TokenValidationParameters
                {
                    ValidateIssuer = true,
                    ValidateAudience = true,
                    ValidateIssuerSigningKey = true,
                    ValidateLifetime = true,

                    ValidIssuer = configuration["jwt:issuer"],
                    ValidAudience = configuration["jwt:audience"],

                    IssuerSigningKey = new SymmetricSecurityKey(
                        Encoding.UTF8.GetBytes(
                            configuration["jwt:key"]!)),

                    ClockSkew = TimeSpan.Zero
                };
            });

            // Cache
            services.AddMemoryCache();


            

            //Services
            services.AddHttpContextAccessor();

            // Identity Services
            services.AddScoped<IRegisterService, RegisterService>();
            services.AddScoped<ILoginService, LoginService>();
            services.AddScoped<IOTPService, OTPService>();
            services.AddScoped<IEmailService, EmailService>();
            services.AddScoped<ITokenService, TokenService>();
            services.AddScoped<IForgotPasswordService, ForgotPasswordService>();
            services.AddScoped<IRoleService, RoleService>();

            //Jira Services
            services.AddScoped<IJiraOAuthService, JiraOAuthService>();
            services.AddScoped<JiraWriteAuthorizationService>();
            services.AddScoped<JiraPreviewGateway>();
            services.AddScoped<JiraPreviewStore>();
            services.AddScoped<JiraPreviewMetadataService>();
            services.AddScoped<JiraPreviewReviewToken>();
            services.AddHttpClient("SynTrace.JiraPreview")
                .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
            services.AddHttpClient("SynTrace.JiraMutation")
                .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
            services.AddJiraIntegration(configuration);   

            //JWT Token Service
            services.AddScoped<ICurrentTenant, CurrentTenant>();
            services.AddScoped<ICurrentEmployee, CurrentEmployee>();
            services.AddScoped<ICurrentRole, CurrentRole>();
            services.AddScoped<ITenantValidator, TenantValidator>();
            services.RemoveAll<IRoleValidator<Role>>();

            services.AddScoped<IRoleValidator<Role>, TenantRoleValidator>();

            //Repositories
            services.AddScoped<IEmployeeRepository, EmployeeRepository>();
            services.AddScoped<IJiraOAuthConnectionRepository, JiraOAuthConnectionRepository>();
            services.AddScoped<JiraTasksReadService>();
            services.AddScoped<DashboardStatisticsService>();
            services.AddScoped<SynTrace.Infrastructure.Services.Notifications.NotificationService>();
            services.AddScoped<SynTrace.Infrastructure.Services.Notifications.NotificationPublisher>();
            services.AddScoped<SynTrace.Infrastructure.Services.Notifications.PushDeviceService>();
            services.AddSingleton<SynTrace.Infrastructure.Services.Notifications.FcmPushSender>();
            services.AddHttpClient(SynTrace.Infrastructure.Services.Notifications.FcmPushSender.ClientName)
                .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
            services.AddScoped<OrganizationOnboardingService>();
            services.AddScoped<IOAuthStateRepository, OAuthStateRepository>();
            services.AddGitHubOAuth(configuration);
            services.AddGitHubSync(configuration, runWorker: false);
            services.AddGitHubMessaging(configuration, runBackgroundJobs: false);
            services.AddScoped<ProjectIntegrationAccess>();
            services.AddScoped<SynTrace.Infrastructure.Services.Authorization.EmployeePermissionReader>();
            services.AddScoped<SynTrace.Application.Contracts.Authorization.IEffectivePermissionService,
                SynTrace.Infrastructure.Services.Authorization.EffectivePermissionService>();
            services.AddScoped<SynTrace.Application.Contracts.Authorization.IRolePermissionService,
                SynTrace.Infrastructure.Services.Authorization.RolePermissionService>();


            services.AddScoped<IUnitOfWork, UnitOfWork>();
            services.AddScoped<IConversationRepository, ConversationRepository>();
            services.AddScoped<SynTrace.Application.Contracts.Knowledge.IKnowledgeCompanyRepository,
                KnowledgeCompanyRepository>();
            services.AddScoped<IEmployeeIdentityLookupRepository, EmployeeIdentityLookupRepository>();
            services.AddScoped<AssistantAccessContextProvider>();
            services.AddScoped<AssistantBackgroundJobStore>();
            services.AddScoped<AssistantCancellationService>();
            services.AddScoped<IAssistantAccessContextProvider>(sp => sp.GetRequiredService<AssistantAccessContextProvider>());
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingPermissionService,
                SynTrace.Infrastructure.Services.Meetings.MeetingPermissionService>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingRoomService,
                SynTrace.Infrastructure.Services.Meetings.MeetingRoomService>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingGateway,
                SynTrace.Infrastructure.Services.Meetings.MeetingGateway>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingDraftPublisher,
                SynTrace.Infrastructure.Services.Meetings.MeetingDraftPublisher>();

            //Http Client
            services.AddHttpClient();
            services.AddScoped<SynTrace.Infrastructure.Services.Knowledge.KnowledgeGraphReadService>();
            services.AddScoped<SynTrace.Infrastructure.Services.Knowledge.RequirementTraceabilityReadService>();
            services.AddHttpClient(SynTrace.Infrastructure.Services.Knowledge.KnowledgeGraphReadService.HttpClientName)
                .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });

            //AI service
            services.Configure<AiServiceOptions>(configuration.GetSection(AiServiceOptions.SectionName));
            services.Configure<MeetingPublicationOptions>(configuration.GetSection(MeetingPublicationOptions.SectionName));
            services.Configure<JiraWriteDispatchOptions>(configuration.GetSection(JiraWriteDispatchOptions.SectionName));
            services.AddHttpClient("SynTrace.LiveRoomAnalysis")
                .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
            services.AddScoped<SynTrace.Infrastructure.Services.Meetings.LiveRoomAnalysisProcessor>();
            services.AddScoped<SynTrace.Infrastructure.Services.Meetings.MeetingOperationRecovery>();
            services.AddScoped<SynTrace.Infrastructure.Services.Meetings.MeetingAnalysisTranscriptReader>();
            services.AddScoped<SynTrace.Infrastructure.Services.Meetings.LiveRoomFinalizationProcessor>();
            services.AddScoped<SynTrace.Infrastructure.Services.Meetings.LiveRoomMediaReconciler>();
            services.AddScoped<SynTrace.Infrastructure.Services.Meetings.LiveRoomCopilotAccess>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingCopilotService,
                SynTrace.Infrastructure.Services.Meetings.LiveRoomCopilotService>();
            services.Configure<LiveKitOptions>(configuration.GetSection(LiveKitOptions.SectionName));
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingTranscriptService,
                SynTrace.Infrastructure.Services.Meetings.MeetingTranscriptService>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingParticipantService,
                SynTrace.Infrastructure.Services.Meetings.MeetingParticipantService>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.IMeetingGuestService,
                SynTrace.Infrastructure.Services.Meetings.MeetingGuestService>();
            services.AddScoped<SynTrace.Application.Contracts.Meetings.ILiveKitWebhookReceiver,
                SynTrace.Infrastructure.Services.Meetings.LiveKitWebhookReceiver>();
            services.AddHttpClient<SynTrace.Application.Contracts.Meetings.ILiveKitRoomClient,
                SynTrace.Infrastructure.Services.Meetings.LiveKitRoomClient>(client =>
                {
                    client.Timeout = TimeSpan.FromSeconds(15);
                })
                .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
            services.AddSingleton<SynTrace.Application.Contracts.Meetings.ILiveKitTokenIssuer,
                SynTrace.Infrastructure.Services.Meetings.LiveKitTokenIssuer>();
            services.AddDataProtection();
            services.AddScoped<SynTrace.Infrastructure.Services.Assistant.AssistantTraceabilityGrant>();
            services.AddScoped<IAssistantClient, AssistantClient>();

            services.AddScoped<IClientService, ClientService>();
            services.AddScoped<IClientRepository, ClientRepository>();

            //RabbitMQ Service
            services.AddRabbitMqInfrastructure(options =>
            {
                configuration.GetSection(RabbitMqOptions.SectionName).Bind(options);
            });

            //binding configuration
            services.Configure<JiraOAuthOptions>(configuration.GetSection("JiraOAuth"));

            services.Configure<RabbitMqTopologyOptions>(
                configuration.GetSection(RabbitMqTopologyOptions.SectionName));

            return services;
        }
    }
}
