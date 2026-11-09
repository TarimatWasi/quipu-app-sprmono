import http from 'node:http';
import { writeFileSync, appendFileSync, renameSync } from 'node:fs';
import { gunzipSync } from 'node:zlib';

// TAR-336: isolated test sink, no forwarding, logging exporter or tracing backend.
let sequence = 0;
http.createServer((request, response) => {
  if (request.method !== 'POST' || request.url !== '/v1/metrics') {
    response.writeHead(404).end();
    return;
  }
  const chunks = [];
  let bytes = 0;
  request.on('data', chunk => {
    bytes += chunk.length;
    if (bytes > 20 * 1024 * 1024) request.destroy();
    else chunks.push(chunk);
  });
  request.on('end', () => {
    let payload = Buffer.concat(chunks);
    if (request.headers['content-encoding'] === 'gzip') payload = gunzipSync(payload);
    const destination = `/out/metrics-${++sequence}.pb`;
    writeFileSync(`${destination}.tmp`, payload);
    renameSync(`${destination}.tmp`, destination);
    appendFileSync('/out/exports.ndjson', JSON.stringify({
      timestamp: new Date().toISOString(), sequence, bytes: payload.length,
    }) + '\n');
    response.writeHead(200, { 'Content-Type': 'application/x-protobuf' }).end();
  });
}).listen(4318, '0.0.0.0');
