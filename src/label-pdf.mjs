import {DESTINATIONS,PURPOSES,integer} from './domain.mjs';

export const LABEL_MM = {width:75,height:120};
const MM_PER_POINT=25.4/72;
let assetsPromise;
const text=value=>String(value??'').replace(/[\u0000-\u001f\u007f]/g,' ').replace(/\s+/g,' ').trim();

function fittedText(doc,value,{top,width=65,height,fontSize,minSize=7,bold=false,center=false}){
  doc.setFont('LiberationSans',bold?'bold':'normal');
  let size=fontSize,lines;
  for(;;){
    doc.setFontSize(size);lines=doc.splitTextToSize(text(value),width);
    const needed=size*MM_PER_POINT*(1+Math.max(0,lines.length-1)*1.15);
    if(needed<=height)break;
    if(size<=minSize)throw Error('Текст не помещается на этикетке. Сократите адрес получателя.');
    size=Math.max(minSize,size-.5);
  }
  const baseline=top+size*MM_PER_POINT;
  lines.forEach((line,i)=>doc.text(line,center?LABEL_MM.width/2:5,baseline+i*size*MM_PER_POINT*1.15,{align:center?'center':'left'}));
}

export function createLabelsPdf(order,{jsPDF,regularFont,boldFont}){
  if(!integer(order.boxes,1,9999))throw Error('Для этикеток укажите количество коробов от 1 до 9999.');
  if(!/^\d+$/.test(String(order.id)))throw Error('Не указан номер заказа.');
  const doc=new jsPDF({orientation:'portrait',unit:'mm',format:[75,120],compress:true,putOnlyUsedFonts:true,precision:4});
  doc.addFileToVFS('LiberationSans-Regular.ttf',regularFont);
  doc.addFont('LiberationSans-Regular.ttf','LiberationSans','normal');
  doc.addFileToVFS('LiberationSans-Bold.ttf',boldFont);
  doc.addFont('LiberationSans-Bold.ttf','LiberationSans','bold');
  doc.setProperties({title:`Этикетки заказа №${order.id}`,subject:'75 × 120 мм · одна этикетка на страницу',creator:'Sonik Orders'});
  for(let n=1;n<=order.boxes;n++){
    if(n>1)doc.addPage([75,120],'portrait');
    doc.setTextColor(0,0,0);doc.setDrawColor(0,0,0);doc.setLineWidth(.25);
    fittedText(doc,'ШОУРУМ × СКЛАД',{top:4.5,height:4,fontSize:8,bold:true});
    doc.line(5,11,70,11);
    fittedText(doc,'ЗАКАЗ',{top:15,height:4,fontSize:8});
    fittedText(doc,`№${order.id}`,{top:20,height:12,fontSize:29,minSize:13,bold:true});
    fittedText(doc,'КОРОБ',{top:36,height:4,fontSize:8});
    fittedText(doc,`${n} / ${order.boxes}`,{top:41,height:12,fontSize:29,minSize:16,bold:true});
    fittedText(doc,DESTINATIONS[order.destination]||order.destination,{top:59,height:7,fontSize:14,bold:true});
    fittedText(doc,PURPOSES[order.purpose]||order.purpose,{top:69,height:6,fontSize:11,bold:true});
    doc.line(5,78,70,78);
    fittedText(doc,'ПОЛУЧАТЕЛЬ / АДРЕС',{top:81,height:4,fontSize:7.5});
    fittedText(doc,order.recipient,{top:86,height:29,fontSize:10,minSize:7});
  }
  return doc;
}

function base64(buffer){const bytes=new Uint8Array(buffer);let binary='';for(let i=0;i<bytes.length;i+=16384)binary+=String.fromCharCode(...bytes.subarray(i,i+16384));return btoa(binary);}
function loadScript(url){return new Promise((resolve,reject)=>{
  const script=document.createElement('script');script.src=url;
  script.onload=resolve;script.onerror=()=>{script.remove();reject(Error('Не удалось загрузить PDF-модуль. Проверьте соединение и повторите.'));};
  document.head.append(script);
});}
async function loadAssets(){
  if(!assetsPromise)assetsPromise=(async()=>{
    const font=async name=>{const response=await fetch(new URL(`./fonts/${name}`,import.meta.url));if(!response.ok)throw Error('Не удалось загрузить шрифт PDF. Повторите скачивание.');return base64(await response.arrayBuffer());};
    const [regularFont,boldFont]=await Promise.all([
      font('LiberationSans-Regular.ttf'),font('LiberationSans-Bold.ttf'),
      globalThis.jspdf?.jsPDF?Promise.resolve():loadScript(new URL('./vendor/jspdf.umd.min.js',import.meta.url).href)
    ]);
    return {jsPDF:globalThis.jspdf.jsPDF,regularFont,boldFont};
  })().catch(error=>{assetsPromise=undefined;throw error;});
  return assetsPromise;
}

export async function downloadLabelsPdf(order){
  const assets=await loadAssets();
  const doc=createLabelsPdf(order,assets);
  const url=URL.createObjectURL(new Blob([doc.output('arraybuffer')],{type:'application/pdf'}));
  const link=document.createElement('a');link.href=url;link.download=`order-${order.id}-labels-75x120mm.pdf`;
  document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),60000);
}
