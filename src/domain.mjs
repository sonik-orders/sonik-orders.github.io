export const STATUSES = {new:'Новый',picking:'В сборке',partial:'Собран частично',ready:'Собран',not_found:'Не собран',handed:'Передан',cancelled:'Отменён'};
export const PURPOSES = {shelf:'На полки',printing:'Под нанесение',customer:'Заказ клиента'};
export const DESTINATIONS = {showroom:'В шоурум',customer:'Клиенту'};
export const ROLE_NAMES = {manager:'Менеджер',warehouse:'Сборщик · склад'};
export const escapeHtml = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export function integer(value,min=0,max=100000){const n=typeof value==='number'?value:Number(value);return value!==''&&Number.isSafeInteger(n)&&n>=min&&n<=max;}
export function totals(lines){return {got:lines.reduce((s,l)=>s+(l.collected_qty||0),0),requested:lines.filter(l=>l.request_mode==='exact').reduce((s,l)=>s+l.requested_qty,0),variable:lines.some(l=>l.request_mode!=='exact'),checked:lines.filter(l=>l.checked).length};}
export function lineTone(line){if(!line.checked)return '';if(!line.collected_qty)return 'red';if(line.request_mode==='exact')return line.collected_qty===line.requested_qty?'green':'yellow';if(line.request_mode==='per_size'&&line.breakdown.some(r=>r.qty<line.requested_qty))return 'yellow';return 'green';}
export function requestedLabel(line){if(line.request_mode==='per_size')return `По ${line.requested_qty} шт. каждого размера`;if(line.request_mode==='all_available')return 'Всё, что есть';return line.product_id?formatTubes(line.requested_qty):`${line.size} · ${line.requested_qty} шт.`;}
export function validateLines(lines){
  if(!Array.isArray(lines)||lines.length<1||lines.length>100)throw Error('Добавьте от 1 до 100 позиций.');
  return lines.map((l,i)=>{
    const name=String(l.name||'').trim(),size=String(l.size||'').trim(),note=String(l.note||'').trim(),mode=l.request_mode;
    if(!name||name.length>180)throw Error(`Строка ${i+1}: укажите название до 180 символов.`);
    if(!['exact','per_size','all_available'].includes(mode))throw Error(`Строка ${i+1}: неверный способ заказа.`);
    if(mode==='exact'&&(!size||size.length>30))throw Error(`Строка ${i+1}: укажите размер.`);
    if(mode!=='all_available'&&!integer(l.requested_qty,1))throw Error(`Строка ${i+1}: количество должно быть целым и больше нуля.`);
    if(note.length>400)throw Error(`Строка ${i+1}: комментарий слишком длинный.`);
    return {name,size:mode==='exact'?size:'',note,request_mode:mode,requested_qty:mode==='all_available'?null:Number(l.requested_qty)};
  });
}
export function validateBreakdown(rows,mode,limit){
  if(!Array.isArray(rows)||rows.length>40)throw Error('Допустимо до 40 размеров.');
  const seen=new Set();
  return rows.map(r=>{
    const size=String(r.size||'').trim().toUpperCase();
    if(!size||size.length>30||seen.has(size))throw Error('Укажите уникальные размеры.');
    if(!integer(r.qty,0,mode==='per_size'?limit:100000))throw Error('Проверьте количество для каждого размера.');
    seen.add(size);return {size,qty:Number(r.qty)};
  });
}
export function canHandoff(order){return order.boxes>0&&(order.status==='ready'||(order.status==='partial'&&order.partial_approved));}
export function statusTone(status){return ['ready','handed'].includes(status)?'green':status==='partial'?'yellow':status==='not_found'?'red':status==='picking'?'blue':'';}
export function newLine(){return {name:'',size:'',request_mode:'exact',requested_qty:1,note:''};}
export function staffEmail(login,domain='showroom.invalid'){if(!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(login))throw Error('Логин: 3–32 латинских символа, цифры, точка, дефис или подчёркивание.');return `${login}@${domain}`;}

export const SHOPS={showroom:'Шоурум',padel:'Будни паделиста'};
export const CARRIERS={sdek:'СДЭК',fivepost:'5POST',yandex:'Яндекс Доставка',post:'Почта России',boxberry:'Boxberry',pickup:'Самовывоз',other:'Другая служба'};
export function tubeQuantity(boxes,tubes){
 if(!integer(boxes,0,4166)||!integer(tubes,0,100000))throw Error('Укажите целое количество коробок и тубусов.');
 const total=Number(boxes)*24+Number(tubes);
 if(!integer(total,1,100000))throw Error('В позиции должно быть от 1 до 100 000 тубусов.');
 return total;
}
export function formatTubes(qty){if(qty<0)return "−"+formatTubes(-qty);return `${Math.floor(qty/24)} кор. + ${qty%24} туб. (${qty} туб.)`;}
export function validatePadelLines(lines,products){
 if(!Array.isArray(lines)||lines.length<1||lines.length>100)throw Error('Добавьте от 1 до 100 позиций.');
 const seen=new Set();
 return lines.map(l=>{
  const product=products.find(p=>p.id===l.product_id&&p.active);
  if(!product)throw Error('Выберите товар из справочника.');
  if(seen.has(product.id))throw Error('Товар повторяется. Объедините количество в одной строке.');
  seen.add(product.id);
  const note=String(l.note||'').trim();if(note.length>400)throw Error('Комментарий к позиции: до 400 символов.');
  return {product_id:product.id,name:product.name,size:'тубус',request_mode:'exact',requested_qty:tubeQuantity(l.cartons,l.tubes),note};
 });
}
