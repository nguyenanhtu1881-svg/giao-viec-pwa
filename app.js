// Browsers require a user gesture before audio can play. Background notifications
// use the operating system's notification sound settings instead.
let notificationAudio=null;
function unlockNotificationAudio(){
  try{
    const AudioContextClass=window.AudioContext||window.webkitAudioContext;
    if(!AudioContextClass)return;
    if(!notificationAudio)notificationAudio=new AudioContextClass();
    if(notificationAudio.state==="suspended")notificationAudio.resume().catch(()=>{});
  }catch(error){console.warn("Notification audio unavailable",error);}
}
document.addEventListener("pointerdown",unlockNotificationAudio,{passive:true});
document.addEventListener("keydown",unlockNotificationAudio);
let lastNotificationChimeAt=0;
function playNotificationChime(){
  if(document.visibilityState!=="visible"||!notificationAudio||notificationAudio.state!=="running")return;
  const now=Date.now();
  if(now-lastNotificationChimeAt<1200)return;
  lastNotificationChimeAt=now;
  try{
    const ctx=notificationAudio, start=ctx.currentTime;
    [880,1174].forEach((frequency,i)=>{
      const oscillator=ctx.createOscillator(), gain=ctx.createGain(), t=start+i*0.16;
      oscillator.type="sine";oscillator.frequency.value=frequency;
      gain.gain.setValueAtTime(0,t);
      gain.gain.linearRampToValueAtTime(0.18,t+0.015);
      gain.gain.exponentialRampToValueAtTime(0.001,t+0.22);
      oscillator.connect(gain);gain.connect(ctx.destination);
      oscillator.start(t);oscillator.stop(t+0.23);
      oscillator.onended=()=>{oscillator.disconnect();gain.disconnect();};
    });
  }catch(error){console.warn("Notification chime failed",error);}
}

// Normalize common Vietnamese plate layouts, preserving letter/digit positions.
function extractOcrPlate(value){
  const raw=String(value||"").toUpperCase();
  const m=raw.match(/(?:^|[^A-Z0-9])(\d{2})\s*([A-Z]{1,2})\s*[-.]?\s*(\d{3})\s*[.]?\s*(\d{2})(?=$|[^A-Z0-9])/)
    ||raw.match(/(?:^|[^A-Z0-9])(\d{2})\s*([A-Z]{1,2})\s*[-.]?\s*(\d{4})(?=$|[^A-Z0-9])/);
  return m?m[1]+m[2]+"-"+m[3]+(m[4]||""):"";
}
// OCR on the original plus enlarged center/lower crops. No image is sent to an OCR API.
async function readIntakePlate(file, isCurrent){
  const bitmap=await createImageBitmap(file);
  let worker;
  const results=[];
  try{
    if(!isCurrent())return {plate:"",text:""};
    worker=await window.Tesseract.createWorker("eng",1);
    await worker.setParameters({tessedit_char_whitelist:"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-. ",preserve_interword_spaces:"1"});
    const regions=[[0,0,1,1],[0.08,0.30,0.84,0.65],[0.20,0.40,0.60,0.55]];
    for(const [x,y,w,h] of regions){
      if(!isCurrent())break;
      const canvas=document.createElement("canvas");
      const sw=Math.max(1,Math.round(bitmap.width*w)),sh=Math.max(1,Math.round(bitmap.height*h));
      const scale=Math.min(2,1800/Math.max(sw,sh));
      canvas.width=Math.max(1,Math.round(sw*scale));canvas.height=Math.max(1,Math.round(sh*scale));
      const ctx=canvas.getContext("2d",{willReadFrequently:true});
      ctx.filter="grayscale(1) contrast(1.35)";
      ctx.drawImage(bitmap,Math.round(bitmap.width*x),Math.round(bitmap.height*y),sw,sh,0,0,canvas.width,canvas.height);
      const {data}=await worker.recognize(canvas);
      const text=data.text||"",plate=extractOcrPlate(text);
      results.push({text,plate,confidence:Number(data.confidence)||0});
    }
    const candidates=new Map();
    for(const item of results){if(!item.plate)continue;const prev=candidates.get(item.plate)||{count:0,confidence:0};prev.count++;prev.confidence=Math.max(prev.confidence,item.confidence);candidates.set(item.plate,prev);}
    const ranked=[...candidates.entries()].sort((a,b)=>b[1].count-a[1].count||b[1].confidence-a[1].confidence);
    // Conflicting candidates are not silently accepted.
    const plate=ranked.length===1?ranked[0][0]:"";
    return {plate,text:results.map(x=>x.text).join("\\n")};
  }finally{bitmap.close();if(worker)await worker.terminate();}
}

// 1) Dán Project URL và anon/public key của Supabase vào đây.
// Không bao giờ đưa service_role key vào mã chạy trên trình duyệt.
const SUPABASE_URL = "https://urxpcipislfpundiuwfq.supabase.co";
const SUPABASE_ANON_KEY = "sb_publishable_k0N3oSneYPHHi5Eb7iV3GA_mz6UXWPT";

const configured = SUPABASE_URL.startsWith("https://") && !SUPABASE_URL.includes("DAN_") && !SUPABASE_ANON_KEY.includes("DAN_");
const $ = (id) => document.getElementById(id);
function base64UrlToUint8Array(value){const pad="=".repeat((4-value.length%4)%4),raw=atob((value+pad).replace(/-/g,"+").replace(/_/g,"/"));return Uint8Array.from([...raw].map(x=>x.charCodeAt(0)))}
async function createIntakeSignedUrlMap(paths,contextLabel){
  const signedUrls=new Map();
  const uniquePaths=[...new Set(paths.filter(Boolean))];
  // Batch signed-URL creation to avoid one Storage request per image when a
  // manager or warehouse opens a large 90-day vehicle history.
  for(let offset=0;offset<uniquePaths.length;offset+=100){
    const batch=uniquePaths.slice(offset,offset+100);
    try{
      const {data,error}=await supabaseClient.storage.from("vehicle-intakes").createSignedUrls(batch,600);
      if(error){
        console.warn("Could not create "+contextLabel+" signed URLs",error);
        batch.forEach(path=>signedUrls.set(path,null));
        continue;
      }
      const returned=new Map((data||[]).map(item=>[item.path,item.signedUrl||null]));
      batch.forEach(path=>signedUrls.set(path,returned.get(path)||null));
    }catch(error){
      console.warn("Could not create "+contextLabel+" signed URLs",error);
      batch.forEach(path=>signedUrls.set(path,null));
    }
  }
  return signedUrls;
}
async function createIntakeImageUrls(rows){
  const signedUrls=await createIntakeSignedUrlMap(rows.map(row=>row.image_path),"vehicle intake image");
  return rows.map(row=>signedUrls.get(row.image_path)||null);
}
async function createIntakeAttachmentUrls(rows){
  const signedUrls=await createIntakeSignedUrlMap(rows.map(row=>row.storage_path),"vehicle attachment");
  return rows.map(row=>signedUrls.get(row.storage_path)||null);
}
const attachmentUploadsInProgress=new Set();
let supabaseClient = null, currentUser = null, profile = null, employees = [], tasks = [], taskHistory = [], activeFilter = "all", installPrompt = null, stationNo = null, lastOcrText = "", lastOcrPlate = "", intakeImageRevision = 0, taskAssignmentChannel = null, vehicleIntakeChannel = null, taskLoadSequence = 0, intakeLoadSequence = 0, techVehicleLoadSequence = 0, partsRequestRefreshInterval = null, vehicleIntakeRefreshTimeout = null, activeIntakeScreen = "queue", activeTechTab = "doing", activePartsTab = "pending", activeWarehouseTab = "pending";
const vehicleProgressUpdates = new Set();
const taskProgressUpdates = new Set();

const statusText = {todo:"Chưa làm", doing:"Đang làm", paused:"Tạm dừng", done:"Hoàn thành"};
function currentTaskAssignment(task){return (task.assignments||[]).find(a=>a.employee_id===currentUser?.id)}
function taskStatusForViewer(task){return profile?.role==="admin"?task.status:(currentTaskAssignment(task)?.status||task.status)}
function isLate(t){
  if(taskStatusForViewer(t)==="done"||!t.due_at)return false;
  const deadline=new Date(t.due_at).getTime();
  return Number.isFinite(deadline)&&deadline<Date.now();
}
function fmtDate(v){if(!v)return "Chưa có thời gian";const date=new Date(v);if(!Number.isFinite(date.getTime()))return "Thời gian không hợp lệ";return new Intl.DateTimeFormat("vi-VN",{day:"2-digit",month:"2-digit",year:"numeric",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}).format(date)}
function esc(v=""){return String(v).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]))}
let toastTimeout=null;
function toast(msg){
  const el=$("toast");
  if(toastTimeout)clearTimeout(toastTimeout);
  el.textContent=msg;
  el.classList.add("show");
  toastTimeout=setTimeout(()=>el.classList.remove("show"),2800);
}
function toastWithAction(message,label,action){
  const el=$("toast");
  if(toastTimeout)clearTimeout(toastTimeout);
  el.replaceChildren();
  const textNode=document.createElement("span");
  textNode.textContent=message;
  const button=document.createElement("button");
  button.type="button";
  button.className="btn btn-light";
  button.textContent=label;
  button.addEventListener("click",async()=>{
    button.disabled=true;
    try{await action();}
    catch(error){console.error("Toast action failed",error);toast(error?.message||"Không thực hiện được thao tác. Vui lòng tải lại.");}
  },{once:true});
  el.append(textNode,button);
  el.classList.add("show");
  toastTimeout=setTimeout(()=>el.classList.remove("show"),6000);
}
function show(el,on=true){$(el).classList.toggle("hidden",!on)}
function msg(id,text,isError=true){$(id).textContent=text;$(id).style.color=isError?"#d92d3a":"#16845b"}

function updateConnectivityStatus(){
  const notice=$("offlineNotice");
  if(!notice)return;
  notice.classList.toggle("hidden",navigator.onLine);
}
window.addEventListener("online",updateConnectivityStatus);
window.addEventListener("offline",updateConnectivityStatus);

async function init(){
  updateConnectivityStatus();
  if("serviceWorker" in navigator) navigator.serviceWorker.register("./sw.js").catch(()=>{});
  if(!configured){show("configNotice");return}
  supabaseClient=window.supabase.createClient(SUPABASE_URL,SUPABASE_ANON_KEY);
  await refreshSignupCaptcha();
  const {data:{session}}=await supabaseClient.auth.getSession();
  if(session) await enterApp(session.user);
  // Supabase invokes this callback while holding its auth lock. Defer profile
  // queries until after the callback returns to avoid an auth-lock deadlock.
  supabaseClient.auth.onAuthStateChange((_event,session)=>{
    if(session&&!currentUser){
      const userId=session.user.id;
      setTimeout(async()=>{
        try{
          const {data:{session:latestSession}}=await supabaseClient.auth.getSession();
          if(latestSession?.user?.id===userId&&!currentUser)await enterApp(latestSession.user);
        }catch(error){
          console.error("Could not initialize the signed-in session",error);
          msg("authMessage","Không thể tải phiên đăng nhập. Vui lòng thử đăng nhập lại.");
        }
      },0);
    }else if(!session){
      currentUser=null;profile=null;
      if(advisorClockInterval)clearInterval(advisorClockInterval);
      advisorClockInterval=null;
      if(partsRequestRefreshInterval)clearInterval(partsRequestRefreshInterval);
      partsRequestRefreshInterval=null;
      if(taskAssignmentChannel)supabaseClient.removeChannel(taskAssignmentChannel);
      taskAssignmentChannel=null;
      if(vehicleIntakeChannel)supabaseClient.removeChannel(vehicleIntakeChannel);
      vehicleIntakeChannel=null;
      document.body.classList.remove("advisor-workspace");show("appView",false);show("authView",true);show("logoutBtn",false);
    }
  });
}
let signupCaptchaChallengeId="";
async function refreshSignupCaptcha(){
  const image=$("signupCaptchaImage"),button=$("refreshSignupCaptchaBtn");
  if(!supabaseClient||!image)return;
  if(button)button.disabled=true;
  try{
    const {data,error}=await supabaseClient.functions.invoke("signup-by-username",{body:{action:"captcha"}});
    if(error||!data?.challenge_id||!data?.image_svg)throw new Error(data?.error||"Không tải được mã xác nhận.");
    signupCaptchaChallengeId=data.challenge_id;
    image.src="data:image/svg+xml;charset=utf-8,"+encodeURIComponent(data.image_svg);
    image.alt="Mã xác nhận đã tải";
    $("signupCaptchaAnswer").value="";
  }catch(error){
    signupCaptchaChallengeId="";
    image.removeAttribute("src");
    msg("signupMessage",error?.message||"Không tải được mã xác nhận. Vui lòng thử lại.");
  }finally{if(button)button.disabled=false}
}
$("refreshSignupCaptchaBtn").addEventListener("click",refreshSignupCaptcha);
$("signupCaptchaAnswer").addEventListener("input",()=>{$("signupCaptchaAnswer").value=$("signupCaptchaAnswer").value.toUpperCase().replace(/[^2-9A-HJ-NP-Z]/g,"").slice(0,5)});
let signupUsernameManuallyEdited=false;
$("signupUsername").addEventListener("input",()=>{signupUsernameManuallyEdited=true;});
$("signupName").addEventListener("input",()=>{
  if(signupUsernameManuallyEdited)return;
  const generated=$("signupName").value.normalize("NFD")
    .replace(/[\u0300-\u036f]/g,"")
    .replace(/[đĐ]/g,"d")
    .toLowerCase()
    .replace(/[^a-z0-9]/g,"")
    .slice(0,32);
  $("signupUsername").value=generated;
});
$("signupForm").addEventListener("submit",async e=>{
  e.preventDefault();
  if(!supabaseClient)return;
  const form=$("signupForm"),button=form.querySelector('button[type="submit"]');
  const full_name=$("signupName").value.trim();
  const username=$("signupUsername").value.trim().toLowerCase();
  const password=$("signupPassword").value;
  const requested_work_role=$("signupWorkRole").value;
  const captcha_answer=$("signupCaptchaAnswer").value.trim().toUpperCase();
  if(!full_name){msg("signupMessage","Vui lòng nhập họ và tên.");return}
  if(!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(username)){msg("signupMessage","Tên tài khoản gồm 3–32 ký tự: chữ thường, số, dấu chấm, gạch dưới hoặc gạch ngang.");return}
  if(!["intake","technician","parts_clerk","manager","warehouse"].includes(requested_work_role)){msg("signupMessage","Vui lòng chọn vị trí công việc.");return}
  if(password.length<6){msg("signupMessage","Mật khẩu cần ít nhất 6 ký tự.");return}
  if(!signupCaptchaChallengeId||!/^[2-9A-HJ-NP-Z]{5}$/.test(captcha_answer)){msg("signupMessage","Vui lòng nhập đúng 5 ký tự trong hình xác nhận.");return}
  button.disabled=true;
  msg("signupMessage","Đang tạo tài khoản...",false);
  try{
    const {data,error}=await supabaseClient.functions.invoke("signup-by-username",{body:{
      action:"register",full_name,username,password,requested_work_role,
      challenge_id:signupCaptchaChallengeId,captcha_answer
    }});
    if(error||!data?.success)throw new Error(data?.error||"Đăng ký chưa thành công. Vui lòng thử lại.");
    form.reset();
    signupUsernameManuallyEdited=false;
    signupCaptchaChallengeId="";
    msg("signupMessage","Đăng ký thành công. Tài khoản đang chờ quản lý kích hoạt.",false);
    await refreshSignupCaptcha();
  }catch(error){
    console.error("Signup failed",error);
    msg("signupMessage",error?.message||"Đăng ký chưa thành công. Vui lòng thử lại.");
    await refreshSignupCaptcha();
  }finally{button.disabled=false}
});
$("loginForm").addEventListener("submit",async e=>{
  e.preventDefault();if(!supabaseClient)return;
  const form=$("loginForm"),button=form.querySelector('button[type="submit"]');
  button.disabled=true;msg("authMessage","Đang đăng nhập...",false);
  try{
    const {data,error}=await supabaseClient.functions.invoke("login-by-username",{body:{username:$("username").value.trim().toLowerCase(),password:$("password").value}});
    if(error)throw error;
    if(!data?.access_token||!data?.refresh_token)throw new Error(data?.error||"Tên tài khoản hoặc mật khẩu không đúng.");
    const {error:sessionError}=await supabaseClient.auth.setSession({access_token:data.access_token,refresh_token:data.refresh_token});
    if(sessionError)throw sessionError;
  }catch(error){
    console.error("Login failed",error);
    msg("authMessage","Không đăng nhập được: "+(error?.message||"Lỗi kết nối. Vui lòng thử lại."));
  }finally{button.disabled=false}
});
async function removeCurrentPushSubscription(userId){
  if(!userId||!("serviceWorker" in navigator)||!("PushManager" in window))return;
  try{
    const registration=await navigator.serviceWorker.ready;
    const subscription=await registration.pushManager.getSubscription();
    if(!subscription)return;
    const {error}=await supabaseClient.from("push_subscriptions").delete()
      .eq("endpoint",subscription.endpoint).eq("profile_id",userId);
    if(error)throw error;
  }catch(error){
    // Keep logout available, but record that this device may still be linked
    // to the previous account until the subscription is synchronized again.
    console.warn("Could not unlink this device push subscription on sign-out",error);
  }
}
$("changePasswordForm")?.addEventListener("submit",async e=>{
  e.preventDefault();
  if(!supabaseClient||!currentUser?.email)return;
  const form=$("changePasswordForm"),button=form.querySelector('button[type="submit"]');
  const currentPassword=$("currentPassword").value;
  const newPassword=$("newPassword").value;
  const confirmPassword=$("confirmNewPassword").value;
  if(newPassword.length<8){msg("passwordMessage","Mật khẩu mới phải có ít nhất 8 ký tự.");return}
  if(newPassword!==confirmPassword){msg("passwordMessage","Mật khẩu nhập lại không khớp.");return}
  if(currentPassword===newPassword){msg("passwordMessage","Mật khẩu mới phải khác mật khẩu hiện tại.");return}
  button.disabled=true;
  msg("passwordMessage","Đang xác thực và cập nhật mật khẩu...",false);
  try{
    const {data:changeResult,error:changeError}=await supabaseClient.functions.invoke("complete-password-change",{
      body:{current_password:currentPassword,new_password:newPassword}
    });
    if(changeError||!changeResult?.success)throw new Error(changeResult?.error||"Không đổi được mật khẩu. Vui lòng thử lại.");
    if(profile?.must_change_password){
      window.alert("Đổi mật khẩu thành công. Bạn có thể tiếp tục sử dụng app.");
      window.location.reload();
      return;
    }
    form.reset();
    msg("passwordMessage","Đổi mật khẩu thành công.",false);
  }catch(error){
    console.error("Password change failed",error);
    msg("passwordMessage",error?.message||"Không đổi được mật khẩu. Vui lòng thử lại.");
  }finally{button.disabled=false}
});

$("logoutBtn").addEventListener("click",async()=>{
  const button=$("logoutBtn");button.disabled=true;
  try{
    if(currentUser)await removeCurrentPushSubscription(currentUser.id);
    const {error}=await supabaseClient.auth.signOut();
    if(error)throw error;
    currentUser=null;profile=null;
    if(advisorClockInterval)clearInterval(advisorClockInterval);
    advisorClockInterval=null;
    if(partsRequestRefreshInterval)clearInterval(partsRequestRefreshInterval);
    partsRequestRefreshInterval=null;
    if(taskAssignmentChannel)supabaseClient.removeChannel(taskAssignmentChannel);
    taskAssignmentChannel=null;
    if(vehicleIntakeChannel)supabaseClient.removeChannel(vehicleIntakeChannel);
    vehicleIntakeChannel=null;
    show("appView",false);show("authView",true);show("logoutBtn",false);
  }catch(error){
    console.error("Sign-out failed",error);
    toast("Chưa đăng xuất được. Vui lòng thử lại.");
  }finally{button.disabled=false}
});
async function enterApp(user){
  currentUser=user;
  const {data,error}=await supabaseClient.from("profiles").select("id,full_name,role,active,work_role,must_change_password").eq("id",user.id).maybeSingle();
  if(error){await supabaseClient.auth.signOut();msg("authMessage","Không kiểm tra được hồ sơ: "+error.message);return}
  if(!data){await supabaseClient.auth.signOut();msg("authMessage","Chưa có hồ sơ nhân viên cho tài khoản này. Vui lòng liên hệ quản lý.");return}
  if(!data.active){await supabaseClient.auth.signOut();msg("authMessage","Tài khoản chưa được kích hoạt. Vui lòng liên hệ quản lý.");return}
  profile=data; document.body.classList.remove("role-workspace","role-admin","role-manager","role-advisor","role-technician","role-parts-clerk","role-warehouse"); const workspaceRole=profile.role==="admin"?"admin":(profile.work_role||""); document.body.classList.add("role-workspace",workspaceRole==="manager"?"role-manager":workspaceRole==="intake"?"role-advisor":workspaceRole==="technician"?"role-technician":workspaceRole==="parts_clerk"?"role-parts-clerk":workspaceRole==="warehouse"?"role-warehouse":"role-admin"); document.body.classList.toggle("advisor-workspace",profile.role!=="admin"&&profile.work_role==="intake"); show("authView",false);show("appView",true);show("logoutBtn",true);
  $("welcomeTitle").textContent="Xin chào, "+(profile.full_name||user.email.split("@")[0]);
  $("roleLabel").textContent=profile.role==="admin"||profile.work_role==="manager"?"QUẢN LÝ":profile.work_role==="intake"?"CỐ VẤN DỊCH VỤ":profile.work_role==="technician"?"KỸ THUẬT VIÊN":profile.work_role==="parts_clerk"?"NHÂN VIÊN PHỤ TÙNG":profile.work_role==="warehouse"?"THỦ KHO":"NHÂN VIÊN";
  // A temporary-password account must not initialize realtime listeners or load
  // any operational data before the password has been replaced.
  if(profile.must_change_password){
    ["summary","createSection","positionsSection","staffSection","technicianSection","advisorSetupSection","intakeHistorySection","advisorSection","advisorTechniciansSection","partsClerkSection","taskBoardSection"].forEach(id=>show(id,false));
    show("passwordSection",true);
    $("welcomeTitle").textContent="Bạn cần đổi mật khẩu tạm thời";
    msg("passwordMessage","Admin đã cấp mật khẩu tạm thời. Hãy nhập mật khẩu tạm thời ở ô hiện tại và tạo mật khẩu mới để tiếp tục.",false);
    return;
  }
  ensureClockInterval(); setupTaskAlerts(user.id); setupVehicleIntakeRealtime(user.id);
  const isRoleSpecificEmployee=profile.role!=="admin"&&["intake","technician","parts_clerk","manager","warehouse"].includes(profile.work_role);
  show("summary",!isRoleSpecificEmployee);
  show("taskBoardSection",!isRoleSpecificEmployee);
  if($("intakeHistorySection").querySelector("h2"))$("intakeHistorySection").querySelector("h2").textContent=profile.role==="admin"?"Xe đã tiếp nhận":profile.work_role==="manager"?"Điều phối xưởng – xe đang sửa chữa":profile.work_role==="warehouse"?"Danh sách xe toàn xưởng – Thủ kho":"Xe đang sửa chữa";
  show("createSection",profile.role==="admin");
  show("positionsSection",profile.role==="admin");
  show("staffSection",profile.role==="admin");
  show("technicianSection",profile.work_role==="technician");
  show("advisorSetupSection",profile.role==="admin");
  show("intakeHistorySection",profile.role==="admin"||profile.work_role==="intake"||profile.work_role==="manager"||profile.work_role==="warehouse");
  show("warehouseScreenTabs",profile.work_role==="warehouse");
  show("advisorSection",profile.work_role==="intake");
  show("advisorTechniciansSection",profile.work_role==="intake");
  show("partsClerkSection",profile.work_role==="parts_clerk");
  if(profile.role==="admin"){await loadPositionSlots();await loadStaff();await loadAdvisorSetup();}
  if(profile.work_role==="technician"){await loadTechVehicles();}
  if(partsRequestRefreshInterval){clearInterval(partsRequestRefreshInterval);partsRequestRefreshInterval=null;}
  if(profile.work_role==="parts_clerk"){
    await loadPartsRequests();
    partsRequestRefreshInterval=setInterval(refreshCurrentWorkspace,30000);
  }
  if(profile.work_role==="intake"){activeIntakeScreen="queue";await loadAdvisorTechnicians();await loadAdvisorNotifications();partsRequestRefreshInterval=setInterval(refreshCurrentWorkspace,30000);const {data:station}=await supabaseClient.from("intake_station_users").select("station_no").eq("profile_id",user.id).maybeSingle();stationNo=station?.station_no||null; $("stationBadge").textContent=stationNo?`VỊ TRÍ ${stationNo}`:"Chưa được gán vị trí"; $("intakeForm").querySelectorAll("input,select,textarea,button").forEach(el=>el.disabled=!stationNo);}
  if(profile.role==="admin"||profile.work_role==="intake"||profile.work_role==="manager"||profile.work_role==="warehouse"){
    if(profile.role==="admin"||profile.work_role==="manager")setIntakeScreen("queue");
    else if(profile.work_role==="intake")setIntakeScreen("vehicles");
    else await loadIntakes();
    if(profile.role==="admin"||profile.work_role==="manager"||profile.work_role==="warehouse"){
      partsRequestRefreshInterval=setInterval(refreshCurrentWorkspace,30000);
    }
  }
  if(!partsRequestRefreshInterval)partsRequestRefreshInterval=setInterval(refreshCurrentWorkspace,30000);
  $("listHeading").textContent=profile.role==="admin"?"Tất cả công việc":"Công việc của tôi";
  if(profile.role==="admin")await loadEmployees();
  if(!isRoleSpecificEmployee)await loadTasks();
}
async function loadEmployees(){
  const {data,error}=await supabaseClient.from("profiles").select("id,full_name,email").eq("active",true).eq("role","employee").order("full_name");
  if(error){msg("taskMessage","Không tải được danh sách nhân viên: "+error.message);return}
  employees=data||[];
  $("assignee").innerHTML='<option value="">Chọn nhân viên</option>'+employees.map(x=>`<option value="${x.id}">${esc(x.full_name||x.email||"Nhân viên")}</option>`).join("");
}
async function loadTasks(){
  if(!profile||!currentUser)return;
  const loadSequence=++taskLoadSequence,userId=currentUser.id;
  if(!$("taskList").hasChildNodes())$("taskList").innerHTML='<div class="empty">Đang tải công việc...</div>';
  try{
    // Admins must also see legacy tasks that predate the per-assignee table.
    // Employees keep the inner join so only their own assigned tasks are returned.
    const assignmentRelation=profile.role==="admin"
      ? "assignments:task_assignees(employee_id,status,pause_reason,started_at,completed_at,profile:profiles!task_assignees_employee_id_fkey(full_name,email))"
      : "assignments:task_assignees!inner(employee_id,status,pause_reason,started_at,completed_at,profile:profiles!task_assignees_employee_id_fkey(full_name,email))";
    let q=supabaseClient.from("tasks").select("id,title,notes,status,pause_reason,due_at,priority,created_at,updated_at,assignee_id,created_by,assignee:profiles!tasks_assignee_id_fkey(full_name,email),"+assignmentRelation+",creator:profiles!tasks_created_by_fkey(full_name)").order("due_at",{ascending:true});
    if(profile.role!=="admin")q=q.eq("assignments.employee_id",userId);
    const {data,error}=await q;
    if(loadSequence!==taskLoadSequence||currentUser?.id!==userId)return;
    if(error)throw error;
    const nextTasks=data||[];
    let nextHistory=[];
    if(nextTasks.length){
      // Fetch all history pages rather than silently stopping at the API row limit.
      const pageSize=500;
      for(let offset=0;;offset+=pageSize){
        let historyQuery=supabaseClient.from("task_status_history")
          .select("task_id,changed_by,new_status,reason,changed_at,employee:profiles!task_status_history_changed_by_fkey(full_name,email)")
          .in("task_id",nextTasks.map(task=>task.id))
          .order("changed_at",{ascending:false}).order("id",{ascending:false})
          .range(offset,offset+pageSize-1);
        if(profile.role!=="admin")historyQuery=historyQuery.eq("changed_by",userId);
        const {data:history,error:historyError}=await historyQuery;
        if(loadSequence!==taskLoadSequence||currentUser?.id!==userId)return;
        if(historyError){
          console.warn("Task history unavailable",historyError);
          nextHistory=[];
          toast("Không tải được lịch sử công việc. Vui lòng thử làm mới.");
          break;
        }
        nextHistory.push(...(history||[]));
        if(!history||history.length<pageSize)break;
      }
    }
    if(loadSequence!==taskLoadSequence||currentUser?.id!==userId)return;
    tasks=nextTasks;
    taskHistory=nextHistory;
    renderTasks();
  }catch(error){
    if(loadSequence!==taskLoadSequence||currentUser?.id!==userId)return;
    console.error("Task list load failed",error);
    $("taskList").innerHTML='<div class="empty">Không tải được công việc do lỗi kết nối hoặc quyền truy cập. Vui lòng thử tải lại.</div>';
  }
}
function renderTasks(){
  const todo=tasks.filter(t=>taskStatusForViewer(t)==="todo").length,doing=tasks.filter(t=>taskStatusForViewer(t)==="doing").length,late=tasks.filter(isLate).length;
  $("countTodo").textContent=todo;$("countDoing").textContent=doing;$("countLate").textContent=late;
  const filtered=tasks.filter(t=>activeFilter==="all"||(activeFilter==="late"?isLate(t):taskStatusForViewer(t)===activeFilter));
  if(!filtered.length){$("taskList").innerHTML='<div class="empty">Chưa có công việc ở mục này.</div>';return}
  $("taskList").innerHTML=filtered.map(t=>{
    const lateNow=isLate(t), own=currentTaskAssignment(t), status=taskStatusForViewer(t);
    const who=(t.assignments||[]).map(a=>a.profile?.full_name||a.profile?.email).filter(Boolean).join(", ")||t.assignee?.full_name||t.assignee?.email||"Nhân viên";
    const progress=profile.role==="admin"
      ? `<div class="task-progress-list"><strong>Tiến độ từng người</strong>${(t.assignments||[]).map(a=>`<div class="task-progress-item"><span>${esc(a.profile?.full_name||a.profile?.email||"Nhân viên")}</span><span class="pill ${esc(a.status||"todo")}">${esc(statusText[a.status]||"Chưa làm")}</span>${a.status==="paused"&&a.pause_reason?`<small>${esc(a.pause_reason)}</small>`:""}</div>`).join("")||"<small>Chưa có phân công chi tiết.</small>"}${!(t.assignments||[]).length&&t.assignee_id?`<button class="btn btn-light" type="button" data-restore-task-assignee="${esc(t.id)}">Khôi phục phân công cũ cho ${esc(t.assignee?.full_name||t.assignee?.email||"nhân viên")}</button>`:""}</div>`
      : (own?.status==="paused"&&own.pause_reason?`<div class="task-notes"><strong>Lý do tạm dừng:</strong> ${esc(own.pause_reason)}</div>`:"");
    const history=(taskHistory.filter(event=>event.task_id===t.id).map(event=>`<div class="task-history-item"><span>${esc(event.employee?.full_name||event.employee?.email||"Nhân viên")} · ${esc(statusText[event.new_status]||event.new_status)}</span><small>${esc(fmtDate(event.changed_at))}${event.reason?" · "+esc(event.reason):""}</small></div>`).join(""));
    let actions="";
    if(profile.role!=="admin"&&own&&status!=="done"){
      const progressBusy=taskProgressUpdates.has(t.id);
      const button=(next,label,style)=>`<button class="btn ${style}" type="button" data-status-id="${esc(t.id)}" data-next-status="${next}" ${progressBusy?"disabled":""}>${label}</button>`;
      if(status==="todo")actions=button("doing","Bắt đầu","btn-primary")+button("done","Hoàn thành","btn-light");
      if(status==="doing")actions=button("paused","Tạm dừng","btn-light")+button("done","Hoàn thành","btn-primary");
      if(status==="paused")actions=button("doing","Tiếp tục","btn-light")+button("done","Hoàn thành","btn-primary");
    }
    return `<article class="task-card"><div class="task-top"><div class="task-title">${esc(t.title)}</div><span class="pill ${lateNow?"late":status}">${lateNow?"Quá hạn":statusText[status]}</span></div>
      <div class="task-meta">${profile.role==="admin"?`<span>👤 ${esc(who)}</span>`:""}<span>🗓 Hạn: ${esc(fmtDate(t.due_at))}</span>${t.priority==="high"?'<span class="pill priority">Ưu tiên cao</span>':""}</div>
      ${t.notes?`<div class="task-notes">${esc(t.notes)}</div>`:""}${progress}
      ${profile.role==="admin"?`<div class="task-meta">Người giao: ${esc(t.creator?.full_name||"Quản lý")}</div>`:""}
      ${history?`<details class="task-history"><summary>Lịch sử cập nhật (${taskHistory.filter(event=>event.task_id===t.id).length})</summary>${history}</details>`:""}
      ${actions?`<div class="task-actions">${actions}</div>`:""}</article>`
  }).join("");
  document.querySelectorAll("[data-status-id]").forEach(el=>el.addEventListener("click",()=>updateStatus(el.dataset.statusId,el.dataset.nextStatus)));
  document.querySelectorAll("[data-restore-task-assignee]").forEach(button=>button.addEventListener("click",async()=>{
    const task=tasks.find(item=>item.id===button.dataset.restoreTaskAssignee);
    if(!task||profile?.role!=="admin"||!task.assignee_id||task.assignments?.length)return;
    button.disabled=true;
    try{
      const status=["todo","doing","paused","done"].includes(task.status)?task.status:"todo";
      const timestamp=task.updated_at||task.created_at||new Date().toISOString();
      const assignment={
        task_id:task.id,
        employee_id:task.assignee_id,
        status,
        pause_reason:status==="paused"?(task.pause_reason?.trim()||"Lý do tạm dừng chưa được lưu trong dữ liệu cũ."):null,
        started_at:status==="todo"?null:timestamp,
        completed_at:status==="done"?timestamp:null
      };
      const {error}=await supabaseClient.from("task_assignees").insert(assignment);
      if(error)throw error;
      toast("Đã khôi phục phân công cũ và giữ trạng thái hiện tại.");
      await loadTasks();
    }catch(error){
      console.error("Legacy task assignment restore failed",error);
      toast(error?.code==="23505"
        ?"Phân công đã được khôi phục ở thiết bị khác. Đang tải lại..."
        :"Chưa khôi phục được phân công. Vui lòng tải lại và kiểm tra quyền quản lý.");
      await loadTasks();
    }finally{
      button.disabled=false;
    }
  }));
}
async function updateStatus(id,status){
  if(taskProgressUpdates.has(id))return;
  let pauseReason=null;
  if(status==="paused"){
    pauseReason=window.prompt("Nhập lý do tạm dừng (tối đa 500 ký tự):");
    if(!pauseReason?.trim()){toast("Cần ghi lý do để tạm dừng.");return}
    pauseReason=pauseReason.trim();
    if(pauseReason.length>500){toast("Lý do tạm dừng tối đa 500 ký tự.");return}
  }
  taskProgressUpdates.add(id);
  document.querySelectorAll("[data-status-id]").forEach(button=>{
    if(button.dataset.statusId===id)button.disabled=true;
  });
  try{
    const {error}=await supabaseClient.rpc("update_task_status",{
      p_task_id:id,p_status:status,p_pause_reason:pauseReason
    });
    if(error){
      toast("Chưa cập nhật được trạng thái: "+error.message);
      console.error(error);
      return;
    }
    toast("Đã cập nhật trạng thái.");
  }catch(error){
    console.error(error);
    toast("Mất kết nối khi cập nhật trạng thái. Vui lòng tải lại.");
  }finally{
    taskProgressUpdates.delete(id);
    await loadTasks();
  }
}
document.querySelectorAll(".filter").forEach(b=>b.addEventListener("click",()=>{activeFilter=b.dataset.filter;document.querySelectorAll(".filter").forEach(x=>x.classList.toggle("active",x===b));renderTasks()}));
$("refreshBtn").addEventListener("click",loadTasks);
$("taskForm").addEventListener("submit",async e=>{
  e.preventDefault();if(profile?.role!=="admin")return;
  const title=$("taskTitle").value.trim(),assigneeIds=[...$("assignee").selectedOptions].map(x=>x.value).filter(Boolean),due=$("dueAt").value;
  if(!title||!assigneeIds.length||!due){msg("taskMessage","Vui lòng nhập đủ tên việc, người thực hiện và hạn hoàn thành.");return}
  const submitButton=$("taskForm").querySelector('button[type="submit"]');submitButton.disabled=true;
  try{
    const {data:taskId,error}=await supabaseClient.rpc("create_task_with_assignees",{
      p_title:title,p_notes:$("taskNotes").value.trim()||null,p_due_at:new Date(due).toISOString(),
      p_priority:$("priority").value,p_employee_ids:assigneeIds
    });
    if(error)throw error;
    let notificationNote="";
    try{
      const {data:pushData,error:pushError}=await supabaseClient.functions.invoke("push-notifications",{
        body:{action:"task-assigned",task_id:taskId}
      });
      if(pushError||pushData?.error){
        console.warn("Task was created, but push notification failed",pushError||pushData.error);
        notificationNote=" Thông báo nền chưa gửi được; vui lòng kiểm tra thiết bị của nhân viên.";
      }else if(Number(pushData?.failed)>0){
        console.warn("Task notification delivery had failures",pushData);
        notificationNote=" Đã giao việc nhưng có "+pushData.failed+" thông báo gửi thất bại; cần kiểm tra thiết bị.";
      }else if(pushData?.sent===0){
        notificationNote=" Chưa có thiết bị nào bật thông báo nền.";
      }
    }catch(pushError){
      console.warn("Task was created, but push notification request failed",pushError);
      notificationNote=" Thông báo nền chưa gửi được; vui lòng kiểm tra kết nối.";
    }
    $("taskForm").reset();
    const successMessage="Đã giao việc cho "+assigneeIds.length+" nhân viên."+notificationNote;
    msg("taskMessage",successMessage,false);
    toast(notificationNote?"Đã giao việc; cần kiểm tra thông báo.":"Đã giao việc.");
    await loadTasks();
  }catch(error){
    msg("taskMessage","Giao việc chưa thành công: "+(error?.message||"Vui lòng thử lại."));console.error(error);
  }finally{submitButton.disabled=false}
});
window.addEventListener("beforeinstallprompt",e=>{e.preventDefault();installPrompt=e;show("installBtn")});
$("installBtn").addEventListener("click",async()=>{if(!installPrompt){toast("Trên iPhone: mở nút Chia sẻ rồi chọn Thêm vào MH chính.");return}installPrompt.prompt();await installPrompt.userChoice;installPrompt=null;show("installBtn",false)});

async function setupTaskAlerts(userId){
  const button=$("notificationsBtn");
  const pushSupported="Notification" in window && "serviceWorker" in navigator && "PushManager" in window;
  // Establish task realtime independently of push/Service Worker readiness.
  // Role-specific workshop screens use vehicle-intake realtime instead of the generic task board.
  // Remove any previous task channel before returning so role changes cannot leave stale listeners.
  if(taskAssignmentChannel)supabaseClient.removeChannel(taskAssignmentChannel);
  taskAssignmentChannel=null;
  const isRoleSpecificEmployee=profile?.role!=="admin"&&["intake","technician","parts_clerk","manager","warehouse"].includes(profile?.work_role);
  if(isRoleSpecificEmployee)return;
  // Keep the generic task board synchronized for admins and regular employees.
  let assignmentChanges={
    event:"*",
    schema:"public",
    table:"task_assignees"
  };
  if(profile?.role!=="admin")assignmentChanges.filter="employee_id=eq."+userId;
  let hasSubscribed=false;
  taskAssignmentChannel=supabaseClient.channel("task-assignees-"+userId)
    .on("postgres_changes",assignmentChanges,async payload=>{
      await loadTasks();
      if(profile?.role!=="admin"&&payload.eventType==="INSERT"){
        playNotificationChime();
        toast("Bạn vừa được giao công việc mới.");
      }
    })
    // Task status and due-date changes live on the parent table, not task_assignees.
    // Subscribe to both so managers and assigned employees see progress immediately.
    .on("postgres_changes",{event:"*",schema:"public",table:"tasks"},async()=>{
      await loadTasks();
    })
    .subscribe(status=>{
      // Mobile browsers may suspend the socket while the app is backgrounded.
      // Refresh once after a successful reconnection to recover missed events.
      if(status==="SUBSCRIBED"){
        if(hasSubscribed&&currentUser?.id===userId)loadTasks();
      }
    });

  if(pushSupported){
    const saveSubscription=async subscription=>{
      const json=subscription.toJSON();
      const {data,error}=await supabaseClient.functions.invoke("push-notifications",{
        body:{action:"register-subscription",subscription:json}
      });
      if(error||data?.error)throw error||new Error(data.error);
    };
    try{
      const registration=await navigator.serviceWorker.ready;
      const existing=await registration.pushManager.getSubscription();
      if(existing){
        try{
          await saveSubscription(existing);
          show("notificationsBtn",false);
        }catch(error){
          console.warn("Could not sync existing push subscription",error);
          button.textContent="Đồng bộ thông báo";
          show("notificationsBtn",true);
        }
      }else{
        button.textContent="Bật thông báo nền";
        show("notificationsBtn",true);
      }
      button.onclick=async()=>{
        button.disabled=true;
        try{
          if(Notification.permission==="denied"){
            button.textContent="Thông báo đang bị chặn";
            toast("Trình duyệt đang chặn thông báo của ứng dụng. Hãy mở cài đặt quyền của trang web, chọn Thông báo > Cho phép, rồi bấm nút này lại.");
            return;
          }
          const permission=Notification.permission==="granted"?"granted":await Notification.requestPermission();
          if(permission!=="granted"){
            toast("Bạn chưa cấp quyền thông báo. Chọn Cho phép trên trình duyệt để nhận thông báo giao việc.");
            return;
          }
          const {data,error}=await supabaseClient.functions.invoke("push-notifications",{body:{action:"public-key"}});
          if(error||!data?.publicKey)throw error||new Error("Không lấy được khóa thông báo.");
          const current=await registration.pushManager.getSubscription();
          const subscription=current||await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:base64UrlToUint8Array(data.publicKey)});
          await saveSubscription(subscription);
          show("notificationsBtn",false);
          toast("Đã bật và đồng bộ thông báo nền trên thiết bị này.");
        }catch(error){
          console.error(error);
          button.textContent="Thử đồng bộ lại";
          show("notificationsBtn",true);
          toast("Chưa đồng bộ được thông báo nền. Kiểm tra kết nối và thử lại.");
        }finally{button.disabled=false}
      };
    }catch(error){console.error(error);show("notificationsBtn",false)}
  }else show("notificationsBtn",false);

}

// Revalidate every live work view after returning to the app or reconnecting.
// Realtime delivery may be interrupted while a mobile device is suspended/offline.
let workspaceSyncRunning=false,workspaceSyncPending=false,workspaceSyncRetryTimer=null;
function scheduleWorkspaceSyncRetry(){
  if(workspaceSyncRetryTimer!==null)return;
  workspaceSyncRetryTimer=setTimeout(()=>{
    workspaceSyncRetryTimer=null;
    if(workspaceSyncPending)refreshCurrentWorkspace();
  },1000);
}
function refreshCurrentWorkspace(){
  // Background sync never replaces a form while a user is editing it.
  if(!currentUser||!profile||profile.must_change_password)return;
  if(document.visibilityState==="hidden")return;
  workspaceSyncPending=true;
  if(workspaceSyncRunning)return;
  const active=document.activeElement;
  if(active&&active.matches("input,textarea,select,[contenteditable=true]"))return;
  workspaceSyncPending=false;
  workspaceSyncRunning=true;
  const isRoleSpecificEmployee=profile.role!=="admin"&&["intake","technician","parts_clerk","manager","warehouse"].includes(profile.work_role);
  const jobs=[];
  if(!isRoleSpecificEmployee)loadTasks();
  if(profile.role==="admin"||profile.work_role==="intake"||profile.work_role==="manager"||profile.work_role==="warehouse")loadIntakes();
  if(profile.work_role==="intake")loadAdvisorTechnicians();
  if(profile.work_role==="intake")jobs.push(loadAdvisorNotifications());
  if(profile.work_role==="technician")jobs.push(loadTechVehicles());
  if(profile.work_role==="parts_clerk")loadPartsRequests();
  Promise.allSettled(jobs).finally(()=>{
    workspaceSyncRunning=false;
    if(workspaceSyncPending)scheduleWorkspaceSyncRetry();
  });
}
document.addEventListener("focusout",()=>{if(workspaceSyncPending)scheduleWorkspaceSyncRetry();});
window.addEventListener("focus",refreshCurrentWorkspace);
document.addEventListener("visibilitychange",()=>{
  if(document.visibilityState==="visible")refreshCurrentWorkspace();
});
window.addEventListener("online",refreshCurrentWorkspace);

function refreshRealtimeIntakes(){
  if(profile?.role==="admin"||profile?.work_role==="intake"||profile?.work_role==="manager"||profile?.work_role==="warehouse")loadIntakes();
}

let advisorNotificationLoadVersion=0;
async function loadAdvisorNotifications(){
  const host=$("advisorNotifications");
  if(!host||profile?.work_role!=="intake"||!currentUser)return;
  const userId=currentUser.id;
  const version=++advisorNotificationLoadVersion;
  const isCurrent=()=>version===advisorNotificationLoadVersion&&currentUser?.id===userId&&profile?.work_role==="intake";
  try{
    const {data,error}=await supabaseClient.from("profile_notifications")
      .select("id,vehicle_plate,title,body,created_at,read_at")
      .eq("recipient_id",userId)
      .order("created_at",{ascending:false})
      .limit(50);
    if(error)throw error;
    if(!isCurrent())return;
    const rows=data||[];
    const {count,error:countError}=await supabaseClient.from("profile_notifications")
      .select("id",{count:"exact",head:true}).eq("recipient_id",userId).is("read_at",null);
    if(countError)throw countError;
    if(!isCurrent())return;
    const unread=count??rows.filter(row=>!row.read_at).length;
    host.innerHTML='<div class="task-top"><strong>Thông báo xưởng</strong><span class="pill '+(unread?"doing":"done")+'">'+unread+' chưa xem</span></div>'+
      (rows.length?rows.map(row=>'<article class="task-card"><div class="task-top"><div class="task-title">'+esc(row.title)+' · '+esc(row.vehicle_plate)+'</div><span class="pill '+(row.read_at?"done":"todo")+'">'+(row.read_at?"Đã xem":"Chưa xem")+'</span></div><p class="task-notes">'+esc(row.body)+'</p><div class="task-meta">'+esc(fmtDate(row.created_at))+'</div>'+
        (!row.read_at?'<button class="btn btn-light" type="button" data-read-notification="'+esc(row.id)+'">Đánh dấu đã xem</button>':"")+
      '</article>').join(""):'<div class="empty">Chưa có thông báo.</div>');
    host.querySelectorAll("[data-read-notification]").forEach(button=>button.addEventListener("click",async()=>{
      const id=button.dataset.readNotification;
      button.disabled=true;
      try{
        const {error:updateError}=await supabaseClient.from("profile_notifications")
          .update({read_at:new Date().toISOString()})
          .eq("id",id).eq("recipient_id",userId).is("read_at",null);
        if(updateError)throw updateError;
        await loadAdvisorNotifications();
      }catch(updateError){
        console.error("Could not mark advisor notification as read",updateError);
        toast("Không cập nhật được trạng thái thông báo. Vui lòng thử lại.");
        button.disabled=false;
      }
    }));
  }catch(error){
    if(!isCurrent())return;
    console.error("Advisor notification load failed",error);
    host.innerHTML='<div class="empty">Không tải được thông báo. Vui lòng thử làm mới.</div>';
  }
}
$("refreshAdvisorNotificationsBtn")?.addEventListener("click",loadAdvisorNotifications);

$("testNotificationSoundBtn")?.addEventListener("click",async()=>{
  unlockNotificationAudio();
  try{
    if(!notificationAudio)throw new Error("Trình duyệt không hỗ trợ âm thanh.");
    await notificationAudio.resume();
    if(notificationAudio.state!=="running")throw new Error("Trình duyệt chưa cho phép phát âm thanh.");
    lastNotificationChimeAt=0;
    playNotificationChime();
    toast("Đã phát chuông thử. Kiểm tra âm lượng thiết bị nếu không nghe thấy.");
  }catch(error){toast("Không phát được chuông: "+error.message);}
});
// A periodic read also catches missed realtime INSERTs (e.g. after sleep).
// Establish a silent baseline on login; never ring for old records or own intake.
let managerIntakePollTimer=null, managerIntakePollUser=null;
function startManagerIntakeAlerts(userId){
  if(managerIntakePollTimer)clearInterval(managerIntakePollTimer);
  managerIntakePollTimer=null;
  managerIntakePollUser=userId;
  if(!(profile?.role==="admin"||profile?.work_role==="manager"))return;
  let baseline=null, busy=false;
  const poll=async()=>{
    if(busy||currentUser?.id!==userId||managerIntakePollUser!==userId)return;
    busy=true;
    try{
      const {data,error}=await supabaseClient.from("vehicle_intakes")
        .select("id,received_by,created_at").order("created_at",{ascending:false}).limit(100);
      if(error)throw error;
      if(currentUser?.id!==userId||managerIntakePollUser!==userId)return;
      const rows=data||[];
      if(baseline!==null){
        const fresh=rows.filter(row=>!baseline.has(row.id)&&row.received_by!==userId);
        if(fresh.length){
          playNotificationChime();
          toast("Có "+fresh.length+" xe tiếp nhận mới từ CVDV.");
        }
      }
      baseline=new Set(rows.map(row=>row.id));
    }catch(error){console.warn("Manager intake alert check failed",error);}
    finally{busy=false;}
  };
  poll();
  managerIntakePollTimer=setInterval(poll,10000);
}
async function setupVehicleIntakeRealtime(userId){
  show("testNotificationSoundBtn",true);
  startManagerIntakeAlerts(userId);
  if(vehicleIntakeChannel)supabaseClient.removeChannel(vehicleIntakeChannel);
  if(!(profile?.role==="admin"||profile?.work_role==="intake"||profile?.work_role==="manager"||profile?.work_role==="warehouse"||profile?.work_role==="technician"||profile?.work_role==="parts_clerk"))return;
  const refreshVehicleViews=(payload)=>{
    // All five work roles receive an audible cue for live vehicle updates.
    // Initial/reconnect refreshes have no payload and must remain silent.
    if(payload?.eventType)playNotificationChime();
    // One database action can emit changes for the vehicle, assignment and
    // event tables. Coalesce that burst into one authoritative refresh per view.
    if(vehicleIntakeRefreshTimeout)clearTimeout(vehicleIntakeRefreshTimeout);
    vehicleIntakeRefreshTimeout=setTimeout(()=>{
      vehicleIntakeRefreshTimeout=null;
      if(currentUser?.id!==userId)return;
      if(profile?.work_role==="parts_clerk")loadPartsRequests();
      if(profile?.work_role==="technician")loadTechVehicles();
      refreshCurrentWorkspace();
        },180);
  };
  vehicleIntakeChannel=supabaseClient.channel("vehicle-intake-progress-"+userId)
    .on("postgres_changes",{event:"*",schema:"public",table:"vehicle_intakes"},payload=>{
      refreshVehicleViews(payload);
      if(payload.eventType==="INSERT"&&payload.new?.received_by!==userId&&
         (profile?.role==="admin"||profile?.work_role==="manager"||profile?.work_role==="warehouse")){
        toast("Có xe tiếp nhận mới từ CVDV.");
      }
    })
    .on("postgres_changes",{event:"*",schema:"public",table:"vehicle_intake_external_parts"},refreshVehicleViews)
    .on("postgres_changes",{event:"*",schema:"public",table:"vehicle_intake_technicians"},refreshVehicleViews)
    .on("postgres_changes",{event:"INSERT",schema:"public",table:"vehicle_intake_technician_events"},refreshVehicleViews)
    .on("postgres_changes",{event:"*",schema:"public",table:"vehicle_intake_warehouse_status"},refreshVehicleViews)
    .on("postgres_changes",{event:"INSERT",schema:"public",table:"vehicle_intake_warehouse_status_events"},refreshVehicleViews)
    .on("postgres_changes",{event:"INSERT",schema:"public",table:"profile_notifications",filter:"recipient_id=eq."+userId},async payload=>{
      if(currentUser?.id!==userId)return;
      if(profile?.role==="admin"||profile?.work_role==="manager"){
        playNotificationChime();
        toast(payload?.new?.title||"Bạn có thông báo mới.");
        return;
      }
      if(profile?.work_role!=="intake"){
        playNotificationChime();
        toast(payload?.new?.title||"Bạn có thông báo mới.");
        return;
      }
      await loadAdvisorNotifications();
      const type=payload?.new?.notification_type;
      playNotificationChime();
      toast(type==="external_part_order_pending"
        ?"Có yêu cầu xác nhận đặt hàng phụ tùng mới."
        :"Bạn có thông báo xe chưa có báo giá.");
    })
    .subscribe(status=>{
      // Realtime may reconnect after a mobile device wakes or network returns.
      // Re-fetch authoritative state after reconnection so missed events do not
      // leave technician availability, timers, or intake cards stale.
      if(status==="SUBSCRIBED"){
        // Also refresh on the first subscription: a change may have occurred
        // between the initial fetch and the realtime connection.
        refreshVehicleViews();
        if(profile?.work_role==="intake")loadAdvisorNotifications();
        hasSubscribed=true;
      }
    });
}

async function loadPositionSlots(){
  const host=$("positionSlots");if(!host)return;host.innerHTML='<div class="empty">Đang tải...</div>';
  try{
    const [{data:slots,error},{data:profiles,error:profileError}]=await Promise.all([
      supabaseClient.from("staff_position_slots").select("slot_key,slot_label,account_role,work_role,profile_id,sort_order").order("sort_order"),
      supabaseClient.from("profiles").select("id,full_name,email,role,work_role,active")
    ]);
    if(error||profileError)throw error||profileError;
  const used=new Set((slots||[]).map(s=>s.profile_id).filter(Boolean));
  host.innerHTML=(slots||[]).map(slot=>{
    const candidates=(profiles||[]).filter(p=>p.active&&p.role===slot.account_role&&(slot.work_role==="unassigned"||p.work_role===slot.work_role)&&(!used.has(p.id)||p.id===slot.profile_id));
    const opts='<option value="" '+(!slot.profile_id?"selected":"")+'>Chưa liên kết tài khoản</option>'+(slot.profile_id&&!candidates.some(p=>p.id===slot.profile_id)?'<option value="'+esc(slot.profile_id)+'" selected>Liên kết không hợp lệ – chọn lại</option>':"") +candidates.map(p=>'<option value="'+esc(p.id)+'" '+(p.id===slot.profile_id?"selected":"")+'>'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
    const linked=(profiles||[]).find(p=>p.id===slot.profile_id);
    const linkedInactive=Boolean(slot.profile_id&&(!linked||!linked.active||linked.role!==slot.account_role||(slot.work_role!=="unassigned"&&linked.work_role!==slot.work_role)));
    return '<article class="task-card"><div class="task-top"><div><div class="task-title">'+esc(slot.slot_label)+'</div><div class="task-meta">'+esc(slot.account_role==="admin"?"Admin":"Nhân viên")+' · '+esc(slot.work_role)+'</div></div><span class="pill '+(linked&&!linkedInactive?"done":"todo")+'">'+(linkedInactive?"Liên kết không hợp lệ":linked?"Đã liên kết":"Còn trống")+'</span></div><div class="two-col"><label>Tài khoản<select data-position-profile="'+esc(slot.slot_key)+'">'+opts+'</select></label><button class="btn btn-light" type="button" data-save-position="'+esc(slot.slot_key)+'">Lưu vị trí</button></div></article>';
  }).join("")||'<div class="empty">Chưa có vị trí mẫu.</div>';
  host.querySelectorAll("[data-save-position]").forEach(button=>button.addEventListener("click",async()=>{
    const key=button.dataset.savePosition,profileId=host.querySelector('[data-position-profile="'+key+'"]').value||null;
    const slot=(slots||[]).find(s=>s.slot_key===key);
    const selected=(profiles||[]).find(p=>p.id===profileId);
    if(!slot||(profileId&&(!selected||!selected.active||selected.role!==slot.account_role||(slot.work_role!=="unassigned"&&selected.work_role!==slot.work_role)))){msg("positionMessage","Vui lòng chọn tài khoản hợp lệ hoặc bỏ liên kết.");return}
    button.disabled=true;button.textContent="Đang lưu...";
    try{
      const {error}=await supabaseClient.from("staff_position_slots").update({profile_id:profileId}).eq("slot_key",key);
      if(error)throw error;
      msg("positionMessage","Đã lưu vị trí mẫu.",false);
      await loadPositionSlots();
    }catch(error){
      console.error("Position slot update failed",error);
      msg("positionMessage",error?.code==="23505"
        ?"Tài khoản này đã được liên kết với vị trí khác. Vui lòng tải lại danh sách."
        :"Không lưu được vị trí do lỗi kết nối hoặc quyền truy cập. Vui lòng thử lại.");
    }finally{button.disabled=false;button.textContent="Lưu vị trí"}
  }));

  }catch(error){
    console.error("Position slots load failed",error);
    host.innerHTML='<div class="empty">Không tải được vị trí mẫu do lỗi kết nối hoặc quyền truy cập. Vui lòng thử tải lại.</div>';
  }
}
$("refreshPositionsBtn")?.addEventListener("click",loadPositionSlots);

async function loadStaff(){
  const host=$("staffList");if(!host)return;host.innerHTML='<div class="empty">Đang tải...</div>';
  try{
    const {data,error}=await supabaseClient.from("profiles").select("id,full_name,email,username,role,active,work_role").order("created_at",{ascending:false});
    if(error)throw error;
  if(!data?.length){host.innerHTML='<div class="empty">Chưa có tài khoản đăng ký.</div>';return}
  const option=(value,current,label)=>'<option value="'+value+'" '+(current===value?'selected':'')+'>'+label+'</option>';
  host.innerHTML=data.map(p=>'<article class="task-card staff-card"><div class="task-top"><div><div class="task-title">'+esc(p.full_name||"Chưa có tên")+'</div><div class="task-meta">'+esc(p.email||"")+'</div></div><span class="pill '+(p.active?"done":"todo")+'">'+(p.active?"Đang hoạt động":"Chờ kích hoạt")+'</span></div>'+(p.work_role==="manager"&&p.role!=="admin"?'<p class="task-notes">Vị trí Quản lý chưa tự cấp quyền điều hành hệ thống. Nếu tài khoản cần màn hình quản lý, Admin phải chủ động cấp quyền Admin khi duyệt.</p>':'')+'<div class="two-col"><label>Trạng thái<select data-active="'+esc(p.id)+'">'+option("true",String(p.active),"Đang hoạt động")+option("false",String(p.active),"Chờ kích hoạt")+'</select></label><label>Quyền<select data-role="'+esc(p.id)+'">'+option("employee",p.role,"Nhân viên")+option("admin",p.role,"Admin")+'</select></label><label>Vị trí công việc (đã chọn khi đăng ký)<select data-work-role="'+esc(p.id)+'">'+option("unassigned",p.work_role,"Chưa phân loại")+option("intake",p.work_role,"Cố vấn dịch vụ")+option("technician",p.work_role,"Kỹ thuật viên")+option("manager",p.work_role,"Quản lý")+option("parts_clerk",p.work_role,"Nhân viên phụ tùng")+option("warehouse",p.work_role,"Thủ kho")+'</select></label><button class="btn btn-light" type="button" data-save-staff="'+esc(p.id)+'">Lưu thay đổi</button><button class="btn btn-light" type="button" data-reset-password="'+esc(p.id)+'">Cấp lại mật khẩu</button></div></article>').join("");
  host.querySelectorAll("[data-reset-password]").forEach(button=>button.addEventListener("click",async()=>{
    const id=button.dataset.resetPassword;
    const staff=data.find(person=>person.id===id);
    if(!staff)return;
    if(!window.confirm("Cấp lại mật khẩu cho "+(staff.full_name||staff.email||"nhân viên")+"? Mật khẩu hiện tại sẽ bị thay thế và nhân viên phải đổi mật khẩu khi đăng nhập."))return;
    button.disabled=true;button.textContent="Đang cấp lại...";
    try{
      const {data:result,error}=await supabaseClient.functions.invoke("admin-reset-password",{body:{user_id:id}});
      if(error)throw error;
      if(!result?.temporary_password)throw new Error(result?.error||"Không nhận được mật khẩu tạm thời.");
      window.alert("MẬT KHẨU TẠM THỜI\n\n"+result.temporary_password+"\n\nChuyển trực tiếp cho nhân viên và yêu cầu đổi ngay sau khi đăng nhập.");
    }catch(error){console.error("Admin password reset failed",error);toast(error?.message||"Không cấp lại được mật khẩu.");}
    finally{button.disabled=false;button.textContent="Cấp lại mật khẩu"}
  }));
  host.querySelectorAll("[data-save-staff]").forEach(button=>button.addEventListener("click",async()=>{
    const id=button.dataset.saveStaff;
    const changes={active:host.querySelector('[data-active="'+id+'"]').value==="true",role:host.querySelector('[data-role="'+id+'"]').value,work_role:host.querySelector('[data-work-role="'+id+'"]').value};
    button.disabled=true;button.textContent="Đang lưu...";
    try{
      const {data:current,error:readError}=await supabaseClient.from("profiles")
        .select("id,role,active,work_role").eq("id",id).maybeSingle();
      if(readError||!current)throw new Error("Không đọc được hồ sơ hiện tại. Vui lòng tải lại danh sách.");
      const isLeavingTechnician=current.role==="employee"&&current.work_role==="technician"
        &&(!changes.active||changes.role!=="employee"||changes.work_role!=="technician");
      if(isLeavingTechnician){
        const {count,error:assignmentError}=await supabaseClient.from("vehicle_intake_technicians")
          .select("vehicle_intake_id",{count:"exact",head:true})
          .eq("technician_id",id).is("unassigned_at",null)
          .in("status",["assigned","in_progress","paused"]);
        if(assignmentError)throw new Error("Không thể kiểm tra xe đang giao cho kỹ thuật viên. Chưa thay đổi tài khoản.");
        if(count>0)throw new Error("Nhân viên đang có "+count+" phân công xe chưa hoàn thành. Hãy hoàn tất hoặc gỡ các phân công trước khi khóa tài khoản hoặc đổi vai trò.");
      }
      const {error}=await supabaseClient.from("profiles").update(changes).eq("id",id);
      if(error)throw new Error("Không lưu được. Tài khoản này có thể cần quyền quản lý chính hoặc bị khóa bởi quy tắc bảo vệ Admin.");
      toast("Đã cập nhật hồ sơ.");
      await loadStaff();await loadAdvisorSetup();await loadEmployees();
    }catch(error){
      console.error("Staff update failed",error);
      msg("staffMessage",error?.message||"Có lỗi khi cập nhật hồ sơ. Vui lòng thử lại.");
    }finally{
      button.disabled=false;button.textContent="Lưu thay đổi";
    }
  }));
  }catch(error){
    console.error("Staff list load failed",error);
    host.innerHTML='<div class="empty">Không tải được tài khoản do lỗi kết nối hoặc quyền truy cập. Vui lòng thử tải lại.</div>';
  }
}
function formatElapsedSeconds(total){
  const seconds=Math.max(0,Math.floor(Number(total)||0));
  const hours=Math.floor(seconds/3600),minutes=Math.floor((seconds%3600)/60),remainder=seconds%60;
  return [hours,minutes,remainder].map(v=>String(v).padStart(2,"0")).join(":");
}
let advisorClockInterval=null;
let clockLastTickAt=Date.now();
let clockRemainderMs=0;
function ensureClockInterval(){if(!advisorClockInterval){clockLastTickAt=Date.now();advisorClockInterval=setInterval(tickAdvisorClocks,1000)}}
function tickAdvisorClocks(){
  // Browser timers are throttled in background tabs and may be delayed while
  // devices sleep. Advance by real elapsed time, not by callback count.
  const now=Date.now();
  const elapsed=Math.max(0,now-clockLastTickAt)+clockRemainderMs;
  const elapsedSeconds=Math.floor(elapsed/1000);
  clockRemainderMs=elapsed%1000;
  clockLastTickAt=now;
  if(!elapsedSeconds)return;
  document.querySelectorAll("[data-advisor-seconds]").forEach(el=>{
    const increment=Math.max(0,Number(el.dataset.advisorIncrement)||0);
    const seconds=(Number(el.dataset.advisorSeconds)||0)+(increment*elapsedSeconds);
    el.dataset.advisorSeconds=String(seconds);
    el.textContent=formatElapsedSeconds(seconds);
  });
  document.querySelectorAll("[data-tech-elapsed-seconds]").forEach(el=>{
    const seconds=(Number(el.dataset.techElapsedSeconds)||0)+(el.dataset.techElapsedRunning==="true"?elapsedSeconds:0);
    el.dataset.techElapsedSeconds=String(seconds);
    el.textContent=formatElapsedSeconds(seconds);
  });
}
async function loadAdvisorTechnicians(){
  const host=$("advisorTechnicianStatus");if(!host||profile?.work_role!=="intake")return;
  const sequence=(loadAdvisorTechnicians.sequence||0)+1;loadAdvisorTechnicians.sequence=sequence;
  const userId=currentUser?.id;
  if(!host.hasChildNodes())host.innerHTML='<div class="empty">Đang tải tình trạng kỹ thuật viên...</div>';
  try{
    const {data,error}=await supabaseClient.rpc("get_advisor_technician_status");
    if(sequence!==loadAdvisorTechnicians.sequence||currentUser?.id!==userId)return;
    if(error)throw error;
    if(!data?.length){host.innerHTML='<div class="empty">Chưa có kỹ thuật viên đang hoạt động.</div>';return}
    const labels={free:"Rảnh",busy:"Đang làm",paused:"Tạm dừng",assigned:"Đã nhận việc"};
    host.innerHTML=data.map(t=>{
      const running=t.availability==="busy";
      const seconds=Number(t.active_elapsed_seconds)||0;
      // The database enforces at most one active vehicle per technician.
      // Use the authoritative availability state rather than parsing display text.
      const runningAssignments=t.availability==="busy"?1:0;
      const detail=t.vehicle_summary?'<div class="task-meta">'+esc(t.vehicle_summary)+'</div>':'<div class="task-meta">Chưa có xe được phân công</div>';
      const timer=t.active_vehicle_count>0
        ?'<div class="task-meta">Tổng thời gian thực làm (cộng dồn các xe): <strong data-advisor-seconds="'+seconds+'" data-advisor-increment="'+runningAssignments+'">'+formatElapsedSeconds(seconds)+'</strong></div>'
        :'';
      return '<article class="task-card"><div class="task-top"><div class="task-title">'+esc(t.full_name||"Kỹ thuật viên")+'</div><span class="pill '+(running?"doing":t.availability==="free"?"done":"todo")+'">'+esc(labels[t.availability]||"Không rõ")+'</span></div>'+detail+timer+'</article>';
    }).join("");
    ensureClockInterval();
  }catch(error){
    if(sequence!==loadAdvisorTechnicians.sequence||currentUser?.id!==userId)return;
    console.error("Advisor technician status load failed",error);
    host.innerHTML='<div class="empty">Không tải được tình trạng kỹ thuật viên. Vui lòng thử tải lại.</div>';
  }
}
$("refreshAdvisorTechniciansBtn")?.addEventListener("click",loadAdvisorTechnicians);

async function loadTechVehicles(){
  const loadSequence=++techVehicleLoadSequence,userId=currentUser?.id;
  const host=$("technicianVehicles");if(!host)return;
  document.querySelectorAll("[data-tech-tab]").forEach(button=>button.onclick=()=>{activeTechTab=button.dataset.techTab;document.querySelectorAll("[data-tech-tab]").forEach(item=>item.classList.toggle("active",item===button));loadTechVehicles();});
  if(!host.hasChildNodes())host.innerHTML='<div class="empty">Đang tải xe...</div>';
  try{
  const q=supabaseClient.from("vehicle_intakes")
    .select("id,plate_number,customer_name,vehicle_model,document_type,image_path,station_no,received_at,status,admin_closed_at,admin_close_reason,is_urgent,expected_delivery_at,assignments:vehicle_intake_technicians!inner(technician_id,status,pause_reason,started_at,completed_at,unassigned_at)")
    .eq("assignments.technician_id",userId)
    .is("assignments.unassigned_at",null)
    .order("received_at",{ascending:false});
  // A technician can retain many paused vehicles while only one timer runs.
  // Load all assigned vehicles so older paused jobs remain visible.
  const data=[];let offset=0,error=null;
  while(true){
    const page=await q.range(offset,offset+499);
    if(page.error){error=page.error;break;}
    const rows=page.data||[];data.push(...rows);
    if(rows.length<500)break;
    offset+=rows.length;
    if(offset>=20000){
      // Probe one extra row so exactly 20,000 assigned vehicles remain valid.
      const overflow=await q.range(20000,20000);
      if(overflow.error)error=overflow.error;
      else if((overflow.data||[]).length)error=new Error("Danh sách xe được giao vượt giới hạn tải an toàn 20.000 hồ sơ. Vui lòng liên hệ quản trị viên.");
      break;
    }
    if(loadSequence!==techVehicleLoadSequence||currentUser?.id!==userId)return;
  }
  if(loadSequence!==techVehicleLoadSequence||currentUser?.id!==userId)return;
  if(error){host.innerHTML='<div class="empty">Không tải được đầy đủ danh sách xe được giao.</div>';console.error(error);return}
  if(!data.length){host.innerHTML='<div class="empty">Chưa có xe nào được phân công.</div>';return}
  const [signed,eventsResult]=await Promise.all([
    createIntakeImageUrls(data),
    (async()=>{
      // Keep each IN filter small to avoid oversized PostgREST URLs when a
      // technician has many retained vehicle assignments.
      const allEvents=[],vehicleIds=data.map(row=>row.id);
      for(let batchStart=0;batchStart<vehicleIds.length;batchStart+=100){
        const batchIds=vehicleIds.slice(batchStart,batchStart+100);
        let offset=0;
        while(true){
          const page=await supabaseClient.from("vehicle_intake_technician_events")
            .select("id,vehicle_intake_id,event_type,created_at")
            .eq("technician_id",userId)
            .in("vehicle_intake_id",batchIds)
            .order("created_at",{ascending:true})
            .order("id",{ascending:true})
            .range(offset,offset+999);
          if(page.error)return {data:null,error:page.error};
          const rows=page.data||[];allEvents.push(...rows);
          if(allEvents.length>20000)return {data:null,error:new Error("Lịch sử vượt giới hạn tải an toàn 20.000 sự kiện. Vui lòng liên hệ quản trị viên.")};
          if(rows.length<1000)break;
          offset+=rows.length;
        }
      }
      return {data:allEvents,error:null};
    })()
  ]);
  if(loadSequence!==techVehicleLoadSequence||currentUser?.id!==userId)return;
  const technicianAttachmentRows=[];
  for(let batchStart=0;batchStart<data.length;batchStart+=100){
    const batchIds=data.slice(batchStart,batchStart+100).map(row=>row.id);
    const page=await supabaseClient.from("vehicle_intake_attachments")
      .select("id,vehicle_intake_id,document_type,storage_path,file_name,created_at")
      .in("vehicle_intake_id",batchIds)
      .order("created_at",{ascending:false}).order("id",{ascending:false});
    if(page.error){console.warn("Technician attachment list unavailable",page.error);break;}
    technicianAttachmentRows.push(...(page.data||[]));
    if(loadSequence!==techVehicleLoadSequence||currentUser?.id!==userId)return;
  }
  const technicianAttachmentUrls=await createIntakeAttachmentUrls(technicianAttachmentRows);
  const technicianAttachmentsByVehicle={};
  const technicianAttachmentLabels={plate:"Ảnh biển số",quotation:"Báo giá",repair_order:"Phiếu sửa chữa",inspection:"Phiếu kiểm tra"};
  technicianAttachmentRows.forEach((row,index)=>(technicianAttachmentsByVehicle[row.vehicle_intake_id]??=[]).push({...row,signedUrl:technicianAttachmentUrls[index]}));
  const eventsByVehicle={};
  if(eventsResult.error){
    console.warn("Không tải được đầy đủ lịch sử thời gian KTV; bộ đếm sẽ hiển thị trạng thái chưa xác minh.",eventsResult.error);
  }else{
    (eventsResult.data||[]).forEach(ev=>(eventsByVehicle[ev.vehicle_intake_id]??=[]).push(ev));
  }
  const elapsedByVehicle={};
  data.forEach(row=>{
    let seconds=0,activeSince=null;
    (eventsByVehicle[row.id]||[]).forEach(ev=>{
      const at=Date.parse(ev.created_at);
      if(!Number.isFinite(at))return;
      if(ev.event_type==="started"||ev.event_type==="resumed"){
        if(activeSince===null)activeSince=at;
      }else if(ev.event_type==="paused"||ev.event_type==="completed"||ev.event_type==="admin_closed"||ev.event_type==="unassigned"){
        if(activeSince!==null)seconds+=Math.max(0,Math.floor((at-activeSince)/1000));
        activeSince=null;
      }
    });
    if(activeSince!==null)seconds+=Math.max(0,Math.floor((Date.now()-activeSince)/1000));
    elapsedByVehicle[row.id]={seconds,running:activeSince!==null,available:!eventsResult.error};
  });
  const labels={assigned:"Chờ bắt đầu",in_progress:"Đang làm",paused:"Tạm dừng",completed:"Hoàn thành"};
  const visibleTechVehicles=data.filter(r=>{
    const assignment=(r.assignments||[]).find(a=>a.technician_id===currentUser.id);
    const status=assignment?.status||"assigned";
    return activeTechTab==="completed" ? status==="completed" : status==="assigned"||status==="in_progress"||status==="paused";
  });
  if(!visibleTechVehicles.length){host.innerHTML=activeTechTab==="completed"?'<div class="empty">Chưa có xe hoàn thành.</div>':'<div class="empty">Chưa có xe đang sửa được phân công.</div>';return}
  host.innerHTML=visibleTechVehicles.map((r,i)=>{
    const assignment=(r.assignments||[]).find(a=>a.technician_id===currentUser.id);
    const status=assignment?.status||"assigned";
    let actions="";
    const progressBusy=vehicleProgressUpdates.has(r.id);
    if(r.status==="closed"&&r.admin_closed_at&&status!=="completed"){
      actions='<button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="completed" '+(progressBusy?"disabled":"")+(progressBusy?' aria-busy="true"':'')+'>Xác nhận hoàn thành</button>';
    }else if(r.status!=="closed"){
      if(status==="assigned")actions='<button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="in_progress" '+(progressBusy?"disabled":"")+(progressBusy?' aria-busy="true"':'')+'>Bắt đầu làm</button>';
      if(status==="in_progress")actions='<button class="btn btn-light" type="button" data-intake-progress="'+r.id+'" data-progress-status="paused" '+(progressBusy?"disabled":"")+(progressBusy?' aria-busy="true"':'')+'>Tạm dừng</button><button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="completed" '+(progressBusy?"disabled":"")+(progressBusy?' aria-busy="true"':'')+'>Hoàn thành</button>';
      if(status==="paused")actions='<button class="btn btn-light" type="button" data-intake-progress="'+r.id+'" data-progress-status="in_progress" '+(progressBusy?"disabled":"")+(progressBusy?' aria-busy="true"':'')+'>Tiếp tục</button><button class="btn btn-primary" type="button" data-intake-progress="'+r.id+'" data-progress-status="completed" '+(progressBusy?"disabled":"")+(progressBusy?' aria-busy="true"':'')+'>Hoàn thành</button>';
    }
    const intakeLabel=r.status==="closed"?(r.admin_closed_at?"Đóng bởi Admin":"Đã hoàn thành"):r.status==="assigned"?"Đã phân công":"Mới tiếp nhận";
    const eventLabels={assigned:"Phân công",unassigned:"Gỡ phân công",started:"Bắt đầu làm",paused:"Tạm dừng",resumed:"Tiếp tục làm",completed:"Hoàn thành",admin_closed:"Quản lý đóng hồ sơ"};
    const progressHistory=(eventsByVehicle[r.id]||[]).slice(-6).reverse().map(ev=>'<div class="task-history-item"><span>'+esc(eventLabels[ev.event_type]||ev.event_type)+'</span><small>'+esc(fmtDate(ev.created_at))+'</small></div>').join("");
    return '<article class="task-card"><div class="task-top"><div class="task-title">'+esc(r.plate_number||"Chưa có biển số")+'</div><span class="pill '+esc(r.status)+'">'+esc(intakeLabel)+'</span></div>'+
      '<div class="task-meta"><span>Vị trí '+r.station_no+'</span><span>'+esc(fmtDate(r.received_at))+'</span></div>'+
      '<div class="task-meta"><span>'+esc(r.customer_name||"")+'</span><span>'+esc(r.vehicle_model||"")+'</span></div>'+
      (r.is_urgent?'<span class="pill priority">XE GẤP</span>':"")+
      (r.expected_delivery_at?'<div class="task-meta delivery-time"><span>⏱ Dự kiến giao xe: <strong>'+esc(fmtDate(r.expected_delivery_at))+'</strong></span></div>':"")+
      (elapsedByVehicle[r.id]?.available
        ?'<div class="tech-status-bar '+esc(status)+'"><span><i class="tech-status-dot"></i>'+esc(labels[status]||status)+'</span><strong data-tech-elapsed-seconds="'+elapsedByVehicle[r.id].seconds+'" data-tech-elapsed-running="'+(status==="in_progress"&&elapsedByVehicle[r.id].running?'true':'false')+'">'+formatElapsedSeconds(elapsedByVehicle[r.id].seconds)+'</strong></div>'
        :'<div class="tech-status-bar unavailable"><span>'+esc(labels[status]||status)+'</span><strong>Chưa tải được thời gian</strong></div>')+
      (status==="paused"&&assignment?.pause_reason?'<div class="task-notes"><strong>Lý do tạm dừng:</strong> '+esc(assignment.pause_reason)+'</div>':"")+
      (r.admin_closed_at&&r.admin_close_reason?'<div class="task-notes"><strong>Ghi chú đóng hồ sơ:</strong> '+esc(r.admin_close_reason)+'</div>':"")+
      (progressHistory?'<details class="task-history"><summary>Lịch sử thao tác</summary>'+progressHistory+'</details>':"")+
      (signed[i]?'<a href="'+esc(signed[i])+'" target="_blank" rel="noopener">Xem ảnh hồ sơ</a>':'<small>Ảnh tạm thời không khả dụng.</small>')+
      ((technicianAttachmentsByVehicle[r.id]||[]).length?'<div class="task-notes"><strong>Tài liệu xe:</strong></div>'+(technicianAttachmentsByVehicle[r.id]||[]).map(file=>'<div class="task-meta attachment-row"><span>'+esc(technicianAttachmentLabels[file.document_type]||file.document_type)+' · '+esc(file.file_name)+' · '+esc(fmtDate(file.created_at))+'</span>'+(file.signedUrl?'<a href="'+esc(file.signedUrl)+'" target="_blank" rel="noopener">Xem ảnh</a>':'<small>Ảnh không khả dụng</small>')+'</div>').join(""):"")+
      (actions?'<div class="task-actions">'+actions+'</div>':"")+'</article>';
  }).join("");
  // Keep the technician's own elapsed-time display ticking even when no
  // advisor dashboard is open in this browser session.
  ensureClockInterval();
  document.querySelectorAll("[data-tech-tab]").forEach(button=>button.classList.toggle("active",button.dataset.techTab===activeTechTab));
  host.querySelectorAll("[data-intake-progress]").forEach(button=>button.addEventListener("click",()=>updateVehicleTechnicianStatus(button.dataset.intakeProgress,button.dataset.progressStatus,button)));
  }catch(error){
    if(loadSequence!==techVehicleLoadSequence||currentUser?.id!==userId)return;
    console.error("Technician vehicle list load failed",error);
    host.innerHTML='<div class="empty">Không tải được danh sách xe do lỗi kết nối. Vui lòng thử tải lại.</div>';
  }
}

async function updateVehicleTechnicianStatus(intakeId,status,control=null){
  if(vehicleProgressUpdates.has(intakeId))return;
  let pauseReason=null;
  if(status==="paused"){
    pauseReason=window.prompt("Nhập lý do tạm dừng (tối đa 500 ký tự):");
    if(!pauseReason?.trim()){toast("Cần ghi lý do để tạm dừng.");return}
    pauseReason=pauseReason.trim();
    if(pauseReason.length>500){toast("Lý do tạm dừng tối đa 500 ký tự.");return}
  }
  vehicleProgressUpdates.add(intakeId);
  const disableIntakeControls=disabled=>{
    document.querySelectorAll("[data-intake-progress]").forEach(button=>{
      if(button.dataset.intakeProgress===intakeId)button.disabled=disabled;
    });
  };
  disableIntakeControls(true);
  try{
    const {error}=await supabaseClient.rpc("update_vehicle_intake_technician_status",{
      p_vehicle_intake_id:intakeId,
      p_status:status,
      p_pause_reason:pauseReason
    });
    if(error){toast(error.message||"Chưa cập nhật được tiến độ xe.");console.error(error);return}
    toast("Đã cập nhật tiến độ xe.");
  }catch(error){
    console.error(error);
    toast("Mất kết nối khi cập nhật tiến độ xe. Vui lòng tải lại.");
  }finally{
    vehicleProgressUpdates.delete(intakeId);
    if(control)control.disabled=false;
    await loadTechVehicles();
  }
}

$("refreshStaffBtn")?.addEventListener("click",loadStaff);
$("refreshTechVehiclesBtn")?.addEventListener("click",loadTechVehicles);

async function loadAdvisorSetup(){
  try{
    const {data,error}=await supabaseClient.from("profiles").select("id,full_name,email,work_role").eq("active",true).eq("role","employee").order("full_name");
    if(error)throw error;
    employees=data||[];
    $("stationEmployee").innerHTML='<option value="">Chọn nhân viên</option>'+employees.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
    $("technicianEmployee").innerHTML='<option value="">Chọn kỹ thuật viên</option>'+employees.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.full_name||p.email||"Nhân viên")+' · '+esc(p.work_role||"unassigned")+'</option>').join("");
  }catch(error){
    console.error("Advisor setup load failed",error);
    msg("stationMessage","Không tải được danh sách nhân viên do lỗi kết nối hoặc quyền truy cập.");
  }
}
$("stationForm").addEventListener("submit",async e=>{
  e.preventDefault();
  const form=$("stationForm"),button=form.querySelector('button[type="submit"]');
  const employeeId=$("stationEmployee").value,station=Number($("stationNumber").value);
  if(!employeeId||!Number.isInteger(station)||station<1||station>4){
    msg("stationMessage","Vui lòng chọn nhân viên và vị trí từ 1 đến 4.");return;
  }
  button.disabled=true;
  msg("stationMessage","Đang lưu phân công...",false);
  let previousStation=null,previousWorkRole=null,haveSnapshot=false;
  const restorePreviousStation=async()=>{
    const {error:removeNewError}=await supabaseClient.from("intake_station_users").delete().eq("profile_id",employeeId);
    if(removeNewError)console.error("Không gỡ được vị trí mới khi khôi phục:",removeNewError);
    if(!previousStation)return !removeNewError;
    const {error:restoreError}=await supabaseClient.from("intake_station_users").upsert(previousStation,{onConflict:"profile_id"});
    if(restoreError)console.error("Không khôi phục được vị trí tiếp nhận trước đó:",restoreError);
    return !removeNewError&&!restoreError;
  };
  try{
    const [{data:oldStation,error:stationReadError},{data:oldProfile,error:profileReadError}]=await Promise.all([
      supabaseClient.from("intake_station_users").select("profile_id,station_no").eq("profile_id",employeeId).maybeSingle(),
      supabaseClient.from("profiles").select("work_role,role,active").eq("id",employeeId).maybeSingle()
    ]);
    if(stationReadError||profileReadError||!oldProfile)throw new Error("Không đọc được thông tin hiện tại. Chưa thay đổi phân công.");
    if(oldProfile.role!=="employee"||!oldProfile.active)throw new Error("Chỉ được phân vị trí cho nhân viên đang hoạt động.");
    // Do not move an active technician into the intake role while their
    // vehicle assignments are still in progress; that would hide their work
    // queue and leave the vehicle unable to reach its normal completion flow.
    if(oldProfile.work_role==="technician"){
      const {count,error:assignmentError}=await supabaseClient
        .from("vehicle_intake_technicians")
        .select("vehicle_intake_id",{count:"exact",head:true})
        .eq("technician_id",employeeId)
        .is("unassigned_at",null)
        .in("status",["assigned","in_progress","paused"]);
      if(assignmentError)throw new Error("Không thể kiểm tra xe đang giao cho kỹ thuật viên. Chưa thay đổi phân công.");
      if(count>0)throw new Error("Nhân viên đang có "+count+" xe chưa hoàn thành. Hãy hoàn tất hoặc gỡ các phân công trước khi chuyển sang vị trí tiếp nhận.");
    }
    previousStation=oldStation;
    previousWorkRole=oldProfile.work_role;
    haveSnapshot=true;

    const {error:removeError}=await supabaseClient.from("intake_station_users").delete().eq("profile_id",employeeId);
    if(removeError)throw new Error("Không thể gỡ vị trí cũ: "+removeError.message);

    const {error:assignError}=await supabaseClient.from("intake_station_users").insert({profile_id:employeeId,station_no:station});
    if(assignError){
      const restored=await restorePreviousStation();
      throw new Error(restored
        ?(previousStation?"Không lưu được vị trí mới (có thể vị trí đang được sử dụng). Phân công cũ đã được khôi phục.":"Không lưu được vị trí mới; nhân viên chưa có phân công cũ.")
        :"Không lưu được vị trí mới và khôi phục tự động chưa thành công. Vui lòng kiểm tra lại phân công.");
    }

    const {error:roleError}=await supabaseClient.from("profiles").update({work_role:"intake"}).eq("id",employeeId);
    if(roleError){
      const restored=await restorePreviousStation();
      const {error:roleRestoreError}=await supabaseClient.from("profiles").update({work_role:previousWorkRole}).eq("id",employeeId);
      if(roleRestoreError)console.error("Không khôi phục được vai trò công việc:",roleRestoreError);
      throw new Error(restored&&!roleRestoreError
        ?"Không cập nhật được vai trò nhân viên; thay đổi đã được khôi phục."
        :"Không cập nhật được vai trò và khôi phục chưa hoàn tất. Vui lòng kiểm tra lại tài khoản.");
    }
    msg("stationMessage","Đã gán vị trí tiếp nhận.",false);
    await loadAdvisorSetup();
    await loadIntakes();
  }catch(error){
    console.error("Station assignment failed",error);
    msg("stationMessage",error?.message||"Có lỗi khi lưu phân công. Vui lòng thử lại.");
  }finally{
    button.disabled=false;
  }
});
const INTAKE_IMAGE_TYPES=["image/jpeg","image/png","image/webp"];
const INTAKE_IMAGE_MAX_BYTES=8*1024*1024;
function selectedIntakeImage(){return $("intakeGallery").files[0]||$("intakeImage").files[0];}
function validateIntakeImage(file){
  if(!file)return "Chọn ảnh hồ sơ trước khi tiếp tục."; 
  if(!INTAKE_IMAGE_TYPES.includes(file.type))return "Định dạng ảnh không hợp lệ. Chỉ hỗ trợ JPG, PNG hoặc WebP."; 
  if(file.size>INTAKE_IMAGE_MAX_BYTES)return "Ảnh vượt quá giới hạn 8 MB."; 
  return "";
}
function onIntakeImageChange(source){
  $(source==="intakeImage"?"intakeGallery":"intakeImage").value="";
  // Invalidate any OCR still running for the previous image and restore the
  // control so the newly selected image can be processed immediately.
  intakeImageRevision++;
  $("intakePhotoFrame").classList.remove("ocr-reading");$("intakePhotoFrame").setAttribute("aria-busy","false");
  $("ocrButton").disabled=false;
  $("ocrButton").textContent="Đọc biển số từ ảnh";
  if(lastOcrPlate && $("intakePlate").value===lastOcrPlate)$("intakePlate").value="";
  lastOcrPlate="";
  lastOcrText="";
  const file=selectedIntakeImage();
  if(!file)return;
  const validationError=validateIntakeImage(file);
  if(validationError){$(source).value="";msg("intakeMessage",validationError);return;}
  $("ocrButton").click();
}
$("intakeImage").addEventListener("change",()=>onIntakeImageChange("intakeImage"));
$("intakeGallery").addEventListener("change",()=>onIntakeImageChange("intakeGallery"));
$("ocrButton").addEventListener("click",async()=>{
  const file=selectedIntakeImage();
  const validationError=validateIntakeImage(file);
  if(validationError){msg("intakeMessage",validationError);return}
  if(!window.Tesseract){msg("intakeMessage","Không tải được công cụ OCR. Bạn có thể nhập biển số thủ công.");return}
  const imageRevision=intakeImageRevision;
  const originalPlate=$("intakePlate").value, originalModel=$("intakeModel").value;
  $("intakePhotoFrame").classList.add("ocr-reading");$("intakePhotoFrame").setAttribute("aria-busy","true");
  $("ocrButton").disabled=true;$("ocrButton").textContent="Đang nhận dạng...";
  try{
    const result=await readIntakePlate(file,()=>imageRevision===intakeImageRevision);
    if(imageRevision!==intakeImageRevision)return;
    lastOcrText=result.text;
    const match=result.plate;
    const modelMatch=lastOcrText.toUpperCase().match(/(?:MODEL|DONG XE|DÒNG XE|LOAI XE|LOẠI XE)\s*[:\-]\s*([^\n\r]{2,80})/);
    
    if(match){
      lastOcrPlate=match;
      $("intakePlate").value===originalPlate&&($("intakePlate").value=lastOcrPlate);
      msg("intakeMessage","OCR đã đọc biển số. Vui lòng đối chiếu biển số và dòng xe trước khi lưu.",false);
    }else{lastOcrPlate="";msg("intakeMessage","Chưa đọc được biển số rõ ràng. Vui lòng nhập thủ công.");}
  }catch(err){
    if(imageRevision===intakeImageRevision){console.error(err);msg("intakeMessage","OCR gặp lỗi. Vui lòng nhập biển số thủ công.");}
  }finally{
    if(imageRevision===intakeImageRevision){$("intakePhotoFrame").classList.remove("ocr-reading");$("intakePhotoFrame").setAttribute("aria-busy","false");$("ocrButton").disabled=false;$("ocrButton").textContent="Đọc biển số từ ảnh";}
  }
});
$("intakeForm").addEventListener("submit",async e=>{
  e.preventDefault();
  const form=$("intakeForm"),submitButton=form.querySelector('button[type="submit"]'),file=selectedIntakeImage();
  if(submitButton.disabled)return;
  if($("ocrButton").disabled){msg("intakeMessage","Vui lòng đợi OCR hoàn tất hoặc nhập biển số thủ công trước khi lưu.");return}
  const imageValidationError=validateIntakeImage(file);
  if(imageValidationError){msg("intakeMessage",imageValidationError);return}
  // Snapshot fields before network requests so the photo and vehicle details
  // cannot drift apart while the upload is in progress.
  const plate=$("intakePlate").value.trim().toUpperCase();
  if(!/^\d{2}[A-Z]{1,2}-?\d{4,5}$/.test(plate)){msg("intakeMessage","Kiểm tra định dạng biển số, ví dụ 50H-00123.");return}
  const urgent=$("intakeUrgent").checked;
  const deliveryValue=$("intakeDelivery").value;
  let deliveryAt=null;
  if(deliveryValue){
    const date=new Date(deliveryValue);
    if(!Number.isFinite(date.getTime())){msg("intakeMessage","Thời gian dự kiến giao xe không hợp lệ.");return}
    deliveryAt=date.toISOString();
  }
  const externalParts=$("intakeExternalParts").value.trim();
  const partNames=externalParts.split(/\r?\n/).map(name=>name.trim().replace(/\s+/g," ").toLocaleLowerCase("vi-VN")).filter(Boolean);
  if(new Set(partNames).size!==partNames.length){msg("intakeMessage","Tên phụ tùng bị trùng. Vui lòng gộp số lượng vào cùng một dòng.");return}
  const intakeSnapshot={
    plate_number:plate,
    customer_name:$("intakeCustomer").value.trim()||null,
    vehicle_model:$("intakeModel").value.trim()||null,
    chassis_number:$("intakeChassis").value.trim()||null,
    document_type:$("intakeDocumentType").value,
    ocr_text:lastOcrText.trim()||null,
    admin_notes:$("intakeNotes").value.trim()||null
  };
  form.querySelectorAll("input,select,textarea,button").forEach(el=>el.disabled=true);
  let uploadedPath=null;
  try{
    // Re-check the station mapping before uploading so a reassignment made
    // while this advisor was signed in does not create an orphaned image.
    const {data:station,error:stationError}=await supabaseClient
      .from("intake_station_users").select("station_no").eq("profile_id",currentUser.id).maybeSingle();
    if(stationError||!station?.station_no){
      stationNo=null;
      $("stationBadge").textContent="Chưa được gán vị trí";
      form.querySelectorAll("input,select,textarea,button").forEach(el=>el.disabled=true);
      msg("intakeMessage","Vị trí tiếp nhận đã bị gỡ hoặc không thể xác minh. Vui lòng liên hệ quản lý.");
      return;
    }
    stationNo=station.station_no;
    $("stationBadge").textContent="VỊ TRÍ "+stationNo;

    msg("intakeMessage","Đang tải ảnh và lưu hồ sơ...",false);
    const ext=file.type==="image/png"?"png":file.type==="image/webp"?"webp":"jpg";
    const path=currentUser.id+"/"+crypto.randomUUID()+"."+ext;
    // Set the path before awaiting upload so a lost network response can still be reconciled.
    uploadedPath=path;
    const {error:uploadError}=await supabaseClient.storage.from("vehicle-intakes").upload(path,file,{contentType:file.type,upsert:false});
    if(uploadError){
      const {error:cleanupUploadError}=await supabaseClient.storage.from("vehicle-intakes").remove([path]);
      if(cleanupUploadError){
        console.error("Could not clean up image after upload error",cleanupUploadError);
        msg("intakeMessage","Tải ảnh thất bại và ảnh tạm chưa xóa được. Vui lòng báo quản lý kiểm tra.");
      }else msg("intakeMessage","Tải ảnh thất bại: "+uploadError.message);
      uploadedPath=null;
      return;
    }
    const record={...intakeSnapshot,image_path:path,station_no:stationNo,received_by:currentUser.id};
    const {data:created,error}=await supabaseClient.from("vehicle_intakes").insert(record).select("id,updated_at").single();
    if(error){
      const {error:cleanupError}=await supabaseClient.storage.from("vehicle-intakes").remove([path]);
      if(cleanupError)console.error("Could not remove the uploaded image after intake insert failed",cleanupError);
      msg("intakeMessage",cleanupError
        ?"Không lưu được hồ sơ và ảnh tạm chưa xóa được. Vui lòng báo quản lý để xử lý ảnh tồn."
        :"Không lưu được hồ sơ: "+error.message);
      return;
    }

    uploadedPath=null;
    if(externalParts||urgent||deliveryAt){
      try{
        const {error:partsError}=await supabaseClient.rpc("update_vehicle_intake_advisor_details",{
          p_vehicle_intake_id:created.id,p_expected_updated_at:created.updated_at,
          p_is_urgent:urgent,p_expected_delivery_at:deliveryAt,p_external_parts:externalParts
        });
        if(partsError)throw partsError;
      }catch(partsError){
        console.error("Intake saved but external parts update failed",partsError);
        form.querySelectorAll("input,select,textarea,button").forEach(el=>el.disabled=false);
        // Keep the entered parts available for recovery; do not resubmit the vehicle.
        form.querySelector('button[type="submit"]').disabled=true;
        msg("intakeMessage","Đã lưu xe "+plate+" nhưng chưa lưu thông tin xe gấp, giao xe hoặc phụ tùng. Hãy cập nhật tại hồ sơ xe trong danh sách; không tiếp nhận lại xe.");
        await loadIntakes(null,null,null,true);
        return;
      }
    }
    form.reset();lastOcrText="";lastOcrPlate="";intakeImageRevision++;toast("Đã lưu tiếp nhận xe.");msg("intakeMessage","Đã lưu hồ sơ: "+plate+". Đang làm mới danh sách xe.",false);await loadIntakes(null,null,null,true);
    $("intakeHistorySection")?.scrollIntoView({behavior:"smooth",block:"start"});
  }catch(error){
    console.error("Vehicle intake submission failed",error);
    if(uploadedPath){
      // A network failure can occur after the database accepted the insert.
      // Check by the unique image path before deciding whether it is safe to remove the uploaded file.
      try{
        const {data:existing,error:checkError}=await supabaseClient.from("vehicle_intakes")
          .select("id").eq("image_path",uploadedPath).maybeSingle();
        if(checkError){
          console.error("Could not verify intake after network failure; preserving image",checkError);
          msg("intakeMessage","Chưa xác minh được hồ sơ đã lưu hay chưa. Ảnh được giữ nguyên để tránh mất dữ liệu; vui lòng tải lại lịch sử hoặc báo quản lý kiểm tra trước khi gửi lại.");
          return;
        }
        if(existing){
          uploadedPath=null;
          form.reset();lastOcrText="";
          toast("Hồ sơ đã được lưu.");
          msg("intakeMessage","Hồ sơ đã được lưu thành công.",false);
          await loadIntakes();
          return;
        }
        const {error:cleanupError}=await supabaseClient.storage.from("vehicle-intakes").remove([uploadedPath]);
        uploadedPath=null;
        if(cleanupError)console.error("Could not remove orphan intake image",cleanupError);
      }catch(cleanupError){
        console.error("Could not reconcile uploaded intake image",cleanupError);
        msg("intakeMessage","Không xác minh được kết quả lưu hồ sơ. Ảnh tạm được giữ lại để tránh mất dữ liệu; vui lòng báo quản lý kiểm tra.");
        return;
      }
    }
    msg("intakeMessage","Có lỗi khi lưu hồ sơ. Vui lòng kiểm tra lịch sử trước khi gửi lại.");
  }finally{
    // Re-enable controls only after the transaction; a revoked station stays locked.
    form.querySelectorAll("input,select,textarea,button").forEach(el=>el.disabled=!stationNo);
    submitButton.disabled=!stationNo;
  }
});
$("technicianForm").addEventListener("submit",async e=>{
  e.preventDefault();
  if(profile?.role!=="admin")return;
  const form=$("technicianForm"),button=form.querySelector('button[type="submit"]');
  const id=$("technicianEmployee").value;
  if(!id){msg("technicianMessage","Vui lòng chọn nhân viên cần gán vai trò.");return}
  button.disabled=true;
  msg("technicianMessage","Đang cập nhật vai trò...",false);
  try{
    const {data:target,error:readError}=await supabaseClient
      .from("profiles").select("id,role,active,work_role").eq("id",id).maybeSingle();
    if(readError||!target)throw new Error("Không đọc được hồ sơ nhân viên. Vui lòng tải lại danh sách.");
    if(target.role!=="employee"||!target.active)throw new Error("Chỉ được gán vai trò cho nhân viên đang hoạt động.");
    if(target.work_role==="technician"){
      msg("technicianMessage","Nhân viên này đã được gán vai trò kỹ thuật viên.",false);
      return;
    }
    const {error}=await supabaseClient.from("profiles")
      .update({work_role:"technician"}).eq("id",id);
    if(error)throw new Error("Không cập nhật được. Vui lòng kiểm tra quyền quản lý chính.");
    msg("technicianMessage","Đã gán vai trò kỹ thuật viên.",false);
    await loadAdvisorSetup();
    await loadIntakes();
  }catch(error){
    console.error("Technician role assignment failed",error);
    msg("technicianMessage",error?.message||"Có lỗi khi cập nhật vai trò. Vui lòng thử lại.");
  }finally{
    button.disabled=false;
  }
});

// VND amounts must be positive safe integers; separators must be consistent.
function parsePartsOrderPrice(raw){
  const value=String(raw??"").trim();
  if(!/^(?:\d+|\d{1,3}(?:\.\d{3})+|\d{1,3}(?:,\d{3})+)$/.test(value))return null;
  const amount=Number(value.replace(/[.,]/g,""));
  return Number.isSafeInteger(amount)&&amount>0?amount:null;
}

async function loadPartsRequests(){
  if(loadPartsRequests.mutating)return;
  const host=$("partsRequestsList");if(!host||!currentUser||profile?.work_role!=="parts_clerk")return;
  document.querySelectorAll("[data-parts-tab]").forEach(button=>{button.classList.toggle("active",button.dataset.partsTab===activePartsTab);button.onclick=()=>{activePartsTab=button.dataset.partsTab;document.querySelectorAll("[data-parts-tab]").forEach(item=>item.classList.toggle("active",item===button));loadPartsRequests();};});
  const sequence=(loadPartsRequests.sequence||0)+1;loadPartsRequests.sequence=sequence;
  const userId=currentUser.id;
  const sameSession=()=>currentUser?.id===userId&&profile?.work_role==="parts_clerk";
  // Keep the current list visible while refreshing; a failed refresh must not
  // erase the last known purchase status or interrupt a pending interaction.
  const hasPreviousList=!!host.querySelector(".parts-request-card");
  if(!host.hasChildNodes())host.innerHTML='<div class="empty">Đang tải yêu cầu mua phụ tùng...</div>';
  try{
    const {data,error}=await supabaseClient.rpc("get_parts_clerk_external_parts_requests");
    if(sequence!==loadPartsRequests.sequence||!sameSession())return;
    if(error)throw error;
    const approvalSnapshot={};
    (data||[]).forEach(row=>(row.order_records||[]).forEach(order=>{
      if(order.advisor_ordered_at)approvalSnapshot[row.vehicle_intake_id+"|"+order.part_name]={
        plate:row.plate_number||"Xe chưa có biển số",part:order.part_name
      };
    }));
    loadPartsRequests.approvalSnapshotByUser=loadPartsRequests.approvalSnapshotByUser||{};
    const previousApprovalSnapshot=loadPartsRequests.approvalSnapshotByUser[userId];
    if(previousApprovalSnapshot){
      const newlyConfirmed=Object.keys(approvalSnapshot).filter(key=>!previousApprovalSnapshot[key]);
      if(newlyConfirmed.length){
        const first=approvalSnapshot[newlyConfirmed[0]];
        toastWithAction("CVDV đã xác nhận đặt hàng "+first.part+" · "+first.plate,"Mở đơn hàng đã được CVDV xác nhận",async()=>{
          activePartsTab="awaiting";
          await loadPartsRequests();
        });
      }
    }
    loadPartsRequests.approvalSnapshotByUser[userId]=approvalSnapshot;
    if(!data?.length){host.innerHTML='<div class="empty">Hiện không có xe cần mua phụ tùng ngoài.</div>';return}
    const visibleRequests=data.map(row=>{
      const purchased=row.external_parts_purchased||[];
      const ordered=(row.order_records||[]).filter(item=>item.is_ordered).map(item=>item.part_name);
      const parts=(row.external_parts||"").split(/\r?\n/).map(x=>x.trim()).filter(Boolean);
      return {...row,visibleParts:parts.filter(part=>{
        if(activePartsTab==="purchased")return purchased.includes(part);
        if(activePartsTab==="awaiting")return !purchased.includes(part)&&ordered.includes(part);
        return !purchased.includes(part)&&!ordered.includes(part);
      })};
    }).filter(row=>row.visibleParts.length);
    if(!visibleRequests.length){
      host.innerHTML='<div class="empty">'+(activePartsTab==="purchased"?"Chưa có phụ tùng đã mua.":activePartsTab==="awaiting"?"Chưa có phụ tùng chờ CVDV xác nhận.":"Không còn phụ tùng cần mua.")+'</div>';
      return;
    }
    host.innerHTML=visibleRequests.map(row=>{
      const purchased=row.external_parts_purchased||[];
      const partRows=row.visibleParts;
      const partList=partRows.map(part=>{
        const done=purchased.includes(part);
        const latestEvent=(row.purchase_events||[]).find(event=>event.part_name===part);
        const order=(row.order_records||[]).find(item=>item.part_name===part&&item.is_ordered);
        const eventLabel=latestEvent
          ? (latestEvent.action==="purchased"?"Đã mua lúc: ":"Hoàn tác lúc: ")+fmtDate(latestEvent.created_at)+" · "+(latestEvent.actor_name||"Không rõ người cập nhật")
          : "Chưa có lịch sử mua hàng";
        const advisorConfirmed=Boolean(order?.advisor_ordered_at);
        const orderLabel=order
          ? "Đã gửi: "+fmtDate(order.ordered_at)+" · "+Number(order.order_price).toLocaleString("vi-VN")+" đ · "+(order.ordered_by_name||"Không rõ người gửi")
          : "Chưa gửi yêu cầu đặt hàng";
        const partControls=done
          ? '<span class="pill done">Đã mua hàng</span><button class="btn btn-light" type="button" data-part-purchase-toggle="'+esc(row.vehicle_intake_id)+'" data-part-name="'+esc(part)+'" data-purchased="false">Hoàn tác</button>'
          : order
            ? advisorConfirmed
              ? '<span class="pill done">Đã đặt hàng · CVDV xác nhận</span><button class="btn btn-light" type="button" data-part-purchase-toggle="'+esc(row.vehicle_intake_id)+'" data-part-name="'+esc(part)+'" data-purchased="true">Đã mua hàng</button>'
              : '<span class="pill paused">Chờ CVDV xác nhận</span>'
            : '<button class="btn btn-light" type="button" data-part-order-open="'+esc(row.vehicle_intake_id)+'" data-part-name="'+esc(part)+'">Đặt hàng</button><button class="btn btn-light" type="button" data-part-purchase-toggle="'+esc(row.vehicle_intake_id)+'" data-part-name="'+esc(part)+'" data-purchased="true">Đã mua hàng</button>'+
              '<form class="part-order-form hidden" data-part-order-form="'+esc(row.vehicle_intake_id)+'" data-part-name="'+esc(part)+'">'+
              '<label>Giá đặt hàng (VNĐ)<input type="text" inputmode="numeric" name="price" placeholder="Ví dụ: 150.000" required></label>'+
              '<label>Thời gian đặt hàng<input type="datetime-local" name="ordered_at" required></label>'+
              '<button class="btn btn-primary" type="submit">Gửi thông tin</button></form>';
        return '<div class="task-meta external-part-row"><span>'+esc(part)+'</span>'+partControls+
          '<div class="task-meta"><span>'+esc(orderLabel)+'</span></div><div class="task-meta"><span>'+esc(eventLabel)+'</span></div></div>';
      }).join("");
      return '<article class="task-card parts-request-card">'+
        '<div class="task-top"><div class="task-title">'+esc(row.plate_number||"Chưa có biển số")+'</div><span class="pill priority">Mua ngoài</span></div>'+
        '<div class="task-meta"><span>Ngày tiếp nhận: '+esc(fmtDate(row.received_at))+'</span></div>'+
        '<div class="task-notes"><strong>Phụ tùng cần mua:</strong></div>'+partList+
        '<div class="task-meta"><span>CVDV phụ trách: <strong>'+esc(row.advisor_name||"Chưa rõ")+'</strong></span></div>'+
      '</article>';
    }).join("");
    host.querySelectorAll("[data-part-order-open]").forEach(button=>button.addEventListener("click",()=>{
      const form=button.parentElement.querySelector("[data-part-order-form]");
      if(!form)return;
      form.classList.toggle("hidden");
      if(!form.classList.contains("hidden")){
        const dateField=form.querySelector('[name="ordered_at"]');
        if(dateField&&!dateField.value)dateField.value=toLocalDateTimeInput(new Date().toISOString());
        form.querySelector('[name="price"]')?.focus();
      }
    }));
    host.querySelectorAll("[data-part-order-form]").forEach(form=>form.addEventListener("submit",async event=>{
      event.preventDefault();
      const vehicleId=form.dataset.partOrderForm,partName=form.dataset.partName;
      const price=parsePartsOrderPrice(form.querySelector('[name="price"]')?.value);
      const orderedAt=form.querySelector('[name="ordered_at"]')?.value;
      if(price===null){toast("Giá không hợp lệ. Nhập số VNĐ lớn hơn 0, ví dụ 150.000.");return;}
      if(!orderedAt){toast("Vui lòng chọn thời gian đặt hàng.");return;}
      if(loadPartsRequests.mutating||!sameSession())return;
      loadPartsRequests.mutating=true;
      ++loadPartsRequests.sequence;
      host.querySelectorAll("button,input").forEach(control=>control.disabled=true);
      try{
        const {error}=await supabaseClient.rpc("set_external_part_ordered",{
          p_vehicle_intake_id:vehicleId,p_part_name:partName,p_ordered:true,
          p_order_price:price,p_ordered_at:new Date(orderedAt).toISOString()
        });
        if(error)throw error;
        loadPartsRequests.mutating=false;
        if(sameSession()){activePartsTab="awaiting";await loadPartsRequests();toast("Đã gửi thông tin đặt hàng đến CVDV.");}
      }catch(error){
        loadPartsRequests.mutating=false;
        if(!sameSession())return;
        console.error("External part order submission failed",error);
        toast(error?.message||"Không gửi được thông tin đặt hàng.");
        host.querySelectorAll("button,input").forEach(control=>control.disabled=false);
      }
    }));
    host.querySelectorAll("[data-part-purchase-toggle]").forEach(button=>button.addEventListener("click",async()=>{
      const vehicleId=button.dataset.partPurchaseToggle,partName=button.dataset.partName;
      const purchased=button.dataset.purchased==="true";
      if(loadPartsRequests.mutating||!sameSession())return;
      if(!confirm((purchased?"Xác nhận đã mua hàng: ":"Hoàn tác trạng thái đã mua: ")+partName+"?"))return;
      loadPartsRequests.mutating=true;
      ++loadPartsRequests.sequence;
      host.querySelectorAll("[data-part-purchase-toggle]").forEach(b=>b.disabled=true);
      try{
        const {error}=await supabaseClient.rpc("set_external_part_purchased",{
          p_vehicle_intake_id:vehicleId,p_part_name:partName,p_purchased:purchased
        });
        if(error)throw error;
        if(!sameSession()){loadPartsRequests.mutating=false;return;}
        loadPartsRequests.mutating=false;
        await loadPartsRequests();
        if(purchased){
          toastWithAction("Đã xác nhận mua phụ tùng: "+partName,"Hoàn tác",async()=>{
            if(!sameSession()||loadPartsRequests.mutating)return;
            loadPartsRequests.mutating=true;
            ++loadPartsRequests.sequence;
            try{
              const {error}=await supabaseClient.rpc("set_external_part_purchased",{p_vehicle_intake_id:vehicleId,p_part_name:partName,p_purchased:false});
              if(error)throw error;
            }finally{loadPartsRequests.mutating=false;}
            if(sameSession()){await loadPartsRequests();toast("Đã hoàn tác trạng thái mua: "+partName);}
          });
        }else toast("Đã hoàn tác trạng thái mua: "+partName);
      }catch(error){
        loadPartsRequests.mutating=false;
        if(!sameSession())return;
        console.error("External part purchase status update failed",error);
        toast(error?.message||"Không cập nhật được trạng thái mua hàng. Vui lòng thử lại.");
        loadPartsRequests.mutating=false;
        host.querySelectorAll("[data-part-purchase-toggle]").forEach(b=>b.disabled=false);
      }
    }));
  }catch(error){
    if(sequence!==loadPartsRequests.sequence||!sameSession())return;
    console.error("Parts request load failed",error);
    if(hasPreviousList&&host.querySelector(".parts-request-card")){
      toast("Không làm mới được danh sách. Đang hiển thị dữ liệu lần tải trước; vui lòng thử lại.");
    }else{
      host.innerHTML='<div class="empty">Không tải được yêu cầu mua phụ tùng. Vui lòng thử tải lại.</div>';
    }
  }
}
$("refreshPartsRequestsBtn")?.addEventListener("click",loadPartsRequests);

function toLocalDateTimeInput(value){
  if(!value)return "";
  const date=new Date(value);
  if(!Number.isFinite(date.getTime()))return "";
  return new Date(date.getTime()-date.getTimezoneOffset()*60000).toISOString().slice(0,16);
}

function vietnamDateKey(value){
  if(!value)return "";
  const date=new Date(value);
  if(!Number.isFinite(date.getTime()))return "";
  const parts=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Ho_Chi_Minh",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(date);
  const part=name=>parts.find(item=>item.type===name)?.value||"";
  return part("year")+"-"+part("month")+"-"+part("day");
}

async function loadIntakes(savedAdvisorId=null,savedWarehouseId=null){
  // Do not replace upload controls while files are being saved or reviewed.
  if(attachmentUploadsInProgress.size && !arguments[3])return;
  const discardAssignmentId=arguments[2]??null;
  const loadSequence=++intakeLoadSequence,userId=currentUser?.id;
  const host=$("intakeHistory");if(!host)return;
  const openVehicleDetails=new Set([...host.querySelectorAll("[data-vehicle-detail][open]")].map(el=>el.dataset.vehicleDetail));
  // Preserve selected files when a background refresh would replace the inputs.
  if(!arguments[3]&&[...host.querySelectorAll("[data-attachment-files], [data-attachment-camera]")].some(input=>input.files?.length))return;
  // Keep the existing form visible during refresh so edits are not lost.
  if(!host.hasChildNodes())host.innerHTML='<div class="empty">Đang tải lịch sử...</div>';
  try{
  let q=supabaseClient.from("vehicle_intakes")
    .select("id,plate_number,customer_name,vehicle_model,document_type,image_path,station_no,received_at,status,admin_notes,received_by,closed_at,admin_closed_at,admin_close_reason,is_urgent,expected_delivery_at,updated_at")
    .order("received_at",{ascending:false})
    .order("id",{ascending:false});
  if(profile.role==="employee"&&profile.work_role==="intake")q=q.eq("received_by",currentUser.id);
  // The workshop can receive about 200 vehicles per month. Fetch every page
  // so older open repairs are not hidden by an arbitrary 100-row screen limit.
  const data=[];let offset=0,error=null;
  while(true){
    const page=await q.range(offset,offset+499);
    if(page.error){error=page.error;break;}
    const rows=page.data||[];data.push(...rows);
    if(rows.length<500)break;
    offset+=rows.length;
    if(offset>=20000){
      // Probe one extra row so exactly 20,000 records remain valid.
      const overflow=await q.range(20000,20000);
      if(overflow.error){error=overflow.error;break;}
      if((overflow.data||[]).length){
        error=new Error("Số hồ sơ vượt giới hạn tải an toàn 20.000 xe. Vui lòng liên hệ quản trị viên.");
      }
      break;
    }
    if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
  }
  if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
  if(error){
    if(host.querySelector("[data-save-advisor-details], [data-save-warehouse-status]"))toast("Không làm mới được dữ liệu. Nội dung đang nhập vẫn được giữ; vui lòng thử lại.");
    else host.innerHTML='<div class="empty">Không tải được lịch sử tiếp nhận.</div>';
    console.error(error);return
  }
  const isAdmin=profile.role==="admin";
  const isManager=isAdmin||(profile.role==="employee"&&profile.work_role==="manager");
  const isAdvisor=profile.work_role==="intake";
  const isWarehouse=profile.role==="employee"&&profile.work_role==="warehouse";

  // Continue through shared assignment/event aggregation so CVDV
  // dashboard tiles are populated on the first load as well.
  const [techRes,assignments,nicknameRes]=await Promise.all([
    isManager
      ? supabaseClient.from("profiles").select("id,full_name,active").eq("work_role","technician").order("full_name")
      : Promise.resolve({data:[],error:null}),
    data.length && (isManager||isAdvisor)
      ? (async()=>{
          // A full workshop history can contain 20,000 vehicles. Keep each
          // PostgREST IN filter bounded and page the assignment rows in a
          // stable order so the manager never sees a partial picker silently.
          const allAssignments=[],vehicleIds=data.map(row=>row.id);
          for(let batchStart=0;batchStart<vehicleIds.length;batchStart+=100){
            const batchIds=vehicleIds.slice(batchStart,batchStart+100);
            let offset=0;
            while(true){
              const page=await supabaseClient.from("vehicle_intake_technicians")
                .select("vehicle_intake_id,technician_id,status,pause_reason,started_at,completed_at,unassigned_at,profile:profiles!vehicle_intake_technicians_technician_id_fkey(full_name,active)")
                .in("vehicle_intake_id",batchIds)
                .is("unassigned_at",null)
                .order("vehicle_intake_id",{ascending:true})
                .order("technician_id",{ascending:true})
                .range(offset,offset+999);
              if(page.error)return {data:null,error:page.error};
              const rows=page.data||[];allAssignments.push(...rows);
              if(allAssignments.length>300000)return {data:null,error:new Error("Số phân công vượt giới hạn tải an toàn 300.000 bản ghi. Vui lòng liên hệ quản trị viên.")};
              if(rows.length<1000)break;
              offset+=rows.length;
            }
            if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return {data:null,error:new Error("Đã hủy lượt tải cũ.")};
          }
          return {data:allAssignments,error:null};
        })()
      : Promise.resolve({data:[],error:null}),
    isManager
      ? supabaseClient.from("manager_technician_nicknames").select("technician_id,nickname").eq("manager_id",userId)
      : Promise.resolve({data:[],error:null})
  ]);
  if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;

  // Advisor vehicle cards must remain visible even if the optional progress
  // relation is temporarily unavailable. Manager assignment editing remains
  // fail-closed because saving an empty picker could remove assignments.
  if(isAdvisor && assignments.error){
    console.warn("Advisor vehicle progress unavailable; rendering intake records",assignments.error);
    assignments.data=[];
    assignments.error=null;
    toast("Danh sách xe vẫn được tải; tạm thời chưa tải được tiến độ kỹ thuật viên.");
  }
  // Never render an empty technician picker when its source query failed:
  // saving that empty picker could unintentionally remove every assignment.
  if(assignments.error || (isManager && (techRes.error || nicknameRes.error))){
    if(host.querySelector("[data-save-advisor-details], [data-save-warehouse-status]")){
      toast("Không tải được dữ liệu phân công. Nội dung đang nhập được giữ; vui lòng tải lại trước khi phân công.");
      host.querySelectorAll("[data-assign-intake]").forEach(button=>button.disabled=true);
    }else{
      host.innerHTML='<div class="empty">Không tải được danh sách kỹ thuật viên, tên gợi nhớ hoặc phân công hiện tại. Để tránh ghi đè nhầm, chức năng phân công đang tạm khóa. Vui lòng tải lại.</div>';
    }
    console.error("Intake assignment data unavailable",assignments.error||techRes.error||nicknameRes.error);
    return;
  }

  const plateChangesByVehicle={};
  if(isManager||isAdvisor){
    for(let batchStart=0;batchStart<data.length;batchStart+=100){
      const batchIds=data.slice(batchStart,batchStart+100).map(row=>row.id);
      const page=await supabaseClient.from("vehicle_intake_plate_changes")
        .select("vehicle_intake_id,old_plate_number,new_plate_number,changed_by_name,changed_at")
        .in("vehicle_intake_id",batchIds)
        .order("changed_at",{ascending:false});
      if(page.error){
        console.warn("Vehicle plate correction history unavailable",page.error);
        break;
      }
      (page.data||[]).forEach(change=>(plateChangesByVehicle[change.vehicle_intake_id]??=[]).push(change));
      if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
    }
  }
  const managerNicknameByTech=Object.fromEntries((nicknameRes.data||[]).map(row=>[row.technician_id,row.nickname]));
  const displayTechnicianName=(technicianId,fullName)=>managerNicknameByTech[technicianId]||fullName||"Kỹ thuật viên";
  const nicknamePanel=$("managerNicknamePanel");
  if(nicknamePanel){
    // Preserve unsaved manager nickname edits across realtime refreshes.
    const nicknameDrafts=new Map();
    nicknamePanel.querySelectorAll("[data-tech-nickname]").forEach(input=>{
      if(input.value!==input.defaultValue)nicknameDrafts.set(input.dataset.techNickname,input.value);
    });
    nicknamePanel.classList.toggle("hidden",!isManager||activeIntakeScreen!=="technicians");
    nicknamePanel.innerHTML=isManager
      ? '<div class="section-heading"><div><div class="eyebrow">DANH SÁCH RIÊNG CỦA QUẢN LÝ</div><h3>Tên gợi nhớ kỹ thuật viên</h3><p class="muted small">Tên này chỉ hiển thị trong màn hình Quản lý. Để trống rồi lưu sẽ dùng lại họ tên thật.</p></div></div>'+
        '<div class="stack">'+(techRes.data||[]).filter(t=>t.active).map(t=>'<div class="task-actions"><label class="grow">'+esc(t.full_name||"Kỹ thuật viên")+'<input type="text" maxlength="80" data-tech-nickname="'+esc(t.id)+'" value="'+esc(managerNicknameByTech[t.id]||"")+'" placeholder="Nhập tên gợi nhớ (không bắt buộc)"></label><button class="btn btn-light" type="button" data-save-tech-nickname="'+esc(t.id)+'">Lưu</button></div>').join("")+'</div>'
      : "";
    nicknamePanel.querySelectorAll("[data-tech-nickname]").forEach(input=>{
      if(nicknameDrafts.has(input.dataset.techNickname))input.value=nicknameDrafts.get(input.dataset.techNickname);
    });
    nicknamePanel.querySelectorAll("[data-save-tech-nickname]").forEach(btn=>btn.addEventListener("click",async()=>{
      const technicianId=btn.dataset.saveTechNickname;
      const input=nicknamePanel.querySelector('[data-tech-nickname="'+technicianId+'"]');
      const nickname=(input?.value||"").trim();
      if(input)input.disabled=true;
      btn.disabled=true;
      try{
        let result;
        if(nickname){
          result=await supabaseClient.from("manager_technician_nicknames").upsert(
            {manager_id:currentUser.id,technician_id:technicianId,nickname},
            {onConflict:"manager_id,technician_id"}
          );
        }else{
          result=await supabaseClient.from("manager_technician_nicknames")
            .delete().eq("manager_id",currentUser.id).eq("technician_id",technicianId);
        }
        if(result.error)throw result.error;
        toast(nickname?"Đã lưu tên gợi nhớ.":"Đã xóa tên gợi nhớ; màn hình Quản lý sẽ dùng họ tên thật.");
        if(input)input.defaultValue=input.value;
        await loadIntakes();
      }catch(error){
        console.error("Technician nickname save failed",error);
        toast(error?.message||"Không thể lưu tên gợi nhớ. Vui lòng thử lại.");
      }finally{if(input)input.disabled=false;btn.disabled=false;}
    }));
  }

  if(!data.length && !isManager && !isAdvisor){
    host.innerHTML='<div class="empty">Chưa có xe nào trong danh sách này.</div>';
    return;
  }

  const byIntake={};
  (assignments.data||[]).forEach(a=>(byIntake[a.vehicle_intake_id]??=[]).push(a));

  let events={data:[],error:null};
  if(isManager||isAdvisor||profile.work_role==="warehouse"){
    // Keep each event query bounded to 100 vehicle IDs. A manager can have
    // 20,000 intake records, which is too large for one PostgREST IN filter.
    // Page each batch independently; events are grouped by vehicle below.
    const allEvents=[],vehicleIds=data.map(row=>row.id);
    for(let batchStart=0;batchStart<vehicleIds.length;batchStart+=100){
      const batchIds=vehicleIds.slice(batchStart,batchStart+100);
      let offset=0;
      while(true){
        const page=await supabaseClient.from("vehicle_intake_technician_events")
          .select("vehicle_intake_id,technician_id,event_type,previous_status,new_status,reason,created_at,actor:profiles!vehicle_intake_technician_events_actor_id_fkey(full_name),technician:profiles!vehicle_intake_technician_events_technician_id_fkey(full_name)")
          .in("vehicle_intake_id",batchIds)
          .order("created_at",{ascending:false})
          .order("id",{ascending:false})
          .range(offset,offset+499);
        if(page.error){events={data:null,error:page.error};break;}
        const rows=page.data||[];allEvents.push(...rows);
        if(allEvents.length>20000){
          events={data:null,error:new Error("Lịch sử vượt giới hạn tải an toàn 20.000 sự kiện. Vui lòng liên hệ quản trị viên.")};
          break;
        }
        if(rows.length<500)break;
        offset+=rows.length;
      }
      if(events.error)break;
      if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
    }
    if(!events.error)events={data:allEvents,error:null};
  }
  if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
  if(events.error) console.warn("Vehicle intake event history unavailable",events.error);
  if(isManager && events.error){host.innerHTML='<div class="empty">Không tải được lịch sử thao tác để phân loại xe. Vui lòng tải lại.</div>';return;}
  const eventsByIntake={};
  (events.data||[]).forEach(ev=>(eventsByIntake[ev.vehicle_intake_id]??=[]).push(ev));

  if(isManager && typeof window.updateManagerDashboard==="function"){
    const started=r=>(eventsByIntake[r.id]||[]).some(e=>["started","resumed","paused","completed"].includes(e.event_type));
    const done=r=>(byIntake[r.id]||[]).length>0&&(byIntake[r.id]||[]).every(a=>a.status==="completed");
    const today=new Date().toDateString();
    window.updateManagerDashboard({
      queue:data.filter(r=>r.status!=="closed"&&!(byIntake[r.id]||[]).length&&!started(r)).length,
      waiting:data.filter(r=>r.status!=="closed"&&(byIntake[r.id]||[]).some(a=>a.status==="assigned")&&!(byIntake[r.id]||[]).some(a=>["in_progress","paused","completed"].includes(a.status))&&!started(r)).length,
      doing:data.filter(r=>r.status!=="closed"&&(byIntake[r.id]||[]).some(a=>["in_progress","paused"].includes(a.status))).length,
      completed:data.filter(r=>(eventsByIntake[r.id]||[]).some(e=>e.event_type==="completed"&&new Date(e.created_at).toDateString()===today)).length
    });
  }

  // PostgREST may cap each response at 1,000 rows. Page audit events
  // and attachments independently so busy vehicles do not lose history.
  async function readVehicleHistoryPages(makeQuery,limit,label){
    const rows=[];
    for(let offset=0;;offset+=500){
      const page=await makeQuery().range(offset,offset+499);
      if(page.error)throw page.error;
      if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return null;
      const batch=page.data||[];
      rows.push(...batch);
      if(rows.length>limit)throw new Error(label+" vượt giới hạn tải an toàn.");
      if(batch.length<500)return rows;
    }
  }
  const warehouseStatusRows=[],warehouseAuditRows=[];
  let warehouseDetailsUnavailable=false;
  for(let batchStart=0;batchStart<data.length;batchStart+=100){
    const batchIds=data.slice(batchStart,batchStart+100).map(row=>row.id);
    let statusPage,auditRows;
    try{
    [statusPage,auditRows]=await Promise.all([
      supabaseClient.from("vehicle_intake_warehouse_status")
        .select("vehicle_intake_id,stock_status,missing_parts_note,quotation_status,updated_at")
        .in("vehicle_intake_id",batchIds),
      readVehicleHistoryPages(()=>supabaseClient.from("vehicle_intake_warehouse_status_events")
        .select("vehicle_intake_id,field_name,old_value,new_value,note,actor_name,created_at")
        .in("vehicle_intake_id",batchIds)
        .order("created_at",{ascending:false}).order("id",{ascending:false}),20000,"Lịch sử kho")
    ]);
    if(statusPage.error)throw statusPage.error;
    }catch(error){
      if(!isAdvisor)throw error;
      console.warn("Warehouse details unavailable",error);
      warehouseDetailsUnavailable=true;
      continue;
    }
    if(!auditRows||loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
    warehouseStatusRows.push(...(statusPage.data||[]));
    warehouseAuditRows.push(...auditRows);
    if(warehouseAuditRows.length>20000)throw new Error("Lịch sử kho vượt giới hạn tải an toàn 20.000 sự kiện.");
  }
  const warehouseStatusByIntake=Object.fromEntries(warehouseStatusRows.map(row=>[row.vehicle_intake_id,row]));
  const warehouseEventsByIntake={};
  warehouseAuditRows.forEach(ev=>(warehouseEventsByIntake[ev.vehicle_intake_id]??=[]).push(ev));
  const externalPartsRows=[];
  if(isAdmin||isManager||isWarehouse||isAdvisor){
    for(let batchStart=0;batchStart<data.length;batchStart+=100){
      const batchIds=data.slice(batchStart,batchStart+100).map(row=>row.id);
      const partsPage=await supabaseClient.from("vehicle_intake_external_parts")
        .select("vehicle_intake_id,external_parts,external_parts_purchased")
        .in("vehicle_intake_id",batchIds);
      if(partsPage.error){
        if(!isAdvisor)throw partsPage.error;
        console.warn("Advisor external-parts details unavailable; continuing vehicle list",partsPage.error);
        toast("Danh sách xe vẫn được tải; thông tin phụ tùng mua ngoài tạm thời chưa hiển thị.");
        break;
      }
      externalPartsRows.push(...(partsPage.data||[]));
      if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
    }
  }
  const externalPartsByIntake=Object.fromEntries(externalPartsRows.map(row=>[row.vehicle_intake_id,row]));
  data.forEach(row=>{
    const parts=externalPartsByIntake[row.id];
    row.external_parts=parts?.external_parts||"";
    row.external_parts_purchased=parts?.external_parts_purchased||[];
  });

  let externalPartOrderRows=[],orderResultError=false;
  if(isAdmin||isManager||isWarehouse||isAdvisor){
    const orderResult=await supabaseClient.rpc("get_vehicle_intake_external_part_order_status");
    // A newer refresh or a sign-out may have happened while the RPC was pending.
    // Do not show an obsolete error notification in the next workspace.
    if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
    if(orderResult.error){
      orderResultError=true;
      console.warn("External part order status unavailable",orderResult.error);
      toast("Chưa tải được trạng thái đặt hàng phụ tùng; vui lòng tải lại để xem đầy đủ.");
    }else externalPartOrderRows=orderResult.data||[];
    if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
  }
  const externalPartOrdersByIntake={};
  externalPartOrderRows.forEach(row=>(externalPartOrdersByIntake[row.vehicle_intake_id]??=[]).push(row));
  let managerPartsActivityRows=[],managerPartsActivityUnavailable=false;
  if(isManager){
    try{
      for(let offset=0;;offset+=500){
        const page=await supabaseClient.rpc("get_manager_external_part_activity").range(offset,offset+499);
        if(page.error)throw page.error;
        const rows=page.data||[];
        managerPartsActivityRows.push(...rows);
        if(managerPartsActivityRows.length>20000)throw new Error("Lịch sử phụ tùng vượt giới hạn tải an toàn 20.000 sự kiện.");
        if(rows.length<500)break;
        if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
      }
    }catch(error){
      managerPartsActivityUnavailable=true;
      console.warn("Manager external-parts audit history unavailable",error);
    }
  }
  const managerPartsActivityByIntake={};
  managerPartsActivityRows.forEach(row=>(managerPartsActivityByIntake[row.vehicle_intake_id]??=[]).push(row));
  if(isAdvisor){
    const orderSubmissionSnapshot={};
    externalPartOrderRows.filter(row=>!row.advisor_ordered_at).forEach(row=>{
      orderSubmissionSnapshot[row.vehicle_intake_id+"|"+row.part_name]=row;
    });
    loadIntakes.orderSubmissionSnapshotByUser=loadIntakes.orderSubmissionSnapshotByUser||{};
    const previousOrderSnapshot=loadIntakes.orderSubmissionSnapshotByUser[userId];
    if(previousOrderSnapshot){
      const newOrders=Object.keys(orderSubmissionSnapshot).filter(key=>!previousOrderSnapshot[key]);
      if(newOrders.length){
        const first=orderSubmissionSnapshot[newOrders[0]];
        toastWithAction("Có yêu cầu đặt hàng phụ tùng mới: "+first.part_name,"Xem yêu cầu",async()=>loadIntakes());
      }
    }
    loadIntakes.orderSubmissionSnapshotByUser[userId]=orderSubmissionSnapshot;
  }
  data.forEach(row=>{row.external_part_order_records=externalPartOrdersByIntake[row.id]||[];row.external_part_order_status_unavailable=Boolean(orderResultError);});


  const attachmentRows=[];
  let attachmentDetailsUnavailable=false;
  try{
  for(let batchStart=0;batchStart<data.length;batchStart+=100){
    const batchIds=data.slice(batchStart,batchStart+100).map(row=>row.id);
    const rows=await readVehicleHistoryPages(()=>supabaseClient.from("vehicle_intake_attachments")
      .select("id,vehicle_intake_id,document_type,storage_path,file_name,mime_type,file_size_bytes,uploaded_by_name,created_at")
      .in("vehicle_intake_id",batchIds)
      .order("created_at",{ascending:false}).order("id",{ascending:false}),50000,"Ảnh hồ sơ");
    if(!rows)return;
    attachmentRows.push(...rows);
    if(attachmentRows.length>50000)throw new Error("Số ảnh hồ sơ vượt giới hạn tải an toàn 50.000 tệp.");
  }
  }catch(error){
    if(!isAdvisor)throw error;
    console.warn("Intake attachments unavailable",error);
    attachmentDetailsUnavailable=true;
    attachmentRows.length=0;
  }
  const attachmentUrls=await createIntakeAttachmentUrls(attachmentRows);
  if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
  const attachmentsByIntake={};
  attachmentRows.forEach((row,index)=>(attachmentsByIntake[row.vehicle_intake_id]??=[]).push({
    ...row,
    uploaderName:row.uploaded_by_name||"Không xác định",
    signedUrl:attachmentUrls[index]
  }));

  const signed=await createIntakeImageUrls(data);
  if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
  const statusLabels={assigned:"Chờ bắt đầu",in_progress:"Đang làm",paused:"Tạm dừng",completed:"Hoàn thành",cancelled:"Đã gỡ"};
  const eventLabels={assigned:"Phân công",unassigned:"Gỡ phân công",started:"Bắt đầu",paused:"Tạm dừng",resumed:"Tiếp tục",completed:"Hoàn thành",admin_closed:"Admin đóng ngoại lệ"};

  // File inputs cannot be restored programmatically after a card redraw.
  // Keep selected images in the DOM during background refreshes.
  if(hasPendingIntakeImages(host)){
    return;
  }

  // Capture unsaved advisor fields immediately before replacing the cards.
  // Realtime updates can arrive while an advisor is typing.
  const assignmentDrafts=new Map();
  host.querySelectorAll("[data-tech-choice]").forEach(select=>{
    if(select.dataset.techChoice===discardAssignmentId)return;
    const selected=[...select.options].filter(o=>o.selected).map(o=>o.value).sort();
    const original=[...select.options].filter(o=>o.defaultSelected).map(o=>o.value).sort();
    if(JSON.stringify(selected)!==JSON.stringify(original))
      assignmentDrafts.set(select.dataset.techChoice,{selected,original:select._assignmentDraftOriginal||original});
  });
  const advisorDrafts=new Map();
  host.querySelectorAll("[data-save-advisor-details]").forEach(button=>{
    const id=button.dataset.saveAdvisorDetails;
    if(id===savedAdvisorId)return;
    const urgent=host.querySelector('[data-advisor-urgent="'+id+'"]');
    const delivery=host.querySelector('[data-advisor-delivery="'+id+'"]');
    const parts=host.querySelector('[data-advisor-parts="'+id+'"]');
    if(urgent&&delivery&&parts&&(urgent.checked!==urgent.defaultChecked||delivery.value!==delivery.defaultValue||parts.value!==parts.defaultValue)){
      advisorDrafts.set(id,{urgent:urgent.checked,delivery:delivery.value,parts:parts.value,original:button._advisorDraftOriginal||{urgent:urgent.defaultChecked,delivery:delivery.defaultValue,parts:parts.defaultValue,updatedAt:button.dataset.advisorUpdatedAt||""}});
    }
  });
  // Preserve unsaved warehouse edits across realtime refreshes.
  const warehouseDrafts=new Map();
  host.querySelectorAll("[data-save-warehouse-status]").forEach(button=>{
    const id=button.dataset.saveWarehouseStatus;
    if(id===savedWarehouseId)return;
    const stock=host.querySelector('[data-warehouse-stock="'+id+'"]');
    const note=host.querySelector('[data-warehouse-note="'+id+'"]');
    const quote=host.querySelector('[data-warehouse-quote="'+id+'"]');
    if(!stock||!note||!quote)return;
    const original=button._warehouseDraftOriginal||{stock:stock.dataset.originalStock,note:note.dataset.originalNote||"",quote:quote.dataset.originalQuote};
    if(stock.value!==original.stock||note.value!==original.note||quote.value!==original.quote)
      warehouseDrafts.set(id,{stock:stock.value,note:note.value,quote:quote.value,original});
  });
  if(isAdvisor && typeof window.updateAdvisorDashboard==="function"){
    const done=r=>r.status==="closed"||((byIntake[r.id]||[]).length>0&&(byIntake[r.id]||[]).every(a=>a.status==="completed"));
    const doing=r=>!done(r)&&(byIntake[r.id]||[]).some(a=>["in_progress","paused"].includes(a.status));
    const today=new Date().toDateString();
    const received=data.filter(r=>new Date(r.received_at).toDateString()===today).length;
    const completedToday=data.filter(r=>done(r)&&(eventsByIntake[r.id]||[]).some(event=>event.event_type==="completed"&&new Date(event.created_at).toDateString()===today)).length;
    window.updateAdvisorDashboard({queue:data.filter(r=>!done(r)&&!doing(r)).length,doing:data.filter(doing).length,completed:data.filter(done).length,received,completedToday});
  }
  // Advisor lists use the Vietnam business date, independent of device timezone.
  const todayVietnam=vietnamDateKey(new Date());
  const advisorDone=r=>r.status==="closed"||((byIntake[r.id]||[]).length>0&&(byIntake[r.id]||[]).every(a=>a.status==="completed"));
  const advisorAssigned=r=>(byIntake[r.id]||[]).length>0;
  const advisorCompletedToday=r=>advisorDone(r)&&(eventsByIntake[r.id]||[]).some(e=>e.event_type==="completed"&&vietnamDateKey(e.created_at)===todayVietnam);
  const visibleData=isAdvisor&&activeIntakeScreen==="vehicles"
    ? data.filter(r=>r.received_by===currentUser.id&&(vietnamDateKey(r.received_at)===todayVietnam||(!advisorDone(r)&&advisorAssigned(r))||advisorCompletedToday(r)))
    : isAdvisor&&activeIntakeScreen==="queue"
      ? data.filter(r=>r.received_by===currentUser.id&&!advisorDone(r)&&!advisorAssigned(r))
    : isAdvisor&&activeIntakeScreen==="photos"
      ? data
      : isWarehouse
    ? data.filter(r=>{
        const status=warehouseStatusByIntake[r.id]||{stock_status:"pending",quotation_status:"unknown"};
        const completed=status.stock_status==="full"&&status.quotation_status==="available";
        // Keep an unsaved warehouse draft visible if the vehicle changes tabs.
        return warehouseDrafts.has(r.id) || (activeWarehouseTab==="completed" ? completed : !completed);
      })
    : isManager && activeIntakeScreen==="queue"
      ? data.filter(r=>r.status!=="closed" && !(byIntake[r.id]||[]).length && !(eventsByIntake[r.id]||[]).some(e=>["started","resumed","paused","completed"].includes(e.event_type)))
    : isManager && activeIntakeScreen==="waiting"
      ? data.filter(r=>r.status!=="closed" && (byIntake[r.id]||[]).some(a=>a.status==="assigned") && !(byIntake[r.id]||[]).some(a=>["in_progress","paused","completed"].includes(a.status)) && !(eventsByIntake[r.id]||[]).some(e=>["started","resumed","paused","completed"].includes(e.event_type)))
    : activeIntakeScreen==="queue"
    ? data.filter(r=>advisorDrafts.has(r.id) || assignmentDrafts.has(r.id) || (r.status!=="closed" && !(byIntake[r.id]||[]).some(a=>["in_progress","paused"].includes(a.status)) && !((byIntake[r.id]||[]).length>0 && (byIntake[r.id]||[]).every(a=>a.status==="completed"))))
    : activeIntakeScreen==="doing"
      ? data.filter(r=>r.status!=="closed" && (byIntake[r.id]||[]).some(a=>(isAdvisor?["assigned","in_progress","paused"]:["in_progress","paused"]).includes(a.status)))
      : activeIntakeScreen==="completed"
        ? data.filter(r=>isManager ? (byIntake[r.id]||[]).length>0 && (byIntake[r.id]||[]).every(a=>a.status==="completed") : advisorDrafts.has(r.id) || assignmentDrafts.has(r.id) || r.status==="closed" || ((byIntake[r.id]||[]).length>0 && (byIntake[r.id]||[]).every(a=>a.status==="completed")))
    : [];
  if(!visibleData.length && !(isManager && ["technicians","overview"].includes(activeIntakeScreen))){
    host.innerHTML='<div class="empty">Chưa có xe nào trong mục này.</div>';
    return;
  }

  if(isManager && activeIntakeScreen==="overview"){
    host.innerHTML=managerOverview(techRes.data||[],events,displayTechnicianName,{intakes:data,warehouseStatusByIntake,warehouseEventsByIntake,orderRowsByIntake:externalPartOrdersByIntake,attachmentsByIntake,eventsByIntake,partsActivityByIntake:managerPartsActivityByIntake,partsActivityUnavailable:managerPartsActivityUnavailable});
  }else if(isManager && activeIntakeScreen==="technicians"){
    const techRows=(techRes.data||[]).filter(t=>t.active).map(t=>{
      const assigned=(assignments.data||[]).filter(a=>a.technician_id===t.id);
      const running=assigned.find(a=>a.status==="in_progress");
      const paused=assigned.filter(a=>a.status==="paused");
      const waiting=assigned.filter(a=>a.status==="assigned");
      const state=running?"Bận":"Rảnh";
      const vehicleIds=[...new Set(assigned.filter(a=>a.status!=="completed").map(a=>a.vehicle_intake_id))];
      const latest=Object.values(eventsByIntake).flat().filter(e=>e.technician_id===t.id&&["started","resumed","paused","completed"].includes(e.event_type)).sort((a,b)=>Date.parse(b.created_at)-Date.parse(a.created_at))[0];
      const timer=latest&&["started","resumed"].includes(latest.event_type)&&running?Math.max(0,Math.floor((Date.now()-Date.parse(latest.created_at))/1000)):null;
      const vehicleLabels=vehicleIds.map(id=>{const row=data.find(v=>v.id===id);return row?.plate_number||"Xe chưa có biển số";});
      return '<article class="task-card"><div class="task-top"><div class="task-title">'+esc(displayTechnicianName(t.id,t.full_name))+'</div><span class="pill '+(running?"doing":paused.length?"paused":waiting.length?"assigned":"done")+'">'+state+'</span></div><div class="task-meta">'+(timer!==null?'<div class="task-meta">Thời gian lần làm hiện tại: <strong data-advisor-seconds="'+timer+'" data-advisor-increment="1">'+formatElapsedSeconds(timer)+'</strong></div>':"")+(vehicleLabels.length?esc(vehicleLabels.join(" · ")):"Chưa có xe được phân công")+'</div></article>';
    });
    host.innerHTML=techRows.join("")||'<div class="empty">Chưa có kỹ thuật viên đang hoạt động.</div>';
  }else{
  host.innerHTML=visibleData.map((r,i)=>{
    const currentAssignments=byIntake[r.id]||[];
    const techLine=currentAssignments.map(a=>{
      const name=displayTechnicianName(a.technician_id,a.profile?.full_name);
      return esc(name)+": "+esc(statusLabels[a.status]||a.status)+(a.status==="paused"&&a.pause_reason?" — "+esc(a.pause_reason):"");
    }).join(" · ")||"Chưa phân công";
    const vehicleEvents=eventsByIntake[r.id]||[];
    const renderVehicleEvent=ev=>{
      const actor=ev.actor?.full_name||"Hệ thống";
      const technician=ev.technician?.full_name;
      return '<div class="task-notes"><strong>'+esc(eventLabels[ev.event_type]||ev.event_type)+'</strong>'+
        (technician?' · '+esc(displayTechnicianName(ev.technician_id,technician)):"")+' · '+esc(actor)+' · '+esc(fmtDate(ev.created_at))+
        (ev.reason?' — '+esc(ev.reason):"")+'</div>';
    };
    const history=events.error
      ? '<div class="task-notes">Không tải được lịch sử thao tác. Vui lòng tải lại để kiểm tra đầy đủ.</div>'
      : vehicleEvents.slice(0,5).map(renderVehicleEvent).join("")+
        (vehicleEvents.length>5?'<details class="task-notes"><summary>Xem '+(vehicleEvents.length-5)+' thao tác trước đó</summary>'+
          vehicleEvents.slice(5).map(renderVehicleEvent).join("")+'</details>':"");
    const intakeLabel=r.status==="closed"?(r.admin_closed_at?"Đóng ngoại lệ bởi Admin":"Đã hoàn thành"):r.status==="assigned"?"Đã phân công":"Mới tiếp nhận";
    const urgencyBadge=r.is_urgent?'<span class="pill priority">XE GẤP</span>':"";
    const warehouseStatus=warehouseStatusByIntake[r.id]||{stock_status:"pending",missing_parts_note:"",quotation_status:"unknown"};
    const stockLabels={pending:"Chưa kiểm tra",full:"Xuất kho đủ",partial:"Chưa xuất kho xong"};
    const quotationLabels={unknown:"Chưa cập nhật",available:"Đủ chứng từ",missing:"Chưa có báo giá"};
    const warehouseStatusInfo=(isWarehouse||isManager||isAdvisor)?'<div class="task-meta"><span>Phụ tùng: <strong>'+esc(stockLabels[warehouseStatus.stock_status]||warehouseStatus.stock_status)+'</strong></span><span>Báo giá: <strong>'+esc(quotationLabels[warehouseStatus.quotation_status]||warehouseStatus.quotation_status)+'</strong></span></div>'+(warehouseStatus.updated_at?'<div class="task-meta"><span>Cập nhật trạng thái kho: '+esc(fmtDate(warehouseStatus.updated_at))+'</span></div>':"")+
      (warehouseStatus.missing_parts_note?'<div class="task-notes"><strong>Phụ tùng còn thiếu:</strong> '+esc(warehouseStatus.missing_parts_note)+'</div>':""):"";
    const warehouseEvents=(isWarehouse||isManager||isAdvisor)?(warehouseEventsByIntake[r.id]||[]):[];
    const renderWarehouseEvent=ev=>{
      const field=ev.field_name==="stock_status"?"Xuất phụ tùng":"Tình trạng báo giá";
      const value=ev.field_name==="stock_status"?(stockLabels[ev.new_value]||ev.new_value):(quotationLabels[ev.new_value]||ev.new_value);
      return '<div class="task-notes"><strong>'+esc(field)+': '+esc(value)+'</strong> · '+esc(ev.actor_name||"Thủ kho")+' · '+esc(fmtDate(ev.created_at))+
        (ev.note?' — '+esc(ev.note):"")+'</div>';
    };
    const warehouseHistory=warehouseEvents.slice(0,6).map(renderWarehouseEvent).join("")+
      (warehouseEvents.length>6?'<details class="task-notes"><summary>Xem '+(warehouseEvents.length-6)+' cập nhật kho trước đó</summary>'+
        warehouseEvents.slice(6).map(renderWarehouseEvent).join("")+'</details>':"");
    const warehouseControls=isWarehouse&&r.status!=="closed"
      ?'<div class="advisor-repair-fields warehouse-status-fields">'+
        '<label>Tình trạng xuất phụ tùng<select data-warehouse-stock="'+r.id+'" data-original-stock="'+esc(warehouseStatus.stock_status)+'"><option value="pending" '+(warehouseStatus.stock_status==="pending"?"selected":"")+' disabled>Chưa kiểm tra</option><option value="full" '+(warehouseStatus.stock_status==="full"?"selected":"")+'>Xuất kho đủ</option><option value="partial" '+(warehouseStatus.stock_status==="partial"?"selected":"")+'>Chưa xuất kho xong</option></select></label>'+
        '<label>Phụ tùng còn thiếu<textarea rows="2" maxlength="2000" data-warehouse-note="'+r.id+'" data-original-note="'+esc(warehouseStatus.missing_parts_note||"")+'" placeholder="Bắt buộc ghi rõ nếu chưa xuất kho xong">'+esc(warehouseStatus.missing_parts_note||"")+'</textarea></label>'+
        '<label>Tình trạng báo giá<select data-warehouse-quote="'+r.id+'" data-original-quote="'+esc(warehouseStatus.quotation_status)+'"><option value="unknown" '+(warehouseStatus.quotation_status==="unknown"?"selected":"")+' disabled>Chưa cập nhật</option><option value="available" '+(warehouseStatus.quotation_status==="available"?"selected":"")+'>Đủ chứng từ</option><option value="missing" '+(warehouseStatus.quotation_status==="missing"?"selected":"")+'>Chưa có báo giá</option></select></label>'+
        '<button class="btn btn-light" type="button" data-save-warehouse-status="'+r.id+'">Lưu trạng thái kho</button></div>'
      :"";

    const attachmentTypeLabels={plate:"Ảnh biển số",quotation:"Báo giá",repair_order:"Phiếu sửa chữa",inspection:"Phiếu kiểm tra"};
    const plateCorrectionHistory=(plateChangesByVehicle[r.id]||[]).map(change=>
      '<div class="task-meta small">Lịch sử biển số: '+esc(change.old_plate_number||"Chưa có biển số")+' → '+esc(change.new_plate_number)+' · '+esc(change.changed_by_name||"Nhân viên")+' · '+esc(fmtDate(change.changed_at))+'</div>'
    ).join("");
    const vehicleAttachments=(attachmentsByIntake[r.id]||[]).map(file=>
      '<div class="task-meta attachment-row"><span>'+esc(attachmentTypeLabels[file.document_type]||file.document_type)+' · '+esc(file.file_name)+' · '+esc(fmtDate(file.created_at))+' · Người tải: '+esc(file.uploaderName)+'</span>'+
      (file.signedUrl?'<a href="'+esc(file.signedUrl)+'" target="_blank" rel="noopener">Xem ảnh</a>':'<small>Ảnh không khả dụng</small>')+'</div>'
    ).join("");
    const attachmentControls=isAdvisor&&r.status!=="closed"
      ?'<details class="advisor-repair-fields attachment-upload-fields"><summary>▸ Cập nhật báo giá</summary>'+
        '<label>Loại ảnh cần bổ sung<select data-attachment-type="'+r.id+'"><option value="plate">Ảnh biển số</option><option value="quotation" selected>Báo giá</option><option value="repair_order">Phiếu sửa chữa</option><option value="inspection">Phiếu kiểm tra</option></select></label>'+
        '<div class="attachment-source-row">'+
        '<label>Chụp ảnh trực tiếp<input type="file" accept="image/*" capture="environment" data-attachment-camera="'+r.id+'"></label>'+
        '<label>Chèn ảnh từ thiết bị<input type="file" accept="image/jpeg,image/png,image/webp" multiple data-attachment-files="'+r.id+'"></label></div>'+
        '<small class="muted">Mỗi ảnh tối đa 8 MB; JPG, PNG hoặc WebP. Trên điện thoại có thể mở camera; trên máy tính tùy trình duyệt.</small>'+
        '<input type="checkbox" hidden data-advisor-urgent="'+r.id+'" '+(r.is_urgent?'checked':"")+'>'+
        '<label>Cập nhập thời gian giao xe<input type="datetime-local" data-advisor-delivery="'+r.id+'" value="'+esc(toLocalDateTimeInput(r.expected_delivery_at))+'"></label>'+
        '<label>Cập nhập phụ tùng<textarea rows="2" maxlength="2000" data-advisor-parts="'+r.id+'" placeholder="Mỗi dòng một loại phụ tùng...">'+esc(r.external_parts||"")+'</textarea></label>'+
        '<button class="btn btn-light" type="button" data-save-advisor-details="'+r.id+'" data-advisor-updated-at="'+esc(r.updated_at||"")+'">Lưu thông tin xe</button>'+
        '<button class="btn btn-light" type="button" data-upload-attachments="'+r.id+'" data-intake-plate="'+esc(r.plate_number||"")+'" data-intake-version="'+esc(r.updated_at)+'">Lưu ảnh hồ sơ xe</button></details>'
      :"";

    const deliveryInfo=r.expected_delivery_at
      ?'<div class="task-meta delivery-time"><span>⏱ Dự kiến giao xe: <strong>'+esc(fmtDate(r.expected_delivery_at))+'</strong></span></div>'
      :"";
    const partsInfo=r.external_parts
      ?'<div class="task-notes"><strong>Phụ tùng mua ngoài:</strong></div>'+
        r.external_parts.split(/\r?\n/).map(part=>{
          part=part.trim();if(!part)return "";
          const purchased=(r.external_parts_purchased||[]).includes(part);
          const order=(r.external_part_order_records||[]).find(item=>item.part_name===part);
          const advisorConfirmed=Boolean(order?.advisor_ordered_at);
          const status=purchased?'<span class="pill done">Đã mua hàng</span>':r.external_part_order_status_unavailable?'<span class="pill paused">Chưa tải được trạng thái đặt hàng</span>':order?(advisorConfirmed?'<span class="pill done">CVDV đã đặt hàng</span>':'<span class="pill paused">Chờ CVDV đặt hàng</span>'):'<span class="pill paused">Chờ mua</span>';
          const orderInfo=order
            ? '<div class="task-meta small">Giá: '+Number(order.order_price).toLocaleString("vi-VN")+' đ · Thời gian: '+esc(fmtDate(order.ordered_at))+' · Người gửi: '+esc(order.ordered_by_name||"Không rõ")+'</div>'+(!purchased&&!advisorConfirmed&&isAdvisor?'<button class="btn btn-primary" type="button" data-advisor-confirm-part-order="'+esc(r.id)+'" data-part-name="'+esc(part)+'">Đặt hàng</button>':"")
            : "";
          return '<div class="task-meta external-part-row"><span>'+esc(part)+'</span>'+status+'</div>'+orderInfo;
        }).join("")
      :"";
    const options=(techRes.data||[]).map(t=>{
      const selected=currentAssignments.some(a=>a.technician_id===t.id);
      const disabled=!t.active&&!selected;
      return '<option value="'+esc(t.id)+'"'+(selected?' selected':"")+(disabled?' disabled':"")+'>'+
        esc(displayTechnicianName(t.id,t.full_name))+(t.active?"":" · Đã khóa")+'</option>';
    }).join("");
    const assignmentControls=isManager
      ? '<div class="task-actions"><select multiple data-tech-choice="'+r.id+'" aria-label="Chọn kỹ thuật viên" size="3" '+(r.status==="closed"?"disabled":"")+'>'+options+'</select><button class="btn btn-light" type="button" data-assign-intake="'+r.id+'" '+(r.status==="closed"?"disabled":"")+'>Lưu phân công</button>'+
        (isAdmin&&r.status!=="closed"?'<button class="btn btn-light" type="button" data-admin-close="'+r.id+'">Đóng ngoại lệ</button>':"")+'</div>'
      : "";
    const cardHead='<article class="task-card"><div class="task-top"><div class="task-title">'+esc(r.plate_number||"Chưa có biển số")+'</div><div class="task-actions">'+urgencyBadge+'<span class="pill '+esc(r.status)+'">'+esc(intakeLabel)+'</span></div></div>'+
      '<div class="task-meta"><span>Vị trí '+r.station_no+'</span><span>'+esc(fmtDate(r.received_at))+'</span><span>'+esc(r.document_type==="quotation"?"Báo giá":"Phiếu kiểm tra")+'</span></div>'+
      '<div class="task-meta"><span>'+esc(r.customer_name||"")+'</span><span>'+esc(r.vehicle_model||"")+'</span></div>'+
      deliveryInfo+partsInfo+warehouseStatusInfo+warehouseHistory+warehouseControls+plateCorrectionHistory+vehicleAttachments+attachmentControls+
      (signed[i]?'<a href="'+esc(signed[i])+'" target="_blank" rel="noopener">Xem ảnh hồ sơ</a>':'<small>Ảnh tạm thời không khả dụng.</small>')+
      '<div class="task-meta">Tiến độ kỹ thuật viên: '+techLine+'</div>'+
      (isAdmin&&r.admin_close_reason?'<div class="task-notes"><strong>Lý do Admin đóng:</strong> '+esc(r.admin_close_reason)+'</div>':"")+
      history+assignmentControls;
    // All vehicle information and role-specific controls are already composed in cardHead.
    // Keep the legacy body slot defined so rendering cannot fail with ReferenceError.
    const cardBody="";
    if(isAdvisor){
      const labels={assigned:"Đã phân công",in_progress:"Đang làm",paused:"Tạm dừng",completed:"Hoàn thành"};
      const progress=currentAssignments.map(t=>{
        let seconds=0, since=null;
        const list=vehicleEvents.filter(e=>e.technician_id===t.technician_id).slice().reverse();
        for(const e of list){
          const at=Date.parse(e.created_at);if(!Number.isFinite(at))continue;
          if(e.event_type==="started"||e.event_type==="resumed"){if(since===null)since=at;}
          else if(["paused","completed","admin_closed","unassigned"].includes(e.event_type)&&since!==null){seconds+=Math.max(0,(at-since)/1000);since=null;}
        }
        if(since!==null)seconds+=Math.max(0,(Date.now()-since)/1000);
        return esc(displayTechnicianName(t.technician_id,t.profile?.full_name))+" · "+esc(labels[t.status]||t.status)+(events.error?"": " · "+formatElapsedSeconds(Math.floor(seconds)));
      }).join(" | ")||"Chưa phân công";
      if(activeIntakeScreen==="completed"){
        return '<details class="task-card advisor-vehicle-detail" data-vehicle-detail="'+esc(r.id)+'"><summary class="task-title">'+esc(r.plate_number||"Chưa có biển số")+'</summary>'+cardHead+'<div class="task-meta">KTV: '+progress+'</div>'+cardBody+'</details>';
      }
      return cardHead+'<div class="task-meta">KTV: '+progress+'</div>'+
        '<details class="advisor-vehicle-detail" data-vehicle-detail="'+esc(r.id)+'"><summary>Chi tiết / cập nhật xe</summary>'+cardBody+'</details></article>';
    }
    return cardHead+cardBody+'</article>';
  }).join("");
  }

  if(isAdvisor&&(warehouseDetailsUnavailable||attachmentDetailsUnavailable)){
    host.insertAdjacentHTML("afterbegin",'<div class="empty">Một phần thông tin kho hoặc ảnh chưa tải được. Vui lòng làm mới để xem đầy đủ.</div>');
  }
  host.querySelectorAll("[data-vehicle-detail]").forEach(el=>{if(openVehicleDetails.has(el.dataset.vehicleDetail))el.open=true;});
  if(isWarehouse){
    document.querySelectorAll("[data-warehouse-tab]").forEach(button=>button.classList.toggle("active",button.dataset.warehouseTab===activeWarehouseTab));
    document.querySelectorAll("[data-warehouse-tab]").forEach(button=>button.onclick=()=>{activeWarehouseTab=button.dataset.warehouseTab;loadIntakes();});
  }
  assignmentDrafts.forEach((draft,id)=>{
    const select=host.querySelector('[data-tech-choice="'+id+'"]');
    const button=host.querySelector('[data-assign-intake="'+id+'"]');
    if(!select||!button)return;
    const current=[...select.options].filter(o=>o.defaultSelected).map(o=>o.value).sort();
    const available=new Set([...select.options].map(o=>o.value));
    // Restore available choices even when a concurrent update blocks saving.
    [...select.options].forEach(o=>o.selected=draft.selected.includes(o.value));
    if(JSON.stringify(current)!==JSON.stringify(draft.original)||draft.selected.some(v=>!available.has(v))){
      button.disabled=true;
      select._assignmentDraftOriginal=draft.original;
      const warning=document.createElement("p");
      warning.className="task-notes";
      warning.textContent=draft.selected.some(v=>!available.has(v))?"Một số kỹ thuật viên trong bản nháp không còn khả dụng. Không thể lưu; hãy bỏ bản nháp và tải lại.":"Phân công đã thay đổi trên hệ thống. Lựa chọn bản nháp được giữ để đối chiếu; không thể lưu cho đến khi bỏ bản nháp và tải lại.";
      button.parentElement.appendChild(warning);
      const discard=document.createElement("button");
      discard.type="button";
      discard.className="secondary";
      discard.textContent="Bỏ bản nháp phân công và tải lại";
      discard.addEventListener("click",()=>{
        if(!confirm("Bỏ lựa chọn kỹ thuật viên đang nhập trên xe này và tải phân công mới?"))return;
        loadIntakes(null,null,id);
      });
      button.parentElement.appendChild(discard);
      return;
    }
    [...select.options].forEach(o=>o.selected=draft.selected.includes(o.value));
  });
  advisorDrafts.forEach((draft,id)=>{
    const urgent=host.querySelector('[data-advisor-urgent="'+id+'"]');
    const delivery=host.querySelector('[data-advisor-delivery="'+id+'"]');
    const parts=host.querySelector('[data-advisor-parts="'+id+'"]');
    if(urgent&&delivery&&parts){
      const button=host.querySelector('[data-save-advisor-details="'+id+'"]');
      const changed=urgent.defaultChecked!==draft.original.urgent||delivery.defaultValue!==draft.original.delivery||parts.defaultValue!==draft.original.parts||(button?.dataset.advisorUpdatedAt||"")!==draft.original.updatedAt;
      urgent.checked=draft.urgent;delivery.value=draft.delivery;parts.value=draft.parts;
      if(changed){
        const button=host.querySelector('[data-save-advisor-details="'+id+'"]');
        if(button){
          button.disabled=true;
          button._advisorDraftOriginal=draft.original;
          const warning=document.createElement("p");
          warning.className="task-notes";
          warning.textContent="Thông tin xe đã được cập nhật ở nơi khác. Nội dung đang nhập được giữ; vui lòng tải lại và đối chiếu trước khi lưu.";
          button.parentElement.appendChild(warning);
          const discard=document.createElement("button");
          discard.type="button";
          discard.className="secondary";
          discard.textContent="Bỏ bản nháp và tải thông tin mới";
          discard.addEventListener("click",()=>{
            if(!confirm("Bỏ nội dung CVDV đang nhập trên xe này và tải thông tin mới?"))return;
            loadIntakes(id);
          });
          button.parentElement.appendChild(discard);
        }
      }
    }
  });

  warehouseDrafts.forEach((draft,id)=>{
    const button=host.querySelector('[data-save-warehouse-status="'+id+'"]');
    const stock=host.querySelector('[data-warehouse-stock="'+id+'"]');
    const note=host.querySelector('[data-warehouse-note="'+id+'"]');
    const quote=host.querySelector('[data-warehouse-quote="'+id+'"]');
    if(!button||!stock||!note||!quote)return;
    const changed=stock.dataset.originalStock!==draft.original.stock||
      (note.dataset.originalNote||"")!==draft.original.note||quote.dataset.originalQuote!==draft.original.quote;
    stock.value=draft.stock;note.value=draft.note;quote.value=draft.quote;
    if(changed){
      button.disabled=true;
      button._warehouseDraftOriginal=draft.original;
      const warning=document.createElement("p");
      warning.className="task-notes";
      warning.textContent="Trạng thái kho đã thay đổi ở nơi khác. Nội dung đang nhập được giữ; hãy đối chiếu và tải lại trước khi lưu.";
      button.parentElement.appendChild(warning);
      const discard=document.createElement("button");
      discard.type="button";
      discard.className="secondary";
      discard.textContent="Bỏ bản nháp và tải trạng thái mới";
      discard.addEventListener("click",()=>{
        if(!confirm("Bỏ nội dung kho đang nhập trên xe này và tải trạng thái mới?"))return;
        loadIntakes(null,id);
      });
      button.parentElement.appendChild(discard);
    }
  });

  host.querySelectorAll("[data-upload-attachments]").forEach(btn=>btn.addEventListener("click",async()=>{
    const intakeId=btn.dataset.uploadAttachments;
    if(attachmentUploadsInProgress.size){toast("Đang tải ảnh hồ sơ khác. Vui lòng đợi hoàn tất.");return;}
    const typeInput=host.querySelector('[data-attachment-type="'+intakeId+'"]');
    const fileInput=host.querySelector('[data-attachment-files="'+intakeId+'"]');
    const cameraInput=host.querySelector('[data-attachment-camera="'+intakeId+'"]');
    const files=[...(fileInput?.files||[]),...(cameraInput?.files||[])];
    const documentType=typeInput?.value;
    if(!files.length){toast("Vui lòng chọn ít nhất một ảnh.");return}
    if(!["plate","quotation","repair_order","inspection"].includes(documentType)){toast("Loại ảnh không hợp lệ.");return}
    if(files.length>10){toast("Mỗi lần chỉ được tải tối đa 10 ảnh.");return}
    const invalid=files.find(file=>validateIntakeImage(file));
    if(invalid){toast(validateIntakeImage(invalid));return}
    attachmentUploadsInProgress.add(intakeId);
    // Invalidate any refresh already in flight before the upload started.
    ++intakeLoadSequence;
    btn.disabled=true;
    if(fileInput)fileInput.disabled=true;
    if(cameraInput)cameraInput.disabled=true;
    if(typeInput)typeInput.disabled=true;
    const uploadedUnrecorded=[];
    let saved=0;
    try{
      for(const file of files){
        const extension=file.type==="image/png"?"png":file.type==="image/webp"?"webp":"jpg";
        const path=currentUser.id+"/"+intakeId+"/"+crypto.randomUUID()+"."+extension;
        const {error:uploadError}=await supabaseClient.storage.from("vehicle-intakes").upload(path,file,{contentType:file.type,upsert:false});
        if(uploadError)throw uploadError;
        uploadedUnrecorded.push(path);
        const {error:insertError}=await supabaseClient.from("vehicle_intake_attachments").insert({
          vehicle_intake_id:intakeId,
          document_type:documentType,
          storage_path:path,
          file_name:(file.name||("anh-ho-so."+extension)).slice(0,255),
          mime_type:file.type,
          file_size_bytes:file.size,
          uploaded_by:currentUser.id
        });
        if(insertError)throw insertError;
        uploadedUnrecorded.pop();
        saved++;
      }
      if(documentType==="quotation"&&window.Tesseract){
        try{
          // Check every quotation image, not just the last page. Never infer a
          // model when different pages disagree about the vehicle.
          const readings=[];
          for(const file of files){
            const {data:ocr}=await window.Tesseract.recognize(file,"eng");
            const raw=(ocr.text||"").toUpperCase();
            const plate=extractOcrPlate(raw);
            const model=raw.match(/(?:MODEL|DONG XE|DÒNG XE|LOAI XE|LOẠI XE)\s*[:\-]\s*([^\n\r]{2,80})/)?.[1]?.trim()||"";
            readings.push({plate,model});
          }
          const plates=[...new Set(readings.map(x=>x.plate).filter(Boolean))];
          const models=[...new Set(readings.map(x=>x.model).filter(Boolean))];
          if(plates.length>1||models.length>1){
            alert("Các ảnh báo giá có thông tin xe khác nhau. Ảnh đã lưu; vui lòng kiểm tra từng ảnh. Không cập nhật dòng xe.");
          }
          const plateMatch=plates.length>1||models.length>1?"":plates[0]||"";
          const modelMatch=plates.length>1||models.length>1?null:models[0]?["",models[0]]:null;
          if(plateMatch||modelMatch){
            const suggestedPlate=plateMatch;
            const suggestedModel=modelMatch?modelMatch[1].trim():"";
            toast("Đã đọc báo giá. Gợi ý: "+[suggestedPlate,suggestedModel].filter(Boolean).join(" · ")+"; vui lòng đối chiếu hồ sơ.");
            const normalizePlate=value=>String(value||"").toUpperCase().replace(/[^A-Z0-9]/g,"");
            const recordedPlate=normalizePlate(btn.dataset.intakePlate);
            const readPlate=normalizePlate(suggestedPlate);
            let correctionVersion=btn.dataset.intakeVersion;
            if(readPlate&&readPlate!==recordedPlate){
              const plateDifferenceMessage=recordedPlate
                ?"Biển số trên báo giá là "+suggestedPlate+", khác biển số hồ sơ "+btn.dataset.intakePlate+"."
                :"Hồ sơ xe hiện chưa có biển số. Báo giá đọc được biển số "+suggestedPlate+".";
              const approved=confirm(plateDifferenceMessage+"\n\nBạn đã kiểm tra đúng xe và muốn cập nhật biển số hồ sơ không?");
              if(approved){
                const {error:plateError}=await supabaseClient.rpc("confirm_vehicle_intake_plate",{
                  p_vehicle_intake_id:intakeId,
                  p_expected_updated_at:correctionVersion,
                  p_plate_number:suggestedPlate
                });
                if(plateError){
                  toast("Chưa cập nhật biển số: "+plateError.message);
                }else{
                  toast("Đã cập nhật biển số sau khi CVDV xác nhận; lịch sử thay đổi đã được lưu.");
                  const {data:latestVersion,error:versionError}=await supabaseClient
                    .from("vehicle_intakes").select("updated_at").eq("id",intakeId).maybeSingle();
                  if(!versionError&&latestVersion?.updated_at)correctionVersion=latestVersion.updated_at;
                  else correctionVersion=null;
                }
              }
            }
            if(suggestedModel){
              const model=prompt("Đối chiếu dòng xe trên báo giá. Chỉ lưu khi đúng hồ sơ này:",suggestedModel);
              if(model!==null&&model.trim()){
                if(model.trim().length>120)toast("Dòng xe quá dài; chưa cập nhật.");
                else if(!correctionVersion)toast("Không xác minh được phiên bản hồ sơ mới; vui lòng tải lại trước khi cập nhật dòng xe.");
                else {
                  const {error:modelError}=await supabaseClient.rpc("confirm_vehicle_intake_model",{
                    p_vehicle_intake_id:intakeId,p_expected_updated_at:correctionVersion,p_model:model.trim()
                  });
                  if(modelError)toast("Chưa cập nhật dòng xe: "+modelError.message);
                  else toast("Đã cập nhật dòng xe sau khi xác nhận.");
                }
              }
            }
          }
        }catch(error){console.warn("Quotation OCR unavailable",error);toast("Đã lưu ảnh; không đọc được báo giá. Vui lòng kiểm tra thủ công.");}
      }
      if(fileInput)fileInput.value="";
      if(cameraInput)cameraInput.value="";
      toast("Đã lưu "+saved+" ảnh vào hồ sơ xe.");
      await loadIntakes(null,null,null,true);
    }catch(error){
      console.error("Vehicle attachment upload failed",error);
      if(uploadedUnrecorded.length){
        const {error:cleanupError}=await supabaseClient.storage.from("vehicle-intakes").remove(uploadedUnrecorded);
        if(cleanupError)console.error("Could not clean unrecorded vehicle attachment objects",cleanupError);
      }
      if(saved){
        // The saved files must not be uploaded again on retry. Reloading
        // replaces the file inputs, so explicitly clear them and explain
        // which files still need to be selected.
        if(fileInput)fileInput.value="";
        if(cameraInput)cameraInput.value="";
        const remaining=files.slice(saved).map(file=>file.name||"ảnh chưa đặt tên");
        alert("Đã lưu "+saved+" ảnh. Các ảnh chưa lưu:\n"+remaining.join("\n")+"\n\nVui lòng chọn lại chỉ các ảnh chưa lưu để tránh trùng hồ sơ.");
        await loadIntakes(null,null,null,true);
      }else{
        toast(error?.message||"Không tải được ảnh. Vui lòng thử lại.");
      }
    }finally{
      attachmentUploadsInProgress.delete(intakeId);
      btn.disabled=false;
      if(fileInput)fileInput.disabled=false;
      if(cameraInput)cameraInput.disabled=false;
      if(typeInput)typeInput.disabled=false;
    }
  }));

  host.querySelectorAll("[data-assign-intake]").forEach(btn=>btn.addEventListener("click",async()=>{
    const id=btn.dataset.assignIntake;
    const picker=host.querySelector('[data-tech-choice="'+id+'"]');
    if(!picker){toast("Không tìm thấy danh sách kỹ thuật viên. Vui lòng tải lại.");return;}
    btn.disabled=true;
    picker.disabled=true;
    try{
      const selected=[...(picker?.selectedOptions||[])].map(o=>o.value);
      const current=(byIntake[id]||[]);
      const newlyAssignedIds=selected.filter(technicianId=>!current.some(a=>a.technician_id===technicianId));
      const removed=current.filter(a=>!selected.includes(a.technician_id));
      let confirmedActiveDispatch=false;
      if(selected.length){
        const {data:activeRows,error:activeError}=await supabaseClient.from("vehicle_intake_technicians")
          .select("vehicle_intake_id,technician_id,profile:profiles!vehicle_intake_technicians_technician_id_fkey(full_name)")
          .in("technician_id",selected)
          .neq("vehicle_intake_id",id)
          .eq("status","in_progress")
          .is("unassigned_at",null);
        if(activeError)throw activeError;
        if(activeRows?.length){
          const oldVehicleIds=[...new Set(activeRows.map(row=>row.vehicle_intake_id))];
          const {data:oldVehicles,error:vehicleError}=await supabaseClient.from("vehicle_intakes")
            .select("id,plate_number").in("id",oldVehicleIds);
          if(vehicleError)throw vehicleError;
          const plateById=Object.fromEntries((oldVehicles||[]).map(vehicle=>[vehicle.id,vehicle.plate_number||"xe chưa có biển số"]));
          const dispatchLines=activeRows.map(row=>displayTechnicianName(row.technician_id,row.profile?.full_name)+" đang làm xe "+(plateById[row.vehicle_intake_id]||"khác"));
          const warning="KTV đang trong tình trạng làm việc:\n"+dispatchLines.join("\n")+
            "\n\nNếu tiếp tục, hệ thống sẽ tự tạm dừng xe hiện tại, chốt thời gian làm đến thời điểm điều động và ghi lý do “Quản lý điều động”. KTV sẽ nhận xe mới ở trạng thái chờ bắt đầu. Bạn có muốn tiếp tục không?";
          if(!window.confirm(warning))return;
          confirmedActiveDispatch=true;
        }
      }
      if(removed.length){
        const names=removed.map(a=>displayTechnicianName(a.technician_id,a.profile?.full_name)).join(", ");
        const warning=selected.length
          ? "Các kỹ thuật viên bị gỡ sẽ không thể tiếp tục cập nhật hồ sơ này. Nếu phân công lại sau đó, tiến độ hiện tại của họ sẽ được đặt lại; lịch sử sự kiện vẫn được giữ."
          : "Bạn đang gỡ toàn bộ kỹ thuật viên khỏi hồ sơ. Hồ sơ sẽ không tự hoàn thành và không đủ điều kiện dọn dữ liệu cho đến khi có phân công hoàn tất.";
        if(!window.confirm("Xác nhận gỡ "+removed.length+" kỹ thuật viên: "+names+"?\n\n"+warning))return;
      }
      const {error}=await supabaseClient.rpc("admin_dispatch_vehicle_intake_technicians",{
        p_vehicle_intake_id:id,
        p_technician_ids:selected,
        p_confirm_active_dispatch:confirmedActiveDispatch
      });
      if(error)throw error;
      let notificationNote="";
      if(newlyAssignedIds.length){
        try{
          const {data:pushData,error:pushError}=await supabaseClient.functions.invoke("push-notifications",{
            body:{action:"vehicle-assigned",vehicle_intake_id:id,recipient_ids:newlyAssignedIds}
          });
          if(pushError||pushData?.error){
            console.warn("Vehicle technicians were assigned, but push notification failed",pushError||pushData.error);
            notificationNote=" Chưa gửi được thông báo nền; vui lòng kiểm tra thiết bị của kỹ thuật viên.";
          }else if(Number(pushData?.failed)>0){
            console.warn("Vehicle notification delivery had failures",pushData);
            notificationNote=" Đã cập nhật phân công nhưng có "+pushData.failed+" thông báo gửi thất bại; cần kiểm tra thiết bị.";
          }else if(pushData?.sent===0){
            notificationNote=" Chưa có thiết bị nào bật thông báo nền.";
          }
        }catch(pushError){
          console.warn("Vehicle technicians were assigned, but push notification request failed",pushError);
          notificationNote=" Chưa gửi được thông báo nền do lỗi kết nối.";
        }
      }
      toast(notificationNote?"Đã cập nhật phân công."+notificationNote:"Đã cập nhật kỹ thuật viên.");
      if(picker)[...picker.options].forEach(o=>o.defaultSelected=o.selected);
      await loadIntakes();
    }catch(error){
      console.error("Vehicle technician assignment failed",error);
      toast(error?.message||"Không thể lưu phân công do lỗi kết nối. Vui lòng tải lại và kiểm tra trước khi thử lại.");
    }finally{
      picker.disabled=false;
      btn.disabled=false;
    }
  }));

  host.querySelectorAll("[data-advisor-confirm-part-order]").forEach(btn=>btn.addEventListener("click",async()=>{
    if(btn.disabled)return;
    btn.disabled=true;
    try{
      const {error}=await supabaseClient.rpc("confirm_external_part_order_by_advisor",{
        p_vehicle_intake_id:btn.dataset.advisorConfirmPartOrder,
        p_part_name:btn.dataset.partName
      });
      if(error)throw error;
      toast("Đã xác nhận đặt hàng. Nhân viên phụ tùng sẽ nhận được cập nhật.");
      await loadIntakes();
    }catch(error){
      console.error("Advisor external part order confirmation failed",error);
      toast(error?.message||"Không xác nhận được yêu cầu đặt hàng.");
      btn.disabled=false;
    }
  }));

  host.querySelectorAll("[data-admin-close]").forEach(btn=>btn.addEventListener("click",async()=>{
    const reason=window.prompt("Nhập lý do Admin đóng hồ sơ:");
    if(!reason?.trim()){toast("Cần ghi lý do để đóng hồ sơ.");return}
    btn.disabled=true;
    try{
      const {error}=await supabaseClient.rpc("admin_close_vehicle_intake",{
        p_vehicle_intake_id:btn.dataset.adminClose,
        p_reason:reason.trim()
      });
      if(error)throw error;
      toast("Đã đóng hồ sơ ngoại lệ và lưu lý do.");
      await loadIntakes();
    }catch(error){
      console.error("Admin vehicle intake close failed",error);
      toast(error?.message||"Không thể đóng hồ sơ do lỗi kết nối. Vui lòng tải lại và kiểm tra trạng thái.");
    }finally{
      btn.disabled=false;
    }
  }));

  host.querySelectorAll("[data-save-warehouse-status]").forEach(btn=>btn.addEventListener("click",async()=>{
    const id=btn.dataset.saveWarehouseStatus;
    const stock=host.querySelector('[data-warehouse-stock="'+id+'"]');
    const note=host.querySelector('[data-warehouse-note="'+id+'"]');
    const quote=host.querySelector('[data-warehouse-quote="'+id+'"]');
    if(!stock||!note||!quote){toast("Không tìm thấy thông tin trạng thái kho. Vui lòng tải lại.");return}
    const noteValue=note.value.trim();
    const stockChanged=stock.value!==stock.dataset.originalStock;
    const noteChanged=noteValue!==(note.dataset.originalNote||"");
    const quoteChanged=quote.value!==quote.dataset.originalQuote;
    const nextStock=stockChanged?stock.value:(stock.value==="partial"&&noteChanged?"partial":null);
    const nextQuote=quoteChanged?quote.value:null;
    if(nextStock==="partial"&&!noteValue){toast("Chưa xuất kho xong: bắt buộc ghi rõ các mục chưa xuất.");note.focus();return}
    if(!nextStock&&!nextQuote){toast(noteChanged?"Ghi chú chỉ được lưu khi trạng thái là Chưa xuất kho xong.":"Chưa có thay đổi để lưu.");return}
    [stock,note,quote,btn].forEach(el=>el.disabled=true);
    btn.textContent="Đang lưu...";
    try{
      const {error}=await supabaseClient.rpc("set_vehicle_intake_warehouse_status_checked",{
        p_vehicle_intake_id:id,
        p_stock_status:nextStock,
        p_missing_parts_note:nextStock==="partial"?noteValue:null,
        p_quotation_status:nextQuote,
        p_expected_stock:stock.dataset.originalStock,
        p_expected_note:note.dataset.originalNote||null,
        p_expected_quotation:quote.dataset.originalQuote
      });
      if(error)throw error;
      toast("Đã lưu trạng thái kho và lịch sử cập nhật.");
      await loadIntakes(null,id);
    }catch(error){
      console.error("Warehouse status update failed",error);
      toast(error?.message||"Không lưu được trạng thái kho. Vui lòng tải lại và kiểm tra.");
    }finally{
      [stock,note,quote].forEach(el=>el.disabled=false);
      btn.disabled=false;btn.textContent="Lưu trạng thái kho";
    }
  }));

  host.querySelectorAll("[data-save-advisor-details]").forEach(btn=>btn.addEventListener("click",async()=>{
    const id=btn.dataset.saveAdvisorDetails;
    const urgent=host.querySelector('[data-advisor-urgent="'+id+'"]')?.checked||false;
    const deliveryValue=host.querySelector('[data-advisor-delivery="'+id+'"]')?.value||"";
    const parts=host.querySelector('[data-advisor-parts="'+id+'"]')?.value||"";
    // Purchase status is keyed by part name; duplicate names cannot be tracked independently.
    const partNames=parts.split(/\r?\n/).map(name=>name.trim().replace(/\s+/g," ").toLocaleLowerCase("vi-VN")).filter(Boolean);
    if(new Set(partNames).size!==partNames.length){
      toast("Có tên phụ tùng trùng nhau. Vui lòng gộp số lượng vào cùng một dòng trước khi lưu.");
      host.querySelector('[data-advisor-parts="'+id+'"]')?.focus();
      return;
    }
    const intakeRow=data.find(row=>row.id===id);
    const retainedParts=new Set(parts.split(/\r?\n/).map(part=>part.trim()).filter(Boolean));
    const removedPurchased=(intakeRow?.external_parts_purchased||[]).filter(part=>!retainedParts.has(part));
    if(removedPurchased.length&&!confirm("Danh sách mới sẽ bỏ trạng thái đã mua của: "+removedPurchased.join(", ")+". Bạn có muốn tiếp tục lưu không?"))return;
    let deliveryAt=null;
    if(deliveryValue){
      const parsed=new Date(deliveryValue);
      if(!Number.isFinite(parsed.getTime())){toast("Thời gian giao xe không hợp lệ.");return}
      deliveryAt=parsed.toISOString();
    }
    const fields=["urgent","delivery","parts"].map(key=>host.querySelector('[data-advisor-'+key+'="'+id+'"]')).filter(Boolean);
    fields.forEach(field=>field.disabled=true);
    btn.disabled=true;btn.textContent="Đang lưu...";
    try{
      const {error}=await supabaseClient.rpc("update_vehicle_intake_advisor_details",{
        p_vehicle_intake_id:id,
        p_expected_updated_at:btn.dataset.advisorUpdatedAt||null,
        p_is_urgent:urgent,
        p_expected_delivery_at:deliveryAt,
        p_external_parts:parts
      });
      if(error)throw error;
      toast("Đã cập nhật thông tin xe.");
      await loadIntakes(id);
    }catch(error){
      console.error("Advisor vehicle details update failed",error);
      const message=String(error?.message||"");
      if(message.includes("Dữ liệu xe đã thay đổi")||message.includes("Thiếu phiên bản dữ liệu")){
        toast("Thông tin xe đã thay đổi ở nơi khác. Nội dung bạn đang nhập vẫn được giữ; vui lòng đối chiếu với dữ liệu mới trước khi lưu lại.");
      }else if(message.includes("Chỉ cố vấn dịch vụ đang hoạt động")){
        toast("Tài khoản không còn quyền cập nhật hồ sơ này. Vui lòng tải lại màn hình hoặc liên hệ quản lý.");
      }else{
        toast("Không lưu được thông tin xe do lỗi kết nối hoặc quyền truy cập. Nội dung đang nhập vẫn được giữ; vui lòng thử lại.");
      }
    }finally{
      fields.forEach(field=>field.disabled=false);
      btn.disabled=false;btn.textContent="Lưu thông tin xe";
    }
  }));
  }catch(error){
    if(loadSequence!==intakeLoadSequence||currentUser?.id!==userId)return;
    console.error("Vehicle intake history load failed",error);
    if(host.querySelector("[data-save-advisor-details]"))toast("Mất kết nối khi làm mới. Nội dung đang nhập vẫn được giữ.");
    else host.innerHTML='<div class="empty">Không tải được lịch sử tiếp nhận do lỗi kết nối. Vui lòng thử tải lại.</div>';
  }
}

function hasPendingIntakeImages(host){
  return [...(host?.querySelectorAll("[data-attachment-files], [data-attachment-camera]")||[])]
    .some(input=>input.files?.length>0);
}
function setIntakeScreen(screen){
  const manager=profile?.role==="admin"||profile?.work_role==="manager";
  const advisor=profile?.work_role==="intake";
  const allowed=manager?["queue","waiting","doing","completed","technicians","overview"]:advisor?["queue","doing","completed","technicians","vehicles","photos"]:[];
  if(!allowed.includes(screen))return;
  if(screen!==activeIntakeScreen){
    const host=$("intakeHistory");
    if(attachmentUploadsInProgress.size){toast("Đang tải ảnh. Vui lòng đợi hoàn tất trước khi chuyển màn hình.");return;}
    if(hasPendingIntakeImages(host)){
      if(!confirm("Bạn có ảnh chưa tải lên. Chuyển màn hình sẽ bỏ các ảnh đã chọn. Bạn có muốn tiếp tục?"))return;
    }
  }
  // The technician overview replaces the vehicle cards entirely. Do not
  // silently discard unsaved advisor or assignment edits when entering it.
  if(screen!==activeIntakeScreen&&activeIntakeScreen!=="technicians"){
    const host=$("intakeHistory");
    const dirtyAdvisor=[...(host?.querySelectorAll("[data-save-advisor-details]")||[])].some(button=>{
      const id=button.dataset.saveAdvisorDetails;
      const urgent=host.querySelector('[data-advisor-urgent="'+id+'"]');
      const delivery=host.querySelector('[data-advisor-delivery="'+id+'"]');
      const parts=host.querySelector('[data-advisor-parts="'+id+'"]');
      return urgent&&delivery&&parts&&(urgent.checked!==urgent.defaultChecked||delivery.value!==delivery.defaultValue||parts.value!==parts.defaultValue);
    });
    const dirtyAssignment=[...(host?.querySelectorAll("[data-tech-choice]")||[])].some(select=>{
      const selected=[...select.options].filter(o=>o.selected).map(o=>o.value).sort();
      const original=[...select.options].filter(o=>o.defaultSelected).map(o=>o.value).sort();
      return JSON.stringify(selected)!==JSON.stringify(original);
    });
    if((dirtyAdvisor||dirtyAssignment)&&!confirm("Bạn có thay đổi chưa lưu trên hồ sơ xe. Chuyển màn hình sẽ bỏ các thay đổi này. Bạn có muốn tiếp tục?"))return;
    if(dirtyAdvisor||dirtyAssignment){
      host.querySelectorAll("[data-advisor-urgent]").forEach(el=>el.checked=el.defaultChecked);
      host.querySelectorAll("[data-advisor-delivery], [data-advisor-parts]").forEach(el=>el.value=el.defaultValue);
      host.querySelectorAll("[data-tech-choice]").forEach(el=>[...el.options].forEach(o=>o.selected=o.defaultSelected));
    }
  }
  if(screen!==activeIntakeScreen&&hasPendingIntakeImages($("intakeHistory"))){
    $("intakeHistory").querySelectorAll("[data-attachment-files], [data-attachment-camera]").forEach(input=>input.value="");
  }
  activeIntakeScreen=screen;
  const nav=$("vehicleScreenNav");
  if(nav){
    const tabs=manager
      ? [{id:"queue",title:"Xe mới tiếp nhận",sub:"Chưa phân công"},{id:"waiting",title:"Đang đợi sửa",sub:"Đã phân công, chưa bắt đầu"},{id:"doing",title:"Xe đang sửa",sub:"Đang làm / tạm dừng"},{id:"completed",title:"Xe hoàn thành",sub:"KTV đã hoàn tất"},{id:"technicians",title:"Điều phối KTV",sub:"Trạng thái và tên gợi nhớ"},{id:"overview",title:"Tổng quan",sub:"Thống kê tháng"}]
      : [{id:"queue",title:"Tiếp nhận xe",sub:"Chụp ảnh / xe chờ"},{id:"doing",title:"Xe đang sửa",sub:"Đã bắt đầu làm"},{id:"completed",title:"Xe hoàn thành",sub:"KTV đã hoàn tất"},{id:"vehicles",title:"Xe của tôi",sub:"Toàn bộ xe đã tiếp nhận"},{id:"photos",title:"Chụp ảnh bổ sung",sub:"Cập nhật hình ảnh xe"},{id:"technicians",title:"KTV bận / rảnh",sub:"Tình trạng kỹ thuật viên"}];
    nav.innerHTML=tabs.map(tab=>'<button type="button" class="screen-tab '+(screen===tab.id?"active":"")+'" data-intake-screen="'+tab.id+'">'+tab.title+'<small>'+tab.sub+'</small></button>').join("");
    nav.classList.remove("hidden");
    nav.querySelectorAll("[data-intake-screen]").forEach(button=>button.addEventListener("click",()=>setIntakeScreen(button.dataset.intakeScreen)));
  }
  $("advisorSection")?.classList.toggle("hidden",!advisor||screen!=="queue");
  $("advisorTechniciansSection")?.classList.toggle("hidden",!advisor||screen!=="technicians");
  $("intakeHistorySection")?.classList.toggle("hidden",(!manager&&!advisor)||(advisor&&screen==="technicians"));
  const title=$("intakeHistorySection")?.querySelector("h2");
  if(title)title.textContent=screen==="waiting"?"Đang đợi sửa":screen==="overview"?"Tổng quan tháng":screen==="queue"?"Tiếp nhận xe":screen==="doing"?"Danh sách xe đang sửa":screen==="completed"?"Danh sách xe đã hoàn thành":screen==="vehicles"?"Xe của tôi":screen==="photos"?"Chụp ảnh bổ sung":"Danh sách KTV đang làm và đang bận";
  if(advisor&&screen==="technicians"){loadAdvisorTechnicians();return;}
  loadIntakes();
}
$("refreshIntakesBtn")?.addEventListener("click",()=>loadIntakes());
init();


// Workshop-wide monthly operations overview. Uses the same scoped records already
// loaded for the manager vehicle workspace; no additional broad client query.
function managerOverview(techs,events,name,context={}){
 if(events.error)return '<div class="empty">Không tải được lịch sử để thống kê.</div>';
 const intakes=context.intakes||[],warehouseStatusByIntake=context.warehouseStatusByIntake||{},
   warehouseEventsByIntake=context.warehouseEventsByIntake||{},orderRowsByIntake=context.orderRowsByIntake||{},
   attachmentsByIntake=context.attachmentsByIntake||{},eventsByIntake=context.eventsByIntake||{},
   partsActivityByIntake=context.partsActivityByIntake||{},partsActivityUnavailable=Boolean(context.partsActivityUnavailable);
 const now=new Date(),start=new Date(now.getFullYear(),now.getMonth(),1).getTime(),
   end=new Date(now.getFullYear(),now.getMonth()+1,1).getTime();
 const partCounts={needOrder:0,awaitingApproval:0,approvedNotPurchased:0,purchased:0};
 const warehouseCounts={partial:0,missingQuote:0,availableQuote:0,attachments:0,quoteFiles:0};
 const activity=[];
 const eventLabels={assigned:"Phân công KTV",unassigned:"Gỡ phân công KTV",started:"KTV bắt đầu",paused:"KTV tạm dừng",resumed:"KTV tiếp tục",completed:"KTV hoàn thành",admin_closed:"Admin đóng ngoại lệ"};
 const dateText=value=>{const d=new Date(value);return Number.isFinite(d.getTime())?d.toLocaleString("vi-VN",{day:"2-digit",month:"2-digit",year:"numeric",hour:"2-digit",minute:"2-digit"}):"Không rõ thời gian";};
 const addActivity=(row)=>{if(row&&row.created_at){const t=Date.parse(row.created_at);if(Number.isFinite(t)&&t>=start&&t<end)activity.push(row);}};
 for(const intake of intakes){
   const id=intake.id,plate=intake.plate_number||"Xe chưa có biển số";
   const status=warehouseStatusByIntake[id]||{};
   if(status.stock_status==="partial")warehouseCounts.partial++;
   if(status.quotation_status==="missing")warehouseCounts.missingQuote++;
   if(status.quotation_status==="available")warehouseCounts.availableQuote++;
   const files=attachmentsByIntake[id]||[];
   warehouseCounts.attachments+=files.length;
   warehouseCounts.quoteFiles+=files.filter(file=>/quote|quotation|bao.?gia/i.test(String(file.document_type||"")+" "+String(file.file_name||""))).length;
   const parts=String(intake.external_parts||"").split(/\r?\n/).map(v=>v.trim()).filter(Boolean);
   const purchased=new Set(intake.external_parts_purchased||[]);
   const orders=orderRowsByIntake[id]||[];
   const byPart=new Map(orders.map(row=>[row.part_name,row]));
   for(const part of parts){
     if(purchased.has(part)){partCounts.purchased++;continue;}
     const order=byPart.get(part);
     if(!order){partCounts.needOrder++;continue;}
     if(!order.advisor_ordered_at){partCounts.awaitingApproval++;}
     else{partCounts.approvedNotPurchased++;}
   }
   const partAudit=partsActivityByIntake[id]||[];
   if(partAudit.length){
     const labels={ordered:"Nhân viên phụ tùng đặt hàng",order_undone:"Hoàn tác đặt hàng phụ tùng",advisor_ordered:"CVDV xác nhận đặt hàng",purchased:"Nhân viên phụ tùng xác nhận đã mua",purchase_undone:"Hoàn tác trạng thái đã mua"};
     partAudit.forEach(ev=>addActivity({created_at:ev.created_at,label:labels[ev.action]||"Cập nhật phụ tùng",detail:partLabel(ev.part_name,ev.order_price),actor:ev.actor_name||"Nhân viên phụ tùng",plate}));
   }else{
     for(const order of orders){
       addActivity({created_at:order.ordered_at,label:"Nhân viên phụ tùng gửi đặt hàng",detail:partLabel(order.part_name,order.order_price),actor:order.ordered_by_name||"Nhân viên phụ tùng",plate});
       if(order.advisor_ordered_at)addActivity({created_at:order.advisor_ordered_at,label:"CVDV xác nhận đặt hàng",detail:partLabel(order.part_name,order.order_price),actor:order.advisor_ordered_by_name||"CVDV",plate});
     }
   }
   for(const ev of warehouseEventsByIntake[id]||[]){
     addActivity({created_at:ev.created_at,label:ev.field_name==="stock_status"?"Cập nhật xuất kho":"Cập nhật tình trạng báo giá",detail:(ev.new_value||"")+(ev.note?" · "+ev.note:""),actor:ev.actor_name||"Thủ kho",plate});
   }
   for(const ev of eventsByIntake[id]||[]){
     addActivity({created_at:ev.created_at,label:eventLabels[ev.event_type]||ev.event_type,detail:ev.reason||"",actor:ev.actor?.full_name||"Hệ thống",plate,technician:ev.technician?.full_name});
   }
   for(const file of files){
     addActivity({created_at:file.created_at,label:"Bổ sung chứng từ / hình ảnh",detail:file.file_name||file.document_type||"Tệp đính kèm",actor:file.uploaderName||file.uploaded_by_name||"Người tải lên",plate});
   }
 }
 function partLabel(part,price){return String(part||"")+(price!=null?" · "+Number(price).toLocaleString("vi-VN")+" đ":"");}
 const groups=new Map();
 for(const e of events.data||[]){
   if(!e.technician_id)continue;
   const key=e.technician_id+"|"+e.vehicle_intake_id;
   if(!groups.has(key))groups.set(key,[]);
   groups.get(key).push(e);
 }
 const totals=new Map();
 for(const [key,rows] of groups){
   rows.sort((a,b)=>Date.parse(a.created_at)-Date.parse(b.created_at));
   let running=null,seconds=0,done=false;
   for(const e of rows){
     const t=Date.parse(e.created_at);if(!Number.isFinite(t))continue;
     if(e.event_type==="started"||e.event_type==="resumed"){if(running===null)running=t;}
     if(["paused","completed","unassigned"].includes(e.event_type)){
       if(running!==null){seconds+=Math.max(0,Math.min(t,end)-Math.max(running,start))/1000;running=null;}
       if(e.event_type==="completed"&&t>=start&&t<end)done=true;
     }
   }
   if(running!==null)seconds+=Math.max(0,Math.min(Date.now(),end)-Math.max(running,start))/1000;
   const id=key.split("|")[0],v=totals.get(id)||{seconds:0,count:0,completedSeconds:0};
   v.seconds+=seconds;if(done){v.count++;v.completedSeconds+=seconds;}totals.set(id,v);
 }
 const cards=[
   ["Chưa đặt hàng",partCounts.needOrder],
   ["Chờ CVDV xác nhận",partCounts.awaitingApproval],
   ["Đã xác nhận · Chưa mua",partCounts.approvedNotPurchased],
   ["Đã mua hàng",partCounts.purchased],
   ["Chưa có báo giá",warehouseCounts.missingQuote],
   ["Chưa xuất kho xong",warehouseCounts.partial],
   ["Đủ chứng từ báo giá",warehouseCounts.availableQuote],
   ["Tệp hồ sơ đã lưu",warehouseCounts.attachments]
 ];
 const summary='<section class="task-card"><h3>Phụ tùng · Báo giá · Chứng từ toàn xưởng</h3><p class="muted">Số liệu theo hồ sơ xe đang được quản lý và các trạng thái đã lưu.</p><div class="ops-chart-list">'+cards.map(([label,value])=>'<div class="ops-chart-row"><div class="ops-chart-label"><span>'+label+'</span><strong>'+value+'</strong></div></div>').join("")+'</div><p class="muted small">Trong đó có '+warehouseCounts.quoteFiles+' tệp được nhận diện là báo giá / chứng từ báo giá.</p></section>';
 const recent=activity.sort((a,b)=>Date.parse(b.created_at)-Date.parse(a.created_at)).slice(0,20);
 const history='<section class="task-card"><h3>Lịch sử hoạt động toàn xưởng trong tháng</h3>'+(partsActivityUnavailable?'<p class="muted">Chưa tải được lịch sử chi tiết đặt hàng / mua phụ tùng. Cần áp dụng migration mới trên Database staging để bật đầy đủ lịch sử này.</p>':"")+(
   recent.length?recent.map(item=>'<div class="task-notes"><strong>'+esc(item.label)+'</strong> · '+esc(item.plate)+' · '+esc(item.actor)+(item.technician?' → '+esc(item.technician):"")+' · '+esc(dateText(item.created_at))+(item.detail?' — '+esc(item.detail):"")+'</div>').join("")
   :'<p class="muted">Chưa có hoạt động trong tháng hiện tại.</p>'
 )+'</section>';
 const technicianRows=techs.filter(t=>t.active).map(t=>{
   const v=totals.get(t.id)||{seconds:0,count:0,completedSeconds:0};
   return '<article class="task-card"><h3>'+esc(name(t.id,t.full_name))+'</h3><p>Tổng thời gian: '+formatElapsedSeconds(Math.floor(v.seconds))+'</p><p>Số lượt xe hoàn thành: '+v.count+'</p><p>Trung bình/lượt hoàn thành: '+(v.count?formatElapsedSeconds(Math.floor(v.completedSeconds/v.count)):"—")+'</p></article>';
 }).join("");
 return '<p>Tháng '+(now.getMonth()+1)+'/'+now.getFullYear()+'</p>'+summary+history+'<h3>Thời gian làm việc theo KTV</h3>'+(technicianRows||'<div class="empty">Chưa có kỹ thuật viên đang hoạt động.</div>');
}
