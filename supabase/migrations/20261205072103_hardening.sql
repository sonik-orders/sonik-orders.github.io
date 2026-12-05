begin;
create index on public.orders(created_by);
create index on public.orders(updated_by);
create index on public.order_events(actor);
create index on private.notification_outbox(order_id);
-- Service-only policies document intentional access to secret/internal tables.
create policy service_only on private.config to service_role using(true) with check(true);
create policy service_only on private.notification_outbox to service_role using(true) with check(true);
drop function public.service_claim_notifications();
create function public.service_claim_notifications() returns jsonb language sql security definer set search_path='' as $$
 with claimed as (
  update private.notification_outbox set attempts=attempts+1,locked_until=now()+interval '5 minutes'
  where id in(select id from private.notification_outbox where delivered_at is null and attempts<6 and available_at<=now() and (locked_until is null or locked_until<now()) order by id for update skip locked limit 10) returning *
 ) select coalesce(jsonb_agg(to_jsonb(claimed)),'[]'::jsonb) from claimed
$$;
revoke all on function public.service_claim_notifications() from public,anon,authenticated;
grant execute on function public.service_claim_notifications() to service_role;
create or replace function public.integration_status() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform private.staff_role();
 return jsonb_build_object('telegram_configured',exists(select 1 from private.config where key='telegram_bot_token' and secret_id is not null) and exists(select 1 from private.config where key='telegram_chat_id' and value<>''),'chat_id',(select value from private.config where key='telegram_chat_id'),'site_url',(select value from private.config where key='site_url'),'pending',(select count(*) from private.notification_outbox where delivered_at is null),'failed',(select count(*) from private.notification_outbox where delivered_at is null and attempts>=6),'last_delivered',(select max(delivered_at) from private.notification_outbox));
end $$;
-- Invalid input must not consume the one-time setup key.
create function public.service_restore_bootstrap(p_key text) returns void language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(9173001);
 if not exists(select 1 from public.profiles) then
  insert into private.config(key,value) values('bootstrap_sha256',encode(extensions.digest(p_key,'sha256'),'hex')) on conflict(key) do nothing;
 end if;
end $$;
revoke all on function public.service_restore_bootstrap(text) from public,anon,authenticated;
grant execute on function public.service_restore_bootstrap(text) to service_role;
commit;
