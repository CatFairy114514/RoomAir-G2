function unpack(buffer) {
  const view = new DataView(buffer);
  let at = 0;
  function byte() { return view.getUint8(at++); }
  function item(tag) {
    const type = byte();
    if (type === 0xc0) return null;
    if (type !== tag) throw Error('type');
    const n = tag === 0xca ? view.getFloat32(at) : view.getUint32(at);
    at += 4;
    if (!Number.isFinite(n)) throw Error('value');
    return n;
  }
  if (byte() !== 0x9e || byte() !== 1) throw Error('version');
  const sampled = item(0xce);
  const values = Array.from({length:6}, () => item(0xca));
  const ages = Array.from({length:6}, () => item(0xce));
  if (sampled === null || at !== buffer.byteLength) throw Error('shape');
  const min = [-100,0,0,0,0,0], max = [200,100,10000,65535,65535,65535];
  for (let i = 0; i < 6; ++i) {
    const v = values[i], a = ages[i];
    if ((v === null) !== (a === null) ||
        (v !== null && (v < min[i] || v > max[i] || a >= 3600000))) throw Error('range');
  }
  return [Math.floor(sampled / 60),sampled,...values,JSON.stringify(ages)];
}

const noStore = {'Cache-Control':'private, no-store', 'X-Content-Type-Options':'nosniff'};
const empty = status => new Response(null,{status,headers:noStore});
const json = data => Response.json(data,{headers:noStore});
const columns = 'minute,sampled,temperature,humidity,co2,pm25,pm10,tvoc,age_ms';
const encoder = new TextEncoder();
const valid = s => typeof s==='string' && /^[a-f0-9]{64}$/.test(s);
async function proof(request) {
  const m=/^Bearer ([a-f0-9]{64})$/.exec(request.headers.get('Authorization')||'');
  if (!m) return '';
  const digest=await crypto.subtle.digest('SHA-256',encoder.encode(m[1]));
  return Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('');
}
function same(a,b) {
  return valid(a) && valid(b) && crypto.subtle.timingSafeEqual(encoder.encode(a),encoder.encode(b));
}
const routes=new Map([
  ['GET /v1/status','reader'], ['GET /v1/latest','reader'], ['GET /v1/history','reader'],
  ['POST /v1/bind','owner'], ['POST /v1/check','owner'], ['POST /v1/rotate','owner'],
  ['POST /v1/sample','device']
]);
async function handle(req,env) {
  const url=new URL(req.url);
  const role=routes.get(req.method+' '+url.pathname);
  if (!role || url.protocol!=='https:') return empty(404);
  if (!valid(env.READ_SHA) || !valid(env.PAIR_SHA) || env.READ_SHA===env.PAIR_SHA || !env.DB) return empty(503);
  if (url.pathname!=='/v1/history' && url.search) return empty(400);
  const key=await proof(req);
  if (!key || (role==='reader' && !same(key,env.READ_SHA)) ||
      (role==='owner' && !same(key,env.PAIR_SHA))) return empty(401);
  // Rate-limit before the D1 lookup. No IPs or bearer tokens enter the database.
  // Use separate buckets so a download never starves the device.
  if (!env.AIR_RATE) return empty(503);
  const origin=role==='device'?(req.headers.get('CF-Connecting-IP')||'local'):role;
  if (!(await env.AIR_RATE.limit({key:'roomair:'+role+':'+origin})).success) return empty(429);
  const config=await env.DB.prepare('SELECT source,writer FROM installation WHERE id=1').first();
  if (!config || !/^[0-9a-f]{32}$/.test(config.source)) return empty(503);
  const {source,writer}=config;
  if (role==='device' && !same(key,writer)) return empty(401);
  if (url.pathname==='/v1/status') {
    return json({v:1,source,paired:valid(writer),utc:Math.floor(Date.now()/1000)});
  }
  if (url.pathname==='/v1/bind') {
    if (req.headers.get('Content-Type')!=='text/plain' || req.headers.get('Content-Length')!=='64') return empty(400);
    const next=await req.text();
    if (!valid(next) || same(next,env.READ_SHA) || same(next,env.PAIR_SHA)) return empty(400);
    // Only the owner may bind a device, never overwrite an existing binding.
    const v=await env.DB.prepare('UPDATE installation SET writer=? WHERE id=1 AND writer IS NULL').bind(next).run();
    if (!v.success) return empty(503);
    const bound=await env.DB.prepare('SELECT writer FROM installation WHERE id=1').first('writer');
    return empty(same(bound,next)?204:409);
  }
  if (url.pathname==='/v1/rotate') {
    if (req.headers.get('Content-Type')!=='text/plain' || req.headers.get('Content-Length')!=='129') return empty(400);
    const fields=(await req.text()).split('\n');
    const [previous,next]=fields;
    if (fields.length!==2 || !valid(previous) || !valid(next) || same(previous,next) ||
        same(next,env.READ_SHA) || same(next,env.PAIR_SHA)) return empty(400);
    if (!same(writer,previous) && !same(writer,next)) return empty(409);
    const v=await env.DB.prepare('UPDATE installation SET writer=? WHERE id=1 AND writer=?')
      .bind(next,previous).run();
    if (!v.success) return empty(503);
    const bound=await env.DB.prepare('SELECT writer FROM installation WHERE id=1').first('writer');
    return empty(same(bound,next)?204:409);
  }
  if (role==='reader') {
    if (url.pathname==='/v1/latest') {
      const row=await env.DB.prepare('SELECT * FROM samples ORDER BY minute DESC LIMIT 1').first();
      return json({source,row});
    }
    const cursor=url.searchParams.get('after')??'0';
    if (!/^(0|[1-9]\d{0,14})$/.test(cursor) || [...url.searchParams].some(([k])=>k!=='after') ||
        url.searchParams.getAll('after').length>1) return empty(400);
    const {results}=await env.DB.prepare('SELECT * FROM samples WHERE seq>? ORDER BY seq LIMIT 500')
      .bind(Number(cursor)).all();
    return json({source,rows:results,next:results.at(-1)?.seq??Number(cursor)});
  }
  if (req.headers.get('Content-Type')!=='application/msgpack' || req.headers.has('Content-Encoding')) return empty(415);
  const len=Number(req.headers.get('Content-Length'));
  if (!Number.isInteger(len) || len<19 || len>67) return empty(413);
  let row;
  try {
    const body=await req.arrayBuffer();
    if (body.byteLength!==len) return empty(400);
    row=unpack(body);
  } catch {return empty(400);}
  const now=Math.floor(Date.now()/1000);
  if (row[1]<now-7200 || row[1]>now+120) return empty(422);
  if (url.pathname==='/v1/check') {
    if (row.slice(2,8).some(v=>v!==null)) return empty(400);
    const v=await env.DB.prepare('INSERT OR REPLACE INTO probe(id,utc) VALUES(1,?) RETURNING utc')
      .bind(row[1]).first('utc');
    return empty(v===row[1]?204:503);
  }
  const inserted=await env.DB.prepare(
    'INSERT INTO samples ('+columns+') VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(minute) DO NOTHING'
  ).bind(...row).run();
  if (!inserted.success) return empty(503);
  if (!inserted.meta.changes) {
    const old=await env.DB.prepare('SELECT '+columns+' FROM samples WHERE minute=?').bind(row[0]).first();
    if (!old) return empty(503);
    if (!columns.split(',').every((k,i)=>old[k]===row[i])) return empty(409);
  }
  return empty(204);
}
export default {
  async fetch(req,env) {
    try {return await handle(req,env);}
    catch {return empty(503);}
  }
};
