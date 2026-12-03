/* Cell Shop — Daily Agenda module (isolated from POS transactions) */
async function agendaPage(h){
  const mayOwn=can("agenda.view_own")||can("agenda.edit_own");
  const mayAll=can("agenda.view_all");
  if(!mayOwn&&!mayAll)throw Error("ما عندك صلاحية فتح الأجندة");
  if(!branchId)throw Error("اختار فرعاً أولاً");
  const today=()=>{const d=new Date();return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0")};
  let day=today(), ownerId=user.id, ownerName=profile?.full_name||profile?.username||"أنا";
  let mode="full", pageData=null, signedPhotos={}, saveTimer=null, saving=false, queued=false, saveWaiters=[];
  const canEdit=()=>ownerId===user.id&&can("agenda.edit_own");
  const fmt=(n,c)=>c==="USD"?"$"+Number(n||0).toFixed(2):Number(n||0).toLocaleString("en-US")+" ل.ل";
  const fromLBP=n=>mode==="thousands"?(Number(n||0)/1000):Number(n||0);
  const toLBP=n=>{const v=Number(n||0);return Math.round((mode==="thousands"?v*1000:v)*100)/100};
  const empty=()=>({dollars:"",days:"",maintenance:"",drawer_usd:"",drawer_lbp:0,topup:0,mtc:0,alfa:0,cards:[],accessories:[],incoming:[],outgoing:[]});
  const safeArray=(x)=>Array.isArray(x)?x:[];
  const fetchPage=async()=>{
    const {data,error}=await db.from("agenda_daily_pages").select("id,payload,updated_at").eq("branch_id",branchId).eq("page_date",day).eq("owner_id",ownerId).maybeSingle();
    if(error)throw error;
    pageData=data||null;
    const p=data?.payload||{};
    return {...empty(),...p,cards:safeArray(p.cards),accessories:safeArray(p.accessories),incoming:safeArray(p.incoming),outgoing:safeArray(p.outgoing)};
  };
  const settings=await db.from("agenda_user_settings").select("lbp_entry_mode").eq("user_id",user.id).maybeSingle();
  if(settings.error)throw settings.error;
  mode=settings.data?.lbp_entry_mode||"full";
  let people=[];
  if(mayAll){
    const {data,error}=await db.from("profiles").select("id,full_name,username,role").eq("active",true).order("full_name");
    if(error)throw error;
    people=data||[];
    if(!people.some(x=>x.id===user.id))people.unshift({id:user.id,full_name:profile?.full_name,username:profile?.username});
  }
  const load=async()=>{
    if(saveTimer){clearTimeout(saveTimer);saveTimer=null}
    signedPhotos={};
    if(mayAll){const person=people.find(x=>x.id===ownerId);ownerName=person?.full_name||person?.username||"موظف"}
    const p=await fetchPage();
    if(p.accessories.length){
      const paths=p.accessories.map(x=>x.photo_path).filter(Boolean);
      for(const path of paths){
        const {data,error}=await db.storage.from("agenda-photos").createSignedUrl(path,3600);
        if(!error&&data?.signedUrl)signedPhotos[path]=data.signedUrl;
      }
    }
    draw(p);
  };
  const escv=v=>esc(v??"");
  const field=(label,key,value,placeholder="",type="text",currency="")=>'<div class="agenda-field"><label>'+label+'</label><input data-field="'+key+'" type="'+type+'" '+(type==="number"?'inputmode="decimal" step="any"':'')+' value="'+escv(value)+'" placeholder="'+placeholder+'" '+(currency?'data-currency="'+currency+'"':'')+'></div>';
  const renderCards=p=>p.cards.map((x,i)=>'<div class="agenda-row" data-card-row="'+i+'"><input data-card-name="'+i+'" value="'+escv(x.name)+'" placeholder="اسم الكرت"><input data-card-price="'+i+'" type="number" inputmode="decimal" step="any" value="'+escv(fromLBP(x.amount_lbp))+'" placeholder="السعر بالليرة"><button class="btn ghost agenda-remove" data-remove-card="'+i+'" type="button">حذف</button></div>').join("");
  const renderAccessories=p=>p.accessories.map((x,i)=>'<div class="agenda-accessory" data-accessory-row="'+i+'" data-photo-path="'+escv(x.photo_path)+'"><div class="agenda-photo">'+(signedPhotos[x.photo_path]?'<img src="'+signedPhotos[x.photo_path]+'" alt="صورة إكسسوار">':'<span>📷 صورة الإكسسوار</span>')+'</div><div class="agenda-accessory-fields"><input type="number" inputmode="decimal" step="any" data-accessory-price="'+i+'" value="'+escv(x.currency==="LBP"?fromLBP(x.amount):x.amount)+'" placeholder="سعر المبيع"><select data-accessory-currency="'+i+'"><option value="USD" '+(x.currency==="USD"?"selected":"")+'>دولار</option><option value="LBP" '+(x.currency==="LBP"?"selected":"")+'>ليرة</option></select><label class="agenda-photo-pick">📷 '+(x.photo_path?"تغيير الصورة":"إضافة صورة")+'<input type="file" accept="image/*" data-accessory-photo="'+i+'"></label></div><button type="button" class="btn ghost agenda-remove" data-remove-accessory="'+i+'">حذف</button></div>').join("");
  const renderMoves=(items,type)=>items.map((x,i)=>'<div class="agenda-row agenda-move" data-move-row="'+type+'-'+i+'"><input type="number" inputmode="decimal" step="any" data-move-amount="'+type+'-'+i+'" value="'+escv(x.currency==="LBP"?fromLBP(x.amount):x.amount)+'" placeholder="المبلغ"><select data-move-currency="'+type+'-'+i+'"><option value="USD" '+(x.currency==="USD"?"selected":"")+'>دولار</option><option value="LBP" '+(x.currency==="LBP"?"selected":"")+'>ليرة</option></select><input data-move-note="'+type+'-'+i+'" value="'+escv(x.note)+'" placeholder="ملاحظة (اختياري)"><button type="button" class="btn ghost agenda-remove" data-remove-move="'+type+'-'+i+'">حذف</button></div>').join("");
  const draw=p=>{
    const editable=canEdit();
    const staffSelect=mayAll?'<div class="agenda-field"><label>الموظف</label><select id="agendaOwner">'+people.map(x=>'<option value="'+x.id+'" '+(x.id===ownerId?"selected":"")+'>'+escv(x.full_name||x.username||"موظف")+'</option>').join("")+'</select></div>':"";
    const disabled=editable?"":"disabled";
    h.innerHTML='<style>'+
      '.agenda-wrap{display:grid;gap:13px}.agenda-head{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;align-items:end}.agenda-panel{background:var(--panel);border:1px solid var(--line);border-radius:15px;padding:14px}.agenda-panel h3{margin:0 0 12px;font-size:17px}.agenda-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.agenda-field{min-width:0}.agenda-field label{margin:0 0 5px}.agenda-row{display:grid;grid-template-columns:minmax(0,1.2fr) minmax(0,1fr) auto;gap:8px;margin:8px 0;align-items:center}.agenda-row input,.agenda-row select{min-width:0}.agenda-remove{padding:9px 11px}.agenda-add{margin-top:9px}.agenda-accessory{display:grid;grid-template-columns:94px minmax(0,1fr) auto;gap:10px;align-items:center;padding:10px 0;border-bottom:1px solid var(--line)}.agenda-photo{width:94px;height:86px;border-radius:11px;background:var(--panel2);border:1px dashed var(--line);display:grid;place-items:center;overflow:hidden;color:var(--muted);font-size:12px;text-align:center}.agenda-photo img{width:100%;height:100%;object-fit:cover}.agenda-accessory-fields{display:grid;grid-template-columns:1fr 1fr;gap:7px}.agenda-photo-pick{grid-column:1/-1;border:1px solid var(--line);border-radius:9px;padding:9px;text-align:center;cursor:pointer;margin:0!important}.agenda-photo-pick input{display:none}.agenda-total{display:flex;flex-wrap:wrap;gap:10px;margin-top:10px}.agenda-total span{background:var(--panel2);border:1px solid var(--line);border-radius:9px;padding:8px 10px;font-weight:700}.agenda-status{font-size:12px;color:var(--muted);min-height:18px}.agenda-actions{display:flex;gap:8px;flex-wrap:wrap}.agenda-nav{display:flex;gap:7px;align-items:center}.agenda-nav input{min-width:0}.agenda-lock{font-size:12px;color:var(--muted)}@media(max-width:620px){.agenda-head,.agenda-grid{grid-template-columns:1fr 1fr}.agenda-row{grid-template-columns:1fr 1fr}.agenda-row input:first-child:nth-last-child(3){grid-column:1/-1}.agenda-row .agenda-remove{grid-column:1/-1}.agenda-accessory{grid-template-columns:76px minmax(0,1fr)}.agenda-photo{width:76px;height:76px}.agenda-accessory>.agenda-remove{grid-column:1/-1}.agenda-accessory-fields{grid-template-columns:1fr 1fr}}'+
      '</style><div class="agenda-wrap">'+
      '<div class="agenda-panel"><div class="agenda-head">'+staffSelect+'<div class="agenda-field"><label>تاريخ الأجندة</label><input id="agendaDate" type="date" value="'+day+'"></div><div class="agenda-nav"><button class="btn ghost" id="agendaPrev" type="button">‹ السابق</button><button class="btn ghost" id="agendaNext" type="button">التالي ›</button></div></div><div class="agenda-status" id="agendaStatus">'+(pageData?"آخر حفظ: "+new Date(pageData.updated_at).toLocaleString("ar-LB"):"صفحة جديدة — ما في إدخالات بعد")+'</div></div>'+
      '<div class="agenda-panel"><h3>📝 إدخالات اليوم اليدوية</h3><div class="agenda-grid">'+
      field("دولارات","dollars",p.dollars,"المبلغ بالدولار","number","USD")+
      field("أيام","days",p.days,"عدد الأيام","number")+
      '<div class="agenda-field"><label>صيانة</label><input data-field="maintenance" value="'+escv(p.maintenance)+'" placeholder="ملاحظات أو مبالغ الصيانة"></div>'+
      field("TOPUP","topup",fromLBP(p.topup),"الرصيد","number","LBP")+
      field("رصيد MTC","mtc",fromLBP(p.mtc),"الرصيد","number","LBP")+
      field("رصيد Alfa","alfa",fromLBP(p.alfa),"الرصيد","number","LBP")+
      field("الجارور — دولار","drawer_usd",p.drawer_usd,"الرصيد بالدولار","number","USD")+
      field("الجارور — ليرة","drawer_lbp",fromLBP(p.drawer_lbp),"الرصيد بالليرة","number","LBP")+
      '</div></div>'+
      '<div class="agenda-panel"><h3>🎟️ كروتي</h3><p class="muted">اسم الكرت وسعره بالليرة اللبنانية</p><div id="agendaCards">'+renderCards(p)+'</div><button class="btn ghost agenda-add" id="addAgendaCard" type="button" '+disabled+'>＋ إضافة كرت</button><div class="agenda-total"><span id="agendaCardsTotal">مجموع الكروت: '+fmt(p.cards.reduce((n,x)=>n+Number(x.amount_lbp||0),0),"LBP")+'</span></div></div>'+
      '<div class="agenda-panel"><h3>🧩 إكسسوارات</h3><p class="muted">صورة كل إكسسوار وسعر المبيع فقط</p><div id="agendaAccessories">'+renderAccessories(p)+'</div><button class="btn ghost agenda-add" id="addAgendaAccessory" type="button" '+disabled+'>＋ إضافة إكسسوار بالصورة</button><div class="agenda-total"><span id="agendaAccUsd">المجموع بالدولار: '+fmt(p.accessories.filter(x=>x.currency==="USD").reduce((n,x)=>n+Number(x.amount||0),0),"USD")+'</span><span id="agendaAccLbp">المجموع بالليرة: '+fmt(p.accessories.filter(x=>x.currency==="LBP").reduce((n,x)=>n+Number(x.amount||0),0),"LBP")+'</span></div></div>'+
      '<div class="agenda-panel"><h3>⬆️ IN — وارد</h3><div id="agendaIncoming">'+renderMoves(p.incoming,"in")+'</div><button class="btn ghost agenda-add" id="addAgendaIn" type="button" '+disabled+'>＋ إضافة حركة وارد</button><div class="agenda-total"><span id="agendaInUsd">USD: '+fmt(p.incoming.filter(x=>x.currency==="USD").reduce((n,x)=>n+Number(x.amount||0),0),"USD")+'</span><span id="agendaInLbp">LBP: '+fmt(p.incoming.filter(x=>x.currency==="LBP").reduce((n,x)=>n+Number(x.amount||0),0),"LBP")+'</span></div></div>'+
      '<div class="agenda-panel"><h3>⬇️ OUT — صادر</h3><div id="agendaOutgoing">'+renderMoves(p.outgoing,"out")+'</div><button class="btn ghost agenda-add" id="addAgendaOut" type="button" '+disabled+'>＋ إضافة حركة صادر</button><div class="agenda-total"><span id="agendaOutUsd">USD: '+fmt(p.outgoing.filter(x=>x.currency==="USD").reduce((n,x)=>n+Number(x.amount||0),0),"USD")+'</span><span id="agendaOutLbp">LBP: '+fmt(p.outgoing.filter(x=>x.currency==="LBP").reduce((n,x)=>n+Number(x.amount||0),0),"LBP")+'</span></div></div>'+
      '<div class="agenda-panel"><h3>⚙️ طريقة إدخال الليرة للموظف</h3><label>كيف بتكتب مبالغ الليرة؟</label><select id="agendaLbpMode" '+(editable?"":"disabled")+'><option value="full" '+(mode==="full"?"selected":"")+'>بالليرة كاملة — 550000</option><option value="thousands" '+(mode==="thousands"?"selected":"")+'>بالآلاف — 550 = 550,000</option></select><p class="muted">التقارير تحفظ وتحسب المبلغ الحقيقي بالليرة، مهما كانت طريقة الإدخال.</p></div>'+
      '<div class="agenda-panel agenda-actions"><button class="btn" id="agendaSaveNow" type="button" '+disabled+'>حفظ الآن</button><span class="agenda-status" id="agendaSaveStatus">الحفظ تلقائي عند كل تعديل</span><span class="agenda-lock">'+(editable?"يمكنك تعديل أجندتك":"عرض فقط — ليس لديك صلاحية تعديل هذه الصفحة")+'</span></div></div>';
    if($("agendaOwner"))$("agendaOwner").onchange=async()=>{await save();ownerId=$("agendaOwner").value;await load().catch(e=>msg("agendaSaveStatus",e.message))};
    $("agendaDate").onchange=async()=>{await save();day=$("agendaDate").value||today();await load().catch(e=>msg("agendaSaveStatus",e.message))};
    $("agendaPrev").onclick=()=>moveDay(-1);$("agendaNext").onclick=()=>moveDay(1);
    async function moveDay(n){await save();const d=new Date(day+"T12:00:00");d.setDate(d.getDate()+n);day=d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");await load().catch(e=>msg("agendaSaveStatus",e.message))}
    const read=()=>{
      const q=empty();
      h.querySelectorAll("[data-field]").forEach(el=>{const k=el.dataset.field;let v=el.value;if(["drawer_lbp","topup","mtc","alfa"].includes(k))q[k]=toLBP(v);else if(k==="dollars"||k==="drawer_usd")q[k]=v===""?"":Number(v);else q[k]=v});
      q.cards=[...h.querySelectorAll("[data-card-row]")].map((row,i)=>({name:row.querySelector("[data-card-name]")?.value||"",amount_lbp:toLBP(row.querySelector("[data-card-price]")?.value||0)}));
      q.accessories=[...h.querySelectorAll("[data-accessory-row]")].map((row,i)=>{const currency=row.querySelector("[data-accessory-currency]")?.value||"USD",v=row.querySelector("[data-accessory-price]")?.value||0;return {photo_path:row.dataset.photoPath||p.accessories[i]?.photo_path||"",currency,amount:currency==="LBP"?toLBP(v):Number(v||0)}});
      const readMoves=type=>[...h.querySelectorAll('[data-move-row^="'+type+'-"]')].map(row=>{const key=row.dataset.moveRow,cur=row.querySelector('[data-move-currency]')?.value||"USD",v=row.querySelector('[data-move-amount]')?.value||0;return {currency:cur,amount:cur==="LBP"?toLBP(v):Number(v||0),note:row.querySelector('[data-move-note]')?.value||""}});
      q.incoming=readMoves("in");q.outgoing=readMoves("out");return q;
    };
    const save=async()=>{
      if(!canEdit())return;
      if(saveTimer){clearTimeout(saveTimer);saveTimer=null}
      if(saving){queued=true;return await new Promise(resolve=>saveWaiters.push(resolve))}
      saving=true;
      try{
        const payload=read();
        const {error}=await db.from("agenda_daily_pages").upsert({branch_id:branchId,page_date:day,owner_id:ownerId,payload,updated_at:new Date().toISOString()},{onConflict:"branch_id,page_date,owner_id"});
        if(error)throw error;
        pageData={...(pageData||{}),updated_at:new Date().toISOString()};
        const status=$("agendaSaveStatus");if(status)status.textContent="✓ محفوظ تلقائياً — "+new Date().toLocaleTimeString("ar-LB");
      }catch(e){const status=$("agendaSaveStatus");if(status)status.textContent="تعذّر الحفظ: "+e.message}
      finally{
        saving=false;
        if(queued){queued=false;await save()}
        const waiters=saveWaiters.splice(0);waiters.forEach(resolve=>resolve());
      }
    };
    const refreshTotals=()=>{const q=read(),put=(id,text)=>{const el=$(id);if(el)el.textContent=text};put("agendaCardsTotal","مجموع الكروت: "+fmt(q.cards.reduce((n,x)=>n+Number(x.amount_lbp||0),0),"LBP"));put("agendaAccUsd","المجموع بالدولار: "+fmt(q.accessories.filter(x=>x.currency==="USD").reduce((n,x)=>n+Number(x.amount||0),0),"USD"));put("agendaAccLbp","المجموع بالليرة: "+fmt(q.accessories.filter(x=>x.currency==="LBP").reduce((n,x)=>n+Number(x.amount||0),0),"LBP"));put("agendaInUsd","USD: "+fmt(q.incoming.filter(x=>x.currency==="USD").reduce((n,x)=>n+Number(x.amount||0),0),"USD"));put("agendaInLbp","LBP: "+fmt(q.incoming.filter(x=>x.currency==="LBP").reduce((n,x)=>n+Number(x.amount||0),0),"LBP"));put("agendaOutUsd","USD: "+fmt(q.outgoing.filter(x=>x.currency==="USD").reduce((n,x)=>n+Number(x.amount||0),0),"USD"));put("agendaOutLbp","LBP: "+fmt(q.outgoing.filter(x=>x.currency==="LBP").reduce((n,x)=>n+Number(x.amount||0),0),"LBP"))};
    const schedule=()=>{refreshTotals();const status=$("agendaSaveStatus");if(status)status.textContent="جارٍ الحفظ...";if(saveTimer)clearTimeout(saveTimer);saveTimer=setTimeout(save,650)};
    if(editable){
      h.querySelectorAll("input[data-field],input[data-card-name],input[data-card-price],input[data-accessory-price],select[data-accessory-currency],input[data-move-amount],select[data-move-currency],input[data-move-note]").forEach(el=>{el.addEventListener("input",schedule);el.addEventListener("change",schedule)});
      $("agendaLbpMode").onchange=async()=>{const nextMode=$("agendaLbpMode").value;try{await save();mode=nextMode;const {error}=await db.from("agenda_user_settings").upsert({user_id:user.id,lbp_entry_mode:mode,updated_at:new Date().toISOString()},{onConflict:"user_id"});if(error)throw error;await load()}catch(e){alert("تعذّر حفظ طريقة إدخال الليرة: "+e.message);await load()}};
      $("addAgendaCard").onclick=()=>{const q=read();q.cards.push({name:"",amount_lbp:0});draw(q);save()}
      $("addAgendaAccessory").onclick=()=>{const q=read();q.accessories.push({photo_path:"",currency:"LBP",amount:0});draw(q);save()}
      $("addAgendaIn").onclick=()=>{const q=read();q.incoming.push({currency:"USD",amount:0,note:""});draw(q);save()}
      $("addAgendaOut").onclick=()=>{const q=read();q.outgoing.push({currency:"USD",amount:0,note:""});draw(q);save()}
      h.querySelectorAll("[data-remove-card]").forEach(b=>b.onclick=()=>{const q=read();q.cards.splice(Number(b.dataset.removeCard),1);draw(q);save()});
      h.querySelectorAll("[data-remove-accessory]").forEach(b=>b.onclick=()=>{const q=read();q.accessories.splice(Number(b.dataset.removeAccessory),1);draw(q);save()});
      h.querySelectorAll("[data-remove-move]").forEach(b=>b.onclick=()=>{const [type,index]=b.dataset.removeMove.split("-");const q=read();q[type==="in"?"incoming":"outgoing"].splice(Number(index),1);draw(q);save()});
      h.querySelectorAll("[data-accessory-photo]").forEach(input=>input.onchange=async()=>{
        const file=input.files?.[0];if(!file)return;
        try{
          if(!file.type.startsWith("image/"))throw Error("اختار صورة صالحة");
          const img=await new Promise((resolve,reject)=>{const im=new Image(),url=URL.createObjectURL(file);im.onload=()=>{URL.revokeObjectURL(url);resolve(im)};im.onerror=()=>{URL.revokeObjectURL(url);reject(Error("تعذّر فتح الصورة"))};im.src=url});
          const canvas=document.createElement("canvas"),scale=Math.min(1,900/img.width);canvas.width=Math.round(img.width*scale);canvas.height=Math.round(img.height*scale);canvas.getContext("2d").drawImage(img,0,0,canvas.width,canvas.height);
          const blob=await new Promise(resolve=>canvas.toBlob(resolve,"image/jpeg",.76));if(!blob||blob.size>1800000)throw Error("الصورة كبيرة؛ جرّب صورة أصغر");
          const path=branchId+"/"+user.id+"/"+day+"/"+crypto.randomUUID()+".jpg";
          const {error}=await db.storage.from("agenda-photos").upload(path,blob,{contentType:"image/jpeg",upsert:false});if(error)throw error;
          const q=read(),i=Number(input.dataset.accessoryPhoto);q.accessories[i].photo_path=path;
          const {error:saveError}=await db.from("agenda_daily_pages").upsert({branch_id:branchId,page_date:day,owner_id:user.id,payload:q,updated_at:new Date().toISOString()},{onConflict:"branch_id,page_date,owner_id"});if(saveError)throw saveError;
          pageData={updated_at:new Date().toISOString()};await load();
        }catch(e){alert("تعذّر حفظ صورة الإكسسوار: "+e.message)}
      });
      $("agendaSaveNow").onclick=save;
    }
  };
  await load();
}