import {mkdir,readdir,copyFile,readFile,writeFile,stat} from 'node:fs/promises';
import {resolve,join} from 'node:path';
const root=resolve(import.meta.dirname,'..'),dist=join(root,'dist');
await mkdir(dist,{recursive:true});
async function copy(from,to){await mkdir(to,{recursive:true});for(const name of await readdir(from)){const a=join(from,name),b=join(to,name);if((await stat(a)).isDirectory())await copy(a,b);else await copyFile(a,b);}}
await copy(join(root,'public'),dist);
for(const name of ['domain.mjs','label-pdf.mjs','barcode.mjs'])await copyFile(join(root,'src',name),join(dist,name));
if(!(await readFile(join(dist,'vendor/supabase.js'),'utf8')).includes('supabase'))throw Error('Supabase SDK is missing.');
await writeFile(join(dist,'.nojekyll'),'');console.log('Build ready: dist/');
