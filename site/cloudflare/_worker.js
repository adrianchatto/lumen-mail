// Only these published, public files can be requested from the fixed GitHub Pages site.
const origin = 'https://adrianchatto.github.io/lumen-mail/';
const files = new Map([
  ['/', 'text/html'], ['/index.html', 'text/html'],
  ['/style.css', 'text/css'], ['/main.js', 'javascript'], ['/packages.js', 'javascript'],
  ...['icon','stillness','tea','mist','bonsai'].map(name => ['/'+name+'.png','image/png'])
]);
const policies = {
  'Content-Security-Policy': "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
  'Cache-Control': 'public, max-age=0, must-revalidate'
};

function serve(response, method, source) {
  const headers = new Headers(policies);
  headers.set('Content-Type', response.headers.get('content-type') || 'application/octet-stream');
  headers.set('X-Buddha-Source', source);
  return new Response(method === 'HEAD' ? null : response.body, {status:response.status, headers});
}

export default {
  async fetch(request, env) {
    const {pathname} = new URL(request.url);
    const expected = files.get(pathname);
    if (!expected) return env.ASSETS.fetch(request);
    const {method} = request;
    if (!['GET','HEAD'].includes(method)) {
      return new Response('Method not allowed', {status:405, headers:{Allow:'GET, HEAD'}});
    }
    // Never pass viewer query strings, cookies, authorization or request bodies upstream.
    const path = pathname === '/index.html' ? '/' : pathname;
    const controller = new AbortController();
    const timeout = setTimeout(()=>controller.abort(), 5000);
    try {
      const upstream = await fetch(origin + path.slice(1), {
        method, redirect:'manual', signal:controller.signal,
        cf:{cacheEverything:true,cacheTtlByStatus:{'200-299':120,'300-599':0}}
      });
      const type = (upstream.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
      const valid = expected === 'javascript' ? ['application/javascript','text/javascript'].includes(type) : expected === type;
      if (upstream.status === 200 && valid) return serve(upstream, method, 'github-pages');
      await upstream.body?.cancel();
    } catch {
      // A timeout or a transient outage should still leave the last verified site usable.
    } finally {
      clearTimeout(timeout);
    }
    const backup = await env.ASSETS.fetch(new Request(new URL(path, request.url), {method}));
    return serve(backup, method, 'snapshot');
  }
};
