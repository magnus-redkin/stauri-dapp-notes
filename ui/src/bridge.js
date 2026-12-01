/**
 * The bridge to Stauri: one `POST api/call` per plugin function.
 *
 * Same origin: Stauri serves this bundle under `/s/<token>/`, and `api/call`
 * next to it is the only thing this page can reach — the CSP forbids the
 * network, and the token in the path is the session.
 *
 * @param {string} fn - Exported function of the module, or a host function
 *   such as `theme`.
 * @param {unknown} payload - Passed as the function's input, JSON-encoded.
 * @returns {Promise<unknown>} The function's JSON result.
 */
export async function call(fn, payload) {
  const res = await fetch('api/call', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: fn, input: JSON.stringify(payload ?? {}) }),
  });
  const body = await res.json();
  if (!res.ok || (body && body.error)) {
    throw new Error(body && body.error ? body.error : `HTTP ${res.status}`);
  }
  return body;
}
