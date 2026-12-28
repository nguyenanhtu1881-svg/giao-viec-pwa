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
  body.role-manager,body.role-admin{background:radial-gradient(ellipse at top right,#075b9c,#061a35 48%,#06162d);color:#edf7ff;min-height:100vh}
  body.role-manager .topbar,body.role-admin .topbar{background:#081e39;color:#fff;border-color:#1b486b}
  body.role-manager #appView,body.role-admin #appView{display:flex!important;flex-direction:column;gap:10px}
  body.role-manager #appView.hidden,body.role-admin #appView.hidden{display:none!important}
  body.role-manager #appView>.welcome-row,body.role-admin #appView>.welcome-row{order:0;color:#eaf6ff}
  body.role-manager #opsDashboard,body.role-admin #opsDashboard{order:1;margin:0}
  body.role-manager #opsDashboard .ops-hero,body.role-admin #opsDashboard .ops-hero{position:relative;overflow:hidden;min-height:170px;border:1px solid #247cad;border-radius:18px;background:linear-gradient(115deg,#092e52,#07588d);padding:22px;margin-bottom:14px;display:flex;flex-direction:column;justify-content:center}
  body.role-manager .ops-hero .ops-kicker,body.role-admin .ops-hero .ops-kicker{color:#6edaff;font-size:12px;letter-spacing:.12em;font-weight:700}
  body.role-manager .ops-hero h2,body.role-admin .ops-hero h2{color:white;margin:8px 0;font-size:clamp(24px,4vw,38px);position:relative}
  body.role-manager .ops-hero p,body.role-admin .ops-hero p{color:#c5e7fa;margin:0;position:relative}
  body.role-manager .ops-hero svg,body.role-admin .ops-hero svg{position:absolute;right:0;bottom:0;width:43%;height:100%;opacity:.65;pointer-events:none}
  body.role-manager #opsDashboard .ops-grid,body.role-admin #opsDashboard .ops-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px}
  body.role-manager #opsDashboard button,body.role-admin #opsDashboard button{min-height:100px;border-radius:16px;background:linear-gradient(145deg,#0865ad,#06264c);border:1px solid #32bfff;box-shadow:inset 0 0 16px #1aa5ff33;color:#fff;font-weight:700}
  body.role-manager #opsDashboard .ops-back,body.role-admin #opsDashboard .ops-back{min-height:38px;display:inline-flex;padding:8px 16px}
  body.role-manager .panel,body.role-admin .panel,body.role-manager .task-card,body.role-admin .task-card,body.role-manager .summary-card,body.role-admin .summary-card{background:#102942;color:#eaf6ff;border-color:#245375}
  body.role-manager input,body.role-admin input,body.role-manager select,body.role-admin select,body.role-manager textarea,body.role-admin textarea{background:#0b2036;color:#eef7ff;border-color:#365b78}
  body.role-manager .btn-light,body.role-admin .btn-light,body.role-manager .screen-tab,body.role-admin .screen-tab{background:#102d49;color:#e2f5ff;border:1px solid #28577a}
  body.role-manager .screen-tab.active,body.role-admin .screen-tab.active,body.role-manager .btn-primary,body.role-admin .btn-primary{background:#0876c9;color:white;border-color:#42c9ff}
  body.role-manager .eyebrow,body.role-admin .eyebrow{color:#62d5ff}
  @media(max-width:600px){body.role-manager #opsDashboard .ops-grid,body.role-admin #opsDashboard .ops-grid{grid-template-columns:repeat(2,minmax(0,1fr))}body.role-manager #opsDashboard .ops-hero,body.role-admin #opsDashboard .ops-hero{min-height:130px;padding:14px}body.role-manager #opsDashboard button,body.role-admin #opsDashboard button{min-height:78px;font-size:12px}}
  `;
  style.textContent+=`
  body.ops-home #opsDashboard .ops-grid{grid-template-columns:repeat(3,minmax(0,1fr));gap:10px}
  #opsDashboard .ops-tile{min-height:100px;border-radius:19px;background:linear-gradient(150deg,#0878d3,#073968 45%,#031b3c);border:1px solid #32bfff;box-shadow:inset 0 1px 9px #4bcaff66,0 2px 12px #007bff33;color:white;font-weight:700;gap:8px}
  #opsDashboard .ops-tile:nth-child(3){background:linear-gradient(145deg,#087c9b,#043351)}
  #opsDashboard svg{width:28px;height:28px;stroke:#7ee4ff;fill:none;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}
  #opsDashboard .ops-panel{margin:16px 0;padding:16px;border:1px solid #2676a6;border-radius:18px;background:linear-gradient(120deg,#073567,#031b3c);color:#eaf6ff}
  #opsDashboard .ops-panel h3{margin:0 0 6px}#opsDashboard .ops-panel p{margin:0;color:#b5cde1}
  #opsDashboard .ops-bottom{position:fixed;bottom:0;left:0;right:0;z-index:20;display:flex;justify-content:space-around;gap:4px;padding:8px 10px max(8px,env(safe-area-inset-bottom));background:linear-gradient(110deg,#062c58,#03162e);border:1px solid #2676a6;border-radius:18px 18px 0 0}
  #opsDashboard .ops-nav{flex:1;min-height:52px;border:0;background:transparent;box-shadow:none;padding:5px;color:white;font-size:12px;border-radius:12px;gap:3px}
  #opsDashboard .ops-nav.active{background:linear-gradient(#0789dc,#06467f)}
  #opsDashboard .ops-nav svg{width:21px;height:21px}
  body.ops-home #appView,body.ops-page #appView{padding-bottom:100px}
  body.ops-home #opsDashboard .ops-grid{gap:12px}
  body.ops-home #opsDashboard .ops-tile{min-height:120px;font-size:16px;gap:12px}
  #opsDashboard .ops-panel{padding:22px;margin:18px 0;border:1px solid #32a9df;border-radius:20px}
  #opsDashboard .ops-panel h3{font-size:21px;margin-bottom:12px}
  #opsDashboard .ops-shortcut{display:flex;flex-direction:row;justify-content:space-between;min-height:40px;width:100%;background:transparent;border:0;border-bottom:1px solid #245577;border-radius:0;box-shadow:none;text-align:left;padding:8px 0}
  #opsDashboard .ops-review{display:inline-flex;min-height:42px;margin-top:12px;padding:8px 16px;background:#123b60;border-radius:10px}
  #opsDashboard .ops-nav{flex-direction:column}
  @media(max-width:600px){body.ops-home #opsDashboard .ops-tile{min-height:90px;font-size:12px;gap:6px}#opsDashboard .ops-panel{padding:15px;margin:12px 0}}
  @media(max-width:600px){body.ops-home #opsDashboard .ops-grid{gap:7px}#opsDashboard .ops-tile{min-height:84px;font-size:12px;padding:8px 3px}#opsDashboard .ops-tile svg{width:24px;height:24px}}
  `;
  style.textContent+=`
  body.role-manager #opsDashboard .ops-grid,body.role-admin #opsDashboard .ops-grid{grid-template-columns:repeat(3,minmax(0,1fr))}
  #opsDashboard #managerDailyStats{display:flex;align-items:center;gap:16px}
  #opsDashboard .ops-stat-ring{width:76px;height:76px;flex-shrink:0;border-radius:50%;display:grid;place-items:center;background:conic-gradient(#15d5ad var(--progress,0%),#17446c 0)}
  #opsDashboard .ops-stat-ring span{width:60px;height:60px;display:grid;place-items:center;background:#0b2949;border-radius:50%;font-weight:bold}
  #opsDashboard .ops-stat-lines{flex:1;display:grid;gap:6px}
  #opsDashboard .ops-stat-lines div{display:flex;justify-content:space-between;gap:8px}
  body.role-manager #opsDashboard .ops-shortcuts,body.role-admin #opsDashboard .ops-shortcuts{display:none}
  body.role-manager #opsDashboard .ops-tile,body.role-admin #opsDashboard .ops-tile{min-height:108px}
  @media(max-width:600px){body.role-manager #opsDashboard .ops-grid,body.role-admin #opsDashboard .ops-grid{grid-template-columns:repeat(2,minmax(0,1fr))}body.role-manager #opsDashboard .ops-tile,body.role-admin #opsDashboard .ops-tile{min-height:84px}}
  `;
  style.textContent+=`
  body.role-manager.ops-page #vehicleScreenNav,body.role-admin.ops-page #vehicleScreenNav{display:none!important}
  #opsDashboard #managerDailyStats{display:grid;gap:14px}
  #opsDashboard .ops-chart-label{display:flex;justify-content:space-between;gap:10px;margin-bottom:6px;font-size:14px}
  #opsDashboard .ops-chart-track{height:10px;border-radius:8px;background:#173f61;overflow:hidden}
  #opsDashboard .ops-chart-track>div{height:100%;border-radius:8px}
  `;
  style.textContent+="#managerBottomNav{position:fixed!important;bottom:0!important;left:0!important;right:0!important;z-index:9999!important;display:flex!important;justify-content:space-around;gap:4px;padding:8px 10px max(8px,env(safe-area-inset-bottom));background:#062c58;border:1px solid #2676a6;border-radius:18px 18px 0 0;box-sizing:border-box} #managerBottomNav button{display:flex;flex:1;align-items:center;justify-content:center;flex-direction:column;gap:3px;min-height:52px;border:0;background:transparent;color:white;font:inherit;font-size:12px;border-radius:12px;cursor:pointer} #managerBottomNav button.active{background:#0876c9} #managerBottomNav svg{width:21px;height:21px;stroke:#7ee4ff;fill:none;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}";
  style.textContent+=`
  #opsDashboard .ops-panel:has(#managerDailyStats){background:linear-gradient(145deg,#10385b,#092744);border:1px solid #28648a;box-shadow:0 8px 24px #001a322b;border-radius:20px;padding:20px}
  #opsDashboard .ops-panel:has(#managerDailyStats) h3{margin:0 0 5px;font-size:20px;font-weight:700;letter-spacing:-.02em;color:#f4f9ff}
  #opsDashboard #managerDailyStats{display:block}
  #opsDashboard .ops-chart-caption{font-size:12px;color:#a9c4da;margin-bottom:18px}
  #opsDashboard .ops-chart-list{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:18px 24px}
  #opsDashboard .ops-chart-row{min-width:0}
  #opsDashboard .ops-chart-label{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:8px;color:#eaf4ff;font-size:13px}
  #opsDashboard .ops-chart-name{display:flex;align-items:center;gap:7px;min-width:0}
  #opsDashboard .ops-chart-name i{width:9px;height:9px;border-radius:50%;flex-shrink:0}
  #opsDashboard .ops-chart-label strong{font-size:19px;line-height:1.1;white-space:nowrap;font-variant-numeric:tabular-nums}
  #opsDashboard .ops-chart-label small{font-size:12px;font-weight:500;color:#b6ccdf}
  #opsDashboard .ops-chart-track{height:8px;background:#204664;border-radius:10px;overflow:hidden}
  #opsDashboard .ops-chart-track>div{height:100%;border-radius:10px;transition:width .3s ease}
  @media(max-width:600px){#opsDashboard .ops-panel:has(#managerDailyStats){padding:16px}#opsDashboard .ops-chart-list{grid-template-columns:1fr;gap:14px}}
  @media(prefers-reduced-motion:reduce){#opsDashboard .ops-chart-track>div{transition:none}}
  `;
  // Function pages show only the selected list, not the other dashboard functions.
  style.textContent+=`
    body.role-technician.ops-page #technicianSection .screen-tabs,
    body.role-warehouse.ops-page #intakeHistorySection .screen-tabs,
    body.role-parts-clerk.ops-page #partsClerkSection .screen-tabs,
    body.role-parts-clerk.ops-page #partsClerkSection #retailClerkDetails {display:none!important}
    body.role-parts-clerk.ops-page #partsClerkSection[data-parts-page="retail"] #retailClerkDetails {display:block!important}
    body.role-parts-clerk.ops-page #partsClerkSection[data-parts-page="retail"] #partsRequestsList {display:none!important}
  `;
  style.textContent+=" body.role-technician #opsDashboard .ops-tech-daily-grid,body.role-technician #technicianMonthlyStats .ops-tech-month-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px} body.role-technician #opsDashboard .ops-tech-stat,body.role-technician #technicianMonthlyStats .ops-tech-month-grid>div{padding:16px;border:1px solid #32a9df;border-radius:16px;background:linear-gradient(145deg,#10385b,#092744);display:flex;flex-direction:column;gap:7px} body.role-technician #opsDashboard .ops-tech-stat strong,body.role-technician #technicianMonthlyStats .ops-tech-month-grid strong{font-size:30px;color:#fff} body.role-technician #opsDashboard .ops-tech-stat small,body.role-technician #technicianMonthlyStats .ops-tech-month-grid small{font-size:12px;color:#b6ccdf} body.role-technician #technicianMonthlyStats h4{margin:22px 0 10px} body.role-technician #technicianMonthlyStats .ops-tech-vehicle-time{display:flex;justify-content:space-between;gap:12px;padding:12px 0;border-bottom:1px solid #245577} body.role-technician #technicianMonthlyStats .ops-tech-vehicle-time span{display:flex;flex-direction:column;gap:3px} body.role-technician #technicianMonthlyStats .ops-tech-vehicle-time small{color:#b6ccdf} @media(max-width:420px){body.role-technician #opsDashboard .ops-tech-daily-grid,body.role-technician #technicianMonthlyStats .ops-tech-month-grid{grid-template-columns:1fr}}";
  document.head.append(style);
  const dash=document.createElement("section");dash.id="opsDashboard";app.insertBefore(dash,app.querySelector(".welcome-row").nextSibling);
  const roles={
    "role-manager":[["queue","▣","Xe mới tiếp nhận"],["waiting","◷","Đang đợi sửa"],["doing","⚙","Xe đang sửa"],["completed","✓","Xe hoàn thành"],["technicians","♙","Điều phối KTV"],["overview","▤","Tổng quan tháng"]],
    "role-admin":[["queue","▣","Xe mới tiếp nhận"],["waiting","◷","Đang đợi sửa"],["doing","⚙","Xe đang sửa"],["completed","✓","Xe hoàn thành"],["technicians","♙","Điều phối KTV"],["overview","▤","Tổng quan"],["create","＋","Giao việc"],["tasks","▤","Công việc"],["staff","♙","Nhân sự"],["positions","▣","Vị trí"],["setup","⚙","Phân vị trí"]],
    "role-technician":[["doing","⚙","Xe của tôi"],["completed","✓","Đã hoàn thành"],["technician-overview","▤","Tổng quan"]],
    "role-warehouse":[["pending","▣","Xe tiếp nhận"],["completed","✓","Xe hoàn thành"],["warehouse-overview","▤","Tổng quan"]],
    "role-parts-clerk":[["pending","▣","Phụ tùng cần mua"],["awaiting","◷","Chờ xác nhận"],["purchased","✓","Đã mua hàng"],["retail","▤","Báo giá bán lẻ"],["parts-overview","▤","Tổng quan tháng"]]
  };
  let role="",page="",managerStats=null;
  function renderManagerStats(){
    const panel=dash.querySelector("#managerDailyStats");
    if(!panel||!managerStats)return;
    const v=managerStats;
    const rows=[["Xe mới tiếp nhận",v.queue,"#40baff"],["Đang đợi sửa",v.waiting,"#f4bb55"],["Đang sửa / tạm dừng",v.doing,"#43d9b2"],["Đã hoàn thành hôm nay",v.completed,"#a99bff"]];
    const max=Math.max(1,...rows.map(r=>Number(r[1])||0));
    panel.innerHTML='<div class="ops-chart-caption">Theo trạng thái xe · Cập nhật theo dữ liệu hiện có</div><div class="ops-chart-list">'+rows.map(([label,n,color])=>{
      const count=Math.max(0,Number(n)||0);
      return '<div class="ops-chart-row"><div class="ops-chart-label"><span class="ops-chart-name"><i style="background:'+color+'"></i>'+label+'</span><strong>'+count+' <small>xe</small></strong></div><div class="ops-chart-track" role="img" aria-label="'+label+': '+count+' xe"><div style="width:'+Math.round(count/max*100)+'%;background:'+color+'"></div></div></div>';
    }).join("")+'</div>';
  }
  window.updateManagerDashboard=function(v){managerStats=v;renderManagerStats();};
  const sections=["vehicleScreenNav","intakeHistorySection","technicianSection","partsClerkSection","passwordSection","createSection","taskBoardSection","positionsSection","staffSection","advisorSetupSection","summary"];
  function reset(){
    document.getElementById("managerBottomNav")?.remove();
    document.body.classList.remove("ops-home","ops-page");
    sections.forEach(id=>document.getElementById(id)?.classList.remove("ops-visible"));
    document.getElementById("partsClerkSection")?.removeAttribute("data-parts-page");
  }
  const paths={
    queue:'<path d="M3 15h18v-5l-3-5H6l-3 5z M3 11h18 M6 15v3 M18 15v3"/>',
    doing:'<path d="M14 6a5 5 0 0 0-6 6L3 17l4 4 5-6a5 5 0 0 0 6-7l-4 4-3-3z"/>',
    completed:'<circle cx="12" cy="12" r="9"/><path d="m7 12 3 3 7-7"/>',
    technicians:'<circle cx="9" cy="8" r="3"/><path d="M2 20a7 7 0 0 1 14 0 M16 5a3 3 0 0 1 0 6 M18 14a6 6 0 0 1 4 6"/>',
    pending:'<path d="m3 7 9-4 9 4v10l-9 4-9-4z M3 7l9 5 9-5 M12 12v9"/>',
    awaiting:'<circle cx="12" cy="12" r="9"/><path d="M12 6v6l4 3"/>',
    purchased:'<circle cx="12" cy="12" r="9"/><path d="m7 12 3 3 7-7"/>',
    retail:'<path d="M5 3h14v18H5z M8 8h8 M8 12h8 M8 16h5"/>',
    notifications:'<path d="M5 17h14l-2-4V9a5 5 0 0 0-10 0v4z M10 20h4"/>',
    profile:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
    password:'<circle cx="8" cy="9" r="5"/><path d="m12 13 8 8 M16 17l3-3 M18 19l3-3"/>',
    home:'<path d="m3 11 9-8 9 8 M6 10v11h12V10 M10 21v-8h4v8"/>'
  };
  function glyph(id){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+(paths[id]||paths.pending)+'</svg>';}

  // Daily completion chart is limited to the three operational roles.
  let dailyRequest=0;
  async function renderRoleDaily(){
    const target=dash.querySelector("#roleDailyStats")||dash.querySelector("#partsMonthlyStats")||dash.querySelector("#technicianMonthlyStats");
    if(!target)return;
    const request=++dailyRequest, uid=currentUser?.id, activeRole=role;
    const valid=()=>request===dailyRequest&&target.isConnected&&currentUser?.id===uid&&role===activeRole;
    const start=new Date();start.setHours(0,0,0,0);
    const end=new Date(start);end.setDate(end.getDate()+1);
    try{
      let rows=[];
      if(activeRole==="role-technician"){
        const [aResult,eResult]=await Promise.all([
          supabaseClient.from("vehicle_intakes").select("id,plate_number,vehicle_model,assignments:vehicle_intake_technicians!inner(technician_id,status,unassigned_at)").eq("assignments.technician_id",uid).is("assignments.unassigned_at",null),
          (async()=>{let all=[],offset=0;while(true){const p=await supabaseClient.from("vehicle_intake_technician_events").select("id,vehicle_intake_id,event_type,created_at").eq("technician_id",uid).order("created_at",{ascending:true}).order("id",{ascending:true}).range(offset,offset+999);if(p.error)return {data:null,error:p.error};const batch=p.data||[];all.push(...batch);if(all.length>20000)return {data:null,error:new Error("Quá 20.000 sự kiện")};if(batch.length<1000)break;offset+=batch.length;}return {data:all,error:null};})()
        ]);
        if(aResult.error)throw aResult.error;if(eResult.error)throw eResult.error;if(!valid())return;
        const assignments=aResult.data||[],events=eResult.data||[];
        const active=assignments.filter(v=>(v.assignments||[]).some(a=>a.status!=="completed"));
        const done=new Set(events.filter(e=>e.event_type==="completed"&&new Date(e.created_at)>=start&&new Date(e.created_at)<end).map(e=>e.vehicle_intake_id));
        if(target.id==="roleDailyStats")target.innerHTML='<div class="ops-tech-daily-grid"><div class="ops-tech-stat"><span>Những xe đang sửa chữa</span><strong>'+active.length+'</strong><small>Xe chưa hoàn thành · Không làm mới khi qua ngày</small></div><div class="ops-tech-stat"><span>Những xe đã hoàn thành</span><strong>'+done.size+'</strong><small>Xe hoàn thành trong ngày hôm nay</small></div></div>';
        const overview=document.getElementById("technicianMonthlyStats");
        if(overview){
          const monthStart=new Date(start.getFullYear(),start.getMonth(),1),byVehicle=new Map(),grouped=new Map(),vehicleById=new Map(assignments.map(v=>[v.id,v]));
          for(const e of events){const list=grouped.get(e.vehicle_intake_id)||[];list.push(e);grouped.set(e.vehicle_intake_id,list);}
          let total=0;
          for(const [id,list] of grouped){let seconds=0;for(let i=0;i<list.length;i++){const e=list[i],next=list[i+1];if(e.event_type!=="started"&&e.event_type!=="resumed")continue;const from=Math.max(new Date(e.created_at).getTime(),monthStart.getTime()),to=Math.min(next?new Date(next.created_at).getTime():Date.now(),end.getTime());if(to>from)seconds+=Math.floor((to-from)/1000);}if(seconds>0){byVehicle.set(id,seconds);total+=seconds;}}
          const fmt=n=>Math.floor(n/3600)+" giờ "+Math.floor(n%3600/60)+" phút";
          const details=[...byVehicle.entries()].sort((a,b)=>b[1]-a[1]).map(([id,n])=>{const v=vehicleById.get(id);return '<div class="ops-tech-vehicle-time"><span><strong>'+(v?.plate_number||"Xe đã ghi nhận")+'</strong><small>'+(v?.vehicle_model||"")+'</small></span><b>'+fmt(n)+'</b></div>';}).join("");
          overview.innerHTML='<div class="ops-tech-month-grid"><div><small>Tổng lượt xe KTV làm trong tháng</small><strong>'+byVehicle.size+'</strong></div><div><small>Tổng thời gian làm xe trong tháng</small><strong>'+fmt(total)+'</strong></div></div><h4>Thời gian sửa chữa trên từng xe</h4>'+(details||'<p>Chưa có dữ liệu trong tháng.</p>');
        }
        return;
      }
      if(activeRole==="role-parts-clerk"){
        const {data,error}=await supabaseClient.rpc("get_parts_clerk_external_parts_requests");
        if(error)throw error;
        const month=new Date(start.getFullYear(),start.getMonth(),1);
        const pending=new Set(), ordered=new Set(), purchased=new Set(), monthly=new Set(), advisors=new Map();
        for(const row of data||[]){
          const parts=[...new Set((row.external_parts||"").split(/\r?\n/).map(x=>x.trim()).filter(Boolean))];
          const bought=new Set(row.external_parts_purchased||[]);
          const orders=new Set((row.order_records||[]).filter(x=>x.is_ordered).map(x=>x.part_name));
          for(const part of parts){
            const key=row.vehicle_intake_id+"|"+part;
            if(bought.has(part))purchased.add(key);
            else if(orders.has(part))ordered.add(key);
            else pending.add(key);
          }
          const latest=new Map();
          for(const e of row.purchase_events||[]){
            const old=latest.get(e.part_name);
            if(!old||new Date(e.created_at)>new Date(old.created_at))latest.set(e.part_name,e);
          }
          for(const [part,e] of latest){
            const when=new Date(e.created_at),key=row.vehicle_intake_id+"|"+part;
            if(e.action!=="purchased"||when<month||when>=end)continue;
            monthly.add(key);
            const name=row.advisor_name||"Chưa rõ CVDV";
            advisors.set(name,(advisors.get(name)||0)+1);
          }
        }
        if(!valid())return;
        const items=[["Chưa mua, chưa báo giá",pending.size,"#f4bb55"],["Đã mua",purchased.size,"#43d9b2"],["Đặt hàng",ordered.size,"#40baff"]];
        const max=Math.max(1,...items.map(x=>x[1]));
        if(target.id==="roleDailyStats")target.innerHTML='<div class="ops-chart-caption">Trạng thái hiện tại · Việc tồn được chuyển sang ngày sau</div><div class="ops-chart-list" style="grid-template-columns:repeat(3,minmax(0,1fr))">'+items.map(([label,n,color])=>'<div class="ops-chart-row"><div class="ops-chart-label"><span>'+label+'</span><strong>'+n+'</strong></div><div class="ops-chart-track"><div style="width:'+Math.round(n/max*100)+'%;background:'+color+'"></div></div></div>').join("")+'</div>';
        const overview=document.getElementById("partsMonthlyStats");
        if(overview){
          const ranked=[...advisors.entries()].sort((a,b)=>b[1]-a[1]);
          const top=ranked.length?ranked.filter(x=>x[1]===ranked[0][1]):[];
          overview.replaceChildren();
          const total=document.createElement("p");total.textContent="Đã mua trong tháng "+(start.getMonth()+1)+"/"+start.getFullYear()+": "+monthly.size+" mục";
          const leader=document.createElement("p");leader.textContent="CVDV mua nhiều nhất: "+(top.length?top.map(x=>x[0]).join(", ")+" ("+top[0][1]+" mục)":"Chưa có dữ liệu");
          overview.append(total,leader);
        }
        return;
      }else{
        for(let offset=0;;offset+=500){
          let q=activeRole==="role-technician"
            ?supabaseClient.from("vehicle_intake_technician_events").select("id,vehicle_intake_id,event_type,created_at").eq("technician_id",uid).eq("event_type","completed")
            :supabaseClient.from("vehicle_intake_warehouse_status_events").select("id,vehicle_intake_id,field_name,new_value,created_at");
          const {data,error}=await q.gte("created_at",start.toISOString()).lt("created_at",end.toISOString()).order("id").range(offset,offset+499);
          if(error)throw error;
          if(!valid())return;
          rows.push(...(data||[]));if((data||[]).length<500)break;
          if(rows.length>=20000)throw Error("Quá giới hạn");
        }
      }
      if(!valid())return;
      const unique=a=>new Set(a).size;
      let items;
      if(activeRole==="role-technician")items=[["Lượt xe hoàn thành",unique(rows.map(e=>e.vehicle_intake_id)),"xe"]];
      else if(activeRole==="role-parts-clerk")items=[["Lượt phụ tùng đã mua",unique(rows.map(e=>e.key)),"mục"]];
      else{
        const stock=rows.filter(e=>e.field_name==="stock_status"&&e.new_value==="full");
        const quote=rows.filter(e=>e.field_name==="quotation_status"&&e.new_value==="available");
        items=[["Xuất kho đủ",unique(stock.map(e=>e.vehicle_intake_id)),"xe"],["Đủ chứng từ",unique(quote.map(e=>e.vehicle_intake_id)),"xe"]];
      }
      const max=Math.max(1,...items.map(x=>x[1]));
      target.innerHTML='<div class="ops-chart-caption">Ngày '+start.toLocaleDateString("vi-VN")+' · '+(activeRole==="role-technician"?"Của tôi":"Theo dữ liệu được phép xem")+'</div><div class="ops-chart-list">'+items.map(([label,n,unit])=>'<div class="ops-chart-row"><div class="ops-chart-label"><span>'+label+'</span><strong>'+n+' <small>'+unit+'</small></strong></div><div class="ops-chart-track" role="img" aria-label="'+label+': '+n+'"><div style="width:'+Math.round(n/max*100)+'%;background:#43d9b2"></div></div></div>').join("")+'</div>';
    }catch(e){if(valid()){target.textContent="Chưa tải được thống kê. Vui lòng thử lại.";const m=dash.querySelector("#partsMonthlyStats");if(m)m.textContent="Chưa tải được thống kê tháng.";}}
  }
  window.refreshRoleDashboard=renderRoleDaily;
  setInterval(()=>{if(dash.querySelector("#roleDailyStats")||dash.querySelector("#partsMonthlyStats")||dash.querySelector("#technicianMonthlyStats"))renderRoleDaily();},12000);
  function home(){
    reset();page="";document.body.classList.add("ops-home");
    dash.innerHTML='<div class="ops-grid"></div><div class="ops-panel"><h3>Công việc hôm nay</h3><div class="ops-shortcuts"></div></div><div class="ops-panel"><h3>Công việc cần xử lý</h3><p>Chọn chức năng để xử lý công việc.</p><button type="button" class="ops-review">Xem công việc</button></div><nav class="ops-bottom" aria-label="Điều hướng"></nav>';
    if(role==="role-manager"||role==="role-admin"){
      const panels=dash.querySelectorAll(".ops-panel");
      panels[0].innerHTML='<h3>Công việc hằng ngày</h3><div id="managerDailyStats">Đang tải thống kê…</div>';
      panels[1].remove();
      renderManagerStats();
    }
    if(role==="role-warehouse"||role==="role-parts-clerk"||role==="role-technician"){
      dash.querySelectorAll(".ops-panel").forEach(p=>p.remove());
    }
    if(role==="role-technician"){
      const panel=document.createElement("div");panel.className="ops-panel";panel.innerHTML='<h3>Tình trạng xe</h3><div id="roleDailyStats">Đang tải thống kê…</div>';dash.querySelector(".ops-grid").after(panel);renderRoleDaily();
    }else if(["role-warehouse","role-parts-clerk"].includes(role)){
      const panel=document.createElement("div");panel.className="ops-panel";
      panel.innerHTML=role==="role-parts-clerk"?'<h3>Công việc hằng ngày</h3><div id="roleDailyStats">Đang tải thống kê…</div>':'<h3>Việc đã hoàn thành trong ngày</h3><div id="roleDailyStats">Đang tải thống kê…</div>';
      dash.querySelector(".ops-grid").after(panel);renderRoleDaily();
    }
    const grid=dash.querySelector(".ops-grid");
    const operational=roles[role].filter(([id])=>!["create","tasks","staff","positions","setup"].includes(id));
    [...operational].forEach(([id,icon,label])=>{
      const b=document.createElement("button");b.type="button";b.className="ops-tile";
      b.innerHTML=glyph(id);b.append(document.createTextNode(label));
      b.addEventListener("click",()=>open(id));grid.append(b);
    });
    if(role==="role-admin"){
      const adminPanel=document.createElement("div");adminPanel.className="ops-panel";
      adminPanel.innerHTML="<h3>Quản trị hệ thống</h3><div class=\"ops-grid\"></div>";
      roles[role].filter(([id])=>["create","tasks","staff","positions","setup"].includes(id)).forEach(([id,icon,label])=>{const b=document.createElement("button");b.type="button";b.className="ops-tile";b.innerHTML=glyph(id);b.append(document.createTextNode(label));b.addEventListener("click",()=>open(id));adminPanel.firstElementChild.nextElementSibling.append(b);});
      dash.querySelector(".ops-panel").after(adminPanel);
    }
    const shortcuts=dash.querySelector(".ops-shortcuts");
    if(shortcuts && role!=="role-parts-clerk") roles[role].forEach(([id,icon,label])=>{
      const line=document.createElement("button");line.type="button";line.className="ops-shortcut";line.textContent=label+" ›";line.addEventListener("click",()=>open(id));shortcuts.append(line);
    });
    dash.querySelector(".ops-review")?.addEventListener("click",()=>open(roles[role][0][0]));
    const nav=dash.querySelector(".ops-bottom");
    if(["role-manager","role-admin","role-technician","role-parts-clerk","role-warehouse"].includes(role)){nav.id="managerBottomNav";nav.style.cssText="position:fixed!important;bottom:0!important;left:0!important;right:0!important;z-index:9999!important;display:flex!important;visibility:visible!important;opacity:1!important";document.body.append(nav);}
    const items=[["home","Trang chủ"],["notifications","Thông báo"],["password","Cá nhân"]];
    items.forEach(([id,label])=>{
      const b=document.createElement("button");b.type="button";b.className=id==="home"?"ops-nav active":"ops-nav";
      b.innerHTML=glyph(id);b.append(document.createTextNode(label));b.addEventListener("click",()=>id==="home"?home():open(id));nav.append(b);
    });
  }
  function open(id){
    reset();page=id;document.body.classList.add("ops-page");
    dash.innerHTML='';
    if(["role-manager","role-admin","role-technician","role-parts-clerk","role-warehouse"].includes(role)){
      const nav=document.createElement("nav");nav.className="ops-bottom";nav.setAttribute("aria-label","Điều hướng");
      [["home","Trang chủ"],["notifications","Thông báo"],["password","Cá nhân"]].forEach(([key,label])=>{
        const b=document.createElement("button");b.type="button";b.className="ops-nav"+(key===id?" active":"");b.innerHTML=glyph(key);b.append(document.createTextNode(label));b.addEventListener("click",()=>key==="home"?home():open(key));nav.append(b);
      });nav.id="managerBottomNav";nav.style.cssText="position:fixed!important;bottom:0!important;left:0!important;right:0!important;z-index:9999!important;display:flex!important;visibility:visible!important;opacity:1!important";document.body.append(nav);
    }
    if(id==="warehouse-overview"&&role==="role-warehouse"){
      const panel=document.createElement("div");panel.className="ops-panel";
      panel.innerHTML='<h3>Tổng quan tháng</h3><div class="warehouse-month">Đang tải thống kê…</div>';
      dash.append(panel);
      const host=panel.querySelector(".warehouse-month"), uid=currentUser?.id;
      (async()=>{
        try{
          const now=new Date(), start=new Date(now.getFullYear(),now.getMonth(),1), end=new Date(now.getFullYear(),now.getMonth()+1,1);
          const rows=[];
          for(let offset=0;;offset+=500){
            const {data,error}=await supabaseClient.from("vehicle_intakes").select("id,received_by,closed_at,status").eq("status","closed").gte("closed_at",start.toISOString()).lt("closed_at",end.toISOString()).order("id").range(offset,offset+499);
            if(error)throw error;
            if(!host.isConnected||currentUser?.id!==uid)return;
            rows.push(...(data||[]));if((data||[]).length<500)break;
            if(rows.length>=20000)throw Error("Quá giới hạn");
          }
          const counts=new Map();for(const row of rows){const key=row.received_by||"";counts.set(key,(counts.get(key)||0)+1);}
          const ids=[...counts.keys()].filter(Boolean), names=new Map();
          for(let i=0;i<ids.length;i+=100){
            const {data,error}=await supabaseClient.from("profiles").select("id,full_name").in("id",ids.slice(i,i+100));
            if(error)throw error;for(const p of data||[])names.set(p.id,p.full_name);
          }
          if(!host.isConnected||currentUser?.id!==uid)return;
          host.replaceChildren();
          const total=document.createElement("p");total.textContent="Tổng số lượt xe hoàn thành tháng "+(now.getMonth()+1)+"/"+now.getFullYear()+": "+rows.length;host.append(total);
          const heading=document.createElement("h4");heading.textContent="Theo từng CVDV";host.append(heading);
          for(const [id,n] of [...counts].sort((a,b)=>b[1]-a[1])){
            const line=document.createElement("p");line.textContent=(names.get(id)||"Chưa rõ CVDV")+": "+n+" xe";host.append(line);
          }
          if(!counts.size){const p=document.createElement("p");p.textContent="Chưa có xe hoàn thành trong tháng.";host.append(p);}
        }catch(e){if(host.isConnected)host.textContent="Chưa tải được thống kê tháng. Vui lòng thử lại.";}
      })();return;
    }
    if(id==="technician-overview"&&role==="role-technician"){const panel=document.createElement("div");panel.className="ops-panel";panel.innerHTML='<h3>Tổng quan tháng</h3><div id="technicianMonthlyStats">Đang tải thống kê…</div>';dash.append(panel);renderRoleDaily();return;}
    if(id==="parts-overview"&&role==="role-parts-clerk"){
      const panel=document.createElement("div");panel.className="ops-panel";
      panel.innerHTML='<h3>Tổng quan tháng</h3><div id="partsMonthlyStats">Đang tải thống kê…</div>';
      dash.append(panel);renderRoleDaily();return;
    }
    if(id==="notifications"){
      const panel=document.createElement("div");panel.className="ops-panel";panel.innerHTML='<h3>Thông báo</h3><button type="button" class="ops-review">Làm mới</button><div class="ops-notifications">Đang tải…</div>';dash.insertBefore(panel,dash.querySelector(".ops-bottom"));
      const host=panel.querySelector(".ops-notifications");
      async function load(){
        host.textContent="Đang tải…";
        try{
          const uid=currentUser?.id;if(!uid)throw Error("Chưa đăng nhập");
          const {data,error}=await supabaseClient.from("profile_notifications").select("id,vehicle_plate,title,body,created_at,read_at").eq("recipient_id",uid).order("created_at",{ascending:false}).limit(50);
          if(error)throw error;if(!host.isConnected||currentUser?.id!==uid)return;
          host.replaceChildren();
          if(!data?.length){host.textContent="Chưa có thông báo.";return;}
          data.forEach(row=>{
            const item=document.createElement("article");item.className="task-card";
            const title=document.createElement("strong");title.textContent=(row.title||"Thông báo")+(row.vehicle_plate?" · "+row.vehicle_plate:"");
            const body=document.createElement("p");body.textContent=row.body||"";
            const date=document.createElement("p");date.textContent=new Date(row.created_at).toLocaleString("vi-VN");
            item.append(title,body,date);
            if(!row.read_at){const b=document.createElement("button");b.type="button";b.className="ops-review";b.textContent="Đánh dấu đã xem";b.onclick=async()=>{b.disabled=true;try{const {error}=await supabaseClient.from("profile_notifications").update({read_at:new Date().toISOString()}).eq("id",row.id).eq("recipient_id",uid).is("read_at",null);if(error)throw error;await load();}catch(e){b.disabled=false;host.prepend(document.createTextNode("Không cập nhật được thông báo."));}};item.append(b);}
            host.append(item);
          });
        }catch(e){if(host.isConnected)host.textContent="Không tải được thông báo. Vui lòng thử lại.";}
      }
      panel.querySelector("button").onclick=load;load();return;
    }
    const show=id=>document.getElementById(id)?.classList.add("ops-visible");
    const click=(selector)=>{const el=document.querySelector(selector);if(el)el.click();};
    if(id==="password"){show("passwordSection");return;}
    if(role==="role-admin"&&["create","tasks","staff","positions","setup"].includes(id)){
      show(({create:"createSection",tasks:"taskBoardSection",staff:"staffSection",positions:"positionsSection",setup:"advisorSetupSection"})[id]);
    }else if(role==="role-manager"||role==="role-admin"){
      show("intakeHistorySection");
      click('[data-intake-screen="'+id+'"]');
      
    }else if(role==="role-technician"){
      show("technicianSection");click('[data-tech-tab="'+id+'"]');
    }else if(role==="role-warehouse"){
      show("intakeHistorySection");click('[data-warehouse-tab="'+id+'"]');
    }else if(role==="role-parts-clerk"){
      show("partsClerkSection");
      document.getElementById("partsClerkSection")?.setAttribute("data-parts-page",id);
      if(id==="retail"){const d=document.getElementById("retailClerkDetails");if(d&&!d.open)d.querySelector("summary")?.click();}
      else click('[data-parts-tab="'+id+'"]');
    }
  }
  function sync(){
    const next=Object.keys(roles).find(r=>document.body.classList.contains(r))||"";
    const ready=next&&!app.classList.contains("hidden")&&!document.getElementById("welcomeTitle")?.textContent.includes("cần đổi mật khẩu");
    if(!ready){if(role){reset();role="";page="";managerStats=null;dash.innerHTML="";}return;}
    if(role!==next){role=next;home();}
  }
  new MutationObserver(sync).observe(document.body,{attributes:true,attributeFilter:["class"]});
  new MutationObserver(sync).observe(app,{attributes:true,attributeFilter:["class"]});
  new MutationObserver(sync).observe(document.getElementById("welcomeTitle"),{childList:true,subtree:true,characterData:true});
  sync();
})();