// Code 128 patterns and numeric/B encoding adapted from the supplied Screen2Label.
export const PATTERNS=["212222", "222122", "222221", "121223", "121322", "131222", "122213", "122312", "132212", "221213", "221312", "231212", "112232", "122132", "122231", "113222", "123122", "123221", "223211", "221132", "221231", "213212", "223112", "312131", "311222", "321122", "321221", "312212", "322112", "322211", "212123", "212321", "232121", "111323", "131123", "131321", "112313", "132113", "132311", "211313", "231113", "231311", "112133", "112331", "132131", "113123", "113321", "133121", "313121", "211331", "231131", "213113", "213311", "213131", "311123", "311321", "331121", "312113", "312311", "332111", "314111", "221411", "431111", "111224", "111422", "121124", "121421", "141122", "141221", "112214", "112412", "122114", "122411", "142112", "142211", "241211", "221114", "413111", "241112", "134111", "111242", "121142", "121241", "114212", "124112", "124211", "411212", "421112", "421211", "212141", "214121", "412121", "111143", "111341", "131141", "114113", "114311", "411113", "411311", "113141", "114131", "311141", "411131", "211412", "211214", "211232", "2331112"];
export function cleanTracking(value){return String(value??'').replace(/\s/g,'').toUpperCase();}
export function code128(value){
 const data=cleanTracking(value);
 if(!/^[A-Z0-9-]{4,40}$/.test(data))throw Error('Номер отправления: 4–40 латинских букв, цифр или дефисов.');
 const symbols=[104];let i=0;
 while(i<data.length){
  const run=data.slice(i).match(/^\d{4,}/)?.[0];
  if(run){
   let count=run.length;
   if(count%2){symbols.push(data.charCodeAt(i++)-32);count--;}
   if(i===0&&symbols.length===1)symbols[0]=105;else symbols.push(99);
   for(let end=i+count;i<end;i+=2)symbols.push(Number(data.slice(i,i+2)));
   if(i<data.length)symbols.push(100);
  }else symbols.push(data.charCodeAt(i++)-32);
 }
 symbols.push(symbols.reduce((sum,n,i)=>sum+(i?i*n:n),0)%103,106);
 const bars=symbols.flatMap(s=>[...PATTERNS[s]].map(Number));
 const modules=bars.reduce((s,n)=>s+n,0)+20;
 if(65/modules<.25)throw Error('Номер слишком длинный для читаемого штрихкода 75 мм. Проверьте номер.');
 return {data,symbols,bars,modules};
}
export function barcodeSvg(value){
 const b=code128(value);let x=10;
 const bars=b.bars.map((width,i)=>{const rect=i%2?'':`<rect x="${x}" y="0" width="${width}" height="70"/>`;x+=width;return rect;}).join('');
 return `<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-label="Штрихкод ${b.data}" viewBox="0 0 ${b.modules} 70" preserveAspectRatio="none"><rect width="100%" height="100%" fill="white"/><g fill="black">${bars}</g></svg>`;
}
