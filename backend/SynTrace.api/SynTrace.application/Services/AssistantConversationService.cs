using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;

namespace SynTrace.Application.Services;

/// <summary>
/// Persist pending turns BEFORE calling AI; store is just a single-instance cancellation
/// coordinator. SQL is the source of truth for ownership, status and correlation.
/// </summary>
public sealed class AssistantConversationService(
    IConversationRepository repository,
    IUnitOfWork unitOfWork,
    ICurrentTenant tenant,
    ICurrentEmployee employee,
    IAssistantAccessContextProvider accessProvider,
    IAssistantClient assistant,
    PendingAssistantTurnStore pendingTurns,
    IEffectivePermissionService effectivePermissions) : IAssistantConversationService
{
    private const int MaxQuestionLength = 2000;
    private const int MaxPendingQuestions = 6;
    private static readonly TimeSpan MergeWindow = TimeSpan.FromSeconds(20);
    private const int MaxQuotedExcerpts = 5;
    private const int MaxQuotedExcerptLength = 1000;
    private const int MaxTotalQuotedCharacters = 4000;
    private const int MaxTranscriptLength = 400_000;

    public async Task<AssistantAskResponseDTO> AskAsync(
        string question, string? conversationId, string? editedMessageId,
        string? appendToMessageId, string? clientMessageId,
        IReadOnlyList<string>? quotedExcerpts, CancellationToken ct,
        string? transcript = null, string? meetingDate = null,
        Func<string, object, CancellationToken, Task>? stream = null)
    {
        transcript = string.IsNullOrWhiteSpace(transcript) ? null : transcript;
        if (transcript?.Length > MaxTranscriptLength)
            throw new RequestFailureException(400, "The meeting transcript is too long.");
        if (meetingDate is not null && (meetingDate.Length > 40 || transcript is null))
            throw new RequestFailureException(400, "meetingDate is only sent with a transcript.");
        question = question?.Trim() ?? string.Empty;
        if (question.Length is < 1 or > MaxQuestionLength)
            throw new RequestFailureException(400, "Question must contain 1-2000 characters.");
        if (conversationId is not null && string.IsNullOrWhiteSpace(conversationId))
            throw new RequestFailureException(400, "conversationId cannot be empty.");
        if (editedMessageId is not null && !Guid.TryParse(editedMessageId, out _))
            throw new RequestFailureException(400, "editedMessageId must be a UUID.");
        if (editedMessageId is not null && (conversationId is null || appendToMessageId is not null))
            throw new RequestFailureException(400, "Edit requires conversationId and cannot be combined with append.");
        if (clientMessageId is not null && !Guid.TryParse(clientMessageId, out _))
            throw new RequestFailureException(400, "clientMessageId must be a UUID.");
        if (appendToMessageId is not null && !Guid.TryParse(appendToMessageId, out _))
            throw new RequestFailureException(400, "appendToMessageId must be a UUID.");
        // Pre-existing callers still work; Flutter should always send its own UUID.
        clientMessageId = clientMessageId is null ? Guid.NewGuid().ToString("D")
            : Guid.Parse(clientMessageId).ToString("D");
        appendToMessageId = appendToMessageId is null ? null : Guid.Parse(appendToMessageId).ToString("D");
        // Check the feature grants before registering or editing a persistent turn.
        var authority = await effectivePermissions.ResolveCurrentAsync(ct);
        if (authority is null ||
            !string.Equals(authority.CompanyId, tenant.CompanyId, StringComparison.Ordinal) ||
            !string.Equals(authority.EmployeeId, employee.EmployeeId, StringComparison.Ordinal) ||
            !authority.Allows(PermissionKeys.Assistant.Use) ||
            !authority.Allows(PermissionKeys.Projects.Read))
            throw new RequestFailureException(403, "Assistant access is restricted.");
        if ((conversationId is not null || appendToMessageId is not null || editedMessageId is not null) &&
            !authority.Allows(PermissionKeys.Assistant.ReadHistory))
            throw new RequestFailureException(403, "Conversation history access is restricted.");
        if (transcript is not null && !MeetingOperationPolicy.CanUseChatAgent(
                MeetingPermission.All.Where(authority.Allows).ToHashSet(StringComparer.Ordinal)))
            throw new RequestFailureException(403, "Meeting agent access is restricted.");

        var quotes = ValidateQuotes(quotedExcerpts);
        // The first pending row, and each append mutation, must survive a browser CancelToken.
        // Limit the independent registration work; AI work still honors the request token.
        using var registrationTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var persistCt = registrationTimeout.Token;

        var companyId = tenant.CompanyId;
        var employeeId = employee.EmployeeId;
        var access = await accessProvider.GetForCurrentEmployeeAsync(companyId, employeeId, ct);
        var fingerprint = AssistantHistoryAuthorization.Fingerprint(access);
        if (!access.HasAccessibleProjects || fingerprint is null)
            throw new RequestFailureException(403, "No accessible projects are available for this assistant.");
        if (transcript is not null && access.Scope.MeetingPermissions?.CanUseMeetingAgent != true)
            throw new RequestFailureException(403, "Meeting agent access is restricted.");

        var canReadHistory = access.Scope.FeatureAuthorization!.EffectivePermissions
            .Contains(PermissionKeys.Assistant.ReadHistory, StringComparer.Ordinal);
        if ((conversationId is not null || appendToMessageId is not null ||
             editedMessageId is not null || quotes.Count > 0) && !canReadHistory)
            throw new RequestFailureException(403, "Conversation history access is restricted.");

        PendingAssistantTurn? pending = null;
        ConversationMessage? message = null;
        Conversation? conversation = null;
        ConversationMessage? edited = null;
        IReadOnlyList<string> questions = [question];
        string correlation = Guid.NewGuid().ToString("N");
        long revision = 0;
        CancellationToken currentGenerationToken = CancellationToken.None;
        string? supersededCorrelation = null;
        var isAppend = false;

        // Resolve a referenced root by (company, employee, client id), not by an arbitrary
        // Flutter-provided conversationId. The database row may be pending or answered.
        if (appendToMessageId is not null)
        {
            pending = pendingTurns.Find(companyId, employeeId, appendToMessageId);
            if (pending is not null)
            {
                await pending.Gate.WaitAsync(persistCt);
                try
                {
                    // Root creates the pending row under the same gate before starting AI.
                    message = await repository.GetMessageByClientMessageIdAsync(appendToMessageId, persistCt);
                    if (message is not null)
                    {
                        conversation = await repository.GetConversationByIdAsync(message.ConversationId, persistCt);
                        if (conversation is null ||
                            (conversationId is not null && conversation.Id != conversationId))
                            throw new RequestFailureException(404, "Conversation not found.");
                        if (CanMerge(message) && !pending.Completed && !pending.Failed)
                        {
                            if (!AssistantHistoryAuthorization.CanRead(message, fingerprint))
                                throw new RequestFailureException(403, "The referenced message is restricted.");
                            if (pending.Questions.Count >= MaxPendingQuestions)
                                throw new RequestFailureException(400, "Too many appended messages.");
                            quotes = ValidateQuotes(pending.QuotedExcerpts.Concat(quotes));
                            supersededCorrelation = message.CorrelationId;
                            correlation = Guid.NewGuid().ToString("N");
                            pending.ActiveCancellation.Cancel();
                            pending.ActiveCancellation = new CancellationTokenSource();
                            pending.CorrelationId = correlation;
                            pending.Questions.Add(question);
                            pending.QuotedExcerpts.Clear();
                            pending.QuotedExcerpts.AddRange(quotes);
                            pending.Revision++;
                            pending.LastTouchedUtc = DateTime.UtcNow;
                            revision = pending.Revision;
                            currentGenerationToken = pending.ActiveCancellation.Token;
                            questions = pending.Questions.ToArray();
                            message.Question = string.Join("\n", questions);
                            message.CorrelationId = correlation;
                            conversation.UpdatedAt = DateTime.UtcNow;
                            try { await unitOfWork.SaveChangesAsync(persistCt); }
                            catch (ConversationConcurrencyException)
                            {
                                pending.Failed = true;
                                throw new RequestFailureException(409, "Conversation changed during append.");
                            }
                            isAppend = true;
                        }
                    }
                }
                finally { pending.Gate.Release(); }
            }
            else
            {
                // Recovery after a restart: the pending DB record is authoritative,
                // but process-local HTTP cancellation cannot be recovered.
                message = await repository.GetMessageByClientMessageIdAsync(appendToMessageId, persistCt);
                if (message is not null)
                {
                    conversation = await repository.GetConversationByIdAsync(message.ConversationId, persistCt);
                    if (conversation is null ||
                        (conversationId is not null && conversation.Id != conversationId))
                        throw new RequestFailureException(404, "Conversation not found.");
                    if (CanMerge(message))
                    {
                        if (!AssistantHistoryAuthorization.CanRead(message, fingerprint))
                            throw new RequestFailureException(403, "The referenced message is restricted.");
                        var original = message.Question;
                        pending = pendingTurns.Create(companyId, employeeId, appendToMessageId,
                            conversation.Id, false, null, original, quotes);
                        pending.CorrelationId = message.CorrelationId ?? correlation;
                        await pending.Gate.WaitAsync(persistCt);
                        try
                        {
                            supersededCorrelation = pending.CorrelationId;
                            pending.Questions.Add(question);
                            pending.Revision++;
                            correlation = Guid.NewGuid().ToString("N");
                            pending.CorrelationId = correlation;
                            pending.ActiveCancellation = new CancellationTokenSource();
                            currentGenerationToken = pending.ActiveCancellation.Token;
                            revision = pending.Revision;
                            questions = pending.Questions.ToArray();
                            message.Question = string.Join("\n", questions);
                            message.CorrelationId = correlation;
                            conversation.UpdatedAt = DateTime.UtcNow;
                            try { await unitOfWork.SaveChangesAsync(persistCt); }
                            catch (ConversationConcurrencyException)
                            {
                                pending.Failed = true;
                                throw new RequestFailureException(409, "Conversation changed during append.");
                            }
                            isAppend = true;
                        }
                        finally { pending.Gate.Release(); }
                    }
                }
            }
            if (!isAppend)
            {
                // Accepted background work, expired merge windows and completed answers start a new turn.
                conversationId = message?.ConversationId ?? conversationId;
                pending = null;
                message = null;
                conversation = null;
            }
        }

        if (!isAppend)
        {
            if (conversationId is not null)
                conversation = await repository.GetConversationByIdAsync(conversationId, persistCt)
                    ?? throw new RequestFailureException(404, "Conversation not found.");

            if (editedMessageId is not null)
            {
                edited = await repository.GetMessageByIdAsync(conversation!.Id, editedMessageId, persistCt)
                    ?? throw new RequestFailureException(404, "Message not found.");
                if (!AssistantHistoryAuthorization.CanRead(edited, fingerprint))
                    throw new RequestFailureException(403, "The referenced message is restricted.");
                if (edited.Status != "answered")
                    throw new RequestFailureException(409, "Only answered messages can be edited.");
                if ((await repository.GetConversationMessagesAsync(conversation.Id, persistCt))
                    .Any(m => m.Status == "pending"))
                    throw new RequestFailureException(409, "Finish pending questions before editing history.");
            }

            // The in-memory registry expires and is lost on restart. Reject a replay of
            // an already persisted root before creating another conversation or calling AI.
            // The database unique index still arbitrates concurrent inserts.
            if (await repository.GetMessageByClientMessageIdAsync(clientMessageId, persistCt) is not null)
                throw new RequestFailureException(409, "This client message ID is already in use.");

            // New chat gets its permanent conversationId before the AI call.
            var chatId = conversation?.Id ?? Guid.NewGuid().ToString();
            pending = pendingTurns.Create(companyId, employeeId, clientMessageId, chatId,
                conversation is null, editedMessageId, question, quotes);
            correlation = pending.CorrelationId;
            currentGenerationToken = pending.ActiveCancellation.Token;
            revision = pending.Revision;

            await pending.Gate.WaitAsync(persistCt);
            try
            {
                var now = DateTime.UtcNow;
                if (conversation is null)
                {
                    conversation = new Conversation
                    {
                        Id = chatId, CompanyId = companyId, EmployeeId = employeeId,
                        Title = question.Length > 100 ? question[..100] : question,
                        CreatedAt = now, UpdatedAt = now, NextSequenceNumber = 1
                    };
                    await repository.AddConversationAsync(conversation, persistCt);
                }
                var sequence = conversation.NextSequenceNumber;
                conversation.NextSequenceNumber = checked(sequence + 1);
                conversation.UpdatedAt = now;
                message = new ConversationMessage
                {
                    ConversationId = chatId,
                    ClientMessageId = clientMessageId,
                    CorrelationId = correlation,
                    Question = question,
                    Answer = string.Empty, // NOT NULL; populated after the AI responds
                    Status = "pending",
                    LinksJson = AssistantHistoryAuthorization.Store(fingerprint, []),
                    SequenceNumber = sequence,
                    CreatedAt = now
                };
                await repository.AddMessageAsync(message, persistCt);
                await unitOfWork.SaveChangesAsync(persistCt); // Pending row exists BEFORE calling AI.
            }
            catch (ConversationConcurrencyException)
            {
                pending.Failed = true;
                throw new RequestFailureException(409, "Conversation changed while starting the request.");
            }
            catch
            {
                pending.Failed = true;
                throw;
            }
            finally { pending.Gate.Release(); }
        }

        // This scope is owner-checked. History excludes the pending root, plus anything
        // at/after the edited turn. It contains only answered turns, oldest first.
        if (!string.IsNullOrWhiteSpace(supersededCorrelation))
            await assistant.CancelAsync(supersededCorrelation, CancellationToken.None);

        var chat = conversation!;
        var root = message!;
        if (isAppend && pending!.EditedMessageId is not null)
        {
            edited = await repository.GetMessageByIdAsync(chat.Id, pending.EditedMessageId, ct)
                ?? throw new RequestFailureException(404, "Edited message no longer exists.");
        }
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, currentGenerationToken);
        try
        {
            if (edited is not null && !AssistantHistoryAuthorization.CanRead(edited, fingerprint))
                throw new RequestFailureException(403, "The referenced message is restricted.");

            AssistantHistoryTurn[] turns = [];
            if (canReadHistory)
            {
                var history = await repository.GetLastMessagesBeforeSequenceAsync(chat.Id,
                    edited?.SequenceNumber ?? root.SequenceNumber, access.HistoryCount, linked.Token);
                turns = history.Where(m => AssistantHistoryAuthorization.CanRead(m, fingerprint)).Select(m => new AssistantHistoryTurn(
                    Truncate(m.Question, MaxQuestionLength), Truncate(m.Answer, 8000))).ToArray();
            }

            if (quotes.Count > 0)
            {
                // Quoted excerpts must come from currently readable, answered turns in
                // this conversation. Raw client text is never trusted as history provenance.
                if (!canReadHistory)
                    throw new RequestFailureException(403, "Conversation history access is restricted.");
                var readable = (await repository.GetConversationMessagesAsync(chat.Id, linked.Token))
                    .Where(m => m.Status == "answered" &&
                        m.SequenceNumber < (edited?.SequenceNumber ?? root.SequenceNumber) &&
                        AssistantHistoryAuthorization.CanRead(m, fingerprint)).ToArray();
                if (quotes.Any(quote => !readable.Any(m =>
                    m.Question.Contains(quote, StringComparison.Ordinal) ||
                    m.Answer.Contains(quote, StringComparison.Ordinal))))
                    throw new RequestFailureException(403, "A quoted excerpt is unavailable under current permissions.");
            }

            // Do not dispatch context that became unauthorized during pending-turn registration.
            await RequireUnchangedAuthorityAsync(companyId, employeeId, fingerprint, linked.Token, access.OrganizationLifecycleRevision);

            if (stream is not null)
                await stream("started", new
                {
                    conversationId = chat.Id, messageId = root.ConversationMessageId,
                    clientMessageId = root.ClientMessageId, correlationId = correlation
                }, linked.Token);

            var dispatchedAt = DateTime.UtcNow;
            var result = await assistant.AskAsync(questions[^1], companyId, employeeId, access.Scope,
                correlation, access.JiraAccountId, chat.Id, turns, questions.Take(questions.Count - 1).ToArray(),
                quotes, clearAiMemory: turns.Length == 0, cancellationToken: linked.Token,
                transcript: transcript, meetingDate: meetingDate,
                onDelta: stream is null ? null : async (text, deltaCt) =>
                {
                    deltaCt.ThrowIfCancellationRequested();
                    await RequireUnchangedAuthorityAsync(companyId, employeeId, fingerprint, deltaCt, access.OrganizationLifecycleRevision);
                    await stream("delta", new { correlationId = correlation, text }, deltaCt);
                });

            // A 202 is a durable handoff. Finish registering it even if the app
            // disconnects after receiving the AI's acceptance. Never cancel accepted work
            // merely because the originating HTTP request was cancelled.
            if (result.IsWorking)
            {
                if (stream is not null)
                    throw new RequestFailureException(503, "The AI service did not provide a streaming response.");
                using var handoff = CancellationTokenSource.CreateLinkedTokenSource(currentGenerationToken);
                handoff.CancelAfter(TimeSpan.FromSeconds(10));
                await pending!.Gate.WaitAsync(handoff.Token);
                try
                {
                    if (pending.Revision != revision || pending.Completed || pending.Failed ||
                        root.Status != "pending" || root.CorrelationId != correlation)
                        throw new OperationCanceledException("Superseded AI result", handoff.Token);
                    // Update only the owned pending message; unrelated questions may have
                    // updated the conversation since it was registered.
                    await repository.MarkBackgroundAsync(root.ConversationMessageId, correlation,
                        AssistantHistoryAuthorization.StoreBackground(fingerprint,
                            dispatchedAt.AddMinutes(11), edited?.SequenceNumber), handoff.Token);
                    pending.Completed = true;
                    pendingTurns.Discard(pending);
                    return new AssistantAskResponseDTO(chat.Id, root.ConversationMessageId,
                        "working", string.Empty, [], correlation);
                }
                finally { pending.Gate.Release(); }
            }

            linked.Token.ThrowIfCancellationRequested();
            if (result.Failure != AssistantFailure.None || result.Answer is null)
                throw result.Failure switch
                {
                    AssistantFailure.Cancelled => new RequestFailureException(409, "AI request cancelled."),
                    AssistantFailure.RateLimited => new RequestFailureException(429, "Two questions are already working. Wait for an answer before asking again."),
                    AssistantFailure.Forbidden => new RequestFailureException(403, "Assistant access is restricted."),
                    AssistantFailure.BadRequest => new RequestFailureException(400, "Question rejected by the AI service."),
                    AssistantFailure.Misconfigured => new RequestFailureException(500, "AI service is not configured."),
                    _ => new RequestFailureException(503, "AI service is unavailable.")
                };

            await pending!.Gate.WaitAsync(linked.Token);
            try
            {
                linked.Token.ThrowIfCancellationRequested();
                if (pending.Revision != revision || pending.Completed || pending.Failed ||
                    root.Status != "pending" || root.CorrelationId != correlation)
                    throw new OperationCanceledException("Superseded AI result", linked.Token);
                var now = DateTime.UtcNow;
                var enrichedAnswer = result.Answer;
                // Authorization and the SQL write must share a short serializable
                // transaction: a revocation must not slip between the check and save.
                var committed = await accessProvider.CommitIfCurrentAsync(companyId, employeeId,
                    fingerprint, async commitCt =>
                    {
                        // Refresh the chat concurrency token only for independent turns;
                        // an edit must retain its original optimistic concurrency guard.
                        if (edited is null && !await repository.RefreshForCompletionAsync(chat, root, correlation, commitCt))
                            throw new RequestFailureException(409, "Conversation changed. Refresh and retry.");
                        enrichedAnswer = await accessProvider.ResolveCitationsAsync(companyId, access.Scope,
                            result.Answer, commitCt);
                        root.Answer = enrichedAnswer.Answer;
                        root.Status = "answered";
                        root.LinksJson = AssistantHistoryAuthorization.StoreAnswer(fingerprint, enrichedAnswer);
                        // Delete the old tail only as part of the authorized replacement.
                        if (edited is not null)
                        {
                            var suffix = await repository.GetMessagesFromSequenceAsync(chat.Id, edited.SequenceNumber, commitCt);
                            repository.RemoveMessages(suffix.Where(m => m.ConversationMessageId != root.ConversationMessageId));
                        }
                        chat.UpdatedAt = now;
                        await unitOfWork.SaveChangesAsync(commitCt);
                    }, linked.Token);

                if (!committed)
                    throw new RequestFailureException(403, "Authorization changed while generating the answer.");

                pending.Completed = true;
                pending.LastTouchedUtc = now;
                pendingTurns.Discard(pending);

                // A revocation may have committed after the answer transaction.
                // Do not deliver the payload if the current scope no longer matches.
                await RequireUnchangedAuthorityAsync(companyId, employeeId, fingerprint, linked.Token, access.OrganizationLifecycleRevision);
                return new AssistantAskResponseDTO(chat.Id, root.ConversationMessageId,
                    enrichedAnswer.Status, enrichedAnswer.Answer, enrichedAnswer.Links ?? [], correlation)
                {
                    Choices = result.Answer.Choices ?? [],
                    Meeting = result.Answer.Meeting is { ValueKind: System.Text.Json.JsonValueKind.Object } meeting
                        ? meeting : null
                };
            }
            finally { pending!.Gate.Release(); }
        }
        catch (OperationCanceledException) when (linked.IsCancellationRequested)
        {
            await assistant.CancelAsync(correlation, CancellationToken.None);
            // Explicit Stop Generation is different from a browser CancelToken.
            // Only the cancellation API has already committed the terminal SQL state.
            if (pending!.Cancelled && !ct.IsCancellationRequested)
                return new AssistantAskResponseDTO(chat.Id, root.ConversationMessageId,
                    "cancelled", string.Empty, [], correlation);
            // Streaming has no durable background handoff. Mark only the current
            // disconnected generation failed; never overwrite a newer append.
            if (stream is not null && !pending!.Cancelled)
                await MarkFailedIfLatestAsync(pending, root, chat, correlation, revision);
            throw;
        }
        catch (ConversationConcurrencyException)
        {
            // Underlying SaveChanges rolls back; reply 409, never commit a stale answer.
            throw new RequestFailureException(409, "Conversation changed. Refresh the chat and try again.");
        }
        catch (RequestFailureException)
        {
            if (stream is not null)
                await assistant.CancelAsync(correlation, CancellationToken.None);
            // Do not overwrite a newer append's record when our AI attempt fails.
            await MarkFailedIfLatestAsync(pending!, root, chat, correlation, revision);
            if (pending!.Cancelled && !ct.IsCancellationRequested)
                return new AssistantAskResponseDTO(chat.Id, root.ConversationMessageId,
                    "cancelled", string.Empty, [], correlation);
            throw;
        }
        catch (Exception) when (stream is not null)
        {
            await assistant.CancelAsync(correlation, CancellationToken.None);
            if (!pending!.Cancelled)
                await MarkFailedIfLatestAsync(pending, root, chat, correlation, revision);
            throw;
        }
    }

    private static bool CanMerge(ConversationMessage message) =>
        message.Status == "pending" &&
        DateTime.UtcNow - message.CreatedAt < MergeWindow &&
        AssistantHistoryAuthorization.ReadBackground(message.LinksJson) is null;

    private async Task RequireUnchangedAuthorityAsync(
        string companyId, string employeeId, string expectedFingerprint, CancellationToken ct,
        Guid? expectedLifecycleRevision)
    {
        var current = await accessProvider.GetForCurrentEmployeeAsync(companyId, employeeId, ct);
        if (current.OrganizationLifecycleRevision != expectedLifecycleRevision ||
            !string.Equals(AssistantHistoryAuthorization.Fingerprint(current),
                expectedFingerprint, StringComparison.Ordinal))
            throw new RequestFailureException(403, "Authorization changed while generating the answer.");
    }

    private async Task MarkFailedIfLatestAsync(PendingAssistantTurn pending, ConversationMessage root,
        Conversation chat, string correlation, long revision)
    {
        await pending.Gate.WaitAsync();
        try
        {
            if (pending.Revision != revision || pending.Completed || root.CorrelationId != correlation)
                return;
            pending.Failed = true;
            // A concurrent independent question may have advanced the chat RowVersion.
            // Change only this pending correlation, without saving stale tracked entities.
            using var failureTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            await repository.MarkFailedIfPendingAsync(root.ConversationMessageId, correlation, failureTimeout.Token);
        }
        finally { pending.Gate.Release(); }
    }

    private static string Truncate(string input, int max) => input.Length <= max ? input : input[..max];

    private static IReadOnlyList<string> ValidateQuotes(IEnumerable<string>? input)
    {
        var quotes = (input ?? []).Select(q => q?.Trim() ?? "").Distinct(StringComparer.Ordinal).ToArray();
        if (quotes.Length > MaxQuotedExcerpts ||
            quotes.Any(q => q.Length is < 1 or > MaxQuotedExcerptLength) ||
            quotes.Sum(q => q.Length) > MaxTotalQuotedCharacters)
            throw new RequestFailureException(400, "quotedExcerpts exceed supported limits.");
        return quotes;
    }
}
