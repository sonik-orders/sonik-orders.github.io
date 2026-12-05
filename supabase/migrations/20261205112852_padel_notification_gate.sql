create or replace function private.add_event(p_order bigint,p_kind text,p_details jsonb default '{}'::jsonb,p_notify boolean default false) returns void language plpgsql security definer set search_path='' as $$
declare event_number bigint;payload jsonb;
begin
 insert into public.order_events(order_id,actor,kind,details) values(p_order,auth.uid(),p_kind,p_details) returning id into event_number;
 if p_notify and (select shop from public.orders where id=p_order)='showroom' then
  select to_jsonb(o)||jsonb_build_object('kind',p_kind,'lines',(select coalesce(jsonb_agg(to_jsonb(l) order by l.position),'[]'::jsonb) from public.order_lines l where l.order_id=o.id)) into payload from public.orders o where o.id=p_order;
  insert into private.notification_outbox(event_id,order_id,payload) values(event_number,p_order,payload);
 end if;
end $$;