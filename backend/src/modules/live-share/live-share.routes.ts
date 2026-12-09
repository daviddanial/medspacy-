import { Router, type Response } from 'express';
import rateLimit from 'express-rate-limit';
import { randomBytes } from 'node:crypto';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission, requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { activeShares, createShare, publicView, revokeShare } from './live-share.service.js';

/** Authenticated: create / list / stop shares (mounted at /api/v1/gps/live-shares). */
export const liveShareRouter = Router();
liveShareRouter.post('/', requireAnyPermission(P.GPS_LIVE_READ, P.GPS_SELF_REPORT),
  validate({ body: z.object({ vehicleId: z.string().uuid().optional(), jobId: z.string().uuid().optional(), minutes: z.number().int().min(15).max(1440).optional(), untilJobEnds: z.boolean().optional() })
    .refine((b) => b.vehicleId || b.jobId, { message: 'vehicleId or jobId is required' }) }),
  async (req, res, next) => { try { res.status(201).json(await createShare(req, req.body)); } catch (e) { next(e); } });
liveShareRouter.get('/', requirePermission(P.GPS_LIVE_READ), async (_req, res, next) => { try { res.json(await activeShares()); } catch (e) { next(e); } });
liveShareRouter.post('/:id/revoke', requireAnyPermission(P.GPS_LIVE_READ, P.GPS_SELF_REPORT), validate({ params: z.object({ id: z.string().uuid() }) }),
  async (req, res, next) => { try { await revokeShare(req, req.params.id!); res.status(204).end(); } catch (e) { next(e); } });

/** Public JSON (no login; the token IS the permission): /api/v1/public/live/:token */
export const publicLiveRouter = Router();
publicLiveRouter.use(rateLimit({ windowMs: 60_000, limit: 40, standardHeaders: true, legacyHeaders: false }));
const Token = z.object({ token: z.string().regex(/^[A-Za-z0-9_-]{40,60}$/) });
publicLiveRouter.get('/live/:token', validate({ params: Token }), async (req, res, next) => {
  try {
    const v = await publicView(req.params.token!);
    res.setHeader('Cache-Control', 'no-store');
    res.status(v.ended ? 410 : 200).json(v);
  } catch (e) { next(e); }
});

/** The page someone opens from Telegram / SMS: GET /t/:token — a map that follows the truck. */
export function livePage(res: Response, token: string) {
  const nonce = randomBytes(16).toString('base64');
  const tiles = process.env.MAP_TILE_URL ?? 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  const tileHost = new URL(tiles.replace(/\{[a-z]\}/g, 'a')).origin.replace('//a.', '//*.');
  res.setHeader('Content-Security-Policy', `default-src 'self'; script-src 'self' 'nonce-${nonce}'; style-src 'self' 'unsafe-inline'; img-src 'self' data: ${tileHost}; connect-src 'self'; frame-ancestors 'none'`);
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.type('html').send(`<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Live location</title><meta name="robots" content="noindex">
<link rel="stylesheet" href="/static/leaflet/leaflet.css">
<style>html,body,#map{height:100%;margin:0}body{font-family:system-ui,sans-serif}
#bar{position:absolute;z-index:1000;top:10px;left:10px;right:10px;background:#fff;border-radius:12px;padding:10px 14px;box-shadow:0 2px 8px #0003}
#bar b{display:block;font-size:16px}#bar small{color:#555}#follow{position:absolute;z-index:1000;bottom:24px;right:12px;padding:10px 14px;border-radius:20px;border:0;background:#26405A;color:#fff;font-size:14px}
.truck{position:relative;width:56px;height:56px}
.truck .pulse{position:absolute;left:50%;top:50%;width:30px;height:30px;margin:-15px 0 0 -15px;border-radius:50%;background:#EB5529;animation:pulse 1.6s ease-out infinite}
.truck .badge{position:absolute;left:50%;top:50%;width:36px;height:36px;margin:-18px 0 0 -18px;border-radius:50%;background:#EB5529;border:3px solid #fff;box-shadow:0 1px 4px #0005;display:flex;align-items:center;justify-content:center;box-sizing:border-box}
.truck svg{width:20px;height:20px;fill:#fff;transition:transform .6s ease}
.truck.stale .badge{background:#757575}.truck.stale .pulse{display:none}
@keyframes pulse{0%{transform:scale(.8);opacity:.5}100%{transform:scale(2);opacity:0}}
@media (prefers-reduced-motion:reduce){.truck .pulse{display:none}.truck svg{transition:none}}</style></head>
<body><div id="map"></div><div id="bar"><b id="t">Loading…</b><small id="s"></small></div><button id="follow">Following ✓</button>
<script src="/static/leaflet/leaflet.js"></script>
<script nonce="${nonce}">
const T=${JSON.stringify(token)};const map=L.map('map',{zoomControl:false}).setView([9.0192,38.7525],13);
L.tileLayer(${JSON.stringify(tiles)},{maxZoom:19,attribution:'&copy; OpenStreetMap'}).addTo(map);
let marker=null,line=L.polyline([],{color:'#26405A',weight:4,opacity:.7}).addTo(map),follow=true,timer=null;
// Fix 08 (D.4): a truck that glides to each new fix, faces the way it drives, and pulses while live
const still=window.matchMedia('(prefers-reduced-motion: reduce)').matches;
const TRUCK='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 8h-3V4H3c-1.1 0-2 .9-2 2v11h2c0 1.66 1.34 3 3 3s3-1.34 3-3h6c0 1.66 1.34 3 3 3s3-1.34 3-3h2v-5l-3-4zM6 18.5c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm13.5-9 1.96 2.5H17V9.5h2.5zm-1.5 9c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5z"/></svg>';
const rad=d=>d*Math.PI/180;
const bearing=(a,b)=>{const y=Math.sin(rad(b[1]-a[1]))*Math.cos(rad(b[0])),x=Math.cos(rad(a[0]))*Math.sin(rad(b[0]))-Math.sin(rad(a[0]))*Math.cos(rad(b[0]))*Math.cos(rad(b[1]-a[1]));return (Math.atan2(y,x)*180/Math.PI+360)%360;};
const metres=(a,b)=>map.distance(a,b);
function face(h){if(h==null||!marker)return;const svg=marker.getElement()&&marker.getElement().querySelector('svg');if(!svg)return;
  const west=h>180;svg.style.transform='rotate('+((west?h+180:h)-90)+'deg)'+(west?' scaleX(-1)':'');}
let anim=null;
function glide(to){const from=marker.getLatLng();const a=[from.lat,from.lng];if(still||metres(a,to)<1){marker.setLatLng(to);return;}
  const t0=performance.now();cancelAnimationFrame(anim);
  const step=now=>{const k=Math.min(1,(now-t0)/1000),e=1-Math.pow(1-k,3);marker.setLatLng([a[0]+(to[0]-a[0])*e,a[1]+(to[1]-a[1])*e]);if(k<1)anim=requestAnimationFrame(step);};
  anim=requestAnimationFrame(step);}
const btn=document.getElementById('follow');btn.onclick=()=>{follow=!follow;btn.textContent=follow?'Following ✓':'Follow truck';};
map.on('dragstart',()=>{follow=false;btn.textContent='Follow truck';});
const ago=s=>s<60?s+' s ago':s<3600?Math.round(s/60)+' min ago':Math.round(s/3600)+' h ago';
async function tick(){try{const r=await fetch('/api/v1/public/live/'+encodeURIComponent(T),{cache:'no-store'});const v=await r.json();
if(v.ended||r.status===410){document.getElementById('t').textContent='Live location ended';document.getElementById('s').textContent=v.company||'';clearInterval(timer);return;}
document.getElementById('t').textContent=(v.vehicle.name+' · '+v.vehicle.registration)+(v.job?' · '+v.job.number:'');
if(v.position){const p=[v.position.lat,v.position.lng];const sec=Math.max(0,Math.round((Date.now()-new Date(v.position.at))/1000));
document.getElementById('s').textContent=(v.stale?'Signal lost · last seen ':'Updated ')+ago(sec)+(v.position.speedKmh!=null?' · '+Math.round(v.position.speedKmh)+' km/h':'')+' · until '+new Date(v.expiresAt).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit'});
if(!marker){marker=L.marker(p,{title:v.vehicle.registration,icon:L.divIcon({className:'',html:'<div class="truck"><div class="pulse"></div><div class="badge">'+TRUCK+'</div></div>',iconSize:[56,56],iconAnchor:[28,28]})}).addTo(map);map.setView(p,16);
  const t=v.trail;if(t.length>1)face(bearing(t[t.length-2],t[t.length-1]));}
else{const c=marker.getLatLng(),here=[c.lat,c.lng];if(v.position.heading!=null)face(v.position.heading);else if(metres(here,p)>=8)face(bearing(here,p));glide(p);}
marker.getElement()&&marker.getElement().querySelector('.truck').classList.toggle('stale',!!v.stale);
line.setLatLngs(v.trail);if(follow)map.panTo(p,{animate:true});}else{document.getElementById('s').textContent='Waiting for the first position…';}}catch(e){document.getElementById('s').textContent='Reconnecting…';}}
tick();timer=setInterval(tick,5000);
</script></body></html>`);
}
