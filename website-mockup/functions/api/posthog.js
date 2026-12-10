export function onRequest({ env }) {
  const token = (env.POSTHOG_PROJECT_TOKEN || '').trim();
  const configuredHost = (env.POSTHOG_API_HOST || '').trim();
  const host = /^https:\/\/[a-z0-9-]+\.i\.posthog\.com$/.test(configuredHost) ? configuredHost : '';
  if (!token.startsWith('phc_') || !host) {
    return new Response('PostHog is not configured', {
      status: 503,
      headers: { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' },
    });
  }
  return new Response(JSON.stringify({ token, host }), {
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}
