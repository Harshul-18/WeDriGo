// WeDriGo server: one free Cloudflare Worker.
//
//   GET  /config  The app's settings: the three CSV files and the weather API
//                 endpoint, read from Workers KV. Edit them there without a new
//                 app build.
//   POST /ai      Chat request to Groq. The Groq key stays here as a secret and
//                 never ships in the app. (POST / works too, for older builds.)
//
// Both routes need the header X-WeDriGo-Token when the APP_TOKEN secret is set.
// That token ships inside the app, so it only keeps out casual visitors and
// crawlers; it is not a password. The Groq key is the real secret.
//
// Setup steps are in the README, section "Server (Cloudflare Worker)".

const GROQ_URL = 'https://api.groq.com/openai/v1/chat/completions';
const MODEL = 'openai/gpt-oss-20b';
const MAX_TOKENS = 600; // ceiling; the app asks for 220 (text) or 500 (form filling)
const MAX_BODY_BYTES = 16 * 1024;

// KV keys the /config route reads.
const CONFIG_KEYS = {
  thresholdsCsv: 'thresholds.csv',
  sitesCsv: 'sites.csv',
  taskSettingsCsv: 'task_settings.csv',
  weatherEndpoint: 'weather_endpoint',
};

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, X-WeDriGo-Token',
};

function reply(status, body, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8', ...extraHeaders },
  });
}

function allowed(request, env) {
  if (!env.APP_TOKEN) return true;
  return request.headers.get('X-WeDriGo-Token') === env.APP_TOKEN;
}

async function shortHash(text) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(digest).slice(0, 4)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function config(env) {
  if (!env.CONFIG) return reply(500, { error: 'KV namespace CONFIG is not bound' });
  const out = {};
  for (const [field, key] of Object.entries(CONFIG_KEYS)) {
    const value = await env.CONFIG.get(key);
    if (value == null) return reply(500, { error: `KV key "${key}" is missing` });
    out[field] = field === 'weatherEndpoint' ? value.trim() : value;
  }
  out.version = await shortHash(out.thresholdsCsv + out.sitesCsv + out.taskSettingsCsv + out.weatherEndpoint);
  // Phones re-check at most every 5 minutes; edits show up within that time.
  return reply(200, out, { 'Cache-Control': 'private, max-age=300' });
}

async function ai(request, env) {
  if (!env.GROQ_API_KEY) return reply(500, { error: 'GROQ_API_KEY secret is not set' });
  const text = await request.text();
  if (text.length > MAX_BODY_BYTES) return reply(413, { error: 'request too large' });

  let input;
  try {
    input = JSON.parse(text);
  } catch {
    return reply(400, { error: 'invalid JSON' });
  }
  if (!Array.isArray(input.messages) || input.messages.length > 4) {
    return reply(400, { error: 'messages must be a list of at most 4' });
  }

  const upstream = await fetch(GROQ_URL, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${env.GROQ_API_KEY}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      model: MODEL,
      temperature: Math.min(Number(input.temperature) || 0.2, 0.5),
      max_tokens: Math.min(Number(input.max_tokens) || 220, MAX_TOKENS),
      messages: input.messages,
    }),
  });
  return new Response(upstream.body, {
    status: upstream.status,
    headers: { ...CORS, 'Content-Type': 'application/json' },
  });
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') return new Response(null, { headers: CORS });
    if (!allowed(request, env)) return reply(401, { error: 'missing or wrong X-WeDriGo-Token' });

    const path = new URL(request.url).pathname.replace(/\/+$/, '') || '/';
    if (request.method === 'GET' && path === '/config') return config(env);
    if (request.method === 'POST' && (path === '/ai' || path === '/')) return ai(request, env);
    return reply(404, { error: 'unknown route' });
  },
};
