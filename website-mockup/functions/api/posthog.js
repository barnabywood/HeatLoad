export async function onRequest({ request, env }) {
  const host = (env.POSTHOG_API_HOST || '').trim();
  const token = (env.POSTHOG_PROJECT_TOKEN || '').trim();
  if (!/^https:\/\/[a-z0-9-]+\.i\.posthog\.com$/.test(host) || !token.startsWith('phc_')) {
    return new Response(null, {
      status: 503,
      headers: { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' },
    });
  }

  if (request.method !== 'POST') {
    return new Response(null, {
      status: 405,
      headers: { Allow: 'POST', 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' },
    });
  }

  if (new URL(request.url).hostname !== 'saunalogapp.com') {
    return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
  }

  let input;
  try {
    input = await request.json();
  } catch {
    return new Response(null, { status: 400, headers: { 'Cache-Control': 'no-store' } });
  }

  if (input?.event !== '$pageview' || typeof input.pathname !== 'string' || !input.pathname.startsWith('/')) {
    return new Response(null, { status: 400, headers: { 'Cache-Control': 'no-store' } });
  }

  const pathname = input.pathname.split(/[?#]/, 1)[0].slice(0, 300) || '/';
  try {
    const upstream = await fetch(host + '/capture/', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        api_key: token,
        event: '$pageview',
        distinct_id: 'saunalog-website-aggregate',
        properties: {
          '$process_person_profile': false,
          '$current_url': 'https://saunalogapp.com' + pathname,
          '$pathname': pathname,
        },
      }),
    });
    return new Response(null, {
      status: upstream.ok ? 204 : 502,
      headers: { 'Cache-Control': 'no-store' },
    });
  } catch {
    return new Response(null, { status: 502, headers: { 'Cache-Control': 'no-store' } });
  }
}
