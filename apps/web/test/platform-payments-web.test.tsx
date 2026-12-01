import { randomUUID } from 'node:crypto';
import { createElement } from 'react';
import { renderToString } from 'react-dom/server';
import { describe, expect, it } from 'vitest';
import { RequestFailure } from '../client/protocol.js';
import { useOperationIds } from '../client/portal/platform/use-platform-offers.js';
import { allowedPlatformRequest, type PlatformRequest } from '../server/platform-routes.js';

// R01-T06 (#458) : côté web, un règlement part toujours sous une clé d'opération et la version lue ; une réponse perdue rejoue la même clé.

function operationIds() {
  let captured: ReturnType<typeof useOperationIds> | undefined;
  const Probe = () => { captured = useOperationIds(); return null; };
  renderToString(createElement(Probe));
  return captured!;
}

describe('#458 : clé d’opération d’un règlement', () => {
  const key = 'payment:client:4:{"amount":15000}';

  it('une réponse perdue ou un service indisponible garde la clé : la nouvelle tentative rejoue la même opération', () => {
    const operations = operationIds();
    for (const failure of [new TypeError('Failed to fetch'), new RequestFailure('NETWORK'), new RequestFailure('SERVICE_UNAVAILABLE', 503)]) {
      const first = operations.operationFor(key);
      operations.settle(key, failure);
      expect(operations.operationFor(key)).toBe(first);
    }
  });

  it('un succès, un refus ou un conflit de version libèrent la clé : la saisie suivante est une autre opération', () => {
    const operations = operationIds();
    for (const outcome of [undefined, new RequestFailure('PAYMENT_POSSIBLE_DUPLICATE', 409), new RequestFailure('VERSION_CONFLICT', 412)]) {
      const first = operations.operationFor(key);
      operations.settle(key, outcome);
      expect(operations.operationFor(key)).not.toBe(first);
    }
  });
});

describe('#458 : relais des commandes de règlement', () => {
  const client = randomUUID(), payment = randomUUID(), invoice = randomUUID(), allocation = randomUUID(), regularization = randomUUID();
  const base = `/v1/platform/clients/${client}/payments`;
  const paths = [base, `${base}/${payment}/allocations`, `${base}/${payment}/void`, `${base}/${payment}/correct`, `${base}/${payment}/regularizations`,
    `${base}/${payment}/allocations/${allocation}/release`, `${base}/${payment}/regularizations/${regularization}/cancel`];
  const command = (path: string, patch: Partial<PlatformRequest> = {}): PlatformRequest =>
    ({ method: 'POST', path, idempotencyKey: randomUUID(), ifMatch: '"4"', body: { invoiceId: invoice }, ...patch });

  it('chaque commande passe avec une clé d’opération et la version lue, jamais sans', () => {
    for (const path of paths) {
      expect(allowedPlatformRequest(command(path)), path).toBe(true);
      expect(allowedPlatformRequest(command(path, { idempotencyKey: undefined })), path).toBe(false);
      expect(allowedPlatformRequest(command(path, { ifMatch: undefined })), path).toBe(false);
      expect(allowedPlatformRequest(command(path, { idempotencyKey: 'pas-une-cle' })), path).toBe(false);
      expect(allowedPlatformRequest(command(path, { method: 'PATCH' })), path).toBe(false);
    }
  });

  it('aucune autre route de règlement n’est relayée', () => {
    for (const path of [`${base}/${payment}`, `${base}/${payment}/delete`, `${base}/${payment}/allocations/${allocation}`, `${base}/x/void`,
      `/v1/platform/clients/${client}/payment`, `/v1/schools/${client}/subscription/payments`]) {
      expect(allowedPlatformRequest(command(path)), path).toBe(false);
    }
  });
});
