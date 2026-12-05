-- Runs inside a rolled-back transaction. Uses synthetic staff accounts only.
begin;
insert into auth.users(id,email,raw_app_meta_data) values
 ('01000000-0000-0000-0000-000000000001','sql-manager@showroom.invalid','{"staff_role":"manager","staff_login":"sql_manager","staff_name":"SQL test manager"}'),
 ('01000000-0000-0000-0000-000000000002','sql-warehouse@showroom.invalid','{"staff_role":"warehouse","staff_login":"sql_warehouse","staff_name":"SQL test warehouse"}');
create temp table test_order(id bigint);
grant all on test_order to authenticated;
select set_config('request.jwt.claim.sub','01000000-0000-0000-0000-000000000001',true);
set local role authenticated;
insert into test_order select public.create_order('01000000-0000-0000-0000-000000000011','showroom','printing','ТЕСТ: не отгружать','SQL test',null,'[{"name":"Штаны","size":"M","request_mode":"exact","requested_qty":6}]');
do $$declare o public.orders;begin
 select * into o from public.orders where id=(select id from test_order);
 if o.status<>'new' then raise exception 'FAIL: create status';end if;
 if public.create_order('01000000-0000-0000-0000-000000000011','showroom','printing','duplicate','',null,'[]')<>o.id then raise exception 'FAIL: idempotency';end if;
 begin perform public.set_pick(o.id,o.revision,(select id from public.order_lines where order_id=o.id),5,'[]','',true);raise exception 'FAIL: manager can pick';exception when insufficient_privilege then null;end;
 if has_table_privilege('authenticated','public.orders','UPDATE') or has_table_privilege('authenticated','public.profiles','UPDATE') then raise exception 'FAIL: direct writes';end if;
 if has_function_privilege('authenticated','public.service_config()','EXECUTE') then raise exception 'FAIL: secret function exposed';end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub','01000000-0000-0000-0000-000000000002',true);
set local role authenticated;
do $$declare o public.orders;l uuid;begin
 select * into o from public.orders where id=(select id from test_order);select id into l from public.order_lines where order_id=o.id;
 begin perform public.create_order(gen_random_uuid(),'showroom','shelf','bad','',null,'[]');raise exception 'FAIL: warehouse can create';exception when insufficient_privilege then null;end;
 begin perform public.order_action(o.id,o.revision,'finish');raise exception 'FAIL: finish unchecked';exception when others then if sqlerrm='FAIL: finish unchecked' then raise;end if;end;
 perform public.set_pick(o.id,o.revision,l,5,'[]','Одной нет',true);
 begin perform public.set_boxes(o.id,o.revision,1);raise exception 'FAIL: stale revision accepted';exception when serialization_failure then null;end;
 select * into o from public.orders where id=o.id;
 begin perform public.order_action(o.id,o.revision,'finish');raise exception 'FAIL: finish without boxes';exception when others then if sqlerrm='FAIL: finish without boxes' then raise;end if;end;
 perform public.set_boxes(o.id,o.revision,1);select * into o from public.orders where id=o.id;
 perform public.order_action(o.id,o.revision,'finish');select * into o from public.orders where id=o.id;
 if o.status<>'partial' then raise exception 'FAIL: partial status';end if;
 begin perform public.order_action(o.id,o.revision,'handoff');raise exception 'FAIL: unapproved shipment';exception when others then if sqlerrm='FAIL: unapproved shipment' then raise;end if;end;
 begin perform public.order_action(o.id,o.revision,'approve_partial');raise exception 'FAIL: warehouse approves';exception when insufficient_privilege then null;end;
end $$;
reset role;
select set_config('request.jwt.claim.sub','01000000-0000-0000-0000-000000000001',true);
set local role authenticated;
do $$declare o public.orders;begin
 select * into o from public.orders where id=(select id from test_order);perform public.order_action(o.id,o.revision,'approve_partial');
end $$;
reset role;
select set_config('request.jwt.claim.sub','01000000-0000-0000-0000-000000000002',true);
set local role authenticated;
do $$declare o public.orders;begin
 select * into o from public.orders where id=(select id from test_order);perform public.order_action(o.id,o.revision,'handoff');select * into o from public.orders where id=o.id;
 if o.status<>'handed' then raise exception 'FAIL: handoff';end if;
 begin perform public.set_pick(o.id,o.revision,(select id from public.order_lines where order_id=o.id),6,'[]','',true);raise exception 'FAIL: changed closed order';exception when others then if sqlerrm='FAIL: changed closed order' then raise;end if;end;
 if not exists(select 1 from public.order_events where order_id=o.id and kind='approve_partial') then raise exception 'FAIL: missing audit';end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub','01000000-0000-0000-0000-000000000099',true);
set local role authenticated;
do $$begin if exists(select 1 from public.orders) then raise exception 'FAIL: non-staff can read';end if;end $$;
reset role;
do $$begin
 if has_table_privilege('anon','public.orders','SELECT') or has_function_privilege('anon','public.create_order(uuid,text,text,text,text,date,jsonb)','EXECUTE') then raise exception 'FAIL: anonymous access';end if;
end $$;
select 'PASS: role separation, RLS, idempotency, revisions, partial assembly, boxes, approval, handoff and audit' as result;
rollback;
