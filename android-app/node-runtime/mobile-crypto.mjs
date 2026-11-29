import { connect } from 'node:net';

let endpoint;

export function configureCryptoBridge({ port, token }) {
  endpoint = { port: Number(port), token };
}

export function cryptoRequest(operation, value = '') {
  if (!endpoint?.port || !endpoint.token) throw new Error('The Android credential store is not ready.');
  return new Promise((resolve, reject) => {
    const socket = connect({ host: '127.0.0.1', port: endpoint.port });
    let response = '';
    let settled = false;
    const finish = (error, result) => {
      if (settled) return;
      settled = true;
      socket.destroy();
      if (error) reject(error);
      else resolve(result);
    };
    socket.setTimeout(15_000, () => finish(new Error('Credential storage timed out.')));
    socket.on('connect', () => socket.write(`${JSON.stringify({ token: endpoint.token, operation, value })}\n`));
    socket.on('data', chunk => {
      response += chunk.toString('utf8');
      if (response.length > 16_000_000) return finish(new Error('Credential storage response was too large.'));
      const newline = response.indexOf('\n');
      if (newline < 0) return;
      try {
        const result = JSON.parse(response.slice(0, newline));
        if (!result.ok || typeof result.value !== 'string') throw new Error('Credential storage failed.');
        finish(undefined, result.value);
      } catch (error) {
        finish(error);
      }
    });
    socket.on('error', () => finish(new Error('Android credential storage is unavailable.')));
  });
}

export async function encryptSession(plainText) {
  return cryptoRequest('encrypt', plainText);
}

export async function decryptSession(cipherText) {
  return cryptoRequest('decrypt', cipherText);
}

export async function clearSessionKey() {
  return cryptoRequest('clear');
}
