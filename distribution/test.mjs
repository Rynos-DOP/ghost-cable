import assert from 'node:assert/strict';
import worker from './activity.mjs';
const entries=new Map();
const env={ACTIVE:{put:(key,value,opts)=>entries.set(key,opts.expirationTtl)}};
async function ping(body){
  const request=new Request('https://example.org/active',{method:'POST',body,headers:{'Content-Length':String(body.length)}});
  return (await worker.fetch(request,env)).status;
}
assert.equal(await ping('invalid'),400);
const token=crypto.randomUUID();
assert.equal(await ping(token),204);
assert.equal(await ping(token.toUpperCase()),204);
assert.equal(entries.size,1);
assert.equal(await ping(crypto.randomUUID()),204);
assert.equal(entries.size,2);
for(const [key,ttl] of entries){assert.match(key,/^v1:[a-f0-9]{64}$/);assert.equal(ttl,2592000);}
console.log('PASS activity validation, hashing, deduplication and 30-day expiry');
