// 인터넷이 없어도 열리게: 저장해 둔 파일을 먼저 보여 주고, 뒤에서 새 파일로 바꿔 둔다(다음에 열 때 반영)
const P='friend-planner-', C=P+'v3';
const FILES=['./','index.html','manifest.webmanifest','icon.svg','icon-180.png','icon-192.png','icon-512.png'];
self.addEventListener('install',e=>{e.waitUntil(caches.open(C).then(c=>c.addAll(FILES)));self.skipWaiting()});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x.startsWith(P)&&x!==C).map(x=>caches.delete(x)))).then(()=>self.clients.claim()))});
self.addEventListener('fetch',e=>{if(e.request.method!=='GET')return;
  const net=fetch(e.request).then(r=>{if(r.ok||r.type==='opaque'){const cp=r.clone();return caches.open(C).then(c=>c.put(e.request,cp)).then(()=>r)}return r});
  e.waitUntil(net.catch(()=>{}));
  e.respondWith(caches.open(C).then(c=>c.match(e.request)).then(hit=>hit||net).catch(()=>caches.open(C).then(c=>c.match('index.html'))))});
