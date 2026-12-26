using Microsoft.AspNetCore.Mvc;

namespace SynTrace.Api.Errors;

// Add stable, machine-readable error categories without replacing existing
// domain-specific codes or the established HTTP status and validation shape.
public static class ApiProblems
{
    public const string TraceHeader = "X-SynTrace-Trace-Id";

    public static string Code(int status) => status switch
    {
        400 => "invalid_request",
        401 => "authentication_required",
        403 => "access_denied",
        404 => "not_found",
        405 => "method_not_allowed",
        409 => "conflict",
        413 => "payload_too_large",
        415 => "unsupported_media_type",
        422 => "unprocessable_content",
        429 => "rate_limited",
        501 => "not_implemented",
        502 => "upstream_error",
        503 => "service_unavailable",
        504 => "upstream_timeout",
        >= 500 => "internal_error",
        _ => "request_failed"
    };

    public static string Title(int status) => status switch
    {
        400 => "Invalid request",
        401 => "Authentication required",
        403 => "Access denied",
        404 => "Resource not found",
        405 => "Method not allowed",
        409 => "Resource changed or request conflicts with its current state",
        413 => "Request payload is too large",
        415 => "Unsupported media type",
        422 => "Request could not be processed",
        429 => "Too many requests",
        501 => "Requested feature is not supported",
        502 => "Upstream service error",
        503 => "Service temporarily unavailable",
        504 => "Upstream service timed out",
        >= 500 => "An unexpected error occurred",
        _ => "Request failed"
    };

    public static void Enrich(HttpContext context, ProblemDetails problem)
    {
        var status = problem.Status ?? context.Response.StatusCode;
        problem.Extensions.TryAdd("traceId", context.TraceIdentifier);
        if (status < 400) return;
        problem.Title ??= Title(status);
        problem.Extensions.TryAdd("code", Code(status));
        problem.Extensions.TryAdd("message", problem.Detail ?? problem.Title);
    }

    public static async Task WriteAsync(HttpContext context, int status, CancellationToken ct)
    {
        if (context.Response.HasStarted || ct.IsCancellationRequested) return;
        var problem = new ProblemDetails
        {
            Status = status, Title = Title(status)
        };
        Enrich(context, problem);
        context.Response.StatusCode = status;
        context.Response.Headers.CacheControl = "no-store";
        await context.Response.WriteAsJsonAsync(problem, options: null,
            contentType: "application/problem+json", cancellationToken: ct);
    }
}
