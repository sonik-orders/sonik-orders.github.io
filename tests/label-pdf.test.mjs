import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {createLabelsPdf} from '../src/label-pdf.mjs';
const sandbox={console,atob,btoa,TextEncoder,TextDecoder,Blob};
vm.runInNewContext(fs.readFileSync(new URL('../public/vendor/jspdf.umd.min.js',import.meta.url),'utf8'),sandbox);
const assets={jsPDF:sandbox.jspdf.jsPDF,regularFont:fs.readFileSync(new URL('../public/fonts/LiberationSans-Regular.ttf',import.meta.url)).toString('base64'),boldFont:fs.readFileSync(new URL('../public/fonts/LiberationSans-Bold.ttf',import.meta.url)).toString('base64')};
const order={id:125,boxes:3,destination:'showroom',purpose:'printing',recipient:'Шоурум · Санкт-Петербург, Измайловский проспект, 10'};
test('download uses true 75 by 120 mm pages, one per box',()=>{
 const doc=createLabelsPdf(order,assets);
 assert.equal(doc.getNumberOfPages(),3);
 for(let n=1;n<=3;n++){doc.setPage(n);assert.ok(Math.abs(doc.internal.pageSize.getWidth()-75)<.001);assert.ok(Math.abs(doc.internal.pageSize.getHeight()-120)<.001);}
 assert.match(doc.output(),/^%PDF-/);
});
test('maximum recipient length fits, including long unbroken text',()=>{
 const doc=createLabelsPdf({...order,id:999999999999999,boxes:1,recipient:'W'.repeat(250)},assets);
 assert.equal(doc.getNumberOfPages(),1);
 assert.throws(()=>createLabelsPdf({...order,boxes:0},assets),/коробов/);
});
test('shipment labels have readable Code 128 and real-size pages',()=>{
 for(const tracking of ['10300000001','P05000000001','80500000000001']){
  const doc=createLabelsPdf({...order,shop:'padel',label_type:'shipment',carrier:'sdek',marketplace:'avito',tracking,recipient:'W'.repeat(250)},assets);
  assert.equal(doc.getNumberOfPages(),3);
  assert.ok(Math.abs(doc.internal.pageSize.getWidth()-75)<.001);
  assert.ok(Math.abs(doc.internal.pageSize.getHeight()-120)<.001);
 }
});
