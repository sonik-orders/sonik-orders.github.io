-- All fixtures, profile changes, stock and order transitions are rolled back.
begin;
create temp table padel_test_ctx as select
 (select id from public.profiles where role='manager' and active order by created_at limit 1) manager_id,
 (select id from public.profiles where role='warehouse' and active order by created_at limit 1) warehouse_id,
 gen_random_uuid() product_id,gen_random_uuid() unknown_id;
grant select on padel_test_ctx to authenticated;
update public.profiles set shop_access='padel' where id=(select manager_id from padel_test_ctx);
insert into public.products(id,name,on_hand) select product_id,'[ROLLBACK TEST] Stock',100 from padel_test_ctx;
insert into public.products(id,name) select unknown_id,'[ROLLBACK TEST] Unknown' from padel_test_ctx;
set local role authenticated;
do $$
declare c record;num bigint;num2 bigint;line_id uuid;rev integer;key uuid:=gen_random_uuid();stock_key uuid:=gen_random_uuid();denied boolean;data jsonb;
begin
 select * into c from padel_test_ctx;
 if c.manager_id is null or c.warehouse_id is null then raise exception 'Fixture staff missing';end if;
 perform set_config('request.jwt.claim.sub',c.manager_id::text,true);
 data:='{"shop":"padel","destination":"customer","purpose":"customer","recipient":"TEST — DO NOT SHIP","carrier":"sdek","tracking":"103 000 00001","marketplace":"avito"}'::jsonb;
 num:=public.save_shop_order(key,null,null,data,jsonb_build_array(jsonb_build_object('product_id',c.product_id,'name','forged name','size','M','request_mode','exact','requested_qty',51)));
 if public.save_shop_order(key,null,null,data,'[]')<>num then raise exception 'Duplicate order on retry';end if;
 if (select name from public.order_lines where order_id=num)<>'[ROLLBACK TEST] Stock' then raise exception 'Catalog name spoofed';end if;
 if (select tracking from public.orders where id=num)<>'10300000001' then raise exception 'Tracking normalization failed';end if;
 if (select reserved from public.inventory where id=c.product_id)<>51 or (select available from public.inventory where id=c.product_id)<>49 then raise exception 'Initial reservation wrong';end if;
 if exists(select 1 from public.orders where shop='showroom') then raise exception 'RLS leaked showroom';end if;
 denied:=false;begin perform public.create_order(gen_random_uuid(),'showroom','shelf','TEST','',null,'[]');exception when insufficient_privilege then denied:=true;end;if not denied then raise exception 'Scoped manager created showroom order';end if;
 denied:=false;begin perform public.adjust_stock(gen_random_uuid(),c.product_id,1,'count',200,'TEST');exception when insufficient_privilege then denied:=true;end;if not denied then raise exception 'Manager changed stock';end if;
 denied:=false;begin update public.products set on_hand=999 where id=c.product_id;exception when insufficient_privilege then denied:=true;end;if not denied then raise exception 'Direct stock update allowed';end if;
 select id into line_id from public.order_lines where order_id=num;
 perform set_config('request.jwt.claim.sub',c.warehouse_id::text,true);
 perform public.set_pick(num,1,line_id,50,'[]','TEST',true);
 select revision into rev from public.orders where id=num;
 perform public.set_boxes(num,rev,2);
 select revision into rev from public.orders where id=num;
 perform public.order_action(num,rev,'finish');
 if (select status from public.orders where id=num)<>'partial' then raise exception 'Partial assembly failed';end if;
 if (select reserved from public.inventory where id=c.product_id)<>50 then raise exception 'Partial reserve not released';end if;
 select revision into rev from public.orders where id=num;
 denied:=false;begin perform public.order_action(num,rev,'handoff');exception when raise_exception then denied:=true;end;if not denied then raise exception 'Unapproved partial shipped';end if;
 perform set_config('request.jwt.claim.sub',c.manager_id::text,true);
 perform public.order_action(num,rev,'approve_partial');
 perform set_config('request.jwt.claim.sub',c.warehouse_id::text,true);
 select revision into rev from public.orders where id=num;
 perform public.order_action(num,rev,'handoff');
 if (select on_hand from public.products where id=c.product_id)<>50 or (select reserved from public.inventory where id=c.product_id)<>0 then raise exception 'Shipment stock incorrect';end if;
 if (select count(*) from public.stock_movements where order_id=num)<>1 then raise exception 'Shipment ledger incorrect';end if;
 denied:=false;begin perform public.order_action(num,rev,'handoff');exception when serialization_failure then denied:=true;end;if not denied then raise exception 'Stale handoff accepted';end if;
 if (select on_hand from public.products where id=c.product_id)<>50 then raise exception 'Double deduction';end if;
 select revision into rev from public.products where id=c.product_id;
 perform public.adjust_stock(stock_key,c.product_id,rev,'receive',24,'TEST receipt');
 perform public.adjust_stock(stock_key,c.product_id,rev,'receive',24,'TEST receipt');
 if (select on_hand from public.products where id=c.product_id)<>74 then raise exception 'Receipt double counted';end if;
 denied:=false;begin perform public.adjust_stock(gen_random_uuid(),c.product_id,rev,'receive',24,'TEST stale');exception when serialization_failure then denied:=true;end;if not denied then raise exception 'Stale count accepted';end if;
 perform set_config('request.jwt.claim.sub',c.manager_id::text,true);
 num2:=public.save_shop_order(gen_random_uuid(),null,null,data,jsonb_build_array(jsonb_build_object('product_id',c.product_id,'request_mode','exact','requested_qty',24)));
 select revision into rev from public.orders where id=num2;
 perform public.order_action(num2,rev,'cancel');
 if (select reserved from public.inventory where id=c.product_id)<>0 or (select on_hand from public.products where id=c.product_id)<>74 then raise exception 'Cancellation stock wrong';end if;
 denied:=false;begin perform public.shop_integration_status('showroom');exception when insufficient_privilege then denied:=true;end;if not denied then raise exception 'Scoped manager saw integration config';end if;
 -- Unknown inventory remains unknown and cannot be shipped before initial count.
 num2:=public.save_shop_order(gen_random_uuid(),null,null,data,jsonb_build_array(jsonb_build_object('product_id',c.unknown_id,'request_mode','exact','requested_qty',1)));
 select id into line_id from public.order_lines where order_id=num2;
 perform set_config('request.jwt.claim.sub',c.warehouse_id::text,true);
 perform public.set_pick(num2,1,line_id,1,'[]','',true);
 select revision into rev from public.orders where id=num2;perform public.set_boxes(num2,rev,1);
 select revision into rev from public.orders where id=num2;perform public.order_action(num2,rev,'finish');
 select revision into rev from public.orders where id=num2;
 denied:=false;begin perform public.order_action(num2,rev,'handoff');exception when raise_exception then denied:=true;end;if not denied then raise exception 'Unknown inventory shipped';end if;
 if (select on_hand from public.products where id=c.unknown_id) is not null then raise exception 'Invented initial stock';end if;
 -- An uncounted, missing line with zero picked must not block other goods.
 perform public.order_action(num2,rev,'reopen');
 select revision into rev from public.orders where id=num2;
 perform public.set_pick(num2,rev,line_id,0,'[]','missing',true);
 select revision into rev from public.orders where id=num2;perform public.order_action(num2,rev,'finish');
 if (select status from public.orders where id=num2)<>'not_found' then raise exception 'Zero collection classification';end if;

 select revision into rev from public.products where id=c.product_id;
 denied:=false;begin perform public.adjust_stock(gen_random_uuid(),c.product_id,rev,'writeoff',75,'TEST');exception when raise_exception then denied:=true;end;if not denied then raise exception 'Negative stock allowed';end if;
end $$;
reset role;
set local role anon;
do $$declare denied boolean:=false;begin
 begin perform public.shop_integration_status('padel');exception when insufficient_privilege then denied:=true;end;
 if not denied then raise exception 'Anonymous RPC access';end if;
end $$;
reset role;
select 'PASS: RLS, catalog, reservations, partial approval, atomic shipment, retry, stale revisions, cancellation, unknown and negative inventory' result;
rollback;
