export function validate(c) {
  if (c.expectedTotalCount !== undefined && (!Number.isInteger(c.expectedTotalCount) || c.expectedTotalCount < 0))
    throw Error('Conteo esperado inválido');
  if (!['smoke', 'refunds'].includes(c.scenario)) throw Error('Escenario no soportado');
  if (!/^https?:\/\/(api|localhost|127\.0\.0\.1|host\.docker\.internal)(:\d{1,5})?$/.test(c.baseUrl))
    throw Error('El destino debe ser local y sin credenciales, ruta ni query');
  if (c.scenario === 'refunds' && !c.baseUrl.startsWith('https://'))
    throw Error('La sesión con cookie Secure requiere HTTPS y certificado confiable');
  if (!Number.isInteger(c.ratePerMinute) || c.ratePerMinute < 1 || c.ratePerMinute > 30)
    throw Error('La primera versión admite 1–30 llegadas/min por origen');
  if (!Number.isInteger(c.vus) || c.vus < 1 || c.vus > 5) throw Error('VUs debe estar entre 1 y 5');
  if (!Number.isInteger(c.seconds) || c.seconds < 1 || c.seconds > 3600) throw Error('Duración inválida');
  if (!Number.isInteger(c.warmupSeconds) || c.warmupSeconds < 0 || c.warmupSeconds > 3600)
    throw Error('Warm-up inválido');
  if (c.scenario === 'refunds') {
    if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(c.month)) throw Error('Mes inválido');
    if (![1, 20, 100].includes(c.limit)) throw Error('Límite inválido');
    if (typeof c.origin !== 'string' || !/^https:\/\/[a-z0-9.-]+(:\d+)?$/.test(c.origin))
      throw Error('Origen HTTPS requerido');
  }
  return c;
}

export function target(c) {
  return c.scenario === 'smoke'
    ? { path: '/actuator/health', name: 'GET /actuator/health', expected: 200 }
    : { path: `/bff/admin/refunds?month=${c.month}&limit=${c.limit}`,
        name: 'GET /bff/admin/refunds', expected: 200 };
}

export function validBody(scenario, body, expectedTotalCount, limit) {
  if (scenario === 'smoke') return body?.status === 'UP';
  const shape = Array.isArray(body?.content) && Number.isInteger(body?.totalCount)
    && body.totalCount >= 0 && (body.nextCursor === null || typeof body.nextCursor === 'string');
  if (!shape || expectedTotalCount === undefined) return shape;
  return body.totalCount === expectedTotalCount && body.content.length === Math.min(limit, expectedTotalCount)
    && (expectedTotalCount > limit ? typeof body.nextCursor === 'string' : body.nextCursor === null);
}

export function sample(c, r, bodyOk, phase, timestamp = new Date().toISOString()) {
  // Explicit allowlist: never copy body, headers, cookies, URL, IDs or error text.
  return { timestamp, phase, scenario: c.scenario,
    route: target(c).name, method: 'GET', size: c.scenario === 'refunds' ? c.limit : 0,
    expectedStatus: 200, status: r.status, latencyMs: r.timings.duration,
    ttfbMs: r.timings.waiting, success: r.status === 200 && bodyOk };
}
