export default {
  async fetch(request,env) {
    if(new URL(request.url).pathname!='/active')return env.ASSETS.fetch(request);
    if(request.method!=='POST')return new Response(null,{status:405});
    if(request.headers.get('Content-Length')!=='36')return new Response(null,{status:400});
    const id=await request.text();
    if(!/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(id))
      return new Response(null,{status:400});
    const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(id.toLowerCase()));
    const key='v1:'+Array.from(new Uint8Array(hash),n=>n.toString(16).padStart(2,'0')).join('');
    await env.ACTIVE.put(key,'1',{expirationTtl:30*86400});
    return new Response(null,{status:204});
  }
};
