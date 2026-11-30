import { fileURLToPath } from 'node:url';
import { readConfig } from './config.js';
import { createIdentityProvider } from './oidc.js';
import { connectIdentityProvider, StartupAborted } from './identity-startup.js';
import { buildWebApp } from './app.js';

// A stop request while the identity provider is still awaited ends the wait at once; afterwards it closes the app.
const startup = new AbortController();
let close: (() => Promise<void>) | undefined;
const stop = async () => {
  if (!close) { startup.abort(); return; }
  await close(); process.exit(0);
};
process.on('SIGINT',stop); process.on('SIGTERM',stop);

try {
  const config = readConfig(process.env);
  const identity = await connectIdentityProvider(config, { create: createIdentityProvider, signal: startup.signal,
    log: line => process.stderr.write(line + '\n') });
  const app = await buildWebApp({config,identity,staticRoot:fileURLToPath(new URL('../client',import.meta.url))});
  close = () => app.close();
  if (startup.signal.aborted) { await app.close(); process.exit(0); }
  await app.listen({host:config.host,port:config.port});
  process.stdout.write('Drivy web prêt.\n');
} catch (error) {
  if (error instanceof StartupAborted) {
    process.stdout.write('Arrêt demandé avant la disponibilité du fournisseur d\'identité.\n');
    process.exit(0);
  }
  process.stderr.write('Démarrage web interrompu. Vérifier la configuration privée et la disponibilité des services.\n');
  process.exit(1);
}
