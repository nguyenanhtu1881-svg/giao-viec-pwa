const CACHE="giao-viec-pwa-v62";
const CORE=["./","./index.html","./styles.css","./app.js","./role-workspaces.js","./warehouse-screen-overrides.js","./retail-quotes.js","./manifest.webmanifest","./icon.svg"];

self.addEventListener("install",event=>{
  event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(CORE)).then(()=>self.skipWaiting()));
});

self.addEventListener("activate",event=>{
  event.waitUntil(
    caches.keys()
      .then(keys=>Promise.all(keys.filter(key=>key.startsWith("giao-viec-pwa-")&&key!==CACHE).map(key=>caches.delete(key))))
      .then(()=>self.clients.claim())
  );
});

// Network-first prevents connected users from being pinned to stale app.js or CSS.
// The last successful response remains available for offline use.
self.addEventListener("fetch",event=>{
  const request=event.request;
  const url=new URL(request.url);
  const scope=new URL(self.registration.scope);
  // Cache only the app shell, never arbitrary same-origin responses.
  const shellUrls=CORE.map(path=>new URL(path,scope).href);
  const shellUrl=new URL(url); shellUrl.search="";
  if(request.method!=="GET"||url.origin!==scope.origin||!shellUrls.includes(shellUrl.href))return;
  event.respondWith((async()=>{
    try{
      const response=await fetch(request,{cache:"no-cache"});
      if(response&&response.ok){
        const cache=await caches.open(CACHE);
        await cache.put(request,response.clone());
      }
      return response;
    }catch(error){
      const cached=await caches.match(request)||await caches.match(shellUrl.href);
      if(cached)return cached;
      if(request.mode==="navigate"){
        const fallback=await caches.match("./index.html");
        if(fallback)return fallback;
      }
      throw error;
    }
  })());
});

self.addEventListener("push",event=>{
  let data={};
  try{data=event.data?.json()||{}}catch{}
  event.waitUntil(self.registration.showNotification(data.title||"Giao Việc",{
    body:data.body||"Bạn có phân công mới.",
    icon:"./icon.svg",
    badge:"./icon.svg",
    data:{url:data.url||"./"}
  }));
});

self.addEventListener("notificationclick",event=>{
  event.notification.close();
  let target=self.registration.scope;
  try{
    const candidate=new URL(event.notification.data?.url||"./",self.registration.scope);
    if(candidate.origin===new URL(self.registration.scope).origin&&candidate.href.startsWith(self.registration.scope))target=candidate.href;
  }catch{}
  event.waitUntil(clients.matchAll({type:"window",includeUncontrolled:true}).then(windows=>{
    const existing=windows.find(client=>client.url.startsWith(self.registration.scope));
    if(!existing)return clients.openWindow(target);
    return (async()=>{
      // A notification can point to a specific vehicle or task. Reuse the
      // current app window, but navigate it before bringing it to the front.
      try{
        if(typeof existing.navigate==="function")await existing.navigate(target);
      }catch(error){
        // A failed navigation must not prevent the user from reaching the app.
      }
      return existing.focus();
    })();
  }));
});
