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
  style.textContent+=`
  body.role-manager{background:radial-gradient(ellipse at top right,#075b9c,#061a35 48%,#06162d);color:#edf7ff;min-height:100vh}
  body.role-manager .topbar{background:#081e39;color:#fff;border-color:#1b486b}
  body.role-manager #appView{display:flex!important;flex-direction:column;gap:10px}
  body.role-manager #appView.hidden{display:none!important}
  body.role-manager #appView>.welcome-row{order:0;color:#eaf6ff}
  body.role-manager #opsDashboard{order:1;margin:0}
  body.role-manager #opsDashboard .ops-hero{position:relative;overflow:hidden;min-height:170px;border:1px solid #247cad;border-radius:18px;background:linear-gradient(115deg,#092e52,#07588d);padding:22px;margin-bottom:14px;display:flex;flex-direction:column;justify-content:center}
  body.role-manager .ops-hero .ops-kicker{color:#6edaff;font-size:12px;letter-spacing:.12em;font-weight:700}
  body.role-manager .ops-hero h2{color:white;margin:8px 0;font-size:clamp(24px,4vw,38px);position:relative}
  body.role-manager .ops-hero p{color:#c5e7fa;margin:0;position:relative}
  body.role-manager .ops-hero svg{position:absolute;right:0;bottom:0;width:43%;height:100%;opacity:.65;pointer-events:none}
  body.role-manager #opsDashboard .ops-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px}
  body.role-manager #opsDashboard button{min-height:100px;border-radius:16px;background:linear-gradient(145deg,#0865ad,#06264c);border:1px solid #32bfff;box-shadow:inset 0 0 16px #1aa5ff33;color:#fff;font-weight:700}
  body.role-manager #opsDashboard .ops-back{min-height:38px;display:inline-flex;padding:8px 16px}
  body.role-manager .panel,body.role-manager .task-card,body.role-manager .summary-card{background:#102942;color:#eaf6ff;border-color:#245375}
  body.role-manager input,body.role-manager select,body.role-manager textarea{background:#0b2036;color:#eef7ff;border-color:#365b78}
  body.role-manager .btn-light,body.role-manager .screen-tab{background:#102d49;color:#e2f5ff;border:1px solid #28577a}
  body.role-manager .screen-tab.active,body.role-manager .btn-primary{background:#0876c9;color:white;border-color:#42c9ff}
  body.role-manager .eyebrow{color:#62d5ff}
  @media(max-width:600px){body.role-manager #opsDashboard .ops-grid{grid-template-columns:repeat(2,minmax(0,1fr))}body.role-manager #opsDashboard .ops-hero{min-height:130px;padding:14px}body.role-manager #opsDashboard button{min-height:78px;font-size:12px}}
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
    dash.innerHTML=(role==="role-manager"?'<div class="ops-hero"><div class="ops-kicker">ĐIỀU HÀNH XƯỞNG</div><h2>Quản lý dịch vụ</h2><p>Theo dõi xe và điều phối kỹ thuật viên</p><svg viewBox="0 0 240 120" aria-hidden="true"><g fill="none" stroke="#48caff" stroke-width="1.5"><path d="M5 100L55 52 100 78 160 20 235 48M20 115L70 75 115 100 175 42 235 70M60 120L105 95 150 115 205 65 240 80"/><circle cx="160" cy="20" r="5"/><circle cx="55" cy="52" r="4"/></g></svg></div>':'')+'<div class="ops-grid"></div>';
    const grid=dash.querySelector(".ops-grid");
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