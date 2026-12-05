begin;
create function private.shop_integration_status(p_shop text) returns jsonb language plpgsql security definer set search_path='' as $$
declare prefix text:=case when p_shop='padel' then 'padel_' else '' end;
begin
 if not private.is_operator() or p_shop is null or p_shop not in ('showroom','padel') then raise exception 'Нет доступа.' using errcode='42501';end if;
 return jsonb_build_object('telegram_configured',exists(select 1 from private.config where key=prefix||'telegram_bot_token' and secret_id is not null) and exists(select 1 from private.config where key=prefix||'telegram_chat_id' and value<>''),'chat_id',(select value from private.config where key=prefix||'telegram_chat_id'),'site_url',(select value from private.config where key='site_url'),'pending',(select count(*) from private.notification_outbox n join public.orders o on o.id=n.order_id where delivered_at is null and o.shop=p_shop),'failed',(select count(*) from private.notification_outbox n join public.orders o on o.id=n.order_id where delivered_at is null and attempts>=6 and o.shop=p_shop),'last_delivered',(select max(delivered_at) from private.notification_outbox n join public.orders o on o.id=n.order_id where o.shop=p_shop));
end $$;
create function public.shop_integration_status(p_shop text) returns jsonb language sql security invoker set search_path='' as $$select private.shop_integration_status(p_shop)$$;
create function private.configure_shop_telegram(p_shop text,p_token text,p_chat_id text,p_site_url text) returns void language plpgsql security definer set search_path='' as $$
declare prefix text:=case when p_shop='padel' then 'padel_' else '' end;secret_uuid uuid;
begin
 if not private.is_operator() or p_shop is null or p_shop not in ('showroom','padel') then raise exception 'Нет доступа.' using errcode='42501';end if;
 if p_chat_id is null or p_chat_id !~ '^-[0-9]{5,20}$' or p_site_url is null or p_site_url !~ '^https://[^ /]+(/[^ ]*)?$' then raise exception 'Проверьте ID группового чата и адрес сайта.';end if;
 if exists(select 1 from private.config where key=case when p_shop='padel' then 'telegram_chat_id' else 'padel_telegram_chat_id' end and value=p_chat_id) then raise exception 'У магазинов должны быть разные Telegram-чаты.';end if;
 if coalesce(p_token,'')<>'' then
  if p_token !~ '^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$' then raise exception 'Проверьте токен бота.';end if;
  select secret_id into secret_uuid from private.config where key=prefix||'telegram_bot_token';
  if secret_uuid is null then select vault.create_secret(p_token,prefix||'orders_bot') into secret_uuid;
  else perform vault.update_secret(secret_uuid,p_token);end if;
  insert into private.config(key,secret_id) values(prefix||'telegram_bot_token',secret_uuid) on conflict(key) do update set secret_id=excluded.secret_id;
 end if;
 if not exists(select 1 from private.config where key=prefix||'telegram_bot_token' and secret_id is not null) then raise exception 'Для первого подключения укажите токен бота.';end if;
 insert into private.config(key,value) values(prefix||'telegram_chat_id',p_chat_id),('site_url',p_site_url) on conflict(key) do update set value=excluded.value;
end $$;
create function public.configure_shop_telegram(p_shop text,p_token text,p_chat_id text,p_site_url text) returns void language sql security invoker set search_path='' as $$select private.configure_shop_telegram(p_shop,p_token,p_chat_id,p_site_url)$$;
create function private.retry_shop_notifications(p_shop text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not private.is_operator() or p_shop is null or p_shop not in ('showroom','padel') then raise exception 'Нет доступа.' using errcode='42501';end if;
 update private.notification_outbox n set attempts=0,available_at=now(),locked_until=null from public.orders o where o.id=n.order_id and o.shop=p_shop and delivered_at is null and (locked_until is null or locked_until<now());
end $$;
create function public.retry_shop_notifications(p_shop text) returns void language sql security invoker set search_path='' as $$select private.retry_shop_notifications(p_shop)$$;
revoke all on function private.shop_integration_status(text),public.shop_integration_status(text),private.configure_shop_telegram(text,text,text,text),public.configure_shop_telegram(text,text,text,text),private.retry_shop_notifications(text),public.retry_shop_notifications(text) from public,anon;
grant execute on function private.shop_integration_status(text),public.shop_integration_status(text),private.configure_shop_telegram(text,text,text,text),public.configure_shop_telegram(text,text,text,text),private.retry_shop_notifications(text),public.retry_shop_notifications(text) to authenticated;

create or replace function public.service_claim_notifications() returns jsonb language sql security definer set search_path='' as $$
 with claimed as (
 update private.notification_outbox set attempts=attempts+1,locked_until=now()+interval '5 minutes'
 where id in(select n.id from private.notification_outbox n join public.orders o on o.id=n.order_id where n.delivered_at is null and n.attempts<6 and n.available_at<=now() and (n.locked_until is null or n.locked_until<now()) and exists(select 1 from private.config c where c.key=(case when o.shop='padel' then 'padel_' else '' end)||'telegram_chat_id' and c.value<>'') and exists(select 1 from private.config c where c.key=(case when o.shop='padel' then 'padel_' else '' end)||'telegram_bot_token' and c.secret_id is not null) order by n.id for update of n skip locked limit 10) returning *
 ) select coalesce(jsonb_agg(to_jsonb(claimed)),'[]'::jsonb) from claimed
$$;
create or replace function private.add_event(p_order bigint,p_kind text,p_details jsonb default '{}'::jsonb,p_notify boolean default false) returns void language plpgsql security definer set search_path='' as $$
declare event_number bigint;payload jsonb;
begin
 insert into public.order_events(order_id,actor,kind,details) values(p_order,auth.uid(),p_kind,p_details) returning id into event_number;
 if p_notify and ((select shop from public.orders where id=p_order)='showroom' or (exists(select 1 from private.config where key='padel_telegram_chat_id' and value<>'') and exists(select 1 from private.config where key='padel_telegram_bot_token' and secret_id is not null))) then
  select to_jsonb(o)||jsonb_build_object('kind',p_kind,'lines',(select coalesce(jsonb_agg(to_jsonb(l) order by l.position),'[]'::jsonb) from public.order_lines l where l.order_id=o.id)) into payload from public.orders o where o.id=p_order;
  insert into private.notification_outbox(event_id,order_id,payload) values(event_number,p_order,payload);
 end if;
end $$;
commit;
