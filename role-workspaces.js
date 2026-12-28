/* Role landing pages. Existing role-specific sections and permission checks remain authoritative. */
(() => {
  "use strict";
  const app=document.getElementById("appView");
  if(!app)return;
  const style=document.createElement("style");
  style.textContent=`
  body.ops-home #appView > :not(.welcome-row):not(#opsDashboard){display:none!important}
  body.ops-page #appView > :not(.welcome-row):not(#opsDashboard):not(.ops-visible){display:none!important}
  body.ops-page #appView > .ops-visible:not(.hidden){display:block!important}
  body.ops-page #appView > #vehicleScreenNav.ops-visible:not(.hidden){display:grid!important}
  body.ops-page #opsDashboard .ops-grid,body.ops-home #opsDashboard .ops-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}
  #opsDashboard{margin:12px 0;color:#eaf6ff}
  #opsDashboard button{font:inherit;cursor:pointer;color:#fff;border:1px solid #39bfff;background:linear-gradient(145deg,#0868ad,#06294e);border-radius:15px;padding:14px 8px;min-height:86px;display:flex;align-items:center;justify-content:center;flex-direction:column;gap:5px}
  #opsDashboard button:focus-visible{outline:3px solid #7de5ff}
  #opsDashboard button span{font-size:24px}
  #opsDashboard .ops-back{min-height:36px;padding:6px 14px;display:inline-flex;margin-bottom:10px}
  @media(max-width:600px){#opsDashboard .ops-grid{grid-template-columns:repeat(2,minmax(0,1fr))}}
  `;
  document.head.append(style);
  const dash=document.createElement("section");dash.id="opsDashboard";app.insertBefore(dash,app.querySelector(".welcome-row").nextSibling);
  const roles={
    "role-manager":[["queue","▣","Xe mới tiếp nhận"],["doing","⚙","Xe đang sửa"],["completed","✓","Xe hoàn thành"],["technicians","♙","Điều phối KTV"]],
    "role-technician":[["doing","⚙","Xe của tôi"],["completed","✓","Đã hoàn thành"]],
    "role-warehouse":[["pending","▣","Xe tiếp nhận"],["completed","✓","Xe hoàn thành"]],
    "role-parts-clerk":[["pending","▣","Phụ tùng cần mua"],["awaiting","◷","Chờ xác nhận"],["purchased","✓","Đã mua hàng"],["retail","▤","Báo giá bán lẻ"]]
  };
  let role="",page="";
  const sections=["vehicleScreenNav","intakeHistorySection","technicianSection","partsClerkSection","passwordSection"];
  function reset(){
    document.body.classList.remove("ops-home","ops-page");
    sections.forEach(id=>document.getElementById(id)?.classList.remove("ops-visible"));
  }
  function home(){
    reset();page="";document.body.classList.add("ops-home");
    dash.innerHTML='<div class="ops-grid"></div>';
    const grid=dash.firstElementChild;
    [...roles[role],["password","⚿","Đổi mật khẩu"]].forEach(([id,icon,label])=>{
      const b=document.createElement("button");b.type="button";
      const s=document.createElement("span");s.textContent=icon;b.append(s,document.createTextNode(label));
      b.addEventListener("click",()=>open(id));grid.append(b);
    });
  }
  function open(id){
    reset();page=id;document.body.classList.add("ops-page");
    dash.innerHTML='<button type="button" class="ops-back">← Trang chủ</button>';
    dash.firstElementChild.addEventListener("click",home);
    const show=id=>document.getElementById(id)?.classList.add("ops-visible");
    const click=(selector)=>{const el=document.querySelector(selector);if(el)el.click();};
    if(id==="password"){show("passwordSection");return;}
    if(role==="role-manager"){
      show("vehicleScreenNav");show("intakeHistorySection");
      click('[data-intake-screen="'+id+'"]');
      if(id==="technicians")document.getElementById("intakeHistorySection")?.classList.remove("ops-visible");
    }else if(role==="role-technician"){
      show("technicianSection");click('[data-tech-tab="'+id+'"]');
    }else if(role==="role-warehouse"){
      show("intakeHistorySection");click('[data-warehouse-tab="'+id+'"]');
    }else if(role==="role-parts-clerk"){
      show("partsClerkSection");
      if(id==="retail"){const d=document.getElementById("retailClerkDetails");if(d&&!d.open)d.querySelector("summary")?.click();}
      else click('[data-parts-tab="'+id+'"]');
    }
  }
  function sync(){
    const next=Object.keys(roles).find(r=>document.body.classList.contains(r))||"";
    const ready=next&&!app.classList.contains("hidden")&&!document.getElementById("welcomeTitle")?.textContent.includes("cần đổi mật khẩu");
    if(!ready){if(role){reset();role="";page="";dash.innerHTML="";}return;}
    if(role!==next){role=next;home();}
  }
  new MutationObserver(sync).observe(document.body,{attributes:true,attributeFilter:["class"]});
  new MutationObserver(sync).observe(app,{attributes:true,attributeFilter:["class"]});
  new MutationObserver(sync).observe(document.getElementById("welcomeTitle"),{childList:true,subtree:true,characterData:true});
  sync();
})();