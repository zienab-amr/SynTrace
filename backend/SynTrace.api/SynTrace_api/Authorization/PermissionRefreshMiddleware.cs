namespace SynTrace.Api.Authorization;

/// <summary>
/// Permission refresh is a client hint, never an authorization credential.
/// A denied resource request may still be forbidden after the client refreshes its grants.
/// </summary>
public sealed class PermissionRefreshMiddleware(RequestDelegate next)
{
    public const string RefreshHeader = "X-SynTrace-Permissions-Refresh";

    public async Task InvokeAsync(HttpContext context)
    {
        if (context.Request.Path.StartsWithSegments("/api", StringComparison.OrdinalIgnoreCase))
        {
            // Apply headers at response start, including challenges, MVC forbids and
            // failures written by the exception handler. No grant lookup on this path.
            context.Response.OnStarting(static state =>
            {
                var http = (HttpContext)state;
                var status = http.Response.StatusCode;
                http.Response.Headers[SynTrace.Api.Errors.ApiProblems.TraceHeader] = http.TraceIdentifier;
                var snapshot = http.Request.Path.StartsWithSegments(
                    "/api/permissions/me", StringComparison.OrdinalIgnoreCase);

                if (snapshot || status >= 400)
                {
                    http.Response.Headers.CacheControl = "no-store";
                    http.Response.Headers.Pragma = "no-cache";
                }

                if (status == StatusCodes.Status403Forbidden &&
                    http.User.Identity?.IsAuthenticated == true)
                {
                    // Resource-scope failures also trigger a refresh. Clients must
                    // not treat this hint as a reason to automatically retry a write.
                    http.Response.Headers[RefreshHeader] = "required";
                }

                return Task.CompletedTask;
            }, context);
        }

        await next(context);
    }
}
