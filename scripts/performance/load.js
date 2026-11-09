import http from 'k6/http';
import exec from 'k6/execution';
import { Rate, Trend } from 'k6/metrics';
import { validate, target, validBody, sample } from './core.mjs';

const c = validate(JSON.parse(open(__ENV.QUIPU_CONFIG || '/work/config.json')));
const accounts = c.scenario === 'refunds' ? JSON.parse(open('/secrets/accounts.json')) : [];
if (c.scenario === 'refunds' && (accounts.length !== c.vus || accounts.length > 5))
  throw Error('Se requiere una cuenta sintética distinta por VU');
if (new Set(accounts.map(a => `${a.documentType}:${a.documentNumber}`)).size !== accounts.length)
  throw Error('Las cuentas de los VUs deben ser distintas');
const success = new Rate('quipu_success');
const successfulLatency = new Trend('quipu_success_latency', true);
let authenticated = false;
const totalSeconds = c.warmupSeconds + c.seconds;

export const options = {
  scenarios: { campaign: { executor: 'constant-arrival-rate', rate: c.ratePerMinute,
    timeUnit: '1m', duration: `${totalSeconds}s`, preAllocatedVUs: c.vus, maxVUs: c.vus,
    gracefulStop: '15s' } },
  noCookiesReset: true,
  maxRedirects: 0,
  insecureSkipTLSVerify: false,
  systemTags: ['status', 'method', 'name', 'scenario', 'expected_response'],
  summaryTrendStats: ['count', 'med', 'p(95)', 'p(99)', 'min', 'max'],
  thresholds: {
    'quipu_success{phase:measure}': [{ threshold: 'rate>0.999', abortOnFail: false }],
    dropped_iterations: ['count==0'],
  },
};

function headers() {
  const h = { Accept: 'application/json' };
  if (c.scenario === 'refunds') {
    h.Origin = c.origin;
    if (__ENV.QUIPU_EDGE_SECRET) h['X-Quipu-Edge-Secret'] = __ENV.QUIPU_EDGE_SECRET;
  }
  return h;
}

function authenticate() {
  const account = accounts[exec.vu.idInTest - 1];
  const h = headers();
  const csrf = http.get(`${c.baseUrl}/bff/auth/csrf`, {
    headers: h, timeout: '10s', tags: { name: 'GET /bff/auth/csrf', phase: 'auth' },
  });
  const token = http.cookieJar().cookiesForURL(`${c.baseUrl}/`)['XSRF-TOKEN']?.[0];
  if (csrf.status !== 204 || !token) exec.test.abort('Falló bootstrap CSRF; revisar configuración local');
  h['Content-Type'] = 'application/json';
  h['X-XSRF-TOKEN'] = decodeURIComponent(token);
  const credentials = { documentType: account.documentType,
    documentNumber: account.documentNumber, password: account.password };
  const login = http.post(`${c.baseUrl}/bff/auth/login`, JSON.stringify(credentials), {
    headers: h, timeout: '10s', tags: { name: 'POST /bff/auth/login', phase: 'auth' },
  });
  let session;
  try { session = login.json(); } catch { /* Report no body or personal data. */ }
  if (login.status !== 200 || session?.role !== 'ADMIN' || session.mustChangePassword)
    exec.test.abort('Falló login ADMIN sintético; revisar fixture y credenciales');
  authenticated = true;
}

export default function () {
  if (c.scenario === 'refunds' && !authenticated) authenticate();
  const elapsedMs = exec.instance.currentTestRunDuration;
  const timestamp = new Date().toISOString();
  const phase = elapsedMs < c.warmupSeconds * 1000 ? 'warmup' : 'measure';
  const t = target(c);
  const r = http.get(c.baseUrl + t.path, { headers: headers(), timeout: '10s',
    tags: { name: t.name, phase } });
  let bodyOk = false;
  try { bodyOk = validBody(c.scenario, r.json(), c.expectedTotalCount, c.limit); } catch { /* No body in artifacts. */ }
  const row = sample(c, r, bodyOk, phase, timestamp);
  row.elapsedMs = elapsedMs;
  success.add(row.success, { phase });
  if (row.success) successfulLatency.add(row.latencyMs, { phase });
  console.log(JSON.stringify(row));
}

export function handleSummary(data) {
  return { '/out/summary.json': JSON.stringify(data, null, 2) };
}
