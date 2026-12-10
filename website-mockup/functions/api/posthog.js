const projectToken = (env.POSTHOG_PROJECT_TOKEN || '').trim();
const configuredHost = (env.POSTHOG_API_HOST || 'https://eu.i.posthog.com').trim();
const host = /^https:\/\/[a-z0-9-]+\.i\.posthog\.com$/.test(configuredHost) ? configuredHost : '';

export function onRequest({ env }) {
  if (!projectToken.startsWith('phc_') || !host) return new Response('PostHog is not configured', { status: 503, headers: { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' } });
  const sdkUrl = host.replace('.i.posthog.com', '-assets.i.posthog.com') + '/static/array.js';
  const lines = [
    '!function(t,e){var o,n,p,r;e.__SV=1,window.posthog||(window.posthog=e,e._i=[],e.init=function(i,s,a){function g(t,e){var o=e.split(".");2===o.length&&(t=t[o[0]],e=o[1]),t[e]=function(){t.push([e].concat(Array.prototype.slice.call(arguments,0)))}}(p=t.createElement("script")).type="text/javascript",p.crossOrigin="anonymous",p.async=!0,p.src=' + JSON.stringify(sdkUrl) + ',(r=t.getElementsByTagName("script")[0]).parentNode.insertBefore(p,r);var u=e;for(void 0!==a?u=e[a]=[]:a="posthog",u.people=u.people||[],u.toString=function(t){var e="posthog";return"posthog"!==a&&(e+="."+a),t||(e+=" (stub)"),e},u.people.toString=function(){return u.toString(1)+".people (stub)"},o="init capture identify alias people.set people.set_once people.unset people.increment people.append people.remove people.clear_charges people.track_charge people.group setPersonProperties setPersonPropertiesForFlags reset get_distinct_id".split(" "),n=0;n<o.length;n++)g(u,o[n]);e._i.push([i,s,a])})}(document,window.posthog||[]);
    'window.posthog.init(' + JSON.stringify(projectToken) + ',{api_host:' + JSON.stringify(host) + ',autocapture:false,capture_pageview:false,capture_pageleave:false,capture_performance:false,cookieless_mode:"always",disable_session_recording:true,person_profiles:"identified_only",persistence:"memory"});'
  ];
  return new Response(lines.join(String.fromCharCode(10)), { headers: { 'Content-Type': 'application/javascript; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
}
