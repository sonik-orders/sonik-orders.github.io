import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info, x-cron-secret','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json','Cache-Control':'no-store'};
const json=(value,status=200)=>new Response(JSON.stringify(value),{status,headers});
const admin=createClient(Deno.env.get('SUPABASE_URL'),Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),{auth:{persistSession:false,autoRefreshToken:false}});
const labels={created:'Новая заявка',edited:'Заявка изменена — нужна пересборка',finish:'Сборка завершена',approve_partial:'Частичная отправка согласована',handoff:'Передан',reopen:'Возвращён в сборку',cancel:'Отменён'};
const statuses={new:'Новый',picking:'В сборке',partial:'Собран частично',ready:'Собран',not_found:'Не собран',handed:'Передан',cancelled:'Отменён'};
function message(p){
 const lines=p.lines||[],total=lines.reduce((s,l)=>s+l.collected_qty,0),purpose={shelf:'на полки',printing:'под нанесение',customer:'заказ клиента'}[p.purpose];
 let text=`${p.shop==='padel'?'Будни паделиста':'Шоурум'} · №${p.id} · ${labels[p.kind]||p.kind}\n${p.destination==='showroom'?(p.shop==='padel'?'В магазин':'В шоурум'):'Клиенту'} · ${purpose}\nСтатус: ${statuses[p.status]}\n`;
 if(['created','edited'].includes(p.kind)){
  for(const l of lines.slice(0,12))text+=`\n• ${l.name} — ${l.request_mode==='exact'?l.size+': '+l.requested_qty+(l.product_id?' туб.':' шт.'):l.request_mode==='per_size'?'по '+l.requested_qty+' каждого размера':'всё по наличию'}`;
  if(lines.length>12)text+=`\nЕщё ${lines.length-12} позиций — в карточке.`;
 }else text+=`Собрано: ${total} ${p.shop==='padel'?'туб.':'шт.'} · ${p.boxes} грузовых мест\n`;
 if(p.carrier)text+=`\nДоставка: ${{sdek:'СДЭК',fivepost:'5POST',yandex:'Яндекс',post:'Почта России',boxberry:'Boxberry',pickup:'Самовывоз',other:'Другая служба'}[p.carrier]}${p.marketplace==='avito'?' · Авито':''} · ${p.tracking||'без номера'}\n`;
 if(p.status==='partial'&&!p.partial_approved)text+='\nМенеджеру нужно подтвердить частичную отправку или вернуть в сборку.';
 if(p.comment&&['created','edited'].includes(p.kind))text+='\n\n'+p.comment.slice(0,300);
 return text.slice(0,3900);
}
async function equalSecret(a,b){if(!a||!b)return false;const hash=async s=>new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(s)));const [x,y]=await Promise.all([hash(a),hash(b)]);let diff=0;for(let i=0;i<x.length;i++)diff|=x[i]^y[i];return diff===0;}
Deno.serve(async request=>{
 if(request.method==='OPTIONS')return new Response(null,{headers});
 if(request.method!=='POST')return json({error:'Метод не поддерживается.'},405);
 try{
  const {data:cfg,error:configError}=await admin.rpc('service_config');
  if(configError)return json({error:'Настройки недоступны.'},500);
  const cron=await equalSecret(request.headers.get('x-cron-secret'),cfg.cron_secret);
  if(!cron){
   const token=request.headers.get('authorization')?.replace(/^Bearer\s+/i,'')||'';
   const {data:{user},error}=await admin.auth.getUser(token);
   if(error||!user)return json({error:'Войдите в систему.'},401);
   const {data:p}=await admin.from('profiles').select('active').eq('id',user.id).single();
   if(!p?.active)return json({error:'Нет доступа.'},403);
  }
  if(!(cfg.telegram_bot_token&&cfg.telegram_chat_id)&&!(cfg.padel_telegram_bot_token&&cfg.padel_telegram_chat_id))return json({configured:false,sent:0});
  const {data:batch,error}=await admin.rpc('service_claim_notifications');
  if(error)return json({error:'Очередь недоступна.'},500);
  let sent=0,failed=0;
  for(const row of batch){
   let failure=null;
   try{
    const shopPrefix=row.payload.shop==='padel'?'padel_':'';const botToken=cfg[shopPrefix+'telegram_bot_token'],chatId=cfg[shopPrefix+'telegram_chat_id'];
    if(!botToken||!chatId)throw Error('Chat is not configured');
    const body={chat_id:chatId,text:message(row.payload),link_preview_options:{is_disabled:true}};
    if(cfg.site_url?.startsWith('https://'))body.reply_markup={inline_keyboard:[[{text:`Открыть заказ №${row.order_id}`,url:`${cfg.site_url}#order=${row.order_id}`}]]};
    const response=await fetch(`https://api.telegram.org/bot${botToken}/sendMessage`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
    const result=await response.json();
    if(!response.ok||!result.ok)failure=`Telegram: код ${result.error_code||response.status}`;
   }catch{failure='Telegram: сеть или таймаут';}
   const {error:stored}=await admin.rpc('service_finish_notification',{p_id:row.id,p_error:failure});
   if(failure||stored)failed++;else sent++;
  }
  return json({configured:true,sent,failed});
 }catch{return json({error:'Ошибка доставки. Очередь будет обработана повторно.'},500);}
});
