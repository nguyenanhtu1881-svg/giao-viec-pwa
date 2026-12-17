// 1) Dán Project URL và anon/public key của Supabase vào đây.
// Không bao giờ đưa service_role key vào mã chạy trên trình duyệt.
// Nhân viên kho chỉ đọc danh sách mua ngoài qua RPC đã kiểm tra vai trò.
const SUPABASE_URL = "https://xpxmxszuoiagvbmpuboc.supabase.co";
const SUPABASE_ANON_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhweG14c3p1b2lhZ3ZibXB1Ym9jIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE4NDY0NTcsImV4cCI6MjEwNzQyMjQ1N30.GcH5I89eP1SjPDwolDymd45I7qdPe1k2tyOzFtzA1YA";

const configured = SUPABASE_URL.startsWith("https://") && !SUPABASE_URL.includes("DAN_") && !SUPABASE_ANON_KEY.includes("DAN_");
const $ = (id) => document.getElementById(id);
function base64UrlToUint8Array(value){const pad="=".repeat((4-value.length%4)%4),raw=atob((value+pad).replace(/-/g,"+").replace(/_/g,"/"));return Uint8Array.from([...raw].map(x=>x.charCodeAt(0)))}
let supabaseClient = null, currentUser = null, profile = null, employees = [], tasks = [], activeFilter = "all", installPrompt = null, stationNo = null, lastOcrText = "", taskAssignmentChannel = null, vehicleIntakeChannel = null, workTimerInterval = null;

const statusText = {todo:"Chưa làm", doing:"Đang làm", paused:"Tạm dừng", done:"Hoàn thành"};
function taskStatus(t){return profile?.role==="admin"?t.status:((t.assignments||[]).find(a=>a.employee_id===currentUser?.id)?.status||t.status)}
function isLate(t){return taskStatus(t)!=="done" && new Date(t.due_at).getTime()<Date.now()}
function fmtDate(v){return new Intl.DateTimeFormat("vi-VN",{dateStyle:"short",timeStyle:"short"}).format(new Date(v))}
function toLocalDateTimeInput(value){
  if(!value)return "";
  const d=new Date(value);
  if(!Number.isFinite(d.getTime()))return "";
  const local=new Date(d.getTime()-d.getTimezoneOffset()*60000);
  return local.toISOString().slice(0,16);
}
function fromLocalDateTimeInput(value){
  if(!value)return null;
  const d=new Date(value);
  return Number.isFinite(d.getTime())?d.toISOString():null;
}
function formatWorkDuration(ms){
  const total=Math.max(0,Math.floor(ms/1000));
  const h=Math.floor(total/3600),m=Math.floor((total%3600)/60),s=total%60;
  return [h,m,s].map(v=>String(v).padStart(2,"0")).join(":");
}
function calculateTechnicianWorkMs(events,assignment,now=Date.now()){
  let total=0,runningAt=null;
  for(const ev of [...(events||[])].sort((a,b)=>new Date(a.created_at)-new Date(b.created_at))){
    const at=new Date(ev.created_at).getTime();
    if(!Number.isFinite(at))continue;
    if(ev.event_type==="started"||ev.event_type==="resumed"){
      if(runningAt===null)runningAt=at;
    }else if(ev.event_type==="paused"||ev.event_type==="completed"){
      if(runningAt!==null){total+=Math.max(0,at-runningAt);runningAt=null;}
    }
  }
  if(runningAt!==null)total+=Math.max(0,now-runningAt);
  return total;
}
function startWorkTimerRefresh(){
  if(workTimerInterval)clearInterval(workTimerInterval);
  const tick=()=>document.querySelectorAll("[data-work-timer]").forEach(el=>{
    const base=Number(el.dataset.baseMs)||0;
    const since=Number(el.dataset.runningSince)||0;
    el.textContent=formatWorkDuration(base+(since?Math.max(0,Date.now()-since):0));
  });
  tick();
  workTimerInterval=setInterval(tick,1000);
}

function esc(v=""){return String(v).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]))}
function toast(msg){const el=$("toast");el.textContent=msg;el.classList.add("show");setTimeout(()=>el.classList.remove("show"),2800)}
function show(el,on=true){$(el).classList.toggle("hidden",!on)}
function msg(id,text,isError=true){$(id).textContent=text;$(id).style.color=isError?"#d92d3a":"#16845b"}

async function init(){
  if("serviceWorker" in navigator) navigator.serviceWorker.register("./sw.js").catch(()=>{});
  if(!configured){show("configNotice");return}
  supabaseClient=window.supabase.createClient(SUPABASE_URL,SUPABASE_ANON_KEY);
  const {data:{session}}=await supabaseClient.auth.getSession();
  if(session) await enterApp(session.user);
  supabaseClient.auth.onAuthStateChange(async (_event,session)=>{if(session && !currentUser) await enterApp(session.user); else if(!session){currentUser=null;profile=null;if(taskAssignmentChannel)supabaseClient.removeChannel(taskAssignmentChannel);taskAssignmentChannel=null;if(vehicleIntakeChannel)supabaseClient.removeChannel(vehicleIntakeChannel);vehicleIntakeChannel=null;show("appView",false);show("authView",true);show("logoutBtn",false)}});
}
$("signupForm").addEventListener("submit", async e => {
  e.preventDefault();
  if (!supabaseClient) return;

  const full_name = $("signupName").value.trim();
  const email = $("signupEmail").value.trim();
  const password = $("signupPassword").value;

  if (!full_name) {
    msg("signupMessage", "Vui lòng nhập họ và tên.");
    return;
  }

  msg("signupMessage", "Đang tạo tài khoản...", false);

  const { data, error } = await supabaseClient.auth.signUp({
    email,
    password,
    options: {
      data: { full_name }
    }
  });

  if (error) {
    msg("signupMessage", "Đăng ký chưa thành công: " + error.message);
    return;
  }

  if (data.session) {
    await supabaseClient.auth.signOut();
  }

  $("signupForm").reset();
  msg(
    "signupMessage",
    "Đăng ký thành công. Vui lòng chờ quản lý kích hoạt tài khoản.",
    false
  );
});
$("loginForm").addEventListener("submit",async e=>{
  e.preventDefault(); if(!supabaseClient)return;
  msg("authMessage","Đang đăng nhập...",false);
  const {error}=await supabaseClient.auth.signInWithPassword({email:$("email").value.trim(),password:$("password").value});
  if(error)msg("authMessage","Không đăng nhập được: "+error.message);
});
$("logoutBtn").addEventListener("click",async()=>{await supabaseClient.auth.signOut();currentUser=null;profile=null;if(taskAssignmentChannel)supabaseClient.removeChannel(taskAssignmentChannel);taskAssignmentChannel=null;if(vehicleIntakeChannel)supabaseClient.removeChannel(vehicleIntakeChannel);vehicleIntakeChannel=null;show("appView",false);show("authView",true);show("logoutBtn",false)});
async function enterApp(user){
  currentUser=user;
  const {data,error}=await supabaseClient.from("profiles").select("id,full_name,role,active,work_role").eq("id",user.id).maybeSingle();
  if(error){await supabaseClient.auth.signOut();msg("authMessage","Không kiểm tra được hồ sơ: "+error.message);return}
  if(!data){await supabaseClient.auth.signOut();msg("authMessage","Chưa có hồ sơ nhân viên cho tài khoản này. Vui lòng liên hệ quản lý.");return}
  if(!data.active){await supabaseClient.auth.signOut();msg("authMessage","Tài khoản chưa được kích hoạt. Vui lòng liên hệ quản lý.");return}
  profile=data; setupTaskAlerts(user.id); setupVehicleIntakeRealtime(user.id); show("authView",false);show("appView",true);show("logoutBtn",true);
  $("welcomeTitle").textContent="Xin chào, "+(profile.full_name||user.email.split("@")[0]);
  $("roleLabel").textContent=profile.work_role==="intake"?"CỐ VẤN DỊCH VỤ":profile.role==="admin"?"QUẢN LÝ":profile.work_role==="technician"?"KỸ THUẬT VIÊN":profile.work_role==="warehouse"?"NHÂN VIÊN KHO":"NHÂN VIÊN";
  show("createSection",profile.role==="admin");
  show("taskSection",profile.work_role!=="warehouse");
  show("summary",profile.work_role!=="warehouse");
  show("warehouseSection",profile.role==="admin"||profile.work_role==="warehouse");
  show("positionsSection",profile.role==="admin");
  show("staffSection",profile.role==="admin");
  show("technicianSection",profile.work_role==="technician");
  show("advisorSetupSection",profile.role==="admin");
  show("intakeHistorySection",profile.role==="admin");
  show("advisorSection",profile.work_role==="intake");
  if(profile.role==="admin"){await loadPositionSlots();await loadStaff();await loadAdvisorSetup();}
  if(profile.work_role==="technician") await loadTechVehicles();
  if(profile.work_role==="intake"){const {data:station}=await supabaseClient.from("intake_station_users").select("station_no").eq("profile_id",user.id).maybeSingle();stationNo=station?.station_no||null; $("stationBadge").textContent=stationNo?`VỊ TRÍ ${stationNo}`:"Chưa được gán vị trí"; $("intakeForm").querySelectorAll("input,select,textarea,button").forEach(el=>el.disabled=!stationNo);}
  if(profile.role==="admin"||profile.work_role==="intake") await loadIntakes();
  if(profile.role==="admin"||profile.work_role==="warehouse") await loadWarehouseQueue();
  $("listHeading").textContent=profile.role==="admin"?"Tất cả công việc":"Công việc của tôi";
  if(profile.role==="admin")await loadEmployees();
  if(profile.work_role!=="warehouse") await loadTasks();
}
async function loadEmployees(){
  const {data,error}=await supabaseClient.from("profiles").select("id,full_name,email").eq("active",true).eq("role","employee").order("full_name");
  if(error){msg("taskMessage","Không tải được danh sách nhân viên: "+error.message);return}
  employees=data||[];
  $("assignee").innerHTML='<option value="">Chọn nhân viên</option>'+employees.map(x=>`<option value="${x.id}">${esc(x.full_name||x.email||"Nhân viên")}</option>`).join("");
}
async function loadTasks(){
  $("taskList").innerHTML='<div class="empty">Đang tải công việc...</div>';
  let q=supabaseClient.from("tasks").select("id,title,notes,status,pause_reason,due_at,priority,created_at,assignee_id,created_by,assignee:profiles!tasks_assignee_id_fkey(full_name,email),assignments:task_assignees!inner(employee_id,status,pause_reason,started_at,completed_at,profile:profiles!task_assignees_employee_id_fkey(full_name,email)),creator:profiles!tasks_created_by_fkey(full_name)").order("due_at",{ascending:true});
  if(profile.role!=="admin")q=q.eq("assignments.employee_id",currentUser.id);
  const {data,error}=await q;
  if(error){$("taskList").innerHTML='<div class="empty">Không tải được dữ liệu. Kiểm tra cấu hình cơ sở dữ liệu.</div>';console.error(error);return}
  tasks=data||[];renderTasks();
}
function renderTasks(){
  const statusOf=taskStatus;
  const todo=tasks.filter(t=>statusOf(t)==="todo").length,doing=tasks.filter(t=>statusOf(t)==="doing").length,late=tasks.filter(isLate).length;
  $("countTodo").textContent=todo;$("countDoing").textContent=doing;$("countLate").textContent=late;
  const filtered=tasks.filter(t=>activeFilter==="all"||(activeFilter==="late"?isLate(t):statusOf(t)===activeFilter));
  if(!filtered.length){$("taskList").innerHTML='<div class="empty">Chưa có công việc ở mục này.</div>';return}
  $("taskList").innerHTML=filtered.map(t=>{
    const own=(t.assignments||[]).find(a=>a.employee_id===currentUser.id);
    const status=statusOf(t),lateNow=isLate(t);
    const who=(t.assignments||[]).map(a=>{
      const name=a.profile?.full_name||a.profile?.email||"Nhân viên";
      const state=statusText[a.status]||a.status;
      const reason=a.status==="paused"&&a.pause_reason?" · Lý do tạm dừng: "+a.pause_reason:"";
      return name+" · "+state+reason;
    }).join(" | ")||t.assignee?.full_name||t.assignee?.email||"Nhân viên";
    const pauseReason=profile.role==="admin"?t.pause_reason:own?.pause_reason;
    const allowedEmployeeStatuses={todo:["todo","doing","done"],doing:["doing","paused","done"],paused:["paused","doing","done"],done:["done"]};
    const statusOptions=profile.role==="admin"?Object.entries(statusText):(allowedEmployeeStatuses[status]||[status]).map(k=>[k,statusText[k]]);
    const statusControl=profile.role==="admin"
      ? `<label style="display:flex;align-items:center;gap:8px">Cập nhật toàn bộ:<select data-status-id="${t.id}">${statusOptions.map(([k,v])=>`<option value="${k}" ${t.status===k?"selected":""}>${v}</option>`).join("")}</select></label>`
      : `<label style="display:flex;align-items:center;gap:8px">Tiến độ của bạn:<select data-status-id="${t.id}" ${status==="done"?"disabled":""}>${statusOptions.map(([k,v])=>`<option value="${k}" ${status===k?"selected":""}>${v}</option>`).join("")}</select></label>`;
    return `<article class="task-card"><div class="task-top"><div class="task-title">${esc(t.title)}</div><span class="pill ${lateNow?"late":status}">${lateNow?"Quá hạn":statusText[status]}</span></div>
      <div class="task-meta">${profile.role==="admin"?`<span>👤 ${esc(who)}</span>`:""}<span>🗓 Hạn: ${esc(fmtDate(t.due_at))}</span>${t.priority==="high"?'<span class="pill priority">Ưu tiên cao</span>':""}</div>
      ${t.notes?`<div class="task-notes">${esc(t.notes)}</div>`:""}${status==="paused"&&pauseReason?`<div class="task-notes"><strong>Lý do tạm dừng:</strong> ${esc(pauseReason)}</div>`:""}
      ${profile.role==="admin"?`<div class="task-meta">Người giao: ${esc(t.creator?.full_name||"Quản lý")}</div>`:""}
      <div class="task-actions">${statusControl}</div></article>`
  }).join("");
  document.querySelectorAll("[data-status-id]").forEach(el=>el.addEventListener("change",()=>updateStatus(el.dataset.statusId,el.value)));
}
async function updateStatus(id,status){
  let pauseReason=null;if(status==="paused"){pauseReason=window.prompt("Nhập lý do tạm dừng:");if(!pauseReason?.trim()){toast("Cần ghi lý do để tạm dừng.");await loadTasks();return}}
  const {error}=await supabaseClient.rpc("update_task_status",{p_task_id:id,p_status:status,p_pause_reason:pauseReason});
  if(error){toast("Chưa cập nhật được trạng thái.");console.error(error);await loadTasks();return}
  toast("Đã cập nhật trạng thái.");await loadTasks();
}
document.querySelectorAll(".filter").forEach(b=>b.addEventListener("click",()=>{activeFilter=b.dataset.filter;document.querySelectorAll(".filter").forEach(x=>x.classList.toggle("active",x===b));renderTasks()}));
$("refreshBtn").addEventListener("click",loadTasks);
$("taskForm").addEventListener("submit",async e=>{
  e.preventDefault();if(profile?.role!=="admin")return;
  const title=$("taskTitle").value.trim(),assigneeIds=[...$("assignee").selectedOptions].map(x=>x.value).filter(Boolean),due=$("dueAt").value;
  if(!title||!assigneeIds.length||!due){msg("taskMessage","Vui lòng nhập đủ tên việc, người thực hiện và hạn hoàn thành.");return}
  const {data:createdTaskId,error}=await supabaseClient.rpc("create_task_with_assignees",{
    p_title:title,
    p_notes:$("taskNotes").value.trim()||null,
    p_due_at:new Date(due).toISOString(),
    p_priority:$("priority").value,
    p_employee_ids:assigneeIds
  });
  if(error){msg("taskMessage","Giao việc chưa thành công. Kiểm tra dữ liệu và quyền truy cập.");console.error(error);return}
  await supabaseClient.functions.invoke("push-notifications",{body:{action:"task-assigned",task_id:createdTaskId}}).catch(error=>console.warn("Push notification failed",error));
  $("taskForm").reset();msg("taskMessage","Đã giao việc cho "+assigneeIds.length+" nhân viên.",false);toast("Đã giao việc.");await loadTasks();
});
window.addEventListener("beforeinstallprompt",e=>{e.preventDefault();installPrompt=e;show("installBtn")});
$("installBtn").addEventListener("click",async()=>{if(!installPrompt){toast("Trên iPhone: mở nút Chia sẻ rồi chọn Thêm vào MH chính.");return}installPrompt.prompt();await installPrompt.userChoice;installPrompt=null;show("installBtn",false)});

async function setupTaskAlerts(userId){
  const button=$("notificationsBtn");
  const pushSupported="Notification" in window && "serviceWorker" in navigator && "PushManager" in window;
  if(pushSupported){
    try{
      const registration=await navigator.serviceWorker.ready;
      const existing=await registration.pushManager.getSubscription();
      show("notificationsBtn",!existing);
      button.onclick=async()=>{
        try{
          const permission=Notification.permission==="granted"?"granted":await Notification.requestPermission();
          if(permission!=="granted"){toast("Cho phép thông báo trên trình duyệt để bật thông báo nền.");return}
          const {data,error}=await supabaseClient.functions.invoke("push-notifications",{body:{action:"public-key"}});
          if(error||!data?.publicKey)throw error||new Error("Không lấy được khóa thông báo.");
          const subscription=existing||await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:base64UrlToUint8Array(data.publicKey)});
          const json=subscription.toJSON();
          const {error:saveError}=await supabaseClient.from("push_subscriptions").upsert({endpoint:json.endpoint,profile_id:userId,subscription:json},{onConflict:"endpoint"});
          if(saveError)throw saveError;
          show("notificationsBtn",false);toast("Đã bật thông báo nền trên thiết bị này.");
        }catch(error){console.error(error);toast("Chưa bật được thông báo nền. Kiểm tra quyền trình duyệt rồi thử lại.")}
      };
    }catch(error){console.error(error);show("notificationsBtn",false)}
  }else show("notificationsBtn",false);
  if(profile?.role==="admin")return;
  if(taskAssignmentChannel)supabaseClient.removeChannel(taskAssignmentChannel);
  taskAssignmentChannel=supabaseClient.channel("task-assignees-"+userId).on("postgres_changes",{event:"INSERT",schema:"public",table:"task_assignees",filter:"employee_id=eq."+userId},async()=>{await loadTasks();toast("Bạn vừa được giao công việc mới.")}).subscribe();
}

async function setupVehicleIntakeRealtime(userId){
  if(vehicleIntakeChannel)supabaseClient.removeChannel(vehicleIntakeChannel);
  if(!(profile?.role==="admin"||profile?.work_role==="intake"||profile?.work_role==="technician"||profile?.work_role==="warehouse"))return;
  vehicleIntakeChannel=supabaseClient.channel("vehicle-intake-progress-"+userId)
    .on("postgres_changes",{event:"*",schema:"public",table:"vehicle_intakes"},()=>{
      if(profile?.role==="admin"||profile?.work_role==="intake")loadIntakes();
      if(profile?.work_role==="warehouse")loadWarehouseQueue();
      if(profile?.work_role==="technician")loadTechVehicles();
    })
    .on("postgres_changes",{event:"*",schema:"public",table:"vehicle_intake_technicians"},()=>{
      if(profile?.role==="admin"||profile?.work_role==="intake")loadIntakes();
      if(profile?.work_role==="warehouse")loadWarehouseQueue();
      if(profile?.work_role==="technician")loadTechVehicles();
    })
    .on("postgres_changes",{event:"INSERT",schema:"public",table:"vehicle_intake_technician_events"},()=>{
      if(profile?.role==="admin"||profile?.work_role==="intake")loadIntakes();
      if(profile?.work_role==="warehouse")loadWarehouseQueue();
      if(profile?.work_role==="technician")loadTechVehicles();
    })
    .subscribe();
}

async function loadPositionSlots(){
  const host=$("positionSlots");if(!host)return;host.innerHTML='<div class="empty">Đang tải...</div>';
  const [{data:slots,error},{data:profiles, error:profileError}]=await Promise.all([
    supabaseClient.from("staff_position_slots").select("slot_key,slot_label,account_role,work_role,profile_id,sort_order").order("sort_order"),
    supabaseClient.from("profiles").select("id,full_name,email,role,work_role").eq("active",true)
  ]);
  if(error||profileError){host.innerHTML='<div class="empty">Không tải được vị trí mẫu hoặc hồ sơ nhân viên.</div>';return}
  const used=new Set((slots||[]).map(s=>s.profile_id).filter(Boolean));
  host.innerHTML=(slots||[]).map(slot=>{
    const candidates=(profiles||[]).filter(p=>p.role===slot.account_role&&(!used.has(p.id)||p.id===slot.profile_id));
    const opts='<option value="">Chưa liên kết tài khoản</option>'+candidates.map(p=>'<option value="'+esc(p.id)+'" '+(p.id===slot.profile_id?"selected":"")+'>'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
    const linked=(profiles||[]).find(p=>p.id===slot.profile_id);
    return '<article class="task-card"><div class="task-top"><div><div class="task-title">'+esc(slot.slot_label)+'</div><div class="task-meta">'+esc(slot.account_role==="admin"?"Admin":"Nhân viên")+' · '+esc(slot.work_role)+'</div></div><span class="pill '+(linked?"done":"todo")+'">'+(linked?"Đã liên kết":"Còn trống")+'</span></div><div class="two-col"><label>Tài khoản<select data-position-profile="'+esc(slot.slot_key)+'">'+opts+'</select></label><button class="btn btn-light" type="button" data-save-position="'+esc(slot.slot_key)+'">Lưu vị trí</button></div></article>';
  }).join("")||'<div class="empty">Chưa có vị trí mẫu.</div>';
  host.querySelectorAll("[data-save-position]").forEach(button=>button.addEventListener("click",async()=>{
    const key=button.dataset.savePosition,profileId=host.querySelector('[data-position-profile="'+key+'"]').value||null;
    button.disabled=true;button.textContent="Đang lưu...";
    const {error}=await supabaseClient.from("staff_position_slots").update({profile_id:profileId}).eq("slot_key",key);
    if(error){msg("positionMessage","Không lưu được. Mỗi tài khoản chỉ liên kết với một vị trí.");button.disabled=false;button.textContent="Lưu vị trí";return}
    msg("positionMessage","Đã lưu vị trí mẫu.",false);await loadPositionSlots();
  }));
}
$("refreshPositionsBtn")?.addEventListener("click",loadPositionSlots);

async function loadStaff(){
  const host=$("staffList");if(!host)return;host.innerHTML='<div class="empty">Đang tải...</div>';
  const {data,error}=await supabaseClient.from("profiles").select("id,full_name,email,role,active,work_role").order("created_at",{ascending:false});
  if(error){host.innerHTML='<div class="empty">Không tải được tài khoản. Chỉ quản lý chính được xem và cập nhật hồ sơ.</div>';return}
  if(!data?.length){host.innerHTML='<div class="empty">Chưa có tài khoản đăng ký.</div>';return}
  const option=(value,current,label)=>'<option value="'+value+'" '+(current===value?'selected':'')+'>'+label+'</option>';
  host.innerHTML=data.map(p=>'<article class="task-card staff-card"><div class="task-top"><div><div class="task-title">'+esc(p.full_name||"Chưa có tên")+'</div><div class="task-meta">'+esc(p.email||"")+'</div></div><span class="pill '+(p.active?"done":"todo")+'">'+(p.active?"Đang hoạt động":"Chờ kích hoạt")+'</span></div><div class="two-col"><label>Trạng thái<select data-active="'+esc(p.id)+'">'+option("true",String(p.active),"Đang hoạt động")+option("false",String(p.active),"Chờ kích hoạt")+'</select></label><label>Quyền<select data-role="'+esc(p.id)+'">'+option("employee",p.role,"Nhân viên")+option("admin",p.role,"Admin")+'</select></label><label>Vị trí công việc<select data-work-role="'+esc(p.id)+'">'+option("unassigned",p.work_role,"Chưa phân loại")+option("intake",p.work_role,"Cố vấn dịch vụ")+option("technician",p.work_role,"Kỹ thuật viên")+option("warehouse",p.work_role,"Nhân viên kho")+option("manager",p.work_role,"Quản lý")+'</select></label><button class="btn btn-light" type="button" data-save-staff="'+esc(p.id)+'">Lưu thay đổi</button></div></article>').join("");
  host.querySelectorAll("[data-save-staff]").forEach(button=>button.addEventListener("click",async()=>{
    const id=button.dataset.saveStaff;
    const changes={active:host.querySelector('[data-active="'+id+'"]').value==="true",role:host.querySelector('[data-role="'+id+'"]').value,work_role:host.querySelector('[data-work-role="'+id+'"]').value};
    button.disabled=true;button.textContent="Đang lưu...";
    const {error}=await supabaseClient.from("profiles").update(changes).eq("id",id);
    if(error){msg("staffMessage","Không lưu được. Tài khoản này có thể cần quyền quản lý chính hoặc bị khóa bởi quy tắc bảo vệ Admin.");button.disabled=false;button.textContent="Lưu thay đổi";return}
    toast("Đã cập nhật hồ sơ.");await loadStaff();await loadAdvisorSetup();await loadEmployees();
  }));
}
async function loadTechVehicles(){
  const host=$("technicianVehicles");if(!host)return;host.innerHTML='<div class="empty">Đang tải xe...</div>';
  const {data,error}=await supabaseClient.from("vehicle_intakes")
    .select("id,plate_number,customer_name,vehicle_model,document_type,image_path,station_no,received_at,status,admin_closed_at,admin_close_reason,is_urgent,expected_delivery_at,assignments:vehicle_intake_technicians!inner(technician_id,status,pause_reason,started_at,completed_at,unassigned_at)")
    .eq("assignments.technician_id",currentUser.id)
    .is("assignments.unassigned_at",null)
    .order("received_at",{ascending:false})
    .limit(100);
  if(error){host.innerHTML='<div class="empty">Không tải được danh sách xe được giao.</div>';console.error(error);return}
  if(!data?.length){host.innerHTML='<div class="empty">Chưa có xe nào được phân công.</div>';return}
  const [signed,eventResult]=await Promise.all([
    Promise.all(data.map(row=>supabaseClient.storage.from("vehicle-intakes").createSignedUrl(row.image_path,600))),
    supabaseClient.from("vehicle_intake_technician_events")
      .select("vehicle_intake_id,event_type,created_at")
      .eq("technician_id",currentUser.id)
      .in("vehicle_intake_id",data.map(row=>row.id))
      .order("created_at",{ascending:true})
  ]);
  if(eventResult.error){
    host.innerHTML='<div class="empty">Không tải được lịch sử thời gian làm việc. Vui lòng tải lại.</div>';
    console.error("Technician work-time events could not be loaded:",eventResult.error);
    return;
  }
  const eventsByIntake={};
  (eventResult.data||[]).forEach(ev=>(eventsByIntake[ev.vehicle_intake_id]??=[]).push(ev));
  const labels={assigned:"Chờ bắt đầu",in_progress:"Đang làm",paused:"Tạm dừng",completed:"Hoàn thành"};
  host.innerHTML=data.map((r,i)=>{
    const assignment=(r.assignments||[]).find(a=>a.technician_id===currentUser.id);
    const status=assignment?.status||"assigned";
    const workMs=calculateTechnicianWorkMs(eventsByIntake[r.id],assignment);
    const isRunning=status==="in_progress";
    let actions="";
    if(r.status==="closed"&&r.admin_closed_at&&status!=="completed"){
      actions='<button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="completed">Xác nhận hoàn thành</button>';
    }else if(r.status!=="closed"){
      if(status==="assigned")actions='<button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="in_progress">Bắt đầu làm</button>';
      if(status==="in_progress")actions='<button class="btn btn-light" type="button" data-intake-progress="'+r.id+'" data-progress-status="paused">Tạm dừng</button><button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="completed">Hoàn thành</button>';
      if(status==="paused")actions='<button class="btn btn-light" type="button" data-intake-progress="'+r.id+'" data-progress-status="in_progress">Tiếp tục</button><button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="completed">Hoàn thành</button>';
    }
    const intakeLabel=r.status==="closed"?(r.admin_closed_at?"Đóng bởi Admin":"Đã hoàn thành"):r.status==="assigned"?"Đã phân công":"Mới tiếp nhận";
    return '<article class="task-card"><div class="task-top"><div class="task-title">'+esc(r.plate_number||"Chưa có biển số")+'</div><span class="pill '+esc(r.status)+'">'+esc(intakeLabel)+'</span></div>'+
      '<div class="task-meta"><span>Tiến độ của bạn: '+esc(labels[status]||status)+'</span><span>Thời gian thực làm: <strong data-work-timer data-base-ms="'+workMs+'" data-running-since="'+(isRunning?Date.now():"")+'">'+formatWorkDuration(workMs)+'</strong></span><span>Vị trí '+r.station_no+'</span><span>'+esc(fmtDate(r.received_at))+'</span></div>'+
      (r.is_urgent?'<div class="task-notes"><strong>XE GẤP</strong></div>':"")+
      (r.expected_delivery_at?'<div class="task-meta"><strong>Dự kiến giao xe: '+esc(fmtDate(r.expected_delivery_at))+'</strong></div>':"")+
      '<div class="task-meta"><span>'+esc(r.customer_name||"")+'</span><span>'+esc(r.vehicle_model||"")+'</span></div>'+
      (status==="paused"&&assignment?.pause_reason?'<div class="task-notes"><strong>Lý do tạm dừng:</strong> '+esc(assignment.pause_reason)+'</div>':"")+
      (r.admin_closed_at&&r.admin_close_reason?'<div class="task-notes"><strong>Ghi chú đóng hồ sơ:</strong> '+esc(r.admin_close_reason)+'</div>':"")+
      (signed[i].data?.signedUrl?'<a href="'+esc(signed[i].data.signedUrl)+'" target="_blank" rel="noopener">Xem ảnh hồ sơ</a>':"")+
      (actions?'<div class="task-actions">'+actions+'</div>':"")+'</article>';
  }).join("");
  host.querySelectorAll("[data-intake-progress]").forEach(button=>button.addEventListener("click",()=>updateVehicleTechnicianStatus(button.dataset.intakeProgress,button.dataset.progressStatus)));
  startWorkTimerRefresh();
}

async function updateVehicleTechnicianStatus(intakeId,status){
  let pauseReason=null;
  if(status==="paused"){
    pauseReason=window.prompt("Nhập lý do tạm dừng:");
    if(!pauseReason?.trim()){toast("Cần ghi lý do để tạm dừng.");return}
  }
  const {error}=await supabaseClient.rpc("update_vehicle_intake_technician_status",{
    p_vehicle_intake_id:intakeId,
    p_status:status,
    p_pause_reason:pauseReason
  });
  if(error){toast(error.message||"Chưa cập nhật được tiến độ xe.");console.error(error);return}
  toast("Đã cập nhật tiến độ xe.");
  await loadTechVehicles();
}

$("refreshStaffBtn")?.addEventListener("click",loadStaff);
$("refreshTechVehiclesBtn")?.addEventListener("click",loadTechVehicles);

async function loadAdvisorSetup(){
  const {data,error}=await supabaseClient.from("profiles").select("id,full_name,email,work_role").eq("active",true).eq("role","employee").order("full_name");
  if(error){msg("stationMessage","Không tải được danh sách nhân viên.");return}
  employees=data||[];
  $("stationEmployee").innerHTML='<option value="">Chọn nhân viên</option>'+employees.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
  $("technicianEmployee").innerHTML='<option value="">Chọn kỹ thuật viên</option>'+employees.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
  $("warehouseEmployee").innerHTML='<option value="">Chọn nhân viên kho</option>'+employees.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
}
$("stationForm").addEventListener("submit",async e=>{
  e.preventDefault();
  const employeeId=$("stationEmployee").value, station=Number($("stationNumber").value);
  msg("stationMessage","Đang lưu phân công...",false);
  const old=await supabaseClient.from("intake_station_users").delete().eq("profile_id",employeeId);
  if(old.error){msg("stationMessage","Không cập nhật được vị trí cũ. Cần tài khoản quản lý chính.");return}
  const {error}=await supabaseClient.from("intake_station_users").upsert({profile_id:employeeId,station_no:station},{onConflict:"station_no"});
  if(error){msg("stationMessage","Không lưu được. Cần tài khoản quản lý chính và vị trí có thể đang được sử dụng.");return}
  const {error:roleError}=await supabaseClient.from("profiles").update({work_role:"intake"}).eq("id",employeeId);
  if(roleError){msg("stationMessage","Đã gán vị trí nhưng chưa đổi được vai trò. Kiểm tra quyền quản lý chính.");return}
  msg("stationMessage","Đã gán vị trí tiếp nhận.",false); await loadAdvisorSetup(); await loadIntakes();
});
$("intakeImage").addEventListener("change",()=>{lastOcrText="";const f=$("intakeImage").files[0];if(f&&f.size>8*1024*1024){$("intakeImage").value="";msg("intakeMessage","Ảnh vượt quá giới hạn 8 MB.");}});
$("ocrButton").addEventListener("click",async()=>{
  const file=$("intakeImage").files[0]; if(!file){msg("intakeMessage","Chọn ảnh trước khi đọc biển số.");return}
  if(!window.Tesseract){msg("intakeMessage","Không tải được công cụ OCR. Bạn có thể nhập biển số thủ công.");return}
  $("ocrButton").disabled=true;$("ocrButton").textContent="Đang nhận dạng...";
  try{
    const {data}=await window.Tesseract.recognize(file,"eng");
    // Keep the original OCR output separate from the plate the advisor may edit.
    lastOcrText=data.text||"";
    const text=lastOcrText.toUpperCase().replace(/\s+/g," ");
    const match=text.match(/\b\d{2}\s*[A-Z]{1,2}\s*[-.]?\s*\d{4,5}\b/);
    if(match){$("intakePlate").value=match[0].replace(/\s+/g,"").replace(/(\d{2}[A-Z]{1,2})(\d{4,5})/,"$1-$2");msg("intakeMessage","OCR đã gợi ý biển số. Vui lòng kiểm tra lại trước khi lưu.",false)}
    else msg("intakeMessage","Chưa đọc được biển số rõ ràng. Vui lòng nhập thủ công.");
  }catch(err){console.error(err);msg("intakeMessage","OCR gặp lỗi. Vui lòng nhập biển số thủ công.")}
  finally{$("ocrButton").disabled=false;$("ocrButton").textContent="Đọc biển số từ ảnh"}
});
$("intakeForm").addEventListener("submit",async e=>{
  e.preventDefault();const file=$("intakeImage").files[0];
  if(!stationNo){msg("intakeMessage","Tài khoản chưa được gán vị trí tiếp nhận.");return}
  if(!file||file.size>8*1024*1024){msg("intakeMessage","Chọn một ảnh hợp lệ, tối đa 8 MB.");return}
  const plate=$("intakePlate").value.trim().toUpperCase();
  if(!/^\d{2}[A-Z]{1,2}-?\d{4,5}$/.test(plate)){msg("intakeMessage","Kiểm tra định dạng biển số, ví dụ 50H-00123.");return}
  msg("intakeMessage","Đang tải ảnh và lưu hồ sơ...",false);
  const ext=file.type==="image/png"?"png":file.type==="image/webp"?"webp":"jpg";
  const path=currentUser.id+"/"+crypto.randomUUID()+"."+ext;
  const {error:uploadError}=await supabaseClient.storage.from("vehicle-intakes").upload(path,file,{contentType:file.type,upsert:false});
  if(uploadError){msg("intakeMessage","Tải ảnh thất bại: "+uploadError.message);return}
  const record={plate_number:plate,customer_name:$("intakeCustomer").value.trim()||null,vehicle_model:$("intakeModel").value.trim()||null,chassis_number:$("intakeChassis").value.trim()||null,document_type:$("intakeDocumentType").value,image_path:path,station_no:stationNo,received_by:currentUser.id,ocr_text:lastOcrText.trim()||null,admin_notes:$("intakeNotes").value.trim()||null,is_urgent:$("intakeUrgent").checked,expected_delivery_at:fromLocalDateTimeInput($("intakeExpectedDelivery").value)};
  const {data,error}=await supabaseClient.from("vehicle_intakes").insert(record).select("id").single();
  if(error){await supabaseClient.storage.from("vehicle-intakes").remove([path]);msg("intakeMessage","Không lưu được hồ sơ: "+error.message);return}
  
  $("intakeForm").reset();lastOcrText="";toast("Đã lưu tiếp nhận xe.");msg("intakeMessage","Đã lưu hồ sơ.",false);await loadIntakes();
});
$("warehouseForm").addEventListener("submit",async e=>{
  e.preventDefault();const id=$("warehouseEmployee").value;
  msg("warehouseMessage","Đang cập nhật vai trò...",false);
  const {error}=await supabaseClient.from("profiles").update({work_role:"warehouse"}).eq("id",id);
  if(error){msg("warehouseMessage","Không cập nhật được. Cần tài khoản quản lý chính.");return}
  msg("warehouseMessage","Đã gán vai trò nhân viên kho.",false);await loadAdvisorSetup();
});
$("technicianForm").addEventListener("submit",async e=>{
  e.preventDefault();const id=$("technicianEmployee").value;
  msg("technicianMessage","Đang cập nhật vai trò...",false);
  const {error}=await supabaseClient.from("profiles").update({work_role:"technician"}).eq("id",id);
  if(error){msg("technicianMessage","Không cập nhật được. Cần tài khoản quản lý chính.");return}
  msg("technicianMessage","Đã gán vai trò kỹ thuật viên.",false);await loadAdvisorSetup();await loadIntakes();
});

async function loadWarehouseQueue(){
  const host=$("warehouseQueue");if(!host)return;
  host.innerHTML='<div class="empty">Đang tải danh sách phụ tùng...</div>';
  const {data,error}=await supabaseClient.rpc("get_outside_parts_purchase_queue");
  if(error){host.innerHTML='<div class="empty">Không tải được danh sách mua ngoài. Vui lòng kiểm tra quyền nhân viên kho.</div>';console.error(error);return}
  if(!data?.length){host.innerHTML='<div class="empty">Hiện không có xe cần mua phụ tùng ngoài.</div>';return}
  host.innerHTML=data.map(row=>{
    const purchased=new Set(row.outside_parts_purchased||[]);
    const parts=(row.outside_parts||[]).map(part=>{
      const done=purchased.has(part);
      return '<div class="task-actions"><span>'+esc(part)+'</span><button class="btn '+(done?'btn-light':'btn-primary')+'" type="button" data-mark-part="'+esc(row.vehicle_intake_id)+'" data-part="'+esc(part)+'" data-purchased="'+(done?'false':'true')+'">'+(done?'Đã mua hàng ✓':'Đánh dấu đã mua')+'</button></div>';
    }).join("");
    const complete=(row.outside_parts||[]).length>0&&(row.outside_parts||[]).every(part=>purchased.has(part));
    return '<article class="task-card"><div class="task-top"><strong>'+esc(row.plate_number||"Chưa có biển số")+'</strong><span class="pill '+(complete?'done':'doing')+'">'+(complete?'ĐÃ ĐỦ PHỤ TÙNG':'CẦN MUA')+'</span></div><div class="task-meta">'+esc(row.vehicle_model||"")+'</div><div class="task-notes"><strong>Phụ tùng:</strong>'+parts+'</div><div class="task-meta">CVDV: '+esc(row.advisor_name||"")+'</div></article>';
  }).join("");
  host.querySelectorAll("[data-mark-part]").forEach(btn=>btn.addEventListener("click",async()=>{
    btn.disabled=true;
    const {error}=await supabaseClient.rpc("set_outside_part_purchased",{
      p_vehicle_intake_id:btn.dataset.markPart,
      p_part_name:btn.dataset.part,
      p_is_purchased:btn.dataset.purchased==="true"
    });
    if(error){toast(error.message||"Không cập nhật được trạng thái mua hàng.");btn.disabled=false;console.error(error);return}
    toast(btn.dataset.purchased==="true"?"Đã xác nhận mua phụ tùng.":"Đã chuyển phụ tùng về trạng thái cần mua.");
    await loadWarehouseQueue();
    if(profile?.role==="admin"||profile?.work_role==="intake")await loadIntakes();
  }));
}
$("refreshWarehouseBtn")?.addEventListener("click",loadWarehouseQueue);
// Warehouse reads are served by a role-guarded RPC; refresh periodically because row-level realtime intentionally does not expose full vehicle records to warehouse accounts.
setInterval(()=>{if(!document.hidden&&profile?.work_role==="warehouse")loadWarehouseQueue()},30000);
document.addEventListener("visibilitychange",()=>{if(!document.hidden&&profile?.work_role==="warehouse")loadWarehouseQueue()});

async function loadIntakes(){
  const host=$("intakeHistory");if(!host)return;host.innerHTML='<div class="empty">Đang tải lịch sử...</div>';
  let q=supabaseClient.from("vehicle_intakes")
    .select("id,plate_number,customer_name,vehicle_model,document_type,image_path,station_no,received_at,status,admin_notes,received_by,closed_at,admin_closed_at,admin_close_reason,is_urgent,expected_delivery_at,outside_parts,outside_parts_purchased")
    .order("received_at",{ascending:false}).limit(100);
  if(profile.work_role==="intake")q=q.eq("received_by",currentUser.id);
  const {data,error}=await q;
  if(error){host.innerHTML='<div class="empty">Không tải được lịch sử tiếp nhận.</div>';console.error(error);return}
  const techStatusResult=await supabaseClient.rpc("get_technician_work_status");
  const techStatusHost=$("technicianWorkStatus");
  if(techStatusHost){
    if(techStatusResult.error){
      techStatusHost.innerHTML='<div class="empty">Chưa tải được tình trạng KTV. Vui lòng làm mới.</div>';
      console.error("Technician work status could not be loaded:",techStatusResult.error);
    }else{
      const rows=techStatusResult.data||[];
      techStatusHost.innerHTML=rows.length?rows.map(x=>'<article class="task-card"><div class="task-top"><strong>'+esc(x.technician_name)+'</strong><span class="pill '+(x.work_status==="busy"?"doing":"done")+'">'+(x.work_status==="busy"?"ĐANG BẬN":"ĐANG RẢNH")+'</span></div>'+(x.work_status==="busy"?'<div class="task-meta">Đang làm: '+esc(x.plate_number||"Xe chưa rõ biển số")+' · '+esc(x.vehicle_model||"")+'</div>':"")+'</article>').join(""):'<div class="empty">Chưa có kỹ thuật viên đang hoạt động.</div>';
    }
  }
  if(!data?.length){host.innerHTML='<div class="empty">Chưa có xe nào được tiếp nhận.</div>';return}

  const isAdmin=profile.role==="admin";
  const techRes=isAdmin
    ? await supabaseClient.from("profiles").select("id,full_name,active").eq("work_role","technician").eq("active",true).order("full_name")
    : {data:[]};
  if(isAdmin && techRes.error){
    host.innerHTML='<div class="empty">Không tải được danh sách kỹ thuật viên để phân công. Vui lòng tải lại.</div>';
    console.error("Active technicians could not be loaded:",techRes.error);
    return;
  }
  const assignments=await supabaseClient.from("vehicle_intake_technicians")
    .select("vehicle_intake_id,technician_id,status,pause_reason,started_at,completed_at,unassigned_at,profile:profiles!vehicle_intake_technicians_technician_id_fkey(full_name,active)")
    .in("vehicle_intake_id",data.map(row=>row.id))
    .is("unassigned_at",null);
  if(assignments.error){
    host.innerHTML='<div class="empty">Không tải được tiến độ kỹ thuật viên. Vui lòng kiểm tra quyền truy cập dữ liệu và thử tải lại.</div>';
    console.error("Vehicle intake assignments could not be loaded:",assignments.error);
    return;
  }
  const byIntake={};
  (assignments.data||[]).forEach(a=>(byIntake[a.vehicle_intake_id]??=[]).push(a));

  const events=isAdmin
    ? await supabaseClient.from("vehicle_intake_technician_events")
        .select("vehicle_intake_id,event_type,previous_status,new_status,reason,created_at,actor:profiles!vehicle_intake_technician_events_actor_id_fkey(full_name),technician:profiles!vehicle_intake_technician_events_technician_id_fkey(full_name)")
        .in("vehicle_intake_id",data.map(row=>row.id))
        .order("created_at",{ascending:false})
    : {data:[]};
  if(isAdmin && events.error){
    host.innerHTML='<div class="empty">Không tải được lịch sử thao tác phân công. Dữ liệu tiến độ chưa thể hiển thị đầy đủ; vui lòng tải lại.</div>';
    console.error("Vehicle intake audit events could not be loaded:",events.error);
    return;
  }
  const eventsByIntake={};
  (events.data||[]).forEach(ev=>(eventsByIntake[ev.vehicle_intake_id]??=[]).push(ev));

  const signed=await Promise.all(data.map(row=>supabaseClient.storage.from("vehicle-intakes").createSignedUrl(row.image_path,600)));
  const statusLabels={assigned:"Chờ bắt đầu",in_progress:"Đang làm",paused:"Tạm dừng",completed:"Hoàn thành",cancelled:"Đã gỡ"};
  const eventLabels={assigned:"Phân công",unassigned:"Gỡ phân công",started:"Bắt đầu",paused:"Tạm dừng",resumed:"Tiếp tục",completed:"Hoàn thành",admin_closed:"Admin đóng ngoại lệ"};

  host.innerHTML=data.map((r,i)=>{
    const currentAssignments=byIntake[r.id]||[];
    const techLine=currentAssignments.map(a=>{
      const name=a.profile?.full_name||"Kỹ thuật viên";
      return esc(name)+": "+esc(statusLabels[a.status]||a.status)+(a.status==="paused"&&a.pause_reason?" — "+esc(a.pause_reason):"");
    }).join(" · ")||(profile.work_role==="intake"?"Chưa có dữ liệu phân công để hiển thị":"Chưa phân công");
    const history=(eventsByIntake[r.id]||[]).slice(0,5).map(ev=>{
      const actor=ev.actor?.full_name||"Hệ thống";
      const technician=ev.technician?.full_name;
      return '<div class="task-notes"><strong>'+esc(eventLabels[ev.event_type]||ev.event_type)+'</strong>'+
        (technician?' · '+esc(technician):"")+' · '+esc(actor)+' · '+esc(fmtDate(ev.created_at))+
        (ev.reason?' — '+esc(ev.reason):"")+'</div>';
    }).join("");
    const intakeLabel=r.status==="closed"?(r.admin_closed_at?"Đóng ngoại lệ bởi Admin":"Đã hoàn thành"):r.status==="assigned"?"Đã phân công":"Mới tiếp nhận";
    const partsText=(r.outside_parts||[]).join("\n");
    const advisorDetails=(r.status!=="closed"&&(profile.work_role==="intake"&&r.received_by===currentUser.id||isAdmin))
      ? '<div class="task-actions"><label><input type="checkbox" data-urgent="'+r.id+'" '+(r.is_urgent?"checked":"")+'> Xe gấp</label><label>Giờ giao xe dự kiến<input type="datetime-local" data-delivery="'+r.id+'" value="'+esc(toLocalDateTimeInput(r.expected_delivery_at))+'"></label><button class="btn btn-light" type="button" data-save-advisor-details="'+r.id+'">Lưu giờ giao xe</button><label>Phụ tùng cần mua ngoài<textarea data-outside-parts="'+r.id+'" rows="2" maxlength="2500" placeholder="Mỗi phụ tùng một dòng">'+esc(partsText)+'</textarea></label><button class="btn btn-light" type="button" data-save-outside-parts="'+r.id+'">Lưu phụ tùng mua ngoài</button></div>'
      : (r.is_urgent||r.expected_delivery_at?'<div class="task-meta">'+(r.is_urgent?'<strong>XE GẤP</strong>':"")+(r.expected_delivery_at?'<strong>Dự kiến giao: '+esc(fmtDate(r.expected_delivery_at))+'</strong>':"")+'</div>':"");
    const options=(techRes.data||[]).map(t=>'<option value="'+esc(t.id)+'" '+(currentAssignments.some(a=>a.technician_id===t.id)?"selected":"")+'>'+esc(t.full_name||"Kỹ thuật viên")+(t.active?"":" · Đã khóa")+'</option>').join("");
    const adminControls=isAdmin
      ? '<div class="task-actions"><select multiple data-tech-choice="'+r.id+'" aria-label="Chọn kỹ thuật viên" size="3" '+(r.status==="closed"?"disabled":"")+'>'+options+'</select><button class="btn btn-light" type="button" data-assign-intake="'+r.id+'" '+(r.status==="closed"?"disabled":"")+'>Lưu phân công</button>'+
        (r.status!=="closed"?'<button class="btn btn-light" type="button" data-admin-close="'+r.id+'">Đóng ngoại lệ</button>':"")+'</div>'
      : "";
    return '<article class="task-card"><div class="task-top"><div class="task-title">'+esc(r.plate_number||"Chưa có biển số")+'</div><span class="pill '+esc(r.status)+'">'+esc(intakeLabel)+'</span></div>'+
      '<div class="task-meta"><span>Vị trí '+r.station_no+'</span><span>'+esc(fmtDate(r.received_at))+'</span><span>'+esc(r.document_type==="quotation"?"Báo giá":"Phiếu kiểm tra")+'</span></div>'+
      (r.is_urgent?'<div class="task-notes"><strong>XE GẤP</strong></div>':"")+
      (r.expected_delivery_at?'<div class="task-meta"><strong>Dự kiến giao xe: '+esc(fmtDate(r.expected_delivery_at))+'</strong></div>':"")+
      '<div class="task-meta"><span>'+esc(r.customer_name||"")+'</span><span>'+esc(r.vehicle_model||"")+'</span></div>'+
      (signed[i].data?.signedUrl?'<a href="'+esc(signed[i].data.signedUrl)+'" target="_blank" rel="noopener">Xem ảnh hồ sơ</a>':"")+
      '<div class="task-meta">Tiến độ kỹ thuật viên: '+techLine+'</div>'+
      (isAdmin&&r.admin_close_reason?'<div class="task-notes"><strong>Lý do Admin đóng:</strong> '+esc(r.admin_close_reason)+'</div>':"")+
      (r.outside_parts?.length?'<div class="task-notes"><strong>Phụ tùng mua ngoài:</strong> '+r.outside_parts.map(part=>esc(part)+' — '+((r.outside_parts_purchased||[]).includes(part)?'<strong>ĐÃ MUA</strong>':'<span>CHỜ MUA</span>')).join(' · ')+'</div>':"")+history+advisorDetails+adminControls+'</article>';
  }).join("");

  host.querySelectorAll("[data-assign-intake]").forEach(btn=>btn.addEventListener("click",async()=>{
    const id=btn.dataset.assignIntake;
    const selected=[...host.querySelectorAll('[data-tech-choice="'+id+'"] option:checked')].map(o=>o.value);
    btn.disabled=true;
    const {error}=await supabaseClient.rpc("replace_vehicle_intake_technicians",{
      p_vehicle_intake_id:id,
      p_technician_ids:selected
    });
    if(error){toast(error.message||"Không cập nhật được phân công.");btn.disabled=false;console.error(error);return}
    if(selected.length)await supabaseClient.functions.invoke("push-notifications",{body:{action:"vehicle-assigned",vehicle_intake_id:id}}).catch(error=>console.warn("Push notification failed",error));
    toast("Đã cập nhật kỹ thuật viên.");await loadIntakes();
  }));

  host.querySelectorAll("[data-save-advisor-details]").forEach(btn=>btn.addEventListener("click",async()=>{
    const id=btn.dataset.saveAdvisorDetails;
    const urgent=host.querySelector('[data-urgent="'+id+'"]').checked;
    const delivery=fromLocalDateTimeInput(host.querySelector('[data-delivery="'+id+'"]').value);
    btn.disabled=true;
    const {error}=await supabaseClient.rpc("update_vehicle_intake_advisor_details",{
      p_vehicle_intake_id:id,p_is_urgent:urgent,p_expected_delivery_at:delivery
    });
    if(error){toast(error.message||"Không lưu được giờ giao xe.");btn.disabled=false;console.error(error);return}
    toast("Đã cập nhật xe gấp và thời gian giao xe.");await loadIntakes();
  }));

  host.querySelectorAll("[data-save-outside-parts]").forEach(btn=>btn.addEventListener("click",async()=>{
    const id=btn.dataset.saveOutsideParts;
    const raw=host.querySelector('[data-outside-parts="'+id+'"]').value;
    const parts=[...new Set(raw.split(/[\n,;]+/).map(x=>x.trim()).filter(Boolean))];
    if(parts.length>20||parts.some(x=>x.length>120)){toast("Tối đa 20 loại phụ tùng, mỗi tên không quá 120 ký tự.");return}
    btn.disabled=true;
    const {error}=await supabaseClient.rpc("update_vehicle_intake_outside_parts",{p_vehicle_intake_id:id,p_outside_parts:parts});
    if(error){toast(error.message||"Không lưu được phụ tùng mua ngoài.");btn.disabled=false;console.error(error);return}
    toast("Đã cập nhật danh sách phụ tùng mua ngoài.");await loadIntakes();
  }));

  host.querySelectorAll("[data-admin-close]").forEach(btn=>btn.addEventListener("click",async()=>{
    const reason=window.prompt("Nhập lý do Admin đóng hồ sơ:");
    if(!reason?.trim()){toast("Cần ghi lý do để đóng hồ sơ.");return}
    btn.disabled=true;
    const {error}=await supabaseClient.rpc("admin_close_vehicle_intake",{
      p_vehicle_intake_id:btn.dataset.adminClose,
      p_reason:reason.trim()
    });
    if(error){toast(error.message||"Không đóng được hồ sơ.");btn.disabled=false;console.error(error);return}
    toast("Đã đóng hồ sơ ngoại lệ và lưu lý do.");await loadIntakes();
  }));
}

$("refreshIntakesBtn")?.addEventListener("click",loadIntakes);

init();
