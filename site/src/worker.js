// Serves the static site. Two jobs the asset server doesn't do: send http and www to
// https://spikejam.com, and answer the byte-range requests Safari needs before it will play a video.
export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    // Cloudflare's edge says how the visitor connected; `wrangler dev` is plain http and sends no such header.
    const insecure = request.headers.get('CF-Visitor')?.includes('"http"');
    if (insecure || url.hostname === 'www.spikejam.com') {
      url.hostname = 'spikejam.com';
      url.protocol = 'https:';
      return Response.redirect(url.toString(), 301);
    }
    const asset = await env.ASSETS.fetch(request);
    const range = request.headers.get('Range');
    if (!range || request.method !== 'GET' || asset.status !== 200 || !url.pathname.startsWith('/video/')) return asset;

    // The edge cache answers ranges by itself, without the Worker holding 16 MB per viewer. The ETag in
    // the key means a new deploy never serves an old video.
    const key = `${url.origin}${url.pathname}?etag=${encodeURIComponent(asset.headers.get('ETag'))}`;
    const cached = await caches.default.match(new Request(key, { headers: { Range: range } }));
    if (cached) {
      await asset.body.cancel();
      return cached;
    }
    const body = await asset.arrayBuffer();
    const headers = new Headers(asset.headers);
    headers.set('Accept-Ranges', 'bytes');
    headers.set('Content-Length', String(body.byteLength));
    ctx.waitUntil(caches.default.put(key, new Response(body, { headers })));
    return slice(body, range, headers);
  },
};

function slice(body, range, headers) {
  const size = body.byteLength;
  const [, from, to] = /^bytes=(\d*)-(\d*)$/.exec(range) ?? [];
  if (!from && !to) return new Response(body, { headers });
  const start = from ? Number(from) : Math.max(0, size - Number(to));
  const end = from && to ? Math.min(Number(to), size - 1) : size - 1;
  if (start > end) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${size}` } });
  headers.set('Content-Range', `bytes ${start}-${end}/${size}`);
  headers.set('Content-Length', String(end - start + 1));
  return new Response(new Uint8Array(body, start, end - start + 1), { status: 206, headers });
}
