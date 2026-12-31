/* الرصد الميداني: يفتح بدون إنترنت (يحفظ واجهة التطبيق ومكتبة الاتصال) */
const C='field-v2';
const SHELL=['./','./index.html','./manifest.json','../icon-192.png','../icon-512.png','../apple-touch-icon.png','../lib/leaflet/leaflet.js','../lib/leaflet/leaflet.css','../lib/leaflet/images/marker-icon.png','../lib/leaflet/images/marker-icon-2x.png','../lib/leaflet/images/marker-shadow.png','../lib/leaflet/images/layers.png','https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.49.4/dist/umd/supabase.js'];
self.addEventListener('install',e=>{ e.waitUntil(caches.open(C).then(c=>Promise.all(SHELL.map(u=>c.add(new Request(u,{mode:u.startsWith('http')?'cors':'same-origin'})).catch(()=>{}))))); self.skipWaiting(); });
self.addEventListener('activate',e=>{ e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==C).map(k=>caches.delete(k))))); self.clients.claim(); });
self.addEventListener('fetch',e=>{ const u=new URL(e.request.url);
  if(e.request.method!=='GET' || u.hostname.endsWith('supabase.co')) return; /* طلبات البيانات تروح للسيرفر مباشرة */
  const isShell = u.origin===location.origin || u.hostname==='cdn.jsdelivr.net';
  if(!isShell) return;
  /* الشبكة أولاً (عشان التحديثات توصل)، وإذا ما فيه نت نستخدم المحفوظ */
  e.respondWith(fetch(e.request).then(r=>{ if(r.ok){ const cp=r.clone(); caches.open(C).then(c=>c.put(e.request,cp)); } return r; }).catch(()=>caches.match(e.request,{ignoreSearch:true}).then(r=>r||caches.match('./index.html'))));
});
