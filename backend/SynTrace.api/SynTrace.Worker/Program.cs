using SynTrace.Infrastructure.Integrations.Jira;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Messaging.RabbitMQ;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Configuration;
using SynTrace.Worker;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Infrastructure.Services.Notifications;

var builder = Host.CreateApplicationBuilder(args);

// RabbitMQ connection settings
builder.Services.AddRabbitMqInfrastructure(options =>
{
    builder.Configuration
        .GetSection(RabbitMqOptions.SectionName)
        .Bind(options);
});

// RabbitMQ topology settings
builder.Services.Configure<RabbitMqTopologyOptions>(
    builder.Configuration.GetSection(RabbitMqTopologyOptions.SectionName));

// NEW: DbContext + IJiraEventProcessor (needs ConnectionStrings:ConnectionDB in the Worker's config)
builder.Services.AddJiraEventProcessing(builder.Configuration);
builder.Services.AddGitHubOAuth(builder.Configuration, workerOnly: true);
builder.Services.AddGitHubSync(builder.Configuration, runWorker: true);
builder.Services.AddGitHubMessaging(builder.Configuration, runBackgroundJobs: true);

// Event processors stage notification and delivery rows in their own database transaction.
// The Worker does not use the HTTP API's infrastructure registration.
builder.Services.AddScoped<EmployeePermissionReader>();
builder.Services.AddScoped<NotificationPublisher>();

// Register background worker
builder.Services.AddHostedService<Worker>();

var host = builder.Build();

host.Run();
