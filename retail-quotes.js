// Retail quotations are separate from vehicle records and never require a plate.
(() => {
  const form=document.getElementById("retailQuoteForm");
  if(!form)return;
  const advisor=document.getElementById("retailAdvisorList"), clerk=document.getElementById("retailClerkList");
  const message=document.getElementById("retailQuoteMessage"), bucket="retail-part-quotes";
  const camera=document.getElementById("retailQuoteCamera"), gallery=document.getElementById("retailQuoteImages"), preview=document.getElementById("retailQuoteImagePreview");
  const selectedFiles=()=>[...(camera?.files||[]),...(gallery?.files||[])];
  function renderPhotoPreview(){
    if(!preview)return;
    preview.replaceChildren();
    selectedFiles().slice(0,5).forEach(file=>{const img=document.createElement("img");img.alt=file.name;img.src=URL.createObjectURL(file);preview.append(img);});
  }
  [camera,gallery].forEach(input=>input?.addEventListener("change",renderPhotoPreview));
  const escHtml=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  const session=()=>currentUser?.id;
  const loadVersions=new WeakMap();
  async function load(host,isClerk){
    const uid=session();if(!uid)return;
    const version=(loadVersions.get(host)||0)+1;loadVersions.set(host,version);
    const isCurrent=()=>session()===uid&&loadVersions.get(host)===version;
    host.textContent="Đang tải...";
    try{
      const {data,error}=await supabaseClient.from("retail_part_quotes").select("*").order("created_at",{ascending:false});
      if(error)throw error;if(!isCurrent())return;
      host.innerHTML="";if(!data?.length){host.textContent="Chưa có yêu cầu báo giá.";return;}
      for(const q of data){
        // The advisor's sample entry is not an operational request.
        if(!isClerk && String(q.description||"").trim().toLocaleLowerCase("vi-VN")==="roang cửa")continue;
        const card=document.createElement("article");card.className="task-card";
        card.innerHTML='<strong>'+escHtml(q.description)+'</strong><p class="muted">'+escHtml(new Date(q.created_at).toLocaleString("vi-VN"))+' · '+(q.status==="quoted"?"Đã báo giá":"Chờ báo giá")+'</p>';
        if(q.reply){const p=document.createElement("p");p.textContent="Báo giá: "+q.reply;card.append(p);}
        const photos=document.createElement("div");card.append(photos);host.append(card);
        const path=q.advisor_id+"/"+q.id;
        const {data:files,error:fe}=await supabaseClient.storage.from(bucket).list(path,{limit:100});
        if(!isCurrent())return;
        if(!fe&&files?.length){
          for(const f of files){
            if(!f.id)continue;
            const {data:signed}=await supabaseClient.storage.from(bucket).createSignedUrl(path+"/"+f.name,300);
            if(!isCurrent())return;
            if(signed?.signedUrl){const a=document.createElement("a");a.href=signed.signedUrl;a.target="_blank";a.rel="noopener";a.textContent="Xem ảnh "+f.name;photos.append(a,document.createTextNode(" "));}
          }
        }else if(fe)photos.textContent="Không tải được ảnh tham khảo.";
        if(isClerk&&q.status==="pending"){
          const f=document.createElement("form");f.className="task-form";
          f.innerHTML='<label>Nội dung báo giá *<textarea required maxlength="2000" rows="3"></textarea></label><button class="btn btn-primary" type="submit">Gửi báo giá</button>';
          f.onsubmit=async e=>{
            e.preventDefault();const btn=f.querySelector("button"),reply=f.querySelector("textarea").value.trim();if(!reply)return;
            btn.disabled=true;
            try{const {error}=await supabaseClient.rpc("reply_retail_part_quote",{p_id:q.id,p_reply:reply});if(error)throw error;await load(host,true);}
            catch(err){toast(err.message||"Không gửi được báo giá.");btn.disabled=false;}
          };card.append(f);
        }
      }
      if(!host.children.length)host.textContent="Chưa có yêu cầu báo giá.";
    }catch(err){if(isCurrent())host.textContent=err.message||"Không tải được yêu cầu.";}
  }
  form.addEventListener("submit",async e=>{
    e.preventDefault();const uid=session(),desc=document.getElementById("retailQuoteDescription").value.trim();
    const files=selectedFiles();
    if(!uid||!desc)return;
    if(files.length>5||files.some(f=>!["image/jpeg","image/png","image/webp"].includes(f.type)||f.size>8388608)){message.textContent="Tối đa 5 ảnh JPG, PNG hoặc WebP, mỗi ảnh không quá 8 MB.";return;}
    const btn=form.querySelector("button[type=submit]");btn.disabled=true;
    let created=false,failed=0;
    try{
      const id=crypto.randomUUID();
      const {error}=await supabaseClient.from("retail_part_quotes").insert({id,description:desc});if(error)throw error;
      created=true;
      for(let i=0;i<files.length;i++){
        const f=files[i],ext={"image/jpeg":"jpg","image/png":"png","image/webp":"webp"}[f.type];
        const {error:uploadError}=await supabaseClient.storage.from(bucket).upload(uid+"/"+id+"/"+(i+1)+"."+ext,f,{contentType:f.type,upsert:false});
        if(uploadError)failed++;
      }
      form.reset();renderPhotoPreview();message.textContent=failed?"Đã gửi yêu cầu nhưng có "+failed+" ảnh tải lỗi. Vui lòng tạo yêu cầu mới nếu cần gửi lại ảnh.":"Đã gửi yêu cầu báo giá.";
      await load(advisor,false);
    }catch(err){message.textContent=created?"Yêu cầu đã tạo; kiểm tra lại ảnh đính kèm.":err.message||"Không gửi được yêu cầu.";}
    finally{btn.disabled=false;}
  });
  document.addEventListener("advisor-retail-open",()=>{if(profile?.work_role==="intake")load(advisor,false);});
  advisor?.closest("details")?.addEventListener("toggle",e=>{if(e.target.open&&profile?.work_role==="intake")load(advisor,false);});
  clerk?.closest("details")?.addEventListener("toggle",e=>{if(e.target.open&&profile?.work_role==="parts_clerk")load(clerk,true);});
})();
