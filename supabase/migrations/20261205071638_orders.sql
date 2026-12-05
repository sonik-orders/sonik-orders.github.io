begin;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
create extension if not exists pgcrypto with schema extensions;
create extension if not exists supabase_vault with schema vault;

create table public.profiles (
 id uuid primary key references auth.users(id) on delete cascade,
 login text not null unique check (login ~ '^[a-z0-9][a-z0-9._-]{2,31}$'),
 name text not null check (length(name) between 1 and 80),
 role text not null check (role in ('manager','warehouse')),
 active boolean not null default true,
 created_at timestamptz not null default now()
);
create table public.orders (
 id bigint generated always as identity primary key,
 request_key uuid not null unique,
 destination text not null check (destination in ('showroom','customer')),
 purpose text not null check (purpose in ('shelf','printing','customer')),
 recipient text not null check (length(recipient) between 1 and 250),
 comment text not null default '' check (length(comment)<=2000),
 due_date date,
 status text not null default 'new' check (status in ('new','picking','partial','ready','not_found','handed','cancelled')),
 boxes integer not null default 0 check (boxes between 0 and 9999),
 partial_approved boolean not null default false,
 revision integer not null default 1,
 created_by uuid not null references public.profiles(id),
 updated_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table public.order_lines (
 id uuid primary key default gen_random_uuid(),
 order_id bigint not null references public.orders(id) on delete cascade,
 position integer not null,
 name text not null check(length(name) between 1 and 180),
 size text not null default '' check(length(size)<=30),
 request_mode text not null check(request_mode in ('exact','per_size','all_available')),
 requested_qty integer check(requested_qty between 1 and 100000),
 note text not null default '' check(length(note)<=400),
 collected_qty integer not null default 0 check(collected_qty between 0 and 4000000),
 checked boolean not null default false,
 breakdown jsonb not null default '[]'::jsonb check(jsonb_typeof(breakdown)='array'),
 pick_note text not null default '' check(length(pick_note)<=400),
 unique(order_id,position),
 check ((request_mode='all_available' and requested_qty is null) or (request_mode<>'all_available' and requested_qty is not null)),
 check (request_mode<>'exact' or length(size)>0)
);
create table public.order_events (
 id bigint generated always as identity primary key,
 order_id bigint not null references public.orders(id),
 actor uuid not null references public.profiles(id),
 kind text not null,
 details jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now()
);
create index on public.orders(status,created_at desc);
create index on public.order_lines(order_id);
create index on public.order_events(order_id,id desc);
create table private.config (key text primary key,value text,secret_id uuid);
create table private.notification_outbox (
 id bigint generated always as identity primary key,
 event_id bigint not null unique references public.order_events(id),
 order_id bigint not null references public.orders(id),
 payload jsonb not null,
 attempts integer not null default 0,
 available_at timestamptz not null default now(),
 locked_until timestamptz,
 delivered_at timestamptz,
 last_error text,
 created_at timestamptz not null default now()
);
create index on private.notification_outbox(available_at) where delivered_at is null;
alter table private.config enable row level security;
alter table private.notification_outbox enable row level security;

create function private.staff_role() returns text language plpgsql stable security definer set search_path='' as $$
declare result text;
begin
 select role into result from public.profiles where id=auth.uid() and active;
 if result is null then raise exception 'Нет доступа. Обратитесь к менеджеру.' using errcode='42501';end if;
 return result;
end $$;
create function public.is_staff() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles where id=auth.uid() and active)
$$;
revoke all on function public.is_staff() from public,anon;
grant execute on function public.is_staff() to authenticated;

alter table public.profiles enable row level security;
alter table public.orders enable row level security;
alter table public.order_lines enable row level security;
alter table public.order_events enable row level security;
create policy staff_read on public.profiles for select to authenticated using(public.is_staff());
create policy staff_read on public.orders for select to authenticated using(public.is_staff());
create policy staff_read on public.order_lines for select to authenticated using(public.is_staff());
create policy staff_read on public.order_events for select to authenticated using(public.is_staff());
revoke all on public.profiles,public.orders,public.order_lines,public.order_events from anon,authenticated;
grant select on public.profiles,public.orders,public.order_lines,public.order_events to authenticated;

create function private.new_profile() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if coalesce(new.raw_app_meta_data->>'staff_role','') not in ('manager','warehouse') then
  raise exception 'Свободная регистрация отключена. Учётную запись создаёт менеджер.';
 end if;
 insert into public.profiles(id,login,name,role) values(new.id,new.raw_app_meta_data->>'staff_login',coalesce(new.raw_app_meta_data->>'staff_name','Сотрудник'),new.raw_app_meta_data->>'staff_role');
 return new;
end $$;
create trigger provision_staff after insert on auth.users for each row execute function private.new_profile();

create function private.check_revision(p_id bigint,p_revision integer) returns public.orders language plpgsql security definer set search_path='' as $$
declare o public.orders;
begin
 select * into o from public.orders where id=p_id for update;
 if not found then raise exception 'Заказ не найден.';end if;
 if o.revision<>p_revision then raise exception 'Заказ уже изменён другим сотрудником. Обновите карточку.' using errcode='40001';end if;
 return o;
end $$;
create function private.add_event(p_order bigint,p_kind text,p_details jsonb default '{}'::jsonb,p_notify boolean default false) returns void language plpgsql security definer set search_path='' as $$
declare event_number bigint;payload jsonb;
begin
 insert into public.order_events(order_id,actor,kind,details) values(p_order,auth.uid(),p_kind,p_details) returning id into event_number;
 if p_notify then
  select to_jsonb(o)||jsonb_build_object('kind',p_kind,'lines',(select coalesce(jsonb_agg(to_jsonb(l) order by l.position),'[]'::jsonb) from public.order_lines l where l.order_id=o.id)) into payload from public.orders o where o.id=p_order;
  insert into private.notification_outbox(event_id,order_id,payload) values(event_number,p_order,payload);
 end if;
end $$;

create function private.write_lines(p_order bigint,p_lines jsonb) returns void language plpgsql security definer set search_path='' as $$
declare l jsonb;i integer:=0;mode text;qty integer;size_value text;
begin
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines) not between 1 and 100 then raise exception 'Нужно от 1 до 100 позиций.';end if;
 for l in select value from jsonb_array_elements(p_lines) loop
  i:=i+1;mode:=l->>'request_mode';size_value:=btrim(coalesce(l->>'size',''));
  if mode is null or mode not in ('exact','per_size','all_available') then raise exception 'Неверный способ заказа.';end if;
  if mode='all_available' then qty:=null;else
   if coalesce(l->>'requested_qty','') !~ '^[0-9]{1,6}$' then raise exception 'Количество должно быть целым.';end if;
   qty:=(l->>'requested_qty')::integer;
   if qty not between 1 and 100000 then raise exception 'Проверьте количество.';end if;
  end if;
  insert into public.order_lines(order_id,position,name,size,request_mode,requested_qty,note)
   values(p_order,i,btrim(l->>'name'),case when mode='exact' then size_value else '' end,mode,qty,coalesce(l->>'note',''));
 end loop;
end $$;

create function public.create_order(p_request_key uuid,p_destination text,p_purpose text,p_recipient text,p_comment text,p_due_date date,p_lines jsonb) returns bigint language plpgsql security definer set search_path='' as $$
declare order_number bigint;
begin
 if private.staff_role()<>'manager' then raise exception 'Заявки создаёт менеджер.' using errcode='42501';end if;
 -- An idempotency key prevents duplicate orders after a network retry.
 perform pg_advisory_xact_lock(hashtextextended(p_request_key::text,0));
 select id into order_number from public.orders where request_key=p_request_key;
 if found then return order_number;end if;
 insert into public.orders(request_key,destination,purpose,recipient,comment,due_date,created_by,updated_by)
 values(p_request_key,p_destination,p_purpose,btrim(p_recipient),coalesce(p_comment,''),p_due_date,auth.uid(),auth.uid()) returning id into order_number;
 perform private.write_lines(order_number,p_lines);
 perform private.add_event(order_number,'created','{}',true);
 return order_number;
end $$;

create function public.edit_order(p_id bigint,p_revision integer,p_destination text,p_purpose text,p_recipient text,p_comment text,p_due_date date,p_lines jsonb) returns void language plpgsql security definer set search_path='' as $$
declare o public.orders;before_lines jsonb;
begin
 if private.staff_role()<>'manager' then raise exception 'Заявку меняет менеджер.' using errcode='42501';end if;
 o:=private.check_revision(p_id,p_revision);
 if o.status in ('handed','cancelled') then raise exception 'Закрытый заказ нельзя изменить.';end if;
 select jsonb_agg(to_jsonb(l) order by position) into before_lines from public.order_lines l where order_id=p_id;
 delete from public.order_lines where order_id=p_id;
 perform private.write_lines(p_id,p_lines);
 update public.orders set destination=p_destination,purpose=p_purpose,recipient=btrim(p_recipient),comment=coalesce(p_comment,''),due_date=p_due_date,status='new',boxes=0,partial_approved=false,revision=revision+1,updated_by=auth.uid(),updated_at=now() where id=p_id;
 perform private.add_event(p_id,'edited',jsonb_build_object('previous_order',to_jsonb(o),'previous_lines',before_lines),true);
end $$;

create function public.set_pick(p_id bigint,p_revision integer,p_line_id uuid,p_qty integer,p_breakdown jsonb,p_note text,p_checked boolean default true) returns void language plpgsql security definer set search_path='' as $$
declare o public.orders;l public.order_lines;b jsonb;sum_qty bigint:=0;seen text[]:='{}';sz text;q integer;
begin
 if private.staff_role()<>'warehouse' then raise exception 'Результат сборки отмечает склад.' using errcode='42501';end if;
 o:=private.check_revision(p_id,p_revision);
 if o.status not in ('new','picking') then raise exception 'Сначала верните заказ в сборку.';end if;
 select * into l from public.order_lines where order_id=p_id and id=p_line_id for update;
 if not found then raise exception 'Позиция не найдена.';end if;
 if l.request_mode='exact' then
  if p_qty is null or p_qty<0 or p_qty>l.requested_qty then raise exception 'Количество вне заявки.';end if;
  sum_qty:=p_qty;p_breakdown:='[]';
 else
  if p_breakdown is null or jsonb_typeof(p_breakdown)<>'array' or jsonb_array_length(p_breakdown)>40 then raise exception 'Проверьте размеры.';end if;
  for b in select value from jsonb_array_elements(p_breakdown) loop
   sz:=upper(btrim(coalesce(b->>'size','')));
   if length(sz) not between 1 and 30 or sz=any(seen) then raise exception 'Размеры должны быть заполнены и не повторяться.';end if;
   if coalesce(b->>'qty','') !~ '^[0-9]{1,6}$' then raise exception 'Количество должно быть целым.';end if;
   q:=(b->>'qty')::integer;
   if q>100000 or (l.request_mode='per_size' and q>l.requested_qty) then raise exception 'Количество вне заявки.';end if;
   sum_qty:=sum_qty+q;seen:=array_append(seen,sz);
  end loop;
 end if;
 update public.order_lines set collected_qty=sum_qty,breakdown=p_breakdown,pick_note=coalesce(p_note,''),checked=coalesce(p_checked,false) where id=p_line_id;
 update public.orders set status='picking',partial_approved=false,revision=revision+1,updated_by=auth.uid(),updated_at=now() where id=p_id;
 perform private.add_event(p_id,'pick',jsonb_build_object('line',l.name,'size',l.size,'before',l.collected_qty,'after',sum_qty,'breakdown',p_breakdown,'note',p_note,'checked',p_checked));
end $$;

create function public.set_boxes(p_id bigint,p_revision integer,p_boxes integer) returns void language plpgsql security definer set search_path='' as $$
declare o public.orders;
begin
 if private.staff_role()<>'warehouse' then raise exception 'Короба указывает склад.' using errcode='42501';end if;
 o:=private.check_revision(p_id,p_revision);
 if o.status not in ('new','picking') then raise exception 'Сначала верните заказ в сборку.';end if;
 if p_boxes is null or p_boxes not between 0 and 9999 then raise exception 'Проверьте количество коробов.';end if;
 update public.orders set boxes=p_boxes,revision=revision+1,updated_by=auth.uid(),updated_at=now() where id=p_id;
 perform private.add_event(p_id,'boxes',jsonb_build_object('before',o.boxes,'after',p_boxes));
end $$;

create function public.order_action(p_id bigint,p_revision integer,p_action text) returns void language plpgsql security definer set search_path='' as $$
declare o public.orders;r text;result text;amount bigint;
begin
 r:=private.staff_role();o:=private.check_revision(p_id,p_revision);
 if p_action='finish' then
  if r<>'warehouse' then raise exception 'Сборку завершает склад.' using errcode='42501';end if;
  if o.status not in ('new','picking') then raise exception 'Заказ уже завершён.';end if;
  if exists(select 1 from public.order_lines where order_id=p_id and not checked) then raise exception 'Проверьте каждую позицию. Для отсутствующего товара отметьте «Нет».';end if;
  select sum(collected_qty) into amount from public.order_lines where order_id=p_id;
  if amount>0 and o.boxes=0 then raise exception 'Укажите количество коробов.';end if;
  if amount=0 then result:='not_found';
  elsif exists(select 1 from public.order_lines l where l.order_id=p_id and (l.collected_qty=0 or (l.request_mode='exact' and l.collected_qty<l.requested_qty) or (l.request_mode='per_size' and (jsonb_array_length(l.breakdown)=0 or exists(select 1 from jsonb_array_elements(l.breakdown) b where (b->>'qty')::integer<l.requested_qty))))) then result:='partial';
  else result:='ready';end if;
  update public.orders set status=result,partial_approved=false where id=p_id;
 elsif p_action='approve_partial' then
  if r<>'manager' then raise exception 'Частичную отправку подтверждает менеджер.' using errcode='42501';end if;
  if o.status<>'partial' or o.partial_approved then raise exception 'Заказ не ожидает решения.';end if;
  update public.orders set partial_approved=true where id=p_id;
 elsif p_action='handoff' then
  if r<>'warehouse' then raise exception 'Передачу отмечает склад.' using errcode='42501';end if;
  if not(o.status='ready' or (o.status='partial' and o.partial_approved)) or o.boxes=0 then raise exception 'Заказ ещё не готов к передаче.';end if;
  update public.orders set status='handed' where id=p_id;
 elsif p_action='reopen' then
  if o.status not in ('partial','ready','not_found') then raise exception 'Этот заказ нельзя вернуть в сборку.';end if;
  update public.orders set status='picking',partial_approved=false where id=p_id;
 elsif p_action='cancel' then
  if r<>'manager' then raise exception 'Отмену подтверждает менеджер.' using errcode='42501';end if;
  if o.status in ('handed','cancelled') then raise exception 'Заказ уже закрыт.';end if;
  update public.orders set status='cancelled',partial_approved=false where id=p_id;
 else raise exception 'Неизвестное действие.';end if;
 update public.orders set revision=revision+1,updated_by=auth.uid(),updated_at=now() where id=p_id;
 perform private.add_event(p_id,p_action,jsonb_build_object('before',o.status),true);
end $$;

create function public.add_order_comment(p_id bigint,p_text text) returns void language plpgsql security definer set search_path='' as $$
begin
 perform private.staff_role();
 if length(btrim(p_text)) not between 1 and 2000 then raise exception 'Комментарий: от 1 до 2000 символов.';end if;
 perform private.add_event(p_id,'comment',jsonb_build_object('text',btrim(p_text)));
end $$;

create function public.integration_status() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform private.staff_role();
 return jsonb_build_object('telegram_configured',exists(select 1 from private.config where key='telegram_bot_token' and secret_id is not null) and exists(select 1 from private.config where key='telegram_chat_id' and value<>''),'site_url',(select value from private.config where key='site_url'),'pending',(select count(*) from private.notification_outbox where delivered_at is null),'failed',(select count(*) from private.notification_outbox where delivered_at is null and attempts>=6),'last_delivered',(select max(delivered_at) from private.notification_outbox));
end $$;
create function public.configure_telegram(p_token text,p_chat_id text,p_site_url text) returns void language plpgsql security definer set search_path='' as $$
declare secret_uuid uuid;
begin
 if private.staff_role()<>'manager' then raise exception 'Настройки доступны менеджеру.' using errcode='42501';end if;
 if p_chat_id !~ '^-?[0-9]{5,20}$' or p_site_url !~ '^https://[^ /]+(/[^ ]*)?$' then raise exception 'Проверьте ID чата и адрес сайта.';end if;
 if coalesce(p_token,'')<>'' then
  if p_token !~ '^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$' then raise exception 'Проверьте токен бота.';end if;
  select secret_id into secret_uuid from private.config where key='telegram_bot_token';
  if secret_uuid is null then select vault.create_secret(p_token) into secret_uuid;else perform vault.update_secret(secret_uuid,p_token);end if;
  insert into private.config(key,secret_id) values('telegram_bot_token',secret_uuid) on conflict(key) do update set secret_id=excluded.secret_id;
 end if;
 insert into private.config(key,value) values('telegram_chat_id',p_chat_id),('site_url',rtrim(p_site_url,'/')) on conflict(key) do update set value=excluded.value;
end $$;
create function public.retry_notifications() returns void language plpgsql security definer set search_path='' as $$
begin
 if private.staff_role()<>'manager' then raise exception 'Действие доступно менеджеру.' using errcode='42501';end if;
 update private.notification_outbox set attempts=0,available_at=now(),locked_until=null where delivered_at is null and (locked_until is null or locked_until<now());
end $$;

-- Service-only functions: Edge Functions authenticate users before these calls.
create function public.service_config() returns jsonb language sql security definer set search_path='' as $$
 select coalesce(jsonb_object_agg(c.key,coalesce(v.decrypted_secret,c.value)),'{}') from private.config c left join vault.decrypted_secrets v on v.id=c.secret_id
$$;
create function public.service_claim_notifications() returns setof private.notification_outbox language sql security definer set search_path='' as $$
 update private.notification_outbox set attempts=attempts+1,locked_until=now()+interval '5 minutes'
 where id in(select id from private.notification_outbox where delivered_at is null and attempts<6 and available_at<=now() and (locked_until is null or locked_until<now()) order by id for update skip locked limit 10) returning *
$$;
create function public.service_finish_notification(p_id bigint,p_error text) returns void language sql security definer set search_path='' as $$
 update private.notification_outbox set delivered_at=case when p_error is null then now() else null end,last_error=left(p_error,200),locked_until=null,available_at=now()+least(60,power(2,attempts)::integer)*interval '1 minute' where id=p_id
$$;
create function public.service_bootstrap(p_key text) returns boolean language plpgsql security definer set search_path='' as $$
declare expected text;
begin
 perform pg_advisory_xact_lock(9173001);
 select value into expected from private.config where key='bootstrap_sha256' for update;
 if expected is null or exists(select 1 from public.profiles) or expected<>encode(extensions.digest(p_key,'sha256'),'hex') then return false;end if;
 delete from private.config where key='bootstrap_sha256';return true;
end $$;
create function public.service_set_staff_active(p_id uuid,p_active boolean,p_actor uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(9173002);
 if not exists(select 1 from public.profiles where id=p_actor and active and role='manager') then raise exception 'Нет доступа.';end if;
 if p_id=p_actor then raise exception 'Нельзя отключить собственную учётную запись.';end if;
 if not p_active and exists(select 1 from public.profiles where id=p_id and active and role='manager') and (select count(*) from public.profiles where active and role='manager')<=1 then raise exception 'Нельзя отключить последнего менеджера.';end if;
 update public.profiles set active=p_active where id=p_id;
end $$;

-- PostgreSQL grants EXECUTE to PUBLIC by default; remove it from every application function.
revoke all on all functions in schema private from public,anon,authenticated;
revoke all on function public.create_order(uuid,text,text,text,text,date,jsonb),public.edit_order(bigint,integer,text,text,text,text,date,jsonb),public.set_pick(bigint,integer,uuid,integer,jsonb,text,boolean),public.set_boxes(bigint,integer,integer),public.order_action(bigint,integer,text),public.add_order_comment(bigint,text),public.integration_status(),public.configure_telegram(text,text,text),public.retry_notifications() from public,anon;
grant execute on function public.create_order(uuid,text,text,text,text,date,jsonb),public.edit_order(bigint,integer,text,text,text,text,date,jsonb),public.set_pick(bigint,integer,uuid,integer,jsonb,text,boolean),public.set_boxes(bigint,integer,integer),public.order_action(bigint,integer,text),public.add_order_comment(bigint,text),public.integration_status(),public.configure_telegram(text,text,text),public.retry_notifications() to authenticated;
revoke all on function public.service_config(),public.service_claim_notifications(),public.service_finish_notification(bigint,text),public.service_bootstrap(text),public.service_set_staff_active(uuid,boolean,uuid) from public,anon,authenticated;
grant execute on function public.service_config(),public.service_claim_notifications(),public.service_finish_notification(bigint,text),public.service_bootstrap(text),public.service_set_staff_active(uuid,boolean,uuid) to service_role;
commit;
