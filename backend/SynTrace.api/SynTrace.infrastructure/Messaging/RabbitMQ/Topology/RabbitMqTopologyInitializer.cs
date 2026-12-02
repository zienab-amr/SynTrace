using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using RabbitMQ.Client;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Configuration;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Connections;

namespace SynTrace.Infrastructure.Messaging.RabbitMQ.Topology
{
    public class RabbitMqTopologyInitializer
    {
        private const string TopicExchange = "topic";

        private readonly RabbitMqConnectionProvider _connectionProvider;
        private readonly IOptions<RabbitMqTopologyOptions> _topologyOptions;
        private readonly ILogger<RabbitMqTopologyInitializer>? _logger;

        public RabbitMqTopologyInitializer(
            RabbitMqConnectionProvider connectionProvider,
            IOptions<RabbitMqTopologyOptions> topologyOptions,
            ILogger<RabbitMqTopologyInitializer>? logger = null)
        {
            _connectionProvider = connectionProvider;
            _topologyOptions = topologyOptions;
            _logger = logger;
        }

        public async Task InitializeAsync(CancellationToken cancellationToken)
        {
            var connection = await _connectionProvider.GetConnectionAsync(cancellationToken);
            await using var channel = await connection.CreateChannelAsync(cancellationToken: cancellationToken);
            var t = _topologyOptions.Value;
            if (t.AiSplitQueuesEnabled && (t.BindingPattern != "jira.#" || t.AiBindingPattern != "ai.#"))
                throw new InvalidOperationException("Split AI Jira routing requires the standard jira.# and ai.# bindings.");

            await channel.ExchangeDeclareAsync(t.ExchangeName, t.ExchangeType, durable: true, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueDeclareAsync(t.QueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueBindAsync(t.QueueName, t.ExchangeName, t.BindingPattern, cancellationToken: cancellationToken);

            await channel.ExchangeDeclareAsync(t.RetryExchangeName, TopicExchange, durable: true, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueDeclareAsync(
                t.RetryQueueName,
                durable: true,
                exclusive: false,
                autoDelete: false,
                arguments: new Dictionary<string, object?>
                {
                    ["x-message-ttl"] = t.RetryDelaySeconds * 1000,
                    ["x-dead-letter-exchange"] = t.ExchangeName
                },
                cancellationToken: cancellationToken);
            await channel.QueueBindAsync(t.RetryQueueName, t.RetryExchangeName, t.BindingPattern, cancellationToken: cancellationToken);

            await channel.ExchangeDeclareAsync(t.DeadLetterExchangeName, TopicExchange, durable: true, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueDeclareAsync(t.DeadLetterQueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueBindAsync(t.DeadLetterQueueName, t.DeadLetterExchangeName, t.BindingPattern, cancellationToken: cancellationToken);

            await channel.QueueDeclareAsync(t.AiQueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: cancellationToken);

            await channel.ExchangeDeclareAsync(t.AiRetryExchangeName, ExchangeType.Direct, durable: true, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueDeclareAsync(
                t.AiRetryQueueName,
                durable: true,
                exclusive: false,
                autoDelete: false,
                arguments: new Dictionary<string, object?>
                {
                    ["x-message-ttl"] = t.RetryDelaySeconds * 1000,
                    ["x-dead-letter-exchange"] = string.Empty,
                    ["x-dead-letter-routing-key"] = t.AiQueueName
                },
                cancellationToken: cancellationToken);
            await channel.QueueBindAsync(t.AiRetryQueueName, t.AiRetryExchangeName, t.AiRetryRoutingKey, cancellationToken: cancellationToken);

            await channel.ExchangeDeclareAsync(t.AiDeadLetterExchangeName, ExchangeType.Direct, durable: true, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueDeclareAsync(t.AiDeadLetterQueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: cancellationToken);
            await channel.QueueBindAsync(t.AiDeadLetterQueueName, t.AiDeadLetterExchangeName, t.AiDeadLetterRoutingKey, cancellationToken: cancellationToken);

            // Pre-provision both lanes even in legacy mode so the AI can start consuming
            // before the coordinated cutover. Never delete or purge any of the queues.
            await DeclareAiLaneAsync(channel, t.AiRealtimeQueueName, t.RetryDelaySeconds, cancellationToken);
            await DeclareAiLaneAsync(channel, t.AiBackfillQueueName, t.RetryDelaySeconds, cancellationToken);

            if (t.AiSplitQueuesEnabled)
            {
                // Bind the destination first. A publisher active during the transition
                // may deliver a duplicate, but there is no intentional routing gap.
                await channel.QueueBindAsync(t.AiRealtimeQueueName, t.ExchangeName, t.BindingPattern, cancellationToken: cancellationToken);
                await channel.QueueBindAsync(t.AiRealtimeQueueName, t.ExchangeName, RabbitMqTopologyOptions.AiLifecycleBindingPattern, cancellationToken: cancellationToken);
                await channel.QueueBindAsync(t.AiBackfillQueueName, t.ExchangeName, RabbitMqTopologyOptions.AiImportBindingPattern, cancellationToken: cancellationToken);
                await channel.QueueUnbindAsync(t.AiQueueName, t.ExchangeName, t.BindingPattern, cancellationToken: cancellationToken);
                await channel.QueueUnbindAsync(t.AiQueueName, t.ExchangeName, t.AiBindingPattern, cancellationToken: cancellationToken);
            }
            else
            {
                // Rollback restores the original bindings first. Outstanding split
                // messages and their retries remain consumable until drained.
                await channel.QueueBindAsync(t.AiQueueName, t.ExchangeName, t.BindingPattern, cancellationToken: cancellationToken);
                await channel.QueueBindAsync(t.AiQueueName, t.ExchangeName, t.AiBindingPattern, cancellationToken: cancellationToken);
                await channel.QueueUnbindAsync(t.AiRealtimeQueueName, t.ExchangeName, t.BindingPattern, cancellationToken: cancellationToken);
                await channel.QueueUnbindAsync(t.AiRealtimeQueueName, t.ExchangeName, RabbitMqTopologyOptions.AiLifecycleBindingPattern, cancellationToken: cancellationToken);
                await channel.QueueUnbindAsync(t.AiBackfillQueueName, t.ExchangeName, RabbitMqTopologyOptions.AiImportBindingPattern, cancellationToken: cancellationToken);
            }

            _logger?.LogInformation(
                "Jira AI routing initialized. SplitEnabled={SplitEnabled}, LegacyQueue={LegacyQueue}, RealtimeQueue={RealtimeQueue}, BackfillQueue={BackfillQueue}. Existing messages retained.",
                t.AiSplitQueuesEnabled, t.AiQueueName, t.AiRealtimeQueueName, t.AiBackfillQueueName);
        }

        private static async Task DeclareAiLaneAsync(
            IChannel channel, string queue, int retryDelaySeconds, CancellationToken ct)
        {
            var retryExchange = queue + ".retry.exchange";
            var retryQueue = queue + ".retry";
            var deadExchange = queue + ".dlx";
            var deadQueue = queue + ".dead-letter";

            await channel.QueueDeclareAsync(queue, durable: true, exclusive: false, autoDelete: false, cancellationToken: ct);
            await channel.ExchangeDeclareAsync(retryExchange, ExchangeType.Direct, durable: true, autoDelete: false, cancellationToken: ct);
            await channel.QueueDeclareAsync(retryQueue, durable: true, exclusive: false, autoDelete: false,
                arguments: new Dictionary<string, object?>
                {
                    ["x-message-ttl"] = checked(retryDelaySeconds * 1000),
                    ["x-dead-letter-exchange"] = string.Empty,
                    ["x-dead-letter-routing-key"] = queue
                }, cancellationToken: ct);
            await channel.QueueBindAsync(retryQueue, retryExchange, "retry", cancellationToken: ct);

            await channel.ExchangeDeclareAsync(deadExchange, ExchangeType.Direct, durable: true, autoDelete: false, cancellationToken: ct);
            await channel.QueueDeclareAsync(deadQueue, durable: true, exclusive: false, autoDelete: false, cancellationToken: ct);
            await channel.QueueBindAsync(deadQueue, deadExchange, "dead", cancellationToken: ct);
        }
    }
}
