begin;
alter table public.profiles add column shop_access text not null default 'all' check(shop_access in ('all','showroom','padel'));
alter table public.orders add column shop text not null default 'showroom' check(shop in ('showroom','padel'));
alter table public.orders add column carrier text not null default '' check(carrier in ('','sdek','fivepost','yandex','post','boxberry','pickup','other'));
alter table public.orders add column tracking text not null default '' check(tracking='' or tracking ~ '^[A-Z0-9-]{4,40}$');
alter table public.orders add column marketplace text not null default '' check(marketplace in ('','avito'));
create index orders_shop_status on public.orders(shop,status,id desc);

create table public.products(
 id uuid primary key default gen_random_uuid(),
 shop text not null default 'padel' check(shop='padel'),
 name text not null unique check(length(btrim(name)) between 1 and 180),
 hint text not null default '' check(length(hint)<=400),
 active boolean not null default true,
 on_hand integer check(on_hand between 0 and 10000000),
 revision integer not null default 1,
 counted_at timestamptz
);
alter table public.order_lines add column product_id uuid references public.products(id);
create index order_lines_product on public.order_lines(product_id);
create unique index order_unique_product on public.order_lines(order_id,product_id) where product_id is not null;
create table public.stock_movements(
 id bigint generated always as identity primary key,
 request_key uuid unique,
 product_id uuid not null references public.products(id),
 order_id bigint references public.orders(id),
 kind text not null check(kind in ('count','receive','return','writeoff','shipment')),
 before_qty integer,
 delta integer not null,
 after_qty integer not null check(after_qty>=0),
 reason text not null check(length(reason) between 1 and 400),
 actor uuid not null references public.profiles(id),
 created_at timestamptz not null default now()
);
create index stock_movements_product on public.stock_movements(product_id,id desc);
create index stock_movements_order on public.stock_movements(order_id);
create index stock_movements_actor on public.stock_movements(actor);
create unique index stock_shipment_once on public.stock_movements(order_id,product_id) where kind='shipment';
alter table public.products enable row level security;
alter table public.stock_movements enable row level security;
revoke all on public.products,public.stock_movements from public,anon,authenticated;
grant select on public.products,public.stock_movements to authenticated;

-- Authorization uses the current database profile, never editable JWT metadata.
create function private.has_shop(p_shop text) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles where id=auth.uid() and active and (role='warehouse' or shop_access='all' or shop_access=p_shop))
$$;
create function private.is_operator() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles where id=auth.uid() and active and role='manager' and shop_access='all')
$$;
create function private.assert_shop(p_shop text) returns void language plpgsql stable security definer set search_path='' as $$
begin
 if p_shop is null or p_shop not in ('showroom','padel') or not private.has_shop(p_shop) then raise exception 'Нет доступа к этому магазину.' using errcode='42501';end if;
end $$;
revoke all on function private.has_shop(text),private.is_operator(),private.assert_shop(text) from public,anon,authenticated;
grant execute on function private.has_shop(text),private.is_operator() to authenticated;
drop policy staff_read on public.orders;
drop policy staff_read on public.order_lines;
drop policy staff_read on public.order_events;
drop policy staff_read on public.profiles;
create policy shop_read on public.orders for select to authenticated using(private.has_shop(shop));
create policy shop_read on public.order_lines for select to authenticated using(exists(select 1 from public.orders o where o.id=order_id));
create policy shop_read on public.order_events for select to authenticated using(exists(select 1 from public.orders o where o.id=order_id));
create policy profile_read on public.profiles for select to authenticated using((select private.is_operator()) or id=(select auth.uid()) or (role='warehouse' and (select private.is_staff())));
create policy shop_read on public.products for select to authenticated using(private.has_shop(shop));
create policy shop_read on public.stock_movements for select to authenticated using(private.has_shop('padel'));

create or replace function private.check_revision(p_id bigint,p_revision integer) returns public.orders language plpgsql security definer set search_path='' as $$
declare o public.orders;
begin
 select * into o from public.orders where id=p_id for update;
 if not found then raise exception 'Заказ не найден.';end if;
 perform private.assert_shop(o.shop);
 if p_revision is null or o.revision<>p_revision then raise exception 'Заказ уже изменён другим сотрудником. Обновите карточку.' using errcode='40001';end if;
 return o;
end $$;

create or replace function private.write_lines(p_order bigint,p_lines jsonb) returns void language plpgsql security definer set search_path='' as $$
declare l jsonb;i integer:=0;mode text;qty integer;sz text;shop_value text;p public.products;
begin
 select shop into shop_value from public.orders where id=p_order;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines) not between 1 and 100 then raise exception 'Нужно от 1 до 100 позиций.';end if;
 for l in select value from jsonb_array_elements(p_lines) loop
  i:=i+1;mode:=l->>'request_mode';sz:=btrim(coalesce(l->>'size',''));
  if shop_value='padel' then
   select * into p from public.products where id=(l->>'product_id')::uuid and active;
   if not found then raise exception 'Выберите активный товар из справочника.';end if;
   if mode is distinct from 'exact' then raise exception 'Мячи заказываются точным количеством тубусов.';end if;
   sz:='тубус';
  elsif l->>'product_id' is not null then raise exception 'Товар относится к другому магазину.';end if;
  if mode is null or mode not in ('exact','per_size','all_available') then raise exception 'Неверный способ заказа.';end if;
  if mode='all_available' then qty:=null;else
   if coalesce(l->>'requested_qty','') !~ '^[0-9]{1,6}$' then raise exception 'Количество должно быть целым.';end if;
   qty:=(l->>'requested_qty')::integer;
   if qty not between 1 and 100000 then raise exception 'Проверьте количество.';end if;
  end if;
  insert into public.order_lines(order_id,position,product_id,name,size,request_mode,requested_qty,note)
  values(p_order,i,case when shop_value='padel' then p.id else null end,case when shop_value='padel' then p.name else btrim(l->>'name') end,case when mode='exact' then sz else '' end,mode,qty,coalesce(l->>'note',''));
 end loop;
end $$;

create function private.save_shop_order(p_request_key uuid,p_id bigint,p_revision integer,p_data jsonb,p_lines jsonb) returns bigint language plpgsql security definer set search_path='' as $$
declare o public.orders;num bigint;old_lines jsonb;shop_value text:=p_data->>'shop';track text:=upper(regexp_replace(coalesce(p_data->>'tracking',''),'\s','','g'));
begin
 if private.staff_role()<>'manager' then raise exception 'Заявки создаёт менеджер.' using errcode='42501';end if;
 perform private.assert_shop(shop_value);
 if shop_value='padel' and (coalesce(p_data->>'carrier','')='' or ((p_data->>'carrier')<>'pickup' and track='')) then raise exception 'Для отправления выберите службу и укажите номер.';end if;
 if p_id is null then
  if p_request_key is null then raise exception 'Не указан ключ заявки.';end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request_key::text,0));
  select * into o from public.orders where request_key=p_request_key;
  if found then perform private.assert_shop(o.shop);return o.id;end if;
  insert into public.orders(request_key,shop,destination,purpose,recipient,comment,due_date,carrier,tracking,marketplace,created_by,updated_by)
  values(p_request_key,shop_value,p_data->>'destination',p_data->>'purpose',btrim(p_data->>'recipient'),coalesce(p_data->>'comment',''),nullif(p_data->>'due_date','')::date,coalesce(p_data->>'carrier',''),track,coalesce(p_data->>'marketplace',''),auth.uid(),auth.uid()) returning id into num;
 else
  o:=private.check_revision(p_id,p_revision);num:=p_id;
  if o.shop<>shop_value then raise exception 'Магазин существующего заказа нельзя менять.';end if;
  if o.status in ('handed','cancelled') then raise exception 'Закрытый заказ нельзя изменить.';end if;
  select jsonb_agg(to_jsonb(l) order by position) into old_lines from public.order_lines l where order_id=p_id;
  delete from public.order_lines where order_id=p_id;
  update public.orders set destination=p_data->>'destination',purpose=p_data->>'purpose',recipient=btrim(p_data->>'recipient'),comment=coalesce(p_data->>'comment',''),due_date=nullif(p_data->>'due_date','')::date,carrier=coalesce(p_data->>'carrier',''),tracking=track,marketplace=coalesce(p_data->>'marketplace',''),status='new',boxes=0,partial_approved=false,revision=revision+1,updated_by=auth.uid(),updated_at=now() where id=num;
 end if;
 perform private.write_lines(num,p_lines);
 perform private.add_event(num,case when p_id is null then 'created' else 'edited' end,jsonb_build_object('previous_order',to_jsonb(o),'previous_lines',old_lines),true);
 return num;
end $$;
create function public.save_shop_order(p_request_key uuid,p_id bigint,p_revision integer,p_data jsonb,p_lines jsonb) returns bigint language sql security invoker set search_path='' as $$select private.save_shop_order(p_request_key,p_id,p_revision,p_data,p_lines)$$;
revoke all on function private.save_shop_order(uuid,bigint,integer,jsonb,jsonb),public.save_shop_order(uuid,bigint,integer,jsonb,jsonb) from public,anon;
grant execute on function private.save_shop_order(uuid,bigint,integer,jsonb,jsonb),public.save_shop_order(uuid,bigint,integer,jsonb,jsonb) to authenticated;

-- A shipment and its stock entries are one transaction; product locks are ordered.
create function private.ship_stock() returns trigger language plpgsql security definer set search_path='' as $$
declare l record;p public.products;
begin
 if new.status='handed' and old.status<>'handed' and new.shop='padel' then
  perform private.assert_shop(new.shop);
  if new.carrier='' or (new.carrier<>'pickup' and new.tracking='') then raise exception 'Заполните службу и номер отправления.';end if;
  for l in select product_id,sum(collected_qty)::integer qty from public.order_lines where order_id=new.id group by product_id order by product_id loop
   select * into p from public.products where id=l.product_id for update;
   if not found then raise exception 'В заказе отсутствует товар справочника.';end if;
   if p.on_hand is null then raise exception 'Сначала внесите начальный остаток: %',p.name;end if;
   if p.on_hand<l.qty then raise exception 'Недостаточно остатка: %. В наличии % туб.',p.name,p.on_hand;end if;
   if l.qty>0 then
    update public.products set on_hand=on_hand-l.qty,revision=revision+1 where id=p.id;
    insert into public.stock_movements(product_id,order_id,kind,before_qty,delta,after_qty,reason,actor) values(p.id,new.id,'shipment',p.on_hand,-l.qty,p.on_hand-l.qty,'Передан заказ №'||new.id,auth.uid());
   end if;
  end loop;
 end if;
 return new;
end $$;
create trigger stock_on_handoff before update of status on public.orders for each row execute function private.ship_stock();
revoke all on function private.ship_stock() from public,anon,authenticated;

create function private.adjust_stock(p_request_key uuid,p_product uuid,p_revision integer,p_kind text,p_qty integer,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare p public.products;next_qty integer;movement public.stock_movements;
begin
 if private.staff_role()<>'warehouse' then raise exception 'Остатки меняет склад.' using errcode='42501';end if;
 perform private.assert_shop('padel');
 if p_request_key is null then raise exception 'Не указан ключ операции.';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_request_key::text,0));
 select * into movement from public.stock_movements where request_key=p_request_key;
 if found then
  if movement.product_id<>p_product or movement.actor<>auth.uid() then raise exception 'Ключ операции уже использован.';end if;
  return;
 end if;
 select * into p from public.products where id=p_product for update;
 if not found then raise exception 'Товар не найден.';end if;
 if p_revision is null or p.revision<>p_revision then raise exception 'Остаток изменён другим сотрудником. Обновите данные.' using errcode='40001';end if;
 if p_kind is null or p_kind not in ('count','receive','return','writeoff') or p_qty is null or p_qty not between 0 and 10000000 or length(btrim(coalesce(p_reason,''))) not between 1 and 400 then raise exception 'Проверьте операцию, количество и причину.';end if;
 if p.on_hand is null and p_kind<>'count' then raise exception 'Сначала укажите начальный остаток.';end if;
 next_qty:=case when p_kind='count' then p_qty when p_kind='writeoff' then p.on_hand-p_qty else p.on_hand+p_qty end;
 if next_qty<0 or next_qty>10000000 then raise exception 'Остаток не может быть отрицательным или больше 10 000 000.';end if;
 update public.products set on_hand=next_qty,revision=revision+1,counted_at=case when p_kind='count' then now() else counted_at end where id=p.id;
 insert into public.stock_movements(request_key,product_id,kind,before_qty,delta,after_qty,reason,actor) values(p_request_key,p.id,p_kind,p.on_hand,next_qty-coalesce(p.on_hand,0),next_qty,btrim(p_reason),auth.uid());
end $$;
create function public.adjust_stock(p_request_key uuid,p_product uuid,p_revision integer,p_kind text,p_qty integer,p_reason text) returns void language sql security invoker set search_path='' as $$select private.adjust_stock(p_request_key,p_product,p_revision,p_kind,p_qty,p_reason)$$;
revoke all on function private.adjust_stock(uuid,uuid,integer,text,integer,text),public.adjust_stock(uuid,uuid,integer,text,integer,text) from public,anon;
grant execute on function private.adjust_stock(uuid,uuid,integer,text,integer,text),public.adjust_stock(uuid,uuid,integer,text,integer,text) to authenticated;

create view public.inventory with(security_invoker=true) as
 select p.*,coalesce(r.reserved,0)::integer reserved,p.on_hand-coalesce(r.reserved,0)::integer available from public.products p left join (
 select l.product_id,sum(case when o.status in ('new','picking') then l.requested_qty else l.collected_qty end) reserved
 from public.order_lines l join public.orders o on o.id=l.order_id where o.shop='padel' and o.status in ('new','picking','ready','partial') group by l.product_id
 ) r on r.product_id=p.id;
revoke all on public.inventory from public,anon,authenticated;
grant select on public.inventory to authenticated;

create function private.save_product(p_id uuid,p_name text,p_hint text,p_active boolean) returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid;
begin
 if private.staff_role()<>'manager' then raise exception 'Справочник меняет менеджер.' using errcode='42501';end if;
 perform private.assert_shop('padel');
 if p_id is null then insert into public.products(name,hint,active) values(btrim(p_name),coalesce(p_hint,''),coalesce(p_active,true)) returning id into result;
 else update public.products set name=btrim(p_name),hint=coalesce(p_hint,''),active=coalesce(p_active,true) where id=p_id returning id into result;
 if not found then raise exception 'Товар не найден.';end if;end if;
 return result;
end $$;
create function public.save_product(p_id uuid,p_name text,p_hint text,p_active boolean) returns uuid language sql security invoker set search_path='' as $$select private.save_product(p_id,p_name,p_hint,p_active)$$;
revoke all on function private.save_product(uuid,text,text,boolean),public.save_product(uuid,text,text,boolean) from public,anon;
grant execute on function private.save_product(uuid,text,text,boolean),public.save_product(uuid,text,text,boolean) to authenticated;

insert into public.products(name,hint,active) values
 ('7/6 Pro 3B · теннис · 033','Серый / тёмно-серый / чёрный тубус. НЕ PADEL. В чате — один артикул 033.',true),
 ('7/6 Padel Pro · падел · 029','Белый / светло-серый тубус, артикул 029.',true),
 ('7/6 Padel Tour · падел','Чёрный тубус, по переписке от 27.11.',true),
 ('7/6 Championship · теннис','Красный тубус. В чате также Champ / chsmpionship.',true),
 ('7/6 · детские теннисные мячи','В чате без точной модели и стадии. Уточните маркировку перед заказом.',true),
 ('Roki Padel','В чате отправляли по одному тубусу. Уточните маркировку на складе.',true),
 ('Орбита','В чате без точной модели. Уточните вид мячей на упаковке.',true),
 ('Neva Sport · падел','Жёлтые тубусы. В чате также «Нева».',true),
 ('7/6 Padel Champ · уточнить','Одно упоминание 26.11. Не объединено с теннисным Championship. Активируйте после проверки.',false);
create or replace function private.create_order(p_request_key uuid,p_destination text,p_purpose text,p_recipient text,p_comment text,p_due_date date,p_lines jsonb) returns bigint language plpgsql security definer set search_path='' as $$
declare order_number bigint;
begin
 if private.staff_role()<>'manager' then raise exception 'Заявки создаёт менеджер.' using errcode='42501';end if;
 perform private.assert_shop('showroom');
 -- An idempotency key prevents duplicate orders after a network retry.
 perform pg_advisory_xact_lock(hashtextextended(p_request_key::text,0));
 select id into order_number from public.orders where request_key=p_request_key;
 if found then perform private.assert_shop((select shop from public.orders where id=order_number));return order_number;end if;
 insert into public.orders(request_key,destination,purpose,recipient,comment,due_date,created_by,updated_by)
 values(p_request_key,p_destination,p_purpose,btrim(p_recipient),coalesce(p_comment,''),p_due_date,auth.uid(),auth.uid()) returning id into order_number;
 perform private.write_lines(order_number,p_lines);
 perform private.add_event(order_number,'created','{}',true);
 return order_number;
end $$;create or replace function private.edit_order(p_id bigint,p_revision integer,p_destination text,p_purpose text,p_recipient text,p_comment text,p_due_date date,p_lines jsonb) returns void language plpgsql security definer set search_path='' as $$
declare o public.orders;before_lines jsonb;
begin
 if private.staff_role()<>'manager' then raise exception 'Заявку меняет менеджер.' using errcode='42501';end if;
 o:=private.check_revision(p_id,p_revision);
 if o.shop<>'showroom' then raise exception 'Обновите страницу для изменения заказа магазина.';end if;
 if o.status in ('handed','cancelled') then raise exception 'Закрытый заказ нельзя изменить.';end if;
 select jsonb_agg(to_jsonb(l) order by position) into before_lines from public.order_lines l where order_id=p_id;
 delete from public.order_lines where order_id=p_id;
 perform private.write_lines(p_id,p_lines);
 update public.orders set destination=p_destination,purpose=p_purpose,recipient=btrim(p_recipient),comment=coalesce(p_comment,''),due_date=p_due_date,status='new',boxes=0,partial_approved=false,revision=revision+1,updated_by=auth.uid(),updated_at=now() where id=p_id;
 perform private.add_event(p_id,'edited',jsonb_build_object('previous_order',to_jsonb(o),'previous_lines',before_lines),true);
end $$;create or replace function private.add_order_comment(p_id bigint,p_text text) returns void language plpgsql security definer set search_path='' as $$
begin
 perform private.staff_role();perform private.assert_shop((select shop from public.orders where id=p_id));
 if length(btrim(p_text)) not between 1 and 2000 then raise exception 'Комментарий: от 1 до 2000 символов.';end if;
 perform private.add_event(p_id,'comment',jsonb_build_object('text',btrim(p_text)));
end $$;
create or replace function public.integration_status() returns jsonb language plpgsql security invoker set search_path='' as $$
begin
 if not private.is_operator() then raise exception 'Настройки доступны управляющему.' using errcode='42501';end if;
 return private.integration_status();
end $$;

create or replace function public.configure_telegram(p_token text,p_chat_id text,p_site_url text) returns void language plpgsql security invoker set search_path='' as $$
begin
 if not private.is_operator() then raise exception 'Настройки доступны управляющему.' using errcode='42501';end if;
 perform private.configure_telegram(p_token,p_chat_id,p_site_url);
end $$;

create or replace function public.retry_notifications() returns void language plpgsql security invoker set search_path='' as $$
begin
 if not private.is_operator() then raise exception 'Настройки доступны управляющему.' using errcode='42501';end if;
 perform private.retry_notifications();
end $$;

create or replace function private.integration_status() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not private.is_operator() then raise exception 'Настройки доступны управляющему.' using errcode='42501';end if;
 perform private.staff_role();
 return jsonb_build_object('telegram_configured',exists(select 1 from private.config where key='telegram_bot_token' and secret_id is not null) and exists(select 1 from private.config where key='telegram_chat_id' and value<>''),'chat_id',(select value from private.config where key='telegram_chat_id'),'site_url',(select value from private.config where key='site_url'),'pending',(select count(*) from private.notification_outbox where delivered_at is null),'failed',(select count(*) from private.notification_outbox where delivered_at is null and attempts>=6),'last_delivered',(select max(delivered_at) from private.notification_outbox));
end $$;
create or replace function private.configure_telegram(p_token text,p_chat_id text,p_site_url text) returns void language plpgsql security definer set search_path='' as $$
declare secret_uuid uuid;
begin
 if not private.is_operator() then raise exception 'Настройки доступны управляющему.' using errcode='42501';end if;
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
create or replace function private.retry_notifications() returns void language plpgsql security definer set search_path='' as $$
begin
 if not private.is_operator() then raise exception 'Настройки доступны управляющему.' using errcode='42501';end if;
 if private.staff_role()<>'manager' then raise exception 'Действие доступно менеджеру.' using errcode='42501';end if;
 update private.notification_outbox set attempts=0,available_at=now(),locked_until=null where delivered_at is null and (locked_until is null or locked_until<now());
end $$;
commit;
