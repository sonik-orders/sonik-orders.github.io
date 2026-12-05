begin;
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;
create function private.kick_notifications() returns void language plpgsql security definer set search_path='' as $$
declare project_url text;secret_value text;
begin
 if not exists(select 1 from private.notification_outbox where delivered_at is null and attempts<6 and available_at<=now() and (locked_until is null or locked_until<now())) then return;end if;
 select value into project_url from private.config where key='supabase_url';
 select v.decrypted_secret into secret_value from private.config c join vault.decrypted_secrets v on v.id=c.secret_id where c.key='cron_secret';
 if project_url is null or secret_value is null or not exists(select 1 from private.config where key='telegram_bot_token') then return;end if;
 perform net.http_post(url:=project_url||'/functions/v1/telegram-dispatch',headers:=jsonb_build_object('Content-Type','application/json','x-cron-secret',secret_value),body:='{}'::jsonb,timeout_milliseconds:=120000);
end $$;
revoke all on function private.kick_notifications() from public,anon,authenticated;
select cron.schedule('showroom-notifications','* * * * *','select private.kick_notifications();');
commit;
