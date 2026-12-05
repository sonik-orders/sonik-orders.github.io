begin;
create or replace function public.configure_telegram(p_token text,p_chat_id text,p_site_url text) returns void language sql security invoker set search_path='' as $$select private.configure_shop_telegram('showroom',p_token,p_chat_id,p_site_url)$$;
-- Protect per-shop chat separation if two operators save settings concurrently.
create or replace function private.new_profile() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if coalesce(new.raw_app_meta_data->>'staff_role','') not in ('manager','warehouse') then return new;end if;
 insert into public.profiles(id,login,name,role,shop_access) values(new.id,new.raw_app_meta_data->>'staff_login',coalesce(new.raw_app_meta_data->>'staff_name','Сотрудник'),new.raw_app_meta_data->>'staff_role',case when new.raw_app_meta_data->>'staff_role'='warehouse' then 'all' else coalesce(new.raw_app_meta_data->>'shop_access','showroom') end);
 return new;
end $$;
create or replace function private.configure_shop_telegram(p_shop text,p_token text,p_chat_id text,p_site_url text) returns void language plpgsql security definer set search_path='' as $$
declare prefix text:=case when p_shop='padel' then 'padel_' else '' end;secret_uuid uuid;
begin
 if not private.is_operator() or p_shop is null or p_shop not in ('showroom','padel') then raise exception 'Нет доступа.' using errcode='42501';end if;
 perform pg_advisory_xact_lock(9173002);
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
commit;
