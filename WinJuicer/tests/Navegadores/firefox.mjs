// Firefox as installed, through geckodriver's own HTTP interface: what about:policies says of the rules, and what
// happens to a page of a blocked site. Run by Test-Navegadores.ps1. Prints { active, errors, site }.
import { spawn, spawnSync } from 'node:child_process';

const [driver, exe, url] = process.argv.slice(2);
const port = 4457;
const base = `http://127.0.0.1:${port}`;
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

async function call(method, path, body) {
  const r = await fetch(base + path, { method, body: body ? JSON.stringify(body) : undefined, headers: { 'content-type': 'application/json' }, signal: AbortSignal.timeout(60000) });
  const j = await r.json();
  if (!r.ok) throw new Error(`${j.value?.error}: ${j.value?.message}`);
  return j.value;
}

// Recent ones only let pages of the browser itself be read when it is asked for.
const help = String(spawnSync(driver, ['--help']).stdout);
const child = spawn(driver, ['--port', String(port), ...(help.includes('--allow-system-access') ? ['--allow-system-access'] : [])], { stdio: 'ignore' });
let session = '';
try {
  for (let i = 0; ; i++) {
    try { await call('GET', '/status'); break; } catch (e) { if (i >= 30) throw e; await wait(500); }
  }
  session = (await call('POST', '/session', { capabilities: { alwaysMatch: { 'moz:firefoxOptions': { binary: exe, args: ['-headless'] } } } })).sessionId;
  const at = `/session/${session}`;
  const read = async (id) => (await call('POST', `${at}/execute/sync`, {
    script: 'const e = document.getElementById(arguments[0]); return e ? e.textContent.replace(/\\s+/g, " ").trim() : "";', args: [id],
  })) || '';
  await call('POST', `${at}/url`, { url: 'about:policies' });
  await wait(2000);
  const out = { active: await read('activeContent'), errors: await read('errorsContent') };
  // A blocked page comes back as an error with the address of Firefox's own page in it.
  try {
    await call('POST', `${at}/url`, { url });
    out.site = 'cargó ' + await call('GET', `${at}/url`);
  } catch (e) {
    out.site = String(e.message).split('\n')[0].slice(0, 300);
  }
  console.log(JSON.stringify(out));
} catch (e) {
  console.error(String(e.message));
  process.exitCode = 1;
} finally {
  if (session) await call('DELETE', `/session/${session}`).catch(() => {});
  child.kill();
}
